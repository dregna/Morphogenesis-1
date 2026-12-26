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

## Round 4: from afar, and breathing

**Weakest:** seen whole, the body was bleached plaster with orange spots, and as one came nearer it turned into warm brown fibre. To find out whether that was its colour or a fault, the same view was drawn at four times the size and shrunk. The shrunk picture was brown and fibrous: what the shaders took for the average of the strands, once they are finer than a pixel, was wrong.

**Changed, from afar:** the average was measured over 20,000 places on limbs of several girths. Skin from close by leaves 0.39 of its light open, from afar it was 0.64; a quarter of it is gap, from afar it was an eighth, and gaps counted as shallow. The far skin now has the measured values, and a test holds the two together. No colour was changed.

**Changed, breathing:** the folds of sheets already filled as a crest of energy passed, limbs did nothing. Now a limb swells by up to about 1 % of its girth (`skin.swell`) and its pores open a little as a crest goes by. It is still where it leaves its host, at its end, and all along if it is dormant. The radii are written anew in one small step before all else, so that shadows, occlusion, collars, sheets and the picture go by the same form; the organism does not change.

**First try:** the swelling worked out for every vertex. It looked the same and cost 8 % of GPU time, four times as much as all before it. It was thrown out for the step above.

![From afar, before and after](review/4-from-afar.jpg)

**Scores that moved:** Material realism 7.5 → 8.5, Monumental scale 7 → 8, Visual coherence 8 → 8.5, Spatial depth 7 → 7.5.

**GPU, all rounds so far:** stills +4.4 %, watched lives +2.6 %.

**Still short:** at a distance where strands are just finer than a pixel, their bundles look brushed. Breathing is meant to be felt and not seen, and in a still picture it cannot be told at all.

## After the last round

| Criterion | Before | After | Why |
| --- | --- | --- | --- |
| Structural mass | 8 | 8 | Untouched, and still the strongest part |
| Organic curvature | 7 | 8 | Margins swell and sink, tips and threads curl |
| Surface continuity | 7 | 7.5 | Joints lost their orange teeth; necks of end fans are still pinched |
| Material realism | 7 | 8.5 | Fibre from every distance, no hide pattern |
| Membrane quality | 5 | 6.5 | Pleats and living margins, but still flat next to the references |
| Recursive detail | 7 | 7.5 | Tips and buds hold up from near |
| Golden illumination | 6 | 7 | Light gathers at the tip; new tissue is still amber all along |
| Negative space | 8 | 8 | Untouched |
| Spatial depth | 7 | 7.5 | Far limbs keep their shade and shape |
| Monumental scale | 7 | 8 | Seen whole, great limbs now read as fibre |
| Visual coherence | 8 | 8.5 | The same matter from afar as from near |

**In all five palettes:** a joint, sheets and a growing tip were looked at in each. All changes hold in all of them; none needed a value of its own.

![The five palettes](review/5-palettes.jpg)

**In motion:** for sheets, tips, skin from near and from afar, and breathing at twice its strength, four or more frames in a row were laid beside each other. Nothing swam, leapt or flickered there. The review then found that threads on fans and webs still growing appeared all at once. They now grow out of the margin, checked on one growing fan frame by frame and by a test.

**GPU, all rounds together:** stills 14.29 → 14.91 ms (+4.4 %), watched lives 19.22 → 19.72 ms (+2.6 %). The limit was 10 %.

**Left as it is, and why**

- Deeper folds of sheets, the pinched necks and the size of fans at the ends of limbs, and fuller fiddleheads are matters of growth.
- The brown of old skin and the amber between the strands of new tissue are matters of colour.
- When a limb changes to another host over a great distance, the crests on it and on all that it carries go dark for up to three seconds. To let the old and the new crests fade into each other, every place would have to be lit by two of them. That was not tried.
- No motes in the air: nothing in the views asked for them.
- Narrower streaks on limbs far off were tried and made no difference that could be seen.
- A web that lies almost flat on a limb looks scribbled from afar. Webs were not to be changed.

## Depth without end

