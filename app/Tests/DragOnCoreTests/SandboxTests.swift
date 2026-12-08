import Foundation
import WAT
import XCTest
@testable import DragOnCore

/// 나쁜 확장이 막히는지 확인한다.
final class SandboxTests: XCTestCase {
    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("dg-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func manifest(_ perms: [String] = []) -> Manifest {
        Manifest(id: "test", name: "테스트", version: "0.1.0", author: "t", description: "",
                 icon: "star", accepts: ["*"], permissions: perms, options: nil, apiVersion: 1)
    }

    func testRejectsForeignImports() throws {
        let wasm = try wat2wasm("""
        (module
          (import "wasi_snapshot_preview1" "fd_write" (func (param i32 i32 i32 i32) (result i32)))
          (memory (export "memory") 1)
          (func (export "yp_alloc") (param i32) (result i32) i32.const 0)
          (func (export "yp_run") (param i32 i32) (result i32) i32.const 0))
        """)
        let problems = Runner.check(wasm: wasm)
        XCTAssertTrue(problems.contains { $0.contains("wasi_snapshot_preview1.fd_write") })
    }

    func testRejectsMissingExports() throws {
        let wasm = try wat2wasm("(module (memory (export \"memory\") 1))")
        XCTAssertEqual(Set(Runner.check(wasm: wasm)), ["필수 export 없음: yp_alloc", "필수 export 없음: yp_run"])
    }

    /// 확장이 자기 메모리 밖 주소를 넘기면 앱 메모리를 읽지 못하고 실패해야 한다
    func testOutOfBoundsCallIsTrapped() throws {
        let wasm = try wat2wasm("""
        (module
          (import "dragon" "call" (func $call (param i32 i32) (result i32)))
          (memory (export "memory") 1)
          (func (export "yp_alloc") (param i32) (result i32) i32.const 1024)
          (func (export "yp_run") (param i32 i32) (result i32)
            (drop (call $call (i32.const 65000) (i32.const 100000)))
            i32.const 0))
        """)
        let s = HostSession(manifest: manifest(), inputs: [], outputDirectory: dir)
        XCTAssertThrowsError(try Runner.run(wasm: wasm, session: s, options: [:])) { e in
            XCTAssertTrue("\(e)".contains("메모리 범위"), "\(e)")
        }
    }

    func testOutputNameCannotEscapeFolder() {
        let s = HostSession(manifest: manifest(), inputs: [], outputDirectory: dir)
        for bad in ["../evil.txt", "a/b.txt", "/etc/passwd", ".hidden", "", "x:y"] {
            XCTAssertThrowsError(try s.reserveOutput(bad), bad)
        }
        XCTAssertEqual(try s.reserveOutput("ok.txt").deletingLastPathComponent().standardizedFileURL,
                       dir.standardizedFileURL)
    }

    func testOutputNameDoesNotOverwrite() throws {
        try Data("x".utf8).write(to: dir.appendingPathComponent("r.txt"))
        let s = HostSession(manifest: manifest(), inputs: [], outputDirectory: dir)
        XCTAssertEqual(try s.reserveOutput("r.txt").lastPathComponent, "r 2.txt")
    }

    func testPermissionRequired() throws {
        let s = HostSession(manifest: manifest([]), inputs: [], outputDirectory: dir)
        let resp = s.handle(Wire.encode(["method": "notify", "message": "hi"]))
        let (h, _) = try Wire.decode(resp)
        XCTAssertTrue((h["error"] as? String ?? "").contains("notify"))
    }

    func testInputReadOnlyByIndex() throws {
        let f = dir.appendingPathComponent("in.txt")
        try Data("hello".utf8).write(to: f)
        let s = HostSession(manifest: manifest(), inputs: [f], outputDirectory: dir)
        let (_, body) = try Wire.decode(s.handle(Wire.encode(["method": "input.read", "index": 0])))
        XCTAssertEqual(String(decoding: body, as: UTF8.self), "hello")
        let (h, _) = try Wire.decode(s.handle(Wire.encode(["method": "input.read", "index": 5])))
        XCTAssertNotNil(h["error"])
    }

    func testManifestValidation() {
        var m = manifest(["camera"])
        m.id = "Bad ID"
        m.version = "1"
        XCTAssertEqual(m.problems().count, 3)
        XCTAssertTrue(manifest(["image", "pdf", "notify"]).problems().isEmpty)
    }
}
