import SwiftUI
import UniformTypeIdentifiers
import PDFKit
#if canImport(ZIPFoundation)
import ZIPFoundation
#endif
#if canImport(Unrar)
import Unrar
#endif

// 墨与纸 · 书库与导入
//
// 支持：ZIP / CBZ、RAR / CBR、EPUB、PDF、图片文件夹（子文件夹自动分话）、多选图片
// 来源：「文件」App、在其他 App 里「用 漫画 打开」/分享、拖放（iPad）、放进「文件 › 我的 iPhone › 漫画」自动导入、WebDAV
//
// Swift Package（File › Add Package Dependencies）：
//   ZIPFoundation  https://github.com/weichsel/ZIPFoundation   （ZIP/CBZ/EPUB）
//   Unrar.swift    https://github.com/mtgto/Unrar.swift         （RAR/CBR，产品名 Unrar）
//
// Info.plist（Target › Info 里加，或右键 Info.plist › Open As › Source Code 粘贴）：
//   <key>UIFileSharingEnabled</key><true/>
//   <key>LSSupportsOpeningDocumentsInPlace</key><true/>
//   <key>CFBundleDocumentTypes</key>
//   <array><dict>
//     <key>CFBundleTypeName</key><string>漫画</string>
//     <key>LSHandlerRank</key><string>Alternate</string>
//     <key>LSItemContentTypes</key><array>
//       <string>public.zip-archive</string><string>com.adobe.pdf</string><string>org.idpf.epub-container</string>
//       <string>com.rarlab.rar-archive</string><string>com.mokaapp.cbz</string><string>com.mokaapp.cbr</string>
//     </array>
//   </dict></array>
//   <key>UTImportedTypeDeclarations</key>
//   <array>
//     <dict><key>UTTypeIdentifier</key><string>com.mokaapp.cbz</string>
//       <key>UTTypeConformsTo</key><array><string>public.zip-archive</string></array>
//       <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>cbz</string></array></dict></dict>
//     <dict><key>UTTypeIdentifier</key><string>com.mokaapp.cbr</string>
//       <key>UTTypeConformsTo</key><array><string>public.data</string><string>public.archive</string></array>
//       <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>cbr</string></array></dict></dict>
//   </array>

// MARK: - 模型

enum BookFormat: String, Codable, CaseIterable {
    case zip = "ZIP", cbz = "CBZ", rar = "RAR", cbr = "CBR", epub = "EPUB", pdf = "PDF", folder = "文件夹", images = "图片"

    static func detect(_ url: URL) -> BookFormat? {
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { return .folder }
        switch url.pathExtension.lowercased() {
        case "zip": return .zip
        case "cbz": return .cbz
        case "rar": return .rar
        case "cbr": return .cbr
        case "epub": return .epub
        case "pdf": return .pdf
        case let e where imageExtensions.contains(e): return .images
        default: return nil
        }
    }
}

let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "heic", "heif", "avif", "bmp", "tif", "tiff"]

enum PageRef: Codable, Hashable, Sendable {
    case image(String)   // 相对书目录的路径
    case pdf(Int)        // PDF 页码（从 0 开始）
}

struct Chapter: Codable, Hashable, Identifiable {
    var index: Int        // 从 0 开始
    var title: String
    var pages: [PageRef]
    var id: Int { index }
}

struct ReadingProgress: Codable, Hashable { var chapter: Int; var page: Int }

struct Book: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var format: BookFormat
    var source: String                 // 文件 / WebDAV / 拖放 / 共享文件夹…
    var addedAt = Date()
    var lastReadAt: Date?
    var favorite = false
    var progress: ReadingProgress?
    var chapters: [Chapter]
    var pdfFile: String?               // PDF 书的文件名
    var rightToLeft: Bool?             // EPUB 里声明的翻页方向
    var bytes: Int64 = 0
    // 元数据（文件自带的 ComicInfo / OPF，或 Bangumi 匹配，或手动编辑）——都是可选值，旧 library.json 照样能读
    var author: String?
    var summary: String?
    var tags: [String]?
    var bangumiID: Int?
    var score: Double?
    var coverVersion: Int?             // 换封面时 +1，让界面重新读封面文件
    /// 875 同步稳定键「原文件名|字节数」（导入时记录）；旧数据为 nil，同步时按书名/大小/页数兜底并写回
    var sourceKey875: String? = nil

    var pageCount: Int { chapters.reduce(0) { $0 + $1.pages.count } }
    var isSingleChapter: Bool { chapters.count <= 1 }
}

/// 阅读器里的一页
struct PageItem: Hashable, Sendable {
    let book: UUID
    let ref: PageRef
    let pdf: String?
    var key: String {
        switch ref {
        case .image(let p): return "\(book.uuidString)/\(p)"
        case .pdf(let i): return "\(book.uuidString)/pdf#\(i)"
        }
    }
    func load() -> UIImage? { PageLoader.image(self) }
}

// MARK: - 存储

