# Benchmarks

What MORPHOGENESIS costs on the machine it is made for: Intel Core i5-10600 (6 cores, 12 threads), 40 GB, AMD Radeon Pro 5300 with 4 GB of its own, macOS 26.6.2. All figures are measured, none estimated. The raw results are in [`bench/`](bench), one file for each test.

## In short

- **The interactive profile (1920 × 1080) keeps 30 FPS or better on average up to 10,000 structures**, and has much to spare on a mature life with the usual settings (3,000 to 5,000 structures). The slowest frames of the 10,000 fall below that.
- In the application, in a window of 1100 × 620 points, mature lives of 900 and 6,000 s hold a steady 30 FPS: 33.34 ms a frame on average, the slowest begun after 34.03 ms.
- **Over 60,000 simulated seconds nothing rises for ever**: not memory, nor the cost of a step, nor the size or the number of saves. Growth goes on to the end.
- The exhibition profile (3840 × 2160) is made for pictures and films. It does not run in real time on this GPU: 19 FPS with 100 structures, about 10 with 5,000.

## How to repeat it

Build once with `swift build -c release --product morpho-tool`. The tool is then `.build/release/morpho-tool`. Let nothing else use the GPU or much of the processor.

| Test (SPEC §32) | Command |
|---|---|
| 01 to 04, all profiles | `morpho-tool bench --profile development --profile interactive --profile exhibition --frames 600 --out docs/bench` |
| 04 alone, as in the table | `morpho-tool bench --test 04 --frames 900 --out docs/bench` |
| 05, the long life | `morpho-tool soak --seed 2 --duration 60000 --store FOLDER --out docs/bench/soak-seed-2.json` (about half an hour; likewise seeds 3 and 4) |
| 05, watching what it has become (not measured yet) | `morpho-tool bench --test 05 --load FOLDER/end.morpho --frames 600 --out docs/bench` |
| Where the GPU's time goes | add `--passes yes` |
| Before and after a change | add `--steady yes`: every frame waits for the organism, so that both show exactly the same pictures |

The life, its camera and its pictures are the same each time; the times are those of the machine.

## What is measured, and what is not

- **Structures** are limbs from genuine development: born at Fibonacci milestones or by regeneration, never put there. "Ever" counts all that were born, "present" those of which something is left, dead ones among them. Webs and fans are counted by themselves.
- **Tests 01 and 02** are the usual life of seed 1 when it first has 100 and 1,000 structures. It lives at a tenth of its pace during the test, or there would be ten times as many at the end of the film.
- **Tests 03 and 04** are not usual lives: those have 1,200 to 5,000 structures present. For more, the world gives 1.6 and 3.2 times as much energy, and the budgets are as much larger.
- The autonomous camera watches, by way of the same parts as in the application. Each frame is a thirtieth of a second of film, but the next begins at once, two being under way at a time. So these are the frames that the machine *could* do. The application shows 30 in a second and rests between them. Where more than 30 are done in a second the organism, too, lives faster than it would.
- **Frame time** is from the end of one frame on the GPU to the end of the next. **Minimum FPS** is that of the single slowest frame. **Rendering, GPU** is from the GPU's own clock, and with two frames under way includes what they wait for each other.
- **Simulation** is the time of the organism for one step of 0.1 s. It and the **geometry update** (finding out what has changed) are on a thread of their own beside the frames.
- **GPU memory** is what Metal has given to the process, targets of the size drawn included.
- Not measured: energy, temperature, other GPUs, other Macs, and the display itself (only in the application, by its `--measure`). The picture has a fixed size here, whereas the application makes it smaller if the GPU is too slow.

## Results

Where there are two numbers, they are of the first and the last frame.

### Interactive

