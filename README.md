<p align="center">
  <img src="assets/AppIcon.png" width="96" alt="">
</p>

<h1 align="center">DragOn</h1>

<p align="center">파일을 끌다가 Shift를 누르면 원형 메뉴가 뜨는 macOS 앱입니다.<br>칸에 놓으면 그 칸에 넣어 둔 기능이 파일에 실행됩니다.</p>

<p align="center">
  <a href="https://github.com/kiju7/dragon/releases/latest/download/DragOn.dmg"><img src="https://img.shields.io/badge/%EB%8B%A4%EC%9A%B4%EB%A1%9C%EB%93%9C-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="macOS용 다운로드"></a>
  <a href="https://github.com/kiju7/dragon/releases/latest"><img src="https://img.shields.io/github/v/release/kiju7/dragon?style=for-the-badge&label=%EC%B5%9C%EC%8B%A0&color=333" alt="최신 버전"></a>
</p>

<p align="center">
  <img src="assets/menu.png" width="440" alt="원형 메뉴">
</p>

## 설치

macOS 15 이상에서 돌아갑니다.

1. 위의 **다운로드** 버튼으로 DragOn.dmg 를 받습니다 (항상 최신 버전).
2. DMG를 열고 DragOn을 응용 프로그램 폴더로 끌어다 놓습니다.
3. 응용 프로그램 폴더에서 DragOn을 엽니다.

처음 열 때 macOS가 "확인할 수 없는 개발자" 라며 막으면, 시스템 설정 → 개인정보 보호 및 보안 맨 아래의 **그래도 열기**를 누릅니다. 아직 Apple 공증(notarization)을 받지 않은 앱이라 처음 한 번만 필요합니다.

설치한 뒤에는 앱이 새 버전을 알아서 확인합니다. 메뉴바 아이콘 → **업데이트 확인…** 으로 바로 확인할 수도 있습니다. 지난 버전은 [릴리즈](https://github.com/kiju7/dragon/releases)에 있습니다.

### 직접 빌드

Xcode와 Rust가 있어야 합니다.

```sh
git clone https://github.com/kiju7/dragon && cd dragon
scripts/make-app.sh
open dist/DragOn.app
```

앱 릴리즈는 `VERSION` 파일의 버전을 올려 커밋한 뒤 `scripts/release-app.sh "변경 내용"` 으로 합니다 (zip은 앱 안 업데이트용, DMG는 처음 설치용).

## 사용

- 파일을 끌면서 ⇧ 누르기 → 원하는 칸에 놓기
- 파일을 고르고 ⌥ 두 번 → 칸 클릭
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
