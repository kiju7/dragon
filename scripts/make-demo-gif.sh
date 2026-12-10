#!/usr/bin/env bash
# 창 하나를 딱 맞게 녹화한 .mov → README 용 GIF
#   scripts/make-demo-gif.sh <녹화.mov> [결과.gif] [가로 폭]
# - 창의 둥근 모서리 밖(바탕화면이 비치는 곳)을 지우고, 밝은 배경 위에 그림자와 함께 올린다
# - 초당 30장, 색은 녹화에 맞춰 골라(palette) 글자가 뭉개지지 않게 한다
# 환경 변수: RADIUS (녹화 픽셀 기준 창 모서리 반경, 기본 48 = 레티나 24pt), PAD (둘레 여백, 기본 56), FPS (기본 30)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IN="$1"; OUT="${2:-$ROOT/assets/demo-copy-path.gif}"; WIDTH="${3:-720}"
R="${RADIUS:-48}"; PAD="${PAD:-56}"; FPS="${FPS:-30}"

IFS=x read -r W H < <(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=s=x:p=0 "$IN")
DUR="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$IN")"
CW=$((W + PAD * 2)); CH=$((H + PAD * 2))
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# 둥근 사각형 가림막 (가장자리는 부드럽게)
ffmpeg -v error -y -f lavfi -i "color=black:s=${W}x${H}" -frames:v 1 -vf "format=gray,geq=lum='255*clip($R+0.5-hypot(max(max($R-X\,X-($W-1-$R))\,0)\,max(max($R-Y\,Y-($H-1-$R))\,0))\,0\,1)'" "$TMP/mask.png"
# 배경: 옅은 회색 + 창 아래로 살짝 내려앉은 흐린 그림자
ffmpeg -v error -y -f lavfi -i "color=0xF2F3F6:s=${CW}x${CH}" -f lavfi -i "color=black:s=${CW}x${CH}" -i "$TMP/mask.png" -frames:v 1 -filter_complex "
  [1]format=gray,split[cv][k]; [cv][2]overlay=$PAD:$((PAD + 10)),gblur=sigma=22,lutyuv=y=val*0.22[a];
  [k]format=rgba[kk]; [kk][a]alphamerge[sh]; [0][sh]overlay=format=auto" "$TMP/bg.png"

FILTER="[1]format=gray[m]; [0][m]alphamerge[w]; [2][w]overlay=$PAD:$PAD:shortest=1,fps=$FPS,scale=${WIDTH}:-1:flags=lanczos"
ffmpeg -v error -y -i "$IN" -loop 1 -t "$DUR" -i "$TMP/mask.png" -loop 1 -t "$DUR" -i "$TMP/bg.png" -filter_complex "$FILTER,palettegen=stats_mode=diff" -frames:v 1 "$TMP/pal.png"
ffmpeg -v error -y -i "$IN" -loop 1 -t "$DUR" -i "$TMP/mask.png" -loop 1 -t "$DUR" -i "$TMP/bg.png" -i "$TMP/pal.png" -filter_complex "$FILTER [x]; [x][3] paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" "$OUT"
du -h "$OUT" | awk -v p="$OUT" '{print "→ " p " (" $1 ")"}'