enum Store {
    static let root: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Books", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static let index = root.appendingPathComponent("library.json")
    static func dir(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    static func cover(_ id: UUID) -> URL { dir(id).appendingPathComponent("cover.jpg") }
    static let downloads: URL = {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
}

enum PageLoader {
    nonisolated(unsafe) private static let docs = NSCache<NSURL, PDFDocument>()

    static func image(_ p: PageItem) -> UIImage? {
        if case .image(let rel) = p.ref, rel.hasPrefix(MYZDrive.prefix) { return MYZDrive.image(p.book, rel) }   // 1.23.250 网盘漫画页（MYZBridge）
        let dir = Store.dir(p.book)
        switch p.ref {
        case .image(let rel):
            return UIImage(contentsOfFile: dir.appendingPathComponent(rel).path)
        case .pdf(let i):
            guard let f = p.pdf, let doc = pdf(dir.appendingPathComponent(f)), let page = doc.page(at: i) else { return nil }
            return render(page, longSide: 2200)
        }
    }

    static func pdf(_ url: URL) -> PDFDocument? {
        if let d = docs.object(forKey: url as NSURL) { return d }
        guard let d = PDFDocument(url: url) else { return nil }
        docs.setObject(d, forKey: url as NSURL)
        return d
    }

    static func render(_ page: PDFPage, longSide: CGFloat) -> UIImage {
        let b = page.bounds(for: .mediaBox)
        let rotated = page.rotation % 180 != 0
        let w = rotated ? b.height : b.width, h = rotated ? b.width : b.height
        let k = longSide / max(w, h, 1)
        return page.thumbnail(of: CGSize(width: w * k, height: h * k), for: .mediaBox)
    }
}

// MARK: - 书库

struct ImportJob: Identifiable {
    let id = UUID()
    var name: String
    var status = "准备中…"
    var fraction = 0.0
    var error: String?
}

enum ShelfSort: String, CaseIterable, Identifiable {
    case recent = "最近阅读", added = "导入时间", title = "名称"
    var id: String { rawValue }
}

@MainActor @Observable
final class Library {
    var books: [Book] = []
    var jobs: [ImportJob] = []

    // 881 导入队列与去重：同时最多 2 个在跑，其余排队；in-flight 键防并发重复；
    // 失败键持久化，共享文件夹自动扫描不再回前台反复重试同一坏文件报错
    // （手动重新导入仍可重试，成功后清除记录）。
    private var activeImports881 = 0
    private var importQueue881: [QueuedImport881] = []
    private var inFlightKeys881: Set<String> = []
    private var failedKeys881: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "myz.importFailed881") ?? [])

    private struct QueuedImport881: Sendable {
        let jobID: UUID
        let name: String
        let fileName: String
        let key: String?
        let cleanupOnFailure: Bool
        let work: @Sendable (@escaping @Sendable (String, Double) -> Void) async throws -> Book
        let cleanup: @Sendable () -> Void
    }

    /// 去重键：文件 = 文件名小写|字节数（与 sourceKey875 同口径）；文件夹只按名（内容大小要遍历，入库后再按 sourceKey875 精确去重）
    static func importKey881(_ url: URL) -> String {
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return "folder|" + url.lastPathComponent.lowercased()
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return url.lastPathComponent.lowercased() + "|" + String(size)
    }

    private func persistFailed881() {
        UserDefaults.standard.set(Array(failedKeys881), forKey: "myz.importFailed881")
    }

