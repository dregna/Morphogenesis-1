# Morphogenesis v1 Implementation Plan

**Goal:** A native macOS artwork: a deterministic, perpetually developing Fibonacci / golden-spiral organism, rendered in real time on an AMD Radeon Pro 5300 and explored by an autonomous camera.

**Architecture:** SwiftPM package. `MorphoCore` (pure Swift simulation, no Metal/AppKit) owns all biology. `MorphoCamera` (pure Swift) observes read-only. `MorphoRender` (Metal) expands centreline nodes into surfaces on the GPU, so growth only uploads changed nodes. `Morphogenesis` is the AppKit app; `morpho-tool` is the headless CLI (stills, benchmarks, soak).

**Tech stack:** Swift 6.3 toolchain in Swift 5 language mode (`swift-tools-version:5.9`), Metal, AppKit, AVFoundation, Swift Testing. No third-party dependencies.

**Spec:** `docs/SPEC.md` (verbatim; the binding authority). References: `docs/reference/ref-1.jpg` … `ref-6.jpg`.

## Global Constraints

- Platform `.macOS(.v13)`; must run on Intel x86_64 + AMD Radeon Pro 5300 (4 GB VRAM, discrete, non-unified memory) and stay source-compatible with Apple Silicon. No Apple-GPU-only features (no tile shaders, imageblocks, memoryless textures, ray tracing).
- Shaders are `.metal` source files copied as SwiftPM resources (`.copy("Shaders")`) and compiled at runtime with `makeLibrary(source:)`. Never depend on the offline `metal` compiler.
- PHI = 1.618033988749895; GOLDEN_ANGLE = 360/PHI² ≈ 137.507764°; spiral b = 2·ln(PHI)/π; r(θ) = a·PHI^(2θ/π).
- Initial thresholds 5, 8, 13, 21, 34, 55, 89, 144, 233, … generated dynamically.
- Simulation is Double precision, fixed timestep, seeded. Separate RNG streams: growth, environment, camera, decoration. Never use `Dictionary`/`Set` iteration order, `Date`, `hashValue` or system randomness in biology.
- Rendering, camera, quality and frame rate never influence `Organism` state.
- Branch creation never terminates a parent. No global reset, no scripted final form, no looped animation, no whole-body sway.
- Observer presentation has zero overlays.
- The project path contains spaces: quote every path in scripts.
- No placeholder features; nothing unimplemented may be described as working. Measured numbers only.
- Any single command should finish in about a minute. Run slow independent suites in parallel (`swift build` once, then `swift test --skip-build --filter X`). Mark long soaks as CLI commands, not unit tests. Do not run GPU benchmarks in parallel with anything.
- Only Command Line Tools are installed (no Xcode, no XCTest). Tests use Swift Testing (`import Testing`, `@Test`, `#expect`). `scripts/test.sh` (created in Task 1) wraps `swift test` in release mode with the needed flags: `-Xswiftc -enable-testing`, and when `Testing.framework` is only in `/Library/Developer/CommandLineTools/Library/Developer/Frameworks` (F): `-Xswiftc -F -Xswiftc $F -Xlinker -F -Xlinker $F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/usr/lib`. Extra arguments pass through. Always run tests through it; use a separate `--scratch-path .build/tests` so app builds stay cached.
- Commits end with: `Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>`. Never push. Only stop processes you started, by PID.
- Do not write personal information into files.

## What the references require (binding art direction)

