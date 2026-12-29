# light

## 1. Lumen lamp: one tissue whose colour comes only from wall thickness, lit by emission inside its cavities (own reasoning)
One material and one lamp colour turn ivory, honey, amber, then ember red purely because the wall gets thicker. Young thin edges are ivory and old thick junctions are ember, so the picture tells the growth history without painted colour. The light really comes from inside. Because the emitter is broad and enclosed, the glow is nearly noise-free without any light sampling.

GEOMETRY: every branch is hollow or cored. Outer skin, wall of thickness T, and an inner lumen surface that emits (metabolism). It is one connected mesh, so walks need no per-object filtering.

MEDIUM (units mm at reference scale, g=0, index-matched walk). IVORY WAX: sigma_s'=(1.0,1.2,1.5), sigma_a=(0.002,0.006,0.020). This gives alpha=(0.9980,0.9950,0.9868), mfp=(1.00,0.83,0.66), diffuse surface albedo about (0.91,0.85,0.77). AMBER RESIN: sigma_s'=(0.60,0.65,0.70), sigma_a=(0.003,0.030,0.18), alpha=(0.995,0.956,0.796), albedo about (0.84,0.62,0.34). Use amber only as a second tissue (scar, old wood).

CPU Monte Carlo I ran for this answer (5,000 walks per value; slab, exit index 1.4, Lambertian lamp with 0.8 albedo behind the wall). Escaping light relative to red, G/R and B/R:
IVORY T=1: 0.95/0.84 (ivory). T=2: 0.91/0.72. T=4: 0.83/0.48 (honey). T=8: 0.68/0.22 (amber). T=16: 0.40/0.04 (ember).
Red fraction escaping: T=1 0.75, T=2 0.66, T=4 0.53, T=8 0.36, T=16 0.18.
Scatter events per walk: T=1 8-13, T=2 18-31, T=4 46-80, T=8 131-168, T=16 about 250-350.
Keep most walls at T = 1-4 mfp and junction nodes at 6-10.

