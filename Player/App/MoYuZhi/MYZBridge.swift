import SwiftUI
import UIKit
import PDFKit
import Combine
import CryptoKit

// MARK: - 墨与纸 ⇄ Hark 影音 桥接层 1.23.250
// 墨与纸原代码（MYZComicApp / MYZImporter / MYZMetadata / MYZReaderPro / MYZWebDAV）原样使用，界面一行不改。
// 这里只做数据：把阅读频道 ReadingStore 里已经扫描好的网盘漫画（文件源里的漫画文件夹）变成墨与纸的 Book，
// 和本机导入的书放在同一个 Library.books 里；页面从网盘按需下载（ReadingFiles 缓存），进度写回 ReadingStore，
// 收藏写回原来的漫画收藏（comic.favorites），改名 / 简介 / 换封面等写进本文件自己的覆盖表。

// MARK: - 网盘漫画页

enum MYZDrive {
    /// 网盘页的 PageRef：.image("drive/<章节键>/<页序号>")
    static let prefix = "drive/"
    static let maxPixel = 2600
    /// 1.23.256 漫画画质增强取原图分辨率用（再大也只解到这里）
    static let fullPixel = 4096

    enum Resolved: @unchecked Sendable {
        case zip(ReadZip, [ReadZip.Entry])
        case rar(ReadRar, [ReadRar.Entry])
        case pdf(ReadBox<PDFDocument>)
        case folder(UUID, [RemoteFile])
        var count: Int {
            switch self {
            case .zip(_, let e): return e.count
            case .rar(_, let e): return e.count
            case .pdf(let d): return d.v.pageCount
            case .folder(_, let f): return f.count
            }
        }
        var holdsFile: Bool { if case .folder = self { return false }; return true }
    }

    struct Src { let sid: UUID; let ch: ReadChapter }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var srcs: [String: Src] = [:]
    nonisolated(unsafe) private static var done: [String: Resolved] = [:]
    nonisolated(unsafe) private static var order: [String] = []      // 打开的压缩包 / PDF 最多留 8 个

    static func register(_ h: String, _ s: Src) { lock.lock(); srcs[h] = s; lock.unlock() }
    static func src(_ h: String) -> Src? { lock.lock(); defer { lock.unlock() }; return srcs[h] }
    static func resolved(_ h: String) -> Resolved? { lock.lock(); defer { lock.unlock() }; return done[h] }
    static func store(_ h: String, _ r: Resolved) {
        lock.lock(); defer { lock.unlock() }
        done[h] = r
        guard r.holdsFile else { return }
        order.removeAll { $0 == h }; order.append(h)
        while order.count > 8 { done[order.removeFirst()] = nil }
    }

    static func ref(_ h: String, _ i: Int) -> PageRef { .image(prefix + h + "/" + String(i)) }
    static func parse(_ rel: String) -> (h: String, i: Int)? {
        let p = rel.split(separator: "/")
        guard p.count == 3, let i = Int(p[2]) else { return nil }
        return (String(p[1]), i)
    }

    /// 同步读（PageLoader.image 用）：这一话已经打开过、页面文件在本机才出图，否则 nil，绝不阻塞
    static func image(_ book: UUID, _ rel: String) -> UIImage? {
        guard let t = parse(rel), let r = resolved(t.h) else { return nil }
        return decode(r, t.i)
    }

    private static func decode(_ r: Resolved, _ i: Int, maxPixel: Int = MYZDrive.maxPixel) -> UIImage? {
        switch r {
        case .zip(let z, let e):
            // 940 stored 条目不绕过单条上限（ReadZip.inflate 对 stored 不查 usize）
            guard e.indices.contains(i), e[i].usize <= UInt64(Importer.maxEntryBytes940),
                  e[i].csize <= UInt64(Importer.maxEntryBytes940), let d = try? z.data(e[i]) else { return nil }
            return ReadImage.downsample(data: d, maxPixel: maxPixel)
        case .rar(let a, let e):
            guard e.indices.contains(i), let d = try? a.data(e[i]) else { return nil }
            return ReadImage.downsample(data: d, maxPixel: maxPixel)
        case .pdf(let d):
            guard let pg = d.v.page(at: i) else { return nil }
            return PageLoader.render(pg, longSide: maxPixel > MYZDrive.maxPixel ? 3200 : 2200)
        case .folder(let sid, let files):
            guard files.indices.contains(i), ReadingFiles.isCached(sid, files[i]) else { return nil }
            return ReadImage.downsample(url: ReadingFiles.localURL(sid, files[i]), maxPixel: maxPixel)
        }
    }

    /// 异步读（阅读器 / 缩略图 / 选封面）：网盘页等这一话打开（需要时下载）再出图；本机书照原来的 item.load()
    static func load(_ item: PageItem) async -> UIImage? {
        guard case .image(let rel) = item.ref, rel.hasPrefix(prefix), let t = parse(rel) else {
            return await Task.detached(priority: .userInitiated) { item.load() }.value
        }
        guard let r = await MYZBridge.resolve(t.h) else { return nil }
        if case .folder(let sid, let files) = r {
            guard files.indices.contains(t.i), let u = try? await ReadingFiles.local(sid, files[t.i]) else { return nil }
            return await Task.detached(priority: .userInitiated) { ReadImage.downsample(url: u, maxPixel: maxPixel) }.value
        }
        let i = t.i
        return await Task.detached(priority: .userInitiated) { decode(r, i) }.value
    }

