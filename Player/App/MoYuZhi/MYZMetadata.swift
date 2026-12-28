import SwiftUI
import PhotosUI

// 墨与纸 · 封面与简介
//
// 三层来源，按顺序：
//   1. 文件自带：CBZ/CBR/文件夹里的 ComicInfo.xml，EPUB 的 OPF（dc:creator / dc:description / dc:subject / cover-image），PDF 作者
//   2. 联网匹配：Bangumi（api.bgm.tv，中日漫画最全，中文简介）。导入后自动匹配，也可以在详情页「重新匹配」手动选
//   3. 手动：更换封面（从书里选一页 / 从相册）、编辑信息
//
// 不需要 API Key。Bangumi 要求请求带上自己的 User-Agent（见 MYZBangumi.userAgent）。
// 1.23.265：导入后的自动匹配改走 MYZScrape.swift 的 5 源回退链（ComicInfo → Bangumi → MangaUpdates → AniList → MangaDex），
// 手动「重新匹配」仍是这里的 Bangumi 列表。

// MARK: - 工具

enum Metadata {
    /// 简介里常见的 HTML 标签/实体去掉
    static func stripHTML(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "</p>", with: "\n", options: .caseInsensitive)
        t = t.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (k, v) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'"] {
            t = t.replacingOccurrences(of: k, with: v)
        }
        return t.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 搜索前清洗书名：去掉 [汉化组]、【】、(2023)、Vol.03、第3卷、v01、下划线等
    static func searchTitle(_ raw: String) -> String {
        var t = raw
        let patterns = [
            #"\[[^\]]*\]"#, #"【[^】]*】"#, #"\([^)]*\)"#, #"（[^）]*）"#, #"「|」"#,
            #"(?i)\bvol(ume)?\.?\s*\d+"#, #"(?i)\bv\d{1,3}\b"#, #"(?i)\b(ch|chapter)\.?\s*\d+"#,
            #"第\s*[0-9０-９一二三四五六七八九十百]+\s*[卷话話册冊集部]"#, #"(?i)\b(c|cbz|cbr|zip|rar|epub|pdf)\b$"#,
            #"\s#?\d{1,3}$"#,
        ]
        for p in patterns { t = t.replacingOccurrences(of: p, with: " ", options: .regularExpression) }
        t = t.replacingOccurrences(of: "[_\\.]+", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let cleaned = t.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return cleaned.isEmpty ? raw : cleaned
    }

    /// 比较书名用：去空格标点、转小写、全角转半角
    static func normalized(_ s: String) -> String {
        let half = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        return half.lowercased().unicodeScalars
            .filter { !CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols).contains($0) }
            .map(String.init).joined()
    }
}

// MARK: - ComicInfo.xml（ComicRack 格式）

struct ComicInfo {
    let url: URL
    var fields: [String: String]

    /// 在解压目录里找 ComicInfo.xml（可能在子文件夹里）
    static func find(in dir: URL) -> ComicInfo? {
        let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        while let f = en?.nextObject() as? URL {
            guard f.lastPathComponent.lowercased() == "comicinfo.xml", let data = try? Data(contentsOf: f) else { continue }
            let p = LeafParser(); let x = XMLParser(data: data); x.delegate = p; x.parse()
            return p.fields.isEmpty ? nil : ComicInfo(url: f, fields: p.fields)
        }
        return nil
    }

    func apply(to book: inout Book) {
        func v(_ k: String) -> String? { fields[k].flatMap { $0.isEmpty ? nil : $0 } }
        if let series = v("Series") {
            var t = series
            if let n = v("Volume") { t += " 第\(n)卷" } else if let n = v("Number") { t += " \(n)" }
            book.title = t
        } else if let t = v("Title") {
            book.title = t
        }
        let people = [v("Writer"), v("Penciller")].compactMap { $0 }
        if !people.isEmpty { book.author = Array(NSOrderedSet(array: people)).compactMap { $0 as? String }.joined(separator: " / ") }
        if let s = v("Summary") { book.summary = Metadata.stripHTML(s) }
        let tags = [v("Genre"), v("Tags")].compactMap { $0 }
            .flatMap { $0.split(whereSeparator: { ",，、;".contains($0) }) }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !tags.isEmpty { book.tags = Array(tags.prefix(8)) }
        if let m = v("Manga") { book.rightToLeft = (m == "YesAndRightToLeft") }
    }

    /// 收集所有叶子节点的文本
    private final class LeafParser: NSObject, XMLParserDelegate {
        var fields: [String: String] = [:]
        private var buffer = ""
        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) { buffer = "" }
        func parser(_ parser: XMLParser, foundCharacters s: String) { buffer += s }
        func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            let t = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, fields[e] == nil { fields[e] = t }
            buffer = ""
        }
    }
}

// MARK: - Bangumi

struct BGMSubject: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let name_cn: String?
    let summary: String?
    let date: String?
    let platform: String?
    let images: Images?
    let tags: [Tag]?
    let rating: Rating?
    let infobox: [InfoItem]?

    struct Images: Decodable, Hashable { let large: String?; let common: String?; let medium: String?; let small: String? }
    struct Tag: Decodable, Hashable { let name: String; let count: Int? }
    struct Rating: Decodable, Hashable { let score: Double? }
    /// infobox 的 value 可能是字符串，也可能是 [{v: ...}] 数组
    struct InfoItem: Decodable, Hashable {
        let key: String
        let text: String
        enum K: String, CodingKey { case key, value }
        struct V: Decodable { let v: String? }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            key = (try? c.decode(String.self, forKey: .key)) ?? ""
            if let s = try? c.decode(String.self, forKey: .value) { text = s }
            else if let arr = try? c.decode([V].self, forKey: .value) { text = arr.compactMap(\.v).joined(separator: "、") }
            else { text = "" }
        }
    }

    var displayName: String { (name_cn?.isEmpty == false ? name_cn! : name) }
    var author: String? {
        guard let box = infobox else { return nil }
        for k in ["作者", "原作", "作画", "漫画"] {
            if let t = box.first(where: { $0.key == k })?.text, !t.isEmpty { return t }
        }
        return nil
    }
    var coverURL: URL? { (images?.large ?? images?.common).flatMap(URL.init(string:)) }
    var thumbURL: URL? { (images?.medium ?? images?.small ?? images?.common).flatMap(URL.init(string:)) }
    var year: String? { date.map { String($0.prefix(4)) } }
}

enum MYZBangumi {
    /// 1.23.265 Bangumi 要求的真实 App UA（开发者/应用名/版本 (主页)），和刮削链共用
    static var userAgent: String { MYZNet.ua }
    private struct Paged: Decodable { let data: [BGMSubject] }

    /// 只搜书籍类（type 1）
    static func search(_ keyword: String, limit: Int = 12) async throws -> [BGMSubject] {
        var req = URLRequest(url: URL(string: "https://api.bgm.tv/v0/search/subjects?limit=\(limit)")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "keyword": keyword, "sort": "match", "filter": ["type": [1]],
        ])
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            throw ImportError.failed("Bangumi 返回 \((resp as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        let list = try JSONDecoder().decode(Paged.self, from: data).data
        // 漫画排前面（platform 为「漫画」），小说/画集靠后
        return list.sorted { ($0.platform == "漫画" ? 0 : 1) < ($1.platform == "漫画" ? 0 : 1) }
    }

    static func image(_ url: URL) async -> UIImage? {
        var req = URLRequest(url: url); req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return UIImage(data: data)
    }
}

// MARK: - Library：匹配 / 换封面 / 编辑

/// 940 封面写入门：手动换封面 / 联网匹配 / 自动补全共用同一把锁 + 代次。
/// 手动换封面先把代次 +1，在途的自动/匹配封面写回时发现代次变了就放弃，
/// 不覆盖用户刚手动换的封面；连点两次匹配时后一次把 apply 序号 +1，
/// 先完成的那次发现自己不是最新就整单放弃（最新胜），不假成功。
/// 封面文件原子写（.atomic），写一半崩溃/被杀不留半张坏图。
enum MangaCover940 {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var gen: [UUID: Int] = [:]
    nonisolated(unsafe) private static var applySeq: [UUID: Int] = [:]

    static func currentGen(_ id: UUID) -> Int { lock.lock(); defer { lock.unlock() }; return gen[id] ?? 0 }
    /// 手动换封面：先作废在途的自动/匹配封面，再拿新代次写自己的
    @discardableResult
    static func bumpGen(_ id: UUID) -> Int {
        lock.lock(); defer { lock.unlock() }
        gen[id] = (gen[id] ?? 0) + 1
        return gen[id]!
    }
    static func beginApply(_ id: UUID) -> Int {
        lock.lock(); defer { lock.unlock() }
        applySeq[id] = (applySeq[id] ?? 0) + 1
        gen[id] = (gen[id] ?? 0) + 1   // 新一次匹配作废上一次在途的封面下载
        return applySeq[id]!
    }
    static func isLatestApply(_ id: UUID, _ seq: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }; return (applySeq[id] ?? 0) == seq
    }
    static func forget(_ id: UUID) {
        lock.lock(); gen[id] = nil; applySeq[id] = nil; lock.unlock()
    }

    /// 缩到 480 宽存 cover.jpg，原子写。expectedGen 非 nil 时（自动/匹配路径）
    /// 代次对不上说明用户已手动换过封面，直接放弃返回 false，不覆盖。
    static func write(_ img: UIImage, for id: UUID, expectedGen: Int?) -> Bool {
        let w: CGFloat = 480
        let size = CGSize(width: w, height: w * img.size.height / max(img.size.width, 1))
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let thumb = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = thumb.jpegData(compressionQuality: 0.82) else { return false }
        lock.lock(); defer { lock.unlock() }
        if let expectedGen, (gen[id] ?? 0) != expectedGen { return false }
        do {
            try FileManager.default.createDirectory(at: Store.dir(id), withIntermediateDirectories: true)
            try data.write(to: Store.cover(id), options: .atomic)
            return true
        } catch { return false }
    }
}

