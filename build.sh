#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
flags=(-std=c++20 -O3 -Wall -Wextra -Iinclude)
"${CXX:-c++}" "${flags[@]}" -pthread src/render.cpp -o .build/render
echo "Built .build/render"

if [[ "$(uname -s)" != Darwin || "${1:-}" == --cpu-only ]]; then exit 0; fi

app="$PWD/Periapsis.app"
if [[ "${1:-}" == --smoke-test ]]; then
    testDir=$(mktemp -d "$PWD/.build/test.XXXXXXXX")
    app="$testDir/PeriapsisCheck.app"
    flags+=(-DPERIAPSIS_SMOKE_TEST)
fi
out="$app/Contents"
mkdir -p "$out/MacOS" "$out/Resources"
cp Info.plist "$out/"
if [[ "${1:-}" == --smoke-test ]]; then
    plutil -replace CFBundleIdentifier -string local.periapsis.Check "$out/Info.plist"
    plutil -replace CFBundleName -string PeriapsisCheck "$out/Info.plist"
fi
cp Assets/Periapsis.icns "$out/Resources/"
cat include/scene.hpp include/physics.hpp include/camera.hpp platform/tracer.metal > "$out/Resources/tracer.metal"
xcrun clang++ "${flags[@]}" -mmacosx-version-min=14.0 -fobjc-arc \
    platform/mac.mm platform/export.mm -o "$out/MacOS/Periapsis" \
    -framework AppKit -framework Metal -framework MetalKit -framework QuartzCore \
    -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework CoreGraphics \
    -framework ImageIO -framework UniformTypeIdentifiers -framework Foundation
codesign --force -s - --timestamp=none "$app"
codesign --verify --strict "$app"
echo "Built $app"
