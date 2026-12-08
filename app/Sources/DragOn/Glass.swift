import AppKit
import SwiftUI

// macOS 26(Tahoe) 이상은 Liquid Glass, 그 아래는 반투명 재질로 같은 모양을 낸다.

extension View {
    /// 알약 모양 유리 (버튼 묶음 · 페이지 넘김 · 알림)
    @ViewBuilder func glassCapsule(interactive: Bool = false) -> some View {
        if #available(macOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: Capsule())
        } else {
            background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14)))
        }
    }

    /// 둥근 사각형 유리 (아래 썸네일 줄)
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
            let g = NSGlassEffectView()
            g.style = .regular
            g.cornerRadius = cornerRadius
            g.tintColor = NSColor.black.withAlphaComponent(0.42)  // 뒤 화면이 비쳐도 글자가 잘 읽히게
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
