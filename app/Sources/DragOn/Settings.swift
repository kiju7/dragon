import AppKit
import ServiceManagement
import SwiftUI
import DragOnCore

final class SettingsModel: ObservableObject {
    @Published var config: Config
    @Published var installed: [InstalledExtension] = []
    @Published var key: RingKey = .shift
    @Published var status = ""
    @Published var busy = false
    /// macOS 단축어 이름 목록 (실행 메뉴 편집 때 불러옴)
    @Published var shortcuts: [String] = []
    /// 확장 스토어 (공식 목록 + GitHub)
    private(set) var store: StoreModel!

    /// 설정이 바뀌면 앱에 알린다
    var onChange: ((Config) -> Void)?
    /// 단축키 입력을 기다리는 중인지 (그동안 앱은 전역 단축키를 끈다)
    var onRecording: ((Bool) -> Void)?
    @Published var recording: String?
    /// 단축키 입력 중 지금 누르고 있는 키 (크게 보여줌)
    @Published var live = ""
    /// 방금 지정한 단축키 (잠깐 크게 보여주고 사라짐)
    @Published var justSet: (action: String, label: String)?
    private var statusClear: DispatchWorkItem?

    /// 잠깐 보여주는 안내 (3초 뒤 지움)
    func flash(_ text: String) {
        status = text
        statusClear?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.status = "" }
        statusClear = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    /// 단축키 대상 이름 (크게 보여줄 때 위에 적음)
    func actionTitle(_ action: String) -> String {
        if action == Self.dragOpen { return "끌면서 메뉴 열기" }
        if action == Self.dragExpand { return "세부 동작 실행" }
        return action.hasPrefix("ring:") ? "원형 메뉴 열기" : (ext(action)?.manifest.name ?? action)
    }

    private var monitor: Any?

    /// 단축키 입력 받기 시작. 글자 키 조합, 수정키 두 개 함께 눌렀다 떼기, 수정키 하나 빠르게 두 번 누르기
    /// 파일을 끄는 도중에 누르는 키 (단축키 목록에 함께 보이지만 config.dragKey / expandKey 에 저장)
    static let dragOpen = "drag:open", dragExpand = "drag:expand"

    /// 동작에 정해진 키
    func key(for action: String) -> Hotkey? {
        switch action {
        case Self.dragOpen: return config.dragKey
        case Self.dragExpand: return config.expandKey
        default: return config.hotkeys[action]
        }
    }

