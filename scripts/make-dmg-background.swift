// DMG 창 배경 만들기: swift scripts/make-dmg-background.swift . → assets/dmg-background.png (+ @2x)
// 밝은 바탕, 앱 아이콘 → Applications 사이에 파란 화살표, 아래에 안내 한 줄.
// 아이콘 자리는 scripts/dmg-settings.py 의 icon_locations 와 맞춘다 (창 640×400, 아이콘 가운데 y=160)
// 안내 문구는 Finder 경로·상태 막대(아래 약 56pt)와 제목 막대가 있어도 보이게 아이콘 이름 바로 아래에 둔다
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let W: CGFloat = 640, H: CGFloat = 400
let blue = NSColor(srgbRed: 10 / 255, green: 132 / 255, blue: 1, alpha: 1)

func draw(scale: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)  // 72dpi 기준 크기 → @2x 는 144dpi 로 저장됨
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // rep.size 를 점 단위로 정해 두어서 그리기 좌표는 이미 점 단위 (따로 scale 하지 않음)

    // 바탕: 위는 거의 흰색, 아래로 살짝 회색
    let bg = NSGradient(colors: [NSColor(white: 0.995, alpha: 1), NSColor(srgbRed: 0.925, green: 0.937, blue: 0.953, alpha: 1)])!
    bg.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)

    // 아이콘 아래 은은한 받침 원 두 개 (위에서 160 = 아래에서 240)
    for x in [CGFloat(180), 460] {
        let r: CGFloat = 76
        let glow = NSGradient(colors: [NSColor(white: 1, alpha: 0.9), NSColor(white: 1, alpha: 0)])!
        glow.draw(in: NSBezierPath(ovalIn: NSRect(x: x - r, y: H - 160 - r, width: r * 2, height: r * 2)),
                  relativeCenterPosition: .zero)
    }

    // 화살표: 두 아이콘 사이, 가운데가 조금 위로 휜 선 + 끝 꺾쇠
    let y = H - 160
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 262, y: y))
    path.curve(to: NSPoint(x: 372, y: y), controlPoint1: NSPoint(x: 295, y: y + 14), controlPoint2: NSPoint(x: 340, y: y + 14))
    path.lineWidth = 3
    path.lineCapStyle = .round
    blue.withAlphaComponent(0.85).setStroke()
    path.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 362, y: y + 10))
    head.line(to: NSPoint(x: 374, y: y))
    head.line(to: NSPoint(x: 361, y: y - 8))
    head.lineWidth = 3
    head.lineCapStyle = .round
    head.lineJoinStyle = .round
    head.stroke()

    // 안내 문구
    let text = "DragOn을 Applications 폴더로 끌어다 놓으세요"
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: NSColor(srgbRed: 0.42, green: 0.45, blue: 0.5, alpha: 1),
        .paragraphStyle: style,
    ]
    (text as NSString).draw(in: NSRect(x: 0, y: 104, width: W, height: 20), withAttributes: attrs)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let assets = root.appendingPathComponent("assets")
try! draw(scale: 1).write(to: assets.appendingPathComponent("dmg-background.png"))
try! draw(scale: 2).write(to: assets.appendingPathComponent("dmg-background@2x.png"))
print("→ assets/dmg-background.png, dmg-background@2x.png")
