# metal

## 1. Core path tracer: Metal 3 command queue, intersector<> with on-chip results, shaders compiled at run time (read in source)
The machine reports 'Apple M5 Ultra, 80 cores, Metal 4'. In Blender Cycles it scores about 15,300 samples/min against about 16,100 for an RTX 5090 (press reports of Blender Open Data). Real path-traced light through tissue is affordable, so nothing needs faked glow or distance-field shading.

I type-checked every Swift name below against the installed macOS 27.3 SDK (typecheck only, nothing executed). The shader names come from the installed metal_raytracing header.

COMPILE. This Mac has Command Line Tools only. `xcrun metal` is absent, so use:
`let o = MTLCompileOptions(); o.languageVersion = .version4_1; o.mathMode = .fast`
`device.makeLibrary(source: src, options: o)`
Use one MTLComputePipelineDescriptor per kernel. Check device.supportsFamily(.apple10) and device.supportsRaytracing.

BUILD.
- MTLPrimitiveAccelerationStructureDescriptor with geometryDescriptors=[MTLAccelerationStructureTriangleGeometryDescriptor and/or curve geometry], opaque=true, usage=[.preferFastIntersection] (macOS 26+).
- `s = device.accelerationStructureSizes(descriptor:)`, `device.makeAccelerationStructure(size:)`, private scratch buffer of s.buildScratchBufferSize, `cb.makeAccelerationStructureCommandEncoder()!.build(accelerationStructure:descriptor:scratchBuffer:scratchBufferOffset:)`.
- Compact static structures: writeCompactedSize(accelerationStructure:buffer:offset:sizeDataType:.ulong), wait, then copyAndCompact(sourceAccelerationStructure:destinationAccelerationStructure:).
- Put level, age and tissue type into primitiveDataBuffer / primitiveDataStride / primitiveDataElementSize (multiples of 4 bytes). The hit returns a pointer, which saves separate buffer lookups.

KERNEL.
#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal; using namespace raytracing;
intersector<instancing, max_levels<4>, triangle_data, curve_data, world_space_data> it;
it.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
it.assume_curve_basis(curve_basis::catmull_rom); it.assume_curve_type(curve_type::round); it.assume_curve_control_point_count(4);
it.force_opacity(forced_opacity::opaque);
auto r = it.intersect(ray(o,d,tmin,tmax), scene, mask);
Fields: r.type, distance, primitive_id, geometry_id, instance_count, instance_id[], user_instance_id[], triangle_barycentric_coord, triangle_front_facing, curve_parameter, primitive_data, object_to_world_transform.
For shadow rays set accept_any_intersection(true).
Cheaper form on Apple9+: pass a callback, it.intersect(r, as, [&](intersection_result_ref<...> h){ h.get_distance(); h.get_primitive_data(); h.get_instance_id(depth); }). It reads on-chip results directly.

STRUCTURE. Apple says to prefer intersector over intersection_query: less ray scratch traffic, and the hardware reorder stage is only enabled for intersector. Start with one megakernel, 4-8 bounces, Russian roulette after bounce 3, next-event estimation to a few emitters, and accumulation into rgba32Float. Keep the payload small and use half where possible. Split into wavefront queues only if counters show divergence. Dispatch long offline frames as many command buffers of a few samples each, not one long one.

RESIDENCY. Child structures are referenced indirectly, so call useResource/useHeap, or put everything in one MTLResidencySet: addAllocation, commit, requestResidency, queue.addResidencySet.

Cost: MEASURED BY OTHERS.
- M4 Pro via wgpu ray queries, 1080p, 8 bounces, 871k triangles: 263 M rays/s including shading (21 ms per 1 spp frame) and 1.61 G rays/s for bare traversal. The RTX 5090 on the same code reached 6.1 G and 44.8 G. Going from 19k to 871k triangles cost at most 6%.
- An independent ray-tracing subscore (M ops/s, workload undocumented): M4 Pro 16-core 511, M3 Ultra 80-core 817, M5 Max 40-core 1,549. I found no M5 Ultra entry.
- Blender M5 Ultra / M5 Max is about 1.88.

MY ESTIMATE for M5 Ultra: 511 to 1,549 is x3.03, times 1.88 gives about x5.7 over M4 Pro. That is about 1.5 G fully shaded rays/s and 8-9 G bare traversal rays/s. Treat it as good to a factor of 2 until measured here.

