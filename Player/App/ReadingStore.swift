import SwiftUI
import UIKit
import ImageIO
import PDFKit
import CryptoKit
import Compression

// MARK: - 阅读（漫画 + 电子书）1.23.185
// 单独的通道：自己的库文件（Application Support/Reading）、自己的扫描队列、自己的封面缓存（Caches/reading-covers）、
// 自己的文件缓存（Caches/reading-files）、自己的进度和设置（UserDefaults 前缀 reading.）。
// 不读写影视 / 音乐 / 有声书的任何数据，阅读页面也不观察 LibraryStore / MusicStore。

enum ReadKind: String, Codable, CaseIterable, Identifiable {
    case comic, ebook
    var id: String { rawValue }
    var title: String { self == .comic ? "漫画" : "电子书" }
    var icon: String { self == .comic ? "book.pages" : "book.closed" }
}

enum ReadFormat: String, Codable {
    case zip, rar, pdf, images, epub, txt
    var badge: String {
        switch self {
        case .zip: return "CBZ"
        case .rar: return "CBR"
        case .pdf: return "PDF"
        case .images: return "图片"
        case .epub: return "EPUB"
        case .txt: return "TXT"
        }
    }
    static func comic(_ f: RemoteFile) -> ReadFormat? {
        switch f.ext {
        case "cbz", "zip": return .zip
        case "pdf": return .pdf
        case "cbr", "rar": return .rar      // 1.23.217 用系统 libarchive 读 RAR4 / RAR5
        default: return nil
        }
    }
    /// 1.23.217 RAR 已支持：只有分卷的后续卷（.part2.rar / .r00）不入库
    static func isUnsupportedComic(_ f: RemoteFile) -> Bool { !f.isDir && ReadRar.looksMultiVolume(f.name) }
    static func ebook(_ f: RemoteFile) -> ReadFormat? {
        switch f.ext {
        case "epub", "kepub": return .epub
        case "pdf": return .pdf
        case "txt": return .txt
        default: return nil
        }
    }
}

/// 延时执行（主线程）
enum ReadAfter {
    static func run(_ sec: Double, _ f: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(sec * 1_000_000_000))
            f()
        }
    }
}

enum ReadExt {
    static let images: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "heif", "avif", "tif", "tiff"]
    static func isImage(_ name: String) -> Bool { images.contains((name as NSString).pathExtension.lowercased()) }
    static func natural(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
    static func isReadable(_ f: RemoteFile) -> Bool { !f.isDir && (ReadFormat.comic(f) != nil || ReadFormat.ebook(f) != nil) }
    static func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

struct ReadChapter: Codable, Hashable, Identifiable {
    var id: String { file.id }
    var title: String
    var file: RemoteFile       // 压缩包 / PDF / 电子书文件，或者图片文件夹
    var format: ReadFormat
    var section: String? = nil     // 1.23.196 系列文件夹下的子文件夹名（单行本 / 连载 / 番外…）
    var sid: UUID? = nil           // 1.23.214 跨来源合并进来的话：它自己的文件源
}

struct ReadBook: Codable, Hashable, Identifiable {
    var id: String
    var kind: ReadKind
    var title: String
    var sourceId: UUID
    var folderId: String
    var chapters: [ReadChapter]
    var added: Date
    var author: String? = nil          // 1.23.194 EPUB OPF / PDF / Calibre metadata.opf
    var coverFile: RemoteFile? = nil   // 1.23.194 Calibre cover.jpg
    var format: ReadFormat { chapters.first?.format ?? .zip }
    var isSeries: Bool { chapters.count > 1 }
}

struct ReadFolder: Codable, Hashable, Identifiable {
    var sourceId: UUID
    var sourceName: String
    var dir: RemoteFile?
    var kind: ReadKind
    var id: String { sourceId.uuidString + "|" + (dir?.id ?? "/") }
    var name: String { dir?.name ?? sourceName }
}

struct ReadProgress: Codable, Hashable {
    var chapter: Int = 0
    var page: Int = 0          // 漫画页 / PDF 页
    var pages: Int = 0
    var fraction: Double = 0   // 电子书：章节内位置 0…1
    var percent: Double = 0    // 整本 0…1
    var updated = Date()
    var direction: String? = nil   // 漫画：rtl / ltr / vertical / double
    var chapterFileId: String? = nil   // 1.23.198 章节文件 id：重新分组 / 增删话后先按它定位
    /// 按 chapterFileId 找章节，找不到再用下标
    func chapterIndex(in b: ReadBook) -> Int {
        if let fid = chapterFileId, let i = b.chapters.firstIndex(where: { $0.file.id == fid }) { return i }
        return min(max(0, chapter), max(0, b.chapters.count - 1))
    }
}

struct ReadBookmark: Codable, Hashable, Identifiable {
    var id = UUID()
    var chapter: Int
    var fraction: Double
    var page: Int = 0
    var label: String
    var date = Date()
}

// MARK: - Store

/// 941 存档代次（锁保护）：后台写队列可直接复检，不再 main.sync——
/// flush 要进同一串行队列 sync 等待，后台任务若再 main.sync 会与主线程互等死锁
private final class ReadingSaveGen941: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    func isCurrent(_ gen: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return gen == value }
}

@MainActor
final class ReadingStore: ObservableObject {
    static let shared = ReadingStore()

    @Published private(set) var books: [ReadBook] = []
    @Published private(set) var folders: [ReadFolder] = [] { didSet { ReadDirs.set(folders) } }
    @Published private(set) var status: String?
    /// 1.23.212：状态属于哪个频道（漫画/电子书），只在自己的页面显示
    @Published private(set) var statusKind: ReadKind?
    /// 933 上一轮队列的最终结果（失败/部分失败也留着，不再 status 一清就无处看）
    @Published private(set) var lastResult933: String?
    /// 937 阅读库文件损坏提示（已备份原件/抢救结果）；备份失败时对应文件暂停写入
    @Published private(set) var corruptNotice937: String?
    private var blockedFiles937: Set<String> = []
    private let libGen937 = ReadingSaveGen941()   // 941 锁保护代次（后台复检不占主线程）
    private let progGen941 = ReadingSaveGen941()  // 941 进度/书签补代次（此前无代次，旧快照可盖 flush）
    private static let writeQueue937 = DispatchQueue(label: "reading.write937", qos: .utility)
    /// 进度不发布（阅读时每翻一页都改，不让书架跟着重绘）；关掉阅读器时 touch() 一次
    private(set) var progress: [String: ReadProgress] = [:]
    private(set) var bookmarks: [String: [ReadBookmark]] = [:]

    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Reading", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static var libFile: URL { dir.appendingPathComponent("library.json") }
    private static var progFile: URL { dir.appendingPathComponent("progress.json") }
    private static var markFile: URL { dir.appendingPathComponent("bookmarks.json") }

    private struct Saved: Codable { var folders: [ReadFolder]; var books: [ReadBook] }

    /// 937 损坏文件处理：备份原件（带时间戳、永不自动删）+ 明说；备份失败则暂停写该文件，绝不静默清库覆盖
    private func noteCorrupt937(_ url: URL, _ what: String, salvaged: Int) {
        do {
            let bak = try YUECorruptBackup937.backup(url)
            let msg = "\(what)文件损坏，已备份原件（\(bak?.lastPathComponent ?? "备份")），抢救回 \(salvaged) 条。备份不会自动删除。"
            corruptNotice937 = msg; lastResult933 = msg
        } catch {
            blockedFiles937.insert(url.lastPathComponent)
            let msg = "\(what)文件损坏且备份失败（\(error.localizedDescription)），已暂停写入以免覆盖原件，抢救回 \(salvaged) 条。"
            corruptNotice937 = msg; lastResult933 = msg
        }
    }

    /// 940 匹配锁定表（meta.json）等外部文件损坏时借同一提示通道明说
    func noteCorrupt940(_ msg: String) {
        corruptNotice937 = msg; lastResult933 = msg
    }

