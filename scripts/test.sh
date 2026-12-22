#!/usr/bin/env bash
# Runs the tests in release mode. Extra arguments go to `swift test`,
# e.g. scripts/test.sh --skip-build --filter FrameTests
set -euo pipefail
cd "$(dirname "$0")/.."

flags=(-c release --scratch-path .build/tests -Xswiftc -enable-testing)

# Command Line Tools keep Testing.framework outside the default search paths.
clt=/Library/Developer/CommandLineTools
frameworks="$clt/Library/Developer/Frameworks"
if [[ "$(xcode-select -p)" == "$clt" && -d "$frameworks/Testing.framework" ]]; then
    flags+=(-Xswiftc -F -Xswiftc "$frameworks"
            -Xlinker -F -Xlinker "$frameworks"
            -Xlinker -rpath -Xlinker "$frameworks"
            -Xlinker -rpath -Xlinker "$clt/Library/Developer/usr/lib")
fi

exec swift test "${flags[@]}" "$@"
