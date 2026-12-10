import Foundation

/// 원형 메뉴 종류. 수정키 메뉴(파일을 끌면서 그 키를 누르면 열림)와, 파일 없이 여는 실행 메뉴
public enum RingKey: String, Codable, CaseIterable, Sendable {
    case shift, command, control, option
    /// 실행 메뉴: 파일 없이 단축키로 열어서 앱·단축어를 실행한다
    case launcher

    public var label: String {
        switch self {
        case .launcher: return "실행 메뉴"
        case .shift: return "⇧ Shift"
        case .command: return "⌘ Command"
        case .control: return "⌃ Control"
        case .option: return "⌥ Option"
        }
    }
}

/// 전역 단축키 하나. keyCode·modifiers 는 macOS(Carbon) 값 그대로 저장한다
/// - modifiers: ⌘ 0x100, ⇧ 0x200, ⌥ 0x800, ⌃ 0x1000
public struct Hotkey: Codable, Equatable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32
    /// 화면에 보여줄 글자 (예: "⌃⌥O")
    public var label: String

    public init(keyCode: UInt32, modifiers: UInt32, label: String) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.label = label
    }

    /// 글자 없이 수정키만 눌렀다 떼는 단축키 (예: ⌥⌘) 의 keyCode
    public static let modifierOnly: UInt32 = 0xFFFF
    /// 수정키 하나를 빠르게 두 번 눌렀다 떼는 단축키 (예: ⌥ 두 번) 의 keyCode
    public static let doubleTap: UInt32 = 0xFFFE
    /// 글자 키 없이 수정키로만 이루어진 단축키 (함께 눌렀다 떼기 또는 두 번 누르기)
    public var isModifierOnly: Bool { keyCode == Self.modifierOnly || keyCode == Self.doubleTap }
    public var isDoubleTap: Bool { keyCode == Self.doubleTap }
}

/// 단축키가 하는 일. 설정 파일에는 문자열로 저장한다
/// - "ring:shift" 같은 값: 고른 파일로 그 키의 원형 메뉴를 연다 (클릭해서 실행).
///   고른 파일이 없으면 실행 메뉴를 연다
/// - "ring:launcher": 실행 메뉴를 바로 연다
/// - 그 밖의 값: 그 id 의 확장을 고른 파일에 바로 실행
/// 파일을 끄는 도중에 누르는 키 (원형 메뉴 열기 / 세부 동작 펼치기). Hotkey 의 keyCode 만 쓴다
public enum DragKey {
    /// 수정키 keyCode → 표시 이름 (왼쪽·오른쪽 키는 왼쪽 것으로 맞춤)
    public static let modifiers: [UInt32: String] = [56: "⇧ Shift", 59: "⌃ Control", 58: "⌥ Option", 55: "⌘ Command", 63: "fn"]
    static let rightSide: [UInt32: UInt32] = [60: 56, 62: 59, 61: 58, 54: 55]

    public static func normalize(_ keyCode: UInt32) -> UInt32 { rightSide[keyCode] ?? keyCode }
    public static func isModifier(_ keyCode: UInt32) -> Bool { modifiers[normalize(keyCode)] != nil }
    public static let shift = Hotkey(keyCode: 56, modifiers: 0, label: "⇧ Shift")
}

extension Hotkey {
    /// 원형 메뉴 가운데처럼 좁은 곳에 쓰는 짧은 이름 ("⇧ Shift" → "⇧")
    public var shortLabel: String { label.split(separator: " ").first.map(String.init) ?? label }
}

public enum HotkeyAction: Equatable, Sendable {
    case ring(RingKey)
    case run(String)

    public init(_ raw: String) {
        if raw.hasPrefix("ring:"), let k = RingKey(rawValue: String(raw.dropFirst(5))) { self = .ring(k) }
        else { self = .run(raw) }
    }

    public var raw: String {
        switch self {
        case .ring(let k): return "ring:\(k.rawValue)"
        case .run(let id): return id
        }
    }
}

/// 사용자 설정: 키마다 원형 메뉴 칸에 무엇을 넣을지 (칸 값은 SlotItem.raw)
public struct Config: Codable, Equatable, Sendable {
    /// 원형 메뉴 칸 수: 처음 4칸, 설정에서 8칸까지 늘릴 수 있다
    public static let minSlots = 4
    public static let maxSlots = 8

