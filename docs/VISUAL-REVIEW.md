# Visual review

Rounds of looking at the pictures, naming what is weakest, changing how it is drawn, and looking again. Only the drawing changed: the organism, its camera and its saves are as they were. In each round the same places were looked at from the same angles before and after, at 1600 × 900 and full size, in the default palette.

The places: the whole body, a great limb with a joint, a margin with its points, a film broadside, a fan at the end of a limb, a growing tip, the skin close up, and a view through near limbs to far ones in the haze. The lives: seed 1 at 900 s, seed 4 at 2,500 s (both from before the present rules of growth), and seed 396631521 grown afresh to 6,000 s.

Scores are out of ten, by the criteria of `SPEC.md` §34, and are one reviewer's judgement against the references and `ART-DIRECTION.md`.

GPU times are means at 1920 × 1080 in the interactive profile, on a Radeon Pro 5300, of 20 still views and of three lives watched for 400 frames. The machine's own speed changed by a fifth in the course of the work, so the times of a round always come from the drawing before all changes and the drawing after the round, measured in turn, twice each, within a few minutes. Only the ratio of the two means anything.

## Before the first round

| Criterion | Score | Why |
| --- | --- | --- |
| Structural mass | 8 | Great limbs carry and lean like trunks |
| Organic curvature | 7 | Limbs yes; margins of sheets run straight for stretches |
| Surface continuity | 7 | Strands flow across joints, but collars show a seam in places |
| Material realism | 7 | Fibre is convincing; old skin has the pattern of a hide |
| Membrane quality | 5 | Flat grey between ribs; outlines like cut paper; windows all alike |
| Recursive detail | 7 | Holds from the body down to single strands; tips are bare |
| Golden illumination | 6 | Whole small limbs glow evenly instead of at the tip |
| Negative space | 8 | Clear dark around the body |
| Spatial depth | 7 | Haze and blur part near from far |
| Monumental scale | 7 | Holds from near; from afar there is little to measure by |
| Visual coherence | 8 | One matter throughout |

## Round 1: sheets

**Weakest:** margins ran straight between points like a tent; ribs forked with an elbow; film was an even grey, and lost all form where the lens blurred it; the windows of the lace were all of one kind.

**Tried and taken back:** small scallops at every rib and fork. They made every margin look torn and saw-toothed, worse than before.

**Changed:** a margin swells and sinks in long uneven waves of its own (`sheets.wave`) and turns back to its limb in a wide bow at both ends. Young sheets have round margins; points come as a sheet grows. Forks leave their rib at a narrow angle and bend slowly. The film hangs in pleats that run out with the ribs (`sheets.drape`), in its light and in its thickness, so that it keeps a form out of focus. It is thicker beside ribs and warmer toward the margin. Walls of the lace are fine in some regions and stout in others, and many windows keep a collar of film.

![Sheets before and after](review/1-sheets.jpg)

**Scores that moved:** Membrane quality 5 → 6.5, Organic curvature 7 → 7.5.

**GPU:** stills +1.0 %, watched lives −0.5 %.

**Still short:** the longest straight stretch of any free margin fell from 23 % to 13 % of its length, but the typical one is what it was, about 5 %. Sheets are still flat compared with the draped ones of the references; deeper folds would have to be grown.

## Round 2: growing tips

**Weakest:** a growing tip was a blunt cone, evenly amber, and a small limb glowed from end to end. The spray of hairs began at nothing in particular. Threads ended in corners, not in curls.

**Changed:** the tip swells to a small knot full of light (`filaments.knotSize`) and goes on from there as a long thin curl that winds ever closer (`filaments.curlLength`), ivory where it begins and clear as a hair at its end. It reaches no farther out than the hairs around it. The light of a tip stays with the tip (`glow.tipShare`): a fifth of the way down a limb at most an eighth of it is left, where it was two fifths. Threads of sheets end in the same kind of curl.

**First try:** a knot so bright that it burned out to white, and a curl so thin, blue and short that it was lost among the hairs. Both were reworked.

![Tips before and after](review/2-tips.jpg)

**Scores that moved:** Golden illumination 6 → 7, Recursive detail 7 → 7.5, Organic curvature 7.5 → 8.

**GPU, all rounds so far:** stills +1.9 %, watched lives +0.5 %.

**Still short:** gaps between the strands of quite new tissue are still amber along the whole limb, which is the colour of the matter and not its light. The knot meets the limb with a slight collar.


## Round 3: skin, joints and buds

**Weakest:** the pores of old skin lay as evenly as the patches of a giraffe. At young joints the light of the limb ended on the collar in a row of orange teeth. Buds at resting tips were white balls with one seam.

**Changed:** pores come in groups, with stretches between them where the fibres run on closed (`skin.poreGroups`); within a group they differ more in width and length. On a collar the light and colour of the limb go over into those of its host evenly instead of strand by strand. Buds lean to a point (`filaments.budPoint`), are a little smaller, and are wrapped in five leaves whose fibres run together at the tip.

**Tried and taken back:** narrower groups. They left so few pores that old skin lost its depth.

**Not seen by the fixed views:** none of them shows a bud close up. Buds were judged in two views of resting tips of seed 396631521 at 900 s, made for this.

![Skin and buds before and after](review/3-skin-and-buds.jpg)

**Scores that moved:** Material realism 7 → 7.5, Surface continuity 7 → 7.5.

**GPU, all rounds so far:** stills +2.0 %, watched lives +2.0 %.

**Still short:** old skin is an even brown, which is its colour and was left. Where a fan ends a limb its neck is still pinched; its place and size are grown, not drawn. A bud can still be cut in half by a limb that it touches.
