#!/bin/zsh
# film.sh : renders the film from the kept life (0..539), then goes on growing while the camera goes in (540..824), then writes the mp4
cd ${0:h}; . ./law.sh; V=(room=4.5 w=1920 h=1080 calm=2 az=50 turn=0.09 el0=15 el1=28 of=540 rail=rail_film.txt)
./run film $LAW $LIGHT $V start=0 warm=0 frames=540 bodies=work/life samples=192 cams=work/camsA.txt > work/filmA.txt
./run film $LAW veil=1,1.1 $LIGHT $V inside=1.8,1.1,0.5 body=work/life/0539.body start=540 frames=825 per=180 per1=180 path=path_film.txt ease=100 focal1=1.35 fine=1 samples=256 keep=work/filmB.body cams=work/camsB.txt > work/filmB.txt
./run encode w=1920 h=1080 frames=825 out=out/film.mp4 megabits=16; ./run smooth frames=825 > work/smooth.txt