BUDGET at 1.5 G/s:
- 60 fps: about 12 rays per pixel at 1080p, or 3 at 4K.
- Offline 4K, 256 spp, 12 rays per path: about 17 s per frame. A 10 s clip at 30 fps takes about 85 min. At 64 spp plus a denoiser it is about 21 min.

Risk: Throughput on this machine is an extrapolation. Make the first test a one-page kernel on 1M triangles that prints rays/s from GPUStartTime and GPUEndTime. Subsurface random walks multiply the ray count 5-20 times.

## 2. Endless depth: golden-ratio multi-level instancing with a camera that is re-rooted at every level (own reasoning)
One organism whose every bud contains the next organism, 31 levels deep, with no fixed centre. The zoom never ends and never repeats a frame if each level has several genomes. The geometry is real and lit by real light at every scale.

LIMITS (Apple feature tables dated 23 Oct 2026, plus docs).
- An intersector can traverse 32 levels, an intersection_query only 16. The count includes the bottom primitive level, so there are 31 instance levels.
- Standard limits: 2^28 primitives per primitive structure, 2^24 geometries, 2^24 instances per instance structure, 8 mask bits. .extendedLimits raises these to 2^30, 2^30, 2^30 and 32 bits, but can slow tracing. The shader then needs the extended_limits tag. Apple says to use it only if needed.
- An instance structure may contain primitive structures and other instance structures.

CONSTRUCTION (my design).
- Keep L levels, each with V variants (V = 5 or 8).
- Structure S[k][v] holds the bottom-level tissue mesh T[v], plus children c = 0..n-1 pointing at S[k+1][(v*3 + c*5 + 1) mod V].
- Child transform: translate to a site chosen by the growth simulation, rotate by the simulated bud frame, scale s = 1/phi = 0.618.
- If phyllotaxis comes from an inhibition model, read the sites from that simulation and do not type in 137.5 degrees.
- Build from the deepest level upward: all primitive structures first, then each instance level in its own barrier-separated step.
- phi^-31 = 3.3e-7, so 31 levels span about 3,000,000:1 in scale.

ENDLESS ZOOM. When the camera enters child c of S[0][v] and that child fills the view:
1. Make it the new root.
2. Multiply the camera and all of world space by the inverse child transform.
3. Append a freshly grown level at the bottom.
4. Keep one or two ancestor levels alive around the root so the surroundings do not vanish.
5. Carry the same transform into the previous-frame matrices used for motion vectors, or the denoiser will smear at the switch.

This keeps numbers near 1.0, so float precision never degrades.

KEEPING IT ONE BODY. An instance boundary is a seam. Grow the collar into the parent mesh: the parent's level set includes a stub matching the child's first ring, and the two overlap by at least 2 edge lengths. Alternatively, mesh parent and child stub in one extraction and instance only what lies beyond the stub.

SHADER. Use intersector<instancing, max_levels<N>>. Without the max_levels tag you get exactly 2 levels. Loop r.instance_count over r.instance_id[] to recover the path, and hash it into a per-individual seed for colour, age and pulse. Set N as low as the picture needs: 4 to 8 for normal shots.

Cost: Memory is linear in L*V, not in the visible count. With n = 13 children and 5 levels, 371,293 leaves come from a few dozen structures.
Instance descriptor strides I printed from the SDK: MTLIndirectAccelerationStructureInstanceDescriptor 72 bytes, UserID version 68 bytes. 2^24 indirect descriptors is 1.2 GB of input.
M5 does instance transforms in dedicated hardware and drops structure alignment from 16 KB to 1 KB (Apple tech talk 111431), so many small separate structures are now cheap.
Apple says of the Moana scene that 3 levels cut build time with only minor impact on trace time. I found no published figures beyond 3 levels.

Risk: Deep nesting costs traversal time wherever child bounds overlap, and self-similar buds overlap heavily. With too few variants it looks like copy-paste repetition, which was already rejected. The motion-vector handover at re-rooting must be exact. A structure that refers to itself for infinite recursion is not documented; do not rely on it.

## 3. Growth on the GPU, traced in the same frame: indirect instances and full rebuilds instead of refits (read in source)
Tissue divides, thickens, withers and is absorbed while light passes through it. The CPU never touches the geometry, so millions of living elements can change every frame.

