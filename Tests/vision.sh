#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
cat > build/main.swift <<'SWIFT'
import AppKit
_ = NSApplication.shared
do { try selfTest() }
catch { print(error); exit(1) }
SWIFT
xcrun clang -target "$(uname -m)-apple-macos14.0" -Os -c Core/Stitch.c -o build/Stitch.o
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -import-objc-header Core/Bridge.h \
    App/Language.swift App/Theme.swift App/Canvas.swift App/Privacy.swift App/Imaging.swift App/SelfTest.swift build/main.swift build/Stitch.o -o build/test-vision
build/test-vision
