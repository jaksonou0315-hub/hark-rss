import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import ImageIO
import CryptoKit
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
    /// 940 内容哈希（源文件/文件夹清单 SHA256）：去重按内容，同名同大小不同内容照常导入；旧数据 nil
    var contentHash940: String? = nil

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
            // 940 降采样解码限长边：原 UIImage(contentsOfFile:) 全量解码，
            // 大扫描页（长边上万像素）一页几百 MB，邻页预建直接爆内存
            let url = dir.appendingPathComponent(rel)
            if let src = CGImageSourceCreateWithURL(url as CFURL,
                    [kCGImageSourceShouldCache: false] as CFDictionary) {
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2400,
                ]
                if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                    return UIImage(cgImage: cg)
                }
            }
            return UIImage(contentsOfFile: url.path)   // ImageIO 解不了的格式兜底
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
    var forceToken940: String? = nil   // 940 重复跳过提示：关掉提示即取消「再导一次=强制导入」
}

enum ShelfSort: String, CaseIterable, Identifiable {
    case recent = "最近阅读", added = "导入时间", title = "名称"
    var id: String { rawValue }
}

/// 941 存档代次（锁保护）：后台写队列可直接复检，不再 main.sync——
/// flush 要进同一串行队列 sync 等待，后台任务若再 main.sync 会与主线程互等死锁
private final class MYZSaveGen941: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    func isCurrent(_ gen: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return gen == value }
}

@MainActor @Observable
final class Library {
    var books: [Book] = []
    var jobs: [ImportJob] = []
    // 933 自动补全进度/结果：离页也能在阅读频道看到（频道层观察）
    var autoMatchBusy933: Set<UUID> = []
    var autoMatchResult933: String? = nil
    var autoMatchSeq933 = 0
    var autoMatchDone933 = 0
    var autoMatchMiss933 = 0