    /// 跳过重复也要有可见结果：挂一条 job，几秒后自动消失
    private func reportSkip881(name: String, message: String) {
        let job = ImportJob(name: name, status: message, fraction: 1)
        jobs.append(job)
        let id = job.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            self?.jobs.removeAll { $0.id == id }
        }
    }

    init() {
        if let data = try? Data(contentsOf: Store.index),
           let list = try? JSONDecoder().decode([Book].self, from: data) {
            books = list.filter { FileManager.default.fileExists(atPath: Store.dir($0.id).path) }
        }
    }

    func save() {
        let list = books.filter { !MYZBridge.isBridged($0.id) }   // 1.23.250 网盘漫画不写进 library.json
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(list) { try? data.write(to: Store.index, options: .atomic) }
        }
    }

    // 查询
    func sorted(_ list: [Book], by sort: ShelfSort) -> [Book] {
        switch sort {
        case .recent: return list.sorted { ($0.lastReadAt ?? $0.addedAt) > ($1.lastReadAt ?? $1.addedAt) }
        case .added:  return list.sorted { $0.addedAt > $1.addedAt }
        case .title:  return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }
    var reading: [Book] { books.filter { $0.progress != nil } }
    var favorited: [Book] { books.filter(\.favorite) }
    var totalBytes: Int64 { books.reduce(0) { $0 + $1.bytes } }

    func book(_ id: UUID) -> Book? { MYZBridge.touch(id); return books.first { $0.id == id } }

    /// 已读页数（按章节累计到当前页）
    func readPages(_ b: Book) -> Int {
        guard let p = b.progress else { return 0 }
        let before = b.chapters.prefix(p.chapter).reduce(0) { $0 + $1.pages.count }
        return min(before + p.page + 1, b.pageCount)
    }
    func fraction(_ b: Book) -> Double { b.pageCount == 0 ? 0 : Double(readPages(b)) / Double(b.pageCount) }
    var lastRead: Book? { books.filter { $0.lastReadAt != nil }.max { $0.lastReadAt! < $1.lastReadAt! } }

    func progressText(_ b: Book) -> String? {
        guard let p = b.progress else { return nil }
        return b.isSingleChapter ? "第\(p.page + 1)页 / \(b.pageCount)页"
                                 : "\(b.chapters[safe: p.chapter]?.title ?? "第\(p.chapter + 1)话")·第\(p.page + 1)页"
    }

    // 修改
    func updateBook(_ id: UUID, _ change: (inout Book) -> Void) { update(id, change) }
    private func update(_ id: UUID, _ change: (inout Book) -> Void) {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return }
        change(&books[i]); save()
        MYZBridge.didUpdate(books[i])   // 1.23.250 网盘漫画：收藏 / 改名 / 简介等写回
    }
    func toggleFavorite(_ b: Book) { update(b.id) { $0.favorite.toggle() } }
    func setProgress(_ id: UUID, chapter: Int, page: Int) {
        update(id) { $0.progress = .init(chapter: chapter, page: page); $0.lastReadAt = Date() }
        MYZBridge.didSetProgress(id, chapter: chapter, page: page)   // 1.23.250 网盘漫画进度写进阅读进度库
    }
    func clearProgress() {
        for i in books.indices { books[i].progress = nil; books[i].lastReadAt = nil }
        save()
        MYZBridge.didClearProgress(books)
    }
    func delete(_ b: Book) {
        if MYZBridge.isBridged(b.id) { MYZBridge.delete(b); books.removeAll { $0.id == b.id }; return }   // 1.23.250 网盘漫画：移出书库，不删网盘文件
        books.removeAll { $0.id == b.id }
        save()
        Task.detached { try? FileManager.default.removeItem(at: Store.dir(b.id)) }
    }

    /// 1.23.439 删除分两种之一：只在漫画页面移除，源文件保留。
    /// 网盘漫画记进隐藏表（同步不再加回，阅读库和网盘文件都不动）；
    /// 本机导入的只删书目记录，导入的文件留在原地。
    func removeOnly(_ b: Book) {
        if MYZBridge.isBridged(b.id) { MYZBridge.hide(b) }
        books.removeAll { $0.id == b.id }
        save()
    }

    /// 1.23.439 删除分两种之二：从源文件删除。
    /// 网盘漫画走 ReadDeleteCenter（网盘上也删，确认弹窗挂在漫画主页）；
    /// 本机导入的删导入文件和阅读进度。
    func deleteSource(_ b: Book) {
        if MYZBridge.isBridged(b.id) { MYZBridge.deleteSource(b); return }
        delete(b)
    }

    // MARK: 导入

    /// 从「文件」、分享、拖放、共享文件夹导入。多选的散图合成一本。
    /// 881 auto=true 为共享文件夹自动扫描：失败过的坏文件静默跳过，不反复报错；
    /// 已入库/正在导入的同名同大小文件跳过并报结果，不重复入库。
    func importItems(_ urls: [URL], source: String, deleteSource: Bool = false, auto881: Bool = false) {
        let images = urls.filter { BookFormat.detect($0) == .images }
        let others = urls.filter { BookFormat.detect($0) != .images }
        for url in others {
            let key = Self.importKey881(url)
            let name = url.deletingPathExtension().lastPathComponent
            if auto881, failedKeys881.contains(key) { continue }
            if inFlightKeys881.contains(key) {
                reportSkip881(name: name, message: "正在导入，跳过重复：\(url.lastPathComponent)")
                // 拖放副本（本 App 临时目录）可删；共享文件夹原文件正被首个导入读，不能删
                if deleteSource, url.path.hasPrefix(Store.downloads.path) {
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                }
                continue
            }
            if books.contains(where: { $0.sourceKey875?.lowercased() == key }) {
                reportSkip881(name: name, message: "已在书库，跳过重复：\(url.lastPathComponent)")
                if deleteSource { try? FileManager.default.removeItem(at: url) }
                continue
            }
            run(name: name, fileName: url.lastPathComponent, key: key,
                cleanupOnFailure: url.path.hasPrefix(Store.downloads.path)) { report in
                try Importer.make(from: url, source: source, report: report)
            } cleanup: {
                // 拖放副本连同其 uuid 临时目录一起清；共享文件夹只删文件本身
                if deleteSource {
                    try? FileManager.default.removeItem(at: url.path.hasPrefix(Store.downloads.path)
                                                        ? url.deletingLastPathComponent() : url)
                }
            }
        }
        if !images.isEmpty {
            let sorted = images.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            let total = sorted.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            let key = "images|\(sorted.count)|\(total)|" + (sorted.first?.lastPathComponent.lowercased() ?? "")
            let title = images.count == 1 ? images[0].deletingPathExtension().lastPathComponent
                                          : "图片 \(Date().formatted(date: .numeric, time: .shortened))"
            if auto881, failedKeys881.contains(key) {
                // 自动扫描的散图失败过：静默跳过，不反复报错
            } else if inFlightKeys881.contains(key) {
                reportSkip881(name: title, message: "正在导入，跳过重复：\(sorted.first?.lastPathComponent ?? title)")
                if deleteSource { images.filter { $0.path.hasPrefix(Store.downloads.path) }
                    .forEach { try? FileManager.default.removeItem(at: $0.deletingLastPathComponent()) } }
            } else if books.contains(where: { $0.sourceKey875?.lowercased() == key }) {
                reportSkip881(name: title, message: "已在书库，跳过重复：\(sorted.first?.lastPathComponent ?? title)")
                if deleteSource {
                    images.forEach {
                        try? FileManager.default.removeItem(at: $0.path.hasPrefix(Store.downloads.path)
                                                            ? $0.deletingLastPathComponent() : $0)
                    }
                }
            } else {
                run(name: title, fileName: sorted.first?.lastPathComponent ?? title, key: key,
                    cleanupOnFailure: images.allSatisfy { $0.path.hasPrefix(Store.downloads.path) }) { report in
                    try Importer.makeFromImages(images, title: title, source: source, report: report)
                } cleanup: {
                    if deleteSource {
                        images.forEach {
                            try? FileManager.default.removeItem(at: $0.path.hasPrefix(Store.downloads.path)
                                                                ? $0.deletingLastPathComponent() : $0)
                        }
                    }
                }
            }
        }
    }

    /// WebDAV：单个文件
    func importRemoteFile(_ item: DAVItem, client: DAVClient) {
        let key = item.size > 0 ? item.name.lowercased() + "|" + String(item.size)
                                : "dav|" + item.url.absoluteString
        if inFlightKeys881.contains(key) {
            reportSkip881(name: (item.name as NSString).deletingPathExtension,
                          message: "正在导入，跳过重复：\(item.name)")
            return
        }
        if item.size > 0, books.contains(where: { $0.sourceKey875?.lowercased() == key }) {
            reportSkip881(name: (item.name as NSString).deletingPathExtension,
                          message: "已在书库，跳过重复：\(item.name)")
            return
        }
        run(name: (item.name as NSString).deletingPathExtension, fileName: item.name, key: key) { report in
            report("下载中…", 0)
            let local = try await client.download(item.url, named: item.name) { report("下载中 \(Int($0 * 100))%", $0 * 0.6) }
            defer { try? FileManager.default.removeItem(at: local) }
            return try Importer.make(from: local, source: "WebDAV") { s, f in report(s, 0.6 + f * 0.4) }
        }
    }

    /// WebDAV：整个文件夹（里面的图片，子文件夹作为分话）
    func importRemoteFolder(_ item: DAVItem, client: DAVClient) {
        let key = "folder|" + item.name.lowercased()
        if inFlightKeys881.contains(key) {
            reportSkip881(name: item.name, message: "正在导入，跳过重复：\(item.name)")
            return
        }
        run(name: item.name, fileName: item.name, key: key) { report in
            let local = Store.downloads.appendingPathComponent(UUID().uuidString, isDirectory: true)
                .appendingPathComponent(item.name, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: local.deletingLastPathComponent()) }
            try await client.downloadImages(in: item.url, to: local) { done, total in
                report("下载中 \(done)/\(total)", total == 0 ? 0 : Double(done) / Double(total) * 0.8)
            }
            return try Importer.make(from: local, source: "WebDAV") { s, f in report(s, 0.8 + f * 0.2) }
        }
    }

    /// 扫描「文件 › 我的 iPhone › 漫画」，导入后从共享文件夹移走
    func scanDocuments() {
        // 1.23.250 Hark 影音的文档目录根是「本机」文件源，只扫其中的「漫画」子文件夹（导入后会移走文件）
        let docs = MYZBridge.sharedFolder
        let items = (try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: [.isDirectoryKey],
                                                                   options: [.skipsHiddenFiles])) ?? []
        let inbox = items.filter { $0.lastPathComponent == "Inbox" }
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        let candidates = (items.filter { $0.lastPathComponent != "Inbox" } + inbox).filter { BookFormat.detect($0) != nil }
        // 881 失败过/正在导入的静默跳过（回前台不再反复重试坏文件报错）；
        // 已入库的交给 importItems 报跳过并移走共享文件夹副本
        let fresh = candidates.filter {
            let k = Self.importKey881($0)
            return !failedKeys881.contains(k) && !inFlightKeys881.contains(k)
        }
        if !fresh.isEmpty { importItems(fresh, source: "共享文件夹", deleteSource: true, auto881: true) }
    }

    func dismissJob(_ job: ImportJob) { jobs.removeAll { $0.id == job.id } }

    private func run(name: String, fileName: String? = nil, key: String? = nil,
                     cleanupOnFailure: Bool = false,
                     _ work: @escaping @Sendable (@escaping @Sendable (String, Double) -> Void) async throws -> Book,
                     cleanup: @escaping @Sendable () -> Void = {}) {
        let job = ImportJob(name: name, status: activeImports881 >= 2 ? "排队中…" : "准备中…")
        jobs.append(job)
        if let key { inFlightKeys881.insert(key) }
        importQueue881.append(QueuedImport881(jobID: job.id, name: name, fileName: fileName ?? name,
                                              key: key, cleanupOnFailure: cleanupOnFailure,
                                              work: work, cleanup: cleanup))
        pumpImports881()
    }

    /// 881 并发上限 2：队列里逐个放行，避免多选大包同时解压抢内存/磁盘
    private func pumpImports881() {
        while activeImports881 < 2, !importQueue881.isEmpty {
            let q = importQueue881.removeFirst()
            activeImports881 += 1
            if let i = jobs.firstIndex(where: { $0.id == q.jobID }) { jobs[i].status = "准备中…" }
            startImport881(q)
        }
    }

    private func startImport881(_ q: QueuedImport881) {
        let id = q.jobID
        Task.detached(priority: .userInitiated) { [weak self] in
            let report: @Sendable (String, Double) -> Void = { status, f in
                Task { @MainActor in
                    guard let self, let i = self.jobs.firstIndex(where: { $0.id == id }) else { return }
                    self.jobs[i].status = status; self.jobs[i].fraction = f
                }
            }
            do {
                let book = try await q.work(report)
                await MainActor.run {
                    guard let self else { return }
                    self.finishImport881(q)
                    // 881 入库前按 sourceKey875 精确去重（文件夹/WebDAV 大小口径在此对齐）：
                    // 已有同源书则丢弃新解压目录、报跳过，不重复入库
                    if let sk = book.sourceKey875,
                       self.books.contains(where: { $0.sourceKey875?.lowercased() == sk.lowercased() }) {
                        Task.detached { try? FileManager.default.removeItem(at: Store.dir(book.id)) }
                        q.cleanup()
                        if let i = self.jobs.firstIndex(where: { $0.id == id }) {
                            self.jobs[i].status = "已在书库，跳过重复：\(q.fileName)"
                            self.jobs[i].fraction = 1
                        }
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: 4_000_000_000)
                            self?.jobs.removeAll { $0.id == id }
                        }
                        return
                    }
                    q.cleanup()
                    if let key = q.key { self.failedKeys881.remove(key); self.persistFailed881() }
                    if let sk = book.sourceKey875 { self.failedKeys881.remove(sk.lowercased()); self.persistFailed881() }
                    self.books.insert(book, at: 0)
                    self.save()
                    // 文件里缺资料：按书名走刮削链自动补全（1.23.265 ComicInfo → Bangumi → MangaUpdates → AniList → MangaDex；「我的」里可关）
                    if book.summary == nil || book.author == nil || book.tags == nil || book.score == nil,
                       UserDefaults.standard.object(forKey: "autoMatch") as? Bool ?? true {
                        Task { await self.autoMatch(book.id) }
                    }
                    withAnimation { self.jobs.removeAll { $0.id == id } }
                }
            } catch {
                // 881 拖放失败副本清理（临时目录拷贝）；共享文件夹原文件失败保留，不删用户文件
                if q.cleanupOnFailure { q.cleanup() }
                await MainActor.run {
                    guard let self else { return }
                    self.finishImport881(q)
                    if let key = q.key { self.failedKeys881.insert(key); self.persistFailed881() }
                    guard let i = self.jobs.firstIndex(where: { $0.id == id }) else { return }
                    self.jobs[i].error = "\(q.fileName)：\(error.localizedDescription)"
                }
            }
        }
    }

    private func finishImport881(_ q: QueuedImport881) {
        activeImports881 = max(0, activeImports881 - 1)
        if let key = q.key { inFlightKeys881.remove(key) }
        pumpImports881()
    }
}