INDIRECT INSTANCES (macOS 14+).
- MTLIndirectInstanceAccelerationStructureDescriptor: instanceDescriptorType = .indirect, maxInstanceCount, instanceDescriptorBuffer, instanceDescriptorStride = 72, instanceCountBuffer (one uint32 the GPU writes).
- In the kernel fill MTLIndirectAccelerationStructureInstanceDescriptor {transformationMatrix[0..3] as packed float3 columns; options; mask; intersectionFunctionTableOffset; userID; accelerationStructureID}. Assigning an acceleration_structure<...> to accelerationStructureID works in the shader.
- Allocate one slot per instance with an atomic counter, then encode the build in the same command buffer. Building all bottom levels must finish before the top level starts.

PER FRAME.
1. Simulation kernels.
2. Write vertices or curve control points, plus counts.
3. Build the changed bottom-level structures with usage .preferFastBuild.
4. Indirect top-level build.
5. Trace.
Split the body into 200-2,000 patches, each its own bottom structure of 2k-20k triangles, and rebuild only patches where growth exceeded a threshold.

PRIMITIVE COUNT. triangleCount and segmentCount are set by the CPU; there is no indirect primitive count in the descriptors. Allocate a fixed maximum per patch and collapse unused triangles to a single point, or read counts back one frame late.

REFIT is only for small smooth motion such as breathing or pulsation, with unchanged topology:
- Build with usage .refit, then refit(sourceAccelerationStructure:descriptor:destinationAccelerationStructure:scratchBuffer:scratchBufferOffset:).
- Scratch size is refitScratchBufferSize.
- Always refit from the original build pose into a second structure rather than chaining refits, and rebuild round-robin.

MOTION BLUR (offline). Use MTLAccelerationStructureMotionTriangleGeometryDescriptor or the MotionCurve version with 2 keyframes, the primitive_motion tag, and intersect(ray, as, mask, time) with a random time per sample.

Cost: One developer's measurement on an M5 Pro: a full build of 50 bottom structures totalling 250k triangles took about 2.08 ms, or about 120 M triangles/s.
The Ultra has 4-5 times the cores of an M5 Pro, so 300-500 M triangles/s is plausible when many builds run in parallel, but this is my guess. Plan on 1 M changed triangles per frame at 60 fps and up to about 10 M at 5-10 fps.

Risk: Refit can be catastrophic. The same report shows a 77k-triangle structure of moved triangles tracing in 135.4 ms after refit against 0.135 ms after a full build, with GPU hangs that stopped once refits were off (0 refits, 887,117 full builds, 0 GPU errors). Rebuild by default.

## 4. MetalFX denoised upscaler: 1-4 samples per pixel to a clean 4K frame, usable without a window (read in source)
It turns noisy light through living tissue into a clean moving picture at interactive rates. The user can fly through the organism live, not only watch a finished clip.

AVAILABILITY. macOS 26+, Apple9 or later GPU. Test with MTLFXTemporalDenoisedScalerDescriptor.supportsDevice(dev).
WINDOW. The API takes only a device, textures and a command buffer; there is no drawable or layer in it. At least one public ray tracer has a headless mode that uses it, and another project benchmarks it offscreen.

CREATE.
let d = MTLFXTemporalDenoisedScalerDescriptor()
d.colorTextureFormat = .rgba16Float; d.outputTextureFormat = .rgba16Float; d.depthTextureFormat = .r32Float; d.motionTextureFormat = .rg16Float
d.diffuseAlbedoTextureFormat = .rgba16Float; d.specularAlbedoTextureFormat = .rgba16Float; d.normalTextureFormat = .rgba16Float; d.roughnessTextureFormat = .r16Float
(These formats are my choice and unverified. The property names type-check.)
d.inputWidth / inputHeight / outputWidth / outputHeight; d.requiresSynchronousInitialization = true
let s = d.makeTemporalDenoisedScaler(device: dev)   // returns nil on an unsupported configuration
Create textures with at least s.colorTextureUsage and the matching properties. The output must be .private.

