import SwiftUI

// MARK: - 书与章节

struct YUEChapter: Identifiable, Hashable, Codable, Sendable {   // 961 Sendable 钉死不靠隐式推断
    var id: Int
    var title: String
    var text: String              // TXT 正文；EPUB 为该章纯文本（听书 / 搜索 / 字数）；PDF 为空
    var href: String? = nil       // EPUB：相对书目录的 XHTML 路径
    var pageIndex: Int? = nil     // PDF：大纲项所在页（0 起）
}

/// 491 章节名显示清理：导入数据章节标题常带 §/※/★ 等装饰符号（用户截图「§ 第2章」），
/// 显示层统一剥掉首尾装饰符号串，只留干净标题；原始章节数据不改。
/// 只剥首尾：标题中间的《》/：/— 等有意义标点保留；《》「」『』等成对书名号不剥。
enum YUEChapterTitle491 {
    private static let deco = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "§※★☆✿✪✦✧❀❁◆◇■□▲△●○◎·•・-—–_~～#＃*＊|｜/\\:：;；,，.。!！?？'\"“”‘’()（）[]【】<>"))
    static func clean(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: deco)
        // 全是装饰符号时退回原标题去空白，避免显示空白
        return t.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : t
    }
}

extension YUEChapter {
    /// 491 显示用干净章节名（原始 title 不动）
    var displayTitle491: String { YUEChapterTitle491.clean(title) }
}

/// 书籍格式（合并书斋，2026-12-13）
enum YUEBookFormat: String, Codable, CaseIterable, Sendable {
    case txt, epub, pdf

    /// 由文件扩展名推断（不区分大小写），未知返回 nil
    init?(fileExtension ext: String) {
        switch ext.lowercased() {
        case "txt", "text": self = .txt
        case "epub": self = .epub
        case "pdf": self = .pdf
        default: return nil
        }
    }

    var displayName: String {
        switch self {
        case .txt: return "TXT"
        case .epub: return "EPUB"
        case .pdf: return "PDF"
        }
    }
}

struct YUEBook: Identifiable, Hashable, Codable, Sendable {   // 961 同上
    var id: UUID = UUID()
    var title: String
    var author: String
    var coverHex: UInt32          // 没有封面图时用纯色封面；有封面图时为导入时算出的平均色
    var chapters: [YUEChapter]
    var addedAt: Date = .now
    /// 格式：旧 library.json 没有此字段，按 txt 读入
    var format: YUEBookFormat = .txt
    /// 主文件（相对 Documents/Books/<id>/）：EPUB 为 OPF 路径，PDF 为 book.pdf；TXT 为 nil（正文在 chapters 里）
    var fileName: String? = nil
    /// 封面图文件名（位于书目录内），nil = 纯色封面
    var coverFile: String? = nil
    /// PDF 页数
    var pageCount: Int? = nil
    /// 导入来源「文件名|字节数」，用于去重
    var sourceKey: String? = nil
    /// 简介（封面与简介，2026-12-13）：EPUB dc:description / PDF Subject / TXT「内容简介」段 / 联网补全
    var summary: String? = nil
    /// 出版社
    var publisher: String? = nil
    /// 是否已自动联网补全过（每本书只自动查一次）
    var metadataFetched: Bool = false
    /// 收藏（482 我的收藏真功能）：旧 library.json 无此字段，缺省未收藏
    var isFavorite: Bool = false
    /// 收藏时间（482）：收藏层/收藏页按此倒序；旧数据为 nil
    var favoritedAt: Date? = nil

    enum CodingKeys: String, CodingKey {
        case id, title, author, coverHex, chapters, addedAt, format, fileName, coverFile, pageCount, sourceKey
        case summary, publisher, metadataFetched, isFavorite, favoritedAt
    }

    /// 937 字数缓存：详情/剩余时间反复读时不再逐字数全书（按 id+章节指纹缓存，内容变指纹变）
    var wordCount: Int { YUEWordCountCache937.count(for: self) }

    /// Documents/Books/<id>/（不自动创建）
    var directoryURL: URL { YUEFileLocations.bookDirectoryURL(for: id) }
    /// 主文件 URL（EPUB 的 OPF / PDF）
    var fileURL: URL? { fileName.map { directoryURL.appendingPathComponent($0) } }
    /// 封面图 URL
    var coverURL: URL? { coverFile.map { directoryURL.appendingPathComponent($0) } }
}

