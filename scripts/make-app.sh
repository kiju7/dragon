#!/usr/bin/env bash
# DragOn.app 만들기 (기본 확장 포함) → dist/DragOn.app
# --install: 만든 앱을 /Applications/DragOn.app 으로 옮김 (로그인 시 자동 실행은 앱 위치가 고정돼야 안정적.
#            dist 에 사본을 남기면 Spotlight·Launchpad 에 앱이 두 개 보여서 옮긴다)
set -euo pipefail
INSTALL=0
[[ "${1:-}" == "--install" ]] && INSTALL=1
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# OUT: 앱을 만들 폴더 (기본 dist). 릴리즈는 dist/release 에 만들어 쓰던 앱을 건드리지 않는다
APP="${OUT:-$ROOT/dist}/DragOn.app"
VERSION="${VERSION:-$(cat "$ROOT/VERSION")}"

"$ROOT/scripts/build-extensions.sh"
(cd "$ROOT/app" && swift build -c release --product DragOn --quiet)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/app/.build/release/DragOn" "$APP/Contents/MacOS/DragOn"
# 앱 아이콘 (다시 그리려면: swift scripts/make-icon.swift .)
cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# 앱에는 기본 확장(경로 복사)만 넣는다. 나머지는 모두 "확장 둘러보기"에서 따로 설치하거나
# `app/.build/release/dg install extensions/<id>` 로 설치한다.
BUNDLED=(copy-path)
mkdir -p "$APP/Contents/Resources/extensions"
for id in "${BUNDLED[@]}"; do
  cp -R "$ROOT/dist/extensions/$id" "$APP/Contents/Resources/extensions/$id"
done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>DragOn</string>
  <key>CFBundleDisplayName</key><string>DragOn</string>
  <key>CFBundleIdentifier</key><string>dev.dragon.app</string>
  <key>CFBundleExecutable</key><string>DragOn</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>단축키를 눌렀을 때 Finder에서 고른 파일을 확인하기 위해 사용합니다.</string>
</dict></plist>
PLIST

# 서명. 임시 서명(-)은 빌드할 때마다 macOS가 다른 앱으로 보고 폴더 접근·자동화 허용을 잊어버린다.
# 그래서 키체인에 인증서가 있으면 그것으로 서명한다 (SIGN_ID 로 직접 지정 가능, "-" 면 임시 서명).
# 배포 시에는 Developer ID 서명 + 공증 필요
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null \
  | awk -F'"' '/Developer ID Application|Apple Development/ {print $2; exit}')}"
SIGN_ID="${SIGN_ID:--}"
codesign --force --deep --sign "$SIGN_ID" "$APP" >/dev/null
if [[ "$SIGN_ID" == "-" ]]; then
  echo "⚠ 임시 서명: 빌드할 때마다 폴더 접근 허용을 다시 물을 수 있음 (인증서를 만들거나 SIGN_ID 지정)"
else
  echo "서명: $SIGN_ID"
fi
du -sh "$APP" | awk -v p="$APP" '{print "→ " p " (" $1 ")"}'

if (( INSTALL )); then
  rm -rf /Applications/DragOn.app
  mv "$APP" /Applications/DragOn.app
  echo "→ /Applications/DragOn.app 으로 옮김"
fi
