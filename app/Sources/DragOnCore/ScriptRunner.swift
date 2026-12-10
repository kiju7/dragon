import Foundation

/// AppleScript · Python · 셸 스크립트 확장 실행기.
///
/// 스크립트에 주는 것:
/// - 인자: 끌어온 파일 경로들 (AppleScript 는 `on run argv`, 셸은 "$@", Python 은 sys.argv[1:])
/// - 환경변수: DRAGON_OUTPUT_DIR(결과 폴더 = 현재 폴더), DRAGON_OPTIONS(JSON), DRAGON_EXTENSION_DIR
/// - 표준입력: {"files":[{path,name,ext,size}], "options":{}, "outputDir":"…"} JSON
///
/// 스크립트에서 받는 것:
/// - 표준출력의 "notify: 메시지" 줄 → 완료 알림. 나머지 줄은 로그
/// - 표준출력의 "result: {JSON}" 줄 → 결과 창 항목 (preview 권한이 있을 때만. 없으면 로그)
///   줄은 나오는 즉시 전달되므로 여러 파일을 처리하는 동안 결과 창이 하나씩 채워진다
/// - 종료 코드 0 이 아니면 실패. 표준오류 마지막 3줄이 에러 메시지
/// - 결과 폴더에 새로 생긴 파일 → 결과 파일 목록
///
/// 격리 (macOS sandbox-exec):
/// - network 권한이 없으면 인터넷 차단
/// - files 권한이 없으면 결과 폴더·임시 폴더 밖 쓰기 차단
/// - 제한 시간(timeout, 기본 60초)이 지나면 강제 종료
public enum ScriptRunner {
    public static let defaultTimeout = 60
    public static let maxScriptBytes = 1024 * 1024

    /// 스크립트 확장 실행에 필요한 프로그램 찾기
    public static func interpreter(for m: Manifest) throws -> (URL, [String]) {
        let ext = ((m.entry ?? "") as NSString).pathExtension.lowercased()
        switch m.kind {
        case .applescript:
            return (URL(fileURLWithPath: "/usr/bin/osascript"), ext == "js" ? ["-l", "JavaScript"] : [])
        case .shell:
            return (URL(fileURLWithPath: ext == "bash" ? "/bin/bash" : "/bin/zsh"), [])
        case .python:
            guard let py = findPython() else {
                throw HostError("Python 3가 설치되어 있지 않습니다. 터미널에서 `xcode-select --install` 또는 Homebrew로 설치해 주세요.")
            }
            return (py, ["-B"])  // -B: 확장 폴더에 .pyc 를 만들지 않음
        case .wasm:
            throw HostError("WASM 확장은 ScriptRunner 로 실행하지 않습니다")
        }
    }

