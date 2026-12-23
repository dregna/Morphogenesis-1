# Membranes between limbs: findings and proposals

**Status: set aside on 22 December 2026, to be taken up again once the organism has been seen through the autonomous camera.** None of the proposals below is built. The project's membranes are those of commit `340d4bf`.

"Web" means a membrane between two limbs. "Fan" means a sheet on one limb. D is the longest side of the body's box, about 80 to 105 units.

## Question
Why are webs so little seen: because of the biology, the geometry or the camera?

## Answer
Seen as a whole body, mainly because large webs almost never begin. The three causes multiply, so their shares are given on a logarithmic scale. They are indicative.

| frame | biology | geometry | camera |
|---|---|---|---|
| whole body | 51% | 32% | 17% |
| half body | 45% | 28% | 28% |
| close | 41% | 25% | 34% |

With a stricter idea of what biology could give (only the best three webs), geometry leads for the whole body and the camera leads close up.

- **Biology.** A limb tries one fixed place with one nearest relative. Of 15,002 such looks between stout limbs in six lives, 33 led to a web. The limit of 400 membranes is never reached. There is room under today's rules for about 18 times the area that grows.
- **Geometry.** Half of each web lies inside its limbs. The drawn edge cuts away half of the rest, because it hangs back by a share of the web's whole length, the buried part included. Other limbs hide about two thirds of what remains.
- **Camera.** The best whole-body view found gives one web 1.6% of the picture. In closer frames the best view shows 6 to 11 times as much web as a random one.

Measured on seeds 1 to 6 at 1,200, 2,500, 4,000 and 6,000 s.

## Proposals
### 1. Let stout limbs seek the best place (biology)
A limb of radius 0.8 or more samples places along itself against its mother and stout near kin, and keeps the one with the most clear area. Stout limbs may span 8 times their size, not 5. Each great web alive raises the bar for the next. Values are in `trial-config.json`.

Chosen on seeds 1 to 6, then checked on fresh seeds 7 to 12, over 1,000 to 6,000 s:

| | seeds 1-6 today / trial | seeds 7-12 today / trial |
|---|---|---|
| greatest web, mean drawn area | 41 / 97 | 42 / 98 |
| time with a web over 0.02 D² | 4% / 21% | 3% / 18% |
| lives that ever had one | 1 / 3 of 6 | 1 / 5 of 6 |
| living limbs, mean | 2,013 / 1,953 | 1,991 / 1,970 |
| fewest living limbs, mean of lives | 1,184 / 1,063 | 1,003 / 929 |

About four fifths of the silhouette stays bare limb, as today. The search costs 0.06 to 0.11 ms a step.

### 2. Tie the drawn edge to the web's open length (renderer only)
Hang = min(arch × gap, 0.36 × open length); scallops at most 0.10 × open length. Drawn area +13%, visible +17% on the same organisms. Some threads become sheets.

### 3. Let the drawing follow the size of a web (renderer only)
Not tried yet. Today every web has five scallops, its arcs stop at 40, and its detail follows the finer limb. On great webs the parallel ribs look like a ladder and the film is rather grey. Ribs should fork, and scallops, arcs and grid should follow width and length.

### 4. Camera
Treat a great web as an event: rank webs by the area other limbs leave clear, frame at 0.35 to 0.7 D, look through the film toward something lit.

## What must stay
Fibonacci branching and golden spirals; equal arc length on both limbs and the checks against folding; kinship limits and payment by both limbs; determinism. New settings must default to off, so that saved organisms go on under their old rules.

## Open questions, to settle before adopting proposal 1
- Do great webs deepen lows of the population? They were deeper in most trial lives. Seed 3 fell to 119 living limbs while it bore the largest web, then recovered. Today's rules also reach 520.
- How often do later limbs grow through a great web? Not measured.
- Will it fit the frame? The dearest view known takes about 30 of 33 ms (seed 1 at 900 s, eye -0.104, 14.550, 2.128, target -2.013, 16.087, -3.348, 35 degrees).
- Torn stout webs rose from about 1% to 8-9%.
- Lives beyond 6,000 s were not looked at.

## Material in `docs/proposals/membranes/`
- `trial.patch`: proposals 1 and 2 with the code that measured them, against commit `e969b4284610e500e9fa664784388ad2e8e79b52`. A trial, not reviewed code.
- `trial-config.json`: the values used.
- Pictures: `1` best view today and in the trial, same seed and age, though the lives diverge; `2` the largest web, on the body at its low of 119 limbs; `3` the same organism with only the edge rule changed; `4` looking through a great web, and a trial life without one.

## When taking it up again
1. Watch the organism through the camera, note where webs are missed and where open space matters more.
2. Settle the open questions with the trial patch.
3. Decide on each proposal by itself: 2 and 3 change only the drawing, 1 changes how organisms develop.