// 放在扩展里，保留编译器生成的逐一成员初始化器（SampleBooks 等仍用 Book(title:author:coverHex:chapters:)）
extension YUEBook {
    /// 兼容旧 library.json：新字段一律 decodeIfPresent，format 缺省为 txt
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        coverHex = try c.decodeIfPresent(UInt32.self, forKey: .coverHex) ?? 0x6B8F71
        chapters = try c.decodeIfPresent([YUEChapter].self, forKey: .chapters) ?? []
        addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? .now
        format = try c.decodeIfPresent(YUEBookFormat.self, forKey: .format) ?? .txt
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName)
        coverFile = try c.decodeIfPresent(String.self, forKey: .coverFile)
        pageCount = try c.decodeIfPresent(Int.self, forKey: .pageCount)
        sourceKey = try c.decodeIfPresent(String.self, forKey: .sourceKey)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        publisher = try c.decodeIfPresent(String.self, forKey: .publisher)
        metadataFetched = try c.decodeIfPresent(Bool.self, forKey: .metadataFetched) ?? false
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        favoritedAt = try c.decodeIfPresent(Date.self, forKey: .favoritedAt)
    }
}

/// 书签：章 + 该页开头片段（用于重新分页后定位）
struct YUEBookmark: Identifiable, Hashable, Codable {
    var id = UUID()
    var chapter: Int
    var snippet: String
    var chapterTitle: String
    var createdAt: Date = .now
    /// 851 章内位置比例 0...1（EPUB 滚动/分页比例、TXT 段落/页比例）；旧书签为 nil，按 snippet 找
    var ratio851: Double? = nil
}

/// 高亮与笔记（合并书斋，2026-12-13）：按章 + 选中原文定位
struct YUEHighlight: Identifiable, Hashable, Codable {
    var id = UUID()
    var chapter: Int
    var text: String
    var note: String = ""
    var colorHex: UInt32 = 0xFFD54F
    var createdAt: Date = .now
}

/// 阅读进度：第几章 + 章内位置（0...1）；PDF 的 chapter 为页码
struct YUEProgress: Codable, Hashable, Sendable {   // 961 同上
    var chapter: Int = 0
    var offset: Double = 0
    var lastRead: Date? = nil
}


// MARK: - 937 数据安全：损坏文件备份 + 字数缓存

/// 937 损坏 JSON 不再静默清库覆盖：先把原文件复制成带时间戳的 .corrupt 副本（永不自动删），
/// 备份成功才允许新数据写回原文件；备份失败则阻止覆盖，宁可不写也不毁原件。
enum YUECorruptBackup937 {
    /// 返回备份 URL；文件不存在返回 nil（不是损坏）；备份失败抛错
    static func backup(_ url: URL) throws -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        var dest = url.appendingPathExtension("corrupt-" + f.string(from: Date()))
        var n = 1
        while fm.fileExists(atPath: dest.path) {
            n += 1
            dest = url.appendingPathExtension("corrupt-" + f.string(from: Date()) + "-\(n)")
        }
        try fm.copyItem(at: url, to: dest)
        return dest
    }
}

/// 937 全书字数缓存（线程安全）：指纹 = 章数 + 各章 UTF-16 长度（O(章数)，不逐字）；
/// 指纹不变直接回缓存的逐字计数，详情页重绘/剩余时间不再全书 reduce。
enum YUEWordCountCache937 {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [UUID: (Int, Int)] = [:]
    static func count(for b: YUEBook) -> Int {
        var h = Hasher(); h.combine(b.chapters.count)
        for c in b.chapters { h.combine(c.text.utf16.count); h.combine(c.title.utf16.count) }
        let fp = h.finalize()
        lock.lock()
        if let hit = cache[b.id], hit.0 == fp { lock.unlock(); return hit.1 }
        lock.unlock()
        let n = b.chapters.reduce(0) { $0 + $1.text.count }
        lock.lock()
        if cache.count > 200 { cache.removeAll() }
        cache[b.id] = (fp, n)
        lock.unlock()
        return n
    }
}

// MARK: - 书库（本地 JSON 持久化）

/// 941 存档代次（锁保护）：后台写队列可直接复检，不再 main.sync——
/// flush 要进同一串行队列 sync 等待，后台任务若再 main.sync 会与主线程互等死锁
private final class YUESaveGen941: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    func isCurrent(_ gen: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return gen == value }
}

/// 990 后台保活盒：写盘在串行队列异步完成，保活到写完为止（过期/完成只 end 一次）
private final class YUEBGTask990: @unchecked Sendable {
    private let lock = NSLock()
    private var id: UIBackgroundTaskIdentifier = .invalid
    func begin() {
        let newID = UIApplication.shared.beginBackgroundTask(withName: "yue-save990") { [weak self] in self?.end() }
        lock.lock(); id = newID; lock.unlock()
    }
    func end() {
        lock.lock(); let cur = id; id = .invalid; lock.unlock()
        guard cur != .invalid else { return }
        DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(cur) }
    }
}

