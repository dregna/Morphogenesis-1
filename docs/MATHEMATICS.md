# Mathematics

The laws by which the organism grows, with their numbers. The numbers are those of new lives, `SimConfig.endless`, unless said otherwise. All of them stand in `Sources/MorphoCore/SimConfig.swift` and `Succession.swift`, and the file that applies a law is named beside it. Lengths are in units of the world, times in simulated seconds, angles in radians.

What these laws make is not laid down anywhere. No form, no outline and no last state is given.

## Constants
`Constants.swift`, `GoldenSpiral.swift`

- φ = (1 + √5) / 2 = 1.618033988749895
- Golden angle: 2π / φ² = 2.39996 = 137.5078°
- Golden spiral: r(θ) = a · e^(bθ), with b = 2 ln φ / π. So r(θ) = a · φ^(2θ/π), which grows by φ with each quarter turn.
- Its length from the pole: s = r · √(1 + b²) / b. Its curvature there: κ(s) = 1 / (b · s).

## The Fibonacci clock of a limb
`FibonacciClock.swift`, `Organism.swift`

Each limb has its own clock, which goes by its length and by nothing else. It bears a child when its length reaches

    unit · F(n)      n = 5, 6, 7, …      F: 5, 8, 13, 21, 34, …

where unit = `fibonacciUnit` (1) · the limb's inherited threshold scale · the limb's scale. F(n) is worked out as whole numbers as far as is asked, exactly up to F(78), and not taken from a table.

- A step from length L₁ to L₂ makes all milestones in (L₁, L₂] happen, open below and closed above. So none happens twice and none is left out, however long the step.
- A threshold is worked out from its index each time, so no error adds up.
- The length itself is a function of time, anchor + velocity · time since then, and not a running sum. The time of a birth is worked out from it and laid on a grid of 2⁻³⁰ s. Births at the same moment go by the parent's number.
- The parent goes on growing after each birth. The child begins at length 0 with a clock of its own.
- Hunger makes a limb slower and so puts a milestone off. It never moves or skips one.

With the reference law alone (`SimConfig.referenceLaw`: children as large as parents, no variation, no steering, no energy) the example of section 05 of the specification comes out exactly.

## Children
`BranchOrigin.swift`

A child starts on the centreline of its parent, exactly at the length of the milestone.

- **Direction about the parent:** the golden angle on from the last child, ± 0.06 (3.4°) by chance. It leans away by 0.9 from the parent's course.
- **Scale:** σ′ = σ − max(0, σ − 0.12) · (1 − 1/φ). That is a step by φ which settles at 0.12 instead of going to nothing. Scale multiplies thresholds, velocity, girth and bends, so a small limb is the same law at another size.
- **Winding:** the other way round than the child before.

## The course of a limb
`Trajectory.swift`, `Frame.swift`, `Centreline.swift`