/// 940 换封面结果：失败原因分开说，不再一个 Bool 装所有情况
enum MangaCoverResult940 { case ok, failed, bookGone }
/// 940 联网匹配应用结果
enum MangaApplyResult940 { case ok, coverFailed, coverKeptManual, bookGone, superseded }

extension Library {
    /// 导入后自动匹配（1.23.265 起走 5 源回退链）：文件自带（ComicInfo / OPF / 手动编辑）的字段不动，只补空着的；
    /// 自己没有封面（EPUB 自带或手动换过的不算）时用匹配到的封面
    func autoMatch(_ id: UUID) async {
        guard let book = book(id) else { return }
        // 933 自动补全进度/结果记在 Library，离页在阅读频道也能看到
        if autoMatchBusy933.isEmpty { autoMatchDone933 = 0; autoMatchMiss933 = 0 }
        autoMatchBusy933.insert(id)
        defer {
            autoMatchBusy933.remove(id)
            autoMatchDone933 += 1
            if autoMatchBusy933.isEmpty {
                autoMatchResult933 = autoMatchMiss933 > 0
                    ? "自动补全完成 \(autoMatchDone933) 本，\(autoMatchMiss933) 本没找到，可在详情里联网匹配"
                    : "自动补全完成 \(autoMatchDone933) 本"
                autoMatchSeq933 += 1
            }
        }
        // 940 记下开始时的封面代次/版本：刮削期间用户手动换了封面，
        // 自动封面写回时会被 MangaCover940 挡下，不覆盖手动封面
        let coverGen940 = MangaCover940.currentGen(id)
        let coverVer940 = book.coverVersion ?? 0
        let q = Self.scrapeQuery(book, wantCover: !hasOwnCover(book))
        await MYZScraper.shared.scrape(q)
        guard let now = self.book(id) else { autoMatchMiss933 += 1; return }
        let m = MYZScraper.shared.merged(q.key, known: q.known, locked: q.locked)
        if m.author == nil, m.summary == nil, m.tags == nil, m.score == nil { autoMatchMiss933 += 1 }
        var newCover = false
        if !hasOwnCover(now), (now.coverVersion ?? 0) == coverVer940,
           let src = m.from["cover"], src != "local",
           let img = await MYZScraper.shared.cover(q.key, known: q.known),
           self.book(id) != nil {
            newCover = await Task.detached {
                MangaCover940.write(img, for: id, expectedGen: coverGen940)
            }.value
            // 940 写封面期间书被删：清掉刚写回的封面文件，不留孤儿目录装成功
            if newCover, self.book(id) == nil {
                try? FileManager.default.removeItem(at: Store.cover(id))
                newCover = false
                autoMatchMiss933 += 1
                return
            }
        }
        updateBook(id) { b in
            if b.author == nil, let a = m.author { b.author = a }
            if b.summary == nil, let s = m.summary { b.summary = s }
            if let t = m.tags, b.tags == nil || b.tags?.isEmpty == true { b.tags = Array(t.prefix(6)) }
            if let st = m.status, !(b.tags ?? []).contains(st) { b.tags = (b.tags ?? []) + [st] }
            if b.score == nil, let sc = m.score { b.score = sc }
            if b.bangumiID == nil, let bid = m.bangumiID { b.bangumiID = bid }
            if newCover { b.coverVersion = (b.coverVersion ?? 0) + 1 }
        }
    }

    /// 本机导入的书 → 刮削请求（书里已有的字段都锁定，不被网上的覆盖）
    static func scrapeQuery(_ book: Book, wantCover: Bool) -> MYZScrapeQuery {
        var k = MYZScrapePart()
        k.title = book.title
        if let a = book.author, !a.isEmpty { k.authors = [a] }
        k.summary = book.summary
        k.tags = book.tags ?? []
        k.score = book.score
        let names = MYZText.uniq([Metadata.searchTitle(book.title), ReadName.clean(book.title), book.title])
        var q = MYZScrapeQuery(key: "local|" + book.id.uuidString, names: names)
        q.authors = book.author.map(YUEZhFold.people) ?? []
        q.known = k
        q.locked = ["title", "author", "summary", "tags"]
        q.skipBangumi = book.bangumiID != nil          // 手动匹配过 Bangumi 的不再自动搜 Bangumi
        q.wantCover = wantCover
        return q
    }

    /// 应用一个匹配结果。手动选时会把书名换成 Bangumi 的中文名。
    /// 940：评分只填空、不覆盖已有评分（更不因匹配结果没评分就清空）；
    /// 书在下载封面期间被删、被更新一次匹配取代、封面被手动换掉都分开报，
    /// 不再关弹窗装成功。调用方先弹确认再走到这里。
    @discardableResult
    func apply(_ s: BGMSubject, to id: UUID, keepTitle: Bool = false, replaceCover: Bool = true) async -> MangaApplyResult940 {
        guard self.book(id) != nil else { return .bookGone }
        let seq940 = MangaCover940.beginApply(id)   // 连点最新胜：旧的一次作废
        let gen940 = MangaCover940.currentGen(id)
        var coverState940: MangaApplyResult940 = .ok
        var coverWritten940 = false
        if replaceCover, let url = s.coverURL {
            if let img = await MYZBangumi.image(url) {
                guard self.book(id) != nil else { return .bookGone }
                guard MangaCover940.isLatestApply(id, seq940) else { return .superseded }
                coverWritten940 = await Task.detached {
                    MangaCover940.write(img, for: id, expectedGen: gen940)
                }.value
                // 代次变了 = 期间用户手动换了封面，保留手动的，明说
                if !coverWritten940 {
                    coverState940 = MangaCover940.currentGen(id) != gen940 ? .coverKeptManual : .coverFailed
                }
            } else {
                coverState940 = .coverFailed
            }
        }
        guard self.book(id) != nil else {
            if coverWritten940 { try? FileManager.default.removeItem(at: Store.cover(id)) }
            return .bookGone
        }
        guard MangaCover940.isLatestApply(id, seq940) else { return .superseded }
        updateBook(id) { b in
            if !keepTitle { b.title = s.displayName }
            if let a = s.author { b.author = a }
            if let t = s.summary.map(Metadata.stripHTML), !t.isEmpty { b.summary = t }
            if let tags = s.tags, !tags.isEmpty { b.tags = Array(tags.prefix(6).map(\.name)) }
            // 940 评分不覆盖：已有评分保留，没有才填匹配到的
            if b.score == nil, let sc = s.rating?.score, sc > 0 { b.score = sc }
            b.bangumiID = s.id
            if coverWritten940 { b.coverVersion = (b.coverVersion ?? 0) + 1 }
        }
        return coverState940
    }

    /// 940 手动换封面：先作废在途自动/匹配封面；书已删明说，不写孤儿文件装成功
    @discardableResult
    func setCover(_ img: UIImage, for id: UUID) async -> MangaCoverResult940 {
        guard self.book(id) != nil else { return .bookGone }
        let gen940 = MangaCover940.bumpGen(id)
        let ok = await Task.detached {
            MangaCover940.write(img, for: id, expectedGen: gen940)
        }.value
        guard ok else { return .failed }
        guard self.book(id) != nil else {
            try? FileManager.default.removeItem(at: Store.cover(id))
            return .bookGone
        }
        updateBook(id) { $0.coverVersion = ($0.coverVersion ?? 0) + 1 }
        return .ok
    }

    /// 940 返回是否真保存：书不存在返回 false，调用方明说不假成功。
    /// 书名清空不在这里静默保留旧名——编辑页先校验并明说，走到这里标题必非空。
    @discardableResult
    func editInfo(_ id: UUID, title: String, author: String, summary: String, tags: String) -> Bool {
        guard self.book(id) != nil else { return false }
        updateBook(id) { b in
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { b.title = t }
            let a = author.trimmingCharacters(in: .whitespacesAndNewlines); b.author = a.isEmpty ? nil : a
            let s = summary.trimmingCharacters(in: .whitespacesAndNewlines); b.summary = s.isEmpty ? nil : s
            let list = tags.split(whereSeparator: { ",，、 ".contains($0) }).map(String.init)
            b.tags = list.isEmpty ? nil : list
        }
        return true
    }

    /// EPUB 自带封面或已经手动换过，自动匹配时不覆盖
    func hasOwnCover(_ b: Book) -> Bool { b.format == .epub || (b.coverVersion ?? 0) > 0 }
}

// MARK: - 940 导入队列（可取消 / 失败重试）+ 压缩包预检 + 扫描忽略记录
//
// 原 Library.importItems 的队列是 private，界面上没法取消/重试。940 起漫画页
// 自己的导入入口（文件 / 图片文件夹 / 拖放 / 刷新书库扫描）走这里：
// 同口径去重（importKey881 + sourceKey875）、并发上限 2、成功后自动补全；
// 排队中的可直接取消，正在解压的标记取消、解压完丢弃不入库（明说状态），
// 失败的保留来源可点重试。WebDAV / 共享文件夹自动扫描仍走原队列（见报告残留）。
// 预检：加密 ZIP 明说「有密码」，同名条目明说拒绝，不再静默覆盖丢页。

@MainActor
enum MangaImport940 {
    struct Entry {
        var urls: [URL]
        var source: String
        var deleteSource: Bool
        var key: String?
        var name: String
        var running = false
        var cancelled = false
    }
    static var entries: [UUID: Entry] = [:]     // jobID → 可取消/重试的导入
    static var queue: [UUID] = []
    static var active = 0
}