REQUIRED INPUTS PER FRAME.
- Noisy linear HDR colour, before tone mapping.
- Depth; isDepthReversed defaults to true.
- Motion: points from the current pixel to where it was in the previous frame. If the object moved +10,+10 pixels the vector is (-10,-10). Store in pixels with motionVectorScaleX/Y = 1, or in UV with the scale set to the input size. Remove jitter from it. For growing geometry store each vertex's previous position.
- Diffuse albedo, noise free.
- Specular albedo including Fresnel, noise free.
- World-space normals in a signed format.
- Linear roughness.
- jitterOffsetX/Y in pixels, worldToViewMatrix, viewToClipMatrix, shouldResetHistory on cuts.

OPTIONAL INPUTS. Each needs its descriptor flag and format: specularHitDistanceTexture (primary hit to next bounce), reactiveMaskTexture (1 = ignore history), denoiseStrengthMaskTexture, transparencyOverlayTexture (linear RGBA, upscaled and composited but not denoised), exposureTexture (1x1 r16Float) or isAutoExposureEnabled.

FOR TRANSLUCENT TISSUE.
- Apple's rule is that diffuse albedo should resemble the noise-free final picture. Write the medium's multiple-scattering albedo tint, not black.
- For thin or glassy membranes blend albedo, normal and roughness of the reflected and transmitted surfaces by the Fresnel term (Apple calls this primary surface replacement).
- Render mist and directly visible glow noise-free and put them in the overlay.
- Use uncorrelated random numbers per pixel and per frame. Apple warns that correlated ones cause artifacts.

VALID SCALES. Query supportedInputContentMinScale(device:) and supportedInputContentMaxScale(device:). One M2 Pro reports 1x to 3x. So 1x denoise-only works there, and Apple advises staying at or below 2x.

ORDER. Trace, denoise and upscale, bloom, tone map, then optional frame interpolation.

Cost: MEASURED BY OTHERS.
- M2 Pro: about 17 ms at 1080p native, 8.6 ms for 720p to 1080p, 4.2 ms at 540p native.
- M4 Max: 1.0-1.5 ms more than a custom SVGF pipeline at 640x400 to 1920x1200, whole frame 2.4-2.9 ms.
- M5 Max game demo with a 0.25x render scale: 11.8 ms per frame at 4K, denoiser included.
MY ESTIMATE for M5 Ultra: 2-4 ms for 1080p to 4K. That leaves about 12 ms of a 60 fps frame for simulation, builds and tracing.
OFFLINE. Feed it 16-64 spp per frame at 1x scale, run 8-16 warm-up frames before recording, and compare against a 1,024 spp still.

Risk: It is a black box tuned for game surfaces. One M4 Max project measured 3.4-5.9 dB lower PSNR than its own SVGF, with more flicker on stills. Volumetric glow and subsurface light have no guide buffer, so expect smearing of fine veins at 1 spp. For final clips brute-force samples are the safer choice. I did not test quality on this machine.

## 5. Curves for filaments, triangle surfaces for tissue (partly recalled)
Round curves with varying radius give perfectly smooth veins, cilia and fibres at any zoom for a few bytes each. They grow out of a thick triangle membrane that light can actually enter.

CURVE GEOMETRY (macOS 14+). MTLAccelerationStructureCurveGeometryDescriptor:
- controlPointBuffer, controlPointCount, controlPointFormat = .float3, controlPointStride = 16, radiusBuffer with radiusStride = 16. Position and radius can share a float4 buffer: set radiusBufferOffset = 12, subject to the buffer offset alignment rule, or use a separate buffer.
- indexBuffer: one index per segment, naming the first of its consecutive control points. Adjacent segments share 3 points.
- segmentCount; segmentControlPointCount = 4 (allowed: 2, 3 or 4); curveType = .round or .flat; curveBasis = .bSpline, .catmullRom, .linear or .bezier; curveEndCaps = .none, .disk or .sphere (default is none).
Choose .catmullRom because the curve passes through the simulated nodes, so a branch can start exactly at a parent node. It does not reach the first and last points, so duplicate or extrapolate the ends.

SHADER.
- By default the intersector assumes no curves are present. You must call assume_geometry_type(... | geometry_type::curve). Also give the basis, type and control-point count hints.
- result.curve_parameter is u.
- #include <metal_curves> gives catmull_rom(u,p0..p3), catmull_rom_derivative and catmull_rom_second_derivative, and the same for bspline and bezier.
- Round-curve normal: C = P(u), T = P'(u), h = hit - C, N = normalize(h*dot(T,T) - T*(dot(h,T) + r(u)*r'(u))). This is my derivation for a radius varying along the curve; check the sign with a tapered test tube.
- Offset shadow rays along N by about 1e-3 r. Cycles rejects its flat-ribbon self hits closer than 2 r.