@MainActor
final class YUELibrary: ObservableObject {
    @Published var books: [YUEBook] = []
    @Published var progress: [UUID: YUEProgress] = [:]
    @Published var bookmarks: [UUID: [YUEBookmark]] = [:]
    @Published var highlights: [UUID: [YUEHighlight]] = [:]
    /// 导入状态（合并书斋）：正在后台解析的文件数、最近一次的失败信息与结果
    @Published var importingCount = 0
    @Published var importError: String?
    @Published var lastImportMessage: String?
    // 933 导入结果序号（同文案重复导入也要弹提示）+ 联网补全进度/结果（离页在频道层显示）
    @Published var importSeq933 = 0
    @Published var metadataBusy933 = 0
    @Published var metadataResult933: String? = nil
    @Published var metadataSeq933 = 0
    /// 937 library.json 损坏提示（已备份/抢救结果）；非 nil 时界面应明说，用户确认后清
    @Published var corruptNotice937: String? = nil
    /// 937 损坏且备份失败：禁止 save() 覆盖原文件，直到备份成功/用户确认
    private var saveBlocked937 = false
    private var saveTask937: Task<Void, Never>?
    private let saveGen937 = YUESaveGen941()   // 941 锁保护代次（后台复检不占主线程）
    private static let saveQueue937 = DispatchQueue(label: "yue.library.save937", qos: .utility)
    // 990 进度拆文件：翻页/书签/高亮只写 progress.json（KB 级），不再整库编码含 TXT 全文；
    // 整库写时同快照先写 progress.json 再写 library.json，进度文件永不旧于书库文件
    private var progressTask990: Task<Void, Never>?
    private let progressGen990 = YUESaveGen941()
    private var wholeDirty990 = false       // save() 结构变更待写（失活只刷脏的部分）
    private var progressDirty990 = false
    private var progressSaveBlocked990 = false   // progress.json 损坏且备份失败：暂停写它，不覆盖原件

    /// 供 Wi‑Fi 传书等非 SwiftUI 代码访问当前书库
    static weak var current: YUELibrary?

    private let url = YUEFileLocations.documents     // Hark 影音：Application Support/Yue（不放文档根目录）
        .appendingPathComponent("library.json")
    private let progressURL990 = YUEFileLocations.documents
        .appendingPathComponent("progress.json")

    private struct Store: Codable {
        var books: [YUEBook]; var progress: [UUID: YUEProgress]; var bookmarks: [UUID: [YUEBookmark]]?
        var highlights: [UUID: [YUEHighlight]]?
    }

    /// 990 progress.json 内容：进度+书签+高亮（都小）；library.json 内仍留一份同快照副本兼容旧版
    private struct ProgressStore990: Codable {
        var progress: [UUID: YUEProgress]; var bookmarks: [UUID: [YUEBookmark]]?
        var highlights: [UUID: [YUEHighlight]]?
    }

