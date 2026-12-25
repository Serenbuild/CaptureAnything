#!/bin/sh
# 把两款 OFL 字体裁到片子用到的字：sh film/tools/fonts.sh <Inter.ttf> <NotoSansSC.ttf>（需要 fonttools、brotli）
set -e
cd "$(dirname "$0")/.."
G=$(mktemp); trap 'rm -f "$G"' EXIT
cat film.js timeline.js > "$G"
pyftsubset "$1" --text-file="$G" --unicodes=U+0020-007E --flavor=woff2 --layout-features='kern,liga,calt,ccmp,mark' --output-file=fonts/Inter.woff2
pyftsubset "$2" --text-file="$G" --unicodes=U+0020-007E --flavor=woff2 --output-file=fonts/NotoSansSC.woff2
