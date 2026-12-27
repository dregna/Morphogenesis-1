# Controls

Everything here acts on how the life is watched, unless it says otherwise. No key, dial or camera ever touches the organism that is there. Its biology is set only for a life that is yet to begin.

## Keys

| Key | |
|---|---|
| SPACE | Pause the life, or let it go on. The camera can still move |
| A | The camera leads itself |
| M | The camera is in your hand |
| W | Show the whole body |
| H | Show or hide the controls |
| R | Show or hide Research |
| P | Capture a picture |
| S | Save |
| L | Load |
| 1, 2, 3 | Development, interactive, exhibition quality |
| F | Full screen |
| Esc | From the panel back to the picture, or out of full screen |
| Tab | From one control to the next, while the panel is open |
| Cmd-Q, Cmd-H | Quit (the life is saved first), hide |

All but Esc and Tab are in the menu bar too.

## The camera by hand

| | |
|---|---|
| Drag | Go around what is in the middle |
| Right drag, or Option and drag | Look about |
| Scroll or pinch | Nearer or farther |
| Arrow keys | Fly left, right, ahead, back |
| Shift and up or down, or Page Up and Page Down | Rise, sink |

After two seconds without moving, the cursor hides.

## Menus

- **Life:** New Life, Save, Load, Import, Export. *Save by Itself* every 1, 3, 10 or 30 minutes (3 as usual). *Catch Up at Start with Time Away* lets the life grow on for the time the app was closed, by 1,200 simulated seconds at the most. It is off as usual.
- **Time:** Pause. *Cinematic Time* goes slowly where something rare or fine is seen and fast when the whole of a large body is in view, a quarter to ten times as fast as real time. *Real Time* goes by the clock.
- **Pictures:** Capture Picture, Record What Is Seen, Film What Comes Next, Show Pictures and Films.
- **View** and **Edit:** what the keys above do, and the usual commands for text.

## The panel (H)

It is made of sections that open and close.

- **Life:** how fast it goes, 0.25 to 8 times.
- **Camera:** how fast it goes, 0.25 to 3 times.
- **Rendering:** the three qualities. Exhibition is for pictures and films. On the GPU this was made for it does not run in real time.
- **Pictures and Films:** pictures with a longest side of 3,840, 5,120 (as usual) or 7,680 pixels. Films of 10 s, 30 s, 1, 3 or 10 minutes, with 1,080, 1,440 or 2,160 lines, at 30 or 60 frames per second. The panel says before how large a film will be. *Record* takes what is on the screen as it goes by. *Film What Comes Next* draws every frame with full care, however long that takes. It uses a copy of the life, which rests in the meantime.
- **Palette:** five to choose from. A saved life keeps its own.
- **The look:** the dials below. *All of the Picture as Usual* puts them back.
- **The Next Life:** seed and biology of a life to come.

### Dials for the look

They act at once. The panel shows each in percent of what is usual, so 100% is as usual. That is the palette's own value. Where a palette stands higher than usual, the steps above 100% are smaller.

| Section | Dial | From | To |
|---|---|---|---|
| Surface | Relief of Strands | 0% | 200% |
| | Difference of Strands | 0% | 300% |
| | Loose Hairs | 0% | 125% |
| Material | Sheen | 0% | 400% |
| | Velvet | 0% | 250% |
| | Color of Age | 0% | 167% |
| Inner Light | Inner Light | 0% | 250% |
| | Crests of Energy | 0% | 250% |
| | Embers | 0% | 244% |
| Air | Density of the Air | 0% | 250% |
| | Light from Above | 0% | 286% |
| Webs and Fans | Density of Film | 19% | 269% |
| | Iridescence | 0% | 250% |
| | Width of Lace | 0% | 250% |
| | Light in the Margin | 0% | 250% |
| | Breath | 0% | 250% |
| Picture | Exposure | 40% | 250% |
| | Bloom | 0% | 300% |

### The next life

A life keeps what it was born with. These dials say with what the next one will be born. But for the first and the third the panel shows them in percent of what is usual.

| Dial | From | To | What it does |
|---|---|---|---|
| Branching Thresholds | 5, 8, 13 … | 13, 21, 34 … | At which Fibonacci number the first child comes |
| Fibonacci Scale | 100% | 160% | Length of one unit of the Fibonacci numbers |
| Golden Angle Variation | ± 0.0° | ± 20.1° | How far a child may stand beside the golden angle (± 3.4° as usual) |
| Spiral Curvature | 60% | 150% | How tightly limbs wind |
| Torsion | 0% | 300% | How far they leave the plane |
| Thickness | 60% | 160% | How stout they are |
| Mutation | 0% | 150% | How far children differ from their parents |
| Growth Velocity | 50% | 120% | How fast tips grow (100% is 0.2 units of length a second) |
| Density of Webs | 0% | 200% | How readily films form between limbs |