- ref-1 (macro): a trunk is a bundle of flowing longitudinal strands that sweep into each child; oval pores between strands reveal an amber interior; children leave through very wide flared bases (fillet about one parent radius); tips curl inward like fern fiddleheads; tips carry radial sprays of hair-fine translucent filaments ending in tiny light points; beaded wet highlights; shallow focus with round bokeh.
- ref-2 (whole body): few massive sweeping limbs, strong thickness hierarchy, lattice/net relief on old surface, self-similar curled fans at the margins, gold points at growth tips, a few warm glows inside the body, large negative space, deep blue-black teal haze.
- ref-3/4 (gallery wall): Voronoi lace membranes between limbs with thick cell walls and open cells; big oval openings; ruffled scalloped fan edges; bud clusters; amber depth behind ivory foreground; organism runs past the frame.
- ref-5 (made from our own render; main target for Tasks 7, 8 and 12): limbs woven from fine ivory strands that run along them, cross at shallow angles and flow over the joints, with lens-shaped pores showing amber, wide on old thick limbs; matt and fibrous, loose hairs with a thin cool rim. Smoky half-transparent film carried by a few strong curved ribs, turning to rounded cellular lace toward a thick, scalloped, glowing amber edge; threads leave its points and curl. A growing tip carries a glowing knot, a spray of branching hairs with tiny cyan points, and goes on as a long thin curl. Deep teal-black background, soft far limbs.
- ref-6 (inspiration only: take up its qualities, never its composition; the simulation keeps its own forms, proportions and identity): strands of uneven thickness that gather, part and rejoin; few separate embers deep between parted strands; soft near shapes, sharp middle, far limbs in teal haze; clear film in soft folds with a faint pearl sheen and thin bright rim, older film worn to open lattice; fine hanging threads and feathery sprays with small cyan points.
- Overarching direction for all remaining tasks: docs/ART-DIRECTION.md. Recursive intricacy, iridescence, layers and depth from the organism's own mathematics and light; strong restraint in colour; no effects on the picture.
- Palette: ivory/champagne/amber per SPEC §11 dominate the organism; background charcoal to deep teal-black; new growth gets a restrained cool pearlescent rim. All are config values.

## Design rulings

1. **Developmental units.** Branch scale σ (child σ = parent σ/PHI, softened and floored) multiplies its threshold unit *and* velocity. Physical threshold = F_n · baseUnit · genome.thresholdScale · σ. Clocks therefore advance at equal developmental rate and SPEC §05's worked example holds exactly while proportions shrink by PHI. "Reference law" config (σ ratio 1, no mutation, no energy limit, no steering) reproduces it in physical units too.
2. **Arc length.** For a log spiral, curvature is κ(s') = 1/(b·s') with s' the arc length from the pole. Branches integrate κ = 1/(b·(s0+s)) on a fixed arc-length lattice, so length is exact by construction and independent of dt.
3. **Finite sections.** Opening sections end when curvature radius exceeds a σ-relative cap; the next section restarts tight, curvature-blended, with a rotated winding plane. A branch losing vigour enters a *closing* section κ = 1/(b·(S−s+ε)) of 1–2 turns: the fiddlehead. It then goes dormant; renewed vigour produces a new growth centre on its shoulder.
4. **Extinction and extent.** Transport cost rises with path distance from the root, bounding extent; collapse of old limbs frees energy; mature tissue opens new growth centres.
5. **Seamless junctions.** Parent and child surface vertices near an attachment are both projected onto the same smooth-minimum implicit surface, with normals from its gradient.

---

## Task 1: Package and mathematical foundation

**Files:** `Package.swift`; `scripts/test.sh`; `Sources/MorphoCore/{Constants,SimConfig,RandomStream,FibonacciClock,GoldenSpiral,Frame}.swift`; stub `main.swift` for `Sources/Morphogenesis` and `Sources/morpho-tool`; stub source for `MorphoRender`, `MorphoCamera`; `Tests/MorphoCoreTests/*`.

**Interfaces produced:**
- `enum Golden { static let phi, goldenAngle /*rad*/, spiralB: Double }`; `enum Fibonacci { static func value(_ n: Int) -> Double }` dynamic, exact while < 2^53.
- `struct RandomStream: Codable, Equatable` (xoshiro256** seeded by splitmix64): `init(seed: UInt64, label: String)` with a stable FNV hash of the label, `mutating next() -> UInt64`, `unit()`, `range(_:_:)`, `gaussian()` (no cached second value).
- `struct FibonacciClock: Codable, Equatable { unit: Double; previousThreshold; nextThreshold; eventCount; mutating func crossings(from: Double, to: Double) -> [Crossing] }`, `Crossing { ordinal: Int, length: Double }`, half-open (from, to], ascending, never repeated or skipped even over huge jumps.
- `struct GoldenSpiral { a: Double; radius(theta:), point(theta:), arcLength(theta:) , theta(arcLength:), curvature(arcLength:) }`.
- `struct Frame: Codable, Equatable { tangent, normal, binormal: SIMD3<Double> }` with `advanced(curvature:torsion:ds:)` returning displacement + frame using exact constant-curvature arc (Rodrigues), re-orthonormalised, and `rolled(by:)`, `transported(to tangent:)`.
- `struct SimConfig: Codable` holding every tunable of SPEC §26 that affects biology, with `static let standard`, `static let referenceLaw`; JSON load/save. Later tasks add fields with defaults; decoding must tolerate missing keys.

