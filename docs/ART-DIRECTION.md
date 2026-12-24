# Artistic direction (binding from Task 8 on)
The direction as given:
> I am particularly drawn to the visual and perceptual qualities associated with psychedelic experiences, expressed through physically convincing biological structures.
> I would like to explore recursive intricacy, fractal relationships, flowing geometry, delicate iridescence, translucent layering, emergent patterns, subtle breathing motion and extraordinary depth across multiple scales.
> Maintain photorealistic materials, believable illumination, structural integrity and biological plausibility. Let these perceptual qualities emerge naturally from the organism's mathematical development, anatomy, movement and interaction with light.
> Exercise considerable restraint with colour. Preserve the ivory, champagne, amber and deep teal palette, allowing occasional subtle spectral highlights and cyan bioluminescence.
> Avoid conventional psychedelic imagery, rainbow saturation, kaleidoscopic filters, artificial distortion and excessive symmetry.
> The experience should feel hypnotic, immersive, mysterious and almost impossibly intricate, while remaining entirely convincing as a physical entity.
> Treat this as an overarching artistic direction for the remaining stages, without disrupting the existing architecture or mathematical foundations.

## What it means, by stage (numbers are tasks of docs/plans/morphogenesis-v1.md)
- **Recursive intricacy (8, 12):** the same few laws at every size. Ribs fork into veins, veins into the walls of lace cells, large cells hold smaller ones, strands are made of finer strands. Each step nearer shows a new level, related to the last and never a copy; phi between levels where a ratio is needed. No repeated tiles, no mirror symmetry.
- **Iridescence (8, 12):** thin-film interference on young film and wet edges: driven by the film's real thickness and the viewing angle, so it moves as the eye moves. Low saturation, small areas, mostly pearl, rose and pale green-blue within ivory. If it is the first thing one sees, it is too much.
- **Translucent layering (8, 9):** several films behind each other, each dimming and tinting what lies behind; camera paths that look through them.
- **Breathing (8, 12):** SPEC 14 forbids artificial whole-body oscillation and wants all motion to arise from simulation state. Ruling: breathing is local and comes from the energy flow. As a crest passes, tissue swells very slightly (order of 1% of girth), pores open a little, a sheet's folds fill and ease back. Slow, out of step between regions, still where the organism is dormant, fixed at seams and attachments. Drawn only: the simulated geometry never changes.
- **Depth across scales (9, 12):** journeys from whole body to a single cell of lace and back without a break; near, middle and far layers at each scale; something still unresolved at the limit of sight.
- **Hypnotic (9, 10, 12):** from slowness and continuity, never from effects on the picture. No filters, no warping of the image, no feedback trails, no colour cycling.
Order when these conflict: convincing as a physical thing, then readable structure, then intricacy, then colour.

## Palettes
The request as given:
> texture and color options

agreed to as complete palettes that can be selected, and:
> keep in mind the last request about the psychedelic type visuals, that should be a pallet itself

> show me the five palettes when they're ready

(The psychedelic request is the direction at the head of this file.)

They stand in `Sources/MorphoRender/Palette.swift`, and are chosen in the controls (H), with `--palette NAME` of the application, and with the same of `morpho-tool still` and `journey`:
- **Ivory and Amber** (`ivoryAmber`): the usual one, as it was before there were others. Everything above describes it.
- **Moonlit Pearl** (`moonlitPearl`): cool silver and pale blue, with a faint warm core.
- **Deep Sea** (`deepSea`): dark teal, with soft green-gold light.
- **Rose and Copper** (`roseCopper`): blush, with a copper glow.
- **Living Opal** (`livingOpal`): the psychedelic one.

Rulings:
- A palette is look only. The organism, the camera and all random streams are the same in each, and so are the weave, the forms of sheets and the beat of the crests. It is a complete presentation, not a tint: tissue, pores and what is in them, light, living light, films, hairs, points at the tips, air.
- The first four keep the restraint in colour that is asked for above, each around its own few colours. In every one old tissue is darker and denser than new, and film is lit by its thickness.
- Living Opal may be richer in colour than this file allows elsewhere, by two means only, both physical and both bound to what is there. **Thin-film iridescence** on films and on the moisture of strands: by the thickness of the film, which follows age, height in the weave and the way it drains, and by the angle of view. **Bioluminescence** whose colour goes over from place to place with how far the light has come through the body, the family of the limb, its vigour, and how deep it lies. Colour moves only as the eye or the energy moves. No filters, no distortion of the picture, no rainbow saturation, no cycling by the clock, no flat neon.
- Order when these conflict: as above. Colour comes last in Living Opal as well.

## Membranes between separate limbs
The direction as given:
> I agree with all four priorities. I'd also like to elevate the visibility and development of membranes spanning between separate limbs. These are particularly important to the artistic direction, as they introduce sweeping organic surfaces, tension, layered translucency and spatial complexity. Preserve negative space and avoid excessive coverage, but allow occasional large, spectacular, naturally occurring membranes to become dominant visual features. Please investigate whether their limited visibility is primarily biological, geometric or a consequence of camera placement before making changes.

(The four priorities: margin in long soft uneven scallops; rim of varying girth and light; lace further in and in patches of uneven depth; a little more pearl.)
Cause first, then changes. This is the user's leave to change how webs develop, if the cause is biological; Fibonacci branching and golden spirals stay as they are, and old saves must still load.
