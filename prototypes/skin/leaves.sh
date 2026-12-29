#!/bin/zsh
# leaves.sh body... : whole body from two sides and two hearts from above, for each body; work/s.jpg
cd ${0:h}; L=(); for t in $@; do B=work/$t.body; ./run see body=$B eye=20,50,1.7 room=4 samples=48 out=work/$t-a.jpg > /dev/null;  ./run see body=$B eye=200,10,1.7 room=4 samples=48 out=work/$t-b.jpg >/dev/null; for o in 3 9; do ./run see body=$B on=$o eye=20,80,0.9 room=4 samples=48 key=1.6 out=work/$t-$o.jpg >/dev/null; done; L+=(work/$t-[ab39].jpg); done; ./sheet work/s.jpg 4 2000 $L
