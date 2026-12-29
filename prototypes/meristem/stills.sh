#!/bin/sh
# The three large pictures, 3840x2160, and copies 1400 wide.
cd "$(dirname "$0")"; mkdir -p out
./run still 1-meristem t=58.5 high=60 near=9.5 right=0.3 over=0.12 exposure=1.2 contrast=1.38
./run still 2-rooms t=63.9
./run still 3-within t=66.6
