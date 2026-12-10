#!/usr/bin/env bash
# 화면 녹화(.mov) → README 용 GIF: scripts/make-demo-gif.sh <녹화.mov> [결과.gif] [가로 폭]
# 기본 결과 assets/demo.gif, 폭 720px, 초당 15장. 색을 녹화에 맞춰 골라(palette) 글자가 뭉개지지 않게 한다
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IN="$1"; OUT="${2:-$ROOT/assets/demo.gif}"; WIDTH="${3:-720}"
FILTER="fps=15,scale=${WIDTH}:-1:flags=lanczos"
PAL="$(mktemp -t palette).png"
trap 'rm -f "$PAL"' EXIT
ffmpeg -v error -y -i "$IN" -vf "$FILTER,palettegen=stats_mode=diff" "$PAL"
ffmpeg -v error -y -i "$IN" -i "$PAL" -lavfi "$FILTER [x]; [x][1:v] paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" "$OUT"
du -h "$OUT" | awk -v p="$OUT" '{print "→ " p " (" $1 ")"}'
