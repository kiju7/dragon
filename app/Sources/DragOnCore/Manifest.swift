import Foundation

/// 확장 폴더 안의 manifest.json
public struct Manifest: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var version: String
    public var author: String
    public var description: String
    /// SF Symbol 이름
    public var icon: String
    /// 받을 수 있는 확장자(소문자, 점 없이). "*" 는 모든 파일
    public var accepts: [String]
    /// 권한 이름. WASM 은 wasmPermissions, 스크립트는 scriptPermissions 안에서만
    public var permissions: [String]
    /// 옵션 기본값
    public var options: JSONValue?
    public var apiVersion: Int
    /// 실행 방식. 없으면 wasm
    public var runtime: Runtime?
    /// 스크립트 확장의 실행 파일 이름 (예: run.py)
    public var entry: String?
    /// 스크립트 확장 최대 실행 시간(초). 기본 60
    public var timeout: Int?
    /// 세부 동작 (원형 메뉴에서 칸 위에 올린 채 같은 수정키를 한 번 더 누르면 펼쳐짐).
    /// 고른 동작의 id 는 옵션 "action" 으로 전달된다. 메뉴에서 고르지 않으면 설정 창의 기본 동작, 그것도 없으면 action 없음
    public var actions: [Action]?
    /// 설정 창에서 바꿀 수 있게 보여줄 옵션 (key 는 options 의 이름)
    public var settings: [Setting]?
    /// 스크립트와 함께 설치할 파일 (확장 폴더 기준 경로, 예: "bin/jdoc").
    /// 여기 적은 파일만 설치된다. 실행 권한은 원본 그대로 옮긴다
    public var files: [String]?

    public struct Setting: Codable, Equatable, Sendable {
        public var key: String
        public var label: String
        /// 고를 수 있는 값 (없으면 기본값 형식에 따라 켜기·끄기 또는 입력칸)
        public var choices: [Choice]?
        public struct Choice: Codable, Equatable, Sendable {
            public var value: String
            public var label: String
            public init(value: String, label: String) { self.value = value; self.label = label }
        }
        public init(key: String, label: String, choices: [Choice]?) {
            self.key = key; self.label = label; self.choices = choices
        }
    }

    /// 설정 창에 보여줄 옵션 이름 순서: settings 에 적은 순서, 그다음 나머지 옵션(이름순).
    /// "action" 은 기본 동작 고르기로 따로 보여주므로 뺀다
    public var optionKeys: [String] {
        guard case .object(let o)? = options else { return [] }
        let listed = (settings ?? []).map(\.key).filter { o[$0] != nil }
        let rest = o.keys.filter { !listed.contains($0) && $0 != "action" }.sorted()
        return listed + rest
    }

    /// 옵션 하나의 설정 창 표시 정보 (settings 에 없으면 이름을 그대로 씀)
    public func setting(for key: String) -> Setting {
        settings?.first { $0.key == key } ?? Setting(key: key, label: key, choices: nil)
    }

    public func defaultOption(_ key: String) -> JSONValue? {
        if case .object(let o)? = options { return o[key] }
        return nil
    }

    public struct Action: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        /// SF Symbol 이름. 없으면 확장 아이콘
        public var icon: String?
        public init(id: String, name: String, icon: String? = nil) { self.id = id; self.name = name; self.icon = icon }
    }

    public var kind: Runtime { runtime ?? .wasm }

    public static let supportedAPIVersion = 1
    /// WASM 확장이 쓸 수 있는 앱 기능
    public static let wasmPermissions: Set<String> = ["image", "pdf", "notify"]
    /// 스크립트 확장이 미리 밝혀야 하는 일 (설치 시 사용자에게 보여주고 동의를 받음)
    /// - network: 인터넷 접속 (없으면 차단)
    /// - files: 결과 폴더 밖에 파일 쓰기 (없으면 차단)
    /// - automation: 다른 앱 조종 (macOS가 앱별로 한 번 더 물어봄)
    /// - preview: 결과(이미지·문서 + 텍스트)를 앱의 결과 창에 보여줌 (표준출력 "result: {JSON}" 줄)
    public static let scriptPermissions: Set<String> = ["network", "files", "automation", "notify", "preview"]
    public static var knownPermissions: Set<String> { wasmPermissions.union(scriptPermissions) }
    /// files 로 함께 설치할 수 있는 파일 수와 전체 크기
    public static let maxExtraFiles = 32
    public static let maxExtraBytes = 64 * 1024 * 1024

    /// files 항목으로 쓸 수 있는 경로인가: 확장 폴더 안쪽 상대 경로만 (.., 숨김 파일, 절대 경로 금지)
    func isSafeExtraPath(_ path: String) -> Bool {
        guard !path.isEmpty, path.count <= 200, !path.hasPrefix("/"),
              path != "manifest.json", path != payloadName,
              path.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0 != "\\" && $0 != ":" })
        else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") }
    }

    public init(id: String, name: String, version: String, author: String, description: String,
                icon: String, accepts: [String], permissions: [String], options: JSONValue?,
                apiVersion: Int, runtime: Runtime? = nil, entry: String? = nil, timeout: Int? = nil,
                actions: [Action]? = nil) {
        self.id = id; self.name = name; self.version = version; self.author = author
        self.description = description; self.icon = icon; self.accepts = accepts
        self.permissions = permissions; self.options = options; self.apiVersion = apiVersion
        self.runtime = runtime; self.entry = entry; self.timeout = timeout
        self.actions = actions
    }

    /// 확장 폴더 안에서 실제로 실행되는 파일 이름
    public var payloadName: String {
        kind == .wasm ? "extension.wasm" : (entry ?? "")
    }

    public func accepts(ext: String) -> Bool {
        accepts.contains("*") || accepts.contains(ext.lowercased())
    }

    /// 형식 검사. 문제 목록을 돌려준다 (비어 있으면 통과)
    public func problems() -> [String] {
        var p: [String] = []
        if id.range(of: #"^[a-z0-9][a-z0-9-]{1,40}$"#, options: .regularExpression) == nil {
            p.append("id는 소문자·숫자·하이픈 2~41자여야 합니다: \(id)")
        }
        if name.isEmpty { p.append("name이 비어 있습니다") }
        if version.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) == nil {
            p.append("version은 1.2.3 형식이어야 합니다: \(version)")
        }
        if accepts.isEmpty { p.append("accepts가 비어 있습니다") }
        let allowed = kind == .wasm ? Self.wasmPermissions : Self.scriptPermissions
        for perm in permissions where !allowed.contains(perm) {
            p.append("\(kind.label) 확장에서 쓸 수 없는 권한: \(perm)")
        }
        if kind != .wasm {
            let e = entry ?? ""
            if e.isEmpty || e.contains("/") || e.hasPrefix(".") {
                p.append("entry(실행 파일 이름)가 올바르지 않습니다: \(e)")
            } else if !kind.entryExtensions.contains((e as NSString).pathExtension.lowercased()) {
                p.append("\(kind.label) 확장의 entry는 \(kind.entryExtensions.map { "." + $0 }.joined(separator: " ")) 중 하나여야 합니다")
            }
        }
        if let f = files {
            if kind == .wasm { p.append("WASM 확장은 files 를 쓸 수 없습니다") }
            if f.count > Self.maxExtraFiles { p.append("files 는 \(Self.maxExtraFiles)개까지입니다") }
            for path in f where !isSafeExtraPath(path) { p.append("files 항목이 올바르지 않습니다: \(path)") }
            if Set(f).count != f.count { p.append("files 에 같은 경로가 두 번 있습니다") }
        }
        if let t = timeout, !(1...3600).contains(t) { p.append("timeout은 1~3600초여야 합니다") }
        if let a = actions {
            if a.count > 7 { p.append("actions는 7개까지입니다 (기본 동작과 합쳐 원형 메뉴 8칸)") }
            for x in a where x.id.range(of: #"^[a-z0-9][a-z0-9-]{0,40}$"#, options: .regularExpression) == nil || x.name.isEmpty {
                p.append("actions 항목이 올바르지 않습니다: \(x.id)")
            }
            if Set(a.map(\.id)).count != a.count { p.append("actions의 id가 겹칩니다") }
        }
        for s in settings ?? [] where defaultOption(s.key) == nil {
            p.append("settings 의 \(s.key) 가 options 에 없습니다")
        }
        if apiVersion != Self.supportedAPIVersion {
            p.append("apiVersion \(apiVersion)은 지원하지 않습니다 (현재 \(Self.supportedAPIVersion))")
        }
        return p
    }
}

