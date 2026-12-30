#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="PaperDrop"
APP_BUNDLE="$ROOT_DIR/$APP_NAME.app"
SDK_PATH="$(xcrun --show-sdk-path)"
CACHE_DIR="/tmp/paperdrop-module-cache"
mkdir -p "$CACHE_DIR"

UNIVERSAL="${UNIVERSAL:-0}"

echo "Building $APP_NAME (release, macOS)..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

COMMON_FLAGS=(
  -O
  -sdk "$SDK_PATH"
  -module-cache-path "$CACHE_DIR"
  -framework AppKit
  -framework SwiftUI
  -framework WebKit
  -framework Carbon
  -framework QuartzCore
  -framework Combine
  -framework Vision
  -framework UniformTypeIdentifiers
)

if [[ "$UNIVERSAL" == "1" ]]; then
  echo "Compiling arm64 slice..."
  swiftc "${COMMON_FLAGS[@]}" -target arm64-apple-macosx14.0 \
    "$ROOT_DIR"/Sources/PaperDrop/*.swift \
    -o "/tmp/${APP_NAME}-arm64"

  echo "Compiling x86_64 slice..."
  swiftc "${COMMON_FLAGS[@]}" -target x86_64-apple-macosx14.0 \
    "$ROOT_DIR"/Sources/PaperDrop/*.swift \
    -o "/tmp/${APP_NAME}-x86_64"

  echo "Merging Universal binary (arm64 + x86_64)..."
  lipo -create "/tmp/${APP_NAME}-arm64" "/tmp/${APP_NAME}-x86_64" \
    -output "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
  rm -f "/tmp/${APP_NAME}-arm64" "/tmp/${APP_NAME}-x86_64"
else
  swiftc "${COMMON_FLAGS[@]}" -target arm64-apple-macosx14.0 \
    "$ROOT_DIR"/Sources/PaperDrop/*.swift \
    -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
fi

cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [[ -f "$ROOT_DIR/Resources/PaperDrop.icns" ]]; then
  cp "$ROOT_DIR/Resources/PaperDrop.icns" "$APP_BUNDLE/Contents/Resources/PaperDrop.icns"
fi
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

codesign --force --deep --sign - "$APP_BUNDLE"

echo "Built $APP_BUNDLE successfully."
