import Foundation
import Security

/// 확장 스토어의 GitHub 쪽: 로그인(기기 로그인), 확장 저장소 찾기, Release 에서 확장 받기
///
/// 확장 하나 = GitHub 저장소 하나. 저장소에 `dragon-extension` 토픽을 붙이고,
/// Release 에 dragon.json (index.json 과 같은 형식) 과 실행 파일들을 올린다.
/// - 공개 저장소: 스토어 검색에 나오고 누구나 받는다 (github.com 의 Release 주소로 받아 API 한도를 쓰지 않음)
/// - 비공개 저장소: 로그인한 본인에게만 "내 확장" 에 나온다 (API + 토큰으로 받음)
public enum GitHub {
    public static let topic = "dragon-extension"
    /// Release 에 올리는 확장 목록 파일 이름
    public static let indexAsset = "dragon.json"
    static let api = URL(string: "https://api.github.com")!

    /// 기기 로그인용 OAuth 앱의 Client ID (공개 값). GitHub 설정 → Developer settings → OAuth Apps 에서
    /// "Enable Device Flow" 를 켜고 만든 값. 환경 변수 DRAGON_GITHUB_CLIENT_ID 로 바꿀 수 있음
    public static var clientID: String {
        ProcessInfo.processInfo.environment["DRAGON_GITHUB_CLIENT_ID"] ?? defaultClientID
    }
    static let defaultClientID = ""

    // MARK: - 저장소 목록

    /// 스토어에 보여줄 확장 저장소
    public struct Repo: Decodable, Sendable, Identifiable, Equatable {
        public var id: String { fullName }
        public var fullName: String
        public var description: String?
        public var stars: Int
        public var updatedAt: String
        public var isPrivate: Bool
        public var htmlURL: String
        public var topics: [String]?
        public var owner: String { String(fullName.split(separator: "/").first ?? "") }

        enum CodingKeys: String, CodingKey {
            case fullName = "full_name", description, stars = "stargazers_count", updatedAt = "pushed_at"
            case isPrivate = "private", htmlURL = "html_url", topics
        }

        public init(fullName: String, description: String? = nil, stars: Int = 0, updatedAt: String = "",
                    isPrivate: Bool = false, htmlURL: String = "", topics: [String]? = nil) {
            self.fullName = fullName
            self.description = description
            self.stars = stars
            self.updatedAt = updatedAt
            self.isPrivate = isPrivate
            self.htmlURL = htmlURL
            self.topics = topics
        }
    }

    /// 공개 확장 저장소 검색 (별 많은 순). query 가 비면 전체
    public static func search(_ query: String = "", token: String? = nil) async throws -> [Repo] {
        struct Result: Decodable { var items: [Repo] }
        let q = "topic:\(topic) is:public" + (query.isEmpty ? "" : " \(query) in:name,description")
        var c = URLComponents(url: api.appendingPathComponent("search/repositories"), resolvingAgainstBaseURL: false)!
        c.queryItems = [.init(name: "q", value: q), .init(name: "sort", value: "stars"),
                        .init(name: "per_page", value: "50")]
        let data = try await request(c.url!, token: token)
        return try JSONDecoder().decode(Result.self, from: data).items
    }

    /// 로그인한 사람이 볼 수 있는 확장 저장소 (비공개 포함, 최근 수정 순)
    public static func myRepos(token: String) async throws -> [Repo] {
        var c = URLComponents(url: api.appendingPathComponent("user/repos"), resolvingAgainstBaseURL: false)!
        c.queryItems = [.init(name: "per_page", value: "100"), .init(name: "sort", value: "pushed"),
                        .init(name: "affiliation", value: "owner,collaborator,organization_member")]
        let data = try await request(c.url!, token: token)
        return try JSONDecoder().decode([Repo].self, from: data).filter { $0.topics?.contains(topic) == true }
    }

    // MARK: - Release 에서 확장 받기

    /// 저장소 최신 Release 의 확장 목록과, 그 확장을 설치하는 방법
    public struct Package: Sendable {
        public var repo: Repo
        public var index: RegistryIndex
        public var tag: String?
        let assets: [String: Int]?   // 비공개: 파일 이름 → asset id
        let base: URL?               // 공개: Release 내려받기 주소
    }

