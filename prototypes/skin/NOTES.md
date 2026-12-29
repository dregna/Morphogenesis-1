# The dividing skin: working notes

One closed sheet of living cells. It starts as a tiny ball and grows only by cell division, so it stays one body by construction: `check()` proves it (0 faults, Euler number 2 = one closed ball).

## The law
- **Organs.** Each organ has a heart (one apex cell), a lining, a rim (a closed line one cell wide) and an outer side.
- **Rim.** Its length follows a power of its distance from the heart: 1/phi in the cup (it closes), 1.2 beyond (it must ruffle). Tissue divides where it is pulled.
- **Birth.** Each veil gives a signal "not here", (away/distance)^3. Where the sum first sinks below 1 at the edge of the root's heart, the next veil is born. Nobody writes the golden angle down.
- **Veins.** Every cell hands its flow to the neighbour on the cheapest way to the heart; flow makes the way cheaper. Thickness, colour and food follow the flow.
- **Windows.** Hearts of dying are placed by the same kind of signal, their reach in proportion to the veil's own width there (`girth`), so they grow outward. They open with age, less near fed veins. A dying cell gives its food to its linked neighbours, and food speeds division.

## What was measured (final body)
- Turns between veils born around the root, folded to 0..180: 179 98 166 142 131 131 147 130 142 109 133 134 146 174 132 175 | 98 128 179 19 137 92 117 127 96 85. Births 4 to 15: mean 137.6, mean distance from 137.5 is 10.5 (chance 57.5). Later births lose the order.
- This individual was chosen among eight. Their mean distance over the first 12 to 16 births: 38 33 21 18 24 24 17 43, mean 27.
- Windows: 516 turns on 25 veils, mean distance 40.6, within 20 degrees of golden 30 % (chance 22 %). They grow outward by the law, but do not form clean spirals.
- Topology at the last picture: 0 faults, Euler number 2. 1.12 M cells.
- Film: mean grey difference between neighbours 2.46 of 255, most 9.5 in the flight; largest change of that difference 1.8 at picture 18; splice at 540: 1.14 to 1.08.
- 1920x1080, 1.15 M cells, GPU shared: 29 to 55 ms with 1 path, 64 to 79 ms with 4.
- Step, GPU shared: 3.8 ms at 0.13 M cells, 8.0 at 0.54 M, 11.9 at 1.04 M; CPU 0.2, 0.9, 2.0 ms.

## What failed, and why
- `hold` (the two faces of a veil pulling on each other) above 0.002 makes lumps and cauliflower. 0.001 is right: windows go through both faces.
- `draw` above 0.002 at the root breaks the golden angle.
- Windows of one size everywhere: no spirals even in the ideal disc.
- Veils much larger than 240 tear themselves and crowd.

- Rim exponent 1.2 to the end: the veils crumple above 0.7 M cells. From picture 360 it is 1.1.
- Runs do not repeat bit by bit (forces are added in no fixed order), so life.sh keeps the state of every picture.

## Files
- law.sh: settings. life.sh: grows the body. film.sh: renders the film. stills.sh: the three pictures. rail.py, path.py: the camera.
- rail_film.txt, path_film.txt, way_film.txt: the camera of the delivered film.
- main.swift modes: grow, see, scout, film, encode, smooth, way, lotus, hearts, time.
- Reused names in Rules: windowAge is starveAge, windowEdge is hLoss, windowGap is threshold, windowSize is wither.
- work/life: every state of pictures 0 to 539 (large, may be deleted). work/lifeB.body: body of stills 2 and 3. work/filmB.body: last picture of the film.
- go.sh, leaves.sh, scout.sh, views.sh and the other scripts: experiments.

