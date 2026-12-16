# DragOn

파일 드래그 + 수정키 → 원형 메뉴 → 칸에 꽂힌 확장 실행. 확장은 Rust→WASM(기본) 또는 AppleScript·Python·셸 스크립트(`runtime` 필드). GitHub로 공유.

## 명령

- 확장 빌드: `scripts/build-extensions.sh [--install] [--index]`
- 앱 패키징: `scripts/make-app.sh [--install]` → `dist/DragOn.app` (`--install` 이면 `/Applications/DragOn.app` 으로 옮김: dist 에 사본이 남으면 Spotlight 에 앱이 두 개 보임. 평소 쓰는 앱은 그쪽)
- 테스트: `cd app && swift test`
- CLI: `app/.build/release/dg {list|check|install|run|index|fetch|get}` (이름이 `dragon` 이 아닌 이유: macOS 파일 시스템이 대소문자를 구분하지 않아 `DragOn` 앱 폴더·실행 파일과 겹침)
- 실험 시 실제 사용자 데이터를 건드리지 않으려면 `DRAGON_HOME=<임시폴더>` 지정
- 화면 확인: `DRAGON_DEMO=ring|settings|ring-png:<경로> dist/DragOn.app/Contents/MacOS/DragOn` (`--install` 로 만들었으면 `/Applications/DragOn.app/...`. ring-png 는 원형 메뉴를 PNG로 그리고 종료, `DRAGON_DEMO_RING=launcher` 면 실행 메뉴). 알림 모양: `DRAGON_DEMO=toast-png:<경로>`

## 고정 사항

- WasmKit 0.2.2 고정 (0.3+ 는 Swift 6.3 필요, 로컬은 6.2). 0.2.2 는 메모리 범위 검사가 없어 `Runner.guarded` 로 직접 검사함 — 지우지 말 것
- swift-system 1.5.x 고정 (1.6+ 와 WasmKit 0.2.2 가 컴파일 충돌)
- ABI 변경 시 `docs/abi.md`, `sdk/rust/src/lib.rs`, `HostSession.dispatch` 를 함께 고치고 `apiVersion` 올림
- 새 앱 기능은 반드시 권한 이름을 붙이고 `Manifest.knownPermissions` 에 추가
- Rust 확장은 각자 독립 패키지 (루트 Cargo workspace 없음). `extensions/*` 에 스크립트 폴더가 섞여 있어 workspace glob 을 쓸 수 없음
- 스크립트 격리 규칙은 `ScriptRunner.sandboxProfile`, 테스트는 `ScriptSandboxTests`
- 앱 패키지에 넣는 기본 확장은 `scripts/make-app.sh` 의 `BUNDLED` 목록(copy-path)만. 나머지는 모두 따로 설치하는 확장
- Keka 는 자체 앱 격리라 sandbox-exec 안에서 `Keka --cli` 를 못 씀(종료 133, open 경유 시 인자 버려짐) → `open -a Keka 파일` 로 넘김
- 스크립트와 함께 설치할 파일은 manifest `files` 에 적은 것만 설치됨. 실행 파일은 저장소에 안 올리고(`extensions/*/bin/` 무시) 확장 폴더의 `prepare.sh` 로 빌드 (jdoc-parse: jdoc 정적·universal 빌드)
- `make-app.sh` 는 키체인의 Apple Development/Developer ID 인증서로 서명 (임시 서명이면 빌드마다 macOS가 폴더 접근·자동화 허용을 잊음). `SIGN_ID` 로 바꿀 수 있음
- 원형 메뉴 칸 값은 `SlotItem` 문자열: 확장 id / `app:<경로>` / `shortcut:<이름>` / `share:airdrop|picker`(파일 메뉴 전용). 실행 메뉴는 `RingKey.launcher`