    /// 키 → 칸별 SlotItem.raw (빈 칸은 ""). 배열 길이가 곧 칸 수
    public var rings: [RingKey: [String]]
    /// 확장별 사용자 옵션 (manifest 기본값을 덮어씀)
    public var options: [String: [String: JSONValue]]
    /// 확장 목록(index.json) 주소. https:// 또는 file://
    public var registryURL: String
    /// 전역 단축키: HotkeyAction.raw → 키. Finder에서 고른 파일(없으면 클립보드)에 적용
    public var hotkeys: [String: Hotkey]
    /// 파일을 끌면서 누르면 원형 메뉴가 열리는 키 (nil: 끌어서 열지 않음)
    public var dragKey: Hotkey? = DragKey.shift
    /// 원형 메뉴가 떠 있을 때 누르면 올려 둔 칸의 세부 동작을 펼치는 키 (nil: 펼치지 않음)
    public var expandKey: Hotkey? = DragKey.shift
    /// 확장별로 사용자가 바꾼 받는 확장자 (없으면 manifest 의 accepts)
    public var accepts: [String: [String]]
    /// 유리 불투명도: 0 투명(뒤가 잘 비침) ~ 1 불투명에 가깝게. 원형 메뉴·설정·결과 창 유리에 쓴다
    public var glassTint: Double

    public static let defaultGlassTint = 0.5
    /// 투명도 슬라이더 자석: 기본값에서 이 거리 안이면 기본값에 붙인다
    public static let glassTintSnap = 0.03

    public static func snapGlassTint(_ v: Double) -> Double {
        let v = min(max(v, 0), 1)
        return abs(v - defaultGlassTint) < glassTintSnap ? defaultGlassTint : v
    }

    /// 처음 설정: ⌥ 를 빠르게 두 번 누르면 ⇧ 원형 메뉴, ⌥⌘O 로 이미지 OCR
    public static let defaultHotkeys: [String: Hotkey] = [
        "ring:shift": Hotkey(keyCode: Hotkey.doubleTap, modifiers: 0x800, label: "⌥ 두 번"),
        "image-ocr": Hotkey(keyCode: 31, modifiers: 0x100 | 0x800, label: "⌥⌘O"),
    ]

    public static let defaultRegistry =
        "https://kiju7.github.io/dragon/index.json"

    public init(rings: [RingKey: [String]] = [:], options: [String: [String: JSONValue]] = [:],
                registryURL: String = Config.defaultRegistry,
                hotkeys: [String: Hotkey] = Config.defaultHotkeys, accepts: [String: [String]] = [:],
                glassTint: Double = Config.defaultGlassTint) {
        self.rings = rings
        self.options = options
        self.registryURL = registryURL
        self.hotkeys = hotkeys
        self.accepts = accepts
        self.glassTint = glassTint
    }

    /// 사용자가 바꾼 받는 확장자를 적용한 확장
    public func effective(_ ext: InstalledExtension) -> InstalledExtension {
        guard let a = accepts[ext.id] else { return ext }
        var m = ext.manifest
        m.accepts = a
        return InstalledExtension(manifest: m, directory: ext.directory)
    }

