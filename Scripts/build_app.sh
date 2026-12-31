#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/DockWatch.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$ROOT_DIR"
export MACOSX_DEPLOYMENT_TARGET=14.0

if ! xcrun --find clang >/dev/null 2>&1 && [ -d /Library/Developer/CommandLineTools ]; then
    export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
    export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
    export PATH="/Library/Developer/CommandLineTools/usr/bin:${PATH}"
fi

echo "Building Rust core static library (aarch64-apple-darwin)..."
cargo build --release --target aarch64-apple-darwin -p dockwatch-core

echo "Building cross-platform Rust CLI (release)... "
cargo build --release -p dockwatch-cli

echo "Building native macOS DockWatch UI (release)..."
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
swift "$ROOT_DIR/Scripts/generate_icon.swift" "$RESOURCES_DIR/AppIcon.icns"

echo "Ad-hoc signing DockWatch.app..."
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "Built macOS bundle: $APP_DIR"
echo "Built Rust CLI:     $ROOT_DIR/target/release/dockwatch"