    private init() {
        let dec = JSONDecoder()
        // 937 C1：文件在但解不出 = 损坏，备份+逐条抢救+明说；不再静默当空库、更不让下一次 save 覆盖原件
        if let d = try? Data(contentsOf: Self.libFile) {
            if let s = try? dec.decode(Saved.self, from: d) { folders = s.folders; books = s.books }
            else {
                let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
                func items<T: Decodable>(_ key: String, _ t: T.Type) -> [T] {
                    (obj?[key] as? [Any] ?? []).compactMap { v in
                        (try? JSONSerialization.data(withJSONObject: v)).flatMap { try? dec.decode(t, from: $0) }
                    }
                }
                folders = items("folders", ReadFolder.self)
                books = items("books", ReadBook.self)
                noteCorrupt937(Self.libFile, "阅读书库", salvaged: books.count)
            }
        } else if FileManager.default.fileExists(atPath: Self.libFile.path) {
            blockedFiles937.insert(Self.libFile.lastPathComponent)
            corruptNotice937 = "阅读书库文件读不出来，已暂停写入以免覆盖原件，请重启 App 再试。"
            lastResult933 = corruptNotice937
        }
        applyTitles()
        ReadDirs.set(folders)
        if let d = try? Data(contentsOf: Self.progFile) {
            if let p = try? dec.decode([String: ReadProgress].self, from: d) { progress = p }
            else {
                let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
                for (k, v) in obj {
                    if let data = try? JSONSerialization.data(withJSONObject: v),
                       let p = try? dec.decode(ReadProgress.self, from: data) { progress[k] = p }
                }
                noteCorrupt937(Self.progFile, "阅读进度", salvaged: progress.count)
            }
        }
        if let d = try? Data(contentsOf: Self.markFile) {
            if let m = try? dec.decode([String: [ReadBookmark]].self, from: d) { bookmarks = m }
            else {
                let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
                for (k, v) in obj {
                    if let data = try? JSONSerialization.data(withJSONObject: v),
                       let m = try? dec.decode([ReadBookmark].self, from: data) { bookmarks[k] = m }
                }
                noteCorrupt937(Self.markFile, "阅读书签", salvaged: bookmarks.count)
            }
        }
        // 937 C2：进后台/终止前刷盘（此前 flushNow 无人调用，防抖中的进度靠运气）
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.willTerminateNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushNow() }
            }
        }
        ReadingCache.trimSoon(delay: 20)      // 1.23.198 启动后按上限清一次
        // 1.23.214 漫画封面改规则（跳过白页 / 内页，系列取第 1 话）：旧封面重新生成一次
        if !UserDefaults.standard.bool(forKey: "reading.cover.v214") {
            UserDefaults.standard.set(true, forKey: "reading.cover.v214")
            for b in books where b.kind == .comic { ReadingCovers.forget(b.id) }
        }
        // 1.23.198 一次性：CBR / RAR 暂不支持，从阅读库里拿掉（以后扫描也跳过）
        if !UserDefaults.standard.bool(forKey: "reading.cbr.drop.v1") {
            UserDefaults.standard.set(true, forKey: "reading.cbr.drop.v1")
            var changed = false
            books = books.compactMap { b in
                guard b.chapters.contains(where: { $0.format == .rar }) else { return b }
                changed = true
                var n = b; n.chapters.removeAll { $0.format == .rar }
                return n.chapters.isEmpty ? nil : n
            }
            if changed { saveLibrary() }
        }
        // 1.23.194 一次性：清掉 123 把 .epub 报成文件夹时扫出来的 calibre_bookmarks 等假书，重扫受影响的阅读文件夹
        let flag = "reading.calibre.fix.v1"
        if !UserDefaults.standard.bool(forKey: flag) {
            UserDefaults.standard.set(true, forKey: flag)
            let bad = books.filter { $0.kind == .ebook && $0.chapters.contains { ReadingScanner.isSidecar($0.file.name) } }
            if !bad.isEmpty {
                let ids = Set(bad.map(\.id)), fids = Set(bad.map(\.folderId))
                books.removeAll { ids.contains($0.id) }
                saveLibrary()
                let fs = folders.filter { fids.contains($0.id) }
                ReadAfter.run(3) { [weak self] in fs.forEach { self?.enqueue($0) } }
            }
        }
        // 1.23.195 一次性：漫画按新的系列名规则重新分组（重扫全部漫画文件夹；进度按系列接上）
        let flag2 = "reading.comic.regroup.v3"     // 1.23.196 v3：子文件夹分段
        if !UserDefaults.standard.bool(forKey: flag2) {
            UserDefaults.standard.set(true, forKey: flag2)
            let fs = folders.filter { $0.kind == .comic }
            if !fs.isEmpty { ReadAfter.run(4) { [weak self] in fs.forEach { self?.enqueue($0) } } }
        }
        // 1.23.203 一次性：漫画同文件夹共同前缀合并（Carnet de Voyage …）、电子书同名多格式 / 分卷合并；进度、书签按文件 id 搬过去
        let flag3 = "reading.regroup.v4"
        if !UserDefaults.standard.bool(forKey: flag3) {
            UserDefaults.standard.set(true, forKey: flag3)
            UserDefaults.standard.set(true, forKey: flag2)
            let fs = folders
            if !fs.isEmpty { ReadAfter.run(5) { [weak self] in fs.forEach { self?.enqueue($0) } } }
        }
    }

    /// 1.23.194 电子书作者 / 书名（EPUB OPF、PDF 元数据）
    func setInfo(_ id: String, title: String?, author: String?) {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return }
        var b = books[i]
        if let a = author, !a.isEmpty, b.author == nil { b.author = a }
        if let t = title?.trimmingCharacters(in: .whitespaces), !t.isEmpty, b.kind == .ebook, b.coverFile == nil { b.title = t }
        guard b != books[i] else { return }
        books[i] = b
        saveLibrary()
    }

    // MARK: 1.23.213 改名（重新扫描也保留）/ 从阅读库删除单本或系列里的一卷

    private static let titleKey = "reading.titles"
    func rename(_ id: String, _ t: String) {
        var m = UserDefaults.standard.dictionary(forKey: Self.titleKey) as? [String: String] ?? [:]
        m[id] = t
        UserDefaults.standard.set(m, forKey: Self.titleKey)
        saveLibrary()
    }
    /// 875 reading 域：改名墓碑撤回。只删改名表项——原名已被 applyTitles
    /// 覆盖进 books 并落盘，本机无原名副本，显示名要等重扫才 revert（降级）。
    func removeTitle875(_ id: String) {
        var m = UserDefaults.standard.dictionary(forKey: Self.titleKey) as? [String: String] ?? [:]
        guard m[id] != nil else { return }
        m[id] = nil
        UserDefaults.standard.set(m, forKey: Self.titleKey)
        saveLibrary()
    }
    private func applyTitles() {
        guard let m = UserDefaults.standard.dictionary(forKey: Self.titleKey) as? [String: String], !m.isEmpty else { return }
        var arr = books
        var changed = false
        for i in arr.indices {
            if let t = m[arr[i].id], arr[i].title != t { arr[i].title = t; changed = true }
            for j in arr[i].chapters.indices {
                if let t = m[arr[i].id + "#" + arr[i].chapters[j].file.id], arr[i].chapters[j].title != t { arr[i].chapters[j].title = t; changed = true }
            }
        }
        if changed { books = arr }
    }
    // 937 网盘电子书删除墓碑：删掉的书/卷记下来，重扫同一文件夹不再扫回来；
    // 用户明确重新添加该文件夹（add）或重新导入（addImported）才清除。只管电子书，不动漫画。
    private static let tombKey937 = "reading.ebookTombstones937"
    private var tombstones937: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: Self.tombKey937) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.tombKey937) }
    }
    private func addTombstone937(_ key: String, folderId: String) {
        var m = tombstones937
        m[key] = folderId
        if m.count > 5000 { for k in Array(m.keys.prefix(m.count - 5000)) { m[k] = nil } }
        tombstones937 = m
    }
    private func clearTombstones937(folderId: String) {
        var m = tombstones937
        let before = m.count
        m = m.filter { $0.value != folderId }
        if m.count != before { tombstones937 = m }
    }

    func removeEbook(_ id: String) {
        if let b = book(id) { removeBook(b); return }
        guard let h = id.range(of: "#") else { return }
        let sid = String(id[..<h.lowerBound]), fid = String(id[h.upperBound...])
        guard let i = books.firstIndex(where: { $0.id == sid }) else { return }
        if books[i].chapters.count <= 1 { removeBook(books[i]); return }
        addTombstone937(id, folderId: books[i].folderId)   // 937 删这一卷：重扫不回来
        books[i].chapters.removeAll { $0.file.id == fid }
        progress[id] = nil; bookmarks[id] = nil
        saveLibrary(); saveProgressSoon()
    }

    private func saveLibrary() {
        guard !blockedFiles937.contains(Self.libFile.lastPathComponent) else { return }   // 937 损坏未备份：不覆盖原件
        applyTitles()
        let s = Saved(folders: folders, books: books)
        let url = Self.libFile
        let gen = libGen937.next()
        let genBox941 = libGen937
        // 941 串行队列+锁代次复检（不 main.sync，flush 在同队列 sync 等待不死锁）：
        // 排队中的旧快照作废；已在写的旧快照写完后 flush 的新快照才落盘
        Self.writeQueue937.async {
            guard genBox941.isCurrent(gen), let d = try? JSONEncoder().encode(s) else { return }
            try? d.write(to: url, options: .atomic)
        }
    }
    private var progSave: Task<Void, Never>?
    private func saveProgressSoon() {
        progSave?.cancel()
        progSave = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self, !Task.isCancelled else { return }
            let p = self.progress, m = self.bookmarks
            let pf = Self.progFile, mf = Self.markFile
            let blocked = self.blockedFiles937
            // 941 进度/书签补代次：快照取好时领代次，写前复检，排队中的旧进度不盖 flush 的新进度
            let gen = self.progGen941.next()
            let genBox941 = self.progGen941
            Self.writeQueue937.async {
                guard genBox941.isCurrent(gen) else { return }
                if !blocked.contains(pf.lastPathComponent),
                   let d = try? JSONEncoder().encode(p) { try? d.write(to: pf, options: .atomic) }
                if !blocked.contains(mf.lastPathComponent),
                   let d = try? JSONEncoder().encode(m) { try? d.write(to: mf, options: .atomic) }
            }
        }
    }

    func list(_ k: ReadKind) -> [ReadBook] { k == .comic ? merged().list.filter { $0.kind == k } : books.filter { $0.kind == k } }
    func book(_ id: String) -> ReadBook? {
        let m = merged()
        let pid = m.owner[id] ?? id
        if let b = m.byId[pid] { return b }
        return books.first { $0.id == id }
    }

    // MARK: 1.23.214 同名漫画跨文件夹 / 跨来源合并（只在显示层；存的 books 不变，重扫不丢）

    private struct MergedView { var sig: Int; var list: [ReadBook]; var byId: [String: ReadBook]; var members: [String: [String]]; var owner: [String: String] }
    private var mergedCache: MergedView?
    private func merged() -> MergedView {
        var h = Hasher()
        for b in books where b.kind == .comic { h.combine(b.id); h.combine(b.chapters.count); let m = ReadingMeta.shared.meta(b.id); h.combine(m?.ci?.series); h.combine(m?.subject); h.combine(m?.anilist) }
        let sig = h.finalize()
        if let c = mergedCache, c.sig == sig { return c }
        // 分组键：ComicInfo Series / 规整后的名字；同一个在线作品（Bangumi / AniList id）的也并到一起
        var groups: [String: [Int]] = [:]
        var order: [String] = []
        var byOid: [String: String] = [:]
        var alias: [String: String] = [:]
        func root(_ k: String) -> String { var k = k; while let a = alias[k] { k = a }; return k }
        for (i, b) in books.enumerated() where b.kind == .comic {
            var k = ReadName.norm(ReadingMeta.displayTitle(b))
            guard !k.isEmpty else { continue }
            k = root(k)
            let m = ReadingMeta.shared.meta(b.id)
            let oid = m?.subject.map { "b\($0)" } ?? m?.anilist.map { "a\($0)" }
            if let o = oid {
                if let g = byOid[o].map(root), g != k {
                    if let mine = groups[k] { groups[g, default: []] += mine; groups[k] = nil; order.removeAll { $0 == k } }
                    alias[k] = g
                    k = g
                } else { byOid[o] = k }
            }
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(i)
        }
        var absorbed = Set<String>()
        var replace: [String: ReadBook] = [:]
        var members: [String: [String]] = [:]
        var owner: [String: String] = [:]
        func ckey(_ c: ReadChapter) -> String {
            let o = ReadName.order(c.title)
            return o.1 == .greatestFiniteMagnitude ? "f|" + c.file.id : "\(o.0)|\(o.1)"
        }
        for k in order {
            guard let idx = groups[k], idx.count > 1 else { continue }
            let sorted = idx.sorted { books[$0].chapters.count > books[$1].chapters.count }
            var p = books[sorted[0]]
            var seen = Set(p.chapters.map(ckey))
            for j in sorted.dropFirst() {
                let o = books[j]
                for var c in o.chapters {
                    let kk = ckey(c)
                    if seen.contains(kk) { continue }
                    seen.insert(kk)
                    if c.sid == nil, o.sourceId != p.sourceId { c.sid = o.sourceId }
                    p.chapters.append(c)
                }
                absorbed.insert(o.id)
                owner[o.id] = p.id
            }
            if !p.chapters.contains(where: { $0.section != nil }) {
                let keyed = p.chapters.enumerated().map { ($0.offset, ReadName.order($0.element.title), $0.element) }
                p.chapters = keyed.sorted { a, b in
                    if a.1.0 != b.1.0 { return a.1.0 < b.1.0 }
                    if a.1.1 != b.1.1 { return a.1.1 < b.1.1 }
                    return a.0 < b.0
                }.map(\.2)
            }
            members[p.id] = sorted.map { books[$0].id }
            replace[p.id] = p
        }
        let list = books.compactMap { absorbed.contains($0.id) ? nil : (replace[$0.id] ?? $0) }
        var byId: [String: ReadBook] = [:]
        for b in list { byId[b.id] = b }
        let v = MergedView(sig: sig, list: list, byId: byId, members: members, owner: owner)
        mergedCache = v
        return v
    }

    func prog(_ id: String) -> ReadProgress? { progress[id] }
    func setProgress(_ id: String, _ p: ReadProgress) {
        var p = p; p.updated = Date()
        if let b = book(id), b.chapters.indices.contains(p.chapter) { p.chapterFileId = b.chapters[p.chapter].file.id }
        progress[id] = p
        rollUp(id, p)
        saveProgressSoon()
    }
    func clearProgress(_ id: String) {
        progress[id] = nil
        if book(id)?.kind == .ebook { for k in progress.keys where k.hasPrefix(id + "#") { progress[k] = nil } }   // 1.23.203 电子书系列：各卷进度一起清
        saveProgressSoon(); objectWillChange.send()
    }
    /// 1.23.203 电子书系列：某一卷（id = 系列 id#文件 id）的进度 → 系列进度（当前卷 + 整体百分比）
    private func rollUp(_ vid: String, _ p: ReadProgress) {
        guard let h = vid.range(of: "#") else { return }
        let sid = String(vid[..<h.lowerBound]), fid = String(vid[h.upperBound...])
        guard let s = book(sid), s.kind == .ebook, s.isSeries, let i = s.chapters.firstIndex(where: { $0.file.id == fid }) else { return }
        var q = progress[sid] ?? ReadProgress()
        q.chapter = i; q.chapterFileId = fid; q.fraction = 0; q.page = 0; q.pages = 0
        q.percent = min(1, (Double(i) + min(1, p.percent)) / Double(s.chapters.count))
        q.updated = p.updated
        progress[sid] = q
    }
    func markFinished(_ b: ReadBook) {
        var p = progress[b.id] ?? ReadProgress()
        p.chapter = max(0, b.chapters.count - 1); p.percent = 1; p.fraction = 1
        if p.pages > 0 { p.page = p.pages - 1 }
        setProgress(b.id, p); objectWillChange.send()
    }
    /// 关掉阅读器后让书架刷新「继续阅读」
    func touch() { objectWillChange.send() }

    func marks(_ id: String) -> [ReadBookmark] { bookmarks[id] ?? [] }
    /// 1.23.198 退到后台：进度 / 书签立即写盘；937 连书库一起刷、损坏未备份的文件不覆盖
    /// 941 进同一串行队列并等待（书库+进度/书签都领新代次）：已在写的旧快照先写完、
    /// 排队的旧快照复检作废，最新最后落盘——此前主线程直写会与后台旧写竞态被旧覆盖
    func flushNow() {
        progSave?.cancel(); progSave = nil
        let libGen = libGen937.next()
        let progGen = progGen941.next()
        let libBox941 = libGen937, progBox941 = progGen941
        applyTitles()
        let s = Saved(folders: folders, books: books)
        let p = progress, m = bookmarks
        let blocked = blockedFiles937
        let pf = Self.progFile, mf = Self.markFile, lf = Self.libFile
        Self.writeQueue937.sync {
            if progBox941.isCurrent(progGen) {
                if !blocked.contains(pf.lastPathComponent),
                   let d = try? JSONEncoder().encode(p) { try? d.write(to: pf, options: .atomic) }
                if !blocked.contains(mf.lastPathComponent),
                   let d = try? JSONEncoder().encode(m) { try? d.write(to: mf, options: .atomic) }
            }
            if libBox941.isCurrent(libGen), !blocked.contains(lf.lastPathComponent),
               let d = try? JSONEncoder().encode(s) { try? d.write(to: lf, options: .atomic) }
        }
    }
    func addMark(_ id: String, _ m: ReadBookmark) { bookmarks[id, default: []].append(m); saveProgressSoon() }
    func removeMark(_ id: String, _ mid: UUID) { bookmarks[id]?.removeAll { $0.id == mid }; saveProgressSoon() }

    func continueList(_ k: ReadKind) -> [(ReadBook, ReadProgress)] {
        var out: [(ReadBook, ReadProgress)] = []
        for b in list(k) { if let p = progress[b.id], p.percent < 0.999 { out.append((b, p)) } }
        return out.sorted { $0.1.updated > $1.1.updated }
    }

    // MARK: folders

    func folderKind(_ s: MediaSource, _ dir: RemoteFile?) -> ReadKind? {
        folders.first { $0.sourceId == s.id && $0.dir?.id == dir?.id }?.kind
    }

    @discardableResult
    func add(source: MediaSource, dir: RemoteFile?, kind: ReadKind) -> String {
        ReadChannel.leaveOthers(source, dir)     // 1.23.190 一个文件夹只属于一个频道：进阅读库 = 移出影视收藏 / 音乐库
        let f = ReadFolder(sourceId: source.id, sourceName: source.name, dir: dir, kind: kind)
        if kind == .ebook { clearTombstones937(folderId: f.id) }   // 937 明确重新添加文件夹：删过的书允许回来
        if let i = folders.firstIndex(where: { $0.id == f.id }) {
            folders[i] = f
            books.removeAll { $0.folderId == f.id && $0.kind != kind }
        } else {
            folders.append(f)
        }
        saveLibrary()
        enqueue(f)
        return "已添加到阅读库（\(kind.title)），正在扫描"
    }

    func remove(_ f: ReadFolder) {
        folders.removeAll { $0.id == f.id }
        let gone = books.filter { $0.folderId == f.id }
        books.removeAll { $0.folderId == f.id }
        for b in gone { ReadingCovers.forget(b.id) }
        saveLibrary()
    }

    /// 1.23.198 文件源被删除：这个源的阅读文件夹、书、进度、书签、信息、封面、下载的文件全部清掉
    func removeSource(_ sid: UUID) {
        let gone = books.filter { $0.sourceId == sid }
        let queuedGone933 = queue.filter { $0.sourceId == sid }
        folders.removeAll { $0.sourceId == sid }
        queue.removeAll { $0.sourceId == sid }
        for f in queuedGone933 { resolveWaiters933(f.id, "「\(f.name)」的文件源已删除，扫描已取消") }
        books.removeAll { $0.sourceId == sid }
        for b in gone { purge(b) }
        let tag = "|" + sid.uuidString + "|"
        for k in progress.keys where k.contains(tag) { progress[k] = nil }
        for k in bookmarks.keys where k.contains(tag) { bookmarks[k] = nil }
        saveLibrary(); saveProgressSoon()
    }

    /// 1.23.218 从「文件」导入的书入库
    func addImported(_ b: ReadBook) {
        var m = tombstones937; if m.removeValue(forKey: b.id) != nil { tombstones937 = m }   // 937 明确重新导入：清墓碑
        books.removeAll { $0.id == b.id }
        books.append(b)
        saveLibrary()
    }

    func removeBook(_ b: ReadBook) {
        let ids = Set(merged().members[b.id] ?? [b.id])
        // 937 电子书删了记墓碑（整本），重扫不回来；漫画不记（逻辑不动）
        for x in books where ids.contains(x.id) && x.kind == .ebook { addTombstone937(x.id, folderId: x.folderId) }
        if b.kind == .ebook { addTombstone937(b.id, folderId: b.folderId) }
        for x in books where ids.contains(x.id) { ReadImported.deleteFiles(x) }     // 1.23.218 本机导入的删副本
        if ids.count > 1 { for id in ids where id != b.id { progress[id] = nil; bookmarks[id] = nil; ReadingCovers.forget(id) } }
        books.removeAll { ids.contains($0.id) }
        progress[b.id] = nil; bookmarks[b.id] = nil
        ReadingCovers.forget(b.id)
        ReadNotes.shared.forget(b.id)
        saveLibrary(); saveProgressSoon()
    }

    func rescanAll() { for f in folders { enqueue(f) } }
    /// 1.23.212：下拉只刷新当前页面的类型
    func rescanAll(_ kind: ReadKind) { for f in folders where f.kind == kind { enqueue(f) } }

    // MARK: 1.23.189 和文件源同步（删除源文件 / 重新扫描 / 文件夹类型胶囊）

    /// 有层级路径的源（/a/b/c）才能按路径判断上下级；按 id 存路径的网盘只能比 id
    private static func hier(_ f: RemoteFile) -> Bool { f.path.hasPrefix("/") && f.path.count > 1 }
    /// child 就是 parent，或在 parent 下面
    private static func within(_ child: RemoteFile, _ parent: RemoteFile) -> Bool {
        if child.id == parent.id { return true }
        guard parent.isDir, hier(parent), hier(child) else { return false }
        let pre = parent.path.hasSuffix("/") ? parent.path : parent.path + "/"
        return child.path.hasPrefix(pre)
    }
    /// 两个文件夹按路径能确定互不包含
    private static func disjoint(_ a: RemoteFile, _ b: RemoteFile) -> Bool {
        guard hier(a), hier(b) else { return false }
        return !within(a, b) && !within(b, a)
    }

    /// 彻底移除一本：书 + 进度 + 书签 + 封面 + 下载的文件 / EPUB 解压 + 这本书的漫画设置
    private func purge(_ b: ReadBook) {
        progress[b.id] = nil; bookmarks[b.id] = nil
        ReadingCovers.forget(b.id)
        ReadingMeta.shared.forget([b.id])
        UserDefaults.standard.removeObject(forKey: "reading.fx.book." + b.id)
        Self.deleteFiles(b)
    }
    /// 下载的文件 / EPUB 解压目录
    private static func deleteFiles(_ b: ReadBook) {
        var files = b.chapters.filter { $0.format != .images }.map { ReadingFiles.localURL(b.sourceId, $0.file) }
        if let cf = b.coverFile { files.append(ReadingFiles.localURL(b.sourceId, cf)) }
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            for u in files {
                try? fm.removeItem(at: u)
                let ex = u.deletingLastPathComponent().appendingPathComponent("epub-" + u.deletingPathExtension().lastPathComponent, isDirectory: true)
                try? fm.removeItem(at: ex)
            }
        }
    }

    /// 网盘上删掉了文件 / 文件夹：阅读库里对应的书（或其中几话）、阅读文件夹一起移除。返回移除的本数
    @discardableResult
    func forgetRemote(source: UUID, file: RemoteFile) -> Int {
        let goneFolders = folders.filter { $0.sourceId == source && ($0.dir.map { Self.within($0, file) } ?? false) }
        let goneFolderIds = Set(goneFolders.map(\.id))
        var gone: [ReadBook] = []
        var next: [ReadBook] = []
        var trimmed = false
        for var b in books {
            guard b.sourceId == source else { next.append(b); continue }
            if goneFolderIds.contains(b.folderId) || b.id.hasSuffix("|" + file.id) { gone.append(b); continue }
            let keep = b.chapters.filter { !Self.within($0.file, file) }
            if keep.isEmpty { gone.append(b); continue }
            if keep.count != b.chapters.count {
                let firstChanged = keep.first?.file.id != b.chapters.first?.file.id
                b.chapters = keep
                if firstChanged { ReadingCovers.forget(b.id) }
                if var p = progress[b.id], p.chapter >= keep.count { p.chapter = keep.count - 1; progress[b.id] = p }
                trimmed = true
            }
            next.append(b)
        }
        guard !gone.isEmpty || trimmed || !goneFolders.isEmpty else {
            // 按 id 存路径的网盘看不出上下级：删的是文件夹，就把同一个源里可能包含它的阅读文件夹重扫一遍
            if file.isDir, !Self.hier(file) { for f in folders where f.sourceId == source && !(f.dir.map { Self.disjoint($0, file) } ?? false) { enqueue(f) } }
            return 0
        }
        let queuedGone933 = queue.filter { goneFolderIds.contains($0.id) }
        folders.removeAll { goneFolderIds.contains($0.id) }
        queue.removeAll { goneFolderIds.contains($0.id) }
        for f in queuedGone933 { resolveWaiters933(f.id, "「\(f.name)」已移除，扫描已取消") }
        books = next
        for b in gone { purge(b) }
        saveLibrary(); saveProgressSoon()
        return gone.count
    }

    /// 文件源里重新扫描某个文件夹：它下面的阅读文件夹、或包含它的阅读文件夹，用阅读自己的队列重扫（新增 / 删掉的书随之更新）
    @discardableResult
    func rescanUnder(source: MediaSource, dir: RemoteFile?) -> Int {
        var hit: [ReadFolder] = []
        for f in folders where f.sourceId == source.id {
            guard let d = dir, let fd = f.dir else { hit.append(f); continue }      // 整个源 / 阅读文件夹是根目录
            if Self.within(fd, d) || Self.within(d, fd) { hit.append(f); continue }
            // 按 id 的网盘：重扫的正好是某部漫画的文件夹 / 某一话
            if books.contains(where: { $0.folderId == f.id && ($0.id.hasSuffix("|" + d.id) || $0.chapters.contains { $0.file.id == d.id }) }) { hit.append(f) }
        }
        for f in hit { enqueue(f) }
        return hit.count
    }

    /// 文件夹类型胶囊：设为 漫画 / 电子书（nil = 移出阅读库）
    @discardableResult
    func setFolderKind(source: MediaSource, dir: RemoteFile?, kind: ReadKind?) -> String? {
        let cur = folders.first { $0.sourceId == source.id && $0.dir?.id == dir?.id }
        guard let kind else {
            guard let cur else { return nil }
            remove(cur)
            return "已移出阅读库"
        }
        if cur?.kind == kind { return "已在阅读库（\(kind.title)）" }
        return add(source: source, dir: dir, kind: kind)
    }

    // MARK: own scan queue

    private var queue: [ReadFolder] = []
    private var scanning = false
    private var waiters933: [String: [CheckedContinuation<String, Never>]] = [:]

    func enqueue(_ f: ReadFolder) {
        if !queue.contains(where: { $0.id == f.id }) { queue.append(f); ReadImport.shared.folder(f, .queued) }
        guard !scanning else { return }
        scanning = true
        Task { await runQueue() }
    }

    /// 933 入队并等这个文件夹扫完，返回真实结果（完成/部分/失败），调用方不再入队就报完成
    func enqueueAndWait933(_ f: ReadFolder) async -> String {
        await withCheckedContinuation { cont in
            // 945 continuation 闭包不继承 MainActor 隔离，本方法在主线程同步执行，assumeIsolated 安全
            MainActor.assumeIsolated {
                waiters933[f.id, default: []].append(cont)
                enqueue(f)
                // 已不在队列也不在扫（刚被移除等）：立刻回，不悬空
                if !scanning, !queue.contains(where: { $0.id == f.id }) {
                    resolveWaiters933(f.id, "「\(f.name)」没有进入扫描队列")
                }
            }
        }
    }
    private func resolveWaiters933(_ id: String, _ msg: String) {
        for c in waiters933.removeValue(forKey: id) ?? [] { c.resume(returning: msg) }
    }

    private func runQueue() async {
        var done933 = 0, failed933 = 0, partial933 = 0
        var lastMsg933: String? = nil
        while !queue.isEmpty {
            let f = queue.removeFirst()
            statusKind = f.kind
            status = "正在扫描「\(f.name)」…"
            ReadImport.shared.folder(f, .parsing)
            guard let src = SourceStore.shared.source(f.sourceId) else {
                ReadImport.shared.folder(f, .failed, error: "文件源已被删除")
                failed933 += 1
                lastMsg933 = "「\(f.name)」扫描失败：文件源已被删除"
                resolveWaiters933(f.id, lastMsg933!)
                continue
            }
            let p = SourceStore.shared.provider(for: src)
            do {
                let r = try await ReadingScanner.scan(p, f)
                let found = r.books
                let oldIds = Set(books.filter { $0.folderId == f.id }.map(\.id))
                merge(found, f, complete: r.complete, alias: r.alias, listed: r.listed, seen: r.seen)
                // 1.23.216 扫描详情：新书（漫画接着补全资料）
                for b in found where !oldIds.contains(b.id) {
                    let st = ReadingMeta.shared.meta(b.id)?.state
                    ReadImport.shared.book(b, b.kind == .comic && (st == nil || st == ReadMeta.State.none) ? .searchingMetadata : .completed)
                }
                for n in r.skipped { ReadImport.shared.file(n, f, error: ReadRarError.multiVolume.errorDescription ?? "分卷 RAR", stage: .skipped) }
                ReadImport.shared.folder(f, .completed)
                var st = "「\(f.name)」：\(found.count) 本"
                if !r.complete { st += "（部分子文件夹没读到，已保留原有的书）" }
                if r.unsupported > 0 { st += "，跳过 \(r.unsupported) 个分卷 RAR" }
                status = st
                done933 += 1
                if !r.complete { partial933 += 1 }
                lastMsg933 = r.complete ? "「\(f.name)」重新扫描完成：\(found.count) 本" : st
                resolveWaiters933(f.id, lastMsg933!)
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            } catch {
                status = "扫描失败：\(error.localizedDescription)"
                ReadImport.shared.folder(f, .failed, error: error.localizedDescription)
                failed933 += 1
                lastMsg933 = "「\(f.name)」扫描失败：\(error.localizedDescription)"
                resolveWaiters933(f.id, lastMsg933!)
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
        }
        // 933 队列收尾留最终结果：多夹汇总失败/部分，单夹就是它自己的结果
        if done933 + failed933 > 1 {
            lastResult933 = "阅读重新扫描结束：完成 \(done933) 个文件夹"
                + (partial933 > 0 ? "（\(partial933) 个部分没读到，已保留原有的书）" : "")
                + (failed933 > 0 ? "，失败 \(failed933) 个" : "")
        } else if let lastMsg933 {
            lastResult933 = lastMsg933
        }
        status = nil
        statusKind = nil
        scanning = false
        // 933 收尾瞬间新入队的别丢：scanning 已关但队列非空就接着跑
        if !queue.isEmpty { scanning = true; Task { await runQueue() } }
    }

    private func merge(_ found: [ReadBook], _ f: ReadFolder, complete: Bool, alias: [String: String] = [:], listed: Set<String> = [], seen: Set<String> = []) {
        guard folders.contains(where: { $0.id == f.id }) else { return }   // 扫描期间被移除了
        let old = Dictionary(books.filter { $0.folderId == f.id }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // 937 墓碑过滤：用户删掉的网盘电子书/卷，重扫不再回来（只电子书）
        let tombs937 = f.kind == .ebook ? tombstones937 : [:]
        let found937: [ReadBook] = tombs937.isEmpty ? found : found.compactMap { b in
            guard b.kind == .ebook else { return b }
            if tombs937[b.id] != nil { return nil }
            var b = b
            b.chapters.removeAll { tombs937[b.id + "#" + $0.file.id] != nil }
            return b.chapters.isEmpty ? nil : b
        }
        let fresh = found937.map { b -> ReadBook in var b = b; if let o = old[b.id] { b.added = o.added }; return b }
        // 1.23.193 以前每一卷 / 每一话单独一本：合成系列后把最近读的那一卷的进度接过来
        let sidStr = f.sourceId.uuidString
        for b in fresh where b.chapters.count > 1 && progress[b.id] == nil {
            var best: (Int, ReadProgress)?
            for (i, c) in b.chapters.enumerated() {
                if let p = progress["c|\(sidStr)|\(c.file.id)"], p.updated > (best?.1.updated ?? .distantPast) { best = (i, p) }
            }
            if let bb = best {
                let i = bb.0, p = bb.1
                var n = p
                n.chapter = i; n.fraction = 0
                let inner = p.pages > 0 ? Double(p.page + 1) / Double(p.pages) : p.percent
                n.percent = min(1, (Double(i) + inner) / Double(b.chapters.count))
                progress[b.id] = n
                saveProgressSoon()
            }
        }
        let freshIds = Set(fresh.map(\.id))
        // 1.23.198 书 id 变了（重新分组 / 改名）：按共同的章节文件把进度、书签、信息、封面、漫画设置搬到新 id
        var owner: [String: String] = [:]
        // 1.23.203 电子书系列：旧的单本进度搬到「系列 id#文件 id」那一卷；同书其它格式的文件跟着选中的那个
        let ebookSeries = f.kind == .ebook
        for b in fresh { for c in b.chapters { owner[c.file.id] = (ebookSeries && b.chapters.count > 1) ? b.id + "#" + c.file.id : b.id } }
        for (alt, keep) in alias { if owner[alt] == nil, let o = owner[keep] { owner[alt] = o } }
        var moved = Set<String>()
        for (oid, ob) in old where !freshIds.contains(oid) {
            guard let nid = ob.chapters.lazy.compactMap({ owner[$0.file.id] }).first, nid != oid else { continue }
            moved.insert(oid)
            migrate(oid, nid, ebookSeries ? nil : fresh.first { $0.id == nid })
            if ebookSeries, let p = progress[nid] { rollUp(nid, p) }
        }
        // 1.23.198 子文件夹没列出来（扫描不完整）：只增不删，旧书保留
        // 1.23.243 但所在文件夹这次列出来了、文件却不在了 → 网盘里删掉了，不再保留
        func gone(_ b: ReadBook) -> Bool {
            !b.chapters.isEmpty && b.chapters.allSatisfy { c in
                guard !seen.contains(c.file.id) else { return false }
                let pid = c.file.meta["pid"] ?? ""
                let ppath = (c.file.path as NSString).deletingLastPathComponent
                return (!pid.isEmpty && listed.contains(pid)) || (c.file.path.hasPrefix("/") && listed.contains(ppath))
            }
        }
        let kept = complete ? [] : old.values.filter { !freshIds.contains($0.id) && !moved.contains($0.id) && !gone($0) }
        if !complete {
            for (id, ob) in old where !freshIds.contains(id) && !moved.contains(id) && gone(ob) { ReadingCovers.forget(id); Self.deleteFiles(ob) }
        }
        books.removeAll { $0.folderId == f.id || freshIds.contains($0.id) }   // 1.23.194 同一文件夹 / 文件加两次不重复
        books.append(contentsOf: fresh + kept)
        // 1.23.189 重扫后不见了的书：封面、下载的文件清掉（进度留着，文件回来还能接着读）
        if complete {
            for (id, ob) in old where !freshIds.contains(id) && !moved.contains(id) { ReadingCovers.forget(id); Self.deleteFiles(ob) }
        }
        saveLibrary()
        if f.kind == .comic { ReadingMeta.shared.autoFill(fresh) }
    }

    private func migrate(_ from: String, _ to: String, _ nb: ReadBook?) {
        if var p = progress[from] {
            if progress[to] == nil || (progress[to]!.updated < p.updated) {
                if let nb, let fid = p.chapterFileId, let i = nb.chapters.firstIndex(where: { $0.file.id == fid }) { p.chapter = i }
                progress[to] = p
            }
            progress[from] = nil
        }
        if let m = bookmarks[from] { bookmarks[to, default: []] += m; bookmarks[from] = nil }
        ReadingMeta.shared.migrate(from, to)
        let fm = FileManager.default
        let a = ReadingCovers.file(from), b = ReadingCovers.file(to)
        if fm.fileExists(atPath: a.path) { if !fm.fileExists(atPath: b.path) { try? fm.moveItem(at: a, to: b) } else { try? fm.removeItem(at: a) } }
        ReadingCovers.forget(from, disk: false)
        let ud = UserDefaults.standard
        if let v = ud.object(forKey: "reading.fx.book." + from) {
            if ud.object(forKey: "reading.fx.book." + to) == nil { ud.set(v, forKey: "reading.fx.book." + to) }
            ud.removeObject(forKey: "reading.fx.book." + from)
        }
        saveProgressSoon()
    }
}

// MARK: - 1.23.190 阅读文件夹登记（线程安全，影视扫描在后台线程也要查）

enum ReadDirs {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var map: [String: ReadKind] = [:]
    nonisolated(unsafe) private static var paths: [UUID: [(String, ReadKind)]] = [:]
    static func set(_ fs: [ReadFolder]) {
        var m: [String: ReadKind] = [:]; var ps: [UUID: [(String, ReadKind)]] = [:]
        for f in fs { guard let d = f.dir, d.isDir else { continue }      // 整盘 / 单个文件不算
            m[f.sourceId.uuidString + ":" + d.id] = f.kind
            if d.path.hasPrefix("/"), d.path.count > 1 { ps[f.sourceId, default: []].append((d.path.hasSuffix("/") ? d.path : d.path + "/", f.kind)) }
        }
        lock.lock(); map = m; paths = ps; lock.unlock()
    }
    /// 这个文件夹本身登记成了 漫画 / 电子书
    static func kind(_ source: UUID, _ dirId: String) -> ReadKind? {
        lock.lock(); defer { lock.unlock() }
        return map[source.uuidString + ":" + dirId]
    }
    static func contains(_ source: UUID, _ dirId: String) -> Bool { kind(source, dirId) != nil }
    /// 本身或在某个阅读文件夹下面（按 id 存路径的网盘只能看本身）
    static func covers(_ source: UUID, _ dir: RemoteFile) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if map[source.uuidString + ":" + dir.id] != nil { return true }
        guard dir.path.hasPrefix("/"), let ps = paths[source] else { return false }
        let me = dir.path.hasSuffix("/") ? dir.path : dir.path + "/"
        return ps.contains { me.hasPrefix($0.0) }
    }
}

