#!/usr/bin/env bash
# DragOn.app → 설치용 DMG: 밝은 배경에 앱과 Applications 를 나란히, 화살표로 끌어다 놓기 안내
#   scripts/make-dmg.sh <DragOn.app 경로> <만들 dmg 경로>
# 창 꾸미기는 dmgbuild (dist/.dmgenv 에 자동 설치), 배경은 swift scripts/make-dmg-background.swift .
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"; OUT="$2"
ENV="$ROOT/dist/.dmgenv"
if [[ ! -x "$ENV/bin/dmgbuild" ]]; then
  python3 -m venv "$ENV"
  "$ENV/bin/pip" install -q dmgbuild
fi
rm -f "$OUT"
"$ENV/bin/dmgbuild" -s "$ROOT/scripts/dmg-settings.py" -D app="$APP" -D root="$ROOT" "DragOn" "$OUT" >/dev/null
# 앱과 같은 인증서로 DMG 도 서명
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null \
  | awk -F'"' '/Developer ID Application|Apple Development/ {print $2; exit}')}"
[[ -n "$SIGN_ID" && "$SIGN_ID" != "-" ]] && codesign --force --sign "$SIGN_ID" "$OUT" >/dev/null
du -h "$OUT" | awk -v p="$OUT" '{print "→ " p " (" $1 ")"}'
