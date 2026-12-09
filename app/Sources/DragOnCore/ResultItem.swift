import Foundation

/// 확장이 결과 창에 보여 달라고 넘긴 항목 하나 (입력 파일 하나당 하나가 보통)
///
/// 스크립트 확장은 `preview` 권한이 있을 때 표준출력에 한 줄로 쓴다:
/// `result: {"file":"/경로/a.png","text":"읽은 글자","format":"text"}`
public struct ResultItem: Codable, Equatable, Sendable {
    /// 왼쪽에 미리보기로 보여줄 파일 (보통 입력 파일)
    public var file: String?
    /// 제목. 없으면 파일 이름
    public var title: String?
    /// 제목 아래 한 줄 설명 (예: "0.3초 · 120자")
    public var subtitle: String?
    /// 오른쪽에 보여줄 결과 텍스트
    public var text: String
    /// "text"(기본) 또는 "markdown"
    public var format: String?
    /// 이 항목만 실패했을 때 이유
    public var error: String?
    /// 여러 페이지 문서의 페이지별 결과 (1쪽부터 차례로). 있으면 결과 창이 페이지를 넘길 수 있다
    public var pages: [String]?

    public init(file: String? = nil, title: String? = nil, subtitle: String? = nil,
                text: String = "", format: String? = nil, error: String? = nil, pages: [String]? = nil) {
        self.file = file; self.title = title; self.subtitle = subtitle
        self.text = text; self.format = format; self.error = error; self.pages = pages
    }

    /// 페이지 수 (pages 가 없으면 1)
    public var pageCount: Int { max(1, pages?.count ?? 1) }

    /// n번째(0부터) 페이지 텍스트. pages 가 없으면 전체 text
    public func page(_ n: Int) -> String {
        guard let pages, !pages.isEmpty else { return text }
        return pages[min(max(0, n), pages.count - 1)]
    }

    public var isMarkdown: Bool { format?.lowercased() == "markdown" }
    public var displayTitle: String {
        title ?? file.map { ($0 as NSString).lastPathComponent } ?? "결과"
    }

    static let prefix = "result:"

    /// "result: {JSON}" 줄을 읽는다. 형식이 틀리면 nil
    public static func parse(line: String) -> ResultItem? {
        guard line.hasPrefix(prefix) else { return nil }
        let json = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return try? JSONDecoder().decode(ResultItem.self, from: Data(json.utf8))
    }

    // text 가 없어도 받는다 (error 만 있는 항목). pages 만 있으면 pages 를 이어 붙여 text 로 쓴다
    enum CodingKeys: String, CodingKey { case file, title, subtitle, text, format, error, pages }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        file = try c.decodeIfPresent(String.self, forKey: .file)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        format = try c.decodeIfPresent(String.self, forKey: .format)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        pages = try c.decodeIfPresent([String].self, forKey: .pages)
        if text.isEmpty, let pages { text = pages.joined(separator: "\n\n") }
    }
}
