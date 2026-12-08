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
}