**Tests:** constants to 1e-12; Fibonacci dynamic; RNG reproducibility, stream independence, Codable round trip; clock with one huge step equals many tiny steps; radius × PHI per quarter turn to 1e-12; numeric arc length vs analytic; integrating `Frame` with κ(s) reproduces the analytic spiral within 1e-3 relative error at ds=0.01; frame stays orthonormal after 100k steps; no flips.

- [ ] Write failing tests, implement, pass, commit.

## Task 2: Recursive growth in three dimensions

**Files:** `Sources/MorphoCore/{Branch,Organism,Trajectory}.swift`; tests `GrowthLawTests`, `TrajectoryTests`.

**Interfaces produced:**
- `typealias BranchID = Int` (persistent, monotonic). `struct Node { position: SIMD3<Double>; frame: Frame; s: Double; radius: Double; birth: Double }`.
- `final class Branch`: all fields of SPEC §05 "Each branch maintains"; plus `scale`, `nodes`, `attachS`, `attachNode`, `childOrdinal`, `lineage`, `bornAt`, `pathDistanceAtBase`; `func sample(at s: Double) -> Node` (consistent with the integrated curve, including the partial tip).
- `final class Organism { init(seed: UInt64, config: SimConfig); private(set) var time: Double; tick: Int; func step(); func advance(ticks: Int); branches in ascending-ID order; branch(id:); let/var root; func stateDigest() -> UInt64 }`. The digest covers all biological state by exact bit patterns.
- Change tracking for the renderer: every branch has `revision: Int` incremented whenever geometry or attributes change, and `Organism.changedBranches(since revision: Int) -> [BranchID]`.

**Behaviour:** trajectory integrated on a fixed ds lattice (ds proportional to σ) so geometry is independent of dt. A crossing at arc length T spawns the child at `sample(at: T).position` exactly, at birth time interpolated inside the step; the child then uses the remaining part of that step, recursively and chronologically across all branches. Child azimuth advances by the golden angle around the parent's parallel-transported tangent frame; departure angle, winding sense, torsion and small deviations come from config until Task 3 supplies the genome. Opening sections per ruling 3 with torsion so that growth is truly three-dimensional.

**Tests:** SPEC §05 example verbatim under `.referenceLaw` (lengths at parent 5/8/13/21, child counts, grandchildren); identical event lists for dt, dt/2, dt·16 under `.referenceLaw`; child origin equals parent sample to 1e-9; consecutive azimuth differences equal the golden angle to 1e-9 under `.referenceLaw`; parent grows after every birth; no duplicate/skipped ordinals across all branches; growth spans three dimensions (smallest PCA extent > 15% of the largest); tangent continuity; same seed gives the same digest, a different seed differs.

- [ ] TDD, commit.

## Task 3: Living biology

**Files:** `Sources/MorphoCore/{Genome,SpatialHash,Environment,Energy,Steering,Structure,Lifecycle,Events}.swift`, integrate in `Organism`; tests `GenomeTests`, `BiologyTests`, `LongevityTests`.

**Interfaces produced:**
- `struct Genome: Codable` with the 20 traits of SPEC §15 in order, bounded ranges in one table (`Trait.allCases`, `range`), `inherited(using:&RandomStream, intensity:) -> (Genome, [Mutation])`.
- `enum LifeState: UInt8, Codable, CaseIterable` with the ten states of SPEC §18.
- `struct SpatialHash` over branch nodes (insert/remove/query radius, deterministic result order), `Organism.nearestSurface(to: SIMD3<Double>, within: Double) -> (distance: Double, branch: BranchID)?` for the camera.
- `struct Environment` with a slow, seeded, spatially varying renewable resource field advected over time; reads and depletion are local.
- `struct BioEvent: Codable { id: String /* "BRANCH-000184" */, kind, time, branch, position, magnitude }`; `Organism.events` bounded ring plus total per-kind counters. Kinds include branch, mutation, regeneration, collapse, lineage, dormancy, awakening, fusion, membrane.
- `struct OrganismStats` giving all biological counters of SPEC §27 and the five populations of SPEC §30, cheap to compute.
- Per-branch `glow: Double`, `pulsePhase: Double`, `pulseVelocity: Double`, `energy`, `vigor`, `damage`, `porosity`, `decay` for rendering.
- Archive: retired branches become compact `ArchivedBranch` records emitted through a drainable queue; ancestry of any living branch remains traceable.

