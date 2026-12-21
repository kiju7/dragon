import AppKit
import DragOnCore

/// 커서 위치에 뜨는 원형 메뉴 창. 각 칸이 파일을 받는 자리다 (실행 메뉴는 파일 없이 앱·단축어 실행).
/// 드래그로 열면 칸에 놓아서, 단축키로 열면 칸을 클릭해서 실행한다.
final class RadialPanel: NSPanel {
    let radial = RadialView(frame: NSRect(x: 0, y: 0, width: RadialView.size, height: RadialView.size))
    private var outsideClick: Any?

    // 클릭 모드에서 Esc 를 받으려면 키 창이 될 수 있어야 한다
    override var canBecomeKey: Bool { true }

    /// 칸 모양대로 잘라 낸 반투명 재질 (뒤 화면이 흐릿하게 비침). 그 위에 radial 이 색·글자를 그린다
    private let glass = NSVisualEffectView()
    private var tintObserver: NSObjectProtocol?

    init() {
        super.init(contentRect: radial.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true  // 투명한 곳을 뺀 칸 모양 그대로 그림자가 진다
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isReleasedWhenClosed = false

        let container = NSView(frame: radial.frame)
        glass.frame = container.bounds
        glass.autoresizingMask = [.width, .height]
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.appearance = NSAppearance(named: .darkAqua)
        container.addSubview(glass)
        container.addSubview(radial)
        contentView = container

        radial.onShape = { [weak self] in self?.updateGlass() }
        tintObserver = NotificationCenter.default.addObserver(forName: GlassTint.changed, object: nil, queue: .main) { [weak self] _ in
            self?.updateGlass()
            self?.radial.needsDisplay = true
        }
        updateGlass()
    }

    /// 칸 수가 바뀌거나 유리 불투명도가 바뀌면 재질 모양·비침 정도를 맞춘다.
    /// 투명하게 할수록 재질 자체를 옅게 해서 뒤가 더 또렷이 보인다
    private func updateGlass() {
        glass.maskImage = radial.shapeMask()
        glass.alphaValue = CGFloat(0.5 + 0.5 * GlassTint.effective)
        invalidateShadow()
    }

    /// clickMode: 단축키로 연 경우. 끌고 있는 파일 대신 files 를 칸 클릭으로 실행한다
    func show(key: RingKey, slots: [RadialView.Slot], files: [URL], clickMode: Bool = false) {
        radial.key = key
        radial.files = files
        radial.clickMode = clickMode
        radial.setMain(slots)
        let p = NSEvent.mouseLocation
        let s = RadialView.size
        var frame = NSRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)
        // 화면 가장자리에서 잘리지 않게 안쪽으로 민다
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) })?.visibleFrame {
            frame.origin.x = min(max(frame.minX, screen.minX), screen.maxX - s)
            frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - s)
        }
        setFrame(frame, display: true)
        invalidateShadow()
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; animator().alphaValue = 1 }
        if clickMode {
            makeKey()
            radial.window?.makeFirstResponder(radial)
            // 메뉴 바깥을 클릭하면 닫는다 (마우스 감시는 손쉬운 사용 권한이 필요 없음)
            outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.hide()
            }
        }
    }

    func hide() {
        if let m = outsideClick { NSEvent.removeMonitor(m); outsideClick = nil }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.1; animator().alphaValue = 0 },
                                             completionHandler: { self.orderOut(nil) })
    }
}

final class RadialView: NSView {
    static let size: CGFloat = 340
    static let inner: CGFloat = 58
    static let outer: CGFloat = 160

    struct Slot {
        var item: SlotItem = .empty
        /// item 이 확장이면 설치된 확장 (설치되지 않았으면 nil → 빈 칸처럼 보임)
        var ext: InstalledExtension?
        var enabled: Bool
        /// 세부 동작 칸이면 그 동작 (nil 이면 확장의 기본 동작)
        var action: Manifest.Action? = nil

        /// 확장 칸. files 가 받을 수 있는 파일인지로 켜고 끈다 (파일이 없으면 끔)
        static func make(_ item: SlotItem, ext: InstalledExtension?, files: [URL]) -> Slot {
            switch item {
            case .empty: return Slot(enabled: false)
            case .app, .shortcut: return Slot(item: item, enabled: true)
            case .share(let id): return Slot(item: item, enabled: !files.isEmpty && SlotItem.shareName(id) != nil)
            case .ext:
                guard let ext else { return Slot(enabled: false) }
                let exts = Set(files.map { $0.pathExtension.lowercased() })
                return Slot(item: item, ext: ext, enabled: !files.isEmpty && exts.allSatisfy { ext.manifest.accepts(ext: $0) })
            }
        }

