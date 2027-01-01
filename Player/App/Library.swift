import Foundation
import UIKit
import SwiftUI

struct LibraryFolder: Codable, Identifiable, Hashable {
    var id = UUID()
    var sourceId: UUID
    var dir: RemoteFile
    var title: String
}

struct LibraryFile: Codable, Identifiable, Hashable {
    var id: String
    var sourceId: UUID
    var file: RemoteFile
    var season: Int?
    var episode: Int?
    var subtitles: [RemoteFile] = []
    var episodeTitle: String?
    var still: URL?
    /// 单集简介 from a local <episodedetails> nfo (TMDB ones are fetched on demand)
    var episodeOverview: String? = nil
}

struct LibraryItem: Codable, Identifiable, Hashable {
    var id: String
    var kind: String              // movie | tv
    var title: String
    var originalTitle: String?
    var year: Int?
    var overview: String?
    var poster: URL?
    var backdrop: URL?
    var rating: Double?
    var tmdbId: Int?
    var genres: [String]? = nil
    var certification: String? = nil
    var countries: [String]? = nil
    var keywords: [String]? = nil     // TMDB keywords (lowercased English), used for the BL shelf
    var collectionId: Int? = nil      // TMDB belongs_to_collection (movies), groups a series in the 电影 grid
    var collectionName: String? = nil
    var collectionPoster: URL? = nil
    var regions: [String]? = nil      // ISO country codes, origin first (region sub-tabs)
    var lang: String? = nil           // TMDB original_language
    var dbId: String? = nil           // Douban subject id ("" = looked up, not found)
    var dbRating: Double? = nil
    var dbIntro: String? = nil
    var dbGenres: [String]? = nil     // Douban genres (「同性」 marks BL); nil = not looked up yet
    var logo: URL? = nil              // 1.23.168 本地 clearlogo.png / logo.png
    var nfoTmdb: Int? = nil           // 1.23.168 本地 NFO 里写的 tmdb id（条目 id 为负时拿来取 TMDB 剧名 logo）
    var files: [LibraryFile]
    var added = Date()

    var isTV: Bool { kind == "tv" }
    var seasons: [Int] { Array(Set(files.compactMap { $0.season })).sorted() }
}

@MainActor
/// 1055 自愈状态（忙碌可见）：active=已入队/正在更新海报，failed=已真尝试
/// 失败、冷却中稍后自动重试。卡片占位据此显示，不再干等「图片加载失败」。
final class PosterHealState1055: ObservableObject {
    static let shared = PosterHealState1055()
    @Published private(set) var active: Set<String> = []
    @Published private(set) var failed: Set<String> = []
    @Published private(set) var rescraping: Set<String> = []   // 1055 正在重新刮削（卡片文案区分）
    func queued1055(_ id: String) { failed.remove(id); active.insert(id) }
    func succeeded1055(_ id: String) { active.remove(id); failed.remove(id); rescraping.remove(id) }
    func failed1055(_ id: String) { active.remove(id); failed.insert(id); rescraping.remove(id) }
    func idle1055(_ id: String) { active.remove(id); rescraping.remove(id) }
    func rescrape1055(_ id: String) { active.insert(id); rescraping.insert(id) }
}

