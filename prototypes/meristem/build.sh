#!/bin/sh
# Builds ./run . Shaders are compiled at run time from this folder.
D="$(cd "$(dirname "$0")" && pwd)"
swiftc -O -suppress-warnings "$D/Law.swift" "$D/Folds.swift" "$D/Light.swift" "$D/Body.swift" "$D/Dive.swift" "$D/main.swift" -o "$D/run"
mkdir -p "$D/tmp" "$D/out"
