// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation

enum YUEEPUBError: LocalizedError {
    case missingContainer, missingOPF, emptySpine
    var errorDescription: String? {
        switch self {
        case .missingContainer: return "EPUB 缺少 META-INF/container.xml"
        case .missingOPF: return "EPUB 缺少内容描述文件（OPF）"
        case .emptySpine: return "EPUB 没有可阅读的章节"
        }
    }
}

/// EPUB 解析：解压到书目录，读取 OPF 元数据、spine 与目录。
/// 章节 = spine 条目（索引一一对应），标题取自 NCX / nav 目录中指向该文件的第一项；
/// 所有 href 都是“相对书目录根”的路径（如 "OEBPS/Text/ch1.xhtml"）。
/// toc 另行返回完整目录（可含 #fragment 与层级），供目录页展示。
enum YUEEPUBParser {
    struct Result: Sendable {
        var title: String
        var author: String
        /// dc:description（已去 HTML 标签、解码实体、合并空白），没有为 nil
        var summary: String? = nil
        /// dc:publisher，没有为 nil
        var publisher: String? = nil
        var coverData: Data?
        var opfPath: String
        var chapters: [YUEChapterInfo]
        var toc: [YUEChapterInfo]
    }

    private struct ManifestItem { let id: String; let href: String; let mediaType: String; let properties: String }

    static func parse(epubURL: URL, extractTo dir: URL) throws -> Result {
        let zip = try YUEZipReader(url: epubURL)
        try zip.extractAll(to: dir)
        return try parse(extractedDirectory: dir)
    }

    static func parse(extractedDirectory dir: URL) throws -> Result {
        guard let container = YUESimpleXML.parse(url: dir.appendingPathComponent("META-INF/container.xml")),
              let rootfile = container.first("rootfile"),
              let opfRel = rootfile.attr("full-path") else { throw YUEEPUBError.missingContainer }
        let opfPath = try YUEZipReader.sanitize(opfRel.removingPercentEncoding ?? opfRel)
        guard let opf = YUESimpleXML.parse(url: dir.appendingPathComponent(opfPath)) else { throw YUEEPUBError.missingOPF }
        let opfDir = (opfPath as NSString).deletingLastPathComponent

        // 元数据
        let metadata = opf.first("metadata")
        let title = metadata?.first("title")?.trimmedText ?? ""
        let authors = (metadata?.all("creator") ?? []).map(\.trimmedText).filter { !$0.isEmpty }
        // 简介与出版社（封面与简介，2026-12-13）
        var summary: String? = nil
        for node in metadata?.all("description") ?? [] {
            let cleaned = YUEHTMLText.cleanSummary(node.allText)
            if !cleaned.isEmpty { summary = cleaned; break }
        }
        let publisher = (metadata?.all("publisher") ?? []).map(\.trimmedText).first { !$0.isEmpty }

        // manifest
        var manifest: [String: ManifestItem] = [:]
        for item in opf.first("manifest")?.children("item") ?? [] {
            guard let id = item.attr("id"), let href = item.attr("href") else { continue }
            manifest[id] = ManifestItem(id: id, href: join(opfDir, href),
                                        mediaType: item.attr("media-type") ?? "",
                                        properties: item.attr("properties") ?? "")
        }

        // spine
        let spineNode = opf.first("spine")
        let spineHrefs: [String] = (spineNode?.children("itemref") ?? []).compactMap { manifest[$0.attr("idref") ?? ""]?.href }
        guard !spineHrefs.isEmpty else { throw YUEEPUBError.emptySpine }

        // 目录：优先 EPUB3 nav，其次 NCX
        var toc: [YUEChapterInfo] = []
        if let nav = manifest.values.first(where: { $0.properties.split(separator: " ").contains("nav") }) {
            toc = parseNav(dir: dir, navPath: nav.href)
        }
        if toc.isEmpty {
            let ncxItem = manifest[spineNode?.attr("toc") ?? ""]
                ?? manifest.values.first { $0.mediaType == "application/x-dtbncx+xml" }
            if let ncxItem { toc = parseNCX(dir: dir, ncxPath: ncxItem.href) }
        }

        // 章节（按 spine）
        var chapters: [YUEChapterInfo] = []
        for (i, href) in spineHrefs.enumerated() {
            let t = toc.first { $0.hrefPath == href }?.title
                ?? htmlTitle(dir.appendingPathComponent(href))
                ?? "第 \(i + 1) 节"
            chapters.append(YUEChapterInfo(index: i, title: t, href: href))
        }

        return Result(title: title, author: authors.joined(separator: "、"),
                      summary: summary, publisher: publisher,
                      coverData: findCover(dir: dir, opf: opf, manifest: manifest),
                      opfPath: opfPath, chapters: chapters, toc: toc)
    }

