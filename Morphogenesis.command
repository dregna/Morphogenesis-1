#!/usr/bin/env bash
# To be double-clicked: builds Morphogenesis.app if there is none yet or its sources have changed, and opens it.
cd "$(dirname "$0")" || exit 1
app="Morphogenesis.app"
if [[ ! -x "$app/Contents/MacOS/Morphogenesis" ]] || [[ -n "$(find Sources Resources Package.swift scripts/build-app.sh -newer "$app/Contents/MacOS/Morphogenesis" -print -quit)" ]]; then
    echo "Building Morphogenesis, which takes a minute or two the first time."
    if ! scripts/build-app.sh; then
        echo
        echo "It could not be built. What went wrong is above."
        read -r -p "Press Return to close."
        exit 1
    fi
fi
open "$app"
