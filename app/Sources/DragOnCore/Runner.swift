import Foundation
import WasmKit

/// 확장 실행 결과
public struct RunResult: Sendable {
    public let outputs: [URL]
    public let notifications: [String]
    public let logs: [String]
    public let seconds: Double
    /// 결과 창에 보여줄 항목 (preview 권한이 있는 스크립트 확장만)
    public var results: [ResultItem] = []
}

/// WASM 확장을 격리해서 실행한다.
/// 확장이 볼 수 있는 것은 "dragon" 모듈의 call / take 두 함수뿐이다
/// (파일 시스템·네트워크·시계 등 다른 import 는 허용하지 않음).
public enum Runner {
    public static let allowedImports: Set<String> = ["dragon.call", "dragon.take"]
    public static let requiredExports: [String] = ["memory", "yp_alloc", "yp_run"]

    /// manifest + 실행 파일(wasm 또는 스크립트)을 함께 검사한다.
    public static func check(_ m: Manifest, payload: Data) -> [String] {
        m.problems() + (m.kind == .wasm ? check(wasm: [UInt8](payload)) : ScriptRunner.check(script: payload, manifest: m))
    }

    /// WASM 파일을 검사한다. 문제 목록을 돌려준다.
    public static func check(wasm bytes: [UInt8]) -> [String] {
        do {
            let module = try parseWasm(bytes: bytes)
            var problems: [String] = []
            for imp in module.imports {
                let key = "\(imp.module).\(imp.name)"
                if !allowedImports.contains(key) { problems.append("허용되지 않은 import: \(key)") }
            }
            let exports = Set(module.exports.map(\.name))
            for e in requiredExports where !exports.contains(e) {
                problems.append("필수 export 없음: \(e)")
            }
            return problems
        } catch {
            return ["WASM 파일을 읽을 수 없습니다: \(error)"]
        }
    }

    public static func run(
        _ ext: InstalledExtension,
        files: [URL],
        options: [String: Any] = [:],
        outputDirectory: URL? = nil,
        onNotify: ((String) -> Void)? = nil,
        onLog: ((String) -> Void)? = nil,
        onResult: ((ResultItem) -> Void)? = nil,
        control: RunControl? = nil
    ) throws -> RunResult {
        if ext.manifest.kind != .wasm {
            return try ScriptRunner.run(ext, files: files, options: options, outputDirectory: outputDirectory,
                                        onNotify: onNotify, onLog: onLog, onResult: onResult, control: control)
        }
        let bytes = try [UInt8](Data(contentsOf: ext.payloadURL))
        let session = HostSession(manifest: ext.manifest, inputs: files, outputDirectory: outputDirectory)
        session.onNotify = onNotify
        session.onLog = onLog

        // manifest 의 옵션 기본값 위에 사용자 옵션을 덮어쓴다
        var opts = (ext.manifest.options?.any as? [String: Any]) ?? [:]
        for (k, v) in options { opts[k] = v }

        let start = Date()
        try run(wasm: bytes, session: session, options: opts)
        if let failure = session.failure { throw HostError(failure) }
        return RunResult(outputs: session.outputs, notifications: session.notifications,
                         logs: session.logs, seconds: Date().timeIntervalSince(start))
    }

    static func run(wasm bytes: [UInt8], session: HostSession, options: [String: Any]) throws {
        let problems = check(wasm: bytes)
        guard problems.isEmpty else { throw HostError(problems.joined(separator: "\n")) }

        let module = try parseWasm(bytes: bytes)
        let store = Store(engine: Engine())

        let call = Function(store: store, parameters: [.i32, .i32], results: [.i32]) { caller, args in
            guard let mem = caller.instance?.exports[memory: "memory"] else { throw HostError("memory 없음") }
            let msg = try guarded(mem, args[0].i32, Int(args[1].i32)) { [UInt8]($0) }
            session.pending = session.handle(msg)
            return [.i32(UInt32(session.pending.count))]
        }
        let take = Function(store: store, parameters: [.i32], results: []) { caller, args in
            guard let mem = caller.instance?.exports[memory: "memory"] else { throw HostError("memory 없음") }
            let data = session.pending
            try guarded(mem, args[0].i32, data.count) { $0.copyBytes(from: data) }
            session.pending = []
            return []
        }

        let instance = try module.instantiate(store: store, imports: ["dragon": ["call": call, "take": take]])
        guard let alloc = instance.exports[function: "yp_alloc"],
              let entry = instance.exports[function: "yp_run"],
              let mem = instance.exports[memory: "memory"]
        else { throw HostError("확장에 필수 함수가 없습니다") }

        let req = session.runRequest(options: options)
        let ptr = try alloc([.i32(UInt32(req.count))])[0].i32
        try guarded(mem, ptr, req.count) { $0.copyBytes(from: req) }
        let code = try entry([.i32(ptr), .i32(UInt32(req.count))])[0].i32
        if code != 0 && session.failure == nil {
            throw HostError("확장이 실패 코드 \(code)를 돌려줬습니다")
        }
    }

    /// 확장이 넘긴 주소·길이가 확장 자신의 메모리 안인지 확인한 뒤에만 접근한다.
    /// (WasmKit 0.2.x 는 이 검사를 하지 않으므로 직접 한다)
    static func guarded<T>(_ mem: Memory, _ offset: UInt32, _ count: Int,
                           _ body: (UnsafeMutableRawBufferPointer) throws -> T) throws -> T {
        let size = mem.data.count
        guard count >= 0, Int(offset) <= size, count <= size - Int(offset) else {
            throw HostError("확장이 메모리 범위를 벗어난 접근을 했습니다")
        }
        if count == 0 { return try body(UnsafeMutableRawBufferPointer(start: nil, count: 0)) }
        return try mem.withUnsafeMutableBufferPointer(offset: UInt(offset), count: count, body)
    }
}
