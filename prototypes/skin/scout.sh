#!/bin/zsh
# scout.sh body [key=value...] : 24 chance looks, contact sheet work/s.jpg, cameras in work/scout.txt
cd ${0:h}; B=$1; shift; rm -f work/scout*.jpg; ./run scout body=work/$B.body room=4 "$@" > work/scout.txt 2>&1; tail -1 work/scout.txt | cut -c1-200; ./sheet work/s.jpg 4 1900 work/scout[0-9][0-9].jpg
