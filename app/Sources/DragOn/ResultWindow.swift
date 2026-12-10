import AppKit
import PDFKit
import Quartz
import QuickLookThumbnailing
import SwiftUI
import WebKit
import DragOnCore

// 결과 미리보기 창: 화면 가운데에 어두운 반투명 창으로 뜬다.
// 왼쪽 원본, 오른쪽 결과 텍스트 카드를 나란히 두고, 아래 썸네일 줄과 ←→ 로 파일을 넘긴다.
// 여러 쪽 결과는 ↑↓ (또는 결과 카드 왼쪽 위 ⌃⌄ 버튼)으로 넘긴다. 왼쪽 원본은 따로 스크롤한다.

/// 항목 하나. 실행 전에 입력 파일마다 "처리 중" 항목을 만들어 두고, 결과가 오면 채운다
struct ResultEntry: Identifiable {
    let id = UUID()
    var file: URL?
    var item: ResultItem?
    var pending: Bool { item == nil }
    var failed: Bool { item?.error != nil }
    var title: String { item?.displayTitle ?? file?.lastPathComponent ?? "결과" }
}

final class ResultModel: ObservableObject {
    let extName: String
    @Published var entries: [ResultEntry]
    @Published var selection: UUID? { didSet { if selection != oldValue { page = 0; jump = nil } } }
    /// 지금 보는 페이지 (0부터). 파일을 바꾸면 첫 페이지로
    @Published var page = 0
    /// 결과 텍스트를 이 쪽 위치로 스크롤하라는 요청 (버튼·↑↓). 휠로 스크롤할 때는 page 만 바뀐다
    @Published var jump: (page: Int, id: UUID)?
    @Published var running = true
    @Published var failure: String?
    @Published var pinned = false
    /// 잠깐 보여줄 안내 ("복사했습니다" 등)
    @Published var flash: String?

    init(extName: String, files: [URL]) {
        self.extName = extName
        entries = files.map { ResultEntry(file: $0) }
        selection = entries.first?.id
    }

    var index: Int? { entries.firstIndex { $0.id == selection } }
    var current: ResultEntry? { index.map { entries[$0] } }
    var doneCount: Int { entries.filter { !$0.pending }.count }

    /// 결과를 입력 파일 항목에 채운다. 맞는 파일이 없으면 새 항목으로 붙인다
    func add(_ item: ResultItem) {
        let path = item.file.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        if let path, let i = entries.firstIndex(where: { $0.pending && $0.file?.standardizedFileURL.path == path }) {
            entries[i].item = item
        } else {
            entries.append(ResultEntry(file: item.file.map { URL(fileURLWithPath: $0) }, item: item))
        }
        if selection == nil { selection = entries.first?.id }
    }

    func finish(error: String?) {
        running = false
        failure = error
    }

    func move(_ d: Int) {
        guard let i = index else { return }
        let j = i + d
        if entries.indices.contains(j) { selection = entries[j].id }
    }

    var pageCount: Int { current?.item?.pageCount ?? 1 }

    func movePage(_ d: Int) {
        page = min(max(0, page + d), pageCount - 1)
        jump = (page, UUID())
    }

    func allText() -> String {
        entries.compactMap { e in
            guard let it = e.item, it.error == nil else { return nil }
            return entries.count > 1 ? "## \(e.title)\n\n\(it.text)" : it.text
        }.joined(separator: "\n\n")
    }

    func copy(_ s: String, _ what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        show(what)
    }

    func show(_ message: String) {
        flash = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            if self?.flash == message { self?.flash = nil }
        }
    }
}

// MARK: - 패널


/// 결과 패널 하나 (확장을 한 번 실행할 때마다 하나)
final class ResultWindowController: NSWindowController, NSWindowDelegate {
    let model: ResultModel
    var onClose: (() -> Void)?
    private var keyMonitor: Any?
    private var pinWatch: Any?