/// 설치된 확장 하나 (폴더 = manifest.json + 실행 파일(extension.wasm 또는 스크립트) + files)
public struct InstalledExtension: Sendable, Identifiable {
    public var id: String { manifest.id }
    public let manifest: Manifest
    public let directory: URL
    /// 어디서 받아 설치했는지 (없으면 직접 설치한 것)
    public var origin: Origin? = nil
    /// 실행 파일 (extension.wasm 또는 스크립트)
    public var payloadURL: URL { directory.appendingPathComponent(manifest.payloadName) }

    public static func load(from dir: URL) throws -> InstalledExtension {
        let data = try Data(contentsOf: dir.appendingPathComponent("manifest.json"))
        let m = try JSONDecoder().decode(Manifest.self, from: data)
        let origin = (try? Data(contentsOf: dir.appendingPathComponent(Origin.fileName)))
            .flatMap { try? JSONDecoder().decode(Origin.self, from: $0) }
        return InstalledExtension(manifest: m, directory: dir, origin: origin)
    }
}

/// 확장을 받아 온 곳. 설치 폴더의 .origin.json 에 적어 둔다 (업데이트 확인·출처 표시용)
public struct Origin: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        /// 공식 목록 (Config.registryURL)
        case official
        /// GitHub 저장소의 Release
        case github
        /// 다른 사람이 보낸 zip 파일
        case file
    }
    public static let fileName = ".origin.json"

    public var kind: Kind
    /// github: "소유자/저장소"
    public var repo: String?
    /// 비공개 저장소에서 받았는지
    public var isPrivate: Bool

    public init(kind: Kind, repo: String? = nil, isPrivate: Bool = false) {
        self.kind = kind
        self.repo = repo
        self.isPrivate = isPrivate
    }
}

/// 확장 실행 방식
public enum Runtime: String, Codable, CaseIterable, Sendable {
    case wasm, applescript, python, shell

    public var label: String {
        switch self {
        case .wasm: return "WASM"
        case .applescript: return "AppleScript"
        case .python: return "Python"
        case .shell: return "셸"
        }
    }

    /// entry 파일에 쓸 수 있는 확장자
    public var entryExtensions: Set<String> {
        switch self {
        case .wasm: return ["wasm"]
        case .applescript: return ["applescript", "scpt", "js"]  // .js 는 JXA(JavaScript)
        case .python: return ["py"]
        case .shell: return ["sh", "zsh", "bash"]
        }
    }
}

/// 자유 형식 JSON 값 (옵션 등)
public enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String)
    case array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n): return n
        case .string(let s): return s
        case .array(let a): return a.map(\.any)
        case .object(let o): return o.mapValues(\.any)
        }
    }
}
