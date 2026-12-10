import Foundation

/// 앱 데이터 위치: ~/Library/Application Support/DragOn (환경변수 DRAGON_HOME 이 있으면 그 폴더)
public enum Paths {
    public static var root: URL {
        if let p = ProcessInfo.processInfo.environment["DRAGON_HOME"] {
            return URL(fileURLWithPath: p, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DragOn", isDirectory: true)
    }
    public static var extensions: URL { root.appendingPathComponent("extensions", isDirectory: true) }
    public static var config: URL { root.appendingPathComponent("config.json") }
}

/// 스크립트와 함께 설치하는 파일 하나 (manifest 의 files)
public struct ExtraFile: Sendable {
    public var path: String
    public var data: Data
    public var executable: Bool
}

/// 설치된 확장 조회·설치·삭제
public enum Library {
    public static func installed() -> [InstalledExtension] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: Paths.extensions, includingPropertiesForKeys: nil) else {
            return []
        }
        return dirs.compactMap { try? InstalledExtension.load(from: $0) }
            .sorted { $0.manifest.name < $1.manifest.name }
    }

    public static func find(_ id: String) -> InstalledExtension? {
        installed().first { $0.id == id }
    }

    /// 확장 폴더(manifest.json + extension.wasm 또는 스크립트 + files)를 검사 후 설치한다.
    @discardableResult
    public static func install(fromDirectory src: URL, origin: Origin? = nil) throws -> InstalledExtension {
        let ext = try InstalledExtension.load(from: src)
        let payload = try Data(contentsOf: ext.payloadURL)
        var problems = Runner.check(ext.manifest, payload: payload)
        guard problems.isEmpty else { throw HostError(problems.joined(separator: "\n")) }
        let extras = try readExtras(ext)
        problems = check(extras: extras)
        guard problems.isEmpty else { throw HostError(problems.joined(separator: "\n")) }
        return try place(manifest: ext.manifest, payload: payload, extras: extras, origin: origin)
    }

    // MARK: zip 으로 주고받기

    /// 보낼 zip 파일 이름 (예: jdoc-parse-0.4.0.zip)
    public static func exportName(_ ext: InstalledExtension) -> String {
        "\(ext.id)-\(ext.manifest.version).zip"
    }

    /// 설치된 확장을 zip 하나로 묶는다. 안에는 <id>/ 폴더에 manifest.json, 실행 파일, files 만 넣는다
    public static func export(_ ext: InstalledExtension, to zip: URL) throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("dragon-export-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: work) }
        let dir = work.appendingPathComponent(ext.id, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let payload = try Data(contentsOf: ext.payloadURL)
        try Data(contentsOf: ext.directory.appendingPathComponent("manifest.json"))
            .write(to: dir.appendingPathComponent("manifest.json"))
        try payload.write(to: dir.appendingPathComponent(ext.manifest.payloadName))
        for x in try readExtras(ext) {
            let dst = dir.appendingPathComponent(x.path)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try x.data.write(to: dst)
            try fm.setAttributes([.posixPermissions: x.executable ? 0o755 : 0o644], ofItemAtPath: dst.path)
        }
        try? fm.removeItem(at: zip)
        try ditto(["-c", "-k", "--keepParent", dir.path, zip.path])
    }

    /// 받은 zip 을 임시 폴더에 풀고 확장 폴더(manifest.json 이 있는 곳)를 돌려준다. 다 쓰면 cleanup 을 지운다.
    /// 설치는 하지 않는다: 부르는 쪽이 manifest 를 보여주고 동의를 받은 뒤 install(fromDirectory:) 로 설치
    public static func unpack(_ zip: URL) throws -> (directory: URL, cleanup: URL) {
        let fm = FileManager.default
        let size = (try? fm.attributesOfItem(atPath: zip.path)[.size] as? Int) ?? 0
        guard size <= Manifest.maxExtraBytes + 16 * 1024 * 1024 else { throw HostError("파일이 너무 큽니다") }
        let work = fm.temporaryDirectory.appendingPathComponent("dragon-import-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            try ditto(["-x", "-k", zip.path, work.path])
            // 맨 위 또는 한 단계 아래 폴더에서 manifest.json 을 찾는다 (__MACOSX 같은 숨김 폴더는 무시)
            if fm.fileExists(atPath: work.appendingPathComponent("manifest.json").path) { return (work, work) }
            let dirs = try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)
                .filter { !$0.lastPathComponent.hasPrefix(".") && $0.lastPathComponent != "__MACOSX" }
                .filter { fm.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }
            guard dirs.count == 1 else { throw HostError("DragOn 확장 파일이 아닙니다 (manifest.json 이 없음)") }
            return (dirs[0], work)
        } catch {
            try? fm.removeItem(at: work)
            throw error
        }
    }

    static func ditto(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw HostError("압축 처리 실패: \(msg.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    /// manifest 의 files 를 확장 폴더에서 읽는다. 일반 파일만 (링크로 폴더 밖을 가리키는 것은 거부)
    public static func readExtras(_ ext: InstalledExtension) throws -> [ExtraFile] {
        let fm = FileManager.default
        let base = ext.directory.resolvingSymlinksInPath().path + "/"
        return try (ext.manifest.files ?? []).map { path in
            let url = ext.directory.appendingPathComponent(path)
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  url.resolvingSymlinksInPath().path.hasPrefix(base)
            else { throw HostError("함께 설치할 파일이 없거나 일반 파일이 아닙니다: \(path)") }
            let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
            return ExtraFile(path: path, data: try Data(contentsOf: url), executable: mode & 0o111 != 0)
        }
    }

    /// 함께 설치할 파일 크기 검사
    public static func check(extras: [ExtraFile]) -> [String] {
        let total = extras.reduce(0) { $0 + $1.data.count }
        if total > Manifest.maxExtraBytes {
            return ["함께 설치할 파일이 너무 큽니다 (\(total / 1024 / 1024)MB, 최대 \(Manifest.maxExtraBytes / 1024 / 1024)MB)"]
        }
        return []
    }

    static func place(manifest: Manifest, payload: Data, extras: [ExtraFile] = [],
                      origin: Origin? = nil) throws -> InstalledExtension {
        let fm = FileManager.default
        let dst = Paths.extensions.appendingPathComponent(manifest.id, isDirectory: true)
        let tmp = Paths.extensions.appendingPathComponent(".\(manifest.id).tmp", isDirectory: true)
        try? fm.removeItem(at: tmp)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(manifest).write(to: tmp.appendingPathComponent("manifest.json"))
        try payload.write(to: tmp.appendingPathComponent(manifest.payloadName))
        // 새로 쓰는 파일이라 다운로드 격리 표시(quarantine)는 붙지 않는다
        for x in extras {
            let dst = tmp.appendingPathComponent(x.path)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try x.data.write(to: dst)
            try fm.setAttributes([.posixPermissions: x.executable ? 0o755 : 0o644], ofItemAtPath: dst.path)
        }
        if let origin {
            try enc.encode(origin).write(to: tmp.appendingPathComponent(Origin.fileName))
        }
        try? fm.removeItem(at: dst)
        try fm.moveItem(at: tmp, to: dst)
        return InstalledExtension(manifest: manifest, directory: dst, origin: origin)
    }

    public static func uninstall(_ id: String) throws {
        try FileManager.default.removeItem(at: Paths.extensions.appendingPathComponent(id))
    }
}
