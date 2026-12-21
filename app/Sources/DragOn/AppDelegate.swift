import AppKit
import SwiftUI
import DragOnCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let watcher = DragWatcher()
    /// 실행 중인 확장들 (앱을 끝낼 때 남김없이 멈추려고)
    private var running: [ObjectIdentifier: RunControl] = [:]
    private let panel = RadialPanel()
    private let toast = Toast()
    private var config = Config()
    private var settingsWindow: NSWindow?
    private var settingsModel: SettingsModel?
    private let hotkeys = HotkeyCenter()
    /// 열려 있는 결과 창 (닫힐 때까지 붙잡아 둔다)
    private var resultWindows: [ResultWindowController] = []

    /// 동시에 열어 둘 결과 패널 수. 넘으면 가장 오래된 것을 닫는다 (메모리가 쌓이지 않게)
    private let maxResultWindows = 5

    func applicationDidFinishLaunching(_ note: Notification) {
        installBundledExtensions()
        Selection.cleanClipboardImages(keep: 0)  // 지난번에 남은 클립보드 이미지 정리
        // 설정 파일이 없으면 처음 실행 (Config.load 가 기본 설정을 만들어 저장한다)
        let firstRun = !FileManager.default.fileExists(atPath: Paths.config.path)
        config = Config.load()
        GlassTint.value = config.glassTint
        GlassTint.watchSystem()
        // 결과 창의 서식 미리보기가 바로 뜨도록 웹 화면을 미리 하나 띄워 둔다 (메모리 약 20MB)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { WebWarmer.prewarm() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Brand.menuBarImage()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        panel.radial.onDrop = { [weak self] slot, files in
            self?.panel.hide()
            self?.activate(slot, files)
        }
        panel.radial.onCancel = { [weak self] in self?.panel.hide() }
        // 빈 칸을 누르면 설정을 열어 그 칸을 채우게 한다
        panel.radial.onEmpty = { [weak self] slot in
            guard let self else { return }
            self.panel.hide()
            self.showSettings(tab: .ring, ring: self.panel.radial.key, slot: slot)
        }
        hotkeys.onFire = { [weak self] action in self?.hotkeyPressed(action) }
        applyHotkeys()
        watcher.onKey = { [weak self] key, files in self?.dragKeyPressed(key, files) }
        watcher.onDragEnd = { [weak self] in
            // 드롭 처리(performDragOperation)가 끝날 시간을 조금 준다
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.panel.hide() }
        }
        watcher.start()
        AppUpdater.shared.start()

        // 처음 실행이면 권한 탭을 열어 켜야 할 것과 순서를 안내한다
        // 권한 안내에서 '다시 열기'로 켜졌으면 권한 탭을 다시 연다
        let showAccess = firstRun || CommandLine.arguments.contains("--show-access")
        if showAccess, ProcessInfo.processInfo.environment["DRAGON_DEMO"] == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.showSettings(tab: .access) }
        }

        // 화면 확인용 DRAGON_DEMO 값: ring, ring-png:<경로>, toast-png:<경로>, toast:<문구>,
        // settings, run:<id>:<파일,…>
        switch ProcessInfo.processInfo.environment["DRAGON_DEMO"] {
        case "ring":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.openRing(.shift, [URL(fileURLWithPath: "/tmp/demo.csv")])
                self.panel.radial.hovered = 0
            }
        case let v? where v.hasPrefix("ring-png:"):
            // 원형 메뉴를 PNG로 그리고 종료
            let path = String(v.dropFirst("ring-png:".count))
            // DRAGON_DEMO_RING=launcher: 실행 메뉴 (파일 없음)
            let key = RingKey(rawValue: ProcessInfo.processInfo.environment["DRAGON_DEMO_RING"] ?? "") ?? .shift
            // DRAGON_DEMO_TINT=0~1: 유리 불투명도 (0 투명)
            if let t = Double(ProcessInfo.processInfo.environment["DRAGON_DEMO_TINT"] ?? "") { GlassTint.value = t }
            let demoFile = ProcessInfo.processInfo.environment["DRAGON_DEMO_FILE"] ?? "/tmp/demo.csv"
            let files = key == .launcher ? [] : [URL(fileURLWithPath: demoFile)]
            panel.show(key: key, slots: slots(for: key, files: files), files: files, clickMode: key == .launcher)
            panel.radial.hovered = 0
            // DRAGON_DEMO_EXPAND=1: 0번 칸의 세부 동작을 펼친 모습
            if ProcessInfo.processInfo.environment["DRAGON_DEMO_EXPAND"] != nil {
                panel.radial.toggleExpand()
                panel.radial.hovered = 1
            }
            // 유리 재질은 이미지로 안 그려지므로, 바탕 무늬 + 칸 모양의 흐린 회색으로 비슷하게 흉내 낸다
            let view = panel.radial
            let img = NSImage(size: view.bounds.size, flipped: false) { r in
                NSColor(srgbRed: 0.16, green: 0.24, blue: 0.45, alpha: 1).setFill(); r.fill()
                NSColor(srgbRed: 0.55, green: 0.3, blue: 0.75, alpha: 1).setFill()
                NSBezierPath(ovalIn: NSRect(x: r.midX, y: r.midY, width: r.width, height: r.height)).fill()
                let mask = view.shapeMask()
                let glass = NSImage(size: r.size, flipped: false) { gr in
                    NSColor(white: 0.32, alpha: 0.55 + 0.4 * GlassTint.effective).setFill(); gr.fill()
                    mask.draw(in: gr, from: .zero, operation: .destinationIn, fraction: 1)
                    return true
                }
                glass.draw(in: r)
                if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    rep.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
                }
                return true
            }
            if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            exit(0)
        case let v? where v.hasPrefix("toast-png:"):
            Toast.renderDemo(to: String(v.dropFirst("toast-png:".count)))
            exit(0)
        case let v? where v.hasPrefix("toast:"):
            // 알림 모양 확인: toast:<문구> (문구가 "!" 로 시작하면 실패 알림)
            let msg = String(v.dropFirst(6))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.toast.show(msg.hasPrefix("!") ? String(msg.dropFirst()) : msg, isError: msg.hasPrefix("!"))
            }
        case "guide":
            // 권한 안내 창: 시스템 설정을 열고 옆에 붙인다
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { PaneGuide.shared.show(.fullDisk) }
        case "settings":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.openSettings() }
        case let v? where v.hasPrefix("run:"):
            // 확장을 바로 실행: run:<id>:<파일1>,<파일2>
            let parts = v.dropFirst(4).split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2, let ext = find(parts[0]) {
                let files = parts[1].split(separator: ",").map { URL(fileURLWithPath: String($0)) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.run(ext, files) }
            }
        default: break
        }
    }

    /// 앱을 끝낼 때 실행 중인 확장(과 그 자식 프로그램)을 모두 멈춘다
    func applicationWillTerminate(_ notification: Notification) {
        running.values.forEach { $0.cancel() }
        hotkeys.clear()
    }

    /// 앱에 들어 있는 기본 확장 중 아직 설치되지 않은 것을 설치한다
    private func installBundledExtensions() {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("extensions"),
              let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return }
        let have = Set(Library.installed().map(\.id))
        for item in items where !have.contains(item.lastPathComponent) {
            _ = try? Library.install(fromDirectory: item)
        }
    }

    /// 설치된 확장 (사용자가 바꾼 받는 확장자 적용)
    private func find(_ id: String) -> InstalledExtension? {
        Library.find(id).map(config.effective)
    }

    /// 파일을 끄는 도중 수정키를 눌렀을 때: 메뉴가 떠 있으면 펼치기 키로 세부 동작 펼치기/돌아가기,
    /// 아니면 드래그 키로 원형 메뉴 열기 (두 키가 같으면 처음엔 열고, 한 번 더 누르면 펼친다)
    private func dragKeyPressed(_ key: UInt32, _ files: [URL]) {
        let ringOpen = panel.isVisible && panel.alphaValue > 0.5 && !panel.radial.clickMode
        if ringOpen {
            if key == config.expandKey.map({ DragKey.normalize($0.keyCode) }) { panel.radial.toggleExpand() }
        } else if key == config.dragKey.map({ DragKey.normalize($0.keyCode) }) {
            openRing(.shift, files)
        }
    }

    private func openRing(_ key: RingKey, _ files: [URL], clickMode: Bool = false) {
        panel.radial.dragKey = config.dragKey
        panel.radial.expandKey = config.expandKey
        // 칸이 모두 비어 있어도 연다: 빈 칸을 누르면 설정에서 바로 채울 수 있다
        let slots = slots(for: key, files: files)
        panel.show(key: key, slots: slots, files: files, clickMode: clickMode)
    }

    /// 원형 메뉴 칸들 (지금 파일로 쓸 수 있는 칸만 켠다)
    private func slots(for key: RingKey, files: [URL]) -> [RadialView.Slot] {
        config.items(for: key).map { item in
            if case .ext(let id) = item { return .make(item, ext: find(id), files: files) }
            return .make(item, ext: nil, files: files)
        }
    }

    /// 칸 하나를 실행: 확장 / 앱 열기 / 단축어
    private func activate(_ slot: RadialView.Slot, _ files: [URL]) {
        switch slot.item {
        case .empty: break
        case .ext:
            if let ext = slot.ext { run(ext, files, action: slot.action?.id) }
        case .app(let path):
            openApp(path, files)
        case .shortcut(let name):
            runShortcut(name, files)
        case .share(let id):
            share(id, files)
        }
    }

    /// macOS 공유: AirDrop 은 받을 기기 고르는 창을 바로, picker 는 마우스 자리에 공유 메뉴를 띄운다
    private func share(_ id: String, _ files: [URL]) {
        guard !files.isEmpty else { return }
        NSApp.activate(ignoringOtherApps: true)
        switch id {
        case "airdrop":
            guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: files) else {
                toast.show("AirDrop 을 쓸 수 없습니다 (Wi‑Fi·Bluetooth 가 꺼져 있거나 보낼 수 없는 항목)", isError: true)
                return
            }
            service.perform(withItems: files)
        case "picker":
            SharePicker.show(files)
        default:
            toast.show("알 수 없는 공유 칸입니다: \(id)", isError: true)
        }
    }

    /// 앱 실행. 파일이 있으면 그 앱으로 연다 (터미널 앱이면 파일이 있는 폴더를 연다)
    private func openApp(_ path: String, _ files: [URL]) {
        let app = URL(fileURLWithPath: path)
        let name = SlotLook.name(.app(path), nil)
        guard FileManager.default.fileExists(atPath: path) else {
            toast.show("\(name): 앱을 찾을 수 없습니다 (지웠거나 옮겼을 수 있어요)", isError: true)
            return
        }
        let conf = NSWorkspace.OpenConfiguration()
        conf.activates = true
        let done: (NSRunningApplication?, Error?) -> Void = { [weak self] _, error in
            guard let error else { return }
            DispatchQueue.main.async { self?.toast.show("\(name) 열기 실패: \(error.localizedDescription)", isError: true) }
        }
        if files.isEmpty {
            NSWorkspace.shared.openApplication(at: app, configuration: conf, completionHandler: done)
        } else {
            let targets = SlotItem.openTargets(files, bundleID: Bundle(url: app)?.bundleIdentifier)
            NSWorkspace.shared.open(targets, withApplicationAt: app, configuration: conf, completionHandler: done)
        }
    }

    /// macOS 단축어 실행. 파일이 있으면 단축어 입력으로 넘긴다
    private func runShortcut(_ name: String, _ files: [URL]) {
        toast.show("\(name) 실행 중…")
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try Shortcuts.run(name, files: files)
                DispatchQueue.main.async { self.toast.show("✓ \(name) 완료") }
            } catch {
                DispatchQueue.main.async { self.toast.show("\(name) 실패: \(error.localizedDescription)", isError: true) }
            }
        }
    }

    // MARK: 단축키

    /// 설정의 단축키를 등록한다. 설치되지 않은 확장의 단축키는 건너뛴다
    private func applyHotkeys() {
        // 파일을 끄는 도중에 지켜볼 키 (끌 때 키, 펼치기 키)
        watcher.keys = Set([config.dragKey, config.expandKey].compactMap { $0.map { DragKey.normalize($0.keyCode) } })
        let installed = Set(Library.installed().map(\.id))
        let active = config.hotkeys.filter { action, _ in
            if case .run(let id) = HotkeyAction(action) { return installed.contains(id) }
            return true
        }
        let failed = hotkeys.update(active)
        if !failed.isEmpty {
            toast.show("단축키를 등록하지 못했습니다 (다른 앱이 사용 중): \(failed.joined(separator: ", "))", isError: true)
        }
    }

    /// 확장 단축키: Finder에서 고른 파일(없으면 클립보드의 파일·이미지)로 실행.
    /// 원형 메뉴 단축키: Finder에서 고른 파일 → 없으면 실행 메뉴(채워져 있을 때) → 없으면 클립보드 파일 순
    private func hotkeyPressed(_ action: String) {
        let hint = "Finder에서 파일을 고르거나, 파일·이미지를 복사한 뒤 단축키를 눌러 주세요"
        switch HotkeyAction(action) {
        case .ring(.launcher):
            openRing(.launcher, [], clickMode: true)
        case .ring(let key):
            let finder: [URL]
            do { finder = try Selection.finder() } catch {
                toast.show((error as? Selection.FinderError)?.message ?? "\(error)", isError: true)
                return
            }
            if !finder.isEmpty { openRing(key, finder, clickMode: true); return }
            if config.hasLauncher { openRing(.launcher, [], clickMode: true); return }
            let clip = Selection.clipboard()
            // 고른 파일도 클립보드 파일도 없으면 빈 실행 메뉴라도 연다 (빈 칸을 눌러 앱·단축어를 채울 수 있게)
            openRing(clip.isEmpty ? .launcher : key, clip, clickMode: true)
        case .run(let id):
            let files: [URL]
            do { files = try Selection.current() } catch {
                toast.show((error as? Selection.FinderError)?.message ?? "\(error)", isError: true)
                return
            }
            guard !files.isEmpty else { toast.show(hint, isError: true); return }
            guard let ext = find(id) else {
                toast.show("설치되지 않은 확장입니다: \(id)", isError: true)
                return
            }
            run(ext, files)
        }
    }

    private func run(_ ext: InstalledExtension, _ files: [URL], action: String? = nil) {
        let accepted = files.filter { ext.manifest.accepts(ext: $0.pathExtension) }
        guard !accepted.isEmpty else {
            toast.show("\(ext.manifest.name): 받을 수 있는 파일이 없습니다", isError: true)
            return
        }
        var options = config.userOptions(for: ext.id)
        // 세부 동작은 옵션 "action" 으로 넘긴다. 원형 메뉴에서 고르지 않았으면 설정의 기본 동작
        if let action { options["action"] = action }
        let actionName = (options["action"] as? String).flatMap { id in ext.manifest.actions?.first { $0.id == id }?.name }
        let title = actionName.map { "\(ext.manifest.name) · \($0)" } ?? ext.manifest.name
        let preview = ext.manifest.permissions.contains("preview")
        let skipped = files.count - accepted.count
        // 결과 패널이 바로 뜨는 확장은 "실행 중" 알림을 생략한다 (패널에 진행 상황이 보임)
        if skipped > 0 {
            toast.show("받을 수 없는 파일 \(skipped)개는 빼고 실행합니다")
        } else if !preview {
            toast.show("\(title) 실행 중…")
        }

        let control = RunControl()
        running[ObjectIdentifier(control)] = control

        // preview 권한이 있으면 결과 창을 먼저 열고, 파일마다 결과가 오는 대로 채운다
        var results: ResultModel?
        if preview {
            let model = ResultModel(extName: title, files: accepted)
            let wc = ResultWindowController(model: model)
            wc.onClose = { [weak self, weak wc] in
                control.cancel()  // 결과 창을 닫으면 아직 도는 작업도 멈춘다
                self?.resultWindows.removeAll { $0 === wc }
            }
            resultWindows.append(wc)
            while resultWindows.count > maxResultWindows { resultWindows.removeFirst().close() }
            wc.present()
            results = model
        }

        DispatchQueue.global(qos: .userInitiated).async {
            var lastNote: String?
            do {
                let r = try Runner.run(ext, files: accepted, options: options, onNotify: { lastNote = $0 },
                                       onResult: { item in DispatchQueue.main.async { results?.add(item) } },
                                       control: control)
                DispatchQueue.main.async {
                    self.running[ObjectIdentifier(control)] = nil
                    if let results {
                        results.finish(error: nil)  // 결과는 패널이 보여주므로 알림은 결과가 하나도 없을 때만
                        if results.entries.isEmpty { self.toast.show("✓ " + (lastNote ?? "\(title) 완료")) }
                    } else {
                        self.toast.show("✓ " + (lastNote ?? "\(title): 파일 \(r.outputs.count)개 만듦"))
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.running[ObjectIdentifier(control)] = nil
                    if control.cancelled { return }  // 사용자가 닫아서 멈춘 것: 알림 없음
                    results?.finish(error: error.localizedDescription)
                    self.toast.show("\(title) 실패: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    // MARK: 메뉴바 메뉴

    @MainActor func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let rel = AppUpdater.shared.available {
            menu.addItem(withTitle: "업데이트 v\(rel.version) 설치…", action: #selector(installUpdate), keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "설정…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "확장 폴더 열기", action: #selector(openFolder), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "업데이트 확인…", action: #selector(checkUpdate), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @MainActor @objc private func installUpdate() { AppUpdater.shared.install() }
    @MainActor @objc private func checkUpdate() { AppUpdater.shared.checkManually() }

    @objc private func openFolder() {
        try? FileManager.default.createDirectory(at: Paths.extensions, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Paths.extensions)
    }

    @objc private func openSettings() { showSettings() }

    /// 설정 창 열기. tab 을 주면 그 탭으로, slot 을 주면 그 원형 메뉴 칸의 고르기 창까지 띄운다
    private func showSettings(tab: SettingsView.Tab? = nil, ring: RingKey? = nil, slot: Int? = nil) {
        if settingsWindow == nil {
            let model = SettingsModel(config: config)
            model.onChange = { [weak self] c in
                self?.config = c
                GlassTint.value = c.glassTint
                self?.applyHotkeys()
            }
            // 단축키를 새로 누르는 동안에는 기존 단축키가 가로채지 않게 잠시 끈다
            model.onRecording = { [weak self] recording in
                if recording { self?.hotkeys.clear() } else { self?.applyHotkeys() }
            }
            // 결과 창과 같은 모양: 제목 막대 없이 유리 배경, 신호등 버튼은 왼쪽 위
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 660),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "DragOn 설정"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.appearance = NSAppearance(named: .darkAqua)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.minSize = NSSize(width: 760, height: 650)
            w.contentView = GlassBackground.make(cornerRadius: 26, content: NSHostingView(rootView: SettingsView(model: model)))
            w.isReleasedWhenClosed = false
            settingsWindow = w
            settingsModel = model
        }
        // 설정 창이 열려 있어도 Dock 에는 나오지 않는다 (메뉴 막대 전용 앱 그대로)
        settingsModel?.reloadInstalled()
        if let tab { settingsModel?.tab = tab }
        if let ring {
            settingsModel?.key = ring == .launcher ? .launcher : .shift
            if ring == .launcher, settingsModel?.shortcuts.isEmpty == true { settingsModel?.loadShortcuts() }
        }
        if let slot { settingsModel?.openSlot = slot }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
