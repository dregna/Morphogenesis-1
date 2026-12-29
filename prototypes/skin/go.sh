#!/bin/zsh
# go.sh tag key=value... : grows one body in the background with the settings that work, keeps work/tag.body
cd ${0:h}; T=$1; shift
D=(heart=1 deepest=2 squeeze=0.75 wide=60 zoneMin=7 zoneStep=0.3 zoneMax=30 room=4 log=5000 root=100 liftRim=0.1 draw=0.004,0.004 reachR=2.5 cup=0.2,0.618 veil=1,1.236 t1=120 gApex=0.0012 gFloor=0.0002 away=13,45 gWall=0.004 t0=0.003 cupTo=10000,14 windowGap=8.5 windowSize=4 sizes=30,240,70,12 steps=70000 until=2500000)
rm -f work/$T.body; ./run grow $D tag=$T keep=work/$T.body "$@" > work/$T.txt 2>&1
