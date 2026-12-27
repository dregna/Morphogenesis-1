# Benchmarks

What MORPHOGENESIS costs on the machine it is made for: Intel Core i5-10600 (6 cores, 12 threads), 40 GB, AMD Radeon Pro 5300 with 4 GB of its own, macOS 26.6.2. All figures are measured, none estimated. The raw results are in [`bench/`](bench), but for the few named below: the JSON files as the tool wrote them, one for each test and each long life (`reached` and `isFinished` were added by hand to the first four soaks, as the tool did not record them yet), and the text files with what the tools printed. Each section names its files.

**What has no raw file here, or cannot be repeated from here:** the figure of 40,000 living limbs before buds were there, and the second runs of the long lives as far as they went beyond 20,000 s, are taken from notes and have no file. `bench/limit-small-budgets.txt` was made with a small program that is not in this repository.

**What the figures are of.** But for [a part of its own](#lives-without-a-centre) all of them are of lives with one trunk, and of the drawing of 23 December 2026. Most are usual lives of that time (`SimConfig.standard`). Tests 03 and 04 have a richer world and larger budgets on top of that. The six lives of `bench/limit-*.json` have the rules of the very first lives (`SimConfig()`) with one setting changed. Since then new lives grow without a centre (`SimConfig.endless`), and the drawing has become dearer: by 4.4 % and then by 12.5 % on the GPU, measured on stills, see [VISUAL-REVIEW.md](VISUAL-REVIEW.md). Tests 01 to 05 were not repeated since.

**The machine was not quiet.** An average of 2.6 to 3.8 threads wanted to run in the minute before the tests (`loadBefore` in the files), on 12 threads of the processor. So these are figures of a machine in use. They may be a little worse than those of a quiet one, single slow frames above all. How much was not measured.

## In short

- **The interactive profile (1920 × 1080) keeps 30 FPS or better on average up to 10,000 structures**, and has much to spare on a mature life with the usual settings (1,000 to 4,700 structures). The slowest frames of the 10,000 fall below that.
- In the application, in a window of 1100 × 620 points, a life of 900 s was shown at 30 FPS for 45 s: 33.34 ms a frame on average, with 4 of 1,349 frames dropped. For a life of 6,000 s see below, as that run was not clean.
- **Over 60,000 simulated seconds nothing rises for ever**: not memory, nor the cost of a step, nor the size or the number of saves. Growth goes on to the end.
- The exhibition profile (3840 × 2160) is made for pictures and films. It does not run in real time on this GPU: 19 FPS with 100 structures, about 10 with 5,000, 7 to 9 with 10,000.

## How to repeat it

Build once with `swift build -c release --product morpho-tool`. The tool is then `.build/release/morpho-tool`. Let nothing else use the GPU or much of the processor.

| Test (SPEC §32) | Command |
|---|---|
| 01 to 04, all profiles | `morpho-tool bench --profile development --profile interactive --profile exhibition --frames 600 --out docs/bench` |
| 04 alone, as in the table | `morpho-tool bench --test 04 --frames 900 --out docs/bench` |
| 05, the long life | `morpho-tool soak --seed 2 --duration 60000 --store FOLDER --out docs/bench/soak-seed-2.json` (about half an hour; likewise seeds 3 and 4) |
| 05, watching what it has become | `morpho-tool bench --test 05 --load FOLDER/end.morpho --frames 600 --out docs/bench` |
| Where the GPU's time goes | add `--passes yes` |
| Before and after a change | add `--steady yes`: every frame waits for the organism, so that both show exactly the same pictures |

With `--steady yes` the life, its camera and its pictures are the same each time, and only the times are those of the machine. Without it the organism lives beside the frames and is watched as far as it has come, so that two runs differ a little: test 03 ended with 7,629 structures ever in two profiles and 7,625 in the third, test 04 with 16,206 and 16,184. The long lives of `soak` are the same each time.

## What is measured, and what is not

- **Structures** are limbs from genuine development: born at Fibonacci milestones or by regeneration, never put there. "Ever" counts all that were born, "present" those of which something is left, dead ones among them. Webs and fans are counted by themselves.
- **Tests 01 and 02** are the usual life of seed 1 when it first has 100 and 1,000 structures. It lives at a tenth of its pace during the test, or there would be ten times as many at the end of the film.
- **Tests 03 and 04** are not usual lives: those have 1,000 to 4,700 structures present once they are 1,000 s old. For more, the world gives 1.6 and 3.2 times as much energy, and the budgets are as much larger.
- The autonomous camera watches, by way of the same parts as in the application. Each frame is a thirtieth of a second of film, but the next begins at once, two being under way at a time. So these are the frames that the machine *could* do. The application shows 30 in a second and rests between them. Where more than 30 are done in a second the organism, too, lives faster than it would.
- **Frame time** is from the end of one frame on the GPU to the end of the next. **Minimum FPS** is that of the single slowest frame. **Rendering, GPU** is from the GPU's own clock, and with two frames under way includes what they wait for each other.
- **Simulation** is the time of the organism for one step of 0.1 s. It and the **geometry update** (finding out what has changed) are on a thread of their own beside the frames.
- **GPU memory** is what Metal has given to the process, targets of the size drawn included.
- Not measured: energy, temperature, other GPUs, other Macs, and the display itself (only in the application, by its `--measure`). The picture has a fixed size here, whereas the application makes it smaller if the GPU is too slow.

## Results

Where there are two numbers, they are of the first and the last frame.

### Interactive

| | Test 01 | Test 02 | Test 03 | Test 04 | Test 05 |
|---|---|---|---|---|---|
| Internal resolution | 1920 × 1080 | 1920 × 1080 | 1920 × 1080 | 1920 × 1080 | 1920 × 1080 |
| Structures ever | 103 → 123 | 1,006 → 1,078 | 6,093 → 7,629 | 12,445 → 16,206 | 356,510 → 357,285 |
| Structures present | 103 → 123 | 1,006 → 1,078 | 5,019 → 6,295 | 10,022 → 11,676 | 3,933 → 3,949 |
| Living | 103 → 123 | 1,006 → 1,078 | 4,114 → 4,773 | 7,284 → 6,808 | 2,580 → 2,414 |
| Active (growing) | 103 → 123 | 934 → 952 | 1,754 → 1,476 | 2,343 → 1,751 | 741 → 565 |
| Limbs in the picture | 108 | 1,027 | 5,391 | 10,300 | 3,903 |
| Webs and fans in the picture | 22.2 | 61.0 | 329 | 488 | 212 |
| Triangles, all passes | 1.1 M | 3.4 M | 9.6 M | 15.0 M | 5.0 M |
| Draw calls, all passes | 102 | 141 | 405 | 564 | 288 |
| **Average FPS** | **136** | **92.6** | **43.5** | **32.6** | **57.6** |
| Minimum FPS | 113 | 30.5 | 29.2 | 14.3 | 34.7 |
| FPS of the slowest hundredth | 120 | 44.1 | 31.0 | 22.7 | 36.7 |
| Average frame time, ms | 7.37 | 10.8 | 23.0 | 30.7 | 17.4 |
| Rendering, GPU, ms | 8.14 (99 %: 8.79) | 11.7 (99 %: 23.5) | 23.9 (99 %: 32.5) | 31.2 (99 %: 42.2) | 18.0 (99 %: 27.9) |
| Rendering, processor, ms | 0.69 | 1.37 | 6.61 | 12.6 | 5.95 |
| Simulation, ms a step | 0.24 | 0.95 | 2.76 | 4.49 | 2.33 |
| Simulation, ms per second of film | 0.88 | 3.55 | 123 | 245 | 127 |
| Geometry update, ms each | 1.41 | 5.00 | 16.2 | 25.6 | 9.75 |
| Handing it to the GPU, ms a frame | 0.04 | 0.25 | 4.28 | 7.35 | 3.04 |
| Camera, ms a frame (most) | 0.04 (0.46) | 0.05 (0.66) | 0.09 (2.01) | 0.09 (6.40) | 0.09 (3.75) |
| System memory of the process, MB | 23.4 | 45.6 | 177 | 259 | 157 |
| GPU memory, MB | 224 | 233 | 304 | 336 | 282 |
| of it geometry / targets, MB | 29.0 / 162 | 36.5 / 162 | 95.5 / 162 | 128 / 162 | 68.6 / 162 |

### Development

| | Test 01 | Test 02 | Test 03 | Test 04 | Test 05 |
|---|---|---|---|---|---|
| Internal resolution | 1280 × 720 | 1280 × 720 | 1280 × 720 | 1280 × 720 | 1280 × 720 |
| Structures ever | 103 → 123 | 1,006 → 1,078 | 6,093 → 7,629 | 12,445 → 16,184 | 356,510 → 357,285 |
| Structures present | 103 → 123 | 1,006 → 1,078 | 5,019 → 6,295 | 10,022 → 11,667 | 3,933 → 3,949 |
| Living | 103 → 123 | 1,006 → 1,078 | 4,114 → 4,773 | 7,284 → 6,786 | 2,580 → 2,414 |
| Active (growing) | 103 → 123 | 934 → 952 | 1,754 → 1,476 | 2,343 → 1,771 | 741 → 565 |
| Limbs in the picture | 108 | 1,027 | 5,391 | 10,300 | 3,903 |
| Webs and fans in the picture | 22.2 | 61.0 | 329 | 487 | 213 |
| Triangles, all passes | 0.8 M | 2.0 M | 6.6 M | 10.3 M | 3.6 M |
| Draw calls, all passes | 98.0 | 135 | 399 | 555 | 278 |
| **Average FPS** | **287** | **193** | **72.5** | **47.9** | **86.0** |
| Minimum FPS | 219 | 116 | 15.6 | 14.2 | 33.2 |
| FPS of the slowest hundredth | 251 | 122 | 39.9 | 21.1 | 36.0 |
| Average frame time, ms | 3.48 | 5.19 | 13.8 | 20.9 | 11.6 |
| Rendering, GPU, ms | 3.79 (99 %: 4.28) | 5.52 (99 %: 8.44) | 13.7 (99 %: 21.4) | 18.6 (99 %: 32.4) | 10.7 (99 %: 20.4) |
| Rendering, processor, ms | 0.55 | 1.17 | 6.12 | 11.1 | 5.84 |
| Simulation, ms a step | 0.21 | 0.97 | 2.66 | 4.41 | 2.37 |
| Simulation, ms per second of film | 0.76 | 3.65 | 118 | 238 | 129 |
| Geometry update, ms each | 1.25 | 4.79 | 17.8 | 29.5 | 11.3 |
| Handing it to the GPU, ms a frame | 0.03 | 0.24 | 2.82 | 4.11 | 2.42 |
| Camera, ms a frame (most) | 0.03 (0.14) | 0.04 (0.62) | 0.09 (5.58) | 0.10 (7.51) | 0.09 (2.02) |
| System memory of the process, MB | 23.3 | 40.5 | 187 | 333 | 158 |
| GPU memory, MB | 124 | 130 | 189 | 249 | 169 |
| of it geometry / targets, MB | 26.8 / 69.3 | 32.0 / 69.3 | 79.1 / 69.3 | 127 / 69.3 | 60.5 / 69.3 |

### Exhibition (for information)

| | Test 01 | Test 02 | Test 03 | Test 04 |
|---|---|---|---|---|
| Internal resolution | 3840 × 2160 | 3840 × 2160 | 3840 × 2160 | 3840 × 2160 |
| Structures ever | 103 → 123 | 1,006 → 1,078 | 6,093 → 7,625 | 12,445 → 14,959 |
| Structures present | 103 → 123 | 1,006 → 1,078 | 5,019 → 6,291 | 10,022 → 11,285 |
| Living | 103 → 123 | 1,006 → 1,078 | 4,114 → 4,769 | 7,284 → 7,162 |
| Active (growing) | 103 → 123 | 934 → 952 | 1,754 → 1,477 | 2,343 → 2,072 |
| Limbs in the picture | 108 | 1,027 | 5,391 | 10,120 |
| Webs and fans in the picture | 22.2 | 61.0 | 329 | 459 |
| Triangles, all passes | 3.0 M | 10.9 M | 27.6 M | 38.6 M |
| Draw calls, all passes | 117 | 164 | 417 | 555 |
| **Average FPS** | **18.7** | **15.5** | **10.4** | **7.49** |
| Minimum FPS | 15.9 | 13.6 | 8.64 | 6.07 |
| FPS of the slowest hundredth | 17.0 | 13.9 | 9.06 | 6.52 |
| Average frame time, ms | 53.5 | 64.4 | 96.0 | 134 |
| Rendering, GPU, ms | 56.6 (99 %: 61.8) | 67.9 (99 %: 93.1) | 102 (99 %: 135) | 139 (99 %: 175) |
| Rendering, processor, ms | 0.84 | 2.13 | 7.97 | 13.3 |
| Simulation, ms a step | 0.25 | 0.99 | 2.83 | 6.81 |
| Simulation, ms per second of film | 0.90 | 3.72 | 126 | 346 |
| Geometry update, ms each | 1.37 | 4.97 | 15.6 | 37.6 |
| Handing it to the GPU, ms a frame | 0.04 | 0.25 | 3.99 | 9.87 |
| Camera, ms a frame (most) | 0.05 (0.47) | 0.05 (0.65) | 0.10 (2.41) | 0.12 (7.39) |
| System memory of the process, MB | 24.8 | 48.0 | 150 | 354 |
| GPU memory, MB | 727 | 771 | 946 | 954 |
| of it geometry / targets, MB | 35.2 / 637 | 72.5 / 637 | 189 / 637 | 241 / 637 |

Test 05 is the life of seed 2 at 60,000 s. Test 04 in the exhibition profile (`bench/test-04-exhibition.json`) has 600 frames and not 900, and the organism was slower in it than in the other profiles, so it was probably disturbed. An earlier run beside a build did 9.0 FPS (`bench/update-before-after.txt`, 4).

### In the application

`Morphogenesis --measure 45 --windowed --size 1100x620 --load LIFE --folder FOLDER --output FOLDER`, with what it printed in `bench/application-s1-900.txt` and `bench/application-s4-6000.txt`. LIFE is the usual life of seed 1 at 900 s, and that of seed 4 at 6,000 s.

| | Life of 900 s | Life of 6,000 s |
|---|---|---|
| Size of the picture | 1918 × 1082 | 1918 × 1082 at first, 1100 × 620 at the end |
| From frame to frame, begun, ms (worst) | 33.34 (34.02) | 33.34 (34.03) |
| From frame to frame, on display, ms (worst) | 33.34 (50.02) | 33.34 (49.99) |
| Dropped on display | 4 of 1,349 | 2 of 432 |
| GPU, ms (worst) | 19.1 (25.4) | 11.6 (28.0) |
| Processor, ms (worst) | 5.85 (9.61) | 6.20 (13.8) |

The second run is not a clean one. Its picture became smaller on the way, and the system said for only 432 frames when they were on display. So its GPU time is too good. At 1920 × 1080 the same life takes 15.2 ms on the GPU (99 %: 21.0) in `bench` (`bench/update-before-after.txt`, 1), which leaves room for 30 FPS.

## Test 05: extended operation

Three usual lives of 60,000 s each, 16.7 hours of their time, with an autosave every 200 s and a snapshot every 1,200 s into a store of their own. A fourth, shorter, was drawn on the GPU all the while.

| Seed | Age, s | Living | Present | Births | Deaths | Step, ms | Process, MB | Save, MB | Files | Store, MB | Log, MB |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 2 | 1,000 | 2,184 | 3,686 | 6,271 | 4,088 | 0.97 | 75 | 8.5 | 8 | 29 | 1 |
| 2 | 10,000 | 2,232 | 3,505 | 5,721 | 5,565 | 1.92 | 77 | 8.1 | 16 | 112 | 12 |
| 2 | 20,000 | 2,097 | 4,394 | 6,199 | 6,444 | 1.43 | 67 | 9.6 | 24 | 180 | 25 |
| 2 | 30,000 | 2,257 | 3,796 | 6,183 | 5,539 | 1.27 | 64 | 8.5 | 33 | 248 | 39 |
| 2 | 40,000 | 1,883 | 2,734 | 4,720 | 5,401 | 1.51 | 58 | 6.4 | 33 | 272 | 54 |
| 2 | 50,000 | 2,427 | 3,700 | 6,183 | 5,945 | 1.47 | 58 | 8.5 | 33 | 264 | 36 |
| 2 | 60,000 | 2,579 | 3,947 | 7,843 | 8,188 | 1.45 | 59 | 8.6 | 33 | 283 | 50 |
| 3 | 1,000 | 2,194 | 3,204 | 6,285 | 4,092 | 0.98 | 66 | 7.9 | 8 | 31 | 1 |
| 3 | 10,000 | 1,583 | 2,559 | 5,508 | 5,884 | 2.33 | 66 | 6.3 | 16 | 111 | 12 |
| 3 | 20,000 | 2,345 | 3,905 | 6,841 | 5,410 | 1.39 | 52 | 8.6 | 24 | 177 | 25 |
| 3 | 30,000 | 2,128 | 3,403 | 6,134 | 5,869 | 1.40 | 49 | 7.7 | 33 | 256 | 38 |
| 3 | 40,000 | 2,026 | 3,331 | 6,575 | 7,178 | 1.48 | 58 | 7.8 | 33 | 277 | 52 |
| 3 | 50,000 | 1,992 | 3,133 | 5,749 | 5,938 | 1.43 | 50 | 7.5 | 33 | 248 | 33 |
| 3 | 60,000 | 2,304 | 3,753 | 5,702 | 5,395 | 1.24 | 51 | 8.3 | 33 | 265 | 46 |
| 4 | 1,000 | 2,399 | 3,447 | 6,159 | 3,761 | 0.98 | 77 | 8.0 | 8 | 28 | 1 |
| 4 | 10,000 | 1,828 | 3,438 | 6,179 | 6,681 | 1.64 | 67 | 8.0 | 16 | 123 | 14 |
| 4 | 20,000 | 1,940 | 3,023 | 5,460 | 5,665 | 1.44 | 61 | 7.2 | 24 | 200 | 28 |
| 4 | 30,000 | 2,219 | 3,389 | 5,787 | 5,359 | 1.00 | 61 | 6.8 | 33 | 262 | 42 |
| 4 | 40,000 | 2,332 | 3,047 | 5,654 | 5,323 | 1.28 | 67 | 6.8 | 33 | 285 | 57 |
| 4 | 50,000 | 1,895 | 2,774 | 5,488 | 4,205 | 1.15 | 60 | 6.6 | 33 | 259 | 40 |
| 4 | 60,000 | 2,396 | 3,888 | 6,478 | 6,111 | 1.04 | 62 | 8.8 | 33 | 277 | 53 |

Births and deaths are of the 1,000 s before. The files have every such stretch.

- **Growth never stopped and never ran away.** In every 1,000 s there were at least 3,300 births and 3,600 deaths. At the end of each there were 541 to 2,924 living and 1,021 to 4,454 present. No bud (see below) was ever needed.
- **What a step costs** showed no lasting rise: 1.2 to 1.5 ms on average in every 10,000 s from 10,000 s on. Between about 4,000 and 10,000 s it was up to 3.0 ms in all three lives, which ran beside each other, and saves were slow then too. That was the machine and not the life: seeds 2 and 4, lived again up to 20,000 s with the same digests as before, took 1.0 to 1.7 ms there (`bench/soak-seed-2-again.json`, `bench/soak-seed-4-again.json`). It goes only loosely with how much is alive.
- **Memory of the process** falls in the course of the life to 50 to 60 MB.
- **Files**: 5 autosaves and 24 snapshots, with the two halves of the log and two marks of the session 33 files and under 300 MB. The log of retired limbs grows by about 1.3 MB in 1,000 s. Between 40,000 and 50,000 s it reaches its limit of 64 MB and lets its older half go.
- **A save** takes 0.6 to 0.8 s, 1.8 s at worst with four lives beside each other, on a thread that nothing waits for. The organism itself stands still for about 10 ms, 36 at worst.
- Each of the three was run twice, and ended with the same digest.

With the scene on the GPU (seed 1, `bench/soak-seed-1-scene.json`: 60,000 s were wished, but it was broken off at 15,000 s): the geometry takes 61 MB from the first 1,000 s on, and not more. Its buffers grow by doubling and are used again, but never get smaller.

**Watched at 60,000 s** (seed 2, `bench/test-05.json`): 57.6 FPS on average in the interactive profile, 34.7 in the slowest single frame, 86.0 in the development profile. That is about what lives of 900 and 6,000 s take, with a similar number of structures: 18.0 ms on the GPU against 16.3 and 15.2. This is one seed, in `bench`. In the application such a life was not measured.

## Growth that stays

This is how new lives grow since 27 December 2026: what has grown stays, and what has to go goes only out of view, see [MATHEMATICS.md](MATHEMATICS.md#no-centre-and-no-end). Two were lived for 20,000 s from birth, growth alone, looked at every 2,000 s. Seed 3 has the usual settings: `morpho-tool axes --seed 3 --at 2000,4000,...,20000`, `bench/outward-seed-3.txt`. Seed 708950125 has slower growth and other changes to the dials, with the settings of `bench/outward-slow.json`: `bench/outward-slow.txt`.

| Seed | Age, s | Standing | Present | Webs | Fans | Width of the body | Greatest limb |
|---|---|---|---|---|---|---|---|
| 3 | 4,000 | 8,544 | 9,105 | 317 | 200 | 264 × 246 × 175 | 5 % |
| 3 | 8,000 | 10,409 | 11,244 | 198 | 167 | 310 × 169 × 201 | 5 % |
| 3 | 12,000 | 10,594 | 10,897 | 360 | 200 | 273 × 176 × 166 | 6 % |
| 3 | 16,000 | 10,560 | 10,812 | 385 | 200 | 241 × 325 × 253 | 5 % |
| 3 | 20,000 | 10,451 | 10,566 | 346 | 200 | 174 × 367 × 286 | 4 % |
| 708950125 | 4,000 | 5,159 | 5,272 | 149 | 127 | 164 × 160 × 174 | 10 % |
| 708950125 | 8,000 | 8,924 | 8,926 | 149 | 124 | 223 × 292 × 274 | 6 % |
| 708950125 | 12,000 | 9,648 | 10,182 | 88 | 80 | 183 × 344 × 227 | 6 % |
| 708950125 | 16,000 | 9,152 | 9,720 | 118 | 108 | 150 × 299 × 287 | 8 % |
| 708950125 | 20,000 | 8,333 | 8,359 | 68 | 74 | 203 × 253 × 321 | 7 % |

Standing are all limbs in their full form, those that have given way and are not yet forgotten included. So does the width count them. The greatest limb is given by its share of the volume of all.

- **No trend in the number of limbs.** Up to 6,000 s the body fills up, as what gives way is kept for 3,000 s in the one and 4,706 s in the other. From then on 9,689 to 10,600 limbs stood in the one and 8,146 to 9,648 in the other, and there was never a die-back like the one below.
- **No trunk.** The greatest limb had at most 6 % and 10 % of the volume from 4,000 s on. In the life of the same seed by the rules of 26 December it had up to 44 %.

**On the GPU**, at 1920 × 1080 along 240 s of the camera's own way, 60 pictures each (`morpho-tool journey --camera 3 --seconds 240 --fps 6 --size 1920x1080 --every 4`), with nothing else at work:

| Life | From, s | Middle, ms | Ninetieth of a hundred, ms | Most, ms | Step of life, ms |
|---|---|---|---|---|---|
| Seed 1, these rules | 5,000 | 30.5 | 37.0 | 41.7 | 5.51 |
| Seed 708950125, slower growth | 6,000 | 27.9 | 30.2 | 35.0 | 3.81 |
| Seed 1, rules of 26 December | 4,000 | 41.0 | 51.7 | 65.2 | 2.57 |

In neither of the two new lives did anything have to fade in the picture. A step of life takes longer than before, as more limbs are kept.

A frame at 30 FPS has 33.3 ms, so near views do not all reach that at full size. The app then draws at a somewhat lower resolution.

## Lives without a centre

These are the rules of 25 and 26 December 2026, under which limbs died and drew in. Two were lived with the settings of the 26th: seed 3 for 60,000 s from its birth, seed 7 for 60,000 s from a save that the app made at 1,510 s. Growth and saves alone, **without picture and without camera** (`bench/soak-new-seed-3.json`, `bench/soak-new-seed-7.json`; build 33586f3, whose rules of growth are those of 5f9f617). The settings are in `bench/new-life.json`: `morpho-tool soak --config docs/bench/new-life.json --seed 3 --duration 60000 --every 1000 --store FOLDER --out FILE`. Other work ran on the machine at the same time.

| Seed | Age, s | Living | Present | Generation | Births | Deaths | Step, ms | Process, MB | Save, MB | Files | Store, MB | Log, MB |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 3 | 1,000 | 3,619 | 5,529 | 11 | 8,417 | 4,799 | 3.08 | 76 | 12.7 | 8 | 37 | 1 |
| 3 | 10,000 | 3,217 | 4,665 | 20 | 7,827 | 8,058 | 2.73 | 69 | 10.4 | 16 | 160 | 18 |
| 3 | 20,000 | 2,645 | 4,943 | 34 | 8,845 | 8,807 | 3.03 | 66 | 11.9 | 25 | 278 | 38 |
| 3 | 30,000 | 3,646 | 6,281 | 45 | 10,421 | 7,550 | 1.99 | 61 | 14.5 | 33 | 381 | 58 |
| 3 | 40,000 | 3,209 | 5,240 | 56 | 9,155 | 9,330 | 2.49 | 59 | 12.2 | 33 | 388 | 48 |
| 3 | 50,000 | 3,182 | 5,297 | 65 | 9,335 | 9,066 | 2.64 | 60 | 12.3 | 33 | 374 | 36 |
| 3 | 60,000 | 2,289 | 4,859 | 80 | 9,826 | 11,039 | 2.77 | 60 | 11.5 | 33 | 392 | 58 |
| 7 | 2,511 | 3,022 | 4,842 | 13 | 9,433 | 9,593 | 5.79 | 65 | 11.6 | 8 | 63 | 2 |
| 7 | 11,510 | 3,711 | 5,010 | 20 | 8,565 | 7,708 | 2.61 | 63 | 11.7 | 16 | 158 | 21 |
| 7 | 21,510 | 2,861 | 4,864 | 32 | 8,698 | 7,958 | 2.86 | 63 | 11.1 | 25 | 271 | 40 |
| 7 | 31,510 | 2,855 | 4,575 | 40 | 8,184 | 7,930 | 2.26 | 58 | 11.5 | 33 | 382 | 60 |
| 7 | 41,510 | 2,953 | 4,571 | 49 | 8,512 | 8,356 | 2.61 | 56 | 11.7 | 33 | 372 | 47 |
| 7 | 51,510 | 2,779 | 4,634 | 62 | 7,723 | 8,517 | 2.63 | 58 | 12.1 | 33 | 364 | 35 |
| 7 | 61,510 | 3,309 | 4,776 | 75 | 8,714 | 8,697 | 2.14 | 57 | 11.1 | 33 | 382 | 55 |

Births and deaths are of the 1,000 s before.

- **Nothing rises and nothing runs dry.** The means of the first, second and last third, from 2,000 s on: 3,005, 3,044 and 3,253 living in seed 3, 3,057, 2,916 and 3,083 in seed 7. About as many die as are born, some 8,600 in 1,000 s. There were 75 to 80 generations at the end.
- **A body can die back, and comes again.** Seed 3 fell from 3,267 living limbs at 28,900 s to 775 at 29,000 s, with 6 webs and 4 fans left. Its income of energy had dropped from 14 to 3. At 29,400 s it had 3,018 again, at 29,600 s 4,009 (`bench/soak-new-seed-3-dieback.json`, looked at every 50 s). What set it off was not traced. It came once in about 240,000 s of six lives. In the five others there were never fewer than 1,801 at any look after 2,000 s: seeds 1, 2, 4 and 5 lived for 30,000 s each (`bench/soak-new-seed-*.json`). The rules keep the leading limb from dying before another leads, and `theLastAxisIsNotTheEnd` tests a life that once ended with one limb.
- **Steps** took 1.7 to 5.8 ms on average over 1,000 s, 22 ms at worst. A tenth of a second of life has room for that.
- **Memory of the process** stays below 90 MB and falls to about 60. **Saves** take 33 files and at most 398 MB.
- 60,000 s are 16.7 hours of life. Months were not lived, see [LIMITATIONS.md](LIMITATIONS.md).

Two lives more had been lived for 60,000 s before, seeds 1 and 3, begun from saves with older settings for webs and fans (`bench/soak-endless-seed-1.json`, `bench/soak-endless-seed-3.json`). There was no trend in them either, and never fewer than 2,008 living.

**On the GPU**, at 1920 × 1080, along one journey in seed 1 at 4,500 s: 16.2 ms for a view of the whole body and 31.5 ms for one from near, the middle of about 180 frames each, lowest of three. A frame at 30 FPS has 33.3 ms. So the nearest views have little to spare, and the camera now spends more of its time near.

**In the application**, built from 5f9f617, in a window of 960 × 540 points, during its own trial (`--autotest 60`, 25 December 2026). Each figure is of 149 frames, about 5 s:

| Life | Frame, ms | Dropped | GPU, mean ms |
|---|---|---|---|
| One trunk, 25 min old (seed 4711) | 33.34 | 0 | 6.4 |
| Without a centre, 25 min old (seed 7) | 33.34 | 0 | 18.1 |
| Without a centre, 17 h 41 min old (seed 3) | 33.34 | 0 | 10.9 (worst 15.9) |

So it keeps 30 frames a second there. The three are different views of different bodies, so their GPU times do not compare the lives. The third is the long life from above, with its older webs and fans. The reports of these trials are not kept here. Full screen was not tried in them.

## Budgets

The usual budgets stay as they are: 6,000 living limbs, 1,500 growing tips, 12,000 retained, 400 webs, 200 fans. They are what the organism's economy leans on, not walls. Usual lives with one trunk stay between about 540 and 2,950 living and below 4,700 present, which test 03 shows at above 40 FPS. A body that did fill them would be about that of test 04, which still has 30 FPS on average.

What stops growth without end is the organism's own: where limbs in want have borne limbs in want for eight generations, or the body is full, a milestone bears a bud that rests until it is fed (`Sources/MorphoCore/Bud.swift`). With settings that led to 40,000 living limbs and more within 310 s it now stays below the budget. Six lives of 20,000 s with the rules of the very first lives and the usual budgets, each looked at once for every second of its life (`bench/limit-*.json`, `morpho-tool soak --config FILE --seed N --duration 20000 --every 500 --store FOLDER --out FILE`, where FILE holds `{"firstThresholdIndex": 4}` or `{"fibonacciUnit": 0.6}`):

| First threshold | Unit | Seed | Most living | Most present | Most living but for buds* | Most buds* | Fewest births in 500 s | Fewest deaths in 500 s |
|---|---|---|---|---|---|---|---|---|
| 4 | 1 | 2 | 5,611 | 9,995 | 4,862 | 240 | 10,819 | 14,226 |
| 4 | 1 | 3 | 5,432 | 9,927 | 4,940 | 190 | 15,487 | 15,178 |
| 4 | 1 | 4 | 5,558 | 10,243 | 4,890 | 163 | 11,737 | 10,590 |
| 5 | 0.6 | 2 | 5,517 | 10,114 | 4,833 | 247 | 15,273 | 12,521 |
| 5 | 0.6 | 3 | 5,449 | 10,183 | 4,935 | 216 | 11,952 | 10,400 |
| 5 | 0.6 | 4 | 5,691 | 9,944 | 4,985 | 375 | 15,130 | 13,268 |

\* At the end of each 500 s only.

So there were at most 5,691 living, of 6,000, and 10,243 present, of 12,000. So at the usual budgets the total stayed below them in all six.

**Resting buds count among the living, and among those present.** With a small budget they can bring the total to twice the budget and more: with 700 limbs, first threshold 3 and eight seeds there were up to 1,950 living in the first burst (2.8 times the budget) and up to 1,394 after 900 s (twice). In six of the eight more than the 1,500 allowed were present for 1 to 2 % of the time after 800 s, 1,727 at most. Without the buds there were never more than 707 living, nor after 800 s more than 1,348 present (`bench/limit-small-budgets.txt`). A bud has not grown and has a little upkeep. If it is not fed it withers. The tests hold what is awake to the budget. The total with buds they only hold to three times a small budget (`Tests/MorphoCoreTests/BudTests.swift`).

## What was made faster

Finding out what has changed in the scene was the dearest work of the processor. Before and after, measured with `--steady yes` on the same pictures, which are the same bit by bit (`bench/update-before-after.txt`, 1):

| | 10,000 structures | Life of 900 s | Life of 6,000 s |
|---|---|---|---|
| Before, ms an update | 33.9 | 7.2 | 9.5 |
| After | **21.6** | **4.6** | **6.4** |

With 10,000 structures the organism could not keep up with its film before: 33 to 34 steps in a second, where there are 46 now (same file, 2, development profile). So more changes reach each frame there, and test 04 has *fewer* frames in a second than before (32.6 instead of 35.7; same file, 3, and `bench/test-04.json`).

On the GPU most time goes to the surfaces of limbs (8.1 of 20 ms with 10,000 structures), then to finding what is in front (3.5) and to shadows (2.0). At 3840 × 2160 the lens alone takes 27 ms. Less would mean another picture, so that was left alone. The dearest view that is known, close to a fan in the usual life of seed 1 at 900 s, takes 30.4 ms in the interactive profile and 151 ms in exhibition. All of this, with commands and poses, is in `bench/passes.txt`.