// MARK: - Scanner

@MainActor
enum ReadingScanner {
    /// 1.23.193 一话 / 一卷 + 它所在的文件夹链（最近的在前）
    private struct Entry { var chapter: ReadChapter; var chain: [RemoteFile] }
    private final class Acc {
        var entries: [Entry] = []
        var ebooks: [RemoteFile] = []
        var parent: [String: String] = [:]                 // 电子书 id → 所在文件夹 id
        var calibre: [String: (opf: RemoteFile?, cover: RemoteFile?)] = [:]
        var calls = 0
        var sid = UUID()
        var incomplete = false      // 1.23.198 有子文件夹列表出错 / 超过上限没走完
        var depthNoted940 = false   // 940 超深提示只报一次，不刷屏扫描详情
        var unsupported = 0         // 1.23.198 跳过的 CBR / RAR（1.23.217 起只剩分卷 RAR 的后续卷）
        var skipped: [String] = []
        // 1.23.243 扫描详情实时进度 + 已列出的文件夹 / 见到的文件（判断删掉的书）
        var folder: ReadFolder?
        var live = ReadImport.Live()
        var lastPush = Date.distantPast
        var listed = Set<String>()
        var seen = Set<String>()
        func found(_ name: String) {
            live.files += 1
            if !live.recent.contains(name) { live.recent.append(name); if live.recent.count > 30 { live.recent.removeFirst() } }
        }
        @MainActor func push(_ force: Bool = false) {
            guard let f = folder, force || Date().timeIntervalSince(lastPush) > 0.25 else { return }
            lastPush = Date(); ReadImport.shared.liveSet(f.id, live)
        }
        @MainActor func fail(_ name: String, _ msg: String, stage: ImportStage = .failed) {
            guard let f = folder else { return }
            ReadImport.shared.file(name, f, error: msg, stage: stage)
        }
    }
    struct Result { var books: [ReadBook]; var complete: Bool; var unsupported: Int; var alias: [String: String] = [:]; var skipped: [String] = []; var listed: Set<String> = []; var seen: Set<String> = [] }

