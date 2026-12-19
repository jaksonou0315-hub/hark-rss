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

extension Library {
    /// 导入后自动匹配（1.23.265 起走 5 源回退链）：文件自带（ComicInfo / OPF / 手动编辑）的字段不动，只补空着的；
    /// 自己没有封面（EPUB 自带或手动换过的不算）时用匹配到的封面
    func autoMatch(_ id: UUID) async {
        guard let book = book(id) else { return }
        let q = Self.scrapeQuery(book, wantCover: !hasOwnCover(book))
        await MYZScraper.shared.scrape(q)
        guard let now = self.book(id) else { return }
        let m = MYZScraper.shared.merged(q.key, known: q.known, locked: q.locked)
        var newCover = false
        if !hasOwnCover(now), let src = m.from["cover"], src != "local", let img = await MYZScraper.shared.cover(q.key, known: q.known) {
            await Task.detached { Importer.saveCover(img, for: id) }.value
            newCover = true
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

    /// 应用一个匹配结果。手动选时会把书名换成 Bangumi 的中文名
    func apply(_ s: BGMSubject, to id: UUID, keepTitle: Bool = false, replaceCover: Bool = true) async {
        if replaceCover, let url = s.coverURL, let img = await MYZBangumi.image(url) {
            await Task.detached { Importer.saveCover(img, for: id) }.value
        }
        updateBook(id) { b in
            if !keepTitle { b.title = s.displayName }
            if let a = s.author { b.author = a }
            if let t = s.summary.map(Metadata.stripHTML), !t.isEmpty { b.summary = t }
            if let tags = s.tags, !tags.isEmpty { b.tags = Array(tags.prefix(6).map(\.name)) }
            b.score = (s.rating?.score ?? 0) > 0 ? s.rating?.score : nil
            b.bangumiID = s.id
            if replaceCover { b.coverVersion = (b.coverVersion ?? 0) + 1 }
        }
    }

    func setCover(_ img: UIImage, for id: UUID) async {
        await Task.detached { Importer.saveCover(img, for: id) }.value
        updateBook(id) { $0.coverVersion = ($0.coverVersion ?? 0) + 1 }
    }

    func editInfo(_ id: UUID, title: String, author: String, summary: String, tags: String) {
        updateBook(id) { b in
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { b.title = t }
            let a = author.trimmingCharacters(in: .whitespacesAndNewlines); b.author = a.isEmpty ? nil : a
            let s = summary.trimmingCharacters(in: .whitespacesAndNewlines); b.summary = s.isEmpty ? nil : s
            let list = tags.split(whereSeparator: { ",，、 ".contains($0) }).map(String.init)
            b.tags = list.isEmpty ? nil : list
        }
    }

    /// EPUB 自带封面或已经手动换过，自动匹配时不覆盖
    func hasOwnCover(_ b: Book) -> Bool { b.format == .epub || (b.coverVersion ?? 0) > 0 }
}

// MARK: - 匹配 / 编辑共用（1.23.431 同详情分镜纸风格）

private extension View {
    /// 白纸底衬 + 真 Glass.clear 在内容之下 + 细墨描边（同详情玻璃卡）
    func mangaCard(_ radius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(Color.white.opacity(0.55))
            Color.clear.glass(in: shape)
        }
        .overlay { shape.strokeBorder(Ink.ink.opacity(0.10), lineWidth: 0.8) }
        .shadow(color: Color.black.opacity(0.06), radius: 14, y: 8)
    }
}

/// 取消 / 标题 / 保存顶栏（玻璃胶囊，同详情返回钮）
private struct MangaSheetTopBar: View {
    let title: String
    var saveTitle: String?
    let onCancel: () -> Void
    var onSave: (() -> Void)?
    var body: some View {
        HStack(spacing: 10) {
            Button(action: onCancel) {
                Text("取消").font(Ink.headline).foregroundStyle(Ink.seal)
                    .padding(.horizontal, 14).frame(height: 36)
                    .background { Color.clear.glass(in: Capsule(), interactive: true) }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(Ink.ink).lineLimit(1)
            Spacer(minLength: 0)
            if let saveTitle, let onSave {
                Button(action: onSave) {
                    Text(saveTitle).font(Ink.headline).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(Ink.ink, in: Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 56, height: 36)
            }
        }
    }
}

/// 区头：图标玻璃小方块 + 大标题 + 英文小字 + 右侧状态胶囊（同详情 detailHead）
private struct MangaSheetHead: View {
    let icon: String
    let title: String
    let sub: String
    var badge: String?
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                .frame(width: 36, height: 36)
                .background { Color.clear.glass(in: RoundedRectangle(cornerRadius: 12, style: .continuous)) }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 19, weight: .bold)).foregroundStyle(Ink.ink)
                Text(sub).font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(Ink.muted)
            }
            Spacer(minLength: 0)
            if let badge {
                Text(badge).font(Ink.caption.bold()).foregroundStyle(Ink.ink)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background { Color.clear.glass(in: Capsule()) }
            }
        }
    }
}

