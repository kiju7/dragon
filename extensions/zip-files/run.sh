#!/bin/zsh
# 압축: 끌어온 파일들을 zip 하나로 묶는다 (셸 스크립트 확장 예제)
#
# 인자 "$@"          끌어온 파일 경로들
# $DRAGON_OUTPUT_DIR  결과를 둘 폴더 (현재 폴더이기도 함)
# 표준출력 "notify: ..." 줄은 완료 알림으로 표시된다
set -euo pipefail

first="${1:t:r}"
if (( $# > 1 )); then name="$first 외 $(( $# - 1 ))개.zip"; else name="$first.zip"; fi
base="${name:r}"; n=1
while [[ -e "$DRAGON_OUTPUT_DIR/$name" ]]; do n=$((n + 1)); name="$base $n.zip"; done

for f in "$@"; do
  # 폴더 구조 없이 파일(또는 폴더) 이름 기준으로 담는다
  (cd "${f:h}" && /usr/bin/zip -qry "$DRAGON_OUTPUT_DIR/$name" "${f:t}" -x '*.DS_Store')
done
echo "notify: $name 만들었습니다"