**Behaviour:** energy equation of SPEC §17 with tree transport; steering per SPEC §13 as a normalised weighted score over candidate directions, bend-rate limited so the spiral dominates; radius by a pipe model (r^n = tip^n + Σ supported) including age, load and energy flow, growing gradually and monotonically while alive, tapering continuously to a fine tip, with trunk radius at trunk length 89 around 5–7 units and strong visible hierarchy; closing fiddlehead sections (ruling 3); lifecycle with overlapping dormancy, senescence, death, decay that thins and withdraws gradually leaving a scar; limb collapse; regeneration from mature tissue using current conditions; fusion under 1% of branches; budgets `maxLiving`, `maxActiveTips`, `maxRetained` in config that throttle by competition for energy and never permanently halt births; differential growth with regional episodes.

**Tests:** trait bounds after 10k generations; mutations persist down lineages; energy never NaN/negative and total stays bounded; crowded branches steer away; radius taper monotone and trunk mass increases with time; population stabilises within budget; after stabilisation births continue in every later window and deaths occur; permanent extinction impossible (kill every tip, life returns); determinism digest over a long run; stepping 10k branches measured and reported. Keep each suite under about 60 s in release (`swift test -c release` where useful with `-Xswiftc -enable-testing`).

- [ ] TDD, commit. Report a table of population / births / deaths / extent / trunk radius against sim age.

## Task 4: Membranes

**Files:** `Sources/MorphoCore/Membrane.swift` (split if > 400 lines); tests `MembraneTests`.

**Interfaces produced:** `struct Membrane: Codable { id: Int; kind: .web | .frill; branchA, branchB: BranchID; rangeA, rangeB: (start, end) arc lengths; tension, thickness, perforation, ruffle, age, vitality, tear, energy: Double; seed: UInt32; revision: Int }`; `Organism.membranes` in ID order; `Organism.changedMembranes(since:)`.

**Behaviour:** `web` stretches in the crotch between parent and child or between neighbouring siblings/relatives; `frill` is a fan with one free ruffled scalloped edge across sibling tips, bounded by one branch's outer edge. Formation score uses all eight factors of SPEC §09; selective (most neighbour pairs never connect; count capped in config); extends as branches grow; thickens, perforates, tears, decays, regenerates; steers nearby growth as an obstacle; edges always lie on their branches. Membrane energy cost enters the economy.

**Tests:** boundary points coincide with branch samples; bounded count; selectivity; full life cycle observed in a long run; determinism; removing membranes when an attached branch retires.

- [ ] TDD, commit.

## Task 4B: Fans

**Why:** SPEC §09 calls membranes "a critical visual requirement based on the attached reference image". In ref-3 and ref-4 the picture is dominated by broad flaring sheets that are rooted along one limb or limb end and have a free, ruffled, scalloped margin. A membrane between two branches cannot make them (measured in Task 4). This task adds them as a third form of membranous tissue. Simulation only: Task 8 draws them.

**Files:** `Sources/MorphoCore/Fan.swift` (split into Formation/Life if it grows past about 300 lines); tests `FanTests`. Extract what fans share with `MembraneLife`/`MembraneFormation` rather than copying it; two-branch membranes must behave exactly as before when fans are switched off.

**Interfaces produced:** `struct Fan: Codable, Equatable, Identifiable` with a persistent never reused `id`, `branch: BranchID`, `root: Membrane.ArcRange` on that branch, a small fixed number of ribs, each with its reach (world units) and everything needed to compute its direction, plus `size, tension, thickness, perforation, ruffle, age, vitality, tear, energy, seed, revision`; `func point(along u: Double, out v: Double, on branch: Branch) -> SIMD3<Double>` giving the resting mid-surface, v = 0 on the branch centreline, v = 1 on the free margin; `Organism.fans` in ID order; `Organism.changedFans(since:)`; `Stats.fans`; events in the existing log with persistent identifiers.