    init(model: ResultModel) {
        self.model = model
        let p = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 680),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        // 빈 도구 막대: 제목 막대를 두껍게 해서 신호등 버튼이 그 높이 가운데에 오게 한다
        let bar = NSToolbar(identifier: "DragOnResult")
        bar.showsBaselineSeparator = false
        p.toolbar = bar
        p.toolbarStyle = .unified
        p.appearance = NSAppearance(named: .darkAqua)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.fullScreenPrimary, .moveToActiveSpace]
        p.minSize = NSSize(width: 640, height: 420)
        p.isReleasedWhenClosed = false
        p.title = "\(model.extName) 결과"

        let host = NSHostingView(rootView: ResultView(model: model, titleDoubleClick: { [weak p] in
            p.map(Self.titleBarDoubleClick)
        }))
        p.contentView = GlassBackground.make(cornerRadius: 26, content: host)

        super.init(window: p)
        p.delegate = self
        pinWatch = model.$pinned.sink { [weak p] on in p?.level = on ? .floating : .normal }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// 제목 막대 더블클릭: 시스템 설정(데스크탑 및 Dock → 윈도우 제목 막대를 이중 클릭할 때)을 따른다
    static func titleBarDoubleClick(_ w: NSWindow) {
        let action = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleActionOnDoubleClick"] as? String
        switch action {
        case "Minimize": w.miniaturize(nil)
        case "None": break
        default: w.zoom(nil)  // 기본값: 확대(채우기)
        }
    }

    private static let sizeKey = "resultPanelSize"

    /// 마우스가 있는 화면 가운데에 띄운다.
    /// 기본 크기는 높이 = 화면 높이의 80%(최대 900pt), 너비 = 높이 × 1.5 (화면의 95%를 넘지 않음).
    /// 사용자가 크기를 바꾸면 다음부터 그 크기로 연다
    func present() {
        guard let p = window else { return }
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main {
            let v = screen.visibleFrame
            var size: NSSize
            if let saved = UserDefaults.standard.string(forKey: Self.sizeKey).map(NSSizeFromString),
               saved.width >= p.minSize.width, saved.height >= p.minSize.height {
                size = saved
            } else {
                let h = min(v.height * 0.8, 900)
                size = NSSize(width: h * 1.5, height: h)
            }
            size.width = min(size.width, v.width * 0.95)
            size.height = min(size.height, v.height * 0.95)
            let target = NSRect(x: v.midX - size.width / 2, y: v.midY - size.height / 2,
                                width: size.width, height: size.height)
            // 3% 작게 시작해 원래 크기로 커지면서 나타난다
            p.setFrame(target.insetBy(dx: size.width * 0.03, dy: size.height * 0.03), display: false)
            p.alphaValue = 0
            NSApp.activate()
            p.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                p.animator().alphaValue = 1
                p.animator().setFrame(target, display: true)
            }
        }

        // ←→ 넘기기, Esc 닫기 (텍스트에서 글자를 고르는 중이어도 넘기기가 먼저)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
            switch (e.keyCode, mods.isEmpty) {
            case (53, _): self.window?.close(); return nil              // Esc 닫기
            case (49, true): self.window?.close(); return nil           // Space 닫기 (훑어보기와 같음)
            case (123, true): self.model.move(-1); return nil           // ← 이전 파일
            case (124, true): self.model.move(1); return nil            // → 다음 파일
            case (126, true) where self.model.pageCount > 1: self.model.movePage(-1); return nil  // ↑ 이전 페이지
            case (125, true) where self.model.pageCount > 1: self.model.movePage(1); return nil   // ↓ 다음 페이지
            default: return e
            }
        }
    }


    func windowDidEndLiveResize(_ notification: Notification) {
        if let size = window?.frame.size {
            UserDefaults.standard.set(NSStringFromSize(size), forKey: Self.sizeKey)
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        onClose?()
    }
}

// MARK: - 화면

private let cardFill = Color.black.opacity(0.22)
private let cardStroke = Color.white.opacity(0.10)

struct ResultView: View {
    @ObservedObject var model: ResultModel
    let titleDoubleClick: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            header
            if let e = model.current {
                HStack(spacing: 12) {
                    PreviewCard(entry: e, model: model)
                    TextCard(entry: e, model: model)
                }
            } else {
                Text(model.running ? "처리 중…" : "결과가 없습니다")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if model.entries.count > 1 { filmstrip }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .overlay(alignment: .bottom) {
            if let f = model.flash {
                Label(f, systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .glassCapsule()
                    .padding(.bottom, model.entries.count > 1 ? 120 : 28)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.flash)
        .background(Color.black.opacity(GlassBackground.isGlass ? 0 : 0.28))  // 반투명(예전 macOS)일 때만 조금 어둡게
        .ignoresSafeArea()                       // 숨긴 제목 막대 자리까지 쓴다
        .focusEffectDisabled()
        .environment(\.colorScheme, .dark)
    }

    // 맨 위 (제목 막대 자리): [신호등] 이름 · 설명 ……… 2 / 5 | 도구 버튼
    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.current?.title ?? model.extName)
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1).truncationMode(.middle)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(model.failure != nil ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            GlassGroup(spacing: 10) {
            HStack(spacing: 10) {
            if model.entries.count > 1 {
                Text("\((model.index ?? 0) + 1) / \(model.entries.count)")
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .glassCapsule()
            }
            HStack(spacing: 2) {
                IconButton(symbol: "doc.on.doc", help: "결과 텍스트 전체 복사 (⌘C)") {
                    model.copy(model.current?.item?.text ?? "", "복사했습니다")
                }
                .keyboardShortcut("c", modifiers: .command)
                .disabled(model.current?.item?.text.isEmpty ?? true)
                IconButton(symbol: "square.and.arrow.down", help: "저장 · 더보기") {
                    popUp([
                        ("이 결과 저장…", { save(model.current) }),
                        ("전체 결과 저장…", { saveAll() }),
                        nil,
                        ("이 페이지만 복사", {
                            model.copy(model.current?.item?.page(model.page) ?? "", "\(model.page + 1)쪽을 복사했습니다")
                        }),
                        ("모든 파일 결과 복사", { model.copy(model.allText(), "전체 결과를 복사했습니다") }),
                        ("Finder에서 원본 보기", {
                            if let f = model.current?.file { NSWorkspace.shared.activateFileViewerSelecting([f]) }
                        }),
                    ])
                }
                IconButton(symbol: model.pinned ? "pin.fill" : "pin", help: model.pinned ? "항상 위에 두기 끄기" : "항상 위에 두기") {
                    model.pinned.toggle()
                }
            }
            .padding(.horizontal, 4).padding(.vertical, 3)
            .glassCapsule()
            }
            }
        }
        .padding(.leading, 78)   // 왼쪽 위 신호등 버튼 자리
        .padding(.trailing, 2)
        .frame(height: 52)
        // 빈 곳: 끌면 창 이동, 더블클릭은 시스템 설정대로 (확대·최소화·없음)
        .background {
            Color.clear.contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .onTapGesture(count: 2, perform: titleDoubleClick)
        }
    }

    private var subtitle: String {
        if let f = model.failure { return f }
        if model.running { return "\(model.extName) · \(model.doneCount)/\(model.entries.count) 처리 중…" }
        if let e = model.current, let err = e.item?.error { return "실패 · \(err)" }
        if model.entries.count > 1 || model.pageCount > 1 {
            var hint: [String] = []
            if model.entries.count > 1 { hint.append("←→ 파일") }
            if model.pageCount > 1 { hint.append("↑↓ 페이지") }
            return (model.current?.item?.subtitle.map { $0 + "  ·  " } ?? "") + hint.joined(separator: " · ")
        }
        return model.current?.item?.subtitle ?? model.extName
    }

    // 아래: 썸네일 줄
    private var filmstrip: some View {
        HStack(spacing: 6) {
            StripArrow(symbol: "chevron.left", enabled: (model.index ?? 0) > 0) { model.move(-1) }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.entries) { e in
                            StripThumb(entry: e, selected: e.id == model.selection)
                                .id(e.id)
                                .onTapGesture { model.selection = e.id }
                        }
                    }
                    .padding(.vertical, 8).padding(.horizontal, 4)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: model.selection) { _, id in
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
                }
            }
            // 파일이 적으면 막대를 내용만큼만 (많으면 가로로 넘김)
            .frame(maxWidth: CGFloat(model.entries.count) * 96 + 8)
            StripArrow(symbol: "chevron.right", enabled: (model.index ?? 0) < model.entries.count - 1) { model.move(1) }
        }
        .padding(.horizontal, 8)
        .glassRounded(24)
        .frame(height: 100)
    }

    /// 마우스 위치에 작은 메뉴 (nil 은 구분선)
    private func popUp(_ items: [(String, () -> Void)?]) {
        let menu = NSMenu()
        for it in items {
            guard let (title, run) = it else { menu.addItem(.separator()); continue }
            let mi = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
            let target = MenuAction(run)
            mi.target = target
            mi.representedObject = target  // 메뉴가 떠 있는 동안 붙잡아 둔다
            menu.addItem(mi)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private func save(_ e: ResultEntry?) {
        guard let e, let it = e.item else { return }
        let name = ((e.file?.deletingPathExtension().lastPathComponent) ?? e.title) + (it.isMarkdown ? ".md" : ".txt")
        write(it.text, suggested: name, near: e.file)
    }

    private func saveAll() {
        let md = model.entries.contains { $0.item?.isMarkdown == true }
        write(model.allText(), suggested: "\(model.extName) 결과.\(md ? "md" : "txt")", near: model.entries.first?.file)
    }

    private func write(_ text: String, suggested: String, near: URL?) {
        NSApp.activate()  // 저장 창은 앱이 앞에 있어야 뜬다
        let p = NSSavePanel()
        p.nameFieldStringValue = suggested
        if let dir = near?.deletingLastPathComponent() { p.directoryURL = dir }
        guard p.runModal() == .OK, let url = p.url else { return }
        do {
            try Data(text.utf8).write(to: url)
            model.show("저장했습니다")
        } catch {
            model.show("저장 실패: \(error.localizedDescription)")
        }
    }
}

final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}

private struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(hover ? 0.14 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

private struct StripArrow: View {
    let symbol: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .frame(width: 26, height: 60)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 0.9 : 0.25)
        .disabled(!enabled)
    }
}

/// 썸네일 하나. 처리 중이면 돌아가는 표시, 실패면 경고 표시
private struct StripThumb: View {
    let entry: ResultEntry
    let selected: Bool

    var body: some View {
        VStack(spacing: 4) {
            thumb
            // 문서가 여러 개일 때 알아볼 수 있게 이름과 쪽수
            HStack(spacing: 3) {
                Text(entry.title).lineLimit(1).truncationMode(.middle)
                if let n = entry.item?.pages?.count, n > 1 {
                    Text("\(n)쪽").foregroundStyle(.white.opacity(0.5))
                }
            }
            .font(.system(size: 10, weight: selected ? .semibold : .regular))
            .foregroundStyle(.white.opacity(selected ? 0.95 : 0.6))
            .frame(width: 84)
        }
        .help(entry.title)
    }

    private var thumb: some View {
        Thumbnail(url: entry.file)
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                if entry.pending {
                    RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.45))
                    ProgressView().controlSize(.small)
                }
            }
            .overlay(alignment: .topTrailing) {
                if entry.failed {
                    Image(systemName: "exclamationmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .orange)
                        .font(.system(size: 14))
                        .offset(x: 4, y: -4)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(selected ? Brand.color : Color.white.opacity(0.12), lineWidth: selected ? 2.5 : 1)
            }
            .scaleEffect(selected ? 1.06 : 1)
            .opacity(selected ? 1 : 0.7)
            .animation(.easeOut(duration: 0.15), value: selected)
    }
}

/// 작은 그림 (훑어보기 썸네일, 안 되면 파일 아이콘)
private struct Thumbnail: View {
    let url: URL?
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color.white.opacity(0.06)
            if let image { Image(nsImage: image).resizable().scaledToFit().padding(3) }
        }
        .task(id: url) {
            guard let url else { return }
            let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 104, height: 104),
                                                   scale: 2, representationTypes: .all)
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req) {
                image = rep.nsImage
            } else {
                image = NSWorkspace.shared.icon(forFile: url.path)
            }
        }
    }
}

// MARK: 카드

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(cardFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(cardStroke))
    }
}

/// 왼쪽 카드: 원본. 형식에 따라 화면이 다르고(PreviewKind), 오른쪽 결과와는 따로 스크롤한다
private struct PreviewCard: View {
    let entry: ResultEntry
    @ObservedObject var model: ResultModel

