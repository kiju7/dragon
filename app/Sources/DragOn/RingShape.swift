import SwiftUI

/// 원형 메뉴 칸 모양. 실제 메뉴(RadialView)와 설정의 원형 편집기가 같은 모양을 쓴다
enum RingGeometry {
    /// 칸 모서리 둥글기(반지름)와 칸 사이 틈의 반 너비
    static let corner: CGFloat = 7
    static let gap: CGFloat = 3.5

    /// i 번째 칸 (0번이 12시, 시계 방향). 각진 부채꼴을 corner 만큼 안으로 줄였다가 둥근 붓으로 다시 부풀려 모서리를 둥글린다.
    /// lift: 바깥쪽으로 띄우는 거리. yDown: SwiftUI 처럼 y 가 아래로 커지는 좌표면 true
    static func segment(center: CGPoint, inner: CGFloat, outer: CGFloat, index i: Int, count: Int,
                        lift: CGFloat = 0, yDown: Bool) -> CGPath {
        let sector = 2 * .pi / CGFloat(max(count, 1))
        let s: CGFloat = yDown ? -1 : 1  // y 방향
        let mid = CGFloat(i) * sector
        let o = CGPoint(x: center.x + lift * sin(mid), y: center.y + s * lift * cos(mid))
        let ro = outer - corner, ri = inner + corner, w = gap + corner
        let a0 = mid - sector / 2, a1 = mid + sector / 2
        let dOut = asin(min(1, w / ro)), dIn = asin(min(1, w / ri))
        func pt(_ r: CGFloat, _ a: CGFloat) -> CGPoint { CGPoint(x: o.x + r * sin(a), y: o.y + s * r * cos(a)) }
        func ang(_ p: CGPoint) -> CGFloat { atan2(p.y - o.y, p.x - o.x) }
        let p = CGMutablePath()
        let o0 = pt(ro, a0 + dOut), o1 = pt(ro, a1 - dOut), i1 = pt(ri, a1 - dIn), i0 = pt(ri, a0 + dIn)
        // 화면에서 시계 방향 = y 위쪽 좌표에선 clockwise, y 아래쪽 좌표에선 그 반대
        p.move(to: o0)
        p.addArc(center: o, radius: ro, startAngle: ang(o0), endAngle: ang(o1), clockwise: !yDown)
        p.addLine(to: i1)
        p.addArc(center: o, radius: ri, startAngle: ang(i1), endAngle: ang(i0), clockwise: yDown)
        p.closeSubpath()
        let round = p.copy(strokingWithWidth: 2 * corner, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return p.union(round)
    }

    /// 점이 몇 번째 칸 위인지 (yDown 좌표). 가운데 원 안이나 바깥이면 nil
    static func index(at p: CGPoint, center c: CGPoint, inner: CGFloat, outer: CGFloat, count: Int) -> Int? {
        let dx = p.x - c.x, dy = c.y - p.y
        let d = hypot(dx, dy)
        guard count > 0, d >= inner, d <= outer + 6 else { return nil }
        let sector = 2 * .pi / CGFloat(count)
        var a = atan2(dx, dy)
        if a < 0 { a += 2 * .pi }
        return Int((a + sector / 2) / sector) % count
    }
}

/// SwiftUI 용 칸 모양 (설정의 원형 편집기)
struct WedgeShape: Shape {
    var index: Int
    var count: Int
    var inner: CGFloat
    var outer: CGFloat
    var lift: CGFloat = 0

    var animatableData: CGFloat {
        get { lift }
        set { lift = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path(RingGeometry.segment(center: CGPoint(x: rect.midX, y: rect.midY), inner: inner, outer: outer,
                                  index: index, count: count, lift: lift, yDown: true))
    }
}