**Behaviour**
1. **Root.** On one limb, along its outer stretch, its end, or the wide part of its closing spiral, on the outer (convex) side of the bend. A limb end can so open out into a sheet, as in the references.
2. **Form.** Follows from the laws already there: ribs leave the limb along its local frame, turned progressively from near the tangent to outward, with golden-spiral curvature, so that the sheet flares like a shell or a ginkgo leaf. Successive ribs differ by local conditions; no fixed template, no mirrored copies. Ribs never cross.
3. **Growth.** From nothing at the root outward, at finite pace, unevenly (differential growth). The margin grows faster than the root; the surplus length is what `ruffle` measures. A rib slows and stops at obstacles, so a fan fills available space instead of passing through limbs.
4. **Scale.** By limb thickness, at several scales: a great fan reaches 3 to 8 radii of its limb. Fans on limbs of generation 0 to 3 must be broad enough to read in the whole-body silhouette. Aim, on average after 1,000 s: 5 to 15 great fans on seeds 1 to 4, with large openings left and limbs still readable. Aims are measured and reported, never forced.
5. **Selectivity and inheritance.** Formation weighs the eight factors of SPEC §09 as far as they apply to one limb (state how "proximity" and "shared ancestry" are read here) and the inherited membrane tendency. Bounded count in config. `membraneDensity` = 0 prevents fans too; a config value of its own switches off fans alone.
6. **Life.** Thickens, perforates with age and hunger, tears, heals, decays, may regrow in a different form. Fades when its limb dies or withdraws, never vanishes at once. Every attribute changes gradually.
7. **Economy.** Growth and upkeep are paid by the limb, in the same accounts or accounts of the same kind; energy conservation is tested. Recursive growth stays dominant (SPEC §05, §35): report living branches, tips and fibonacci milestones with and without fans.
8. **Space.** Fans are obstacles for later growth, through the existing `veil`. Balls are a pure function of saved, digested state, bounded in number per fan.
9. **Determinism.** Fixed order, seeded, no dependence on observers; everything that influences later life is Codable and in the digest.

**Tests:** root points lie on the branch; ribs do not cross and the sheet does not fold through itself; growth, attributes and loss are gradual; obstacles stop ribs; conservation; bounded count and selectivity; full life cycle over several seeds; rebuilding the obstacle balls mid-life changes nothing afterwards; determinism; Codable round trip; two-branch membranes unchanged with fans off (digest compared with the base commit); pooled over at least four seeds, great limbs bear great fans.

- [ ] TDD, commit.

## Task 5: Persistence

**Files:** `Sources/MorphoCore/{SaveFile,SaveStore}.swift`; tests `PersistenceTests`.

**Interfaces produced:** `struct SaveFile { static let formatVersion; organism; camera: Data?; render: Data?; meta }` with `encode() -> Data`, `static decode(_:) throws -> SaveFile` (compact binary with magic, version, checksum; compressed via the `Compression` framework); `final class SaveStore { init(directory: URL) }` with atomic manual save, autosave rotation, historical snapshots, `recover()` returning the newest valid file, crash marker, archive append log with bounded size, export/import. Typed errors: corrupt, truncated, newer version, unreadable. `Organism.catchUp(ticks:progress:)` cancellable.

**Tests:** run N, save, load, run M gives the same digest as running N+M straight; corrupted/truncated/newer files throw and never yield a fresh organism; interrupted write leaves the previous save valid; rotation; version-1 fixture still loads.

- [ ] TDD, commit.

## Task 6: Renderer geometry

**Files:** `Sources/MorphoRender/{GPUTypes,NodeStore,SceneBuilder,Culling,Renderer,RenderProfile,Offscreen}.swift`, `Sources/MorphoRender/Shaders/{Common,Tube}.metal`; `morpho-tool still`; tests `RenderTests`.

