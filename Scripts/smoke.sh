#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
BIN=build/CaptureAnything.app/Contents/MacOS/CaptureAnything
"$BIN" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
sleep 3
for i in 1 2 3; do
    kill -0 "$pid"
    echo "Idle RSS sample $i (KiB): $(ps -p "$pid" -o rss=)"
    sleep 2
done
kill -0 "$pid"