    /// 1.23.256 画质增强用：网盘页按原图分辨率（上限 fullPixel）再解一次；本机书 load() 本来就是原图，返回 nil 让调用方用已有的图
    static func loadFull(_ item: PageItem) async -> UIImage? {
        guard case .image(let rel) = item.ref, rel.hasPrefix(prefix), let t = parse(rel) else { return nil }
        guard let r = await MYZBridge.resolve(t.h) else { return nil }
        if case .folder(let sid, let files) = r {
            guard files.indices.contains(t.i), let u = try? await ReadingFiles.local(sid, files[t.i]) else { return nil }
            return await Task.detached(priority: .userInitiated) { ReadImage.downsample(url: u, maxPixel: fullPixel) }.value
        }
        let i = t.i
        return await Task.detached(priority: .userInitiated) { decode(r, i, maxPixel: fullPixel) }.value
    }

    /// PageThumb：出图 + 缩到 300px，都在后台
    static func thumb(_ item: PageItem) async -> UIImage? {
        guard let img = await load(item) else { return nil }
        return await Task.detached(priority: .userInitiated) { img.preparingThumbnail(of: CGSize(width: 300, height: 420)) }.value
    }

    // MARK: 本机导入（工程里没有 ZIPFoundation / Unrar.swift：用 App 自带的 ReadZip 和系统 libarchive）

    private static func safeRelative(_ path: String) -> String? {
        let parts = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").filter { !$0.isEmpty && $0 != "." }
        guard !parts.isEmpty, !parts.contains("..") else { return nil }
        return parts.joined(separator: "/")
    }

    static func unzip(_ url: URL, to dest: URL, imagesOnly: Bool, report: (String, Double) -> Void) throws {
        let z = try ReadZip(url: url)
        let entries = z.entries.filter { !$0.isDir }
        guard !entries.isEmpty else { throw ImportError.noImages }
        // 940 条目数/单条/总量上限，stored 条目按 max(usize,csize) 计不绕过；失败由调用方清半成品目录
        try Importer.checkCaps940(count: entries.count,
                                  sizes: entries.map { Int64(clamping: max($0.usize, $0.csize)) }, what: "压缩包")
        var seen940 = Set<String>()
        var unsafe940 = 0
        for (i, e) in entries.enumerated() {
            guard let safe = safeRelative(e.name), !safe.hasPrefix("__MACOSX") else {
                if imageExtensions.contains((e.name as NSString).pathExtension.lowercased()),
                   !e.name.contains("__MACOSX") { unsafe940 += 1 }
                continue
            }
            if imagesOnly, !imageExtensions.contains((safe as NSString).pathExtension.lowercased()),
               (safe as NSString).lastPathComponent.lowercased() != "comicinfo.xml" { continue }
            guard seen940.insert(safe.lowercased()).inserted else {
                throw ImportError.failed("压缩包里有重名条目（\(safe)），会缺页，未导入")
            }
            let to = dest.appendingPathComponent(safe)
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data940 = try z.data(e)
            guard Int64(data940.count) <= Importer.maxEntryBytes940 else {
                throw ImportError.failed("压缩包里有单个文件过大（\(safe)），未导入")
            }
            try data940.write(to: to)
            if i % 8 == 0 { report("解压 \(i + 1)/\(entries.count)", Double(i + 1) / Double(entries.count) * 0.9) }
        }
        if unsafe940 > 0 { throw ImportError.failed("压缩包有 \(unsafe940) 张图片路径不安全被拦下，未导入（避免缺页）") }
    }

    static func unrar(_ url: URL, to dest: URL, report: (String, Double) -> Void) throws {
        let a: ReadRar
        do { a = try ReadRar(url: url) } catch ReadRarError.encrypted { throw ImportError.encrypted }
        var entries = a.imageEntries
        if let info = a.all.first(where: { ($0.name as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }) { entries.append(info) }
        guard !entries.isEmpty else { throw ImportError.noImages }
        try Importer.checkCaps940(count: entries.count, sizes: entries.map(\.size), what: "RAR")
        var seen940 = Set<String>()
        for (i, e) in entries.enumerated() {
            guard let safe = safeRelative(e.name) else {
                throw ImportError.failed("RAR 里有图片路径不安全（\(e.name)），未导入（避免缺页）")
            }
            guard seen940.insert(safe.lowercased()).inserted else {
                throw ImportError.failed("RAR 里有重名条目（\(safe)），会缺页，未导入")
            }
            let to = dest.appendingPathComponent(safe)
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try a.data(e).write(to: to)
            if i % 8 == 0 { report("解压 \(i + 1)/\(entries.count)", Double(i + 1) / Double(entries.count) * 0.9) }
        }
    }
}

/// 漫画收藏（只存 ReadBook id），沿用 1.23.248 的 comic.favorites，原来收藏的漫画照旧在「收藏」里
enum MYZFav {
    private static let key = "comic.favorites"
    static var ids: Set<String> {
        // 940 存的值类型坏了：逐条抢救字符串，原件备份到带时间戳的键，不静默清零覆盖
        if let arr = UserDefaults.standard.stringArray(forKey: key) { return Set(arr) }
        guard let raw = UserDefaults.standard.object(forKey: key) else { return [] }
        let salvaged = (raw as? [Any] ?? []).compactMap { $0 as? String }
        let stamp = Int(Date().timeIntervalSince1970)
        if UserDefaults.standard.object(forKey: key + ".corrupt940") == nil {
            UserDefaults.standard.set(raw, forKey: key + ".corrupt940")
            UserDefaults.standard.set(Array(salvaged), forKey: key)
            Task { @MainActor in
                MYZBridge.library.notice940("漫画收藏", "收藏表损坏，已备份原件（corrupt940-\(stamp)），抢救回 \(salvaged.count) 条。")
            }
        }
        return Set(salvaged)
    }
    static func has(_ id: String) -> Bool { ids.contains(id) }
    static func toggle(_ id: String) {
        var s = ids
        if s.contains(id) { s.remove(id) } else { s.insert(id) }
        UserDefaults.standard.set(Array(s), forKey: key)
    }
}

// MARK: - 覆盖表（网盘漫画的手动修改：书名、作者、简介、标签、评分、Bangumi、封面）

struct MYZOverlay: Codable, Equatable {
    var title: String?
    var author: String?
    var summary: String?
    var tags: [String]?
    var score: Double?
    var bangumiID: Int?
    var coverVersion: Int?            // 有值 = 用户换过封面，不再用自动封面覆盖
    var cleared: [String] = []        // 被手动清空的字段
    var isEmpty: Bool { self == MYZOverlay() }
}

// MARK: - 桥

@MainActor
enum MYZBridge {
    /// 墨与纸书库（本机导入 + 网盘漫画），整个 App 只有这一份
    static let library = Library()