    static func scan(_ p: SourceProvider, _ f: ReadFolder) async throws -> Result {
        let acc = Acc()
        acc.sid = f.sourceId
        acc.folder = f
        ReadImport.shared.liveStart(f.id)
        defer { ReadImport.shared.liveEnd(f.id) }
        if let d = f.dir, !d.isDir {
            // 直接添加的单个文件
            if f.kind == .comic, ReadFormat.isUnsupportedComic(d) { acc.unsupported += 1; acc.skipped.append(d.name) }
            else if f.kind == .comic, let fmt = ReadFormat.comic(d) { acc.entries.append(Entry(chapter: ReadChapter(title: d.baseName, file: d, format: fmt), chain: [])) }
            if f.kind == .ebook, ReadFormat.ebook(d) != nil { acc.ebooks.append(d) }
        } else {
            try await walk(p, f.dir, chain: [], depth: 0, kind: f.kind, acc)
        }
        let now = Date()
        var out: [ReadBook] = []
        let sid = f.sourceId
        if f.kind == .ebook {
            var opfs = 0
            var seen = Set<String>()
            for e in acc.ebooks {
                let fmt = ReadFormat.ebook(e) ?? .epub
                guard seen.insert(e.id).inserted else { continue }
                var b = ReadBook(id: "e|\(sid.uuidString)|\(e.id)", kind: .ebook, title: ReadName.cleanBook(e.baseName), sourceId: sid, folderId: f.id,
                                 chapters: [ReadChapter(title: e.baseName, file: e, format: fmt)], added: now)
                // Calibre 书目录：metadata.opf 补书名 / 作者，cover.jpg 当封面
                if let pid = acc.parent[e.id], let c = acc.calibre[pid] {
                    b.coverFile = c.cover
                    if let o = c.opf, opfs < 400, let d = try? await p.fetchData(o), let x = ReadXML.parse(d) {
                        opfs += 1
                        if let t = x.first("title")?.fullText.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { b.title = t }
                        let a = x.all("creator").map { $0.fullText.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                        if !a.isEmpty { b.author = a.joined(separator: "、") }
                    }
                }
                out.append(b)
            }
            let (merged, alias) = groupEbooks(out, sid)
            return Result(books: merged, complete: !acc.incomplete, unsupported: 0, alias: alias, listed: acc.listed, seen: acc.seen)
        }
        // 1.23.198 分组（大量 clean / norm）放到后台线程
        let es = acc.entries
        let groups = await Task.detached(priority: .userInitiated) { group(es, f) }.value
        for g in groups {
            let chs = ReadName.sortSectioned(g.chapters)
            if chs.count > 1 {
                out.append(ReadBook(id: "c|\(sid.uuidString)|\(g.key)", kind: .comic, title: g.title, sourceId: sid, folderId: f.id, chapters: chs, added: now))
            } else if let c = chs.first {
                out.append(ReadBook(id: "c|\(sid.uuidString)|\(c.file.id)", kind: .comic, title: g.title, sourceId: sid, folderId: f.id, chapters: [c], added: now))
            }
        }
        return Result(books: out, complete: !acc.incomplete, unsupported: acc.unsupported, skipped: acc.skipped, listed: acc.listed, seen: acc.seen)
    }

    /// 1.23.203 电子书合并：
    /// - 同一本书的多个文件（epub / azw3 / pdf / txt，或不同文件夹里的副本）→ 一张卡，打开时用最好的格式（epub > azw3/mobi > pdf > txt）
    /// - 分卷（1권 2권…、第1卷、上下册、vol.1、외전 / 番外 / 外传）→ 一部系列，详情页列出各卷，每卷打开自己的文件
    /// 返回 alias：没选中的格式文件 id → 选中的文件 id（迁移旧进度用）
    nonisolated static func groupEbooks(_ bs: [ReadBook], _ sid: UUID) -> ([ReadBook], [String: String]) {
        func rank(_ b: ReadBook) -> Int {
            guard let c = b.chapters.first else { return 9 }
            switch c.file.ext {
            case "epub", "kepub": return c.file.isDir ? 1 : 0
            case "azw3", "azw", "mobi": return 2
            case "pdf": return 3
            default: return 4
            }
        }
        var alias: [String: String] = [:]
        // 1) 同名（规整后）同作者 → 一本
        var volOrder: [String] = []
        var vols: [String: [ReadBook]] = [:]
        for b in bs {
            let n = ReadName.norm(b.title)
            let k = n.isEmpty ? "id:" + b.id : n + "|" + ReadName.norm(b.author ?? "")
            // 作者未知的并到同名已有作者的那组
            let key = (b.author == nil ? volOrder.first { $0.hasPrefix(n + "|") && !n.isEmpty } : nil) ?? k
            if vols[key] == nil { volOrder.append(key) }
            vols[key, default: []].append(b)
        }
        var singles: [ReadBook] = []
        for k in volOrder {
            guard let g = vols[k], !g.isEmpty else { continue }
            let best = g.enumerated().min { (rank($0.1), $0.0) < (rank($1.1), $1.0) }!.1
            var nb = best
            if nb.author == nil { nb.author = g.compactMap(\.author).first }
            if nb.coverFile == nil { nb.coverFile = g.compactMap(\.coverFile).first }
            for o in g where o.id != best.id { if let a = o.chapters.first?.file.id, let bf = best.chapters.first?.file.id { alias[a] = bf } }
            singles.append(nb)
        }
        // 2) 去掉卷号 / 外传标记后同名 → 系列
        var sOrder: [String] = []
        var series: [String: (title: String, items: [ReadBook])] = [:]
        for b in singles {
            let core = ReadName.bookCore(b.title)
            let n = ReadName.norm(core)
            let key = n.isEmpty ? "id:" + b.id : n + "|" + ReadName.norm(b.author ?? "")
            let k2 = (b.author == nil && !key.hasPrefix("id:") ? sOrder.first { $0.hasPrefix(n + "|") } : nil) ?? key
            if series[k2] == nil { sOrder.append(k2); series[k2] = (core, []) }
            series[k2]!.items.append(b)
        }
        var out: [ReadBook] = []
        for k in sOrder {
            guard let g = series[k] else { continue }
            if g.items.count == 1 { out.append(g.items[0]); continue }
            let sorted = g.items.sorted { a, b in
                let x = ReadName.order(a.title), y = ReadName.order(b.title)
                let xa = ReadName.isExtraVolume(a.title), ya = ReadName.isExtraVolume(b.title)
                if xa != ya { return !xa }
                return x != y ? (x.1 < y.1) : ReadExt.natural(a.title, b.title)
            }
            let chs = sorted.compactMap { b -> ReadChapter? in
                guard var c = b.chapters.first else { return nil }
                c.title = b.title
                return c
            }
            let f0 = sorted[0]
            var sb = ReadBook(id: "e|\(sid.uuidString)|s|" + ReadExt.hash(k), kind: .ebook, title: g.title, sourceId: sid, folderId: f0.folderId, chapters: chs, added: f0.added)
            sb.author = sorted.compactMap(\.author).first
            sb.coverFile = f0.coverFile
            out.append(sb)
        }
        return (out, alias)
    }

    /// 1.23.193 按系列合并：
    /// - 文件名只剩卷 / 话编号 → 归到最近一个有名字的上级文件夹（「戀影漸藍/1 第01話.cbz」「戀影漸藍/第01話/1.cbz」都算「戀影漸藍」）
    /// - 同一个文件夹里的几本名字去掉编号后大多一样 → 文件夹就是系列（文件夹名清洗后当书名）
    /// - 文件夹里是不同的书 → 按去掉编号后的文件名分组；只有一本的照常单独显示
    nonisolated private static func group(_ es: [Entry], _ f: ReadFolder) -> [(key: String, title: String, chapters: [ReadChapter])] {
        let rootTitle = ReadName.clean(f.name).isEmpty ? f.name : ReadName.clean(f.name)
        /// 最近一个名字清洗后不为空的文件夹
        func home(_ chain: [RemoteFile]) -> (key: String, title: String, isRoot: Bool) {
            for d in chain {
                let t = ReadName.clean(d.name)
                if !t.isEmpty { return (d.id, t, f.dir?.id == d.id) }
            }
            return (f.dir?.id ?? "/", rootTitle, true)
        }
        /// 1.23.196 这一话在系列文件夹下的哪个子文件夹（系列文件夹的直接子文件夹名）
        func section(_ e: Entry, _ hk: String) -> String? {
            guard let i = e.chain.firstIndex(where: { $0.id == hk }), i > 0 else { return nil }
            return e.chain[i - 1].name
        }
        var rawName: [String: String] = [:]
        for e in es { for d in e.chain { rawName[d.id] = d.name } }
        var order: [String] = []
        var out: [String: (title: String, chapters: [ReadChapter])] = [:]
        func put(_ key: String, _ title: String, _ c0: ReadChapter, _ e: Entry? = nil, _ hk: String? = nil) {
            var c = c0
            if let e, let hk { c.section = section(e, hk) }
            if out[key] == nil { order.append(key); out[key] = (title, []) }
            out[key]!.chapters.append(c)
        }
        var buckets: [String: (h: (key: String, title: String, isRoot: Bool), items: [(Entry, String)])] = [:]
        var bucketOrder: [String] = []
        for e in es {
            let h = home(e.chain)
            if buckets[h.key] == nil { bucketOrder.append(h.key); buckets[h.key] = (h, []) }
            buckets[h.key]!.items.append((e, ReadName.clean(e.chapter.title)))
        }
        for k in bucketOrder {
            guard let b = buckets[k] else { continue }
            let named = b.items.filter { !$0.1.isEmpty }
            for (e, c) in b.items where c.isEmpty {
                put(b.h.key, b.h.title, e.chapter, e, b.h.key)       // 只有编号
            }
            guard !named.isEmpty else { continue }
            // 按去掉编号后的名字分组
            var cores: [String] = []
            var byCore: [String: [(Entry, String)]] = [:]
            for it in named {
                let n = ReadName.norm(it.1)
                if byCore[n] == nil { cores.append(n) }
                byCore[n, default: []].append(it)
            }
            if cores.count == 1, let only = byCore[cores[0]] {
                // 整个文件夹是一部：文件夹名当书名（在添加的根文件夹里就用文件名里的系列名）
                let lone = only.count == 1 && named.count == b.items.count      // 文件夹里就这一本：照常用它自己的名字
                let title = (b.h.isRoot || lone) ? only[0].1 : b.h.title
                if out[b.h.key] != nil { out[b.h.key]!.title = title }
                for (e, _) in only { put(b.h.key, title, e.chapter, e, b.h.key) }
            } else {
                // 1.23.203 同一文件夹里的几本开头两个词以上一样（「Carnet de Voyage L'Inde」「Carnet de Voyage La Chine」…）→ 同一部
                let pre = ReadName.prefixClusters(named.map(\.1))
                if !b.h.isRoot, let top = pre.max(by: { $0.count < $1.count }), Double(top.count) >= Double(named.count) * 0.6 {
                    for (e, _) in b.items where !ReadName.clean(e.chapter.title).isEmpty { put(b.h.key, b.h.title, e.chapter, e, b.h.key) }
                    continue
                }
                var inPre: [Int: String] = [:]      // named 下标 → 前缀
                for c in pre { for i in c.idx { inPre[i] = c.title } }
                for (i, it) in named.enumerated() {
                    if let t = inPre[i] { put(b.h.key + "|p|" + ReadName.norm(t), t, it.0.chapter, it.0, b.h.key) }
                }
                let rest = Set(named.indices.filter { inPre[$0] == nil }.map { ReadName.norm(named[$0].1) })
                // 1.23.195 不在根上：名字里含文件夹名（或文件夹名含它）的都算这部漫画
                let fn = ReadName.norm(b.h.title)
                for n in cores where rest.contains(n) {
                    let same = !b.h.isRoot && fn.count >= 2 && (n.hasPrefix(fn) || fn.hasPrefix(n) || n.contains(fn))
                    for (e, c) in byCore[n] ?? [] {
                        if same { put(b.h.key, b.h.title, e.chapter, e, b.h.key) } else { put(b.h.key + "|" + n, c, e.chapter, e, b.h.key) }
                    }
                }
            }
        }
        // 1.23.195 不同文件夹 / 分组里规整后同名的（繁简、全半角、大小写、标点空格）合成一部
        var result: [(key: String, title: String, chapters: [ReadChapter])] = []
        var byNorm: [String: Int] = [:]
        for k in order {
            guard let v = out[k] else { continue }
            let n = ReadName.norm(v.title)
            if !n.isEmpty, let i = byNorm[n] ?? ReadName.extraBase(n).flatMap({ byNorm[$0] }) {
                // 1.23.196 别的文件夹（「XX 番外」）并进来：没分段的按它的文件夹名分段
                let fk = String(k.split(separator: "|").first ?? Substring(k))
                let sec = fk != result[i].key ? rawName[fk] : nil
                result[i].chapters += v.chapters.map { var c = $0; if c.section == nil { c.section = sec }; return c }
                continue
            }
            if !n.isEmpty { byNorm[n] = result.count }
            result.append((key: k, title: v.title, chapters: v.chapters))
        }
        // 1.23.233 「增补」那部排在本体前面：本体来了再把它并过去，本体当标题
        var drop = Set<Int>()
        for (j, r) in result.enumerated() {
            guard let b = ReadName.extraBase(ReadName.norm(r.title)), let i = byNorm[b], i != j, !drop.contains(i), !drop.contains(j) else { continue }
            let fk = String(r.key.split(separator: "|").first ?? Substring(r.key))
            result[i].chapters += r.chapters.map { var c = $0; if c.section == nil { c.section = rawName[fk] ?? r.title }; return c }
            drop.insert(j)
        }
        return result.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
    }

    private static func walk(_ p: SourceProvider, _ d: RemoteFile?, chain: [RemoteFile], depth: Int, kind: ReadKind, _ acc: Acc) async throws {
        acc.calls += 1
        if acc.calls > 3000 {
            if !acc.incomplete { acc.fail("文件夹太多", "超过 3000 个文件夹，后面的没读到") }
            acc.incomplete = true; return
        }
        acc.live.path = (chain.reversed().map(\.name) + [d?.name].compactMap { $0 }).joined(separator: " / ")
        acc.push()
        let items: [RemoteFile]
        do { items = try await p.list(d) } catch {
            if depth == 0 { throw error }
            acc.incomplete = true
            acc.fail(d?.name ?? "子文件夹", "读不到：\(error.localizedDescription)")
            return
        }
        acc.live.dirs += 1
        if let d { acc.listed.insert(d.id); acc.listed.insert(d.path) } else { acc.listed.insert("0"); acc.listed.insert("/") }
        for it in items { acc.seen.insert(it.id) }
        let sorted = items.filter { !$0.name.hasPrefix(".") && $0.name != "__MACOSX" }.sorted { ReadExt.natural($0.name, $1.name) }
        let dirs = sorted.filter(\.isDir)
        let here = d.map { [$0] + chain } ?? chain
        var skip = Set<String>()
        if kind == .ebook {
            // 1.23.194 解开的 EPUB 目录（有 mimetype / META-INF）= 一本书，不往里钻
            if let d, depth > 0, Self.explodedEpub(sorted) { acc.ebooks.append(d); acc.parent[d.id] = chain.first?.id; acc.found(d.baseName); acc.push(); return }
            let names = Set(sorted.map { $0.name.lowercased() })
            if let d, names.contains("metadata.opf") {
                acc.calibre[d.id] = (sorted.first { $0.name.lowercased() == "metadata.opf" }, sorted.first { !$0.isDir && ["cover.jpg", "cover.jpeg", "cover.png"].contains($0.name.lowercased()) })
            }
            for f in sorted {
                if Self.isSidecar(f.name) || f.name == "META-INF" { skip.insert(f.id); continue }
                guard Self.bookExts.contains(f.ext) else { continue }
                guard ReadFormat.ebook(f) != nil else { skip.insert(f.id); acc.fail(f.name, "暂不能读的格式", stage: .skipped); continue }     // mobi / azw3 暂不能读
                var b = f
                if f.isDir {
                    // 1.23.235 不再按大小判断（123 的文件夹也带 Size）：先列里面
                    // 解开的 EPUB → 保留文件夹（下载时整个拉）；列不出 / 空 → 网盘把文件报成了文件夹，按文件；
                    // 里面是别的东西 → 普通文件夹，照常往里扫；到了列表上限 → 标不完整，跳过
                    if acc.calls >= 3000 { acc.incomplete = true; skip.insert(f.id); continue }
                    acc.calls += 1
                    let inner = try? await p.list(f)
                    if let inner, Self.explodedEpub(inner) { skip.insert(f.id) }
                    else if f.meta["t123"] != "1", (inner ?? []).isEmpty { b.isDir = false; skip.insert(f.id) }
                    else { continue }
                } else { skip.insert(f.id) }
                acc.ebooks.append(b); acc.parent[b.id] = d?.id
                acc.found(b.baseName)
            }
        } else {
            let hasImages = sorted.contains { !$0.isDir && ReadExt.isImage($0.name) }
            if hasImages, let d {
                // 图片文件夹 = 一话；归到上级（添加的就是这个文件夹时它自己算一部）
                acc.entries.append(Entry(chapter: ReadChapter(title: d.name, file: d, format: .images), chain: depth == 0 ? [d] : chain))
                acc.found((chain.last ?? d).name)
            }
            for f0 in sorted {
                var f = f0
                // 1.23.198 网盘把 .cbz 报成文件夹：当文件处理，不往里钻
                if f.isDir {
                    // 1.23.235 123 自己说是文件夹（Type = 1）的不当文件，照常往里扫
                    guard f.ext == "cbz", f.meta["t123"] != "1" else { continue }
                    f.isDir = false; skip.insert(f0.id)
                }
                if ReadFormat.isUnsupportedComic(f) { acc.unsupported += 1; acc.skipped.append(f.name); continue }
                if let fmt = ReadFormat.comic(f) { acc.entries.append(Entry(chapter: ReadChapter(title: f.baseName, file: f, format: fmt), chain: here)); acc.found(depth == 0 ? f.baseName : (here.last?.name ?? f.baseName)) }
            }
        }
        acc.push()
        if depth < 6 {
            // 1.23.190 子文件夹自己登记在阅读库（另一种：漫画 ⇄ 电子书，或同类的单独条目）→ 交给它自己的扫描，这里不进
            for sub in dirs where ReadDirs.kind(acc.sid, sub.id) == nil && !skip.contains(sub.id) { try await walk(p, sub, chain: here, depth: depth + 1, kind: kind, acc) }
        } else {
            // 940 扫描深度超 6 层：没走到的子文件夹置 incomplete 并明说。
            // 原来静默截断还报 complete，merge 按「扫全了」把深层旧书当已删除误删；
            // incomplete 时 merge 只增不删（gone 判定也要求父文件夹被列出，深层书不会误判）
            let deeper = dirs.filter { ReadDirs.kind(acc.sid, $0.id) == nil && !skip.contains($0.id) }
            if !deeper.isEmpty {
                acc.incomplete = true
                if !acc.depthNoted940 {
                    acc.depthNoted940 = true
                    acc.fail(deeper[0].name, "文件夹太深（超过 6 层），里面的书这次没扫到；已有的书不会被删，把文件夹挪浅一点再刷新就能扫到")
                }
            }
        }
    }

    static let bookExts: Set<String> = ["epub", "kepub", "mobi", "azw3", "azw", "pdf", "txt"]
    nonisolated static func isSidecar(_ name: String) -> Bool {
        let n = name.lowercased()
        return n == "calibre_bookmarks.txt" || n == "metadata.opf" || n == ".caltrash" || n == "metadata.db" || n.hasPrefix("metadata_db_prefs") || n == "mimetype" || n == "container.xml"
    }
    static func explodedEpub(_ items: [RemoteFile]) -> Bool {
        items.contains { $0.name.lowercased() == "mimetype" && !$0.isDir } || items.contains { $0.isDir && $0.name == "META-INF" }
    }

    /// 名字去掉数字、括号和「第 话 卷 vol ch」之后大多一样 → 同一部的不同话
    static func seriesLike(_ names: [String]) -> Bool {
        let strip = try? NSRegularExpression(pattern: #"[0-9０-９零一二三四五六七八九十百千]+|第|话|話|回|卷|册|冊|集|章|vol\.?|ch\.?|chapter|ep\.?|[\s\-_.()（）\[\]【】]"#, options: [.caseInsensitive])
        var counts: [String: Int] = [:]
        for n in names {
            let s = strip?.stringByReplacingMatches(in: n, range: NSRange(n.startIndex..., in: n), withTemplate: "").lowercased() ?? n
            counts[s, default: 0] += 1
        }
        let top = counts.values.max() ?? 0
        return Double(top) >= Double(names.count) * 0.6
    }
}

// MARK: - 文件缓存（Caches/reading-files）

@MainActor
enum ReadingFiles {
    nonisolated static let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-files", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    // 937 HTTP 下载改走 ReadingDownload937（带进度/可取消），旧无进度 session 已删
    private static var inflight: [String: Task<URL, Error>] = [:]
    /// 937 下载进度回调（key=缓存文件名）；Double 为 0...1，nil=总量未知只能转圈
    private static var progressSinks937: [String: [@MainActor (Double?) -> Void]] = [:]
    private static func report937(_ key: String, _ frac: Double?) {
        for sink in progressSinks937[key] ?? [] { sink(frac) }
    }

    nonisolated static func localURL(_ sid: UUID, _ f: RemoteFile) -> URL {
        if sid == ReadImported.sid { return ReadImported.dir.appendingPathComponent(f.path) }     // 1.23.218 从「文件」导入的本机副本
        let e = f.ext.isEmpty ? "bin" : f.ext
        return dir.appendingPathComponent(ReadExt.hash(sid.uuidString + "|" + f.id) + "." + e)
    }

    /// 1.23.196 已下载到本地缓存（1.23.198 网盘报了大小的要大小一致）
    nonisolated static func isCached(_ sid: UUID, _ f: RemoteFile) -> Bool {
        let u = localURL(sid, f)
        let n = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard n > 0 else { return false }
        if f.isDir || f.size <= 0 || n == f.size { return true }
        // 1.23.235 解开的 EPUB 文件夹已整个拉下来（旧条目当成了文件，大小对不上）
        guard n == 8, let d = FileManager.default.contents(atPath: u.path), d == Data("exploded".utf8) else { return false }
        let root = u.deletingLastPathComponent().appendingPathComponent("epub-" + u.deletingPathExtension().lastPathComponent, isDirectory: true)
        return FileManager.default.fileExists(atPath: root.appendingPathComponent(".hark-done").path)
    }

    /// 1.23.198 解析失败：删掉缓存（下次重新下载）
    nonisolated static func invalidate(_ sid: UUID, _ f: RemoteFile) {
        if sid == ReadImported.sid { return }       // 本机导入的副本不删
        let u = localURL(sid, f)
        try? FileManager.default.removeItem(at: u)
        try? FileManager.default.removeItem(at: u.deletingLastPathComponent().appendingPathComponent("epub-" + u.deletingPathExtension().lastPathComponent, isDirectory: true))
    }

    /// 1.23.198 下载结果校验：大小 == 网盘报的大小，压缩包 / PDF 看魔数（错误页 / 截断的不缓存）
    nonisolated static func valid(_ u: URL, _ f: RemoteFile) -> Bool {
        let n = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard n > 0 else { return false }
        if f.size > 0, n != f.size { return false }
        guard let h = try? FileHandle(forReadingFrom: u) else { return false }
        defer { try? h.close() }
        let head = [UInt8](h.readData(ofLength: 1024))
        switch f.ext {
        case "cbz", "zip", "epub", "kepub": return head.count >= 2 && head[0] == 0x50 && head[1] == 0x4B
        case "pdf": return Data(head).range(of: Data("%PDF".utf8)) != nil
        default: return true
        }
    }

    /// 下载到本地缓存（已有就直接用）。937 onProgress937 报进度（nil=未知总量）；
    /// 调用方 Task 取消时下载一并取消（HTTP/SMB/解开目录逐项检查，fetchData 型源等它返回后丢弃）。
    static func local(_ sid: UUID, _ f: RemoteFile,
                      onProgress937: (@MainActor (Double?) -> Void)? = nil) async throws -> URL {
        let u = localURL(sid, f)
        if isCached(sid, f) { onProgress937?(1); ReadingCache.touch(u); return u }
        let key = u.lastPathComponent
        if let onProgress937 { progressSinks937[key, default: []].append(onProgress937) }
        defer { if onProgress937 != nil { progressSinks937[key] = nil } }
        if let t = inflight[key] {
            // 937 已在下载：等它，但本调用取消时不连带取消别人的下载，只放弃等待
            return try await withTaskCancellationHandler { try await t.value } onCancel: {}
        }
        guard let src = SourceStore.shared.source(sid) else { throw AppError.message("文件源已不存在") }
        let p = SourceStore.shared.provider(for: src)
        let smb = p as? SMBProvider
        // 1.23.198 网盘调用照旧在主线程发起（只 await，不阻塞），读写文件全部放到后台线程
        let t = Task<URL, Error> { @MainActor in try await fetch(p, smb, f, u, key937: key) }
        inflight[key] = t
        defer { inflight[key] = nil }
        let r = try await withTaskCancellationHandler { try await t.value } onCancel: { t.cancel() }
        ReadingCache.trimSoon(delay: 5)
        return r
    }

    private static func io<T: Sendable>(_ w: @escaping () throws -> T) async throws -> T {
        try await Task.detached(priority: .utility) { try w() }.value
    }
    private static func fetch(_ p: SourceProvider, _ smb: SMBProvider?, _ f: RemoteFile, _ u: URL, key937: String = "") async throws -> URL {
        let fm = FileManager.default
        if f.isDir {
            // 1.23.194 网盘里是解开的 EPUB 目录：整个拉到 ReadEpub 的解压目录，再写占位文件
            let root = u.deletingLastPathComponent().appendingPathComponent("epub-" + u.deletingPathExtension().lastPathComponent, isDirectory: true)
            try? fm.removeItem(at: root)
            var n = 0
            var totalBytes937: Int64 = 0
            var truncated = false
            func pull(_ d: RemoteFile, _ rel: String) async throws {
                for it in try await p.list(d) {
                    try Task.checkCancellation()   // 937 可取消
                    n += 1; if n > 3000 { truncated = true; return }
                    totalBytes937 += max(0, it.size)
                    if totalBytes937 > 2_147_483_648 { throw AppError.message("这本书解开后超过 2 GB，已停止下载") }   // 937 总量上限
                    report937(key937, nil)
                    let r = rel.isEmpty ? it.name : rel + "/" + it.name
                    if it.isDir { try await pull(it, r); continue }
                    let to = root.appendingPathComponent(r)
                    // 1.23.239 0 字节文件：直接写空文件，不走下载（123 这类文件可能本就没有 Etag）
                    if it.size == 0, p is Pan123Provider {
                        try await io { try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true); try Data().write(to: to, options: .atomic) }
                        continue
                    }
                    let d = try await p.fetchData(it)
                    try await io { try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true); try d.write(to: to, options: .atomic) }
                }
            }
            try await pull(f, "")
            // 1.23.198 超过 3000 项没拉完：不写完成标记，下次重来
            guard !truncated else { throw AppError.message("这本书的文件太多（超过 3000 个），没能完整下载") }
            try await io { try Data().write(to: root.appendingPathComponent(".hark-done")); try Data("exploded".utf8).write(to: u, options: .atomic) }
            return u
        }
        let part = u.appendingPathExtension("part")
        try? fm.removeItem(at: part)
        defer { try? fm.removeItem(at: part) }
        func finish() async throws -> URL {
            try await io {
                let fm = FileManager.default
                guard valid(part, f) else { try? fm.removeItem(at: part); throw AppError.message("下载的文件不完整或不是有效的「\(f.ext.uppercased())」，请稍后再试") }
                try? fm.removeItem(at: u)
                try fm.moveItem(at: part, to: u)
                return u
            }
        }
        if let smb {
            // 1.23.198 SMB 分块读、边读边写盘（不把整本读进内存）
            if f.size > 0 {
                fm.createFile(atPath: part.path, contents: nil)
                let h = try FileHandle(forWritingTo: part)
                defer { try? h.close() }
                var off: UInt64 = 0
                let total = UInt64(f.size), chunk = 4 * 1024 * 1024
                while off < total {
                    try Task.checkCancellation()
                    let d = try await smb.readRange(f, off, Int(min(UInt64(chunk), total - off)))
                    guard !d.isEmpty else { break }
                    try await io { try h.write(contentsOf: d) }
                    off += UInt64(d.count)
                    report937(key937, total > 0 ? Double(off) / Double(total) : nil)   // 937 下载进度
                }
                try? h.close()
            } else {
                let d = try await smb.fetchData(f)
                try await io { try d.write(to: part, options: .atomic) }
            }
            return try await finish()
        }
        // 1.23.235 旧扫描把 123 上解开的 EPUB 文件夹存成了文件：下载前问一次 123，是文件夹就整个拉
        if let p123 = p as? Pan123Provider, await p123.isFolder(f) {
            var d = f; d.isDir = true; d.meta["t123"] = "1"
            return try await fetch(p, smb, d, u, key937: key937)
        }
        let m = try await p.playable(f)
        if m.url.isFileURL {
            let src = m.url
            try await io { try FileManager.default.copyItem(at: src, to: part) }
            return try await finish()
        }
        var r = URLRequest(url: m.url)
        for (k, v) in m.headers { r.setValue(v, forHTTPHeaderField: k) }
        // 937 带进度的下载（delegate 报已下/总量，任务取消即取消下载）；总量未知时用文件大小兜底
        let dl937 = ReadingDownload937(expected: f.size) { frac in
            Task { @MainActor in report937(key937, frac) }
        }
        let (tmp, resp) = try await dl937.run(r)
        if let code = (resp as? HTTPURLResponse)?.statusCode, code >= 400 {
            try? fm.removeItem(at: tmp)
            // 有的源直链不给下载，退回 fetchData（在后台线程写盘）
            let d = try await p.fetchData(f)
            try await io { try d.write(to: part, options: .atomic) }
            return try await finish()
        }
        try fm.moveItem(at: tmp, to: part)
        return try await finish()
    }

