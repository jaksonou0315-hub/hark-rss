// 改编自「书斋」BookParser，合并进「阅」（2026-12-13）：直接产出阅的 Book 模型
import Foundation
import PDFKit
import UIKit

enum YUEBookParserError: LocalizedError {
    case unsupportedFormat(String), pdfUnreadable, pdfLocked, emptyContent937(String)
    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let e): return "不支持的格式：\(e)"
        case .pdfUnreadable: return "无法打开 PDF 文件"
        case .pdfLocked: return "PDF 已加密，暂不支持"
        case .emptyContent937(let m): return m   // 937 空内容明说拒绝
        }
    }
}

/// 无状态、非主线程隔离：可在任意后台 Task 中调用。
/// TXT：正文按章写进 Book.chapters（与旧版一致，存 library.json）；
/// EPUB：解压到 Documents/Books/<id>/，章节正文存纯文本（用于听书、搜索、字数），阅读时加载 XHTML；
/// PDF：复制为 Documents/Books/<id>/book.pdf，章节为 PDF 大纲（pageIndex）。
enum YUEBookParser {
    static let pdfFileName = "book.pdf"
    static let coverFileName = "cover.jpg"
    static let coverMaxSide: CGFloat = 600
    /// 没有封面图时的纯色封面（与旧版 importTXT 相同）
    static let palette: [UInt32] = [0x6B8F71, 0x8A6E5A, 0x5A6F8A, 0x9A5B5B, 0x7A6A9A, 0x4F7A7A]

    /// 按书名固定取色：同一本书重新导入、换设备颜色都不变。
    /// 不用 hashValue（每次启动随机种子），用 FNV-1a 对书名（去空白）的 UTF-8 求哈希。
    static func stableColor(for title: String) -> UInt32 {
        let key = title.filter { !$0.isWhitespace }
        var h: UInt32 = 2166136261
        for byte in key.utf8 {
            h ^= UInt32(byte)
            h = h &* 16777619
        }
        return palette[Int(h % UInt32(palette.count))]
    }

    static func makeBook(id: UUID, from src: URL, sourceKey: String?) throws -> YUEBook {
        let ext = src.pathExtension
        guard let format = YUEBookFormat(fileExtension: ext) else { throw YUEBookParserError.unsupportedFormat(ext) }
        let fallback = cleanTitle(src.deletingPathExtension().lastPathComponent)
        switch format {
        case .txt: return try makeTXT(id: id, src: src, title: fallback, sourceKey: sourceKey)
        case .epub: return try makeEPUB(id: id, src: src, fallback: fallback, sourceKey: sourceKey)
        case .pdf: return try makePDF(id: id, src: src, fallback: fallback, sourceKey: sourceKey)
        }
    }

    // MARK: - TXT（编码自动识别 + 第X章/回/节 分章）

