#!/bin/bash
# Build the installation assistant and recording application on a Mac with Apple command-line tools.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$(mktemp -d "$ROOT/build-XXXXXXXX")"
APP="$OUT/录唱 · 阿乡版安装器.app"
RES="$APP/Contents/Resources"
mkdir -p "$RES" "$APP/Contents/MacOS"
cp "$ROOT"/Studio*.swift "$ROOT/install.sh" "$ROOT/KTake.patch" "$ROOT/Interface.patch" "$ROOT/AppIcon.icns" "$RES/"
ditto "$ROOT/Voice" "$RES/Voice"
cp "$ROOT/Airwindows/Airwindows-LICENSE.txt" "$RES/Voice/"
cp "$ROOT/Airwindows/LICENSE.md" "$RES/Voice/Consolidated-LICENSE.txt"
cp "$ROOT/Setup-Info.plist" "$APP/Contents/Info.plist"
sha=6a5702e4f86fdef050650f9d5b1a99e53b62258a
curl -fLsS --retry 3 "https://codeload.github.com/rifflelin/ktake/zip/$sha" -o "$OUT/upstream.zip"
test "$(shasum -a 256 "$OUT/upstream.zip" | awk '{print $1}')" = a0fba3d4565c6b0bad943c52c58f5b603ebcce68413589f56e88310c75b343cf
ditto -x -k "$OUT/upstream.zip" "$OUT/source"
SRC="$OUT/source/ktake-$sha"
(cd "$SRC" && /usr/bin/patch -f -p1 < "$ROOT/KTake.patch" && /usr/bin/patch -f -p1 < "$ROOT/Interface.patch")
cp "$ROOT"/Studio*.swift "$SRC/Sources/KTVPro/"
for arch in arm64 x86_64; do
    mkdir -p "$RES/compiled/$arch"
    xcrun swiftc -swift-version 5 -parse-as-library -target "$arch-apple-macosx14.0" -O -whole-module-optimization -module-name KTake "$SRC"/Sources/KTVPro/*.swift -o "$RES/compiled/$arch/KTake"
done
args=(-arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -O2)
xcrun clang "${args[@]}" -fobjc-arc -fblocks "$ROOT/Setup.m" -framework Cocoa -o "$APP/Contents/MacOS/Setup"
xcrun clang "${args[@]}" "$ROOT/align.c" -o "$RES/studio-align"
xcrun clang++ "${args[@]}" -std=c++17 "$ROOT"/Airwindows/*.cpp -o "$RES/studio-color"
for binary in "$RES"/compiled/*/KTake "$RES"/studio-{align,color}; do codesign --force -s - "$binary"; done
codesign --force -s - "$APP"
codesign --verify --strict "$APP"
ditto -c -k --keepParent "$APP" "$OUT/录唱 · 阿乡版安装器.zip"
printf '%s\n' "$OUT/录唱 · 阿乡版安装器.zip"

