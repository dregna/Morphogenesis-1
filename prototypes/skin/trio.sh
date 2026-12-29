#!/bin/zsh
# trio.sh "common" "tag=a x=1" ... : grows several small bodies at once, one row of pictures each (work/trio.jpg)
cd ${0:h}; C=$1; shift; T=(); for v in "$@"; do t=${${v%% *}#tag=}; T+=$t; rm -f work/${t}[0-9].jpg(N) work/$t.jpg; ./run grow show=1 ${=C} ${=v} > work/$t.txt & done; wait; F=(); for t in $T; do tail -4 work/$t.txt | cut -c1-500; F+=(work/${t}[0-9].jpg(N) work/$t.jpg work/${t}_top.jpg); done; ./sheet work/trio.jpg ${COL:-6} 1800 $F