    func startRecording(_ action: String) {
        stopRecording()
        recording = action
        live = ""
        justSet = nil
        onRecording?(true)
        status = ""
        if action.hasPrefix("drag:") { recordDragKey(action); return }
        var held: NSEvent.ModifierFlags = []
        var typed = false
        var lastSingle: (flags: NSEvent.ModifierFlags, at: Date)?
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            guard let self else { return e }
            if e.type == .flagsChanged {
                let f = e.modifierFlags.intersection([.command, .option, .control, .shift])
                self.live = f.isEmpty ? "" : HotkeyCenter.carbon(f).1
                if f.isEmpty {
                    if !typed, held.rawValue.nonzeroBitCount >= 2 {
                        let (mods, label) = HotkeyCenter.carbon(held)
                        self.finishRecording(action, Hotkey(keyCode: Hotkey.modifierOnly, modifiers: mods, label: label))
                    } else if !typed, held.rawValue.nonzeroBitCount == 1 {
                        if let l = lastSingle, l.flags == held,
                           Date().timeIntervalSince(l.at) < ModifierTap.doubleInterval * 2 {
                            let (mods, label) = HotkeyCenter.carbon(held)
                            self.finishRecording(action, Hotkey(keyCode: Hotkey.doubleTap, modifiers: mods, label: "\(label) 두 번"))
                        } else {
                            lastSingle = (held, Date())
                            self.live = HotkeyCenter.carbon(held).1 + " …한 번 더"
                        }
                    } else {
                        lastSingle = nil
                    }
                    held = []; typed = false
                } else {
                    held.formUnion(f)
                }
                return e
            }
            typed = true
            if e.keyCode == 53 { self.stopRecording(); return nil }  // Esc
            guard let key = HotkeyCenter.hotkey(from: e) else {
                self.live = "⌘ ⌃ ⌥ 와 함께 눌러 주세요"
                return nil
            }
            self.finishRecording(action, key)
            return nil
        }
    }

    /// 끌 때 쓰는 키: 수정키 하나 또는 아무 키 하나 (Esc 는 취소)
    private func recordDragKey(_ action: String) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            guard let self else { return e }
            let code = DragKey.normalize(UInt32(e.keyCode))
            if e.type == .flagsChanged {
                // 수정키를 누른 순간 (뗄 때도 이 이벤트가 오므로 눌린 상태인지 본다)
                if let name = DragKey.modifiers[code], let f = DragKey.flag(code), e.modifierFlags.contains(f) {
                    self.finishRecording(action, Hotkey(keyCode: code, modifiers: 0, label: name))
                }
                return e
            }
            if e.keyCode == 53 { self.stopRecording(); return nil }  // Esc
            self.finishRecording(action, Hotkey(keyCode: code, modifiers: 0, label: HotkeyCenter.keyName(e)))
            return nil
        }
    }

    private func finishRecording(_ action: String, _ key: Hotkey) {
        setHotkey(action, key)
        stopRecording()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { justSet = (action, key.label) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            withAnimation(.easeOut(duration: 0.2)) { if self?.justSet?.label == key.label { self?.justSet = nil } }
        }
    }

    func stopRecording() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        live = ""
        if recording != nil {
            withAnimation(.easeOut(duration: 0.15)) { recording = nil }
            onRecording?(false)
        }
    }

    /// 확장 옵션 값 (사용자가 바꿨으면 그 값, 아니면 manifest 기본값)
    func option(_ ext: InstalledExtension, _ key: String) -> JSONValue? {
        config.options[ext.id]?[key] ?? ext.manifest.defaultOption(key)
    }

    /// 옵션 바꾸기. 기본값과 같으면 사용자 값에서 뺀다
    func setOption(_ ext: InstalledExtension, _ key: String, _ value: JSONValue) {
        var o = config.options[ext.id] ?? [:]
        o[key] = value == ext.manifest.defaultOption(key) ? nil : value
        config.options[ext.id] = o.isEmpty ? nil : o
        save()
    }

    /// 원형 메뉴의 기본 칸(세부 동작을 고르지 않았을 때) 이 쓸 동작. "" 이면 확장의 기본
    func setDefaultAction(_ ext: InstalledExtension, _ id: String) {
        var o = config.options[ext.id] ?? [:]
        o["action"] = id.isEmpty ? nil : .string(id)
        config.options[ext.id] = o.isEmpty ? nil : o
        save()
    }

    /// 확장이 받는 확장자 (사용자가 바꿨으면 그 값)
    func accepts(for ext: InstalledExtension) -> [String] {
        config.accepts[ext.id] ?? ext.manifest.accepts
    }

    /// 받는 확장자 바꾸기. nil 이거나 기본값과 같으면 기본값으로 되돌린다
    func setAccepts(_ ext: InstalledExtension, _ items: [String]?) {
        let list = items.map(Config.normalizeAccepts)
        config.accepts[ext.id] = (list == nil || list == ext.manifest.accepts) ? nil : list
        save()
    }

    func setHotkey(_ action: String, _ key: Hotkey?) {
        if action == Self.dragOpen || action == Self.dragExpand {
            if action == Self.dragOpen { config.dragKey = key } else { config.expandKey = key }
            save()
            if key == nil { flash("\(actionTitle(action)) 키를 지웠습니다") }
            return
        }
        if let key, let owner = config.hotkeyOwner(of: key, except: action) {
            config.hotkeys[owner] = nil  // 같은 키를 쓰던 다른 동작에서 뺀다
        }
        config.hotkeys[action] = key
        save()
        if key == nil { flash("\(actionTitle(action)) 단축키를 지웠습니다") }
    }

    init(config: Config) {
        self.config = config
        reloadInstalled()
        store = StoreModel(settings: self)
    }

    func reloadInstalled() { installed = Library.installed() }

    func ext(_ id: String) -> InstalledExtension? { installed.first { $0.id == id } }

    func assign(_ slot: Int, _ id: String) {
        config.set(key, slot: slot, to: id)
        save()
    }

    func addSlot() { if config.addSlot(key) { save() } }

    /// 칸 줄이기: at 이 없으면 뒤에서부터 빈 칸을, 빈 칸이 없으면 마지막 칸을 없앤다
    func removeSlot(at i: Int? = nil) {
        let s = config.slots(for: key)
        let target = i ?? s.lastIndex(of: "") ?? s.count - 1
        if config.removeSlot(key, at: target) { save() }
    }

    /// 끌어 놓기 처리. payload: "slot:<번호>" (다른 칸에서 옴) 또는 "item:<SlotItem.raw>" (목록에서 옴)
    /// to 가 nil 이면 가운데에 놓은 것 = 그 칸 비우기
    @discardableResult
    func drop(_ payload: String, to slot: Int?) -> Bool {
        if payload.hasPrefix("slot:"), let from = Int(payload.dropFirst(5)) {
            if let slot { config.swap(key, from, slot) } else { config.set(key, slot: from, to: "") }
        } else if payload.hasPrefix("item:"), let slot {
            let id = String(payload.dropFirst(5))
            // 같은 메뉴에 이미 있으면 그 칸과 자리를 바꾼다 (같은 것이 두 칸에 생기지 않게)
            if let old = config.slots(for: key).firstIndex(of: id) { config.swap(key, old, slot) }
            else { config.set(key, slot: slot, to: id) }
        } else {
            return false
        }
        save()
        return true
    }

    /// 빈 칸 (to 가 있으면 그 칸, 없으면 첫 빈 칸. 빈 칸이 없으면 칸을 하나 늘림)
    private func freeSlot(_ to: Int?) -> Int? {
        if let to { return to }
        if let i = config.slots(for: key).firstIndex(of: "") { return i }
        return config.addSlot(key) ? config.slots(for: key).count - 1 : nil
    }

    /// 칸에 넣기 (to 가 없으면 빈 칸에). 자리가 없으면 안내
    func place(_ item: SlotItem, at to: Int? = nil) {
        guard let i = freeSlot(to) else { flash("빈 칸이 없습니다 (최대 \(Config.maxSlots)칸)"); return }
        drop("item:" + item.raw, to: i)
    }

    /// 앱 고르기 창을 띄워 칸에 넣는다
    func pickApp(into slot: Int? = nil) {
        let panel = NSOpenPanel()
        panel.title = key == .launcher ? "실행 메뉴에 넣을 앱" : "파일을 열 앱"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = slot == nil
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { place(.app(url.path), at: slot) }
    }

    func loadShortcuts() {
        DispatchQueue.global(qos: .userInitiated).async {
            let list = Shortcuts.list()
            DispatchQueue.main.async { self.shortcuts = list }
        }
    }

    func save() {
        do { try config.save(); onChange?(config) } catch { status = "저장 실패: \(error)" }
    }

    /// 스크립트 확장은 설치 전에 무엇을 하는지 보여주고 동의를 받는다
    @MainActor
    func confirmInstall(_ m: Manifest, unverified: String? = nil) -> Bool {
        var items = m.consentItems
        if let unverified { items.insert("공식 확장이 아닙니다. 출처: \(unverified)", at: 0) }
        guard !items.isEmpty else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "\(m.name) 설치"
        alert.informativeText = items.map { "• " + $0 }.joined(separator: "\n")
            + "\n\n만든 사람: \(m.author)"
        alert.addButton(withTitle: "설치")
        alert.addButton(withTitle: "취소")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func uninstall(_ id: String) {
        try? Library.uninstall(id)
        config.accepts[id] = nil
        config.hotkeys[id] = nil
        for k in RingKey.allCases {
            for (i, s) in config.slots(for: k).enumerated() where s == id { config.set(k, slot: i, to: "") }
        }
        reloadInstalled()
        save()
    }
}

