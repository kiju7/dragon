<p align="center">
  <img src="assets/AppIcon.png" width="96" alt="">
</p>

<h1 align="center">DragOn</h1>

<p align="center">파일을 끌다가 Shift를 누르면 원형 메뉴가 뜨는 macOS 앱입니다.<br>칸에 놓으면 그 칸에 넣어 둔 기능이 파일에 실행됩니다.</p>

<p align="center">
  <a href="https://github.com/kiju7/dragon/releases/latest/download/DragOn.dmg"><img src="assets/download-button.png" width="280" alt="macOS용 다운로드"></a>
</p>

<p align="center">
  <img src="assets/menu.png" width="440" alt="원형 메뉴">
</p>

## 설치

macOS 15 이상에서 돌아갑니다.

1. 위의 **macOS용 다운로드** 버튼으로 DragOn.dmg 를 받습니다.
2. DMG를 열고 DragOn을 Applications 폴더로 끌어다 놓습니다.
3. 처음 열 때 막히면 시스템 설정 → 개인정보 보호 및 보안 → **그래도 열기**를 누릅니다.

새 버전은 앱이 알려 줍니다.

### 직접 빌드

Xcode와 Rust가 필요합니다.

```sh
git clone https://github.com/kiju7/dragon && cd dragon
scripts/make-app.sh
open dist/DragOn.app
```

## 사용

### 파일 끌어서 쓰기

<p align="center">
  <img src="assets/demo-copy-path.gif" width="640" alt="파일을 끌다가 Shift → 경로 복사 → Shift 한 번 더 → 상대 경로">
</p>

파일을 끌다가 ⇧ → "경로 복사"에서 ⇧ 한 번 더 → "상대 경로"에 놓으면 `docs/test.pdf` 가 복사됩니다.

- 파일을 끌면서 ⇧ 누르기 → 원하는 칸에 놓기. 칸 위에서 ⇧ 를 한 번 더 누르면 세부 동작이 펼쳐집니다
- 끌지 않고 파일을 고른 뒤 ⌥ 두 번 → 칸 클릭으로도 됩니다

### 앱 실행하기

<p align="center">
  <img src="assets/demo-launcher.gif" width="640" alt="⌥ 두 번 → 실행 메뉴 → 계산기 클릭">
</p>

파일을 고르지 않고 ⌥ 를 두 번 누르면 실행 메뉴가 뜹니다. 칸을 클릭하면 넣어 둔 앱이 열립니다.

- 칸에는 앱과 단축어(Shortcuts 앱)를 넣을 수 있습니다

### 설정

- 끌 때 누르는 키(⇧)와 펼치는 키는 설정 → 단축키에서 바꿉니다
- 칸 구성, 단축키, 투명도는 메뉴바 아이콘 → 설정에서 바꿉니다

## 확장

칸에 들어가는 기능은 모두 확장입니다. 설정의 "확장 둘러보기"에서 설치합니다.

- `copy-path` 경로 복사 (기본 포함)
- `image-to-jpg` 이미지를 JPG로
- `pdf-merge` PDF 합치기
- `zip-files` zip 압축
- `json-format` JSON 정리
- `csv-to-json` CSV를 JSON으로

직접 만들 때는 Rust(WASM)를 기본으로 쓰고, AppleScript·Python·셸 스크립트도 됩니다.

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

자세한 방법은 [확장 만들기](docs/extension-guide.md)에 있습니다. 만든 확장을 PR로 올리면 검토 후 목록에 추가합니다.

## 안전

WASM 확장은 받은 파일만 읽고 결과는 원본 옆에만 씁니다. 그 밖의 파일이나 네트워크에는 접근할 수 없습니다.
스크립트 확장은 macOS 샌드박스 안에서 돌지만 WASM만큼 막히지는 않으니, 믿을 수 있는 것만 설치하세요.
