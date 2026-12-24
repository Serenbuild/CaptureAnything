#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# 常驻进程（含菜单栏图标）空闲 6 秒后的内存。AppKit 状态栏下限约 12 MB，超过 14 MB 视为退化。
build/CaptureAnything.app/Contents/MacOS/CaptureAnything --measure-idle | tee build/idle.log
kib=$(sed -n 's/.*phys_footprint=\([0-9]*\) KiB.*/\1/p' build/idle.log)
test -n "$kib"
test "$kib" -lt 14336