SUBSURFACE LIGHT goes on closed triangle meshes: random walk with the hardware intersector on the same mesh. Use triangle_cull_mode::none, the triangle_data tag for front/back, and a free path t = -ln(1-xi)/sigma_t. If the surface is nearer than t the ray exits, otherwise scatter and multiply throughput by the single-scattering albedo. Cap at 32-64 steps with roulette.
From memory (Chiang et al. 2016), for surface colour A and mean free path d: alpha = 1 - exp(-5.09406A + 2.61188A^2 - 4.31805A^3), s = 1.9 - A + 3.5(A-0.8)^2, sigma_t = 1/(d*s).

JOINING. Do not let a curve merely touch the skin. Start it at least 1 radius inside the membrane, with radius flaring to about 3 times over the first two segments, and let the mesh carry a matching mound.

Cost: 16 bytes per control point plus 4 per index. One segment replaces 50-200 triangles (my estimate). A search summary of Blender's own patch notes reported 1.3-1.4x faster hair scenes with native curves than with box intersection functions on an M1 Max; I could not open that page.
I found no published curve throughput for M3, M4 or M5, and Apple does not say how much of curve intersection is in hardware. Benchmark 1 M segments against the same tubes as triangles before committing.

Risk: I found no statement of what happens when a ray starts inside a round curve. Do not run subsurface walks inside curves. Treat curves as surfaces with a hair or thin-translucency material. Blender's own Metal curve code gives no example of inside rays.

## 6. Intersection functions and buffers: use only for cut-outs and exact spheres (read in source)
Lace-like perforated membranes and countless perfect vesicles without any mesh. On M5 the function indexing itself runs in hardware.

Two mechanisms.
(a) MTLIntersectionFunctionTable: link functions with MTLLinkedFunctions on the pipeline, then pipeline.makeIntersectionFunctionTable(descriptor:).
(b) Intersection function buffers (Apple9+, macOS 26+): add the tag intersection_function_buffer and pass intersection_function_buffer_arguments {intersection_function_buffer, intersection_function_buffer_size, intersection_function_stride}. Also set_geometry_multiplier(rayTypes) and set_base_id(rayType).
Limits: buffer alignment 64 bytes, stride a multiple of 8 and at most 4,096 bytes. All threads in a SIMD group must pass the same buffer values.

BOUNDING BOXES. MTLAccelerationStructureBoundingBoxGeometryDescriptor: boundingBoxBuffer, stride at least 24 bytes, boundingBoxCount. The shader function is
[[intersection(bounding_box, instancing)]] R f(float3 origin [[origin]], float3 direction [[direction]], float tmin [[min_distance]], float tmax [[max_distance]], uint pid [[primitive_id]], ...)
It returns {bool accept [[accept_intersection]]; float distance [[distance]];}.

ALPHA HOLES. A triangle function on geometry with opaque = false.

ADVICE FROM APPLE. Write one small function per kind of surface, never one large one, so the hardware can sort calls into coherent groups. Keep payloads minimal.

FOR THIS PROJECT. Mark everything opaque and use no functions at first. Real holes in the mesh from growth or death are better than alpha masks: they cast right, scatter right and need no shader call.

Cost: Apple states indexing time fell by up to 70% on M5 against the emulated version in several games. The custom function still runs as shader code, so expect it to be noticeably slower than opaque triangles. I have no measured factor.

Risk: Sphere-tracing a distance field inside bounding boxes is technically easy and would bring back the rejected look. It is also the slowest option.

## 7. What to leave out, and where Metal 4, tensors and frame interpolation fit (read in source)
This is the time saver. Hours go into growth and light instead of plumbing that gives no visible gain.

METAL 4 COMMAND MODEL (Apple7+, macOS 26).
- Names: MTL4CommandQueue, MTL4CommandAllocator, MTL4CommandBuffer (beginCommandBufferWithAllocator / endCommandBuffer), MTL4ComputeCommandEncoder (also does copies and structure builds), MTL4ArgumentTable, MTL4Compiler, explicit barriers, mandatory residency sets.
- Structure descriptors have MTL4 twins that take MTL4BufferRange GPU addresses (Apple9+).
- One renderer that supports both APIs measured GPU time within 0.01 ms and bit-identical frames. So stay on MTLCommandQueue. preferFastIntersection, function buffers and direct result access all work there.

