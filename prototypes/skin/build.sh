#!/bin/sh
# Builds ./run. The shaders are compiled at run time from this folder.
D="$(cd "$(dirname "$0")" && pwd)"
swiftc -Ounchecked -suppress-warnings "$D/Light.swift" "$D/Skin.swift" "$D/main.swift" -o "$D/run"
mkdir -p "$D/work" "$D/out"
