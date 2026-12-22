# Morphogenesis: Master Development Specification v1.0 (verbatim)

```text
MORPHOGENESIS
Persistent Generative Lifeform
Master Development Specification v1.0
============================================================

PROJECT TYPE:
Real-time, procedurally generated, continuously evolving
three-dimensional mathematical organism and digital art
installation.

ROLE:

Act as a senior creative technologist, computational geometry
specialist, generative artist, mathematical simulation
engineer and real-time graphics programmer.

Design, develop, execute, test and refine a complete working
simulation called MORPHOGENESIS.

Read this entire specification before beginning development.

Study the attached visual reference carefully. Its structural
complexity, organic geometry, material characteristics,
illumination, atmosphere and monumental scale represent the
long-term artistic objective.

The gallery, surrounding walls, floor and human observer
are contextual. Develop the living artwork itself.

============================================================
01. PROJECT PHILOSOPHY
============================================================

Morphogenesis is a continuously evolving three-dimensional
organic structure governed by mathematical relationships
found throughout nature.

It exists in a perpetual state of formation.

There is no recognizable beginning, predetermined final
appearance, definitive endpoint, repeating animation or
completed generation.

The visible organism represents a single moment within
an ongoing mathematical and developmental process.

Its appearance emerges through:

- Recursive Fibonacci branching
- Golden-ratio proportions
- Golden-spiral curvature
- Structural development
- Differential growth
- Environmental interaction
- Generational inheritance
- Mutation
- Aging
- Regeneration
- Accumulated developmental history

The organism should appear ancient, unfamiliar, intelligent,
monumental, elegant and alive.

Imagine mathematics becoming physical matter.

The ultimate objective is a continuously operating digital
art installation capable of evolving over months or years.

The viewer should be able to observe it repeatedly and
discover that its architecture has meaningfully changed.

Define the mathematical laws governing its existence.

Allow its physical appearance to emerge independently.

============================================================
02. CURRENT DEVELOPMENT HARDWARE
============================================================

Optimize development for the following computer:

Computer:
2020 Apple iMac
27-inch Retina 5K

Processor:
3.3 GHz 6-Core Intel Core i5

Graphics:
AMD Radeon Pro 5300
4 GB dedicated VRAM

System Memory:
40 GB 2133 MHz DDR4

Operating System:
macOS Tahoe 26.6.2

This is the current development and testing environment.

Do not assume Apple Silicon, CUDA, NVIDIA hardware or
unlimited GPU resources are available.

Prioritize compatibility with Intel macOS and the existing
AMD graphics hardware.

Select appropriate supported graphics APIs and development
technologies based on the available scripting environment.

The application must be capable of operating locally
without requiring cloud-based computation.

Avoid unnecessary computational overhead.

Separate mathematical simulation complexity from graphical
rendering complexity.

Future hardware will include a substantially more powerful
Apple Silicon Mac Studio with 256 GB unified memory.

Design the architecture to support future hardware expansion
without requiring a fundamental rewrite.

============================================================
03. FUNDAMENTAL MATHEMATICAL SYSTEMS
============================================================

The primary mathematical foundations are:

- Fibonacci sequence
- Golden ratio
- Golden angle
- Logarithmic golden spirals
- Recursive geometry
- Fractal self-similarity
- Differential growth
- Three-dimensional vector mathematics
- Spatial competition
- Procedural variation

Core constants:

PHI = (1 + sqrt(5)) / 2

PHI = 1.618033988749895

GOLDEN_ANGLE = 360 / PHI^2

GOLDEN_ANGLE = 137.507764 degrees approximately

FIBONACCI SEQUENCE:

1, 1, 2, 3, 5, 8, 13, 21, 34, 55, 89, 144,
233, 377, 610, 987, 1597...

Generate additional Fibonacci values dynamically as needed.

These mathematical relationships must govern the actual
development of the organism's geometry.

The mathematics should be discoverable through observation
of the organism's structure, proportions and development.

Do not explicitly display mathematical diagrams, numerical
sequences or recognizable Fibonacci illustrations.

============================================================
04. GENESIS
============================================================

The underlying simulation begins with one living seed
containing the original developmental parameters.

The seed initially possesses:

- Unique identifier
- Three-dimensional position
- Orientation
- Growth direction
- Initial energy
- Developmental age
- Genetic parameters
- Fibonacci clock
- Spiral orientation
- Curvature
- Growth velocity
- Initial structural radius
- Lineage identifier

The seed contains no predetermined final geometry.

Its first action is continuous physical growth.

Provide two initialization options:

GENESIS MODE

Begin from the original seed and allow the viewer to
observe the entire developmental process.

CONTINUUM MODE

Advance the simulation deterministically through an initial
developmental period before presentation.

The viewer enters an already evolving organism with no
obvious beginning.

Continuum Mode should eventually become the default
exhibition experience.

============================================================
05. RECURSIVE FIBONACCI BRANCHING
============================================================

THIS IS THE PRIMARY BIOLOGICAL LAW OF MORPHOGENESIS.

Every branch maintains its own independent Fibonacci
developmental sequence.

Branches grow continuously in physical length.

At designated Fibonacci length milestones, new child
branches emerge while the parent branch continues growing.

Initial branching thresholds:

5
8
13
21
34
55
89
144
233
...

Example assuming equal growth velocities:

When the primary branch reaches length 5:

- A child branch emerges.
- The primary branch continues growing.
- The child begins its own independent growth sequence.

When the primary branch reaches length 8:

- Another child emerges.
- The first child has reached length 3.

When the primary branch reaches length 13:

- Another child emerges.
- The first child has reached length 8.
- The second child has reached length 5.
- Those children have begun producing descendants.

When the primary branch reaches length 21:

- Another child emerges.
- The child created at length 13 has reached length 8.
- The child created at length 8 has reached length 13.
- Multiple generations are growing simultaneously.

Every newly created branch begins its own independent
developmental clock.

Every descendant is capable of producing descendants.

Branch creation must never automatically terminate the
parent branch.

Each branch maintains:

- Current physical length
- Previous physical length
- Next Fibonacci threshold
- Previous Fibonacci threshold
- Growth velocity
- Parent identifier
- Child identifiers
- Generation depth
- Local orientation
- Curvature
- Structural radius
- Developmental state
- Energy state
- Inherited genome
- Mutation history

Detect threshold crossings accurately.

If a simulation step crosses multiple Fibonacci thresholds,
process every crossing exactly once in chronological order.

Create each child at the precise corresponding physical
location along its parent's curved trajectory.

The fundamental process is:

GROW
→ REACH FIBONACCI THRESHOLD
→ PRODUCE CHILD
→ PARENT CONTINUES
→ CHILD GROWS INDEPENDENTLY
→ CHILD REACHES ITS OWN THRESHOLD
→ PRODUCE DESCENDANTS
→ CONTINUE INDEFINITELY

All additional biological systems must remain subordinate
to this fundamental growth mechanism.

============================================================
06. GOLDEN-SPIRAL GROWTH
============================================================

THIS IS THE SECOND PRIMARY LAW OF MORPHOGENESIS.

Fibonacci determines when branching occurs.

Golden-spiral geometry determines how the organism
develops through space.

Every branch should follow a continuously curved trajectory
influenced by logarithmic golden-spiral geometry.

Use the mathematical relationship:

r(theta) = a * PHI^(2 * theta / PI)

Where:

r = spiral radius
a = initial spiral radius
theta = angular displacement in radians

Equivalent exponential form:

r(theta) = a * exp(b * theta)

b = 2 * ln(PHI) / PI

The radius increases by PHI for every quarter revolution.

Construct the spiral within a local coordinate system:

x(theta) = r(theta) * cos(theta)

y(theta) = r(theta) * sin(theta)

Transform this local geometry into three-dimensional space
using an independently evolving orientation frame.

Introduce controlled three-dimensional torsion, curvature,
inclination and gradual axis rotation.

Use local translations so that every branch begins exactly
at its physical attachment point.

Maintain tangent continuity wherever practical.

Use arc-length parameterization so Fibonacci milestones
correspond to actual traveled distance along the curve.

Avoid treating angular parameter values as physical length.

Use finite, connected golden-spiral sections where necessary
to prevent uncontrolled radial expansion.

Each child branch inherits:

- Local parent tangent
- Independent spiral orientation
- Initial curvature
- Directional bias
- Proportional scaling
- Inherited variation

Successive child branches should rotate approximately
137.507764 degrees around their parent's local tangent.

Use a stable local orientation frame such as parallel
transport to avoid sudden rotational flips.

Apply small controlled directional deviations.

The accumulated result should produce:

- Sweeping curves
- Nested spiral formations
- Recursive spatial organization
- Organic asymmetry
- Interwoven three-dimensional architecture
- Related structures at multiple scales

Avoid:

- Uniform corkscrews
- Constant-radius helices
- Flat two-dimensional spirals
- Mechanically identical branches
- Excessive mathematical perfection

============================================================
07. GOLDEN-RATIO PROPORTIONS
============================================================

Use the golden ratio as a proportional developmental
influence throughout the organism.

Potential relationships include:

childScale = parentScale / PHI

childRadius = parentRadius / PHI

childCurvatureRadius = parentCurvatureRadius / PHI

childGrowthVelocity = parentGrowthVelocity / PHI

These are initial mathematical tendencies and adjustable
parameters.

Do not apply every reduction rigidly at every generation.

Prevent excessive exponential shrinking that causes
descendants to become invisible or biologically inactive.

Maintain a practical range of physical scales.

Allow local conditions, structural requirements and
developmental history to influence inherited proportions.

The mathematics should remain detectable at multiple scales.

============================================================
08. STRUCTURAL GEOMETRY
============================================================

The organism must possess substantial physical mass.

Its primary structures should appear:

- Solid
- Smooth
- Continuous
- Volumetric
- Tapered
- Sculptural
- Curved
- Organic
- Structurally interconnected

Use suitable computational geometry techniques including:

- Parametric curves
- Cubic splines
- Bezier curves
- Catmull-Rom splines
- Variable-radius surface generation
- Implicit surfaces
- Signed distance fields
- Smooth geometric unions
- Adaptive tessellation
- Procedural surface reconstruction

Select techniques appropriate for the current hardware.

Branches must merge seamlessly into their parent structures.

Avoid visible intersections, disconnected tubes, spherical
junctions, abrupt diameter transitions and obvious seams.

A new branch should appear to emerge from the physical
material of its parent.

Structural thickness must vary continuously along the
branch's length.

Older successful branches progressively accumulate mass.

New exploratory growth remains progressively finer.

Structural radius should respond to:

- Developmental age
- Number of descendants
- Supported biological mass
- Energy transport
- Structural load
- Local growth activity

Establish a recognizable physical hierarchy:

Massive ancestral architecture
→ Primary limbs
→ Secondary branches
→ Tertiary subdivisions
→ Delicate exploratory structures
→ Microscopic filaments

The organism must remain visually coherent when containing
thousands of individual branches.

============================================================
09. ORGANIC MEMBRANES AND SURFACE FORMATION
============================================================

This is a critical visual requirement based on the
attached reference image.

As selected branches develop in proximity to one another,
allow thin organic membranes to emerge between them.

Membranes should develop according to:

- Spatial proximity
- Shared ancestry
- Local curvature
- Structural tension
- Relative growth velocity
- Developmental age
- Energy availability
- Available space

The membranes should resemble:

- Translucent biological tissue
- Stretched organic material
- Porous ivory
- Delicate crystalline formations
- Naturally occurring lace
- Perforated mineral structures

Allow membrane surfaces to:

- Stretch
- Contract
- Fold
- Wrinkle
- Thicken
- Become translucent
- Develop openings
- Tear
- Decay
- Regenerate

Use computational techniques such as:

- Parametric surface patches
- Constrained surface interpolation
- Differential growth
- Procedural displacement
- Cellular noise
- Procedural perforation
- Tension-based deformation
- Adaptive mesh subdivision

Membranes must appear physically connected to the
surrounding branch geometry.

Preserve significant areas of negative space.

Avoid connecting every neighboring structure.

Membrane formation should create regions of extraordinary
visual intricacy while maintaining the readability of the
underlying branches.

============================================================
10. RECURSIVE SURFACE DETAIL
============================================================

Introduce progressively finer structural detail as the
camera approaches the organism.

At distant scales:

- Monumental sweeping architecture
- Broad surfaces
- Large openings
- Major structural relationships

At intermediate scales:

- Secondary branching
- Smaller spiral formations
- Membranes
- Structural ridges
- Cellular openings

At close scales:

- Delicate fibers
- Fine vascular structures
- Microscopic pores
- Translucent tissue
- Subtle crystalline formations
- Emerging growth points

Use multiscale procedural detail.

Where individual microscopic geometry is computationally
expensive, use appropriate shader-based representations.

Surface textures must follow the direction and development
of the underlying geometry.

Detail should remain spatially stable as the camera moves.

Avoid visible texture swimming, sudden geometry changes
and repeating surface patterns.

============================================================
11. MATERIAL AND SURFACE CHARACTERISTICS
============================================================

Use the attached artwork as the primary material reference.

The organism should resemble a sophisticated combination of:

- Ivory
- Porcelain
- Translucent crystal
- Bone
- Mother-of-pearl
- Living biological tissue
- Naturally formed mineral deposits

PRIMARY COLOR PALETTE

Warm ivory
Pearlescent white
Champagne
Pale gold
Deep amber
Burnished bronze
Warm silver
Smoky charcoal
Near-black

INITIAL COLOR REFERENCES

Warm ivory:        #F2E6CA
Pearlescent white: #F8F3E7
Champagne:         #E6CDA2
Pale gold:         #E8B967
Amber:             #D98725
Burnished bronze:  #81502E
Charcoal:          #221D19
Near-black:        #090807

Treat these as adjustable artistic starting values.

Implement physically inspired materials using:

- Variable roughness
- Subtle specular reflection
- Subsurface scattering approximations
- Variable translucency
- Directional surface fibers
- Microscopic pores
- Procedural normal mapping
- Ambient occlusion
- Internal density variation
- Fresnel effects
- Controlled emission

Older structures should become denser, more substantial
and slightly darker.

New growth should appear delicate, pearlescent and
partially translucent.

Membranes should transmit light according to their
thickness and biological state.

Avoid:

- Plastic-looking surfaces
- Excessively metallic geometry
- Artificial neon colors
- Oversaturated lighting
- Uniform material properties
- Generic computer-generated gloss

============================================================
12. INTERNAL BIOLUMINESCENCE
============================================================

Create an internal energy distribution system.

Subtle golden and amber illumination should appear to
travel through the organism's physical structure.

Light should concentrate around:

- Active growth regions
- Newly emerging branches
- Structural junctions
- Developing membranes
- Regenerating tissue
- Regions experiencing increased biological activity

Energy should travel along connected structures.

Introduce gradual energy pulses with varying:

- Velocity
- Intensity
- Frequency
- Duration
- Direction
- Attenuation

Light should diffuse through surrounding translucent tissue.

Some regions may remain dark and dormant while others
experience periods of increased luminosity.

Use restrained:

- Bloom
- Emissive materials
- Light scattering
- Volumetric approximations
- Internal color gradients
- Soft localized illumination

For the current hardware, favor shader-based illumination
over large numbers of individual dynamic light sources.

Avoid synchronized flashing, excessive glowing particles,
random decorative lighting and overwhelming bloom.

The illumination should communicate biological activity
within the organism.

============================================================
13. SPATIAL INTELLIGENCE
============================================================

All biological development must occur freely in XYZ space.

There is no predetermined front, back, top or bottom.

Every active growth region should sense its immediate
three-dimensional environment.

Consider:

- Available spatial volume
- Neighboring branches
- Existing membranes
- Structural density
- Energy gradients
- Obstacles
- Dead structures
- Competing growth
- Local curvature

Evaluate candidate growth directions using normalized,
weighted factors.

Conceptually:

growthScore =
    inheritedDirection
    + availableSpace
    + energyOpportunity
    + spiralAlignment
    - crowding
    - collisionRisk
    - structuralCost
    + inheritedVariation

The selected direction should preserve the fundamental
golden-spiral tendency while responding to surrounding
conditions.

Allow branches to gradually bend around existing structures.

Avoid frequent self-intersections.

Occasional biological fusion may occur when appropriate,
but branch fusion must remain uncommon.

The dominant structure must remain recursive branching.

============================================================
14. DIFFERENTIAL GROWTH
============================================================

Different regions of the organism should develop at
different velocities.

Local growth rates should respond to:

- Available energy
- Developmental age
- Structural requirements
- Inherited traits
- Local density
- Environmental opportunity
- Damage
- Dormancy
- Regeneration

Introduce periods of:

- Rapid expansion
- Structural consolidation
- Localized dormancy
- Regenerative growth
- Directional exploration
- Gradual restructuring

Avoid uniform global expansion.

The organism should experience periods of relative stillness
followed by meaningful regional development.

All motion should arise from simulation state.

Avoid artificial whole-body oscillations that merely create
the illusion of life.

============================================================
15. DEVELOPMENTAL GENOME
============================================================

Implement an inheritable genome containing at least the
following adjustable developmental parameters:

01. Base growth velocity
02. Branching tendency
03. Fibonacci threshold scale
04. Golden-angle adherence
05. Spiral curvature
06. Spiral orientation
07. Three-dimensional torsion
08. Directional persistence
09. Branch departure angle
10. Structural thickness
11. Tapering coefficient
12. Symmetry tendency
13. Spatial sensitivity
14. Energy collection efficiency
15. Maintenance cost
16. Membrane formation tendency
17. Membrane elasticity
18. Mutation probability
19. Regeneration tendency
20. Biological longevity

The primary mathematical constants remain unchanged.

Genetic variation influences how those constants are
expressed through physical development.

Every new branch inherits its parent's genome.

Small mutations may occur during inheritance.

Examples:

Branch angle +0.4 degrees
Growth velocity -1.2 percent
Structural thickness +2 percent
Curvature +0.8 percent
Membrane formation tendency -1 percent

Keep all mutations within meaningful bounded ranges.

Mutations should persist within descendant lineages.

Allow gradual divergence between different regions of the
same organism.

============================================================
16. SYMMETRY AND ASYMMETRY
============================================================

Early development may exhibit approximate:

- Bilateral symmetry
- Radial symmetry
- Rotational symmetry
- Golden-angle organization

Symmetry should gradually change through:

- Mutation
- Spatial competition
- Unequal resource distribution
- Environmental pressure
- Aging
- Damage
- Differential growth

Allow local regions to retain remarkable mathematical
organization while the overall organism becomes increasingly
asymmetrical.

Avoid perfectly repeated fractal copies.

The organism should possess mathematical coherence without
appearing mechanically manufactured.

============================================================
17. ENERGY AND BIOLOGICAL ECONOMY
============================================================

Growth consumes energy.

Existing structures require maintenance.

Implement a simplified energy economy:

energyNext =
    energyCurrent
    + energyCollected
    + energyReceived
    - energyTransferred
    - growthCost
    - maintenanceCost
    - repairCost

Provide a renewable environmental energy source.

Distribute energy through the connected structure.

Energy availability should influence:

- Growth velocity
- Branch development
- Structural reinforcement
- Membrane formation
- Repair
- Regeneration
- Dormancy
- Survival
- Bioluminescence

Avoid unrestricted exponential growth.

Prevent energy scarcity from permanently freezing the
entire simulation.

Balance the system so continued development is sustainable.

============================================================
18. AGING, DEATH AND REGENERATION
============================================================

Structures may transition through overlapping states:

EMBRYONIC
GROWING
EXPLORATORY
MATURE
STRUCTURAL
DORMANT
SENESCENT
DEAD
DECAYING
REGENERATING

Older structures may gradually:

- Thicken
- Harden
- Darken
- Become porous
- Develop skeletal characteristics
- Lose translucency
- Fracture
- Decay

Dead structures should remain physically consequential
for a meaningful period.

They may:

- Support other structures
- Block growth
- Create openings
- Influence surrounding development
- Release reusable resources
- Leave visible scars

Regeneration should create new growth based on current
spatial and biological conditions.

Avoid restoring previously lost geometry exactly.

The organism must visibly accumulate history.

============================================================
19. CONTINUITY OF LIFE
============================================================

Morphogenesis should support indefinite operation.

Individual branches, regions and generations may expire.

The larger developmental process continues.

Allow mature regions to produce new growth centers
containing inherited genetic information.

Future generations may develop through, around or from
older structures.

Previous developmental episodes should influence future
geometry.

Maintain viable dormant growth centers or inherited seeds
to prevent permanent global extinction.

Do not automatically reset the world.

Do not replace the entire organism with a new model.

Do not use a repeating animation cycle.

The structure should continuously transform through
growth, decay, inheritance and reorganization.

============================================================
20. AUTONOMOUS CAMERA DIRECTOR
============================================================

Create an independent procedural cinematic camera system.

The camera should behave like an autonomous observer
exploring an unfamiliar living environment.

Movement should be:

- Slow
- Deliberate
- Continuous
- Fluid
- Meditative
- Spatially intelligent
- Cinematically composed

The camera must never determine biological development.

Implement the following procedural cinematic sequence.

A. ESTABLISH

Reveal the overall structure.

Move slowly around the organism to communicate depth,
scale, mass and architectural relationships.

B. APPROACH

Identify an interesting developmental region.

Gradually move toward it while changing elevation,
orientation and viewing angle.

C. FOLLOW

Track an actively growing branch.

Leave visual space ahead of the developing structure.

When a branch divides, widen the composition sufficiently
to reveal the emerging child and continuing parent.

D. TRAVERSE

Travel through available openings between existing
structures.

Use foreground, middle-ground and background geometry
to create substantial parallax.

E. OBSERVE

Approach a developmental event such as:

- Fibonacci branching
- Membrane formation
- Mutation
- Regeneration
- Energy transmission
- Structural reinforcement
- Unusual morphological development

Slow the camera and allow the event to unfold.

F. MICROSCOPIC EXPLORATION

Reveal the organism's surface characteristics, pores,
vascular structures, translucency and delicate filaments.

G. REVEAL

Gradually withdraw through multiple scales:

Microscopic detail
→ Filament
→ Branch
→ Limb
→ Regional architecture
→ Entire organism

H. CIRCUMNAVIGATE

Relocate around the organism.

Explore above, below, behind and across previously unseen
orientations.

Occasionally complete a large spatial relocation of
approximately 90 to 240 degrees.

I. DISCOVER

Evaluate the current organism.

Select another meaningful region.

Begin a new cinematic journey.

This sequence is a flexible procedural grammar.

Do not implement it as a rigid repeating playlist.

============================================================
21. CAMERA INTELLIGENCE AND MEMORY
============================================================

Assign potential observation targets an interest score.

Consider:

- Current growth activity
- Structural change
- Developmental novelty
- Mutation
- Rarity
- Energy activity
- Visual composition
- Visibility
- Time since last observation
- Previously unexplored volume

Penalize recently observed regions.

Maintain camera memory containing:

- Last observed time
- Observation count
- Previous viewing direction
- Previous observation scale
- Lineages observed
- Significant events observed
- Structural changes since previous visit

Allow the camera to rediscover previously observed branches
after substantial development.

Occasionally revisit an original small branch that has
become a major structural formation.

Trigger whole-body observations after significant changes
in overall morphology.

Occasionally allow the camera to spend an extended period
inside the organism, temporarily losing all understanding
of its overall dimensions.

Eventually return to an expansive view.

============================================================
22. CAMERA MOVEMENT CONSTRAINTS
============================================================

- No teleportation during normal observation.
- No abrupt cuts.
- No sudden changes in direction.
- No permanent turntable rotation.
- No permanently fixed camera distance.
- No preferred biological front.
- No indefinite tracking of one lineage.
- No clipping through physical geometry.
- No uncontrolled camera roll.
- No abrupt focus transitions.
- No repetitive camera paths.

Use:

- Smooth spline trajectories
- Critically damped motion
- Acceleration limits
- Angular velocity limits
- Collision prediction
- Safe camera clearance
- Gradual depth-of-field transitions
- Continuous target interpolation
- Adaptive near and far clipping planes

Camera velocity should decrease as observation scale
becomes smaller.

Preserve the viewer's sense of physical scale.

============================================================
23. TEMPORAL MAGNIFICATION
============================================================

Separate simulation time from rendering time.

Allow adjustable observation-speed profiles.

Initial examples:

Whole-body development:     5x to 10x
Regional observation:       2x to 4x
Active branching:           1x
Detailed observation:       0.25x to 1x
Rare developmental event:   0.25x

All transitions must be gradual.

Provide two options:

REAL-TIME MODE

The organism evolves at a consistent simulation rate
regardless of camera behavior.

CINEMATIC MODE

Playback speed changes smoothly according to the current
observation scale.

Temporal magnification must preserve the order and
mathematical integrity of biological events.

============================================================
24. LIGHTING AND ATMOSPHERE
============================================================

Create a sophisticated cinematic environment inspired by
the supplied visual reference.

Favor:

- Deep atmospheric darkness
- Warm, soft directional illumination
- Golden internal light
- Subtle volumetric haze
- Delicate rim lighting
- Contact shadows
- Ambient occlusion
- Realistic light attenuation
- Restrained depth of field
- High dynamic range tone mapping
- Subtle atmospheric perspective

Preserve large regions of darkness and negative space.

Use lighting to reveal the physical depth and material
complexity of the organism.

Allow foreground structures to obscure portions of
distant geometry naturally.

The visual atmosphere should feel immersive, mysterious,
quiet and monumental.

The organism should occasionally extend beyond every
boundary of the display.

============================================================
25. VISUAL PRESENTATION
============================================================

The default exhibition presentation must be completely
uninterrupted.

No visible:

- Interface panels
- Statistics
- Numerical labels
- Mathematical equations
- Coordinate axes
- Grid lines
- Wireframes
- Buttons
- Branding
- Watermarks
- Development overlays

The artwork should occupy the full available viewport.

Provide a hidden control system that can be activated
through keyboard shortcuts or an unobtrusive menu.

Implement three operating modes.

OBSERVER MODE

Full-screen artwork with autonomous cinematography.

RESEARCH MODE

Detailed developmental statistics and adjustable parameters.

MANUAL MODE

User-controlled camera exploration, rotation, movement
and zoom.

============================================================
26. USER CONTROLS
============================================================

Provide accessible controls for:

- Pause and resume
- Simulation speed
- Camera speed
- Automatic camera
- Manual camera
- Whole-body framing
- Branching thresholds
- Fibonacci scaling
- Golden-angle variation
- Spiral curvature
- Three-dimensional torsion
- Structural thickness
- Mutation intensity
- Growth velocity
- Membrane density
- Surface detail
- Material properties
- Internal illumination
- Atmospheric density
- Rendering quality
- Random seed
- Save state
- Load state
- High-resolution image capture
- Video export where supported
- Full-screen presentation

Suggested keyboard shortcuts:

SPACE       Pause or resume simulation
A           Autonomous camera
M           Manual camera
H           Hide or reveal controls
R           Research mode
F           Full-screen
W           Whole-body framing
S           Save simulation
L           Load simulation
P           Capture high-resolution image
1           Development quality
2           Interactive quality
3           Exhibition quality

Prevent accidental destruction of existing simulation
history when creating a new seed.

============================================================
27. RESEARCH AND DIAGNOSTICS
============================================================

Research Mode should expose:

- Total simulation age
- Elapsed real time
- Current biological generation
- Maximum generational depth
- Total branches
- Living branches
- Active growth tips
- Dormant structures
- Dead structures
- Regenerating structures
- Membrane count
- Fibonacci milestone events
- Mutation count
- Active lineages
- Energy distribution
- Current camera behavior
- Current observation target
- Camera target selection reason
- Rendered triangle count
- Draw calls
- Frame rate
- Average frame time
- Simulation processing time
- Rendering processing time
- Available memory diagnostics
- Current rendering profile

Maintain a chronological biological event log.

Assign significant events persistent identifiers.

Examples:

BRANCH-000184
MUTATION-000042
REGENERATION-000016
COLLAPSE-000008
LINEAGE-000027

Allow major structures to be traced back through their
developmental ancestry.

============================================================
28. TECHNICAL ARCHITECTURE
============================================================

Separate the application into independent systems.

01. Mathematical constants and configuration
02. Seeded random number generation
03. Fibonacci developmental engine
04. Golden-spiral trajectory engine
05. Biological simulation
06. Genome and inheritance
07. Spatial indexing
08. Environmental interaction
09. Energy distribution
10. Structural geometry
11. Membrane generation
12. Procedural surface detail
13. Materials and shaders
14. Lighting and atmosphere
15. Autonomous camera director
16. Camera memory
17. Rendering and optimization
18. Persistence and serialization
19. Research and diagnostics
20. User controls

Keep simulation state independent from rendering state.

Use consistent world-space units.

Use deterministic seeded randomness for biological decisions.

Maintain separate random streams for:

- Biological growth
- Environmental variation
- Camera behavior
- Decorative rendering detail

Changing camera behavior must not change future biological
development.

Use a fixed simulation timestep with appropriate
interpolation for rendering.

Ensure that equivalent elapsed simulation time produces
equivalent developmental results regardless of frame rate.

============================================================
29. PERFORMANCE AND HARDWARE OPTIMIZATION
============================================================

The current hardware contains 4 GB dedicated graphics memory.

Optimize accordingly.

Avoid unnecessary full-resolution rendering at the native
5120 x 2880 Retina display resolution.

Implement three configurable rendering profiles.

------------------------------------------------------------
PROFILE 1: DEVELOPMENT
------------------------------------------------------------

Internal resolution:
1280 x 720

Performance target:
30 to 60 FPS where achievable

Features:

- Simplified branch geometry
- Reduced radial subdivisions
- Lightweight materials
- Simplified membrane geometry
- Minimal post-processing
- Reduced shadow resolution
- Diagnostic controls
- Fast iteration

------------------------------------------------------------
PROFILE 2: INTERACTIVE
------------------------------------------------------------

Internal resolution:
1920 x 1080

Performance target:
30 FPS where achievable

Features:

- Adaptive geometry detail
- Smooth tapered branches
- Structural reinforcement
- Procedural membranes
- Shader-based bioluminescence
- Approximate translucency
- Selective ambient occlusion
- Restrained bloom
- Cinematic camera movement
- Adaptive resolution scaling

This should be the primary operating profile for the
current iMac.

------------------------------------------------------------
PROFILE 3: EXHIBITION
------------------------------------------------------------

Configurable high-resolution rendering.

Features:

- Increased geometry resolution
- Advanced material properties
- Detailed membrane generation
- Improved shadow quality
- Enhanced volumetric effects
- Improved surface scattering
- High-resolution image export
- Offline frame rendering
- Future 4K and 5K presentation support

This profile may operate below real-time speeds on the
current hardware.

------------------------------------------------------------

Implement appropriate optimization techniques:

- Spatial hashing
- Octrees or bounding volume hierarchies
- Frustum culling
- Adaptive tessellation
- Level-of-detail management
- Geometry batching
- Instancing where appropriate
- Incremental mesh updates
- Geometry caching
- Memory pooling
- Indexed geometry
- Selective simulation updates
- Background processing where supported
- GPU acceleration where appropriate
- Automatic resource disposal
- Dynamic resolution adjustment

Do not reconstruct the entire organism on every frame.

Do not allocate an independent expensive material for every
individual branch.

Do not create thousands of independent dynamic lights.

Do not continuously allocate and discard large geometry
buffers unnecessarily.

Avoid real-time path tracing on the current hardware.

Use efficient approximations where appropriate.

Preserve mathematical and developmental accuracy when
reducing graphical detail.

============================================================
30. INDEFINITE OPERATION AND RESOURCE MANAGEMENT
============================================================

The organism should be capable of extended operation
without continuously exhausting available memory.

Unrestricted recursive growth produces exponential
computational demands.

Address this through biological and computational
mechanisms.

Implement:

- Resource-limited active growth
- Localized dormancy
- Structural aging
- Selective biological decay
- Adaptive simulation detail
- Historical geometry consolidation
- Hierarchical representation
- Archival of inactive developmental history
- Streaming of archived regions where appropriate
- Bounded active working sets

Distinguish between:

Total historical structures
Currently living structures
Actively simulated structures
Currently rendered structures
Archived structures

The active working set may be bounded according to
available resources.

Reaching that budget must not permanently terminate
branch creation or biological evolution.

Allow older structures to consolidate, retire or decay
while new structures continue developing.

Avoid obvious visual disappearance or arbitrary deletion
of major structural formations.

============================================================
31. PERSISTENCE AND CONTINUITY
============================================================

Implement a versioned simulation save system.

Persist:

- Original random seed
- Current random generator states
- Simulation age
- Biological clock
- Environmental state
- Branch identifiers
- Branch ancestry
- Parent-child relationships
- Individual Fibonacci clocks
- Structural geometry or reconstruction parameters
- Spiral trajectories
- Genetic information
- Mutation history
- Energy distribution
- Membrane state
- Dormant structures
- Dead structures
- Regenerative activity
- Significant biological events
- Camera position and orientation
- Camera memory
- Active rendering configuration

Provide:

- Manual save
- Manual load
- Configurable automatic saving
- Recovery from interrupted sessions
- Historical snapshots
- Exportable simulation files
- Save format versioning

Reloading must continue from the previous developmental
state.

Preserve the ability to reproduce developmental history
from identical seeds and configurations within a compatible
simulation version.

Do not silently restart the organism when loading fails.

Provide an optional controlled catch-up mode for advancing
biological time between sessions.

============================================================
32. PERFORMANCE BENCHMARKING
============================================================

Benchmark progressively larger simulation populations.

TEST 01:
100 branches

TEST 02:
1,000 branches

TEST 03:
5,000 branches

TEST 04:
10,000 branches

TEST 05:
Extended operation and resource stabilization

For each test record:

- Total biological structures
- Active biological structures
- Rendered structures
- Triangle count
- Draw calls
- Average FPS
- Minimum FPS
- Average frame time
- Simulation processing time
- Geometry update time
- Rendering time
- System memory usage where available
- GPU memory usage where available
- Rendering profile
- Internal resolution

Identify performance bottlenecks.

Optimize the most expensive operations before introducing
additional graphical complexity.

Do not assume a performance target has been achieved
without measurement.

If the actual target hardware is unavailable, provide a
reproducible local benchmarking procedure and distinguish
unverified performance targets from measured results.

============================================================
33. DEVELOPMENT SEQUENCE
============================================================

Follow this implementation order.

PHASE 1: MATHEMATICAL FOUNDATION

Develop:

- Seeded randomness
- Independent Fibonacci clocks
- Continuous physical branch growth
- Accurate threshold crossing
- Recursive child creation
- Continued parent growth
- Deterministic simulation

Validate these behaviors before introducing complexity.

PHASE 2: THREE-DIMENSIONAL DEVELOPMENT

Develop:

- Local golden spirals
- Three-dimensional orientation
- Golden-angle branching
- Stable orientation frames
- Curved arc-length measurement
- Controlled inherited variation

PHASE 3: STRUCTURAL GEOMETRY

Develop:

- Solid organic branches
- Variable radius
- Smooth tapering
- Structural reinforcement
- Blended branch junctions
- Hierarchical branch thickness

PHASE 4: ORGANIC SURFACES

Develop:

- Membrane formation
- Surface tension
- Procedural openings
- Cellular patterns
- Recursive surface detail
- Differential growth

PHASE 5: ARTISTIC RENDERING

Develop:

- Ivory and crystalline materials
- Translucent tissue
- Internal amber illumination
- Energy transmission
- Surface detail
- Atmospheric depth
- Cinematic lighting

PHASE 6: AUTONOMOUS OBSERVER

Develop:

- Intelligent target selection
- Smooth camera trajectories
- Collision avoidance
- Spatial exploration
- Camera memory
- Micro-to-macro transitions
- Rediscovery

PHASE 7: LONG-TERM BIOLOGICAL EVOLUTION

Develop:

- Energy distribution
- Mutation
- Inheritance
- Aging
- Dormancy
- Structural decay
- Regeneration
- Continued development

PHASE 8: PERSISTENCE AND OPTIMIZATION

Develop:

- Save and load
- Automatic recovery
- Historical reconstruction
- Performance profiles
- Adaptive rendering
- Resource management
- Extended operation testing

PHASE 9: EXHIBITION QUALITY

Refine:

- Artistic composition
- Structural readability
- Material realism
- Lighting quality
- Cinematic movement
- Immersive presentation
- Large-format display compatibility

Validate every phase before considering it complete.

============================================================
34. ACCEPTANCE TESTS
============================================================

MATHEMATICAL VALIDATION

Verify that:

- Every branch has an independent Fibonacci clock.
- Branch creation occurs at correct physical thresholds.
- Parent growth continues after branching.
- Children originate precisely on their parent geometry.
- Threshold events are never duplicated.
- Threshold events are never skipped.
- Golden-spiral radius increases by PHI per quarter turn
  in the unmodified reference trajectory.
- Successive branch orientations use the golden angle.
- Development occurs in all three spatial dimensions.

STRUCTURAL VALIDATION

Verify that:

- Branches possess visible volume.
- Branches taper smoothly.
- Major ancestral structures accumulate mass.
- Junctions do not appear disconnected.
- Membranes attach to physical structures.
- Multiple generations remain visually distinguishable.

SIMULATION VALIDATION

Verify that:

- Camera movement does not alter biological development.
- Changing rendering quality does not alter growth history.
- Simulation results remain consistent across frame rates.
- Save and load preserve developmental continuity.
- Resource budgets do not permanently halt evolution.
- New growth continues after older structures retire.

VISUAL VALIDATION

Compare the output against the supplied reference image.

Evaluate:

- Structural mass
- Organic curvature
- Surface continuity
- Material realism
- Membrane quality
- Recursive detail
- Golden illumination
- Negative space
- Spatial depth
- Monumental scale
- Visual coherence

Identify the most significant differences.

Iteratively improve those differences.

Do not declare visual success solely because the program
executes successfully.

============================================================
35. CREATIVE RESTRICTIONS
============================================================

Avoid producing:

- A conventional procedural tree
- A literal mycelium simulation
- A neural network visualization
- A particle cloud
- A graph of connected nodes
- A wireframe fractal
- A collection of straight lines
- Uniform cylindrical branches
- Identical repeating geometric modules
- A flat Fibonacci diagram
- A single enormous golden spiral
- A rotating mathematical model
- A conventional screensaver
- A predetermined animated sculpture
- A repeating video sequence
- A static image disguised as procedural development

Do not introduce additional mathematical systems that
overwhelm the original Fibonacci and golden-spiral rules.

Do not sacrifice physical structure for decorative effects.

Do not allow secondary biological systems to become more
important than recursive growth.

The visual experience must remain coherent, elegant and
structurally meaningful.

============================================================
36. EXECUTION INSTRUCTIONS
============================================================

Begin by reviewing the entire specification and attached
visual reference.

Inspect the available development environment.

Determine the most suitable implementation architecture
for the current hardware and scripting capabilities.

Briefly explain your chosen implementation approach.

Then proceed directly into development.

Create a complete, functioning, executable project.

Maintain an organized project directory with clearly
separated modules.

Include:

- Complete source code
- Required shaders
- Configuration files
- Dependency information
- Installation instructions
- Launch instructions
- User controls
- Mathematical documentation
- Automated validation tests
- Benchmarking tools
- Development progress records
- Known limitations
- Future upgrade opportunities

Prefer locally available or freely obtainable dependencies.

Avoid unnecessary paid services and external runtime
dependencies.

Where possible, create a simple local launch method for
macOS.

Do not stop after creating a development plan.

Do not provide placeholder functions as completed features.

Do not describe unimplemented capabilities as operational.

Execute and test the application wherever the environment
permits.

Identify errors, diagnose underlying causes, correct them
and repeat validation.

Preserve working functionality during subsequent revisions.

Use version control where available.

Maintain a persistent project document containing the
original mathematical laws, architectural decisions,
completed work, outstanding issues and next development
steps.

If execution limits prevent completion in one session,
preserve the exact development state and continuation
instructions so work can resume without losing context.

Prioritize a functioning mathematical organism before
attempting exhibition-quality rendering.

Continue development toward the complete artistic objective.

============================================================
37. IMMUTABLE PROJECT DIRECTIVES
============================================================

01. Never prescribe the final morphology.

02. Fibonacci governs developmental milestones.

03. Golden-spiral geometry governs spatial growth.

04. Every branch possesses an independent developmental
    sequence.

05. Parents continue growing after producing descendants.

06. Every visible structure has a developmental history.

07. Existing geometry influences future development.

08. Mathematical relationships operate at multiple scales.

09. Structural hierarchy must remain visually readable.

10. Symmetry may emerge and gradually break.

11. Mutations are inherited through descendant lineages.

12. Growth consumes resources.

13. Death influences subsequent development.

14. Regeneration creates new structural possibilities.

15. The organism develops independently of observation.

16. The camera explores the organism without directing it.

17. The observer remembers previously explored regions.

18. Development must be reproducible from a seed.

19. Rendering quality must remain independent of biological
    accuracy.

20. No predetermined final generation exists.

21. No predetermined final form exists.

22. No automatic global reset exists.

23. No repeating animation determines the organism's life.

24. Complexity emerges through simple interacting laws.

25. Unexpected morphology is a legitimate experimental
    result.

26. The developmental process continues until deliberately
    suspended or terminated.

============================================================
FINAL ARTISTIC DIRECTIVE
============================================================

Imagine standing before an enormous illuminated artwork
in a dark contemporary gallery.

Across its surface, monumental ivory structures continuously
unfold through three-dimensional space.

Sweeping ancestral forms divide into increasingly delicate
generations of recursive geometry.

Translucent membranes stretch between selected branches.

Intricate crystalline and cellular structures emerge from
the underlying mathematics.

Warm golden energy moves slowly through the organism,
illuminating regions of new development.

The camera gradually enters this architecture, revealing
extraordinary complexity at scales that were previously
invisible.

Eventually, the camera withdraws.

The viewer discovers that the entire structure has changed
during the journey.

There is no obvious beginning.

There is no visible ending.

There is no finished state.

The organism exists in perpetual formation.

Fibonacci governs development.

The golden ratio governs proportion.

The golden spiral governs spatial progression.

Recursion governs complexity.

Inheritance preserves history.

Variation creates possibility.

Time governs transformation.

Emergence is the artwork.
```
