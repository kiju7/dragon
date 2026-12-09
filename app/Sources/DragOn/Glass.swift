import AppKit
import SwiftUI
import DragOnCore

/// 유리 불투명도 (설정의 '투명도' 슬라이더, Config.glassTint). 바뀌면 changed 알림으로 열린 창·원형 메뉴가 다시 그린다
enum GlassTint {
    static let changed = Notification.Name("DragOnGlassTintChanged")

    static var value: Double = Config.defaultGlassTint {
        didSet { if value != oldValue { NotificationCenter.default.post(name: changed, object: nil) } }
    }

    /// 시스템 설정 '투명도 줄이기'가 켜져 있으면 슬라이더와 상관없이 가장 불투명하게
    static var reducesTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    static var effective: Double { reducesTransparency ? 1 : value }

    /// 창 유리에 덮는 검은색 농도. 가운데 값(0.5)이 예전 고정값 0.42
    static var windowTint: CGFloat { CGFloat(0.12 + 0.6 * effective) }

    /// '투명도 줄이기'를 켜고 끌 때도 다시 그리게 한다 (앱 시작 때 한 번)
    static func watchSystem() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { _ in NotificationCenter.default.post(name: changed, object: nil) }
    }
}

// macOS 26(Tahoe) 이상은 Liquid Glass, 그 아래는 반투명 재질로 같은 모양을 낸다.

extension View {
    /// 알약 모양 유리 (탭·버튼 묶음·쪽 번호 표시)
    @ViewBuilder func glassCapsule(interactive: Bool = false) -> some View {
        if #available(macOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: Capsule())
        } else {
            background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14)))
        }
    }

    /// 둥근 사각형 유리 (결과 창 썸네일 줄, 단축키 입력 판)
    @ViewBuilder func glassRounded(_ radius: CGFloat) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
        }
    }

    /// 원형 유리 버튼
    @ViewBuilder func glassCircle() -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.interactive(), in: Circle())
        } else {
            background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.14)))
        }
    }
}

/// 묶어 둔 유리 조각들이 서로 녹아 붙어 보이게 (macOS 26 이상에서만 효과)
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

enum GlassBackground {
    /// 창 전체 배경. macOS 26 이상은 유리(어둡게 물들임), 아래는 HUD 반투명
    static func make(cornerRadius: CGFloat, content: NSView) -> NSView {
        if #available(macOS 26, *) {
            let g = TintedGlassView()
            g.style = .regular
            g.cornerRadius = cornerRadius
            g.contentView = content
            return g
        }
        let fx = NSVisualEffectView()
        fx.material = .hudWindow
        fx.blendingMode = .behindWindow
        fx.state = .active
        content.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            content.topAnchor.constraint(equalTo: fx.topAnchor),
            content.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
        ])
        return fx
    }

    static var isGlass: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }
}

/// 유리 불투명도를 따라 덮는 색을 바꾸는 창 배경 (뒤 화면이 비쳐도 글자가 잘 읽히게)
@available(macOS 26, *)
final class TintedGlassView: NSGlassEffectView {
    private var observer: NSObjectProtocol?

    override init(frame: NSRect) {
        super.init(frame: frame)
        applyTint()
        observer = NotificationCenter.default.addObserver(forName: GlassTint.changed, object: nil, queue: .main) { [weak self] _ in
            self?.applyTint()
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { observer.map(NotificationCenter.default.removeObserver) }

    private func applyTint() { tintColor = NSColor.black.withAlphaComponent(GlassTint.windowTint) }
}
