import Foundation

/// 원형 메뉴 칸 하나에 든 것. 설정 파일에는 문자열로 저장한다
/// - "" : 빈 칸
/// - "app:/Applications/Safari.app" : 앱 (파일을 놓으면 그 앱으로 연다)
/// - "shortcut:회의록 만들기" : macOS 단축어 (파일을 놓으면 단축어 입력으로 넘긴다)
/// - "share:airdrop" / "share:picker" : macOS 공유 (AirDrop 바로 / 공유 메뉴). 파일 메뉴에서만
/// - 그 밖의 값 : 확장 id (확장 id 에는 ":" 이 들어갈 수 없다)
public enum SlotItem: Equatable, Hashable, Sendable {
    case empty
    case ext(String)
    case app(String)
    case shortcut(String)
    case share(String)

    /// 앱이 아는 공유 대상 (id, 이름)
    public static let shareTargets: [(id: String, name: String)] = [("airdrop", "AirDrop"), ("picker", "공유")]

    public static func shareName(_ id: String) -> String? { shareTargets.first { $0.id == id }?.name }

    public init(_ raw: String) {
        if raw.isEmpty { self = .empty }
        else if raw.hasPrefix("app:") { self = .app(String(raw.dropFirst(4))) }
        else if raw.hasPrefix("shortcut:") { self = .shortcut(String(raw.dropFirst(9))) }
        else if raw.hasPrefix("share:") { self = .share(String(raw.dropFirst(6))) }
        else { self = .ext(raw) }
    }

    public var raw: String {
        switch self {
        case .empty: return ""
        case .ext(let id): return id
        case .app(let path): return "app:" + path
        case .shortcut(let name): return "shortcut:" + name
        case .share(let id): return "share:" + id
        }
    }

    /// 파일 없이도 실행할 수 있는지 (앱·단축어)
    public var runsWithoutFiles: Bool {
        switch self {
        case .app, .shortcut: return true
        case .empty, .ext, .share: return false
        }
    }

    /// 터미널 앱 번들 id. 이 앱들은 파일을 받으면 실행해 버리므로 파일이 있는 폴더를 대신 넘긴다
    public static let terminalBundleIDs: Set<String> = [
        "com.apple.Terminal", "com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper", "org.tabby",
    ]

    /// 앱에 넘길 항목. 터미널이면 파일 대신 그 파일이 있는 폴더 (중복 없이, 순서 유지)
    public static func openTargets(_ files: [URL], bundleID: String?) -> [URL] {
        guard let id = bundleID, terminalBundleIDs.contains(id) else { return files }
        var seen = Set<String>()
        return files.compactMap { url in
            var isDir: ObjCBool = false
            let folder = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
                && url.pathExtension.lowercased() != "app"
                ? url : url.deletingLastPathComponent()
            return seen.insert(folder.standardizedFileURL.path).inserted ? folder : nil
        }
    }

    /// 앱 이름 (경로에서 .app 을 뺀 것)
    public static func appName(_ path: String) -> String {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }
}

/// macOS 단축어 앱을 명령줄(/usr/bin/shortcuts)로 다룬다
public enum Shortcuts {
    static let tool = URL(fileURLWithPath: "/usr/bin/shortcuts")

    /// 사용자가 만든 단축어 이름 목록 (없거나 실패하면 빈 목록)
    public static func list() -> [String] {
        guard let out = try? execute(["list"]) else { return [] }
        return out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// 단축어 실행. 파일이 있으면 단축어 입력으로 넘긴다. 끝날 때까지 기다린다
    public static func run(_ name: String, files: [URL] = []) throws {
        _ = try execute(["run", name] + files.flatMap { ["-i", $0.path] })
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func execute(_ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = tool
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        try p.run()
        // 출력이 많아도 막히지 않게 끝나기 전에 읽는다
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let msg = String(decoding: e, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure(message: msg.isEmpty ? "종료 코드 \(p.terminationStatus)" : msg)
        }
        return String(decoding: o, as: UTF8.self)
    }
}
