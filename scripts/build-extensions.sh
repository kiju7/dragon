#!/usr/bin/env bash
# 모든 확장을 빌드(Rust→WASM)하거나 복사(스크립트)해서 dist/extensions/<id>/ 에 모은다.
#
#   scripts/build-extensions.sh            빌드만
#   scripts/build-extensions.sh --install  빌드 후 내 맥에 설치 (dg install)
#   scripts/build-extensions.sh --index    빌드 후 dist/registry/index.json 생성
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist/extensions"
TARGET=wasm32-unknown-unknown
DG="$ROOT/app/.build/release/dg"

INSTALL=0; INDEX=0
for a in "$@"; do
  case "$a" in
    --install) INSTALL=1 ;;
    --index) INDEX=1 ;;
    *) echo "모르는 옵션: $a"; exit 1 ;;
  esac
done

rustup target add "$TARGET" >/dev/null 2>&1 || true
# Rust 확장들이 빌드 결과를 함께 쓰도록 (의존성 재빌드 방지)
export CARGO_TARGET_DIR="$ROOT/target"

rm -rf "$DIST"; mkdir -p "$DIST"
for dir in "$ROOT"/extensions/*/; do
  dir="${dir%/}"
  [ -f "$dir/manifest.json" ] || continue
  read -r id runtime entry < <(python3 -c '
import json,sys; m=json.load(open(sys.argv[1]))
print(m["id"], m.get("runtime","wasm"), m.get("entry","-"))' "$dir/manifest.json")
  mkdir -p "$DIST/$id"
  cp "$dir/manifest.json" "$DIST/$id/manifest.json"
  if [ "$runtime" = wasm ]; then
    crate="$(basename "$dir")"
    cargo build --manifest-path "$dir/Cargo.toml" --release --target "$TARGET" --quiet
    out="$CARGO_TARGET_DIR/$TARGET/release/${crate//-/_}.wasm"
    cp "$out" "$DIST/$id/extension.wasm"
  else
    out="$dir/$entry"
    cp "$out" "$DIST/$id/$entry"
    # manifest 의 files (함께 설치할 파일). 없으면 확장 폴더의 prepare.sh 로 만든다
    files="$(python3 -c 'import json,sys; print("\n".join(json.load(open(sys.argv[1])).get("files") or []))' "$dir/manifest.json")"
    if [ -n "$files" ]; then
      while IFS= read -r f; do
        if [ ! -f "$dir/$f" ] && [ -x "$dir/prepare.sh" ]; then "$dir/prepare.sh"; fi
        [ -f "$dir/$f" ] || { echo "$id: 함께 설치할 파일이 없습니다: $f"; exit 1; }
        mkdir -p "$DIST/$id/$(dirname "$f")"
        cp -p "$dir/$f" "$DIST/$id/$f"
      done <<< "$files"
    fi
  fi
  printf '  %-16s %-12s %6s KB\n' "$id" "$runtime" "$(( ($(stat -f%z "$out") + 1023) / 1024 ))"
done

if [ "$INSTALL" = 1 ] || [ "$INDEX" = 1 ]; then
  (cd "$ROOT/app" && swift build -c release --product dg --quiet)
fi

if [ "$INSTALL" = 1 ]; then
  for d in "$DIST"/*/; do "$DG" install "$d" --yes; done
fi

if [ "$INDEX" = 1 ]; then
  mkdir -p "$ROOT/dist/registry"
  rm -rf "$ROOT/dist/registry"; mkdir -p "$ROOT/dist/registry"
  # 실행 파일을 index.json 옆으로 복사해서, 폴더 통째로 올리면 바로 받을 수 있게 한다
  cp -R "$DIST"/* "$ROOT/dist/registry/"
  "$DG" index "$ROOT/dist/registry" ${SOURCE_BASE:+--source "$SOURCE_BASE"} > "$ROOT/dist/registry/index.json.tmp"
  mv "$ROOT/dist/registry/index.json.tmp" "$ROOT/dist/registry/index.json"
  echo "→ dist/registry/index.json"
fi
