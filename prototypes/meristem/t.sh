#!/bin/sh
# quick look: ./t.sh name t=3 near=10 ...   (see `try` in main.swift); picture in tmp/name.jpg
cd "$(dirname "$0")"; ./run try "$@" 2>&1 | head -12 | cut -c1-400
