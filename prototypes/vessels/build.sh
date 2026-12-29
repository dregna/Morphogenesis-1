#!/bin/sh
# Builds ./vessels. Shaders are compiled at run time from src/.
cd "$(dirname "$0")" && swiftc -O -suppress-warnings "$PWD"/src/*.swift -o "$PWD/${1:-vessels}"
mkdir -p tries out