    // 881 导入队列与去重：同时最多 2 个在跑，其余排队；in-flight 键防并发重复；
    // 失败键持久化，共享文件夹自动扫描不再回前台反复重试同一坏文件报错
    // （手动重新导入仍可重试，成功后清除记录）。
    private var activeImports881 = 0
    private var importQueue881: [QueuedImport881] = []
    private var inFlightKeys881: Set<String> = []
    private var failedKeys881: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "myz.importFailed881") ?? [])
    // 940 library.json 损坏：备份+抢救+明说；备份失败暂停写，绝不覆盖原件/清零
    var corruptNotice940: String? = nil
    private var saveBlocked940 = false
    private let saveGen940 = MYZSaveGen941()   // 941 锁保护代次（后台复检不占主线程）
    private var saveDirty940 = false
    private static let saveQueue940 = DispatchQueue(label: "myz.library.save940", qos: .utility)
    /// 940 重复内容强制导入令牌：hash → 跳过时刻；此后再导同一内容 = 强制再导一份，关提示取消
    private var forceTokens940: [String: Date] = [:]
    /// 940 共享夹里已确认重复的文件键：刷新不反复处理、更不误触发强制导入（强制走重新选文件导入）
    private var dupKeys940: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "myz.dupKeys940") ?? [])
    private var refreshing940 = false

    private struct QueuedImport881: Sendable {
        let jobID: UUID
        let name: String
        let fileName: String
        let key: String?
        let cleanupOnFailure: Bool
        let work: @Sendable (@escaping @Sendable (String, Double) -> Void) async throws -> Book
        let cleanup: @Sendable () -> Void
        let queuedAt940: Date
        let retryHint940: String?
        let onFinish933: @MainActor @Sendable (String?) -> Void   // 933 nil=成功，其余=失败/跳过原因（WebDAV 行解锁重试）
    }

    /// 去重键：文件 = 文件名小写|字节数（与 sourceKey875 同口径）；文件夹只按名（内容大小要遍历，入库后再按 sourceKey875 精确去重）
    nonisolated static func importKey881(_ url: URL) -> String {
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return "folder|" + url.lastPathComponent.lowercased() + "|" + url.deletingLastPathComponent().path
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        // 940 失败/在途键带父目录：同名同大小不同内容（不同位置）互不误伤；内容去重另按哈希
        return url.lastPathComponent.lowercased() + "|" + String(size) + "|" + url.deletingLastPathComponent().path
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

    /// 940 明说一条不自动消失的提示（损坏/删除失败/映射缺失等），用户点 × 关
    func notice940(_ name: String, _ message: String) {
        guard !jobs.contains(where: { $0.error == message }) else { return }
        var job = ImportJob(name: name, status: message, fraction: 1)
        job.error = message
        jobs.append(job)
    }

    init() {
        // 940 文件在但解不出 = 损坏：时间戳备份原件+逐本抢救+明说，不再静默当空库被下一次 save 覆盖
        if let data = try? Data(contentsOf: Store.index) {
            if let list = try? JSONDecoder().decode([Book].self, from: data) {
                books = list
            } else {
                let dec = JSONDecoder()
                let arr = (try? JSONSerialization.jsonObject(with: data)) as? [Any] ?? []
                books = arr.compactMap { v in
                    (try? JSONSerialization.data(withJSONObject: v)).flatMap { try? dec.decode(Book.self, from: $0) }
                }
                do {
                    let bak = try YUECorruptBackup937.backup(Store.index)
                    corruptNotice940 = "漫画书库文件损坏，已备份原件（\(bak?.lastPathComponent ?? "备份")），抢救回 \(books.count) 本。备份不会自动删除。"
                } catch {
                    saveBlocked940 = true
                    corruptNotice940 = "漫画书库文件损坏且备份失败（\(error.localizedDescription)），已暂停写入以免覆盖原件，抢救回 \(books.count) 本；改动暂只在本机内存，重启前请勿删 App。"
                }
            }
            let missing940 = books.filter { !FileManager.default.fileExists(atPath: Store.dir($0.id).path) }
            if !missing940.isEmpty {
                books.removeAll { b in missing940.contains { $0.id == b.id } }
                let m = "有 \(missing940.count) 本本机漫画的文件夹不见了，已从书库移除记录：\(missing940.prefix(3).map(\.title).joined(separator: "、"))"
                corruptNotice940 = corruptNotice940.map { $0 + " " + m } ?? m
            }
            if let n = corruptNotice940 { notice940("书库文件", n) }
        } else if FileManager.default.fileExists(atPath: Store.index.path) {
            saveBlocked940 = true
            corruptNotice940 = "漫画书库文件读不出来，已暂停写入以免覆盖原件，请重启 App 再试。"
            notice940("书库文件", corruptNotice940!)
        }
        // 940 进后台/终止前刷盘，防抖/队列里的存档不丢
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.willTerminateNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushSave940() }
            }
        }
    }

    /// 940 有序串行写+代号：旧快照不覆盖新快照（删掉的书不复活）；写失败明说并记脏，下次 save/刷盘重试
    func save() {
        if saveBlocked940 {
            // 备份此前失败：每次存档先重试备份，成功才恢复写入
            do { _ = try YUECorruptBackup937.backup(Store.index); saveBlocked940 = false }
            catch { saveDirty940 = true; return }
        }
        let list = books.filter { !MYZBridge.isBridged($0.id) }   // 1.23.250 网盘漫画不写进 library.json
        let gen = saveGen940.next()
        let genBox941 = saveGen940
        saveDirty940 = true
        Self.saveQueue940.async { [weak self] in
            // 941 写前复检代次（锁读，不 main.sync）：排队中的旧快照直接作废
            guard genBox941.isCurrent(gen) else { return }
            do {
                let data = try JSONEncoder().encode(list)
                try data.write(to: Store.index, options: .atomic)
                DispatchQueue.main.async { MainActor.assumeIsolated { if genBox941.isCurrent(gen) { self?.saveDirty940 = false } } }
            } catch {
                // 941 已被更新的存档取代时不报旧失败（新存档失败会自己报）
                guard genBox941.isCurrent(gen) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    self?.notice940("书库保存", "书库保存失败（\(error.localizedDescription)），改动还没落盘，下次操作或进后台时会重试。")
                } }
            }
        }
    }

    func flushSave940() {
        guard saveDirty940 || saveBlocked940 else { return }
        if saveBlocked940 {
            do { _ = try YUECorruptBackup937.backup(Store.index); saveBlocked940 = false }
            catch { return }
        }
        // 941 进同一串行队列并等待：已在写的旧快照先写完、排队的旧快照复检作废，
        // 最新快照最后落盘——旧快照绝不覆盖新（此前主线程直写会与后台旧写竞态）
        let gen = saveGen940.next()
        let genBox941 = saveGen940
        let list = books.filter { !MYZBridge.isBridged($0.id) }
        var failure941: Error?
        Self.saveQueue940.sync {
            guard genBox941.isCurrent(gen) else { return }
            do { try JSONEncoder().encode(list).write(to: Store.index, options: .atomic) }
            catch { failure941 = error }
        }
        if let failure941 {
            notice940("书库保存", "书库保存失败（\(failure941.localizedDescription)），改动还没落盘。")
        } else if genBox941.isCurrent(gen) {
            saveDirty940 = false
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
        let before = b.chapters.prefix(min(max(p.chapter, 0), b.chapters.count)).reduce(0) { $0 + $1.pages.count }
        return min(before + max(p.page, 0) + 1, b.pageCount)
    }
    func fraction(_ b: Book) -> Double { b.pageCount == 0 ? 0 : Double(readPages(b)) / Double(b.pageCount) }
    var lastRead: Book? { books.filter { $0.lastReadAt != nil }.max { $0.lastReadAt! < $1.lastReadAt! } }

    func progressText(_ b: Book) -> String? {
        guard let p = b.progress else { return nil }
        // 940 页码钳制：网盘占位 1 页不报「第51/1页」（只报真页码），真页数已知钳到总页数
        let ch = b.chapters[safe: p.chapter]
        let placeholder = ch.map { c -> Bool in
            guard let first = c.pages.first, case .image(let rel) = first,
                  rel.hasPrefix(MYZDrive.prefix), let t = MYZDrive.parse(rel) else { return false }
            return MYZDrive.resolved(t.h) == nil && c.pages.count <= 1
        } ?? false
        if b.isSingleChapter {
            return placeholder ? "第\(max(p.page, 0) + 1)页"
                               : "第\(min(max(p.page, 0) + 1, max(b.pageCount, 1)))页 / \(b.pageCount)页"
        }
        let pageText = placeholder ? max(p.page, 0) + 1
                                   : min(max(p.page, 0) + 1, max(ch?.pages.count ?? 1, 1))
        return "\(ch?.title ?? "第\(max(p.chapter, 0) + 1)话")·第\(pageText)页"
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
        // 940 页码钳制落盘：话/页越界钳回真范围（不存第51/1页）；
        // 网盘占位 1 页（页数未知）保留真页码，不把继续阅读进度冲成第 1 页。
        // 0 话不存进度
        guard let b = books.first(where: { $0.id == id }), !b.chapters.isEmpty else { return }
        let c = min(max(chapter, 0), b.chapters.count - 1)
        let ch = b.chapters[c]
        let placeholder: Bool = {
            guard let first = ch.pages.first, case .image(let rel) = first,
                  rel.hasPrefix(MYZDrive.prefix), let t = MYZDrive.parse(rel) else { return false }
            return MYZDrive.resolved(t.h) == nil && ch.pages.count <= 1
        }()
        let p = placeholder ? max(page, 0) : min(max(page, 0), max(ch.pages.count - 1, 0))
        update(id) { $0.progress = .init(chapter: c, page: p); $0.lastReadAt = Date() }
        MYZBridge.didSetProgress(id, chapter: c, page: p)   // 1.23.250 网盘漫画进度写进阅读进度库
    }
    func clearProgress() {
        for i in books.indices { books[i].progress = nil; books[i].lastReadAt = nil }
        save()
        MYZBridge.didClearProgress(books)
    }
    /// 940 删本机书目录，失败明说（不再静默留孤儿占空间）
    private func removeDir940(_ b: Book, _ what: String) {
        let dir = Store.dir(b.id)
        Task.detached(priority: .utility) { [weak self] in
            guard FileManager.default.fileExists(atPath: dir.path) else { return }
            do { try FileManager.default.removeItem(at: dir) }
            catch {
                await MainActor.run { self?.notice940(b.title, "\(what)时本机文件夹没删掉（\(error.localizedDescription)），还占着空间，可重启 App 后再删一次。") }
            }
        }
    }

    /// 941 删书清相关重复/失败键：共享文件夹里同文件不再被 dupKeys 卡死，刷新能重新导入
    /// （此前删掉书库里那本后，共享夹文件因 dupKeys 持久化永远被跳过、刷不回来）
    private func clearDupKeys941(for b: Book) {
        guard let sk = b.sourceKey875?.lowercased(), !dupKeys940.isEmpty || !failedKeys881.isEmpty else { return }
        // sourceKey875：文件「名|字节」/文件夹「名|总字节」/散图「images|张数|总字节|首图名」
        // dup/failed 键：文件「名小写|字节|父目录」/文件夹「folder|名小写|父目录」/散图同 sourceKey+「|父目录」
        func matches941(_ key: String) -> Bool {
            if key == sk || key.hasPrefix(sk + "|") { return true }
            if key.hasPrefix("folder|") {
                let name = sk.split(separator: "|").first.map(String.init) ?? sk
                return key.hasPrefix("folder|" + name + "|")
            }
            return false
        }
        let dupBefore941 = dupKeys940.count, failedBefore941 = failedKeys881.count
        dupKeys940 = dupKeys940.filter { !matches941($0) }
        failedKeys881 = failedKeys881.filter { !matches941($0) }
        if dupKeys940.count != dupBefore941 {
            UserDefaults.standard.set(Array(dupKeys940), forKey: "myz.dupKeys940")
        }
        if failedKeys881.count != failedBefore941 { persistFailed881() }
    }

    func delete(_ b: Book) {
        clearDupKeys941(for: b)   // 941 删书解共享夹同文件卡死
        if MYZBridge.isBridged(b.id) { MYZBridge.delete(b); books.removeAll { $0.id == b.id }; return }   // 1.23.250 网盘漫画：移出书库，不删网盘文件
        books.removeAll { $0.id == b.id }
        save()
        removeDir940(b, "删除")
    }

    /// 1.23.439 删除分两种之一：只在漫画页面移除，源文件保留。
    /// 网盘漫画记进隐藏表（同步不再加回，阅读库和网盘文件都不动）；
    /// 940 本机导入的：源文件不在 App 里（导入时已复制），移除时把 App 内副本一并清掉不留孤儿，明说口径。
    func removeOnly(_ b: Book) {
        clearDupKeys941(for: b)   // 941 只移除也解共享夹同文件卡死（刷新可再导回）
        if MYZBridge.isBridged(b.id) { MYZBridge.hide(b) }
        else { removeDir940(b, "只移除") }
        books.removeAll { $0.id == b.id }
        save()
    }

    /// 1.23.439 删除分两种之二：从源文件删除。
    /// 网盘漫画走 ReadDeleteCenter（网盘上也删，确认弹窗挂在漫画主页）；
    /// 940 本机导入的只能删 App 内副本，原文件（「文件」/共享文件夹里那份）App 动不了，明说不假装删源。
    func deleteSource(_ b: Book) {
        if MYZBridge.isBridged(b.id) { MYZBridge.deleteSource(b); return }
        delete(b)
        notice940(b.title, "已删掉 App 内的副本和阅读进度；原文件不在 App 里，没有被删除，如需删原文件请到「文件」App 里删。")
    }

    // MARK: 导入

    /// 从「文件」、分享、拖放、共享文件夹导入。多选的散图合成一本。
    /// 881 auto=true 为共享文件夹自动扫描：失败过的坏文件静默跳过，不反复报错；
    /// 已入库/正在导入的同名同大小文件跳过并报结果，不重复入库。
    func importItems(_ urls: [URL], source: String, deleteSource: Bool = false, auto881: Bool = false) {
        let images = urls.filter { BookFormat.detect($0) == .images }
        let others = urls.filter { BookFormat.detect($0) != .images }
        // 940 内容哈希去重快照（后台哈希后比对）：同名同大小不同内容照常导入，不再按名字+大小误跳
        let existingHashes940 = Set(books.compactMap(\.contentHash940))
        let tokens940 = forceTokens940
        let hint940: String? = source == "共享文件夹" ? "文件保留在共享文件夹里，点「刷新书库」可重试。" : nil
        for url in others {
            let key = Self.importKey881(url)
            let name = url.deletingPathExtension().lastPathComponent
            if auto881, failedKeys881.contains(key) { continue }
            if inFlightKeys881.contains(key) {
                reportSkip881(name: name, message: "正在导入，跳过重复：\(url.lastPathComponent)")
                if deleteSource, url.path.hasPrefix(Store.downloads.path) {
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                }
                continue
            }
            let queuedAt940 = Date()
            run(name: name, fileName: url.lastPathComponent, key: key,
                cleanupOnFailure: url.path.hasPrefix(Store.downloads.path),
                queuedAt940: queuedAt940, retryHint940: hint940) { report in
                let hash940 = try Importer.contentHash940(url)
                try Self.dupCheck940(hash940, existing: existingHashes940, tokens: tokens940, queuedAt: queuedAt940)
                return try Importer.make(from: url, source: source, hash940: hash940, report: report)
            } cleanup: {
                // 成功才删源（拖放副本连 uuid 临时目录；共享文件夹删文件本身）。
                // 940 失败/重复跳过不走这里：共享文件夹唯一副本保留，可重试/可强制导入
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
                + "|" + (sorted.first?.deletingLastPathComponent().path ?? "")
            let title = images.count == 1 ? images[0].deletingPathExtension().lastPathComponent
                                          : "图片 \(Date().formatted(date: .numeric, time: .shortened))"
            if auto881, failedKeys881.contains(key) {
                // 自动扫描的散图失败过：静默跳过，不反复报错（手动刷新重试）
            } else if inFlightKeys881.contains(key) {
                reportSkip881(name: title, message: "正在导入，跳过重复：\(sorted.first?.lastPathComponent ?? title)")
                if deleteSource { images.filter { $0.path.hasPrefix(Store.downloads.path) }
                    .forEach { try? FileManager.default.removeItem(at: $0.deletingLastPathComponent()) } }
            } else {
                let queuedAt940 = Date()
                run(name: title, fileName: sorted.first?.lastPathComponent ?? title, key: key,
                    cleanupOnFailure: images.allSatisfy { $0.path.hasPrefix(Store.downloads.path) },
                    queuedAt940: queuedAt940, retryHint940: hint940) { report in
                    let hash940 = try Importer.imagesHash940(sorted)
                    try Self.dupCheck940(hash940, existing: existingHashes940, tokens: tokens940, queuedAt: queuedAt940)
                    return try Importer.makeFromImages(images, title: title, source: source, hash940: hash940, report: report)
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

    /// 940 已有同内容且不是「跳过提示后再次导入」→ 抛重复（提示里给强制导入出口）
    nonisolated static func dupCheck940(_ hash: String, existing: Set<String>, tokens: [String: Date], queuedAt: Date) throws {
        guard existing.contains(hash) else { return }
        if let t = tokens[hash], queuedAt > t { return }   // 提示之后再导 = 强制导入
        throw ImportError.duplicate940(hash)
    }

    /// WebDAV：单个文件
    func importRemoteFile(_ item: DAVItem, client: DAVClient,
                          onFinish933: @escaping @MainActor @Sendable (String?) -> Void = { _ in }) {
        let key = "dav|" + item.url.absoluteString   // 940 在途键按 URL；内容去重下载后按哈希，同名同大小不同内容照常
        if inFlightKeys881.contains(key) {
            reportSkip881(name: (item.name as NSString).deletingPathExtension,
                          message: "正在导入，跳过重复：\(item.name)")
            onFinish933("正在导入，跳过重复")
            return
        }
        run(name: (item.name as NSString).deletingPathExtension, fileName: item.name, key: key,
            onFinish933: onFinish933) { report in
            report("下载中…", 0)
            let local = try await client.download(item.url, named: item.name) { report("下载中 \(Int($0 * 100))%", $0 * 0.6) }
            defer { try? FileManager.default.removeItem(at: local) }
            return try Importer.make(from: local, source: "WebDAV") { s, f in report(s, 0.6 + f * 0.4) }
        }
    }

    /// WebDAV：整个文件夹（里面的图片，子文件夹作为分话）
    func importRemoteFolder(_ item: DAVItem, client: DAVClient,
                            onFinish933: @escaping @MainActor @Sendable (String?) -> Void = { _ in }) {
        let key = "davfolder|" + item.url.absoluteString
        if inFlightKeys881.contains(key) {
            reportSkip881(name: item.name, message: "正在导入，跳过重复：\(item.name)")
            onFinish933("正在导入，跳过重复")
            return
        }
        run(name: item.name, fileName: item.name, key: key, onFinish933: onFinish933) { report in
            let local = Store.downloads.appendingPathComponent(UUID().uuidString, isDirectory: true)
                .appendingPathComponent(item.name, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: local.deletingLastPathComponent()) }
            try await client.downloadImages(in: item.url, to: local) { done, total in
                report("下载中 \(done)/\(total)", total == 0 ? 0 : Double(done) / Double(total) * 0.8)
            }
            return try Importer.make(from: local, source: "WebDAV") { s, f in report(s, 0.8 + f * 0.2) }
        }
    }

    /// 940 刷新书库真刷新：共享文件夹 + 文件夹源/网盘漫画文件夹全扫。
    /// auto940=true 是进频道/回前台的自动扫（只扫共享夹、失败过的不重试、不吵）；
    /// 手动点「刷新书库」走默认：失败文件重试、无新文件也明说、源扫描结果汇总。
    func scanDocuments(auto940: Bool = false) {
        let docs = MYZBridge.sharedFolder
        let failed = failedKeys881, inFlight = inFlightKeys881, dupKeys = dupKeys940
        // 941 刷新校验快照：dupKeys 里的文件内容是否仍在书库（删书后键可能残留）
        let existingHashes941 = Set(books.compactMap(\.contentHash940))
        let existingSourceKeys941 = Set(books.compactMap { $0.sourceKey875?.lowercased() })
        Task.detached(priority: .utility) { [weak self] in
            // 940 扫盘在后台，不占主线程
            var scanError940: String? = nil
            var items: [URL] = []
            do {
                items = try FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: [.isDirectoryKey],
                                                                    options: [.skipsHiddenFiles])
            } catch { scanError940 = error.localizedDescription }
            let inbox = items.filter { $0.lastPathComponent == "Inbox" }
                .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            let candidates = (items.filter { $0.lastPathComponent != "Inbox" } + inbox).filter { BookFormat.detect($0) != nil }
            // 941 手动刷新校验 dupKeys：内容已不在书库（删书/其他路径移除后键残留）→ 解卡死重新导入；
            // 自动扫不哈希校验（省电，删书时已清键，手动刷新兜底）。先按 sourceKey875 廉价对（旧书无哈希也认），对不上再哈希比内容
            var stillDupCount941 = 0
            var staleDupKeys941: [String] = []
            for url in candidates where dupKeys.contains(Library.importKey881(url)) {
                if auto940 { stillDupCount941 += 1; continue }
                let isDir941 = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                let sk941 = (url.lastPathComponent + "|" + String(isDir941
                    ? Importer.directorySize(url)
                    : Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))).lowercased()
                if existingSourceKeys941.contains(sk941) { stillDupCount941 += 1; continue }
                if let h941 = try? Importer.contentHash940(url), existingHashes941.contains(h941) {
                    stillDupCount941 += 1; continue
                }
                staleDupKeys941.append(Library.importKey881(url))
            }
            let dupCount940 = stillDupCount941
            let staleKeys941 = staleDupKeys941
            let staleSet941 = Set(staleKeys941)
            let fresh = candidates.filter {
                let k = Library.importKey881($0)
                return !inFlight.contains(k) && (!dupKeys.contains(k) || staleSet941.contains(k))
                    && (auto940 ? !failed.contains(k) : true)   // 手动刷新重试失败文件；重复文件不误触发强制导入
            }
            let retrying940 = fresh.filter { let k = Library.importKey881($0); return failed.contains(k) && !staleSet941.contains(k) }.count
            await MainActor.run {
                guard let self else { return }
                if !staleKeys941.isEmpty {
                    // 941 过期重复键清掉并持久化（连失败键一起），同文件这次刷新就导回来
                    self.dupKeys940.subtract(staleKeys941)
                    UserDefaults.standard.set(Array(self.dupKeys940), forKey: "myz.dupKeys940")
                    self.failedKeys881.subtract(staleKeys941)
                    self.persistFailed881()
                }
                if let scanError940, !auto940 {
                    self.notice940("刷新书库", "共享文件夹读不到（\(scanError940)），点「刷新书库」可重试。")
                }
                if !auto940, dupCount940 > 0 {
                    self.reportSkip881(name: "刷新书库",
                                       message: "共享文件夹有 \(dupCount940) 个文件已在书库（内容相同）已跳过；如需再导一份，从「文件」重新导入同一文件即强制导入。")
                }
                if !fresh.isEmpty {
                    self.importItems(fresh, source: "共享文件夹", deleteSource: true, auto881: auto940)
                    if !auto940, retrying940 > 0 {
                        self.reportSkip881(name: "刷新书库", message: "正在重试共享文件夹里上次失败的 \(retrying940) 个文件…")
                    }
                }
                if !auto940 { self.refreshSources940(sharedCount: fresh.count, sharedError: scanError940 != nil) }
            }
        }
    }

    /// 940 手动刷新：文件夹源/网盘的漫画文件夹逐个真扫并等结果汇总（失败在扫描详情可重试）
    private func refreshSources940(sharedCount: Int, sharedError: Bool) {
        guard !refreshing940 else {
            reportSkip881(name: "刷新书库", message: "正在刷新书库，等这一轮扫完…")
            return
        }
        refreshing940 = true
        MYZBridge.resync()
        let folders = ReadingStore.shared.folders.filter { $0.kind == .comic }
        let job = ImportJob(name: "刷新书库", status: folders.isEmpty ? "正在扫共享文件夹…" : "正在扫 \(folders.count) 个漫画文件夹源…")
        jobs.append(job)
        let jobID = job.id
        Task { @MainActor [weak self] in
            var msgs: [String] = []
            for f in folders {
                msgs.append(await ReadingStore.shared.enqueueAndWait933(f))
            }
            guard let self else { return }
            self.refreshing940 = false
            MYZBridge.resync()
            let failedMsgs = msgs.filter { $0.contains("失败") }
            let partialMsgs = msgs.filter { $0.contains("部分") }
            var summary: String
            if folders.isEmpty && sharedCount == 0 && !sharedError {
                summary = "刷新完成：共享文件夹没有新文件，也没有漫画文件夹源可扫（在文件源里把漫画文件夹加入阅读后，这里会一起扫）。"
            } else if folders.isEmpty {
                summary = "刷新完成：共享文件夹发现 \(sharedCount) 个文件正在导入；没有漫画文件夹源可扫。"
            } else {
                summary = "刷新完成：扫了 \(folders.count) 个漫画文件夹源"
                    + (sharedCount > 0 ? "，共享文件夹发现 \(sharedCount) 个文件正在导入" : "，共享文件夹没有新文件") + "。"
                if !partialMsgs.isEmpty { summary += " \(partialMsgs.count) 个没完全读到，已保留原有的书。" }
                if !failedMsgs.isEmpty { summary += " \(failedMsgs.count) 个扫描失败：\(failedMsgs.first ?? "")（在扫描详情里可重试）" }
            }
            if let i = self.jobs.firstIndex(where: { $0.id == jobID }) {
                if failedMsgs.isEmpty { self.jobs[i].status = summary; self.jobs[i].fraction = 1 }
                else { self.jobs[i].error = summary }
            }
            if failedMsgs.isEmpty {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    self?.jobs.removeAll { $0.id == jobID }
                }
            }
        }
    }

    func dismissJob(_ job: ImportJob) {
        if let t = job.forceToken940 { forceTokens940[t] = nil }   // 940 关掉重复提示 = 取消强制导入
        jobs.removeAll { $0.id == job.id }
    }

    private func run(name: String, fileName: String? = nil, key: String? = nil,
                     cleanupOnFailure: Bool = false,
                     queuedAt940: Date = Date(), retryHint940: String? = nil,
                     onFinish933: @escaping @MainActor @Sendable (String?) -> Void = { _ in },
                     _ work: @escaping @Sendable (@escaping @Sendable (String, Double) -> Void) async throws -> Book,
                     cleanup: @escaping @Sendable () -> Void = {}) {
        let job = ImportJob(name: name, status: activeImports881 >= 2 ? "排队中…" : "准备中…")
        jobs.append(job)
        if let key { inFlightKeys881.insert(key) }
        // 941 实参顺序须与 QueuedImport881 成员声明一致（onFinish933 在 queuedAt940/retryHint940 之后）
        importQueue881.append(QueuedImport881(jobID: job.id, name: name, fileName: fileName ?? name,
                                              key: key, cleanupOnFailure: cleanupOnFailure,
                                              work: work, cleanup: cleanup,
                                              queuedAt940: queuedAt940, retryHint940: retryHint940,
                                              onFinish933: onFinish933))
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

    /// 940 重复内容跳过：提示不自动消失，给强制导入出口；源文件不删（共享夹唯一副本保留）
    private func reportDuplicate940(_ q: QueuedImport881, hash: String) {
        forceTokens940[hash] = Date()
        if let key = q.key {
            failedKeys881.insert(key); persistFailed881()
            dupKeys940.insert(key)
            UserDefaults.standard.set(Array(dupKeys940), forKey: "myz.dupKeys940")
        }
        let msg = "已在书库（内容相同）跳过：\(q.fileName)。再导同一文件=强制导入，点×取消。"
        if let i = jobs.firstIndex(where: { $0.id == q.jobID }) {
            jobs[i].error = msg
            jobs[i].forceToken940 = hash
            jobs[i].fraction = 1
        }
        q.onFinish933(msg)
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
                    // 940 入库前按内容哈希去重（WebDAV/并发在此对齐）；提示后再导 = 强制导入放行
                    if let hash = book.contentHash940,
                       self.books.contains(where: { $0.contentHash940 == hash }) {
                        if let t = self.forceTokens940[hash], q.queuedAt940 > t {
                            self.forceTokens940[hash] = nil
                        } else {
                            Task.detached { try? FileManager.default.removeItem(at: Store.dir(book.id)) }
                            if q.cleanupOnFailure { q.cleanup() }   // 只清临时副本，共享夹源文件保留
                            self.reportDuplicate940(q, hash: hash)
                            return
                        }
                    }
                    q.cleanup()
                    if let key = q.key {
                        self.failedKeys881.remove(key); self.persistFailed881()
                        if self.dupKeys940.remove(key) != nil {
                            UserDefaults.standard.set(Array(self.dupKeys940), forKey: "myz.dupKeys940")
                        }
                    }
                    self.books.insert(book, at: 0)
                    self.save()
                    if book.summary == nil || book.author == nil || book.tags == nil || book.score == nil,
                       UserDefaults.standard.object(forKey: "autoMatch") as? Bool ?? true {
                        Task { await self.autoMatch(book.id) }
                    }
                    if let i = self.jobs.firstIndex(where: { $0.id == id }) {
                        self.jobs[i].status = "导入成功：\(book.title)"
                        self.jobs[i].fraction = 1
                    }
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        self?.jobs.removeAll { $0.id == id }
                    }
                    q.onFinish933(nil)
                }
            } catch ImportError.duplicate940(let hash) {
                if q.cleanupOnFailure { q.cleanup() }
                await MainActor.run {
                    guard let self else { return }
                    self.finishImport881(q)
                    self.reportDuplicate940(q, hash: hash)
                }
            } catch {
                // 881 拖放失败副本清理（临时目录拷贝）；共享文件夹原文件失败保留，不删用户文件
                if q.cleanupOnFailure { q.cleanup() }
                await MainActor.run {
                    guard let self else { return }
                    self.finishImport881(q)
                    if let key = q.key { self.failedKeys881.insert(key); self.persistFailed881() }
                    let msg = error.localizedDescription + (q.retryHint940.map { " \($0)" } ?? "")
                    q.onFinish933(msg)
                    guard let i = self.jobs.firstIndex(where: { $0.id == id }) else { return }
                    self.jobs[i].error = "\(q.fileName)：\(msg)"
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
    case unsupported(String), noImages, needsPackage(String), encrypted, failed(String), duplicate940(String)
    var errorDescription: String? {
        switch self {
        case .unsupported(let e): return "不支持的格式：\(e.isEmpty ? "未知" : e)"
        case .noImages: return "里面没有找到图片"
        case .needsPackage(let p): return "需要先在工程里加入 \(p) 包"
        case .encrypted: return "压缩包有密码，暂不支持"
        case .failed(let m): return m
        case .duplicate940: return "已在书库（内容相同），跳过重复"
        }
    }
}

enum Importer {
    static var fileTypes: [UTType] {
        [.zip, .pdf, .epub, .image, .archive]
            + ["cbz", "cbr", "rar"].compactMap { UTType(filenameExtension: $0) }
    }

    // 940 解压上限防 zip/rar bomb：条目数、单条、总量（stored 条目同样计，不绕过）
    static let maxEntries940 = 20_000
    static let maxEntryBytes940: Int64 = 256 * 1024 * 1024
    static let maxTotalBytes940: Int64 = 2 * 1024 * 1024 * 1024

    static func checkCaps940(count: Int, sizes: [Int64], what: String) throws {
        guard count <= maxEntries940 else {
            throw ImportError.failed("\(what)条目太多（\(count) 个，上限 \(maxEntries940)），未导入")
        }
        var total: Int64 = 0
        for n in sizes {
            guard n <= maxEntryBytes940 else {
                throw ImportError.failed("\(what)里有单个文件过大（\(n / 1024 / 1024) MB，上限 256 MB），未导入")
            }
            total += max(0, n)
            guard total <= maxTotalBytes940 else {
                throw ImportError.failed("\(what)解压后总量超过 2 GB，未导入（防解压炸弹）")
            }
        }
    }

    /// 940 内容哈希：文件流式 SHA256；文件夹按相对路径+大小+内容清单哈希
    static func contentHash940(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var hasher = SHA256()
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let base = url.standardizedFileURL.path + "/"
            let files = ((FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                         options: [.skipsHiddenFiles])?.allObjects as? [URL]) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            guard files.count <= maxEntries940 else {
                throw ImportError.failed("文件夹文件太多（\(files.count) 个，上限 \(maxEntries940)），未导入")
            }
            for f in files {
                let rel = f.standardizedFileURL.path.replacingOccurrences(of: base, with: "")
                hasher.update(data: Data((rel + "\n").utf8))
                try hashFile940(f, into: &hasher)
            }
        } else {
            try hashFile940(url, into: &hasher)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func imagesHash940(_ urls: [URL]) throws -> String {
        var hasher = SHA256()
        for u in urls.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            hasher.update(data: Data((u.lastPathComponent + "\n").utf8))
            try hashFile940(u, into: &hasher)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func hashFile940(_ url: URL, into hasher: inout SHA256) throws {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        while true {
            let d = fh.readData(ofLength: 1024 * 1024)
            if d.isEmpty { break }
            hasher.update(data: d)
        }
    }

    static func make(from url: URL, source: String, hash940: String? = nil, report: @escaping (String, Double) -> Void) throws -> Book {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let format = BookFormat.detect(url) else { throw ImportError.unsupported(url.pathExtension) }
        if format == .images {
            return try makeFromImages([url], title: url.deletingPathExtension().lastPathComponent, source: source, hash940: hash940, report: report)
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
                // 940 EPUB 引用的图片缺失/解压失败：明说未导入，不做缺页假完整
                guard parsed.missing940 == 0 else {
                    throw ImportError.failed("EPUB 有 \(parsed.missing940) 张图片缺失或解压失败，未导入（避免缺页）")
                }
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
                let pdfSize940 = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                guard pdfSize940 <= Self.maxTotalBytes940 else {
                    throw ImportError.failed("PDF 文件过大（超过 2 GB），未导入")
                }
                report("复制中…", 0.3)
                let file = "book.pdf"
                try FileManager.default.copyItem(at: url, to: dir.appendingPathComponent(file))
                guard let doc = PDFDocument(url: dir.appendingPathComponent(file)), doc.pageCount > 0 else {
                    throw ImportError.failed("PDF 打不开（可能有密码）")
                }
                guard doc.pageCount <= maxEntries940 else {
                    throw ImportError.failed("PDF 页数太多（\(doc.pageCount) 页，上限 \(maxEntries940)），未导入")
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
            book.contentHash940 = hash940 ?? (try? contentHash940(url))
            report("生成封面…", 0.95)
            if let epubCover, let img = UIImage(data: epubCover) { saveCover(img, for: id) } else { makeCover(for: book) }
            book.bytes = directorySize(dir)
            return book
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    static func makeFromImages(_ urls: [URL], title: String, source: String, hash940: String? = nil, report: @escaping (String, Double) -> Void) throws -> Book {
        let id = UUID()
        let dir = Store.dir(id)
        let pagesDir = dir.appendingPathComponent("p", isDirectory: true)
        try FileManager.default.createDirectory(at: pagesDir, withIntermediateDirectories: true)
        let sorted = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        try checkCaps940(count: sorted.count,
                         sizes: sorted.map { Int64((try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) },
                         what: "图片")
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
        book.contentHash940 = hash940 ?? (try? imagesHash940(sorted))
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
        try checkCaps940(count: files.count,
                         sizes: files.map { Int64((try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) },
                         what: "文件夹")
        let srcPath = src.standardizedFileURL.path + "/"
        for (i, f) in files.enumerated() {
            // 940 符号链接指向文件夹外：不跟随复制外部文件，明说跳过计数
            guard f.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(src.resolvingSymlinksInPath().standardizedFileURL.path + "/") else {
                throw ImportError.failed("文件夹里有指向外部的链接（\(f.lastPathComponent)），未导入")
            }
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
        // 940 上限按解压后大小计，stored 条目不绕过
        try checkCaps940(count: entries.count, sizes: entries.map { Int64($0.uncompressedSize) }, what: "压缩包")
        var seen940 = Set<String>()
        var unsafe940 = 0
        for (i, entry) in entries.enumerated() {
            let path = decodedPath(entry)
            guard let safe = safeRelative(path), !safe.hasPrefix("__MACOSX") else {
                if imageExtensions.contains((path as NSString).pathExtension.lowercased()) { unsafe940 += 1 }
                continue
            }
            if imagesOnly, !imageExtensions.contains((safe as NSString).pathExtension.lowercased()),
               (safe as NSString).lastPathComponent.lowercased() != "comicinfo.xml" { continue }
            guard seen940.insert(safe.lowercased()).inserted else {
                throw ImportError.failed("压缩包里有重名条目（\(safe)），会缺页，未导入")
            }
            let to = dest.appendingPathComponent(safe)
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            _ = try archive.extract(entry, to: to, skipCRC32: true)
            if i % 8 == 0 { report("解压 \(i + 1)/\(entries.count)", Double(i + 1) / Double(entries.count) * 0.9) }
        }
        if unsafe940 > 0 { throw ImportError.failed("压缩包有 \(unsafe940) 张图片路径不安全被拦下，未导入（避免缺页）") }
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
        try checkCaps940(count: entries.count, sizes: entries.map { Int64($0.uncompressedSize) }, what: "RAR")
        var seen940 = Set<String>()
        for (i, entry) in entries.enumerated() {
            if entry.encrypted { throw ImportError.encrypted }
            guard let safe = safeRelative(entry.fileName.replacingOccurrences(of: "\\", with: "/")) else {
                throw ImportError.failed("RAR 里有图片路径不安全（\(entry.fileName)），未导入（避免缺页）")
            }
            guard seen940.insert(safe.lowercased()).inserted else {
                throw ImportError.failed("RAR 里有重名条目（\(safe)），会缺页，未导入")
            }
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

    /// 缩到 480 宽存成 cover.jpg。933 返回成败，调用方失败要提示（原来静默）
    @discardableResult
    static func saveCover(_ img: UIImage, for id: UUID) -> Bool {
        let w: CGFloat = 480
        let size = CGSize(width: w, height: w * img.size.height / max(img.size.width, 1))
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let thumb = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        // 725 网盘漫画目录可能还没建，write 静默失败会让换封面白换；先建目录
        do {
            try FileManager.default.createDirectory(at: Store.dir(id), withIntermediateDirectories: true)
            guard let data = thumb.jpegData(compressionQuality: 0.82) else { return false }
            try data.write(to: Store.cover(id))
            return true
        } catch { return false }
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
        var missing940 = 0   // 940 书脊引用但文件不在（解压失败/缺失）的图片数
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
        var missing940 = 0
        func add(_ u: URL, countMissing940: Bool = true) {
            let k = u.standardizedFileURL.path
            guard imageExtensions.contains(u.pathExtension.lowercased()) else { return }
            if seen.contains(k) { return }
            guard FileManager.default.fileExists(atPath: k) else {
                if countMissing940 { missing940 += 1 }
                return
            }
            seen.insert(k); images.append(u.standardizedFileURL)
        }
        for idref in opf.spine {
            guard let item = opf.manifest[idref] else { continue }
            let url = opfDir.appendingPathComponent(item.href.removingPercentEncoding ?? item.href)
            if item.type.hasPrefix("image/") { add(url); continue }
            guard let html = try? String(contentsOf: url, encoding: .utf8) else { missing940 += 1; continue }
            for src in allMatches(#"(?:src|xlink:href|href)\s*=\s*["']([^"'#]+\.(?:jpe?g|png|webp|gif|avif|heic|bmp))["']"#, in: html) {
                add(url.deletingLastPathComponent().appendingPathComponent(src.removingPercentEncoding ?? src))
            }
        }
        if images.isEmpty {   // 书脊里没引用：退回到清单里的图片
            for item in opf.order.compactMap({ opf.manifest[$0] }) where item.type.hasPrefix("image/") {
                add(opfDir.appendingPathComponent(item.href.removingPercentEncoding ?? item.href), countMissing940: false)
            }
        }
        // 封面：EPUB3 properties="cover-image"，或 EPUB2 <meta name="cover" content="id">
        let coverItem = opf.coverImageID.flatMap { opf.manifest[$0] } ?? opf.metaCoverID.flatMap { opf.manifest[$0] }
        let coverURL = coverItem.map { opfDir.appendingPathComponent($0.href.removingPercentEncoding ?? $0.href).standardizedFileURL }
        let summary = opf.desc.map(Metadata.stripHTML).flatMap { $0.isEmpty ? nil : $0 }
        return Result(title: opf.title, images: images, rightToLeft: opf.direction.map { $0 == "rtl" },
                      author: opf.creator, summary: summary, subjects: opf.subjects, cover: coverURL, missing940: missing940)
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
