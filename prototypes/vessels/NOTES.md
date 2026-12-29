# The living vessels: notes
- Chambers (src/Chambers.swift): bubbles that bud from each other's walls; one ripening cycle before the first bud (Fibonacci births). Wall = where two chambers that do not open into each other are equally near (src/Field.metal).
- Vessels (src/Vessels.metal/.swift): nodes sprout over the walls from ONE first cell; links = beta-skeleton; Kirchhoff flow by conjugate gradients; radius^3 follows flow (Murray).
- Flesh (src/Flesh.metal/.swift): surface nets on a grid that follows the eye; parts are labelled, only the largest is kept.
- Traps found: PCG needs a symmetric net (check reciprocity in `conduct`); keep mother-daughter links or pieces lose their root and widths explode; sort nodes by cell (`tidy`) = 8x faster.
- Look: thick 0.0005, fillet 0.02-0.03, wander 0.0011, low glow (0.004): retina / placenta look. Back light through walls is what makes it live.
- Measured on tries/state.bin (2.0 M nodes): Strahler orders 1-8; radius ratio per order 1.62 1.69 1.61 1.56 1.53 1.34 (fit 1.55); length 1.62 1.74 1.87 2.08 1.92; number 4.3-5.3. Murray median 0.992 at 19k forks. Net: largest part 99.92 % (rest never drawn). Chambers per cycle 1 1 2 3 5 8 13 21 33 50 ... (Fibonacci until room runs out).

## Working knowledge at the end of the first build
- Order of a tick: chambers step -> move nodes to their wall -> relink (beta-skeleton + mother links) -> Kirchhoff (Jacobi-PCG, warm) -> adapt radii (Murray) -> carry light with the heart -> live/wither -> sprout. `tidy` every 60 ticks.
- A wall belongs to the smaller of its two chambers but starves with either (`homes`). `-starve a,b -when t -long n` in `film` starves named chambers: this choice of WHO starves is direction by hand; the withering and regrowth are the simulation.
- Drawn net = largest connected part only (`Body.whole`). Whole flesh as one mesh (`scout/vessels proof`): 155.7 M corners in one part, next largest 4.6 k.
- Light: warm lamps in neighbouring chambers (`glass`) shine through the walls. Vessels then stand dark in the lit membrane as in a retina. Never put a lamp in the eye's own chamber.
- First option given wins on the command line (`value` takes the first match).
- Mesh finer than step .0008 in a 4K close-up needs more than 2^31 field values and traps: use .001.
- Film: `film.sh`. Stills: `tries/*.txt` keep places found by `scout`; exact commands in `stills.sh`.
- Imposed: golden limit on daughter size, doubling delay that gives Fibonacci births, r^3 ~ flow. Emergent: Strahler ratios (radius ~1.55, length ~1.8-1.9, number ~4.6-4.8), chamber polygons, venation.
- Delivered film = first 606 pictures of tries/film-whole.mp4 (750; the end washes out pale). Made by film.sh from tries/film800.bin (./vessels plan makes it), about 1 h 45 min on a shared GPU.
- Live (./vessels pace, GPU shared, best / median ms): life 45-52 / 85-97, grid 13-19 / 40, flesh 37-46 / 90-103, ray structure 28-30 / 52-60, light 1 path 9-15 / 18-26, 4 paths 27-41 / 52-73. Not yet 30 fps: meshing and the CPU chamber lists are the bottleneck.


