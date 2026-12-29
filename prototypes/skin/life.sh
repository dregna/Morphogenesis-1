#!/bin/zsh
# life.sh : grows the one body and keeps its state at every picture of the film (work/life, about 12 GB).
# The GPU adds forces in no fixed order, so every run is another individual. The one in out/ was chosen among eight at picture 299 for the order of its births.
cd ${0:h}; . ./law.sh; mkdir -p work/life; V=(room=4.5 w=1920 h=1080 az=50 turn=0.09 el0=15 el1=28 of=540 rail=write bodies=work/life cams=work/camsR.txt)
./run film $LAW $LIGHT $V frames=300 per=90 per1=140 warm=2000
./run film $LAW $LIGHT $V body=work/life/0299.body start=300 frames=361 per=90 per1=180
# from here on the rim grows a little more slowly (1.1 in place of 1.2): the veils stay wide instead of crumpling
./run film $LAW veil=1,1.1 $LIGHT $V body=work/life/0360.body start=361 frames=540 per=90 per1=180 keep=work/life.body
./run film $LAW $LIGHT $V rail=measure start=0 warm=0 frames=540 > work/rail.txt; python3 rail.py      # the calm camera
./run grow $LAW veil=1,1.1 body=work/life/0539.body steps=78200 until=9000000 room=4.5 keep=work/lifeB.body