The question was no longer what a still picture lacks, but what happens when the eye goes on: nearer, or aside, or simply stays. Judged by the wording "sacred, psychedelic, dream-like": stillness with darkness around it, light from within, not knowing how big one is, an order one senses and never sees drawn. Each view was filmed along the same way before and after (`morpho-tool clip`), and is shown here from the film.

### The endless approach

**Short of it:** with 2 to 3 units across the picture the strands were smooth noodles over flat amber, and from there on nothing new came. In a test of nine steps, each twice as near as the last, neighbouring places differed in light by a half at first, by 6 % at the fifth and by a tenth of a per cent at the last four. Now no step has less than 6 %.

**Changed:** a strand is a bundle of fibres, and each of these a bundle of finer ones, by one law with the golden ratio to the third power from one size to the next. Between strands one looks down on a net, through its openings on a finer one that lies deeper, and in some cells to where the light is. A level is there only as far as a pixel can show it, and what is out of focus is not worked out at all. All of it belongs to the place on the skin, as the strands do.

**First try:** whether a level is there was decided a little too late: where the nets begin, 3 % of all places leapt within one hundredth of the way. No film had shown it. A test did, and now each level is let in from nothing.

**After a second look:** beside each strand a strip was left with nothing on it, a tenth of the picture wide at the end of the way. There one now looks on what lies below: a deeper strand, or the nets. The nets themselves were torn along one line of every limb, where the angle about it begins anew, and now close there.

**Seen on film:** whole limb, ridges, bundles, fibres, nets, nets within nets, in one move from 14 units to 0.06 across, without a step from one frame to the next. The best of it is that the light lies always one layer further down.

**Not reached:** where fibres of two sizes are in the picture at once they are alike in kind; it is more of the same matter, not a surprise at each level. Threads stand only on the outermost skin.

![The approach, before and after](review/6-approach.jpg)

### The breathing wall

**Short of it:** the swelling of 1 % could not be seen.

**Changed:** breathing has come apart from the crests of light. A place takes in for two fifths of the way from one crest to the next and lets go over the rest, 28 s in all, each place in its own time. At the most a limb swells by 4.5 % of its girth (`skin.swell`); where it leaves its host and at its end it holds still. As each breath begins a wide soft light wells up beneath the skin (`glow.undertow`) and goes the way of the crests, through gaps more than through strands.

**After a second look:** with the girth the count of strands had changed as well, so that with every breath the pattern slid and went over into another. All that is drawn on the skin now goes by the girth at rest. And the light had been a flare that turned the whole limb amber within four seconds. It is less than half as strong now and takes ten seconds to rise.

**Does the rest stand that?** Collars were measured while host and limb breathe out of step, by the same limits as at rest. Of eight older bodies one breaks them, seed 4 at 6000 s: there one collar among the 200 stoutest folds while its host swells, 17 where 16 are allowed, and 16 are folded at rest. Sheets come out of a swollen limb without a gap. The camera keeps clear of tissue at rest and may come as near as 0.056 units, which is less than a stout limb swells. So near an eye it swells by no more than a quarter of the room there is. Collars of a host that swells are no longer left out at the edge of the picture.

**Seen on film:** one is not sure that the wall moved until the light has gone by. **Not reached:** in full light the wave is hardly to be seen, it belongs to limbs that lie partly in shade.

![The breathing wall](review/7-breathing.jpg)

### Veils through veils

**Short of it:** a sheet was one skin. Two over each other were rare, and nothing passed by anything.

**Changed:** the film of a sheet has three leaves with room between them, each with veins, windows and cells of a size of its own (`sheets.leafDepth`). Each is looked up where the line of sight really meets it, so they pass by each other as the eye moves aside, and they are laid over each other in the order in which they lie, from either side. At the margin, on the limb and on edge they are one. Where sheets are, how many and how large was not touched.

**After a second look:** leaves had closed the windows through which one saw dark water, and made a lit fold whiter still. Where the lace is open only the veins of the other leaves cross now, and the brighter the sheet is lit, the less light they add.

