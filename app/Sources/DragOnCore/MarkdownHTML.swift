import Foundation

/// 결과 창에서 마크다운을 보여주기 위한 작은 변환기.
/// 제목·문단·목록·표·코드 블록·구분선과 굵게/기울임/코드/링크만 다룬다.
/// 원문 HTML 은 모두 글자로 바꾸고(스크립트 실행 방지), 표 칸 안의 <br> 만 줄바꿈으로 살린다.
public enum MarkdownHTML {
    public static func render(_ md: String) -> String {
        blocks(md).joined(separator: "\n")
    }

    /// 마크다운 → 맨 위 단계 HTML 덩어리들 (문단·표·목록… 하나씩)
    static func blocks(_ md: String) -> [String] {
        var out: [String] = []
        var para: [String] = []
        var list: (ordered: Bool, items: [String])?
        var code: [String]?
        var table: [[String]] = []

        func flushPara() {
            guard !para.isEmpty else { return }
            defer { para = [] }
            let total = para.reduce(0) { $0 + $1.utf8.count }
            if total <= longPara {
                out.append("<p>" + para.map(inline).joined(separator: "<br>") + "</p>")
                return
            }
            // 아주 긴 문단(줄바꿈 없는 JSON 등)은 여러 덩어리로 나눈다.
            // 한 덩어리가 통째로 크면 웹 화면이 화면 밖이라고 건너뛰지 못해 전부 배치하느라 수십 초 걸린다
            var units: [String] = []
            for line in para { units += cut(line, max: longPara / 2) }
            var groups: [[String]] = [[]], size = 0
            for u in units {
                if size > 0 && size + u.utf8.count > longPara { groups.append([]); size = 0 }
                groups[groups.count - 1].append(u)
                size += u.utf8.count
            }
            for (i, g) in groups.enumerated() {
                let cls = i == 0 ? "pa" : i == groups.count - 1 ? "pz" : "pm"
                out.append("<p class=\"\(cls)\">" + g.map(inline).joined(separator: "<br>") + "</p>")
            }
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

            // 줄 머리 판별은 앞부분만 본다 (줄 전체에 정규식을 돌리면 아주 긴 줄에서 느림)
            let head = String(t.prefix(16))
            if let m = head.range(of: #"^#{1,6} "#, options: .regularExpression) {
                flushAll()
                let level = head[m].filter { $0 == "#" }.count
                out.append("<h\(level)>\(inline(String(t.dropFirst(level + 1))))</h\(level)>")
            } else if let f = t.first, "-*_".contains(f), t.count >= 3, t.allSatisfy({ $0 == f }) {
                flushAll()
                out.append("<hr>")
            } else if head.range(of: #"^[-*+] "#, options: .regularExpression) != nil {
                flushPara()
                if list?.ordered != false { flushList(); list = (false, []) }
                list!.items.append(String(t.dropFirst(2)))
            } else if let m = head.range(of: #"^\d+[.)] "#, options: .regularExpression) {
                flushPara()
                if list?.ordered != true { flushList(); list = (true, []) }
                list!.items.append(String(t.dropFirst(head.distance(from: head.startIndex, to: m.upperBound))))
            } else {
                flushList()
                para.append(t)
            }
        }
        if let c = code { out.append("<pre><code>" + escape(c.joined(separator: "\n")) + "</code></pre>") }
        flushAll()
        return out
    }

    /// 이보다 긴 문단은 나눈다 (바이트). 보통 문서의 긴 문단(한글 수천 자)은 건드리지 않을 만큼 크게
    public static let longPara = 64_000

    /// 긴 줄을 max 바이트 안팎으로 자른다. 되도록 빈칸·쉼표 뒤에서 자른다
    public static func cut(_ line: String, max: Int) -> [String] {
        guard line.utf8.count > max else { return [line] }
        var parts: [String] = []
        var rest = Substring(line)
        while rest.utf8.count > max {
            let u = rest.utf8
            let hard = u.index(u.startIndex, offsetBy: max)
            let soft = u.index(u.startIndex, offsetBy: max * 3 / 4)
            var at = u[soft..<hard].lastIndex { $0 == 0x20 || $0 == 0x2C || $0 == 0x3B }.map { u.index(after: $0) } ?? hard
            // 글자(한글 등 여러 바이트) 중간에서 자르지 않게 글자 경계로 맞춘다
            while at > u.startIndex && at < u.endIndex && u[at] & 0xC0 == 0x80 { at = u.index(before: at) }
            parts.append(String(rest[..<at]))
            rest = rest[at...]
        }
        if !rest.isEmpty { parts.append(String(rest)) }
        return parts
    }

