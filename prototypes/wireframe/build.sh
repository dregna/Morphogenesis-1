#!/bin/bash
# Builds ./run. Metal is compiled when the program starts.
cd "$(dirname "$0")" && D="$(pwd)" && swiftc -O -wmo -swift-version 5 -o "$D/run" "$D/Group.swift" "$D/Life.swift" "$D/Form.swift" "$D/Modes.swift" "$D/main.swift" -framework Metal -framework AppKit -framework AVFoundation -framework QuartzCore && echo built
