import Darwin
import Foundation

/// 실행 중인 스크립트 확장을 멈추는 손잡이.
/// 결과 창을 닫거나 앱을 끝낼 때 cancel() 하면 스크립트와 그 스크립트가 띄운 프로그램(jdoc·curl 등)까지 모두 끝낸다.
public final class RunControl: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: pid_t = 0
    private var _cancelled = false

    public init() {}

    /// 취소로 끝났을 때의 오류 문구 (앱은 이 문구면 실패 알림을 띄우지 않는다)
    public static let cancelMessage = "취소했습니다"

    public var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }

    /// 실행을 시작했을 때 프로세스 번호를 붙인다. 이미 취소됐으면 false
    func attach(_ p: pid_t) -> Bool {
        lock.lock(); defer { lock.unlock() }
        pid = p
        return !_cancelled
    }

    func detach() { lock.lock(); pid = 0; lock.unlock() }

    public func cancel() {
        lock.lock()
        _cancelled = true
        let p = pid
        lock.unlock()
        if p > 0 { ProcessTree.terminate(p) }
    }
}

/// 프로세스와 그 자식·손자까지 한꺼번에 끝내기 (남는 작업이 없게)
public enum ProcessTree {
    /// pid 아래의 모든 자손 (깊은 것부터)
    public static func descendants(of pid: pid_t) -> [pid_t] {
        var out: [pid_t] = []
        var buf = [pid_t](repeating: 0, count: 256)
        let n = buf.withUnsafeMutableBytes { proc_listchildpids(pid, $0.baseAddress, Int32($0.count)) }
        guard n > 0 else { return [] }
        for child in buf.prefix(Int(n)) where child > 0 {
            out += descendants(of: child)
            out.append(child)
        }
        return out
    }

    /// 자손을 먼저 모은 뒤(부모가 먼저 죽으면 자손을 찾을 수 없으므로) 모두에게 SIGTERM,
    /// 1.5초 뒤에도 남은 것은 SIGKILL
    public static func terminate(_ pid: pid_t) {
        let all = descendants(of: pid) + [pid]
        for p in all { kill(p, SIGTERM) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
            for p in all where kill(p, 0) == 0 { kill(p, SIGKILL) }
        }
    }
}