/// 설정 창. 위쪽 가운데에 탭(아이콘 + 이름), 아래는 유리 위의 카드 한 장
struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @State private var tab: Tab = Tab(rawValue: ProcessInfo.processInfo.environment["DRAGON_DEMO_TAB"] ?? "") ?? .ring

    enum Tab: String, CaseIterable {
        case ring = "원형 메뉴", hotkey = "단축키", access = "권한", store = "확장 둘러보기"
        var icon: String {
            switch self {
            case .ring: return "circle.circle"
            case .hotkey: return "command"
            case .access: return "lock.shield"
            case .store: return "square.grid.2x2"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 제목 막대 자리 (끌어서 창 이동): 가운데에 탭
            ZStack {
                WindowDragArea()
                GlassGroup(spacing: 6) {
                    HStack(spacing: 4) {
                        ForEach(Tab.allCases, id: \.self) { t in tabButton(t) }
                    }
                    .padding(4)
                    .glassCapsule()
                }
                // 오른쪽 끝: 앱 버전 / 업데이트
                AppVersionBadge()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 22)
            }
            .frame(height: 64)
            .padding(.top, 6)

            Group {
                switch tab {
                case .ring: RingEditor(model: model)
                case .hotkey: HotkeyEditor(model: model)
                case .access: AccessView()
                case .store: StoreView(model: model)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.10)))
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
        // 탭 막대는 항상 맨 위에 (내용이 창보다 커도 위로 밀려 올라가지 않게)
        .frame(minWidth: 760, maxWidth: .infinity, minHeight: 650, maxHeight: .infinity, alignment: .top)
        .overlay { HotkeyCapture(model: model) }
        .tint(Brand.color)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private func tabButton(_ t: Tab) -> some View {
        let on = tab == t
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { tab = t }
        } label: {
            SteadyLabel(title: t.rawValue, icon: t.icon, size: 12.5, on: on)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.75))
                .background(Capsule().fill(on ? Brand.color : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }
}

/// 고르면 굵어지는 탭 글자. 폭은 항상 굵은 글자 기준이라 골라도 옆 탭이 밀리지 않는다
struct SteadyLabel: View {
    let title: String
    let icon: String
    let size: CGFloat
    let on: Bool

    var body: some View {
        ZStack {
            Label(title, systemImage: icon).font(.system(size: size, weight: .semibold)).hidden()
            Label(title, systemImage: icon).font(.system(size: size, weight: on ? .semibold : .medium))
        }
    }
}

/// 빈 제목 막대 자리를 끌어서 창을 옮기고, 두 번 누르면 확대/축소
private struct WindowDragArea: NSViewRepresentable {
    final class V: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with e: NSEvent) {
            if e.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: e) }
        }
    }
    func makeNSView(context: Context) -> NSView { V() }
    func updateNSView(_ v: NSView, context: Context) {}
}

/// 원형 메뉴 설정. 칸 클릭: (찬 칸) 단축키 설정·비우기 / (빈 칸) 확장·앱·단축어 고르기.
/// 칸끼리 끌어서 자리 바꾸기, 오른쪽 목록에서 칸으로 끌어 넣기, 가운데에 놓으면 비우기.
/// 가운데를 누르면 원형 메뉴를 여는 단축키를 바꾼다.
///
/// 끌기는 시스템 끌어 놓기 대신 이 화면 안에서 직접 처리한다 (놓는 즉시 반영하고 애니메이션을 직접 제어하려고)
struct RingEditor: View {
    @ObservedObject var model: SettingsModel
    @State private var drag: Drag?
    @State private var ringFrame: CGRect = .zero
    @State private var editing: String?  // 받는 확장자를 고치는 중인 확장 id
    /// 칸을 눌러 띄운 카드 (어느 칸인지)
    @State private var card: CardSlot? = ProcessInfo.processInfo.environment["DRAGON_DEMO_CARD"]
        .flatMap { Int($0) }.map { CardSlot(slot: $0) }
    /// 실행 메뉴의 '앱 추가…' 카드
    @State private var adding = false
    /// 카드·팝업이 닫힌 때. 팝업 밖을 누르면 팝업이 먼저 닫히는데, 그 클릭이 칸·목록에도 전해져
    /// 다른 팝업을 바로 여는 것을 막는다 (팝업이 열려 있을 때의 클릭은 닫기만 한다)
    @State private var closedAt = Date.distantPast
    private var justClosed: Bool { Date().timeIntervalSince(closedAt) < 0.35 }

    private var cardBinding: Binding<CardSlot?> {
        Binding(get: { card }, set: { if $0 == nil, card != nil { closedAt = Date() }; card = $0 })
    }
    private var addingBinding: Binding<Bool> {
        Binding(get: { adding }, set: { if !$0, adding { closedAt = Date() }; adding = $0 })
    }

    struct CardSlot: Identifiable { var slot: Int; var id: Int { slot } }

    struct Drag {
        /// item: 목록에서 끌어 온 칸 값 (SlotItem.raw)
        enum Source: Equatable { case slot(Int), item(String) }
        var source: Source
        var icon: String
        var name: String
        var location: CGPoint
        var target: Target?
    }
    enum Target: Equatable { case slot(Int), center }

