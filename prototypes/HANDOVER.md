# Handover, 2026-12-29

Read this first. It says what exists, what was liked, what was rejected, and why none of it has yet shown what the new machine can do.

## Where things stand

The artist has now said that nothing so far has really amazed them, and that it still feels like developing on the 2020 iMac. Treat that as the main finding. The next session should start from what an M5 Ultra makes possible, not from the pieces below.

| Piece | Folder | Reaction |
|---|---|---|
| Meristem: ruffled walls around glowing buds, worlds within worlds | `meristem/` | liked, not amazed |
| Vessels: lit chambers in a spiral through veined tissue | `vessels/` | liked, not amazed |
| Grow: a skin of dividing cells, the only one that can be watched live | `grow/` (live), `skin/` (offline) | watched, no verdict |
| Wireframe: one self-renewing body drawn as lines | `wireframe/` | rejected on sight, do not resume |
| Infinity: endless journey | `../Sources/Infinity/` | stopped, kept for reference |
| The original organism | `../Sources/` | stopped, kept for reference |

Pictures and two short films are in `pictures/`.

## Why it still feels like the iMac

These are facts from this work, not excuses:

1. **Almost everything beautiful is a film, not a living thing.** The meristem takes about 3 s per 1080p picture. Neither it nor the vessels has a live window.
2. **The one live piece is small.** Grow is a single body on black at 1920x1080. This Mac drives a 5K screen.
3. **Much of the growing is done by the processor, or waits for it.** In one meristem picture of 18.6 million triangles, the processor spent 294 ms on the tree of organs, the GPU 80 ms on the skin, 145 ms went into the ray structure and 72 ms into light (960x540, 8 paths).
4. **Memory was hardly touched:** the live app peaked near 4 GB of 256.
5. **Time went into laws, measurements and reviews before anyone had looked.** The wireframe was measured for an hour before it was shown, and was then rejected in a minute.

## What this machine can do that was measured here

- Path-traced translucent tissue, 9 million triangles, at 4K: 45 ms with 1 path per pixel, 0.27 s with 16, 1.05 s with 64.
- Grow with 1 million cells: about 50 pictures a second at 1080p while the body renews itself about 11 times a second on another thread.
- The original engine at 4K: 8.5 to 11.6 times faster than the iMac; at 1080p 3 to 7 times; single-thread growth only about 2 times. The old app was capped at 30 pictures a second, so none of this could be seen.

## What was researched and never used (`research/`)

Not tried here, so treat every speed as unproven:

- **MetalFX denoised upscaling:** trace few paths at low resolution, show a clean picture at 4K or 5K.
- **Nested instancing, up to 31 levels:** real geometry inside geometry, for a zoom that never ends, live.
- **Growth and ray structures built entirely on the GPU,** in many small patches, rebuilding only what grew.
- **The neural accelerators in the M5 GPU cores:** small networks inside shaders, for example a neural cellular automaton.

## Suggested start for the next session (a proposal)

1. Begin with the machine. Fill the whole 5K screen, live, from the first hour. No films, no small window, no single object on black.
2. Put growth, geometry and light on the GPU together. If the processor has to touch each cell, change the design.
3. Show a rough live picture within half an hour, then at every step. Wait for a reaction before testing, measuring or polishing.
4. Make several very different rough experiments and drop quickly what does not amaze.

## The vision, in short

One living, interconnected organism with no beginning, end or single centre; inward into the micro world and outward without limit; mathematics (golden ratio, Fibonacci, recursion, symmetry) visible but not predictable; what dies feeds what is born; activity at every scale; translucent tissue lit from within; ivory and amber, restrained iridescence. True 3D. Meant to be projected.

Disliked: a trunk with twigs, ribbons, curls, tumbling objects, mirrored repetition, kaleidoscopes, overlays, heavy bloom, scenery with a blob in the middle, a collection of animated environments, daisies and sunflowers.

## Working rules

- Keep the original and Infinity unchanged. No commits, pushes or compatibility changes unless the artist asks.
- They judge by watching, not by reading reports.
- Say plainly what is slow, faked, typed in or untested.

## Building

Command Line Tools are enough. Shaders compile when a program starts, from the source folder, so the folder must stay. Large data is not in the repository:

- `grow`: `./build.sh`, then open `Grow.app`.
- `meristem`: `./build.sh`, then `./run try name t=58 spp=64` writes `tmp/name.jpg`. The first run computes `folds.bin` (about 20 s, 150 MB).
- `vessels`: `./build.sh`, then `./vessels grow` grows a body into `tries/`. The body of the pictures here (360 MB) is not included, and a new one will differ.
- `skin`: `./build.sh`; settings in `law.sh`. Every run is another individual: growth does not repeat exactly. The cause and a tested cure are known: read neighbours' food from a still copy, add contact forces as whole numbers, sort the division lists, save the `settled` count.
- `wireframe`: `./build.sh`, `./run grow`, `./run live`.

Some notes in these folders mention files that were left out.