| | Test 01 | Test 02 | Test 03 | Test 04 |
|---|---|---|---|---|
| Internal resolution | 1920 × 1080 | 1920 × 1080 | 1920 × 1080 | 1920 × 1080 |
| Structures ever | 103 → 123 | 1,006 → 1,078 | 6,093 → 7,629 | 12,445 → 16,206 |
| Structures present | 103 → 123 | 1,006 → 1,078 | 5,019 → 6,295 | 10,022 → 11,676 |
| Living | 103 → 123 | 1,006 → 1,078 | 4,114 → 4,773 | 7,284 → 6,808 |
| Active (growing) | 103 → 123 | 934 → 952 | 1,754 → 1,476 | 2,343 → 1,751 |
| Limbs in the picture | 108 | 1,027 | 5,391 | 10,300 |
| Webs and fans in the picture | 22.2 | 61.0 | 329 | 488 |
| Triangles, all passes | 1.1 M | 3.4 M | 9.6 M | 15.0 M |
| Draw calls, all passes | 102 | 141 | 405 | 564 |
| **Average FPS** | **136** | **92.6** | **43.5** | **32.6** |
| Minimum FPS | 113 | 30.5 | 29.2 | 14.3 |
| FPS of the slowest hundredth | 120 | 44.1 | 31.0 | 22.7 |
| Average frame time, ms | 7.37 | 10.8 | 23.0 | 30.7 |
| Rendering, GPU, ms | 8.14 (99 %: 8.79) | 11.7 (99 %: 23.5) | 23.9 (99 %: 32.5) | 31.2 (99 %: 42.2) |
| Rendering, processor, ms | 0.69 | 1.37 | 6.61 | 12.6 |
| Simulation, ms a step | 0.24 | 0.95 | 2.76 | 4.49 |
| Simulation, ms per second of film | 0.88 | 3.55 | 123 | 245 |
| Geometry update, ms each | 1.41 | 5.00 | 16.2 | 25.6 |
| Handing it to the GPU, ms a frame | 0.04 | 0.25 | 4.28 | 7.35 |
| Camera, ms a frame (most) | 0.04 (0.46) | 0.05 (0.66) | 0.09 (2.01) | 0.09 (6.40) |
| System memory of the process, MB | 23.4 | 45.6 | 177 | 259 |
| GPU memory, MB | 224 | 233 | 304 | 336 |
| of it geometry / targets, MB | 29.0 / 162 | 36.5 / 162 | 95.5 / 162 | 128 / 162 |

### Development

| | Test 01 | Test 02 | Test 03 | Test 04 |
|---|---|---|---|---|
| Internal resolution | 1280 × 720 | 1280 × 720 | 1280 × 720 | 1280 × 720 |
| Structures ever | 103 → 123 | 1,006 → 1,078 | 6,093 → 7,629 | 12,445 → 16,184 |
| Structures present | 103 → 123 | 1,006 → 1,078 | 5,019 → 6,295 | 10,022 → 11,667 |
| Living | 103 → 123 | 1,006 → 1,078 | 4,114 → 4,773 | 7,284 → 6,786 |
| Active (growing) | 103 → 123 | 934 → 952 | 1,754 → 1,476 | 2,343 → 1,771 |
| Limbs in the picture | 108 | 1,027 | 5,391 | 10,300 |
| Webs and fans in the picture | 22.2 | 61.0 | 329 | 487 |
| Triangles, all passes | 0.8 M | 2.0 M | 6.6 M | 10.3 M |
| Draw calls, all passes | 98.0 | 135 | 399 | 555 |
| **Average FPS** | **287** | **193** | **72.5** | **47.9** |
| Minimum FPS | 219 | 116 | 15.6 | 14.2 |
| FPS of the slowest hundredth | 251 | 122 | 39.9 | 21.1 |
| Average frame time, ms | 3.48 | 5.19 | 13.8 | 20.9 |
| Rendering, GPU, ms | 3.79 (99 %: 4.28) | 5.52 (99 %: 8.44) | 13.7 (99 %: 21.4) | 18.6 (99 %: 32.4) |
| Rendering, processor, ms | 0.55 | 1.17 | 6.12 | 11.1 |
| Simulation, ms a step | 0.21 | 0.97 | 2.66 | 4.41 |
| Simulation, ms per second of film | 0.76 | 3.65 | 118 | 238 |
| Geometry update, ms each | 1.25 | 4.79 | 17.8 | 29.5 |
| Handing it to the GPU, ms a frame | 0.03 | 0.24 | 2.82 | 4.11 |
| Camera, ms a frame (most) | 0.03 (0.14) | 0.04 (0.62) | 0.09 (5.58) | 0.10 (7.51) |
| System memory of the process, MB | 23.3 | 40.5 | 187 | 333 |
| GPU memory, MB | 124 | 130 | 189 | 249 |
| of it geometry / targets, MB | 26.8 / 69.3 | 32.0 / 69.3 | 79.1 / 69.3 | 127 / 69.3 |

### Exhibition (for information)

