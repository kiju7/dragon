#!/usr/bin/env bash
# DragOn 앱 릴리즈: VERSION 파일의 버전으로 앱을 만들고 GitHub Release(v<버전>)에 올린다.
#   DragOn-<버전>.zip  설치된 앱이 보고 "업데이트" 를 띄우는 파일 (AppUpdate)
#   DragOn.dmg         처음 설치용 (README 의 다운로드 링크)
#
#   1. VERSION 파일의 버전을 올리고 커밋
#   2. scripts/release-app.sh ["릴리즈 설명"]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(cat "$ROOT/VERSION")"
TAG="v$VERSION"
NOTES="${1:-DragOn $VERSION}"

if gh release view "$TAG" --repo kiju7/dragon >/dev/null 2>&1; then
  echo "이미 $TAG 릴리즈가 있습니다. VERSION 을 올리세요"; exit 1
fi
[[ -z "$(git -C "$ROOT" status --porcelain)" ]] || { echo "커밋하지 않은 변경이 있습니다"; exit 1; }

# 쓰고 있는 dist/DragOn.app 은 그대로 두고 dist/release 에 만든다 (앱 안 업데이트로 바꿔 끼울 수 있게)
OUT="$ROOT/dist/release"
VERSION="$VERSION" OUT="$OUT" "$ROOT/scripts/make-app.sh"
ZIP="$OUT/DragOn-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$OUT/DragOn.app" "$ZIP"
# 처음 설치용 DMG. 이름에 버전을 넣지 않아야 README 의 releases/latest/download/DragOn.dmg 가 늘 최신을 가리킨다
DMG="$OUT/DragOn.dmg"
"$ROOT/scripts/make-dmg.sh" "$OUT/DragOn.app" "$DMG"
# 다 묶었으면 앱 폴더는 지운다 (남겨 두면 Spotlight·Launchpad 에 DragOn 이 여러 개 보임)
rm -rf "$OUT/DragOn.app"

git -C "$ROOT" push origin HEAD
gh release create "$TAG" "$ZIP" "$DMG" --repo kiju7/dragon --target "$(git -C "$ROOT" rev-parse HEAD)" \
  --title "DragOn $VERSION" --notes "$NOTES"
