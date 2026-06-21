#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build/arm64-apple-macosx/release"
APP_NAME="Insta360Helper"
APP_DIR="$ROOT_DIR/dist/$APP_NAME.app"

mkdir -p "$ROOT_DIR/dist"

env \
  CLANG_MODULE_CACHE_PATH=/private/tmp/clang-module-cache \
  SWIFTPM_CUSTOM_CACHE_PATH=/private/tmp/swiftpm-cache \
  swift build -c release -Xswiftc -module-cache-path -Xswiftc /private/tmp/swift-module-cache

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$ROOT_DIR/Support/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT_DIR/Support/LunaHelperApp.icns" "$APP_DIR/Contents/Resources/Insta360Helper.icns"
cp "$BUILD_DIR/$APP_NAME" "$APP_DIR/Contents/MacOS/$APP_NAME"
chmod +x "$APP_DIR/Contents/MacOS/$APP_NAME"

echo "Created app bundle at: $APP_DIR"
