import AppKit
import Carbon
import DragOnCore

/// 전역 단축키 등록 (Carbon RegisterEventHotKey: 손쉬운 사용 권한이 필요 없음)
final class HotkeyCenter {
    /// 단축키가 눌렸을 때 (HotkeyAction.raw 값)
    var onFire: ((String) -> Void)?

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: String] = [:]
    private var handler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return noErr }
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
            if let action = center.actions[hk.id] {
                DispatchQueue.main.async { center.onFire?(action) }
            }
            return noErr
        }, 1, &spec, me, &handler)
    }

    private let taps = ModifierTap()

    /// 단축키를 모두 다시 등록한다. 등록하지 못한 것(다른 앱이 이미 씀)의 이름을 돌려준다
    @discardableResult
    func update(_ map: [String: Hotkey]) -> [String] {
        clear()
        // 수정키만 쓰는 단축키(⌥⌘ 등)는 따로 감시한다
        taps.onFire = { [weak self] action in self?.onFire?(action) }
        taps.watch(map.filter { $0.value.isModifierOnly })
        var failed: [String] = []
        for (i, (action, key)) in map.filter({ !$0.value.isModifierOnly }).sorted(by: { $0.key < $1.key }).enumerated() {
            let id = UInt32(i + 1)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(key.keyCode, key.modifiers,
                                             EventHotKeyID(signature: OSType(0x594E_4750), id: id),  // 'YNGP'
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                actions[id] = action
            } else {
                failed.append(key.label)
            }
        }
        return failed
    }

    func clear() {
        taps.watch([:])
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = [:]
    }

    // MARK: 키 이름

    /// 수정키 플래그 → Carbon 값과 이름 (예: ⌥⌘)
    static func carbon(_ f: NSEvent.ModifierFlags) -> (UInt32, String) {
        var mods: UInt32 = 0, label = ""
        if f.contains(.control) { mods |= UInt32(controlKey); label += "⌃" }
        if f.contains(.option) { mods |= UInt32(optionKey); label += "⌥" }
        if f.contains(.shift) { mods |= UInt32(shiftKey); label += "⇧" }
        if f.contains(.command) { mods |= UInt32(cmdKey); label += "⌘" }
        return (mods, label)
    }

    static func flags(fromCarbon m: UInt32) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if m & UInt32(controlKey) != 0 { f.insert(.control) }
        if m & UInt32(optionKey) != 0 { f.insert(.option) }
        if m & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if m & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }

    /// NSEvent → Hotkey. 수정키(⌘⌃⌥ 중 하나)가 없으면 nil (F키는 수정키 없이도 허용)
    static func hotkey(from e: NSEvent) -> Hotkey? {
        let f = e.modifierFlags.intersection([.command, .shift, .option, .control])
        let isFunctionKey = functionKeys[e.keyCode] != nil
        guard isFunctionKey || !f.intersection([.command, .option, .control]).isEmpty else { return nil }
        var mods: UInt32 = 0
        if f.contains(.command) { mods |= UInt32(cmdKey) }
        if f.contains(.shift) { mods |= UInt32(shiftKey) }
        if f.contains(.option) { mods |= UInt32(optionKey) }
        if f.contains(.control) { mods |= UInt32(controlKey) }
        var label = ""
        if f.contains(.control) { label += "⌃" }
        if f.contains(.option) { label += "⌥" }
        if f.contains(.shift) { label += "⇧" }
        if f.contains(.command) { label += "⌘" }
        label += keyName(e)
        return Hotkey(keyCode: UInt32(e.keyCode), modifiers: mods, label: label)
    }

    private static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
    private static let namedKeys: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 53: "⎋", 123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    private static func keyName(_ e: NSEvent) -> String {
        if let n = functionKeys[e.keyCode] ?? namedKeys[e.keyCode] { return n }
        // 한글 입력 상태에서도 영문 글자로 보이도록 키 위치 기준 이름을 쓴다
        if let s = latinName(keyCode: e.keyCode) { return s }
        return (e.charactersIgnoringModifiers ?? "?").uppercased()
    }

    private static func latinName(keyCode: UInt16) -> String? {
        let map: [UInt16: String] = [
            0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K",
            37: "L", 46: "M", 45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U",
            9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z", 29: "0", 18: "1", 19: "2", 20: "3", 21: "4",
            23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 27: "-", 24: "=", 33: "[", 30: "]",
            41: ";", 39: "'", 43: ",", 47: ".", 44: "/", 42: "\\", 50: "`",
        ]
        return map[keyCode]
    }
}

/// 수정키만 쓰는 단축키.
/// - 함께 눌렀다 떼기: ⌥⌘ 처럼 두 개 이상을 같이 눌렀다 뗌
/// - 두 번 누르기: ⌥ 하나를 빠르게 두 번 눌렀다 뗌
///
/// 전역 키 감시(손쉬운 사용 권한) 없이, 수정키 상태를 1/60초마다 확인한다.
/// 다른 단축키(⌥⌘O 등)나 ⌥+클릭과 헷갈리지 않도록 "짧게 눌렀다 떼고, 그 사이 다른 키·클릭이 없었을 때"만 센다.
/// (다른 키·클릭이 있었는지는 macOS 의 키/클릭 횟수 카운터로 확인 — 권한이 필요 없음)
final class ModifierTap {
    var onFire: ((String) -> Void)?

    private struct Target { let flags: NSEvent.ModifierFlags; let action: String; let double: Bool }
    private var targets: [Target] = []
    private var timer: Timer?
    private var armed: (flags: NSEvent.ModifierFlags, start: Date, keys: UInt32, clicks: UInt32)?
    /// 두 번 누르기: 앞서 깔끔하게 한 번 눌렀다 뗀 기록
    private var lastTap: (flags: NSEvent.ModifierFlags, at: Date, keys: UInt32, clicks: UInt32)?