// MARK: - 导入器

enum ImportError: LocalizedError {
    case unsupported(String), noImages, needsPackage(String), encrypted, failed(String)
    var errorDescription: String? {
        switch self {
        case .unsupported(let e): return "不支持的格式：\(e.isEmpty ? "未知" : e)"
        case .noImages: return "里面没有找到图片"
        case .needsPackage(let p): return "需要先在工程里加入 \(p) 包"
        case .encrypted: return "压缩包有密码，暂不支持"
        case .failed(let m): return m
        }
    }
}

enum Importer {
    static var fileTypes: [UTType] {
        [.zip, .pdf, .epub, .image, .archive]
            + ["cbz", "cbr", "rar"].compactMap { UTType(filenameExtension: $0) }
    }

    static func make(from url: URL, source: String, report: @escaping (String, Double) -> Void) throws -> Book {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let format = BookFormat.detect(url) else { throw ImportError.unsupported(url.pathExtension) }
        if format == .images {
            return try makeFromImages([url], title: url.deletingPathExtension().lastPathComponent, source: source, report: report)
        }

        let id = UUID()
        let dir = Store.dir(id)
        let pagesDir = dir.appendingPathComponent("p", isDirectory: true)
        try FileManager.default.createDirectory(at: pagesDir, withIntermediateDirectories: true)
        var title = url.deletingPathExtension().lastPathComponent
        var epubCover: Data?
        do {
            var book: Book
            switch format {
            case .folder:
                title = url.lastPathComponent
                try copyImages(from: url, to: pagesDir, report: report)
                book = Book(id: id, title: title, format: format, source: source, chapters: try chapters(in: pagesDir, base: dir))
            case .zip, .cbz:
                try unzip(url, to: pagesDir, imagesOnly: true, report: report)
                book = Book(id: id, title: title, format: format, source: source, chapters: try chapters(in: pagesDir, base: dir))
            case .rar, .cbr:
                try unrar(url, to: pagesDir, report: report)
                book = Book(id: id, title: title, format: format, source: source, chapters: try chapters(in: pagesDir, base: dir))
            case .epub:
                let tmp = dir.appendingPathComponent("epub", isDirectory: true)
                try unzip(url, to: tmp, imagesOnly: false, report: report)
                let parsed = try EPUB.parse(tmp)
                guard !parsed.images.isEmpty else { throw ImportError.noImages }
                epubCover = parsed.cover.flatMap { try? Data(contentsOf: $0) }   // 移动图片之前先读出来
                var refs: [PageRef] = []
                for (i, img) in parsed.images.enumerated() {
                    let name = String(format: "%04d.%@", i + 1, img.pathExtension.lowercased())
                    try FileManager.default.moveItem(at: img, to: pagesDir.appendingPathComponent(name))
                    refs.append(.image("p/" + name))
                }
                try? FileManager.default.removeItem(at: tmp)
                book = Book(id: id, title: parsed.title ?? title, format: format, source: source,
                            chapters: [Chapter(index: 0, title: "全卷", pages: refs)], rightToLeft: parsed.rightToLeft)
                book.author = parsed.author
                book.summary = parsed.summary
                book.tags = parsed.subjects.isEmpty ? nil : parsed.subjects
            case .pdf:
                report("复制中…", 0.3)
                let file = "book.pdf"
                try FileManager.default.copyItem(at: url, to: dir.appendingPathComponent(file))
                guard let doc = PDFDocument(url: dir.appendingPathComponent(file)), doc.pageCount > 0 else {
                    throw ImportError.failed("PDF 打不开（可能有密码）")
                }
                if let t = doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, !t.isEmpty { title = t }
                book = Book(id: id, title: title, format: format, source: source, chapters: pdfChapters(doc), pdfFile: file)
                if let a = doc.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String, !a.isEmpty { book.author = a }
            case .images:
                fatalError("handled above")
            }
            // 875 同步稳定键：原文件名|字节数（文件夹按内容总字节数）
            if format == .folder {
                book.sourceKey875 = url.lastPathComponent + "|" + String(directorySize(url))
            } else {
                let sz = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                book.sourceKey875 = url.lastPathComponent + "|" + String(sz)
            }
            // CBZ/CBR/文件夹里的 ComicInfo.xml
            if let info = ComicInfo.find(in: pagesDir) { info.apply(to: &book); try? FileManager.default.removeItem(at: info.url) }
            report("生成封面…", 0.95)
            if let epubCover, let img = UIImage(data: epubCover) { saveCover(img, for: id) } else { makeCover(for: book) }
            book.bytes = directorySize(dir)
            return book
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    static func makeFromImages(_ urls: [URL], title: String, source: String, report: @escaping (String, Double) -> Void) throws -> Book {
        let id = UUID()
        let dir = Store.dir(id)
        let pagesDir = dir.appendingPathComponent("p", isDirectory: true)
        try FileManager.default.createDirectory(at: pagesDir, withIntermediateDirectories: true)
        let sorted = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var refs: [PageRef] = []
        do {
        for (i, u) in sorted.enumerated() {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            let name = String(format: "%04d.%@", i + 1, u.pathExtension.lowercased())
            try FileManager.default.copyItem(at: u, to: pagesDir.appendingPathComponent(name))
            refs.append(.image("p/" + name))
            report("复制 \(i + 1)/\(sorted.count)", Double(i + 1) / Double(sorted.count))
        }
        var book = Book(id: id, title: title, format: .images, source: source,
                        chapters: [Chapter(index: 0, title: "全卷", pages: refs)])
        // 875 同步稳定键：散图按 张数|总字节数|首图名（sorted 顺序稳定）
        let total875 = sorted.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        book.sourceKey875 = "images|\(sorted.count)|\(total875)|" + (sorted.first?.lastPathComponent ?? "")
        makeCover(for: book)
        book.bytes = directorySize(dir)
        return book
        } catch {
            try? FileManager.default.removeItem(at: dir)   // 881 散图导入失败不留半成品目录
            throw error
        }
    }

    // MARK: 文件夹 → 分话（每个含图片的子文件夹是一话，按自然顺序排）

    static func chapters(in pagesDir: URL, base: URL) throws -> [Chapter] {
        var groups: [String: [String]] = [:]   // 相对文件夹 → 图片相对路径
        let basePath = base.standardizedFileURL.path + "/"
        let en = FileManager.default.enumerator(at: pagesDir, includingPropertiesForKeys: [.isRegularFileKey],
                                                options: [.skipsHiddenFiles])
        while let f = en?.nextObject() as? URL {
            guard imageExtensions.contains(f.pathExtension.lowercased()),
                  !f.path.contains("__MACOSX") else { continue }
            let rel = f.standardizedFileURL.path.replacingOccurrences(of: basePath, with: "")
            let folder = (rel as NSString).deletingLastPathComponent
            groups[folder, default: []].append(rel)
        }
        guard !groups.isEmpty else { throw ImportError.noImages }
        let keys = groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return keys.enumerated().map { i, k in
            let pages = groups[k]!.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { PageRef.image($0) }
            let name = (k as NSString).lastPathComponent
            let title = keys.count == 1 ? "全卷" : (name == "p" ? "第\(i + 1)话" : name)
            return Chapter(index: i, title: title, pages: pages)
        }
    }

    static func copyImages(from src: URL, to dest: URL, report: (String, Double) -> Void) throws {
        let files = (FileManager.default.enumerator(at: src, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])?
            .allObjects as? [URL] ?? []).filter {
                imageExtensions.contains($0.pathExtension.lowercased()) || $0.lastPathComponent.lowercased() == "comicinfo.xml"
            }
        guard !files.isEmpty else { throw ImportError.noImages }
        let srcPath = src.standardizedFileURL.path + "/"
        for (i, f) in files.enumerated() {
            let rel = f.standardizedFileURL.path.replacingOccurrences(of: srcPath, with: "")
            let to = dest.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: f, to: to)
            if i % 10 == 0 { report("复制 \(i + 1)/\(files.count)", Double(i + 1) / Double(files.count) * 0.9) }
        }
    }

