#!/bin/bash
# look.sh columns "opts" "opts" ... : renders each and puts them on one sheet, tmp/s.jpg.  A=... in the environment: options for all
cd "$(dirname "$0")"; c=$1; shift; i=0; f=""; for a in "$@"; do ./run try v$i spp=64 w=1200 h=675 calm=3 $A $a 2>&1 | grep -o "triang.*\|rror.*" | cut -c1-200; f="$f tmp/v$i.jpg"; i=$((i+1)); done; tmp/sheet tmp/s.jpg $c ${W:-1000} $f
