#!/bin/bash
# 用法：build.sh [arm64] [x86_64]，不带参数时两个架构都出包。
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
[[ "$(uname -s)" == Darwin ]] || { echo "请在 Mac 上构建。"; exit 1; }
ARCHS=("$@")
[[ ${#ARCHS[@]} -gt 0 ]] || ARCHS=(arm64 x86_64)
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' App/Info.plist)

mkdir -p build/AppIcon.iconset dist
xcrun swift Scripts/Icon.swift
iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns

# 构建目录里的应用不留系统登记，免得在启动台里和已安装的那份重名出现。
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

STAGE=""
trap 'if [[ -n "$STAGE" ]]; then rm -rf "$STAGE"; fi' EXIT

for ARCH in "${ARCHS[@]}"; do
    case "$ARCH" in
        arm64) LABEL=apple-silicon ;;
        x86_64) LABEL=intel ;;
        *) echo "未知架构：$ARCH"; exit 1 ;;
    esac
    TARGET="$ARCH-apple-macos14.0"
    OUT="build/$ARCH"
    APP="$OUT/CaptureAnything.app"
    BIN="$APP/Contents/MacOS/CaptureWorker"
    AGENT="$APP/Contents/MacOS/CaptureAnything"
    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

    xcrun clang -target "$TARGET" -std=c11 -Os -Wall -Wextra -Werror -c Core/Stitch.c -o "$OUT/Stitch.o"
    xcrun clang -target "$TARGET" -fobjc-arc -Os -Wall -Wextra -Werror -Wno-unused-parameter \
      -Wno-four-char-constants Agent/agent.m -framework AppKit -framework Carbon -o "$AGENT"
    xcrun swiftc -swift-version 5 -target "$TARGET" -Osize -whole-module-optimization \
      -import-objc-header Core/Stitch.h App/*.swift "$OUT/Stitch.o" -o "$BIN"
    strip -x "$AGENT" "$BIN"
    cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
    cp App/Info.plist "$APP/Contents/Info.plist"
    plutil -lint "$APP/Contents/Info.plist"
    codesign --force --sign - --identifier com.serenbuild.CaptureAnything.worker "$BIN"
    codesign --force --sign - --identifier com.serenbuild.CaptureAnything "$APP"
    codesign --verify --strict --verbose=2 "$APP"
    test "$(lipo -archs "$BIN")" = "$ARCH"
    test "$(lipo -archs "$AGENT")" = "$ARCH"

    if arch "-$ARCH" /usr/bin/true 2>/dev/null; then
        # 自检中途退出时退出码可能仍是 0，所以要看到结束标记才算通过。
        "$BIN" --self-test | tee "$OUT/self-test.log"
        grep -qx 'SELF-TEST COMPLETE' "$OUT/self-test.log"
    else
        echo "本机无法运行 $ARCH，跳过它的自检。"
    fi

    du -sh "$APP"
    STAGE=$(mktemp -d)
    ditto "$APP" "$STAGE/CaptureAnything.app"
    ln -s /Applications "$STAGE/Applications"
    DMG="dist/CaptureAnything-$VERSION-preview-$LABEL.dmg"
    hdiutil create -quiet -ov -volname CaptureAnything -format UDZO -srcfolder "$STAGE" "$DMG"
    hdiutil verify -quiet "$DMG"
    shasum -a 256 "$DMG"
    rm -rf "$STAGE"
    STAGE=""
    "$LSREGISTER" -u "$PWD/$APP" >/dev/null 2>&1 || true
done