@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()
    @Published var folders: [LibraryFolder] = []
    @Published var items: [LibraryItem] = [] { didSet { indexDirty = true; scheduleCollections() } }
    /// 1.23.47：「待确认匹配」里的条目数
    @Published private(set) var pendingCount = PendingMatches.shared.count
    func refreshPending() {
        let n = PendingMatches.shared.count
        if pendingCount != n { pendingCount = n }
    }
    /// 同一文件夹里已匹配条目的 动画数 / 总数（30 秒重算一次）
    private var siblingStats: [String: (anime: Int, total: Int)] = [:]
    private var siblingAt = Date.distantPast

    /// 条目所在文件夹（去掉季文件夹）和它的上一级，带来源 id。
    nonisolated static func folderKeys(_ it: LibraryItem) -> (own: String, parent: String)? {
        guard let f = it.files.first else { return nil }
        var comps = f.file.path.split(separator: "/").map(String.init)
        if let last = comps.last, last.range(of: #"(?i)^(season\s*\d+|s\d{1,3}|specials?)$|第[0-9一二三四五六七八九十]+季"#, options: .regularExpression) != nil {
            comps.removeLast()
        }
        let src = f.sourceId.uuidString + ":"
        return (src + comps.joined(separator: "/"), src + comps.dropLast().joined(separator: "/"))
    }

    /// 匹配线索：路径关键词 → 同文件夹里已匹配条目的投票；再带上本地季 / 集数。
    func matchHint(_ it: LibraryItem) -> MatchHint {
        var h = MatchHint()
        for f in it.files {
            if let s = f.season, let e = f.episode { h.seasons[s] = max(h.seasons[s] ?? 0, e) }
        }
        if !it.isTV { h.seasons = [:] }
        h.anime = MatchHint.fromPaths(it.files.prefix(3).map { $0.file.path + "/" + $0.file.name })
        if h.anime == nil, let keys = Self.folderKeys(it) {
            if Date().timeIntervalSince(siblingAt) > 30 {
                var st: [String: (anime: Int, total: Int)] = [:]
                for x in items where (x.tmdbId ?? 0) > 0 {
                    guard let k = Self.folderKeys(x) else { continue }
                    let a = (x.genres ?? []).contains("动画") ? 1 : 0
                    for key in Set([k.own, k.parent]) {
                        let v = st[key] ?? (0, 0)
                        st[key] = (v.anime + a, v.total + 1)
                    }
                }
                siblingStats = st; siblingAt = Date()
            }
            for key in [keys.own, keys.parent] {
                guard let v = siblingStats[key], v.total >= 4 else { continue }
                let r = Double(v.anime) / Double(v.total)
                if r >= 0.7 { h.anime = true } else if r <= 0.15 { h.anime = false }
                break
            }
        }
        return h
    }
    /// 1.23.34：片库变化后 3 秒重算「合集归厂牌」
    private var collTask: Task<Void, Never>?
    private func scheduleCollections() {
        collTask?.cancel()
        collTask = Task { @MainActor in
            // 扫描中片库每几秒就变，放慢到 20 秒；计算放到后台线程
            try? await Task.sleep(for: .seconds(self.scanning ? 20 : 3))
            if Task.isCancelled { return }
            let snap = self.items
            let m = await Task.detached(priority: .utility) { Groupings.computeCollections(snap) }.value
            if Task.isCancelled { return }
            Groupings.applyCollections(m)
        }
    }
    private var backfillingStudios = false
    /// id → position, rebuilt lazily after `items` changes: cards / player look an item up without scanning the whole list.
    private var indexDirty = true
    private var indexCache: [String: Int] = [:]
    func item(_ id: String) -> LibraryItem? {
        if indexDirty {
            indexCache = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
            indexDirty = false
        }
        guard let i = indexCache[id], i < items.count, items[i].id == id else { return items.first { $0.id == id } }
        return items[i]
    }
    @Published var scanning = false
    let live = ScanLive()
    var progress: String {
        get { live.progress }
        set { if live.progress != newValue { live.progress = newValue } }
    }
    @Published var lastResult: String?
    /// 933 扫描中再点扫描已排队（首页顶部胶囊明说，不再 guard 静默）
    @Published var scanQueued933 = false
    @Published var dirScan: String?          // 单个文件夹重新扫描时顶部胶囊显示
    @Published var lastScan: Date? = UserDefaults.standard.object(forKey: "lib.lastScan") as? Date
    private var rescanPending = false
    private var pendingForce = false
    var scanFound = 0 { didSet { pushLine() } }          // video files found so far
    var scanDone = 0 { didSet { pushLine() } }           // files in library with poster matched (or tried)
    var foldersLeft = 0 { didSet { if foldersLeft != oldValue { pushLine() } } }
    var foldersRead = 0 { didSet { if foldersRead / 5 != oldValue / 5 { pushLine() } } }
    var matching = false
    var countLine: String? {
        guard scanning else { return nil }
        // 1.23.102：分阶段说清楚在干什么（用户：扫盘后资源到底多少不清楚）
        if foldersLeft > 0 { return "① 读取目录：已读 \(foldersRead) 个文件夹，还剩 \(foldersLeft) 个 · 已找到 \(scanFound) 个视频" }
        let left = max(0, scanFound - scanDone)
        if left > 0 { return "② 匹配海报：\(min(scanDone, scanFound)) / \(scanFound) 个视频，剩 \(left) 个" }
        return "③ 整理合并中（同一部剧 / 多版本合成一条），完成后数字会变少一点"
    }
    private func pushLine() {
        let l = countLine
        if live.line != l { live.line = l }
    }
    private static let ioQueue = DispatchQueue(label: "library.save", qos: .utility)
    nonisolated(unsafe) private static var lastSavedSig: Int?      // touched only on ioQueue
    @Published private(set) var enriching = false
    @Published private(set) var enrichLeft = 0

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }()

    private struct Snapshot: Codable { var folders: [LibraryFolder]; var items: [LibraryItem] }

    /// 1.23.64：片库文件可能有好几 MB，以前在主线程同步解码，启动白屏 5–6 秒。改为后台读，读完前首页显示占位。
    /// 读完之前不写盘（否则会用空片库覆盖文件）。
    @Published private(set) var loaded = false
    /// 1.23.68 冷启动：先读小的首页快照（home.json：继续观看 + 最近 300 部），立刻画首页；完整片库读完再替换
    @Published private(set) var preview = false
    private var previewIds: Set<String> = []
    private var saveWanted = false
    func waitLoaded() async {
        while !loaded { try? await Task.sleep(nanoseconds: 50_000_000) }
    }
    private nonisolated static func readSnapshot(_ url: URL) -> Snapshot? {
        guard let d = try? Data(contentsOf: url), var s = try? JSONDecoder().decode(Snapshot.self, from: d) else { return nil }
        // titles saved before 1.22.17 could end in a dangling "(" ("航海王 (") and never matched TMDB
        for i in s.items.indices where s.items[i].tmdbId == nil {
            var c = s.items[i].title
            while let l = c.last, "([（【{〔「 ".contains(l) { c.removeLast() }
            if c != s.items[i].title, !c.isEmpty { s.items[i].title = c }
        }
        return s
    }

    private init() {
        let url = fileURL
        let homeURL = url.deletingLastPathComponent().appendingPathComponent("home.json")
        Task.detached(priority: .userInitiated) { Groupings.loadMemo() }
        Task.detached(priority: .userInitiated) {
            if let d = try? Data(contentsOf: homeURL), let lite = try? JSONDecoder().decode([LibraryItem].self, from: d), !lite.isEmpty {
                await MainActor.run {
                    let me = LibraryStore.shared
                    guard !me.loaded else { return }
                    me.previewIds = Set(lite.map(\.id))
                    let have = Set(me.items.map(\.id))
                    me.items = me.items + lite.filter { !have.contains($0.id) }
                    me.filterNonVideo924()   // 924 首屏预览也不显其他分类条目
                    me.preview = true
                    // 首屏横幅 + 继续观看的图先从磁盘读进内存
                    var urls: [URL] = []
                    for it in lite.prefix(24) { if let p = itemArtURL1031(it) { urls.append(p) } }
                    Task { @MainActor in await PosterCache.shared.warm(urls) }
                }
            }
            let s = LibraryStore.readSnapshot(url)
            await MainActor.run {
                let me = LibraryStore.shared
                if let s {
                    // 读盘期间如果已经有新加的（极少），保留新的，再补上盘里的
                    // 快照里的条目换成完整片库里的那份
                    let mine = me.items.filter { !me.previewIds.contains($0.id) }
                    let haveF = Set(me.folders.map(\.id)), haveI = Set(mine.map(\.id))
                    let f = me.folders + s.folders.filter { !haveF.contains($0.id) }
                    let i = mine + s.items.filter { !haveI.contains($0.id) }
                    me.folders = f; me.items = i
                    me.filterNonVideo924()   // 924 已扫进影视库的其他分类条目不显示（源文件不动）
                }
                me.previewIds = []
                me.loaded = true
                me.preview = false
                if me.saveWanted { me.saveWanted = false; me.save() }
                // 1.23.72：升级后第一次启动还没有 home.json，读完马上写一份，下次冷启动就能秒开
                else if !FileManager.default.fileExists(atPath: homeURL.path) { me.save() }
                // 首页先画出来，再预热海报
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    me.warmPostersAtLaunch()
                }
            }
        }
        // a coalesced save still waiting must hit disk before iOS suspends us
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.saveTask != nil { self.saveTask?.cancel(); self.saveNow() } }
        }
    }
    /// Encode + write off the main thread (library.json can be several MB).
    /// Same show split across folders (e.g. one folder per season) → one item per TMDB id.
    /// Items folded into another by mergeDuplicateShows (old id → surviving id), so an open detail page follows it.
    private(set) var mergedInto: [String: String] = [:]
    func resolve(_ id: String) -> String {
        var cur = id, n = 0
        while let nx = mergedInto[cur], n < 8, !items.contains(where: { $0.id == cur }) { cur = nx; n += 1 }
        return cur
    }
    /// Files the user split off into their own item (版本 › 编辑这个版本的信息): file id → item key. buildItems honours it.
    nonisolated static let splitKey = "lib.splitFiles"
    nonisolated static func splitFiles() -> [String: String] { (UserDefaults.standard.dictionary(forKey: splitKey) as? [String: String]) ?? [:] }

    /// Take one version out of a merged film into an item of its own; returns the new item id.
    func splitVersion(_ itemId: String, fileId: String) -> String? {
        guard let j = items.firstIndex(where: { $0.id == itemId }), items[j].files.count > 1,
              let fi = items[j].files.firstIndex(where: { $0.id == fileId }) else { return nil }
        let key = "split:" + fileId
        var m = Self.splitFiles(); m[fileId] = key
        UserDefaults.standard.set(m, forKey: Self.splitKey)
        var src = items[j]
        let f = src.files.remove(at: fi)
        items[j] = src
        var n = src
        n.id = key
        n.files = [f]
        n.added = Date()
        items.insert(n, at: j + 1)
        mergedInto[key] = nil
        Groupings.invalidateCaches()
        save()
        return key
    }

    /// 1.23.46：从条目 id（扫描分组键）读出文件本身的类型和年份："tv:片名:2015"、"movie:片名:2003:p上"
    nonisolated static func keyInfo(_ id: String) -> (kind: String?, year: Int?) {
        var parts = id.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard let head = parts.first, head == "tv" || head == "movie" else { return (nil, nil) }
        if parts.count > 2, parts.last?.hasPrefix("p") == true, Int(parts.last!) == nil { parts.removeLast() }
        let y = parts.count > 2 ? Int(parts.last!) : nil
        return (head, y.flatMap { (1900...2100).contains($0) ? $0 : nil })
    }
    nonisolated static func titleKey(_ id: String) -> String {
        var parts = id.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count > 1 else { return id }
        parts.removeFirst()
        if parts.count > 1, parts.last?.hasPrefix("p") == true, Int(parts.last!) == nil { parts.removeLast() }
        if parts.count > 1, Int(parts.last!) != nil { parts.removeLast() }
        return parts.joined(separator: ":")
    }
    /// 同一个 TMDB id 的两个条目能不能合成一页。电影/剧集不混；年份差两年以上的不合
    /// （剧集例外：季不重叠，说明是同一部剧按季分了文件夹）
    nonisolated static func canMerge(_ a: LibraryItem, _ b: LibraryItem) -> Bool {
        let x = keyInfo(a.id), y = keyInfo(b.id)
        if a.isTV && b.isTV && namedLike(a) && namedLike(b) { return true }   // 1.23.181
        if let k1 = x.kind, let k2 = y.kind, k1 != k2 { return false }
        // 1.23.103：来自不同网盘的同一个 TMDB id → 同一部，合到一个详情页（各网盘作为版本）
        if Set(a.files.map(\.sourceId)).isDisjoint(with: Set(b.files.map(\.sourceId))) { return true }
        // 电影：两边都没写年份、片名也不一样的，多半是乱名字搜到了同一部（「其他」里的片），不合
        if x.kind == "movie", y.kind == "movie", x.year == nil || y.year == nil, titleKey(a.id) != titleKey(b.id) { return false }
        if let y1 = x.year, let y2 = y.year, abs(y1 - y2) > 1 {
            // 1.23.101：剧集同一个 TMDB id 一律合并（哆啦A梦 不同年份文件夹各自成条，用户要整合在一起）；重复的集作为版本
            return a.isTV && b.isTV
        }
        return true
    }

    /// 1.23.174：之前每次存盘都对同 TMDB id 的条目两两调 canMerge（每次都拆 id 字符串、建网盘 Set），
    /// 几千部「其他」匹配到同一个 id 时主线程卡 10 秒以上被系统杀（0x8BADF00D）。现在每个条目只解析一次，比较只用缓存。
    private struct MergeInfo { let kind: String?; let year: Int?; let title: String; var srcs: Set<UUID>; var named = false }
    /// 1.23.181：扫描键里的片名含匹配到的剧名（去空格/标点、小写）
    nonisolated static func namedLike(_ it: LibraryItem) -> Bool {
        func n(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }
        let t = n(it.title), k = n(titleKey(it.id))
        return t.count >= 2 && k.contains(t)
    }
    private static func mergeOK(_ x: MergeInfo, _ y: MergeInfo, _ xTV: Bool, _ yTV: Bool) -> Bool {
        // 1.23.181：两边都已匹配成同一部剧集 → 一律合并（百家讲坛 各讲座文件夹没有 SxxEyy，扫描键是 movie:，以前被「片名不同」挡住）
        // 只在两边的文件夹名都含剧名时（防止几千部乱匹配的「其他」被合成一部）
        if xTV && yTV && x.named && y.named { return true }
        if let k1 = x.kind, let k2 = y.kind, k1 != k2 { return false }
        if x.srcs.isDisjoint(with: y.srcs) { return true }
        if x.kind == "movie", y.kind == "movie", x.year == nil || y.year == nil, x.title != y.title { return false }
        if let y1 = x.year, let y2 = y.year, abs(y1 - y2) > 1 { return xTV && yTV }
        return true
    }
    private var lastMergeSig: Int?
    private func mergeDuplicateShows() {
        var first: [Int: [Int]] = [:]
        // 没有新匹配 / 新文件时整段跳过（每 30 秒存盘都会进来）
        var h = Hasher(); h.combine(items.count); h.combine(MetaPrefs.mergeVersions)
        for it in items { h.combine(it.tmdbId); h.combine(it.files.count) }
        let sig = h.finalize()
        if sig == lastMergeSig { return }
        lastMergeSig = sig
        var merged = items
        var info = [MergeInfo?](repeating: nil, count: merged.count)
        var drop = IndexSet()
        let mergeMovies = MetaPrefs.mergeVersions
        for i in merged.indices {
            guard let t0 = merged[i].tmdbId else { continue }
            let tv = merged[i].isTV
            if !tv && !mergeMovies { continue }
            let t = tv ? t0 : -t0
            let ki = Self.keyInfo(merged[i].id)
            let me = MergeInfo(kind: ki.kind, year: ki.year, title: Self.titleKey(merged[i].id), srcs: Set(merged[i].files.map(\.sourceId)), named: tv && Self.namedLike(merged[i]))
            if let k = first[t]?.first(where: { Self.mergeOK(info[$0]!, me, merged[$0].isTV, tv) }) {
                let have = Set(merged[k].files.map(\.id))
                merged[k].files += merged[i].files.filter { !have.contains($0.id) }
                merged[k].added = max(merged[k].added, merged[i].added)
                info[k]!.srcs.formUnion(me.srcs)
                mergedInto[merged[i].id] = merged[k].id
                drop.insert(i)
            } else { first[t, default: []].append(i); info[i] = me }
        }
        guard !drop.isEmpty else { return }
        merged.remove(atOffsets: drop)
        items = merged
        Groupings.invalidateCaches()
    }

    /// Coalesced: encoding several MB of JSON every few seconds during enrich ran the CPU at 74% (cpu_resource report, 1.21.7).
    private var saveTask: Task<Void, Never>?
    /// 多设备同步 laid a drive's snapshot in.
    func syncDidImport() {
        Groupings.invalidateCaches()
        saveTask?.cancel(); saveTask = nil
        saveNow()
    }
    private func save() {
        guard loaded else { saveWanted = true; return }
        guard saveTask == nil else { return }
        saveTask = Task { @MainActor [weak self] in
            // while scanning / matching the library changes every few seconds; rewriting the whole JSON each time
            // dirtied 17 GB in 96 min (diskwrites report, 1.22.26). Busy = at most every 30 s.
            let busy = self?.scanning == true || self?.matching == true || self?.refreshingOnline == true || (self?.enrichLeft ?? 0) > 0
            try? await Task.sleep(nanoseconds: busy ? 30_000_000_000 : 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }
    private func saveNow() {
        saveTask = nil
        guard loaded else { saveWanted = true; return }
        mergeDuplicateShows()
        let snap = Snapshot(folders: folders, items: items)
        let url = fileURL
        // 首页快照：继续观看 + 最近添加的 300 部
        var lite: [LibraryItem] = []
        for e in Groupings.continueWatching(items) where !lite.contains(where: { $0.id == e.item.id }) { lite.append(e.item) }
        let liteIds = Set(lite.map(\.id))
        lite += items.sorted { $0.added > $1.added }.filter { !liteIds.contains($0.id) }.prefix(300)
        let homeURL = url.deletingLastPathComponent().appendingPathComponent("home.json")
        Self.ioQueue.async {
            if let d = try? JSONEncoder().encode(lite) { try? d.write(to: homeURL, options: .atomic) }
            guard let d = try? JSONEncoder().encode(snap) else { return }
            var h = Hasher(); h.combine(d); let sig = h.finalize()
            if sig == Self.lastSavedSig { return }          // nothing changed since the last write
            Self.lastSavedSig = sig
            try? d.write(to: url, options: .atomic)
        }
    }

    var movies: [LibraryItem] { items.filter { !$0.isTV }.sorted { $0.added > $1.added } }
    var shows: [LibraryItem] { items.filter { $0.isTV }.sorted { $0.added > $1.added } }

    /// 933 返回给调用方明说结果：重复添加不再假报「已添加，正在扫描」
    @discardableResult
    func addFolder(source: MediaSource, dir: RemoteFile) -> String {
        FolderFavorites.setManualVideo926(source.id, dir.id, true)   // 926 显式加媒体库写标记，不被 migrate 迁回
        ReadChannel.leaveReading(source, dir)     // 1.23.190 加进影视媒体库 = 移出阅读库
        guard !folders.contains(where: { f in
            f.sourceId == source.id && (f.dir.id == dir.id || f.dir.meta["root"] == "1"
                || (!f.dir.path.isEmpty && dir.path.hasPrefix(f.dir.path.hasSuffix("/") ? f.dir.path : f.dir.path + "/")))
        }) else { return "「\(dir.name)」已在媒体库中（或已被上级文件夹包含），没有重复添加" }
        folders.append(LibraryFolder(sourceId: source.id, dir: dir, title: "\(source.name) · \(dir.name)"))
        save()
        Task { await scan(force: false) }   // 880 旧快照 covers 已删，直接增量扫描
        return scanning ? "已添加到媒体库，扫描已排队" : "已添加到媒体库，正在扫描"
    }

    /// Whole drive as one library folder (used by 自动扫描).
    func addRoot(source: MediaSource) {
        guard !folders.contains(where: { $0.sourceId == source.id && $0.dir.meta["root"] == "1" }) else { return }
        var root = RemoteFile(id: "__root__", name: source.name, path: "", isDir: true)
        root.meta["root"] = "1"
        folders.append(LibraryFolder(sourceId: source.id, dir: root, title: "\(source.name) · 全部"))
        save()
        Task { await scan() }
    }

    /// 791 自动扫描关闭保存时撤下整盘 root（收藏的文件夹保留）；root 只由自动扫描加入。
    /// 795 收藏文件夹覆盖范围内的文件原挂在 root 名下（整盘扫描先覆盖、条目只一份），
    /// 直接撤 root 会连带删掉这些条目、收藏文件夹还在却空了。撤之前先把仍被同源
    /// 收藏文件夹覆盖的文件改挂到该文件夹（取路径最深的），条目原地保留不靠重扫恢复。
    func removeRoot791(sourceId: UUID) {
        let roots = folders.filter { $0.sourceId == sourceId && $0.dir.meta["root"] == "1" }
        guard !roots.isEmpty else { return }
        let kept = folders.filter { $0.sourceId == sourceId && $0.dir.meta["root"] != "1" }
        if !kept.isEmpty {
            func covers795(_ folder: LibraryFolder, _ path: String) -> Bool {
                var dir = folder.dir.path
                while dir.count > 1, dir.hasSuffix("/") { dir.removeLast() }
                if dir.isEmpty || dir == "/" { return true }   // 收藏的是来源根目录，覆盖全部
                return path == dir || path.hasPrefix(dir + "/")
            }
            let rootIds = Set(roots.map { $0.id.uuidString })
            items = items.map { item in
                var i = item
                for idx in i.files.indices
                where i.files[idx].sourceId == sourceId
                    && rootIds.contains(i.files[idx].file.meta["folder"] ?? "") {
                    if let hit = kept.filter({ covers795($0, i.files[idx].file.path) })
                        .max(by: { $0.dir.path.count < $1.dir.path.count }) {
                        i.files[idx].file.meta["folder"] = hit.id.uuidString
                    }
                }
                return i
            }
        }
        for f in roots { removeFolder(f) }
    }

    func removeFolder(_ f: LibraryFolder) {
        folders.removeAll { $0.id == f.id }
        items = items.compactMap { item in
            var i = item
            i.files.removeAll { $0.sourceId == f.sourceId && $0.id.hasPrefix(f.sourceId.uuidString + ":") && isUnder($0, f) }
            return i.files.isEmpty ? nil : i
        }
        save()
    }

    private func isUnder(_ lf: LibraryFile, _ folder: LibraryFolder) -> Bool {
        lf.file.meta["folder"] == folder.id.uuidString
    }

    func clear() { items = []; save() }

    /// Source deleted: drop its library folders and every file that came from it.
    func removeSource(_ id: UUID) {
        folders.removeAll { $0.sourceId == id }
        items = items.compactMap { it in
            var i = it
            i.files.removeAll { $0.sourceId == id }
            return i.files.isEmpty ? nil : i
        }
        save()
    }

    /// Downloads every library poster that isn't in the disk poster cache yet (3 at a time, thermal-aware),
    /// so the next launch shows the whole wall at once instead of filling in over minutes.
    private var precaching1023 = false
    func precachePosters(_ list: [LibraryItem]) {
        guard !precaching1023 else { return }   // 1023: 防重入，三处调用不叠后台任务
        precaching1023 = true
        defer { Task { @MainActor in try? await Task.sleep(nanoseconds: 30_000_000_000); self.precaching1023 = false } }
        let off = Set(SourceStore.shared.sources.filter { $0.extra["posterCache"] == "0" }.map(\.id))
        let sorted1023 = list.sorted { $0.added > $1.added }
            .filter { !$0.files.allSatisfy { off.contains($0.sourceId) } }
        // 1023: 全库 poster + 最新60部 backdrop（hero 首帧不闪糊/占位）；posterHi 在详情 warm 链
        let urls = sorted1023.compactMap { itemArtURL1031($0) }   // 1031 只预缓存本通道
        guard !urls.isEmpty else { return }
        // 1.23.39：最新的 200 部顺便预存详情页要用的底色 / 模糊背景、TMDB 详情和标题图（后台、低优先、发热时停）
        let warm = list.sorted { $0.added > $1.added }.prefix(200).map { (itemArtURL1031($0), TMDB.detailsId($0), $0.isTV) }
        Task.detached(priority: .background) {
            for (p, id, tv) in warm {
                await Thermal.breathe()
                if Task.isCancelled { return }
                if let p, PosterCache.onDisk(p) { await PosterTone.prime(p) }
                if let id {
                    let fresh = await MainActor.run { TMDB.cachedDetails(id: id, tv: tv) == nil }
                    if fresh {
                        if let d = await TMDB.details(id: id, tv: tv), let logo = d.logo, !PosterCache.onDisk(logo) {
                            _ = await PosterCache.fetch(logo, attempts: 1, background: true)
                        }
                        try? await Task.sleep(nanoseconds: 250_000_000)
                    }
                }
            }
        }
        Task.detached(priority: .background) {
            // 刮削失败账本: posters that failed 3 automatic downloads in a row are skipped until a manual rescan / cache clear
            let missing = urls.filter { !PosterCache.onDisk($0) && !ScrapeFailures.shared.blocked(.image($0)) }
            for chunk in stride(from: 0, to: missing.count, by: 3).map({ Array(missing[$0..<min($0 + 3, missing.count)]) }) {
                await Thermal.breathe()
                await withTaskGroup(of: Void.self) { g in
                    for u in chunk {
                        g.addTask {
                            if await PosterCache.fetch(u, attempts: 2, background: true) == nil, !Task.isCancelled { ScrapeFailures.shared.fail(.image(u)) }
                        }
                    }
                }
            }
        }
    }

    /// App launch: newest posters + hero art from disk into memory first, then fill disk gaps in the background.
    func warmPostersAtLaunch() {
        PosterSpec.migrateFromQualitySetting()
        let recent = items.sorted { $0.added > $1.added }
        var urls: [URL] = []
        for it in recent.prefix(90) { if let p = itemArtURL1031(it) { urls.append(p) } }
        let all = items
        Task { @MainActor in
            await PosterCache.shared.warm(urls)
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            self.precachePosters(all)
        }
    }

    /// Fills genres / certification / countries for matched items that don't have them yet.
    func enrich() async {
        await waitLoaded()
        guard !enriching else { return }
        enriching = true
        defer { enriching = false; enrichLeft = 0 }
        let srcs = SourceStore.shared.sources
        let prefetchOff = Set(srcs.filter { $0.extra["prefetch"] == "0" }.map(\.id))
        // 1.23.29/30：TMDB 查不到详情的片子记下来，以后启动不再批量重查（以前每次开 App 都「补全分类 剩余 100 多」）；
        // 进入这部片的详情页时再查一次，只查这一次（enrichOnDetail）
        var failed = (UserDefaults.standard.dictionary(forKey: "enrich.failed") as? [String: Date]) ?? [:]
        // 947: split hot predicate for type-checker (logic unchanged)
        func needsEnrich947(_ it: LibraryItem) -> Bool {
            guard failed[it.id] == nil, (it.tmdbId ?? 0) > 0 else { return false }
            let kw: [String] = it.keywords ?? []
            let missing947: Bool = it.certification == nil || it.genres == nil || it.keywords == nil || !kw.contains("#v4")
            let bl947: Bool = !it.isTV && Groupings.isBL(it) && !kw.contains("#v5")   // BL films: fetch runtime once for 微电影
            guard missing947 || bl947 else { return false }
            return !it.files.allSatisfy { prefetchOff.contains($0.sourceId) }
        }
        let todo = items.filter(needsEnrich947)
        var changed = 0
        var pending: [String: TMDBDetails] = [:]
        var lastFlush = Date()
        // Apply fetched details in batches: one publish per batch instead of six per film
        // (each publish re-rendered Home and froze scrolling while 数据同步中).
        func flush() {
            guard !pending.isEmpty else { return }
            var xs = items
            for i in xs.indices {
                guard let d = pending[xs[i].id] else { continue }
                Self.applyDetails(d, to: &xs[i], manual1053: overrides[xs[i].id]?.match != nil)   // 1053 M4 手动图不被详情顶掉
            }
            pending = [:]; lastFlush = Date()
            items = xs
        }
        enrichLeft = todo.count
        // 8 requests in flight at a time (TMDB allows ~40/s); one at a time took over an hour for a big library,
        // and anything not yet enriched sits in the region tabs' 其他.
        var idx = 0
        while idx < todo.count {
            await AppActivity.shared.waitUntilActive()
            await Thermal.breathe()
            let chunk = Array(todo[idx..<min(idx + 6, todo.count)])
            idx += chunk.count
            let got = await withTaskGroup(of: (String, TMDBDetails?).self) { g -> [(String, TMDBDetails?)] in
                for it in chunk {
                    let id = it.tmdbId ?? 0, tv = it.isTV, key = it.id
                    g.addTask { (key, await TMDB.details(id: id, tv: tv)) }
                }
                var out: [(String, TMDBDetails?)] = []
                for await r in g { out.append(r) }
                return out
            }
            // 同一批有成功的才把失败的记下来（整批失败多半是没网，下次再试）
            let netOK = got.contains { $0.1 != nil }
            for (k, d) in got { if let d { pending[k] = d; changed += 1 } else if netOK { failed[k] = Date() } }
            enrichLeft = todo.count - idx
            if (pending.count >= 150 || Date().timeIntervalSince(lastFlush) > 10) && !MenuGate.isOpen { flush(); save() }
        }
        await MenuGate.waitClosed()
        flush()
        if changed > 0 { save() }
        UserDefaults.standard.set(failed, forKey: "enrich.failed")
        TMDBCache.shared.flush()
        Task { await enrichDouban() }
        Task { await backfillStudios() }
    }

    /// 把 TMDB 详情里的分类信息写进条目。类型有就写，没有就写空数组（算已补全，不再重查）
    static func applyDetails(_ d: TMDBDetails, to it: inout LibraryItem, manual1053: Bool = false) {
        // 1050 刷新在线数据补刷海报：TMDB 换图后旧 poster/backdrop 不再冻结。
        // 1053 M4/H5：本地图（local.hark 在盘）与手动匹配选定的 TMDB 图不被
        // 详情图覆盖；旧图为 nil/非 TMDB（死签名等）时放行补 TMDB 图，
        // 手动 override 只挡换匹配、不挡补图。详情无图保留旧图，不清成无图。
        if let p = tmdbSize1023(d.posterHi, "w500"), Self.canReplaceArt1053(old: it.poster, manual1053: manual1053) { it.poster = p }
        if let b = d.backdrop, Self.canReplaceArt1053(old: it.backdrop, manual1053: manual1053) { it.backdrop = b }
        if let l = d.logo, Self.canReplaceArt1053(old: it.logo, manual1053: manual1053) { it.logo = l }   // 1064 logo 死图同补
        // 1064 手动匹配数据不被详情刷新推翻：只补缺失字段，已有值保留；
        // 非手动保持原全量刷新口径。
        if manual1053 {
            if it.genres == nil { it.genres = d.genres.isEmpty ? [] : d.genres }
            if it.certification == nil { it.certification = d.certification ?? "" }
            if it.countries == nil { it.countries = d.countries }
            if it.keywords == nil { it.keywords = d.keywords + (d.runtime.map { ["rt:\($0)"] } ?? []) }
            if it.collectionId == nil { it.collectionId = d.collectionId; it.collectionName = d.collectionName }
            if it.collectionPoster == nil { it.collectionPoster = d.collectionPoster }
            if it.regions == nil { it.regions = d.regionCodes }
            if it.lang == nil { it.lang = d.lang }
            return
        }
        it.genres = d.genres.isEmpty ? (it.genres ?? []) : d.genres
        it.certification = d.certification ?? ""
        it.countries = d.countries
        // runtime kept as "rt:<分钟>" (BL 微电影 = 50 分钟以内的电影)
        it.keywords = d.keywords + (d.runtime.map { ["rt:\($0)"] } ?? [])
        it.collectionId = d.collectionId; it.collectionName = d.collectionName
        it.collectionPoster = d.collectionPoster ?? it.collectionPoster   // 1053 详情无合集图不清旧图
        it.regions = d.regionCodes; it.lang = d.lang
    }

    /// 1.23.34：已匹配 TMDB、但没有制作公司 / 播出频道（net: 关键词）的片子，后台慢慢补拉（只请求 TMDB，不碰网盘）。
    /// 同时 3 个；手机发热（serious 及以上）时暂停；拉不到的记在 studios.failed，不反复重试。拉完清分类缓存。
    func backfillStudios() async {
        await waitLoaded()
        guard !backfillingStudios else { return }
        backfillingStudios = true
        defer { backfillingStudios = false }
        var failed = Set(UserDefaults.standard.stringArray(forKey: "studios.failed") ?? [])
        let todo = items.filter { it in
            (it.tmdbId ?? 0) > 0 && !failed.contains(it.id)
                && !(it.keywords ?? []).contains("#kw1")   // 1.23.37：补拉时一并拉 TMDB 关键词（百合 / LGBTQ 归 BL）
        }.map { ($0.id, $0.tmdbId ?? 0, $0.isTV) }
        guard !todo.isEmpty else { return }
        var pending: [String: TMDB.Studios] = [:]
        var lastFlush = Date()
        var changed = false
        func flush() {
            guard !pending.isEmpty else { return }
            var xs = items
            for i in xs.indices {
                guard let d = pending[xs[i].id] else { continue }
                let kept = (xs[i].keywords ?? []).filter { !$0.hasPrefix("net:") && $0 != "#net1" && $0 != "#kw1" }
                let newKw = d.keywords.filter { !kept.contains($0) }
                xs[i].keywords = kept + newKw + d.nets + ["#net1", "#kw1"]
                if xs[i].collectionId == nil, let c = d.collectionId {
                    xs[i].collectionId = c; xs[i].collectionName = d.collectionName; xs[i].collectionPoster = d.collectionPoster
                }
            }
            pending = [:]; lastFlush = Date()
            items = xs
            changed = true
            Groupings.invalidateCaches()
            MenuGate.post(.categoryChanged)
        }
        var idx = 0
        while idx < todo.count {
            await AppActivity.shared.waitUntilActive()
            while ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
            let chunk = Array(todo[idx..<min(idx + 3, todo.count)])
            idx += chunk.count
            let got = await withTaskGroup(of: (String, TMDB.Studios?).self) { g -> [(String, TMDB.Studios?)] in
                for (key, id, tv) in chunk { g.addTask(priority: .utility) { (key, await TMDB.studios(id: id, tv: tv)) } }
                var out: [(String, TMDB.Studios?)] = []
                for await r in g { out.append(r) }
                return out
            }
            let netOK = got.contains { $0.1 != nil }
            for (k, d) in got { if let d { pending[k] = d } else if netOK { failed.insert(k) } }
            if (pending.count >= 100 || Date().timeIntervalSince(lastFlush) > 15) && !MenuGate.isOpen { flush(); save() }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        await MenuGate.waitClosed()
        flush()
        if changed { save() }
        UserDefaults.standard.set(Array(failed), forKey: "studios.failed")
    }

    /// 1.23.30：批量补全时没取到详情的片子，进详情页时再取一次（每部只取这一次）
    func enrichOnDetail(_ id: String) async {
        let failed = (UserDefaults.standard.dictionary(forKey: "enrich.failed") as? [String: Date]) ?? [:]
        guard failed[id] != nil else { return }
        var tried = Set(UserDefaults.standard.stringArray(forKey: "enrich.detailTried") ?? [])
        guard !tried.contains(id), let it = items.first(where: { $0.id == id }), let tid = it.tmdbId, tid > 0 else { return }
        tried.insert(id)
        UserDefaults.standard.set(Array(tried), forKey: "enrich.detailTried")
        guard let d = await TMDB.details(id: tid, tv: it.isTV) else { return }
        guard let j = items.firstIndex(where: { $0.id == id }) else { return }
        var x = items[j]
        Self.applyDetails(d, to: &x, manual1053: overrides[id]?.match != nil)   // 1053 M4
        items[j] = x
        var f = failed; f[id] = nil
        UserDefaults.standard.set(f, forKey: "enrich.failed")
        save()
        Groupings.invalidateCaches()
        MenuGate.post(.categoryChanged)
    }

    @Published private(set) var doubanRunning = false   // 933 设置主页豆瓣补全忙提示
    @Published private(set) var doubanLeft933 = 0
    /// 豆瓣 source: look up each matched film's Douban score and synopsis, one at a time with a pause
    /// (Douban throttles bursts). A network failure leaves the film for the next pass.
    func enrichDouban() async {
        await waitLoaded()
        // runs for every source: Douban's 「同性」 genre is what files Thai / Chinese BL under BL
        guard !doubanRunning else { return }
        guard MetaPrefs.layerDouban || MetaSource.douban else { return }   // V14 豆瓣关着就不去请求豆瓣
        doubanRunning = true
        defer { doubanRunning = false; doubanLeft933 = 0 }
        let todo = items.filter { $0.dbGenres == nil && $0.tmdbId != nil }
        doubanLeft933 = todo.count
        var pending: [String: DoubanInfo] = [:]
        var lastFlush = Date()
        func flush() {
            guard !pending.isEmpty else { return }
            var xs = items
            for i in xs.indices {
                guard let d = pending[xs[i].id] else { continue }
                xs[i].dbId = d.id; xs[i].dbRating = d.rating; xs[i].dbIntro = d.intro; xs[i].dbGenres = d.genres
            }
            pending = [:]; lastFlush = Date()
            items = xs
            save()
            Groupings.invalidateCaches()
            MenuGate.post(.categoryChanged)
        }
        var fails = 0
        for (idx933, it) in todo.enumerated() {
            doubanLeft933 = todo.count - idx933
            await AppActivity.shared.waitUntilActive()
            switch await Douban.lookup(title: it.title, alt: it.originalTitle, year: it.year, tv: it.isTV) {
            case .found(let d): pending[it.id] = d; fails = 0
            case .notFound: pending[it.id] = DoubanInfo(id: "", rating: nil, intro: nil); fails = 0
            case .failed:
                fails += 1
                if fails >= 5 { await MenuGate.waitClosed(); flush(); return }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
            if (pending.count >= 20 || Date().timeIntervalSince(lastFlush) > 5) && !MenuGate.isOpen { flush() }
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
        await MenuGate.waitClosed()
        flush()
    }

    // MARK: scanning


    /// force = list every folder now (重新扫描文件); otherwise a delta pass that only lists dirs past their TTL.
    /// 设置 › 资源库 › 刷新在线影视数据: re-fetch episode titles / stills and details for everything, no folder listing.
    /// 1050 补刷海报：TMDB 条目随 enrich 详情更新 poster/backdrop（applyDetails）；
    /// 非 TMDB 死图（网盘签名过期/local.hark 盘缺/无图）进自愈队列重列目录拿新地址。
    @Published private(set) var refreshingOnline = false
    func refreshOnlineData() async {
        await waitLoaded()
        guard !scanning, !refreshingOnline else { return }
        refreshingOnline = true
        // 1064 先记下真死图条目再清失败账：原 reset 后选图只认非 TMDB
        // 陈旧图，TMDB 死海报（主要死图）永远选不中补刷。
        let deadBefore1064 = Set(items.filter { Self.posterNeedsHeal1050($0) }.map(\.id))
        ScrapeFailures.shared.reset()
        ScanLog.log(.info, "刷新在线影视数据：\(items.count) 部")
        defer { refreshingOnline = false; progress = ""; ScanLog.log(.info, "刷新在线影视数据结束") }
        TMDBCache.shared.clearSeasons()
        // 1053 H5/M4 手动刷新清 enrich 失败账：原 enrich() 见 failed 直接跳过，
        // 手动匹配死图/详情失败条目永远补不回 TMDB 图。detailTried 一并清，
        // 否则这次再失败进详情也不重试。
        UserDefaults.standard.removeObject(forKey: "enrich.failed")
        UserDefaults.standard.removeObject(forKey: "enrich.detailTried")
        var xs = items
        for i in xs.indices where (xs[i].tmdbId ?? 0) >= 0 {             // V4 本地 NFO 条目（tmdbId<0）不清，免得丢本地分集信息
            xs[i].keywords = nil                                     // enrich() refetches details for these
            if xs[i].isTV { for j in xs[i].files.indices where xs[i].files[j].episode != nil { xs[i].files[j].episodeTitle = nil; xs[i].files[j].still = nil } }
        }
        items = xs
        matchTried = []
        crawlActive = false
        await matchLoop()
        TMDBCache.shared.flush()
        await enrich()
        // 1053 H3 手动刷新选图不再看失败账（本函数开头 reset 已清账，
        // posterNeedsHeal1050 靠 blocked 永远选不中签名死图）：非 TMDB 且
        // 非 local 在盘的图（含无图/backdrop/logo 死签名）直接进队列，
        // 绕过冷却重拿地址（后台串行，不堵界面）。
        let heal1050 = items.filter { Self.refreshArtNeedsHeal1053($0) || deadBefore1064.contains($0.id) }.map(\.id)   // 1064 TMDB 死图同进队列
        if !heal1050.isEmpty {
            progress = "正在更新海报地址：\(heal1050.count) 部…"
            ScanLog.log(.info, "刷新在线影视数据：\(heal1050.count) 部海报进自愈队列")
            for id in heal1050 { requestPosterHeal1050(id, force: true) }
        }
        precachePosters(items)
    }

    // MARK: 1050 海报地址自动更新（解冻 + 失败自愈）
    // 根因：未匹配 TMDB 的网盘条目 poster 是网盘缩略图签名 URL，过期后旧地址
    // 被 buildItems 冻结、失败只同地址重试，永不自愈；1046 竖位禁 backdrop
    // 兜底后死图显形。显示口径不动，只更新地址本身。
    nonisolated static func isTMDBArt1050(_ u: URL?) -> Bool {
        guard let h = u?.host?.lowercased() else { return false }
        return h == "tmdb.org" || h.hasSuffix(".tmdb.org")
    }
    nonisolated static func isLocalArt1050(_ u: URL?) -> Bool { u?.host?.lowercased() == "local.hark" }
    /// 旧图与新扫到图的合并：TMDB 图不被网盘缩略图顶掉；local.hark 盘上有
    /// 副本就保留（本地 NFO 图优先）；其余旧图（网盘签名/服务器图）允许被
    /// 新扫到的图替换，签名过期靠重扫换新地址。无新图保留旧图等自愈。
    nonisolated static func mergedArt1050(old: URL?, fresh: URL?) -> URL? {
        guard let old else { return fresh }
        if isTMDBArt1050(old) { return old }
        if isLocalArt1050(old), PosterCache.onDisk(old) { return old }
        return fresh ?? old
    }
    /// 1053 M4 详情图能否覆盖旧图：本地在盘图不覆盖；手动匹配的 TMDB
    /// 图不覆盖；nil/非 TMDB 旧图放行补图（H5）。
    nonisolated static func canReplaceArt1053(old: URL?, manual1053: Bool) -> Bool {
        guard let old else { return true }
        if isLocalArt1050(old), PosterCache.onDisk(old) { return false }
        // 1064 手动匹配死图可换新图（不换匹配）：旧图已真失败/盘缺时
        // 放行同匹配详情新图；活着的手动图仍不被覆盖。
        if manual1053, isTMDBArt1050(old), !deadArt1053(old) { return false }
        return true
    }
    /// 1053 M1 单张图是否死图：非 TMDB 且（local 盘缺或已被失败账封禁）。
    nonisolated static func deadArt1053(_ u: URL?) -> Bool {
        guard let u else { return false }
        if isLocalArt1050(u) { return !PosterCache.onDisk(u) }
        // 1055 真失败记账 1 次即死图（含 TMDB 图：地址被删/换图后旧址
        // 404，靠重新刮削刷新详情拿新址）。原要求 blocked 封禁（3 次且
        // 间隔>10 分钟），在屏重试全失败只记 1 次，自愈永不触发。
        return ScrapeFailures.shared.failCount1055(.image(u)) >= 1
    }
    /// 海报是否需要自愈：无图、或 poster/backdrop/logo 任一死图
    /// （1053 M1：backdrop/logo 签名死图同走自愈通道，不再只看 poster）。
    nonisolated static func posterNeedsHeal1050(_ it: LibraryItem) -> Bool {
        if it.poster == nil { return true }
        return deadArt1053(it.poster) || deadArt1053(it.backdrop) || deadArt1053(it.logo)
    }
    /// 1053 H3 手动刷新选图：不看失败账，非 TMDB 且非 local 在盘即进
    /// 队列（签名地址可能已过期、账本又刚被 reset 清掉）。TMDB 图与
    /// local 在盘图不进；backdrop/logo 同口径（M1）。
    nonisolated static func refreshArtNeedsHeal1053(_ it: LibraryItem) -> Bool {
        func stale1053(_ u: URL?) -> Bool {
            guard let u, !isTMDBArt1050(u) else { return false }
            return !(isLocalArt1050(u) && PosterCache.onDisk(u))
        }
        // 1064 已记账真死图不分来源都选（TMDB 死图同进恢复）；未记账的
        // TMDB 图仍不进，免得手动刷新整库重刮。
        return it.poster == nil || stale1053(it.poster) || stale1053(it.backdrop) || stale1053(it.logo)
            || deadArt1053(it.poster) || deadArt1053(it.backdrop) || deadArt1053(it.logo)
    }
    /// 1053 M3 卡片冷却过期重报用：距可再自愈还剩几秒（0 = 可报）。
    func healCooldownRemaining1053(_ id: String) -> TimeInterval {
        guard let t = healAt1053()[id] else { return 0 }
        return max(0, Self.healCooldown1050 - (Date().timeIntervalSince1970 - t))
    }

    private var healAtCache1053: [String: Double]? = nil   // 1053 卡片频繁查冷却，不反复读 UserDefaults
    private func healAt1053() -> [String: Double] {
        if let healAtCache1053 { return healAtCache1053 }
        let at = (UserDefaults.standard.dictionary(forKey: Self.healAtKey1050) as? [String: Double]) ?? [:]
        healAtCache1053 = at
        return at
    }
    private var healQueue1050: [String] = []
    private var healQueued1050 = Set<String>()
    private var healRunning1050 = false
    private static let healAtKey1050 = "poster.heal1050.at"
    private static let healCooldown1050: TimeInterval = 3600   // 1055 冷却 12 小时→1 小时，失败不长期不重试
    private static let launchAt1055 = Date().timeIntervalSince1970   // 本次启动时刻：上次启动的失败尝试不挡新包/重进 App 后进页重试

    /// 竖海报全链失败后由卡片触发（PosterChain healItemID1050）：同条目去重、
    /// 失败冷却 12 小时、后台串行批量处理，滚动不会连环打网盘。
    /// 1053 H5 手动 override 只挡换匹配、不挡补图：poster 为 nil/非 TMDB
    /// 死图时放行自愈（mergedArt1050/canReplaceArt1053 保护手动 TMDB 图
    /// 不被网盘图顶掉）；backdrop/logo 死图同放行（M1）。
    /// 返回 false = 被冷却挡下（卡片据此等冷却过期重报，M3）；true = 已
    /// 入队/已在队/无需自愈。
    @discardableResult
    func requestPosterHeal1050(_ id: String, force: Bool = false, confirmedDead1055: Bool = false) -> Bool {
        guard let it = items.first(where: { $0.id == id }) else { return true }
        // 1055 根因修复：posterNeedsHeal1050 的 deadArt1053 要求失败账
        // blocked（3 次失败且每次间隔>10 分钟去重窗），在屏卡 0/3/8/20 秒
        // 重试全失败只记 1 次，自愈永远等不到触发——整屏死图装新包也不救。
        // 卡片全链真失败即 confirmedDead，非 TMDB 陈旧图直接放行自愈，
        // 不再等失败账攒满 3 次；TMDB 图仍不进（refreshArtNeedsHeal 挡）。
        // 1055 结果导向（用户定）：显示失败/无图一律进恢复队列，不按
        // TMDB/local/网盘、已匹配未匹配设门槛；分类只决定尝试顺序
        // （NFO→重列→重新刮削）。唯一边界在 rescrapePoster1055：
        // 手动匹配不被自动换匹配，图失败仍补图。
        guard confirmedDead1055 || force || Self.posterNeedsHeal1050(it) else { return true }
        guard !healQueued1050.contains(id) else { PosterHealState1055.shared.queued1055(id); return true }
        // 冷却 1 小时；上次尝试在本次启动之前（装新包/重开 App 后进页）
        // 直接绕过重试，不让旧冷却长期挡住。force（手动刷新）恒绕过。
        if !force, healCooldownRemaining1053(id) > 0,
           (healAt1053()[id] ?? 0) >= Self.launchAt1055 {
            PosterHealState1055.shared.failed1055(id); return false
        }
        healQueued1050.insert(id)
        healQueue1050.append(id)
        PosterHealState1055.shared.queued1055(id)   // 1055 卡片显「正在更新海报」
        pumpPosterHeal1050()
        return true
    }

    private func pumpPosterHeal1050() {
        guard !healRunning1050, !healQueue1050.isEmpty else { return }
        healRunning1050 = true
        Task(priority: .utility) { @MainActor [weak self] in
            guard let self else { return }
            await self.waitLoaded()
            while !self.healQueue1050.isEmpty {
                let batch = Array(self.healQueue1050.prefix(60))
                self.healQueue1050.removeFirst(batch.count)
                await self.healBatch1050(batch)
                // 1064 超上限延后重排的仍在队列里，不摘 queued 标记，
                // 免得卡片重复报进来排两份。
                for id in batch where !self.healQueue1050.contains(id) { self.healQueued1050.remove(id) }
            }
            self.healRunning1050 = false
        }
    }

    /// 1053 一批自愈：先逐部重读本地 NFO 图（art.* 在文件 meta 里），剩下
    /// 的按父目录分组重列（H3：原按源只重列代表作一部，其余同源条目
    /// 父目录没重列却全批烧冷却），再逐部复查/补读 NFO。
    /// 冷却只记真尝试（NFO 真读过或父目录真重列过）且失败者；成功清
    /// 冷却；没真尝试到的不烧冷却，下次报上来还能试。
    private func healBatch1050(_ ids: [String]) async {
        var at = healAt1053()
        var attempted1053 = Set<String>()
        var rescrapes1055 = 0   // 1055 每批重新刮削上限，限流去重靠队列+冷却
        var remaining: [String] = []
        for id in ids {
            guard let it = items.first(where: { $0.id == id }) else { continue }
            // 入队后已被别路修好（海报已落盘可显示）：不尝试、不烧冷却。
            // 其余不管什么类型一律走完恢复链（1055 结果导向）。
            // 1064 竖图在盘不掩盖 backdrop/logo 死图：三图都无死图才算好。
            if let pu = it.poster, PosterCache.onDisk(pu), !Self.posterNeedsHeal1050(it) {
                at[id] = nil; PosterHealState1055.shared.succeeded1055(id); continue
            }
            let r = await healFromNFO1050(it)
            if r.attempted { attempted1053.insert(id) }
            if r.success { at[id] = nil; PosterHealState1055.shared.succeeded1055(id); continue }
            remaining.append(id)
        }
        let before1053: [String: (URL?, URL?, URL?, Bool, Bool, Bool)] = Dictionary(uniqueKeysWithValues: remaining.compactMap { id in
            items.first(where: { $0.id == id }).map { it in
                (id, (it.poster, it.backdrop, it.logo,
                      it.poster.map { PosterCache.onDisk($0) } ?? false,
                      it.backdrop.map { PosterCache.onDisk($0) } ?? false,
                      it.logo.map { PosterCache.onDisk($0) } ?? false))
            }
        })
        let relisted1053 = await relistHeal1053(remaining.compactMap { id in items.first(where: { $0.id == id }) })
        attempted1053.formUnion(relisted1053)
        for id in remaining {
            guard let it = items.first(where: { $0.id == id }) else { continue }
            // 1053 H4/M1 成功 = 新 poster 非 nil、poster/backdrop/logo 均非
            // 死图，且至少一图真换了新地址/本地真落盘；变 nil、同地址
            // 未封禁（失败账刚被刷新清掉）都不算成功。
            let b = before1053[id] ?? (nil, nil, nil, false, false, false)
            let changed1053 = Self.artChanged1053(before: b.0, after: it.poster, beforeOnDisk1053: b.3)
                || Self.artChanged1053(before: b.1, after: it.backdrop, beforeOnDisk1053: b.4)
                || Self.artChanged1053(before: b.2, after: it.logo, beforeOnDisk1053: b.5)
            // 1055 新地址真下载验活再算成功：原只看地址变了+未封禁，
            // 网盘重列若仍给死地址也误判成功清冷却，卡片继续失败还不再自愈。
            var verified1055 = false
            if it.poster != nil, changed1053, !Self.posterNeedsHeal1050(it), let pu = it.poster {
                verified1055 = await PosterCache.fetch(pu, attempts: 2) != nil
            }
            if verified1055 {
                for u in [it.poster, it.backdrop, it.logo] {
                    if let u { ScrapeFailures.shared.clear(.image(u)); PosterBus.ready(u) }
                }
                at[id] = nil
                PosterHealState1055.shared.succeeded1055(id)
                ScanLog.log(.info, "海报自愈成功（重列父目录换新地址）：「\(it.title)」")
                continue
            }
            let r = await healFromNFO1050(it)
            if r.attempted { attempted1053.insert(id) }
            if r.success { at[id] = nil; PosterHealState1055.shared.succeeded1055(id); continue }
            // 1055 用户定：失败就重新刮削。重列目录/NFO 都拿不到新图时，
            // 自动 TMDB 重新刮削补图（见 rescrapePoster1055 边界），
            // 成功清冷却，失败与自愈同冷却 1 小时，不连环打 TMDB。
            if rescrapes1055 < 20 {
                rescrapes1055 += 1
                attempted1053.insert(id)
                if await rescrapePoster1055(id) {
                    at[id] = nil
                    PosterHealState1055.shared.succeeded1055(id)
                    continue
                }
            } else {
                // 1064 整屏超 20 部：超上限的延后重排进下一批全进队列，
                // 不烧冷却、不显失败，停在当前页也会被 pump 继续处理。
                if !healQueue1050.contains(id) { healQueue1050.append(id) }
                PosterHealState1055.shared.queued1055(id)
                continue
            }
            if attempted1053.contains(id) {
                at[id] = Date().timeIntervalSince1970
                PosterHealState1055.shared.failed1055(id)
                ScanLog.fail(.poster, "海报自愈失败，保留失败占位（1 小时后可重试）：「\(it.title)」")
            } else {
                PosterHealState1055.shared.idle1055(id)
                ScanLog.log(.info, "海报自愈未真尝试（父目录不在快照/源不可用），不记冷却：「\(it.title)」")
            }
        }
        healAtCache1053 = at
        UserDefaults.standard.set(at, forKey: Self.healAtKey1050)
        save()
    }

    /// 1053 图真变好：新地址非 nil 且与旧不同，或同 local 地址这次真落盘。
    nonisolated static func artChanged1053(before: URL?, after: URL?, beforeOnDisk1053: Bool) -> Bool {
        guard let after else { return false }
        if after != before { return true }
        // 同 local 地址只有这次真落盘（尝试前不在盘）才算变好，
        // 原本就在盘的图不变不算成功（防 backdrop 未修被误判）。
        return isLocalArt1050(after) && !beforeOnDisk1053 && PosterCache.onDisk(after)
    }

    /// 1053 H3 按父目录分组重列：同批条目的每个不同父目录只重列一次
    /// （原按源只重列代表作的父目录，同源其他目录的死图永不换地址），
    /// 涉及的源只重建一次。返回真重列到父目录（或媒体服务器重建）的
    /// 条目 id，供冷却只记真尝试。
    private func relistHeal1053(_ its: [LibraryItem]) async -> Set<String> {
        guard !its.isEmpty else { return [] }
        var attempted = Set<String>()
        let sids = Set(its.flatMap { $0.files.map(\.sourceId) })
        for sid in sids {
            guard let src = SourceStore.shared.source(sid) else { continue }
            let mine = its.filter { $0.files.contains { $0.sourceId == sid } }
            if src.kind.isMediaServer { attempted.formUnion(mine.map(\.id)); continue }
            let db = ScanCenter.shared.db(sid)
            let fileIds = Set(mine.flatMap { $0.files.filter { $0.sourceId == sid }.map(\.file.id) })
            let parents = db.dirs.values.filter { $0.children.contains { fileIds.contains($0.id) } }
            guard !parents.isEmpty else { continue }
            let childIds = Set(parents.flatMap { $0.children.map(\.id) })
            for it in mine where it.files.contains(where: { $0.sourceId == sid && childIds.contains($0.file.id) }) {
                attempted.insert(it.id)
            }
            for snap in parents {
                _ = try? await ScanCenter.shared.browse(src, snap.dir)
                for m in snap.children where m.isDir && m.name.lowercased() == "metadata" {
                    _ = try? await ScanCenter.shared.browse(src, m)
                }
            }
            if mine.contains(where: \.isTV) {
                await relistSeasons(src, db: db, parents: parents, limit1053: max(2, parents.count))
            }
        }
        await serialItemsOp { [weak self] in
            guard let self else { return }
            let f = await ScanCenter.shared.snapshotFound(self.folders.filter { sids.contains($0.sourceId) })
            let current = self.items
            var (built, _) = await Task.detached(priority: .userInitiated) { Self.buildItems(f, current: current) }.value
            for sid in sids { built = self.keepOtherSourceFiles(built, source: sid) }
            let have = Set(built.map(\.id))
            self.items = built + self.items.filter { !have.contains($0.id) }
        }
        return attempted
    }

    /// 1055 海报失败自动重新刮削（用户「失败就不可以重新刮削吗」）：
    /// 自愈链最后一环——重读 NFO、重列父目录都拿不到新图时触发。
    /// 边界守 H5 口径：手动匹配 override 只刷新该 TMDB 详情补图、绝不
    /// 换匹配；已匹配条目只刷新详情 poster/backdrop；未匹配才 TMDB
    /// 搜索匹配补图（标题/年份/类型不动，避免网格跳位）。本地在盘图
    /// 不被覆盖（canReplaceArt1053）。新图真下载验活才算成功。
    /// 限流：自愈队列串行+每批上限 20+失败同 1 小时冷却；状态经
    /// PosterHealState1055 在卡片显「正在重新刮削海报…」。
    private func rescrapePoster1055(_ id: String) async -> Bool {
        guard let it = items.first(where: { $0.id == id }) else { return false }
        PosterHealState1055.shared.rescrape1055(id)
        defer { PosterHealState1055.shared.idle1055(id) }
        let manual = overrides[id]?.match
        // 1064 手动选「使用原文件数据」（override 存在但 match=nil）：
        // 绝不自动搜索匹配推翻手动选择，只靠 NFO/重列恢复原图。
        if overrides[id] != nil, manual == nil {
            ScanLog.log(.info, "海报恢复跳过重新刮削（手动使用原文件数据）：「\(it.title)」")
            return false
        }
        // 1064 候选边界：手动匹配只刷新其详情；已匹配只刷新同一 tmdbId
        // 详情、绝不重新搜索换片；只有真未匹配才搜索匹配补图。
        // 详情/搜索都 fresh1064 绕 30 天缓存，不拿回旧死地址。
        struct Cand1055 { var poster: URL?; var backdrop: URL?; var logo: URL?; var rating: Double?; var tmdbId: Int?; var genres: [String]? }
        var cands: [Cand1055] = []
        func addDetails1055(_ tid: Int, _ tv: Bool) async {
            guard let d = await TMDB.details(id: tid, tv: tv, fresh1064: true) else { return }
            cands.append(Cand1055(poster: tmdbSize1023(d.posterHi, "w500"), backdrop: d.backdrop,
                                  logo: d.logo, rating: nil, tmdbId: nil,
                                  genres: d.genres.isEmpty ? nil : d.genres))
        }
        if let manual {
            await addDetails1055(manual.id, manual.kind == "tv")
        } else if let tid = it.tmdbId, tid > 0 {
            await addDetails1055(tid, it.isTV)
        } else if it.tmdbId == nil {
            let outcome = await TMDB.search(title: it.title, year: it.year,
                                            tv: FolderRules.forcedTV(it) ?? it.isTV, hint: matchHint(it),
                                            fresh1064: true)
            if case .match(let m) = outcome {
                let gs = m.genreIds.compactMap { TMDB.genreName($0) }
                cands.append(Cand1055(poster: m.poster, backdrop: m.backdrop, logo: nil, rating: m.rating,
                                      tmdbId: m.id, genres: gs.isEmpty ? nil : gs))
                // 搜索命中后同 id 详情补 logo/横图（fresh）
                await addDetails1055(m.id, m.kind == "tv")
            }
        }
        // 本地 NFO 条目（tmdbId<0）不搜索换匹配，只靠 NFO/重列。
        for c in cands {
            guard let j = items.firstIndex(where: { $0.id == id }) else { return false }
            var x = items[j]
            var applied1064 = false
            // 逐图验活再换：竖图活不掩盖横图/logo 死，死图各自换新图；
            // 手动活图/本地在盘图不覆盖（canReplaceArt1053 1064 口径）。
            if let pu = c.poster, Self.canReplaceArt1053(old: x.poster, manual1053: manual != nil) || x.poster == pu,
               await PosterCache.fetch(pu, attempts: 2) != nil {
                x.poster = pu; applied1064 = true
            }
            if let b = c.backdrop, Self.canReplaceArt1053(old: x.backdrop, manual1053: manual != nil) || x.backdrop == b,
               await PosterCache.fetch(b, attempts: 2) != nil {
                x.backdrop = b; applied1064 = true
            }
            if let l = c.logo, Self.canReplaceArt1053(old: x.logo, manual1053: manual != nil) || x.logo == l,
               await PosterCache.fetch(l, attempts: 2) != nil {
                x.logo = l; applied1064 = true
            }
            guard applied1064 else { continue }
            if let r = c.rating, x.rating == nil { x.rating = r }
            if let t = c.tmdbId, manual == nil, x.tmdbId == nil { x.tmdbId = t }
            if let g = c.genres, x.genres == nil { x.genres = g }
            items[j] = x
            for u in [x.poster, x.backdrop, x.logo] {
                if let u { PosterBus.ready(u) }
            }
            // 三图都无死图才算恢复成功（先判再清失败账，免得把仍死的
            // 图清账误报成功）；仍有死图继续试下一候选，全试完仍死则
            // 返回失败进冷却，不误报成功清冷却。
            if x.poster != nil, !Self.posterNeedsHeal1050(x) {
                for u in [x.poster, x.backdrop, x.logo] {
                    if let u { ScrapeFailures.shared.clear(.image(u)) }
                }
                ScanLog.log(.info, "海报恢复成功（重新刮削补图）：「\(x.title)」")
                try? await Task.sleep(nanoseconds: 250_000_000)   // 刮削限流间隔
                return true
            }
        }
        ScanLog.fail(.poster, "海报重新刮削仍拿不到可用图：「\(it.title)」")
        return false
    }

    /// 重读本地 NFO/poster.jpg 并只应用图字段（不改标题/匹配，TMDB 条目
    /// 的元数据不被 NFO 覆盖）。1053：success = poster 非 nil 且三图均
    /// 非死图、至少一图真变好；只修好 backdrop/logo 而 poster 仍死时
    /// 应用已修部分但不算成功，继续走重列。attempted = 真读了 NFO。
    private func healFromNFO1050(_ it: LibraryItem) async -> (success: Bool, attempted: Bool) {
        let hasArt = it.files.contains { f in
            ["art.nfo", "art.poster", "art.backdrop", "art.logo"].contains { f.file.meta[$0] != nil }
        }
        guard hasArt else { return (false, false) }
        let diskP1053 = it.poster.map { PosterCache.onDisk($0) } ?? false
        let diskB1053 = it.backdrop.map { PosterCache.onDisk($0) } ?? false
        let diskL1053 = it.logo.map { PosterCache.onDisk($0) } ?? false
        guard let r = await LocalNFO.load(it) else { return (false, true) }
        guard let j = items.firstIndex(where: { $0.id == it.id }) else { return (false, true) }
        var x = items[j]
        let manual1053 = overrides[it.id]?.match != nil
        let beforeP = x.poster, beforeB = x.backdrop, beforeL = x.logo
        // 手动 TMDB 图/本地在盘图不被 NFO 图顶掉；nil/非 TMDB 放行补图（H5/M4）
        if let p = r.poster, Self.canReplaceArt1053(old: x.poster, manual1053: manual1053),
           Self.isLocalArt1050(p) ? PosterCache.onDisk(p) : p != beforeP { x.poster = p }
        if let b = r.backdrop, Self.canReplaceArt1053(old: x.backdrop, manual1053: manual1053),
           Self.isLocalArt1050(b) ? PosterCache.onDisk(b) : b != beforeB { x.backdrop = b }
        if let l = r.logo, Self.canReplaceArt1053(old: x.logo, manual1053: manual1053),
           Self.isLocalArt1050(l) ? PosterCache.onDisk(l) : l != beforeL { x.logo = l }
        let changed1053 = Self.artChanged1053(before: beforeP, after: x.poster, beforeOnDisk1053: diskP1053)
            || Self.artChanged1053(before: beforeB, after: x.backdrop, beforeOnDisk1053: diskB1053)
            || Self.artChanged1053(before: beforeL, after: x.logo, beforeOnDisk1053: diskL1053)
        guard changed1053 else { return (false, true) }
        items[j] = x
        for u in [x.poster, x.backdrop, x.logo] {
            if let u { ScrapeFailures.shared.clear(.image(u)); PosterBus.ready(u) }
        }
        let ok1053 = x.poster != nil && !Self.posterNeedsHeal1050(x)
        if ok1053 { ScanLog.log(.info, "海报自愈成功（重读本地 NFO 图）：「\(x.title)」") }
        return (ok1053, true)
    }

    /// 924 已被影视扫进去的其他分类数据不在影视库显示：文件挂在其他分类文件夹名下、
    /// 或路径里有「漫画/小说/音乐」等其他分类文件夹段的，移出影视库列表与计数。
    /// 只动影视库条目，源文件和其他分类库的数据不动；改回影视类型后重扫回来。
    /// 926 确切的其他分类文件夹段：整段等于分类词，或分类词+库/区/文件夹/收藏后缀
    nonisolated static func isOtherFolderSegment926(_ seg: String) -> Bool {
        let s = seg.lowercased()
        if FolderFavorites.filmGuard926(s) { return false }
        let keys = ["漫画", "小说", "电子书", "图书", "音乐", "有声书", "有声小说", "播客", "环境音", "白噪音", "歌单", "manga", "comic", "ebook", "music", "podcast", "audiobook"]
        return keys.contains { s == $0 || s == $0 + "库" || s == $0 + "区" || s == $0 + "文件夹" || s == $0 + "收藏" }
    }
    func filterNonVideo924() {
        let badFolders = Set(folders.filter { ScanScope924.isNonVideo($0.sourceId, $0.dir) }.map { $0.id.uuidString })
        func bad(_ lf: LibraryFile) -> Bool {
            if let fid = lf.file.meta["folder"], badFolders.contains(fid) { return true }
            // 926 原连文件名段一起判：「音乐之声.mkv」「小说家.mkv」被误杀，
            // 删完落盘还被同步当真删除传另一台。只看文件夹段，且只认确切的
            // 其他分类文件夹名（漫画/小说/音乐等整段或带库/区/文件夹后缀），
            // 「音乐之声」这类作品名文件夹不杀。手动影视文件夹的条目 badFolders 已排除。
            // 926 用 dirPath（纯文件夹名路径）判，ID 型网盘整盘扫进的漫画段也认得出；
            // 无 dirPath 才退文件 path 文件夹段
            if let dp = lf.file.meta["dirPath"], !dp.isEmpty {
                return dp.split(separator: "/").contains { Self.isOtherFolderSegment926(String($0)) }
            }
            let segs = lf.file.path.split(separator: "/").dropLast()
            return segs.contains { Self.isOtherFolderSegment926(String($0)) }
        }
        let kept = items.compactMap { item -> LibraryItem? in
            var i = item
            i.files.removeAll(where: bad)
            return i.files.isEmpty ? nil : i
        }
        if kept.count != items.count || kept.flatMap(\.files).count != items.flatMap(\.files).count {
            items = kept
            refreshCounts()
        }
    }

    /// manual: a 重新扫描 button (not pull-to-refresh / adding a folder) — clears the 刮削失败账本 so everything is tried again.
    /// 1.23.65 只扫新增（增量）：包含 115（单线程、1 秒一次、发热暂停）；文件夹修改时间没变的末级文件夹不重列。
    /// include115 = false：自动扫描用，115 只用上次的列表，不发请求
    func scanNewOnly(include115: Bool = true) async {
        await waitLoaded()
        // 933 扫描中点再扫走 scan() 排队合并，不再 guard 静默丢弃
        await scan(force: false, newOnly: true, skip115: !include115)
    }
    /// 1.23.65 全盘重新扫描：不碰 115（115 只在增量扫描或文件源里手动扫），115 的片用上次的列表保留
    func scanFullExcept115() async {
        await waitLoaded()
        await scan(force: true, manual: true, skip115: true)
    }
    /// V8：排队中的下一轮要不要「只扫新增」「跳过 115」——只有排队的每一次都要求时才成立
    private var pendingNewOnly = true
    private var pendingSkip115 = true

    func scan(force: Bool = true, manual: Bool = false, newOnly: Bool = false, skip115: Bool = false) async {
        await waitLoaded()
        // V3 源列表还没从磁盘恢复时先等（最多 15 秒），没恢复就不扫，免得把条目当成不存在删掉
        for _ in 0..<30 where !SourceStore.shared.restored { try? await Task.sleep(nanoseconds: 500_000_000) }
        guard SourceStore.shared.restored else { return }
        if manual { ScrapeFailures.shared.reset() }
        if scanning {
            if !rescanPending { pendingNewOnly = true; pendingSkip115 = true }
            rescanPending = true; scanQueued933 = true; pendingForce = pendingForce || force
            pendingNewOnly = pendingNewOnly && newOnly; pendingSkip115 = pendingSkip115 && skip115
            return
        }
        var f = force, n = newOnly, k = skip115
        repeat {
            rescanPending = false
            scanQueued933 = false
            await scanOnce(force: f, newOnly: n, skip115: k)
            f = pendingForce; pendingForce = false
            n = pendingNewOnly && !f; k = pendingSkip115
            pendingNewOnly = true; pendingSkip115 = true
        } while rescanPending
    }

    private var crawlActive = false { didSet { pushLine() } }
    private var matchTried = Set<String>()
    /// New items still waiting for their poster: kept out of the library until matched (or the match fails).
    private var staged: [String: LibraryItem] = [:]
    private var stagedOrder: [String] = []
    private var knownIds = Set<String>()
    private var inMatch = Set<String>()          // items whose TMDB lookup is in flight

    /// Split freshly built items: anything already shown, matched, or with a server poster goes in;
    /// brand-new unmatched ones wait in `staged` until matchLoop has tried them.
    private func publish(_ built: [LibraryItem], keepMissing: Bool) {
        var visible: [LibraryItem] = []
        for it in built {
            // 1.23.38：读到即显示（用户要求边扫边出现）。未匹配的先用解析出的片名 + 占位海报，matchLoop 匹配后原地替换
            let ready = true
            if ready { visible.append(it); staged[it.id] = nil }
            else {
                if staged[it.id] == nil { stagedOrder.append(it.id) }
                staged[it.id] = it
            }
        }
        if keepMissing {
            let have = Set(built.map(\.id))
            visible += items.filter { !have.contains($0.id) }          // nothing disappears mid-scan
        }
        // keep current order for items already shown so shelves don't jump around
        let pos = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        items = visible.sorted { (pos[$0.id] ?? Int.max) < (pos[$1.id] ?? Int.max) }
        refreshCounts()
    }

    private func scanOnce(force: Bool, newOnly: Bool = false, skip115: Bool = false) async {
        scanning = true
        scanFound = 0; scanDone = 0; foldersLeft = 0; foldersRead = 0; matching = true
        crawlActive = true
        matchTried = []
        staged = [:]; stagedOrder = []
        knownIds = Set(items.map(\.id))
        // keep reading folders for the ~30 s iOS allows after leaving the app
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "library-scan") { UIApplication.shared.endBackgroundTask(bg); bg = .invalid }
        defer {
            scanning = false; matching = false; crawlActive = false; progress = ""; pushLine()
            if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
        }
        let before = Set(items.flatMap { $0.files.map(\.id) })
        let beforeItems = Set(items.map(\.id))
        let startItems = items   // V7 迁移改了路径的文件用
        let newOnlyRun = newOnly
        // 跳过 115 时不再把 115 的文件夹整个拿掉（那样片会从片库消失），而是只用上次的列表、不发请求
        // 924 影视只扫影视分类文件夹：音乐/阅读等其他分类不进队列，
        // 它们已扫进影视库的条目本轮不再组装、计数列表自然清掉（源文件不动，改回影视类型重扫回来）
        let folderSnapshot = folders.filter { !ScanScope924.isNonVideo($0.sourceId, $0.dir) }
        let snapOnly115: Set<UUID> = skip115 ? Set(SourceStore.shared.sources.filter { $0.kind == .pan115 }.map(\.id)) : []
        let scanT0 = Date()
        ScanLog.log(.scan, "开始\(force ? "完整" : "增量")扫描：\(folderSnapshot.count) 个文件夹，现有 \(items.count) 部")

        // show videos as soon as their folder is read, and match posters while the crawl goes on
        let publisher = Task { @MainActor [weak self] in
            var lastSig = -1
            while !Task.isCancelled {
                // 1.23.38：约 4 秒一次（大库 / 发热时放慢）；重建在后台线程，主线程只做按原顺序合并
                let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
                let big = (self?.scanFound ?? 0) > 40_000
                try? await Task.sleep(for: .seconds(hot ? 15 : big ? 8 : 4))
                guard let self, !Task.isCancelled else { return }
                let sig = self.scanFound &* 31 &+ self.foldersLeft
                if sig == lastSig { continue }                      // nothing new was read
                lastSig = sig
                let f = await ScanCenter.shared.snapshotFound(folderSnapshot)
                let current = self.items + Array(self.staged.values)
                // grouping + name parsing for thousands of files: off the main thread
                let (built, _) = await Task.detached(priority: .utility) { Self.buildItems(f, current: current) }.value
                await MenuGate.waitClosed()                          // 长按菜单开着时先不重排
                guard !Task.isCancelled else { return }
                self.publish(built, keepMissing: true)
            }
        }
        let matcher = Task { @MainActor [weak self] in await self?.matchLoop() }

        let outcome = await ScanCenter.shared.collect(folderSnapshot, force: force, resume: false, newOnly: newOnlyRun, snapshotOnly: snapOnly115, counts: { [weak self] found, left, read in
            self?.foldersLeft = left
            self?.foldersRead = read
            if let self, found > self.scanFound { self.scanFound = found }
        }) { [weak self] msg in self?.progress = msg }
        publisher.cancel()
        let errors = outcome.errors
        let failedFolders = outcome.failedFolders

        let current = items + Array(staged.values)
        let foundAll = outcome.found
        var (newItems, _) = await Task.detached(priority: .userInitiated) { Self.buildItems(foundAll, current: current) }.value
        let old = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // keep what we already had from folders that could not be fully read this time (rate limits etc.)
        if !failedFolders.isEmpty {
            let have = Set(newItems.flatMap { $0.files.map(\.id) })
            for prev in old.values {
                let keep = prev.files.filter { failedFolders.contains($0.file.meta["folder"] ?? "") && !have.contains($0.id) }
                guard !keep.isEmpty else { continue }
                if let i = newItems.firstIndex(where: { $0.id == prev.id }) { newItems[i].files += keep }
                else { var p = prev; p.files = keep; newItems.append(p) }
            }
        }
        let newFileCount = Set(newItems.flatMap { $0.files.map(\.id) }).subtracting(before).count
        staged = [:]; stagedOrder = []
        VideoIdMigration.migrate(old: startItems, new: newItems)   // V7
        publish(newItems, keepMissing: false)
        lastScan = Date()
        UserDefaults.standard.set(lastScan, forKey: "lib.lastScan")
        save()
        let afterItems = Set(newItems.map(\.id))
        let addedN = afterItems.subtracting(beforeItems).count, removedN = beforeItems.subtracting(afterItems).count
        if newItems.isEmpty {
            lastResult = errors.first.map { "扫描失败：\($0)" } ?? (folders.isEmpty ? nil : "没在这些文件夹里找到视频文件")
        } else {
            lastResult = (newOnlyRun ? "只扫新增完成" : "扫描完成") + "：新增 \(addedN) 部、移除 \(removedN) 部（共 \(newItems.count) 部）"
                + (errors.isEmpty ? "" : "，但 \(errors.count) 个文件夹读取失败：\(errors[0])")
        }
        for e in errors { ScanLog.fail(.scan, "文件夹读取失败：\(e)") }
        ScanLog.log(.scan, "读取完成 \(Int(Date().timeIntervalSince(scanT0)))s：\(newItems.count) 部，新增 \(newFileCount) 个文件，失败 \(errors.count) 个文件夹")

        // phase 2: TMDB only for what isn't matched yet (new / renamed), plus missing episode titles
        crawlActive = false
        progress = ""
        await matcher.value
        TMDBCache.shared.flush()
        let unmatched = items.filter { $0.tmdbId == nil }.count
        ScanLog.log(.scan, "匹配结束 \(Int(Date().timeIntervalSince(scanT0)))s：共 \(items.count) 部，未匹配 \(unmatched) 部")
        Task { await enrich() }
        precachePosters(items)
    }

    nonisolated private static func isMixed(_ name: String) -> Bool {
        let base = (name as NSString).deletingPathExtension
        let head = base.components(separatedBy: CharacterSet(charactersIn: "([【")).first ?? base
        return head.contains { !$0.isASCII && $0.isLetter } && head.range(of: "[A-Za-z]{3,}", options: .regularExpression) != nil
    }
    /// Nearest parent that names the show/film itself (Season folders skipped). Category folders ("大陆剧", "电影") don't count.
    nonisolated private static func showFolder(_ parents: [String], episode: Bool, mixedName: Bool) -> String? {
        var skippedSeason = false
        for p in parents {
            let n = p.trimmingCharacters(in: .whitespaces)
            if n.range(of: #"^(season\s*\d+|s\d{1,3}|第.{1,3}季|specials?|sp|extras?|特典|花絮)$"#, options: [.regularExpression, .caseInsensitive]) != nil { skippedSeason = true; continue }
            if TMDB.idInPath(n) != nil { return n }
            guard mixedName else { return nil }
            if n.range(of: #"(19|20)\d{2}"#, options: .regularExpression) != nil { return n }
            if episode && skippedSeason && n.contains(where: { !$0.isASCII }) { return n }
            return nil
        }
        return nil
    }

    /// Group found videos into library items, keeping whatever metadata `current` already has.
    nonisolated private static func buildItems(_ found: [ScanFound], current: [LibraryItem]) -> ([LibraryItem], Int) {
        // group
        struct ScanGroup { var parsed: ParsedName; var files: [LibraryFile]; var serverPoster: URL?; var serverOverview: String? }
        var groups: [String: ScanGroup] = [:]
        var order: [String] = []
        let excluded = LibraryStore.excludedFiles()
        let splits = LibraryStore.splitFiles()
        let exSigs = VideoIdMigration.excludedSigs()
        // 同名不同年的剧 (大叔的爱 2021 / 2025) stay apart: a show's key gets its year only when one title has several years
        var tvYears: [String: Set<Int>] = [:]
        // a partial rebuild (one folder) sees only some years of a title: seed with the years already in the library
        // (ids "tv:<title>:<year>"), or 大长今 2003 and 大长今 2005 lose their year and collide (2026-11-30)
        for it in current where it.id.hasPrefix("tv:") {
            let parts = it.id.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count >= 3, let y = Int(parts[parts.count - 1]) {
                tvYears[parts[1..<(parts.count - 1)].joined(separator: ":"), default: []].insert(y)
            }
        }
        var parsedAll: [(ScanFound, ParsedName)] = []
        // autoreleasepool per file: NSString / regex bridging in these loops piled up autoreleased objects for the
        // whole 90k-file pass, every few seconds during a scan (jetsam at 6 GB, 2026-11-29/30)
        for f in found { autoreleasepool {
            if excluded.contains(f.source.id.uuidString + ":" + f.file.id) { return }
            // V7 移除过的文件改了路径（id 变了）仍保持移除：签名对上、且当时的 id 还在移除名单里
            if !exSigs.isEmpty, let sg = VideoIdMigration.sig(f.source.id, f.file), let oid = exSigs[sg], excluded.contains(oid) { return }
            var p: ParsedName
            if let series = f.file.meta["series"] {          // Emby/Jellyfin episode
                p = ParsedName(title: series, year: nil, season: f.file.meta["season"].flatMap { Int($0) }, episode: f.file.meta["episode"].flatMap { Int($0) })
            } else if f.file.meta["type"] == "Movie" {
                p = ParsedName(title: f.file.name, year: f.file.year, season: nil, episode: nil)
            } else if let t = f.titleOverride {             // BDMV / VIDEO_TS: the folder is the movie
                p = NameParser.parse(t + ".mkv", parents: Array(f.parents.dropFirst()))
                p.season = nil; p.episode = nil
            } else {
                p = NameParser.parse(f.file.name, parents: f.parents)
                // the show's / film's own folder ("醉梦 (2026) [tmdbid-279923]") beats a mixed 中英 file name
                if let sf = showFolder(f.parents, episode: p.isEpisode, mixedName: isMixed(f.file.name)) {
                    let fp = NameParser.parse(sf + ".x")
                    if !fp.title.isEmpty { p.title = fp.title; if let y = fp.year { p.year = y } }
                }
            }
            if p.isEpisode, let y = p.year { tvYears[p.title.lowercased(), default: []].insert(y) }
            parsedAll.append((f, p))
        } }
        for (f, p) in parsedAll { autoreleasepool {
            var key = (p.isEpisode ? "tv:" : "movie:") + p.title.lowercased() + (p.isEpisode ? "" : ":\(p.year ?? 0)")
            if p.isEpisode, let y = p.year, (tvYears[p.title.lowercased()]?.count ?? 0) > 1 { key += ":\(y)" }
            if !p.isEpisode, f.titleOverride == nil, let part = NameParser.part(f.file.name) { key += ":p" + part }   // 上 / 中 / 下 apart
            var ff = f.file
            let rootName = f.folder.dir.name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            ff.meta["dirPath"] = "/" + ([rootName.isEmpty ? f.folder.title : rootName] + f.parents.reversed()).filter { !$0.isEmpty }.joined(separator: "/")
            let lf = LibraryFile(id: f.source.id.uuidString + ":" + f.file.id, sourceId: f.source.id, file: ff,
                                 season: p.season, episode: p.episode, subtitles: f.subs)
            if let sk = splits[lf.id] { key = sk }
            if groups[key] == nil { groups[key] = ScanGroup(parsed: p, files: [], serverPoster: f.file.posterURL, serverOverview: f.file.overview); order.append(key) }
            // 1050 组海报取第一个有图的版本（原只认首文件，首文件无缩略图整组无图）
            if groups[key]?.serverPoster == nil { groups[key]?.serverPoster = f.file.posterURL }
            groups[key]?.files.append(lf)
        } }

        // put every file in the library right away (no network), reusing what earlier scans matched
        let old = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // file id → matched item, so a title whose group key changed (year missing in a partial / new-folder scan)
        // keeps the match it already had instead of dropping into 其他
        var matchedByFile: [String: String] = [:]
        for it in current where it.tmdbId != nil { for f in it.files where matchedByFile[f.id] == nil { matchedByFile[f.id] = it.id } }
        var newItems: [LibraryItem] = []
        var newFileCount = 0
        for key in order {
            guard let g = groups[key] else { continue }
            let isTV = g.parsed.isEpisode
            var item = LibraryItem(id: key, kind: isTV ? "tv" : "movie", title: g.parsed.title, year: g.parsed.year,
                                   overview: g.serverOverview, poster: g.serverPoster, files: g.files)
            // 1.23.46：借用别的条目的匹配时，类型和年份要对得上（否则被错误合并过的片会继承别人的海报和信息）
            let probe = LibraryItem(id: key, kind: isTV ? "tv" : "movie", title: g.parsed.title, year: g.parsed.year, files: g.files)
            if let prev = old[key] ?? g.files.lazy.compactMap({ matchedByFile[$0.id] }).compactMap({ old[$0] }).first(where: { Self.canMerge($0, probe) || $0.id.hasPrefix("split:") }) {
                let prevIds = Set(prev.files.map(\.id))
                let fresh = g.files.filter { !prevIds.contains($0.id) }.count
                item.added = fresh > 0 ? Date() : prev.added      // new episodes move the show to the front of 最近添加
                newFileCount += fresh
                if prev.tmdbId != nil {
                    item.title = prev.title; item.originalTitle = prev.originalTitle; item.year = prev.year; item.overview = prev.overview
                    // 1050 海报解冻：TMDB 图/local.hark 盘上有副本才冻结沿用；
                    // 网盘签名图/local.hark 盘缺允许新扫到的图替换（签名过期靠重扫换新）。
                    // 手动 override 海报是 TMDB 图，受 mergedArt1050 保护不被网盘图顶掉。
                    item.poster = Self.mergedArt1050(old: prev.poster, fresh: g.serverPoster)
                    // 1053 M1 backdrop/logo 同走 mergedArt1050：local 盘缺不再清成
                    // nil（清掉就没地址可自愈），保留旧址等 NFO/详情补图替换。
                    item.backdrop = Self.mergedArt1050(old: prev.backdrop, fresh: nil)
                    item.rating = prev.rating; item.tmdbId = prev.tmdbId
                    item.kind = prev.kind
                    item.genres = prev.genres; item.certification = prev.certification; item.countries = prev.countries; item.keywords = prev.keywords
                    item.collectionId = prev.collectionId; item.collectionName = prev.collectionName; item.collectionPoster = prev.collectionPoster
                    item.regions = prev.regions; item.lang = prev.lang
                    item.dbId = prev.dbId; item.dbRating = prev.dbRating; item.dbIntro = prev.dbIntro; item.dbGenres = prev.dbGenres
                    item.logo = Self.mergedArt1050(old: prev.logo, fresh: item.logo); item.nfoTmdb = item.nfoTmdb ?? prev.nfoTmdb      // V4
                    for i in item.files.indices {
                        if let pf = prev.files.first(where: { $0.id == item.files[i].id }) {
                            item.files[i].episodeTitle = pf.episodeTitle; item.files[i].still = pf.still
                            item.files[i].episodeOverview = item.files[i].episodeOverview ?? pf.episodeOverview
                            if item.files[i].episode == nil, pf.episode != nil {          // 编辑信息里手动指定的季/集
                                item.files[i].season = pf.season; item.files[i].episode = pf.episode
                            }
                            // V10 上次按 TMDB 每季集数把绝对集号换算过的，保留换算结果
                            if let a = pf.file.meta["absEp"], a == item.files[i].episode.map(String.init), (item.files[i].season ?? 1) == 1 {
                                item.files[i].season = pf.season; item.files[i].episode = pf.episode; item.files[i].file.meta["absEp"] = a
                            }
                        }
                    }
                } else {
                    // 1053 H4 未匹配条目旧图不再被清：原 item.poster 直接取本轮
                    // serverPoster，本轮没扫到图（nil）就把旧海报清掉、自愈还
                    // 误判变 nil 为成功。同走 mergedArt1050：有新图换新图，
                    // 无新图保留旧图等自愈；backdrop/logo/overview 同保留。
                    item.poster = Self.mergedArt1050(old: prev.poster, fresh: g.serverPoster)
                    item.backdrop = Self.mergedArt1050(old: prev.backdrop, fresh: nil)
                    item.logo = Self.mergedArt1050(old: prev.logo, fresh: item.logo)
                    item.overview = item.overview ?? prev.overview
                    item.nfoTmdb = item.nfoTmdb ?? prev.nfoTmdb
                }
            } else {
                newFileCount += g.files.count
            }
            newItems.append(item)
        }
        return (newItems, newFileCount)
    }

    /// Move a staged item into the library (matched, or TMDB had nothing for it).
    private func reveal(_ id: String) {
        if let it = staged.removeValue(forKey: id) {
            stagedOrder.removeAll { $0 == id }
            if let j = items.firstIndex(where: { $0.id == it.id }) { items[j] = it } else { items.insert(it, at: 0) }
        }
        refreshCounts()
    }

    // MARK: manual edits (编辑信息 / 移除 / 单片重新扫描)

    struct Override: Codable {                              // nil match = 使用原文件数据
        var match: TMDBMatch?
        var season: Int? = nil                              // 编辑信息里手动指定的第几季 / 第几集（剧集）
        var episode: Int? = nil
    }

    /// V10 动画绝对集号 → S/E：按 TMDB 每季集数（不含第 0 季）依次减。只动季号为空或 1 的文件，返回改了几集。
    nonisolated static func mapAbsolute(_ it: inout LibraryItem, _ st: [Int: Int]) -> Int {
        let regular = st.filter { $0.key > 0 }.sorted { $0.key < $1.key }
        guard regular.count > 1, regular.first?.key == 1, let s1 = st[1] else { return 0 }
        let cand = it.files.indices.filter { (it.files[$0].season ?? 1) == 1 && it.files[$0].episode != nil && it.files[$0].file.meta["absEp"] == nil }
        let total = regular.reduce(0) { $0 + $1.value }
        guard let maxE = cand.compactMap({ it.files[$0].episode }).max(), maxE > s1, maxE <= total else { return 0 }
        var n = 0
        for i in cand {
            guard let abs = it.files[i].episode, abs > 0 else { continue }
            var e = abs, sn = 1
            for (s, c) in regular { if e <= c { sn = s; break }; e -= c }
            guard sn != 1 else { if it.files[i].season == nil { it.files[i].season = 1 }; continue }
            it.files[i].season = sn; it.files[i].episode = e; it.files[i].file.meta["absEp"] = String(abs)
            it.files[i].episodeTitle = nil; it.files[i].still = nil
            n += 1
        }
        return n
    }

    /// Pin season / episode on an item's files (sorted by name; episode counts up from the chosen one).
    nonisolated static func pinEpisodes(_ it: inout LibraryItem, season: Int, episode: Int?) {
        let order = it.files.indices.sorted { it.files[$0].file.name.localizedStandardCompare(it.files[$1].file.name) == .orderedAscending }
        for (k, i) in order.enumerated() {
            it.files[i].season = season
            it.files[i].episode = (episode ?? 1) + k
            it.files[i].episodeTitle = nil; it.files[i].still = nil
        }
    }
    private(set) var overrides: [String: Override] = {
        guard let d = UserDefaults.standard.data(forKey: "lib.overrides"),
              let v = try? JSONDecoder().decode([String: Override].self, from: d) else { return [:] }
        return v
    }() {
        didSet { if let d = try? JSONEncoder().encode(overrides) { UserDefaults.standard.set(d, forKey: "lib.overrides") } }
    }

    nonisolated static func excludedFiles() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "lib.excluded") ?? [])
    }

    /// 875 manual 域：影视手动成果合并结果全量应用（本机无身份源条目调用方已保留）。
    /// overrides 设内存（didSet 落盘 lib.overrides），排除 / 拆分 / 排除签名写
    /// UserDefaults；片库即时生效：已排除文件（含签名命中）从条目里过滤、
    /// 拆分文件移出成独立条目、新增/变化的手动匹配按 applyMatch 同口径重应用。
    /// 降级：取消排除 / 取消拆分 / 撤销手动匹配后，被过滤掉的文件与原元数据
    /// 本机已无副本，要等下次扫描 buildItems 重建才回来（存储层已即时生效）。
    func applySync875(overrides newOverrides: [String: Override], excluded: Set<String>,
                      split: [String: String], sigs: [String: String]) {
        let oldOverrides = overrides
        overrides = newOverrides
        let d = UserDefaults.standard
        d.set(Array(excluded), forKey: "lib.excluded")
        d.set(split, forKey: Self.splitKey)
        d.set(sigs, forKey: VideoIdMigration.excludedSigKey)

        var next = items
        // 已排除文件即时过滤（id 命中，或签名命中且签名指向的旧 id 在排除名单里，同 buildItems）
        for j in next.indices {
            next[j].files.removeAll { f in
                if excluded.contains(f.id) { return true }
                if let sg = VideoIdMigration.sig(f.sourceId, f.file),
                   let oid = sigs[sg], excluded.contains(oid) { return true }
                return false
            }
        }
        next.removeAll { $0.files.isEmpty }
        // 拆分文件即时移出成独立条目（同 splitVersion：复制原条目元数据）
        for (fileId, key) in split {
            guard let j = next.firstIndex(where: { $0.files.contains { $0.id == fileId } }),
                  next[j].id != key,
                  let fi = next[j].files.firstIndex(where: { $0.id == fileId }) else { continue }
            let f = next[j].files.remove(at: fi)
            if let t = next.firstIndex(where: { $0.id == key }) {
                if !next[t].files.contains(where: { $0.id == fileId }) { next[t].files.append(f) }
            } else {
                var n = next[j]
                n.id = key
                n.files = [f]
                n.added = Date()
                next.insert(n, at: j + 1)
                mergedInto[key] = nil
            }
            if next[j].files.isEmpty { next.remove(at: j) }
        }
        // 新增 / 变化的手动匹配即时重应用（同步部分同 applyMatch，联网补全走 enrich）
        var appliedMatch875 = false
        for (itemId, o) in newOverrides {
            if let old = oldOverrides[itemId], old.match?.id == o.match?.id,
               old.season == o.season, old.episode == o.episode { continue }
            guard let j = next.firstIndex(where: { $0.id == itemId }) else { continue }
            var it = next[j]
            if let m = o.match {
                it.title = m.title.isEmpty ? it.title : m.title
                it.originalTitle = m.originalTitle; it.year = m.year ?? it.year; it.overview = m.overview
                it.poster = m.poster; it.backdrop = m.backdrop; it.rating = m.rating; it.tmdbId = m.id
                it.kind = m.kind
                let gs = m.genreIds.compactMap { TMDB.genreName($0) }
                it.genres = gs.isEmpty ? nil : gs
                it.certification = nil; it.countries = nil; it.keywords = nil
                it.collectionId = nil; it.collectionName = nil; it.collectionPoster = nil; it.regions = nil; it.lang = nil
                it.dbId = nil; it.dbRating = nil; it.dbIntro = nil; it.dbGenres = nil
                for i in it.files.indices { it.files[i].episodeTitle = nil; it.files[i].still = nil }
                if let sn = o.season { Self.pinEpisodes(&it, season: sn, episode: o.episode) }
                appliedMatch875 = true
            } else {
                let first = it.files.first
                let p = first.map { NameParser.parse($0.file.name, parents: []) }
                it.title = p?.title ?? it.title; it.year = p?.year; it.originalTitle = nil
                it.overview = first?.file.overview; it.poster = first?.file.posterURL; it.backdrop = nil
                it.rating = nil; it.tmdbId = nil; it.genres = nil; it.certification = nil; it.countries = nil; it.keywords = nil
                it.collectionId = nil; it.collectionName = nil; it.collectionPoster = nil; it.regions = nil; it.lang = nil
                it.dbId = nil; it.dbRating = nil; it.dbIntro = nil; it.dbGenres = nil
            }
            next[j] = it
        }
        if next != items { items = next }
        Groupings.invalidateCaches()
        save()
        if appliedMatch875 { Task { await enrichDouban(); await enrich() } }
    }

    /// 编辑信息: pin a TMDB match (or the file's own data) for this item; survives rescans.
    func applyMatch(_ itemId: String, _ m: TMDBMatch?, season: Int? = nil, episode: Int? = nil) async {
        var sn = season, ep = episode
        if sn == nil, let o = overrides[itemId], o.match?.id == m?.id { sn = o.season; ep = o.episode }
        if m?.kind != "tv" { sn = nil; ep = nil }
        overrides[itemId] = Override(match: m, season: sn, episode: ep)
        ScrapeFailures.shared.clear(.match(itemId))
        PendingMatches.shared.clear(itemId); refreshPending()
        ScanLog.log(.match, m.map { "手动改为 TMDB \($0.kind) \($0.id)「\($0.title)」\($0.poster == nil ? " ⚠︎无海报" : "")" } ?? "手动改为使用原文件数据")
        guard let j = items.firstIndex(where: { $0.id == itemId }) else { return }
        var it = items[j]
        if let m {
            it.title = m.title.isEmpty ? it.title : m.title
            it.originalTitle = m.originalTitle; it.year = m.year ?? it.year; it.overview = m.overview
            it.poster = m.poster; it.backdrop = m.backdrop; it.rating = m.rating; it.tmdbId = m.id
            it.kind = m.kind
            let gs = m.genreIds.compactMap { TMDB.genreName($0) }
            it.genres = gs.isEmpty ? nil : gs
            it.certification = nil; it.countries = nil; it.keywords = nil
            it.collectionId = nil; it.collectionName = nil; it.collectionPoster = nil; it.regions = nil; it.lang = nil
            it.dbId = nil; it.dbRating = nil; it.dbIntro = nil; it.dbGenres = nil
            for i in it.files.indices { it.files[i].episodeTitle = nil; it.files[i].still = nil }
            if let sn { Self.pinEpisodes(&it, season: sn, episode: ep) }
        } else {
            let first = it.files.first
            let p = first.map { NameParser.parse($0.file.name, parents: []) }
            it.title = p?.title ?? it.title; it.year = p?.year; it.originalTitle = nil
            it.overview = first?.file.overview; it.poster = first?.file.posterURL; it.backdrop = nil
            it.rating = nil; it.tmdbId = nil; it.genres = nil; it.certification = nil; it.countries = nil; it.keywords = nil
            it.collectionId = nil; it.collectionName = nil; it.collectionPoster = nil; it.regions = nil; it.lang = nil
            it.dbId = nil; it.dbRating = nil; it.dbIntro = nil; it.dbGenres = nil
        }
        items[j] = it
        Groupings.invalidateCaches()
        NotificationCenter.default.post(name: .itemEdited, object: nil)
        save()
        Task { await enrichDouban() }
        if m != nil { await fillEpisodes(itemId) }
        Task { await enrich() }
    }

    private func fillEpisodes(_ itemId: String) async {
        guard let j = items.firstIndex(where: { $0.id == itemId }), items[j].isTV, let tid = items[j].tmdbId else { return }
        var it = items[j]
        for sn in Set(it.files.compactMap { $0.season }) {
            let eps = await TMDB.season(tvId: tid, season: sn)
            for i in it.files.indices where it.files[i].season == sn {
                if let e = it.files[i].episode, let info = eps[e] { it.files[i].episodeTitle = info.name; it.files[i].still = info.still }
            }
        }
        if let k = items.firstIndex(where: { $0.id == itemId }) { items[k].files = it.files.map { f in
            var f = f
            if let n = it.files.first(where: { $0.id == f.id }) { f.episodeTitle = n.episodeTitle; f.still = n.still }
            return f
        } }
        save()
    }

    /// 从媒体库中移除: hide these files from now on (they stay on the drive).
    func removeItem(_ itemId: String) {
        guard let it = items.first(where: { $0.id == itemId }) else { return }
        var ex = Self.excludedFiles()
        for f in it.files { ex.insert(f.id) }
        UserDefaults.standard.set(Array(ex), forKey: "lib.excluded")
        VideoIdMigration.rememberExcluded(it.files)   // V7
        items.removeAll { $0.id == itemId }
        save()
    }

    /// One version / file leaves the item (the whole item when it was the last one).
    func removeFile(_ itemId: String, _ fileId: String) {
        var ex = Self.excludedFiles(); ex.insert(fileId)
        UserDefaults.standard.set(Array(ex), forKey: "lib.excluded")
        guard let j = items.firstIndex(where: { $0.id == itemId }) else { return }
        items[j].files.removeAll { $0.id == fileId }
        if items[j].files.isEmpty { items.remove(at: j) }
        save()
    }

    /// 1.23.182 网盘上删掉了文件 / 文件夹：媒体库里对应的文件（同一个文件，或在这个文件夹路径下）一起移除
    func forgetRemote(source: UUID, file: RemoteFile) {
        let pre = file.path.hasSuffix("/") ? file.path : file.path + "/"
        var changed = false
        for j in items.indices {
            let n = items[j].files.count
            items[j].files.removeAll { $0.sourceId == source && ($0.file.id == file.id || (file.isDir && !file.path.isEmpty && $0.file.path.hasPrefix(pre))) }
            if items[j].files.count != n { changed = true }
        }
        guard changed else { return }
        items.removeAll { $0.files.isEmpty }
        Groupings.invalidateCaches()
        save()
    }

    /// Hide every file of a source whose folder path (meta dirPath) is `np` or below; returns the hidden ids.
    func removeFiles(source: UUID, under np: String) -> [String] {
        var hit: [String] = []
        for it in items { for f in it.files where f.sourceId == source {
            let dp = f.file.meta["dirPath"] ?? ""
            if dp == np || dp.hasPrefix(np + "/") { hit.append(f.id) }
        } }
        guard !hit.isEmpty else { return [] }
        let hs = Set(hit)
        var ex = Self.excludedFiles(); ex.formUnion(hs)
        UserDefaults.standard.set(Array(ex), forKey: "lib.excluded")
        for j in items.indices { items[j].files.removeAll { hs.contains($0.id) } }
        items.removeAll { $0.files.isEmpty }
        save()
        return hit
    }
    func unexclude(_ ids: [String]) {
        let ex = Self.excludedFiles().subtracting(ids)
        UserDefaults.standard.set(Array(ex), forKey: "lib.excluded")
    }

    func restoreRemoved() {
        UserDefaults.standard.removeObject(forKey: "lib.excluded")
    }
    var removedCount: Int { Self.excludedFiles().count }

    /// Library items whose files live in this drive folder (or below it).
    func items(under source: MediaSource, dir: RemoteFile?) -> [LibraryItem] {
        guard let dir else { return items.filter { $0.files.contains { $0.sourceId == source.id } } }
        let p = dir.path.hasSuffix("/") ? String(dir.path.dropLast()) : dir.path
        let seg = "/\(dir.name)/"
        return items.filter { it in it.files.contains { lf in
            guard lf.sourceId == source.id else { return false }
            if !p.isEmpty, lf.file.path.hasPrefix(p + "/") { return true }
            let dp = (lf.file.meta["dirPath"] ?? "") + "/"
            return dp.contains(seg) || lf.file.path.contains(seg)
        } }
    }

    private func liveMergeDir(source: MediaSource, dir: RemoteFile?, name: String) async {
        let all = await ScanCenter.shared.snapshotFound(folders.filter { $0.sourceId == source.id })
        let dirPath = dir?.path ?? ""
        // V6 归属按目录边界判断（「/影视/美剧」不再匹配「/影视/美剧2」）；没有路径的网盘才退回按文件夹名 / id
        func under(_ path: String) -> Bool { path == dirPath || path.hasPrefix(dirPath.hasSuffix("/") ? dirPath : dirPath + "/") }
        let f = dir == nil ? all : all.filter { x in
            dirPath.isEmpty ? (x.parents.contains(name) || x.folder.dir.id == dir?.id) : (under(x.file.path) || x.folder.dir.id == dir?.id)
        }
        let fIds = Set(f.map(\.file.id))
        guard !f.isEmpty else { return }
        let current = items
        var (built, _) = await Task.detached(priority: .utility) { Self.buildItems(f, current: current) }.value
        built = keepOtherSourceFiles(built, source: source.id)
        let byId = Dictionary(built.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        await MenuGate.waitClosed()
        var next = items
        var seen = Set<String>()
        for i in next.indices { if let b = byId[next[i].id] { next[i] = b; seen.insert(b.id) } }     // 原地替换，不重排
        let fresh = built.filter { !seen.contains($0.id) }
        guard !fresh.isEmpty || !seen.isEmpty else { return }
        next.insert(contentsOf: fresh, at: 0)
        items = next
        refreshCounts()
    }

    /// 长按「重新扫描」 on a drive folder: relist it and everything under it now, rebuild, match what's new.
    /// 933 返回真实结果（完成/部分失败/失败原因），调用方 toast 用它，不再无条件报「已重新扫描」
    @discardableResult
    func rescanDir(source: MediaSource, dir: RemoteFile?, newOnly: Bool = false, music: Bool = false) async -> String {
        await waitLoaded()
        let readingHit933 = ReadingStore.shared.rescanUnder(source: source, dir: dir)   // 1.23.189 阅读文件夹走阅读自己的队列重扫
        // 1.23.190 阅读文件夹（或在它下面）只交给阅读扫描，影视不读
        if let dir, ReadDirs.covers(source.id, dir) {
            return readingHit933 > 0 ? "已加入阅读扫描队列，结果看文件源 › 阅读的提示" : "这个文件夹还没登记进阅读库，没有可重扫的阅读文件夹"
        }
        // 1.23.50：音乐 / 有声书 / 播客 / 环境音文件夹（含子文件夹）只交给音乐库扫，提示只在对应页面出现，不碰影视片库和首页
        let ms = MusicStore.shared
        if let mf = ms.owner(source, dir, inherited: music) {
            await ms.scan(mf)
            return MusicStore.store(for: mf).lastResult ?? "音乐扫描已结束"
        }
        if music {
            ms.activeKind = nil
            ms.lastResult = "没找到「\(dir?.name ?? source.name)」所属的音乐库文件夹，请在音乐页「文件夹」里重扫"
            return ms.lastResult!
        }
        // 924 名字判为音乐/阅读、还没登记的文件夹长按重扫：交给各自的库扫，进度只在各自页面显示，影视不读
        if let dir, ScanScope924.isNonVideo(source.id, dir) {
            if let mk = FolderFavorites.musicKind(dir.name) { return ms.addFolder(source: source, dir: dir, kind: mk) }
            if let rk = FolderFavorites.readKind923(dir.name) { return ReadingStore.shared.add(source: source, dir: dir, kind: rk) }
            return "这个文件夹不属于影视库，没有重新扫描"
        }
        guard !source.kind.isMediaServer else {
            await scan(force: true)
            return lastResult ?? "服务器媒体库扫描已结束"
        }
        let name = dir?.name ?? source.name
        progress = "正在重新扫描 \(name)…"
        dirScan = "重新扫描「\(name)」"
        lastResult = nil
        defer { progress = ""; dirScan = nil }
        let center = ScanCenter.shared
        await center.warmDBs([source.id])   // V18
        let run = CrawlRunHandle.make(center: center, source: source, db: center.db(source.id), gate: center.gate(source), force: !newOnly, newOnly: newOnly) { [weak self] m in self?.progress = m; self?.dirScan = "\(newOnly ? "只扫新增" : "重新扫描")「\(name)」"; self?.live.line = m }
        // 1.23.38：边扫边出现，每 5 秒把已读到的合并进片库（只增改，不删；删除在扫完后统一处理）
        let livePub = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
                try? await Task.sleep(for: .seconds(hot ? 15 : 5))
                guard let self, !Task.isCancelled else { return }
                await self.liveMergeDir(source: source, dir: dir, name: name)
            }
        }
        let crawlErrors933 = await run(dir)
        livePub.cancel()
        center.db(source.id).flush()
        let before = Set(items.map(\.id))
        // only this source's folders, and only files under the rescanned folder: assembling and rebuilding the
        // whole library (90k+ files, several copies) for one folder pushed memory past 6 GB (jetsam, 2026-11-29)
        let all = await center.snapshotFound(folders.filter { $0.sourceId == source.id })
        let dirPath = dir?.path ?? ""
        // V6 归属按目录边界判断（「/影视/美剧」不再匹配「/影视/美剧2」）；没有路径的网盘才退回按文件夹名 / id
        func under(_ path: String) -> Bool { path == dirPath || path.hasPrefix(dirPath.hasSuffix("/") ? dirPath : dirPath + "/") }
        let f = dir == nil ? all : all.filter { x in
            dirPath.isEmpty ? (x.parents.contains(name) || x.folder.dir.id == dir?.id) : (under(x.file.path) || x.folder.dir.id == dir?.id)
        }
        let fIds = Set(f.map(\.file.id))
        let current = items
        var (built, _) = await Task.detached(priority: .userInitiated) { Self.buildItems(f, current: current) }.value
        built = keepOtherSourceFiles(built, source: source.id)
        // only touch items from this folder; everything else stays as it was
        let touched = Set(built.filter { b in b.files.contains { lf in
            lf.sourceId == source.id && (dir == nil || (lf.file.meta["dirPath"] ?? "").contains("/\(name)") || lf.file.path.contains("/\(name)/") || (!(dir?.path.isEmpty ?? true) && lf.file.path.hasPrefix(dir!.path)))
        } }.map(\.id))
        let removedUnder = Set(items(under: source, dir: dir).map(\.id))
        // V6 同源但不在这个目录下的文件一律保留（以前同一部剧跨两个文件夹时，重扫其中一个会删掉另一个里的集）
        func isUnder(_ lf: LibraryFile) -> Bool {
            guard dir != nil, lf.sourceId == source.id else { return dir == nil && lf.sourceId == source.id }
            if !dirPath.isEmpty, !lf.file.path.isEmpty { return under(lf.file.path) }
            return fIds.contains(lf.file.id)
        }
        var outside: [String: [LibraryFile]] = [:]
        for it in items where touched.contains(it.id) || removedUnder.contains(it.id) {
            let keep = it.files.filter { !isUnder($0) }
            if !keep.isEmpty { outside[it.id] = keep }
        }
        var rebuilt = built.filter { touched.contains($0.id) }
        for i in rebuilt.indices {
            guard let keep = outside.removeValue(forKey: rebuilt[i].id) else { continue }
            let have = Set(rebuilt[i].files.map(\.id))
            rebuilt[i].files += keep.filter { !have.contains($0.id) }
        }
        var next = items.compactMap { it -> LibraryItem? in
            if !touched.contains(it.id) && !removedUnder.contains(it.id) { return it }
            // 933 有文件夹读取失败时只增改不删：没读到的子文件夹里的片不能当成已删除
            if !crawlErrors933.isEmpty, !touched.contains(it.id) { return it }
            guard !touched.contains(it.id), let keep = outside[it.id] else { return nil }
            var x = it; x.files = keep; return x
        }
        next.insert(contentsOf: rebuilt, at: 0)
        VideoIdMigration.migrate(old: items, new: next)   // V7
        items = next
        save()
        let nb = built.filter { touched.contains($0.id) }
        let nFiles = nb.reduce(0) { $0 + $1.files.count }
        let nNew = nb.filter { !before.contains($0.id) }.count
        live.line = nil
        lastResult = crawlErrors933.isEmpty
            ? "「\(name)」重新扫描完成：\(nFiles) 个视频文件，\(nb.count) 部影片，新增 \(nNew) 部（媒体库共 \(items.count) 部）"
            : "「\(name)」部分读取失败（\(crawlErrors933.count) 处：\(crawlErrors933[0])），已保留原有影片，请稍后重试"
        for it in built where touched.contains(it.id) {
            if !before.contains(it.id) && it.tmdbId == nil, overrides[it.id] == nil {
                progress = "正在匹配海报：\(it.title)"
                var m: TMDBMatch?
                if let tid = it.files.lazy.compactMap({ TMDB.idInPath($0.file.path + "/" + $0.file.name) }).first { m = await TMDB.byId(tid, tv: it.isTV) }
                if m == nil {
                    switch await TMDB.search(title: it.title, year: it.year, tv: FolderRules.forcedTV(it) ?? it.isTV, hint: matchHint(it)) {
                    case .match(let x): m = x
                    case .pending(let cs): PendingMatches.shared.set(it.id, cs); refreshPending()
                    case .none: break
                    }
                }
                if let m { await applyMatch(it.id, m); overrides[it.id] = nil }
            } else if it.isTV, it.files.contains(where: { $0.episodeTitle == nil && $0.episode != nil }) {
                await fillEpisodes(it.id)
            }
        }
        save()
        TMDBCache.shared.flush()
        Task { await enrich() }
        return lastResult ?? "「\(name)」重新扫描已结束"
    }

    /// 单片「重新扫描文件」: relist the folders this item's files live in, rebuild, rematch it.
    /// 详情页 ⋯ › 读取本地 NFO: relist the item's folders, then fill it from its nfo / poster / per-episode nfo & thumbnails.
    /// Local NFO wins over an online match when the folder has a show/movie nfo or poster; with only episode files,
    /// the match is kept and just the episodes are filled.
    func readLocalNFO(_ itemId: String) async -> (ok: Bool, msg: String) {
        guard let it = items.first(where: { $0.id == itemId }) else { return (false, "没找到这部影片") }
        await relistFolders(of: it)
        guard let j = items.firstIndex(where: { $0.id == itemId }) else { return (false, "没找到这部影片") }
        var x = items[j]
        let keys = ["art.nfo", "art.poster", "art.epnfo", "art.thumb", "art.logo"]
        guard x.files.contains(where: { f in keys.contains { f.file.meta[$0] != nil } }) else {
            return (false, "文件夹里没找到 NFO 或图片")
        }
        for i in x.files.indices { x.files[i].episodeTitle = nil; x.files[i].still = nil; x.files[i].episodeOverview = nil }
        var out: LibraryItem
        var whole = false
        if var r = await LocalNFO.load(x) {
            // the page shows 豆瓣 / TMDB text first when present: drop them so the nfo's own plot and art show
            r.dbId = ""; r.dbRating = nil; r.dbIntro = nil; r.dbGenres = nil      // "" = don't look Douban up again
            out = r; whole = true
            overrides[itemId] = nil
        }
        else if let p = await LocalNFO.provider(x) {
            out = x
            await LocalNFO.fillEpisodes(&out, p)
            for i in out.files.indices where out.files[i].episodeTitle == nil {
                out.files[i].episodeTitle = items[j].files.first(where: { $0.id == out.files[i].id })?.episodeTitle
                if out.files[i].still == nil { out.files[i].still = items[j].files.first(where: { $0.id == out.files[i].id })?.still }
            }
        } else { return (false, "这个文件源读不了 NFO") }
        guard let k = items.firstIndex(where: { $0.id == itemId }) else { return (false, "没找到这部影片") }
        out.added = items[k].added
        items[k] = out
        save()
        let eps = out.files.filter { $0.episodeOverview != nil || ($0.file.meta["art.epnfo"] != nil) }.count
        let thumbs = out.files.filter { $0.still != nil && $0.file.meta["art.thumb"] != nil }.count
        var parts: [String] = []
        if whole { parts.append("标题和简介") }
        if eps > 0 { parts.append("\(eps) 集信息") }
        if thumbs > 0 { parts.append("\(thumbs) 张单集缩略图") }
        return (true, "已读取本地 NFO" + (parts.isEmpty ? "" : "：" + parts.joined(separator: "、")))
    }

    /// The show folder above the season folders: list it, then any season folder it has that was never listed
    /// (only folders that look like seasons, so a category folder above a film never fans out).
    private func relistSeasons(_ src: MediaSource, db: SnapshotDB, parents: [DirSnap], limit1053: Int = 2) async {
        let ids = Set(parents.compactMap { $0.dir?.id })
        let shows = db.dirs.values.filter { $0.children.contains { ids.contains($0.id) } }
        let seasonRe = try? NSRegularExpression(pattern: "^(season ?\\d+|s\\d{1,3}|第.{1,3}季|specials?)$", options: [.caseInsensitive])
        for show in shows.prefix(limit1053) {   // 1053 批量自愈多父目录时不只重列前 2 部剧
            guard let list = try? await ScanCenter.shared.browse(src, show.dir) else { continue }
            for d in list where d.isDir && !ids.contains(d.id) {
                let n = d.name.trimmingCharacters(in: .whitespaces)
                if seasonRe?.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) != nil {
                    _ = try? await ScanCenter.shared.browse(src, d)
                }
            }
        }
    }

    /// Items rebuilt from one source's files keep their versions on other sources.
    private func keepOtherSourceFiles(_ built: [LibraryItem], source: UUID) -> [LibraryItem] {
        let old = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return built.map { b in
            guard let o = old[b.id] else { return b }
            let others = o.files.filter { $0.sourceId != source }
            guard !others.isEmpty else { return b }
            var x = b
            let have = Set(x.files.map(\.id))
            x.files += others.filter { !have.contains($0.id) }
            return x
        }
    }

    /// 1.23.202 V8：单部重扫 / 重列对 items 的整表重建串行化，并先等正在跑的全库扫描结束（最多 5 分钟），
    /// 免得用扫描前的旧 items 覆盖扫描结果、或两次重建互相覆盖。
    private var itemsOpTail: Task<Void, Never>?
    func serialItemsOp(_ body: @escaping @MainActor () async -> Void) async {
        let prev = itemsOpTail
        let t = Task { @MainActor [weak self] in
            await prev?.value
            for _ in 0..<600 where self?.scanning == true { try? await Task.sleep(nanoseconds: 500_000_000) }
            await body()
        }
        itemsOpTail = t
        await t.value
    }

    /// List the item's folders (and their metadata/ sub-folder) again and rebuild items from the fresh listings.
    private func relistFolders(of it: LibraryItem) async {
        let fileIds = Set(it.files.map(\.file.id))
        for sid in Set(it.files.map(\.sourceId)) {
            guard let src = SourceStore.shared.source(sid), !src.kind.isMediaServer else { continue }
            let db = ScanCenter.shared.db(sid)
            let parents = db.dirs.values.filter { $0.children.contains { fileIds.contains($0.id) } }
            for snap in parents {
                _ = try? await ScanCenter.shared.browse(src, snap.dir)
                for m in snap.children where m.isDir && m.name.lowercased() == "metadata" { _ = try? await ScanCenter.shared.browse(src, m) }
            }
            if it.isTV { await relistSeasons(src, db: db, parents: parents) }
        }
        // rebuild from the item's own sources only (the whole library at once is a big memory spike)
        let sids = Set(it.files.map(\.sourceId))
        await serialItemsOp { [weak self] in
            guard let self else { return }
            let f = await ScanCenter.shared.snapshotFound(self.folders.filter { sids.contains($0.sourceId) })
            let current = self.items
            var (built, _) = await Task.detached(priority: .userInitiated) { Self.buildItems(f, current: current) }.value
            for sid in sids { built = self.keepOtherSourceFiles(built, source: sid) }
            let have = Set(built.map(\.id))
            self.items = built + self.items.filter { !have.contains($0.id) }
        }
    }

    @discardableResult
    func rescanItem(_ itemId: String) async -> String {
        guard let it = items.first(where: { $0.id == itemId }) else { return "没找到这部影片" }
        progress = "正在重新扫描 \(it.title)…"
        defer { progress = "" }
        let fileIds = Set(it.files.map(\.file.id))
        for sid in Set(it.files.map(\.sourceId)) {
            guard let src = SourceStore.shared.source(sid), !src.kind.isMediaServer else { continue }
            let db = ScanCenter.shared.db(sid)
            let parents = db.dirs.values.filter { $0.children.contains { fileIds.contains($0.id) } }
            for snap in parents {
                _ = try? await ScanCenter.shared.browse(src, snap.dir)
                // Emby/Jellyfin keep episode thumbnails in a metadata/ sub-folder
                for m in snap.children where m.isDir && m.name.lowercased() == "metadata" { _ = try? await ScanCenter.shared.browse(src, m) }
            }
            // a show: list its own folder again too, so a new 「Season 2」 folder (and the episodes in it) is found
            if it.isTV { await relistSeasons(src, db: db, parents: parents) }
        }
        // rebuild from the item's own sources only (the whole library at once is a big memory spike)
        let sids = Set(it.files.map(\.sourceId))
        await serialItemsOp { [weak self] in
            guard let self else { return }
            let f = await ScanCenter.shared.snapshotFound(self.folders.filter { sids.contains($0.sourceId) })
            let current = self.items
            var (built, _) = await Task.detached(priority: .userInitiated) { Self.buildItems(f, current: current) }.value
            for sid in sids { built = self.keepOtherSourceFiles(built, source: sid) }
            let have = Set(built.map(\.id))
            self.items = built + self.items.filter { !have.contains($0.id) }
        }
        // force a fresh match unless the user pinned one — the same lookup a scan uses, so a show matched from
        // local NFO re-reads its nfo files and per-episode thumbnails (it used to only try TMDB and give up)
        guard let j = items.firstIndex(where: { $0.id == itemId }) else { save(); return "重新扫描完成" }
        if let o = overrides[itemId] { await applyMatch(itemId, o.match); save(); return "重新扫描完成，保留手动指定的信息" }
        var x = items[j]
        let wasLocal = (x.tmdbId ?? 0) < 0
        x.tmdbId = nil
        for i in x.files.indices { x.files[i].episodeTitle = nil; x.files[i].still = nil; x.files[i].episodeOverview = nil }
        if wasLocal { x.poster = nil; x.backdrop = nil }
        ScrapeFailures.shared.clear(.match(itemId))
        let found = await Self.lookup(x, manual: nil)
        guard let k = items.firstIndex(where: { $0.id == itemId }) else { save(); return "重新扫描完成" }
        if var r = found {
            r.added = items[k].added
            items[k] = r
            save()
            let thumbs = r.files.filter { $0.still != nil }.count
            return (r.tmdbId ?? 0) < 0 ? "重新扫描完成：本地 NFO，\(r.files.count) 个文件，\(thumbs) 张单集缩略图" : "重新扫描完成：\(r.files.count) 个文件"
        }
        items[k] = it          // nothing matched: keep what it had
        save()
        return "重新扫描完成，但没匹配到信息"
    }

    private func needsMatch(_ it: LibraryItem) -> Bool {
        if it.tmdbId == nil, let o = overrides[it.id], o.match == nil { return false }
        if (it.tmdbId ?? 0) < 0 { return false }      // 本地 NFO
        return it.tmdbId == nil || (it.isTV && it.files.contains { $0.episodeTitle == nil && $0.episode != nil })
    }

    private func refreshCounts() {
        let stagedFiles = staged.values.reduce(0) { $0 + $1.files.count }
        let total = items.reduce(0) { $0 + $1.files.count } + stagedFiles
        let pending = items.filter { needsMatch($0) && !matchTried.contains($0.id) && !matchGaveUp($0) }.reduce(0) { $0 + $1.files.count }
        scanFound = max(total, crawlActive ? scanFound : 0)
        scanDone = total - stagedFiles - pending
    }

    /// Match posters for anything not matched yet; keeps waiting for new items while the crawl runs.
    private var metaBuf: [String: LibraryItem] = [:]
    private var metaFlushAt = Date()
    private func flushMeta() {
        metaFlushAt = Date()
        if !metaBuf.isEmpty {
            var xs = items
            for j in xs.indices {
                guard let item = metaBuf[xs[j].id] else { continue }
                // merge metadata only: the file list may have grown while we waited on TMDB
                var cur = xs[j]
                cur.title = item.title; cur.originalTitle = item.originalTitle; cur.year = item.year; cur.overview = item.overview
                cur.poster = item.poster; cur.backdrop = item.backdrop; cur.rating = item.rating; cur.tmdbId = item.tmdbId
                cur.genres = item.genres; cur.kind = item.kind
                // V4 其余元数据字段一起带上（以前漏了 logo / nfoTmdb / 豆瓣 id / 分级等，本地 NFO 信息会丢）
                cur.certification = item.certification ?? cur.certification
                cur.countries = item.countries ?? cur.countries
                cur.keywords = item.keywords ?? cur.keywords
                cur.collectionId = item.collectionId ?? cur.collectionId
                cur.collectionName = item.collectionName ?? cur.collectionName
                cur.collectionPoster = item.collectionPoster ?? cur.collectionPoster
                cur.regions = item.regions ?? cur.regions
                cur.lang = item.lang ?? cur.lang
                cur.logo = item.logo ?? cur.logo
                cur.nfoTmdb = item.nfoTmdb ?? cur.nfoTmdb
                if cur.dbId == nil { cur.dbId = item.dbId; cur.dbRating = item.dbRating ?? cur.dbRating; cur.dbIntro = item.dbIntro ?? cur.dbIntro; cur.dbGenres = item.dbGenres ?? cur.dbGenres }
                for i in cur.files.indices {
                    if let f = item.files.first(where: { $0.id == cur.files[i].id }) {
                        if f.file.meta["absEp"] != nil { cur.files[i].season = f.season; cur.files[i].episode = f.episode; cur.files[i].file.meta["absEp"] = f.file.meta["absEp"] }   // V10
                        if f.episodeTitle != nil { cur.files[i].episodeTitle = f.episodeTitle; cur.files[i].still = f.still }
                        if f.episodeOverview != nil { cur.files[i].episodeOverview = f.episodeOverview }
                    }
                }
                xs[j] = cur
            }
            metaBuf = [:]
            items = xs
            save()
        }
        refreshCounts()
    }
    /// 4 lookups in flight at once (one at a time took 1–3 s per title from China); results are applied on the main actor.
    private static let matchWidth = 5     // 1.23.173：8 太多，首页卡
    /// 当前屏幕上的海报（PosterTile 出现 / 消失时登记），匹配时优先；不发布，不触发重绘
    private(set) var visibleIds = Set<String>()
    func markVisible(_ id: String, _ on: Bool) { if on { visibleIds.insert(id) } else { visibleIds.remove(id) } }
    private func nextToMatch() -> LibraryItem? {
        guard MetaPrefs.autoFetch else { return nil }         // 设置 › 元数据和封面 › 自动下载元数据
        if let s = stagedOrder.lazy.compactMap({ self.staged[$0] }).first(where: { !self.matchTried.contains($0.id) && !self.matchGaveUp($0) }) { return s }
        // 1.23.38：屏幕上正显示的先匹配
        if !visibleIds.isEmpty, let v = items.first(where: { visibleIds.contains($0.id) && needsMatch($0) && !matchTried.contains($0.id) && !matchGaveUp($0) }) { return v }
        return items.first(where: { needsMatch($0) && !matchTried.contains($0.id) && !matchGaveUp($0) })
    }
    /// 刮削失败账本: 3 automatic misses in a row → automatic matching skips it (a manual match always goes through).
    private func matchGaveUp(_ it: LibraryItem) -> Bool {
        if overrides[it.id]?.match != nil { return false }
        return ScrapeFailures.shared.blocked(.match(it.id))
    }
    /// matched, and for a show every numbered episode got its TMDB title
    nonisolated private static func matchComplete(_ it: LibraryItem) -> Bool {
        (it.tmdbId ?? 0) < 0 || it.tmdbId != nil && !(it.isTV && it.files.contains { $0.episodeTitle == nil && $0.episode != nil })
    }
    private func matchLoop() async {
        defer { flushMeta() }
        await withTaskGroup(of: (String, LibraryItem?, Bool).self) { g in
            var running = 0
            // 1.23.169 网络失败的条目不记失败账本，本轮结束后等一会儿再重试（最多 3 轮）
            var netMissed = Set<String>(), netRounds = 0
            await HTTP.TMDBHost.probe()
            while !Task.isCancelled {
                while running < Self.matchWidth, let next = nextToMatch() {
                    let id = next.id
                    matchTried.insert(id)
                    let manual = overrides[id]
                    if next.tmdbId == nil, let manual, manual.match == nil { reveal(id); continue }     // 使用原文件数据
                    await AppActivity.shared.waitUntilActive()     // pause (not drop) metadata work while in background
                    inMatch.insert(id)
                    if !crawlActive { progress = "正在匹配海报：\(next.title)" }
                    let hint = matchHint(next)
                    g.addTask(priority: .utility) {     // 低优先级，不抢播放 / 滚动
                        let f = NetFlag()
                        let r = await TMDB.$netFlag.withValue(f) { await Self.lookup(next, manual: manual, hint: hint) }
                        return (id, r, f.value)
                    }
                    running += 1
                }
                if running == 0 {
                    if !crawlActive {
                        if !netMissed.isEmpty, netRounds < 3 {
                            netRounds += 1
                            ScanLog.fail(.match, "\(netMissed.count) 部因网络失败没匹配，\(netRounds * 20) 秒后重试（第 \(netRounds) 轮）")
                            if !crawlActive { progress = "网络不稳，\(netMissed.count) 部稍后重试匹配…" }
                            try? await Task.sleep(for: .seconds(Double(netRounds * 20)))
                            matchTried.subtract(netMissed); netMissed = []
                            continue
                        }
                        break
                    }
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                guard let (id, result, netErr) = await g.next() else { continue }
                running -= 1
                inMatch.remove(id)
                if let item = result, (item.tmdbId ?? 0) > 0 { PendingMatches.shared.clear(id) }
                refreshPending()
                if let item = result, Self.matchComplete(item) { ScrapeFailures.shared.clear(.match(id)) }
                else if netErr { netMissed.insert(id) }   // 网络失败（含 V9 分季信息取不到）：不记账，稍后重试
                else if overrides[id]?.match == nil { ScrapeFailures.shared.fail(.match(id)) }
                if let item = result { applyLookup(id, item) } else { reveal(id) }
                if Date().timeIntervalSince(metaFlushAt) > 15 && !MenuGate.isOpen { flushMeta() }     // 1.23.173：4 → 15 秒，少重排首页
                await Thermal.breathe()
            }
        }
        save()
    }

    /// Network part of matching (off the main actor): TMDB match if needed, then every missing season in parallel.
    /// nil = no match found (item is shown as-is).
    nonisolated private static func lookup(_ next: LibraryItem, manual: Override?, hint: MatchHint = MatchHint()) async -> LibraryItem? {
        var item = next
        let t0 = Date()
        let label = "「\(next.title)\(next.year.map { " (\($0))" } ?? "")」\(next.isTV ? "剧集" : "电影")"
        if item.tmdbId == nil {
            // 本地元数据优先: a folder with an nfo / poster wins over TMDB
            if MetaPrefs.localFirst, manual?.match == nil, let local = await LocalNFO.load(item) {
                ScanLog.log(.match, "\(label) → 本地元数据优先「\(local.title)」")
                return local
            }
            let p = ParsedName(title: item.title, year: item.year, season: nil, episode: nil)
            var found: TMDBMatch? = manual?.match
            if found == nil, let tid = item.files.lazy.compactMap({ TMDB.idInPath($0.file.path + "/" + $0.file.name) }).first {
                found = await TMDB.byId(tid, tv: item.isTV)
                if found == nil { found = await TMDB.byId(tid, tv: !item.isTV) }
            }
            var how = manual?.match != nil ? "手动指定" : found != nil ? "路径里的 tmdbid" : "搜索"
            if found == nil, manual?.match == nil, let nid = await LocalNFO.tmdbId(item) {
                found = await TMDB.byId(nid, tv: item.isTV)
                if found == nil { found = await TMDB.byId(nid, tv: !item.isTV) }
                if found != nil { how = "NFO 里的 tmdbid" }
            }
            if found == nil, manual?.match == nil, item.files.contains(where: { TMDB.idInPath($0.file.path + "/" + $0.file.name) != nil }) {
                ScanLog.fail(.match, "\(label) 路径里的 tmdbid 查不到，改用搜索")
                how = "搜索"
            }
            var pendingCands: [TMDBMatch] = []
            if found == nil {
                switch await TMDB.search(title: p.title, year: p.year, tv: FolderRules.forcedTV(item) ?? item.isTV, hint: hint) {
                case .match(let m): found = m
                case .pending(let cs): pendingCands = cs
                case .none: break
                }
            }
            if found == nil, !pendingCands.isEmpty, manual?.match == nil {
                var named: [TMDBMatch] = []
                for c in pendingCands { named.append(await ZhNames.localized(c)) }
                PendingMatches.shared.set(next.id, named)
                ScanLog.log(.match, "\(label) 没把握，放进「待确认匹配」：" + named.map { "\($0.title)\($0.year.map { " (\($0))" } ?? "")" }.joined(separator: " / "))
            }
            if let f = found, manual?.match == nil { found = await ZhNames.localized(f) }     // 中文名缓存 (manual matches kept as chosen)
            if found == nil, manual?.match == nil, let local = await LocalNFO.load(item) {
                ScanLog.log(.match, "\(label) → 本地 NFO/图片「\(local.title)」")
                return local
            }
            guard let m = found else {
                let path = next.files.first.map { $0.file.path.isEmpty ? $0.file.name : $0.file.path } ?? ""
                ScanLog.fail(.match, "\(label) 没匹配到（搜索词「\(p.title)」\(p.year.map { " \($0)" } ?? "")，\(String(format: "%.1f", Date().timeIntervalSince(t0)))s）路径：\(path)")
                return nil
            }
            ScanLog.log(.match, "\(label) → TMDB \(m.kind) \(m.id)「\(m.title)」[\(how)] \(m.poster == nil ? "⚠︎无海报 " : "")\(String(format: "%.1f", Date().timeIntervalSince(t0)))s")
            item.title = m.title.isEmpty ? item.title : m.title
            if let r = next.id.range(of: ":p", options: .backwards), next.kind == "movie" { item.title += " " + String(next.id[r.upperBound...]) }
            item.originalTitle = m.originalTitle; item.year = m.year ?? item.year; item.overview = m.overview ?? item.overview
            item.poster = m.poster ?? item.poster; item.backdrop = m.backdrop; item.rating = m.rating; item.tmdbId = m.id
            let gs = m.genreIds.compactMap { TMDB.genreName($0) }
            if !gs.isEmpty { item.genres = gs }
            if m.kind == "tv" { item.kind = "tv" }
            if let manual, manual.match?.id == m.id, m.kind == "tv", let sn = manual.season {
                pinEpisodes(&item, season: sn, episode: manual.episode)
            }
        }
        if item.isTV, let tid = item.tmdbId, tid > 0 {
            // V10 动画绝对集号（第 37 集 = S02E12）：没手动指定季的，按 TMDB 每季集数换算
            if manual?.season == nil,
               let maxE = item.files.filter({ ($0.season ?? 1) == 1 && $0.file.meta["absEp"] == nil }).compactMap(\.episode).max(), maxE > 13,
               !item.files.contains(where: { ($0.season ?? 1) >= 2 && $0.file.meta["absEp"] == nil }),
               let st = await TMDB.tvStructure(tid) {
                let n = Self.mapAbsolute(&item, st)
                if n > 0 { ScanLog.log(.match, "\(label) 绝对集号按 TMDB 分季换算了 \(n) 集") }
            }
            let missing = Set(item.files.filter { $0.episodeTitle == nil && $0.episode != nil }.compactMap { $0.season })
            typealias Eps = [Int: (name: String, still: URL?, overview: String?)]
            let seasons = await withTaskGroup(of: (Int, Eps).self) { g -> [Int: Eps] in
                // V9 一部剧最多同时取 2 季（几十季的长剧不再一下子打几十个请求）
                var out: [Int: Eps] = [:]
                var it = missing.sorted().makeIterator(), running = 0
                while running < 2, let sn = it.next() { g.addTask { (sn, await TMDB.season(tvId: tid, season: sn)) }; running += 1 }
                while let (sn, eps) = await g.next() {
                    out[sn] = eps
                    if let nx = it.next() { g.addTask { (nx, await TMDB.season(tvId: tid, season: nx)) } }
                }
                return out
            }
            for sn in missing where (seasons[sn] ?? [:]).isEmpty { ScanLog.fail(.match, "\(label) 第 \(sn) 季分集信息取不到（TMDB \(tid)）") }
            for i in item.files.indices where item.files[i].episodeTitle == nil {
                if let sn = item.files[i].season, let e = item.files[i].episode, let info = seasons[sn]?[e] {
                    item.files[i].episodeTitle = info.name; item.files[i].still = info.still
                }
            }
        }
        // episodes TMDB has no still for: use the thumbnail sitting next to the video
        if item.isTV, item.files.contains(where: { $0.still == nil && $0.file.meta["art.thumb"] != nil }), let p = await LocalNFO.provider(item) {
            await LocalNFO.fillEpisodes(&item, p, onlyMissing: true)
        }
        return item
    }

    private func applyLookup(_ id: String, _ item: LibraryItem) {
        if var st = staged[id] {
            // first time it shows up: with its poster already in place
            st.title = item.title; st.originalTitle = item.originalTitle; st.year = item.year; st.overview = item.overview
            st.poster = item.poster; st.backdrop = item.backdrop; st.rating = item.rating; st.tmdbId = item.tmdbId
            st.genres = item.genres; st.kind = item.kind
            for i in st.files.indices {
                if let f = item.files.first(where: { $0.id == st.files[i].id }) {
                    if f.file.meta["absEp"] != nil { st.files[i].season = f.season; st.files[i].episode = f.episode; st.files[i].file.meta["absEp"] = f.file.meta["absEp"] }   // V10
                    if f.episodeTitle != nil { st.files[i].episodeTitle = f.episodeTitle; st.files[i].still = f.still; st.files[i].episodeOverview = f.episodeOverview }
                }
            }
            staged[id] = st
            reveal(id)
        } else {
            // buffered: one publish every few seconds instead of one per film (each publish redrew Home → phone ran hot)
            metaBuf[id] = item
        }
    }
}


/// Backs off background metadata work when the phone warms up.
enum Thermal {
    static func breathe() async {
        switch ProcessInfo.processInfo.thermalState {
        case .critical: try? await Task.sleep(nanoseconds: 4_000_000_000)
        case .serious: try? await Task.sleep(nanoseconds: 1_500_000_000)
        case .fair: try? await Task.sleep(nanoseconds: 150_000_000)
        default: break
        }
    }
}
