#!/bin/sh
# The film: 1080 pictures, 36 s. Can be cut off at any time and started again: it goes on with the first picture that is missing.
cd "$(dirname "$0")"; mkdir -p out
./run frames 0 1080 spp=28 step=2 keep=16 && ./run film 1080