        var isEmpty: Bool { item == .empty || (ext == nil && { if case .ext = item { return true } else { return false } }()) }
        var name: String { action?.name ?? SlotLook.name(item, ext) }
        var icon: String { action?.icon ?? SlotLook.symbol(item, ext) }
        /// 앱 칸이면 그 앱의 아이콘
        var image: NSImage? { SlotLook.image(item) }
        var hasActions: Bool { action == nil && !(ext?.manifest.actions ?? []).isEmpty }
    }

    var key: RingKey = .shift
    var slots: [Slot] = [] {
        didSet {
            needsDisplay = true
            if slots.count != oldValue.count { onShape?() }
        }
    }
    /// 칸 수나 올려 둔 칸이 바뀌어 메뉴 모양이 달라졌을 때 (창이 유리 모양을 다시 자름)
    var onShape: (() -> Void)?
    /// 올려 둔 칸. 그 칸은 바깥으로 늘려 그리므로 유리 모양도 다시 자른다
    var hovered: Int? { didSet { if hovered != oldValue { needsDisplay = true; onShape?() } } }
    /// 올려 둔 칸을 바깥으로 늘리는 길이
    static let hoverGrow: CGFloat = 5
    /// i 번째 칸을 늘릴 길이 (올려 둔 칸이고 쓸 수 있을 때만)
    private func grow(_ i: Int) -> CGFloat {
        hovered == i && usable(i) ? Self.hoverGrow : 0
    }
    /// 첫 화면의 빈 칸: 누르거나 파일을 놓으면 그 칸을 채우러 설정을 연다
    func fillable(_ i: Int) -> Bool {
        expanded == nil && onEmpty != nil && slots.indices.contains(i) && slots[i].isEmpty
    }
    /// 누르거나 놓을 수 있는 칸 (실행되는 칸 또는 채울 빈 칸)
    private func usable(_ i: Int) -> Bool {
        slots.indices.contains(i) && (slots[i].enabled || fillable(i))
    }
    /// 첫 화면의 칸들 (세부 동작을 펼쳤다가 돌아올 때 씀)
    private var mainSlots: [Slot] = []
    /// 세부 동작을 펼친 확장 (nil 이면 첫 화면)
    private(set) var expanded: InstalledExtension?
    /// 칸에 파일을 떨어뜨렸거나 (클릭 모드에서) 칸을 클릭했을 때. 고른 세부 동작은 Slot.action 에 들어 있다
    var onDrop: ((Slot, [URL]) -> Void)?
    /// 클릭 모드에서 가운데를 누르거나 Esc 를 눌렀을 때
    var onCancel: (() -> Void)?
    /// 빈 칸을 눌렀을 때 (칸 번호). 설정을 열어 그 칸을 채우게 한다
    var onEmpty: ((Int) -> Void)?
    /// 클릭 모드에서 실행할 파일
    var files: [URL] = []
    var clickMode = false
    /// 메뉴를 여는 드래그 키, 세부 동작을 펼치는 키 (설정의 단축키 탭에서 바꿈)
    var dragKey: Hotkey? = DragKey.shift
    var expandKey: Hotkey? = DragKey.shift

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    func setMain(_ s: [Slot]) {
        mainSlots = s
        expanded = nil
        slots = s
        hovered = nil
    }

    /// 같은 수정키를 한 번 더 눌렀을 때: 올려 둔 칸의 세부 동작을 펼치거나, 펼친 상태면 첫 화면으로 돌아간다.
    /// 펼칠 것이 없으면 false
    @discardableResult
    func toggleExpand() -> Bool {
        if expanded != nil {
            let from = expanded
            expanded = nil
            slots = mainSlots
            hovered = mainSlots.firstIndex { $0.ext != nil && $0.ext?.id == from?.id }
            return true
        }
        guard let h = hovered, slots.indices.contains(h), slots[h].enabled, slots[h].hasActions,
              let ext = slots[h].ext else { return false }
        expanded = ext
        slots = [Slot(item: .ext(ext.id), ext: ext, enabled: true)]
            + (ext.manifest.actions ?? []).map { Slot(item: .ext(ext.id), ext: ext, enabled: true, action: $0) }
        hovered = nil
        return true
    }

