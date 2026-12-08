import CryptoKit
import Foundation

/// 공유 저장소(GitHub)의 확장 목록 index.json
public struct RegistryIndex: Codable, Sendable {
    public var schema: Int
    public var generatedAt: String?
    public var extensions: [RegistryEntry]
}

public struct RegistryEntry: Codable, Sendable, Identifiable {
    public var id: String { manifest.id }
    public var manifest: Manifest
    /// 실행 파일(extension.wasm 또는 스크립트) 다운로드 주소 (index.json 기준 상대 경로 가능)
    public var file: String
    /// 실행 파일의 SHA-256 (내려받은 파일이 바뀌지 않았는지 확인)
    public var sha256: String
    public var size: Int
    /// 소스 코드 위치 (사용자가 직접 확인할 수 있게)
    public var source: String?
    /// 함께 설치할 파일 (manifest 의 files 와 같은 목록). 주소는 실행 파일 기준 상대 경로
    public var files: [RegistryFile]?
}

public struct RegistryFile: Codable, Sendable {
    public var path: String
    public var sha256: String
    public var size: Int
    public var executable: Bool?
}

func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

public enum Registry {
    public static func fetch(_ urlString: String) async throws -> (RegistryIndex, URL) {
        guard let url = URL(string: urlString) else { throw HostError("잘못된 주소: \(urlString)") }
        let data = try await download(url)
        let index = try JSONDecoder().decode(RegistryIndex.self, from: data)
        guard index.schema == 1 else { throw HostError("지원하지 않는 목록 형식: \(index.schema)") }
        return (index, url)
    }

    /// 목록의 확장 하나를 내려받아 검사 후 설치한다.
    @discardableResult
    public static func install(_ entry: RegistryEntry, indexURL: URL) async throws -> InstalledExtension {
        guard let fileURL = URL(string: entry.file, relativeTo: indexURL)?.absoluteURL else {
            throw HostError("잘못된 파일 주소")
        }
        let data = try await download(fileURL)
        guard sha256Hex(data) == entry.sha256.lowercased() else {
            throw HostError("파일 해시가 목록과 다릅니다. 설치를 중단합니다.")
        }
        var problems = Runner.check(entry.manifest, payload: data)
        guard problems.isEmpty else { throw HostError(problems.joined(separator: "\n")) }

        // 함께 설치할 파일: manifest 의 files 와 목록이 정확히 같아야 하고, 하나하나 해시를 확인한다
        let listed = entry.files ?? []
        guard listed.map(\.path).sorted() == (entry.manifest.files ?? []).sorted() else {
            throw HostError("함께 설치할 파일 목록이 manifest 와 다릅니다. 설치를 중단합니다.")
        }
        guard listed.reduce(0, { $0 + $1.size }) <= Manifest.maxExtraBytes else {
            throw HostError("함께 설치할 파일이 너무 큽니다")
        }
        var extras: [ExtraFile] = []
        for f in listed {
            guard let rel = f.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: rel, relativeTo: fileURL)?.absoluteURL else {
                throw HostError("잘못된 파일 주소: \(f.path)")
            }
            let d = try await download(url)
            guard sha256Hex(d) == f.sha256.lowercased() else {
                throw HostError("\(f.path) 해시가 목록과 다릅니다. 설치를 중단합니다.")
            }
            extras.append(ExtraFile(path: f.path, data: d, executable: f.executable ?? false))
        }
        problems = Library.check(extras: extras)
        guard problems.isEmpty else { throw HostError(problems.joined(separator: "\n")) }
        return try Library.place(manifest: entry.manifest, payload: data, extras: extras)
    }

    static func download(_ url: URL) async throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url) }
        let (data, resp) = try await URLSession.shared.data(from: url)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HostError("다운로드 실패 (\(http.statusCode)): \(url.absoluteString)")
        }
        return data
    }

    /// 빌드된 확장 폴더들로 index.json 을 만든다 (CI·스크립트용).
    /// dist/<id>/{manifest.json, 실행 파일} → index.json
    public static func buildIndex(distDirectory: URL, sourceBase: String?) throws -> RegistryIndex {
        let fm = FileManager.default
        let dirs = try fm.contentsOfDirectory(at: distDirectory, includingPropertiesForKeys: nil)
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var entries: [RegistryEntry] = []
        for dir in dirs {
            let ext = try InstalledExtension.load(from: dir)
            let data = try Data(contentsOf: ext.payloadURL)
            let problems = Runner.check(ext.manifest, payload: data)
            guard problems.isEmpty else {
                throw HostError("\(ext.id): " + problems.joined(separator: ", "))
            }
            let extras = try Library.readExtras(ext)
            let extraProblems = Library.check(extras: extras)
            guard extraProblems.isEmpty else {
                throw HostError("\(ext.id): " + extraProblems.joined(separator: ", "))
            }
            entries.append(RegistryEntry(
                manifest: ext.manifest,
                file: "\(dir.lastPathComponent)/\(ext.manifest.payloadName)",
                sha256: sha256Hex(data),
                size: data.count,
                source: sourceBase.map { "\($0)/\(ext.id)" },
                files: extras.isEmpty ? nil : extras.map {
                    RegistryFile(path: $0.path, sha256: sha256Hex($0.data), size: $0.data.count, executable: $0.executable)
                }
            ))
        }
        let iso = ISO8601DateFormatter().string(from: Date())
        return RegistryIndex(schema: 1, generatedAt: iso, extensions: entries)
    }
}