    init() {
        // 937 C1：文件不存在 = 首启（示例书）；文件在但读不出 = 损坏——备份原件、逐本抢救、
        // 明说提示，绝不再静默清库塞示例书再被下一次 save() 覆盖原件。
        var loadedLibrary990 = false
        if let d = try? Data(contentsOf: url) {
            if let s = try? JSONDecoder().decode(Store.self, from: d) {
                books = s.books; progress = s.progress; bookmarks = s.bookmarks ?? [:]; highlights = s.highlights ?? [:]
                loadedLibrary990 = true
            } else {
                let salvaged = Self.salvage937(d)
                books = salvaged.0; progress = salvaged.1; bookmarks = salvaged.2; highlights = salvaged.3
                loadedLibrary990 = true
                do {
                    let bak = try YUECorruptBackup937.backup(url)
                    corruptNotice937 = "书库文件损坏，已备份原件（\(bak?.lastPathComponent ?? "备份")），抢救回 \(books.count) 本书。备份不会自动删除。"
                } catch {
                    saveBlocked937 = true
                    corruptNotice937 = "书库文件损坏且备份失败（\(error.localizedDescription)），已暂停写入以免覆盖原件，抢救回 \(books.count) 本书。"
                }
                importError = corruptNotice937
            }
        } else if FileManager.default.fileExists(atPath: url.path) {
            // 文件在但读不了（权限/IO）：同样不塞示例书、不覆盖
            saveBlocked937 = true
            corruptNotice937 = "书库文件读不出来，已暂停写入以免覆盖原件，请重启 App 再试。"
            importError = corruptNotice937
        } else {
            books = YUESampleBooks.all
        }
        // 990 progress.json 覆盖书库内的进度副本（它更新或同快照）；首启示例书不合并
        if loadedLibrary990 { mergeProgressFile990() }
        YUELibrary.current = self
        // 937 C2：进后台/被终止前把防抖中的写盘刷掉，进度不丢
        // 990 失活/进后台只刷脏的部分（只有进度脏就只写 progress.json，后台编码不冻主线程）；
        // 终止时进度文件小、主线程同步写完保底，整库仍走后台队列+保活
        for name in [UIApplication.didEnterBackgroundNotification,
                     UIApplication.willResignActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushDirty990(terminate: false) }
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushDirty990(terminate: true) }
        }
    }

    /// 937 逐条抢救：整包解码失败时，books/progress/bookmarks/highlights 逐项解，坏的丢、好的留
    private static func salvage937(_ d: Data) -> ([YUEBook], [UUID: YUEProgress], [UUID: [YUEBookmark]], [UUID: [YUEHighlight]]) {
        guard let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return ([], [:], [:], [:]) }
        let dec = JSONDecoder()
        func one<T: Decodable>(_ v: Any, _ t: T.Type) -> T? {
            guard let data = try? JSONSerialization.data(withJSONObject: v) else { return nil }
            return try? dec.decode(t, from: data)
        }
        let books = (obj["books"] as? [Any] ?? []).compactMap { one($0, YUEBook.self) }
        var progress: [UUID: YUEProgress] = [:]
        for (k, v) in obj["progress"] as? [String: Any] ?? [:] {
            if let id = UUID(uuidString: k), let p = one(v, YUEProgress.self) { progress[id] = p }
        }
        var bookmarks: [UUID: [YUEBookmark]] = [:]
        for (k, v) in obj["bookmarks"] as? [String: Any] ?? [:] {
            if let id = UUID(uuidString: k), let m = one(v, [YUEBookmark].self) { bookmarks[id] = m }
        }
        var highlights: [UUID: [YUEHighlight]] = [:]
        for (k, v) in obj["highlights"] as? [String: Any] ?? [:] {
            if let id = UUID(uuidString: k), let m = one(v, [YUEHighlight].self) { highlights[id] = m }
        }
        return (books, progress, bookmarks, highlights)
    }

    /// 990 读 progress.json 覆盖进度/书签/高亮；损坏先备份原件再退回书库内副本，
    /// 备份失败暂停写 progress.json（不覆盖原件），与 library.json 同一套数据安全规则
    private func mergeProgressFile990() {
        guard FileManager.default.fileExists(atPath: progressURL990.path) else { return }
        if let d = try? Data(contentsOf: progressURL990),
           let s = try? JSONDecoder().decode(ProgressStore990.self, from: d) {
            progress = s.progress; bookmarks = s.bookmarks ?? [:]; highlights = s.highlights ?? [:]
            return
        }
        do {
            let bak = try YUECorruptBackup937.backup(progressURL990)
            noteCorrupt990("阅读进度文件损坏，已备份原件（\(bak?.lastPathComponent ?? "备份")），进度退回书库内副本。备份不会自动删除。")
        } catch {
            progressSaveBlocked990 = true
            noteCorrupt990("阅读进度文件损坏且备份失败（\(error.localizedDescription)），已暂停写入进度文件以免覆盖原件。")
        }
    }

    private func noteCorrupt990(_ msg: String) {
        corruptNotice937 = corruptNotice937.map { $0 + "；" + msg } ?? msg
        if importError == nil { importError = corruptNotice937 }
    }

    /// 937 用户确认损坏提示后调用：清提示；若此前因备份失败暂停写入，先重试备份，成功才恢复并落盘
    func acknowledgeCorrupt937() {
        if saveBlocked937 {
            do { _ = try YUECorruptBackup937.backup(url); saveBlocked937 = false }
            catch { corruptNotice937 = "备份仍失败（\(error.localizedDescription)），继续暂停写入以免覆盖原件。"; return }
        }
        if progressSaveBlocked990 {
            do { _ = try YUECorruptBackup937.backup(progressURL990); progressSaveBlocked990 = false }
            catch { corruptNotice937 = "进度文件备份仍失败（\(error.localizedDescription)），继续暂停写入进度文件以免覆盖原件。"; return }
        }
        corruptNotice937 = nil
        flushSave937()
    }

    /// 937 C2 防抖后台写：结构变更（书目/收藏/同步应用）整库写，1.2 秒合并、后台串行编码；
    /// 990 翻页进度走 saveProgress990 只写 progress.json，停顿防抖不再整库编码含 TXT 全文
    func save() {
        guard !saveBlocked937 else { return }
        wholeDirty990 = true
        let gen = saveGen937.next()
        saveTask937?.cancel()
        saveTask937 = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.writeNow937(gen: gen)
        }
    }

    /// 990 进度/书签/高亮专用写：只编码 progress.json（KB 级），同样 1.2 秒防抖+后台串行队列
    func saveProgress990() {
        guard !progressSaveBlocked990 else { return }
        progressDirty990 = true
        let gen = progressGen990.next()
        progressTask990?.cancel()
        progressTask990 = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.writeProgressNow990(gen: gen)
        }
    }

    /// 立即写盘（导入/编辑/删书/用户确认损坏后）：取消防抖，后台队列编码+保活写完，
    /// 主线程不再 sync 等整库编码冻屏（990；此前 saveQueue.sync 阻塞主线程）
    func flushSave937() {
        enqueueFlush990(whole: true, progress: true)
    }

    /// 990 失活/进后台/终止只刷脏的部分：只有进度脏就只写 progress.json，
    /// 不再每次失活整库编码；终止时进度文件主线程同步写完保底（小文件不冻屏）
    private func flushDirty990(terminate: Bool) {
        if terminate, progressDirty990, !progressSaveBlocked990 {
            progressTask990?.cancel(); progressTask990 = nil
            progressDirty990 = false
            _ = progressGen990.next()   // 作废队列里旧的进度快照
            Self.writeFile990(progressSnapshot990(), to: progressURL990)
        }
        guard wholeDirty990 || progressDirty990 else { return }
        enqueueFlush990(whole: wholeDirty990, progress: progressDirty990)
    }

    /// 990 统一入队：同快照先写 progress.json 再写 library.json（进度文件永不旧于书库文件，
    /// 中途被杀重启合并到的仍是较新进度）；代次复检让排队旧快照作废，串行队列保序
    private func enqueueFlush990(whole: Bool, progress: Bool) {
        saveTask937?.cancel(); saveTask937 = nil
        progressTask990?.cancel(); progressTask990 = nil
        let writeWhole = whole && !saveBlocked937
        let writeProgress = (progress || whole) && !progressSaveBlocked990
        guard writeWhole || writeProgress else { return }
        if writeWhole { wholeDirty990 = false }
        if writeProgress { progressDirty990 = false }
        let wholeGen = saveGen937.next()
        let progressGen = progressGen990.next()
        let store = writeWhole ? snapshot937() : nil
        let prog = writeProgress ? progressSnapshot990() : nil
        let url = url, progressURL = progressURL990
        let wholeGenBox = saveGen937, progressGenBox = progressGen990
        enqueueWrite990 {
            if let prog, progressGenBox.isCurrent(progressGen) {
                Self.writeFile990(prog, to: progressURL)
            }
            if let store, wholeGenBox.isCurrent(wholeGen) {
                Self.writeFile990(store, to: url)
            }
        }
    }

    /// 990 入队写盘并保活到写完（进后台被挂起前写完最后一笔）
    private func enqueueWrite990(_ work: @escaping () -> Void) {
        let bg = YUEBGTask990()
        bg.begin()
        Self.saveQueue937.async {
            work()
            bg.end()
        }
    }

    private func snapshot937() -> Store {
        // Hark 影音：网盘电子书由 YUEBridge 管（drive.json），不写进 library.json
        Store(books: books.filter { !YUEBridge.isBridged($0.id) }, progress: progress, bookmarks: bookmarks, highlights: highlights)
    }

    private func progressSnapshot990() -> ProgressStore990 {
        ProgressStore990(progress: progress, bookmarks: bookmarks, highlights: highlights)
    }

    nonisolated private static func writeFile990<T: Encodable>(_ value: T, to file: URL) {
        guard let d = try? JSONEncoder().encode(value) else { return }
        try? d.write(to: file, options: .atomic)
    }

    private func writeNow937(gen: Int) {
        wholeDirty990 = false
        progressDirty990 = false   // 整库写同快照带 progress.json，进度脏一并清
        let s = snapshot937(), prog = progressSnapshot990()
        let url = url, progressURL = progressURL990
        let genBox941 = saveGen937
        let writeProgress = !progressSaveBlocked990
        enqueueWrite990 {
            // 941 串行队列 + 锁代次复检（不 main.sync）：排队中的旧快照作废
            guard genBox941.isCurrent(gen) else { return }
            if writeProgress { Self.writeFile990(prog, to: progressURL) }   // 990 先进度后书库
            Self.writeFile990(s, to: url)
        }
    }

    private func writeProgressNow990(gen: Int) {
        progressDirty990 = false
        let prog = progressSnapshot990(), progressURL = progressURL990
        let genBox = progressGen990
        enqueueWrite990 {
            guard genBox.isCurrent(gen) else { return }
            Self.writeFile990(prog, to: progressURL)
        }
    }

    func progress(of b: YUEBook) -> YUEProgress { progress[b.id] ?? YUEProgress() }

    /// 全书完成度 0...1
    func percent(of b: YUEBook) -> Double {
        if let v = YUEBridge.placeholderPercent(b) { return v }      // Hark 影音：还没打开过的网盘书
        let p = progress(of: b)
        if b.format == .pdf {
            guard p.lastRead != nil, let n = b.pageCount, n > 0 else { return 0 }
            return min(1, Double(p.chapter + 1) / Double(n))
        }
        guard !b.chapters.isEmpty else { return 0 }
        // 991 offset 钳 0...1；非真读完（末章 offset≥0.999）封顶 0.994，
        // 详情/书架四舍五入显示不再在 99.5%+ 冒充 100%（与阅读器页脚同口径）
        let off991 = min(max(p.offset, 0), 1)
        let whole991 = (Double(p.chapter) + off991) / Double(b.chapters.count)
        if p.chapter >= b.chapters.count - 1 && off991 >= 0.999 { return 1 }
        return min(0.994, max(0, whole991))
    }

    /// 编辑书籍信息（书名、作者、出版社、简介、封面）后整体替换并持久化。
    /// 封面文件换了时，删掉旧的非默认封面文件并清缓存（默认封面 cover.jpg 保留，供「恢复默认封面」）。
    func update(_ book: YUEBook) {
        guard let i = books.firstIndex(where: { $0.id == book.id }) else { return }
        let old = books[i]
        if old.coverFile != book.coverFile {
            YUECoverArt.forget(old)
            if let f = old.coverFile, f != YUEBookParser.coverFileName {
                try? FileManager.default.removeItem(at: old.directoryURL.appendingPathComponent(f))
            }
        }
        books[i] = book
        flushSave937()   // 937 编辑信息是结构变更，立即落盘不防抖
        YUEBridge.didUpdate(book)                                    // Hark 影音：网盘书的修改存 drive.json
    }

    /// 导入后自动联网补全封面与简介（UserDefaults「autoFetchMetadata」，默认开）
    nonisolated static let autoFetchMetadataKey = "autoFetchMetadata"
    var autoFetchMetadata: Bool {
        get { UserDefaults.standard.object(forKey: Self.autoFetchMetadataKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.autoFetchMetadataKey); objectWillChange.send() }
    }

    func update(_ b: YUEBook, chapter: Int, offset: Double) {
        progress[b.id] = YUEProgress(chapter: chapter, offset: offset, lastRead: .now)
        saveProgress990()   // 990 翻页只写 progress.json，不整库编码
        YUEBridge.didSetProgress(b, chapter: chapter, offset: offset)   // Hark 影音：写回原来的电子书进度
    }

    /// 内置示例书（首启自动进书库）：新数据 sourceKey 标记，旧持久化数据靠书名+作者+无来源无封面识别
    func isSample(_ b: YUEBook) -> Bool {
        if b.sourceKey == "yue-sample" { return true }
        return b.sourceKey == nil && b.coverFile == nil
            && YUESampleBooks.all.contains { $0.title == b.title && $0.author == b.author }
    }
    /// 书架数（示例书不计入）：首页书架卡/书架统计/搜索提示等计数统一走这里
    var shelfBookCount: Int { books.filter { !isSample($0) }.count }

    var currentlyReading: YUEBook? {
        books.filter { progress[$0.id]?.lastRead != nil }
            .max { (progress[$0.id]?.lastRead ?? .distantPast) < (progress[$1.id]?.lastRead ?? .distantPast) }
    }

    /// 收藏的书（482 我的收藏）：按收藏时间倒序，旧数据无收藏时间按上架时间
    var favoriteBooks: [YUEBook] {
        books.filter { $0.isFavorite }
            .sorted { ($0.favoritedAt ?? $0.addedAt) > ($1.favoritedAt ?? $1.addedAt) }
    }

    /// 收藏 / 取消收藏（482）：改书库内副本并持久化；网盘书同步写 drive.json 缓存，
    /// 否则 resync 用缓存/占位书重建时会把收藏冲掉
    func toggleFavorite(_ b: YUEBook) {
        guard let i = books.firstIndex(where: { $0.id == b.id }) else { return }
        books[i].isFavorite.toggle()
        books[i].favoritedAt = books[i].isFavorite ? .now : nil
        save()
        YUEBridge.didUpdate(books[i])
    }

    func remove(_ b: YUEBook) {
        YUEBridge.delete(b)                                          // Hark 影音：网盘书 = 移出阅读库，网盘文件不动
        books.removeAll { $0.id == b.id }; progress[b.id] = nil; bookmarks[b.id] = nil; highlights[b.id] = nil; flushSave937()   // 937 删书立即落盘
        YUECoverArt.forget(b)
        YUEFileLocations.removeBookFiles(for: b.id)          // EPUB 解压内容 / PDF / 封面图
    }

    /// 剩余阅读时间（分钟），按每分钟 400 字估算；PDF 按每页 2 分钟
    func minutesLeft(of b: YUEBook) -> Int {
        if b.format == .pdf { return Int((Double(b.pageCount ?? 0) * (1 - percent(of: b)) * 2).rounded(.up)) }
        return Int((Double(b.wordCount) * (1 - percent(of: b)) / 400).rounded(.up))
    }

    /// 当前位置的标题：章名；PDF 为「第 x / n 页」
    func locationTitle(of b: YUEBook) -> String {
        let p = progress(of: b)
        if b.format == .pdf { return "第 \(p.chapter + 1) / \(b.pageCount ?? 0) 页" }
        guard !b.chapters.isEmpty else { return "" }
        return b.chapters[min(p.chapter, b.chapters.count - 1)].displayTitle491 // 491 显示清理
    }

    // MARK: 书签

    func bookmarks(of b: YUEBook) -> [YUEBookmark] {
        (bookmarks[b.id] ?? []).sorted { ($0.chapter, $0.createdAt) < ($1.chapter, $1.createdAt) }
    }

    func bookmark(in b: YUEBook, chapter: Int, page: String) -> YUEBookmark? {
        let key = Self.snippet(page)
        return bookmarks[b.id]?.first { $0.chapter == chapter && !key.isEmpty && page.contains($0.snippet) }
            ?? bookmarks[b.id]?.first { $0.chapter == chapter && $0.snippet == key }
    }

    func toggleBookmark(in b: YUEBook, chapter: Int, chapterTitle: String, page: String, ratio851: Double? = nil) {
        if let m = bookmark(in: b, chapter: chapter, page: page) {
            bookmarks[b.id]?.removeAll { $0.id == m.id }
        } else {
            bookmarks[b.id, default: []].append(YUEBookmark(chapter: chapter, snippet: Self.snippet(page),
                                                             chapterTitle: chapterTitle, ratio851: ratio851))
        }
        saveProgress990()   // 990 书签在 progress.json 里
    }

    func deleteBookmark(_ m: YUEBookmark, in b: YUEBook) {
        bookmarks[b.id]?.removeAll { $0.id == m.id }; saveProgress990()
    }

    /// 页首片段：去掉缩进后的前 24 个字
    static func snippet(_ page: String) -> String {
        String(page.trimmingCharacters(in: CharacterSet(charactersIn: "\u{3000} \n")).prefix(24))
    }

    // MARK: 导入（合并书斋：TXT 编码识别 + 分章、EPUB、PDF；实现见 Import/LibraryImport.swift）

    /// 旧接口：保留函数名，内部走统一的 importBooks（后台解析，失败信息写进 importError）
    func importTXT(from fileURL: URL) throws {
        importBooks([fileURL])
    }

    /// 编码识别：BOM → UTF-8 → GB18030 → GBK → Big5（书斋 TextDecoder）
    static func decode(_ data: Data) -> String { YUETextDecoder.decode(data).text }

    /// 按「第X章/回/节/卷」「序章/楔子/番外」「Chapter X」切章；切不出来每约 1 万字一节（书斋 TXTParser）
    static func splitChapters(_ raw: String) -> [YUEChapter] {
        YUEBookParser.chapters(fromTXT: YUETXTParser.normalize(raw))
    }
}