    // MARK: ZIP / CBZ / EPUB

    static func unzip(_ url: URL, to dest: URL, imagesOnly: Bool, report: (String, Double) -> Void) throws {
        #if canImport(ZIPFoundation)
        let archive = try ZIPFoundation.Archive(url: url, accessMode: .read)
        let entries = Array(archive).filter { $0.type == .file }
        guard !entries.isEmpty else { throw ImportError.noImages }
        for (i, entry) in entries.enumerated() {
            let path = decodedPath(entry)
            guard let safe = safeRelative(path), !safe.hasPrefix("__MACOSX") else { continue }
            if imagesOnly, !imageExtensions.contains((safe as NSString).pathExtension.lowercased()),
               (safe as NSString).lastPathComponent.lowercased() != "comicinfo.xml" { continue }
            let to = dest.appendingPathComponent(safe)
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            _ = try archive.extract(entry, to: to, skipCRC32: true)
            if i % 8 == 0 { report("解压 \(i + 1)/\(entries.count)", Double(i + 1) / Double(entries.count) * 0.9) }
        }
        #else
        try MYZDrive.unzip(url, to: dest, imagesOnly: imagesOnly, report: report)   // 1.23.250 没有 ZIPFoundation：用 App 自带的 ReadZip
        #endif
    }