    /// GUI 앱은 PATH 가 짧아서 흔한 설치 위치를 직접 찾는다.
    /// /usr/bin/python3 는 개발자 도구가 없으면 설치 안내 창만 띄우므로 개발자 도구가 있을 때만 쓴다.
    public static func findPython() -> URL? {
        let fm = FileManager.default
        if let p = ProcessInfo.processInfo.environment["DRAGON_PYTHON"], fm.isExecutableFile(atPath: p) {
            return URL(fileURLWithPath: p)
        }
        for p in ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"] where fm.isExecutableFile(atPath: p) {
            return URL(fileURLWithPath: p)
        }
        let devTools = ["/Library/Developer/CommandLineTools/usr/bin/python3",
                        "/Applications/Xcode.app/Contents/Developer/usr/bin/python3"]
        if devTools.contains(where: { fm.isExecutableFile(atPath: $0) }) {
            return URL(fileURLWithPath: "/usr/bin/python3")
        }
        return nil
    }

    /// sandbox-exec 규칙. OUT 은 -D 로 넘겨서 경로 문자 이스케이프 문제를 피한다.
    static func sandboxProfile(for m: Manifest) -> String {
        var rules = ["(version 1)", "(allow default)"]
        if !m.permissions.contains("network") {
            // 인터넷 접속 차단 (로컬 유닉스 소켓은 허용)
            rules.append("(deny network-outbound (remote ip))")
            rules.append("(deny network-bind (local ip))")
        }
        if !m.permissions.contains("files") {
            rules.append("(deny file-write*)")
            rules.append("""
            (allow file-write*
              (subpath (param "OUT"))
              (subpath "/private/tmp") (subpath "/private/var/folders")
              (literal "/dev/null") (literal "/dev/tty") (regex #"^/dev/fd/"))
            """)
        }
        return rules.joined(separator: "\n")
    }

    public static func run(
        _ ext: InstalledExtension,
        files: [URL],
        options: [String: Any],
        outputDirectory: URL? = nil,
        onNotify: ((String) -> Void)? = nil,
        onLog: ((String) -> Void)? = nil,
        onResult: ((ResultItem) -> Void)? = nil,
        control: RunControl? = nil
    ) throws -> RunResult {
        let m = ext.manifest
        let outDir = (outputDirectory ?? files.first?.deletingLastPathComponent()
            ?? FileManager.default.temporaryDirectory).standardizedFileURL
        let (interp, interpArgs) = try interpreter(for: m)
        let script = ext.payloadURL
        guard FileManager.default.fileExists(atPath: script.path) else {
            throw HostError("스크립트 파일이 없습니다: \(m.payloadName)")
        }

        var opts = (m.options?.any as? [String: Any]) ?? [:]
        for (k, v) in options { opts[k] = v }
        let optsJSON = String(decoding: (try? JSONSerialization.data(withJSONObject: opts)) ?? Data("{}".utf8),
                              as: UTF8.self)
        let fileInfo: [[String: Any]] = files.map { url in
            ["path": url.path, "name": url.lastPathComponent, "ext": url.pathExtension.lowercased(),
             "size": (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0]
        }
        let stdinData = (try? JSONSerialization.data(withJSONObject: [
            "files": fileInfo, "options": opts, "outputDir": outDir.path,
        ])) ?? Data()

        let before = Set(listDir(outDir))

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        var arguments: [String] = ["-D", "OUT=\(outDir.path)", "-p", sandboxProfile(for: m), interp.path]
        arguments.append(contentsOf: interpArgs)
        arguments.append(script.path)
        arguments.append(contentsOf: files.map(\.path))
        p.arguments = arguments
        p.currentDirectoryURL = outDir
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        p.environment = [
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": home,
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
            "PYTHONIOENCODING": "utf-8",
            "PYTHONDONTWRITEBYTECODE": "1",
            "TMPDIR": FileManager.default.temporaryDirectory.path,
            "DRAGON_OUTPUT_DIR": outDir.path,
            "DRAGON_OPTIONS": optsJSON,
            "DRAGON_EXTENSION_DIR": ext.directory.path,
        ]

        let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = inPipe

        // 표준출력은 줄 단위로 바로바로 처리한다 (알림·결과를 기다리지 않고 전달)
        var notes: [String] = [], logs: [String] = [], results: [ResultItem] = []
        let allowPreview = m.permissions.contains("preview")
        func handle(_ raw: Data) {
            var s = String(decoding: raw, as: UTF8.self)
            if s.hasSuffix("\r") { s.removeLast() }
            if s.isEmpty { return }
            if s.hasPrefix("notify:") {
                let msg = s.dropFirst("notify:".count).trimmingCharacters(in: .whitespaces)
                notes.append(msg)
                onNotify?(msg)
            } else if allowPreview, let item = ResultItem.parse(line: s) {
                results.append(item)
                onResult?(item)
            } else {
                logs.append(s)
                onLog?(s)
            }
        }

        // 출력 파이프가 가득 차서 멈추지 않도록 따로 읽는다
        var errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            let h = outPipe.fileHandleForReading
            var buf = Data()
            while true {
                let chunk = h.availableData
                if chunk.isEmpty { break }
                // 줄바꿈은 새로 온 조각에서만 찾는다. 앞부분까지 매번 다시 훑으면
                // 아주 긴 한 줄(수 MB 결과)을 받을 때 조각 수 × 길이만큼 느려진다
                guard chunk.contains(0x0A) else { buf.append(chunk); continue }
                buf.append(chunk)
                var lineStart = buf.startIndex
                var i = buf.endIndex - chunk.count
                while let nl = buf[i...].firstIndex(of: 0x0A) {
                    handle(buf[lineStart..<nl])
                    lineStart = nl + 1
                    i = lineStart
                }
                buf = Data(buf[lineStart...])
            }
            if !buf.isEmpty { handle(buf) }
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }

        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }  // run() 전에 걸어야 빨리 끝나는 스크립트도 놓치지 않음

        let start = Date()
        try p.run()
        if let control, !control.attach(p.processIdentifier) { ProcessTree.terminate(p.processIdentifier) }
        defer { control?.detach() }
        inPipe.fileHandleForWriting.write(stdinData)
        try? inPipe.fileHandleForWriting.close()

        let timeout = Double(m.timeout ?? defaultTimeout)
        if done.wait(timeout: .now() + timeout) == .timedOut {
            // 스크립트가 띄운 프로그램까지 함께 끝낸다 (남아서 계속 돌지 않게)
            ProcessTree.terminate(p.processIdentifier)
            _ = done.wait(timeout: .now() + 3)
            _ = group.wait(timeout: .now() + 3)
            throw HostError("제한 시간(\(Int(timeout))초)을 넘겨 중단했습니다")
        }
        // 스크립트가 끝났는데 손자 프로그램이 출력 통로를 붙잡고 있으면 끝없이 기다리지 않는다
        _ = group.wait(timeout: .now() + 3)
        if control?.cancelled == true { throw HostError(RunControl.cancelMessage) }

        if p.terminationStatus != 0 {
            let err = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let tail = err.split(whereSeparator: \.isNewline).suffix(3).joined(separator: "\n")
            throw HostError(tail.isEmpty ? "스크립트가 실패했습니다 (종료 코드 \(p.terminationStatus))" : tail)
        }

        let created = listDir(outDir).filter { !before.contains($0) }
            .map { outDir.appendingPathComponent($0) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return RunResult(outputs: created, notifications: notes, logs: logs,
                         seconds: Date().timeIntervalSince(start), results: results)
    }

    private static func listDir(_ url: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
    }

    /// 스크립트 파일 검사
    public static func check(script data: Data, manifest m: Manifest) -> [String] {
        var p: [String] = []
        if data.isEmpty { p.append("스크립트 파일이 비어 있습니다") }
        if data.count > maxScriptBytes { p.append("스크립트가 1MB를 넘습니다") }
        let isCompiled = ((m.entry ?? "") as NSString).pathExtension.lowercased() == "scpt"
        if !isCompiled, String(data: data, encoding: .utf8) == nil {
            p.append("스크립트는 UTF-8 텍스트여야 합니다")
        }
        return p
    }
}

extension Manifest {
    /// 설치 전에 사용자에게 보여줄 내용. 비어 있으면 따로 묻지 않아도 되는 확장
    public var consentItems: [String] {
        guard kind != .wasm else { return [] }
        var items = ["\(kind.label) 스크립트로 실행됩니다. 앱이 내용을 검사할 수 없으니 믿을 수 있는 확장만 설치하세요."]
        if kind == .python { items.append("Python 3가 설치되어 있어야 합니다.") }
        if let f = files, !f.isEmpty {
            items.append("함께 설치되는 파일: \(f.joined(separator: ", ")) (스크립트가 실행할 수 있습니다)")
        }
        if permissions.contains("network") { items.append("인터넷에 접속합니다.") }
        if permissions.contains("files") { items.append("결과 폴더 밖에도 파일을 쓸 수 있습니다.") }
        if permissions.contains("automation") { items.append("다른 앱을 조종합니다 (macOS가 앱별로 한 번 더 묻습니다).") }
        return items
    }
}