    private static func makeTXT(id: UUID, src: URL, title: String, sourceKey: String?) throws -> YUEBook {
        let r = try YUETXTParser.parse(fileURL: src)
        // 937 空 TXT（只有空白/解不出文字）拒绝导入，不再入库一本空书
        guard !r.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw YUEBookParserError.emptyContent937("这个 TXT 没有可读文字（空文件或编码无法识别），已拒绝导入")
        }
        let author = guessAuthor(in: r.text)
        return YUEBook(id: id, title: title, author: author.isEmpty ? "未知作者" : author,
                    coverHex: stableColor(for: title),
                    chapters: chapters(fromTXT: r.text, infos: r.chapters),
                    format: .txt, sourceKey: sourceKey,
                    summary: YUETXTParser.extractSummary(from: r.text))
    }

    static func chapters(fromTXT text: String) -> [YUEChapter] {
        chapters(fromTXT: text, infos: YUETXTParser.detectChapters(in: text))
    }

    /// 把书斋的章节偏移转成阅的 Chapter；章节正文去掉首行的章节标题（阅的滚动模式会单独显示标题）
    static func chapters(fromTXT text: String, infos: [YUEChapterInfo]) -> [YUEChapter] {
        let ns = text as NSString
        var result: [YUEChapter] = []
        for info in infos {
            var body = YUETXTParser.chapterText(info, in: ns).trimmingCharacters(in: .whitespacesAndNewlines)
            if let firstLine = body.components(separatedBy: "\n").first,
               firstLine.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{3000}"))) == info.title {
                body = String(body.dropFirst(firstLine.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            result.append(YUEChapter(id: result.count, title: info.title, text: body))
        }
        return result.isEmpty ? [YUEChapter(id: 0, title: "正文", text: text)] : result
    }

    /// 在开头 3000 字内寻找“作者：xxx”
    static func guessAuthor(in text: String) -> String {
        let head = String(text.prefix(3000))
        guard let re = try? NSRegularExpression(pattern: #"作\s*者\s*[:：]\s*([^\s\n]{1,30})"#),
              let m = re.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)),
              let range = Range(m.range(at: 1), in: head) else { return "" }
        return String(head[range])
    }

    // MARK: - EPUB

    private static func makeEPUB(id: UUID, src: URL, fallback: String, sourceKey: String?) throws -> YUEBook {
        let dir = YUEFileLocations.bookDirectory(for: id)
        let r = try YUEEPUBParser.parse(epubURL: src, extractTo: dir)
        var chs: [YUEChapter] = []
        for c in r.chapters {
            guard let path = c.hrefPath else { continue }
            let text = YUEHTMLText.plainText(fileURL: dir.appendingPathComponent(path))
            chs.append(YUEChapter(id: chs.count, title: c.title, text: text, href: path))
        }
        guard !chs.isEmpty else { throw YUEEPUBError.emptySpine }
        let cover = saveCover(r.coverData, in: dir)
        return YUEBook(id: id, title: r.title.isEmpty ? fallback : r.title,
                    author: r.author.isEmpty ? "未知作者" : r.author,
                    coverHex: cover.hex ?? stableColor(for: r.title.isEmpty ? fallback : r.title),
                    chapters: chs, format: .epub, fileName: r.opfPath,
                    coverFile: cover.file, sourceKey: sourceKey,
                    summary: r.summary, publisher: r.publisher)
    }

    // MARK: - PDF

    private static func makePDF(id: UUID, src: URL, fallback: String, sourceKey: String?) throws -> YUEBook {
        let dir = YUEFileLocations.bookDirectory(for: id)
        let dest = dir.appendingPathComponent(pdfFileName)
        if src.standardizedFileURL != dest.standardizedFileURL {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: src, to: dest)
        }
        guard let doc = PDFDocument(url: dest) else { throw YUEBookParserError.pdfUnreadable }
        if doc.isLocked { throw YUEBookParserError.pdfLocked }
        guard doc.pageCount > 0 else { throw YUEBookParserError.emptyContent937("这个 PDF 没有页面，已拒绝导入") }   // 937
        let attrs = doc.documentAttributes ?? [:]
        let title = ((attrs[PDFDocumentAttribute.titleAttribute] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let author = ((attrs[PDFDocumentAttribute.authorAttribute] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Subject 作为简介（封面与简介，2026-12-13）
        let subject = YUEHTMLText.cleanSummary((attrs[PDFDocumentAttribute.subjectAttribute] as? String) ?? "")

        var outline: [YUEChapterInfo] = []
        if let root = doc.outlineRoot { walkOutline(root, doc: doc, level: 0, into: &outline) }
        var chs = outline.enumerated().map { i, c in
            YUEChapter(id: i, title: c.title, text: "", pageIndex: c.pageIndex ?? 0)
        }
        if chs.isEmpty { chs = [YUEChapter(id: 0, title: "正文", text: "", pageIndex: 0)] }

        var coverData: Data?
        if let page = doc.page(at: 0) {
            let bounds = page.bounds(for: .mediaBox)
            let scale = coverMaxSide / max(bounds.width, bounds.height, 1)
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            coverData = page.thumbnail(of: size, for: .mediaBox).jpegData(compressionQuality: 0.8)
        }
        let cover = saveCover(coverData, in: dir)
        return YUEBook(id: id, title: title.isEmpty ? fallback : title,
                    author: author.isEmpty ? "未知作者" : author,
                    coverHex: cover.hex ?? stableColor(for: title.isEmpty ? fallback : title),
                    chapters: chs, format: .pdf, fileName: pdfFileName,
                    coverFile: cover.file, pageCount: doc.pageCount, sourceKey: sourceKey,
                    summary: subject.isEmpty ? nil : subject)
    }

    private static func walkOutline(_ node: PDFOutline, doc: PDFDocument, level: Int, into out: inout [YUEChapterInfo]) {
        for i in 0..<node.numberOfChildren {
            guard let child = node.child(at: i) else { continue }
            let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let page = child.destination?.page {
                let idx = doc.index(for: page)
                if !label.isEmpty, idx != NSNotFound {
                    out.append(YUEChapterInfo(index: out.count, title: label, pageIndex: idx, level: level))
                }
            }
            walkOutline(child, doc: doc, level: level + 1, into: &out)
        }
    }

    // MARK: - 封面

    /// 封面缩放并统一存成 JPEG（cover.jpg），同时取平均色作为 coverHex（强调色、渐变背景的后备）
    private static func saveCover(_ data: Data?, in dir: URL) -> (file: String?, hex: UInt32?) {
        guard let data, let stored = YUECoverArt.store(data, in: dir, fileName: coverFileName) else { return (nil, nil) }
        return (stored.file, stored.hex)
    }

    /// 封面缩放到最长边 coverMaxSide 的 JPEG；原图已足够小时返回 nil
    static func downscaledCover(_ img: UIImage) -> Data? {
        let side = max(img.size.width, img.size.height)
        guard side > coverMaxSide else { return nil }
        let scale = coverMaxSide / side
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let out = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
        return out.jpegData(compressionQuality: 0.85)
    }

    // MARK: - 工具

    /// 去掉书名号与常见下载站后缀
    static func cleanTitle(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let re = try? NSRegularExpression(pattern: "《(.+?)》"),
           let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
           let r = Range(m.range(at: 1), in: t) {
            t = String(t[r])
        }
        t = t.replacingOccurrences(of: #"[\(（\[【].*?(txt|全本|精校|完结|下载).*?[\)）\]】]"#,
                                   with: "", options: [.regularExpression, .caseInsensitive])
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? raw : t
    }
}
