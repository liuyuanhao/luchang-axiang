#!/bin/bash
set -euo pipefail
app="$1"
log="$HOME/Library/Logs/ShengJian-install.log"
codesign --verify --strict "$app"
resources="$app/Contents/Resources"
for file in "$resources"/compiled/*/KTake "$resources"/studio-{align,color}; do
  codesign --verify --strict "$file"
done
python3 Tests/alignment.py "$resources/studio-align"
if ! bash "$resources/install.sh" --verify-only; then
  tail -n 100 "$log"
  echo "::error::$(tail -n 16 "$log" | tr '\n' ' ' | cut -c1-3500)"
  exit 1
fi
