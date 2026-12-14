import Foundation
import XCTest
@testable import DragOnCore

/// 앱 칸에 파일을 놓을 때 넘기는 항목
final class SlotItemTests: XCTestCase {
    func testTerminalGetsFolders() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dg-slot-\(UUID().uuidString)")
        let sub = dir.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.sh"), b = dir.appendingPathComponent("b.txt")
        for f in [a, b] { FileManager.default.createFile(atPath: f.path, contents: Data()) }

        // 터미널: 파일 → 그 폴더 (같은 폴더는 한 번만), 폴더 → 그대로
        let t = SlotItem.openTargets([a, b, sub], bundleID: "com.mitchellh.ghostty")
        XCTAssertEqual(t.map(\.standardizedFileURL.path), [dir.path, sub.path].map { URL(fileURLWithPath: $0).standardizedFileURL.path })

        // 다른 앱: 그대로
        XCTAssertEqual(SlotItem.openTargets([a, sub], bundleID: "com.microsoft.VSCode"), [a, sub])
        XCTAssertEqual(SlotItem.openTargets([a], bundleID: nil), [a])
    }
}