    // MARK: - 目录

    private static func parseNCX(dir: URL, ncxPath: String) -> [YUEChapterInfo] {
        guard let root = YUESimpleXML.parse(url: dir.appendingPathComponent(ncxPath)),
              let navMap = root.first("navMap") else { return [] }
        let base = (ncxPath as NSString).deletingLastPathComponent
        var out: [YUEChapterInfo] = []
        func walk(_ node: YUEXNode, level: Int) {
            for p in node.children("navPoint") {
                let label = p.child("navLabel")?.first("text")?.trimmedText ?? ""
                if let src = p.child("content")?.attr("src"), !label.isEmpty {
                    out.append(YUEChapterInfo(index: out.count, title: label, href: join(base, src), level: level))
                }
                walk(p, level: level + 1)
            }
        }
        walk(navMap, level: 0)
        return out
    }

    private static func parseNav(dir: URL, navPath: String) -> [YUEChapterInfo] {
        guard let root = YUESimpleXML.parse(url: dir.appendingPathComponent(navPath)) else { return [] }
        let navs = root.all("nav")
        guard let tocNav = navs.first(where: { ($0.attr("type") ?? "") == "toc" }) ?? navs.first,
              let ol = tocNav.first("ol") else { return [] }
        let base = (navPath as NSString).deletingLastPathComponent
        var out: [YUEChapterInfo] = []
        func walk(_ list: YUEXNode, level: Int) {
            for li in list.children("li") {
                if let a = li.child("a") ?? li.first("a"), let href = a.attr("href") {
                    let t = a.trimmedText.replacingOccurrences(of: "\n", with: " ")
                    if !t.isEmpty { out.append(YUEChapterInfo(index: out.count, title: t, href: join(base, href), level: level)) }
                }
                if let sub = li.child("ol") { walk(sub, level: level + 1) }
            }
        }
        walk(ol, level: 0)
        return out
    }

    private static func htmlTitle(_ url: URL) -> String? {
        // 937 只读文件头找标题，不整章读进内存
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let data = h.readData(ofLength: 256 * 1024)
        guard let html = String(data: data, encoding: .utf8) else { return nil }
        return YUEHTMLText.title(fromHTML: html)
    }

    // MARK: - 封面

    private static func findCover(dir: URL, opf: YUEXNode, manifest: [String: ManifestItem]) -> Data? {
        var candidate: ManifestItem?
        if let item = manifest.values.first(where: { $0.properties.split(separator: " ").contains("cover-image") }) {
            candidate = item
        } else if let meta = opf.first("metadata")?.children("meta").first(where: { $0.attr("name") == "cover" }),
                  let id = meta.attr("content") {
            candidate = manifest[id]
        }
        if candidate == nil {
            candidate = manifest.values.first {
                $0.mediaType.hasPrefix("image/") && ($0.id.lowercased().contains("cover") || $0.href.lowercased().contains("cover"))
            }
        }
        guard let c = candidate, c.mediaType.hasPrefix("image/") || c.href.lowercased().hasSuffix(".jpg")
                || c.href.lowercased().hasSuffix(".png") || c.href.lowercased().hasSuffix(".jpeg") else { return nil }
        // 937 封面超过 32 MB 不读（异常 EPUB 防内存爆）
        let coverURL937 = dir.appendingPathComponent(c.href)
        let coverSize937 = (try? FileManager.default.attributesOfItem(atPath: coverURL937.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard coverSize937 > 0, coverSize937 <= 32 * 1024 * 1024 else { return nil }
        return try? Data(contentsOf: coverURL937)
    }

    // MARK: - 路径

    /// 把 rel（可含 #fragment、百分号编码）相对 baseDir 解析为规范化路径（处理 . 与 ..）
    static func join(_ baseDir: String, _ rel: String) -> String {
        var fragment = ""
        var pathPart = rel
        if let hash = rel.firstIndex(of: "#") {
            fragment = String(rel[hash...])
            pathPart = String(rel[..<hash])
        }
        pathPart = pathPart.removingPercentEncoding ?? pathPart
        let combined = pathPart.hasPrefix("/") ? String(pathPart.dropFirst())
            : (baseDir.isEmpty ? pathPart : baseDir + "/" + pathPart)
        var parts: [String] = []
        for comp in combined.split(separator: "/", omittingEmptySubsequences: true) {
            if comp == "." { continue }
            if comp == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(String(comp))
        }
        return parts.joined(separator: "/") + fragment
    }
}