    /// 최신 Release 의 dragon.json 을 읽는다. 비공개면 token 필요
    public static func package(_ repo: Repo, token: String?) async throws -> Package {
        if !repo.isPrivate {
            // github.com 의 latest/download 주소는 API 한도를 쓰지 않는다
            let base = URL(string: "https://github.com/\(repo.fullName)/releases/latest/download/")!
            let data = try await Registry.download(base.appendingPathComponent(indexAsset))
            return Package(repo: repo, index: try decodeIndex(data), tag: nil, assets: nil, base: base)
        }
        guard let token else { throw HostError("비공개 저장소는 로그인이 필요합니다") }
        struct Release: Decodable {
            struct Asset: Decodable { var id: Int; var name: String }
            var tag_name: String
            var assets: [Asset]
        }
        let data = try await request(api.appendingPathComponent("repos/\(repo.fullName)/releases/latest"), token: token)
        let rel = try JSONDecoder().decode(Release.self, from: data)
        let assets = Dictionary(rel.assets.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        guard let id = assets[indexAsset] else { throw HostError("최신 Release 에 \(indexAsset) 이 없습니다") }
        let index = try decodeIndex(try await asset(repo, id: id, token: token))
        return Package(repo: repo, index: index, tag: rel.tag_name, assets: assets, base: nil)
    }

    /// Package 의 확장 하나를 설치한다
    @discardableResult
    public static func install(_ entry: RegistryEntry, from pkg: Package, token: String?) async throws -> InstalledExtension {
        let origin = Origin(kind: .github, repo: pkg.repo.fullName, isPrivate: pkg.repo.isPrivate)
        if let base = pkg.base {
            return try await Registry.install(entry, indexURL: base.appendingPathComponent(indexAsset), origin: origin)
        }
        guard let assets = pkg.assets, let token else { throw HostError("비공개 저장소는 로그인이 필요합니다") }
        return try await Registry.install(entry, origin: origin) { extra in
            // Release 에는 폴더가 없으니 파일 이름만 본다
            let name = extra.map { $0.url ?? $0.path } ?? entry.file
            let flat = String(name.split(separator: "/").last ?? "")
            guard let id = assets[flat] ?? assets[name] else { throw HostError("Release 에 \(flat) 이 없습니다") }
            return try await asset(pkg.repo, id: id, token: token)
        }
    }

    static func decodeIndex(_ data: Data) throws -> RegistryIndex {
        let index = try JSONDecoder().decode(RegistryIndex.self, from: data)
        guard index.schema == 1 else { throw HostError("지원하지 않는 목록 형식: \(index.schema)") }
        return index
    }

    /// Release 파일 하나 (비공개 저장소용). 파일 저장소로 넘어갈 때는 토큰을 떼고 따라간다
    static func asset(_ repo: Repo, id: Int, token: String) async throws -> Data {
        let url = api.appendingPathComponent("repos/\(repo.fullName)/releases/assets/\(id)")
        return try await request(url, token: token, accept: "application/octet-stream")
    }

    // MARK: - HTTP

    static func request(_ url: URL, token: String?, accept: String = "application/vnd.github+json") async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue(accept, forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("DragOn", forHTTPHeaderField: "User-Agent")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { return data }
        switch http.statusCode {
        case 200..<300: return data
        case 401: throw HostError("GitHub 로그인이 만료됐습니다. 다시 로그인하세요")
        case 403 where http.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0",
             429:
            throw HostError("GitHub 요청 한도를 넘었습니다. 잠시 뒤에 하거나 로그인하세요")
        case 404: throw HostError("찾을 수 없습니다: \(url.path)")
        default:
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["message"] ?? ""
            throw HostError("GitHub 오류 \(http.statusCode) \(msg)")
        }
    }

    /// api.github.com 밖으로 넘어가는 요청(파일 저장소)에는 토큰을 보내지 않는다
    final class StripAuth: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            var r = request
            if r.url?.host != "api.github.com" { r.setValue(nil, forHTTPHeaderField: "Authorization") }
            return r
        }
    }
    static let session = URLSession(configuration: .ephemeral, delegate: StripAuth(), delegateQueue: nil)

    // MARK: - 기기 로그인

    /// 로그인 1단계 결과: 사용자는 verificationURI 를 열고 userCode 를 넣는다
    public struct DeviceCode: Decodable, Sendable {
        public var deviceCode: String
        public var userCode: String
        public var verificationURI: String
        public var interval: Int
        public var expiresIn: Int
        enum CodingKeys: String, CodingKey {
            case deviceCode = "device_code", userCode = "user_code", verificationURI = "verification_uri"
            case interval, expiresIn = "expires_in"
        }
    }

    /// 비공개 저장소 Release 를 받으려면 repo 권한이 필요하다 (GitHub OAuth 에 읽기 전용 비공개 권한은 없음)
    static let scope = "repo"

    public static func startLogin() async throws -> DeviceCode {
        guard !clientID.isEmpty else {
            throw HostError("GitHub 로그인용 Client ID 가 설정되지 않았습니다 (GitHub.defaultClientID)")
        }
        let data = try await form("https://github.com/login/device/code", ["client_id": clientID, "scope": scope])
        if let err = try? JSONDecoder().decode(OAuthError.self, from: data), let e = err.error {
            throw HostError("GitHub 로그인 시작 실패: \(err.error_description ?? e)")
        }
        return try JSONDecoder().decode(DeviceCode.self, from: data)
    }

    /// 사용자가 코드를 넣을 때까지 기다렸다가 토큰을 돌려준다. 취소는 Task 취소로
    public static func finishLogin(_ code: DeviceCode) async throws -> String {
        struct Token: Decodable { var access_token: String? }
        var interval = max(code.interval, 5)
        let deadline = Date().addingTimeInterval(TimeInterval(code.expiresIn))
        while Date() < deadline {
            try await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
            let data = try await form("https://github.com/login/oauth/access_token", [
                "client_id": clientID, "device_code": code.deviceCode,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            ])
            if let t = try? JSONDecoder().decode(Token.self, from: data).access_token { return t }
            let err = try JSONDecoder().decode(OAuthError.self, from: data)
            switch err.error {
            case "authorization_pending": continue
            case "slow_down": interval += 5
            case "expired_token": throw HostError("코드 입력 시간이 지났습니다. 다시 로그인하세요")
            case "access_denied": throw HostError("로그인을 취소했습니다")
            default: throw HostError("GitHub 로그인 실패: \(err.error_description ?? err.error ?? "")")
            }
        }
        throw HostError("코드 입력 시간이 지났습니다. 다시 로그인하세요")
    }

    /// 이 맥의 gh(GitHub 명령줄 도구)에 로그인된 토큰. 기기 로그인용 Client ID 가 없을 때 대신 쓴다 (사용자 동의 후)
    public static func ghToken() -> String? {
        let paths = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
        guard let gh = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: gh)
        p.arguments = ["auth", "token", "--hostname", "github.com"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let t = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return p.terminationStatus == 0 && !t.isEmpty ? t : nil
    }

    /// 토큰 주인의 GitHub 아이디
    public static func login(token: String) async throws -> String {
        struct User: Decodable { var login: String }
        return try JSONDecoder().decode(User.self, from: try await request(api.appendingPathComponent("user"), token: token)).login
    }

    struct OAuthError: Decodable { var error: String?; var error_description: String? }

    static func form(_ url: String, _ fields: [String: String]) async throws -> Data {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var c = URLComponents()
        c.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        req.httpBody = Data((c.percentEncodedQuery ?? "").utf8)
        return try await session.data(for: req).0
    }

    // MARK: - 토큰 보관 (키체인)

    /// 키체인에 둔 GitHub 토큰. DRAGON_HOME 을 쓰면 그 폴더 전용 항목을 써서 실제 로그인과 섞이지 않게 한다
    public enum Token {
        static let service = "DragOn GitHub"
        static var account: String {
            ProcessInfo.processInfo.environment["DRAGON_HOME"].map { "token@\($0)" } ?? "token"
        }
        static var query: [String: Any] {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: service, kSecAttrAccount as String: account]
        }

        public static func load() -> String? {
            var q = query
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            return String(data: d, encoding: .utf8)
        }

        public static func save(_ token: String) throws {
            SecItemDelete(query as CFDictionary)
            var q = query
            q[kSecValueData as String] = Data(token.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let st = SecItemAdd(q as CFDictionary, nil)
            guard st == errSecSuccess else { throw HostError("키체인에 저장하지 못했습니다 (\(st))") }
        }

        public static func delete() {
            SecItemDelete(query as CFDictionary)
        }
    }
}
