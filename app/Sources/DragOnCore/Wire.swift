import Foundation

/// 앱 ↔ 확장 메시지: [헤더 길이 u32 LE][헤더 JSON][본문 바이트]
enum Wire {
    static func encode(_ header: [String: Any], body: Data = Data()) -> [UInt8] {
        let h = (try? JSONSerialization.data(withJSONObject: header)) ?? Data("{}".utf8)
        var out = [UInt8]()
        out.reserveCapacity(4 + h.count + body.count)
        withUnsafeBytes(of: UInt32(h.count).littleEndian) { out.append(contentsOf: $0) }
        out.append(contentsOf: h)
        out.append(contentsOf: body)
        return out
    }

    static func decode(_ bytes: [UInt8]) throws -> (header: [String: Any], body: Data) {
        guard bytes.count >= 4 else { throw HostError("메시지가 너무 짧습니다") }
        let hl = Int(UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24)
        guard bytes.count >= 4 + hl else { throw HostError("헤더 길이가 맞지 않습니다") }
        let obj = try JSONSerialization.jsonObject(with: Data(bytes[4..<(4 + hl)]))
        guard let header = obj as? [String: Any] else { throw HostError("헤더가 JSON 객체가 아닙니다") }
        return (header, Data(bytes[(4 + hl)...]))
    }
}

public struct HostError: Error, CustomStringConvertible, LocalizedError {
    public let description: String
    public init(_ d: String) { description = d }
    public var errorDescription: String? { description }
}
