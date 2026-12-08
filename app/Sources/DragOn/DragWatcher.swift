import AppKit
import DragOnCore

/// "파일을 끄는 도중에 수정키를 눌렀다"를 감지한다.
///
/// 전역 이벤트 감시(손쉬운 사용 권한) 없이 동작하도록
/// 마우스 버튼·수정키 상태와 드래그 전용 클립보드를 1/30초마다 확인한다.
/// 확인은 마우스 버튼을 누르고 있는 동안만 돈다 (누르는 순간은 권한 없이 받을 수 있는 마우스 알림으로 안다).
final class DragWatcher {
    /// 원형 메뉴를 열어야 할 때 (어떤 키로, 어떤 파일들을 끌고 있는지)
    var onTrigger: ((RingKey, [URL]) -> Void)?
    /// 마우스를 놓아 드래그가 끝났을 때
    var onDragEnd: (() -> Void)?

    private var timer: Timer?
    private var monitors: [Any] = []
    private var mouseDown = false
    private var startChangeCount = 0
    private var files: [URL] = []
    private var lastFlags: NSEvent.ModifierFlags = []

    /// 원형 메뉴는 하나(⇧). ⌘·⌥ 는 Finder 에서 복사/이동/별칭 전환에 쓰이므로 건드리지 않는다
    private let watched: [(NSEvent.ModifierFlags, RingKey)] = [(.shift, .shift)]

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
        let flags = NSEvent.modifierFlags.intersection([.shift, .command, .control, .option])

        // 짧은 클릭이라 첫 확인 때 이미 뗐다면 그냥 멈춤
        if !down && !mouseDown { stopPolling(); return }

        if down && !mouseDown {
            mouseDown = true
            startChangeCount = pb.changeCount
            files = []
            lastFlags = flags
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

        let pressed = flags.subtracting(lastFlags)
        lastFlags = flags
        guard !files.isEmpty else { return }
        for (flag, key) in watched where pressed.contains(flag) {
            onTrigger?(key, files)
            return
        }
    }
}
