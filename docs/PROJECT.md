# The project

What it is, how far it is, why it is as it is, and how to go on. It is the first thing to read for whoever takes it up again.

## State

27 December 2026, branch `morphogenesis-v1`. The figures for each day say by which rules they were taken.

- All parts of the [plan](plans/morphogenesis-v1.md) are built.
- **Tests:** 602 in 49 suites passed on 27 December 2026, in 3,055 s, partly beside other work.
- **Long lives:** two of 60,000 s without picture and camera, by the rules of 26 December 2026, and two of 20,000 s by those of today, with nothing that rises or runs dry. One of the former died back to a quarter once and grew full again, see [BENCHMARKS.md](BENCHMARKS.md#lives-without-a-centre).
- **`scripts/validate.sh`** was written after that. Its parts `docs`, `build` and `tests` were run on 25 December 2026 and all is well: 301, 119, 79 and 89 tests, in about 33 minutes with other work beside them. Its part `app` was not run through the script; the trial that it starts was run by hand, as said above.
- **The app** was tried with three lives, one of them 17 h 41 min old: 30 frames a second with none dropped of 149 each. **One check of its trial fails in all three:** "of what is seen, without the panel", which compares pictures of the window (likeness 0.969 to 0.988). The cause was not found. **Two more failed in one of them,** which was the very first start of the new build: "it comes out of the dark", and the first picture, which was black. The same life was started twice more and came out of the dark both times. Full screen was not tried with this build.
- What is not good is in [LIMITATIONS.md](LIMITATIONS.md).

## Laws that hold

They come from [SPEC.md](SPEC.md) and may not be given up. [MATHEMATICS.md](MATHEMATICS.md) has them in full.

1. Each limb has a Fibonacci clock of its own, driven by its length. Milestones are never skipped and never come twice. Parents go on growing.
2. Limbs follow golden spirals, children turn by the golden angle, scale goes down by φ.
3. What is there bends what comes: space, energy, the dead.
4. Growth costs energy. Limbs age, die, decay and are followed by others.
5. The same seed gives the same life.
6. Nothing that watches changes the organism.
7. There is no last form, no last generation and no starting over.

## Decisions

| Decision | Why |
|---|---|
| Swift and Metal, no engine and no package from outside | Runs with what a Mac has. Only the Command Line Tools are needed |
| Shaders are compiled when the program starts | The Command Line Tools have no compiler for Metal |
| Steps of 0.1 s, whatever the frame rate | The same life on a slow and a fast machine |
| Growth on the processor, form of the skin on the GPU | The laws have to be exact and repeatable, the skin has to be fine |
| Budgets act as prices and not as walls | A wall would end evolution. SPEC 30 forbids that |
| New lives have no centre (`SimConfig.endless`) | A trunk is a beginning that stays, and it ends up ruling the body. Growth was to have neither beginning nor end |
| What has grown stays, and what must go goes only out of view (`Succession.dusk`, `Departed`) | Limbs that die and draw in looked like shrinking, and limbs that sank into the dark like ghosts: both the opposite of endless growth |
| A life keeps the rules it was born with | Nobody's saved life changes under their hands |
| Breathing is only drawn, and follows the flow of energy | SPEC 14 wants no artificial pulse of the whole body |
| Psychedelic qualities come from convincing biology: depth, layers, slowness | See [ART-DIRECTION.md](ART-DIRECTION.md). No filters and no effects on the picture |
| Palettes, and membranes between limbs | Set aside |

## What was done

1. The mathematics and the clock, then growth in three dimensions.
2. Biology: heredity, energy, senses, death, regeneration. Webs, then fans.
3. Saves, with recovery and versions.
4. Drawing: geometry, then light, material, lens and film.
5. The autonomous camera, the camera by hand and time.
6. The application, its panels, pictures and films.
7. Benchmarks and long lives, and a stop to growth that ran out of hand.
8. Rounds on the picture, see [VISUAL-REVIEW.md](VISUAL-REVIEW.md): sheets, tips, skin, depth, light from within.
9. Growth without a centre, bodies that wander without limit, and the camera for the six views.

The history of the repository has each step.

## What is open

- An hour-long, better a day-long run of the whole app with a life of today, and the figures of tests 01 to 05 for such lives.
- Halls that close overhead, films that hang one behind another, and coils wide enough to travel in. All three are matters of growth and not of drawing.
- The check of the app's trial that fails, and full screen on a real display.
- Empty water and cramped places on some journeys.
- Apple silicon.
- The gaps named in the tables below.

## How to go on

1. Read this, [LIMITATIONS.md](LIMITATIONS.md) and [ARCHITECTURE.md](ARCHITECTURE.md), above all its rules for changes.
2. `scripts/validate.sh`. It says what is sound on your machine before you change anything.
3. For a change: a test that fails first, then the change. `scripts/test.sh --filter NameOfASuite` runs a part.
4. Changes of growth: compare several seeds over at least 20,000 s (`morpho-tool soak`), as one life says little. Give them a setting, so that old lives stay as they are. **By itself `soak` lives a life with one trunk**, and it has no `--life endless`. For lives as they are born now, begin one in the app (*Life > New Life…*), export it, and give the file to `soak --load`. Or write all that `SimConfig.endless` sets, `succession` among it, into a file for `--config`. A saved life keeps the settings it was born with, so after a change of these begin new ones.
5. Changes of the picture: look at it, before and after, from the same place (`morpho-tool still`, `clip`), and measure the GPU in turns.
6. Changes of the camera: many journeys (`morpho-tool journey`), as each change shuffles them.

### Ideas for later

Offered by nobody's order: exhibition in real time on a stronger GPU; use of shared memory on Apple silicon; growth that arches into halls; larger sheets one behind another; a sign that *Save* has saved.

## What verifies what

Tests are named by their functions in `Tests/`. "Gap" means that nothing automated verifies it, or not all of it.

### Acceptance tests, SPEC section 34

| Asked for | Verified by |
|---|---|
| **Mathematics** | |
| Every branch has an independent Fibonacci clock | `everyMilestoneProducesExactlyOneChild`, `anEventInOneLimbLeavesTheOthersAlone` |
| Branches come at the right lengths | `theSpecificationExampleHolds`, `everyMilestoneProducesExactlyOneChild`, `everyMilestoneStillBearsItsChild` |
| Parents go on growing | `parentsKeepGrowingAfterEveryBirth` |
| Children begin precisely on their parent | `childrenStartExactlyOnTheirParents` (to 1e-9) |
| No milestone twice | `intervalIsOpenBelowAndClosedAbove`, `neverRepeatsWhenLengthShrinksAndRegrows` |
| No milestone skipped | `oneHugeStepEqualsManyTinySteps`, `neverSkipsWhenCallerLeavesAGap`, `scarcityNeverSkipsOrMovesAMilestone` |
| Radius grows by φ each quarter turn in the reference trajectory | `radiusGrowsByPhiEveryQuarterTurn`, `integratingCurvatureReproducesTheGoldenSpiral`, `aSectionIsAGoldenSpiral` |
| Successive children use the golden angle | `successiveChildrenTurnByTheGoldenAngle` (law alone), `standardDeviationsFromTheGoldenAngleAreSmallAndPresent` |
| Growth in all three dimensions | `growthSpansThreeDimensions` |
| **Structure** | |
| Visible volume | `everyProfileAndSwitchMakesAPicture`, `tubesAreClosedAtTheirBase`, and the pictures |
| Smooth taper | `limbsTaperContinuouslyFromBaseToTip`, `limbsStoppedAtAnyMilestoneTaperGently` |
| Old structures gain mass | `parentsCarryTheirChildren`, `radiiNeverShrinkAndGrowGradually`, `theTrunkIsSubstantialAtLength89` |
| Junctions do not look disconnected | `collarsAreSound`, `collarsContinueTheSkinOfTheirLimb`, `aJointHoldsTheChildAndTheEndIsRound`, `anHeirRunsOnFromItsMotherWithoutASeam`. Folded collars: see LIMITATIONS |
| Membranes are attached | `edgesLieOnTheirBranches`, `sheetsLieWhereTheyGrow`, `sheetsHoldToLimbsThatBreathe` |
| Generations can be told apart by eye | **Gap.** `scaleShrinksByPhiTowardAFloor` holds the sizes apart. Whether one sees it was judged by eye only |
| **Simulation** | |
| The camera does not alter growth | `theCameraDoesNotTouchTheOrganism`, `howItIsWatchedDoesNotBearOnTheOrganism` |
| Quality of the picture does not either | `picturesAreDeterministicAndHarmless`, `beingLookedAtChangesNothing` |
| The same at any frame rate | `howItIsWatchedDoesNotBearOnTheOrganism` (even, uneven, long stalls), `theSpeedOfLifeChangesOnlyHowSoonItComes`. For the law alone also at other steps: `developmentDoesNotDependOnTheTimestep` |
| Saving and loading keep continuity | `aLoadedLifeGoesOnLikeOneThatWasNeverSaved`, `aLifeSavedInTheMiddleOfAPassingGoesOnToTheBit`, `aFileOfTheFirstVersionStillLoads` |
| Budgets do not stop evolution | `newGrowthGoesOnAtTheLimit`, `theStandardOrganismLivesWithinItsBudgets`, `lifeReturnsAfterEveryTipIsKilled` |
| Growth goes on after old structures retire | `birthsAndDeathsContinueInEveryLaterWindow`, `greatLimbsWithdrawInTime`, `whatHasGrownStays`, `theBodyGrowsOutward`, `theLeadPassesOnAndTheOldWithers`, `theLastAxisIsNotTheEnd`, and the long lives |
| **Picture** | |
| Eleven criteria against the reference | [VISUAL-REVIEW.md](VISUAL-REVIEW.md#after-the-last-round): 6.5 to 8.5 of 10. **Gap:** one reviewer, lives with one trunk, not scored again since |

### Directives, SPEC section 37

| | Directive | Verified by |
|---|---|---|
| 01 | Never prescribe the final form | `differentSeedsGrowDifferentForms`, and by reading: no form is given anywhere |
| 02 | Fibonacci governs milestones | The clock tests above |
| 03 | Golden spirals govern growth in space | `aSectionIsAGoldenSpiral`, `inFreeSpaceTheSpiralIsLeftAlone`, `steeredTipsFindMoreRoomWhileTheSpiralDominates` |
| 04 | Each branch has a sequence of its own | `anEventInOneLimbLeavesTheOthersAlone` |
| 05 | Parents go on after descendants | `parentsKeepGrowingAfterEveryBirth` |
| 06 | Every structure has a history | `ancestryStaysTraceableAndNothingRefersToTheRetired`, `everyLimbCanBeTracedBackToTheSeed`, `everyFanGrowsFromItsFirstTurn`, `everyMembraneGrowsFromItsFirstTurn` |
| 07 | What is there influences what comes | `tipsTurnAwayFromTissueAndTowardEnergy`, `deadTissueStillBlocksTheWay`, `tipsFeelMembranesButNotTheirOwn` |
| 08 | Relations at several scales | `scaleShrinksByPhiTowardAFloor`, `ribsFollowGoldenSpirals`, `detailNeverRunsOutOnApproach` |
| 09 | Hierarchy stays readable | `theBodyIsRichAndHoldsTogether` counts it. **Gap:** whether one reads it was judged by eye only |
| 10 | Symmetry may emerge and break | `everyFormTraitShapesTheOrganism` shows that the trait acts. **Gap:** symmetry itself is not measured |
| 11 | Mutations are inherited | `mutationsPersistDownTheLineage` |
| 12 | Growth uses resources | `theTraitsOfTheEconomyMatterOnceTheYolkIsUsedUp`, `engulfedTipsStarve` |
| 13 | Death influences what comes | `theDeadReturnWhatTheirTissueTook`, `deadTissueStillBlocksTheWay`, `lostLimbsLeaveScars` |
| 14 | Regeneration opens new possibilities | `growthCentresOpenOnLivingTissueWithRoomToGrow`, `lifeReturnsAfterEveryTipIsKilled` |
| 15 | Growth is independent of being watched | `howItIsWatchedDoesNotBearOnTheOrganism`, `observersLeaveTheDigestAlone` |
| 16 | The camera explores and does not direct | `theCameraDoesNotTouchTheOrganism`, `anHourIsVaried` |
| 17 | The observer remembers | `onlyWhatItSeesCountsAsVisited`, `howItWasWatchedIsSaved`, `anHourHasNoRepeatingOrder` |
| 18 | Reproducible from a seed | `sameSeedSameDigest`, `theSameSeedGivesTheSameLife`, `aLongLifeIsReproducible`. **Gap:** on one kind of processor only |
| 19 | Quality of the picture is apart from biology | `picturesAreDeterministicAndHarmless` |
| 20 | No last generation | `fibonacciIsGeneratedBeyondAnyTableAndStaysExact`, `birthsAndDeathsContinueInEveryLaterWindow`; generation 86 in the long lives |
| 21 | No last form | By reading, and `theLeadPassesOnAndTheOldWithers` |
| 22 | No automatic reset | By reading, and `theLastAxisIsNotTheEnd`, `aLostLifeIsAskedAbout`, `whatCannotBeLoadedBeginsNothing` |
| 23 | No repeating animation | By reading, and `glowFollowsWorkAndPulsesAreNotInStep` |
| 24 | Complexity from simple laws | By design. **Gap:** no test could show it |
| 25 | Unexpected form is legitimate | A principle, nothing to test. No code turns a form down for its looks |
| 26 | It goes on until it is stopped | The long lives, `theLeadPassesOnAndTheOldWithers`, `itGoesOnAfterItWasKilled`. **Gap:** 16.7 hours of life were shown, not months |
