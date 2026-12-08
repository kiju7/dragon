import Foundation
import DragOnCore

// dg — DragOn 확장 개발자용 명령줄 도구
//
//   dg list                               설치된 확장 목록
//   dg check <확장폴더>                     manifest.json + 실행 파일 검사
//   dg install <확장폴더> [--yes]           검사 후 설치 (스크립트 확장은 동의 필요)
//   dg uninstall <id>                     삭제
//   dg new <id> [--runtime python|shell|applescript] [--dir 폴더]
//                                         구조에 맞춘 새 확장 폴더 만들기 (manifest + 실행 파일)
//   dg run <id 또는 확장폴더> <파일...> [--action 동작] [--option 이름=값 …]
//                                         파일에 확장 실행 (결과는 파일 옆에 생성)
//   dg index <dist폴더> [--source URL]      공유용 index.json 출력
//   dg fetch <index.json 주소>              목록 보기
//   dg get <index.json 주소> <id>           목록에서 내려받아 설치

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data("오류: \(msg)\n".utf8))
    exit(1)
}

func loadExt(_ arg: String) -> InstalledExtension {
    let url = URL(fileURLWithPath: arg)
    if FileManager.default.fileExists(atPath: url.appendingPathComponent("manifest.json").path) {
        do { return try InstalledExtension.load(from: url) } catch { fail("\(error)") }
    }
    guard let e = Library.find(arg) else { fail("확장을 찾을 수 없습니다: \(arg)") }
    return e
}

func runAsync(_ body: @escaping () async throws -> Void) {
    let sem = DispatchSemaphore(value: 0)
    Task {
        do { try await body() } catch { fail("\(error)") }
        sem.signal()
    }
    sem.wait()
}

/// 스크립트 확장은 설치 전에 내용을 보여주고 동의를 받는다 (--yes 로 건너뜀)
func confirm(_ m: Manifest) {
    let items = m.consentItems
    guard !items.isEmpty, !CommandLine.arguments.contains("--yes") else { return }
    print("⚠ \(m.name) (\(m.id))")
    items.forEach { print("  - \($0)") }
    print("설치할까요? [y/N] ", terminator: "")
    guard readLine()?.lowercased() == "y" else { fail("설치를 취소했습니다") }
}

var args = Array(CommandLine.arguments.dropFirst()).filter { $0 != "--yes" }
guard let cmd = args.first else {
    print("사용법: dg <list|check|install|uninstall|run|index|fetch|get> ...")
    exit(0)
}
args.removeFirst()