    private var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    private var sector: CGFloat { slots.isEmpty ? 0 : 2 * .pi / CGFloat(slots.count) }

    /// 점이 몇 번째 칸 위인지 (0번 칸이 12시 방향, 시계 방향으로 증가)
    func slotIndex(at p: CGPoint) -> Int? {
        let dx = p.x - center.x, dy = p.y - center.y
        let d = hypot(dx, dy)
        guard !slots.isEmpty, d >= Self.inner, d <= Self.outer + 10 else { return nil }
        var a = atan2(dx, dy)
        if a < 0 { a += 2 * .pi }
        return Int((a + sector / 2) / sector) % slots.count
    }

    // MARK: 모양 (둥근 칸 + 가운데 원)

    /// 가운데 원 반지름 (칸 안쪽 끝에서 조금 떨어뜨림)
    static var hubRadius: CGFloat { inner - 7 }

    /// i 번째 칸 (모양은 RingGeometry, 설정의 원형 편집기와 같음). grow: 바깥쪽 끝을 늘리는 길이
    func segmentPath(_ i: Int, grow: CGFloat = 0) -> CGPath {
        RingGeometry.segment(center: center, inner: Self.inner, outer: Self.outer,
                             index: i, count: slots.count, grow: grow, yDown: false)
    }

