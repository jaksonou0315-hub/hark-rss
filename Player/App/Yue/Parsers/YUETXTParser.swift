// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation

/// TXT 解析：规整换行，识别章节标题；所有偏移为 UTF-16（NSString）单位
enum YUETXTParser {
    struct Result: Sendable {
        let text: String
        let chapters: [YUEChapterInfo]
        let encodingName: String
    }

    static let chapterPattern =
        #"^[ \t\u3000]*(第[零一二三四五六七八九十百千万〇两\d０-９]+[章回节卷集部篇][^\n]{0,40}|序章[^\n]{0,30}|楔子[^\n]{0,30}|番外[^\n]{0,30}|Chapter\s+\d+[^\n]{0,40})[ \t\u3000]*$"#

    static let fallbackChunk = 10_000

    static func parse(fileURL: URL) throws -> Result {
        let decoded = try YUETextDecoder.decodeFile(fileURL)
        let text = normalize(decoded.text)
        return Result(text: text, chapters: detectChapters(in: text), encodingName: decoded.encodingName)
    }

    static func parse(data: Data) -> Result {
        let decoded = YUETextDecoder.decode(data)
        let text = normalize(decoded.text)
        return Result(text: text, chapters: detectChapters(in: text), encodingName: decoded.encodingName)
    }

    /// \r\n、\r → \n；去掉 BOM 与 NUL；合并 3 个以上连续空行
    static func normalize(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "\r\n", with: "\n")
        s = s.replacingOccurrences(of: "\r", with: "\n")
        s = s.replacingOccurrences(of: "\u{FEFF}", with: "")
        s = s.replacingOccurrences(of: "\u{0}", with: "")
        s = s.replacingOccurrences(of: "\n{4,}", with: "\n\n\n", options: .regularExpression)
        return s
    }

    static func detectChapters(in text: String) -> [YUEChapterInfo] {
        let ns = text as NSString
        let total = ns.length
        guard total > 0 else { return [YUEChapterInfo(index: 0, title: "正文", start: 0, length: 0)] }

        var starts: [(Int, String)] = []
        if let regex = try? NSRegularExpression(pattern: chapterPattern, options: [.anchorsMatchLines]) {
            regex.enumerateMatches(in: text, options: [], range: NSRange(location: 0, length: total)) { m, _, _ in
                guard let m else { return }
                let title = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                starts.append((m.range.location, title))
            }
        }

        guard !starts.isEmpty else { return chunked(ns) }

        // 第一个章节前若有实质内容，作为“前言”
        if let first = starts.first, first.0 > 0 {
            let head = ns.substring(to: first.0).trimmingCharacters(in: .whitespacesAndNewlines)
            if head.count >= 20 { starts.insert((0, "前言"), at: 0) }
            else { starts[0].0 = 0 }
        }

        var chapters: [YUEChapterInfo] = []
        chapters.reserveCapacity(starts.count)
        for (i, item) in starts.enumerated() {
            let end = i + 1 < starts.count ? starts[i + 1].0 : total
            chapters.append(YUEChapterInfo(index: i, title: item.1, start: item.0, length: end - item.0))
        }
        return chapters
    }

    /// 无章节标题时每约 10000 字切一段，尽量在换行处断开
    private static func chunked(_ ns: NSString) -> [YUEChapterInfo] {
        let total = ns.length
        var chapters: [YUEChapterInfo] = []
        var pos = 0
        while pos < total {
            var end = min(pos + fallbackChunk, total)
            if end < total {
                let searchLen = min(1000, total - end)
                let r = ns.range(of: "\n", options: [], range: NSRange(location: end, length: searchLen))
                if r.location != NSNotFound { end = r.location + 1 }
            }
            // 不切断代理对
            if end < total, end > 0,
               UTF16.isLeadSurrogate(ns.character(at: end - 1)) { end += 1 }
            let idx = chapters.count
            chapters.append(YUEChapterInfo(index: idx, title: "第 \(idx + 1) 部分", start: pos, length: end - pos))
            pos = end
        }
        return chapters
    }

    // MARK: - 简介（封面与简介，2026-12-13）

    static let summaryMaxLength = 500

    /// 在前 3000 字里找「内容简介 / 简介 / 内容提要：」段落：
    /// 截到下一个空行或「第X章」等章节标题之前，最多 500 字；找不到返回 nil
    static func extractSummary(from text: String) -> String? {
        let head = String(text.prefix(3000))
        let pattern = #"(?m)^[ \t\x{3000}【\[]*(?:内容简介|内容提要|作品简介|简介)[】\]]?[ \t\x{3000}]*(?:[:：]|$)"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)),
              let r = Range(m.range, in: head) else { return nil }
        let pad = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}"))
        var rest = String(head[r.upperBound...])
        // 标题单独一行时，正文从下一行开始：去掉开头的空白与换行
        while let f = rest.unicodeScalars.first, pad.contains(f) { rest.removeFirst() }
        guard !rest.isEmpty else { return nil }

        let ns = rest as NSString
        var end = ns.length
        // 下一个空行
        if let blank = try? NSRegularExpression(pattern: #"\n[ \t\x{3000}]*\n"#),
           let b = blank.firstMatch(in: rest, range: NSRange(location: 0, length: ns.length)) {
            end = min(end, b.range.location)
        }
        // 下一个章节标题
        if let chap = try? NSRegularExpression(pattern: chapterPattern, options: [.anchorsMatchLines]),
           let c = chap.firstMatch(in: rest, range: NSRange(location: 0, length: ns.length)) {
            end = min(end, c.range.location)
        }
        let body = ns.substring(to: end)
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: pad) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        guard body.count >= 4 else { return nil }
        return body.count > summaryMaxLength ? String(body.prefix(summaryMaxLength)) + "…" : body
    }

    /// 读取某章正文
    static func chapterText(_ chapter: YUEChapterInfo, in fullText: NSString) -> String {
        let loc = min(max(chapter.start, 0), fullText.length)
        let len = min(max(chapter.length, 0), fullText.length - loc)
        return fullText.substring(with: NSRange(location: loc, length: len))
    }

    /// 由全文偏移找到所在章节索引
    static func chapterIndex(forOffset offset: Int, in chapters: [YUEChapterInfo]) -> Int {
        var lo = 0, hi = chapters.count - 1, ans = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if chapters[mid].start <= offset { ans = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return ans
    }
}