enum MangaZip940 {
    /// 预检一个压缩包：返回拒绝原因（加密 / 同名条目），nil = 可导入。
    /// 只读中央目录不解压；RAR 走 ReadRar 列条目（加密它自己会抛明说）。
    static func rejectReason(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        guard ["zip", "cbz", "epub", "rar", "cbr"].contains(ext) else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if ReadRar.isRar(url) {
            do {
                let a = try ReadRar(url: url)
                let names = a.all.filter { !$0.name.hasSuffix("/") }.map { norm($0.name) }
                if let dup = firstDuplicate(names) {
                    return "压缩包里有同名条目「\(dup)」，导入会互相覆盖丢页，已拒绝导入，请改名后重试"
                }
                return nil
            } catch {
                return error.localizedDescription   // 含「RAR 有密码（加密），暂不支持」
            }
        }
        guard ReadZip.isZip(url) else { return nil }   // 不是 zip 就交给导入器报错
        guard let cd = centralDirectory(url) else { return nil }
        if cd.encrypted {
            return "压缩包有密码（加密），暂不支持，请先解压或去掉密码再导入"
        }
        let imagesOnly = ext != "epub"
        let names = cd.names.filter { n in
            !n.hasSuffix("/") && !n.hasPrefix("__MACOSX")
                && (!imagesOnly || imageExtensions.contains((n as NSString).pathExtension.lowercased())
                    || (n as NSString).lastPathComponent.lowercased() == "comicinfo.xml")
        }.map(norm)
        if let dup = firstDuplicate(names) {
            return "压缩包里有同名条目「\(dup)」，导入会互相覆盖丢页，已拒绝导入，请改名后重试"
        }
        return nil
    }

    private static func norm(_ p: String) -> String {
        p.replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/").filter { !$0.isEmpty && $0 != "." }
            .joined(separator: "/").lowercased()
    }
    private static func firstDuplicate(_ names: [String]) -> String? {
        var seen = Set<String>()
        for n in names where !seen.insert(n).inserted { return n }
        return nil
    }

    /// 读中央目录：条目名 + 是否有加密条目（通用标志位 bit0）。
    /// ZIP64 饱和值时退回 ReadZip 的条目名（加密标志拿不到，不误报）。
    private static func centralDirectory(_ url: URL) -> (names: [String], encrypted: Bool)? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let size = try? fh.seekToEnd(), size >= 22 else { return nil }
        let tailLen = min(size, 65_557)
        guard (try? fh.seek(toOffset: size - tailLen)) != nil else { return nil }
        let tail = [UInt8](fh.readData(ofLength: Int(tailLen)))
        var e = -1, i = tail.count - 22
        while i >= 0 {
            if tail[i] == 0x50, tail[i + 1] == 0x4B, tail[i + 2] == 0x05, tail[i + 3] == 0x06 { e = i; break }
            i -= 1
        }
        guard e >= 0 else { return nil }
        let total = u16(tail, e + 10), cdSize = u32(tail, e + 12), cdOff = u32(tail, e + 16)
        if total == 0xFFFF || cdSize == 0xFFFF_FFFF || cdOff == 0xFFFF_FFFF {
            guard let z = try? ReadZip(url: url) else { return nil }
            return (z.entries.map(\.name), false)
        }
        guard cdSize < 512 * 1024 * 1024, (try? fh.seek(toOffset: UInt64(cdOff))) != nil else { return nil }
        let cd = [UInt8](fh.readData(ofLength: Int(cdSize)))
        var names: [String] = [], encrypted = false, p = 0
        while p + 46 <= cd.count, u32(cd, p) == 0x0201_4b50 {
            let flags = u16(cd, p + 8)
            if flags & 0x0001 != 0 { encrypted = true }
            let n = Int(u16(cd, p + 28)), x = Int(u16(cd, p + 30)), c = Int(u16(cd, p + 32))
            guard p + 46 + n + x + c <= cd.count else { break }
            let nameBytes = Array(cd[(p + 46)..<(p + 46 + n)])
            names.append(String(bytes: nameBytes, encoding: .utf8)
                         ?? String(decoding: nameBytes, as: UTF8.self))
            p += 46 + n + x + c
        }
        return (names, encrypted)
    }
    private static func u16(_ b: [UInt8], _ i: Int) -> UInt16 {
        UInt16(b[i]) | UInt16(b[i + 1]) << 8
    }
    private static func u32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }
}

extension Library {
    /// 940 漫画页导入入口（替代 importItems）：预检 + 可取消/重试队列
    func importItems940(_ urls: [URL], source: String, deleteSource: Bool = false) {
        let images = urls.filter { BookFormat.detect($0) == .images }
        for url in urls where BookFormat.detect(url) != .images {
            let name = url.deletingPathExtension().lastPathComponent
            enqueue940(urls: [url], source: source, deleteSource: deleteSource,
                       key: Self.importKey881(url), name: name)
        }
        if !images.isEmpty {
            let sorted = images.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
            let total = sorted.reduce(Int64(0)) {
                $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
            let key = "images|\(sorted.count)|\(total)|" + (sorted.first?.lastPathComponent.lowercased() ?? "")
            let title = images.count == 1 ? images[0].deletingPathExtension().lastPathComponent
                : "图片 \(Date().formatted(date: .numeric, time: .shortened))"
            enqueue940(urls: sorted, source: source, deleteSource: deleteSource, key: key, name: title)
        }
    }

    private func enqueue940(urls: [URL], source: String, deleteSource: Bool, key: String?, name: String) {
        // 同名同大小已在书库 / 正在导入：报跳过，不重复入库（同 881 口径）
        if let key, books.contains(where: { $0.sourceKey875?.lowercased() == key.lowercased() }) {
            notice940(name: name, status: "已在书库，跳过重复")
            if deleteSource { urls.forEach { try? FileManager.default.removeItem(at: $0) } }
            return
        }
        if let key, MangaImport940.entries.values.contains(where: { $0.key == key && !$0.cancelled }) {
            notice940(name: name, status: "正在导入，跳过重复")
            return
        }
        var job = ImportJob(name: name, status: "排队中…")
        // 预检放后台（大包读中央目录不卡界面），结果回来再决定跑不跑
        job.status = "检查中…"
        jobs.append(job)
        MangaImport940.entries[job.id] = .init(urls: urls, source: source,
                                               deleteSource: deleteSource, key: key, name: name)
        let id = job.id
        Task { @MainActor [weak self] in
            let reason = await Task.detached(priority: .utility) {
                urls.lazy.compactMap { MangaZip940.rejectReason($0) }.first
            }.value
            guard let self, var entry = MangaImport940.entries[id] else { return }
            if entry.cancelled { self.finishCancelled940(id); return }
            if let reason {
                entry.running = false
                MangaImport940.entries[id] = entry
                if let i = self.jobs.firstIndex(where: { $0.id == id }) {
                    self.jobs[i].error = "\(urls.first?.lastPathComponent ?? name)：\(reason)"
                    self.jobs[i].fraction = 1
                }
                return
            }
            MangaImport940.queue.append(id)
            self.pump940()
        }
    }

    private func notice940(name: String, status: String) {
        let job = ImportJob(name: name, status: status, fraction: 1)
        jobs.append(job)
        let id = job.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            self?.jobs.removeAll { $0.id == id }
        }
    }

