#!/bin/sh
# 界面改了就重跑：把真实的工具条、长图控制条渲染成 film/ui/*.png
set -e
cd "$(dirname "$0")/../.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cp film/tools/ui.swift "$T/main.swift"
set --; for f in App/*.swift; do case "$f" in App/main.swift|App/SelfTest.swift|App/WindowCheck.swift|App/RegressionCheck.swift) ;; *) set -- "$@" "$f" ;; esac; done
xcrun clang -Os -c Core/Stitch.c -o "$T/S.o"
xcrun swiftc -suppress-warnings -swift-version 5 -Onone -import-objc-header Core/Bridge.h -target "$(uname -m)-apple-macos14.0" "$@" "$T/main.swift" "$T/S.o" -o "$T/render"
rm -f film/ui/*.png; mkdir -p film/ui
"$T/render" "$PWD/film/ui"