ARTIST INPUT instead of sigma (surface albedo A, radius d). Current Cycles form (d'Eon fit), index-matched: q = 4.20863*A - sqrt(9.59217 + 41.6808*A + 17.7126*A*A) + 4.09712; alpha = (1-q*q)/(1-g*q*q), clamp to 0.999999; sigma_t = 1/d. Older Chiang/Burley form as coded in Cycles 2.93: alpha = 1-exp(A*(-5.09406 + A*(2.61188 - A*4.31805))); s = 1.9 - A + 3.5*(A-0.8)^2; sigma_t = 1/(d*s). Do not mix the two: with the second, d is scaled by s.

WALK: enter with a cosine-distributed direction about -N; beta=1.
Loop up to 256:
 choose colour channel c with probability proportional to beta_i*alpha_i;
 t = -log(1-u)/sigma_t[c];
 intersect with max_distance = t (short rays are cheap);
 Tr = exp(-sigma_t*min(t,t_hit));
 pdf_i = hit ? Tr_i : sigma_t_i*Tr_i;
 beta *= (hit ? Tr : sigma_s*Tr) / dot(p_channel,pdf);
 if hit outer skin: leave with a Lambertian lobe and do normal next-event estimation there;
 if hit lumen wall: L += beta*Le, then end, or bounce with albedo 0.8;
 else choose an isotropic new direction.
Cycles raises alpha below 0.2 to 0.2 and puts the difference in the throughput. Add Russian roulette after about 16 events.

VOLUME EMISSION, for light inside living tissue rather than on the wall: at each collision add L += beta_before_albedo * eps(x)/sigma_t, with eps from the simulated metabolism field. No shadow rays.

LEVELS (exposure 1 = diffuse white): lumen Le about 3 x (1.0,0.93,0.80), up to 8 in active growth tips. Exit radiance is about (escape fraction)*Le, so a 2 mm wall reads near 2.

SCALE RULE FOR ENDLESS ZOOM: store mfp per vertex, proportional to local wall thickness, and read it once at walk entry (constant within the walk). It must vary smoothly with generation.

DWIVEDI GUIDING: not needed for walls up to 4 mfp. If added for thick nodes (Cycles): v = 1/sqrt(1 - alpha^(2.44294 - 0.0215813*alpha + 0.578637/alpha)); phase_log = ln((v+1)/(v-1)); cos = v - (v+1)*exp(-u*phase_log); directional pdf = 1/((v-cos)*phase_log)/(2pi); stretch sigma_t by (1 - cos/v); guided share 0 to 0.5 at g=0 (0.75 after bounce 9); combine with the classic pdf by MIS, and add the backward lobe using the opposite wall distance.

Cost: About 10-30 short rays per walk for typical walls, 50-160 for thick nodes. Direct per-pixel version: about 60 rays per sample. 2560x1440 at 128 spp is about 28 G rays, and 4K at 256 spp is about 127 G rays. If the M5 Ultra sustains 1-3 G incoherent rays/s (my assumption, measure first), that is roughly 10-30 s and 40-130 s per frame.

Risk: Without cavities it fails: solid thick bodies turn dark red inside and need hundreds of steps. A constant mfp breaks the zoom, looking like glass at small scales and marble at large ones. Tiny bright filaments inside create fireflies; prefer large, dim emitters. The slab numbers are for flat walls; curved walls differ.

## 2. Compute the glow on the body, not on the screen (object-space subsurface cache) (own reasoning)
The glow stays still on the tissue while the camera flies through it, so films stop boiling and shimmering. It also makes physically based glow possible in real time at 4K, because a pixel only looks the result up.

With a Lambertian exit lobe, subsurface light leaving a point does not depend on view direction. Store it per vertex, or per texel at about 1 texel per 0.3-0.5 mfp.

Per vertex: float3 sumRadiosity, float count, float3 mean of squares (for variance), mfp scale.

Each frame: choose a budget of vertices (visible first, then highest variance, then oldest); run 4-16 walks each from the vertex using recipe 1; a walk leaving through the skin does one next-event sample to rig lights plus one lookup into the cache of the surface it hits next, which gives multi-bounce light almost free; accumulate count up to a cap of 256-1024.

Growth and death: material points carry their cache as they move. A new vertex copies its parent's value with count=4, so there is no pop. When metabolism changes, multiply count by 0.9 per frame in the changed region so old light fades.

Display: pixel = interpolated cache * (1 - F_coat) + coat reflection (recipe 3) + direct single scattering traced per pixel for thin tips and edges.

Filter over the mesh one ring wide only where the standard error is above 3% of the mean. Never blur across a wall: neighbours are mesh neighbours, not nearest in space.

For thin tips (T < 1 mfp), skip the cache and walk per pixel, because the detail there is finer than the vertices.

Cost: 8 M visible vertices x 64 walks x 25 steps = 12.8 G short rays: about 4-13 s once at the assumed 1-3 G rays/s, then 2-5% refresh per frame. Memory at 32-48 bytes x 20 M vertices is 0.6-1 GB. After that a film frame needs only coat, lens and water samples: 4K, 64 spp, 8 rays per sample = 4.2 G rays, about 1.5-4 s.

Risk: Vertex-shaped blotches where triangles are larger than about 0.5 mfp. Lag when light pulses quickly: slow pulses to 1 s or more, or raise the decay. This is my own combination of known ideas (point-based subsurface caches are older film practice, recalled). Prototype on a static mesh first.

## 3. Wet skin: rough dielectric coat with a thin film over the glow (read in source)
A sharp wet highlight on top of a soft glow makes the eye read living flesh rather than plastic or candle. The film adds a faint gold, violet and teal shift only at grazing angles and in highlights, like mother-of-pearl or a comb jelly.

LAYERS: choose coat with probability clamp(F,0.1,0.9), otherwise subsurface. The subsurface weight is (1-F_in). Leave out the exit Fresnel term if the albedo inversion of recipe 1 is used.

COAT: GGX with visible-normal sampling, index 1.40 in air (F0=0.028). Two roughness populations: wet alpha=0.05-0.12 on young tissue, dry alpha=0.25-0.45 on old tissue. Break it up with a fine normal ripple at 1/3 to 1/10 of the cell size and tilt 3-8 degrees. Underwater, index 1.38 against 1.33 almost removes reflection. That is physically correct and looks dead, so render the body as if in air, or raise coat index to 1.5-1.6.

THIN FILM (Belcour-Barla, as in the Khronos sample renderer), replacing F at the half vector:
 n2 = mix(n1, n_film, smoothstep(0,0.03,d));
 cos2 = sqrt(1-(n1/n2)^2*(1-c1^2));
 OPD = 2*n2*d*cos2 (nm);
 R12 = Schlick(((n2-n1)/(n2+n1))^2, c1); T121 = 1-R12;
 R23 = Schlick(((n3-n2)/(n3+n2))^2, cos2);
 phi = phi21+phi23 (each pi where the next index is lower; phi21 = pi-phi12);
 R123 = R12*R23; r = sqrt(R123); Rs = T121^2*R23/(1-R123);
 I = R12+Rs; Cm = Rs-T121;
 for m=1,2: Cm*=r; I += Cm*2*S(m*OPD, m*phi);
 clamp I to 0 or more.
S(OPD,s): p=2*pi*OPD*1e-9; XYZ_i = val_i*sqrt(2*pi*var_i)*cos(pos_i*p+s_i)*exp(-var_i*p*p), with val=(5.4856e-13,4.4201e-13,5.2481e-13), pos=(1.6810e6,1.7953e6,2.2084e6), var=(4.3278e9,9.3046e9,6.6121e9). Add to X: 9.7470e-14*sqrt(2*pi*4.5282e9)*cos(2.2399e6*p+s_x)*exp(-4.5282e9*p*p). Divide by 1.0685e-7, then XYZ to linear Rec.709.

VALUES I computed spectrally, unpolarised, normal incidence, film index 1.56 on 1.40 in air, linear RGB reflectance: 250 nm (0.047,0.072,0.052) green; 300 nm (0.084,0.053,0.031) gold; 350 nm (0.049,0.029,0.069) violet; 400 nm (0.015,0.059,0.049) teal. At 60 degrees the brightness roughly doubles and hues shift. Film index 1.33 is too weak to see.
RESTRAINED RECIPE: index 1.56, d = 300 + 60*(tissue age field) nm, varied by the growth field and never by noise. Blend film Fresnel against plain Fresnel at 0.4-0.6; use full strength only on young tips.

Cost: Film: a few dozen arithmetic operations and 9 cosines, negligible next to ray tracing. Coat: 1 reflection ray plus 1 shadow ray per sample.

Risk: Thickness over about 700 nm, or strong thickness noise, gives cheap petrol rainbows. For area and environment lights on rough surfaces the mirror-direction shortcut gives oversaturated colour (authors' own warning); evaluate at the sampled half vector. The source shows iridescence only through reflection, so without a rim light there is nothing to see.

## 4. Dark water with slow light: homogeneous haze and equiangular sampling (read in source)
The glow leaves the body and hangs in the space between branches. Distance becomes visible, layers separate, and the endless depth is felt because farther generations sink into warm dark haze instead of ending.

MEDIUM: homogeneous; sigma_t chosen so optical depth over the visible depth is 0.3-0.8 (sigma_t = 0.5/scene depth); albedo (0.95,0.93,0.90); Henyey-Greenstein g = 0.3-0.5. Weak haze (0.1-0.2) for hero close-ups.

EQUIANGULAR SAMPLING (Kulla-Fajardo eq. 5-7): light point P, ray o+t*w, delta = dot(P-o,w), D = distance from P to the ray, a and b = ray limits measured from delta. theta_a = atan(a/D), theta_b = atan(b/D). t' = D*tan((1-u)*theta_a + u*theta_b); pdf = D/((theta_b-theta_a)*(D*D+t'*t')). Distance along the ray = delta + t'. For |g| above 0.5 or dense haze, combine by MIS (power heuristic) with exponential distance sampling: t = a - ln(1-u*(1-exp(-(b-a)*sigma_t)))/sigma_t; pdf = sigma_t/(exp((t-a)*sigma_t) - exp((t-b)*sigma_t)).

WHERE THE LIGHTS ARE: shadow rays cannot see the lamp inside the body. Treat the glowing SKIN as the light: pick triangles from an alias table weighted by area*cached exit radiance (recipe 2), take a point on it, use it as P, cast one shadow ray, and multiply by the cosine at the skin. One such sample per camera sample. Rim lights get their own equiangular sample.

MARINE SNOW: 2,000-20,000 shed cells as small spheres or discs of 0.05-0.3% of frame width, albedo 0.8, drifting with the flow. These are dead tissue being carried to feeding tips, so requirement 5 is visible. Keep them inside the depth range where the lens blurs them to 2-40 px; blurred ones lit from behind give the strongest scale cue.

Cost: 2 extra rays per camera sample. The paper shows clean point-light results at 16 paths per pixel and area lights at 256. A heterogeneous medium costs far more: start homogeneous.

Risk: Too much haze turns black into brown soup; keep the background below 1% of white. Noise near the skin remains, because D goes to zero there: clamp D to at least 0.5% of scene size, or add the phase-function sampling path.

## 5. The light rig, lens and grade that make macro pictures breathtaking (own reasoning)
The awe in macro work comes from four things together: light passing through the subject, near-black behind it, a razor-thin focus plane, and detail that continues below what is in focus. All are cheap choices and none need more geometry.

RIG A 'night dive' (default hero). Light energies are relative; 1.0 = white card at key.
- Lumen lamp inside: skin exit 0.8-2.0 at thin walls, 0.05-0.2 at nodes. It is the KEY light.
- Back rim: rectangle light 1.5x the subject width, behind and above, 140-160 degrees from the camera axis, (0.80,0.92,1.0) cool, giving 1.0-1.5 at grazing edges.
- Second kicker: opposite side, 110-120 degrees, small (0.3x width), 0.4, neutral, for crisp wet glints.
- Fill: large soft dome at 0.02-0.04, deep blue-green (0.4,0.7,1.0). No frontal light at all.
- Background: 0.002-0.008, slightly teal, gradient brighter behind the subject's glowing side.
RIG B 'pressed against the sun': large soft rectangle directly behind at 3-5, lumen lamp off, exposure down 1 stop: orchid-petal and leaf look showing veins. Needs walls of T = 0.5-2 mfp.
RIG C 'electron microscope': no glow, orthographic-like 100-200 mm lens equivalent, deep focus. Brightness from the secondary-electron look: edge = 0.25 + 0.75*(1-|N.V|)^1.5 multiplied by ambient occlusion^1.5. Colouring after a published SEM workflow: tint the base (material) image one hue, use the edge (secondary-electron) image as the mask of a second solid colour, and screen it on top. Base sepia amber (0.45,0.25,0.12), edge ivory (1.0,0.93,0.80). Good as a fast preview and as a reference for form.

LENS: thin lens. Object-plane blur diameter = 2a*|z|/(F+z) for lens radius a, focus distance F and offset z behind focus. Example: frame width 40 units, focus 100, 4K. a=0.8 keeps about +/-1.3 units under 2 px and blurs an object 40 behind to about 45 px. a=2.8 gives a true macro sliver of about +/-0.4 and about 155 px. Start with a = 0.8% of focus distance for wide shots and 2-3% for details. 7-9 blade or round aperture; add cat's-eye clipping towards the corners. Focus on the nearest glowing edge, not on the middle.

SCALE CUES: (1) shallow focus, (2) subsurface softness a visible fraction of the feature size, mfp = 1/4 to 1/2 of the wall, (3) drifting motes, (4) wet micro-glints 1-3 px wide, (5) at least three size generations sharp in the same frame, ratio about 1.6.

COMPOSITION: body enters and leaves the frame on at least three sides, so no whole object and no centre. Brightest area about 5% of the frame and off-centre. 50-60% of the frame below 5% luminance. Focus plane runs diagonally through a spiral so the eye travels into depth. Camera drift 0.5-1.5% of frame width per second.

COLOUR: 80% ivory to amber (hue 25-45 degrees), 15% blue-black teal, under 5% iridescent accents. Warm light inside against cool rim outside is the main contrast.

TONE MAP (AgX minimal, log2 range -12.47393 to +4.026069): rows of inset matrix (0.842479,0.078434,0.079224), (0.042328,0.878469,0.079166), (0.042376,0.078434,0.879143). Then x=(log2(v)-min)/(max-min) clamped to 0..1. Curve 15.5x^6 -40.14x^5 +31.96x^4 -6.868x^3 +0.4298x^2 +0.1191x -0.00232. Look: power 1.35 and saturation 1.4 (Punchy; milder 1.3/1.2). Then the outset matrix: rows (1.196879,-0.098021,-0.099030), (-0.052897,1.151903,-0.098961), (-0.052972,-0.098043,1.151074). The output is display-encoded (about gamma 2.2), so do not apply sRGB encoding again. AgX pales amber highlights: use the look, and keep skin exit below about 4.

BLOOM: before tone mapping, 2-4% energy moved into a wide sum of Gaussians (radii 0.3, 1, 4% of width). No threshold.

Cost: Free apart from depth of field, which needs 2-4 times more samples in blurred regions (64 to 256 spp).

Risk: Frontal or even light kills translucency at once. Everything glowing equally looks like a lampshade; the glow needs dark neighbours. Rig numbers are my starting values, not measured from photographs; the principles (diffused light from the side and slightly behind, dark background) are what underwater macro sources describe.

## 6. Film-quality pipeline: samples, fireflies, denoiser, no flicker (read in source)
Clean 4K films from a few hundred samples in which the bright filaments keep their full glow and nothing crawls or boils.

RANDOM NUMBERS: offline, Owen-scrambled Sobol per pixel with a new scramble per frame (recalled). Real time at 1 spp: spatiotemporal blue noise masks (sigma 1.9 on all axes in the paper, toroidal). Do NOT animate a blue-noise texture by adding the golden ratio each frame: the paper shows it damages the spatial spectrum and strobes.

FIREFLIES WITHOUT KILLING GLOW:
(a) Remove causes: broad dim emitters; roughness regularisation alpha=max(alpha,0.2) after the first diffuse or subsurface event; no caustics through the coat.
(b) Clamp only indirect light, per sample, at 10-20 x exposure white. Never clamp light seen directly or the first lumen hit.
(c) For masters, re-weighting (Zirr, Hanika, Dachsbacher 2018): 6 buffers, start 1, base 8. A sample with luminance L lies between lo and hi=8*lo and is split: w_lo = (lo/L - lo/hi)/(1 - lo/hi), w_hi = 1-w_lo. At resolve, per layer: R3 = luminance of current+previous+next layers (3x3 mean) scaled by N/kappa/8^i, R1 = same for the pixel alone. rel = R3 - 1/kappa; if rel >= 0, rel = R1 - 1/kappa. Average rel with a colour-consistency term, clamp 0..1, output += rel*layer. The unbiased image stays available and kappa can be tuned afterwards. The source gives no default for kappa; start with 5-20 and look.

DENOISE: Intel OIDN 2.5.0 or newer, Metal device, HDR on, quality HIGH. Inputs: colour, albedo, normal from the first hit, same pixel filter for all, filter by importance sampling only (no splatting). For this tissue, albedo = surface multiple-scattering albedo (0.91,0.85,0.77); for the coat ignore or add specular albedo. Noisy guides (depth of field makes them noisy): denoise albedo and normal first with their own filters, then colour with cleanAux=true. Denoise coat, subsurface and water as separate layers and add them.

TEMPORAL STABILITY: OIDN states it is not temporally stable. In order of value: (1) object-space cache (recipe 2); (2) at least 128-256 spp before denoising, so relative error is under 5%; (3) after denoising, average 3-5 neighbouring frames along material motion vectors with rejection by normal and depth, weights (0.1,0.2,0.4,0.2,0.1); (4) mix back 15-25% of the undenoised image, which reads as fine film grain and hides leftover smearing.

SVGF/a-trous only for an interactive preview: 5x5 B-spline kernel, edge stops sigma_z=1, sigma_n=128, sigma_l=4 (published values), 4-5 passes with step 1,2,4,8,16, output of pass 1 fed to history (iteration count and temporal alpha about 0.2 are recalled).

OUTPUT: accumulate in 32-bit float, store 16-bit half linear, encode ProRes 4444 or HEVC 10-bit through AVFoundation. Dither 1 LSB before quantising: dark gradients band otherwise.

Cost: Re-weighting: 6 RGB buffers, 4K about 0.6-0.8 GB in float. OIDN timing on M5 Ultra not found: measure. Shared Metal buffers avoid copies.

Risk: OIDN before 2.5.0 produced corrupted output on M5 Pro/Max with Metal (release notes); the Ultra was not named, so test on a known image. Denoising a low-sample random walk gives a waxy smear that destroys the fine detail the project depends on.

## 7. Real-time tier: traced single scattering plus diffusion, with MetalFX denoising (read in source)
A live, navigable version that keeps the look of the films. A published measurement shows the scale: accurate zero and single scattering at 1080p on 13.7 million triangles in 2.4 ms on an RTX 5090.

From the SIGGRAPH 2025 'Advances' course: trace zero and single scattering exactly, and use a diffusion profile for the higher orders only. Their setup: 4 ray casts + 2 shadow rays per subsurface vertex. When curvature is comparable to the mean free path, the first two orders carry much of the detail. Add only the MULTIPLE-scattering part of the diffusion profile: the Burley profile already includes single scattering, and adding both over-brightens and oversaturates.

Preferred variant here: replace the diffusion profile with the object-space cache of recipe 2, because a flat-surface profile is wrong for thin lit-from-inside walls.

Per pixel at 1920x1080 internal: 1 camera ray, 1 coat reflection ray, 1 coat shadow ray, 1 refracted ray with one scatter point plus shadow ray, 1 equiangular water sample plus shadow ray = 7 rays, 14.5 M rays per frame.

MetalFX (MTLFXTemporalDenoisedScaler, macOS 26+) to 3840x2160: required are colour, depth, motion, world-space normals (signed format), diffuse albedo, specular albedo (with Fresnel), linear roughness; optional specular hit distance, denoise strength mask, transparency overlay, reactive mask, exposure. Set worldToViewMatrix, viewToClipMatrix, jitter and shouldResetHistory on cuts. All guide images must be noise-free, so draw them with a pinhole camera and apply depth of field after upscaling as a gather blur. Put the already clean cached glow in the diffuse signal; add water glow afterwards. Query supportedInputContentMaxScale for the device.

Cost: 14.5 M rays per frame: 5-15 ms at the assumed 1-3 G rays/s, plus MetalFX (not measured). For context, reports put the 80-core M5 Ultra near 15,300 points in Blender Open Data against about 16,100 for the RTX 5090, so similar order of performance is plausible but not proven for hardware ray traversal. Refitting or rebuilding the acceleration structure of a growing mesh may cost more than the rays: split the body into chunks and rebuild only the growing ones.

Risk: MetalFX guidance says nothing about subsurface or volumes, so smearing on glowing skin is likely until tested. Post-process depth of field breaks at silhouettes of fine tips.

## Traps
- OIDN older than 2.5.0 gives corrupted output on Apple M5 Pro/Max through Metal (fixed in 2.5.0 according to the release notes). Use 2.5.1 and check a known image on the Ultra.
- OIDN says of itself that it is not temporally stable. Frame-by-frame denoising of a noisy random walk will boil. Fix the cause with an object-space cache and enough samples, not with a stronger denoiser.
- A constant mean free path in an endless zoom: small generations turn to glass, large ones to marble. Tie it to local wall thickness.
- Solid thick bodies with a lamp in the middle: at 16 mfp only 18% of red and under 1% of blue escapes, after 250-350 scatter events (my Monte Carlo). Use cavities and thin walls.
- Tiny very bright lights inside tissue are the main firefly source. Clamping them then removes exactly the glow you wanted. Use large, dim emitters or volumetric emission collected at every collision.
- Albedo inversion formulas assume index-matched, semi-infinite tissue with diffuse entry. Adding a real 1.4 index boundary on exit darkens it (red albedo 0.91 fell to 0.82 in my test) and changes hue. Choose one convention.
- Do not mix the two inversions: the older Chiang/Burley fit rescales the mean free path by s(A), the newer d'Eon form in Cycles does not.
- Dwivedi guiding along the entry normal can fail for thin geometry with strong backlight, which is our case (Meng, Hanika, Dachsbacher 2016, abstract only read). Leave it out at first, or always combine it with classic sampling by MIS.
- Burley diffusion plus explicit single scattering counts single scattering twice and looks oversaturated.
- Golden-ratio animation of blue-noise textures looks thematically fitting but damages the noise spectrum and strobes. Keep the golden ratio in the growth law, not in the sampler.
- Next-event estimation towards a lamp inside the body is always blocked by the skin. Haze glow must sample the glowing skin as the light.
- Physically correct wet tissue under water has almost no reflection (1.38 against 1.33), so no glints and no iridescence. Render as if in air.
- Thin films thicker than about 700 nm, or thickness driven by random noise, look like petrol. A film index of 1.33 on tissue in air is nearly invisible.
- AgX makes hot amber pale. Without the Punchy look the picture becomes beige. ACES-type fits push amber towards saturated orange and clip (recalled).
- AgX output is already display-encoded; applying sRGB encoding again washes it out.
- MetalFX needs noise-free guide images. Depth of field traced through the lens makes normals and albedo noisy and breaks it.
- The usual coral figure is 10 per cm = 1 per mm reduced scattering, with absorption 1.8 per cm at 636 nm in brown algae-filled tissue. A search summary converted this to 100 per mm, which is wrong. Real coral tissue is also far too absorbing for glow (0.2% escapes through 8 mm); use the wax numbers instead.
- Even glow everywhere, frontal light and an object fully inside the frame are what make such images look like a lampshade or a product render.
- My rays-per-second figures are assumptions. Measure short-ray throughput on the real mesh in the first hour, because every time estimate here scales with it.

## Sources
- READ (code, through a page-summarising tool): Blender Cycles random-walk subsurface, current main - https://raw.githubusercontent.com/blender/blender/main/intern/cycles/kernel/integrator/subsurface_random_walk.h
- READ: Blender Cycles 2.93 with the Chiang/Burley fit - https://raw.githubusercontent.com/blender/blender/v2.93.0/intern/cycles/kernel/kernel_subsurface.h
- READ: Cycles types.h (256 maximum walk bounces) - https://raw.githubusercontent.com/blender/blender/main/intern/cycles/kernel/types.h
- READ (text extracted from PDF, equations 5-9 and practical advice): Kulla and Fajardo 2012 - https://fpsunflower.github.io/ckulla/data/egsr_2012_volume_paper.pdf
- READ: Belcour and Barla 2017 author slides - https://belcour.github.io/blog/slides/2017-brdf-thin-film/slides.html
- READ: Khronos glTF sample renderer iridescence shader - https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Renderer/main/source/Renderer/shaders/iridescence.glsl
- READ IN PART (PDF text): SIGGRAPH 2025 Advances course on real-time subsurface scattering - https://www.advances.realtimerendering.com/s2025/content/sss-siggraph-2025-advances-published.pdf
- READ IN PART (PDF text): Scalar Spatiotemporal Blue Noise Masks - https://arxiv.org/pdf/2112.09629
- READ: Re-weighting Firefly Samples project page and code - https://cg.ivd.kit.edu/rwmc.php , https://cg.ivd.kit.edu/publications/2018/rwmc/tool/split.cpp , https://cg.ivd.kit.edu/publications/2018/rwmc/tool/reweight.fs
- READ: Open Image Denoise README and releases - https://raw.githubusercontent.com/RenderKit/oidn/master/README.md , https://github.com/RenderKit/oidn/releases
- READ: Apple WWDC25 session 211 and MetalFX denoised scaler reference - https://developer.apple.com/videos/play/wwdc2025/211/ , https://developer.apple.com/documentation/metalfx/mtlfxtemporaldenoisedscalerbase.md
- READ: AgX constants with looks - https://gist.github.com/Sam-Izdat/c1f7ea42a778a10754f1aa167ebf7f35
- READ: pbrt-v4 measured media table (marble, milk, skin; used only as a sanity check) - https://raw.githubusercontent.com/mmp/pbrt-v4/master/src/pbrt/media.cpp
- READ: Wangpraseurt et al. 2016 coral optics - https://www.frontiersin.org/articles/10.3389/fpls.2016.01404/full
- READ (PDF text): Kinsman 2014, two-detector SEM colouring workflow - https://s3.cad.rit.edu/cadgallery_production/storage/media/uploads/projects/1195/documents/213/ted-kinsman-colour-sem-images.pdf
- READ: jellyfish photography guide and macro background article - https://www.naturettl.com/?p=28560 , https://world.dan.org/alert-diver/article/beyond-black/
- SEARCH SUMMARY ONLY: Meng, Hanika, Dachsbacher 2016 - https://diglib.eg.org/handle/10.1111/cgf12947
- SEARCH SUMMARY ONLY: SVGF edge-stop values from a related patent - https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/10600167
- SEARCH SUMMARY ONLY: diffused flash placed to the side and slightly behind polyps - https://reefs.com/they-call-em-sun-corals/
- SEARCH SUMMARY ONLY: M5 Ultra Blender scores - https://notebookcheck.net/m5-ultra-vs-rtx-5090-80-core-m5-ultra-gpu-crushes-rtx-5080-trails-5090-by-less-than-5.1404951.0.html
- NOT READ (file too large to fetch): Chiang, Kutz, Burley 2016; its fit was taken from the Cycles 2.93 code - https://media.disneyanimation.com/uploads/production/publication_asset/153/asset/siggraph2016SSS.pdf
- COMPUTED HERE on the CPU: slab Monte Carlo for wall thickness against colour and step count; spectral thin-film reflectance table using recalled analytic colour-matching fits; both inversion formulas evaluated and agreeing with the Monte Carlo at high albedo
- RECALLED, not checked: Owen-scrambled Sobol advice, SVGF pass count and temporal alpha, visible-normal GGX sampling, roughness regularisation, ACES behaviour, older film use of subsurface point caches