TENSORS AND ML. MTLTensor and MTL4MachineLearningCommandEncoder run whole networks. Metal Performance Primitives run small matrix products inside shaders on the M5 neural accelerators; Apple shows a 3-4-4-3 network trained live. A neural cellular automaton is a possible later experiment, not a first prototype.

FRAME INTERPOLATION. MTLFXFrameInterpolatorDescriptor.makeFrameInterpolator(device:), macOS 26+.
- Inputs: colour, previous colour, depth, motion, deltaTime, nearPlane, farPlane, fieldOfView in degrees, aspectRatio.
- Link it with descriptor.scaler = denoiser. New in 27: requiresPrevColorTexture, worldToViewMatrix, viewToClipMatrix.
- Apple asks for at least about 30 fps input. Use it live only, never for final clips.

MESH SHADERS. Apple9 allows 1,048,575 and Apple10 4,194,303 mesh threadgroups per object grid, with a 16 KB payload. They cannot be combined with ray tracing or function pointers inside render pipelines. Skip them if all primary visibility is ray traced.

SPARSE TEXTURES. Colour from Apple6; placement-sparse buffers and textures through Metal 4 from Apple8. Test supportsPlacementSparse. 3D textures are capped at 2,048 per side, 2D at 32,768 on Apple10. With 256 GB of memory, dense volumes of 512^3 to 1,024^3 are simpler.

TEXTURES ON M5. Compute writes are now compressed automatically. For scattered access set allowGPUOptimizedContents = false, but only after counters show a problem.

VIDEO FILES. AVAssetWriter with an HEVC or ProRes setting, fed from an IOSurface-backed pixel buffer (from memory).

Cost: Moving to Metal 4 gives no measured speed gain for this workload. Sparse bookkeeping is unneeded: a 1,024^3 single-channel half volume is 2.1 GB, and this Mac has 256 GB of memory and a reported 1.2 TB/s of bandwidth.

Risk: The same dual-API project reports that the Metal 4 version of the denoising scaler failed an assertion at creation for 17 of 19 tested sizes on macOS 26.5. It ran that step in a Metal 3 command buffer instead. I do not know whether 27.3 fixes it.

## Traps
- Denoise strength mask: Apple contradicts itself. The 27.3 SDK header and online reference say 1.0 means the denoiser IGNORES the pixel. The WWDC26 session 359 speaker says 0 means no denoising and 1 means full strength. Test with a half-and-half mask before using it.
- Refitting structures whose triangles really move. One M5 Pro report has tracing about 1,000 times slower after refit than after a rebuild, plus GPU hangs. Growth changes topology anyway, which forbids refit.
- Forgetting assume_geometry_type(... | curve). The intersector assumes there are no curves, so they are silently missing.
- Forgetting the max_levels<N> tag. Plain instancing means two levels only. intersection_query stops at 16 levels, intersector at 32, both including the primitive level.
- The SDK gives no indirect primitive count: triangleCount and segmentCount are CPU values. Only instance counts can come from the GPU.
- A self-referencing instance structure for infinite recursion is undocumented. Use a finite chain and re-root the camera.
- Curves for translucent interiors: behaviour of rays that start inside a round curve is not documented in anything I found. Use closed triangle meshes for subsurface walks.
- Motion vectors that ignore growth. Camera-only vectors are wrong for deforming tissue; store the previous vertex position. Points that have just been born have no history, so set the reactive mask to 1 there.
- Noise in the guide textures (albedo, normal, roughness) ruins the denoiser. Write them from the first hit only, or as a Fresnel blend. Normals must be world space in a signed format.
- Black albedo with bright interior glow. The denoiser uses albedo as its strongest guide, so glowing flesh with zero albedo will smear.
- The WWDC25 sample shows MTLFXTemporalScalerDescriptor for the denoiser. The real class is MTLFXTemporalDenoisedScalerDescriptor.
- Turning on .extendedLimits everywhere. It can slow tracing and is only needed above 2^28 primitives or 2^24 instances, or for more than 8 mask bits.
- Missing residency. Structures reached only through instance descriptors or argument buffers must be in a residency set or passed to useResource/useHeap.
- Building the top level before the bottom levels have finished. Use separate encoders with tracked resources, or explicit fences.
- Relying on published M5 Ultra ray numbers. I found none in rays per second. All M5 Ultra throughput figures here are scaled from other chips and must be measured first.
- Timing with window presentation on. One project saw a 0.8 ms frame measured as 8 ms because of window-server pacing. Time offscreen with GPUStartTime and GPUEndTime.
- xcrun metal is not installed here, so there is no offline shader compilation. Use makeLibrary(source:). Print the error text, because it is the only shader diagnostic available.
- Two sources could not be read and are not relied on: a Direct3D-on-Metal ray-tracing report (HTTP 451) and the Blender curve patch page (HTTP 403, only a search summary seen).

