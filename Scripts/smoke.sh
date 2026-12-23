#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build/CaptureAnything.app/Contents/MacOS/CaptureAnything --measure-idle | tee build/idle.log
test "$(grep -c 'phys_footprint=' build/idle.log)" -eq 3