    #if canImport(ZIPFoundation)
    /// 没标 UTF-8 的压缩包（Windows 打包的中文/日文名）依次试 UTF-8 → GB18030 → Shift-JIS
    private static func decodedPath(_ e: Entry) -> String {
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        for enc in [String.Encoding.utf8, gb, .shiftJIS] {
            let p = e.path(using: enc)
            if !p.isEmpty, !p.contains("\u{FFFD}") { return p }
        }
        return e.path
    }
    #endif

    // MARK: RAR / CBR

    static func unrar(_ url: URL, to dest: URL, report: (String, Double) -> Void) throws {
        #if canImport(Unrar)
        let archive = try Unrar.Archive(path: url.path)
        let entries = try archive.entries().filter {
            !$0.directory && (imageExtensions.contains(($0.fileName as NSString).pathExtension.lowercased())
                              || ($0.fileName as NSString).lastPathComponent.lowercased() == "comicinfo.xml")
        }
        guard !entries.isEmpty else { throw ImportError.noImages }
        for (i, entry) in entries.enumerated() {
            if entry.encrypted { throw ImportError.encrypted }
            guard let safe = safeRelative(entry.fileName.replacingOccurrences(of: "\\", with: "/")) else { continue }
            let to = dest.appendingPathComponent(safe)
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try archive.extract(entry).write(to: to)
            if i % 8 == 0 { report("解压 \(i + 1)/\(entries.count)", Double(i + 1) / Double(entries.count) * 0.9) }
        }
        #else
        try MYZDrive.unrar(url, to: dest, report: report)   // 1.23.250 没有 Unrar.swift：用系统 libarchive（ReadRar）
        #endif
    }