    private var hubPath: CGPath {
        let r = Self.hubRadius
        return CGPath(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r), transform: nil)
    }

    /// 유리 재질을 잘라 낼 모양 (칸 전부 + 가운데 원)
    func shapeMask() -> NSImage {
        NSImage(size: bounds.size, flipped: false) { [self] _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(NSColor.black.cgColor)
            for i in slots.indices { ctx.addPath(segmentPath(i, grow: grow(i))) }
            ctx.addPath(hubPath)
            ctx.fillPath()
            return true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !slots.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let t = CGFloat(GlassTint.effective)
        // 유리 위에 덮는 어두운 색: 투명할수록 옅게. 글자는 그림자로 받쳐서 밝은 배경 위에서도 읽히게
        let shade = NSColor.black.withAlphaComponent(0.08 + 0.5 * t)
        let rim = NSColor.white.withAlphaComponent(0.16 + 0.1 * (1 - t))
        let textShadow = NSShadow()
        textShadow.shadowColor = NSColor.black.withAlphaComponent(0.45 * (1 - t) + 0.1)
        textShadow.shadowBlurRadius = 3
        textShadow.shadowOffset = NSSize(width: 0, height: -0.5)

        for (i, slot) in slots.enumerated() {
            let mid = CGFloat(i) * sector
            let isHover = hovered == i && usable(i)
            let path = segmentPath(i, grow: grow(i))

            ctx.addPath(path)
            let hoverFill = slot.isEmpty ? NSColor.white.withAlphaComponent(0.14) : Brand.ns.withAlphaComponent(0.55 + 0.35 * t)
            ctx.setFillColor((isHover ? hoverFill : shade).cgColor)
            ctx.fillPath()
            // 유리 가장자리: 위쪽은 밝게, 아래쪽은 옅게
            ctx.saveGState()
            ctx.addPath(path)
            ctx.replacePathWithStrokedPath()
            ctx.setLineWidth(1)
            ctx.clip()
            // 고른 칸도 가장자리는 다른 칸과 같다. 선택은 채움 색으로만 표시
            let top = rim.cgColor
            let bottom = NSColor.white.withAlphaComponent(0.05).cgColor
            if let g = CGGradient(colorsSpace: nil, colors: [top, bottom] as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: bounds.maxY), end: .zero, options: [])
            }
            ctx.restoreGState()

            let r = (Self.inner + Self.outer) / 2 + grow(i) / 2
            let c = CGPoint(x: center.x + r * sin(mid), y: center.y + r * cos(mid))
            let alpha: CGFloat = slot.isEmpty ? (isHover ? 0.8 : 0.3) : (slot.enabled ? 1 : 0.35)
            NSGraphicsContext.saveGraphicsState()
            textShadow.set()
            if let app = slot.image {
                let side: CGFloat = 30
                app.draw(in: NSRect(x: c.x - side / 2, y: c.y - 6, width: side, height: side),
                         from: .zero, operation: .sourceOver, fraction: alpha)
            } else if let img = NSImage(systemSymbolName: slot.icon, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 20, weight: .medium)) {
                let tinted = img.tinted(NSColor(white: 1, alpha: alpha))
                tinted.draw(in: NSRect(x: c.x - tinted.size.width / 2, y: c.y - 2,
                                       width: tinted.size.width, height: tinted.size.height))
            }
            // 이름: 칸 너비 안에서 두 줄까지, 넘치면 끝을 … 로 줄인다
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineBreakMode = .byWordWrapping
            let font = NSFont.systemFont(ofSize: 11, weight: isHover ? .semibold : .medium)
            let s = NSAttributedString(string: slot.name, attributes: [
                .font: font,
                .foregroundColor: NSColor(white: 1, alpha: alpha),
                .paragraphStyle: para,
            ])
            let maxW = min(100, 2 * r * sin(sector / 2) - 10)
            let maxH = ceil(font.ascender - font.descender + font.leading) * 2 + 2
            let opts: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
            let h = min(maxH, ceil(s.boundingRect(with: NSSize(width: maxW, height: maxH), options: opts).height))
            s.draw(with: NSRect(x: c.x - maxW / 2, y: c.y - h - 6, width: maxW, height: h), options: opts)
            NSGraphicsContext.restoreGraphicsState()
        }

        // 가운데 원: 여기 놓으면 취소
        ctx.addPath(hubPath)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.14 + 0.5 * t).cgColor)
        ctx.fillPath()
        ctx.addPath(hubPath)
        ctx.setStrokeColor(rim.cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()

        let text: String
        let k = dragKey?.shortLabel ?? ""
        // 끌면서 연 메뉴이고 펼치기 키가 연 키와 같으면 "한 번 더", 아니면 그 키를 "누르기"
        let ek = (expandKey?.shortLabel ?? "") + (!clickMode && expandKey?.keyCode == dragKey?.keyCode ? " 한 번 더" : " 누르기")
        if let h = hovered, fillable(h) {
            text = "빈 칸\n\(clickMode ? "눌러서" : "놓으면") 채우기"
        } else if let h = hovered, slots.indices.contains(h), !slots[h].isEmpty {
            if !slots[h].enabled { text = files.isEmpty ? "파일이\n필요해요" : "이 파일은\n못 받아요" }
            else if slots[h].hasActions, expandKey != nil { text = "\(slots[h].name)\n\(ek): 펼치기" }
            else { text = "\(slots[h].name)\n\(clickMode ? "눌러서" : "놓으면") 실행" }
        } else if let e = expanded {
            text = "\(e.manifest.name)\n\(ek): 돌아가기"
        } else if expanded == nil, slots.allSatisfy(\.isEmpty) {
            text = "칸이 비어 있어요\n\(clickMode ? "눌러서" : "놓아서") 채우기"
        } else {
            if key == .launcher { text = "실행할 것을\n클릭" }
            else { text = clickMode ? "파일 \(files.count)개\n칸을 클릭" : "\(k)\n여기 놓으면 취소" }
        }
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingTail
        let lines = text.split(separator: "\n", maxSplits: 1).map(String.init)
        let t2 = NSMutableAttributedString(string: lines[0], attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor(white: 1, alpha: 0.95),
            .paragraphStyle: para,
        ])
        if lines.count > 1 {
            t2.append(NSAttributedString(string: "\n" + lines[1], attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .medium),
                .foregroundColor: NSColor(white: 1, alpha: 0.6),
                .paragraphStyle: para,
            ]))
        }
        let w = Self.hubRadius * 1.7
        let tr = t2.boundingRect(with: NSSize(width: w, height: 60), options: [.usesLineFragmentOrigin])
        NSGraphicsContext.saveGraphicsState()
        textShadow.set()
        t2.draw(with: NSRect(x: center.x - w / 2, y: center.y - tr.height / 2, width: w, height: tr.height),
                options: [.usesLineFragmentOrigin])
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: 클릭 (단축키로 연 경우)

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseMoved(with event: NSEvent) {
        guard clickMode else { return }
        hovered = slotIndex(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDown(with event: NSEvent) {
        guard clickMode else { return }
        if let i = slotIndex(at: convert(event.locationInWindow, from: nil)) {
            if fillable(i) { onEmpty?(i); return }
            guard slots[i].enabled else { NSSound.beep(); return }
            onDrop?(slots[i], files)
        } else {
            onCancel?()
        }
    }

    /// 클릭 모드: 펼치기 키(기본 ⇧)를 누르면 펼치기/돌아가기
    private var lastFlags: NSEvent.ModifierFlags = []
    override func flagsChanged(with event: NSEvent) {
        let f = event.modifierFlags.intersection([.shift, .command, .control, .option])
        let pressed = f.subtracting(lastFlags)
        lastFlags = f
        if clickMode, key != .launcher, let k = expandKey, let flag = DragKey.flag(k.keyCode), pressed.contains(flag) {
            toggleExpand()
        }
        super.flagsChanged(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?(); return }  // Esc
        // 펼치기 키가 일반 키(Space 등)일 때
        if clickMode, key != .launcher, let k = expandKey, !DragKey.isModifier(k.keyCode),
           UInt32(event.keyCode) == k.keyCode, !event.isARepeat {
            toggleExpand()
            return
        }
        // 1~8 숫자키로 칸 고르기
        if clickMode, let c = event.charactersIgnoringModifiers, let n = Int(c), (1...slots.count).contains(n) {
            if fillable(n - 1) { onEmpty?(n - 1); return }
            if slots[n - 1].enabled { onDrop?(slots[n - 1], files); return }
        }
        super.keyDown(with: event)
    }

    // MARK: 드래그 받기

    private func operation(_ info: NSDraggingInfo) -> NSDragOperation {
        let i = slotIndex(at: convert(info.draggingLocation, from: nil))
        hovered = i
        guard let i, usable(i) else { return [] }
        return fillable(i) ? .link : .copy
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { operation(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { operation(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { hovered = nil }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let i = slotIndex(at: convert(sender.draggingLocation, from: nil)) else { return false }
        if fillable(i) { onEmpty?(i); return true }
        guard slots[i].enabled else { return false }
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        onDrop?(slots[i], urls)
        return true
    }
}

extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        let img = copy() as! NSImage
        img.lockFocus()
        color.set()
        NSRect(origin: .zero, size: img.size).fill(using: .sourceAtop)
        img.unlockFocus()
        img.isTemplate = false
        return img
    }
}

extension DragKey {
    /// 수정키 keyCode → 수정키 상태 값 (일반 키면 nil)
    static func flag(_ keyCode: UInt32) -> NSEvent.ModifierFlags? {
        switch normalize(keyCode) {
        case 56: return .shift
        case 59: return .control
        case 58: return .option
        case 55: return .command
        case 63: return .function
        default: return nil
        }
    }
}

extension RingKey {
    /// 이 원형 메뉴를 여는 수정키
    var flag: NSEvent.ModifierFlags {
        switch self {
        case .shift: return .shift
        case .command: return .command
        case .control: return .control
        case .option: return .option
        case .launcher: return []
        }
    }
}

/// 칸에 든 것의 이름·아이콘 (원형 메뉴와 설정 화면이 함께 쓴다)
enum SlotLook {
    static func name(_ item: SlotItem, _ ext: InstalledExtension?) -> String {
        switch item {
        case .empty: return "비어 있음"
        case .ext(let id): return ext?.manifest.name ?? (id + " (없음)")
        case .app(let path):
            // Finder에 보이는 이름 (Calendar.app → 캘린더)
            return FileManager.default.fileExists(atPath: path)
                ? (FileManager.default.displayName(atPath: path) as NSString).deletingPathExtension
                : SlotItem.appName(path)
        case .shortcut(let name): return name
        case .share(let id): return SlotItem.shareName(id) ?? (id + " (없음)")
        }
    }

    static func symbol(_ item: SlotItem, _ ext: InstalledExtension?) -> String {
        switch item {
        case .empty: return "plus"
        case .ext: return ext?.manifest.icon ?? "questionmark.square.dashed"
        case .app: return "app"
        case .shortcut: return "square.2.layers.3d.fill"
        case .share(let id): return id == "airdrop" ? "airplayaudio" : "square.and.arrow.up"
        }
    }

    private static var icons: [String: NSImage] = [:]

    /// 앱 아이콘 (한 번 읽은 것은 기억해 둔다)
    static func image(_ item: SlotItem) -> NSImage? {
        guard case .app(let path) = item else { return nil }
        if let i = icons[path] { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        icons[path] = i
        return i
    }
}
