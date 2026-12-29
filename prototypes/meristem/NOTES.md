# The endless meristem: notes

## Files
- `Law.swift`: the only rule of arrangement. 1/d^2 inhibition by all older organs and the mother's tip (Hofmeister; Douady & Couder); interval shrinks 0.45 -> 0.012 e-folds. No angle is typed in. The first 21 marks set the pattern and are not raised.
- `Body.swift`: each head is divided among its organs (power diagram); every cell is the foot of an organ, whose own head is divided again. Form is a function of age and birth rank, not of mechanics. `hold` absorbs whatever part of a drying petal is no longer attached.
- `Skin.metal`: places, normals, colour, glow of every point of the skin. `Dive.swift`: the path of the eye and the handover from tip to tip.
- `Light.swift/.metal`: path tracer, copied from ../light and changed (shells, fill, holes, carry, gauge/settle).
- `main.swift`: try, still, frames, film, measure, whole, holes, handover, calm, noise, bench. `stills.sh`: the three large pictures.

## Learned
- Threshold ("snow") inhibition does not give the golden angle; summed inhibition with a shrinking interval does.
- Round to single precision only what is measured in the mother's own units. Scaling first made the picture jump at leg 3.
- About once in 100-200 builds the system returned a ray tracing structure with a part missing (a hole for one picture). `Light.fill` shoots at known triangles of each part and builds again. Cause unknown.
- Drying petals once shed ~10 000 loose strands (3% of the triangles). Cross-veins now outlast what they hold, and `hold` guarantees the rest. `./run whole` counts pieces: 1.
- Carried light needs ~10 pictures to settle and until then the picture is darker: each run of `frames` starts 16 pictures early.

## To make everything
`./build.sh; ./stills.sh; ./run frames 0 780 spp=64; ./run film 780`

- At a handover the eye must keep its rate of sinking, its clock and its aim (`rush`, `haste`, `turn` in Dive.swift), and directions kept with the carried light must be relative to the eye, not the body: otherwise a jolt and a burst of grain.

## Measured (GPU shared with other work)
- Law: 1000 tips in 0.12 s; 973 reach the golden angle, mean 137.39 deg; 495 turn left; nearest neighbours differ in rank by 13 and 21.
- Film: 780 pictures, 64 paths, about 6-12 s each; neighbours differ by 7.5 of 255 on average (motion), no picture departs from its neighbours by more than 0.17 in whole brightness.
- 1920x1080, step 2: growth and cells 34-66 ms, skin 42-82 ms, ray tracing structure 220-445 ms, 1 path 28-48 ms, 4 paths 111-191 ms.


