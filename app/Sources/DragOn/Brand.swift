import AppKit
import SwiftUI

/// DragOn 기본 색과 메뉴바 아이콘. 앱 아이콘은 assets/AppIcon.icns (scripts/make-icon.swift)
enum Brand {
    /// 강조 파랑 (#0A84FF). 원형 메뉴에서 고른 칸, 설정 탭, 결과 창 강조에 쓴다
    static let ns = NSColor(srgbRed: 10 / 255, green: 132 / 255, blue: 1, alpha: 1)
    static let color = Color(nsColor: ns)

    /// 메뉴바 아이콘: 앱 아이콘과 같은 네 조각. 위 조각은 진하게 바깥으로, 나머지는 옅게.
    /// 단색 템플릿이라 밝은/어두운 메뉴바에 맞춰 색이 바뀜
    static func menuBarImage() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            let c = NSPoint(x: r.midX, y: r.midY - 0.6)
            let radius: CGFloat = 6.6, gap: CGFloat = 1.4, pop: CGFloat = 0.9
            for i in 0..<4 {
                let mid = 90 + CGFloat(i) * 90
                let rad = mid * .pi / 180
                let off = i == 0 ? pop : 0
                let tip = gap / 2 / sin(.pi / 4) + off
                let half = 45 - asin(gap / 2 / radius) * 180 / .pi
                let cc = NSPoint(x: c.x + off * cos(rad), y: c.y + off * sin(rad))
                let p = NSBezierPath()
                p.move(to: NSPoint(x: c.x + tip * cos(rad), y: c.y + tip * sin(rad)))
                p.appendArc(withCenter: cc, radius: radius, startAngle: mid - half, endAngle: mid + half)
                p.close()
                NSColor.black.withAlphaComponent(i == 0 ? 1 : 0.4).set()
                p.fill()
            }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "DragOn"
        return img
    }
}
