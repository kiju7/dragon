# 앱 ↔ 확장 통신 규약 (ABI v1)

Rust SDK(`sdk/rust`)가 이 규약을 감싸고 있으므로, 확장 제작자는 몰라도 됩니다.
다른 언어용 SDK를 만들거나 앱을 고칠 때 참고합니다.

## 메시지 형식

양방향 모두 같은 형식입니다.

```
[헤더 길이: u32 little-endian][헤더: UTF-8 JSON 객체][본문: 바이트(없어도 됨)]
```

## 확장이 내보내야 하는 것 (exports)

| 이름 | 형태 | 설명 |
|---|---|---|
| `memory` | memory | 확장의 메모리 |
| `yp_alloc` | `(len: i32) -> i32` | len 바이트를 할당하고 주소를 돌려줌 |
| `yp_run` | `(ptr: i32, len: i32) -> i32` | 실행. 0 = 성공, 그 외 = 실패 |
| `yp_api_version` | `() -> i32` | (선택) ABI 버전 |

`yp_run`이 받는 메시지 헤더:

```json
{ "files": [{ "index": 0, "name": "a.json", "ext": "json", "size": 120 }],
  "options": { "indent": 2 } }
```

## 확장이 가져다 쓸 수 있는 것 (imports)

모듈 이름 `dragon`의 두 함수 **만** 허용합니다. 다른 import(WASI 등)가 있으면 설치·실행이 거부됩니다.

| 이름 | 형태 | 설명 |
|---|---|---|
| `call` | `(ptr: i32, len: i32) -> i32` | 메시지를 앱에 보냄. 응답 길이를 돌려줌 |
| `take` | `(dst: i32)` | 직전 응답을 dst에 복사 |

## call 메서드

헤더의 `method` 값으로 구분합니다. 실패하면 응답 헤더에 `"error": "..."`가 들어갑니다.

| method | 권한 | 요청 헤더 | 요청 본문 | 응답 |
|---|---|---|---|---|
| `input.read` | - | `index` | - | 본문 = 파일 내용 |
| `output.write` | - | `name` | 파일 내용 | `{"name": 실제 저장 이름}` |
| `image.convert` | image | `index`, `to`, `quality?`, `maxSize?` | - | `{"name"}` |
| `pdf.merge` | pdf | `indices`, `name` | - | `{"name"}` |
| `notify` | notify | `message` | - | `{}` |
| `log` | - | `message` | - | `{}` |
| `fail` | - | `message` | - | `{}` (실행 실패 사유를 앱에 알림) |

## 앱이 지키는 규칙

- 확장이 넘긴 주소·길이가 확장 메모리 범위를 벗어나면 즉시 중단합니다.
- 출력 이름에 `/`, `:`, 앞쪽 `.`가 있으면 거부합니다. 기존 파일은 덮어쓰지 않습니다.
- 읽기·쓰기는 한 번에 최대 512MB입니다.
