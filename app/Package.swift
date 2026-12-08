// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "DragOn",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "DragOn", targets: ["DragOn"]),
        .executable(name: "dg", targets: ["dg"]),
        .library(name: "DragOnCore", targets: ["DragOnCore"]),
    ],
    dependencies: [
        // 0.3+ 는 Swift 6.3 필요. 툴체인 올리면 0.5.x 로 올릴 것 (Runner.guarded 참고)
        .package(url: "https://github.com/swiftwasm/WasmKit.git", exact: "0.2.2"),
        // WasmKit 0.2.2 는 swift-system 1.6+ 의 Stat 변경과 맞지 않아 고정
        .package(url: "https://github.com/apple/swift-system", "1.5.0"..<"1.6.0"),
    ],
    targets: [
        // 확장 실행기 + 앱 기능(API) + 설정 + 스토어. UI 없음.
        .target(
            name: "DragOnCore",
            dependencies: [.product(name: "WasmKit", package: "WasmKit")]
        ),
        // 메뉴바 앱 (원형 메뉴, 설정 창)
        .executableTarget(name: "DragOn", dependencies: ["DragOnCore"]),
        // 개발자용 명령줄 도구: 확장 실행·검사·설치·목록 생성
        .executableTarget(name: "dg", dependencies: ["DragOnCore"]),
        .testTarget(
            name: "DragOnCoreTests",
            dependencies: ["DragOnCore", .product(name: "WAT", package: "WasmKit")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