    /// 두 번 누르기에서 첫 번째와 두 번째 사이 최대 간격
    static let doubleInterval: TimeInterval = 0.4

    func watch(_ map: [String: Hotkey]) {
        targets = map.compactMap { action, key in
            let f = HotkeyCenter.flags(fromCarbon: key.modifiers)
            if key.isDoubleTap { return f.isEmpty ? nil : Target(flags: f, action: action, double: true) }
            // 수정키 하나만 눌렀다 떼기는 너무 자주 일어나서 받지 않음
            return f.rawValue.nonzeroBitCount >= 2 ? Target(flags: f, action: action, double: false) : nil
        }
        armed = nil; lastTap = nil
        if targets.isEmpty {
            timer?.invalidate(); timer = nil
        } else if timer == nil {
            let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private static func count(_ type: CGEventType) -> UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: type)
    }
    private static var keyCount: UInt32 { count(.keyDown) }
    private static var clickCount: UInt32 { count(.leftMouseDown) &+ count(.rightMouseDown) &+ count(.otherMouseDown) }

    private func tick() {
        let f = NSEvent.modifierFlags.intersection([.command, .option, .control, .shift])
        let mouseDown = NSEvent.pressedMouseButtons != 0

        if let a = armed {
            if f.isEmpty {
                armed = nil
                let keys = Self.keyCount, clicks = Self.clickCount
                guard keys == a.keys, clicks == a.clicks else { lastTap = nil; return }
                let now = Date()
                // 함께 눌렀다 떼기: 1초 안에 뗐으면 바로 실행
                if now.timeIntervalSince(a.start) < 1.0,
                   let t = targets.first(where: { !$0.double && $0.flags == a.flags }) {
                    lastTap = nil
                    onFire?(t.action)
                    return
                }
                // 두 번 누르기: 짧게 뗀 것만 한 번으로 센다
                guard now.timeIntervalSince(a.start) < Self.doubleInterval,
                      let t = targets.first(where: { $0.double && $0.flags == a.flags }) else { lastTap = nil; return }
                if let l = lastTap, l.flags == a.flags, now.timeIntervalSince(l.at) < Self.doubleInterval * 2,
                   l.keys == keys, l.clicks == clicks {
                    lastTap = nil
                    onFire?(t.action)
                } else {
                    lastTap = (a.flags, now, keys, clicks)
                }
            } else if mouseDown {
                armed = nil; lastTap = nil  // ⌥+클릭·끌기: 취소
            } else {
                armed?.flags.formUnion(f)  // ⌥ 다음 ⌘ 처럼 차례로 눌러도 한 조합으로 본다
            }
            return
        }
        guard !f.isEmpty, !mouseDown else { return }
        armed = (f, Date(), Self.keyCount, Self.clickCount)
    }
}

/// 단축키를 눌렀을 때 처리할 파일 찾기
enum Selection {
    /// 1) Finder가 맨 앞이면 Finder에서 고른 파일
    /// 2) 클립보드에 복사된 파일
    /// 3) 클립보드의 이미지(스크린샷 등) → 임시 PNG 파일
    static func current() throws -> [URL] {
        let files = try finder()
        return files.isEmpty ? clipboard() : files
    }

    /// Finder에 고른 파일을 묻지 못했을 때 (대개 "Finder 제어" 허용이 꺼져 있음)
    struct FinderError: Error {
        let code: Int
        var message: String {
            code == -1743
                ? "Finder에서 고른 파일을 읽을 권한이 없어요. 시스템 설정 → 개인정보 보호 및 보안 → 자동화 → DragOn 에서 Finder 를 켜 주세요"
                : "Finder에서 고른 파일을 읽지 못했어요 (오류 \(code))"
        }
    }

    /// Finder가 맨 앞일 때 Finder에서 고른 파일
    static func finder() throws -> [URL] {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else { return [] }
        return try finderSelection()
    }

    /// 클립보드에 복사된 파일, 없으면 클립보드 이미지(임시 PNG)
    static func clipboard() -> [URL] {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return urls
        }
        if let image = NSImage(pasteboard: pb), let png = pngData(image) {
            let dir = clipboardDir
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            cleanClipboardImages(keep: 10)
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmmss"
            let url = dir.appendingPathComponent("클립보드 이미지 \(f.string(from: Date())).png")
            if (try? png.write(to: url)) != nil { return [url] }
        }
        return []
    }

    /// 클립보드 이미지를 잠시 두는 곳 (OCR 등에 넘기려고 파일로 저장)
    static let clipboardDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("dragon-clipboard", isDirectory: true)

    /// 클립보드 이미지가 쌓이지 않게: 하루 지난 것과, 최근 keep 개를 넘는 것을 지운다
    static func cleanClipboardImages(keep: Int = 10) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: clipboardDir, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        let dayAgo = Date().addingTimeInterval(-86_400)
        for (i, (url, date)) in dated.enumerated() where i >= keep || date < dayAgo {
            try? fm.removeItem(at: url)
        }
    }

    /// Finder에 고른 파일을 묻는다 (처음 한 번 macOS가 "Finder 제어" 허용을 묻는다)
    private static func finderSelection() throws -> [URL] {
        let src = """
        tell application "Finder"
          set out to ""
          repeat with f in (get selection as alias list)
            set out to out & POSIX path of f & linefeed
          end repeat
          return out
        end tell
        """
        var err: NSDictionary?
        guard let r = NSAppleScript(source: src)?.executeAndReturnError(&err).stringValue else {
            if let code = err?[NSAppleScript.errorNumber] as? Int { throw FinderError(code: code) }
            return []
        }
        return r.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
    }

    private static func pngData(_ image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