**Interfaces produced:**
- `final class NodeStore`: pooled, growable GPU node buffer (free-list by branch chunk) with incremental uploads of changed branches only.
- `struct SceneDelta` built off the main thread from an `Organism` by `SceneBuilder`, applied by the renderer; the renderer never touches live `Organism` objects.
- `struct CameraPose { position, forward, up: SIMD3<Double>; fovY; focusDistance; aperture: Double }` lives in `MorphoCamera`.
- `final class Renderer { init(device:); profile: RenderProfile; look: LookConfig; apply(_: SceneDelta); encode(pose:, simTime:, into:); stats: RenderStats }`, `RenderProfile` = development 1280×720 / interactive 1920×1080 / exhibition (configurable to 5120×2880), `Offscreen.render(...) -> CGImage`, tiled when needed.
- `morpho-tool still --seed --age --pose whole|limb|branch|micro|x,y,z,... --profile --out file.png`.

**Behaviour:** tubes expanded in the vertex shader from Catmull-Rom interpolated nodes, instanced per segment, per-LOD draw calls (at most a handful in total); rounded tips; radial and axial subdivision by projected size without cracks or visible popping; frustum culling per branch chunk; junction projection per ruling 5 on both parent and child, with wide flared bases; interpolation of the growing tip between ticks; sub-pixel branches keep minimum width with coverage fade. HDR target, MSAA 4×, depth. Plain clay shading with one light is enough here.

**Tests:** incremental delta equals full rebuild; freed chunks reused, no growth over churn; child base vertices lie inside/on the implicit union; offscreen image non-empty and deterministic; organism digest unchanged by rendering at every profile. **Look at the PNGs yourself** at whole/limb/branch poses and fix seams, cracks, spheres at joints, and abrupt diameter changes before reporting.

- [ ] Implement, inspect images, commit.

## Task 7: Material, light and atmosphere

**Files:** `Shaders/{Noise,Material,Shadow,Post}.metal`, `Sources/MorphoRender/{LookConfig,PostChain,ShadowPass}.swift`, extend Renderer.

**Behaviour:** strand relief following arc length and flowing into children, with no seam at the angular wrap and spatially stable coordinates; oval pores and old-tissue lattice with interior parallax showing amber depth; multiscale detail faded in by projected footprint (no aliasing or popping); age-driven palette from ivory/pearl to denser champagne/bronze; roughness variation, soft wet specular, Fresnel pearlescence, wrap + thickness-based translucency; bioluminescent pulses travelling along path distance using simulated `glow/pulse*` (never synchronised), concentrated at tips, junctions, regeneration; one warm key with a soft-filtered shadow map, cool dim rim, ambient; SSAO; height/distance haze; restrained bloom; depth of field with round bokeh; ACES-like tone map, dithering, slight vignette. `LookConfig` is Codable and covers SPEC §26 material, illumination, atmosphere and surface-detail controls. Per-profile feature toggles.

**Checks:** render whole/limb/branch/micro at several ages, view them beside the four references, and iterate at least three rounds. Report GPU ms per pass at interactive profile.

- [ ] Implement, iterate on images, commit.

## Task 8: Membranes, filaments and buds on the GPU

**Files:** `Shaders/{Membrane,Filament}.metal`, `Sources/MorphoRender/{MembraneStore,FilamentPass}.swift`.

**Behaviour:** membrane grids evaluated in the vertex shader from both parent curves, attached tangentially to tube surfaces, with sag from tension, ruffles growing toward free edges, scalloped frill margins; fragment Voronoi lace with thick rounded cell walls, openings controlled by perforation/tear, vein network, two-sided transmission of the key light and local glow, thickness-lit edges; alpha-to-coverage, no sorting artefacts. Filament sprays at living tips: golden-angle distributed fine curved hairs with tiny bead points, count and length from simulated vigour/state, LOD-faded; bud clusters at mature tips. Everything traces to a branch or membrane; nothing free-floating.

**Checks:** as Task 7, at least three visual rounds; measure cost.

- [ ] Implement, iterate, commit.

## Task 8B: Membranes between limbs (set aside)

Set aside by the user until the organism has been seen through the autonomous camera. Findings, proposals, open questions and the trial patch: docs/MEMBRANES.md. To be raised again after Tasks 9 and 10. Until then nothing about how webs grow or are drawn changes.

---

## Task 9: Autonomous camera

**Files:** `Sources/MorphoCamera/{CameraPose,WorldView,InterestModel,CameraMemory,ShotGrammar,Director,ManualCamera,TemporalDirector}.swift`; tests `CameraTests`.

