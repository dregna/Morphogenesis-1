#!/usr/bin/env bash
# Builds Morphogenesis.app beside this project's Package.swift, or in the folder given as the only argument.
# Needs nothing but Apple's Command Line Tools.
set -euo pipefail
target="${1:-}"
[[ -z "$target" ]] || target="$(cd "$target" && pwd)"
cd "$(dirname "$0")/.."
target="${target:-$PWD}"

if ! xcrun --find swift >/dev/null 2>&1; then
    echo "Apple's Command Line Tools are missing. Install them with: xcode-select --install" >&2
    exit 1
fi

swift build -c release --product Morphogenesis
products="$(swift build -c release --show-bin-path)"

# Put together out of sight, and only then in its place, so that there is never half of one.
work="$(mktemp -d "$target/.morphogenesis-app.XXXXXX")"
trap 'rm -rf "$work"' EXIT
app="$work/Morphogenesis.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$products/Morphogenesis" "$app/Contents/MacOS/"
cp -R "$products/Morphogenesis_MorphoRender.bundle" "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/"

icons="$work/Morphogenesis.iconset"
mkdir "$icons"
for size in 16 32 128 256 512; do
    sips -z $size $size Resources/Icon.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Resources/Icon.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil --convert icns --output "$app/Contents/Resources/Morphogenesis.icns" "$icons"

codesign --force --sign - "$app"
codesign --verify --strict "$app"

rm -rf "$target/Morphogenesis.app"
mv "$app" "$target/Morphogenesis.app"
echo "$target/Morphogenesis.app"
