# MORPHOGENESIS

A living form that grows by itself, in real time, and is never finished.

It begins as one seed. Its limbs bear others at the lengths of the Fibonacci numbers, bend along golden spirals and turn by the golden angle from one to the next. They compete for energy, close, die, decay and are followed by others. A camera of its own travels through the body and decides where to look. Nothing of the form is drawn beforehand: each seed gives another life.

It is an application for macOS, in Swift and Metal, without any outside package.

![A body without a centre, its limbs reaching out into dark water](docs/pictures/body.jpg)

![Fans of film on curling limbs](docs/pictures/fans.jpg)

![Light behind the fibres of a limb, from near](docs/pictures/wall.jpg)

*Three moments of films that the camera of its own made.*

## What it needs

- macOS 13 or later.
- Apple's Command Line Tools: `xcode-select --install`. Xcode is not needed, nor any other package.
- A GPU that can do Metal. It is made and measured on an Intel Core i5-10600 with a Radeon Pro 5300 (4 GB). On Apple silicon it has never been tried, see [ARCHITECTURE.md](docs/ARCHITECTURE.md#apple-silicon).

## Start it

Double-click `Morphogenesis.command`. The first time it builds `Morphogenesis.app`, which takes a minute or two, and then opens it. After that the app can be opened by itself. A newly built app stays dark for a quarter of a minute or more at its very first start.

Or in a terminal:

```
scripts/build-app.sh
open Morphogenesis.app
```

The first start shows a life that has already grown for a while, after some seconds of darkness. It goes on from where it was at every later start. There is nothing to do but to watch.

**If you have a life from an earlier version**, it goes on in its old kind, with one trunk that all else hangs on. To see growth without a centre, begin a new life: *Life > New Life…* in the menu bar. It asks first and saves the present life, which you can go back to with *Load…*.

## The most important keys

| Key | |
|---|---|
| SPACE | Pause the life |
| M, A | Take the camera in hand, give it back |
| W | Show the whole body |
| H | Controls |
| R | Research: numbers and events of this life |
| P | Capture a picture |
| S, L | Save, load |
| F, Esc | Full screen, and out of it |

All of them, the mouse, the dials and the launch options are in [CONTROLS.md](docs/CONTROLS.md).

## Where to read on

| | |
|---|---|
| [CONTROLS.md](docs/CONTROLS.md) | How to use it |
| [LIMITATIONS.md](docs/LIMITATIONS.md) | What is not good, not done, or not known |
| [MATHEMATICS.md](docs/MATHEMATICS.md) | The laws by which it grows |
| [ARCHITECTURE.md](docs/ARCHITECTURE.md) | How the program is made |
| [PROJECT.md](docs/PROJECT.md) | State of the work, decisions, what verifies what, how to go on |
| [BENCHMARKS.md](docs/BENCHMARKS.md) | What it costs, measured |
| [VISUAL-REVIEW.md](docs/VISUAL-REVIEW.md) | How the picture was judged and changed |
| [SPEC.md](docs/SPEC.md) | What was asked for |

## Tests

`scripts/test.sh` runs the tests, `scripts/validate.sh` all automated checks. How far both are green is said in [PROJECT.md](docs/PROJECT.md#state).
