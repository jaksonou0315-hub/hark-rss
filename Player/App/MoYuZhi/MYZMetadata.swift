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
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                        TextField("书名", text: $query).submitLabel(.search).onSubmit { Task { await search() } }
                    }
                }
                if loading {
                    HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
                } else if let error {
                    Text(error).foregroundStyle(Ink.seal).font(Ink.sub)
                } else if results.isEmpty {
                    Text("没有找到，试试改短一点的书名，或者用日文原名。").font(Ink.sub).foregroundStyle(Ink.muted)
                }
                ForEach(results) { s in
                    Button { Task { applying = s.id; await library.apply(s, to: book.id); dismiss() } } label: {
                        HStack(alignment: .top, spacing: 12) {
                            AsyncImage(url: s.thumbURL) { img in img.resizable().scaledToFill() } placeholder: { Ink.line }
                                .frame(width: 52, height: 74).clipShape(RoundedRectangle(cornerRadius: 4))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(s.displayName).font(Ink.body.bold()).foregroundStyle(Ink.ink).lineLimit(2)
                                if s.name_cn?.isEmpty == false, s.name != s.name_cn {
                                    Text(s.name).font(Ink.caption).foregroundStyle(Ink.muted).lineLimit(1)
                                }
                                Text([s.platform, s.year, s.author].compactMap { $0 }.joined(separator: " · "))
                                    .font(Ink.caption).foregroundStyle(Ink.muted).lineLimit(1)
                                if let sc = s.rating?.score, sc > 0 {
                                    Text("★ \(sc, specifier: "%.1f")").font(Ink.caption.bold()).foregroundStyle(Ink.seal)
                                }
                            }
                            Spacer(minLength: 0)
                            if applying == s.id { ProgressView() }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(applying != nil)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AmbientBackground(book: book))
            .navigationTitle("匹配书籍信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .task { query = Metadata.searchTitle(book.title); await search() }
        }
        .tint(Ink.seal)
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

struct MYZEditInfoView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let book: Book
    @State private var title = ""
    @State private var author = ""
    @State private var summary = ""
    @State private var tags = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("书名") { TextField("书名", text: $title) }
                Section("作者") { TextField("作者", text: $author) }
                Section("简介") { TextEditor(text: $summary).frame(minHeight: 140) }
                Section { TextField("用逗号分隔", text: $tags) } header: { Text("标签") }
            }
            .scrollContentBackground(.hidden)
            .background(AmbientBackground(book: book))
            .navigationTitle("编辑信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { library.editInfo(book.id, title: title, author: author, summary: summary, tags: tags); dismiss() }
                        .bold()
                }
            }
            .onAppear {
                title = book.title; author = book.author ?? ""; summary = book.summary ?? ""
                tags = (book.tags ?? []).joined(separator: "，")
            }
        }
        .tint(Ink.seal)
    }
}

// MARK: - 从书里选一页当封面

struct PagePickerView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let book: Book
    @State private var saving = false

    private var pages: [PageItem] {
        Array(book.chapters.flatMap(\.pages).prefix(120)).map { PageItem(book: book.id, ref: $0, pdf: book.pdfFile) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { i, p in
                        Button {
                            saving = true
                            Task {
                                let item = p
                                if let img = await MYZDrive.load(item) {   // 1.23.250 网盘页等下载
                                    await library.setCover(img, for: book.id)
                                }
                                dismiss()
                            }
                        } label: {
                            VStack(spacing: 4) {
                                PageThumb(page: p).aspectRatio(2/3, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                Text("\(i + 1)").font(Ink.tiny.monospacedDigit()).foregroundStyle(Ink.muted)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .disabled(saving)
            .overlay { if saving { ProgressView().controlSize(.large) } }
            .background(AmbientBackground(book: book))
            .navigationTitle("选一页当封面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
        .tint(Ink.seal)
    }
}

// MARK: - 详情页的简介块（折叠 3 行，点击展开）
// 1.23.262：「展开」贴在第 3 行行尾（文字…展开 同一行），点开后高度平滑拉到全文最后一行，「收起」贴在最后一行行尾

struct SummaryBlock: View {
    let book: Book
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
            if let tags = book.tags, !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { ForEach(tags, id: \.self) { TagChip(text: $0) } }
                }
            }
        }
        .padding(16)
        .glass(18)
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
