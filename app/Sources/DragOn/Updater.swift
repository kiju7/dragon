import AppKit
import SwiftUI
import DragOnCore

/// DragOn 앱 업데이트 상태. 켤 때와 6시간마다, 설정 창을 열 때 GitHub 릴리즈를 확인한다.
/// 메뉴의 "업데이트 확인…" 은 바로 확인하고 결과를 알려 준다
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    enum Phase: Equatable { case idle, checking, downloading, failed(String) }

    @Published private(set) var available: AppUpdate.Release?
    @Published private(set) var phase: Phase = .idle
    private var lastCheck: Date?
    private var timer: Timer?

    let current = AppUpdate.currentVersion

    func start() {
        Task { await check() }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
            Task { @MainActor in await AppUpdater.shared.check() }
        }
    }

    /// 최근 1분 안에 확인했으면 건너뛴다 (force 면 항상)
    func check(force: Bool = false) async {
        if !force, let lastCheck, Date().timeIntervalSince(lastCheck) < 60 { return }
        guard phase != .downloading else { return }
        phase = .checking
        do {
            available = try await AppUpdate.check(current: current)
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
        lastCheck = Date()
    }

    /// 메뉴의 "업데이트 확인…": 바로 확인해서 새 버전이 있으면 업데이트 창, 없으면 최신이라고 알림
    func checkManually() {
        Task {
            await check(force: true)
            if available != nil { install(); return }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            if case .failed(let e) = phase {
                alert.alertStyle = .warning
                alert.messageText = "업데이트를 확인하지 못했습니다"
                alert.informativeText = e
            } else {
                alert.messageText = "최신 버전입니다"
                alert.informativeText = "DragOn v\(current)"
            }
            alert.runModal()
        }
    }

    /// 새 버전 내용을 보여주고 동의하면 받아서 바꿔 끼우고 다시 켠다
    func install() {
        guard let rel = available else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "DragOn \(rel.version) 으로 업데이트"
        let notes = rel.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        alert.informativeText = "지금 버전: \(current)\n\n" + (notes.isEmpty ? "" : String(notes.prefix(800)) + "\n\n")
            + "받은 뒤 앱이 다시 켜집니다."
        alert.addButton(withTitle: "업데이트")
        alert.addButton(withTitle: "나중에")
        alert.addButton(withTitle: "릴리즈 보기")
        switch alert.runModal() {
        case .alertFirstButtonReturn: break
        case .alertThirdButtonReturn: NSWorkspace.shared.open(rel.pageURL); return
        default: return
        }
        phase = .downloading
        Task {
            do {
                let app = try await AppUpdate.download(rel)
                try AppUpdate.replaceAndRelaunch(with: app)
                NSApp.terminate(nil)
            } catch {
                phase = .failed(error.localizedDescription)
                let a = NSAlert()
                a.alertStyle = .warning
                a.messageText = "업데이트하지 못했습니다"
                a.informativeText = error.localizedDescription
                a.runModal()
            }
        }
    }
}

/// 설정 창 위쪽 막대 오른쪽: 앱 버전 (새 버전이 있으면 업데이트 버튼)
struct AppVersionBadge: View {
    @ObservedObject var updater = AppUpdater.shared

    var body: some View {
        Group {
            if let rel = updater.available {
                Button(action: updater.install) {
                    HStack(spacing: 4) {
                        if updater.phase == .downloading {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.down.circle.fill")
                        }
                        Text(updater.phase == .downloading ? "받는 중…" : "업데이트 v\(rel.version)")
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .foregroundStyle(.white)
                    .background(Capsule().fill(Brand.color))
                }
                .buttonStyle(.plain)
                .disabled(updater.phase == .downloading)
                .help("지금 버전 v\(updater.current)")
            } else {
                Text("v\(updater.current)")
                    .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .help(help)
                    .onTapGesture { Task { await updater.check(force: true) } }
            }
        }
        .task { await updater.check() }
    }

    private var help: String {
        switch updater.phase {
        case .checking: return "업데이트 확인 중…"
        case .failed(let e): return "업데이트 확인 실패: \(e) (눌러서 다시 확인)"
        default: return "최신 버전입니다 (눌러서 다시 확인)"
        }
    }
}
