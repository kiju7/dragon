import AppKit

/// macOS 공유 메뉴(AirDrop·메일·메시지 등)를 마우스 자리에 띄운다.
/// 공유 메뉴는 기준이 될 뷰가 필요해서, 마우스 자리에 보이지 않는 작은 창을 잠깐 만든다
final class SharePicker: NSObject, NSSharingServicePickerDelegate {
    private static var current: SharePicker?
    private let window: NSPanel

    private init(at point: NSPoint) {
        window = NSPanel(contentRect: NSRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .popUpMenu
        window.hasShadow = false
        super.init()
    }

    static func show(_ files: [URL]) {
        current?.window.close()
        let p = SharePicker(at: NSEvent.mouseLocation)
        current = p
        p.window.orderFrontRegardless()
        let picker = NSSharingServicePicker(items: files)
        picker.delegate = p
        guard let view = p.window.contentView else { return }
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        // 고르거나 닫으면 보이지 않는 창도 치운다 (고른 서비스 창이 뜰 시간을 조금 준다)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard SharePicker.current === self else { return }
            self.window.close()
            SharePicker.current = nil
        }
    }
}
