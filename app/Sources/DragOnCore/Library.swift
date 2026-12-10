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
    public static func install(fromDirectory src: URL) throws -> InstalledExtension {
        let ext = try InstalledExtension.load(from: src)
        let payload = try Data(contentsOf: ext.payloadURL)
        var problems = Runner.check(ext.manifest, payload: payload)
        guard problems.isEmpty else { throw HostError(problems.joined(separator: "\n")) }
        let extras = try readExtras(ext)
        problems = check(extras: extras)
        guard problems.isEmpty else { throw HostError(problems.joined(separator: "\n")) }
        return try place(manifest: ext.manifest, payload: payload, extras: extras)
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
