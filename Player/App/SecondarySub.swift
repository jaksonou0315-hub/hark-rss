import Foundation

/// A text cue for the 副字幕 overlay (we draw it ourselves, so it works the same on VLC and MPV).
struct SubCue { let start: Int32; let end: Int32; let text: String }

enum SubCueParser {
    static func parse(url: URL) -> [SubCue] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return parse(data: d, ext: url.pathExtension.lowercased())
    }

    /// 888 按扩展名分派解析；图形字幕（sup/idx/二进制 sub）返回空——调用方必须明说，不能装作已开启。
    static func parse(data d: Data, ext: String) -> [SubCue] {
        // 888 图形字幕直接返回空，绝不文本解码兜底：旧实现 decode 失败后
        // String(decoding:as:UTF8) 把 PGS/VobSub 字节解成乱码再喂 SRT 解析，
        // 注释说返回空、代码却没拦。decode 返回 nil = 二进制/空，同样返回空。
        if ["sup", "idx", "pgssub", "dvdsub", "vobsub"].contains(ext.lowercased()) { return [] }
        guard let s = SubtitleService.decode(d) else { return [] }
        let cues: [SubCue]
        switch ext.lowercased() {
        case "ass", "ssa": cues = ass(s)
        case "smi", "sami": cues = smi(s)
        case "lrc": cues = lrc(s)
        case "sub": cues = microDVD(s)
        case "sbv": cues = sbv(s)
        default: cues = srt(s)   // srt / vtt 时间轴
        }
        return cues.filter { $0.end > $0.start && !$0.text.isEmpty }.sorted { $0.start < $1.start }
    }

    private static func ms(_ t: String) -> Int32? {
        let p = t.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard p.count >= 2, let sec = Double(p.last!), let min = Double(p[p.count - 2]) else { return nil }
        let hr = p.count >= 3 ? Double(p[p.count - 3]) ?? 0 : 0
        let v = (hr * 3600 + min * 60 + sec) * 1000
        guard v.isFinite, v >= 0, v < Double(Int32.max) else { return nil }
        return Int32(v)
    }
    private static func strip(_ s: String) -> String {
        s.replacingOccurrences(of: #"\{[^}]*\}|<[^>]*>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: "\u{00A0}")   // 888 ASS 硬空格，不再原样显示 \h
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// SRT and WebVTT
    private static func srt(_ s: String) -> [SubCue] {
        var out: [SubCue] = []
        let blocks = s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        for b in blocks {
            let lines = b.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[i].components(separatedBy: "-->")
            guard parts.count == 2, let a = ms(parts[0]), let e = ms(parts[1].split(separator: " ").first.map(String.init) ?? "") else { continue }
            let text = strip(lines[(i + 1)...].joined(separator: "\n"))
            if !text.isEmpty { out.append(SubCue(start: a, end: e, text: text)) }
        }
        return out
    }
    /// 888 ASS/SSA：字段顺序以 [Events] 的 Format: 行为准（不再写死 Start=f[1]/End=f[2]/Text=f[9]，
    /// 字段重排/增减的 ASS 以前会把时间读错或整条丢掉）。Text 不在末位时正文含逗号无法无歧义切分，
    /// 按字段数切分取 Text 位（ASS 规范 Text 本应末位）。
    private static func ass(_ s: String) -> [SubCue] {
        var out: [SubCue] = []
        var startIdx = 1, endIdx = 2, textIdx = 9, fieldCount = 10
        for raw in s.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.lowercased().hasPrefix("format:") {
                let fields = line.dropFirst(7).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                if let si = fields.firstIndex(of: "start"), let ei = fields.firstIndex(of: "end"),
                   let ti = fields.firstIndex(of: "text") {
                    startIdx = si; endIdx = ei; textIdx = ti; fieldCount = fields.count
                }
                continue
            }
            guard line.hasPrefix("Dialogue:") else { continue }
            let body = String(line.dropFirst(9))
            let f: [String]
            if textIdx == fieldCount - 1 {
                f = body.split(separator: ",", maxSplits: fieldCount - 1, omittingEmptySubsequences: false).map(String.init)
            } else {
                f = body.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            }
            guard f.count > max(startIdx, endIdx, textIdx),
                  let a = ms(f[startIdx]), let e = ms(f[endIdx]) else { continue }
            let text = strip(f[textIdx])
            if !text.isEmpty { out.append(SubCue(start: a, end: e, text: text)) }
        }
        return out
    }
    /// 888 SAMI/SMI：<SYNC Start=毫秒>正文，下一条 SYNC 为结束；&nbsp; 空正文是清屏标记不入列。
    private static func smi(_ s: String) -> [SubCue] {
        let ns = s as NSString
        guard let re = try? NSRegularExpression(pattern: #"(?i)<SYNC\s+Start\s*=\s*"?(\d+)"?\s*>"#) else { return [] }
        let hits = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
        var out: [SubCue] = []
        for (i, m) in hits.enumerated() {
            guard let start = Int32(ns.substring(with: m.range(at: 1))) else { continue }
            let from = m.range.location + m.range.length
            let to = i + 1 < hits.count ? hits[i + 1].range.location : ns.length
            guard to > from else { continue }
            var text = ns.substring(with: NSRange(location: from, length: to - from))
            text = text.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
            text = strip(text).replacingOccurrences(of: "&nbsp;", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let end = i + 1 < hits.count ? (Int32(ns.substring(with: hits[i + 1].range(at: 1))) ?? start + 4000) : start + 4000
            if !text.isEmpty { out.append(SubCue(start: start, end: max(end, start + 1), text: text)) }
        }
        return out
    }
    /// 888 MicroDVD .sub：{起始帧}{结束帧}正文|第二行。帧率文件里通常不写，按 23.976 估算（可能有偏差）。
    private static func microDVD(_ s: String) -> [SubCue] {
        var out: [SubCue] = []
        for line in s.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("{"), let c1 = t.firstIndex(of: "}") else { continue }
            let rest = t[t.index(after: c1)...]
            guard rest.hasPrefix("{"), let c2 = rest.firstIndex(of: "}") else { continue }
            guard let a = Double(t[t.index(after: t.startIndex)..<c1]),
                  let e = Double(rest[rest.index(after: rest.startIndex)..<c2]) else { continue }
            let text = strip(String(rest[rest.index(after: c2)...]).replacingOccurrences(of: "|", with: "\n"))
            if !text.isEmpty {
                out.append(SubCue(start: Int32(a * 1000 / 23.976), end: Int32(e * 1000 / 23.976), text: text))
            }
        }
        return out
    }
    /// 888 LRC：[mm:ss.xx]正文，结束取下一条开始（末条 +4 秒）。
    private static func lrc(_ s: String) -> [SubCue] {
        var rows: [(Int32, String)] = []
        for line in s.components(separatedBy: .newlines) {
            var rest = line.trimmingCharacters(in: .whitespaces)
            var stamps: [Int32] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = String(rest[rest.index(after: rest.startIndex)..<close])
                if let v = ms(tag) { stamps.append(v) }
                rest = String(rest[rest.index(after: close)...])
            }
            let text = strip(rest)
            if !text.isEmpty { for v in stamps { rows.append((v, text)) } }
        }
        rows.sort { $0.0 < $1.0 }
        return rows.enumerated().map { i, r in
            SubCue(start: r.0, end: i + 1 < rows.count ? max(rows[i + 1].0, r.0 + 1) : r.0 + 4000, text: r.1)
        }
    }
    /// 888 SBV：0:00:01.000,0:00:04.000 换行正文，块间空行
    private static func sbv(_ s: String) -> [SubCue] {
        var out: [SubCue] = []
        for b in s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n") {
            let lines = b.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let first = lines.first, lines.count > 1 else { continue }
            let parts = first.split(separator: ",").map(String.init)
            guard parts.count == 2, let a = ms(parts[0]), let e = ms(parts[1]) else { continue }
            let text = strip(lines[1...].joined(separator: "\n"))
            if !text.isEmpty { out.append(SubCue(start: a, end: e, text: text)) }
        }
        return out
    }
    static func line(_ cues: [SubCue], at t: Int32) -> String {
        var lo = 0, hi = cues.count
        while lo < hi { let m = (lo + hi) / 2; if cues[m].start <= t { lo = m + 1 } else { hi = m } }
        var res: [String] = []
        var i = lo - 1
        // 888 回看窗口放宽：长句/多条重叠时旧的 6 条窗口会漏掉仍在显示的条目
        while i >= 0 && i >= lo - 32 && cues[i].start > t - 120_000 {
            if cues[i].end > t { res.insert(cues[i].text, at: 0) }
            i -= 1
        }
        return res.joined(separator: "\n")
    }
}