    private func pump940() {
        while MangaImport940.active < 2, !MangaImport940.queue.isEmpty {
            let id = MangaImport940.queue.removeFirst()
            guard var entry = MangaImport940.entries[id], !entry.cancelled else { continue }
            entry.running = true
            MangaImport940.entries[id] = entry
            MangaImport940.active += 1
            if let i = jobs.firstIndex(where: { $0.id == id }) {
                jobs[i].status = "准备中…"; jobs[i].error = nil; jobs[i].fraction = 0
            }
            start940(id)
        }
        for id in MangaImport940.queue {
            if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].status = "排队中…" }
        }
    }

    private func start940(_ id: UUID) {
        guard let entry = MangaImport940.entries[id] else { return }
        let urls = entry.urls, source = entry.source
        Task.detached(priority: .userInitiated) { [weak self] in
            let report: @Sendable (String, Double) -> Void = { status, f in
                Task { @MainActor in
                    guard let self, let i = self.jobs.firstIndex(where: { $0.id == id }) else { return }
                    if MangaImport940.entries[id]?.cancelled == true {
                        self.jobs[i].status = "取消中…当前文件处理完即停，不入库"
                    } else {
                        self.jobs[i].status = status; self.jobs[i].fraction = f
                    }
                }
            }
            let result: Result<Book, Error>
            do {
                let book: Book
                if urls.count > 1 || BookFormat.detect(urls[0]) == .images {
                    let title = urls.count == 1
                        ? urls[0].deletingPathExtension().lastPathComponent
                        : "图片 \(Date().formatted(date: .numeric, time: .shortened))"
                    book = try Importer.makeFromImages(urls, title: title, source: source, report: report)
                } else {
                    book = try Importer.make(from: urls[0], source: source, report: report)
                }
                result = .success(book)
            } catch { result = .failure(error) }
            await MainActor.run {
                guard let self else { return }
                MangaImport940.active = max(0, MangaImport940.active - 1)
                let cancelled = MangaImport940.entries[id]?.cancelled == true
                switch result {
                case .success(let book):
                    if cancelled {
                        Task.detached { try? FileManager.default.removeItem(at: Store.dir(book.id)) }
                        self.finishCancelled940(id)
                    } else if let sk = book.sourceKey875,
                              self.books.contains(where: { $0.sourceKey875?.lowercased() == sk.lowercased() }) {
                        Task.detached { try? FileManager.default.removeItem(at: Store.dir(book.id)) }
                        self.cleanup940(entry)
                        MangaImport940.entries[id] = nil
                        if let i = self.jobs.firstIndex(where: { $0.id == id }) {
                            self.jobs[i].status = "已在书库，跳过重复"; self.jobs[i].fraction = 1
                        }
                        self.autoDismiss940(id)
                    } else {
                        self.cleanup940(entry)
                        MangaImport940.entries[id] = nil
                        self.books.insert(book, at: 0)
                        self.save()
                        if book.summary == nil || book.author == nil || book.tags == nil || book.score == nil,
                           UserDefaults.standard.object(forKey: "autoMatch") as? Bool ?? true {
                            Task { await self.autoMatch(book.id) }
                        }
                        if let i = self.jobs.firstIndex(where: { $0.id == id }) {
                            self.jobs[i].status = "导入成功：\(book.title)"; self.jobs[i].fraction = 1
                        }
                        self.autoDismiss940(id)
                    }
                case .failure(let error):
                    if cancelled {
                        self.finishCancelled940(id)
                    } else if var e = MangaImport940.entries[id] {
                        e.running = false
                        MangaImport940.entries[id] = e   // 保留来源，界面可点重试
                        if let i = self.jobs.firstIndex(where: { $0.id == id }) {
                            self.jobs[i].error = "\(urls.first?.lastPathComponent ?? entry.name)：\(error.localizedDescription)"
                            self.jobs[i].fraction = 1
                        }
                    }
                }
                self.pump940()
            }
        }
    }

    private func cleanup940(_ entry: MangaImport940.Entry) {
        guard entry.deleteSource else { return }
        for url in entry.urls {
            try? FileManager.default.removeItem(
                at: url.path.hasPrefix(Store.downloads.path) ? url.deletingLastPathComponent() : url)
        }
    }

    private func finishCancelled940(_ id: UUID) {
        // 940 取消只清拖放临时副本，共享文件夹原文件保留（下次扫描还能导入）
        if let entry = MangaImport940.entries[id] {
            for url in entry.urls where url.path.hasPrefix(Store.downloads.path) {
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            }
        }
        MangaImport940.entries[id] = nil
        MangaImport940.queue.removeAll { $0 == id }
        if let i = jobs.firstIndex(where: { $0.id == id }) {
            jobs[i].status = "已取消导入"; jobs[i].error = nil; jobs[i].fraction = 1
        }
        autoDismiss940(id)
    }

    private func autoDismiss940(_ id: UUID) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            self?.jobs.removeAll { $0.id == id }
        }
    }

    /// 界面用：这条 job 能不能取消 / 重试（原队列的 WebDAV 等不在此列，不给假钮）
    func importJobState940(_ job: ImportJob) -> (canCancel: Bool, canRetry: Bool) {
        guard let e = MangaImport940.entries[job.id] else { return (false, false) }
        if job.error != nil { return (false, true) }
        return (!e.cancelled, false)
    }

    func cancelImport940(_ job: ImportJob) {
        guard var e = MangaImport940.entries[job.id], !e.cancelled else { return }
        e.cancelled = true
        MangaImport940.entries[job.id] = e
        if e.running {
            if let i = jobs.firstIndex(where: { $0.id == job.id }) {
                jobs[i].status = "取消中…当前文件处理完即停，不入库"
            }
        } else {
            finishCancelled940(job.id)
            pump940()
        }
    }

    func retryImport940(_ job: ImportJob) {
        guard var e = MangaImport940.entries[job.id], job.error != nil else { return }
        e.cancelled = false; e.running = false
        MangaImport940.entries[job.id] = e
        if let i = jobs.firstIndex(where: { $0.id == job.id }) {
            jobs[i].error = nil; jobs[i].status = "检查中…"; jobs[i].fraction = 0
        }
        let id = job.id, urls = e.urls
        Task { @MainActor [weak self] in
            let reason = await Task.detached(priority: .utility) {
                urls.lazy.compactMap { MangaZip940.rejectReason($0) }.first
            }.value
            guard let self, MangaImport940.entries[id] != nil else { return }
            if MangaImport940.entries[id]?.cancelled == true { self.finishCancelled940(id); return }
            if let reason {
                if let i = self.jobs.firstIndex(where: { $0.id == id }) {
                    self.jobs[i].error = "\(urls.first?.lastPathComponent ?? e.name)：\(reason)"
                    self.jobs[i].fraction = 1
                }
                return
            }
            MangaImport940.queue.append(id)
            self.pump940()
        }
    }

    /// 940 刷新书库扫描：共享文件夹里不支持/上次失败被忽略的文件有记录
    /// （持久化日志 + 首次出现时一条可见提示），不再静默吞掉。
    func scanDocuments940() {
        recordScanIgnored940()
        let docs = MYZBridge.sharedFolder
        let items = (try? FileManager.default.contentsOfDirectory(
            at: docs, includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles])) ?? []
        let inbox = items.filter { $0.lastPathComponent == "Inbox" }
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        let candidates = (items.filter { $0.lastPathComponent != "Inbox" } + inbox)
            .filter { BookFormat.detect($0) != nil }
        let failed = Set(UserDefaults.standard.stringArray(forKey: "myz.importFailed881") ?? [])
        let fresh = candidates.filter { !failed.contains(Self.importKey881($0)) }
        if !fresh.isEmpty { importItems940(fresh, source: "共享文件夹", deleteSource: true) }
    }

    /// 记录共享文件夹里被扫描忽略的文件（不支持的格式 / 上次导入失败跳过）。
    /// 同一文件只记一次、只提示一次；日志留最近 50 条在 UserDefaults。
    func recordScanIgnored940() {
        let docs = MYZBridge.sharedFolder
        let items = (try? FileManager.default.contentsOfDirectory(
            at: docs, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsHiddenFiles])) ?? []
        let inbox = items.filter { $0.lastPathComponent == "Inbox" }
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.fileSizeKey])) ?? [] }
        let all = items.filter { $0.lastPathComponent != "Inbox" } + inbox
        let failed = Set(UserDefaults.standard.stringArray(forKey: "myz.importFailed881") ?? [])
        var seen = Set(UserDefaults.standard.stringArray(forKey: "myz.scanIgnoredSeen940") ?? [])
        var log = UserDefaults.standard.stringArray(forKey: "myz.scanIgnoredLog940") ?? []
        var changed = false
        for url in all {
            let reason: String?
            if BookFormat.detect(url) == nil {
                reason = "不支持的格式，扫描已忽略"
            } else if failed.contains(Self.importKey881(url)) {
                reason = "上次导入失败，扫描已跳过（手动重新导入可重试）"
            } else { reason = nil }
            guard let reason else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let key = url.lastPathComponent.lowercased() + "|" + String(size) + "|" + reason
            guard !seen.contains(key) else { continue }
            seen.insert(key); changed = true
            let stamp = Date().formatted(date: .numeric, time: .shortened)
            log.append("\(stamp) \(url.lastPathComponent)：\(reason)")
            notice940(name: url.lastPathComponent, status: reason)
        }
        if changed {
            UserDefaults.standard.set(Array(seen), forKey: "myz.scanIgnoredSeen940")
            UserDefaults.standard.set(Array(log.suffix(50)), forKey: "myz.scanIgnoredLog940")
        }
    }
}

// MARK: - 匹配 / 编辑共用（1.23.569 代码包卡；mangaCard 旧式供选页等其余页）

private extension View {
    /// 白纸底衬 + 真 Glass.clear 在内容之下 + 细墨描边（同详情玻璃卡）
    func mangaCard(_ radius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(Color.white.opacity(0.88))
            MangaSoftGlass533(shape: shape)
        }
        .overlay { shape.strokeBorder(Ink.ink.opacity(0.10), lineWidth: 0.8) }
        .shadow(color: Color.black.opacity(0.06), radius: 14, y: 8)
    }
    /// 609 内层卡：纯白填充与卡底/页底浅灰拉开一档，去硬阴影
    /// （570 同色填充+描边+3,3 硬影像在卡上又铺一层背景板、文字双影）
    func mangaCard569(_ radius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background { MangaWhite609(shape: shape) }
            .overlay { shape.strokeBorder(Ink.ink, lineWidth: 1.2) }
    }
}

/// 1.23.570 编辑/匹配共用实色浅底：569 玻璃底衬（60% 白 + Glass.clear interactive）
/// 叠在 sheet/漫画纸上折射出双层重影且多一层背景板；改一层实色浅灰白，无玻璃。
enum MangaBg570 { static let color = Color(red: 0.965, green: 0.965, blue: 0.96) }
struct MangaFlat570<S: Shape>: View {
    let shape: S
    var body: some View { shape.fill(MangaBg570.color) }
}
/// 609 内层纯白底：叠在浅灰卡底/页底上拉开一档，不再同色板叠同色板
struct MangaWhite609<S: Shape>: View {
    let shape: S
    var body: some View { shape.fill(Color.white) }
}

// MARK: - 联网匹配（1.23.569 代码包：底部浮动弹窗）
// 暗幕点外关、左右/底距 8、圆角 34、抓手 38×5 下滑关；标题 19 + 关闭圆钮；
// 搜索胶囊 44 + 黑「匹配」；全部 N/同名/同作者真筛选；结果组卡行封面 40×56 +
// 书名 15 + 副题 12 + 真评分（无评分不显示）+「应用」小胶囊；
// 无完全同名时提示只搜作者（点按真搜）。背景不动：弹窗下仍是漫画纸背景。
// 卡片黑描边 1.2 + 硬阴影 3,3，570 实色浅底。

