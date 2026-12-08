#!/bin/zsh
# 경로 복사: 끌어온 파일들의 경로를 한 줄에 하나씩 클립보드에 복사한다.
#
# 형식 = 옵션 action (원형 메뉴에서 ⇧ 를 한 번 더 눌러 고르거나, 설정의 "기본 동작"). 없으면 absolute
#   absolute  /Users/me/proj/src/a.txt
#   relative  src/a.txt        (git 저장소 안이면 저장소 기준, 아니면 고른 파일들의 공통 상위 폴더 기준)
#   home      ~/proj/src/a.txt
#   name      a.txt
set -uo pipefail

opt() { /usr/bin/plutil -extract "$1" raw -o - - <<<"$DRAGON_OPTIONS" 2>/dev/null; }
mode="$(opt action)"
[[ "$mode" == (absolute|relative|home|name) ]] || mode=absolute

# 고른 파일들의 공통 상위 폴더
common="${1:h}"
for f in "$@"; do
  while [[ "$f" != "$common"/* && "$common" != "/" ]]; do common="${common:h}"; done
done

git_root() {
  [[ -x /usr/bin/git ]] || return 1
  /usr/bin/git -C "${1:h}" rev-parse --show-toplevel 2>/dev/null
}

lines=()
for f in "$@"; do
  case "$mode" in
    relative)
      root="$(git_root "$f")"
      if [[ -n "$root" && "$f" == "$root"/* ]]; then lines+=("${f#$root/}")
      elif [[ "$common" == "/" ]]; then lines+=("${f#/}")
      else lines+=("${f#$common/}"); fi ;;
    home) lines+=("${f/#$HOME/~}") ;;
    name) lines+=("${f:t}") ;;
    *) lines+=("$f") ;;
  esac
done

print -rn -- "${(pj:\n:)lines}" | /usr/bin/pbcopy

typeset -A label=(absolute "절대 경로" relative "상대 경로" home "~ 경로" name "이름")
if (( $# == 1 )); then
  echo "notify: 복사함: ${lines[1]}"
else
  echo "notify: ${label[$mode]} ${#lines}개를 복사했습니다"
fi