A limb is laid down in cells of 0.1 · scale, once and for all: what has grown does not move. In each cell the frame turns by an exact arc, without twist (parallel transport by Rodrigues' formula).

- A limb is a chain of sections of golden spirals. In each the radius of curvature opens to φ⁴ times what it began with, which is one whole turn: R grows by b for each unit of length. It begins with 2 times the scale, or with 9 · scale² if that is more, as it is for limbs above a scale of 0.22, so that a stout limb has room in its own bend. How far it opens varies by up to a fifth from section to section. Then the next section begins, with its plane turned by the golden angle about the limb. Sections go over into each other within 4 · scale.
- A torsion of 0.12 per unit takes the spiral out of its plane.
- Curvature is never more than 0.625 / scale.
- **Ends:** when a limb comes to its close it winds up in a spiral like a young fern, by 1.02 to 1.95 turns, or, about one in three by its genome, stays open with 0.12 to 0.35 of a turn and may carry a fan.

## What a tip senses
`Steering.swift`

Eight directions around the course of the spiral, each 0.6 away from it, are weighed against that course:

    score = (0.25 · inherited direction + free space + energy + likeness to the spiral + 0.15 · variation
             − crowding − 2 · risk of collision − 0.25 · bend) / 3.4

All parts lie between 0 and 1. A soft choice (softmax, 5) among them gives a curvature that is added to that of the spiral, at most 0.25 / scale. A tip senses as far as 2 · scale. Dead tissue, films and fans are in the way as well. So the spiral prevails and what is there already bends it.

## Girth
`Structure.swift`

Pipe model: a limb has to carry the cross-sections of all that stands on it.

    r(s)ⁿ = own(s)ⁿ + Σ over children beyond s      n = 2.5

- Behind the tip, which has 0.06 · scale, a limb widens with the power 0.9 of the distance.
- A child counts with its cross-section, and with one for the load, which goes with the cube root of its mass.
- Age and the flow of energy make it stouter, gradually. A living limb never becomes thinner. Withering and decay take tissue away from it, by laws of their own.

## Energy
`Energy.swift`, `Environment.swift`

- A seed has a reserve of 258. After that the body lives by what it collects.
- The water has cells of 5 units. Eight slow waves, 25 to 60 units long, with periods from 7 to 30 minutes, make some places richer than others. A cell that was drawn on recovers in about 240 s. The supply that the whole body shares is 14.3 a second.
- Growth costs 0.03, upkeep 0.01 and collecting gives at most 0.1, in units a second that go by size and vigour. Energy passes along the limbs, and e^(−d/80) of it is left after a distance d.
- What a limb has makes its vigour, and vigour its pace. One that starves for long closes, dies and decays.
- Budgets (6,000 living, 1,500 growing tips, 12,000 present) are no walls: as they are used up, everything gets dearer. Where want lasts for eight generations, or the body is full, a milestone bears a bud that rests until it is fed (`Bud.swift`).

## Death and what comes after
`Lifecycle.swift`, `Regeneration.swift`, `Archive.swift`

- Lifespan: 2,400 · scale^0.8, times 0.6 to 1.5 by its genome.
- A dead limb stands for 150 · (0.5 + scale) s, then decays from the tip inward in 700 · scale s. What its tissue held goes back into the water. A scar stays on its parent.
- What is gone becomes a short record, so that descent can be traced back to the seed.
- Growth centres open on vigorous living tissue that has room around it. There is no fixed number of them at a time: that is left to energy, room and budgets. But one limb has at most 12 places that bear or have borne another (long axes that lead or endure have more). Beyond that, new ones open only from the scars of old ones.

## Heredity
`Genome.swift`

Twenty traits, each a factor within bounds. A child has its parent's, and each changes with a chance of 0.25 (itself a trait) by a normal deviate cut off at 3σ. Changes are kept in all descendants. In heirs, see below, deviations go back by 1/φ from one to the next.

## Films
`Membrane*.swift`, `Fan*.swift`

- **Webs** stretch between two limbs. Eight things are weighed: nearness, kinship, curl, low tension, equal pace, age, energy and space. Beyond 0.6 of 1 a web may begin. At most 400.
- **Fans** stand on one limb. 13 = F(7) ribs leave it along golden spirals. A margin can grow to φ times the length it would need, and the surplus lies in folds. At most 200.

## No centre and no end
`Succession.swift`

A life began with one trunk once, and everything hung on it. New lives have no such limb.

- **What has grown stays.** No limb dies of hunger or of age, and none draws in. Hunger only brings it to rest, in its full form (`Succession.dusk`).
- **The lead passes on.** Up to four axes of full scale lead. Such an axis may bear an **heir** at a milestone from F(9) = 34 on, which keeps the full scale. Each begins to come to its end at 70 to 130 units, as long as another goes on, and then ends in a last wide spiral (`axisReach`); 180 units were the longest seen. It stands on while its heirs grow beyond it.
- **No limb becomes a trunk.** The girth of every limb levels off by its scale, so that a child in its prime is finer than its mother by about φ (`girth`).
- **It grows outward.** Tips that lead turn a little away from where the body came from (`outward`), so that it does not close up into a ball.
- **Fresh ground is as richly clothed as old.** Each limb on an axis bears no more than 80 limbs, itself counted (`family`), and side limbs end at some 45 units times their scale (`reach`). Beyond that a milestone bears a resting bud. So no stretch uses up what the next will need.
- **What has to go goes unseen.** No computer holds a body that only grows. About 2,500 s after a stretch was laid down it gives way, with all that stands on it, and where the lead has passed on so does the side that is left behind. Which side that will be is settled 1,700 s before. What has given way stands there as before, in full form and full light, but takes no more part in life. The picture leaves it out as soon as it is out of view, never while it is seen (`Departed`), and the organism forgets it 3,000 s after it gave way, or sooner if there is more than 80 % of what can be held. The organism knows nothing of the camera, so its life does not depend on who looks. Where the body then begins, it comes out of the dark over 56 units.

So the body moves on for ever. The seed goes like everything else, and all that is left of it is the record of descent. Two lives of 20,000 s had no trend, see [BENCHMARKS.md](BENCHMARKS.md#growth-that-stays).

Lives of earlier versions keep the rules they were born with: those from 25 and 26 December 2026 with three axes as stout as trunks, limbs that die and draw in, and an oldest end that breaks off as a hollow stump, `SimConfig.standard` with one trunk that grows for ever more slowly, and `SimConfig()` for the very first.

## Time and chance
`RandomStream.swift`, `Organism.swift`

- One step is 0.1 s, always. Energy, girth and films are looked after every 16 steps.
- Chance comes from xoshiro256**. Each use has a stream of its own, seeded by splitmix64 of the seed and a label (FNV-1a). Each limb has its own by its descent, so that nothing that happens in one shifts the chance of another.
- The same seed, settings and number of steps give the same life to the bit. The laws alone do not depend on the length of a step (they were tried with several). With steering they do, since a tip senses once a step, so the step is part of the rules.

## In the picture
`Sources/MorphoRender`

What is only drawn follows the same relations, but never acts back on growth. Strands are bundles of strands, each finer by φ³. The cells of the lace on films are finer by φ³ from level to level. A limb swells by at most 4.5 % of its girth, in waves of 28 s that go with the flow of energy.
