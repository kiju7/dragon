import Foundation

/// 결과 창에서 마크다운을 보여주기 위한 작은 변환기.
/// 제목·문단·목록·표·코드 블록·구분선과 굵게/기울임/코드/링크만 다룬다.
/// 원문 HTML 은 모두 글자로 바꾸고(스크립트 실행 방지), 표 칸 안의 <br> 만 줄바꿈으로 살린다.
public enum MarkdownHTML {
    public static func render(_ md: String) -> String {
        var out: [String] = []
        var para: [String] = []
        var list: (ordered: Bool, items: [String])?
        var code: [String]?
        var table: [[String]] = []

        func flushPara() {
            if !para.isEmpty { out.append("<p>" + para.map(inline).joined(separator: "<br>") + "</p>"); para = [] }
        }
        func flushList() {
            if let l = list {
                let tag = l.ordered ? "ol" : "ul"
                out.append("<\(tag)>" + l.items.map { "<li>\(inline($0))</li>" }.joined() + "</\(tag)>")
                list = nil
            }
        }
        func flushTable() {
            guard !table.isEmpty else { return }
            var rows = table
            table = []
            var html = "<table>"
            // 둘째 줄이 |---|---| 이면 첫 줄은 머리글
            if rows.count >= 2, rows[1].allSatisfy({ $0.range(of: #"^:?-{1,}:?$"#, options: .regularExpression) != nil }) {
                html += "<thead><tr>" + rows[0].map { "<th>\(inline($0))</th>" }.joined() + "</tr></thead>"
                rows.removeFirst(2)
            }
            html += "<tbody>" + rows.map { "<tr>" + $0.map { "<td>\(inline($0))</td>" }.joined() + "</tr>" }.joined()
            out.append(html + "</tbody></table>")
        }
        func flushAll() { flushPara(); flushList(); flushTable() }

        for raw in md.components(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            let t = line.trimmingCharacters(in: .whitespaces)

            if code != nil {
                if t.hasPrefix("```") { out.append("<pre><code>" + escape(code!.joined(separator: "\n")) + "</code></pre>"); code = nil }
                else { code!.append(line) }
                continue
            }
            if t.hasPrefix("```") { flushAll(); code = []; continue }
            if t.isEmpty { flushAll(); continue }

            if t.hasPrefix("|") {
                flushPara(); flushList()
                var cells = t.dropFirst().components(separatedBy: "|")
                if t.hasSuffix("|"), !cells.isEmpty { cells.removeLast() }
                table.append(cells.map { $0.trimmingCharacters(in: .whitespaces) })
                continue
            }
            flushTable()

            if let m = t.range(of: #"^#{1,6} "#, options: .regularExpression) {
                flushAll()
                let level = t[m].filter { $0 == "#" }.count
                out.append("<h\(level)>\(inline(String(t[m.upperBound...])))</h\(level)>")
            } else if t.range(of: #"^(-{3,}|\*{3,}|_{3,})$"#, options: .regularExpression) != nil {
                flushAll()
                out.append("<hr>")
            } else if let m = t.range(of: #"^[-*+] "#, options: .regularExpression) {
                flushPara()
                if list?.ordered != false { flushList(); list = (false, []) }
                list!.items.append(String(t[m.upperBound...]))
            } else if let m = t.range(of: #"^\d+[.)] "#, options: .regularExpression) {
                flushPara()
                if list?.ordered != true { flushList(); list = (true, []) }
                list!.items.append(String(t[m.upperBound...]))
            } else {
                flushList()
                para.append(t)
            }
        }
        if let c = code { out.append("<pre><code>" + escape(c.joined(separator: "\n")) + "</code></pre>") }
        flushAll()
        return out.joined(separator: "\n")
    }

    /// 화면에 띄울 완성된 HTML 문서 (밝은/어두운 모드 모두 맞춤)
    public static func page(_ md: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <style>
        :root { color-scheme: light dark; }
        html, body { background: transparent; }
        body { font: 14px/1.65 -apple-system, "Apple SD Gothic Neo", sans-serif; margin: 46px 22px 22px;
               word-break: break-word; }
        @media (prefers-color-scheme: dark) { body { color: rgba(255,255,255,.9); } a { color: #6cb4ff; } }
        h1,h2,h3,h4,h5,h6 { line-height: 1.3; margin: 1.2em 0 .5em; }
        h1 { font-size: 1.6em; } h2 { font-size: 1.35em; } h3 { font-size: 1.15em; }
        table { border-collapse: collapse; margin: .8em 0; font-size: 13px; display: block; overflow-x: auto; }
        th, td { border: 1px solid rgba(128,128,128,.4); padding: 4px 8px; vertical-align: top;
                 word-break: keep-all; overflow-wrap: anywhere; min-width: 4em; }
        th { background: rgba(128,128,128,.12); }
        pre { background: rgba(128,128,128,.12); padding: 10px; border-radius: 6px; overflow-x: auto; }
        code { font: 12.5px ui-monospace, Menlo, monospace; }
        hr { border: 0; border-top: 1px solid rgba(128,128,128,.4); }
        .pagebreak { display: flex; align-items: center; gap: 10px; margin: 28px 0 18px;
                     color: rgba(128,128,128,.9); font-size: 11px; font-weight: 600;
                     -webkit-user-select: none; user-select: none; }
        .pagebreak::before, .pagebreak::after { content: ""; flex: 1; border-top: 1px dashed rgba(128,128,128,.45); }
        </style></head><body>
        \(render(md))
        </body></html>
        """
    }

    /// 여러 쪽을 한 문서로 이어 붙인다. 쪽마다 id="p1"… 구역과 "2쪽" 구분선을 넣는다
    /// (쪽을 넘나들며 드래그해서 고르고 복사할 수 있게, 끊지 않고 한 화면에)
    public static func pages(_ pages: [String]) -> String {
        guard pages.count > 1 else { return page(pages.first ?? "") }
        let body = pages.enumerated().map { i, md in
            let sep = i == 0 ? "" : "<div class=\"pagebreak\" aria-hidden=\"true\"><span>\(i + 1)쪽</span></div>\n"
            return sep + "<section class=\"pg\" id=\"p\(i + 1)\">\n\(render(md))\n</section>"
        }.joined(separator: "\n")
        return page("").replacingOccurrences(of: "</body>", with: body + "\n</body>")
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func inline(_ s: String) -> String {
        var h = escape(s)
        h = h.replacingOccurrences(of: #"&lt;br\s*/?&gt;"#, with: "<br>", options: [.regularExpression, .caseInsensitive])
        h = h.replacingOccurrences(of: #"`([^`]+)`"#, with: "<code>$1</code>", options: .regularExpression)
        // 이미지는 링크 없이 설명 글자만 (결과 창은 파일을 따로 읽지 않음)
        h = h.replacingOccurrences(of: #"!\[([^\]]*)\]\([^)]*\)"#, with: "[그림 $1]", options: .regularExpression)
        h = h.replacingOccurrences(of: #"\[([^\]]+)\]\((https?://[^)\s]+)\)"#, with: "<a href=\"$2\">$1</a>",
                                   options: .regularExpression)
        h = h.replacingOccurrences(of: #"\*\*([^*]+)\*\*"#, with: "<b>$1</b>", options: .regularExpression)
        h = h.replacingOccurrences(of: #"(?<![\w*])\*([^*\s][^*]*)\*(?![\w*])"#, with: "<i>$1</i>", options: .regularExpression)
        return h
    }
}
