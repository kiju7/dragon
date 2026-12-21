import AppKit
import SwiftUI

/// 시스템 설정의 권한 화면을 열고, 그 창 오른쪽(자리가 없으면 왼쪽)에 붙어 다니는 작은 안내 창.
/// 시스템 설정을 닫거나, 허용을 확인하면 저절로 닫힌다
final class PaneGuide {
    static let shared = PaneGuide()

    enum Kind { case fullDisk, finder }

    private var panel: NSPanel?
    private var timer: Timer?
    private var kind: Kind = .fullDisk
    private var shownAt = Date()
    private var sawSettings = false

    func show(_ kind: Kind) {
        close()
        self.kind = kind
        Access.openPane(kind == .fullDisk ? Access.fullDiskAnchor : "Privacy_Automation")

        let host = NSHostingView(rootView: PaneGuideView(kind: kind) { [weak self] in self?.close() })
        host.frame.size = host.fittingSize
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isMovableByWindowBackground = true
        p.isReleasedWhenClosed = false
        p.appearance = NSAppearance(named: .darkAqua)
        p.contentView = GlassBackground.make(cornerRadius: 18, content: host)
        panel = p
        shownAt = Date()
        sawSettings = false
        follow()
        p.orderFrontRegardless()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.follow() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func close() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
    }

    /// 시스템 설정 창을 따라 자리를 옮긴다
    private func follow() {
        guard let panel else { return }
        if kind == .finder, Access.finderAutomation() == .allowed { close(); return }
        guard let frame = Self.settingsWindowFrame() else {
            // 처음 몇 초는 시스템 설정이 뜨는 중일 수 있다. 떴다가 사라졌으면 닫는다
            if sawSettings || Date().timeIntervalSince(shownAt) > 6 { close() }
            else if !panel.isVisible || panel.frame.origin == .zero { panel.center() }
            return
        }
        sawSettings = true
        let size = panel.frame.size
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) }?.visibleFrame
            ?? NSScreen.main?.visibleFrame ?? .zero
        var x = frame.maxX + 12
        if x + size.width > screen.maxX { x = frame.minX - 12 - size.width }
        if x < screen.minX { x = frame.maxX - size.width - 16 }  // 양옆에 자리가 없으면 창 안쪽 오른쪽 위
        let y = min(frame.maxY - size.height, screen.maxY - size.height)
        let origin = NSPoint(x: x, y: max(y, screen.minY))
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    /// 시스템 설정의 가장 큰 창 (Cocoa 좌표). 창 위치·크기는 화면 기록 권한 없이 읽을 수 있다
    private static func settingsWindowFrame() -> NSRect? {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences")
            .map(\.processIdentifier))
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let rects: [CGRect] = list.compactMap { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 300 else { return nil }
            return r
        }
        guard let r = rects.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        // CG 좌표(왼쪽 위 기준) → Cocoa 좌표(주 화면 왼쪽 아래 기준)
        let h = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }
}

/// 안내 창 내용
private struct PaneGuideView: View {
    let kind: PaneGuide.Kind
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(kind == .fullDisk ? "전체 디스크 접근" : "자동화")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.1)))
                }
                .buttonStyle(.plain)
            }
            if kind == .fullDisk { fullDisk } else { finder }
        }
        .padding(16)
        .frame(width: 260)
        .environment(\.colorScheme, .dark)
    }

    private var fullDisk: some View {
        VStack(alignment: .leading, spacing: 12) {
            // macOS 27: 주소로는 개인정보 보호 첫 화면까지만 열린다
            let open = Access.newPrivacyPanes ? 1 : 0
            if Access.newPrivacyPanes {
                step(1, "아래쪽의 '전체 디스크 접근 권한'을 누르세요.")
            }
            // 처음 설치하면 목록에 DragOn이 없다: + 로 추가하거나 아이콘을 끌어 넣는다
            step(open + 1, "목록 아래 + 를 누르고 응용 프로그램에서 DragOn을 고르세요.")
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                    .resizable().frame(width: 40, height: 40)
                    .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                    .help("끌어서 목록에 넣기")
                line("이 아이콘을 목록에 끌어 넣어도 돼요.")
            }
            .padding(.leading, 20)
            step(open + 2, "목록의 DragOn을 켜세요.")
            step(open + 3, "DragOn을 다시 열어야 적용돼요.")
            Button { Access.relaunch() } label: {
                Text("DragOn 다시 열기").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(Brand.color)
        }
    }

    private var finder: some View {
        line("DragOn 아래의 Finder를 켜세요. 켜면 이 창은 저절로 닫혀요.")
    }

    private func step(_ n: Int, _ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(.system(size: 12, weight: .semibold)).frame(width: 12)
            Text(s).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func line(_ s: String) -> some View {
        Text(s).font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