// MARK: - 阅读设置（AppStorage 持久化）

enum YUEReaderTheme: String, CaseIterable, Identifiable {
    case paper, sepia, mint, night
    var id: String { rawValue }
    var name: String { ["paper": "纸白", "sepia": "米黄", "mint": "护眼", "night": "夜间"][rawValue]! }
    var bgHex: UInt32 { switch self {
        case .paper: 0xFAFAF7; case .sepia: 0xF3E9D2
        case .mint: 0xDCE8DA; case .night: 0x16171A } }
    var fgHex: UInt32 { switch self {
        case .paper: 0x222222; case .sepia: 0x4A3B28
        case .mint: 0x2E3B2E; case .night: 0x9EA2A8 } }
    var bg: Color { Color(hex: bgHex) }
    var fg: Color { Color(hex: fgHex) }
    /// EPUB 注入 CSS 用
    var bgCSS: String { String(format: "#%06X", bgHex) }
    var fgCSS: String { String(format: "#%06X", fgHex) }
    var isDark: Bool { self == .night }
}

enum YUEReadMode: String, CaseIterable, Identifiable {
    case page = "翻页", curl = "卷页", scroll = "滚动"  // 999 Page Curl 卷页
    var id: String { rawValue }
}

enum YUEReaderFont: String, CaseIterable, Identifiable {
    case system = "苹方", serif = "宋体", kai = "楷体", custom = "自定义"
    /// 自定义字体（FontManager 导入）的 PostScript 名，存在 UserDefaults「customFontName」
    static var customFontName: String { UserDefaults.standard.string(forKey: "customFontName") ?? "" }
    var id: String { rawValue }
    /// 排版与显示共用同一个 UIFont，分页测量才和屏幕上一致；字体不存在时退回系统字体
    func uiFont(_ size: CGFloat) -> UIFont {
        switch self {
        case .system: return .systemFont(ofSize: size)
        case .serif: return UIFont(name: "STSongti-SC-Regular", size: size) ?? .systemFont(ofSize: size)
        case .kai: return UIFont(name: "STKaiti", size: size)
            ?? UIFont(name: "STKaitiSC-Regular", size: size) ?? .systemFont(ofSize: size)
        case .custom: return YUEFontManager.shared.font(named: Self.customFontName, size: size)
        }
    }
    func font(_ size: CGFloat) -> Font { Font(uiFont(size) as CTFont) }
}