    var body: some View {
        Card {
            if let url = entry.file {
                switch PreviewKind(url) {
                case .pdf: PDFDocPreview(url: url)
                case .image: ImagePreview(url: url)
                case .word(let type): WordPreview(url: url, type: type)
                case .textHead: TextHeadPreview(url: url)
                case .other: FilePreview(url: url)
                }
            } else {
                Image(systemName: "doc").font(.system(size: 40)).foregroundStyle(.tertiary)
            }
        }
    }
}

/// 오른쪽 카드: 결과 텍스트. 마크다운이면 "미리보기/원문" 전환
private struct TextCard: View {
    let entry: ResultEntry
    @ObservedObject var model: ResultModel
    @State private var raw = false

    var body: some View {
        Card {
            if entry.pending {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(model.running ? "읽는 중…" : "결과를 받지 못했습니다").foregroundStyle(.secondary)
                }
            } else if let err = entry.item?.error {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 30)).foregroundStyle(.orange)
                    Text("처리하지 못했습니다").font(.headline)
                    Text(err).font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).textSelection(.enabled)
                        .padding(.horizontal, 24)
                }
            } else if let it = entry.item {
                if it.text.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "text.magnifyingglass").font(.system(size: 28)).foregroundStyle(.tertiary)
                        Text("찾은 글자가 없습니다").foregroundStyle(.secondary)
                    }
                } else if it.isMarkdown && !raw {
                    MarkdownWeb(pages: it.pages ?? [it.text], page: $model.page, jump: model.jump)
                } else {
                    PlainText(pages: it.pages ?? [it.text], monospaced: it.isMarkdown, page: $model.page, jump: model.jump)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if let it = entry.item, it.error == nil, it.pageCount > 1 {
                HStack(spacing: 2) {
                    PagerButton(symbol: "chevron.up", enabled: model.page > 0) { model.movePage(-1) }
                    Text("\(model.page + 1) / \(it.pageCount)쪽")
                        .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                        .frame(minWidth: 56)
                    PagerButton(symbol: "chevron.down", enabled: model.page < it.pageCount - 1) { model.movePage(1) }
                }
                .padding(.horizontal, 4).padding(.vertical, 3)
                .glassCapsule()
                .padding(10)
            }
        }
        .overlay(alignment: .topTrailing) {
            if entry.item?.isMarkdown == true, entry.item?.error == nil {
                HStack(spacing: 2) {
                    SegmentButton(title: "미리보기", on: !raw) { raw = false }
                    SegmentButton(title: "원문", on: raw) { raw = true }
                }
                .padding(3)
                .glassCapsule()
                .padding(10)
            }
        }
    }
}

/// 유리 알약 안의 두 칸 전환 버튼
private struct SegmentButton: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // 폭은 항상 굵은 글자 기준 (고를 때 옆 버튼이 밀리지 않게)
            ZStack {
                Text(title).font(.system(size: 11.5, weight: .semibold)).hidden()
                Text(title).font(.system(size: 11.5, weight: on ? .semibold : .regular))
            }
                .foregroundStyle(.white.opacity(on ? 1 : 0.6))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color.white.opacity(on ? 0.2 : 0), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: on)
    }
}

private struct PagerButton: View {
    let symbol: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 0.9 : 0.3)
        .disabled(!enabled)
    }
}

/// 원본을 무엇으로 보여줄지. 훑어보기 화면은 다른 프로세스가 그려서 이 창 안에서는 휠이 먹지 않으므로,
/// PDF·이미지·rtf·odt 는 앱 안에서 직접 그린다 (docx·doc 는 그림·도형 때문에 훑어보기로)
private enum PreviewKind {
    case pdf, image, word(NSAttributedString.DocumentType), textHead, other

    init(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        let ut = UTType(filenameExtension: ext)
        if ext == "pdf" { self = .pdf }
        else if let t = WordPreview.documentType(for: url) { self = .word(t) }
        else if let ut, ut.conforms(to: .image) { self = .image }
        // 큰 글자 파일은 앞부분만. HTML 은 훑어보기가 웹 페이지 모양으로 보여주므로 그대로 둔다
        else if let ut, ut.conforms(to: .text), !ut.conforms(to: .html), TextHeadPreview.isLarge(url) { self = .textHead }
        else { self = .other }
    }
}

/// PDF: PDFKit 화면. 쪽을 이어 붙여 휠로 넘긴다
private struct PDFDocPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displaysPageBreaks = true
        v.pageBreakMargins = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        v.backgroundColor = .clear
        return v
    }

    func updateNSView(_ v: PDFView, context: Context) {
        if v.document?.documentURL != url { v.document = PDFDocument(url: url) }
    }

    static func dismantleNSView(_ v: PDFView, coordinator: ()) { v.document = nil }
}

/// 이미지: 창에 맞춰 보여주고, 트랙패드로 확대·축소, 확대하면 휠로 이동
private struct ImagePreview: NSViewRepresentable {
    let url: URL

