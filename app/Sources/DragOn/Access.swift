import AppKit
import ServiceManagement
import SwiftUI
import DragOnCore

/// macOS 권한 확인과 시스템 설정 열기. 앱이 직접 켤 수는 없어서, 상태를 보여주고 그 자리를 열어 준다
enum Access {
    /// macOS 27 에도 '전체 디스크 접근 권한' 화면은 개인정보 보호 및 보안 첫 화면 아래쪽에 따로 있다.
    /// 다만 Privacy_AllFiles 주소가 그 화면까지 들어가지 못하고 첫 화면만 열어서, 안내 창이 그 항목을 누르라고 알려 준다.
    /// '시스템 및 앱 보호 기능 오버라이드'는 손쉬운 사용 권한, '파일 및 폴더'의 + 는 폴더별 권한이라 둘 다 전체 디스크 접근이 아니다
    static let newPrivacyPanes = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    static let fullDiskAnchor = "Privacy_AllFiles"

    /// 전체 디스크 접근이 켜져 있는지: 그 권한이 있어야만 읽히는 파일을 열어 본다.
    /// macOS 27 에는 사용자 폴더의 TCC.db 가 없어서, 여러 곳 중 하나라도 열리면 켜진 것으로 본다
    static func hasFullDiskAccess() -> Bool {
        let home = NSHomeDirectory()
        let probes = [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            home + "/Library/Application Support/com.apple.TCC/TCC.db",
            home + "/Library/Safari/Bookmarks.plist",
            home + "/Library/Safari/History.db",
        ]
        for path in probes {
            let fd = open(path, O_RDONLY)
            if fd >= 0 { close(fd); return true }
        }
        return false
    }

    enum FinderState { case allowed, denied, notAsked, unknown }

    /// Finder 제어(자동화) 허용 상태. ask 가 true 면 아직 안 물었을 때 macOS 허용 창을 띄운다 (응답할 때까지 멈추므로 백그라운드에서)
    static func finderAutomation(ask: Bool = false) -> FinderState {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        guard let desc = target.aeDesc else { return .unknown }
        switch AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask) {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return .unknown  // Finder 가 꺼져 있는 등
        }
    }

    static func openPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 전체 디스크 접근은 앱을 다시 열어야 적용된다: 잠시 뒤 다시 여는 셸을 띄우고 끝낸다
    static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // 다시 열리면 설정의 권한 탭을 바로 보여준다
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\" --args --show-access", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}

/// 설정 > 권한 탭. 권한마다 켜짐/꺼짐과 버튼 하나
struct AccessView: View {
    @ObservedObject var model: SettingsModel
    @State private var fullDisk = Access.hasFullDiskAccess()
    @State private var finder = Access.finderAutomation()
    @State private var asking = false
    @State private var login = SMAppService.mainApp.status
    @State private var loginError: String?
    /// 시스템 설정에서 켜고 돌아오는 동안 상태를 자주 다시 본다
    private let tick = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                fullDiskRow
                finderRow
                loginRow
            }
            .padding(.bottom, 4)
        }
        .scrollIndicators(.never)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onReceive(tick) { _ in refresh() }
    }

    private func refresh() {
        fullDisk = Access.hasFullDiskAccess()
        if !asking { finder = Access.finderAutomation() }
        login = SMAppService.mainApp.status
    }

    // MARK: 권한별 줄 (모두 같은 모양: 켜짐/꺼짐 표시 + 버튼 하나)

    private var fullDiskRow: some View {
        row(icon: "externaldrive.fill.badge.checkmark",
            title: "전체 디스크 접근",
            detail: "안 켜도 돼요. 켜 두면 데스크탑·문서·다운로드 같은 폴더의 파일을 처음 쓸 때 묻지 않아요.",
            state: fullDisk ? "켜짐" : "꺼짐", ok: fullDisk, optional: true) {
            Button("설정 열기") { PaneGuide.shared.show(.fullDisk) }
        }
    }

    private var finderRow: some View {
        let on = finder == .allowed
        return row(icon: "macwindow.on.rectangle", title: "Finder 제어 (자동화)",
                   detail: "단축키로 Finder에서 고른 파일을 가져와요.", state: on ? "켜짐" : "꺼짐", ok: on) {
            // 아직 묻지 않았으면 macOS 허용 창을 바로 띄우고, 거절했으면 시스템 설정에서 켜야 한다
            if finder == .denied || on {
                Button("설정 열기") { PaneGuide.shared.show(.finder) }
            } else {
                Button("켜기") { askFinder() }.disabled(asking)
            }
        }
    }

    /// macOS 허용 창을 띄운다. 사용자가 답할 때까지 멈추므로 백그라운드에서
    private func askFinder() {
        asking = true
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.global(qos: .userInitiated).async {
            let s = Access.finderAutomation(ask: true)
            DispatchQueue.main.async {
                asking = false
                finder = s
            }
        }
    }

    /// 로그인할 때 DragOn 자동으로 켜기 (macOS 로그인 항목에 이 앱을 등록)
    private var loginRow: some View {
        let on = login == .enabled
        var detail = "Mac에 로그인하면 DragOn을 자동으로 켜요."
        if !Bundle.main.bundlePath.hasPrefix("/Applications/") { detail += " 응용 프로그램 폴더에 있는 앱만 쓸 수 있어요." }
        if let loginError { detail += "\n\(loginError)" }
        return row(icon: "power", title: "로그인 시 자동 실행", detail: detail,
                   state: on ? "켜짐" : "꺼짐", ok: on, optional: true) {
            if login == .requiresApproval {
                Button("설정 열기") { SMAppService.openSystemSettingsLoginItems() }
            } else {
                Button(on ? "끄기" : "켜기") { setLogin(!on) }
            }
        }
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

    /// optional: 꺼져 있어도 문제가 아닌 항목 (꺼짐을 주황 대신 회색으로)
    private func row<Trailing: View>(icon: String, title: String, detail: String, state: String?, ok: Bool,
                                     optional: Bool = false,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        let color: Color = ok ? .green : (optional ? .gray : .orange)
        return HStack(alignment: .center, spacing: 14) {
            Image(systemName: icon).font(.system(size: 18)).frame(width: 30)
                .foregroundStyle(ok || optional ? Brand.color : .orange)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    if let state {
                        Text(state).font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(color.opacity(0.25)))
                            .foregroundStyle(color)
                    }
                }
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            trailing().controlSize(.regular)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}