**Interfaces produced:** `struct WorldView` (immutable observation snapshot: candidate regions, recent events, bounds, stats, and a collision distance query on copied data); `final class Director { init(seed:); update(world:, dt:) -> CameraPose; behaviour; targetDescription; selectionReason; state: Codable }`; `TemporalDirector.rate(for:mode:)` per SPEC §23 with gradual transitions; `ManualCamera` orbit/fly/zoom.

**Behaviour:** SPEC §20–22 in full: behaviours A–I as a weighted grammar with memory, interest score with recency penalty and rediscovery, critically damped motion with linear/angular velocity and acceleration limits scaled by observation distance, collision clearance, roll control, damped focus, occasional long interior stays, occasional 90–240° relocations, whole-body views after morphological change. Handover between manual and automatic is continuous.

**Tests:** over a simulated hour (accelerated): velocity/acceleration/angular limits hold, never inside geometry, no pose discontinuity, every behaviour occurs, no single lineage dominates, no repeating order, distance range spans micro to whole; running the camera leaves the organism digest unchanged; same seed gives the same path; state round-trips.

- [ ] TDD, render a contact sheet of poses from the director's path and look at it for composition, commit.

## Task 10: The application

**Files:** `Sources/Morphogenesis/{main,AppDelegate,ArtView,SimulationRunner,ControlPanel,ResearchOverlay,Shortcuts,Capture,VideoRecorder,AppSettings}.swift`; `scripts/build-app.sh`; `Morphogenesis.command`.

**Behaviour:** Observer / Research / Manual modes; all SPEC §26 controls and shortcuts; hidden panel; Genesis and Continuum start (Continuum default, progress shown as darkness fading in, not UI); Real-time and Cinematic time; simulation on a background queue with fixed ticks and a catch-up cap, render interpolation; dynamic resolution holding the frame target; every SPEC §27 diagnostic plus event log and ancestry trace; autosave, recovery, snapshots, export/import, optional catch-up; a new seed first snapshots the current organism and asks for confirmation; load failure shows an error and keeps the running organism; PNG capture up to 5K+ tiled; HEVC/H.264 video export through AVFoundation, realtime and offline; full screen, cursor hiding, display-sleep prevention, multi-display. `--mode --seed --windowed --profile --autotest <seconds>` launch arguments; `--autotest` runs, exercises modes and save/load, writes a report and a capture, and exits non-zero on failure.

**Checks:** run the autotest; view captures.

- [ ] Implement, run, commit.

## Task 11: Benchmarks, soak and optimisation

**Files:** `Sources/morpho-tool/{Benchmark,Soak}.swift`, `docs/BENCHMARKS.md`, `docs/bench/*.json`.

**Behaviour:** SPEC §32 tests 01–05 with every listed metric, at development and interactive profiles, measured on this machine with GPU timestamps; populations of 100/1k/5k/10k *structures from genuine development* where reachable, otherwise by raised budgets. Soak is accelerated simulated time, reporting memory, population, births and deaths over time. Find the top bottlenecks, optimise, re-measure, record before/after. Target: interactive profile at 30 FPS or better on a mature organism. Default budgets are set from the measurements.

- [ ] Implement, measure, optimise, commit.

## Task 12: Exhibition refinement

**Files:** any shader, `LookConfig`, `SimConfig`, director tuning.

**Behaviour:** score current output against the four references on the eleven SPEC §34 visual criteria, list the largest differences, fix, repeat, at least four rounds, without breaking any test or the frame budget. Prioritise: massive sweeping limbs and hierarchy; wide flared strand-flow junctions; curled fan margins; lace membranes with large oval openings; amber depth; negative space. Record rounds with images in `docs/VISUAL-REVIEW.md`, including what still falls short, honestly.

- [ ] Iterate, commit.

## Task 13: Documentation and acceptance

**Files:** `README.md`, `docs/{MATHEMATICS,ARCHITECTURE,PROJECT,CONTROLS,LIMITATIONS}.md`, `scripts/validate.sh`.

**Behaviour:** install, launch, controls, maths, architecture, persistent project document (laws, decisions, completed work, outstanding issues, next steps, continuation instructions), known limitations, Apple Silicon upgrade path. `docs/PROJECT.md` contains a table mapping every SPEC §34 test and §37 directive to the test or evidence that verifies it; gaps are named as gaps. `validate.sh` runs all automated checks with independent parts in parallel.

- [ ] Write, run `validate.sh`, commit.
