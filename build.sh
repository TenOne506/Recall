#!/bin/bash
# Offline, no Apple account or third-party build system required.
set -euo pipefail
cd "$(dirname "$0")"
build="$PWD/.build"
app="$build/Recall.app"
mkdir -p "$build/Recall.iconset" "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
ditto --norsrc --noextattr Resources "$app/Contents/Resources"
xcrun swift Tools/Assets.swift "$build"
iconutil -c icns -o "$app/Contents/Resources/Recall.icns" "$build/Recall.iconset"
cp "$build/Normal.pdf" "$app/Contents/Resources/"
objects=()
for arch in ${ARCHS:-arm64 x86_64}; do
    echo "Compiling ${arch}..."
    xcrun swiftc -swift-version 5 -target "$arch-apple-macos14.0" -O -whole-module-optimization Sources/*.swift -o "$build/Recall-$arch"
    objects+=("$build/Recall-$arch")
done
bin="$app/Contents/MacOS/Recall"
xcrun lipo -create "${objects[@]}" -output "$bin"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --deep "$app"
xcrun lipo -archs "$bin"
echo "Built $app"