    /// 「文件 › 我的 iPhone › Hark 影音 › 漫画」：放进来的漫画自动导入（文档目录根是「本机」文件源，不扫）
    nonisolated static let sharedFolder: URL = {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("漫画", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private static var ids: Set<UUID> = []
    /// 1.23.439 只在漫画页面移除的网盘漫画（ReadBook id）：同步时不再加回漫画页面，源文件保留
    private static var hidden: Set<String> = loadStringSet940("myz.hidden", "移除记录")
    /// 940 墓碑（墨与纸 UUID）：桥接映射缺失时移除/删源也记这里，resync 不再把书加回来
    private static var hiddenUUID940: Set<String> = loadStringSet940("myz.hiddenUUID940", "移除记录")
    private static var rid: [UUID: String] = [:]               // 墨与纸 id → ReadBook id
    private static var chapterKeys: [UUID: [String]] = [:]
    private static var keyCache: [String: String] = [:]
    private static var counts: [String: Int] = loadCounts940()
    private static var overlays: [String: MYZOverlay] = loadOverlays940()
    /// 940 覆盖表损坏且备份失败：暂停写回 UserDefaults，不清零覆盖原件
    private static var overlaysBlocked940 = false
    private static var pendingNotices940: [String] = []
    private static var coverTick: [String: Int] = [:]
    private static var inflight: [String: Task<MYZDrive.Resolved?, Never>] = [:]
    private static var touched: [UUID: Date] = [:]
    private static var bag: Set<AnyCancellable> = []
    private static var started = false
    private static var coverQueue: [String] = []
    private static var coverTask: Task<Void, Never>?
    private static var countSave: Task<Void, Never>?
    /// 1.23.265 每本网盘漫画的刮削请求（base() 里算好，resync 里排队）
    private static var scrapeQs: [String: MYZScrapeQuery] = [:]

    // 940 覆盖类表损坏处理：时间戳备份原件+逐条抢救+明说（提示在 start 时挂到书库）；备份失败暂停写
    private static func backupData940(_ data: Data, _ name: String) throws -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        var dest = Store.root.appendingPathComponent("\(name).corrupt-\(f.string(from: Date()))")
        var n = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            n += 1
            dest = Store.root.appendingPathComponent("\(name).corrupt-\(f.string(from: Date()))-\(n)")
        }
        try data.write(to: dest, options: .atomic)
        return dest.lastPathComponent
    }

    private static func loadStringSet940(_ key: String, _ what: String) -> Set<String> {
        if let arr = UserDefaults.standard.stringArray(forKey: key) { return Set(arr) }
        guard let raw = UserDefaults.standard.object(forKey: key) else { return [] }
        let salvaged = (raw as? [Any] ?? []).compactMap { $0 as? String }
        do {
            let bak = try backupData940(JSONSerialization.data(withJSONObject: raw), key)
            pendingNotices940.append("\(what)表损坏，已备份原件（\(bak)），抢救回 \(salvaged.count) 条。备份不会自动删除。")
            UserDefaults.standard.set(salvaged, forKey: key)
        } catch {
            pendingNotices940.append("\(what)表损坏且备份失败，已暂停覆盖原件，抢救回 \(salvaged.count) 条。")
        }
        return Set(salvaged)
    }

    private static func loadCounts940() -> [String: Int] {
        guard let raw = UserDefaults.standard.dictionary(forKey: "myz.pageCounts") else { return [:] }
        var out: [String: Int] = [:]
        var bad = 0
        for (k, v) in raw {
            if let n = v as? Int { out[k] = n }
            else if let n = v as? NSNumber { out[k] = n.intValue }
            else { bad += 1 }
        }
        if bad > 0 {
            if let bak = try? backupData940(JSONSerialization.data(withJSONObject: raw), "myz.pageCounts") {
                pendingNotices940.append("页数缓存表损坏，已备份原件（\(bak)），抢救回 \(out.count) 条。")
                UserDefaults.standard.set(out, forKey: "myz.pageCounts")
            } else {
                pendingNotices940.append("页数缓存表损坏且备份失败，抢救回 \(out.count) 条，原件未覆盖。")
            }
        }
        return out
    }