**Seen on film:** three nets drift through each other in one fan, and where another sheet or a limb lies behind it is a fourth and a fifth. Windows line up and close again. **Not reached:** the firm lace of a lit fold is still nearly white, as it was before. The leaves lie close together, so this is a view from near; from a distance a fan is a little richer and no more. Great veils one behind another in dark water need more and larger sheets, which is growth.

![Veils, before and after](review/8-veils.jpg)

### Crests that change their way

The gap named above is closed: while a limb goes over to another host its light comes by both ways, and the one fades into the other. Nothing goes dark, and nothing races.

### The other three views, tried with the bodies there are

- **Inside the spiral:** coils are there, with smaller ones on them, but they lie tight or are finer than the eye can enter. The skin would hold up; what is missing is a coil wide enough and a way for the camera down its middle.
- **The cathedral:** from inside looking up, limbs part to the sides instead of closing overhead, and what is near lies out of focus. Drawing lacked light in the distance: films far off were pale, not glowing. For what has become of it see the next part.
- **The turn:** from a coil out to the whole body works already in one move, and one does lose the measure. What is missing is a camera that stays in the small long enough for the body to change.

**GPU:** interactive, 1920 × 1080, 21 stills in turn with the version before, the lowest of three rounds for each view, since other work ran on the machine: 15.09 → 16.97 ms (**+12.5 %, over the limit of 10 %**). Before the second look it was +10.0 % by the same measure; the +7.1 % found at first came from another measurement. Watched lives could not be timed again; at first they were +5 % each. It is dearest where skin fills the picture in sharp focus: from 14.0 to 16.5 ms at 2 units across and from 15.1 to 22.8 ms at 0.4; a margin from near goes from 23.4 to 27.4 ms. At 0.4 fibres cost about 2.4 ms and nets about 3. To let the nets in later saved nothing that could be measured.

**Left as it was then:** the knot at a growing tip read as a white bead from afar.

## Light from within

The cathedral was tried again, this time for what drawing can do about it: to stand inside the body and look up, with great limbs overhead that go into the dark, threads close by, and films that glow far off. It is filmed in seed 396631521 at 3000 s, along the same way before and after, with the key light where it usually is, so that one looks toward it. 3500 places and directions were drawn at random beside its limbs, and the way begins at one of the nine that a rough count of limbs and films put first.

**Short of it:** haze hid the light of a film as it hid what the film throws back. Four large fans in seed 4 at 700 s were seen broadside, with nothing lit but by the body's own light. Of that light the views had 25 to 57 % left at twice the distance, 9 to 27 % at three times and 4 to 8 % at five times. These are figures of the whole view, with all else that shines in it, and not of the fan alone. Then it was also too faint to bloom. Level of detail had no part in it.

**Changed:**

- What shines in the open, and light that comes through a film from behind, goes farther through haze than all else (`atmosphere.hazeGlow`) and keeps its hue on the way. The same four views, again as a whole, now have 80 to 90 %, 64 to 78 % and 40 to 60 % left at two, three and five times the distance. In all its light, a fan in seed 1 at 900 s is 1.7 times as bright as it was at three times the distance, and 7 % less bright from near, both by its red.
- Light spread out beneath the skin of a limb goes into the haze with the skin. So far limbs sink into the dark, and the films and embers on them stay.
- Deep in the shadow of the key light the light of the surroundings is weaker too (`light.shelter`). What is known there is only how far a place lies behind what the lamp meets first, from 1 to 9 units: that can be a limb high above, or the lit side of the same stout limb. So the undersides overhead, which were grey, are dark, and so is the far side of every stout limb.
- The knot at a growing tip is a bud. The skin of the limb goes on over it, its strands run together to a point, and between them one sees into thin tissue with light in it. It has no bead, no ring, and no white (`filaments.knotSize`).
- Thin tissue in full light never throws back all of it: the brighter, the warmer. In a lit fold one now sees the lace, the ribs and the margin.