switch cmd {
case "list":
    let all = Library.installed()
    if all.isEmpty { print("설치된 확장이 없습니다 (\(Paths.extensions.path))") }
    for e in all {
        let m = e.manifest
        print("\(m.id)\t\(m.version)\t\(m.kind.label)\t\(m.name)\t[\(m.accepts.joined(separator: ","))]")
    }

case "check":
    guard let dir = args.first else { fail("확장 폴더를 지정하세요") }
    let ext = loadExt(dir)
    let payload = (try? Data(contentsOf: ext.payloadURL)) ?? Data()
    var problems = Runner.check(ext.manifest, payload: payload)
    do { problems += Library.check(extras: try Library.readExtras(ext)) } catch { problems.append("\(error)") }
    // 실패는 아니지만 고치면 좋은 점
    for k in ext.manifest.optionKeys where ext.manifest.settings?.contains(where: { $0.key == k }) != true {
        print("· 옵션 \(k): settings 에 label 이 없어 설정 창에 이름 그대로 보입니다")
    }
    if problems.isEmpty {
        print("✓ \(ext.id) 통과 (\(ext.manifest.kind.label), \(max(1, payload.count / 1024)) KB)")
    } else {
        problems.forEach { print("✗ \($0)") }
        exit(1)
    }

case "install":
    guard let dir = args.first else { fail("확장 폴더를 지정하세요") }
    confirm(loadExt(dir).manifest)
    do {
        let e = try Library.install(fromDirectory: URL(fileURLWithPath: dir))
        print("✓ 설치: \(e.id) → \(e.directory.path)")
    } catch { fail("\(error)") }

case "uninstall":
    guard let id = args.first else { fail("id를 지정하세요") }
    do { try Library.uninstall(id); print("✓ 삭제: \(id)") } catch { fail("\(error)") }

case "new":
    guard let id = args.first else { fail("dg new <id> [--runtime python|shell|applescript] [--dir 폴더]") }
    var runtime = Runtime.python
    var dir = "."
    var i = 1
    while i < args.count {
        if args[i] == "--runtime", i + 1 < args.count {
            guard let r = Runtime(rawValue: args[i + 1]), r != .wasm else { fail("runtime 은 python, shell, applescript 중 하나") }
            runtime = r; i += 2
        } else if args[i] == "--dir", i + 1 < args.count { dir = args[i + 1]; i += 2 }
        else { fail("모르는 인자: \(args[i])") }
    }
    do {
        let folder = try Scaffold.create(id: id, runtime: runtime, in: URL(fileURLWithPath: dir))
        print("✓ 만듦: \(folder.path)")
        print("  시험: dg run \(folder.path) <파일>   ·   설치: dg install \(folder.path)")
    } catch { fail("\(error)") }

case "run":
    guard args.count >= 2 else { fail("dg run <id|폴더> <파일...> [--action 동작] [--option 이름=값]") }
    let ext = loadExt(args[0])
    var files: [URL] = []
    var extra: [String: Any] = [:]
    var j = 1
    while j < args.count {
        if args[j] == "--action", j + 1 < args.count { extra["action"] = args[j + 1]; j += 2 }
        else if args[j] == "--option", j + 1 < args.count, let eq = args[j + 1].firstIndex(of: "=") {
            let kv = args[j + 1]
            let v = String(kv[kv.index(after: eq)...])
            extra[String(kv[..<eq])] = v == "true" ? true : v == "false" ? false : (Double(v).map { $0 as Any } ?? v)
            j += 2
        } else { files.append(URL(fileURLWithPath: args[j]).standardizedFileURL); j += 1 }
    }
    for f in files where !ext.manifest.accepts(ext: f.pathExtension) {
        fail("\(ext.manifest.name)은(는) .\(f.pathExtension) 파일을 받지 않습니다")
    }
    let config = Config.load()
    do {
        let r = try Runner.run(ext, files: files, options: config.userOptions(for: ext.id).merging(extra) { $1 },
                               onNotify: { print("🔔 \($0)") }, onLog: { print("· \($0)") },
                               onResult: { item in
                                   let sub = item.subtitle.map { " (\($0))" } ?? ""
                                   print("📄 \(item.displayTitle)\(sub)")
                                   if let e = item.error { print("  ✗ \(e)") } else { print(item.text) }
                               })
        for o in r.outputs { print("→ \(o.path)") }
        print(String(format: "완료 (%.0f ms)", r.seconds * 1000))
    } catch { fail("\(error)") }

case "index":
    guard let dir = args.first else { fail("dist 폴더를 지정하세요") }
    var source: String?
    if let i = args.firstIndex(of: "--source"), args.indices.contains(i + 1) { source = args[i + 1] }
    do {
        let index = try Registry.buildIndex(distDirectory: URL(fileURLWithPath: dir), sourceBase: source)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try enc.encode(index), as: UTF8.self))
    } catch { fail("\(error)") }

case "fetch":
    guard let url = args.first else { fail("index.json 주소를 지정하세요") }
    runAsync {
        let (index, _) = try await Registry.fetch(url)
        for e in index.extensions {
            print("\(e.manifest.id)\t\(e.manifest.version)\t\(e.manifest.name)\t\(e.size / 1024) KB")
        }
    }

case "get":
    guard args.count >= 2 else { fail("dg get <index.json 주소> <id>") }
    runAsync {
        let (index, base) = try await Registry.fetch(args[0])
        guard let entry = index.extensions.first(where: { $0.id == args[1] }) else {
            throw HostError("목록에 없는 확장: \(args[1])")
        }
        confirm(entry.manifest)
        let e = try await Registry.install(entry, indexURL: base)
        print("✓ 설치: \(e.id) \(e.manifest.version)")
    }

default:
    fail("모르는 명령: \(cmd)")
}
