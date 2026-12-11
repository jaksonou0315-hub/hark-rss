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
        case "cbr", "rar": return .rar
        case "pdf": return .pdf
        default: return nil
        }
    }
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

@MainActor
final class ReadingStore: ObservableObject {
    static let shared = ReadingStore()

    @Published private(set) var books: [ReadBook] = []
    @Published private(set) var folders: [ReadFolder] = [] { didSet { ReadDirs.set(folders) } }
    @Published private(set) var status: String?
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

    private init() {
        let dec = JSONDecoder()
        if let d = try? Data(contentsOf: Self.libFile), let s = try? dec.decode(Saved.self, from: d) { folders = s.folders; books = s.books }
        ReadDirs.set(folders)
        if let d = try? Data(contentsOf: Self.progFile), let p = try? dec.decode([String: ReadProgress].self, from: d) { progress = p }
        if let d = try? Data(contentsOf: Self.markFile), let m = try? dec.decode([String: [ReadBookmark]].self, from: d) { bookmarks = m }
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

    private func saveLibrary() {
        let s = Saved(folders: folders, books: books)
        let url = Self.libFile
        Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(s) { try? d.write(to: url, options: .atomic) } }
    }
    private var progSave: Task<Void, Never>?
    private func saveProgressSoon() {
        progSave?.cancel()
        progSave = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self, !Task.isCancelled else { return }
            let p = self.progress, m = self.bookmarks
            let pf = Self.progFile, mf = Self.markFile
            Task.detached(priority: .utility) {
                if let d = try? JSONEncoder().encode(p) { try? d.write(to: pf, options: .atomic) }
                if let d = try? JSONEncoder().encode(m) { try? d.write(to: mf, options: .atomic) }
            }
        }
    }

    func list(_ k: ReadKind) -> [ReadBook] { books.filter { $0.kind == k } }
    func book(_ id: String) -> ReadBook? { books.first { $0.id == id } }

    func prog(_ id: String) -> ReadProgress? { progress[id] }
    func setProgress(_ id: String, _ p: ReadProgress) {
        var p = p; p.updated = Date()
        progress[id] = p
        saveProgressSoon()
    }
    func clearProgress(_ id: String) { progress[id] = nil; saveProgressSoon(); objectWillChange.send() }
    func markFinished(_ b: ReadBook) {
        var p = progress[b.id] ?? ReadProgress()
        p.chapter = max(0, b.chapters.count - 1); p.percent = 1; p.fraction = 1
        if p.pages > 0 { p.page = p.pages - 1 }
        setProgress(b.id, p); objectWillChange.send()
    }
    /// 关掉阅读器后让书架刷新「继续阅读」
    func touch() { objectWillChange.send() }

    func marks(_ id: String) -> [ReadBookmark] { bookmarks[id] ?? [] }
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

    func removeBook(_ b: ReadBook) {
        books.removeAll { $0.id == b.id }
        progress[b.id] = nil; bookmarks[b.id] = nil
        ReadingCovers.forget(b.id)
        saveLibrary(); saveProgressSoon()
    }

    func rescanAll() { for f in folders { enqueue(f) } }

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
        UserDefaults.standard.removeObject(forKey: "reading.fx.book." + b.id)
        let files = b.chapters.filter { $0.format != .images }.map { ReadingFiles.localURL(b.sourceId, $0.file) }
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
        folders.removeAll { goneFolderIds.contains($0.id) }
        queue.removeAll { goneFolderIds.contains($0.id) }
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

    func enqueue(_ f: ReadFolder) {
        if !queue.contains(where: { $0.id == f.id }) { queue.append(f) }
        guard !scanning else { return }
        scanning = true
        Task { await runQueue() }
    }

    private func runQueue() async {
        while !queue.isEmpty {
            let f = queue.removeFirst()
            status = "正在扫描「\(f.name)」…"
            guard let src = SourceStore.shared.source(f.sourceId) else { continue }
            let p = SourceStore.shared.provider(for: src)
            do {
                let found = try await ReadingScanner.scan(p, f)
                merge(found, f)
                status = "「\(f.name)」：\(found.count) 本"
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            } catch {
                status = "扫描失败：\(error.localizedDescription)"
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
        }
        status = nil
        scanning = false
    }

    private func merge(_ found: [ReadBook], _ f: ReadFolder) {
        guard folders.contains(where: { $0.id == f.id }) else { return }   // 扫描期间被移除了
        let old = Dictionary(books.filter { $0.folderId == f.id }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let fresh = found.map { b -> ReadBook in var b = b; if let o = old[b.id] { b.added = o.added }; return b }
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
        books.removeAll { $0.folderId == f.id || freshIds.contains($0.id) }   // 1.23.194 同一文件夹 / 文件加两次不重复
        books.append(contentsOf: fresh)
        // 1.23.189 重扫后不见了的书：封面缓存清掉（进度留着，文件回来还能接着读）
        let keep = Set(fresh.map(\.id))
        for id in old.keys where !keep.contains(id) { ReadingCovers.forget(id) }
        saveLibrary()
        if f.kind == .comic { ReadingMeta.shared.autoFill(fresh) }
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
    }

    static func scan(_ p: SourceProvider, _ f: ReadFolder) async throws -> [ReadBook] {
        let acc = Acc()
        acc.sid = f.sourceId
        if let d = f.dir, !d.isDir {
            // 直接添加的单个文件
            if f.kind == .comic, let fmt = ReadFormat.comic(d) { acc.entries.append(Entry(chapter: ReadChapter(title: d.baseName, file: d, format: fmt), chain: [])) }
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
            return out
        }
        for g in group(acc.entries, f) {
            let chs = ReadName.sortSectioned(g.chapters)
            if chs.count > 1 {
                out.append(ReadBook(id: "c|\(sid.uuidString)|\(g.key)", kind: .comic, title: g.title, sourceId: sid, folderId: f.id, chapters: chs, added: now))
            } else if let c = chs.first {
                out.append(ReadBook(id: "c|\(sid.uuidString)|\(c.file.id)", kind: .comic, title: g.title, sourceId: sid, folderId: f.id, chapters: [c], added: now))
            }
        }
        return out
    }

    /// 1.23.193 按系列合并：
    /// - 文件名只剩卷 / 话编号 → 归到最近一个有名字的上级文件夹（「戀影漸藍/1 第01話.cbz」「戀影漸藍/第01話/1.cbz」都算「戀影漸藍」）
    /// - 同一个文件夹里的几本名字去掉编号后大多一样 → 文件夹就是系列（文件夹名清洗后当书名）
    /// - 文件夹里是不同的书 → 按去掉编号后的文件名分组；只有一本的照常单独显示
    private static func group(_ es: [Entry], _ f: ReadFolder) -> [(key: String, title: String, chapters: [ReadChapter])] {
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
                // 1.23.195 不在根上：名字里含文件夹名（或文件夹名含它）的都算这部漫画
                let fn = ReadName.norm(b.h.title)
                for n in cores {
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
            if !n.isEmpty, let i = byNorm[n] {
                // 1.23.196 别的文件夹（「XX 番外」）并进来：没分段的按它的文件夹名分段
                let fk = String(k.split(separator: "|").first ?? Substring(k))
                let sec = fk != result[i].key ? rawName[fk] : nil
                result[i].chapters += v.chapters.map { var c = $0; if c.section == nil { c.section = sec }; return c }
                continue
            }
            if !n.isEmpty { byNorm[n] = result.count }
            result.append((key: k, title: v.title, chapters: v.chapters))
        }
        return result
    }

    private static func walk(_ p: SourceProvider, _ d: RemoteFile?, chain: [RemoteFile], depth: Int, kind: ReadKind, _ acc: Acc) async throws {
        acc.calls += 1
        if acc.calls > 3000 { return }
        let items: [RemoteFile]
        do { items = try await p.list(d) } catch { if depth == 0 { throw error } else { return } }
        let sorted = items.filter { !$0.name.hasPrefix(".") && $0.name != "__MACOSX" }.sorted { ReadExt.natural($0.name, $1.name) }
        let dirs = sorted.filter(\.isDir)
        let here = d.map { [$0] + chain } ?? chain
        var skip = Set<String>()
        if kind == .ebook {
            // 1.23.194 解开的 EPUB 目录（有 mimetype / META-INF）= 一本书，不往里钻
            if let d, depth > 0, Self.explodedEpub(sorted) { acc.ebooks.append(d); acc.parent[d.id] = chain.first?.id; return }
            let names = Set(sorted.map { $0.name.lowercased() })
            if let d, names.contains("metadata.opf") {
                acc.calibre[d.id] = (sorted.first { $0.name.lowercased() == "metadata.opf" }, sorted.first { !$0.isDir && ["cover.jpg", "cover.jpeg", "cover.png"].contains($0.name.lowercased()) })
            }
            for f in sorted {
                if Self.isSidecar(f.name) || f.name == "META-INF" { skip.insert(f.id); continue }
                guard Self.bookExts.contains(f.ext) else { continue }
                skip.insert(f.id)          // 书名结尾是 .epub / .pdf … 一律当文件，即使网盘报成文件夹
                guard ReadFormat.ebook(f) != nil else { continue }     // mobi / azw3 暂不能读
                var b = f
                if f.isDir {
                    // 真是文件夹且里面是解开的 EPUB → 保留文件夹（下载时整个拉下来）；否则按文件处理
                    let inner = (try? await p.list(f)) ?? []
                    if !Self.explodedEpub(inner) { b.isDir = false }
                }
                acc.ebooks.append(b); acc.parent[b.id] = d?.id
            }
        } else {
            let hasImages = sorted.contains { !$0.isDir && ReadExt.isImage($0.name) }
            if hasImages, let d {
                // 图片文件夹 = 一话；归到上级（添加的就是这个文件夹时它自己算一部）
                acc.entries.append(Entry(chapter: ReadChapter(title: d.name, file: d, format: .images), chain: depth == 0 ? [d] : chain))
            }
            for f in sorted where !f.isDir {
                if let fmt = ReadFormat.comic(f) { acc.entries.append(Entry(chapter: ReadChapter(title: f.baseName, file: f, format: fmt), chain: here)) }
            }
        }
        if depth < 6 {
            // 1.23.190 子文件夹自己登记在阅读库（另一种：漫画 ⇄ 电子书，或同类的单独条目）→ 交给它自己的扫描，这里不进
            for sub in dirs where ReadDirs.kind(acc.sid, sub.id) == nil && !skip.contains(sub.id) { try await walk(p, sub, chain: here, depth: depth + 1, kind: kind, acc) }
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
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 3600
        c.httpCookieStorage = nil
        return URLSession(configuration: c)
    }()
    private static var inflight: [String: Task<URL, Error>] = [:]

    nonisolated static func localURL(_ sid: UUID, _ f: RemoteFile) -> URL {
        let e = f.ext.isEmpty ? "bin" : f.ext
        return dir.appendingPathComponent(ReadExt.hash(sid.uuidString + "|" + f.id) + "." + e)
    }

    /// 1.23.196 已下载到本地缓存
    nonisolated static func isCached(_ sid: UUID, _ f: RemoteFile) -> Bool {
        let u = localURL(sid, f)
        return ((try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.int64Value ?? 0) > 0
    }

    /// 下载到本地缓存（已有就直接用）
    static func local(_ sid: UUID, _ f: RemoteFile) async throws -> URL {
        let u = localURL(sid, f)
        if let s = try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber, s.int64Value > 0 { return u }
        let key = u.lastPathComponent
        if let t = inflight[key] { return try await t.value }
        guard let src = SourceStore.shared.source(sid) else { throw AppError.message("文件源已不存在") }
        let p = SourceStore.shared.provider(for: src)
        let t = Task<URL, Error> { @MainActor in
            defer { inflight[key] = nil }
            if f.isDir {
                // 1.23.194 网盘里是解开的 EPUB 目录：整个拉到 ReadEpub 的解压目录，再写占位文件
                let root = u.deletingLastPathComponent().appendingPathComponent("epub-" + u.deletingPathExtension().lastPathComponent, isDirectory: true)
                try? FileManager.default.removeItem(at: root)
                var n = 0
                func pull(_ d: RemoteFile, _ rel: String) async throws {
                    for it in try await p.list(d) {
                        n += 1; if n > 3000 { return }
                        let r = rel.isEmpty ? it.name : rel + "/" + it.name
                        if it.isDir { try await pull(it, r); continue }
                        let to = root.appendingPathComponent(r)
                        try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try await p.fetchData(it).write(to: to, options: .atomic)
                    }
                }
                try await pull(f, "")
                try Data().write(to: root.appendingPathComponent(".hark-done"))
                try Data("exploded".utf8).write(to: u, options: .atomic)
                return u
            }
            if src.kind == .smb {
                let d = try await p.fetchData(f)
                try d.write(to: u, options: .atomic)
                return u
            }
            let m = try await p.playable(f)
            if m.url.isFileURL {
                try? FileManager.default.removeItem(at: u)
                try FileManager.default.copyItem(at: m.url, to: u)
                return u
            }
            var r = URLRequest(url: m.url)
            for (k, v) in m.headers { r.setValue(v, forHTTPHeaderField: k) }
            let (tmp, resp) = try await session.download(for: r)
            if let code = (resp as? HTTPURLResponse)?.statusCode, code >= 400 {
                try? FileManager.default.removeItem(at: tmp)
                // 有的源直链不给下载，退回 fetchData
                let d = try await p.fetchData(f)
                try d.write(to: u, options: .atomic)
                return u
            }
            try? FileManager.default.removeItem(at: u)
            try FileManager.default.moveItem(at: tmp, to: u)
            return u
        }
        inflight[key] = t
        return try await t.value
    }

    /// 图片文件夹：列出图片（自然排序）
    static func images(_ sid: UUID, _ dir: RemoteFile) async throws -> [RemoteFile] {
        guard let src = SourceStore.shared.source(sid) else { throw AppError.message("文件源已不存在") }
        let p = SourceStore.shared.provider(for: src)
        return try await p.list(dir).filter { !$0.isDir && ReadExt.isImage($0.name) && !$0.name.hasPrefix(".") }
            .sorted { ReadExt.natural($0.name, $1.name) }
    }
}

// MARK: - 图片缩小（ImageIO，内存有上限）

enum ReadImage {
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
    private static var tail: Task<Void, Never>?
    private static var pending: Set<String> = []

    nonisolated static func file(_ id: String) -> URL { dir.appendingPathComponent(ReadExt.hash(id) + ".jpg") }

    static func cached(_ id: String) -> UIImage? {
        if let i = mem.object(forKey: id as NSString) { return i }
        let f = file(id)
        guard FileManager.default.fileExists(atPath: f.path), let i = UIImage(contentsOfFile: f.path) else { return nil }
        mem.setObject(i, forKey: id as NSString)
        return i
    }

    static func forget(_ id: String) {
        mem.removeObject(forKey: id as NSString)
        try? FileManager.default.removeItem(at: file(id))
    }
    static func clearMemory() { mem.removeAllObjects(); failed = [:] }

    /// 一本一本排队生成（自己的队列，不占影视 / 音乐的）
    static func load(_ b: ReadBook) async -> UIImage? {
        if let i = cached(b.id) { return i }
        if let t = failed[b.id], Date().timeIntervalSince(t) < 120 { return nil }
        if b.format == .txt { return nil }
        if pending.contains(b.id) {
            while pending.contains(b.id) { try? await Task.sleep(nanoseconds: 300_000_000); if Task.isCancelled { return nil } }
            return cached(b.id)
        }
        pending.insert(b.id)
        let prev = tail
        let t = Task { @MainActor in
            await prev?.value
            defer { pending.remove(b.id) }
            if let img = await make(b) {
                let f = file(b.id)
                let jpg = img.jpegData(compressionQuality: 0.82)
                _ = await Task.detached(priority: .utility) { () -> Bool in (try? jpg?.write(to: f, options: .atomic)) != nil }.value
                mem.setObject(img, forKey: b.id as NSString)
                failed[b.id] = nil
                NotificationCenter.default.post(name: ready, object: b.id)
            } else {
                failed[b.id] = Date()
            }
        }
        tail = t
        await t.value
        return cached(b.id)
    }

    private static func make(_ b: ReadBook) async -> UIImage? {
        guard let c = b.chapters.first else { return nil }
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
                    let (img, ci) = await Task.detached(priority: .utility) { () -> (UIImage?, ReadComicInfo?) in
                        let ci = rz.comicInfo
                        let ims = rz.imageEntries
                        let e0 = ims.first { ($0.name as NSString).lastPathComponent.lowercased().hasPrefix("cover") } ?? ims.first
                        guard let e = e0, let d = rz.data(e) else { return (nil, ci) }
                        return (ReadImage.downsample(data: d, maxPixel: px), ci)
                    }.value
                    if let ci, b.kind == .comic, !b.id.contains("#") { ReadingMeta.shared.setComicInfo(b.id, ci) }
                    if let img { return img }
                }
                let u = try await ReadingFiles.local(b.sourceId, c.file)
                let (img, ci) = await Task.detached { () -> (UIImage?, ReadComicInfo?) in
                    guard ReadZip.isZip(u), let z = try? ReadZip(url: u) else { return (nil, nil) }
                    let ci = z.comicInfo       // 1.23.193 顺便读 ComicInfo.xml
                    let ims = z.imageEntries       // 1.23.194 包里自带的 cover* 优先，其次第一页
                    let e0 = ims.first { ($0.name as NSString).lastPathComponent.lowercased().hasPrefix("cover") } ?? ims.first
                    guard let e = e0, let d = try? z.data(e) else { return (nil, ci) }
                    return (ReadImage.downsample(data: d, maxPixel: px), ci)
                }.value
                if let ci, b.kind == .comic, !b.id.contains("#") { ReadingMeta.shared.setComicInfo(b.id, ci) }
                return img
            case .pdf:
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
                if !c.file.isDir, !ReadingFiles.isCached(b.sourceId, c.file), let rz = await RemoteZip.open(b.sourceId, c.file) {
                    let (img, a) = await Task.detached(priority: .utility) { () -> (UIImage?, String?) in
                        let k = ReadEpub.Pack.remote(rz)
                        return (ReadEpub.coverData(k).flatMap { ReadImage.downsample(data: $0, maxPixel: px) }, ReadEpub.author(k))
                    }.value
                    if b.kind == .ebook, a != nil { ReadingStore.shared.setInfo(b.id, title: nil, author: a) }
                    if let img { return img }
                }
                let u = try await ReadingFiles.local(b.sourceId, c.file)
                let (img, a) = await Task.detached { () -> (UIImage?, String?) in
                    // 1.23.195 压缩包 / 网盘里解开的 EPUB 目录 / 已解压目录都能取封面
                    guard let k = ReadEpub.Pack.open(u) else { return (nil, nil) }
                    return (ReadEpub.coverData(k).flatMap { ReadImage.downsample(data: $0, maxPixel: px) }, ReadEpub.author(k))
                }.value
                if b.kind == .ebook { ReadingStore.shared.setInfo(b.id, title: nil, author: a) }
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
