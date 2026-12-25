import Foundation

// 856 rerun：run 51764389842 runner 未取得任务（基础设施），重触发构建，代码不变。
/// 855 TTML 歌词（Apple Music 逐字 TTML 为主，兼容普通行级 TTML）→ 增强 LRC，
/// 喂现有 Lyrics.parse，逐字点亮 / 翻译第二行都走原有渲染，不改播放页。
/// 入口在 Lyrics.parse：文本像 TTML 才转，转不出（不是 TTML / 无歌词行）返回 nil 原样走 LRC。
/// 翻译取行内 x-translation 或 head 里 iTunesMetadata translations（多语言优先中文），
/// 没有翻译时才用罗马音（x-roman / transliterations）占翻译第二行；都没有就不造。
enum TTMLLyrics855 {
    struct Seg855 {
        var time: Double?
        var end: Double?
        var text: String
    }
    struct Line855 {
        var begin: Double
        var end: Double?
        var key: String?
        var segs: [Seg855] = []
        var translation: String?
        var roman: String?
    }

    static func toEnhancedLRC(_ text: String) -> String? {
        let head = text.prefix(2048)
        guard head.contains("<tt"), head.contains("ttml") || text.contains("itunes:key") else { return nil }
        guard let data = text.data(using: .utf8) else { return nil }
        let d = Delegate855()
        let p = XMLParser(data: data)
        p.delegate = d
        p.shouldProcessNamespaces = false
        guard p.parse(), !d.lines.isEmpty else { return nil }

        let trans = d.preferred(d.translations, order: d.translationOrder)
        let roman = d.preferred(d.transliterations, order: d.transliterationOrder)
        let lines = d.lines.enumerated()
            .sorted { $0.element.begin != $1.element.begin ? $0.element.begin < $1.element.begin : $0.offset < $1.offset }
            .map { $0.element }
        var out: [String] = []
        for (i, line) in lines.enumerated() {
            guard let main = mainLine(line, nextBegin: i + 1 < lines.count ? lines[i + 1].begin : nil) else { continue }
            out.append(main)
            let extra = line.translation ?? line.key.flatMap { trans[$0] }
                ?? line.roman ?? line.key.flatMap { roman[$0] }
            if let extra {
                let t = clean(extra)
                if !t.isEmpty, t != clean(line.segs.map(\.text).joined()) {
                    out.append("[\(LyricSrc.ts(line.begin))]" + escape(t))
                }
            }
        }
        return out.isEmpty ? nil : out.joined(separator: "\n")
    }

    /// 一行 → [mm:ss.xx]<mm:ss.xx>字…<结束>；无逐字时间就普通行级 [mm:ss.xx]整行
    private static func mainLine(_ line: Line855, nextBegin: Double?) -> String? {
        var segs = line.segs.filter { !$0.text.isEmpty }
        // span 时间相对行首写的 TTML（begin 小于行首且加上行首落在行内）→ 换算成绝对时间
        for j in segs.indices {
            if let t = segs[j].time, t < line.begin - 0.001,
               t + line.begin <= (line.end ?? line.begin + 30) + 0.5 {
                segs[j].time = t + line.begin
                if let e = segs[j].end { segs[j].end = e + line.begin }
            }
        }
        let whole = clean(segs.map(\.text).joined())
        guard !whole.isEmpty else { return nil }
        let timed = segs.filter { $0.time != nil }
        guard !timed.isEmpty else { return "[\(LyricSrc.ts(line.begin))]" + escape(whole) }
        // 无时间的碎片并到相邻逐字段：行首的并进第一段，中间/行尾的并进前一段
        var merged: [Seg855] = []
        var lead = ""
        for s in segs {
            if s.time == nil {
                if merged.isEmpty { lead += s.text } else { merged[merged.count - 1].text += s.text }
            } else if let last = merged.last, let lt = last.time, let t = s.time, abs(lt - t) < 0.001 {
                merged[merged.count - 1].text += s.text
                if merged[merged.count - 1].end == nil { merged[merged.count - 1].end = s.end }
            } else {
                var s = s
                if merged.isEmpty, !lead.isEmpty { s.text = lead + s.text; lead = "" }
                merged.append(s)
            }
        }
        let end = line.end ?? merged.last?.end ?? nextBegin
        let hasEnd: Bool = {
            guard let end, let last = merged.last?.time else { return false }
            return end > last + 0.001
        }()
        // 只有一个逐字段又没结束时间：Lyrics.words 要 ≥2 个标记才认，单标记会漏进正文，退普通行
        if merged.count == 1, !hasEnd {
            return "[\(LyricSrc.ts(line.begin))]" + escape(whole)
        }
        var body = ""
        for s in merged { body += "<\(LyricSrc.ts(s.time ?? line.begin))>" + escape(s.text) }
        if hasEnd, let end { body += "<\(LyricSrc.ts(end))>" }
        return "[\(LyricSrc.ts(line.begin))]" + body
    }