    /// 덩어리들을 묶음(div.ck)으로 감싼다. 묶음마다 content-visibility:auto 라 화면 밖 묶음은
    /// 웹 화면이 배치·그리기를 미룬다 (1천만 자 문서: 14초 → 0.4초). 높이는 글자 수로 어림해 두고,
    /// 한 번 그려진 묶음은 실제 높이를 기억한다(auto)
    static func chunked(_ blocks: [String]) -> String {
        var out = "", cur = "", size = 0
        func flush() {
            guard !cur.isEmpty else { return }
            let h = max(24, size / 80 * 24)
            out += "<div class=\"ck\" data-b=\"\(size)\" style=\"contain-intrinsic-size:auto \(h)px\">\n" + cur + "</div>\n"
            cur = ""; size = 0
        }
        for b in blocks {
            cur += b + "\n"
            size += b.utf8.count
            if size >= 32_000 { flush() }
        }
        flush()
        return out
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
        .ck { content-visibility: auto; }
        body.allsel .ck, body.allsel .pagebreak { background: rgba(10,132,255,.3); }
        p.pa { margin-bottom: 0; } p.pm { margin: 0; } p.pz { margin-top: 0; }
        .pagebreak::before, .pagebreak::after { content: ""; flex: 1; border-top: 1px dashed rgba(128,128,128,.45); }
        </style></head><body>
        \(chunked(blocks(md)))
        </body></html>
        """
    }

    /// 여러 쪽을 한 문서로 이어 붙인다. 쪽마다 id="p1"… 구역과 "2쪽" 구분선을 넣는다.
    /// 한 문서여야 쪽 경계를 넘어 드래그로 골라 복사할 수 있다
    public static func pages(_ pages: [String]) -> String {
        guard pages.count > 1 else { return page(pages.first ?? "") }
        let body = pages.enumerated().map { i, md in
            let sep = i == 0 ? "" : "<div class=\"pagebreak\" aria-hidden=\"true\"><span>\(i + 1)쪽</span></div>\n"
            return sep + "<section class=\"pg\" id=\"p\(i + 1)\">\n\(chunked(blocks(md)))</section>"
        }.joined(separator: "\n")
        return page("").replacingOccurrences(of: "</body>", with: body + "\n</body>")
    }

    private static let amp = Array("&amp;".utf8), lt = Array("&lt;".utf8),
                       gt = Array("&gt;".utf8), quot = Array("&quot;".utf8)

    /// 한 번 훑어서 바꾼다 (바꿀 글자가 없으면 그대로)
    static func escape(_ s: String) -> String {
        guard s.utf8.contains(where: { $0 == 0x26 || $0 == 0x3C || $0 == 0x3E || $0 == 0x22 }) else { return s }
        var out: [UInt8] = []
        out.reserveCapacity(s.utf8.count + s.utf8.count / 8)
        for b in s.utf8 {
            switch b {
            case 0x26: out.append(contentsOf: amp)
            case 0x3C: out.append(contentsOf: lt)
            case 0x3E: out.append(contentsOf: gt)
            case 0x22: out.append(contentsOf: quot)
            default: out.append(b)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func inline(_ s: String) -> String {
        // 정규식은 해당 글자가 있을 때만 돌린다 (큰 문서에서 정규식 한 번이 수백 ms)
        let hasLT = s.utf8.contains(0x3C), hasBQ = s.utf8.contains(0x60), hasStar = s.utf8.contains(0x2A)
        var link = false, prev: UInt8 = 0
        for c in s.utf8 { if prev == 0x5D && c == 0x28 { link = true; break }; prev = c }  // "]("
        var h = escape(s)
        if hasLT {
            h = h.replacingOccurrences(of: #"&lt;br\s*/?&gt;"#, with: "<br>", options: [.regularExpression, .caseInsensitive])
        }
        if hasBQ { h = h.replacingOccurrences(of: #"`([^`]+)`"#, with: "<code>$1</code>", options: .regularExpression) }
        if link {
            // 이미지는 링크 없이 설명 글자만 (결과 창은 파일을 따로 읽지 않음)
            h = h.replacingOccurrences(of: #"!\[([^\]]*)\]\([^)]*\)"#, with: "[그림 $1]", options: .regularExpression)
            h = h.replacingOccurrences(of: #"\[([^\]]+)\]\((https?://[^)\s]+)\)"#, with: "<a href=\"$2\">$1</a>",
                                       options: .regularExpression)
        }
        if hasStar {
            h = h.replacingOccurrences(of: #"\*\*([^*]+)\*\*"#, with: "<b>$1</b>", options: .regularExpression)
            h = h.replacingOccurrences(of: #"(?<![\w*])\*([^*\s][^*]*)\*(?![\w*])"#, with: "<i>$1</i>", options: .regularExpression)
        }
        return h
    }
}