struct MatchView: View {
    @Environment(Library.self) private var library
    let book: Book
    // 619 自绘底部弹窗：调用方 overlay 呈现、onClose619 关，不再走
    // 系统 sheet large 全屏承载（大灰底占满屏、卡只占底部，用户截图）
    var onClose619: () -> Void = {}
    @State private var query = ""
    @State private var results: [BGMSubject] = []
    @State private var loading = false
    @State private var error: String?
    @State private var applying: Int?
    @State private var filter569 = 0   // 0 全部 / 1 同名 / 2 同作者
    @State private var pendingApply940: BGMSubject?   // 940 应用先确认
    @State private var searchSeq940 = 0               // 940 连点搜索最新胜，旧结果不覆盖
    @State private var searchedQuery940 = ""          // 940 筛选按已搜词，不跟输入框漂移
    // 1.23.584 先弹三分之一、抓手上拖展开

    private var shown569: [BGMSubject] {
        switch filter569 {
        case 1:
            let q = searchedQuery940
            return results.filter { $0.displayName.contains(q) || $0.name.contains(q) || q.contains($0.displayName) }
        case 2:
            guard let a = book.author, !a.isEmpty else { return [] }
            return results.filter { ($0.author ?? "").contains(a) || a.contains($0.author ?? "§") }
        default:
            return results
        }
    }

    private var hasExact569: Bool {
        let q = searchedQuery940
        return results.contains { $0.displayName == q || $0.name == q || $0.displayName == book.title }
    }