/// 字间距（2026-12-13）：按 em 计，实际 kern = em × 字号
enum YUELetterSpacing: String, CaseIterable, Identifiable {
    case compact, standard, loose
    var id: String { rawValue }
    var name: String { switch self { case .compact: "紧凑"; case .standard: "标准"; case .loose: "宽松" } }
    var em: CGFloat { switch self { case .compact: 0; case .standard: 0.05; case .loose: 0.12 } }
    /// TextKit `.kern` / SwiftUI `.kerning` 用的点数
    func kern(_ fontSize: CGFloat) -> CGFloat { em * fontSize }
}

/// 页面左右边距（2026-12-13）
enum YUEPageMargin: String, CaseIterable, Identifiable {
    case narrow, standard, wide
    var id: String { rawValue }
    var name: String { switch self { case .narrow: "窄"; case .standard: "标准"; case .wide: "宽" } }
    var points: CGFloat { switch self { case .narrow: 14; case .standard: 20; case .wide: 28 } }
}

// MARK: - 小工具

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

/// 按真实排版切页：用 TextKit 以阅读器同款字体、行距逐页填充文本容器，填满即分页
func paginate(_ text: String, size: CGSize, font: YUEReaderFont, fontSize: CGFloat, lineSpacing: CGFloat,
              kern: CGFloat = 0) -> [String] {
    let body = text.components(separatedBy: "\n")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
        .map { "\u{3000}\u{3000}" + $0 }
        .joined(separator: "\n")
    guard !body.isEmpty, size.width > 50, size.height > 50 else { return [body] }

    let style = NSMutableParagraphStyle()
    style.lineSpacing = lineSpacing
    style.lineBreakMode = .byWordWrapping
    let storage = NSTextStorage(string: body, attributes: [.font: font.uiFont(fontSize), .paragraphStyle: style,
                                                           .kern: kern])
    let layout = NSLayoutManager()
    storage.addLayoutManager(layout)

    // 留一点余量，避免 SwiftUI 与 TextKit 行高的细微差异导致最后一行被裁
    let box = CGSize(width: size.width, height: size.height - fontSize * 0.6)
    let ns = body as NSString
    var pages: [String] = []
    while true {
        let container = NSTextContainer(size: box)
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let glyphs = layout.glyphRange(for: container)
        guard glyphs.length > 0 else { break }
        let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let page = ns.substring(with: chars).trimmingCharacters(in: .newlines)
        if !page.isEmpty { pages.append(page) }
        if NSMaxRange(glyphs) >= layout.numberOfGlyphs { break }
        if pages.count > 5000 { break }                       // 保险
    }
    return pages.isEmpty ? [""] : pages
}