    /// 图片文件夹：列出图片（自然排序）
    static func images(_ sid: UUID, _ dir: RemoteFile) async throws -> [RemoteFile] {
        guard let src = SourceStore.shared.source(sid) else { throw AppError.message("文件源已不存在") }
        let p = SourceStore.shared.provider(for: src)
        return try await p.list(dir).filter { !$0.isDir && ReadExt.isImage($0.name) && !$0.name.hasPrefix(".") }
            .sorted { ReadExt.natural($0.name, $1.name) }
    }
}


/// 937 带进度/可取消的 HTTP 下载（URLSessionDownloadDelegate）
final class ReadingDownload937: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let expected: Int64
    private let onProgress: @Sendable (Double?) -> Void
    private var cont: CheckedContinuation<(URL, URLResponse), Error>?
    private var task: URLSessionDownloadTask?
    private var session937: URLSession?
    private let lock = NSLock()
    init(expected: Int64, onProgress: @escaping @Sendable (Double?) -> Void) {
        self.expected = expected; self.onProgress = onProgress
    }
    func run(_ req: URLRequest) async throws -> (URL, URLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<(URL, URLResponse), Error>) in
                lock.lock(); cont = c; lock.unlock()
                let cfg = URLSessionConfiguration.default
                cfg.timeoutIntervalForRequest = 60
                cfg.timeoutIntervalForResource = 3600
                cfg.httpCookieStorage = nil
                let sess = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
                session937 = sess
                let t = sess.downloadTask(with: req)
                lock.lock(); task = t; lock.unlock()
                t.resume()
            }
        } onCancel: { [weak self] in self?.task?.cancel() }
    }
    private func finish(_ r: Result<(URL, URLResponse), Error>) {
        lock.lock(); let c = cont; cont = nil; lock.unlock()
        session937?.finishTasksAndInvalidate(); session937 = nil
        switch r { case .success(let v): c?.resume(returning: v); case .failure(let e): c?.resume(throwing: e) }
    }
    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expected
        onProgress(total > 0 ? min(1, Double(totalBytesWritten) / Double(total)) : nil)
    }
    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // 临时文件回调返回后即删：先拷到自己的临时位置再交回
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("hark-dl937-" + UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            finish(.success((dest, downloadTask.response ?? URLResponse())))
        } catch { finish(.failure(error)) }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}

