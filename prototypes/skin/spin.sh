#!/bin/zsh
# spin.sh "common" "tag=a x=1" "tag=b ..." : many small bodies at once, how golden are their spirals
cd ${0:h}; C=$1; shift; for v in "$@"; do ./run spiral ${=C} ${=v} | cut -c1-420 & done; wait
