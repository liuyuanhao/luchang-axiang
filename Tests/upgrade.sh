#!/bin/bash
set -euo pipefail
# The install/upgrade scenario owns the Applications directory of a fresh CI runner.
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "Run this test on a fresh GitHub Actions macOS runner."; exit 1; }
resources="$1/Contents/Resources"
apps="$HOME/Applications"
dest="$apps/录唱 · 阿乡版.app"
[ ! -e "$dest" ]
mkdir -p "$dest/Contents/Resources"
/usr/bin/plutil -create xml1 "$dest/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleIdentifier -string studio.shengjian.singer "$dest/Contents/Info.plist"
echo "older build" > "$dest/Contents/Resources/StudioBuild"
bash "$resources/install.sh" --no-launch
test "$(cat "$dest/Contents/Resources/StudioBuild")" = "$(sed -n 's/^BUILD="\(.*\)"$/\1/p' install.sh)"
codesign --verify --strict "$dest"
test -d "$apps/MultiPost.app"
codesign --verify "$apps/MultiPost.app"
inode=$(stat -f %i "$dest")
bash "$resources/install.sh" --no-launch
test "$inode" = "$(stat -f %i "$dest")"