    static let space = "ringEditor"
    /// 칸이 많으면(7~8칸) 글자 폭을 줄인다
    private var crowded: Bool { slots.count > 6 }
    /// 칸 안쪽·바깥쪽 반지름 (모양은 실제 원형 메뉴와 같은 RingGeometry)
    static let inner: CGFloat = 62
    static let outer: CGFloat = 186
    private static let side: CGFloat = 400
    private var slots: [String] { model.config.slots(for: model.key) }
    private var launcher: Bool { model.key == .launcher }
    /// 가운데를 눌러 바꾸는 단축키
    /// 원형 메뉴·실행 메뉴는 단축키 하나를 같이 쓴다 (파일을 골랐으면 원형 메뉴, 아니면 실행 메뉴)
    private var ringAction: String { "ring:shift" }

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(spacing: 14) {
                ringPicker
                Spacer(minLength: 0)
                ring
                HStack(spacing: 10) {
                    slotStepper
                    glassSlider
                }
                Spacer(minLength: 0)
            }
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)

            Group {
                if launcher { launcherList } else { extensionList }
            }
            .frame(width: 330)
        }
        .coordinateSpace(name: Self.space)
        .overlay(alignment: .topLeading) { dragChip }
        .onDisappear { model.stopRecording() }
        // 설치된 확장의 새 버전을 알아보려고 스토어 목록을 미리 읽는다
        .task { await model.store.loadOnce() }
    }

    // MARK: 원형

    /// 파일 메뉴 / 실행 메뉴 전환
    private var ringPicker: some View {
        HStack(spacing: 2) {
            ForEach([RingKey.shift, .launcher], id: \.self) { k in
                let on = model.key == k
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { model.key = k }
                    if k == .launcher, model.shortcuts.isEmpty { model.loadShortcuts() }
                } label: {
                    SteadyLabel(title: k == .launcher ? "실행 메뉴" : "파일 메뉴",
                                icon: k == .launcher ? "sparkles" : "doc.on.doc", size: 12, on: on)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .foregroundStyle(on ? Color.white : Color.white.opacity(0.7))
                        .background(Capsule().fill(on ? Brand.color : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .padding(3)
        .glassCapsule()
        .help(launcher ? "파일 없이 단축키로 여는 메뉴: 앱·단축어 실행" : "파일을 끌거나 고르고 여는 메뉴")
    }

    private var ring: some View {
        ZStack {
            ForEach(0..<slots.count, id: \.self) { i in
                slotView(i, slots[i])
            }
            center
        }
        .frame(width: Self.side, height: Self.side)
        // 칸을 누르면 그 칸 바깥쪽에 카드를 띄운다
        .popover(item: cardBinding, attachmentAnchor: .point(cardAnchor), arrowEdge: .trailing) { c in
            SlotCard(model: model, slot: c.slot, launcher: launcher) { cardBinding.wrappedValue = nil }
        }
        // Finder에서 앱(.app)을 칸에 끌어다 놓으면 그 칸에 넣는다
        .onDrop(of: [.fileURL], isTargeted: nil) { providers, location in
            let c = CGPoint(x: Self.side / 2, y: Self.side / 2)
            guard let i = RingGeometry.index(at: location, center: c, inner: Self.inner, outer: Self.outer, count: slots.count),
                  let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.pathExtension == "app" else { return }
                DispatchQueue.main.async {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { model.place(.app(url.path), at: i) }
                }
            }
            return true
        }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { ringFrame = g.frame(in: .named(Self.space)) }
                .onChange(of: g.frame(in: .named(Self.space))) { _, f in ringFrame = f }
        })
    }

    /// 칸 수 조절: − 4칸 +
    private var slotStepper: some View {
        let n = slots.count
        let spring = Animation.spring(response: 0.35, dampingFraction: 0.8)
        return HStack(spacing: 2) {
            Button { withAnimation(spring) { model.removeSlot() } } label: {
                Image(systemName: "minus").frame(width: 30, height: 26).contentShape(Rectangle())
            }
            .disabled(n <= Config.minSlots)
            Text("\(n)칸").font(.system(size: 12, weight: .semibold)).monospacedDigit().frame(width: 40)
            Button { withAnimation(spring) { model.addSlot() } } label: {
                Image(systemName: "plus").frame(width: 30, height: 26).contentShape(Rectangle())
            }
            .disabled(n >= Config.maxSlots)
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, 6).padding(.vertical, 2)
        .glassCapsule()
        .help("원형 메뉴 칸 수 (\(Config.minSlots)~\(Config.maxSlots)칸)")
    }

    /// 유리 투명도. 글자 없이 양 끝 아이콘 (왼쪽 투명, 오른쪽 불투명).
    /// 끄는 동안 이 창 유리와 원형 메뉴에 바로 반영하고, 손을 뗄 때 저장
    private var glassSlider: some View {
        let reduced = GlassTint.reducesTransparency
        let base = Config.defaultGlassTint
        let isDefault = abs(model.config.glassTint - base) < 0.001
        return HStack(spacing: 8) {
            Image(systemName: "circle.dashed")
            Slider(value: Binding(
                get: { model.config.glassTint },
                set: { v in
                    // 기본값 근처는 기본값에 붙인다 (붙는 순간 트랙패드 진동)
                    let snapped = Config.snapGlassTint(v)
                    if snapped == base, model.config.glassTint != base {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                    model.config.glassTint = snapped
                    GlassTint.value = snapped
                }
            ), in: 0...1) { editing in
                if !editing { model.save() }
            }
            .controlSize(.small)
            .frame(width: 130)
            // 기본값 눈금 (기본값 0.5 = 트랙 가운데)
            .overlay(alignment: .bottom) {
                Capsule().fill(Color.white.opacity(isDefault ? 0.25 : 0.55))
                    .frame(width: 1.5, height: 5)
                    .offset(x: CGFloat(base - 0.5) * 116, y: 3)
                    .allowsHitTesting(false)
            }
            .disabled(reduced)
            .accessibilityLabel("투명도")
            Image(systemName: "circle.fill")
        }
        // 되돌리기는 우클릭 메뉴로만 (버튼이 나타났다 사라지면 폭이 바뀌어 끄는 중에 슬라이더가 밀림)
        .contextMenu {
            Button("기본값으로 되돌리기", action: resetGlass).disabled(isDefault || reduced)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .glassCapsule()
        .help(reduced ? "투명도: 시스템 설정 > 손쉬운 사용 > 디스플레이의 '투명도 줄이기'가 켜져 있어 조절할 수 없어요"
                      : "투명도: 원형 메뉴와 창 유리가 얼마나 비쳐 보일지")
    }

    private func resetGlass() {
        withAnimation(.easeOut(duration: 0.2)) {
            model.config.glassTint = Config.defaultGlassTint
            GlassTint.value = Config.defaultGlassTint
        }
        model.save()
    }

    /// 카드가 붙을 자리: 누른 칸 가운데. 카드는 항상 오른쪽(설치된 확장 목록 쪽)으로 연다
    /// (창이 화면 왼쪽 끝에 있으면 왼쪽으로 연 카드가 잘리기 때문)
    private var cardAnchor: UnitPoint {
        guard let i = card?.slot else { return .center }
        let o = offset(i)
        return UnitPoint(x: 0.5 + o.width / Self.side, y: 0.5 + o.height / Self.side)
    }

    /// i 번째 칸 가운데 (원 중심 기준). lift 만큼 바깥으로
    private func offset(_ i: Int, lift: CGFloat = 0) -> CGSize {
        let r = (Self.inner + Self.outer) / 2 + lift
        let a = Double(i) / Double(slots.count) * 2 * .pi
        return CGSize(width: r * sin(a), height: -r * cos(a))
    }

    private var center: some View {
        let recording = model.recording == ringAction
        let hot = drag?.target == .center
        let shared = model.config.hotkeys[ringAction]?.label
        return VStack(spacing: 3) {
            if hot {
                Image(systemName: "tray.and.arrow.up").font(.system(size: 16))
                Text("놓으면 비우기").font(.system(size: 10, weight: .semibold))
            } else if recording {
                Text("키를 누르세요").font(.system(size: 11, weight: .semibold))
                Text("Esc 취소").font(.system(size: 9)).foregroundStyle(.secondary)
            } else if launcher {
                Text("실행 메뉴").font(.system(size: 10)).foregroundStyle(.secondary)
                Text(shared ?? "단축키 없음").font(.system(size: 12, weight: .semibold))
                if shared != nil {
                    Text("파일 안 골랐을 때").font(.system(size: 8.5)).foregroundStyle(.secondary)
                }
            } else {
                Text("원형 메뉴").font(.system(size: 10)).foregroundStyle(.secondary)
                Text(shared ?? "단축키 없음")
                    .font(.system(size: 12, weight: .semibold))
            }
        }
        .frame(width: (Self.inner - 7) * 2, height: (Self.inner - 7) * 2)
        .background(Circle().fill(hot || recording ? Brand.color.opacity(0.35) : Color.black.opacity(0.3)))
        .overlay(Circle().strokeBorder(hot || recording ? AnyShapeStyle(Brand.color) : AnyShapeStyle(Self.rim(hot: false)),
                                       lineWidth: hot || recording ? 2 : 1))
        .contentShape(Circle())
        .onTapGesture {
            guard !justClosed else { return }
            recording ? model.stopRecording() : model.startRecording(ringAction)
        }
        .help("메뉴를 여는 단축키 바꾸기 (파일을 골랐으면 원형 메뉴, 아니면 실행 메뉴가 열림)")
        .animation(.easeOut(duration: 0.15), value: hot)
    }

    /// 유리 가장자리: 위는 밝게, 아래는 옅게 (실제 원형 메뉴와 같게)
    static func rim(hot: Bool) -> LinearGradient {
        LinearGradient(colors: [.white.opacity(hot ? 0.55 : 0.2), .white.opacity(hot ? 0.2 : 0.04)],
                       startPoint: .top, endPoint: .bottom)
    }

    private func slotView(_ i: Int, _ id: String) -> some View {
        let item = SlotItem(id)
        let ext = model.ext(id)
        let filled = item != .empty
        let hot = drag?.target == .slot(i)
        let lifted = drag?.source == .slot(i)
        let recording = ext != nil && model.recording == id
        let grow: CGFloat = hot ? 5 : 0
        let wedge = WedgeShape(index: i, count: slots.count, inner: Self.inner, outer: Self.outer, grow: grow)
        return ZStack {
            wedge.fill(hot ? AnyShapeStyle(Brand.color.opacity(0.85)) : AnyShapeStyle(Color.white.opacity(filled ? 0.09 : 0.04)))
            wedge.stroke(recording ? AnyShapeStyle(Brand.color) : AnyShapeStyle(Self.rim(hot: hot)), lineWidth: recording ? 2 : 1)
            VStack(spacing: 3) {
                SlotIcon(item: item, ext: ext, size: 18)
                Text(SlotLook.name(item, ext)).font(.system(size: 10.5, weight: hot ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.8)
                if recording {
                    Text("키 입력…").font(.system(size: 9, weight: .semibold)).foregroundStyle(hot ? Color.white : Brand.color)
                } else if let ext, let k = model.config.hotkeys[ext.id] {
                    Text(k.label).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .frame(width: crowded ? 82 : 96)
            .opacity(filled ? 1 : 0.45)
            .offset(offset(i, lift: grow / 2))
        }
        .frame(width: Self.side, height: Self.side)
        .opacity(lifted ? 0.3 : 1)
        .contentShape(wedge)
        .animation(.spring(response: 0.25, dampingFraction: 0.75), value: hot)
        .onTapGesture { if !justClosed { card = CardSlot(slot: i) } }
        .gesture(dragGesture(filled ? .slot(i) : nil, icon: SlotLook.symbol(item, ext), name: SlotLook.name(item, ext)))
    }

    // MARK: 끌기

    private func dragGesture(_ source: Drag.Source?, icon: String?, name: String?) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { v in
                guard let source else { return }
                let t = target(at: v.location, from: source)
                if drag == nil {
                    drag = Drag(source: source, icon: icon ?? "plus", name: name ?? "", location: v.location, target: t)
                } else {
                    drag?.location = v.location
                    drag?.target = t
                }
            }
            .onEnded { _ in
                guard let d = drag else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    switch (d.source, d.target) {
                    case (.slot(let from), .slot(let to)): _ = model.drop("slot:\(from)", to: to)
                    case (.slot(let from), .center): _ = model.drop("slot:\(from)", to: nil)
                    case (.item(let raw), .slot(let to)): _ = model.drop("item:\(raw)", to: to)
                    default: break
                    }
                    drag = nil
                }
            }
    }

    private func target(at p: CGPoint, from source: Drag.Source) -> Target? {
        let c = CGPoint(x: ringFrame.midX, y: ringFrame.midY)
        if case .slot = source, hypot(p.x - c.x, p.y - c.y) < Self.inner { return .center }
        guard let i = RingGeometry.index(at: p, center: c, inner: Self.inner, outer: Self.outer, count: slots.count),
              source != .slot(i) else { return nil }
        return .slot(i)
    }

    @ViewBuilder private var dragChip: some View {
        if let d = drag {
            HStack(spacing: 6) {
                Image(systemName: d.icon)
                Text(d.name).font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .foregroundStyle(.white)
            .glassCapsule()
            .background(Capsule().fill(Brand.color.opacity(d.target == nil ? 0.55 : 0.9)))
            .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
            .scaleEffect(d.target == nil ? 1 : 1.06)
            .fixedSize()
            .position(d.location)
            .allowsHitTesting(false)
            .transition(.opacity.combined(with: .scale(scale: 0.85)))
        }
    }

    // MARK: 설치된 확장

    private var extensionList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("설치된 확장").font(.headline)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(model.installed) { e in extensionRow(e) }
                }
                .padding(6)
            }
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if !model.status.isEmpty {
                Text(model.status).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 실행 메뉴 목록 (앱 추가 + 단축어)

    private var launcherList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("단축어").font(.headline)
                Spacer()
                Button { model.loadShortcuts() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("단축어 목록 새로 읽기")
            }
            ScrollView {
                VStack(spacing: 6) {
                    Button { if !justClosed { adding = true } } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus.app").font(.system(size: 15)).frame(width: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("앱 추가…").font(.system(size: 12.5, weight: .semibold))
                                Text("Finder에서 앱을 칸에 끌어다 놓아도 돼요").font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.color.opacity(0.22)))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: addingBinding, arrowEdge: .leading) {
                        SlotCard(model: model, slot: nil, launcher: true) { addingBinding.wrappedValue = false }
                    }
                    ForEach(model.shortcuts, id: \.self) { name in shortcutRow(name) }
                    if model.shortcuts.isEmpty {
                        Text("단축어 앱에서 만든 단축어가 여기 보여요").font(.caption).foregroundStyle(.secondary).padding(8)
                    }
                }
                .padding(6)
            }
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("칸으로 끌어 넣거나 눌러서 빈 칸에 넣어요. 파일을 고르고 열면 그 파일을 앱으로 열거나 단축어 입력으로 넘겨요.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !model.status.isEmpty {
                Text(model.status).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { if model.shortcuts.isEmpty { model.loadShortcuts() } }
    }

    private func shortcutRow(_ name: String) -> some View {
        let raw = SlotItem.shortcut(name).raw
        let inRing = slots.contains(raw)
        return HStack(spacing: 10) {
            Image(systemName: "square.2.layers.3d.fill").font(.system(size: 14)).frame(width: 24)
                .foregroundStyle(LinearGradient(colors: [.pink, .orange], startPoint: .topLeading, endPoint: .bottomTrailing))
            Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            Spacer(minLength: 4)
            if inRing {
                Image(systemName: "circle.circle.fill").font(.system(size: 11)).foregroundStyle(Brand.color)
                    .help("실행 메뉴에 들어 있음")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
        .opacity(drag?.source == .item(raw) ? 0.4 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            guard !inRing, !justClosed else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { model.place(.shortcut(name)) }
        }
        .gesture(dragGesture(.item(raw), icon: "square.2.layers.3d.fill", name: name))
    }

    private func extensionRow(_ e: InstalledExtension) -> some View {
        let inRing = slots.contains(e.id)
        let lifted = drag?.source == .item(e.id)
        let open = editing == e.id
        return HStack(spacing: 10) {
            Image(systemName: e.manifest.icon).font(.system(size: 15)).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(e.manifest.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Text(e.manifest.kind.label).font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                Text("v\(e.manifest.version)").font(.system(size: 10)).monospacedDigit().foregroundStyle(.tertiary)
            }
            Spacer(minLength: 4)
            UpdateButton(store: model.store, ext: e)
            if inRing {
                Image(systemName: "circle.circle.fill").font(.system(size: 11)).foregroundStyle(Brand.color)
                    .help("원형 메뉴에 들어 있음")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(open ? Brand.color.opacity(0.25) : Color.white.opacity(0.05)))
        .opacity(lifted ? 0.4 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture { if !justClosed { editing = open ? nil : e.id } }
        .gesture(dragGesture(.item(e.id), icon: e.manifest.icon, name: e.manifest.name))
        .popover(isPresented: Binding(get: { editing == e.id }, set: { if !$0, editing != nil { editing = nil; closedAt = Date() } }),
                 arrowEdge: .leading) {
            AcceptsEditor(model: model, ext: e)
        }
    }
}

/// 설치된 확장 목록의 '업데이트' 버튼 (스토어에 같은 출처의 새 버전이 있을 때만)
struct UpdateButton: View {
    @ObservedObject var store: StoreModel
    let ext: InstalledExtension

    var body: some View {
        if let item = store.update(for: ext) {
            Button {
                Task { await store.install(item) }
            } label: {
                Text("업데이트 v\(item.manifest.version)")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .foregroundStyle(.white)
                    .background(Capsule().fill(Brand.color))
            }
            .buttonStyle(.plain)
            .disabled(store.loading)
            .help("\(item.sourceName) 에서 새 버전 받기")
        }
    }
}

/// 칸 아이콘: 앱이면 앱 아이콘, 아니면 SF 기호
struct SlotIcon: View {
    let item: SlotItem
    let ext: InstalledExtension?
    var size: CGFloat = 18

    var body: some View {
        if let img = SlotLook.image(item) {
            Image(nsImage: img).resizable().interpolation(.high).frame(width: size + 8, height: size + 8)
        } else {
            Image(systemName: SlotLook.symbol(item, ext)).font(.system(size: size))
        }
    }
}

/// 확장이 받는 파일 형식(확장자) 보기·고치기
struct AcceptsEditor: View {
    @ObservedObject var model: SettingsModel
    let ext: InstalledExtension
    @State private var input = ""

    private var items: [String] { model.accepts(for: ext) }
    private var changed: Bool { model.config.accepts[ext.id] != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: ext.manifest.icon).font(.system(size: 18))
                VStack(alignment: .leading, spacing: 1) {
                    Text(ext.manifest.name).font(.headline)
                    Text("\(ext.manifest.version) · \(ext.manifest.kind.label) · \(ext.manifest.author)")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Text(ext.manifest.description).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            if let actions = ext.manifest.actions, !actions.isEmpty {
                HStack {
                    Text("기본 동작").font(.subheadline.bold())
                    Spacer()
                    Picker("", selection: Binding(
                        get: { if case .string(let v)? = model.config.options[ext.id]?["action"] { return v }; return "" },
                        set: { model.setDefaultAction(ext, $0) })) {
                        Text("기본").tag("")
                        ForEach(actions, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            if !ext.manifest.optionKeys.isEmpty {
                ForEach(ext.manifest.optionKeys, id: \.self) { k in settingRow(ext.manifest.setting(for: k)) }
            }
            if ext.manifest.actions?.isEmpty == false || !ext.manifest.optionKeys.isEmpty {
                Divider()
            }
            HStack {
                Text("받는 파일").font(.subheadline.bold())
                if changed { Text("바꿈").font(.caption2).foregroundStyle(Brand.color) }
                Spacer()
                if changed {
                    Button("기본값으로") { model.setAccepts(ext, nil) }.buttonStyle(.link).font(.caption)
                }
            }
            FlowLayout(spacing: 6, width: Self.width - 32) {
                ForEach(items, id: \.self) { a in
                    HStack(spacing: 4) {
                        Text(a == "*" ? "모든 파일" : "." + a).font(.system(size: 11.5, weight: .medium))
                        Button {
                            model.setAccepts(ext, items.filter { $0 != a })
                        } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.1)))
                }
                if items.isEmpty { Text("없음 (아무 파일도 받지 않음)").font(.caption).foregroundStyle(.secondary) }
            }
            HStack {
                TextField("추가 (예: pdf, png · 모두는 *)", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("추가", action: add).disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Divider()
            Button(role: .destructive) { model.uninstall(ext.id) } label: {
                Label("확장 삭제", systemImage: "trash")
            }
            .buttonStyle(.borderless).foregroundStyle(.red).font(.caption)
        }
        // 너비는 고정, 높이는 내용대로 한 번에 정한다 (팝오버가 뜰 때 크기가 바뀌며 흔들리지 않게)
        .padding(16)
        .frame(width: Self.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .transaction { $0.animation = nil }
    }

    static let width: CGFloat = 360

    @ViewBuilder private func settingRow(_ st: Manifest.Setting) -> some View {
        let value = model.option(ext, st.key)
        HStack {
            Text(st.label).font(.subheadline).lineLimit(1)
            Spacer(minLength: 8)
            if let choices = st.choices {
                Picker("", selection: Binding(
                    get: { if case .string(let v)? = value { return v }; return choices.first?.value ?? "" },
                    set: { model.setOption(ext, st.key, .string($0)) })) {
                    ForEach(choices, id: \.value) { Text($0.label).tag($0.value) }
                }
                .labelsHidden()
                .fixedSize()
            } else if case .bool(let b)? = value {
                Toggle("", isOn: Binding(get: { b }, set: { model.setOption(ext, st.key, .bool($0)) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            } else {
                TextField("", text: Binding(
                    get: {
                        switch value {
                        case .string(let v)?: return v
                        case .number(let n)?: return n == n.rounded() ? String(Int(n)) : String(n)
                        default: return ""
                        }
                    },
                    set: { t in
                        if case .number? = ext.manifest.defaultOption(st.key), let n = Double(t) {
                            model.setOption(ext, st.key, .number(n))
                        } else {
                            model.setOption(ext, st.key, .string(t))
                        }
                    }))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
            }
        }
    }

    private func add() {
        let new = input.split(whereSeparator: { ",; ".contains($0) }).map(String.init)
        model.setAccepts(ext, items + new)
        input = ""
    }
}

/// 칩을 줄바꿈하며 늘어놓는 배치
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    /// 너비 제안이 없을 때 쓸 폭 (작은 창처럼 크기를 미리 알아야 할 때)
    var width: CGFloat? = nil

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? width ?? 300
        let rows = arrange(w, subviews)
        return CGSize(width: w,
                      height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(bounds.width, subviews) {
            for (i, x) in zip(row.items, row.xs) {
                subviews[i].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + row.y), proposal: .unspecified)
            }
        }
    }

    private struct Row { var items: [Int] = []; var xs: [CGFloat] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ maxWidth: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if rows[rows.count - 1].width + s.width > maxWidth, !rows[rows.count - 1].items.isEmpty {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            var r = rows[rows.count - 1]
            r.xs.append(r.width)
            r.items.append(i)
            r.width += s.width + spacing
            r.height = max(r.height, s.height)
            rows[rows.count - 1] = r
        }
        return rows
    }
}

/// 전역 단축키 설정. Finder에서 파일을 고른 뒤 누르면 실행된다
struct HotkeyEditor: View {
    @ObservedObject var model: SettingsModel

    private var rows: [(action: String, title: String, icon: String)] {
        [(SettingsModel.dragOpen, "파일을 끌면서 누르면 원형 메뉴 열기", "hand.draw"),
         (SettingsModel.dragExpand, "세부 동작 실행", "rectangle.expand.vertical"),
         ("ring:shift", "메뉴 열기 (파일이 없으면 실행 메뉴)", "circle.circle")]
            + model.installed.map { ($0.id, $0.manifest.name, $0.manifest.icon) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(rows, id: \.action) { row in rowView(row.action, row.title, row.icon) }
                }
                .padding(6)
            }
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if !model.status.isEmpty {
                Text(model.status).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onDisappear { model.stopRecording() }
        // 설치된 확장의 새 버전을 알아보려고 스토어 목록을 미리 읽는다
        .task { await model.store.loadOnce() }
    }

    private func rowView(_ action: String, _ title: String, _ icon: String) -> some View {
        let key = model.key(for: action)
        let recording = model.recording == action
        return HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15)).frame(width: 24)
            Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            Spacer(minLength: 8)
            Button { model.startRecording(action) } label: {
                Text(recording ? "입력 중…" : (key?.label ?? "지정 안 함"))
                    .font(.system(size: 12, weight: key == nil ? .regular : .semibold, design: .rounded))
                    .foregroundStyle(key == nil && !recording ? Color.secondary : Color.primary)
                    .frame(width: 128, height: 26)
                    .background(Capsule().fill(recording ? Brand.color.opacity(0.45)
                                               : (key == nil ? Color.white.opacity(0.04) : Color.white.opacity(0.12))))
                    .overlay(Capsule().strokeBorder(key == nil ? Color.white.opacity(0.12) : Color.clear,
                                                    style: StrokeStyle(lineWidth: 1, dash: key == nil ? [3, 3] : [])))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("눌러서 단축키 입력")
            // 지우기 자리는 항상 비워 두어 칩 줄이 맞게
            Button { model.setHotkey(action, nil) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .opacity(key == nil ? 0 : 1)
            .disabled(key == nil)
            .help("단축키 지우기")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}

/// 단축키를 입력받는 동안 창 위에 크게 보여주는 판
struct HotkeyCapture: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let action = model.recording ?? model.justSet?.action
        if let action {
            let done = model.justSet != nil && model.recording == nil
            ZStack {
                Color.black.opacity(0.35)
                    .contentShape(Rectangle())
                    .onTapGesture { model.stopRecording() }
                VStack(spacing: 14) {
                    Text(model.actionTitle(action)).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    Text(done ? model.justSet!.label : (model.live.isEmpty ? "단축키를 누르세요" : model.live))
                        .font(.system(size: done || !model.live.isEmpty ? 44 : 26, weight: .bold, design: .rounded))
                        .foregroundStyle(done ? Brand.color : Color.primary)
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.15), value: model.live)
                        .frame(minWidth: 280, minHeight: 60)
                    if done {
                        Label("지정됨", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.green)
                    } else {
                        Text("Esc 취소").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 36).padding(.vertical, 28)
                .glassRounded(28)
                .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.black.opacity(0.35)))
                .shadow(color: .black.opacity(0.4), radius: 24, y: 8)
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
            .transition(.opacity)
        }
    }
}

extension View {
    /// 목록 배경을 비워서 뒤의 유리·카드가 보이게, 테두리는 둥글게
    func glassList() -> some View {
        self.scrollContentBackground(.hidden)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// macOS 권한 안내. 앱이 직접 켤 수는 없어서, 상태를 보여주고 시스템 설정의 그 자리를 열어 준다
struct AccessView: View {
    @State private var fullDisk = AccessView.hasFullDiskAccess()
    @State private var login = SMAppService.mainApp.status
    @State private var loginError: String?

    /// 전체 디스크 접근이 켜져 있는지: 그 권한이 있어야만 읽히는 파일을 열어 본다
    static func hasFullDiskAccess() -> Bool {
        let path = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        let fd = open(path, O_RDONLY)
        if fd >= 0 { close(fd); return true }
        return false
    }

    /// macOS 27 부터 '전체 디스크 접근'이 '시스템 및 앱 보호 기능 오버라이드'로 합쳐졌고,
    /// 예전 주소(Privacy_AllFiles)는 개인정보 보호 첫 화면만 연다. 새 화면은 Privacy_Accessibility 주소로 열린다
    static let newPrivacyPanes = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    static var fullDiskTitle: String { newPrivacyPanes ? "시스템 및 앱 보호 기능 오버라이드 (전체 디스크 접근)" : "전체 디스크 접근" }
    static var fullDiskAnchor: String { newPrivacyPanes ? "Privacy_Accessibility" : "Privacy_AllFiles" }

    static func openPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            loginRow
            row(icon: "externaldrive.fill.badge.checkmark", title: Self.fullDiskTitle,
                detail: "켜 두면 데스크탑·문서·다운로드·외장 디스크·네트워크 폴더에서 처음 쓸 때마다 \"접근 허용\"을 묻지 않아요. 켠 뒤에는 DragOn를 다시 열어야 적용돼요.",
                state: fullDisk ? "허용됨" : "꺼짐", ok: fullDisk) { Self.openPane(Self.fullDiskAnchor) }
            row(icon: "macwindow.on.rectangle", title: "Finder 제어 (자동화)",
                detail: "단축키를 눌렀을 때 Finder에서 고른 파일을 알아내는 데 써요. 처음 한 번 macOS가 물어봐요.",
                state: nil, ok: true) { Self.openPane("Privacy_Automation") }
            row(icon: "folder.badge.questionmark", title: "폴더별 접근 기록",
                detail: "전체 디스크 접근 대신 폴더 종류별로 허용한 기록이에요. 한 번 허용하면 다시 묻지 않아요 (앱을 새로 빌드해 서명이 바뀌면 다시 물어요).",
                state: nil, ok: true) { Self.openPane("Privacy_FilesAndFolders") }
            Spacer()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            fullDisk = Self.hasFullDiskAccess()
            login = SMAppService.mainApp.status
        }
    }

    /// 로그인할 때 DragOn 자동으로 켜기 (macOS 로그인 항목에 이 앱을 등록)
    private var loginRow: some View {
        let inApps = Bundle.main.bundlePath.hasPrefix("/Applications/")
        var detail = "Mac을 켜고 로그인하면 DragOn이 저절로 켜져요."
        if login == .requiresApproval { detail += " 시스템 설정 > 일반 > 로그인 항목에서 DragOn을 허용해 주세요." }
        if !inApps { detail += " 지금 앱이 응용 프로그램 폴더 밖(\(Bundle.main.bundlePath))에 있어요. 앱을 옮기면 자동 실행이 풀려요." }
        if let loginError { detail += "\n\(loginError)" }
        return HStack(alignment: .center, spacing: 14) {
            Image(systemName: "power").font(.system(size: 18)).frame(width: 30)
                .foregroundStyle(Brand.color)
            VStack(alignment: .leading, spacing: 3) {
                Text("로그인 시 자동 실행").font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if login == .requiresApproval {
                Button("설정 열기") { SMAppService.openSystemSettingsLoginItems() }
            }
            Toggle("", isOn: Binding(get: { login == .enabled || login == .requiresApproval }, set: setLogin))
                .toggleStyle(.switch).labelsHidden()
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "바꾸지 못했어요: \(error.localizedDescription)"
        }
        login = SMAppService.mainApp.status
    }

    private func row(icon: String, title: String, detail: String, state: String?, ok: Bool,
                     open: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: icon).font(.system(size: 18)).frame(width: 30)
                .foregroundStyle(ok ? Brand.color : .orange)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    if let state {
                        Text(state).font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill((ok ? Color.green : Color.orange).opacity(0.25)))
                            .foregroundStyle(ok ? Color.green : Color.orange)
                    }
                }
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button("설정 열기", action: open).controlSize(.regular)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}