// MARK: - 888 字幕文件验真（加载回执第一关：扩展名 / 内容 / 可解析）

/// 「已加载字幕」假成功根源之一：403 的 HTML、压缩包、空 body 都被当字幕存下来喂引擎，
/// 引擎一声不吭，界面照样报成功。这里在喂引擎前验真，失败给出具体原因。
enum SubtitleValidator888 {
    /// 文本字幕：必须能解析出至少一条 cue
    static let textExts: Set<String> = ["srt", "ass", "ssa", "vtt", "smi", "sami", "lrc", "sbv"]
    /// 图形字幕：主字幕可由 MPV/VLC 渲染（查魔数/结构），但不能作副字幕文本叠加
    static let graphicExts: Set<String> = ["sup", "idx"]
    static var allExts: Set<String> { textExts.union(graphicExts).union(["sub"]) }

    static func isGraphic(ext: String, data: Data?) -> Bool {
        let e = ext.lowercased()
        if graphicExts.contains(e) { return true }
        if e == "sub", let d = data { return SubCueParser.parse(data: d, ext: "sub").isEmpty }
        return false
    }

    /// 返回 nil = 通过；否则是给用户看的失败原因（不含文件名，调用方拼）。
    static func validate(data d: Data, name: String) -> String? {
        let ext = (name as NSString).pathExtension.lowercased()
        if d.isEmpty { return "文件是空的（0 字节），不是字幕" }
        if !allExts.contains(ext) {
            return ext.isEmpty ? "文件名没有字幕扩展名（支持 SRT/ASS/SSA/VTT/SMI/LRC/SUP/IDX/SUB）"
                               : "扩展名 .\(ext) 不是字幕格式（支持 SRT/ASS/SSA/VTT/SMI/LRC/SUP/IDX/SUB）"
        }
        // 压缩包魔数：zip / rar / 7z / gzip——在线源常把整包当字幕发回来
        let head = [UInt8](d.prefix(8))
        if head.starts(with: [0x50, 0x4B, 0x03, 0x04]) || head.starts(with: [0x50, 0x4B, 0x05, 0x06]) {
            return "下载到的是 ZIP 压缩包，不是字幕文件"
        }
        if head.starts(with: [0x52, 0x61, 0x72, 0x21]) { return "下载到的是 RAR 压缩包，不是字幕文件" }
        if head.starts(with: [0x37, 0x7A, 0xBC, 0xAF]) { return "下载到的是 7z 压缩包，不是字幕文件" }
        if head.starts(with: [0x1F, 0x8B]) { return "下载到的是 gzip 压缩包，不是字幕文件" }
        // HTML 错误页（403/404/登录页）：去掉 BOM/空白后以 < 开头且含 html/doctype
        if let s = SubtitleService.decode(d) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if t.hasPrefix("<!doctype html") || t.hasPrefix("<html") || (t.hasPrefix("<") && t.contains("</html>")) {
                return "服务器返回的是网页（多半是 403/登录页），不是字幕"
            }
            // JSON 错误体冒充文本字幕：下面解析为空统一报「解析不出」
        }
        switch ext {
        case "sup":
            // PGS：每段以 "PG" 开头
            return head.starts(with: [0x50, 0x47]) ? nil : "SUP 文件头不对，不是有效的 PGS 图形字幕"
        case "idx":
            let s = SubtitleService.decode(d) ?? ""
            return s.contains("VobSub index") || s.contains("timestamp:") ? nil : "IDX 内容不对，不是有效的 VobSub 索引"
        case "sub":
            if !SubCueParser.parse(data: d, ext: "sub").isEmpty { return nil }
            // 二进制 VobSub .sub（MPEG-PS 包头 00 00 01 BA）是图形字幕，主字幕可用
            return head.starts(with: [0x00, 0x00, 0x01, 0xBA]) ? nil : "SUB 内容既不是 MicroDVD 文本也不是 VobSub 图形字幕"
        default:
            let cues = SubCueParser.parse(data: d, ext: ext)
            if cues.isEmpty { return "内容里解析不出任何一条字幕（格式损坏或不是字幕）" }
            return nil
        }
    }

    static func validate(url: URL, name: String? = nil) -> String? {
        guard let d = try? Data(contentsOf: url) else { return "读不到文件内容" }
        // 扩展名以实际文件为准（在线标题常无扩展名），无扩展名时才看传入名
        let ext = url.pathExtension.isEmpty ? ((name ?? "") as NSString).pathExtension : url.pathExtension
        return validate(data: d, name: "x." + ext)
    }
}