- **Seed:** the same seed and the same settings give the same life. An empty field leaves it to chance.
- **From the Seed** shows it from its first moment. **Already Grown** lets it grow in the dark to 900 s first. That is the usual way.
- *New Life…* asks first, and saves the life that is there. It is in the menu *Life* too.
- **A life saved by an earlier version** goes on by its old rules, with one trunk. Growth without a centre comes only with a new life.

The limits are where they are because beyond them lives became crowded or ran out of hand, see [LIMITATIONS.md](LIMITATIONS.md).

## Research (R)

Numbers of the life in eight groups: its seed, age and pace; how many limbs there ever were, live, grow, rest, age, are dead or gone; what has happened since the beginning; where its energy is; what the camera looks at and why; what the picture costs; the simulation and the memory.

Below is the log of events, each with a number of its own such as `BRANCH-000184`. Choose one, and *Trace Back* shows the way from its limb back to the seed.

## Where things are kept

| | |
|---|---|
| `~/Library/Application Support/Morphogenesis/Saves` | What was saved by hand, and lives that were left for another. Never deleted by the app |
| … `/Autosaves` | The last five |
| … `/Snapshots` | Up to 24, spread over the whole life |
| … `/archive.log` | Limbs that are gone, up to 64 MB |
| `~/Pictures/Morphogenesis` | Pictures |
| `~/Movies/Morphogenesis` | Films |

Lives are files that end in `.morpho`. They can be exported, moved to another Mac and imported.

If the app was broken off, the next start goes on from the newest save that is sound. If none can be read it says so and asks. It never begins another life in silence.

## Launch options

`Morphogenesis.app/Contents/MacOS/Morphogenesis --help` lists them.

| Option | |
|---|---|
| `--mode observer\|manual\|research` | How it starts |
| `--seed N`, `--begin genesis\|continuum` | For a new life only. One that is there goes on |
| `--load FILE` | Copies a life in and goes to it |
| `--folder FOLDER` | Keeps the lives there instead |
| `--windowed`, `--size WxH` | In a window |
| `--profile development\|interactive\|exhibition` | Quality |
| `--time cinematic\|realTime` | Pace |
| `--palette NAME` | Palette, `--help` has the names |
| `--autotest SECONDS` | The app tries itself: keys, dials, saves, pictures, films, a new life. Writes `report.txt` and pictures. It ends with 0 if all is well, 1 if something failed, and 3 if not all could be tried |
| `--fault NAME` | With `--autotest`: plants a fault, to see that it is found |
| `--measure SECONDS`, `--every SECONDS` | Measures frames |
| `--output FOLDER` | Where reports and pictures of these two go |

`--autotest` and `--measure` use a folder of their own if they are given none, so they leave your life alone. Arguments that make no sense are told and end the program with 2.

## The tool

`swift build -c release --product morpho-tool`, then `.build/release/morpho-tool`:

| Command | |
|---|---|
| `grow` | Lets a life grow without a picture and prints how it fares by age |
| `still` | Draws pictures of one life |
| `journey` | The camera watches a life: contact sheets, films, statistics |
| `clip` | Films along a way from one pose to another |
| `bench` | Tests 01 to 05 of the specification, see [BENCHMARKS.md](BENCHMARKS.md) |
| `soak` | A very long life with its saves |
| `axes` | How a life of today spreads over its limbs: how many live, how wide the body is, and the share of its greatest limbs |

Without a command it prints all options. Mind that the tool and the app begin with different lives: `still`, `journey`, `grow`, `bench`, `soak` and `clip` take the earlier rules with one trunk, unless `still` and `journey` are given `--life endless` or `grow` and `soak` a file with `--config`. A saved life can be loaded with `--load` in all but `grow`. In `bench` any test then measures that life, and test 05 needs one.

A file for `--config` is JSON with the settings that differ from `SimConfig()`, the rules of the very first lives, for example `{"firstThresholdIndex": 4}`. It does not build on those that the tool takes without a file (`SimConfig.standard`): for these the file also needs `{"founderReach": 55, "youthfulSubstance": 0.2, "youth": 55}`. For a life without a centre it needs all that `SimConfig.endless` sets, but `founderReach`. All settings and what they mean are in `Sources/MorphoCore/SimConfig.swift`. Settings that make no sense are refused.