    private static func loadOverlays940() -> [String: MYZOverlay] {
        guard let d = UserDefaults.standard.data(forKey: "myz.overlays") else {
            if UserDefaults.standard.object(forKey: "myz.overlays") != nil {
                overlaysBlocked940 = true
                pendingNotices940.append("改名/简介/标签/换封面覆盖表读不出来，已暂停写入以免覆盖原件。")
            }
            return [:]
        }
        if let m = try? JSONDecoder().decode([String: MYZOverlay].self, from: d) { return m }
        // 逐条抢救：坏的丢、好的留
        let dec = JSONDecoder()
        let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
        var out: [String: MYZOverlay] = [:]
        for (k, v) in obj {
            if let data = try? JSONSerialization.data(withJSONObject: v),
               let o = try? dec.decode(MYZOverlay.self, from: data) { out[k] = o }
        }
        do {
            let bak = try backupData940(d, "myz.overlays")
            pendingNotices940.append("改名/简介/标签/换封面覆盖表损坏，已备份原件（\(bak)），抢救回 \(out.count) 条。备份不会自动删除。")
        } catch {
            overlaysBlocked940 = true
            pendingNotices940.append("改名/简介/标签/换封面覆盖表损坏且备份失败（\(error.localizedDescription)），已暂停写入以免覆盖原件，抢救回 \(out.count) 条。")
        }
        return out
    }