// MARK: - 匹配界面

struct MatchView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let book: Book
    @State private var query = ""
    @State private var results: [BGMSubject] = []
    @State private var loading = false
    @State private var error: String?
    @State private var applying: Int?

    var body: some View {
        ZStack {
            MangaPaperBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    MangaSheetTopBar(title: "匹配书籍信息", onCancel: { dismiss() })
                    MangaSheetHead(icon: "magnifyingglass", title: "联网匹配", sub: "ONLINE MATCH",
                                   badge: book.bangumiID == nil ? "未匹配" : "已匹配")
                    searchCard
                    if loading {
                        statusCard(icon: "cloud", title: "正在联网匹配", sub: "匹配成功后将自动填充书籍信息", spinning: true)
                    } else if let error {
                        statusCard(icon: "exclamationmark.cloud", title: "匹配失败", sub: error)
                    } else if results.isEmpty {
                        statusCard(icon: "cloud", title: "没有找到匹配结果",
                                   sub: "试试改短一点的书名，或者用日文原名")
                    } else {
                        Text("找到 \(results.count) 条结果，点一行应用它的封面和信息")
                            .font(Ink.caption).foregroundStyle(Ink.muted)
                        ForEach(results) { s in resultCard(s) }
                    }
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .tint(Ink.seal)
        .task { query = Metadata.searchTitle(book.title); await search() }
    }

    private var searchCard: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                TextField("输入书名、作者或关键词搜索", text: $query)
                    .font(Ink.body).foregroundStyle(Ink.ink)
                    .submitLabel(.search).onSubmit { Task { await search() } }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                    .hit44(10)
                }
            }
            .padding(.horizontal, 13).frame(height: 42)
            .background { Color.clear.glass(in: Capsule()) }
            Button { Task { await search() } } label: {
                Text("开始匹配").font(Ink.headline).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 42)
                    .background(Ink.ink, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(loading)
        }
        .padding(10)
        .mangaCard(19)
    }

    private func statusCard(icon: String, title: String, sub: String, spinning: Bool = false) -> some View {
        VStack(spacing: 8) {
            if spinning {
                ProgressView().controlSize(.large).tint(Ink.seal)
            } else {
                Image(systemName: icon).font(.system(size: 26, weight: .light)).foregroundStyle(Ink.muted)
            }
            Text(title).font(Ink.headline).foregroundStyle(Ink.ink)
            Text(sub).font(Ink.caption).foregroundStyle(Ink.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24).padding(.horizontal, 16)
        .mangaCard(19)
    }

    private func resultCard(_ s: BGMSubject) -> some View {
        Button { Task { applying = s.id; await library.apply(s, to: book.id); dismiss() } } label: {
            HStack(alignment: .top, spacing: 12) {
                AsyncImage(url: s.thumbURL) { img in img.resizable().scaledToFill() } placeholder: { Ink.line }
                    .frame(width: 48, height: 69)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(4)
                    .background { Color.clear.glass(in: RoundedRectangle(cornerRadius: 12, style: .continuous)) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.displayName).font(Ink.body.bold()).foregroundStyle(Ink.ink)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if s.name_cn?.isEmpty == false, s.name != s.name_cn {
                        Text(s.name).font(Ink.caption).foregroundStyle(Ink.muted).lineLimit(1)
                    }
                    let meta = [s.platform, s.year, s.author].compactMap { $0 }.joined(separator: " · ")
                    if !meta.isEmpty {
                        Text(meta).font(Ink.caption).foregroundStyle(Ink.muted).lineLimit(1)
                    }
                    if let sc = s.rating?.score, sc > 0 {
                        Text("★ \(sc, specifier: "%.1f")").font(Ink.caption.bold()).foregroundStyle(Ink.seal)
                    }
                }
                Spacer(minLength: 0)
                if applying == s.id {
                    ProgressView().tint(Ink.seal)
                } else {
                    Image(systemName: "chevron.right").font(Ink.caption.bold()).foregroundStyle(Ink.muted)
                        .padding(.top, 4)
                }
            }
            .padding(10)
            .mangaCard(17)
            .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(applying != nil)
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        loading = true; error = nil
        do { results = try await MYZBangumi.search(q) } catch { self.error = "搜索失败：\(error.localizedDescription)"; results = [] }
        loading = false
    }
}