    var body: some View {
        // 623 联网匹配改系统 sheet .fixed（固定 62% 可上拉 large，结果
        // 内部滚动），570 实色浅底保留；619 大灰底问题随系统 sheet 呈现
        // 口径统一（presentationBackground 实色，不再 clear 透灰）
        SystemSheet623(size: .fixed, background: MangaBg570.color,
                       onClose: { onClose619() }) {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("联网匹配").font(.system(size: 19, weight: .bold)).foregroundStyle(Ink.ink)
                Spacer(minLength: 0)
                Button { onClose619() } label: {   // 608 滑出中不重复关
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(red: 0.33, green: 0.33, blue: 0.33))
                        .frame(width: 28, height: 28)
                        .background(Color(red: 0.89, green: 0.89, blue: 0.89), in: Circle())
                }
                .buttonStyle(.plain).hit44(8).accessibilityLabel("关闭")
            }
            .padding(.bottom, 12)
            searchRow569.padding(.bottom, 10)
            filterRow569.padding(.bottom, 12)
            if !loading, error == nil, !results.isEmpty, !hasExact569,
               let a = book.author, !a.isEmpty {
                Button {
                    query = a; filter569 = 0
                    Task { await search() }
                } label: {
                    Text("没有完全同名的结果，可试试只搜作者「\(a)」")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.muted)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain).padding(.horizontal, 6).padding(.bottom, 6).hit44(13)
            }
            ScrollView {
                content569
            }
            .scrollDismissesKeyboard(.interactively)
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
            Text("应用前会先确认；现有评分不会被覆盖，可再修改")
                .font(.system(size: 13)).foregroundStyle(Ink.muted)
                .frame(maxWidth: .infinity).padding(.top, 12)
        }
        .padding(.horizontal, 14).padding(.top, 20).padding(.bottom, 20)
        }
        .tint(Ink.ink)
        // 940 应用先确认：写清会改什么、评分不覆盖，确认了才真应用
        .confirmationDialog("应用「\(pendingApply940?.displayName ?? "")」的资料？",
                            isPresented: Binding(get: { pendingApply940 != nil },
                                                 set: { if !$0 { pendingApply940 = nil } }),
                            titleVisibility: .visible) {
            Button("应用") {
                if let s = pendingApply940 { pendingApply940 = nil; apply940(s) }
            }
            Button("取消", role: .cancel) { pendingApply940 = nil }
        } message: {
            if let s = pendingApply940 {
                Text(applyNote940(s))
            }
        }
        .task { query = Metadata.searchTitle(book.title); await search() }
    }

    private func applyNote940(_ s: BGMSubject) -> String {
        var parts = ["书名会改成「\(s.displayName)」"]
        if let a = s.author, !a.isEmpty { parts.append("作者、简介、标签、封面会换成匹配到的") }
        else { parts.append("简介、标签、封面会换成匹配到的") }
        if let sc = library.book(book.id)?.score ?? book.score, sc > 0 {
            parts.append("现有评分 \(String(format: "%.1f", sc)) 分保留，不会被覆盖")
        } else if let sc = s.rating?.score, sc > 0 {
            parts.append("评分会填入 \(String(format: "%.1f", sc)) 分")
        } else {
            parts.append("评分不动")
        }
        return parts.joined(separator: "；") + "。"
    }

    private func apply940(_ s: BGMSubject) {
        Task {
            applying = s.id
            let result = await library.apply(s, to: book.id)
            applying = nil
            switch result {
            case .ok:
                onClose619()
            case .coverFailed:
                error = "资料已填入，但封面下载/保存失败，可点重新匹配再试，或从相册换封面"
            case .coverKeptManual:
                error = "资料已填入；封面保留你刚手动换的那张，没有被匹配封面覆盖"
            case .bookGone:
                error = "这本书已经不在书架里了（可能刚被删除），匹配没有应用"
            case .superseded:
                error = "已按更新一次的匹配处理，这一次没有应用"
            }
        }
    }

    private var searchRow569: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(Ink.ink)
                TextField("书名或作者", text: $query).tint(.textSelection833)
                    .font(.system(size: 15)).foregroundStyle(Ink.ink).lineLimit(1)
                    .submitLabel(.search).onSubmit { Task { await search() } }
                if !query.isEmpty {
                    Button {
                        // 940 清词连旧结果一起清，不留过期结果装当前搜索
                        query = ""; results = []; error = nil; searchedQuery940 = ""; searchSeq940 += 1; loading = false
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Ink.ink).frame(width: 18, height: 18)   // 809 清除×原白字压灰圆近白，改墨字
                            .background(Color(red: 0.74, green: 0.74, blue: 0.74), in: Circle())
                    }
                    .buttonStyle(.plain).hit44(13).accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 12).frame(height: 44)
            .background { MangaWhite609(shape: Capsule()) }   // 609 内层纯白
            .overlay { Capsule().strokeBorder(Ink.ink, lineWidth: 1.2) }
            Button { Task { await search() } } label: {
                Text(loading ? "匹配中…" : "匹配").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(height: 44)
                    .background(Ink.ink, in: Capsule())
            }
            .buttonStyle(.plain).disabled(loading)
        }
    }

    private var filterRow569: some View {
        HStack(spacing: 6) {
            chip569("全部 \(results.count)", 0)
            chip569("同名", 1)
            chip569("同作者", 2)
            Spacer(minLength: 0)
        }
    }

    private func chip569(_ label: String, _ value: Int) -> some View {
        Button { filter569 = value } label: {
            Text(label).font(.system(size: 13.5, weight: filter569 == value ? .semibold : .regular))
                .foregroundStyle(filter569 == value ? .white : Ink.ink)
                .padding(.horizontal, 11).frame(height: 32)
                .background {
                    if filter569 == value { Capsule().fill(Ink.ink) }
                    else { MangaWhite609(shape: Capsule()) }   // 609 内层纯白
                }
                .overlay { Capsule().strokeBorder(Ink.ink, lineWidth: 1) }
        }
        .buttonStyle(.plain).hit44(6)
    }

    @ViewBuilder private var content569: some View {
        if loading {
            status569(icon: nil, title: "正在联网匹配", sub: "匹配成功后将自动填充书籍信息")
        } else if let error {
            VStack(spacing: 10) {
                status569(icon: "exclamationmark.cloud", title: "匹配失败", sub: error)
                Button("重新匹配") { Task { await search() } }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 20).frame(height: 40)
                    .background(Ink.ink, in: Capsule()).buttonStyle(.plain).hit44(2)
            }
        } else if shown569.isEmpty {
            VStack(spacing: 10) {
                status569(icon: "cloud", title: "没有找到匹配结果",
                          sub: filter569 == 0 ? "试试改短一点的书名，或者用日文原名" : "这个筛选下没有结果，看看全部")
                if filter569 == 0 {
                    Button("重新匹配") { Task { await search() } }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 20).frame(height: 40)
                        .background(Ink.ink, in: Capsule()).buttonStyle(.plain).hit44(2)
                }
            }
        } else {
            VStack(spacing: 0) {
                ForEach(Array(shown569.enumerated()), id: \.element.id) { idx, s in
                    if idx > 0 {
                        Rectangle().fill(Color(red: 0.87, green: 0.87, blue: 0.87))
                            .frame(height: 0.5).padding(.leading, 61)
                    }
                    resultRow569(s)
                }
            }
            .mangaCard569(18)
        }
    }

    private func status569(icon: String?, title: String, sub: String) -> some View {
        VStack(spacing: 8) {
            if let icon {
                Image(systemName: icon).font(.system(size: 26, weight: .light)).foregroundStyle(Ink.muted)
            } else {
                ProgressView().controlSize(.large).tint(Ink.ink)
            }
            Text(title).font(Ink.headline).foregroundStyle(Ink.ink)
            Text(sub).font(Ink.caption).foregroundStyle(Ink.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 24).padding(.horizontal, 16)
        .mangaCard569(18)
    }

    private func resultRow569(_ s: BGMSubject) -> some View {
        HStack(spacing: 11) {
            AsyncImage(url: s.thumbURL) { img in img.resizable().scaledToFill() } placeholder: { Ink.line }
                .frame(width: 40, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color(red: 0.6, green: 0.6, blue: 0.6), lineWidth: 0.5)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(s.displayName).font(.system(size: 15, weight: .bold)).foregroundStyle(Ink.ink)
                    .lineLimit(1)
                let sub = [s.name != s.displayName ? s.name : nil, s.platform, s.year, s.author]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                if !sub.isEmpty {
                    Text(sub).font(.system(size: 12)).foregroundStyle(Ink.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let sc = s.rating?.score, sc > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "star.fill").font(.system(size: 11))
                    Text("\(sc, specifier: "%.1f")").font(.system(size: 12.5))
                }
                .foregroundStyle(Ink.ink)
            }
            if applying == s.id {
                ProgressView().tint(Ink.ink).frame(width: 52, height: 28)
            } else {
                Button {
                    pendingApply940 = s   // 940 先确认再应用
                } label: {
                    Text("应用").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background { MangaFlat570(shape: Capsule()) }   // 609 白结果卡上浅灰拉开
                        .overlay { Capsule().strokeBorder(Ink.ink, lineWidth: 1) }
                }
                .buttonStyle(.plain).disabled(applying != nil).hit44(8)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        // 933 空词点匹配不再没反应
        guard !q.isEmpty else { error = "先输入书名或作者，再点匹配"; results = []; return }
        // 940 代次守卫：连点/改词重搜时只有最新一次能写结果，旧请求晚回来不覆盖
        searchSeq940 += 1
        let seq = searchSeq940
        searchedQuery940 = q
        loading = true; error = nil
        do {
            let found = try await MYZBangumi.search(q)
            guard seq == searchSeq940 else { return }
            results = found
        } catch {
            guard seq == searchSeq940 else { return }
            self.error = "搜索失败：\(error.localizedDescription)"; results = []
        }
        if seq == searchSeq940 { loading = false }
    }
}

// MARK: - 编辑信息（1.23.569 代码包）
// 取消白胶囊 /「编辑信息」17 粗 / 保存黑胶囊高 36；封面组卡（封面 80×112 +
// 相册/联网匹配小胶囊，功能真实）；基本信息组卡行高 48、标签宽 44、清除圆钮 18、
// 分隔左距 68，标签黑胶囊可删 + 虚线添加；简介组题 + 真实字数、卡高 164；
// 底注「书名会显示在详情页与目录中，保存后立即生效」。
// 1.23.570 背景改联网匹配同款实色浅底，只一层；卡片黑描边 + 硬阴影。

struct MYZEditInfoView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let book: Book
    @State private var title = ""
    @State private var author = ""
    @State private var summary = ""
    @State private var tags = ""
    @State private var showMatch569 = false
    @State private var showPhotos569 = false
    @State private var photo569: PhotosPickerItem?
    @State private var coverTick569 = 0
    @State private var addingTag569 = false
    @State private var coverError933: String? = nil   // 933 相册换封面失败提示
    @FocusState private var tagFocused569: Bool
    // 940 未保存改动保护：baseline = 打开编辑/上次匹配后书里的值，
    // 与 baseline 不同的字段算用户改过，开联网匹配回来不覆盖这些字段
    @State private var base940: (title: String, author: String, summary: String, tags: String)?
    @State private var loaded940 = false
    @State private var saveError940: String?

    private var tagList: [String] {
        tags.split(whereSeparator: { ",，、 ".contains($0) }).map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        ZStack {
            MangaBg570.color.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    topBar569
                    coverCard569.padding(.top, 20)
                    groupTitle569("基本信息", trailing: nil).padding(.top, 14)
                    basicCard569
                    groupTitle569("简介", trailing: "\(summary.count) 字").padding(.top, 14)
                    summaryCard569
                    note569
                }
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 24)   // 626 sheet内顶+6、左右16
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        }
        .tint(Ink.ink)
        .onAppear { if !loaded940 { loaded940 = true; load569() } }   // 940 只载一次，重现不冲掉未保存改动
        // 619 自绘底部弹窗 overlay（原系统 sheet 大灰底）
        // 940 关匹配后合并：没改过的字段吃匹配结果，改过未保存的字段保留用户输入
        .overlay {
            if showMatch569 {
                MatchView(book: matchBook940) {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { showMatch569 = false }
                    mergeAfterMatch940(); coverTick569 += 1
                }
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: showMatch569)
        .photosPicker(isPresented: $showPhotos569, selection: $photo569, matching: .images)
        .onChange(of: photo569) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    switch await library.setCover(img, for: book.id) {
                    case .ok: coverTick569 += 1
                    case .failed: coverError933 = "封面保存失败，请换一张照片重试"
                    case .bookGone: coverError933 = "这本书已经不在书架里了（可能刚被删除），封面没有换上"
                    }
                } else {
                    coverError933 = "无法读取这张照片，请换一张重试"
                }
                photo569 = nil
            }
        }
        .alert("更换封面失败", isPresented: Binding(
            get: { coverError933 != nil }, set: { if !$0 { coverError933 = nil } })) {
            Button("好") { coverError933 = nil }
        } message: { Text(coverError933 ?? "") }
        .alert("没有保存", isPresented: Binding(
            get: { saveError940 != nil }, set: { if !$0 { saveError940 = nil } })) {
            Button("好") { saveError940 = nil }
        } message: { Text(saveError940 ?? "") }
    }

    private func load569() {
        let b = library.book(book.id) ?? book
        title = b.title; author = b.author ?? ""; summary = b.summary ?? ""
        tags = (b.tags ?? []).joined(separator: "，")
        base940 = (title, author, summary, tags)
    }

    /// 940 匹配用当前输入的书名/作者搜（未保存的改名也算数），不拿旧书名搜
    private var matchBook940: Book {
        var b = library.book(book.id) ?? book
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { b.title = t }
        let a = author.trimmingCharacters(in: .whitespacesAndNewlines)
        if !a.isEmpty { b.author = a }
        return b
    }

    /// 940 匹配回来合并：用户改过未保存的字段保留，其余字段刷新为匹配结果
    private func mergeAfterMatch940() {
        guard let b = library.book(book.id) else { return }
        let fresh = (title: b.title, author: b.author ?? "",
                     summary: b.summary ?? "", tags: (b.tags ?? []).joined(separator: "，"))
        if let base = base940 {
            if title == base.title { title = fresh.title }
            if author == base.author { author = fresh.author }
            if summary == base.summary { summary = fresh.summary }
            if tags == base.tags { tags = fresh.tags }
        } else {
            title = fresh.title; author = fresh.author; summary = fresh.summary; tags = fresh.tags
        }
        base940 = fresh
    }

    private var topBar569: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Text("取消").font(.system(size: 15, weight: .medium)).foregroundStyle(Ink.ink)
                    .padding(.horizontal, 16).frame(height: 40)
                    .mangaTopCapsule580()
            }
            .buttonStyle(.plain).hit44(2)
            Spacer(minLength: 0)
            Text("编辑信息").font(.system(size: 17, weight: .bold)).foregroundStyle(Ink.ink).lineLimit(1)
            Spacer(minLength: 0)
            Button {
                // 940 书名清空明说并拦下保存，不静默保留旧名装保存成功
                if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    saveError940 = "书名不能为空。原书名「\(library.book(book.id)?.title ?? book.title)」还在，填上书名再保存。"
                    return
                }
                if library.editInfo(book.id, title: title, author: author, summary: summary, tags: tags) {
                    dismiss()
                } else {
                    saveError940 = "这本书已经不在书架里了（可能刚被删除），改动没有保存。"
                }
            } label: {
                Text("保存").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(height: 40)
                    .mangaTopCapsule580(filled: true)
            }
            .buttonStyle(.plain).hit44(2)
        }
    }

    private var coverCard569: some View {
        HStack(spacing: 14) {
            Cover(book: library.book(book.id) ?? book, radius: 8)
                .frame(width: 80, height: 112)
                .id(coverTick569)
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Ink.ink, lineWidth: 1)
                }
                .onTapGesture { showPhotos569 = true }
            VStack(alignment: .leading, spacing: 0) {
                Text("封面").font(.system(size: 16, weight: .bold)).foregroundStyle(Ink.ink)
                Text("点按更换，2:3 竖版").font(.system(size: 12)).foregroundStyle(Ink.muted)
                    .padding(.top, 3).padding(.bottom, 9)
                HStack(spacing: 6) {
                    Button { showPhotos569 = true } label: {
                        mini569(icon: "photo", label: "相册", dark: false)
                    }
                    .buttonStyle(.plain).hit44(6)
                    Button { withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { showMatch569 = true } } label: {
                        mini569(icon: "globe", label: "联网匹配", dark: true)
                    }
                    .buttonStyle(.plain).hit44(6)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .mangaCard569(18)
    }

    private func mini569(icon: String, label: String, dark: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
            Text(label).font(.system(size: 13.5))
        }
        .foregroundStyle(dark ? .white : Ink.ink)
        .padding(.horizontal, 11).frame(height: 32)
        .background {
            if dark { Capsule().fill(Ink.ink) }
            else { MangaFlat570(shape: Capsule()) }   // 609 白封面卡上浅灰拉开
        }
        .overlay { Capsule().strokeBorder(Ink.ink, lineWidth: 1) }
    }

    private func groupTitle569(_ label: String, trailing: String?) -> some View {
        HStack {
            Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.muted)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing).font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.muted)
            }
        }
        .padding(.horizontal, 6).padding(.bottom, 6)
    }

    private var basicCard569: some View {
        VStack(spacing: 0) {
            fieldRow569("书名", text: $title, vertical: true)
            sep569
            fieldRow569("作者", text: $author, vertical: false)
            sep569
            HStack(alignment: .center, spacing: 10) {
                Text("标签").font(.system(size: 15)).foregroundStyle(Ink.muted).frame(width: 44, alignment: .leading)
                EditTagFlow(spacing: 6) {
                    ForEach(tagList, id: \.self) { tag in
                        HStack(spacing: 6) {
                            Text(tag).font(.system(size: 14)).foregroundStyle(.white)
                            Button { removeTag(tag) } label: {
                                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain).hit44(17)
                            .accessibilityLabel("移除标签\(tag)")
                        }
                        .padding(.leading, 12).padding(.trailing, 10).frame(height: 30)
                        .background(Ink.ink, in: Capsule())
                    }
                    Button {
                        addingTag569 = true
                        tagFocused569 = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 12, weight: .medium))
                            Text("添加").font(.system(size: 14))
                        }
                        .foregroundStyle(Ink.muted)
                        .padding(.horizontal, 12).frame(height: 30)
                        .overlay {
                            Capsule().strokeBorder(Color(red: 0.6, green: 0.6, blue: 0.6),
                                                   style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }
                    }
                    .buttonStyle(.plain).hit44(7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            if addingTag569 {
                sep569
                HStack(spacing: 10) {
                    Color.clear.frame(width: 44, height: 1)
                    TextField("输入标签，逗号分隔", text: $tags).tint(.textSelection833)
                        .font(.system(size: 16)).foregroundStyle(Ink.ink)
                        .focused($tagFocused569)
                        .submitLabel(.done)
                        .onSubmit { addingTag569 = false }
                }
                .padding(.horizontal, 14).frame(minHeight: 48)
            }
        }
        .mangaCard569(18)
    }

    private var sep569: some View {
        Rectangle().fill(Color(red: 0.84, green: 0.84, blue: 0.84))
            .frame(height: 0.5).padding(.leading, 68)
    }

    private func fieldRow569(_ label: String, text: Binding<String>, vertical: Bool) -> some View {
        HStack(alignment: vertical ? .top : .center, spacing: 10) {
            Text(label).font(.system(size: 15)).foregroundStyle(Ink.muted)
                .frame(width: 44, alignment: .leading)
                .padding(.top, vertical ? 1 : 0)
            if vertical {
                TextField(label, text: text, axis: .vertical).tint(.textSelection833)
                    .font(.system(size: 16)).foregroundStyle(Ink.ink).lineLimit(3)
            } else {
                TextField(label, text: text).tint(.textSelection833)
                    .font(.system(size: 16)).foregroundStyle(Ink.ink)
            }
            if !text.wrappedValue.isEmpty {
                Button { text.wrappedValue = "" } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Ink.ink).frame(width: 18, height: 18)   // 809 清除×原白字压灰圆近白，改墨字
                        .background(Color(red: 0.74, green: 0.74, blue: 0.74), in: Circle())
                }
                .buttonStyle(.plain).hit44(13)
                .padding(.top, vertical ? 2 : 0)
                .accessibilityLabel("清除\(label)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, vertical ? 10 : 0)
        .frame(minHeight: 48)
    }

    private var summaryCard569: some View {
        ZStack(alignment: .topLeading) {
            if summary.isEmpty {
                Text("点击添加作品简介…").font(.system(size: 14.5)).foregroundStyle(Ink.muted.opacity(0.7))
                    .padding(.top, 8).padding(.leading, 5).allowsHitTesting(false)
            }
            TextEditor(text: $summary).tint(.textSelection833)
                .font(.system(size: 14.5)).foregroundStyle(Ink.ink)
                .scrollContentBackground(.hidden)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(height: 164)
        .mangaCard569(18)
    }

    private var note569: some View {
        HStack(spacing: 5) {
            Image(systemName: "info.circle").font(.system(size: 13))
            Text("书名会显示在详情页与目录中，保存后立即生效").font(.system(size: 12))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(Ink.muted)
        .padding(.horizontal, 6).padding(.top, 8)
    }

    private func removeTag(_ tag: String) {
        tags = tagList.filter { $0 != tag }.joined(separator: "，")
    }
}

/// 标签胶囊换行排布（编辑信息专用）
private struct EditTagFlow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - 从书里选一页当封面
// 1.23.432 照定版图：同详情分镜网点纸底，大标题 + 三列玻璃页卡，
// 点选后底部显示已选页/章节，再点「设为封面」确认；仍只取前 120 页，
// 加载（网盘页等下载）后 setCover 的功能不变。不冒充当前封面来自哪一页。

struct PagePickerView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize442
    let book: Book
    @State private var selected = 0
    @State private var saving = false
    @State private var failed725 = false
    @State private var limit940 = 120   // 940 超 120 页有出口：底部加载更多逐批放开到全书
    @State private var failNote940: String?

    private struct Entry: Identifiable {
        let index: Int
        let item: PageItem
        let chapterTitle: String
        let chapterPage: Int
        var id: Int { index }
    }

    private var entries: [Entry] {
        var result: [Entry] = []
        result.reserveCapacity(min(limit940, book.pageCount))
        for chapter in book.chapters {
            for (offset, ref) in chapter.pages.enumerated() {
                if result.count == limit940 { return result }
                result.append(Entry(index: result.count,
                                    item: PageItem(book: book.id, ref: ref, pdf: book.pdfFile),
                                    chapterTitle: chapter.title,
                                    chapterPage: offset))
            }
        }
        return result
    }

    var body: some View {
        let shown940 = entries   // 940 一次 body 只算一遍条目
        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header(shown940.count)
                ScrollView {
                    if shown940.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 26, weight: .light)).foregroundStyle(Ink.muted)
                            Text("没有可选择的页面").font(Ink.headline).foregroundStyle(Ink.ink)
                            Text("这本书还没有可用的正文页面").font(Ink.caption).foregroundStyle(Ink.muted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28).padding(.horizontal, 16)
                        .mangaCard(22)
                        .padding(.horizontal, 18).padding(.top, 8)
                    } else {
                        LazyVGrid(columns: hSize442 == .regular
                                    ? [GridItem(.adaptive(minimum: 132), spacing: 10)]
                                    : Array(repeating: GridItem(.flexible(), spacing: 10), count: 4),
                                  spacing: 12) {
                            ForEach(shown940) { entry in
                                pageCell(entry).id(entry.index)
                            }
                        }
                        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
                        // 940 超 120 页出口：逐批加载直到全书最后一页都能选
                        if shown940.count < book.pageCount {
                            Button {
                                withAnimation(.snappy) { limit940 += 120 }
                            } label: {
                                Text("加载接下来 \(min(120, book.pageCount - shown940.count)) 页（已显示 \(shown940.count) / 共 \(book.pageCount) 页）")
                                    .font(Ink.headline).foregroundStyle(Ink.ink)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity).frame(height: 46)
                                    .background { MangaSoftGlass533(shape: Capsule()) }
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 16).padding(.bottom, 16)
                        }
                    }
                }
                .disabled(saving)
                bottomBar(proxy, shown940)
            }
        }
        .background(MangaPaperBackground())
        .presentationDragIndicator(.visible)
        .tint(Ink.seal)
    }

    private func header(_ shownCount940: Int) -> some View {
        VStack(spacing: 5) {
            HStack {
                Button { dismiss() } label: {
                    MangaTopCircle580 { MangaTopBack580() }
                }
                .buttonStyle(.plain)
                .hit44(2)
                .accessibilityLabel("返回")
                Spacer(minLength: 0)
                Button { dismiss() } label: {
                    Text("取消").font(Ink.headline).foregroundStyle(Ink.ink)
                        .padding(.horizontal, 16).frame(height: 40)
                        .mangaTopCapsule580()
                }
                .buttonStyle(.plain).hit44(2)
            }
            Text("更换封面").font(.system(size: 38, weight: .black)).foregroundStyle(Ink.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text("选一页当封面").font(.system(size: 17, weight: .bold)).foregroundStyle(Ink.ink)
            HStack(spacing: 10) {
                Capsule().fill(Ink.ink.opacity(0.45)).frame(width: 42, height: 1)
                Text("CHANGE COVER").font(.system(size: 9, weight: .semibold)).tracking(2)
                    .foregroundStyle(Ink.muted)
                Capsule().fill(Ink.ink.opacity(0.45)).frame(width: 42, height: 1)
            }
            Text("从正文页面中选择一页作为封面").font(Ink.sub).foregroundStyle(Ink.ink.opacity(0.82))
                .padding(.top, 3)
            Text(shownCount940 < book.pageCount
                 ? "已显示前 \(shownCount940) / 共 \(book.pageCount) 页，滑到底可加载更多"
                 : "建议使用清晰、主体明确的画面")
                .font(Ink.caption).foregroundStyle(Ink.muted)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 12)   // 626 sheet内顶+6、左右16
    }

    private func pageCell(_ entry: Entry) -> some View {
        let isSelected = entry.index == selected
        let border = isSelected
            ? LinearGradient(colors: [Color(red: 0.35, green: 0.75, blue: 0.95),
                                      Color(red: 0.85, green: 0.45, blue: 0.95),
                                      Color(red: 0.98, green: 0.75, blue: 0.35)],
                             startPoint: .topLeading, endPoint: .bottomTrailing)
            : LinearGradient(colors: [Ink.ink.opacity(0.10), Ink.ink.opacity(0.05)],
                             startPoint: .top, endPoint: .bottom)
        return Button {
            withAnimation(.snappy(duration: 0.2)) { selected = entry.index }
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    PageThumb(page: entry.item)
                        .aspectRatio(2/3, contentMode: .fit)
                        .background(Ink.line.opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    Text(pageLabel(entry.index))
                        .font(Ink.tiny.monospacedDigit()).foregroundStyle(Ink.ink)
                        .padding(.horizontal, 8).frame(height: 24)
                        .background { MangaSoftGlass533(shape: Capsule()) }
                        .padding(9)
                }
                .padding(5)
                .background {
                    MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(border, lineWidth: isSelected ? 2 : 0.8)
                }
                .overlay(alignment: .topTrailing) {
                    Image(systemName: isSelected ? "checkmark" : "circle")
                        .font(.system(size: isSelected ? 12 : 22, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 23, height: 23)
                        .background(isSelected ? Ink.ink : Color.black.opacity(0.16), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.78), lineWidth: 1))
                        .padding(10)
                }
                .shadow(color: Color.black.opacity(isSelected ? 0.16 : 0.07),
                        radius: isSelected ? 14 : 8, y: 6)
                Group {
                    if isSelected {
                        Text("已选").font(Ink.tiny.bold()).foregroundStyle(Ink.ink)
                            .padding(.horizontal, 10).frame(height: 22)
                            .background { MangaSoftGlass533(shape: Capsule()) }
                    } else {
                        Color.clear
                    }
                }
                .frame(height: 22)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第\(entry.index + 1)页")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func bottomBar(_ proxy: ScrollViewProxy, _ shown940: [Entry]) -> some View {
        let selectedEntry = shown940.indices.contains(selected) ? shown940[selected] : shown940.first
        return VStack(spacing: 10) {
            if let entry = selectedEntry {
                Button {
                    withAnimation(.snappy(duration: 0.3)) {
                        proxy.scrollTo(entry.index, anchor: .center)
                    }
                } label: {
                    HStack(spacing: 12) {
                        PageThumb(page: entry.item)
                            .aspectRatio(2/3, contentMode: .fit)
                            .frame(width: 37)
                            .background(Ink.line.opacity(0.55))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .padding(4)
                            .background {
                                MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("已选 \(pageLabel(entry.index))")
                                .font(Ink.body.bold()).foregroundStyle(Ink.ink)
                            Text(chapterLabel(entry)).font(Ink.caption).foregroundStyle(Ink.muted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(Ink.caption.bold())
                            .foregroundStyle(Ink.muted)
                    }
                    .padding(10)
                    .mangaCard(20)
                    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("已选第\(entry.index + 1)页，点按定位")
            }
            if failed725 {
                Text(failNote940 ?? "这一页没读出来或封面没存上，检查网络后重试，或换一页").font(Ink.caption).foregroundStyle(.red)
            } else if selectedEntry == nil {
                Text("先选一页，才能设为封面").font(Ink.caption).foregroundStyle(Ink.muted)
            }
            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Text("取消").font(Ink.headline).foregroundStyle(Ink.ink)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background { MangaSoftGlass533(shape: Capsule()) }
                }
                .buttonStyle(.plain)
                Button { confirm(selectedEntry) } label: {
                    HStack(spacing: 7) {
                        if saving {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "sparkles").font(Ink.headline)
                        }
                        Text(saving ? "正在设置…" : "设为封面").font(Ink.headline)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(Ink.ink, in: Capsule())
                    .overlay(Capsule().strokeBorder(
                        LinearGradient(colors: [Color(red: 0.35, green: 0.75, blue: 0.95),
                                                Color(red: 0.85, green: 0.45, blue: 0.95),
                                                Color(red: 0.98, green: 0.75, blue: 0.35)],
                                       startPoint: .leading, endPoint: .trailing),
                        lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .disabled(selectedEntry == nil || saving)
                .opacity(selectedEntry == nil ? 0.45 : 1)
            }
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 12)
        .background {
            LinearGradient(colors: [Color.white.opacity(0),
                                    Color(red: 0.985, green: 0.98, blue: 0.965).opacity(0.94)],
                           startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .bottom)
        }
    }

    private func pageLabel(_ index: Int) -> String {
        String(format: "P.%02d", index + 1)
    }

    private func chapterLabel(_ entry: Entry) -> String {
        let parts = BookDetailView.chapterParts(entry.chapterTitle)
        if parts.main.isEmpty { return book.title }
        if let sub = parts.sub { return "\(parts.main) · \(sub)" }
        if book.isSingleChapter { return "\(parts.main) · 第\(entry.chapterPage + 1)页" }
        return parts.main
    }

    private func confirm(_ selectedEntry: Entry?) {
        guard let entry = selectedEntry, !saving else { return }
        saving = true; failed725 = false; failNote940 = nil
        Task {
            // 725 原来读页失败也直接 dismiss，封面没变像没反应；失败留页报错可重试
            // 940 书已删与保存失败分开说
            if let img = await MYZDrive.load(entry.item) {   // 1.23.250 网盘页等下载
                switch await library.setCover(img, for: book.id) {
                case .ok: dismiss()
                case .failed: saving = false; failed725 = true
                case .bookGone:
                    saving = false; failed725 = true
                    failNote940 = "这本书已经不在书架里了（可能刚被删除），封面没有换上"
                }
            } else {
                saving = false; failed725 = true
            }
        }
    }
}

// MARK: - 详情页的简介块（折叠 3 行，点击展开）
// 1.23.262：「展开」贴在第 3 行行尾（文字…展开 同一行），点开后高度平滑拉到全文最后一行，「收起」贴在最后一行行尾

struct SummaryBlock: View {
    let book: Book
    var matte533 = false      // 533 详情简介卡只磨砂不折射
    var hideTags533 = false   // 533 标签移到详情顶部
    var onMatch: () -> Void
    @State private var expanded = false
    @State private var width: CGFloat = 0

    static let collapsedLines = 3
    static let lineSpacing: CGFloat = 4
    static let uiFont = UIFont.systemFont(ofSize: 15)          // = Ink.body

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let s = book.summary {
                summary(s)
            } else {
                Button(action: onMatch) {
                    Label("还没有简介，点这里联网匹配", systemImage: "sparkle.magnifyingglass")
                        .font(Ink.body).foregroundStyle(Ink.muted)
                }
                .buttonStyle(.plain).hit44(12)
            }
            if !hideTags533, let tags = book.tags, !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { ForEach(tags, id: \.self) { TagChip(text: $0) } }
                }
            }
        }
        .padding(13)
        .background {
            if matte533 {
                RoundedRectangle(cornerRadius: 15, style: .continuous).fill(.white.opacity(0.88))
                    .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).fill(.ultraThinMaterial) }
            } else {
                MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
        }
    }

    @ViewBuilder private func summary(_ s: String) -> some View {
        let layout = width > 0 ? SummaryLayout.make(s, width: width) : nil
        Group {
            if let layout, layout.truncates {
                ZStack(alignment: .topLeading) {
                    // 收起态：前 3 行 + 「…展开」
                    (Text(layout.prefix + "…") + Text(" 展开").font(Ink.body.weight(.medium)).foregroundColor(Ink.seal))
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(expanded ? 0 : 1)
                    // 展开态：全文 + 「收起」贴在最后一行行尾
                    (Text(s) + Text(" 收起").font(Ink.body.weight(.medium)).foregroundColor(Ink.seal))
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(expanded ? 1 : 0)
                }
                .frame(height: expanded ? layout.fullHeight : layout.collapsedHeight, alignment: .top)
                .clipped()
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeInOut(duration: 0.32)) { expanded.toggle() } }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(expanded ? "收起" : "展开")
            } else {
                // 不超过 3 行（或还没量到宽度）：整段显示，不放展开
                Text(s).lineLimit(width > 0 ? nil : Self.collapsedLines)
            }
        }
        .font(Ink.body).foregroundStyle(Ink.ink.opacity(0.85)).lineSpacing(Self.lineSpacing)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// 用 TextKit 量行数：找出前 3 行放得下「…展开」的最长前缀，以及全文 + 「收起」的总高度
