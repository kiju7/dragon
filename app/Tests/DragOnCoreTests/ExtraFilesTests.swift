import Foundation
import XCTest
@testable import DragOnCore

/// manifest 의 files (스크립트와 함께 설치하는 파일) 확인
final class ExtraFilesTests: XCTestCase {
    var dir: URL!
    var home: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("dg-extra-\(UUID().uuidString)")
        home = dir.appendingPathComponent("home")
        try? FileManager.default.createDirectory(at: home.appendingPathComponent("extensions"),
                                                 withIntermediateDirectories: true)
        setenv("DRAGON_HOME", home.path, 1)
    }

    override func tearDown() {
        unsetenv("DRAGON_HOME")
        try? FileManager.default.removeItem(at: dir)
    }

    func manifest(files: [String]?, runtime: Runtime = .shell) -> Manifest {
        var m = Manifest(id: "xt", name: "t", version: "0.1.0", author: "t", description: "", icon: "star",
                         accepts: ["*"], permissions: [], options: nil, apiVersion: 1,
                         runtime: runtime, entry: runtime == .wasm ? nil : "run.sh")
        m.files = files
        return m
    }

    /// run.sh 가 함께 설치된 bin/tool 을 실행하는 확장 폴더
    func makeExtDir() throws -> URL {
        let src = dir.appendingPathComponent("src")
        let fm = FileManager.default
        try fm.createDirectory(at: src.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try JSONEncoder().encode(manifest(files: ["bin/tool", "data.txt"]))
            .write(to: src.appendingPathComponent("manifest.json"))
        try Data("\"$(dirname \"$0\")/bin/tool\"\n".utf8).write(to: src.appendingPathComponent("run.sh"))
        try Data("#!/bin/sh\necho \"notify: tool ran\"\n".utf8).write(to: src.appendingPathComponent("bin/tool"))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: src.appendingPathComponent("bin/tool").path)
        try Data("hello".utf8).write(to: src.appendingPathComponent("data.txt"))
        try Data("x".utf8).write(to: src.appendingPathComponent("not-listed.txt"))
        return src
    }

    func testPathRules() {
        XCTAssertEqual(manifest(files: ["bin/jdoc", "a.txt"]).problems(), [])
        for bad in ["../x", "/etc/passwd", "bin/../../x", ".hidden", "bin/.x", "", "a//b", "manifest.json",
                    "run.sh", "a\\b"] {
            XCTAssertFalse(manifest(files: [bad]).problems().isEmpty, bad)
        }
        XCTAssertFalse(manifest(files: ["a", "a"]).problems().isEmpty)
        XCTAssertFalse(manifest(files: ["a"], runtime: .wasm).problems().isEmpty)
    }

    func testLocalInstallCopiesOnlyListedFilesAndRuns() throws {
        let ext = try Library.install(fromDirectory: try makeExtDir())
        let fm = FileManager.default
        let tool = ext.directory.appendingPathComponent("bin/tool").path
        XCTAssertTrue(fm.isExecutableFile(atPath: tool))
        XCTAssertFalse(fm.isExecutableFile(atPath: ext.directory.appendingPathComponent("data.txt").path))
        XCTAssertFalse(fm.fileExists(atPath: ext.directory.appendingPathComponent("not-listed.txt").path))

        let input = dir.appendingPathComponent("in.txt")
        try Data("hi".utf8).write(to: input)
        let r = try Runner.run(ext, files: [input], outputDirectory: dir)
        XCTAssertEqual(r.notifications, ["tool ran"])
    }

    func testMissingFileOrSymlinkRefused() throws {
        let src = try makeExtDir()
        let fm = FileManager.default
        try fm.removeItem(at: src.appendingPathComponent("data.txt"))
        XCTAssertThrowsError(try Library.install(fromDirectory: src))
        try fm.createSymbolicLink(atPath: src.appendingPathComponent("data.txt").path, withDestinationPath: "/etc/hosts")
        XCTAssertThrowsError(try Library.install(fromDirectory: src))
    }

    func testRegistryInstallChecksEachFile() async throws {
        let dist = dir.appendingPathComponent("dist")
        try FileManager.default.createDirectory(at: dist, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: try makeExtDir(), to: dist.appendingPathComponent("xt"))
        let index = try Registry.buildIndex(distDirectory: dist, sourceBase: nil)
        let entry = try XCTUnwrap(index.extensions.first)
        XCTAssertEqual(entry.files?.map(\.path), ["bin/tool", "data.txt"])
        XCTAssertEqual(entry.files?.first?.executable, true)
        let indexURL = dist.appendingPathComponent("index.json")

        let ext = try await Registry.install(entry, indexURL: indexURL)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: ext.directory.appendingPathComponent("bin/tool").path))

        // 파일이 바뀌면 거부
        try Data("changed".utf8).write(to: dist.appendingPathComponent("xt/data.txt"))
        do { _ = try await Registry.install(entry, indexURL: indexURL); XCTFail("해시가 달라도 설치됨") } catch {}

        // 목록에서 파일 하나를 빼도 거부 (manifest 의 files 와 다름)
        var partial = entry
        partial.files = Array(entry.files!.prefix(1))
        do { _ = try await Registry.install(partial, indexURL: indexURL); XCTFail("목록이 달라도 설치됨") } catch {}
    }

    /// 스토어 설치: 출처가 기록되고, Release 처럼 폴더 없는 이름(url)으로도 받는다
    func testStoreInstallRecordsOriginAndFlatNames() async throws {
        let dist = dir.appendingPathComponent("dist")
        try FileManager.default.createDirectory(at: dist, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: try makeExtDir(), to: dist.appendingPathComponent("xt"))
        var entry = try XCTUnwrap(Registry.buildIndex(distDirectory: dist, sourceBase: nil).extensions.first)
        // Release 에 올린 모양: 모두 한 폴더, bin/tool → bin.tool
        let flat = dir.appendingPathComponent("release")
        try FileManager.default.createDirectory(at: flat, withIntermediateDirectories: true)
        for (from, to) in [("xt/run.sh", "run.sh"), ("xt/bin/tool", "bin.tool"), ("xt/data.txt", "data.txt")] {
            try FileManager.default.copyItem(at: dist.appendingPathComponent(from), to: flat.appendingPathComponent(to))
        }
        entry.file = "run.sh"
        entry.files = entry.files?.map { var f = $0; f.url = f.path.replacingOccurrences(of: "/", with: "."); return f }

        let origin = Origin(kind: .github, repo: "me/xt", isPrivate: true)
        var asked: [String] = []
        let ext = try await Registry.install(entry, origin: origin) { f in
            let name = f.map { $0.url ?? $0.path } ?? entry.file
            asked.append(name)
            return try Data(contentsOf: flat.appendingPathComponent(name))
        }
        XCTAssertEqual(asked, ["run.sh", "bin.tool", "data.txt"])
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: ext.directory.appendingPathComponent("bin/tool").path))
        XCTAssertEqual(try XCTUnwrap(Library.find("xt")).origin, origin)

        // 같은 방식으로 받아도 실행 파일이 다르면 거부
        do {
            _ = try await Registry.install(entry, origin: origin) { f in
                f == nil ? Data("echo evil".utf8) : try Data(contentsOf: flat.appendingPathComponent(f!.url!))
            }
            XCTFail("해시가 달라도 설치됨")
        } catch {}

        // 직접 설치한 확장은 출처가 없다
        XCTAssertNil(try Library.install(fromDirectory: dist.appendingPathComponent("xt")).origin)
        XCTAssertNil(try XCTUnwrap(Library.find("xt")).origin)
    }

    func testGitHubRepoDecoding() throws {
        let json = """
        {"full_name":"kiju7/image-ocr","description":"OCR","stargazers_count":3,"pushed_at":"2026-12-01T00:00:00Z",
         "private":true,"html_url":"https://github.com/kiju7/image-ocr","topics":["dragon-extension"],"extra":1}
        """
        let r = try JSONDecoder().decode(GitHub.Repo.self, from: Data(json.utf8))
        XCTAssertEqual(r.owner, "kiju7")
        XCTAssertTrue(r.isPrivate)
        XCTAssertEqual(r.stars, 3)
    }

    /// zip 으로 보내고 받기: 목록에 있는 파일만 담기고, 받은 쪽에서 검사 후 설치된다
    func testExportImportZip() throws {
        let ext = try Library.install(fromDirectory: try makeExtDir())
        let zip = dir.appendingPathComponent(Library.exportName(ext))
        XCTAssertEqual(zip.lastPathComponent, "xt-0.1.0.zip")
        try Library.export(ext, to: zip)
        try Library.uninstall("xt")

        let (src, cleanup) = try Library.unpack(zip)
        defer { try? FileManager.default.removeItem(at: cleanup) }
        let names = try FileManager.default.subpathsOfDirectory(atPath: src.path).sorted()
        XCTAssertEqual(names, ["bin", "bin/tool", "data.txt", "manifest.json", "run.sh"])
        let got = try Library.install(fromDirectory: src, origin: Origin(kind: .file))
        XCTAssertEqual(got.origin?.kind, .file)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: got.directory.appendingPathComponent("bin/tool").path))

        // 확장이 아닌 zip 은 거부
        let junk = dir.appendingPathComponent("junk")
        try FileManager.default.createDirectory(at: junk, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: junk.appendingPathComponent("a.txt"))
        let junkZip = dir.appendingPathComponent("junk.zip")
        try Library.ditto(["-c", "-k", "--keepParent", junk.path, junkZip.path])
        XCTAssertThrowsError(try Library.unpack(junkZip))
    }

    func testGlassTintSnap() {
        let d = Config.defaultGlassTint
        XCTAssertEqual(Config.snapGlassTint(d + 0.02), d)
        XCTAssertEqual(Config.snapGlassTint(d - 0.029), d)
        XCTAssertEqual(Config.snapGlassTint(d + 0.05), d + 0.05)
        XCTAssertEqual(Config.snapGlassTint(0), 0)
        XCTAssertEqual(Config.snapGlassTint(1.2), 1)
        // 끝에서 끝으로 끄는 동안 값이 뒤로 가지 않는다 (붙는 구간을 지나면 바로 원래 값)
        var last = -1.0
        for i in 0...100 {
            let v = Config.snapGlassTint(Double(i) / 100)
            XCTAssertGreaterThanOrEqual(v, last)
            last = v
        }
    }

    /// 끌 때 키 저장, 예전 "실행 메뉴 열기" 단축키는 "원형 메뉴 열기"로 옮겨짐
    func testDragKeysAndLauncherHotkeyMerge() throws {
        let old = #"{"hotkeys":{"ring:launcher":{"keyCode":49,"modifiers":2048,"label":"⌥Space"}}}"#
        let c = try JSONDecoder().decode(Config.self, from: Data(old.utf8))
        XCTAssertEqual(c.dragKey, DragKey.shift)
        XCTAssertNil(c.hotkeys["ring:launcher"])
        XCTAssertEqual(c.hotkeys["ring:shift"]?.label, "⌥Space")

        var d = Config()
        d.dragKey = Hotkey(keyCode: 49, modifiers: 0, label: "Space")
        let back = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(d))
        XCTAssertEqual(back.dragKey?.keyCode, 49)
        var cleared = Config()
        cleared.dragKey = nil
        XCTAssertNil(try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(cleared)).dragKey)  // 지운 키는 기본값(⇧)으로 돌아오지 않음
        XCTAssertEqual(DragKey.normalize(60), 56)  // 오른쪽 ⇧ = 왼쪽 ⇧
        XCTAssertTrue(DragKey.isModifier(61))
        XCTAssertFalse(DragKey.isModifier(49))
    }
}
