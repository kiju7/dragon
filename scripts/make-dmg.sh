#!/usr/bin/env bash
# DragOn.app → 설치용 DMG (열면 앱과 '응용 프로그램' 바로가기가 보이고, 앱을 끌어다 놓으면 설치)
#   scripts/make-dmg.sh <DragOn.app 경로> <만들 dmg 경로>
set -euo pipefail
APP="$1"; OUT="$2"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/DragOn.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$OUT"
hdiutil create -volname "DragOn" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT" >/dev/null
# 앱과 같은 인증서로 DMG 도 서명
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null \
  | awk -F'"' '/Developer ID Application|Apple Development/ {print $2; exit}')}"
[[ -n "$SIGN_ID" && "$SIGN_ID" != "-" ]] && codesign --force --sign "$SIGN_ID" "$OUT" >/dev/null
du -h "$OUT" | awk -v p="$OUT" '{print "→ " p " (" $1 ")"}'
