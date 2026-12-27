# Limitations

What is not good, not done or not known, as of 25 December 2026. First what one sees, then what one meets in use, then what only shows after long times or on other machines. Figures come from trials of single lives, and other seeds may do better or worse.

Two things were set aside by decision and are not worked on: the palettes, and the membranes between limbs.

## In the picture

**The six views** that were wished for, see [VISUAL-REVIEW.md](VISUAL-REVIEW.md#the-six-views):

- The endless approach, the breathing wall and the turn are reached. In the turn the camera ends at the upper body and not at the whole.
- Veils through veils: in part. Films mostly hang side by side in the picture. In the eight journeys that were counted the camera never sought the view.
- Inside the spiral: in part. The eye goes to the ring and looks through it, but does not travel along the inside.
- The cathedral: in part. It is a crowded crown and not a clear hall. A few great limbs cross overhead, and no roof closes.

**Where an old limb withers and its heir comes free:**

- Only in lives that were begun on 25 or 26 December 2026, whose oldest end breaks off. For three to four seconds thin teal slivers can be seen inside the rim of the hollow end, and small points of light or a faint wedge on the rim itself.
- In the same lives a speck of one or two pixels may light up in the hollow for a fifth of a second. Its cause was not found.
- On the cap that is still closed there can be an orange patch with straight edges.
- The rear of a body may be bare or end in a point. By eye that came first in about 4 of 16 pictures.
- A fan that stands on the foot of an heir while that comes free is in no test any more. When it was tried, points of light stood before the mouth.
- The gold strands of a fan stand on dead skin until the fan has died too.

**On limbs:**

- Limbs that starve lose some of their inner light while they still live. Most are thin.
- Collars, where a limb leaves another, may be folded now and then, more so while limbs breathe. The measured case: seed 4 at 6,000 s, 17 of the 200 stoutest folded where 16 are allowed.
- Two collars that cross leave a crease. A bud can be cut by a limb that it touches. At joints pale strands with short loose pieces may be seen from near.
- Trunks can look smooth and stubby. Strands just finer than a pixel look brushed.

**On films:**

- They are flatter than in the pictures that were the model. Where a fan ends a limb its neck is pinched. Small ones can look torn.
- A web that lies flat on a limb looks scribbled from afar.
- Lit folds are nearly white from near. Strongly blurred margins can show teeth.
- Limbs that grow on may pierce a sheet that was there before. In an older count that was so at 16 % of the places on great fans.

**In the air:** the haze goes by the distance in focus. When the focus changes between a near curl and what lies behind, the background hazes over and clears again. There are no motes.

**How good it looks** was scored by one reviewer, on lives with one trunk. It was not scored again since.

## The camera

- It may look into empty water for a while: in 2 of 80 journeys for more than 10 s, 37 s at worst.
- It leaves a cramped place late (after 45 s or more) in 4 of 40 journeys.
- Some stays run on while their subject is out of view.
- Any change to the camera deals out anew which seeds have such moments. The tests of long journeys hold for the seeds they use.
- By hand: a hard drag among limbs may bring the eye into tissue (7 of 343 trials). A single step of zoom may be lost, and after a long drag the eye may creep on a little.

## Speed

Measured on a Radeon Pro 5300 at 1920 × 1080, see [BENCHMARKS.md](BENCHMARKS.md).

- **Exhibition quality does not run in real time.** It is for pictures and films.
- Interactive quality is made for 30 frames a second. Near views take about 31.5 ms of the 33.3 that a frame has, so there may be drops. The slowest frames of very large bodies fall below 30.
- Tests 01 to 05 were not repeated since the picture became richer and since lives have no centre.
- When a recording starts the picture may stand still for about 0.3 s. It was seen once, and its cause was not found.
- **The very first start of a newly built app stays dark for more than 15 s**, while the driver of the GPU prepares the shaders. Later starts took 0.4 to 1.2 s to the life in the trials, which then comes up slowly out of the dark.
- The search for a first look in a hall may cost more in a single frame than other planning. It was not measured.

## In use

- **Older versions of the app cannot open lives that were saved by this one.** This one opens those of all versions before.
- Lives that you leave for another are saved by name and never deleted, some 10 MB each.
- If one folder of saves cannot be read, the app says so and saves nothing by itself until that is mended.
- *Save* gives no sign in the picture that it has saved.
- Films are large. 10 s of 3840 × 2160 took 369 MB.
- Settings outside the range of the dials, in a file for the tool, can make a life that is crowded or runs out of hand. Not every combination within the dials was tried either.
- With small budgets resting buds can bring the number of limbs to 2.8 times the budget. With the usual ones that did not happen.

## Over long times

- **That it runs for months was not proven.** The longest lives went on for 60,000 s, 16.7 hours of their time, without picture and camera, and by the rules of 26 December 2026. By those of today, under which what has grown stays, two went on for 20,000 s. Nothing in any of them had a trend.
- **The body is not all there for ever.** What is oldest gives way in the end. It stays in the picture for as long as it is seen, and is left out once it is out of view, so whoever comes back later finds it gone. What is half forgotten when a life is opened is not shown again. Only what has been in view without a break for some 2,760 simulated seconds after it gave way (sooner in a body near the limit of what can be held) (some 5 to 50 minutes, by the speed) fades there after all. In the trials with the camera of the app that never happened; by hand one can bring it about. The shadow of what is left out goes slowly.
- **By the rules of 26 December a body can die back.** Once in about 240,000 s of six lives one fell from some 3,000 living limbs to 775 within two minutes, and lost nearly all its films. Eight minutes later it was as full as before. What set it off was not traced, see [BENCHMARKS.md](BENCHMARKS.md#lives-without-a-centre).
- A body that is a year old was only made up: a life of 1,800 s was given the age and the distance of 1.6 years. Picture, saving, loading and going on were sound. Its camera took another way after half a minute, and why was not traced.
- About every twelve hours of life the scene is sent to the GPU anew. Changes that are under way then finish at once.
- Lives with one trunk, from earlier versions, become more and more dominated by it in old age.

## Never tried

- **Apple silicon**, and any GPU but the one above, see [ARCHITECTURE.md](ARCHITECTURE.md#apple-silicon).
- Full screen on a real display, with the present build.
- macOS older than 26, though 13 is what the package asks for.
- A display that goes to sleep and wakes while the app runs; several displays; a display with another scale.
- VoiceOver. A real full disk (it is imitated in tests). Films longer than 10 s from the app.
- How much power it takes.

## In the tests

- The app's own trial (`--autotest`) reports one fault every time at present: "of what is seen, without the panel", a comparison of pictures of the window (likeness 0.969 to 0.988). The cause was not found. So `scripts/validate.sh` will report it too.
- At the very first start of a new build the trial also failed in "it comes out of the dark" and in its first picture, `observer.png`, which was black (0 % lit). Probably the shaders were not ready yet. Two more starts with the same life came out of the dark. The trial now waits a minute for it.
- With `--autotest` on a life that has already gone on for long, "and the body stays well in the picture" can fail: the check takes the middle of the body to be near the middle of the picture at its start, and at 0.48 to 0.50 of the way to the edge it was not. The app of 26 December did the same with the same life (0.60 after it, against 0.65 on 27 December).
- `anHeirComesFreeWithoutALeap` does not see everything it is named for: flicker early in the opening, and bright lines one pixel wide. One of its lives passes with little room (3.72 of 4).
- That dead limbs lose their light is tested for the formula only, not for its use.
- With the Command Line Tools the linker warns that their `Testing.framework` is made for macOS 14. It concerns only the tests.
