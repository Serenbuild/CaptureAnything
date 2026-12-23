#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo "请在 Apple Silicon Mac 上原生运行构建脚本。"
    exit 1
fi
APP=build/CaptureAnything.app
BIN="$APP/Contents/MacOS/CaptureAnything"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist
xcrun clang -target arm64-apple-macos14.0 -std=c11 -Os -Wall -Wextra -Werror -c Core/Stitch.c -o build/Stitch.o
xcrun swiftc -swift-version 5 -target arm64-apple-macos14.0 -Osize -whole-module-optimization \
  -import-objc-header Core/Stitch.h App/*.swift build/Stitch.o -o "$BIN"
mkdir -p build/AppIcon.iconset
xcrun swift Scripts/Icon.swift
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cp App/Info.plist "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"
codesign --force --sign - --identifier com.serenbuild.CaptureAnything "$APP"
codesign --verify --strict --verbose=2 "$APP"
"$BIN" --self-test
du -sh "$APP"
file "$BIN"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/CaptureAnything.app"
ln -s /Applications "$STAGE/Applications"
DMG=dist/CaptureAnything-0.1.0-preview-arm64.dmg
hdiutil create -quiet -ov -volname CaptureAnything -format UDZO -srcfolder "$STAGE" "$DMG"
hdiutil verify "$DMG"
shasum -a 256 "$DMG"
