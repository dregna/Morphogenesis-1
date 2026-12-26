# Architecture

## The parts

```
MorphoCore      the organism: growth, energy, death, saves. No Metal, no windows
   ↑
MorphoCamera    the autonomous camera. Sees copies of the world, never the organism itself
   ↑
MorphoRender    the picture: Metal, shaders, films and picture files
   ↑
MorphoLive      a running life: the clock, saving, settings, numbers. No windows
   ↑
Morphogenesis   the application: window, keys, panels
morpho-tool     the same without a window: pictures, films, measurements, long runs
```

Each knows only what stands above it in this list. Some 31,000 lines of Swift and Metal, in `Sources/`. The tests are in `Tests/`, a target for each of the first four parts, and `TestLives` with lives that several of them watch. There are no dependencies from outside (`Package.swift`).

**The rule behind it:** nothing that looks at the organism may change it. That is why the camera has only copies, why the picture has only changes sent to it, and why tests compare lives that were watched in different ways bit by bit.

## MorphoCore

- `Organism` holds the limbs and does one step of 0.1 s. `Branch` is a limb, `Centreline` its course, `FibonacciClock`, `Trajectory`, `Steering`, `Structure`, `Energy`, `Lifecycle`, `Regeneration`, `Bud` the laws, `Succession` how the lead passes on.
- `SimConfig` has every number of the laws. A life keeps the settings it was born with, in its save. `forNewLives` says what new ones get.
- `SpatialHash` finds what is near a tip. Places in it are kept relative to blocks of 4,096 units, so that a body may go as far as it likes.
- `Membrane…` and `Fan…` are the films. `Genome`, `RandomStream`: heredity and chance.
- `SaveFile` is one save: a versioned file with sections for the organism, the camera and the picture, compressed (LZFSE), with checksums. `SaveStore` is the folder: saves by hand, five autosaves, 24 snapshots, the log of limbs that are gone, and the marks by which a session that broke off is known.
- `StateDigest` puts the whole state into one number. The tests compare by it.

What each law says is in [MATHEMATICS.md](MATHEMATICS.md).

## MorphoCamera

- `WorldObserver` takes a sample of the organism, `WorldView` works out of it what the camera needs: regions, a tree of solids for rays, a map of free places, insides of coils and halls.
- `InterestModel` weighs regions and gives reasons, `CameraMemory` knows what was seen, `ShotGrammar` has the nine behaviours: establish, approach, follow, traverse, observe, microscopic, reveal, circumnavigate, discover.
- `Planner` looks for a way in small steps, over several frames. `ViewScout` asks by rays what would be in view. `CameraBody` moves the eye with limits of speed, acceleration and turning. `ManualCamera` is the hand.
- `TemporalDirector` sets how fast time goes in Cinematic Time.

## MorphoRender

- `SceneBuilder` finds what has changed since the last state and makes a `SceneDelta` of it. `NodeStore` and `MembraneStore` keep the scene on the GPU. So what is sent goes by what grows, and not by how much there is.
- The skin of limbs is made on the GPU from points of their centrelines. A finer or coarser form is chosen by its size in the picture.
- The scene has an origin near the body and is sent anew when that has gone more than 4,096 units from it. So the numbers on the GPU stay exact.
- **Passes:** breathing (girths of this moment), shadows (a near and a wide map), depth, occlusion, limbs, films, filaments and hairs, then lens, bloom and film. `Presenter` brings it into the window, `Offscreen` into a file.
- **Profiles** (`RenderProfile.swift`): development 1280 × 720 without lens and hairs; interactive 1920 × 1080; exhibition 3840 × 2160 as usual and up to 5120 × 2880, with finer shadows, lens and form.
- `LookConfig` has every number of the look, `Palette` the palettes.
- The 14 shader files are copied as they are and compiled when the program starts. This is because the Command Line Tools have no compiler for Metal.

## MorphoLive and the application

Who does what, and on which thread:

| | |
|---|---|
| `SimulationRunner` | Has the organism on a queue of its own. It is told how many steps to have taken, never how. It hands out changes of the scene and views of the world |
| `LifeClock` | The moment that is on display. The organism is up to three updates ahead of it. If the machine cannot keep up the life goes more slowly. It never leaps and never owes time |
| `Stage` | Brings camera, time and scene together for one frame |
| `FrameLoop` | Draws on a thread of its own. Without a window to be seen it draws nothing, and the life goes on |
| `ResolutionControl` | Development and interactive: draws a little smaller, by steps of 5 %, when the GPU is late |
| `LifeKeeper` | Saves on a queue of its own. The organism stands still only while it is copied |
| `Session` | Which life there is: starting, loading, leaving, a new one |
| `Diagnostics` | The numbers of Research |
| `FilmMaker` | A film of what comes next, from a copy of the life |
| `Trial` | The app trying itself (`--autotest`) and measuring (`--measure`) |

## Rules for whoever changes something

- A saved life must go on as it was. A new rule of growth needs a setting whose value for old lives leaves them as they are. `earlierLivesAreTheSameToTheBit` watches over it.
- The numbers of enumerations that are in saves never change. A new field in the binary parts of a save raises `SaveFile.formatVersion`. A new setting in `SimConfig` or `Succession` does not: it needs its line in `init(from:)`, and a life without it takes the value given there.
- A new look dial is one line in `Dials.swift`, and panel and settings follow. A new command needs a case with its title and key in `Shortcuts.swift`, a place in the list of `MainMenu.make` there, and what it does and when it can be chosen in `SessionCommands.swift`. For a button it also needs a line in `ControlPanel.swift`.
- Colours belong in `Palette.swift` and `LookConfig.swift`.

## Apple silicon

**It has never been built or run on Apple silicon.** What can be said from reading the code:

- The package names no processor, and Swift builds it for the machine it is on. No shader uses what only one maker's GPUs have. So it should build and run, but that is an expectation.
- `scripts/build-app.sh` builds for the machine it runs on, not for both kinds.
- Lives might not be the same to the bit. The laws use sine, exponential and power functions, whose last digit may differ between processors. Tests with stored digests would show it.

What to do first there: `scripts/validate.sh`, then `morpho-tool bench` with all profiles, and one life of the same seed on both machines.

What could be gained afterwards, none of it begun or measured:

- Memory shared by processor and GPU would spare the copies of the scene. Nothing asks for that yet (`hasUnifiedMemory` is not used).
- GPUs that draw by tiles could keep depth and other passing pictures in tile memory.
- A stronger GPU: exhibition in real time, or 60 frames a second and more.
