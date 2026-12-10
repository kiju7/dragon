import Foundation

/// DragOn 앱 자체 업데이트: GitHub Release 의 DragOn-<버전>.zip 을 받아 지금 앱과 바꿔 끼운다.
///
/// 릴리즈 만들기: scripts/release-app.sh (태그 v<버전>, 첨부 DragOn-<버전>.zip)
/// 안전 장치: 받은 앱의 서명이 온전한지, 지금 앱과 같은 개발자(Team ID)로 서명됐는지 확인한 뒤에만 바꾼다
public enum AppUpdate {
    public static let repo = "kiju7/dragon"

    public struct Release: Sendable, Equatable {
        public var version: String
        public var notes: String
        public var zipURL: URL
        public var pageURL: URL
    }

    /// 지금 앱 버전 (Info.plist 의 CFBundleShortVersionString)
    public static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    /// a 가 b 보다 새 버전인가 (숫자로 비교: 0.10.0 > 0.9.0)
    public static func isNewer(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }

    /// 최신 릴리즈. 지금 버전보다 새것이 아니면 nil
    public static func check(current: String = currentVersion) async throws -> Release? {
        struct R: Decodable {
            struct Asset: Decodable { var name: String; var browser_download_url: String }
            var tag_name: String
            var body: String?
            var html_url: String
            var draft: Bool
            var prerelease: Bool
            var assets: [Asset]
        }
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("DragOn", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData  // 방금 올린 릴리즈도 바로 보이게
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode == 404 { return nil }  // 릴리즈가 아직 없음
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HostError("업데이트 확인 실패 (\(http.statusCode))")
        }
        let r = try JSONDecoder().decode(R.self, from: data)
        let version = r.tag_name.hasPrefix("v") ? String(r.tag_name.dropFirst()) : r.tag_name
        guard !r.draft, !r.prerelease, isNewer(version, than: current),
              let asset = r.assets.first(where: { $0.name.hasPrefix("DragOn") && $0.name.hasSuffix(".zip") }),
              let zip = URL(string: asset.browser_download_url), let page = URL(string: r.html_url)
        else { return nil }
        return Release(version: version, notes: r.body ?? "", zipURL: zip, pageURL: page)
    }

    /// 릴리즈를 받아 풀고 서명을 확인한 새 앱 위치를 돌려준다 (아직 바꾸지 않음)
    public static func download(_ release: Release, verifyingAgainst current: URL = Bundle.main.bundleURL) async throws -> URL {
        let (tmp, resp) = try await URLSession.shared.download(from: release.zipURL)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HostError("내려받기 실패 (\(http.statusCode))")
        }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("dragon-update-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let zip = work.appendingPathComponent("DragOn.zip")
        try fm.moveItem(at: tmp, to: zip)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        let app = work.appendingPathComponent("DragOn.app")
        guard fm.fileExists(atPath: app.appendingPathComponent("Contents/MacOS/DragOn").path) else {
            throw HostError("받은 파일에 DragOn.app 이 없습니다")
        }
        try verify(app, against: current)
        let got = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard got == release.version else {
            throw HostError("받은 앱의 버전(\(got ?? "?"))이 릴리즈(\(release.version))와 다릅니다")
        }
        return app
    }

    /// 서명이 온전하고, 지금 앱과 같은 Team ID 인지 확인 (지금 앱이 임시 서명이면 온전한지만 확인)
    static func verify(_ app: URL, against current: URL) throws {
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        if let mine = teamID(current) {
            guard teamID(app) == mine else { throw HostError("받은 앱의 서명이 지금 앱과 다른 개발자입니다. 업데이트를 중단합니다") }
        }
    }

    static func teamID(_ app: URL) -> String? {
        guard let out = try? run("/usr/bin/codesign", ["-dv", app.path], stderr: true) else { return nil }
        let line = out.split(separator: "\n").first { $0.hasPrefix("TeamIdentifier=") }
        let id = line.map { String($0.dropFirst("TeamIdentifier=".count)) }
        return id == "not set" ? nil : id
    }

    /// 이 앱이 끝나면 new 를 current 자리에 옮기고 다시 켜는 작은 셸 스크립트를 띄운다. 부른 뒤 앱을 끝내야 한다
    public static func replaceAndRelaunch(with new: URL, current: URL = Bundle.main.bundleURL) throws {
        let dir = current.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: dir.path) else {
            throw HostError("\(dir.path) 에 쓸 수 없어 업데이트할 수 없습니다")
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        let old = current.path + ".old"
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        rm -rf \(q(old))
        mv \(q(current.path)) \(q(old)) && mv \(q(new.path)) \(q(current.path)) && rm -rf \(q(old)) \
          || { [ -d \(q(old)) ] && [ ! -d \(q(current.path)) ] && mv \(q(old)) \(q(current.path)); }
        open \(q(current.path))
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
    }

    private static func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    @discardableResult
    static func run(_ exe: String, _ args: [String], stderr: Bool = false) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: stderr ? e : o, as: UTF8.self)
        guard p.terminationStatus == 0 else {
            throw HostError("\((exe as NSString).lastPathComponent) 실패: \(String(decoding: e, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return text
    }
}