    /// 940 覆盖表有序写（主线程串行）：编码/备份拦截失败明说，不静默清零
    private static func persistOverlays940() {
        if overlaysBlocked940 {
            // 每次写先重试备份原件，成功才恢复
            if let d = UserDefaults.standard.data(forKey: "myz.overlays"),
               (try? backupData940(d, "myz.overlays")) != nil {
                overlaysBlocked940 = false
            } else {
                library.notice940("覆盖表", "改名/简介等改动暂未落盘：覆盖表原件备份还没成功，已暂停写入以免覆盖。")
                return
            }
        }
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(overlays), forKey: "myz.overlays")
        } catch {
            library.notice940("覆盖表", "改名/简介等改动保存失败（\(error.localizedDescription)），还没落盘。")
        }
    }

    private static func persistHidden940() {
        UserDefaults.standard.set(Array(hidden), forKey: "myz.hidden")
        UserDefaults.standard.set(Array(hiddenUUID940), forKey: "myz.hiddenUUID940")
    }

    static func isBridged(_ id: UUID) -> Bool { ids.contains(id) }

    static func start() {
        guard !started else { return }
        started = true
        for n in pendingNotices940 { library.notice940("漫画数据", n) }
        pendingNotices940 = []
        resync()
        let store = ReadingStore.shared
        store.$books.dropFirst().debounce(for: .seconds(0.4), scheduler: RunLoop.main)
            .sink { _ in Task { @MainActor in resync(); ReadingMeta.shared.autoFill(ReadingStore.shared.list(.comic)) } }
            .store(in: &bag)
        ReadingMeta.shared.$metas.dropFirst().debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { _ in Task { @MainActor in resync() } }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: ReadingCovers.ready)
            .sink { n in
                let id = n.object as? String
                Task { @MainActor in if let id { enqueueCover(id, force: true) } }
            }
            .store(in: &bag)
        ReadAfter.run(1.5) { ReadingMeta.shared.autoFill(ReadingStore.shared.list(.comic)) }
        // 1.23.265 刮削链查完一本：重建（字段合并在 base() 里），缺封面的补封面
        NotificationCenter.default.publisher(for: MYZScraper.updated)
            .debounce(for: .seconds(0.8), scheduler: RunLoop.main)
            .sink { _ in Task { @MainActor in resync() } }
            .store(in: &bag)
        // 以前导入、还缺资料的本机书：开频道后慢慢补（已经查过的源有缓存，不会重复请求）
        ReadAfter.run(4) {
            guard UserDefaults.standard.object(forKey: "autoMatch") as? Bool ?? true else { return }
            let todo = library.books.filter { !ids.contains($0.id) && ($0.summary == nil || $0.author == nil || $0.tags == nil || $0.score == nil) }.map(\.id)
            guard !todo.isEmpty else { return }
            Task { @MainActor in for id in todo { await library.autoMatch(id) } }
        }
    }

    static func uuid(_ s: String) -> UUID {
        var b = Array(SHA256.hash(data: Data(("myz|" + s).utf8)).prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50; b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    private static func key(_ sid: UUID, _ f: RemoteFile) -> String {
        let k = sid.uuidString + "|" + f.id
        if let h = keyCache[k] { return h }
        let h = ReadExt.hash(k)
        keyCache[k] = h
        return h
    }

    private static func format(_ f: ReadFormat) -> BookFormat {
        switch f {
        case .zip: return .cbz
        case .rar: return .cbr
        case .pdf: return .pdf
        case .epub: return .epub
        case .images, .txt: return .folder
        }
    }

    private static func pageCount(_ h: String) -> Int? { MYZDrive.resolved(h)?.count ?? counts[h] }

    /// ReadBook → 墨与纸 Book（不含覆盖表）
    private static func base(_ rb: ReadBook) -> Book {
        let id = uuid(rb.id)
        var chs: [Chapter] = []
        var keys: [String] = []
        for (i, c) in rb.chapters.enumerated() {
            let sid = c.sid ?? rb.sourceId
            let h = key(sid, c.file)
            MYZDrive.register(h, .init(sid: sid, ch: c))
            keys.append(h)
            // 页数：打开过 / 数过的用真实页数；还不知道的先放 1 页，打开或数完后换成真实页数
            let n = max(1, pageCount(h) ?? 1)
            let title = rb.isSeries ? ReadName.chapterName(c.title, series: rb.title) : "全卷"
            chs.append(Chapter(index: i, title: title, pages: (0..<n).map { MYZDrive.ref(h, $0) }))
        }
        chapterKeys[id] = keys
        let source = rb.sourceId == ReadImported.sid ? "本机" : (SourceStore.shared.source(rb.sourceId)?.name ?? "网盘")
        var b = Book(id: id, title: ReadingMeta.displayTitle(rb), format: format(rb.format), source: source, addedAt: rb.added, chapters: chs)
        let store = ReadingStore.shared
        if let p = store.prog(rb.id) {
            b.progress = ReadingProgress(chapter: p.chapterIndex(in: rb), page: max(0, p.page))
            b.lastReadAt = p.updated
        }
        b.favorite = MYZFav.has(rb.id)
        b.bytes = rb.chapters.reduce(Int64(0)) { $0 + max(0, $1.file.size) }
        let m = ReadingMeta.shared.meta(rb.id)
        b.author = m?.displayAuthors ?? rb.author
        b.summary = m?.displaySummary.flatMap { $0.isEmpty ? nil : $0 }
        if let t = m?.tags, !t.isEmpty { b.tags = Array(t.prefix(6)) }
        else if let g = m?.ci?.genre, !g.isEmpty { b.tags = g.split(whereSeparator: { ",，、;".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) } }
        b.score = (m?.score ?? 0) > 0 ? m?.score : nil
        b.bangumiID = m?.subject
        b.coverVersion = coverTick[rb.id]
        // 1.23.265 刮削链：ComicInfo / 阅读通道的 Bangumi 结果在前（不被覆盖），MangaUpdates → AniList → MangaDex 补空着的；中文优先
        let q = scrapeQuery(rb, m, b)
        scrapeQs[rb.id] = q
        let s = MYZScraper.shared.merged(rb.id, known: q.known, locked: q.locked)
        b.author = s.author
        b.summary = s.summary
        var tags = (s.tags ?? b.tags).map { Array($0.prefix(6)) } ?? []
        if let st = s.status, !tags.contains(st) { tags.append(st) }
        b.tags = tags.isEmpty ? nil : tags
        b.score = s.score
        if b.bangumiID == nil { b.bangumiID = s.bangumiID }
        return b
    }

    /// 网盘漫画 → 刮削请求。第 1 层 = ComicInfo（锁定）+ 阅读通道已有的 Bangumi / AniList 资料
    private static func scrapeQuery(_ rb: ReadBook, _ m: ReadMeta?, _ b: Book) -> MYZScrapeQuery {
        var k = MYZScrapePart()
        let ci = m?.ci
        k.title = b.title
        k.original = m?.name
        let ciAuthors = [ci?.writer, ci?.penciller].compactMap { $0 }.filter { !$0.isEmpty }
        k.authors = MYZText.uniq(ciAuthors.isEmpty ? (m?.authors ?? []) : ciAuthors)
        if k.authors.isEmpty, let a = b.author, !a.isEmpty { k.authors = [a] }
        k.summary = b.summary
        k.tags = b.tags ?? []
        k.score = b.score
        k.cover = m?.cover
        k.year = (ci?.year).flatMap { Int($0.prefix(4)) } ?? (m?.date).flatMap { Int($0.prefix(4)) }
        var locked: Set<String> = ["title"]
        if !ciAuthors.isEmpty { locked.insert("author") }
        if let cs = ci?.summary, !cs.isEmpty { locked.insert("summary") }
        if (m?.tags ?? []).isEmpty, let g = ci?.genre, !g.isEmpty { locked.insert("tags") }
        let series = (ci?.series).map(ReadName.clean) ?? ""
        var q = MYZScrapeQuery(key: rb.id, names: MYZText.uniq([b.title, series, m?.nameCN ?? "", ReadName.clean(rb.title)]))
        q.original = m?.name
        q.authors = k.authors
        q.year = k.year
        q.known = k
        q.locked = locked
        // 阅读通道已经在 Bangumi 匹配到 / 确认查无（或手动锁定）：不重复查 Bangumi
        q.skipBangumi = m?.locked == true || m?.state == .matched || m?.state == .notFound
        q.wantCover = !FileManager.default.fileExists(atPath: Store.cover(uuid(rb.id)).path) && !FileManager.default.fileExists(atPath: ReadingCovers.file(rb.id).path)
        return q
    }

    private static func make(_ rb: ReadBook) -> Book {
        var b = base(rb)
        guard let o = overlays[rb.id] else { return b }
        if let t = o.title { b.title = t }
        if let a = o.author { b.author = a }
        if let s = o.summary { b.summary = s }
        if let t = o.tags { b.tags = t }
        if let s = o.score { b.score = s }
        if let i = o.bangumiID { b.bangumiID = i }
        if let v = o.coverVersion { b.coverVersion = v }
        for f in o.cleared {
            switch f {
            case "author": b.author = nil
            case "summary": b.summary = nil
            case "tags": b.tags = nil
            case "score": b.score = nil
            default: break
            }
        }
        return b
    }

    /// 从 ReadingStore 重建网盘漫画（只在书单 / 在线资料变化时跑；翻页不跑）
    static func resync() {
        let comics = ReadingStore.shared.list(.comic).filter {
            !hidden.contains($0.id) && !hiddenUUID940.contains(uuid($0.id).uuidString)
        }   // 1.23.439 只移除的不再加回；940 墓碑同理
        var fresh: [Book] = []
        var newIds = Set<UUID>()
        var map: [UUID: String] = [:]
        for rb in comics {
            let b = make(rb)
            guard !newIds.contains(b.id) else { continue }
            fresh.append(b); newIds.insert(b.id); map[b.id] = rb.id
        }
        let old = ids
        ids = newIds
        rid = map
        let local = library.books.filter { !old.contains($0.id) && !newIds.contains($0.id) }
        let current = library.books.filter { newIds.contains($0.id) }
        if current != fresh || library.books.count != local.count + fresh.count {
            // 已经打开过的书保留它在 Library 里的进度时间（避免和刚写的进度来回跳）
            library.books = local + fresh
        }
        for (u, r) in map where !FileManager.default.fileExists(atPath: Store.cover(u).path) { enqueueCover(r, force: false) }
        // 1.23.265 刮削链排队：等阅读通道自己的 Bangumi 补全跑完（不在忙、状态不是「未开始」）再查后面的源
        let rm = ReadingMeta.shared
        for r in map.values {
            guard let q = scrapeQs[r], !rm.busy.contains(r), let st = rm.meta(r)?.state, st != ReadMeta.State.none else { continue }
            MYZScraper.shared.enqueue(q)
        }
    }

    // MARK: 封面：阅读频道的封面缓存（ReadingCovers）→ Store.cover(id)

    private static func enqueueCover(_ readId: String, force: Bool) {
        let u = uuid(readId)
        guard ids.contains(u), overlays[readId]?.coverVersion == nil else { return }
        if !force, FileManager.default.fileExists(atPath: Store.cover(u).path) { return }
        if !coverQueue.contains(readId) {
            if ReadingCovers.cached(readId) != nil { coverQueue.insert(readId, at: 0) } else { coverQueue.append(readId) }
        }
        guard coverTask == nil else { return }
        coverTask = Task { @MainActor in
            while !coverQueue.isEmpty {
                let r = coverQueue.removeFirst()
                guard let rb = ReadingStore.shared.book(r) else { continue }
                var img = ReadingCovers.cached(r)
                if img == nil { img = await ReadingCovers.load(rb) }
                // 1.23.265 书里取不到封面（大包没下载、Range 也不行）：用刮削到的封面（缓存的 JPEG）
                if img == nil { img = await MYZScraper.shared.cover(r, known: scrapeQs[r]?.known ?? MYZScrapePart()) }
                guard let img else { continue }
                let u = uuid(r)
                await Task.detached(priority: .utility) {
                    try? FileManager.default.createDirectory(at: Store.dir(u), withIntermediateDirectories: true)
                    Importer.saveCover(img, for: u)
                }.value
                guard overlays[r]?.coverVersion == nil else { continue }
                coverTick[r] = (coverTick[r] ?? 0) + 1
                if let i = library.books.firstIndex(where: { $0.id == u }) { library.books[i].coverVersion = coverTick[r] }
            }
            coverTask = nil
        }
    }

    // MARK: 打开一话（需要时从网盘下载到 ReadingFiles 缓存）

    static func resolve(_ h: String) async -> MYZDrive.Resolved? {
        if let r = MYZDrive.resolved(h) { return r }
        if let t = inflight[h] { return await t.value }
        guard let s = MYZDrive.src(h) else { return nil }
        let t = Task<MYZDrive.Resolved?, Never> { @MainActor in try? await open(s) }
        inflight[h] = t
        let r = await t.value
        inflight[h] = nil
        if let r {
            MYZDrive.store(h, r)
            setCount(h, r.count)
        }
        return r
    }

    private static func open(_ s: MYZDrive.Src) async throws -> MYZDrive.Resolved {
        let sid = s.sid, f = s.ch.file
        switch s.ch.format {
        case .images:
            let files = try await ReadingFiles.images(sid, f)
            return .folder(sid, files)
        case .zip, .rar:
            let url = try await ReadingFiles.local(sid, f)
            if ReadZip.isZip(url) {      // 有的 .cbr 其实是 ZIP
                do {
                    let z = try await Task.detached(priority: .userInitiated) { try ReadZip(url: url) }.value
                    return .zip(z, z.imageEntries)
                } catch { ReadingFiles.invalidate(sid, f); throw error }
            }
            guard ReadRar.isRar(url) else { throw AppError.message("不是有效的 ZIP / CBZ / RAR 文件") }
            let r = try await Task.detached(priority: .userInitiated) { try ReadRar(url: url) }.value
            return .rar(r, r.imageEntries)
        case .pdf:
            let url = try await ReadingFiles.local(sid, f)
            guard let doc = await Task.detached(priority: .userInitiated, operation: { ReadBox(PDFDocument(url: url)) }).value.v else {
                ReadingFiles.invalidate(sid, f); throw AppError.message("PDF 打不开")
            }
            return .pdf(ReadBox(doc))
        case .epub, .txt:
            throw AppError.message("这是电子书格式")
        }
    }

    /// 只数页数，不下载整本：CBZ / ZIP 用 HTTP Range 读中央目录；图片文件夹列目录；已在本机缓存的直接打开
    private static func count(_ h: String) async {
        guard pageCount(h) == nil, let s = MYZDrive.src(h) else { return }
        switch s.ch.format {
        case .zip:
            if ReadingFiles.isCached(s.sid, s.ch.file) { _ = await resolve(h); return }
            guard let z = await RemoteZip.open(s.sid, s.ch.file) else { return }
            let n = z.entries.filter { e in
                !e.isDir && ReadExt.isImage(e.name) && !e.name.contains("__MACOSX") && !((e.name as NSString).lastPathComponent.hasPrefix("."))
            }.count
            if n > 0 { setCount(h, n) }
        case .images:
            _ = await resolve(h)
        default:
            if ReadingFiles.isCached(s.sid, s.ch.file) { _ = await resolve(h) }
        }
    }

    private static func setCount(_ h: String, _ n: Int) {
        if counts[h] != n {
            counts[h] = n
            countSave?.cancel()
            countSave = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled else { return }
                UserDefaults.standard.set(counts, forKey: "myz.pageCounts")
            }
        }
        let pages = (0..<max(1, n)).map { MYZDrive.ref(h, $0) }
        for (u, keys) in chapterKeys {
            guard let c = keys.firstIndex(of: h), let i = library.books.firstIndex(where: { $0.id == u }),
                  library.books[i].chapters.indices.contains(c), library.books[i].chapters[c].pages != pages else { continue }
            library.books[i].chapters[c].pages = pages
        }
    }

    /// Library.book(_:)（详情页 / 阅读器）读到一本网盘漫画：后台数一下上次读到那话前后几话的页数
    static func touch(_ id: UUID) {
        guard ids.contains(id) else { return }
        if let t = touched[id], Date().timeIntervalSince(t) < 120 { return }
        touched[id] = Date()
        Task { @MainActor in
            guard let keys = chapterKeys[id], !keys.isEmpty else { return }
            let cur = min(max(0, library.books.first { $0.id == id }?.progress?.chapter ?? 0), keys.count - 1)
            var idx = [cur]
            for d in 1...6 { if cur + d < keys.count { idx.append(cur + d) }; if cur - d >= 0 { idx.append(cur - d) } }
            for i in idx { await count(keys[i]) }
        }
    }

    // MARK: Library 写回

    static func didSetProgress(_ id: UUID, chapter: Int, page: Int) {
        guard let r = rid[id], let rb = ReadingStore.shared.book(r) else {
            if ids.contains(id) {
                library.notice940("阅读进度", "这本网盘漫画的桥接映射不见了，进度没能写回阅读库；点「刷新书库」重扫后再读。")
            }
            return
        }
        let keys = chapterKeys[id] ?? []
        let h = keys.indices.contains(chapter) ? keys[chapter] : nil
        let n = h.flatMap(pageCount)
        var p = ReadingStore.shared.prog(r) ?? ReadProgress()
        if let n { p.pages = n } else if p.chapter != chapter { p.pages = 0 }
        p.chapter = chapter; p.page = max(0, page)
        let total = Double(max(1, rb.chapters.count))
        if let n, n > 0 { p.percent = min(1, (Double(chapter) + Double(min(page + 1, n)) / Double(n)) / total) }
        else { p.percent = min(1, Double(chapter) / total) }
        ReadingStore.shared.setProgress(r, p)
        if let h { Task { @MainActor in _ = await resolve(h) } }
    }

    static func didClearProgress(_ books: [Book]) {
        for b in books { if let r = rid[b.id] { ReadingStore.shared.clearProgress(r) } }
    }

    static func didUpdate(_ b: Book) {
        guard let r = rid[b.id], let rb = ReadingStore.shared.book(r) else {
            if ids.contains(b.id) {
                library.notice940(b.title, "这本网盘漫画的桥接映射不见了，改名/简介/标签/收藏没能保存；点「刷新书库」重扫后再改。")
            }
            return
        }
        if b.favorite != MYZFav.has(r) { MYZFav.toggle(r) }
        let o0 = base(rb)
        var o = MYZOverlay()
        if b.title != o0.title { o.title = b.title }
        func str(_ v: String?, _ w: String?, _ name: String) -> String? {
            if v == w { return nil }
            if v == nil { o.cleared.append(name); return nil }
            return v
        }
        o.author = str(b.author, o0.author, "author")
        o.summary = str(b.summary, o0.summary, "summary")
        if b.tags != o0.tags { if let t = b.tags { o.tags = t } else { o.cleared.append("tags") } }
        if b.score != o0.score { if let s = b.score { o.score = s } else { o.cleared.append("score") } }
        if b.bangumiID != o0.bangumiID { o.bangumiID = b.bangumiID }
        if b.coverVersion != o0.coverVersion || overlays[r]?.coverVersion != nil { o.coverVersion = b.coverVersion ?? overlays[r]?.coverVersion }
        let old = overlays[r]
        overlays[r] = o.isEmpty ? nil : o
        if overlays[r] != old { persistOverlays940() }
    }

    /// 1.23.439 只在漫画页面移除：记进隐藏表，阅读库 / 网盘源文件 / 本机封面都不动
    static func hide(_ b: Book) {
        // 940 映射缺失也记墓碑+明说，resync 不再加回（原来静默返回，书会自己回来）
        hiddenUUID940.insert(b.id.uuidString)
        if let r = rid[b.id] { hidden.insert(r) }
        else {
            library.notice940(b.title, "桥接映射不见了，已按墓碑移除，刷新不会再加回；网盘源文件未动。")
        }
        persistHidden940()
        ids.remove(b.id)
        rid[b.id] = nil
    }

    /// 875 reading 域：隐藏表合并结果全量应用（本机无身份源条目调用方已保留）
    static func applyHidden875(_ newHidden: Set<String>) {
        guard newHidden != hidden else { return }
        hidden = newHidden
        persistHidden940()
        resync()
    }

    /// 875 reading 域：手动覆盖表合并结果全量应用（本机无身份源条目调用方已保留）
    static func applyOverlays875(_ newOverlays: [String: MYZOverlay]) {
        let cleaned = newOverlays.filter { !$0.value.isEmpty }
        guard cleaned != overlays else { return }
        overlays = cleaned
        persistOverlays940()
        resync()
    }

    /// 1.23.439 从源文件删除网盘漫画：走 ReadDeleteCenter，网盘上的文件一起删，
    /// 删完 removeBook 后 ReadingStore 变化触发 resync，漫画页面自动去掉这本
    static func deleteSource(_ b: Book) {
        guard let r = rid[b.id], let rb = ReadingStore.shared.book(r) else {
            // 940 映射缺失：明说源文件没删，记墓碑移出漫画页，resync 不回来
            hiddenUUID940.insert(b.id.uuidString)
            persistHidden940()
            ids.remove(b.id)
            library.books.removeAll { $0.id == b.id }
            library.notice940(b.title, "桥接映射不见了，网盘源文件没能删除；已从漫画页面移除且刷新不会加回，如需删源请到文件源里删。")
            return
        }
        ReadDeleteCenter.shared.request(rb)
    }

    /// 书架「删除」网盘漫画：移出阅读库（本机导入的副本一起删），网盘上的文件不动
    static func delete(_ b: Book) {
        guard let r = rid[b.id] else {
            // 940 映射缺失：明说+墓碑，resync 不回来，不静默假装删了
            hiddenUUID940.insert(b.id.uuidString)
            persistHidden940()
            ids.remove(b.id)
            library.notice940(b.title, "桥接映射不见了，已从漫画页面移除且刷新不会加回；阅读库和网盘源文件未动。")
            return
        }
        ids.remove(b.id)
        rid[b.id] = nil
        if let rb = ReadingStore.shared.book(r) { ReadingStore.shared.removeBook(rb) }
        overlays[r] = nil
        persistOverlays940()
        let dir940 = Store.dir(b.id)
        if FileManager.default.fileExists(atPath: dir940.path) {
            do { try FileManager.default.removeItem(at: dir940) }
            catch { library.notice940(b.title, "本机封面文件夹没删掉（\(error.localizedDescription)），还占着空间。") }
        }
        scrapeQs[r] = nil
        MYZScraper.shared.forget(r)
    }

    /// 阅读频道其他入口（搜索结果等）打开漫画时用：找到对应的墨与纸 Book
    static func book(for rb: ReadBook) -> Book? {
        start()
        let u = uuid((ReadingStore.shared.book(rb.id) ?? rb).id)
        if !ids.contains(u) { resync() }
        return library.books.first { $0.id == u }
    }
    // 795 左缘右滑退出主查各自根标记 ReadingRoot790.ebookAtRoot / comicAtRoot；
    // 本函数只作兜底（漫画「我的」根页无根标记、原可右滑退出）：只查可见导航栈，
    // 两频道保活同挂时隐藏态 opacity 0 的深栈不再串扰挡住当前态退出。
    static func visibleAtRoot795() -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let win = scenes.flatMap(\.windows).first(where: \.isKeyWindow), var top = win.rootViewController else { return true }
        while let p = top.presentedViewController { top = p }
        func navs(_ vc: UIViewController) -> [UINavigationController] {
            ((vc as? UINavigationController).map { [$0] } ?? []) + vc.children.flatMap(navs)
        }
        func visible795(_ v: UIView?) -> Bool {
            var cur = v
            while let c = cur {
                if c.isHidden || c.alpha < 0.01 || c.layer.opacity < 0.01 { return false }
                cur = c.superview
            }
            return v?.window != nil
        }
        return !navs(top).contains { visible795($0.viewIfLoaded) && $0.viewControllers.count > 1 }
    }
}