    /// 받는 확장자 정리: 소문자, 점·공백 제거, 중복 제거 (순서 유지)
    public static func normalizeAccepts(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public func items(for key: RingKey) -> [SlotItem] { slots(for: key).map(SlotItem.init) }

    /// 실행 메뉴에 실행할 것이 하나라도 있는지
    public var hasLauncher: Bool { items(for: .launcher).contains { $0.runsWithoutFiles } }

    public func slots(for key: RingKey) -> [String] {
        let s = Array((rings[key] ?? []).prefix(Self.maxSlots))
        return s + Array(repeating: "", count: max(0, Self.minSlots - s.count))
    }

    /// 맨 끝에 빈 칸 하나 추가 (8칸까지)
    @discardableResult
    public mutating func addSlot(_ key: RingKey) -> Bool {
        var s = slots(for: key)
        guard s.count < Self.maxSlots else { return false }
        s.append("")
        rings[key] = s
        return true
    }

    /// 칸 하나 없애기 (4칸 밑으로는 안 줄어듦). 그 칸의 확장은 메뉴에서만 빠진다
    @discardableResult
    public mutating func removeSlot(_ key: RingKey, at i: Int) -> Bool {
        var s = slots(for: key)
        guard s.count > Self.minSlots, s.indices.contains(i) else { return false }
        s.remove(at: i)
        rings[key] = s
        return true
    }

    public mutating func set(_ key: RingKey, slot: Int, to id: String) {
        var s = slots(for: key)
        guard s.indices.contains(slot) else { return }
        s[slot] = id
        rings[key] = s
    }

    /// 두 칸의 내용을 맞바꾼다 (설정 화면에서 칸을 끌어 옮길 때)
    public mutating func swap(_ key: RingKey, _ a: Int, _ b: Int) {
        var s = slots(for: key)
        guard s.indices.contains(a), s.indices.contains(b), a != b else { return }
        s.swapAt(a, b)
        rings[key] = s
    }

    /// 처음 실행 시: 설치된 확장을 Shift 메뉴에 차례로 넣어 둔다 (4칸부터, 확장이 더 많으면 8칸까지)
    public static func makeDefault(installed: [InstalledExtension]) -> Config {
        var c = Config()
        c.rings[.shift] = installed.prefix(maxSlots).map(\.id)
        c.rings[.shift] = c.slots(for: .shift)
        return c
    }

    public static func load() -> Config {
        guard let data = try? Data(contentsOf: Paths.config),
              let c = try? JSONDecoder().decode(Config.self, from: data)
        else {
            let c = makeDefault(installed: Library.installed())
            try? c.save()
            return c
        }
        return c
    }

    public func save() throws {
        try FileManager.default.createDirectory(at: Paths.root, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(self).write(to: Paths.config, options: .atomic)
    }

    public func userOptions(for id: String) -> [String: Any] {
        (options[id] ?? [:]).mapValues(\.any)
    }

    // [RingKey: …] 를 JSON 객체로 저장하기 위한 코딩
    enum CodingKeys: String, CodingKey { case rings, options, registryURL, hotkeys, accepts, glassTint, dragKey, expandKey }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decodeIfPresent([String: [String]].self, forKey: .rings) ?? [:]
        rings = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in RingKey(rawValue: k).map { ($0, v) } })
        options = try c.decodeIfPresent([String: [String: JSONValue]].self, forKey: .options) ?? [:]
        registryURL = try c.decodeIfPresent(String.self, forKey: .registryURL) ?? Self.defaultRegistry
        // 단축키 항목이 없던 예전 설정 파일은 기본 단축키로 시작
        hotkeys = try c.decodeIfPresent([String: Hotkey].self, forKey: .hotkeys) ?? Self.defaultHotkeys
        // 예전의 "실행 메뉴 열기" 단축키는 "원형 메뉴 열기" 하나로 합쳤다 (파일을 안 골랐으면 실행 메뉴가 열림)
        if let old = hotkeys.removeValue(forKey: "ring:launcher"), hotkeys["ring:shift"] == nil {
            hotkeys["ring:shift"] = old
        }
        // 항목이 없으면 기본 ⇧, null 이면 사용자가 지운 것
        dragKey = c.contains(.dragKey) ? (try? c.decode(Hotkey?.self, forKey: .dragKey)) ?? nil : DragKey.shift
        expandKey = c.contains(.expandKey) ? (try? c.decode(Hotkey?.self, forKey: .expandKey)) ?? nil : DragKey.shift
        accepts = try c.decodeIfPresent([String: [String]].self, forKey: .accepts) ?? [:]
        glassTint = min(1, max(0, try c.decodeIfPresent(Double.self, forKey: .glassTint) ?? Self.defaultGlassTint))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Dictionary(uniqueKeysWithValues: rings.map { ($0.key.rawValue, $0.value) }), forKey: .rings)
        try c.encode(options, forKey: .options)
        try c.encode(registryURL, forKey: .registryURL)
        try c.encode(hotkeys, forKey: .hotkeys)
        if !accepts.isEmpty { try c.encode(accepts, forKey: .accepts) }
        if glassTint != Self.defaultGlassTint { try c.encode(glassTint, forKey: .glassTint) }
        if dragKey != DragKey.shift { try c.encode(dragKey, forKey: .dragKey) }
        if expandKey != DragKey.shift { try c.encode(expandKey, forKey: .expandKey) }
    }

    /// 이 키 조합을 이미 쓰는 동작 (자기 자신 제외)
    public func hotkeyOwner(of key: Hotkey, except action: String) -> String? {
        hotkeys.first { $0.key != action && $0.value.keyCode == key.keyCode && $0.value.modifiers == key.modifiers }?.key
    }
}
