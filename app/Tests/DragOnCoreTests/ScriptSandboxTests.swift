import Foundation
import XCTest
@testable import DragOnCore

/// 스크립트 확장 격리 규칙 확인
final class ScriptSandboxTests: XCTestCase {
    var dir: URL!
    var out: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("dg-script-\(UUID().uuidString)")
        out = dir.appendingPathComponent("out")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// 스크립트 하나짜리 확장을 임시 폴더에 만든다
    func makeExt(_ runtime: Runtime, entry: String, _ code: String,
                 permissions: [String] = [], timeout: Int? = nil) throws -> InstalledExtension {
        let extDir = dir.appendingPathComponent("ext-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: extDir, withIntermediateDirectories: true)
        try Data(code.utf8).write(to: extDir.appendingPathComponent(entry))
        let m = Manifest(id: "tt", name: "t", version: "0.1.0", author: "t", description: "", icon: "star",
                         accepts: ["*"], permissions: permissions, options: nil, apiVersion: 1,
                         runtime: runtime, entry: entry, timeout: timeout)
        XCTAssertEqual(m.problems(), [])
        return InstalledExtension(manifest: m, directory: extDir)
    }

    func input() throws -> URL {
        let f = dir.appendingPathComponent("in.txt")
        try Data("hi".utf8).write(to: f)
        return f
    }

    func testShellOutputsAndNotify() throws {
        let ext = try makeExt(.shell, entry: "run.sh", """
        cp "$1" "$DRAGON_OUTPUT_DIR/copy.txt"
        echo "notify: done $#"
        """)
        let r = try ScriptRunner.run(ext, files: [try input()], options: [:], outputDirectory: out)
        XCTAssertEqual(r.outputs.map(\.lastPathComponent), ["copy.txt"])
        XCTAssertEqual(r.notifications, ["done 1"])
    }

    /// preview 권한이 있으면 "result:" 줄이 결과 항목이 되고, 나오는 즉시 전달된다
    func testResultLinesWithPreviewPermission() throws {
        let ext = try makeExt(.shell, entry: "run.sh", """
        print -r -- 'result: {"file":"'"$1"'","text":"첫 줄\\n둘째 줄","subtitle":"0.1초"}'
        echo 'result: {"file":"/x/b.png","error":"서버 오류"}'
        echo 'result: 깨진 json'
        echo "notify: 끝"
        """, permissions: ["preview"])
        var streamed: [ResultItem] = []
        let f = try input()
        let r = try ScriptRunner.run(ext, files: [f], options: [:], outputDirectory: out,
                                     onResult: { streamed.append($0) })
        XCTAssertEqual(r.results.count, 2)
        XCTAssertEqual(streamed, r.results)
        XCTAssertEqual(r.results[0].file, f.path)
        XCTAssertEqual(r.results[0].text, "첫 줄\n둘째 줄")
        XCTAssertEqual(r.results[0].displayTitle, "in.txt")
        XCTAssertEqual(r.results[1].error, "서버 오류")
        XCTAssertEqual(r.results[1].text, "")
        XCTAssertEqual(r.logs, ["result: 깨진 json"])
        XCTAssertEqual(r.notifications, ["끝"])
    }

    /// preview 권한이 없으면 "result:" 줄은 그냥 로그다
    func testResultLinesIgnoredWithoutPreviewPermission() throws {
        let ext = try makeExt(.shell, entry: "run.sh", #"echo 'result: {"text":"x"}'"#)
        let r = try ScriptRunner.run(ext, files: [try input()], options: [:], outputDirectory: out)
        XCTAssertEqual(r.results, [])
        XCTAssertEqual(r.logs, [#"result: {"text":"x"}"#])
    }

    func testWriteOutsideOutputIsBlocked() throws {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let target = caches.appendingPathComponent("dragon-sandbox-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: target) }
        let ext = try makeExt(.shell, entry: "run.sh", "echo x > '\(target.path)'")
        XCTAssertThrowsError(try ScriptRunner.run(ext, files: [try input()], options: [:], outputDirectory: out)) {
            XCTAssertTrue("\($0)".contains("not permitted"), "\($0)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testWriteOutsideAllowedWithFilesPermission() throws {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let target = caches.appendingPathComponent("dragon-sandbox-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: target) }
        let ext = try makeExt(.shell, entry: "run.sh", "echo x > '\(target.path)'", permissions: ["files"])
        _ = try ScriptRunner.run(ext, files: [try input()], options: [:], outputDirectory: out)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
    }

    func testNetworkBlockedWithoutPermission() throws {
        // DNS 없이 IP 로 직접 연결 시도 → 격리 때문에 "Operation not permitted"
        let ext = try makeExt(.shell, entry: "run.sh", "/usr/bin/nc -v -z -G 2 1.1.1.1 443")
        XCTAssertThrowsError(try ScriptRunner.run(ext, files: [try input()], options: [:], outputDirectory: out)) {
            XCTAssertTrue("\($0)".contains("not permitted"), "\($0)")
        }
    }

    func testTimeoutKillsScript() throws {
        let ext = try makeExt(.shell, entry: "run.sh", "sleep 30", timeout: 1)
        let start = Date()
        XCTAssertThrowsError(try ScriptRunner.run(ext, files: [try input()], options: [:], outputDirectory: out)) {
            XCTAssertTrue("\($0)".contains("제한 시간"), "\($0)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    /// 스크립트가 띄운 손자 프로세스(sleep)까지 남지 않아야 한다
    func testTimeoutKillsGrandchildren() throws {
        let mark = "dg-grand-\(UUID().uuidString.prefix(8))"
        let ext = try makeExt(.shell, entry: "run.sh", "(exec -a \(mark) sleep 60) & wait", timeout: 1)
        XCTAssertThrowsError(try ScriptRunner.run(ext, files: [try input()], options: [:], outputDirectory: out))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(pgrep(mark), "", "손자 프로세스가 남음")
    }

    func testCancelStopsRunAndChildren() throws {
        let mark = "dg-cancel-\(UUID().uuidString.prefix(8))"
        let ext = try makeExt(.shell, entry: "run.sh", "(exec -a \(mark) sleep 60) & wait", timeout: 60)
        let control = RunControl()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.7) { control.cancel() }
        let start = Date()
        XCTAssertThrowsError(try ScriptRunner.run(ext, files: [try input()], options: [:],
                                                  outputDirectory: out, control: control)) {
            XCTAssertEqual("\($0)", RunControl.cancelMessage)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(pgrep(mark), "", "취소 뒤 자식 프로세스가 남음")
    }

    func pgrep(_ pattern: String) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-f", pattern]
        let pipe = Pipe(); p.standardOutput = pipe
        try? p.run(); p.waitUntilExit()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testFailureMessageFromStderr() throws {
        let ext = try makeExt(.shell, entry: "run.sh", "echo '형식이 틀렸어요' >&2; exit 3")
        XCTAssertThrowsError(try ScriptRunner.run(ext, files: [try input()], options: [:], outputDirectory: out)) {
            XCTAssertEqual("\($0)", "형식이 틀렸어요")
        }
    }

    func testAppleScriptAndJXA() throws {
        let a = try makeExt(.applescript, entry: "run.applescript",
                            "on run argv\nreturn \"notify: \" & (count of argv)\nend run")
        XCTAssertEqual(try ScriptRunner.run(a, files: [try input()], options: [:], outputDirectory: out).notifications, ["1"])
        let j = try makeExt(.applescript, entry: "run.js", "function run(argv) { return 'notify: js ' + argv.length }")
        XCTAssertEqual(try ScriptRunner.run(j, files: [try input()], options: [:], outputDirectory: out).notifications, ["js 1"])
    }

    func testPythonReceivesOptionsAndStdin() throws {
        try XCTSkipIf(ScriptRunner.findPython() == nil, "Python 3 없음")
        let ext = try makeExt(.python, entry: "run.py", """
        import json, os, sys
        req = json.load(sys.stdin)
        opts = json.loads(os.environ["DRAGON_OPTIONS"])
        print(f"notify: {opts['n']} {req['files'][0]['name']}")
        """)
        let r = try ScriptRunner.run(ext, files: [try input()], options: ["n": 7], outputDirectory: out)
        XCTAssertEqual(r.notifications, ["7 in.txt"])
    }

    func testManifestRejectsBadScriptEntries() {
        func m(_ rt: Runtime, _ entry: String?, _ perms: [String] = []) -> Manifest {
            Manifest(id: "t1", name: "t", version: "0.1.0", author: "t", description: "", icon: "star",
                     accepts: ["*"], permissions: perms, options: nil, apiVersion: 1, runtime: rt, entry: entry)
        }
        XCTAssertFalse(m(.python, "run.sh").problems().isEmpty)
        XCTAssertFalse(m(.shell, "../x.sh").problems().isEmpty)
        XCTAssertFalse(m(.shell, nil).problems().isEmpty)
        XCTAssertFalse(m(.shell, "run.sh", ["image"]).problems().isEmpty)  // image 는 WASM 전용
        XCTAssertTrue(m(.applescript, "run.js", ["automation"]).problems().isEmpty)
    }
}
