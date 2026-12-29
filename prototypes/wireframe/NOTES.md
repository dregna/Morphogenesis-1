# The one organism, wireframe

`./build.sh`, then `./run <mode> [name=value ...]`. Metal is compiled when the program starts.

| mode | does | useful values |
|---|---|---|
| grow | grows the body from one organ to `state/settled.body` (about 1 minute) | until=160, any law |
| live | window; drag turns, scroll nears, 1 2 3 views, + - pace, space holds, f full screen, q ends | view=flank pace=0.35 over=1 or 2 |
| live bench=1 | pictures a second at 2560x1440, no window | pace= |
| still | three PNG in `out/` | views=body,flank,near w= h= eye=x,y,z at=x,y,z deg= to=folder type=jpg |
| film | camera still, `out/still.mp4` | view=flank seconds=40 pace=0.35 |
| descent | `out/descent.mp4` | seconds=30 pace=0.5 rate=0.33 horizon=9; endless rule: seconds=0 before=400 pace=2 rate=0.13 horizon=2 |
| measure, controls, hour | numbers, collected in `out/numbers.txt` | time= minutes=60 pace=0.35 |

Law names are in `Law.names` (Life.swift); they act when a body is grown, not on a loaded one. `load=file` takes another body.

Files: Group (Sim(3), exp, log, contact number), Life (state, step, save), Form (organ list, renderer), Wire.metal (cells, lift, culling, lines, develop), Modes (live, descent, numbers), main (stills, film).

What to know:
- The body needs time 140 to settle: a boom and a crash come first.
- One step is one CPU thread. The simulation, not the picture, limits the pace.
- Shade (K) must come early enough for the substance: K = 60 with N = 300000 at m = 6 lost the pattern.
- Golden angle: found by single slow tips, handed on by the silent marks. The control on bare ground is in numbers.txt.
- `state/` holds the body (about 300 MB) and one picture for each 5 minutes of the hour. It can be deleted; `grow` makes it again.

