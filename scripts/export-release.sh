#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED="$ROOT/build"
APP="$DERIVED/Build/Products/Release/FlowRecorder.app"
OUT_DIR="$ROOT/dist"

cd "$ROOT"
rm -rf "$DERIVED" "$OUT_DIR"
mkdir -p "$OUT_DIR"

xcodebuild \
  -scheme FlowRecorder \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED" \
  clean build

cp -R "$APP" "$OUT_DIR/"

echo ""
echo "App exportada:"
echo "  $OUT_DIR/FlowRecorder.app"
echo ""
codesign -dv --verbose=4 "$OUT_DIR/FlowRecorder.app" 2>&1 | head -20
echo ""
echo "Para abrir: open \"$OUT_DIR/FlowRecorder.app\""
