#!/bin/zsh
# views.sh body room : six looks at one body, work/s.jpg
cd ${0:h}; B=work/$1.body; R=${2:-4}; shift 2
./run see body=$B eye=20,50,1.5 room=$R out=work/v1.jpg "$@"; ./run see body=$B eye=200,-20,1.5 room=$R out=work/v2.jpg "$@"; ./run see body=$B on=0 eye=0,75,0.8 room=$R out=work/v3.jpg "$@"; ./run see body=$B on=3 eye=0,60,0.6 room=$R out=work/v4.jpg "$@"; ./run see body=$B on=8 eye=90,45,0.35 room=$R out=work/v5.jpg "$@"; ./run see body=$B on=15 eye=40,30,0.3 room=$R out=work/v6.jpg "$@"; ./sheet work/s.jpg 2 1800 work/v[123456].jpg
