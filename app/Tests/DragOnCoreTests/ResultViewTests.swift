import Foundation
import XCTest
@testable import DragOnCore

/// 결과 창용 마크다운 변환과 단축키 설정
final class ResultViewTests: XCTestCase {
    func testMarkdownBlocks() {
        let html = MarkdownHTML.render("""
        # 제목
        첫 문단 **굵게** `코드`

        | 이름 | 값 |
        | --- | --- |
        | a<br>b | 1 |

        - 하나
        - 둘
        1. 첫째
        ---
        ```
        <x>
        ```
        """)
        XCTAssertTrue(html.contains("<h1>제목</h1>"))
        XCTAssertTrue(html.contains("<b>굵게</b>"))
        XCTAssertTrue(html.contains("<code>코드</code>"))
        XCTAssertTrue(html.contains("<thead><tr><th>이름</th><th>값</th></tr></thead>"))
        XCTAssertTrue(html.contains("<td>a<br>b</td>"))
        XCTAssertTrue(html.contains("<ul><li>하나</li><li>둘</li></ul>"))
        XCTAssertTrue(html.contains("<ol><li>첫째</li></ol>"))
        XCTAssertTrue(html.contains("<hr>"))
        XCTAssertTrue(html.contains("<pre><code>&lt;x&gt;</code></pre>"))
    }

