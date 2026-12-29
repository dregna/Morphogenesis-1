#!/bin/sh
# try.sh tag args... : grows a small body and makes one sheet of pictures
cd "$(dirname "$0")"; T=$1; shift; ./run grow tag=$T show=1 "$@" | tail -${TAIL:-8}; ./sheet work/${T}_s.jpg 2 1400 $(ls work/${T}[0-9].jpg) work/${T}.jpg work/${T}_top.jpg
