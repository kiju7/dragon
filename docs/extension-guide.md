# 확장 만들기

사용자가 파일을 끌면서 원형 메뉴의 칸에 놓으면, 그 칸의 확장이 실행됩니다.
확장은 네 가지 방식으로 만들 수 있습니다.

| 방식 | 언어 | 언제 쓰나 | 안전 |
|---|---|---|---|
| **WASM (기본·추천)** | Rust | 파일 변환·계산 대부분 | 앱이 완전히 격리 |
| AppleScript | AppleScript, JXA(.js) | 다른 앱 조종 (Mail, Finder, Keynote…) | 설치 시 사용자 동의 |
| Python | Python 3 | 표준 라이브러리로 빨리 만들 때 | 설치 시 사용자 동의 |
| 셸 | zsh, bash | zip·sips·curl 같은 기본 명령 조합 | 설치 시 사용자 동의 |

먼저 WASM으로 가능한지 보고, 안 되는 일만 스크립트로 만들어 주세요.
스크립트 확장은 [아래 5장](#5-스크립트-확장-applescript--python--셸)을 보세요.

---

## WASM 확장 (Rust)

## 1. 폴더 만들기

`extensions/` 아래에 폴더를 하나 만듭니다. 폴더 이름은 확장 id와 같게 합니다.

```
extensions/my-tool/
  Cargo.toml
  manifest.json
  src/lib.rs
```

**Cargo.toml**

```toml
[package]
name = "my-tool"
version = "0.1.0"
edition = "2021"
publish = false

[lib]
crate-type = ["cdylib"]

[dependencies]
dragon-sdk = { path = "../../sdk/rust" }

[profile.release]
opt-level = "z"
lto = true
codegen-units = 1
panic = "abort"
strip = true
```

**manifest.json**

```json
{
  "id": "my-tool",
  "name": "내 도구",
  "version": "0.1.0",
  "author": "github-아이디",
  "description": "한 줄 설명",
  "icon": "wand.and.stars",
  "accepts": ["txt", "md"],
  "permissions": ["notify"],
  "options": {},
  "apiVersion": 1
}
```

| 항목 | 뜻 |
|---|---|
| `id` | 소문자·숫자·하이픈. 저장소 안에서 겹치면 안 됨 |
| `icon` | 원형 메뉴에 보일 [SF Symbol](https://developer.apple.com/sf-symbols/) 이름 |
| `accepts` | 받을 파일 확장자(점 없이). 모든 파일은 `["*"]` |
| `permissions` | 쓸 앱 기능. 아래 표 참고. 필요한 것만 적기 |
| `options` | 옵션 기본값. 코드에서 `ctx.options()`로 읽음 |

## 2. 코드 쓰기

`run` 함수 하나만 만들면 됩니다.

```rust
use dragon_sdk::{bail, entry, Ctx, Result};

entry!(run);

fn run(ctx: &Ctx) -> Result<()> {
    for f in ctx.files() {
        let text = String::from_utf8(ctx.read(f)?)?;
        if text.is_empty() {
            bail!("{} 파일이 비어 있습니다", f.name);
        }
        ctx.write(&format!("{}.upper.{}", f.stem(), f.ext), text.to_uppercase().as_bytes())?;
    }
    ctx.notify("완료")?;
    Ok(())
}
```

### 쓸 수 있는 기능

| 함수 | 권한 | 하는 일 |
|---|---|---|
| `ctx.files()` | - | 들어온 파일 목록 (이름·확장자·크기) |
| `ctx.read(f)` | - | 파일 내용 읽기 |
| `ctx.write(name, bytes)` | - | 입력 파일 옆에 결과 파일 쓰기. 이름이 겹치면 " 2"가 붙음 |
| `ctx.options()` | - | 옵션 값 |
| `ctx.log(msg)` | - | 디버그 로그 (`dg run`에서 보임) |
| `ctx.image_convert(f, "jpg", quality, max_size)` | `image` | macOS 내장 이미지 변환 (jpg/png/heic/tiff) |
| `ctx.pdf_merge(files, name)` | `pdf` | PDF 합치기 |
| `ctx.notify(msg)` | `notify` | 완료 알림 |

**확장이 할 수 없는 것:** 파일 경로 알기, 들어온 파일 말고 다른 파일 읽기, 출력 폴더 밖에 쓰기,
네트워크, 다른 프로그램 실행. 앱이 이런 기능 자체를 주지 않습니다.

계산(파싱, 변환, 압축 등)은 Rust 코드로 직접 하면 됩니다. WASM 안에서 거의 네이티브 속도로 돌아갑니다.
OS가 더 잘하는 일(이미지 디코딩, PDF)은 앱 기능을 씁니다.
새 앱 기능이 필요하면 이슈로 제안해 주세요.

## 3. 시험하기

```sh
scripts/build-extensions.sh                       # 모든 확장 빌드 → dist/extensions/
app/.build/release/dg check dist/extensions/my-tool
app/.build/release/dg run dist/extensions/my-tool ~/Desktop/test.txt
app/.build/release/dg install dist/extensions/my-tool   # 내 원형 메뉴에서 쓰기
```

`dg`가 없으면 `cd app && swift build -c release --product dg`로 먼저 빌드합니다.

## 4. 공유하기

1. 이 저장소를 fork합니다.
2. `extensions/my-tool/` 폴더를 추가하고 PR(코드 변경 요청)을 보냅니다.
3. 자동 검사(GitHub Actions)가 빌드와 형식 검사를 합니다.
4. 관리자가 코드를 보고 합치면, 자동으로 빌드돼 모든 사용자의 "확장 둘러보기"에 나타납니다.

사용자는 **소스에서 직접 빌드된 파일**만 받습니다. 그래서 공개된 코드와 실제로 실행되는 코드가 같습니다.

버전을 올릴 때는 `manifest.json`의 `version`을 올리면 사용자 화면에 "업데이트" 버튼이 생깁니다.

## 5. 스크립트 확장 (AppleScript · Python · 셸)

폴더에 `manifest.json`과 스크립트 파일 하나만 두면 됩니다. 빌드는 필요 없습니다.

```
extensions/mail-attach/
  manifest.json
  run.applescript
```

```json
{
  "id": "mail-attach",
  "name": "메일로 보내기",
  "version": "0.1.0",
  "author": "github-아이디",
  "description": "끌어온 파일을 첨부한 새 메일을 엽니다.",
  "icon": "envelope",
  "accepts": ["*"],
  "runtime": "applescript",
  "entry": "run.applescript",
  "permissions": ["automation"],
  "timeout": 30,
  "apiVersion": 1
}
```

| runtime | entry 확장자 | 실행 방법 |
|---|---|---|
| `applescript` | `.applescript` `.scpt` `.js`(JXA) | `osascript` (모든 맥에 있음) |
| `python` | `.py` | `python3` (사용자가 설치해야 함) |
| `shell` | `.sh` `.zsh` `.bash` | `/bin/zsh` (`.bash`는 `/bin/bash`) |

### 스크립트가 받는 것

| 무엇 | AppleScript | Python | 셸 |
|---|---|---|---|
| 끌어온 파일 경로 | `on run argv` | `sys.argv[1:]` | `"$@"` |
| 결과를 둘 폴더 | `system attribute "DRAGON_OUTPUT_DIR"` | `os.environ["DRAGON_OUTPUT_DIR"]` | `$DRAGON_OUTPUT_DIR` |
| 옵션(JSON) | `system attribute "DRAGON_OPTIONS"` | `os.environ["DRAGON_OPTIONS"]` | `$DRAGON_OPTIONS` |

전체 정보는 표준입력으로도 JSON이 들어옵니다:
`{"files":[{"path","name","ext","size"}], "options":{}, "outputDir":"…"}`

현재 폴더도 결과 폴더입니다.

### 설정 화면 (settings)

옵션 중 사용자가 설정 창에서 바꿀 만한 것을 `settings` 에 적으면, 설정 → 원형 메뉴 → 설치된 확장을 눌렀을 때
그 항목이 보입니다. `choices` 가 있으면 고르기, 기본값이 true/false 면 켜기·끄기, 그 밖에는 입력칸으로 나옵니다.

```json
"options": { "mode": "absolute" },
"settings": [
  { "key": "mode", "label": "기본 형식",
    "choices": [ { "value": "absolute", "label": "절대 경로" }, { "value": "name", "label": "이름만" } ] }
]
```

### 세부 동작 (actions)

한 확장에 여러 동작을 두려면 manifest 에 `actions` 를 적습니다 (최대 7개).
원형 메뉴에서 그 칸 위에 올린 채 메뉴를 연 수정키(예: ⇧)를 한 번 더 누르면 세부 동작 칸이 펼쳐지고,
한 번 더 누르면 돌아갑니다. 첫 칸은 기본 동작입니다.

```json
"actions": [
  { "id": "structure", "name": "구조 분석", "icon": "rectangle.3.group" },
  { "id": "kie", "name": "항목 추출" }
]
```

고른 동작의 id 는 옵션 `"action"` 으로 전달됩니다 (`DRAGON_OPTIONS`, 표준입력의 `options`, WASM 옵션 모두).
기본 동작이면 `action` 이 없습니다.

### 스크립트가 돌려주는 것

- **결과 파일:** 결과 폴더에 새로 생긴 파일을 앱이 알아서 찾습니다.
- **완료 알림:** 표준출력에 `notify: 메시지`라고 한 줄 쓰면 됩니다. AppleScript는 `return "notify: …"`를 씁니다.
- **실패:** 0이 아닌 종료 코드로 끝내면 실패입니다. 표준오류의 마지막 줄들이 에러 메시지로 사용자에게 보입니다.
- **결과 창:** `preview` 권한이 있으면 표준출력에 `result: {JSON}` 한 줄을 쓸 때마다 결과 창에 항목이 하나 생깁니다.
  실행이 시작될 때 입력 파일마다 "처리 중" 항목이 먼저 보이고, 줄이 나오는 즉시 채워집니다 (출력 버퍼를 비우세요: Python은 `print(..., flush=True)`).

  ```
  result: {"file": "/경로/a.png", "text": "읽은 글자", "format": "text", "subtitle": "0.3초"}
  result: {"file": "/경로/b.png", "error": "서버 오류 400"}
  ```

  | 키 | 뜻 |
  |---|---|
  | `file` | 왼쪽에 미리보기로 보일 파일 (보통 입력 파일 경로) |
  | `text` | 오른쪽에 보일 결과 |
  | `format` | `text`(기본) 또는 `markdown`(표·제목을 그려서 보여줌, "원문" 전환 가능) |
  | `title` `subtitle` | 제목(기본은 파일 이름), 제목 아래 한 줄 |
  | `error` | 이 파일만 실패했을 때 이유 |

### 함께 설치할 파일 (files)

스크립트가 실행할 프로그램이나 데이터 파일을 확장에 넣으려면 `files`에 확장 폴더 기준 경로로 적습니다.
여기 적은 파일만 설치되고, 실행 권한은 원본 그대로 옮겨집니다.

```json
"entry": "run.py",
"files": ["bin/jdoc"]
```

- 확장 폴더 안쪽 상대 경로만 쓸 수 있습니다 (`..`, `/`로 시작, 숨김 파일 금지). 최대 32개, 합쳐서 64MB.
- 공유 목록(index.json)에는 파일마다 SHA-256이 들어가고, 앱이 내려받을 때 하나하나 확인합니다.
- 스크립트에서는 자기 위치 기준으로 찾습니다. 예: `os.path.join(os.path.dirname(os.path.abspath(__file__)), "bin", "jdoc")`
- 저장소에 실행 파일을 올리지 않으려면 확장 폴더에 `prepare.sh`를 두세요. `scripts/build-extensions.sh`가 파일이 없을 때 실행해 만듭니다.
- 실행 파일은 다른 맥에서도 돌아가도록 시스템 라이브러리만 쓰게 빌드하세요 (`otool -L`로 확인).
- WASM 확장은 쓸 수 없습니다.

### 권한과 격리

스크립트는 macOS 격리(sandbox-exec) 안에서 실행됩니다. 필요한 일은 `permissions`에 미리 적어야 합니다.

| 권한 | 없을 때 | 있을 때 |
|---|---|---|
| (기본) | 결과 폴더·임시 폴더에만 쓰기, 인터넷 차단 | |
| `network` | 인터넷 차단 | curl, urllib 등 사용 가능 |
| `files` | 결과 폴더 밖 쓰기 차단 | 어디든 쓰기 가능 |
| `automation` | (표시용) | 다른 앱 조종. macOS가 앱별로 사용자에게 한 번 더 묻습니다 |
| `preview` | `result:` 줄은 로그로만 남음 | 결과 창에 파일 미리보기 + 결과 텍스트 표시 |

- 실행 시간은 기본 60초이고, `timeout`으로 바꿀 수 있습니다(최대 3600초). 넘기면 강제로 종료됩니다.
- 스크립트 확장은 설치할 때 사용자에게 위 내용을 보여주고 동의를 받습니다.
- 스토어 검토에서는 WASM 확장보다 꼼꼼히 봅니다.

예제: `extensions/copy-path`(셸 · 설정 화면 · 세부 동작), `extensions/csv-to-json`(Python), `extensions/zip-files`(셸)