    /// 여러 쪽은 한 문서로 이어지고, 쪽마다 구역과 구분선이 생긴다
    func testPagesAreContinuous() {
        let html = MarkdownHTML.pages(["# 첫 쪽", "둘째 쪽", "셋째 쪽"])
        XCTAssertTrue(html.contains(#"<section class="pg" id="p1">"#))
        XCTAssertTrue(html.contains(#"<section class="pg" id="p3">"#))
        XCTAssertTrue(html.contains("<span>2쪽</span>"))
        XCTAssertFalse(html.contains("<span>1쪽</span>"))
        XCTAssertEqual(html.components(separatedBy: "</body>").count, 2)
        let item = ResultItem(text: "", pages: ["a", "b"])
        XCTAssertEqual(item.pageCount, 2)
        XCTAssertEqual(item.page(5), "b")
    }

    /// 문서 안의 HTML 은 실행되지 않고 글자로 보여야 한다
    func testMarkdownEscapesHTML() {
        let html = MarkdownHTML.render(#"<script>alert(1)</script> [x](javascript:alert(1)) <img src=x onerror=y>"#)
        XCTAssertFalse(html.contains("<script"))
        XCTAssertFalse(html.contains("<img"))
        XCTAssertFalse(html.contains("href=\"javascript"))
    }

    /// 단축키 항목이 없던 예전 설정 파일은 기본 단축키로 읽힌다
    func testOldConfigGetsDefaultHotkeys() throws {
        let old = #"{"rings":{"shift":["json-format"]},"options":{},"registryURL":"file:///x"}"#
        let c = try JSONDecoder().decode(Config.self, from: Data(old.utf8))
        XCTAssertEqual(c.hotkeys, Config.defaultHotkeys)
        XCTAssertEqual(HotkeyAction(c.hotkeys.keys.sorted().last!), .ring(.shift))
        // 원형 메뉴 기본값은 ⌥ 빠르게 두 번
        let ring = try XCTUnwrap(c.hotkeys["ring:shift"])
        XCTAssertTrue(ring.isDoubleTap)
        XCTAssertTrue(ring.isModifierOnly)
        XCTAssertEqual(ring.modifiers, 0x800)
    }

    func testHotkeyRoundTripAndOwner() throws {
        var c = Config()
        c.hotkeys = ["jdoc-parse": Hotkey(keyCode: 2, modifiers: 0x1800, label: "⌃⌥D")]
        let back = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.hotkeys, c.hotkeys)
        let same = Hotkey(keyCode: 2, modifiers: 0x1800, label: "⌃⌥D")
        XCTAssertEqual(c.hotkeyOwner(of: same, except: "image-ocr"), "jdoc-parse")
        XCTAssertNil(c.hotkeyOwner(of: same, except: "jdoc-parse"))
        XCTAssertEqual(HotkeyAction("ring:option"), .ring(.option))
        XCTAssertEqual(HotkeyAction("image-ocr"), .run("image-ocr"))
    }

    /// 저장소의 모든 확장 manifest 가 검사를 통과한다
    func testRepoManifestsPass() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../extensions").standardizedFileURL
        let dirs = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        var count = 0
        for d in dirs where FileManager.default.fileExists(atPath: d.appendingPathComponent("manifest.json").path) {
            let m = try InstalledExtension.load(from: d).manifest
            XCTAssertEqual(m.problems(), [], m.id)
            count += 1
        }
        XCTAssertGreaterThanOrEqual(count, 6)
    }

    func testManifestActions() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../extensions/image-to-jpg").standardized
        var good = try InstalledExtension.load(from: dir).manifest
        good.actions = [.init(id: "structure", name: "구조 분석"), .init(id: "kie", name: "항목 추출")]
        XCTAssertEqual(good.problems(), [])
        var bad = good
        bad.actions = [.init(id: "A B", name: "x"), .init(id: "kie", name: "y"), .init(id: "kie", name: "z")]
        XCTAssertEqual(bad.problems().count, 2)
    }

    func testSwapSlots() {
        var c = Config.makeDefault(installed: [])
        c.set(.shift, slot: 0, to: "a")
        c.set(.shift, slot: 3, to: "b")
        c.swap(.shift, 0, 3)
        XCTAssertEqual(c.slots(for: .shift)[0], "b")
        XCTAssertEqual(c.slots(for: .shift)[3], "a")
        c.swap(.shift, 0, 99)  // 범위 밖은 무시
        XCTAssertEqual(c.slots(for: .shift)[0], "b")
    }

    func testAcceptsOverride() throws {
        XCTAssertEqual(Config.normalizeAccepts([" .PDF", "png", "pdf", "", ".."]), ["pdf", "png"])
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../extensions/image-to-jpg").standardized
        let ext = try InstalledExtension.load(from: dir)
        var c = Config()
        XCTAssertTrue(c.effective(ext).manifest.accepts(ext: "png"))
        c.accepts[ext.id] = ["pdf"]
        XCTAssertFalse(c.effective(ext).manifest.accepts(ext: "png"))
        XCTAssertTrue(c.effective(ext).manifest.accepts(ext: "PDF"))
        // 저장했다 읽어도 남는다
        let back = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.accepts[ext.id], ["pdf"])
    }

    func testSlotCount() {
        var c = Config()
        XCTAssertEqual(c.slots(for: .shift).count, Config.minSlots)
        XCTAssertFalse(c.removeSlot(.shift, at: 0))
        for _ in 0..<10 { c.addSlot(.shift) }
        XCTAssertEqual(c.slots(for: .shift).count, Config.maxSlots)
        c.set(.shift, slot: 5, to: "x")
        XCTAssertTrue(c.removeSlot(.shift, at: 2))
        XCTAssertEqual(c.slots(for: .shift).count, 7)
        XCTAssertEqual(c.slots(for: .shift)[4], "x")
    }

    func testSlotItemsAndLauncher() throws {
        for raw in ["", "copy-path", "app:/Applications/Safari.app", "shortcut:회의록: 정리"] {
            XCTAssertEqual(SlotItem(raw).raw, raw)
        }
        XCTAssertEqual(SlotItem("shortcut:회의록: 정리"), .shortcut("회의록: 정리"))
        XCTAssertEqual(SlotItem("share:airdrop"), .share("airdrop"))
        XCTAssertEqual(SlotItem.share("picker").raw, "share:picker")
        XCTAssertFalse(SlotItem.share("airdrop").runsWithoutFiles)
        XCTAssertEqual(SlotItem.shareName("airdrop"), "AirDrop")
        XCTAssertNil(SlotItem.shareName("nope"))
        XCTAssertEqual(SlotItem.appName("/Applications/Safari.app"), "Safari")
        var c = Config()
        XCTAssertFalse(c.hasLauncher)
        c.set(.launcher, slot: 1, to: "copy-path")  // 확장만 있으면 실행할 것이 없음
        XCTAssertFalse(c.hasLauncher)
        c.set(.launcher, slot: 0, to: SlotItem.app("/Applications/Safari.app").raw)
        XCTAssertTrue(c.hasLauncher)
        let back = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.items(for: .launcher)[0], .app("/Applications/Safari.app"))
        XCTAssertEqual(HotkeyAction("ring:launcher"), .ring(.launcher))
    }
}

/// 아주 긴 문단은 잘게 나뉘고, 화면 밖은 그리기를 미루는 묶음으로 감싸진다
final class MarkdownLargeTests: XCTestCase {
    func testLongParagraphIsSplitIntoChunks() {
        let line = String(repeating: "가나다,\"x\":1 ", count: 60000)  // 줄바꿈 없는 긴 한 줄
        let html = MarkdownHTML.page(line)
        XCTAssertTrue(html.contains(#"<p class="pa">"#))
        XCTAssertTrue(html.contains(#"<p class="pz">"#))
        XCTAssertGreaterThan(html.components(separatedBy: #"<div class="ck""#).count, 3)
        // 글자는 하나도 빠지거나 깨지지 않는다
        let parts = MarkdownHTML.cut(line, max: 4000)
        XCTAssertEqual(parts.joined(), line)
        XCTAssertTrue(parts.allSatisfy { $0.utf8.count <= 4000 })
        // 짧은 문단은 그대로
        XCTAssertEqual(MarkdownHTML.render("짧은 글"), "<p>짧은 글</p>")
    }
}