    final class Centered: NSClipView {
        // 이미지가 작으면 가운데에
        override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
            var r = super.constrainBoundsRect(proposed)
            if let d = documentView {
                if r.width > d.frame.width { r.origin.x = (d.frame.width - r.width) / 2 }
                if r.height > d.frame.height { r.origin.y = (d.frame.height - r.height) / 2 }
            }
            return r
        }
    }

    final class Coordinator { var loaded: URL?; var observer: Any? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.contentView = Centered()
        sv.drawsBackground = false
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.scrollerStyle = .overlay
        sv.allowsMagnification = true
        sv.minMagnification = 1
        sv.maxMagnification = 6
        let iv = NSImageView()
        iv.imageScaling = .scaleProportionallyUpOrDown
        sv.documentView = iv
        sv.contentView.postsFrameChangedNotifications = true
        context.coordinator.observer = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: sv.contentView, queue: .main) { [weak sv] _ in
            if let sv { Self.fit(sv) }
        }
        return sv
    }

    /// 확대 1배일 때 이미지가 칸에 꼭 맞게
    static func fit(_ sv: NSScrollView) {
        guard let iv = sv.documentView as? NSImageView, let img = iv.image, img.size.width > 0 else { return }
        let box = sv.contentView.frame.size
        let scale = min(box.width / img.size.width, box.height / img.size.height)
        iv.frame.size = NSSize(width: img.size.width * scale - 32, height: img.size.height * scale - 32)
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard context.coordinator.loaded != url, let iv = sv.documentView as? NSImageView else { return }
        context.coordinator.loaded = url
        iv.image = NSImage(contentsOf: url)
        sv.magnification = 1
        Self.fit(sv)
    }

    static func dismantleNSView(_ sv: NSScrollView, coordinator: Coordinator) {
        if let o = coordinator.observer { NotificationCenter.default.removeObserver(o) }
    }
}

/// rtf·odt 미리보기. 텍스트편집기와 같은 macOS 내장 문서 읽기로 열어 흰 종이 위에 보여준다.
/// 기본 1.25배, 트랙패드로 확대·축소.
/// docx·doc 는 여기서 빼고 훑어보기(Office 엔진)로 보낸다: 이 방식은 그림·도형을 버린다
private struct WordPreview: NSViewRepresentable {
    let url: URL
    let type: NSAttributedString.DocumentType

    static func documentType(for url: URL) -> NSAttributedString.DocumentType? {
        switch url.pathExtension.lowercased() {
        case "rtf": return .rtf
        case "odt": return .openDocument
        default: return nil
        }
    }

    /// 가운데 놓인 종이 한 장. 너비는 창에 맞춰 320~720pt, 높이는 최소 A4 비율(1:1.414)
    final class Paper: NSView {
        let text = NSTextView()
        override var isFlipped: Bool { true }

        init() {
            super.init(frame: .zero)
            text.isEditable = false
            text.isSelectable = true
            text.drawsBackground = true
            text.backgroundColor = .white
            text.textContainerInset = NSSize(width: 48, height: 48)
            text.isVerticallyResizable = true
            text.textContainer?.widthTracksTextView = true
            text.wantsLayer = true
            text.layer?.shadowOpacity = 0.35
            text.layer?.shadowRadius = 8
            text.layer?.shadowOffset = .zero
            text.appearance = NSAppearance(named: .aqua)  // 종이는 항상 밝게
            addSubview(text)
        }
        required init?(coder: NSCoder) { fatalError() }

        func fit(width: CGFloat) {
            let paperW = min(max(320, width - 48), 720)
            text.frame.size.width = paperW
            if let lm = text.layoutManager, let tc = text.textContainer {
                lm.ensureLayout(for: tc)
                let h = lm.usedRect(for: tc).height + text.textContainerInset.height * 2
                text.frame = NSRect(x: (width - paperW) / 2, y: 24, width: paperW, height: max(h, paperW * 1.414))
            }
            frame.size = NSSize(width: width, height: text.frame.maxY + 24)
        }
    }

    final class Coordinator {
        var loaded: URL?
        var observer: Any?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.scrollerStyle = .overlay
        sv.drawsBackground = false
        sv.allowsMagnification = true
        sv.minMagnification = 0.5
        sv.maxMagnification = 3
        sv.magnification = 1.25
        let paper = Paper()
        sv.documentView = paper
        sv.contentView.postsFrameChangedNotifications = true
        context.coordinator.observer = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: sv.contentView, queue: .main) { [weak sv, weak paper] _ in
            guard let sv, let paper else { return }
            paper.fit(width: sv.contentView.bounds.width)
        }
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard context.coordinator.loaded != url, let paper = sv.documentView as? Paper else { return }
        context.coordinator.loaded = url
        paper.text.string = "문서를 여는 중…"
        paper.fit(width: sv.contentView.bounds.width)
        let url = url, type = type
        // 큰 문서도 창이 멈추지 않게 뒤에서 읽는다
        DispatchQueue.global(qos: .userInitiated).async {
            let doc = try? NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
            DispatchQueue.main.async {
                guard context.coordinator.loaded == url else { return }
                if let doc { paper.text.textStorage?.setAttributedString(doc) }
                else { paper.text.string = "이 문서를 열 수 없습니다" }
                paper.fit(width: sv.contentView.bounds.width)
                sv.contentView.scroll(to: .zero)
            }
        }
    }

    static func dismantleNSView(_ sv: NSScrollView, coordinator: Coordinator) {
        if let o = coordinator.observer { NotificationCenter.default.removeObserver(o) }
    }
}

/// 큰 글자 파일(JSON·로그·CSV 등): 앞부분만 직접 보여준다.
/// 훑어보기는 파일 전체를 화면 담당 스레드에서 그려서, 줄바꿈 없는 10MB JSON 이면 4초 넘게 창 전체가 멈춘다
/// (그동안 이미 도착한 결과도 못 띄움)
private struct TextHeadPreview: NSViewRepresentable {
    let url: URL
    static let limit = 256 * 1024

    static func isLarge(_ url: URL) -> Bool {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return size > limit
    }

