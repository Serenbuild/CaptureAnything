#!/bin/bash
# 用法：smoke.sh [架构]，默认本机架构。
set -euo pipefail
cd "$(dirname "$0")/.."
ARCH=${1:-$(uname -m)}
trap '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/build/$ARCH/CaptureAnything.app" >/dev/null 2>&1 || true' EXIT
# 常驻进程（含菜单栏图标）空闲 6 秒后的内存。AppKit 状态栏下限约 12 MB，超过 14 MB 视为退化。
"build/$ARCH/CaptureAnything.app/Contents/MacOS/CaptureAnything" --measure-idle | tee "build/$ARCH/idle.log"
kib=$(sed -n 's/.*phys_footprint=\([0-9]*\) KiB.*/\1/p' "build/$ARCH/idle.log")
test -n "$kib"
test "$kib" -lt 14336