    /// 防止压缩包里的 ../ 路径写到书目录外面
    private static func safeRelative(_ path: String) -> String? {
        let parts = path.split(separator: "/").filter { !$0.isEmpty && $0 != "." }
        guard !parts.isEmpty, !parts.contains("..") else { return nil }
        return parts.joined(separator: "/")
    }

    // MARK: PDF：有目录就按一级目录分话

    static func pdfChapters(_ doc: PDFDocument) -> [Chapter] {
        let all = (0..<doc.pageCount).map { PageRef.pdf($0) }
        guard let root = doc.outlineRoot, root.numberOfChildren >= 2 else {
            return [Chapter(index: 0, title: "全卷", pages: all)]
        }
        var starts: [(String, Int)] = []
        for i in 0..<root.numberOfChildren {
            guard let c = root.child(at: i), let p = c.destination?.page else { continue }
            starts.append((c.label ?? "第\(i + 1)话", doc.index(for: p)))
        }
        starts.sort { $0.1 < $1.1 }
        guard starts.count >= 2 else { return [Chapter(index: 0, title: "全卷", pages: all)] }
        if starts[0].1 > 0 { starts.insert(("开篇", 0), at: 0) }
        return starts.enumerated().compactMap { (i, s) -> Chapter? in   // 1.23.250 编译修正：标明闭包类型
            let end = i + 1 < starts.count ? starts[i + 1].1 : doc.pageCount
            guard end > s.1 else { return nil }
            return Chapter(index: i, title: s.0, pages: (s.1..<end).map { PageRef.pdf($0) })
        }
        .enumerated().map { (i, c) -> Chapter in var c = c; c.index = i; return c }
    }

    // MARK: 封面与大小

    static func makeCover(for book: Book) {
        // 有叫 cover / folder 的图就用它，否则用第一页
        let all = book.chapters.flatMap(\.pages)
        let named = all.first {
            if case .image(let path) = $0 {
                let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
                return stem == "cover" || stem == "folder" || stem.hasPrefix("cover")
            }
            return false
        }
        guard let first = named ?? all.first,
              let img = PageItem(book: book.id, ref: first, pdf: book.pdfFile).load() else { return }
        saveCover(img, for: book.id)
    }

    /// 缩到 480 宽存成 cover.jpg
    static func saveCover(_ img: UIImage, for id: UUID) {
        let w: CGFloat = 480
        let size = CGSize(width: w, height: w * img.size.height / max(img.size.width, 1))
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let thumb = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        // 725 网盘漫画目录可能还没建，write 静默失败会让换封面白换；先建目录
        try? FileManager.default.createDirectory(at: Store.dir(id), withIntermediateDirectories: true)
        try? thumb.jpegData(compressionQuality: 0.82)?.write(to: Store.cover(id))
    }