    /// 앞부분 바이트 → 글자. UTF-8(BOM 포함) → UTF-16(BOM) → 한글 윈도(CP949·EUC-KR) 순으로 시도.
    /// 잘라 읽어서 끝에 글자 조각이 걸릴 수 있으므로 끝 몇 바이트는 버려 가며 맞춰 본다
    static func decode(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data.prefix(data.count & ~1), encoding: .utf16) ?? String(decoding: data, as: UTF8.self)
        }
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))
        for enc in [String.Encoding.utf8, cp949] {
            for cut in 0...3 where data.count > cut {
                if let s = String(data: data.dropLast(cut), encoding: enc) { return s }
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    final class Coordinator { var loaded: URL? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSTextView.scrollableTextView()
        sv.drawsBackground = false
        sv.scrollerStyle = .overlay
        let tv = sv.documentView as! NSTextView
        tv.isEditable = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 14, height: 14)
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard context.coordinator.loaded != url, let tv = sv.documentView as? NSTextView else { return }
        context.coordinator.loaded = url
        let url = url
        DispatchQueue.global(qos: .userInitiated).async {
            let h = try? FileHandle(forReadingFrom: url)
            let data = (try? h?.read(upToCount: Self.limit)) ?? nil
            try? h?.close()
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let head = data.map(Self.decode) ?? "이 파일을 열 수 없습니다"
            let mb = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
            DispatchQueue.main.async {
                guard context.coordinator.loaded == url else { return }
                let out = NSMutableAttributedString(string: head, attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
                    .foregroundColor: NSColor.white.withAlphaComponent(0.85),
                ])
                out.append(NSAttributedString(string: "\n\n… 앞부분 \(Self.limit / 1024)KB 만 보여줍니다 (전체 \(mb))", attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: NSColor.white.withAlphaComponent(0.5),
                ]))
                tv.textStorage?.setAttributedString(out)
            }
        }
    }
}

/// 그 밖의 원본은 훑어보기(QLPreviewView)로 (docx·doc·HWP 등 macOS 훑어보기가 아는 형식)
private struct FilePreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let v = WheelQLView(frame: .zero, style: .normal)!
        v.autostarts = true
        v.shouldCloseWithWindow = true
        return v
    }

    func updateNSView(_ v: QLPreviewView, context: Context) {
        if (v.previewItem as? NSURL) as URL? != url { v.previewItem = url as NSURL }
    }

    /// 다른 파일로 넘어갈 때만 직접 닫는다. 창이 닫히면서 없어질 때는 훑어보기가 스스로 닫히므로
    /// (shouldCloseWithWindow) 여기서 또 닫으면 훑어보기가 앱을 강제 종료시킨다
    static func dismantleNSView(_ v: QLPreviewView, coordinator: ()) {
        if v.window != nil, v.previewItem != nil { v.close() }
    }
}

/// 훑어보기 화면의 실제 내용은 다른 프로세스가 그린다(안쪽 NSRemoteView).
/// 그런데 겉 틀(QLPreviewView)이 마우스 위치를 자기 것으로 가로채서 휠이 안쪽까지 가지 않으므로,
/// 마우스 위치를 안쪽 원격 화면으로 돌려 준다 (휠·클릭·글자 선택이 동작하도록)
private final class WheelQLView: QLPreviewView {
    private var remote: NSView? {
        func find(_ v: NSView) -> NSView? {
            if v is NSScrollView { return v }
            if NSStringFromClass(type(of: v)).contains("RemoteView") { return v }
            for c in v.subviews { if let r = find(c) { return r } }
            return nil
        }
        return subviews.lazy.compactMap(find).first
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let h = super.hitTest(point)
        guard h === self, let r = remote, let sup = r.superview else { return h }
        return r.hitTest(sup.convert(point, from: superview)) ?? h
    }
}

/// 쪽 구분선 표시 (복사할 때 빠진다)
private extension NSAttributedString.Key {
    static let pageBreak = NSAttributedString.Key("DragOnPageBreak")
}

/// 복사할 때 쪽 구분선을 빼는 텍스트 화면
private final class PageTextView: NSTextView {
    override func copy(_ sender: Any?) {
        guard let storage = textStorage else { return super.copy(sender) }
        var out = ""
        for r in selectedRanges.map(\.rangeValue) where r.length > 0 {
            storage.enumerateAttribute(.pageBreak, in: r) { v, sub, _ in
                if v == nil { out += (storage.string as NSString).substring(with: sub) }
            }
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(out, forType: .string)
    }
}

/// 원문 글자 (모든 쪽을 이어서). 고를 수 있지만 고칠 수는 없다
private struct PlainText: NSViewRepresentable {
    let pages: [String]
    let monospaced: Bool
    @Binding var page: Int
    let jump: (page: Int, id: UUID)?

    final class Coordinator: NSObject {
        var parent: PlainText
        var shown: [String]?
        var starts: [Int] = [0]
        var lastJump: UUID?
        weak var textView: NSTextView?
        init(_ p: PlainText) { parent = p }

        /// 휠로 스크롤하면 화면 맨 위 글자가 몇 쪽인지 알려준다
        @objc func scrolled(_ n: Notification) {
            guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer, starts.count > 1 else { return }
            let top = tv.visibleRect.minY - tv.textContainerInset.height + 8
            let glyph = lm.glyphIndex(for: NSPoint(x: 0, y: max(0, top)), in: tc)
            let ch = lm.characterIndexForGlyph(at: glyph)
            let i = (starts.lastIndex { $0 <= ch } ?? 0)
            if i != parent.page { DispatchQueue.main.async { self.parent.page = i } }
        }

