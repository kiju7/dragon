#!/usr/bin/env bash
# DragOn 앱 릴리즈: VERSION 파일의 버전으로 앱을 만들고 GitHub Release(v<버전>)에 DragOn-<버전>.zip 을 올린다.
# 설치된 앱은 이 릴리즈를 보고 "업데이트" 를 띄운다 (AppUpdate).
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

VERSION="$VERSION" "$ROOT/scripts/make-app.sh"
ZIP="$ROOT/dist/DragOn-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$ROOT/dist/DragOn.app" "$ZIP"

git -C "$ROOT" push origin HEAD
gh release create "$TAG" "$ZIP" --repo kiju7/dragon --target "$(git -C "$ROOT" rev-parse HEAD)" \
  --title "DragOn $VERSION" --notes "$NOTES"
