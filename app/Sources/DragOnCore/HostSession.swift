import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// 확장 1회 실행 동안 확장이 쓸 수 있는 앱 기능.
///
/// 안전 규칙:
/// - 확장은 파일 경로를 모른다. 입력은 index 로만 읽는다.
/// - 쓰기는 출력 폴더 안에서만, 파일 이름만 정할 수 있다 (경로 문자 금지).
/// - image / pdf / notify 는 manifest 에 적은 권한이 있어야 쓸 수 있다.
public final class HostSession {
    public let manifest: Manifest
    public let inputs: [URL]
    public let outputDirectory: URL

    /// 이번 실행에서 만든 파일들
    public private(set) var outputs: [URL] = []
    public private(set) var logs: [String] = []
    public private(set) var notifications: [String] = []
    /// 확장이 fail 로 알려준 에러
    public private(set) var failure: String?

    /// notify 를 앱 화면에 띄울 때 쓰는 콜백
    public var onNotify: ((String) -> Void)?
    public var onLog: ((String) -> Void)?

    var pending: [UInt8] = []

    /// 한 번에 다룰 수 있는 최대 크기 (입력 읽기·출력 쓰기 각각)
    public static let maxIOBytes = 512 * 1024 * 1024

    public init(manifest: Manifest, inputs: [URL], outputDirectory: URL? = nil) {
        self.manifest = manifest
        self.inputs = inputs
        self.outputDirectory = outputDirectory
            ?? inputs.first?.deletingLastPathComponent()
            ?? FileManager.default.temporaryDirectory
    }

    /// 확장에 처음 넘겨줄 요청 메시지
    func runRequest(options: [String: Any]) -> [UInt8] {
        let files: [[String: Any]] = inputs.enumerated().map { i, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return ["index": i, "name": url.lastPathComponent,
                    "ext": url.pathExtension.lowercased(), "size": size]
        }
        return Wire.encode(["files": files, "options": options])
    }

    /// 확장이 call() 로 보낸 메시지 하나를 처리하고 응답을 만든다.
    func handle(_ message: [UInt8]) -> [UInt8] {
        do {
            let (h, body) = try Wire.decode(message)
            guard let method = h["method"] as? String else { throw HostError("method가 없습니다") }
            let (rh, rb) = try dispatch(method, h, body)
            return Wire.encode(rh, body: rb)
        } catch {
            return Wire.encode(["error": String(describing: error)])
        }
    }

    private func require(_ perm: String) throws {
        guard manifest.permissions.contains(perm) else {
            throw HostError("'\(perm)' 권한이 manifest에 없습니다")
        }
    }

    private func input(_ h: [String: Any], _ key: String = "index") throws -> URL {
        guard let i = h[key] as? Int, inputs.indices.contains(i) else {
            throw HostError("잘못된 입력 파일 번호")
        }
        return inputs[i]
    }

    private func dispatch(_ method: String, _ h: [String: Any], _ body: Data) throws -> ([String: Any], Data) {
        switch method {
        case "input.read":
            let url = try input(h)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= Self.maxIOBytes else { throw HostError("파일이 너무 큽니다") }
            return ([:], try Data(contentsOf: url))

        case "output.write":
            guard body.count <= Self.maxIOBytes else { throw HostError("출력이 너무 큽니다") }
            let url = try reserveOutput(h["name"] as? String ?? "")
            try body.write(to: url)
            outputs.append(url)
            return (["name": url.lastPathComponent], Data())

        case "image.convert":
            try require("image")
            let src = try input(h)
            let to = (h["to"] as? String ?? "jpg").lowercased()
            let url = try reserveOutput(src.deletingPathExtension().lastPathComponent + "." + to)
            try ImageOps.convert(src, to: url, format: to,
                                 quality: h["quality"] as? Double, maxSize: h["maxSize"] as? Int)
            outputs.append(url)
            return (["name": url.lastPathComponent], Data())

        case "pdf.merge":
            try require("pdf")
            guard let idx = h["indices"] as? [Int], !idx.isEmpty else { throw HostError("indices가 비어 있습니다") }
            let srcs = try idx.map { i -> URL in
                guard inputs.indices.contains(i) else { throw HostError("잘못된 입력 파일 번호") }
                return inputs[i]
            }
            let url = try reserveOutput(h["name"] as? String ?? "merged.pdf")
            try PDFOps.merge(srcs, to: url)
            outputs.append(url)
            return (["name": url.lastPathComponent], Data())

        case "notify":
            try require("notify")
            let msg = String((h["message"] as? String ?? "").prefix(300))
            notifications.append(msg)
            onNotify?(msg)
            return ([:], Data())

        case "log":
            let msg = String((h["message"] as? String ?? "").prefix(2000))
            logs.append(msg)
            onLog?(msg)
            return ([:], Data())

        case "fail":
            failure = String((h["message"] as? String ?? "알 수 없는 오류").prefix(500))
            return ([:], Data())

        default:
            throw HostError("모르는 기능: \(method)")
        }
    }

    /// 출력 파일 이름을 검사하고, 겹치지 않는 경로를 정한다.
    func reserveOutput(_ rawName: String) throws -> URL {
        let name = rawName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.count <= 200, !name.hasPrefix("."),
              !name.contains("/"), !name.contains(":"), !name.contains("\0")
        else { throw HostError("쓸 수 없는 파일 이름: \(rawName)") }

        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        let fm = FileManager.default
        var n = 1
        while true {
            let candidate = n == 1 ? name : (ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            let url = outputDirectory.appendingPathComponent(candidate)
            if !fm.fileExists(atPath: url.path), !outputs.contains(url) { return url }
            n += 1
        }
    }
}

enum ImageOps {
    static func convert(_ src: URL, to dst: URL, format: String, quality: Double?, maxSize: Int?) throws {
        let types: [String: UTType] = ["jpg": .jpeg, "jpeg": .jpeg, "png": .png, "heic": .heic, "tiff": .tiff]
        guard let type = types[format] else { throw HostError("지원하지 않는 이미지 형식: \(format)") }
        guard let source = CGImageSourceCreateWithURL(src as CFURL, nil) else {
            throw HostError("이미지를 열 수 없습니다: \(src.lastPathComponent)")
        }
        let image: CGImage?
        if let maxSize, maxSize > 0 {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxSize,
            ]
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let image else { throw HostError("이미지를 읽을 수 없습니다: \(src.lastPathComponent)") }
        guard let dest = CGImageDestinationCreateWithURL(dst as CFURL, type.identifier as CFString, 1, nil) else {
            throw HostError("결과 파일을 만들 수 없습니다")
        }
        var props: [CFString: Any] = [:]
        if let q = quality { props[kCGImageDestinationLossyCompressionQuality] = max(0, min(1, q)) }
        // 원본의 회전 정보(EXIF orientation) 유지 (썸네일 경로는 이미 회전 적용됨)
        if maxSize == nil,
           let meta = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let o = meta[kCGImagePropertyOrientation] {
            props[kCGImagePropertyOrientation] = o
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw HostError("이미지 저장 실패") }
    }
}

enum PDFOps {
    static func merge(_ srcs: [URL], to dst: URL) throws {
        let out = PDFDocument()
        for src in srcs {
            guard let doc = PDFDocument(url: src) else {
                throw HostError("PDF를 열 수 없습니다: \(src.lastPathComponent)")
            }
            for i in 0..<doc.pageCount {
                if let page = doc.page(at: i) { out.insert(page, at: out.pageCount) }
            }
        }
        guard out.write(to: dst) else { throw HostError("PDF 저장 실패") }
    }
}