        func scroll(to page: Int) {
            guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer,
                  starts.indices.contains(page) else { return }
            if page == 0 { tv.scroll(.zero); return }
            let g = lm.glyphIndexForCharacter(at: min(starts[page], max(0, (tv.string as NSString).length - 1)))
            let rect = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
            tv.scroll(NSPoint(x: 0, y: max(0, rect.minY + tv.textContainerInset.height - 44)))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.drawsBackground = false
        sv.scrollerStyle = .overlay
        let tv = PageTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainerInset = NSSize(width: 18, height: 44)  // 위쪽 쪽 버튼 자리
        sv.documentView = tv
        context.coordinator.textView = tv
        sv.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.scrolled(_:)),
                                               name: NSView.boundsDidChangeNotification, object: sv.contentView)
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        let tv = sv.documentView as! NSTextView
        if c.shown != pages {
            c.shown = pages
            let para = NSMutableParagraphStyle()
            para.lineSpacing = monospaced ? 2 : 5
            let body: [NSAttributedString.Key: Any] = [
                .font: monospaced ? NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular) : NSFont.systemFont(ofSize: 14.5),
                .foregroundColor: NSColor.white.withAlphaComponent(0.92),
                .paragraphStyle: para,
            ]
            let center = NSMutableParagraphStyle()
            center.alignment = .center
            let sep: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.4),
                .paragraphStyle: center,
                .pageBreak: true,
            ]
            let out = NSMutableAttributedString()
            var starts: [Int] = []
            for (i, p) in pages.enumerated() {
                if i > 0 {
                    // 구분선은 복사에서 빠지지만, 쪽 사이 줄바꿈은 남긴다
                    out.append(NSAttributedString(string: "\n\n", attributes: body))
                    out.append(NSAttributedString(string: "────────  \(i + 1)쪽  ────────\n\n", attributes: sep))
                }
                starts.append(out.length)
                out.append(Self.wrapped(p, body: body))
            }
            c.starts = starts
            tv.textStorage?.setAttributedString(out)
            tv.scroll(.zero)
        }
        if let j = jump, j.id != c.lastJump {
            c.lastJump = j.id
            c.scroll(to: j.page)
        }
    }

    static func dismantleNSView(_ sv: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    /// 아주 긴 줄(줄바꿈 없는 JSON 등)은 화면에서만 잘게 나눈다. 나눈 자리의 줄바꿈은 복사에서 빠진다(.pageBreak).
    /// 문단 하나가 수 MB 면 글자 상자가 그 문단을 한 번에 배치하느라 수 초 동안 창이 멈춘다 (10MB: 5.7초 → 0.07초)
    static func wrapped(_ text: String, body: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let limit = MarkdownHTML.longPara
        guard text.utf8.count > limit else { return NSAttributedString(string: text, attributes: body) }
        var soft = body
        soft[.pageBreak] = true
        let out = NSMutableAttributedString()
        var buf = ""  // 이어 붙일 보통 글자 (조각마다 따로 붙이면 줄 많은 문서에서 느림)
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            if i > 0 { buf += "\n" }
            guard line.utf8.count > limit / 2 else { buf += line; continue }
            for (j, piece) in MarkdownHTML.cut(line, max: limit / 2).enumerated() {
                if j > 0 {
                    out.append(NSAttributedString(string: buf, attributes: body)); buf = ""
                    out.append(NSAttributedString(string: "\n", attributes: soft))
                }
                buf += piece
            }
        }
        out.append(NSAttributedString(string: buf, attributes: body))
        return out
    }
}

/// 미리 띄워 둔 웹 화면. 웹 화면은 처음 띄울 때 뒤에서 프로세스 여러 개가 새로 떠서 0.3~0.8초 걸리므로,
/// 앱이 켜질 때 하나를 만들어 두었다가 결과 창이 가져가고, 가져가면 다음 것을 다시 만들어 둔다.
/// 캐시 저장소도 하나를 같이 써서 네트워크 프로세스를 창마다 새로 띄우지 않는다 (디스크에는 남기지 않음)
enum WebWarmer {
    private static let store = WKWebsiteDataStore.nonPersistent()
    private static var spare: PreviewWebView?

    private static func make() -> PreviewWebView {
        let cfg = WKWebViewConfiguration()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        cfg.websiteDataStore = store
        cfg.userContentController = WKUserContentController()
        let v = PreviewWebView(frame: .zero, configuration: cfg)
        v.setValue(false, forKey: "drawsBackground")  // 카드 배경이 비치도록
        v.loadHTMLString("<html></html>", baseURL: nil)  // 빈 쪽을 열어 그리기 프로세스까지 띄워 둔다
        return v
    }

    static func prewarm() {
        if spare == nil { spare = make() }
    }

    /// 미리 띄운 것을 내준다 (없으면 새로). 다음 창을 위해 잠시 뒤 또 하나 만들어 둔다
    static func take() -> PreviewWebView {
        let v = spare ?? make()
        spare = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { prewarm() }
        return v
    }
}

/// 서식 미리보기 웹 화면. 아주 큰 결과에서 ⌘A 를 웹 화면에 맡기면 화면 밖에 미뤄 둔 내용까지
/// 전부 그리느라 10초 넘게 멈추므로, 큰 결과일 때는 "모두 선택"을 앱이 받아 화면만 선택된 색으로 칠한다.
/// ⌘C 는 원래 결과 창의 "결과 복사" 단축키라 결과 전체가 복사된다. 클릭하면 칠한 것이 풀린다
final class PreviewWebView: WKWebView {
    static let bigDocument = 1_000_000
    /// 큰 결과인지 (작은 결과는 웹 화면의 보통 모두 선택)
    var isBig = false { didSet { setAllSelected(false) } }
    private var allSelected = false