**First tries:** the light beneath the skin was let through the haze as well. Then whole limbs glowed orange in the distance, and there was less depth than before. In another try films kept only what they make themselves, and just their margins shone; it is the light from behind that makes a lantern of a film.

**After a second look:** light from far off had lost its blue and then its green on the way. Since distance counts by the focus, everything behind a close-up turned red, and changed colour as the eye drew back. It now only grows weaker. And where the bud left its limb, all strands had a kink along one line: the bud lay on a straight line and swelled at once, while the limb is curved and tapers. It now follows the axis and the girth of its limb to the tip, comes out of the skin at three degrees, and swells only beyond.

**Seen on film:** dark limbs and coils close by, a great limb overhead that is lit from within on one side and goes into the dark on the other, embers far below, and three or four films like lanterns behind it all. The picture as a whole is as dark as it was. It is still: from one frame to the next no more changes than before.

**Reached in part.** Light, darkness and depth are there. What stands in the way is the body: its limbs cross overhead but do not arch and close, there is no hall between them, and far films are few and small. The camera of the app does not seek such a place, nor look up from it. Drawing cannot give either.

**Left as it is:** no motes; threads and embers do already what these would be for, and they were not tried. A lit fold no longer blooms.

**GPU:** interactive, 1920 × 1080, 21 stills in turn with the version before, the lowest of three rounds for each view: 16.92 → 16.91 ms (no change). One view is over 30 ms, a web in seed 1 at 900 s: 31.9 ms, before as after. At an earlier state of this round it took about 31 without any film (31.3 and 30.8 in two rounds), which points to the skin of its limbs. That was not measured again at the end.

![The cathedral, a lit fold and a bud, before and after](review/9-cathedral.jpg)

## The six views

New lives grow without a centre now, and the camera was taught to look for the six views. All that follows is from its own journeys: nobody led it, nothing was cut within a view. The good stretches were chosen out of about 16 journeys, so they are examples and not the average.

| View | Life | Judged |
|---|---|---|
| The endless approach | seed 1 at 1,500 s | **Reached.** One approach, from the body to the net between the fibres. It ends there |
| Veils through veils | seed 2 at 1,500 s | **In part.** Films stand behind one another, but mostly side by side in the picture |
| Inside the spiral | seed 396631521 at 6,000 s | **In part.** To the ring, and through it with the gaze. Not along the inside |
| The breathing wall | seed 1 at 4,500 s | **Reached.** Light wells up behind the strands and goes again |
| The cathedral | seed 1 at 4,500 s | **In part.** The eye stands below and its gaze rises, but it sees a crowded crown and not a clear hall |
| The turn | seed 1 at 1,500 s | **Reached.** From fibres that fill the picture out into the dark in one move. It ends at the upper body, not at the whole |

![The endless approach, the breathing wall and the turn: the way of each from left to right](review/10-views-reached.jpg)

*Reached. From above: the endless approach, the breathing wall, the turn.*

![Veils, the spiral and the cathedral: the way of each from left to right](review/11-views-in-part.jpg)

*In part. From above: veils through veils, inside the spiral, the cathedral.*

**How often:** 8 journeys of 5 minutes, the same lives before and after the camera was changed. Approaches 3 → 9, spirals 6 → 9, walls 2 → 3, turns 0 → 1, veils 1 → 0. Places that are a hall by their form 10 → 8, but now the camera goes to such places on purpose, 7 times, where before it never did. It spends 21 % of its time far off, where it was 36 %. These are few journeys, and any change of the camera shuffles them. Only the larger differences mean something.

**The films are not quite of the last camera.** After they were made the camera was mended twice: it no longer shows the passing of the lead from too far off, and halls are now found in the same way wherever the body is. Veils and spiral came out the same after the first of these. The others run differently now, so the same stretch will not be found at the same time.

**Seen on them besides:** in the cathedral the background hazes over and clears again as the focus goes to and fro, since haze counts by the distance in focus. It ends on pale strands with short loose pieces across a joint.

**What is missing for the other three** is growth and not drawing: limbs that arch and close overhead, more and larger films behind one another, coils wide enough to go along inside.
