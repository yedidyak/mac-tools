#!/bin/zsh
# Build all apps into dist/ and zip them for a release: dist/mac-tools.zip
set -euo pipefail
ROOT=${0:A:h:h}
OUT="$ROOT/dist"
rm -rf "$OUT"; mkdir -p "$OUT"
"$ROOT/scripts/build-app.sh" MemoryBar "Memory Bar" "$OUT"
"$ROOT/scripts/build-app.sh" DiskSpaceBar "Disk Space Bar" "$OUT"
"$ROOT/scripts/build-app.sh" SlotBar "Slot Bar" "$OUT"
cd "$OUT"
ditto -c -k --keepParent "Memory Bar.app" "Memory-Bar.zip"
ditto -c -k --keepParent "Disk Space Bar.app" "Disk-Space-Bar.zip"
ditto -c -k --keepParent "Slot Bar.app" "Slot-Bar.zip"
echo "built: $(ls *.zip | tr '\n' ' ')"