struct SummaryLayout {
    let truncates: Bool
    let prefix: String
    let collapsedHeight: CGFloat
    let fullHeight: CGFloat

    @MainActor private static var cache: [String: SummaryLayout] = [:]

    @MainActor static func make(_ s: String, width: CGFloat) -> SummaryLayout {
        let k = "\(Int(width))|\(s.hashValue)"
        if let c = cache[k] { return c }
        let w = max(40, width - 4)       // 留一点余量，SwiftUI 和 TextKit 断行偶尔差一个字
        let maxLines = SummaryBlock.collapsedLines
        let fullLines = lines(s + " 收起", w)
        let r: SummaryLayout
        if lines(s, w) <= maxLines {
            r = SummaryLayout(truncates: false, prefix: s, collapsedHeight: height(lines(s, w)), fullHeight: height(lines(s, w)))
        } else {
            let chars = Array(s)
            var lo = 0, hi = chars.count
            while lo < hi {                                  // 二分：最长的能放进 3 行的前缀
                let mid = (lo + hi + 1) / 2
                let p = String(chars[0..<mid]).trimmingCharacters(in: .whitespacesAndNewlines)
                if lines(p + "… 展开", w) <= maxLines { lo = mid } else { hi = mid - 1 }
            }
            let p = String(chars[0..<lo]).trimmingCharacters(in: .whitespacesAndNewlines)
            r = SummaryLayout(truncates: true, prefix: p, collapsedHeight: height(maxLines), fullHeight: height(fullLines))
        }
        if cache.count > 64 { cache.removeAll() }
        cache[k] = r
        return r
    }

    private static func lines(_ t: String, _ w: CGFloat) -> Int {
        let f = SummaryBlock.uiFont
        let rect = (t as NSString).boundingRect(with: CGSize(width: w, height: .greatestFiniteMagnitude),
                                                options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                attributes: [.font: f], context: nil)
        return max(1, Int((rect.height / f.lineHeight).rounded()))
    }

    private static func height(_ n: Int) -> CGFloat {
        let f = SummaryBlock.uiFont
        return ceil(CGFloat(n) * f.lineHeight + CGFloat(max(0, n - 1)) * SummaryBlock.lineSpacing) + 2
    }
}