| | Test 01 | Test 02 | Test 03 |
|---|---|---|---|
| Internal resolution | 3840 × 2160 | 3840 × 2160 | 3840 × 2160 |
| Structures ever | 103 → 123 | 1,006 → 1,078 | 6,093 → 7,625 |
| Structures present | 103 → 123 | 1,006 → 1,078 | 5,019 → 6,291 |
| Living | 103 → 123 | 1,006 → 1,078 | 4,114 → 4,769 |
| Active (growing) | 103 → 123 | 934 → 952 | 1,754 → 1,477 |
| Limbs in the picture | 108 | 1,027 | 5,391 |
| Webs and fans in the picture | 22.2 | 61.0 | 329 |
| Triangles, all passes | 3.0 M | 10.9 M | 27.6 M |
| Draw calls, all passes | 117 | 164 | 417 |
| **Average FPS** | **18.7** | **15.5** | **10.4** |
| Minimum FPS | 15.9 | 13.6 | 8.64 |
| FPS of the slowest hundredth | 17.0 | 13.9 | 9.06 |
| Average frame time, ms | 53.5 | 64.4 | 96.0 |
| Rendering, GPU, ms | 56.6 (99 %: 61.8) | 67.9 (99 %: 93.1) | 102 (99 %: 135) |
| Rendering, processor, ms | 0.84 | 2.13 | 7.97 |
| Simulation, ms a step | 0.25 | 0.99 | 2.83 |
| Simulation, ms per second of film | 0.90 | 3.72 | 126 |
| Geometry update, ms each | 1.37 | 4.97 | 15.6 |
| Handing it to the GPU, ms a frame | 0.04 | 0.25 | 3.99 |
| Camera, ms a frame (most) | 0.05 (0.47) | 0.05 (0.65) | 0.10 (2.41) |
| System memory of the process, MB | 24.8 | 48.0 | 150 |
| GPU memory, MB | 727 | 771 | 946 |
| of it geometry / targets, MB | 35.2 / 637 | 72.5 / 637 | 189 / 637 |

Test 04 in the exhibition profile was only measured while another program was being built beside it: about 9 FPS.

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

- **Growth never stopped and never ran away.** In every 1,000 s there were at least 3,300 births and 3,600 deaths. No bud (see below) was ever needed.
- **What a step costs** does not depend on age, only on how much is alive.
- **Memory of the process** falls in the course of the life to 50 to 60 MB.
- **Files**: 5 autosaves and 24 snapshots, with the two halves of the log and two marks of the session 33 files and under 300 MB. The log of retired limbs grows by about 1.3 MB in 1,000 s. Between 40,000 and 50,000 s it reaches its limit of 64 MB and lets its older half go.
- **A save** takes 0.6 to 0.8 s, 1.8 s at worst with four lives beside each other, on a thread that nothing waits for. The organism itself stands still for about 10 ms, 36 at worst.
- Each of the three was run twice, and ended with the same digest.

With the scene on the GPU (seed 1, 15,000 s, broken off there): the geometry takes 61 MB from the first 1,000 s on, and not more. Its buffers grow by doubling and are used again, but never get smaller.

**Still open:** the frames per second with which a life of 60,000 s is watched. Another program was using the GPU when this was due. The command is above. Until then the nearest are the lives of 900 and 6,000 s: in the application both hold 30 FPS, with 19.1 and 11.6 ms on the GPU.

## Budgets

The usual budgets stay as they are: 6,000 living limbs, 1,500 growing tips, 12,000 retained, 400 webs, 200 fans. They are what the organism's economy leans on, not walls. Usual lives stay between about 540 and 2,950 living and below 5,000 present, which test 03 shows at above 40 FPS. A body that did fill them would be about that of test 04, which still has 30 FPS on average.

What stops growth without end is the organism's own: where limbs in want have borne limbs in want for eight generations, or the body is full, a milestone bears a bud that rests until it is fed (`Sources/MorphoCore/Bud.swift`). With settings that led to 40,000 living limbs and more within 310 s there are now at most 5,550 over 20,000 s, and births go on in every stretch of 500 s.

## What was made faster

Finding out what has changed in the scene was the dearest work of the processor. Before and after, measured with `--steady yes` on the same pictures, which are the same bit by bit:

| | 10,000 structures | Life of 900 s | Life of 6,000 s |
|---|---|---|---|
| Before, ms an update | 33.9 | 7.2 | 9.5 |
| After | **21.6** | **4.6** | **6.4** |

With 10,000 structures the organism could not keep up with its film before, at 34 of the 46 steps it was asked for in a second. Now it does. So more changes reach each frame there, and test 04 has *fewer* frames in a second than before (33 instead of 36).

On the GPU most time goes to the surfaces of limbs (8.1 of 20 ms with 10,000 structures), then to finding what is in front (3.5) and to shadows (2.0). At 3840 × 2160 the lens alone takes 27 ms. Less would mean another picture, so that was left alone. The dearest view that is known, close to a fan at 900 s, takes 30.4 ms in the interactive profile and 151 ms in exhibition.