    static func directorySize(_ url: URL) -> Int64 {
        let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let f = en?.nextObject() as? URL {
            total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}

// MARK: - EPUB（固定版式漫画 EPUB：按书脊顺序取每页的图片）

enum EPUB {
    struct Result {
        var title: String?; var images: [URL]; var rightToLeft: Bool?
        var author: String?; var summary: String?; var subjects: [String] = []; var cover: URL?
    }

    static func parse(_ root: URL) throws -> Result {
        let container = root.appendingPathComponent("META-INF/container.xml")
        guard let xml = try? String(contentsOf: container, encoding: .utf8),
              let opfPath = firstMatch(#"full-path\s*=\s*"([^"]+)""#, in: xml) else {
            throw ImportError.failed("EPUB 结构不完整")
        }
        let opfURL = root.appendingPathComponent(opfPath)
        guard let data = try? Data(contentsOf: opfURL) else { throw ImportError.failed("找不到 EPUB 的 OPF 文件") }
        let opf = OPFParser(); let p = XMLParser(data: data); p.shouldProcessNamespaces = true; p.delegate = opf; p.parse()
        let opfDir = opfURL.deletingLastPathComponent()

        var images: [URL] = []
        var seen = Set<String>()
        func add(_ u: URL) {
            let k = u.standardizedFileURL.path
            guard imageExtensions.contains(u.pathExtension.lowercased()), !seen.contains(k),
                  FileManager.default.fileExists(atPath: k) else { return }
            seen.insert(k); images.append(u.standardizedFileURL)
        }
        for idref in opf.spine {
            guard let item = opf.manifest[idref] else { continue }
            let url = opfDir.appendingPathComponent(item.href.removingPercentEncoding ?? item.href)
            if item.type.hasPrefix("image/") { add(url); continue }
            guard let html = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for src in allMatches(#"(?:src|xlink:href|href)\s*=\s*["']([^"'#]+\.(?:jpe?g|png|webp|gif|avif|heic|bmp))["']"#, in: html) {
                add(url.deletingLastPathComponent().appendingPathComponent(src.removingPercentEncoding ?? src))
            }
        }
        if images.isEmpty {   // 书脊里没引用：退回到清单里的图片
            for item in opf.order.compactMap({ opf.manifest[$0] }) where item.type.hasPrefix("image/") {
                add(opfDir.appendingPathComponent(item.href.removingPercentEncoding ?? item.href))
            }
        }
        // 封面：EPUB3 properties="cover-image"，或 EPUB2 <meta name="cover" content="id">
        let coverItem = opf.coverImageID.flatMap { opf.manifest[$0] } ?? opf.metaCoverID.flatMap { opf.manifest[$0] }
        let coverURL = coverItem.map { opfDir.appendingPathComponent($0.href.removingPercentEncoding ?? $0.href).standardizedFileURL }
        let summary = opf.desc.map(Metadata.stripHTML).flatMap { $0.isEmpty ? nil : $0 }
        return Result(title: opf.title, images: images, rightToLeft: opf.direction.map { $0 == "rtl" },
                      author: opf.creator, summary: summary, subjects: opf.subjects, cover: coverURL)
    }

    private static func firstMatch(_ pattern: String, in s: String) -> String? { allMatches(pattern, in: s).first }
    private static func allMatches(_ pattern: String, in s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap {
            Range($0.range(at: 1), in: s).map { String(s[$0]) }
        }
    }

    private final class OPFParser: NSObject, XMLParserDelegate {
        var manifest: [String: (href: String, type: String)] = [:]
        var order: [String] = []
        var spine: [String] = []
        var title: String?
        var direction: String?
        var creator: String?, desc: String?, subjects: [String] = []   // 1.23.250 编译修正：description 与 NSObject 冲突
        var coverImageID: String?, metaCoverID: String?
        private var field: String?, buffer = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes a: [String: String] = [:]) {
            switch name {
            case "item":
                if let id = a["id"], let href = a["href"] {
                    manifest[id] = (href, a["media-type"] ?? ""); order.append(id)
                    if (a["properties"] ?? "").contains("cover-image") { coverImageID = id }
                }
            case "itemref": if let id = a["idref"] { spine.append(id) }
            case "spine": direction = a["page-progression-direction"]
            case "meta": if a["name"] == "cover" { metaCoverID = a["content"] }
            case "title", "creator", "description", "subject": field = name; buffer = ""
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if field != nil { buffer += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard name == field else { return }
            field = nil
            let t = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            switch name {
            case "title": if title == nil { title = t }
            case "creator": if creator == nil { creator = t }
            case "description": if desc == nil { desc = t }
            case "subject": subjects.append(t)
            default: break
            }
        }
    }
}

// MARK: - 拖放（iPad 从「文件」拖进书架）

struct DroppedFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            let dir = Store.downloads.appendingPathComponent(UUID().uuidString, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let to = dir.appendingPathComponent(received.file.lastPathComponent)
                try FileManager.default.copyItem(at: received.file, to: to)
                return DroppedFile(url: to)
            } catch {
                try? FileManager.default.removeItem(at: dir)   // 881 拖放拷贝失败不留空目录
                throw error
            }
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

extension Int64 {
    var fileSizeText: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
