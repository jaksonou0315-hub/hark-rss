// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation

/// 把 XHTML/HTML 转为纯文本（用于听书、全文搜索、摘录）。基于正则，不依赖 WebKit，可在后台线程调用。
enum YUEHTMLText {
    private static let blockTags = "p|div|br|h[1-6]|li|tr|blockquote|section|article|header|footer|pre|dd|dt|hr|table|ul|ol"

    static func plainText(fromHTML html: String) -> String {
        var s = html
        // 去掉 head / script / style / 注释
        s = replace(s, #"(?is)<head\b.*?</head\s*>"#, "")
        s = replace(s, #"(?is)<(script|style)\b.*?</\1\s*>"#, "")
        s = replace(s, #"(?s)<!--.*?-->"#, "")
        // 块级标签边界 → 换行
        s = replace(s, "(?i)<\\s*/?\\s*(\(blockTags))\\b[^>]*>", "\n")
        // 图片 alt 不保留，其余标签全部去掉
        s = replace(s, #"(?s)<[^>]+>"#, "")
        s = decodeEntities(s)
        // 规整空白：每行去首尾空白，合并多余空行
        let lines = s.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{3000}\u{00A0}"))) }
        var out: [String] = []
        var lastEmpty = true
        for line in lines {
            if line.isEmpty {
                if !lastEmpty { out.append("") }
                lastEmpty = true
            } else {
                out.append(line)
                lastEmpty = false
            }
        }
        while out.last == "" { out.removeLast() }
        return out.joined(separator: "\n")
    }

    static func plainText(fromData data: Data) -> String {
        let html = String(data: data, encoding: .utf8) ?? YUETextDecoder.decode(data).text
        return plainText(fromHTML: html)
    }

    static func plainText(fileURL: URL) -> String {
        guard let data = try? Data(contentsOf: fileURL) else { return "" }
        return plainText(fromData: data)
    }

    /// 从 XHTML 中取 <title> 或第一个 h1-h3 作为标题
    static func title(fromHTML html: String) -> String? {
        for pattern in [#"(?is)<h[1-3]\b[^>]*>(.*?)</h[1-3]\s*>"#, #"(?is)<title\b[^>]*>(.*?)</title\s*>"#] {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let r = Range(m.range(at: 1), in: html) else { continue }
            let t = plainText(fromHTML: String(html[r])).replacingOccurrences(of: "\n", with: " ")
            if !t.isEmpty { return t }
        }
        return nil
    }

    /// 简介清洗（封面与简介，2026-12-13）：去 HTML 标签、解码实体（含二次转义的 &lt;p&gt;）、合并空白为单个空格
    static func cleanSummary(_ raw: String) -> String {
        var s = decodeEntities(raw)                                   // &lt;p&gt; → <p>
        s = replace(s, #"(?s)<[^>]+>"#, " ")
        s = decodeEntities(s)
        s = replace(s, #"[\s\x{00A0}\x{3000}]+"#, " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
            "mdash": "—", "ndash": "–", "hellip": "…", "lsquo": "‘", "rsquo": "’",
            "ldquo": "“", "rdquo": "”", "middot": "·", "copy": "©", "ensp": " ", "emsp": "\u{3000}"
        ]
        guard let re = try? NSRegularExpression(pattern: "&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);") else { return text }
        let ns = text as NSString
        var result = ""
        var last = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let body = ns.substring(with: m.range(at: 1))
            var rep: String? = nil
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                if let v = UInt32(body.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { rep = String(Character(u)) }
            } else if body.hasPrefix("#") {
                if let v = UInt32(body.dropFirst()), let u = Unicode.Scalar(v) { rep = String(Character(u)) }
            } else {
                rep = named[body]
            }
            result += rep ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    private static func replace(_ s: String, _ pattern: String, _ template: String) -> String {
        s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }
}
