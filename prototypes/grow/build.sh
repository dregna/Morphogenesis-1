#!/bin/sh
# Builds Grow.app. The shaders are compiled at run time from this folder, so the folder must stay here.
D="$(cd "$(dirname "$0")" && pwd)"; mkdir -p "$D/Grow.app/Contents/MacOS"
swiftc -Ounchecked -suppress-warnings "$D/Light.swift" "$D/Skin.swift" "$D/main.swift" -o "$D/Grow.app/Contents/MacOS/Grow" || exit 1
cat > "$D/Grow.app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Grow</string><key>CFBundleIdentifier</key><string>local.morphogenesis.grow</string><key>CFBundleName</key><string>Grow</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1</string><key>NSHighResolutionCapable</key><true/></dict></plist>
P
echo built
