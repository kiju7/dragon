// README 다운로드 버튼 그림: swift scripts/make-readme-button.swift . → assets/download-button.png
// 파란 둥근 알약 + 다운로드 아이콘 + "macOS용 다운로드". 2배 크기로 그려 README 에서 width=280 으로 보여 줌
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let W: CGFloat = 280, H: CGFloat = 64, scale: CGFloat = 2
let blue = NSColor(srgbRed: 10 / 255, green: 132 / 255, blue: 1, alpha: 1)

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// 알약: 위가 조금 밝은 파랑
let pill = NSBezierPath(roundedRect: NSRect(x: 2, y: 4, width: W - 4, height: H - 8), xRadius: (H - 8) / 2, yRadius: (H - 8) / 2)
let shadow = NSShadow()
shadow.shadowOffset = NSSize(width: 0, height: -1.5)
shadow.shadowBlurRadius = 3
shadow.shadowColor = NSColor(white: 0, alpha: 0.18)
NSGraphicsContext.current!.saveGraphicsState()
shadow.set()
blue.setFill()
pill.fill()
NSGraphicsContext.current!.restoreGraphicsState()
NSGradient(colors: [NSColor(srgbRed: 0.2, green: 0.6, blue: 1, alpha: 1), blue])!.draw(in: pill, angle: -90)

// 아이콘 + 글자 (가운데 정렬)
let font = NSFont.systemFont(ofSize: 20, weight: .semibold)
let text = NSAttributedString(string: "macOS용 다운로드", attributes: [.font: font, .foregroundColor: NSColor.white])
let cfg = NSImage.SymbolConfiguration(pointSize: 21, weight: .semibold).applying(.init(paletteColors: [blue, .white]))  // 흰 원 안에 파란 화살표
let icon = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
let gap: CGFloat = 10
let total = icon.size.width + gap + text.size().width
let x0 = (W - total) / 2
icon.draw(in: NSRect(x: x0, y: (H - icon.size.height) / 2, width: icon.size.width, height: icon.size.height))
text.draw(at: NSPoint(x: x0 + icon.size.width + gap, y: (H - text.size().height) / 2 + 1))

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent("assets/download-button.png"))
print("→ assets/download-button.png")