// MARK: - 编辑信息
// 1.23.433 照定版图：同详情分镜网点纸底，取消 / 编辑信息大标题 / 保存黑胶囊；
// 封面 + 书名卡、作者卡、简介卡、标签卡（图标玻璃小方块 + 铅笔标 + 内嵌玻璃输入框
// + 真实字数，不设图中 30/20/500 假上限、标签不设最多 5 个），底部同步说明玻璃条。
// 书名在这里改，详情/书架的重命名入口已去掉（1.23.433）。

struct MYZEditInfoView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let book: Book
    @State private var title = ""
    @State private var author = ""
    @State private var summary = ""
    @State private var tags = ""
    @FocusState private var tagFocused: Bool

    private var tagList: [String] {
        tags.split(whereSeparator: { ",，、 ".contains($0) }).map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        ZStack {
            MangaPaperBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    topBar
                    titleCard
                    authorCard
                    summaryCard
                    tagsCard
                    syncBar
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .tint(Ink.seal)
        .onAppear {
            title = book.title; author = book.author ?? ""; summary = book.summary ?? ""
            tags = (book.tags ?? []).joined(separator: "，")
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Text("取消").font(Ink.headline).foregroundStyle(Ink.ink)
                    .padding(.horizontal, 14).frame(height: 36)
                    .background { Color.clear.glass(in: Capsule(), interactive: true) }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            Text("编辑信息").font(.system(size: 23, weight: .black)).foregroundStyle(Ink.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Button {
                library.editInfo(book.id, title: title, author: author, summary: summary, tags: tags)
                dismiss()
            } label: {
                Text("保存").font(Ink.headline).foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(height: 36)
                    .background(Ink.ink, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    /// 卡头：图标玻璃小方块 + 名称 + 右侧铅笔标（同定版图）
    private func cardHead(_ label: String, _ icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
                .frame(width: 29, height: 29)
                .background { Color.clear.glass(in: RoundedRectangle(cornerRadius: 9, style: .continuous)) }
            Text(label).font(.system(size: 16, weight: .bold)).foregroundStyle(Ink.ink)
            Spacer(minLength: 0)
            Image(systemName: "pencil").font(Ink.caption).foregroundStyle(Ink.muted)
        }
    }

    /// 内嵌玻璃输入框：真 Glass.clear 在内容之下，右下真实字数
    private func inputBox<Content: View>(count: Int, minHeight: CGFloat,
                                         @ViewBuilder content: () -> Content) -> some View {
        ZStack(alignment: .bottomTrailing) {
            content()
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 26)
            Text("\(count) 字").font(Ink.caption).foregroundStyle(Ink.muted)
                .padding(.trailing, 12).padding(.bottom, 8)
        }
        .background {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            shape.fill(Color.white.opacity(0.45))
            Color.clear.glass(in: shape)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Ink.ink.opacity(0.08), lineWidth: 0.8)
        }
    }

    private var titleCard: some View {
        HStack(alignment: .top, spacing: 14) {
            // 封面盖略大一圈玻璃框，玻璃在封面之下不折射糊图
            Cover(book: book, radius: 12)
                .frame(width: 92)
                .padding(5)
                .background { Color.clear.glass(in: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
            VStack(alignment: .leading, spacing: 10) {
                cardHead("书名", "book")
                inputBox(count: title.count, minHeight: 52) {
                    TextField("请输入书名", text: $title, axis: .vertical)
                        .font(.system(size: 18, weight: .semibold)).foregroundStyle(Ink.ink)
                        .lineLimit(2)
                }
                Text("作品在详情页与目录中展示").font(Ink.caption).foregroundStyle(Ink.muted)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(12)
        .mangaCard(22)
    }

    private var authorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardHead("作者", "person")
            inputBox(count: author.count, minHeight: 34) {
                TextField("请输入作者 / 编绘", text: $author)
                    .font(Ink.body).foregroundStyle(Ink.ink)
            }
        }
        .padding(12)
        .mangaCard(22)
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardHead("简介", "text.alignleft")
            inputBox(count: summary.count, minHeight: 132) {
                ZStack(alignment: .topLeading) {
                    if summary.isEmpty {
                        Text("点击添加作品简介，介绍故事内容、世界观与看点…")
                            .font(Ink.body).foregroundStyle(Ink.muted.opacity(0.7))
                            .padding(.top, 8).padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $summary)
                        .font(Ink.body).foregroundStyle(Ink.ink)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 132)
                }
            }
        }
        .padding(12)
        .mangaCard(22)
    }

    private var tagsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "tag").font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
                    .frame(width: 29, height: 29)
                    .background { Color.clear.glass(in: RoundedRectangle(cornerRadius: 9, style: .continuous)) }
                Text("标签").font(.system(size: 16, weight: .bold)).foregroundStyle(Ink.ink)
                Spacer(minLength: 0)
                Button { tagFocused = true } label: {
                    Image(systemName: "plus").font(Ink.headline).foregroundStyle(Ink.ink)
                        .frame(width: 29, height: 29)
                        .background { Color.clear.glass(in: Circle(), interactive: true) }
                }
                .buttonStyle(.plain)
                .hit44(6)
                .accessibilityLabel("添加标签")
            }
            EditTagFlow(spacing: 8) {
                ForEach(tagList, id: \.self) { tag in
                    HStack(spacing: 5) {
                        Text(tag).font(Ink.sub).foregroundStyle(Ink.ink)
                        Button { removeTag(tag) } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Ink.muted)
                        }
                        .buttonStyle(.plain)
                        .hit44(4)
                        .accessibilityLabel("移除标签\(tag)")
                    }
                    .padding(.horizontal, 11).frame(height: 31)
                    .background { Color.clear.glass(in: Capsule(), interactive: true) }
                }
                Button { tagFocused = true } label: {
                    Label("添加标签", systemImage: "plus").font(Ink.sub).foregroundStyle(Ink.muted)
                        .padding(.horizontal, 11).frame(height: 31)
                        .overlay { Capsule().strokeBorder(Ink.ink.opacity(0.25),
                                                          style: StrokeStyle(lineWidth: 0.8, dash: [4, 3])) }
                }
                .buttonStyle(.plain)
            }
            TextField("用逗号分隔添加标签", text: $tags)
                .font(Ink.body).foregroundStyle(Ink.ink)
                .focused($tagFocused)
                .padding(.horizontal, 13).frame(height: 40)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                    shape.fill(Color.white.opacity(0.45))
                    Color.clear.glass(in: shape)
                }
            Text("点击 × 可移除标签").font(Ink.caption).foregroundStyle(Ink.muted)
        }
        .padding(12)
        .mangaCard(22)
    }

    private func removeTag(_ tag: String) {
        tags = tagList.filter { $0 != tag }.joined(separator: "，")
    }

    private var syncBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").font(Ink.caption).foregroundStyle(Ink.muted)
            Text("修改后将同步显示在作品详情页").font(Ink.sub).foregroundStyle(Ink.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
            Rectangle().fill(Ink.line).frame(width: 0.8, height: 16)
            Text("保存后立即生效").font(Ink.sub).foregroundStyle(Ink.muted)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14).frame(minHeight: 44)
        .mangaCard(16)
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

    private struct Entry: Identifiable {
        let index: Int
        let item: PageItem
        let chapterTitle: String
        let chapterPage: Int
        var id: Int { index }
    }

    private var entries: [Entry] {
        var result: [Entry] = []
        for chapter in book.chapters {
            for (offset, ref) in chapter.pages.enumerated() {
                if result.count == 120 { return result }
                result.append(Entry(index: result.count,
                                    item: PageItem(book: book.id, ref: ref, pdf: book.pdfFile),
                                    chapterTitle: chapter.title,
                                    chapterPage: offset))
            }
        }
        return result
    }

    private var selectedEntry: Entry? {
        entries.indices.contains(selected) ? entries[selected] : entries.first
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header
                ScrollView {
                    if entries.isEmpty {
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
                            ForEach(entries) { entry in
                                pageCell(entry).id(entry.index)
                            }
                        }
                        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
                    }
                }
                .disabled(saving)
                bottomBar(proxy)
            }
        }
        .background(MangaPaperBackground())
        .presentationDragIndicator(.visible)
        .tint(Ink.seal)
    }

    private var header: some View {
        VStack(spacing: 5) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(Ink.headline).foregroundStyle(Ink.ink)
                        .frame(width: 36, height: 36)
                        .background { Color.clear.glass(in: Circle(), interactive: true) }
                }
                .buttonStyle(.plain)
                .hit44(1)
                .accessibilityLabel("返回")
                Spacer(minLength: 0)
                Button { dismiss() } label: {
                    Text("取消").font(Ink.headline).foregroundStyle(Ink.ink)
                        .padding(.horizontal, 14).frame(height: 36)
                        .background { Color.clear.glass(in: Capsule(), interactive: true) }
                }
                .buttonStyle(.plain)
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
            Text(entries.count < book.pageCount
                 ? "先显示前 \(entries.count) 页 · 建议使用清晰、主体明确的画面"
                 : "建议使用清晰、主体明确的画面")
                .font(Ink.caption).foregroundStyle(Ink.muted)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 12)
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
                        .background { Color.white.opacity(0.72).glass(in: Capsule()) }
                        .padding(9)
                }
                .padding(5)
                .background {
                    Color.clear.glass(in: RoundedRectangle(cornerRadius: 15, style: .continuous),
                                      interactive: true)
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
                            .background { Color.white.opacity(0.78).glass(in: Capsule()) }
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

    private func bottomBar(_ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 10) {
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
                                Color.clear.glass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Text("取消").font(Ink.headline).foregroundStyle(Ink.ink)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background { Color.clear.glass(in: Capsule(), interactive: true) }
                }
                .buttonStyle(.plain)
                Button { confirm() } label: {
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

    private func confirm() {
        guard let entry = selectedEntry, !saving else { return }
        saving = true
        Task {
            if let img = await MYZDrive.load(entry.item) {   // 1.23.250 网盘页等下载
                await library.setCover(img, for: book.id)
            }
            dismiss()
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
                .buttonStyle(.plain)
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
                RoundedRectangle(cornerRadius: 15, style: .continuous).fill(.white.opacity(0.72))
                    .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).fill(.ultraThinMaterial) }
            } else {
                Color.clear.glass(in: RoundedRectangle(cornerRadius: 15, style: .continuous))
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
