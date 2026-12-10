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
}
