// 앱 아이콘 만들기: swift scripts/make-icon.swift → assets/AppIcon.icns
// 흰 바탕 둥근 사각형 + 둥근 조각 네 개, 위 조각만 파랗게 튀어나옴 (원형 메뉴에서 칸 하나를 고른 모양)
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("DragOn.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let k = CGFloat(px) / 1024
    ctx.scaleBy(x: k, y: k)

    // 바탕 (macOS 아이콘 격자: 1024 중 824 크기, 둥근 모서리)
    let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.3))
    ctx.addPath(body); ctx.setFillColor(rgb(0xF4F6F9)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState(); ctx.addPath(body); ctx.clip()
    let g = CGGradient(colorsSpace: nil, colors: [rgb(0xFFFFFF), rgb(0xECEFF3)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
    ctx.restoreGState()

    // 둥근 조각 네 개 (X 자 틈). 위 조각만 파랗게, 바깥으로 살짝 튀어나옴
    let c = CGPoint(x: 512, y: 512), d = CGFloat.pi / 180
    let R: CGFloat = 290, gap: CGFloat = 30, round: CGFloat = 34, pop: CGFloat = 30
    let span = gap + round * 2, rIn = R - round
    for i in 0..<4 {
        let mid = (90 + CGFloat(i) * 90) * d
        let off = i == 0 ? pop : 0
        let tipDist = span / 2 / sin(45 * d) + off
        let half = 45 * d - asin(span / 2 / rIn)
        let cc = CGPoint(x: c.x + off * cos(mid), y: c.y + off * sin(mid))
        let p = CGMutablePath()
        p.move(to: CGPoint(x: c.x + tipDist * cos(mid), y: c.y + tipDist * sin(mid)))
        p.addArc(center: cc, radius: rIn, startAngle: mid - half, endAngle: mid + half, clockwise: false)
        p.closeSubpath()
        let color = i == 0 ? rgb(0x0A84FF) : rgb(0xC9CED6)
        ctx.addPath(p); ctx.setFillColor(color); ctx.fillPath()
        // 같은 색 굵은 선을 둥근 이음으로 덧그려 모서리를 둥글게
        ctx.addPath(p); ctx.setStrokeColor(color); ctx.setLineWidth(round * 2); ctx.setLineJoin(.round); ctx.strokePath()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (pt, scales) in [(16, [1, 2]), (32, [1, 2]), (128, [1, 2]), (256, [1, 2]), (512, [1, 2])] {
    for s in scales {
        let name = s == 1 ? "icon_\(pt)x\(pt).png" : "icon_\(pt)x\(pt)@2x.png"
        try! draw(pt * s).write(to: iconset.appendingPathComponent(name))
    }
}
let out = root.appendingPathComponent("assets/AppIcon.icns")
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try! p.run(); p.waitUntilExit()
try? draw(1024).write(to: root.appendingPathComponent("assets/AppIcon.png"))
print(p.terminationStatus == 0 ? "→ \(out.path)" : "iconutil 실패")