// MARK: - 图片缩小（ImageIO，内存有上限）

enum ReadImage {
    /// 1.23.203 能不能解成图（只看头，不解码像素）
    static func canDecode(_ data: Data) -> Bool {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return false }
        return CGImageSourceGetCount(src) > 0 && CGImageSourceCopyPropertiesAtIndex(src, 0, nil) != nil
    }
    static func downsample(data: Data, maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return make(src, maxPixel)
    }
    static func downsample(url: URL, maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return make(src, maxPixel)
    }
    private static func make(_ src: CGImageSource, _ maxPixel: Int) -> UIImage? {
        let o: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - 最小 ZIP 读取（stored + deflate，支持 ZIP64，GBK 文件名）

final class ReadZip: @unchecked Sendable {
    struct Entry: Hashable {
        let name: String
        let method: UInt16
        let csize: UInt64
        let usize: UInt64
        let offset: UInt64
        var isDir: Bool { name.hasSuffix("/") }
    }
    let url: URL
    private(set) var entries: [Entry] = []
    private let fh: FileHandle
    private let lock = NSLock()

    static func isZip(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        let d = h.readData(ofLength: 4)
        return d.count == 4 && d[d.startIndex] == 0x50 && d[d.startIndex + 1] == 0x4B
    }

    init(url: URL) throws {
        self.url = url
        fh = try FileHandle(forReadingFrom: url)
        let size = try fh.seekToEnd()
        guard size >= 22 else { throw AppError.message("压缩包已损坏") }
        let tailLen = min(size, 65_557)
        try fh.seek(toOffset: size - tailLen)
        let tail = [UInt8](fh.readData(ofLength: Int(tailLen)))
        var e = -1
        var i = tail.count - 22
        while i >= 0 {
            if tail[i] == 0x50 && tail[i + 1] == 0x4B && tail[i + 2] == 0x05 && tail[i + 3] == 0x06 { e = i; break }
            i -= 1
        }
        guard e >= 0 else { throw AppError.message("不是有效的 ZIP / CBZ 文件") }
        var total = UInt64(Self.u16(tail, e + 10))
        var cdSize = UInt64(Self.u32(tail, e + 12))
        var cdOff = UInt64(Self.u32(tail, e + 16))
        if cdOff == 0xFFFF_FFFF || cdSize == 0xFFFF_FFFF || total == 0xFFFF {
            // ZIP64
            let l = e - 20
            if l >= 0, Self.u32(tail, l) == 0x0706_4b50 {
                let recOff = Self.u64(tail, l + 8)
                try fh.seek(toOffset: recOff)
                let rec = [UInt8](fh.readData(ofLength: 56))
                if rec.count >= 56, Self.u32(rec, 0) == 0x0606_4b50 {
                    total = Self.u64(rec, 32); cdSize = Self.u64(rec, 40); cdOff = Self.u64(rec, 48)
                }
            }
        }
        guard cdSize < 512 * 1024 * 1024 else { throw AppError.message("压缩包目录过大") }
        try fh.seek(toOffset: cdOff)
        let cd = [UInt8](fh.readData(ofLength: Int(cdSize)))
        entries = Self.parseCD(cd, total: total)
    }

    /// 1.23.196 中央目录解析（本地文件和远程 Range 读取共用）
    static func parseCD(_ cd: [UInt8], total: UInt64) -> [Entry] {
        var p = 0
        var list: [Entry] = []
        list.reserveCapacity(Int(min(total, 100_000)))
        while p + 46 <= cd.count, Self.u32(cd, p) == 0x0201_4b50 {
            let flags = Self.u16(cd, p + 8)
            let method = Self.u16(cd, p + 10)
            var csize = UInt64(Self.u32(cd, p + 20))
            var usize = UInt64(Self.u32(cd, p + 24))
            let n = Int(Self.u16(cd, p + 28)), x = Int(Self.u16(cd, p + 30)), c = Int(Self.u16(cd, p + 32))
            var off = UInt64(Self.u32(cd, p + 42))
            guard p + 46 + n + x <= cd.count else { break }
            let nameBytes = Array(cd[(p + 46)..<(p + 46 + n)])
            let name = Self.decodeName(nameBytes, utf8: flags & 0x0800 != 0)
            // ZIP64 extra
            var q = p + 46 + n
            let xe = q + x
            while q + 4 <= xe {
                let id = Self.u16(cd, q), len = Int(Self.u16(cd, q + 2))
                if id == 0x0001 {
                    var r = q + 4
                    if usize == 0xFFFF_FFFF, r + 8 <= q + 4 + len { usize = Self.u64(cd, r); r += 8 }
                    if csize == 0xFFFF_FFFF, r + 8 <= q + 4 + len { csize = Self.u64(cd, r); r += 8 }
                    if off == 0xFFFF_FFFF, r + 8 <= q + 4 + len { off = Self.u64(cd, r); r += 8 }
                }
                q += 4 + len
            }
            list.append(Entry(name: name, method: method, csize: csize, usize: usize, offset: off))
            p += 46 + n + x + c
        }
        return list
    }
    deinit { try? fh.close() }

    /// 图片条目（自然排序，跳过 __MACOSX / 隐藏文件）
    var imageEntries: [Entry] {
        entries.filter { e in
            !e.isDir && ReadExt.isImage(e.name) && !e.name.contains("__MACOSX") && !((e.name as NSString).lastPathComponent.hasPrefix("."))
        }.sorted { ReadExt.natural($0.name, $1.name) }
    }

    func data(_ e: Entry) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        try fh.seek(toOffset: e.offset)
        let h = [UInt8](fh.readData(ofLength: 30))
        guard h.count == 30, Self.u32(h, 0) == 0x0403_4b50 else { throw AppError.message("压缩包条目已损坏") }
        let start = e.offset + 30 + UInt64(Self.u16(h, 26)) + UInt64(Self.u16(h, 28))
        try fh.seek(toOffset: start)
        let comp = fh.readData(ofLength: Int(e.csize))
        return try Self.inflate(comp, e)
    }

    static func inflate(_ comp: Data, _ e: Entry) throws -> Data {
        if e.method == 0 { return comp }
        guard e.method == 8 else { throw AppError.message("不支持的压缩方式（\(e.method)）") }
        if e.usize == 0 { return Data() }
        guard e.usize < 400 * 1024 * 1024 else { throw AppError.message("条目过大") }
        var out = Data(count: Int(e.usize))
        let n = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            comp.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let d = dst.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let s = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                return compression_decode_buffer(d, Int(e.usize), s, comp.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n > 0 else { throw AppError.message("解压失败") }
        if n < out.count { out.count = n }
        return out
    }

    /// 解压全部到目录（EPUB 用）
    func extractAll(to root: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for e in entries where !e.isDir {
            let clean = e.name.split(separator: "/").filter { $0 != ".." && $0 != "." }.joined(separator: "/")
            guard !clean.isEmpty else { continue }
            let u = root.appendingPathComponent(clean)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            let d = (try? data(e)) ?? Data()
            try d.write(to: u)
        }
    }

    private static func decodeName(_ b: [UInt8], utf8: Bool) -> String {
        if utf8, let s = String(bytes: b, encoding: .utf8) { return s }
        if let s = String(bytes: b, encoding: .utf8) { return s }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let s = String(bytes: b, encoding: gb) { return s }
        return String(decoding: b, as: UTF8.self)
    }
    static func u16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
    static func u32(_ b: [UInt8], _ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24 }
    static func u64(_ b: [UInt8], _ i: Int) -> UInt64 { UInt64(u32(b, i)) | UInt64(u32(b, i + 4)) << 32 }
}

// MARK: - 封面缓存（Caches/reading-covers，JPEG）

@MainActor
enum ReadingCovers {
    nonisolated static let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static let mem: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 120; return c }()
    private static var failed: [String: Date] = [:]      // 1.23.195 失败 2 分钟后可重试（不再整次启动都不试）
    static let ready = Notification.Name("ReadingCovers.ready")
    /// 阅读器下载完 / 解压完一本书后调用：清失败记录，重新生成，书架收到通知刷新
    static func retry(_ b: ReadBook) {
        failed[b.id] = nil
        guard cached(b.id) == nil else { return }
        Task { @MainActor in _ = await load(b) }
    }
    private static var pending: Set<String> = []
    private static var running = 0
    private static let maxRunning = 2

    nonisolated static func file(_ id: String) -> URL { dir.appendingPathComponent(ReadExt.hash(id) + ".jpg") }

    static func cached(_ id: String) -> UIImage? {
        if let i = mem.object(forKey: id as NSString) { return i }
        let f = file(id)
        guard FileManager.default.fileExists(atPath: f.path), let i = UIImage(contentsOfFile: f.path) else { return nil }
        mem.setObject(i, forKey: id as NSString)
        return i
    }

    static func forget(_ id: String, disk: Bool = true) {
        mem.removeObject(forKey: id as NSString)
        if disk { try? FileManager.default.removeItem(at: file(id)) }
    }
    static func clearMemory() { mem.removeAllObjects(); failed = [:] }

    /// 1.23.198 有界队列（最多 2 本同时生成，自己的队列，不占影视 / 音乐的）：
    /// 在调用方的任务里跑，书架格子离屏（.task 取消）时排队中的直接出队、生成中的跟着取消；单本 90 秒超时
    static func load(_ b: ReadBook) async -> UIImage? {
        if let i = cached(b.id) { return i }
        if let t = failed[b.id], Date().timeIntervalSince(t) < 120 { return nil }
        if b.format == .txt { return nil }
        if pending.contains(b.id) {
            while pending.contains(b.id) { try? await Task.sleep(nanoseconds: 300_000_000); if Task.isCancelled { return nil } }
            return cached(b.id)
        }
        pending.insert(b.id)
        defer { pending.remove(b.id) }
        while running >= maxRunning {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if Task.isCancelled { return nil }
        }
        running += 1
        defer { running -= 1 }
        let img: UIImage? = await withTaskGroup(of: UIImage?.self) { g in
            g.addTask { @MainActor in await make(b) }
            g.addTask { try? await Task.sleep(nanoseconds: 90_000_000_000); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
        if let img {
            let f = file(b.id)
            let jpg = img.jpegData(compressionQuality: 0.82)
            _ = await Task.detached(priority: .utility) { () -> Bool in (try? jpg?.write(to: f, options: .atomic)) != nil }.value
            mem.setObject(img, forKey: b.id as NSString)
            failed[b.id] = nil
            NotificationCenter.default.post(name: ready, object: b.id)
        } else if !Task.isCancelled {
            failed[b.id] = Date()
        }
        return cached(b.id) ?? img
    }

    /// 1.23.198 封面要不要整本下载：已下载 / 打开过 / 小于 50 MB 才下；否则只用 Range（不行就用 Bangumi 封面）
    private static func allowFull(_ b: ReadBook, _ f: RemoteFile) -> Bool {
        if ReadingFiles.isCached(b.sourceId, f) || ReadingStore.shared.prog(b.id) != nil { return true }
        return f.size > 0 && f.size < 50 * 1024 * 1024
    }

    private static func make(_ b0: ReadBook) async -> UIImage? {
        guard let first = b0.chapters.first else { return nil }
        // 1.23.214 漫画系列：封面取第 1 话（不是序章 / 番外）；跨来源合并的话用它自己的源
        var c = first
        if b0.kind == .comic, b0.chapters.count > 1 {
            let main = b0.chapters.filter { $0.title.range(of: #"序章|序话|序話|番外|特典|特别篇|特別篇|后记|後記|prologue|extra"#, options: [.regularExpression, .caseInsensitive]) == nil }
            c = main.first(where: { ReadName.order($0.title).1 == 1 }) ?? main.first ?? first
        }
        var b = b0
        if let sid = c.sid { b.sourceId = sid }
        let px = 480
        do {
            if let cf = b.coverFile {     // Calibre cover.jpg
                let u = try await ReadingFiles.local(b.sourceId, cf)
                if let i = await Task.detached(operation: { ReadImage.downsample(url: u, maxPixel: px) }).value { return i }
            }
            switch c.format {
            case .images:
                let imgs = try await ReadingFiles.images(b.sourceId, c.file)
                guard let first = imgs.first(where: { $0.name.lowercased().hasPrefix("cover") }) ?? imgs.first else { return nil }
                let u = try await ReadingFiles.local(b.sourceId, first)
                return await Task.detached { ReadImage.downsample(url: u, maxPixel: px) }.value
            case .zip, .rar:
                // 1.23.196 没下载过：先用 Range 只读目录 + 封面图 + ComicInfo.xml，不支持再整本下载
                if !ReadingFiles.isCached(b.sourceId, c.file), let rz = await RemoteZip.open(b.sourceId, c.file) {
                    let ci = await rz.comicInfo()
                    var got: [UIImage] = []
                    for e in ReadCoverPick.candidates(rz.imageEntries, name: { $0.name }) {
                        guard let d = await rz.data(e), let i = await Task.detached(priority: .utility, operation: { ReadImage.downsample(data: d, maxPixel: px) }).value else { continue }
                        got.append(i)
                        if b.kind != .comic || ReadCoverPick.grade(i) == 2 { break }
                    }
                    let img = ReadCoverPick.best(got)
                    if let ci, b.kind == .comic, !b.id.contains("#") { ReadingMeta.shared.setComicInfo(b.id, ci) }
                    if let img { return img }
                }
                guard allowFull(b, c.file) else { return nil }
                let u = try await ReadingFiles.local(b.sourceId, c.file)
                // 1.23.217 RAR / CBR
                if !ReadZip.isZip(u) {
                    let res = await Task.detached { () -> (UIImage?, ReadComicInfo?, String?) in
                        do {
                            let r = try ReadRar(url: u)
                            if r.imageEntries.isEmpty { throw ReadRarError.empty }
                            let ci = r.comicInfoData.flatMap { ComicInfoParser.parse($0) }
                            var got: [UIImage] = []
                            for e in ReadCoverPick.candidates(r.imageEntries, name: { $0.name }) {
                                guard let d = try? r.data(e), let i = ReadImage.downsample(data: d, maxPixel: px) else { continue }
                                got.append(i)
                                if ReadCoverPick.grade(i) == 2 { break }
                            }
                            return (ReadCoverPick.best(got), ci, nil)
                        } catch { return (nil, nil, error.localizedDescription) }
                    }.value
                    if let ci = res.1, b.kind == .comic, !b.id.contains("#") { ReadingMeta.shared.setComicInfo(b.id, ci) }
                    if let err = res.2 { ReadImport.shared.update(bookId: b0.id, .failed, error: err) }
                    return res.0
                }
                let (img, ci) = await Task.detached { () -> (UIImage?, ReadComicInfo?) in
                    guard ReadZip.isZip(u), let z = try? ReadZip(url: u) else { return (nil, nil) }
                    let ci = z.comicInfo       // 1.23.193 顺便读 ComicInfo.xml
                    // 1.23.194 包里自带的 cover* 优先；1.23.214 跳过白页 / 黑页，优先彩色页
                    var got: [UIImage] = []
                    for e in ReadCoverPick.candidates(z.imageEntries, name: { $0.name }) {
                        guard let d = try? z.data(e), let i = ReadImage.downsample(data: d, maxPixel: px) else { continue }
                        got.append(i)
                        if b.kind != .comic || ReadCoverPick.grade(i) == 2 { break }
                    }
                    return (ReadCoverPick.best(got), ci)
                }.value
                if let ci, b.kind == .comic, !b.id.contains("#") { ReadingMeta.shared.setComicInfo(b.id, ci) }
                return img
            case .pdf:
                guard allowFull(b, c.file) else { return nil }
                let u = try await ReadingFiles.local(b.sourceId, c.file)
                let (img, t, a) = await Task.detached { () -> (UIImage?, String?, String?) in
                    guard let doc = PDFDocument(url: u), let pg = doc.page(at: 0) else { return (nil, nil, nil) }
                    let at = doc.documentAttributes
                    return (pg.thumbnail(of: CGSize(width: 320, height: 450), for: .mediaBox),
                            at?[PDFDocumentAttribute.titleAttribute] as? String, at?[PDFDocumentAttribute.authorAttribute] as? String)
                }.value
                if b.kind == .ebook { ReadingStore.shared.setInfo(b.id, title: nil, author: a); _ = t }
                return img
            case .epub:
                // 1.23.203 网盘 EPUB 一律先 Range 读中央目录取封面（失败重试一次），解不出图再整本下载（不再卡 50 MB / 打开过）
                var rz0: RemoteZip?
                if !c.file.isDir, !ReadingFiles.isCached(b.sourceId, c.file) {
                    rz0 = await RemoteZip.open(b.sourceId, c.file)
                    if rz0 == nil, !Task.isCancelled { try? await Task.sleep(nanoseconds: 800_000_000); rz0 = await RemoteZip.open(b.sourceId, c.file) }
                }
                if let rz = rz0 {
                    let (img, a, isbn) = await RemoteZip.offPool { () -> (UIImage?, String?, String?) in
                        let k = ReadEpub.Pack.remote(rz)
                        return (ReadEpub.coverData(k, ok: { ReadImage.canDecode($0) }).flatMap { ReadImage.downsample(data: $0, maxPixel: px) }, ReadEpub.author(k), ReadEpub.isbn(k))
                    }
                    if b.kind == .ebook, a != nil { ReadingStore.shared.setInfo(b.id, title: nil, author: a) }
                    if let isbn { ReadISBN.set(b.id, isbn); if b.kind == .ebook { ReadingMeta.shared.fillISBN(b0.id, isbn) } }
                    if let img { return img }
                    // 1.23.214 书里没封面：按 ISBN 查 Open Library / Google Books
                    if let isbn, let d = await ReadISBN.cover(isbn), let i = ReadImage.downsample(data: d, maxPixel: px) { return i }
                }
                guard c.file.isDir || allowFull(b, c.file) || c.file.size <= 0 || c.file.size < 300 * 1024 * 1024 else { return nil }
                let u = try await ReadingFiles.local(b.sourceId, c.file)
                let (img, a, isbn) = await Task.detached { () -> (UIImage?, String?, String?) in
                    // 1.23.195 压缩包 / 网盘里解开的 EPUB 目录 / 已解压目录都能取封面
                    guard let k = ReadEpub.Pack.open(u) else { return (nil, nil, nil) }
                    return (ReadEpub.coverData(k, ok: { ReadImage.canDecode($0) }).flatMap { ReadImage.downsample(data: $0, maxPixel: px) }, ReadEpub.author(k), ReadEpub.isbn(k))
                }.value
                if b.kind == .ebook { ReadingStore.shared.setInfo(b.id, title: nil, author: a) }
                if let isbn { ReadISBN.set(b.id, isbn); if b.kind == .ebook { ReadingMeta.shared.fillISBN(b0.id, isbn) } }
                if img == nil, let isbn, let d = await ReadISBN.cover(isbn), let i = ReadImage.downsample(data: d, maxPixel: px) { return i }
                return img
            case .txt:
                return nil
            }
        } catch {
            return nil
        }
    }
}

// MARK: - 文件源长按「添加到阅读库」

struct ReadingAddMenu: View {
    var source: MediaSource
    var dir: RemoteFile?
    var done: (String) -> Void

    var body: some View {
        let cur = ReadingStore.shared.folderKind(source, dir)
        LockedMenu {
            Section("作为") {
                ForEach(ReadKind.allCases) { k in
                    Button { done(ReadingStore.shared.add(source: source, dir: dir, kind: k)) } label: {
                        Label(k.title, systemImage: cur == k ? "checkmark" : k.icon)
                    }
                }
            }
        } label: { Label("添加到阅读库", systemImage: "books.vertical") }
    }
}

// MARK: - 1.23.198 阅读缓存上限（LRU，按修改时间；命中时 touch）

/// 1.23.198 把非 Sendable 的对象（PDFDocument 等）从后台任务带回来
final class ReadBox<T>: @unchecked Sendable { let v: T; init(_ v: T) { self.v = v } }

enum ReadingCache {
    static let filesCap: Int64 = 3 * 1024 * 1024 * 1024
    static let coversCap: Int64 = 300 * 1024 * 1024
    static let bgmCap: Int64 = 300 * 1024 * 1024
    private static let q = DispatchQueue(label: "reading.cache.trim", qos: .utility)
    private static let lock = NSLock()
    nonisolated(unsafe) private static var scheduled = false

    static func touch(_ u: URL) {
        q.async { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: u.path) }
    }
    static func trimSoon(delay: Double) {
        lock.lock(); if scheduled { lock.unlock(); return }; scheduled = true; lock.unlock()
        q.asyncAfter(deadline: .now() + delay) {
            lock.lock(); scheduled = false; lock.unlock()
            trim(ReadingFiles.dir, cap: filesCap)
            trim(ReadingCovers.dir, cap: coversCap)
            trim(BgmImages.dir, cap: bgmCap)
        }
    }
    /// 「阅读缓存（全部）」：文件、封面、在线封面、翻译、上色
    static func clearAll() {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        for d in [ReadingFiles.dir, ReadingCovers.dir, BgmImages.dir, caches.appendingPathComponent("reading-translate"), caches.appendingPathComponent("reading-colorize")] {
            for u in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: u) }
        }
    }
    private static func size(_ u: URL, _ isDir: Bool) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        if !isDir { return Int64((try? u.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0) }
        var t: Int64 = 0
        if let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: Array(keys)) {
            for case let f as URL in e { t += Int64((try? f.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0) }
        }
        return t
    }
    /// 顶层条目按修改时间从旧到新删，直到总量 ≤ cap；EPUB 文件和它的解压目录（epub-<名字>）一起算一起删
    static func trim(_ dir: URL, cap: Int64) {
        let fm = FileManager.default
        guard let list = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey]) else { return }
        struct Item { var urls: [URL]; var bytes: Int64; var date: Date }
        var items: [String: Item] = [:]
        var total: Int64 = 0
        for u in list where u.pathExtension != "part" {
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
            let isDir = v?.isDirectory ?? false
            let name = u.lastPathComponent
            let key = isDir && name.hasPrefix("epub-") ? String(name.dropFirst(5)) : (name as NSString).deletingPathExtension
            let n = size(u, isDir)
            total += n
            let d = v?.contentModificationDate ?? .distantPast
            if var it = items[key] { it.urls.append(u); it.bytes += n; it.date = max(it.date, d); items[key] = it }
            else { items[key] = Item(urls: [u], bytes: n, date: d) }
        }
        guard total > cap else { return }
        for it in items.values.sorted(by: { $0.date < $1.date }) {
            for u in it.urls { try? fm.removeItem(at: u) }
            total -= it.bytes
            if total <= cap { break }
        }
    }
}


