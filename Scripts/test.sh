#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
cc -std=c11 -Wall -Wextra -Werror -pedantic -O2 -ICore Tests/stitch.c Core/Stitch.c -o build/test-scroll
build/test-scroll
cc -std=c11 -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -ICore Tests/stitch.c Core/Stitch.c -o build/test-sanitized
ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=halt_on_error=1 build/test-sanitized
