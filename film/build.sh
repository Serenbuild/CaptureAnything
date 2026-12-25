#!/bin/sh
# 一条命令重做短片：sh film/build.sh [en|zh]（片中界面的语言，字幕总是双语；默认 zh）
# 产出 film/out/CaptureAnything-<语言>.mp4（1080p H.264，对外用）；zh 版另压一份 App/Guide.mp4 放进应用。
# 需要 Node 20+、ffmpeg 7+ 和 Lemo-Opuscar 库（渲染、混流工具），用 LIB 指定位置。
set -e
HERE=$(cd "$(dirname "$0")" && pwd); UI=${1:-zh}
LIB=${LIB:-$HOME/lemo-opuscar}; export LIB
[ -f "$LIB/core/render/video.mjs" ] || { echo "把 LIB 设成 Lemo-Opuscar 库的位置"; exit 1; }
PY="$LIB/.venv/bin/python"; OUT="$HERE/out"; mkdir -p "$OUT"; cd "$LIB"
node core/render/events.mjs "$HERE"
node "$HERE/tools/srt.mjs"
"$PY" "$HERE/mix.py"
"$PY" "$HERE/tools/cuecheck.py"
node core/render/readcheck.mjs "$HERE" --q "ui=$UI" > "$OUT/readcheck.log" || { grep BAD "$OUT/readcheck.log"; exit 1; }
node core/render/video.mjs "$HERE" --fps 60 --workers 5 --q "ui=$UI" --out "$OUT/raw-$UI.mp4"
sh core/render/mux.sh "$OUT/raw-$UI.mp4" "$OUT/mix.wav" "$OUT/loud-$UI.mp4" 60 0          # 只取它母带处理过的声音（-14 LUFS）
# 传递曲线标成 sRGB：标成 BT.709 时 macOS 播放会再换算一次，玫红会偏。
# 应用里那份用 10 位：8 位的取整误差有两三级，字幕底色会和窗口背景差一点，看着像一圈灰边。
COLOR="in_range=pc:out_range=tv:in_color_matrix=bt601:out_color_matrix=bt709:flags=lanczos+accurate_rnd+full_chroma_int,setparams=range=tv:colorspace=bt709:color_primaries=bt709:color_trc=iec61966-2-1"
ffmpeg -hide_banner -loglevel error -y -i "$OUT/raw-$UI.mp4" -i "$OUT/loud-$UI.mp4" -map 0:v -map 1:a -vf "scale=1920:1080:$COLOR,format=yuv420p" \
  -c:v libx264 -preset medium -crf 18 -c:a copy -movflags +faststart "$OUT/CaptureAnything-$UI.mp4"
if [ "$UI" = zh ]; then
  ffmpeg -hide_banner -loglevel error -y -ss 20.75 -i "$OUT/CaptureAnything-zh.mp4" -frames:v 1 -q:v 3 "$HERE/poster.jpg"
  ffmpeg -hide_banner -loglevel error -y -i "$OUT/raw-zh.mp4" -i "$OUT/loud-zh.mp4" -map 0:v -map 1:a -vf "scale=1600:900:$COLOR,format=yuv420p10le" \
    -c:v libx265 -preset medium -crf 27 -x265-params "log-level=error:keyint=600:rskip=0:no-early-skip=1:rdoq-level=0:range=limited:colorprim=bt709:transfer=iec61966-2-1:colormatrix=bt709" \
    -tag:v hvc1 -c:a aac -b:a 112k -movflags +faststart "$HERE/../App/Guide.mp4"
fi
ls -l "$OUT/CaptureAnything-$UI.mp4" "$HERE/../App/Guide.mp4"