// MARK: - 1.23.214 漫画封面挑图：cover / folder / front 优先，否则前 4 页里挑彩色、非空白的

enum ReadCoverPick {
    static func candidates<E>(_ ims: [E], name: (E) -> String) -> [E] {
        let named = ims.filter { let n = (name($0) as NSString).lastPathComponent.lowercased(); return n.hasPrefix("cover") || n.hasPrefix("folder") || n.hasPrefix("front") }
        var out = Array(named.prefix(1))
        for e in ims.prefix(4) where out.count < 4 && !named.prefix(1).contains(where: { name($0) == name(e) }) { out.append(e) }
        return out
    }
    /// 0 空白（近乎全白 / 全黑 / 太小），1 黑白页，2 彩色
    static func grade(_ i: UIImage) -> Int {
        guard let cg = i.cgImage, cg.width >= 120, cg.height >= 120 else { return 0 }
        let w = 24, h = 24
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return 1 }
        var white = 0, black = 0
        var chroma = 0.0
        for k in 0..<(w * h) {
            let r = Double(px[k * 4]) / 255, g = Double(px[k * 4 + 1]) / 255, b = Double(px[k * 4 + 2]) / 255
            let l = (r + g + b) / 3
            if l > 0.9 { white += 1 }
            if l < 0.08 { black += 1 }
            chroma += max(r, g, b) - min(r, g, b)
        }
        let n = Double(w * h)
        if Double(white) / n > 0.8 || Double(black) / n > 0.85 { return 0 }
        return chroma / n > 0.08 ? 2 : 1
    }
    static func best(_ imgs: [UIImage]) -> UIImage? {
        imgs.first { grade($0) == 2 } ?? imgs.first { grade($0) == 1 } ?? imgs.first
    }
}
