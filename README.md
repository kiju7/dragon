<p align="center">
  <img src="assets/AppIcon.png" width="96" alt="">
</p>

<h1 align="center">DragOn</h1>

<p align="center">
  파일을 끌면서 키를 누르면 원형 메뉴가 뜨는 macOS 앱.<br>
  원하는 칸에 놓으면 그 칸의 확장이 실행됩니다.
</p>

<p align="center">
  <img src="assets/ring.png" width="340" alt="원형 메뉴">
</p>

## 쓰는 법

1. Finder에서 파일을 끄는 도중 **⇧ Shift**를 누릅니다.
2. 원형 메뉴가 뜨면 원하는 칸에 놓습니다.
3. 결과 파일이 원본 옆에 생깁니다.

끌지 않고 **파일을 고른 뒤 ⌥를 두 번** 눌러도 같은 메뉴가 열립니다.
칸 구성과 단축키는 메뉴바 아이콘 → 설정에서 바꿉니다.

## 설치

macOS 15 이상, Xcode(Swift 6.0+), Rust가 필요합니다.

```sh
git clone https://github.com/kiju7/dragon && cd dragon
scripts/make-app.sh
open dist/DragOn.app
```

## 확장

칸에 넣는 기능은 모두 확장입니다. 앱의 "확장 둘러보기"나 `dg install extensions/<id>` 로 설치합니다.

| 확장 | 하는 일 |
|---|---|
| `copy-path` | 경로를 여러 형식으로 복사 (기본 포함) |
| `image-to-jpg` | 이미지를 JPG로 변환 |
| `pdf-merge` | PDF 여러 개를 하나로 |
| `json-format` | JSON 들여쓰기 정리 |
| `csv-to-json` | CSV → JSON |
| `zip-files` | zip 압축 |

### 직접 만들기

**Rust → WASM**이 기본이고, **AppleScript · Python · 셸 스크립트**도 됩니다.

```rust
use dragon_sdk::{entry, Ctx, Result};
entry!(run);

fn run(ctx: &Ctx) -> Result<()> {
    for f in ctx.files() {
        ctx.image_convert(f, "jpg", Some(0.9), None)?;
    }
    Ok(())
}
```

자세한 내용은 [확장 만들기](docs/extension-guide.md)를 보세요. 만든 확장은 이 저장소에 PR로 올리면 검사 후 모두가 받을 수 있게 됩니다.

## 안전

확장은 남이 만든 코드라서 앱이 격리해서 실행합니다.

- **WASM**: 파일시스템·네트워크 접근 없음. 받은 파일만 읽고, 결과는 원본 옆에만 씀
- **스크립트**: macOS 샌드박스 안에서 실행. 인터넷·파일 쓰기를 기본으로 막고 설치 전 동의를 받지만, 완전한 격리는 아닙니다. 믿을 수 있는 확장만 설치하세요
- **배포**: 내려받은 파일은 SHA-256으로 확인

## 구조

```
app/         macOS 앱 (Swift) + dg 명령줄 도구
sdk/rust/    확장용 Rust SDK
extensions/  확장 모음
docs/        확장 만들기 · 통신 규약
scripts/     빌드 · 패키징
```