// MARK: - 漫画频道（媒体库右上角 漫画）

/// 原墨与纸 App 入口做的事：环境里放 Library、浅色、扫共享文件夹、回到前台再扫。
/// 原 App 是整个 App，没有「返回」；这里全屏弹出，在书架 / 我的 根页从屏幕左边缘向右滑退出（不加任何可见控件）。
struct MYZComicChannel: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var body: some View {
        MYZRootView()
            .environment(MYZBridge.library)
            .preferredColorScheme(.light)
            .task { MYZBridge.start(); MYZBridge.library.scanDocuments(auto940: true) }
            .onChange(of: phase) { _, p in if p == .active { MYZBridge.library.scanDocuments(auto940: true) } }
            .searchSwipeBackCover813(enabled: { ReadingRoot790.shared.comicAtRoot || MYZBridge.visibleAtRoot795() }) { dismiss() }   // 813 整页跟手滑出，根标记口径 795 不变
    }
}

/// ReadingReaderHost 里的漫画：直接用墨与纸阅读器
struct MYZBridgeReader: View {
    let readBook: ReadBook
    let chapter: Int?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let lib = MYZBridge.library
        if let b = MYZBridge.book(for: readBook), let live = lib.book(b.id) {
            let c = min(max(chapter ?? live.progress?.chapter ?? 0, 0), max(live.chapters.count - 1, 0))
            let pg = (live.progress?.chapter == c) ? (live.progress?.page ?? 0) : 0
            ReaderView(book: live, chapterIndex: c, startPage: pg).environment(lib)   // @State 只在第一次定起点；之后页数补全时拿到新的 book
        } else {
            Color.black.ignoresSafeArea().onAppear { dismiss() }
        }
    }
}
