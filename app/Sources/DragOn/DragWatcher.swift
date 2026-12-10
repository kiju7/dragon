import AppKit
import DragOnCore

/// "파일을 끄는 도중에 수정키를 눌렀다"를 감지한다.
///
/// 전역 이벤트 감시(손쉬운 사용 권한) 없이 동작하도록
/// 마우스 버튼·수정키 상태와 드래그 전용 클립보드를 1/30초마다 확인한다.
/// 확인은 마우스 버튼을 누르고 있는 동안만 돈다 (누르는 순간은 권한 없이 받을 수 있는 마우스 알림으로 안다).
final class DragWatcher {
    /// 파일을 끄는 도중에 지켜볼 키들 (Hotkey.keyCode). 수정키든 일반 키든 된다
    var keys: Set<UInt32> = [56]
    /// 지켜보는 키를 새로 눌렀을 때 (눌린 키, 끌고 있는 파일들).
    /// 원형 메뉴를 열지, 펼칠지는 받는 쪽(AppDelegate)이 설정을 보고 정한다
    var onKey: ((UInt32, [URL]) -> Void)?
    /// 마우스를 놓아 드래그가 끝났을 때
    var onDragEnd: (() -> Void)?

    private var timer: Timer?
    private var monitors: [Any] = []
    private var mouseDown = false
    private var startChangeCount = 0
    private var files: [URL] = []
    private var lastDown: Set<UInt32> = []

    func start() {
        // 다른 앱에서 누를 때는 전역 알림, 우리 창(결과 창 등)에서 누를 때는 앱 안 알림
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            self?.beginPolling()
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] e in
            self?.beginPolling(); return e
        }) { monitors.append(l) }
        // 켜질 때 이미 누르고 있었을 수도 있으니 한 번 확인
        if NSEvent.pressedMouseButtons & 1 != 0 { beginPolling() }
    }

    private func beginPolling() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()  // 누른 순간의 클립보드 상태를 바로 기록
    }

    private func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let pb = NSPasteboard(name: .drag)
        let down = NSEvent.pressedMouseButtons & 1 != 0
        let held = heldKeys()

        // 짧은 클릭이라 첫 확인 때 이미 뗐다면 그냥 멈춤
        if !down && !mouseDown { stopPolling(); return }

        if down && !mouseDown {
            mouseDown = true
            startChangeCount = pb.changeCount
            files = []
            lastDown = held
            return
        }
        if !down && mouseDown {
            mouseDown = false
            files = []
            stopPolling()
            onDragEnd?()
            return
        }
        guard mouseDown else { return }

        // 드래그 클립보드가 새로 채워졌고 그 안에 파일이 있으면 "파일 드래그 중"
        if files.isEmpty, pb.changeCount != startChangeCount {
            let urls = pb.readObjects(forClasses: [NSURL.self],
                                      options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            files = urls
        }

        let pressed = held.subtracting(lastDown)
        lastDown = held
        guard !files.isEmpty else { return }
        for k in pressed { onKey?(k, files) }
    }

    /// 지켜보는 키 중 지금 눌려 있는 것. 수정키는 수정키 상태로, 일반 키는 키보드 상태로 본다 (둘 다 권한 필요 없음)
    private func heldKeys() -> Set<UInt32> {
        let flags = NSEvent.modifierFlags
        return keys.filter { k in
            if let f = DragKey.flag(k) { return flags.contains(f) }
            return CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(k))
        }
    }
}