## Sources
- READ, local: macOS 27.3 SDK headers MTLAccelerationStructure.h, MTLAccelerationStructureCommandEncoder.h, MTL4AccelerationStructure.h, MTL4ComputeCommandEncoder.h, MTL4CommandBuffer.h, MTLDevice.h, MTLLibrary.h, MTLFXTemporalDenoisedScaler.h, MTL4FXTemporalDenoisedScaler.h, MTLFXFrameInterpolator.h (parts of each) in /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk
- READ, local: installed shader headers metal_raytracing and metal_curves (parts) in /System/Library/PrivateFrameworks/GPUCompiler.framework
- READ: Metal Feature Set Tables, dated 23 October 2026, pages 1-10 - https://developer.apple.com/metal/limits
- READ: extendedLimits numbers - https://developer.apple.com/documentation/metal/mtlaccelerationstructureusage/extendedlimits.md
- READ: denoiseStrengthMaskTexture reference - https://developer.apple.com/documentation/metalfx/mtlfxtemporaldenoisedscalerbase/denoisestrengthmasktexture.md
- READ via page summary: WWDC23 Your guide to Metal ray tracing - https://developer.apple.com/videos/play/wwdc2023/10128/
- READ via page summary: WWDC25 Go further with Metal 4 games - https://developer.apple.com/videos/play/wwdc2025/211/
- READ via page summary: WWDC26 session 359, neural rendering and MetalFX denoising - https://developer.apple.com/videos/play/wwdc2026/359/
- READ via page summary: Tech talk, Boost your graphics performance with the M5 and A19 GPUs - https://developer.apple.com/videos/play/tech-talks/111431/
- READ via page summary: Tech talk, Explore GPU advancements in M3 and A17 Pro - https://developer.apple.com/videos/play/tech-talks/111375/
- READ via page summary, third-party measurements on M4 Pro and RTX 5090 - https://github.com/Siroko/kansei/pull/257
- READ via page summary, third-party refit and rebuild measurements on M5 Pro - https://github.com/sahib453/WinMac/pull/274
- READ via page summary, MetalFX denoiser and Metal 4 pitfalls on M4 Max - https://github.com/IIMrFreemanII/MetalRenderer/pull/1
- READ via page summary, MetalFX denoiser conventions and timings on M2 Pro - https://github.com/archonic/metalfx_denoiser
- READ via page summary, headless path tracer with MetalFX on M5 Max - https://github.com/karpev98/alchemist-metal-raytracer
- READ via page summary, ray-tracing subscores by chip - https://sascha-simon.com/gpu-ranking
- READ via page summary, M5 Ultra specifications - https://www.notebookcheck.net/Apple-M5-Ultra-80-Core-GPU-Benchmarks-and-Specs.1452583.0.html
- SEARCH SUMMARY ONLY, Blender medians for M5 Ultra, M5 Max and RTX 5090 - https://www.ithinkdiff.com/m5-ultra-benchmarks-vs-rtx-5090/
- READ via page summary, Cycles Metal intersection code - https://raw.githubusercontent.com/blender/cycles/main/src/kernel/device/metal/bvh.h
- SEARCH SUMMARY ONLY (page returned 403), native curve speedup - https://projects.blender.org/blender/blender/pulls/111795
- RECALLED, not read: Chiang et al. 2016 random-walk subsurface albedo inversion; MTLIntersectionFunctionTable setup and bounding-box function attributes; AVAssetWriter video output