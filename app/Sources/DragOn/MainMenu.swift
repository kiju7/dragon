import AppKit

/// 메뉴바 전용 앱(.accessory)은 상단 메뉴가 화면에 안 보이지만, ⌘W·⌘C 같은 기본 단축키는
/// 메인 메뉴의 항목을 통해서만 동작한다. 그래서 기본 메뉴를 붙여 둔다.
/// 설정 창이 열려 있는 동안은 일반 앱(.regular)이 되어 이 메뉴가 화면 맨 위에 "DragOn" 으로 보인다.
enum MainMenu {
    static func install() {
        let main = NSMenu()

        let app = NSMenu()
        app.addItem(withTitle: "DragOn에 관하여", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let check = MenuAction { Task { @MainActor in AppUpdater.shared.checkManually() } }
        let ci = NSMenuItem(title: "업데이트 확인…", action: #selector(MenuAction.fire), keyEquivalent: "")
        ci.target = check
        ci.representedObject = check  // 메뉴 항목이 대상 객체를 붙잡아 두게
        app.addItem(ci)
        app.addItem(.separator())
        app.addItem(withTitle: "DragOn 가리기", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: "DragOn 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(app, to: main)

        let file = NSMenu(title: "파일")
        file.addItem(withTitle: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        add(file, to: main)

        let edit = NSMenu(title: "편집")
        edit.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "실행 복귀", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "오려두기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "복사하기", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "모두 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        add(edit, to: main)

        let window = NSMenu(title: "윈도우")
        window.addItem(withTitle: "최소화", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        add(window, to: main)

        NSApp.mainMenu = main
    }

    private static func add(_ sub: NSMenu, to main: NSMenu) {
        let item = NSMenuItem()
        item.submenu = sub
        main.addItem(item)
    }
}