    /// 折叠格式化空白：含换行的空白段，汉字之间直接去掉，拉丁词之间留一个空格
    static func clean(_ s: String) -> String {
        var out = ""
        let parts = s.components(separatedBy: .newlines)
        for (i, part) in parts.enumerated() {
            let t = i == 0 ? part : part.trimmingCharacters(in: .whitespaces)
            if i > 0, !out.isEmpty, !t.isEmpty,
               let a = out.last, let b = t.first, a.isASCII, b.isASCII, a != " ", b != " " {
                out += " "
            }
            out += t
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// 正文里长得像逐字时间标记的 <mm:ss> 别被 Lyrics.parse 误认；
    /// 段内换行是排版折行：汉字间去掉，拉丁词间留一个空格，段尾原有空格保留
    private static func escape(_ s: String) -> String {
        var v = s
        if v.contains("\n") {
            let parts = v.components(separatedBy: "\n")
            var out = parts[0]
            for part in parts.dropFirst() {
                let t = part.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { continue }
                let base = out.trimmingCharacters(in: .whitespaces)
                if let a = base.last, let b = t.first, a.isASCII, b.isASCII {
                    out = base + " " + t
                } else {
                    out = base + t
                }
            }
            v = out
        }
        return v.replacingOccurrences(of: #"<(\d{1,3}:\d{1,2})"#, with: "< $1", options: .regularExpression)
    }

    /// TTML 时间：0:01.234 / 01:23.456 / 12.345s / 12345ms / 2m / 1h / 00:00:12:15（帧按 30fps）
    static func time(_ s: String?) -> Double? {
        guard var v = s?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        if v.hasSuffix("ms") { return Double(v.dropLast(2)).map { $0 / 1000 } }
        if v.hasSuffix("s") { return Double(v.dropLast()) }
        if v.hasSuffix("m") { return Double(v.dropLast()).map { $0 * 60 } }
        if v.hasSuffix("h") { return Double(v.dropLast()).map { $0 * 3600 } }
        if v.hasSuffix("f") { return Double(v.dropLast()).map { $0 / 30 } }
        v = v.replacingOccurrences(of: ",", with: ".")
        let parts = v.split(separator: ":").map { Double($0) }
        guard parts.allSatisfy({ $0 != nil }) else { return nil }
        let n = parts.compactMap { $0 }
        switch n.count {
        case 1: return n[0]
        case 2: return n[0] * 60 + n[1]
        case 3: return n[0] * 3600 + n[1] * 60 + n[2]
        case 4: return n[0] * 3600 + n[1] * 60 + n[2] + n[3] / 30
        default: return nil
        }
    }
}

private final class Delegate855: NSObject, XMLParserDelegate {
    var lines: [TTMLLyrics855.Line855] = []
    var translations: [String: [String: String]] = [:]       // lang → key → 文本
    var translationOrder: [String] = []
    var transliterations: [String: [String: String]] = [:]
    var transliterationOrder: [String] = []

    func preferred(_ all: [String: [String: String]], order: [String]) -> [String: String] {
        if let zh = order.first(where: { $0.lowercased().hasPrefix("zh") }), let d = all[zh] { return d }
        if let first = order.first, let d = all[first] { return d }
        return [:]
    }

    private var inBody = false
    private var divBegins: [Double?] = []
    private var line: TTMLLyrics855.Line855?
    private var lastEnd: Double?
    private struct Span855 { var begin: Double?; var end: Double?; var role: String }
    private var spans: [Span855] = []
    private var metaKind: String?        // "translation" / "transliteration"
    private var metaLang = ""
    private var metaFor: String?
    private var metaText = ""

    func parser(_ p: XMLParser, didStartElement el: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        switch el {
        case "body":
            inBody = true
        case "div" where inBody:
            divBegins.append(TTMLLyrics855.time(a["begin"]))
        case "p" where inBody:
            var begin = TTMLLyrics855.time(a["begin"]) ?? divBegins.last.flatMap { $0 } ?? lastEnd ?? 0
            var end = TTMLLyrics855.time(a["end"])
            // p 时间相对 div 首写的 TTML（begin 小于 div begin）→ 换算绝对；Apple 绝对时间不受影响
            if let db = divBegins.last.flatMap({ $0 }), db > 0, begin < db {
                begin += db
                if let e = end { end = e + db }
            }
            if end == nil, let dur = TTMLLyrics855.time(a["dur"]) { end = begin + dur }
            line = TTMLLyrics855.Line855(begin: begin, end: end,
                                         key: a["itunes:key"] ?? a["xml:id"] ?? a["id"])
            spans = []
        case "span" where line != nil:
            let parent = spans.last
            spans.append(Span855(begin: TTMLLyrics855.time(a["begin"]) ?? parent?.begin,
                                 end: TTMLLyrics855.time(a["end"]) ?? parent?.end,
                                 role: a["ttm:role"] ?? parent?.role ?? ""))
        case "br" where line != nil:
            appendText(" ")
        case "translation", "transliteration":
            metaKind = el
            metaLang = a["xml:lang"] ?? ""
        case "text" where metaKind != nil:
            metaFor = a["for"]
            metaText = ""
        default:
            break
        }
    }

    func parser(_ p: XMLParser, foundCharacters s: String) {
        if metaFor != nil { metaText += s; return }
        guard line != nil else { return }
        appendText(s)
    }

    func parser(_ p: XMLParser, foundCDATA d: Data) {
        parser(p, foundCharacters: String(decoding: d, as: UTF8.self))
    }

    private func appendText(_ s: String) {
        guard line != nil, !s.isEmpty else { return }
        // 美化排版的换行缩进不是歌词；同行内的空格（英文词间）保留
        if s.contains("\n"), s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        let role = spans.last?.role ?? ""
        guard var l = line else { return }
        if role.contains("translation") {
            l.translation = (l.translation ?? "") + s
        } else if role.contains("roman") {
            l.roman = (l.roman ?? "") + s
        } else {
            l.segs.append(TTMLLyrics855.Seg855(time: spans.last?.begin, end: spans.last?.end, text: s))
        }
        line = l
    }

    func parser(_ p: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
        switch el {
        case "body":
            inBody = false
        case "div" where inBody:
            if !divBegins.isEmpty { divBegins.removeLast() }
        case "p" where line != nil:
            if var l = line {
                l.translation = l.translation.map(TTMLLyrics855.clean)
                l.roman = l.roman.map(TTMLLyrics855.clean)
                if !TTMLLyrics855.clean(l.segs.map(\.text).joined()).isEmpty {
                    lines.append(l)
                    lastEnd = l.end ?? l.begin
                }
            }
            line = nil
            spans = []
        case "span" where line != nil:
            if !spans.isEmpty { spans.removeLast() }
        case "text" where metaKind != nil:
            if let key = metaFor {
                let t = TTMLLyrics855.clean(metaText)
                if !t.isEmpty {
                    if metaKind == "translation" {
                        if translations[metaLang] == nil { translationOrder.append(metaLang) }
                        if translations[metaLang]?[key] == nil { translations[metaLang, default: [:]][key] = t }
                    } else {
                        if transliterations[metaLang] == nil { transliterationOrder.append(metaLang) }
                        if transliterations[metaLang]?[key] == nil { transliterations[metaLang, default: [:]][key] = t }
                    }
                }
            }
            metaFor = nil
            metaText = ""
        case "translation", "transliteration":
            metaKind = nil
            metaLang = ""
        default:
            break
        }
    }
}
