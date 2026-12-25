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

# 发布版不带自检代码；测试版用同样的编译参数另编一份。
SOURCES=()
for f in App/*.swift; do
    case "$f" in App/SelfTest.swift|App/WindowCheck.swift|App/RegressionCheck.swift) ;; *) SOURCES+=("$f") ;; esac
done
SWIFT_FLAGS=(-swift-version 5 -Osize -whole-module-optimization -import-objc-header Core/Bridge.h
             -Xlinker -dead_strip -Xfrontend -disable-reflection-metadata)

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
      -Wno-four-char-constants -ICore Agent/agent.m -framework AppKit -framework Carbon -o "$AGENT"
    xcrun swiftc "${SWIFT_FLAGS[@]}" -target "$TARGET" "${SOURCES[@]}" "$OUT/Stitch.o" -o "$BIN"
    strip -x "$AGENT" "$BIN"
    cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
    cp App/Info.plist "$APP/Contents/Info.plist"
    cp App/Guide.mp4 "$APP/Contents/Resources/Guide.mp4"   # 上手短片，由 film/build.sh 生成
    plutil -lint "$APP/Contents/Info.plist"
    # hardened runtime 挡住 DYLD_INSERT_LIBRARIES，别的程序不能借本应用的录屏和辅助功能权限。
    codesign --force --options runtime --sign - --identifier com.serenbuild.CaptureAnything.worker "$BIN"
    codesign --force --options runtime --sign - --identifier com.serenbuild.CaptureAnything "$APP"
    codesign --verify --strict --verbose=2 "$APP"
    for f in "$AGENT" "$BIN"; do
        codesign -d --verbose=2 "$f" 2>&1 | grep 'flags=.*runtime' >/dev/null || { echo "$f 没有启用 hardened runtime"; exit 1; }
    done
    test "$(lipo -archs "$BIN")" = "$ARCH"
    test "$(lipo -archs "$AGENT")" = "$ARCH"

    if arch "-$ARCH" /usr/bin/true 2>/dev/null; then
        # 发布版本身要能启动：权限探针只返回 0 或 1。
        "$BIN" --probe-accessibility || [[ $? -eq 1 ]]
        # 测试版放进一份应用副本里运行，环境和发布版一致。
        TEST="$OUT/test/CaptureAnything.app"
        rm -rf "$OUT/test"
        mkdir -p "$OUT/test"
        ditto "$APP" "$TEST"
        xcrun swiftc "${SWIFT_FLAGS[@]}" -D SELF_TEST -target "$TARGET" App/*.swift "$OUT/Stitch.o" \
          -o "$TEST/Contents/MacOS/CaptureWorker"
        # x86_64 链接器不会自动签名，得先签里面的可执行文件。
        codesign --force --options runtime --sign - "$TEST/Contents/MacOS/CaptureWorker"
        codesign --force --options runtime --sign - "$TEST"
        # 自检中途退出时退出码可能仍是 0，所以要看到结束标记才算通过。
        "$TEST/Contents/MacOS/CaptureWorker" --self-test | tee "$OUT/self-test.log"
        grep -qx 'SELF-TEST COMPLETE' "$OUT/self-test.log"
        "$LSREGISTER" -u "$PWD/$TEST" >/dev/null 2>&1 || true
        rm -rf "$OUT/test"
    else
        echo "本机无法运行 $ARCH，跳过它的自检。"
    fi

    du -sh "$APP"
    STAGE=$(mktemp -d)
    ditto "$APP" "$STAGE/CaptureAnything.app"
    ln -s /Applications "$STAGE/Applications"
    DMG="dist/CaptureAnything-$VERSION-preview-$LABEL.dmg"
    # ULMO 是 LZMA 压缩，比 UDZO 小约三成，macOS 10.15 起能打开。
    hdiutil create -quiet -ov -volname CaptureAnything -format ULMO -srcfolder "$STAGE" "$DMG"
    hdiutil verify -quiet "$DMG"
    shasum -a 256 "$DMG"
    rm -rf "$STAGE"
    STAGE=""
    "$LSREGISTER" -u "$PWD/$APP" >/dev/null 2>&1 || true
done
