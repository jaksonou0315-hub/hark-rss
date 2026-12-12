import Foundation
import UIKit
import PDFKit
import Vision
import CryptoKit

// MARK: - 1.23.238 电子书「生成目录」：书没有自带目录时，按章节标题自动识别（只给阅读用）

enum ReadTocGen {
    /// 一行像不像章节标题
    private static let rules: [NSRegularExpression] = [
        #"^第[0-9０-９零〇一二三四五六七八九十百千万两]+[章回节節卷集部篇话話幕][\s\S]{0,30}$"#,
        #"^(Chapter|CHAPTER|Part|PART)\s+[0-9IVXLCivxlc]+[\s\S]{0,40}$"#,
        #"^(序|序章|序言|序幕|前言|引言|楔子|引子|尾声|尾聲|终章|終章|最终章|后记|後記|后序|跋|番外)([\s:：·、\-—].{0,28})?$"#,
        #"^[0-9０-９]{1,3}[.．、]\s*\S.{0,28}$"#,
        #"^[一二三四五六七八九十百]{1,4}、\s*\S.{0,28}$"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    static func isHeading(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}")))
        guard !s.isEmpty, s.count <= 40 else { return false }
        // 句子结尾的标点多半是正文
        if let last = s.last, "。！？!?；;，,".contains(last) { return false }
        let r = NSRange(location: 0, length: (s as NSString).length)
        return rules.contains { $0.firstMatch(in: s, range: r) != nil }
    }

    private static func clean(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}")))
    }

    /// 自带目录算不算「没有」：空、只有一条，或全是兜底的「第 N 节 / 第 N 部分」
    static func needsGen(_ toc: [ReadTocItem]) -> Bool {
        if toc.count <= 1 { return true }
        return toc.allSatisfy { $0.title.range(of: #"^第 \d+ (节|部分)$"#, options: .regularExpression) != nil }
    }

    /// 在一段纯文本里找标题行：返回（标题、在这段里的位置 0…1）
    static func scan(_ text: String) -> [(String, Double)] {
        let ns = text as NSString
        let total = max(1, ns.length)
        var out: [(String, Double)] = []
        var loc = 0
        text.enumerateLines { line, _ in
            let r = ns.range(of: line, options: [], range: NSRange(location: loc, length: ns.length - loc))
            let at = r.location == NSNotFound ? loc : r.location
            if isHeading(line) { out.append((clean(line), Double(at) / Double(total))) }
            loc = r.location == NSNotFound ? loc : r.location + r.length
        }
        return out
    }

    /// 文字型章节（EPUB 各 spine 文件 / TXT 各段）：progress 0…1
    static func fromTexts(count: Int, text: (Int) -> String, progress: (Double) -> Void) -> [ReadTocItem] {
        var items: [ReadTocItem] = []
        for i in 0..<count {
            if Task.isCancelled { return [] }
            for (t, f) in scan(text(i)) {
                if let last = items.last, last.chapter == i, last.title == t { continue }
                items.append(ReadTocItem(title: t, chapter: i, fraction: f < 0.02 ? 0 : f))
            }
            progress(Double(i + 1) / Double(max(1, count)))
        }
        return items
    }

    /// PDF：有文字就取文字，没文字用 Vision 识别页面上半部分（慢）
    static func fromPDF(_ d: PDFDocument, progress: (Double) -> Void) -> [ReadTocItem] {
        var items: [ReadTocItem] = []
        let n = d.pageCount
        for i in 0..<n {
            if Task.isCancelled { return [] }
            guard let page = d.page(at: i) else { continue }
            var lines: [String] = []
            if let s = page.string, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines = s.components(separatedBy: .newlines).prefix(8).map { $0 }
            } else {
                lines = ocrTop(page)
            }
            if let t = lines.first(where: { isHeading($0) }) {
                let t = clean(t)
                if items.last?.title != t { items.append(ReadTocItem(title: t, chapter: i)) }
            }
            progress(Double(i + 1) / Double(max(1, n)))
        }
        return items
    }

    private static func ocrTop(_ page: PDFPage) -> [String] {
        let b = page.bounds(for: .mediaBox)
        let w: CGFloat = 900
        let size = CGSize(width: w, height: max(1, b.height / max(1, b.width) * w))
        let img = page.thumbnail(of: size, for: .mediaBox)
        guard let cg = img.cgImage else { return [] }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        req.usesLanguageCorrection = false
        req.regionOfInterest = CGRect(x: 0, y: 0.55, width: 1, height: 0.45)   // 上半部分
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        let obs = (req.results ?? []).sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
        return obs.prefix(8).compactMap { $0.topCandidates(1).first?.string }
    }

    // MARK: 按书缓存

    private static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Reading/toc-gen", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private static func file(_ id: String) -> URL {
        let h = SHA256.hash(data: Data(id.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(h + ".json")
    }
    static func cached(_ id: String) -> [ReadTocItem]? {
        guard let d = try? Data(contentsOf: file(id)) else { return nil }
        return try? JSONDecoder().decode([ReadTocItem].self, from: d)
    }
    static func save(_ id: String, _ items: [ReadTocItem]) {
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: file(id), options: .atomic) }
    }
    static func clear(_ id: String) { try? FileManager.default.removeItem(at: file(id)) }
}
