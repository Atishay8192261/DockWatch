#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/DockWatch.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "Building DockWatch (release)..."
cd "$ROOT_DIR"
swift build -c release --disable-sandbox

BIN_PATH="$ROOT_DIR/.build/release/DockWatch"
if [ ! -f "$BIN_PATH" ]; then
    BIN_PATH="$(swift build -c release --disable-sandbox --show-bin-path)/DockWatch"
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/DockWatch"
chmod +x "$MACOS_DIR/DockWatch"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

echo "Ad-hoc signing DockWatch.app..."
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "Built bundle: $APP_DIR"
