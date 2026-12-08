import AppKit

// 메뉴바 전용 앱 (Dock 아이콘 없음)
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
MainMenu.install()
app.run()
