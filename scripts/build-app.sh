#!/bin/zsh
# Build one app as a universal (arm64 + x86_64) .app bundle.
# Usage: scripts/build-app.sh <AppDir under apps/> "<Display Name>" [output dir]
#   e.g. scripts/build-app.sh MemoryBar "Memory Bar"
set -euo pipefail

ROOT=${0:A:h:h}
TARGET=$1
DISPLAY_NAME=$2
OUT=${3:-"$ROOT/dist"}
DIR="$ROOT/apps/$TARGET"
APP="$OUT/$DISPLAY_NAME.app"

cd "$DIR"
swift build -c release --arch arm64 --arch x86_64
BIN_DIR=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$TARGET" "$APP/Contents/MacOS/$TARGET"
cp "Resources/Info.plist" "$APP/Contents/Info.plist"
# Anything else in Resources (e.g. SlotBar's bundled `slot` command) ships inside the app.
for f in Resources/*(N); do
  [[ ${f:t} == Info.plist ]] && continue
  cp -R "$f" "$APP/Contents/Resources/"
done

# Ad-hoc signature: runs locally; users of a downloaded copy right-click > Open once (see README).
codesign --force --sign - "$APP"
echo "$APP"
