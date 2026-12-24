#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo "请在 Apple Silicon Mac 上原生运行构建脚本。"
    exit 1
fi
APP=build/CaptureAnything.app
BIN="$APP/Contents/MacOS/CaptureWorker"
AGENT="$APP/Contents/MacOS/CaptureAnything"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist
xcrun clang -target arm64-apple-macos14.0 -std=c11 -Os -Wall -Wextra -Werror -c Core/Stitch.c -o build/Stitch.o
xcrun clang -target arm64-apple-macos14.0 -fobjc-arc -Os -Wall -Wextra -Werror -Wno-unused-parameter \
  -Wno-four-char-constants Agent/agent.m -framework AppKit -framework Carbon -o "$AGENT"
xcrun swiftc -swift-version 5 -target arm64-apple-macos14.0 -Osize -whole-module-optimization \
  -import-objc-header Core/Stitch.h App/*.swift build/Stitch.o -o "$BIN"
strip -x "$AGENT" "$BIN"
mkdir -p build/AppIcon.iconset
xcrun swift Scripts/Icon.swift
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cp App/Info.plist "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"
codesign --force --sign - --identifier com.serenbuild.CaptureAnything.worker "$BIN"
codesign --force --sign - --identifier com.serenbuild.CaptureAnything "$APP"
codesign --verify --strict --verbose=2 "$APP"
# 自检中途退出时退出码可能仍是 0，所以要看到结束标记才算通过。
"$BIN" --self-test | tee build/self-test.log
grep -qx 'SELF-TEST COMPLETE' build/self-test.log
du -sh "$APP"
file "$AGENT" "$BIN"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/CaptureAnything.app"
ln -s /Applications "$STAGE/Applications"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' App/Info.plist)
DMG="dist/CaptureAnything-$VERSION-preview-arm64.dmg"
hdiutil create -quiet -ov -volname CaptureAnything -format UDZO -srcfolder "$STAGE" "$DMG"
hdiutil verify "$DMG"
shasum -a 256 "$DMG"
