# MORPHOGENESIS

### A study in perpetual transformation.

An evolving digital organism governed by mathematics, inheritance, environmental interaction and the passage of time.

Developed in Swift and Metal for macOS. [How to run it](#running-morphogenesis).

![A body without a centre, its limbs reaching out into dark water](docs/pictures/body.jpg)

![Fans of film on curling limbs](docs/pictures/fans.jpg)

![Light behind the fibres of a limb, from near](docs/pictures/wall.jpg)

*Three moments of films that the camera of its own made.*

---

## The Concept

What would an organism look like if its existence were governed by the Fibonacci sequence?

Morphogenesis explores this question through a continuously evolving, three-dimensional artificial-life simulation.

Every branch inherits the mathematical principles of its predecessors. Every new structure emerges through local conditions, available energy, spatial relationships and genetic variation.

The organism grows, strengthens, competes, adapts, deteriorates and regenerates.

There is no predetermined final form.
There is no scripted conclusion.
There is no repeating animation.

Only the continuous consequence of what came before.

---

## Philosophy

Morphogenesis explores the relationship between mathematical order and organic complexity.

At its foundation lies a simple premise. Extraordinary complexity can emerge from a relatively small collection of governing principles.

The organism exists independently of its observer. Its development continues according to its own internal conditions, accumulating a history that influences every subsequent generation.

As structures disappear and new ones emerge, the identity of the organism persists.

This raises a fundamental question reminiscent of the Ship of Theseus.

If every part of a living structure is eventually replaced, what constitutes its identity?

---

## Mathematical Foundations

### Fibonacci Branching

Each branch follows an independent developmental sequence.

    5, 8, 13, 21, 34, 55, 89, 144, 233, 377, 610...

Upon reaching a developmental threshold, a new branch emerges while its parent continues growing.

Every descendant inherits this recursive principle.

### The Golden Ratio

    φ = (1 + √5) / 2
    φ ≈ 1.618033988749895

The golden ratio influences structural proportions, developmental scale and recursive relationships between generations.

### The Golden Spiral

    r(θ) = a · φ^(2θ/π)

Growth follows locally oriented three-dimensional spiral trajectories, with curvature and torsion developing throughout the organism's lifetime.

### The Golden Angle

    θ = 360° / φ²
    θ ≈ 137.507764°

Successive branches emerge around their parent's local axis according to the golden angle, introducing spatial distribution and organic asymmetry.

---

## Artificial Life

Morphogenesis incorporates a biological simulation in which individual structures participate in the development of the whole.

### Genetic Inheritance

Each branch carries a developmental genome containing 20 independently defined traits.

These influence:

- Growth velocity
- Branching characteristics
- Spiral curvature
- Structural thickness
- Symmetry and asymmetry
- Spatial sensitivity
- Energy collection
- Membrane formation
- Mutation probability
- Regeneration
- Biological longevity

Traits are inherited through generations, with bounded mutations introducing individual variation.

### Metabolism

The organism begins with a finite energy reserve and transitions toward environmental self-sufficiency.

Energy is collected, distributed and consumed through growth, structural maintenance, repair and regeneration.

Resource competition influences which structures flourish and which gradually recede.

### Biological Life Cycle

Individual branches transition through ten developmental states.

- Embryonic
- Growing
- Exploratory
- Mature
- Structural
- Dormant
- Senescent
- Dead
- Decaying
- Regenerating

The loss of individual structures contributes to the continuing development of the organism.

### Organic Membranes

Membranous structures emerge across and along existing limbs.

Their development responds to structural relationships, environmental conditions, available energy and spatial constraints.

Membranes can grow, thicken, perforate, tear, heal and deteriorate.

Broad fans emerge from individual limbs, introducing additional forms of organic surface development.

### Biological Memory

The organism retains information about its ancestry, developmental events, genetic mutations, structural damage and regeneration.

Its present form carries evidence of its accumulated history.

---

## Visual Direction

The artistic objective is a monumental, continuously evolving digital sculpture.

The intended visual language includes:

- Sweeping, interconnected structural forms
- Seamless organic branching
- Translucent ivory and champagne-colored tissue
- Amber internal bioluminescence
- Delicate perforated membranes
- Ruffled, scalloped and curled surfaces
- Fine recursive filaments
- Evolving networks of pores and veins
- Atmospheric depth and negative space

Light, material and structural detail respond to the underlying biological simulation.

The intended experience is contemplative, immersive and continuous.

---

## Autonomous Cinematography

An autonomous camera system explores the organism across multiple spatial scales.

From the overall architectural silhouette to the smallest emerging structures, the camera responds to biological activity, structural changes and previously observed regions.

The intended camera behavior includes:

- Continuous three-dimensional exploration
- Cinematic transitions between scales
- Discovery of emerging structures
- Observation of biological events
- Interior and exterior perspectives
- Spatial memory and rediscovery
- Dynamic focus and temporal magnification
- Seamless transitions between manual and autonomous control

The observer has no influence on the organism's biological development.

---

## Persistence

Morphogenesis is designed to preserve the continuity of an individual organism across application sessions.

The persistence system supports:

- Complete biological state serialization
- Deterministic continuation
- Automatic and manual saves
- Historical snapshots
- Individual organism identities
- Crash recovery
- Save verification
- Corruption detection
- Import and export

An organism can be preserved, restored and allowed to continue its developmental history.

Exact continuation has been tested on the current development platform. Cross-platform numerical equivalence remains subject to validation.

---

## Technical Architecture

Morphogenesis is a native macOS application with a modular architecture.

| Module | Responsibility |
|---|---|
| MorphoCore | Mathematical and biological simulation |
| MorphoRender | GPU geometry, materials and rendering |
| MorphoCamera | Autonomous cinematography and spatial observation |
| MorphoLive | The running life: simulation, saves, time and observation together |
| Morphogenesis | Native application and presentation |
| morpho-tool | Diagnostics, simulation and benchmarking |

### Technology

- Swift
- Apple Metal
- AppKit
- AVFoundation
- Swift Package Manager
- Swift Testing

The project is designed without third-party runtime dependencies.

### Engineering Principles

- Deterministic biological development
- Independent random number streams
- Fixed simulation timesteps
- Separation of simulation and rendering
- Incremental geometry updates
- Bounded resource consumption
- Reproducible testing
- Long-duration operational stability

---

## Running Morphogenesis

### What It Needs

- macOS 13 or later.
- Apple's Command Line Tools: `xcode-select --install`. Xcode is not needed, nor any other package.
- A GPU that can do Metal. It is made and measured on an Intel Core i5-10600 with a Radeon Pro 5300 (4 GB). On Apple silicon it has never been tried, see [ARCHITECTURE.md](docs/ARCHITECTURE.md#apple-silicon).

### Start It

Double-click `Morphogenesis.command`. The first time it builds `Morphogenesis.app`, which takes a minute or two, and then opens it. After that the app can be opened by itself. A newly built app stays dark for a quarter of a minute or more at its very first start.

Or in a terminal:

```
scripts/build-app.sh
open Morphogenesis.app
```

The first start shows a life that has already grown for a while, after some seconds of darkness. It goes on from where it was at every later start. There is nothing to do but to watch.

**If you have a life from an earlier version**, it goes on in its old kind, with one trunk that all else hangs on. To see growth without a centre, begin a new life: *Life > New Life…* in the menu bar. It asks first and saves the present life, which you can go back to with *Load…*.

### The Most Important Keys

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

### Where to Read On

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

### Tests

`scripts/test.sh` runs the tests, `scripts/validate.sh` all automated checks. How far both are green is said in [PROJECT.md](docs/PROJECT.md#state).

---

## Development Status

The first version is complete.

| Phase | Status |
|---|---|
| Mathematical foundations | Complete |
| Recursive three-dimensional growth | Complete |
| Genetics and biological simulation | Complete |
| Spatial awareness and environmental interaction | Complete |
| Metabolism and regeneration | Complete |
| Organic membranes | Complete |
| Structural fans | Complete |
| Persistence and recovery | Complete |
| Metal rendering geometry | Complete |
| Materials, lighting and atmosphere | Complete |
| Membrane and filament rendering | Complete |
| Autonomous cinematography | Complete |
| Native application and controls | Complete |
| Performance and endurance validation | Measured for lives of about 17 hours, not for months |
| Exhibition refinement | Open: long runs in full screen, final colours, membranes between limbs |

What is not good, not done or not known is written down in [LIMITATIONS.md](docs/LIMITATIONS.md). The project has not yet been proven as an unattended exhibition.

---

## Development Methodology

Morphogenesis is a human-directed, agent-assisted software engineering project.

The artistic concept, mathematical objectives, architectural constraints and visual direction are established through human authorship.

AI-assisted development agents participate in implementation, independent code review, experimental validation, performance profiling and iterative refinement.

The engineering process incorporates:

- Specification-driven development
- Automated regression testing
- Independent implementation reviews
- Deliberate fault injection
- Deterministic state verification
- Long-duration biological simulations
- Performance and memory profiling
- Visual comparison against artistic references

The development process itself is an exploration of how human creative direction and autonomous computational engineering can collaborate.

---

## Exhibition Vision

Morphogenesis is intended to exist as a continuously developing digital installation capable of operating over extended periods.

Future exhibition possibilities include:

- Large-format gallery installations
- Architectural projection
- Ultra-high-resolution displays
- Immersive environments
- Independent evolving specimens
- Generative cinematic works
- Archival studies of biological development

A returning observer may encounter an organism that has continued to develop throughout their absence.

Its history remains continuous.
Its form remains uncertain.

---

## Project Status

**Version:** 1.0

**Platform:** macOS

**Primary languages:** Swift and Metal Shading Language

**Category:** Generative Art · Artificial Life · Computational Geometry

---

*An exploration of existence through perpetual transformation.*