    private func setAllSelected(_ on: Bool) {
        guard on != allSelected else { return }
        allSelected = on
        let js = on ? "window.getSelection().removeAllRanges(); document.body.classList.add('allsel')"
                    : "document.body && document.body.classList.remove('allsel')"
        evaluateJavaScript(js, in: nil, in: .defaultClient, completionHandler: nil)
    }

    override func selectAll(_ sender: Any?) {
        if isBig { setAllSelected(true) } else { super.selectAll(sender) }
    }

    override func mouseDown(with event: NSEvent) {
        setAllSelected(false)
        super.mouseDown(with: event)
    }
}

/// 서식 미리보기 (모든 쪽을 이어서, 쪽 사이에 "2쪽" 구분선. 구분선은 고르기·복사에서 빠짐)
private struct MarkdownWeb: NSViewRepresentable {
    let pages: [String]
    @Binding var page: Int
    let jump: (page: Int, id: UUID)?

    /// 스크롤할 때 화면 맨 위 쪽 번호를 앱에 알려주는 스크립트.
    /// 문서 안의 스크립트는 막혀 있고(allowsContentJavaScript = false), 이것만 앱 전용 공간에서 돈다
    static let tracker = """
    (function(){
      var last = -1;
      function cur(){
        var s = document.querySelectorAll('section.pg'), i = 0;
        for (var k = 0; k < s.length; k++) { if (s[k].getBoundingClientRect().top <= 60) i = k; }
        return i;
      }
      // 화면 밖 묶음의 높이 어림값을 맞춘다: 첫 화면에 그려진 묶음의 바이트당 높이로 나머지를 계산
      // (글자 수로만 어림하면 30% 넘게 틀려서 처음 스크롤할 때 스크롤바 길이가 계속 바뀐다)
      // 웹 화면 크기가 정해지기 전에 재면 높이가 엉뚱하게 나와 내용이 안 보이므로, 크기가 정상일 때만,
      // 페이지를 다 읽고 한 번 그린 뒤에 잰다. 바이트당 높이가 말이 안 되면 쓰지 않는다
      function fit(){
        if (innerWidth < 200 || innerHeight < 100) return;
        var cs = document.querySelectorAll('.ck'), best = 0;
        for (var i = 0; i < cs.length && i < 4; i++) {
          var b = +cs[i].dataset.b, r = cs[i].getBoundingClientRect();
          if (b > 2000 && r.top < innerHeight) best = r.height / b;
        }
        if (!(best > 0.02 && best < 2)) return;
        for (var k = 0; k < cs.length; k++)
          cs[k].style.containIntrinsicSize = 'auto ' + Math.max(24, Math.round(cs[k].dataset.b * best)) + 'px';
      }
      window.addEventListener('load', function(){ requestAnimationFrame(function(){ requestAnimationFrame(fit); }); });
      var rt; window.addEventListener('resize', function(){ clearTimeout(rt); rt = setTimeout(fit, 200); });
      window.addEventListener('scroll', function(){
        var i = cur();
        if (i !== last) { last = i; window.webkit.messageHandlers.page.postMessage(i); }
      }, {passive: true});
    })();
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: MarkdownWeb
        var shown: [String]?
        var lastJump: UUID?
        var pendingJump: Int?
        var loaded = false
        /// 지금 기다리는 페이지 열기. 미리 띄울 때 연 빈 쪽의 완료 알림은 무시한다
        var navigation: WKNavigation?
        init(_ p: MarkdownWeb) { parent = p }

        // 링크는 창 안이 아니라 기본 브라우저로 연다
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard navigation == self.navigation else { return }
            loaded = true
            if let p = pendingJump { pendingJump = nil; scroll(webView, to: p) }
        }

        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let i = message.body as? Int, i != parent.page else { return }
            parent.page = i
        }

        func scroll(_ v: WKWebView, to page: Int) {
            guard loaded else { pendingJump = page; return }
            let js = page == 0 ? "window.scrollTo(0,0)" : "document.getElementById('p\(page + 1)').scrollIntoView()"
            v.evaluateJavaScript(js, in: nil, in: .defaultClient, completionHandler: nil)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let v = WebWarmer.take()
        let ucc = v.configuration.userContentController  // 웹 화면마다 따로라 여기에 붙여도 다른 창에 안 섞인다
        ucc.addUserScript(WKUserScript(source: Self.tracker, injectionTime: .atDocumentEnd,
                                       forMainFrameOnly: true, in: .defaultClient))
        ucc.add(context.coordinator, contentWorld: .defaultClient, name: "page")
        v.navigationDelegate = context.coordinator
        return v
    }

    func updateNSView(_ v: WKWebView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if c.shown != pages {
            c.shown = pages
            (v as? PreviewWebView)?.isBig = pages.reduce(0) { $0 + $1.utf8.count } > PreviewWebView.bigDocument
            c.loaded = false
            c.navigation = v.loadHTMLString(MarkdownHTML.pages(pages), baseURL: nil)
        }
        if let j = jump, j.id != c.lastJump {
            c.lastJump = j.id
            c.scroll(v, to: j.page)
        }
    }

    static func dismantleNSView(_ v: WKWebView, coordinator: Coordinator) {
        v.configuration.userContentController.removeAllScriptMessageHandlers()  // 서로 붙잡아 메모리가 남지 않게
    }
}
