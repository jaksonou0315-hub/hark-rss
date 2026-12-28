import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

// MARK: - 播客（1.23.36）：在线订阅。搜索 Apple 播客目录（iTunes Search API，免费、不用登录），或粘贴 RSS 地址。
// 网盘里的「播客」文件夹不再单独显示（用户要求）。单集直接放 RSS 里的音频地址，记播放进度、按顺序播。
// 1.23.277「拾音」改版：界面搬到 PodcastHome / PodcastDetail / PodcastPlayer / PodcastAdd / PodcastPages。
// 这里只留数据：新加的字段全是可选的，旧的 podcasts.json 照常读；导入记录单独存 imports.json（同一个播客目录）。

struct PodcastEpisode: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var url: String
    var date: Date?
    var duration: Double?
    var summary: String?
    var image: String?
    /// 1.23.277 RSS 里的 itunes:episode（第几期）
    var number: Int?
}

struct PodcastShow: Codable, Identifiable, Hashable {
    var id = UUID()
    var feed: String
    var title: String
    var author: String
    var artwork: String?
    var summary: String?
    var episodes: [PodcastEpisode] = []
    var updated: Date?
    // 1.23.277 拾音：以下全是可选（旧数据没有这些键）
    /// 收藏（书架「收藏」）
    var favorite: Bool?
    /// 用户自己选的分类（导入预览 / 编辑）
    var category: String?
    /// RSS 的 itunes:category 或 Apple 目录的类别（自动）
    var genre: String?
    /// 备注
    var note: String?
    /// 自动更新（nil = 开）
    var autoUpdate: Bool?
    /// 不出现在首页书架（导入预览里关掉「添加到我的播客」）
    var hidden: Bool?
    /// 来源：RSS / Apple Podcasts / OPML
    var via: String?
    /// 用户贴的原始链接
    var link: String?
    /// Apple 播客 id（podcasts.apple.com/…/id123）
    var appleId: String?
    /// 加入书架的时间
    var added: Date?
    /// 上次检查更新的时间 / 失败原因（nil = 正常）
    var checked: Date?
    var failed: String?
    /// 节目官网
    var website: String?

    var isFav: Bool { favorite == true }
    var auto: Bool { autoUpdate != false }
    var onShelf: Bool { hidden != true }
    var viaLabel: String { via ?? "RSS" }
    var addedAt: Date? { added ?? updated }
    var categoryLabel: String {
        if let c = category { return c.isEmpty ? "未分类" : c }   // 939 显式清空存 ""，不再回落 genre 复活
        if let g = genre, !g.isEmpty { return PodcastGenre.zh(g) }
        return "未分类"
    }
    var latestDate: Date? { episodes.first?.date }

    /// 刷新后沿用用户自己的设置
    mutating func keepUser(from o: PodcastShow) {
        id = o.id
        if artwork == nil { artwork = o.artwork }
        favorite = o.favorite; category = o.category; note = o.note; autoUpdate = o.autoUpdate; hidden = o.hidden
        via = o.via; link = o.link; appleId = o.appleId; added = o.added
        if genre == nil { genre = o.genre }
        if website == nil { website = o.website }
    }
}

struct PodcastSearchHit: Identifiable, Hashable {
    var id: String { feed }
    var feed: String
    var title: String
    var author: String
    var artwork: String?
    var genre: String?
}

/// 1.23.277 导入记录（导入记录页）
struct PodcastImportRecord: Codable, Identifiable, Hashable {
    var id = UUID()
    var showId: UUID
    var title: String
    var artwork: String?
    var via: String
    var date: Date
}

/// 英文类别 → 中文（RSS 的 itunes:category 一般是英文）
enum PodcastGenre {
    static let map: [String: String] = [
        "Comedy": "脱口秀", "Technology": "科技", "Society & Culture": "文化", "Music": "音乐", "Business": "商业",
        "Education": "教育", "News": "新闻", "History": "历史", "Arts": "艺术", "Health & Fitness": "健康",
        "Leisure": "生活", "Religion & Spirituality": "宗教", "Science": "科学", "Sports": "体育", "TV & Film": "影视",
        "True Crime": "犯罪", "Fiction": "故事", "Kids & Family": "亲子", "Government": "时政", "Personal Journals": "生活",
        "Places & Travel": "旅行", "Books": "读书", "Philosophy": "思考", "Relationships": "情感",
    ]
    static func zh(_ g: String) -> String { map[g] ?? g }
    /// 导入预览的默认分类胶囊
    static let presets: [String] = ["生活", "思考", "情感", "科技", "商业"]
}

/// 1.23.277 粘贴的链接是哪一种
enum PodcastLinkKind: Equatable {
    case empty
    case rss
    case apple(String?)
    /// 认得出、但拿不到 RSS 的平台（小宇宙 / Spotify / 喜马拉雅 …）
    case unsupported(String)
    case invalid

    var label: String {
        switch self {
        case .empty: return ""
        case .rss: return "RSS"
        case .apple: return "Apple Podcasts"
        case .unsupported(let n): return n
        case .invalid: return "无法识别"
        }
    }
    var ok: Bool {
        switch self {
        case .rss, .apple: return true
        default: return false
        }
    }
}

/// 1.23.277 添加播客失败的三种情况（对应设计的三张错误页）
enum PodcastAddError: Error, Equatable {
    case unsupported(String)
    case network
    case unrecognized
}

/// 941 刷新没真跑的情况：节目不存在 / 同节目正在刷新。
/// 原来 refresh 静默 return，调用方照样弹「已刷新」假成功；现在抛出来明说，
/// refreshAll 也据此把「跳过」和「失败」分开真计数。
/// 941 refreshAll 单节目结果（文件作用域，避局部类型作泛型参数）
private enum PodRefreshOutcome941 { case ok, failed, skipped }

enum PodcastRefreshError941: Error, Equatable {
    case notFound
    case alreadyRefreshing
}

@MainActor
final class PodcastStore: ObservableObject {
    static let shared = PodcastStore()
    /// 播客单集不属于任何文件源，播放器靠这个 id 认出来
    nonisolated static let sid = UUID(uuidString: "5A1D0000-0000-4000-8000-00000000B0D0")!
    nonisolated static func isPodcast(_ t: MusicTrack) -> Bool { t.sourceId == sid }

    @Published private(set) var shows: [PodcastShow] = []
    @Published private(set) var refreshing = false
    /// 939 刷新全部进度（已完成/总数），界面可显可取消
    @Published private(set) var refreshProgress939: (done: Int, total: Int)?
    private var refreshCancel939 = false
    /// 1.23.277 导入记录
    @Published private(set) var imports: [PodcastImportRecord] = []
    /// 939 写盘失败明说（界面 toast 用）；nil = 正常
    @Published private(set) var saveError939: String?
    private var saveBlocked939 = false
    private var saveDirty939 = false
    private var saveGen941 = 0        // 941 快照代次：写成功且是最新代才清 dirty
    private var savePending941 = 0    // 941 在飞写计数：flush 保活等队列排空
    private var saveWork939: DispatchWorkItem?
    private var writeFailed939 = false
    private var writeToastAt939: Date?
    private var bgObservers939: [NSObjectProtocol] = []
    private static let saveQueue939 = DispatchQueue(label: "podcast.save939", qos: .utility)
    /// 939 正在刷新的节目（防同节目并发刷新互相覆盖）
    private var refreshingIds939: Set<UUID> = []
    /// 1.23.188：播客自己的目录（订阅、收听进度），旧的 Music/podcasts.json 第一次启动时复制过来
    nonisolated static var dir: URL { ChannelDirs.podcasts }
    private static var file: URL { dir.appendingPathComponent("podcasts.json") }
    private static var importsFile: URL { dir.appendingPathComponent("imports.json") }

    private init() {
        ChannelDirs.adopt(MusicStore.dir.appendingPathComponent("podcasts.json"), Self.file)
        var notice939: String?
        let fm = FileManager.default
        if fm.fileExists(atPath: Self.file.path) {
            if let d = try? Data(contentsOf: Self.file),
               let sv = try? JSONDecoder().decode([PodcastShow].self, from: d) {
                shows = sv
            } else {
                // 939 文件在但解不开：先备份带时间戳副本，再逐个抢救，不清库不覆盖；
                // 备份都失败就暂停写入保住原文件
                let backup = Self.dir.appendingPathComponent("podcasts-corrupt-\(Self.stamp939()).json")
                do { try fm.copyItem(at: Self.file, to: backup) }
                catch { saveBlocked939 = true }
                if let d = try? Data(contentsOf: Self.file) { shows = Self.salvageShows939(d) }
                notice939 = saveBlocked939
                    ? "播客数据文件损坏且备份失败，已暂停写入以免覆盖原文件；抢救回 \(shows.count) 个节目"
                    : "播客数据文件损坏，已备份原文件并抢救回 \(shows.count) 个节目"
            }
        }
        if fm.fileExists(atPath: Self.importsFile.path) {
            if let d = try? Data(contentsOf: Self.importsFile),
               let r = try? JSONDecoder().decode([PodcastImportRecord].self, from: d) {
                imports = r
            } else {
                let backup = Self.dir.appendingPathComponent("imports-corrupt-\(Self.stamp939()).json")
                do { try fm.copyItem(at: Self.importsFile, to: backup) }
                catch { saveBlocked939 = true }
                if let d = try? Data(contentsOf: Self.importsFile) { imports = Self.salvageImports939(d) }
                if notice939 == nil {
                    notice939 = saveBlocked939
                        ? "播客导入记录损坏且备份失败，已暂停写入；抢救回 \(imports.count) 条"
                        : "播客导入记录损坏，已备份原文件并抢救回 \(imports.count) 条"
                }
            }
        }
        // 939 读入归一：重复 id / 同 feed 只留一份，旧单集上限清理（见 prune939）
        shows = Self.normalize939(shows)
        for name in [UIApplication.didEnterBackgroundNotification,
                     UIApplication.willResignActiveNotification] {
            bgObservers939.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { PodcastStore.shared.flushSave939() }
            })
        }
        if let notice939 {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                MusicToast851.shared.show(notice939, seconds: 6)
            }
        }
    }

    nonisolated static func stamp939() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    /// 939 逐个抢救节目：坏掉的那一个丢、其余全留；id 坏了补新 id
    nonisolated private static func salvageShows939(_ d: Data) -> [PodcastShow] {
        let dec = JSONDecoder()
        guard let obj = try? JSONSerialization.jsonObject(with: d),
              let arr = obj as? [Any] else { return [] }
        return arr.compactMap { item in
            var item = item
            if var dict = item as? [String: Any] {
                if (dict["id"] as? String).flatMap({ UUID(uuidString: $0) }) == nil {
                    dict["id"] = UUID().uuidString
                }
                // 单集坏了不连累节目：逐集抢救
                if let eps = dict["episodes"] as? [Any] {
                    dict["episodes"] = eps.filter { ep in
                        guard let data = try? JSONSerialization.data(withJSONObject: ep) else { return false }
                        return (try? dec.decode(PodcastEpisode.self, from: data)) != nil
                    }
                }
                item = dict
            }
            guard let data = try? JSONSerialization.data(withJSONObject: item) else { return nil }
            return try? dec.decode(PodcastShow.self, from: data)
        }
    }

    nonisolated private static func salvageImports939(_ d: Data) -> [PodcastImportRecord] {
        let dec = JSONDecoder()
        guard let obj = try? JSONSerialization.jsonObject(with: d),
              let arr = obj as? [Any] else { return [] }
        return arr.compactMap { item in
            guard let data = try? JSONSerialization.data(withJSONObject: item) else { return nil }
            return try? dec.decode(PodcastImportRecord.self, from: data)
        }
    }

    /// 941 单集封顶 300，但已下载 / 有收听进度的集不丢（超出的保留集
    /// 排在 300 集之后，总数可略超 300）：939 直接 prefix(300) 会把
    /// 老的已下载集截掉，文件变孤儿、进度对不上集。入参须已按日期新→旧排。
    static func capEpisodes941(_ eps: [PodcastEpisode], showId: UUID) -> [PodcastEpisode] {
        guard eps.count > 300 else { return eps }
        var keep = PodcastDownloads939.shared.downloadedEpisodeIds941(showId: showId)
        let pre = "pod:" + showId.uuidString + ":"
        for id in MusicResume.podcasts.items.keys where id.hasPrefix(pre) {
            keep.insert(String(id.dropFirst(pre.count)))
        }
        guard !keep.isEmpty else { return Array(eps.prefix(300)) }
        var out = Array(eps.prefix(300))
        let head = Set(out.map(\.id))
        out += eps.dropFirst(300).filter { keep.contains($0.id) && !head.contains($0.id) }
        return out
    }

    /// 939 归一 + 旧单集清理：同 id/同 feed 只留第一份；
    /// 每节目单集封顶 300（941 已下载/有进度的集保留，见 capEpisodes941）
    static func normalize939(_ list: [PodcastShow]) -> [PodcastShow] {
        var seenId = Set<UUID>()
        var seenFeed = Set<String>()
        var out: [PodcastShow] = []
        for var s in list {
            let k = feedKey(s.feed)
            if seenId.contains(s.id) || (!k.isEmpty && seenFeed.contains(k)) { continue }
            seenId.insert(s.id)
            if !k.isEmpty { seenFeed.insert(k) }
            if s.episodes.count > 300 {
                s.episodes = capEpisodes941(
                    s.episodes.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) },
                    showId: s.id)
            }
            out.append(s)
        }
        return out
    }

    /// 939 防抖后台写：主线程只拍快照，编码+写盘在后台串行队列；
    /// 写失败明说并留脏，下次改动/进后台重试，绝不假成功
    private func save() {
        if saveBlocked939 {
            saveDirty939 = true
            noteWriteToast939("播客数据文件损坏且备份失败，已暂停写入，原文件未被覆盖")
            return
        }
        saveDirty939 = true
        saveGen941 += 1
        let gen941 = saveGen941
        let snapShows = shows
        let snapImports = imports
        saveWork939?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                // 941 不再入队就清 dirty：写成功（且无更新快照）才清
                PodcastStore.shared.enqueueWrite941(snapShows, snapImports, gen: gen941)
            }
        }
        saveWork939 = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func saveImports() { save() }

    private func enqueueWrite941(_ snapShows: [PodcastShow], _ snapImports: [PodcastImportRecord],
                                 gen: Int, bg: UIBackgroundTaskIdentifier = .invalid) {
        savePending941 += 1
        Self.saveQueue939.async {
            let e1 = Self.writeFile939(snapShows, to: Self.file)
            let e2 = Self.writeFile939(snapImports, to: Self.importsFile)
            Task { @MainActor in
                PodcastStore.shared.noteWriteResult939(e1 ?? e2, gen: gen)
                if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
            }
        }
    }

    /// 939 立即刷盘（进后台/失活/结构变更后调用方也可调）；
    /// 941 已有写在飞也保活等串行队列排空，不丢最后一笔
    func flushSave939() {
        saveWork939?.cancel()
        saveWork939 = nil
        guard !saveBlocked939, saveDirty939 || savePending941 > 0 else { return }
        saveGen941 += 1
        let gen941 = saveGen941
        var bg: UIBackgroundTaskIdentifier = .invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "podcast-save939") {
            UIApplication.shared.endBackgroundTask(bg)
        }
        enqueueWrite941(shows, imports, gen: gen941, bg: bg)
    }

    nonisolated private static func writeFile939<T: Encodable>(_ value: T, to file: URL) -> String? {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let d = try JSONEncoder().encode(value)
            try d.write(to: file, options: .atomic)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func noteWriteResult939(_ err: String?, gen: Int) {
        savePending941 = max(0, savePending941 - 1)
        if let err {
            saveDirty939 = true
            writeFailed939 = true
            saveError939 = err
            noteWriteToast939("播客数据保存失败：\(err)（改动还在，下次会自动重试）")
        } else {
            if gen == saveGen941 { saveDirty939 = false }   // 941 旧代写成功不掩盖更新的未落盘改动
            if writeFailed939 {
                writeFailed939 = false
                MusicToast851.shared.show("播客数据已恢复保存")
            }
            saveError939 = nil
        }
    }

    private func noteWriteToast939(_ text: String) {
        let now = Date()
        if let at = writeToastAt939, now.timeIntervalSince(at) < 30 { return }
        writeToastAt939 = now
        MusicToast851.shared.show(text, seconds: 5)
    }

    func show(_ id: UUID) -> PodcastShow? { shows.first { $0.id == id } }
    func subscribed(_ feed: String) -> UUID? {
        let k = Self.feedKey(feed)
        return shows.first { $0.feed == feed || Self.feedKey($0.feed) == k }?.id
    }

    /// 书架上的（没隐藏的）
    var shelf: [PodcastShow] { shows.filter(\.onShelf) }
    /// 订阅源异常的个数（939 与主页副题同口径只数书架，隐藏另列）
    var failedCount: Int { shelf.filter { $0.failed != nil }.count }
    var hiddenCount939: Int { shows.filter { !$0.onShelf }.count }

    /// 搜索 Apple 播客目录
    nonisolated static func search(_ term: String) async throws -> [PodcastSearchHit] {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [
            .init(name: "media", value: "podcast"), .init(name: "entity", value: "podcast"),
            .init(name: "term", value: term), .init(name: "limit", value: "40"),
            .init(name: "country", value: Locale.current.region?.identifier ?? "CN"),
        ]
        guard let u = c.url else { throw URLError(.badURL) }
        let (d, resp) = try await URLSession.shared.data(from: u)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        struct R: Decodable { var results: [H] }
        struct H: Decodable { var feedUrl: String?; var collectionName: String?; var artistName: String?; var artworkUrl600: String?; var artworkUrl100: String?; var primaryGenreName: String? }
        let r = try JSONDecoder().decode(R.self, from: d)
        return r.results.compactMap { h in
            guard let f = h.feedUrl, !f.isEmpty else { return nil }
            return PodcastSearchHit(feed: f, title: h.collectionName ?? "播客", author: h.artistName ?? "", artwork: h.artworkUrl600 ?? h.artworkUrl100, genre: h.primaryGenreName)
        }
    }

    /// 订阅：下载 RSS，读节目信息和单集；返回节目 id
    @discardableResult
    func subscribe(_ feed: String, artwork: String? = nil, genre: String? = nil, via: String = "RSS") async throws -> UUID {
        let f = feed.trimmed
        guard let u = Self.url(f), u.scheme?.hasPrefix("http") == true else { throw URLError(.badURL) }
        if let id = subscribed(f) { return id }
        var s = try await Self.fetch(f)
        if s.artwork == nil { s.artwork = artwork }
        if s.genre == nil { s.genre = genre }
        if let id = subscribed(f) { return id }
        return add(s, via: via, link: nil)
    }

    /// 1.23.277 把识别好的节目加进来（导入预览「添加到我的播客」/ OPML / 目录搜索），记一条导入记录
    @discardableResult
    func add(_ show: PodcastShow, via: String, link: String?) -> UUID {
        add939(show, via: via, link: link).id
    }

    /// 939 是否真新建（重复导入不再假报成功；opts 由调用方决定是否 apply 到已有节目）
    @discardableResult
    func add939(_ show: PodcastShow, via: String, link: String?) -> (id: UUID, isNew: Bool) {
        if let id = subscribed(show.feed) { return (id, false) }
        var s = show
        s.via = via
        if s.link == nil { s.link = link }
        s.added = Date()
        s.checked = Date()
        s.failed = nil
        shows.insert(s, at: 0)
        restoreProgress939(s)
        save()
        imports.insert(PodcastImportRecord(showId: s.id, title: s.title, artwork: s.artwork, via: via, date: Date()), at: 0)
        if imports.count > 500 { imports = Array(imports.prefix(500)) }
        saveImports()
        return (s.id, true)
    }

    /// 改用户自己的设置（收藏 / 分类 / 备注 / 自动更新 / 书架）
    @discardableResult
    func update(_ id: UUID, _ change: (inout PodcastShow) -> Void) -> Bool {
        guard let i = shows.firstIndex(where: { $0.id == id }) else { return false }
        change(&shows[i])
        save()
        return true
    }

    /// 939 恢复隐藏节目上架
    func unhide939(_ id: UUID) { update(id) { $0.hidden = nil } }

    func toggleFav(_ id: UUID) { update(id) { $0.favorite = $0.isFav ? nil : true } }
    func setAuto(_ id: UUID, _ on: Bool) { update(id) { $0.autoUpdate = on ? nil : false } }

    func refresh(_ id: UUID) async throws {
        // 941 节目不存在 / 同节目正在刷新都抛出来，不静默当成功
        // （939 静默 return，详情页照样弹「已刷新」）
        guard let old = show(id) else { throw PodcastRefreshError941.notFound }
        // 939 同节目并发刷新只跑一份，后完成者不再覆盖先完成者/用户设置
        guard !refreshingIds939.contains(id) else { throw PodcastRefreshError941.alreadyRefreshing }
        refreshingIds939.insert(id)
        defer { refreshingIds939.remove(id) }
        let s: PodcastShow
        do {
            s = try await Self.fetch(old.feed)
        } catch {
            update(id) { $0.checked = Date(); $0.failed = Self.failText(error) }
            throw error
        }
        // 939 合并以此刻最新节目为准（刷新期间改的收藏/分类/备注不回滚）；
        // 节目已被取消订阅则不复活（941 抛 notFound，不报假成功）
        guard let latest = show(id) else { throw PodcastRefreshError941.notFound }
        // 939 截断 feed 防护：新单集骤缩到旧的 1/4 以下且旧集不少时拒绝整表替换
        if latest.episodes.count >= 20, s.episodes.count * 4 < latest.episodes.count {
            update(id) { $0.checked = Date(); $0.failed = "订阅源返回不完整，已保留原单集" }
            throw URLError(.cannotParseResponse)
        }
        merge(s, into: latest)
    }

    private func merge(_ fresh: PodcastShow, into old: PodcastShow) {
        var s = fresh
        s.keepUser(from: old)
        s.checked = Date()
        s.failed = nil
        // A12 刷新与旧列表合并：同一集（同 id 或同地址去掉参数）沿用旧 id，进度不丢；新 feed 里没了的旧集保留
        let oldByURL = Dictionary(old.episodes.map { (Self.stripQuery($0.url), $0.id) }, uniquingKeysWith: { a, _ in a })
        let oldIds = Set(old.episodes.map(\.id))
        for i in s.episodes.indices where !oldIds.contains(s.episodes[i].id) {
            if let oid = oldByURL[Self.stripQuery(s.episodes[i].url)] { s.episodes[i].id = oid }
        }
        let newIds = Set(s.episodes.map(\.id))
        s.episodes += old.episodes.filter { !newIds.contains($0.id) }
        s.episodes.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        s.episodes = Self.capEpisodes941(s.episodes, showId: s.id)   // 941 封顶 300 保留已下载/有进度集
        if let i = shows.firstIndex(where: { $0.id == old.id }) { shows[i] = s; save() }
    }

    /// 1.23.277 订阅源管理「更换 RSS 地址」：读新地址，成功了换掉（收听进度、设置都留着）
    func changeFeed(_ id: UUID, to feed: String) async throws {
        let f = feed.trimmed
        guard let old = show(id), let u = Self.url(f), u.scheme?.hasPrefix("http") == true else { throw PodcastAddError.unrecognized }
        // 939 新地址已是另一个订阅时拒绝，不造重复源
        if let other = subscribed(f), other != id {
            throw PodcastAddError.unrecognized
        }
        // 941 与同节目刷新互斥：并发时后完成者会把 feed 改回去；占用/消失都抛，不静默成功
        guard !refreshingIds939.contains(id) else { throw PodcastRefreshError941.alreadyRefreshing }
        refreshingIds939.insert(id)
        defer { refreshingIds939.remove(id) }
        let fresh = try await Self.fetch(f)
        guard var o = show(id) else { throw PodcastRefreshError941.notFound }
        o.feed = f
        merge(fresh, into: o)
        update(id) { $0.feed = f }
    }

    /// 941 refreshAll 真实计数：ran=false 表示被另一轮刷新占用、根本没跑；
    /// skipped = 同节目正被单独刷新/已不存在，没算成功也没算失败
    typealias RefreshAllResult941 = (ran: Bool, ok: Int, failed: Int, skipped: Int, total: Int)

    /// onlyAuto = 只刷新打开了「自动更新」的
    /// 933 announce933 = 手动刷新：完成明说成功/失败数（原失败只记在单个节目上，主页无字）
    @discardableResult
    func refreshAll(onlyAuto: Bool = false, announce933: Bool = false) async -> RefreshAllResult941 {
        guard !refreshing else {
            if announce933 { MusicToast851.shared.show("正在刷新订阅，稍等一下") }
            return (false, 0, 0, 0, 0)
        }
        let targets = shows.filter { !onlyAuto || $0.auto }
        if targets.isEmpty {
            if announce933 { MusicToast851.shared.show("还没有订阅，不用刷新") }
            return (true, 0, 0, 0, 0)
        }
        refreshing = true
        refreshCancel939 = false
        refreshProgress939 = (0, targets.count)
        var ok941 = 0
        var bad933 = 0
        var skipped941 = 0
        var done939 = 0
        // 939 有限并发 4 路（原串行 N×25 秒），可取消
        // 946 分批 4 路：嵌套函数在 TaskGroup 闭包内丢 MainActor 隔离，
        // 读 refreshCancel939 编译报错；取消检查回到 refreshAll 本体（MainActor）
        let ids939 = targets.map(\.id)
        var start946 = 0
        while start946 < ids939.count {
            if Task.isCancelled || refreshCancel939 { break }
            let batch946 = Array(ids939[start946..<min(start946 + 4, ids939.count)])
            start946 += batch946.count
            let outcomes946 = await withTaskGroup(of: PodRefreshOutcome941.self) { group in
                for rid in batch946 {
                    group.addTask { @MainActor in
                        do { try await PodcastStore.shared.refresh(rid); return .ok }
                        catch is PodcastRefreshError941 { return .skipped }
                        catch { return .failed }
                    }
                }
                var collected946: [PodRefreshOutcome941] = []
                for await outcome in group { collected946.append(outcome) }
                return collected946
            }
            for outcome in outcomes946 {
                switch outcome {
                case .ok: ok941 += 1
                case .failed: bad933 += 1
                case .skipped: skipped941 += 1
                }
                done939 += 1
            }
            refreshProgress939 = (done939, targets.count)
        }
        refreshing = false
        refreshProgress939 = nil
        if announce933 {
            if refreshCancel939 {
                MusicToast851.shared.show("刷新已取消：已完成 \(done939)/\(targets.count) 个", seconds: 4)
            } else if bad933 == 0 && skipped941 == 0 {
                MusicToast851.shared.show("订阅刷新完成，\(targets.count) 个都正常", seconds: 4)
            } else {
                var parts941 = ["\(ok941) 个正常"]
                if bad933 > 0 { parts941.append("\(bad933) 个失败（订阅源管理里看原因）") }
                if skipped941 > 0 { parts941.append("\(skipped941) 个正在刷新/已不存在，未计入") }
                MusicToast851.shared.show("订阅刷新完成：" + parts941.joined(separator: "，"), seconds: 4)
            }
        }
        return (true, ok941, bad933, skipped941, targets.count)
    }

    /// 939 取消刷新全部（已刷完的保留）
    func cancelRefreshAll939() {
        refreshCancel939 = true
        MusicToast851.shared.show("已取消刷新（已刷完的保留）")
    }

    /// 打开播客页时：距上次自动刷新超过 6 小时就刷新一次（只刷新打开了自动更新的）
    func autoRefreshIfDue() {
        let key = "podcast.autoRefresh.at"
        let last = UserDefaults.standard.double(forKey: key)
        let now = Date().timeIntervalSince1970
        // 941 没有打开自动更新的节目就不跑也不记时间（之后打开开关，下次进页立刻能刷）
        guard shows.contains(where: \.auto), now - last > 6 * 3600 else { return }
        Task { @MainActor in
            let r = await refreshAll(onlyAuto: true)
            // 941 被手动刷新占用（ran=false）/ 全失败 / 全跳过都不记时间：
            // 原来靠 failed==nil 猜成功，占用时也记了，下一次自动刷新被挡 6 小时。
            // 至少一个真刷新成功才记；全失败下次打开可重试（939 口径保留）。
            if r.ran && r.ok > 0 {
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: key)
            }
        }
    }

    func unsubscribe(_ id: UUID) {
        // 939 取消正在播的节目：停声清队列，不幽灵播放；
        // 进度按 feed 存一份，重新订阅同 feed 时恢复到新 id
        if let s = show(id) {
            Self.saveProgressByFeed939(s)
            PodcastDownloads939.shared.deleteAll939(showId: id)
        }
        MusicPlayer.shared.stopPodcast939(showId: id)
        shows.removeAll { $0.id == id }
        save()
        flushSave939()
    }

    /// 939 进度按 feed 备份/恢复（取消订阅再重订不丢）
    private static var progressByFeedFile939: URL { dir.appendingPathComponent("progress-by-feed939.json") }
    private static func saveProgressByFeed939(_ s: PodcastShow) {
        var map: [String: [String: Double]] = [:]
        if FileManager.default.fileExists(atPath: progressByFeedFile939.path) {
            if let d = try? Data(contentsOf: progressByFeedFile939),
               let old = try? JSONDecoder().decode([String: [String: Double]].self, from: d) {
                map = old
            } else {
                // 941 进度备份文件损坏：备份原件+逐节目抢救，不把其他
                // 节目的退订进度抹掉（原按空表只写当前节目）
                let backup = dir.appendingPathComponent("progress-by-feed-corrupt-\(stamp939()).json")
                try? FileManager.default.copyItem(at: progressByFeedFile939, to: backup)
                if let d = try? Data(contentsOf: progressByFeedFile939),
                   let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                    for (k, v) in obj {
                        guard let dict = v as? [String: Any] else { continue }
                        map[k] = dict.compactMapValues { ($0 as? NSNumber)?.doubleValue }
                    }
                }
            }
        }
        var eps: [String: Double] = [:]
        for e in s.episodes {
            let tid = trackId(e, s)
            if let pos = MusicResume.podcasts.position(tid) { eps[e.id] = pos }
            else if MusicResume.podcasts.finished(tid) { eps[e.id] = -1 }
        }
        if !eps.isEmpty { map[feedKey(s.feed)] = eps }
        if let d = try? JSONEncoder().encode(map) { try? d.write(to: progressByFeedFile939, options: .atomic) }
    }
    func restoreProgress939(_ s: PodcastShow) {
        guard let d = try? Data(contentsOf: Self.progressByFeedFile939),
              let map = try? JSONDecoder().decode([String: [String: Double]].self, from: d),
              let eps = map[Self.feedKey(s.feed)] else { return }
        for e in s.episodes {
            guard let pos = eps[e.id] else { continue }
            let tid = Self.trackId(e, s)
            if pos < 0 { MusicResume.podcasts.markDone([track(e, show: s)]) }
            else if pos > 0 { MusicResume.podcasts.save(track(e, show: s), pos: pos, dur: e.duration ?? 0) }
            _ = tid
        }
    }

    /// 875 iCloud 同步合并结果整表写入（对齐/保留单集缓存由调用方做好，见 ICSync875A）
    func applySync875(shows newShows: [PodcastShow]) {
        guard newShows != shows else { return }
        // 939 同步删掉正在播的节目同样停声，不幽灵播放
        let newIds = Set(newShows.map(\.id))
        for old in shows where !newIds.contains(old.id) {
            MusicPlayer.shared.stopPodcast939(showId: old.id)
            // 941 同步删节目同样取消在途下载+删已下载，不留孤儿条目/复活落盘
            PodcastDownloads939.shared.deleteAll939(showId: old.id)
        }
        shows = Self.normalize939(newShows)
        save()
    }

    nonisolated static func stripQuery(_ u: String) -> String { u.split(separator: "?", maxSplits: 1).first.map(String.init) ?? u }
    /// 比较两个 RSS 地址：不分 http / https、大小写主机名、末尾斜杠
    nonisolated static func feedKey(_ u: String) -> String {
        var t = u.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for p in ["https://", "http://"] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)) }
        if t.hasPrefix("www.") { t = String(t.dropFirst(4)) }
        // 939 带 token 的私有 feed 靠 query 区分，不再过度归一误判重复；
        // 只去掉末尾斜杠（query 之前的部分）
        if let q = t.firstIndex(of: "?") {
            var head = String(t[..<q])
            while head.hasSuffix("/") { head = String(head.dropLast()) }
            return head + String(t[q...])
        }
        while t.hasSuffix("/") { t = String(t.dropLast()) }
        return t
    }
    /// A12 带中文 / 空格的地址先百分号编码
    nonisolated static func url(_ s: String) -> URL? {
        URL(string: s) ?? s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(CharacterSet(charactersIn: "#%"))).flatMap { URL(string: $0) }
    }

    nonisolated static func fetch(_ feed: String) async throws -> PodcastShow {
        guard let u = url(feed) else { throw URLError(.badURL) }
        let d = try await download(u)
        // 939 合法新节目 0 集也允许订阅（有标题即可），不再报读不出
        if let s = RSSParser().parse(d, feed: feed), !s.episodes.isEmpty || !s.title.isEmpty { return s }
        // 1.23.277 贴的是节目官网：找页面里的 <link rel="alternate" type="application/rss+xml">，再读一次
        if let alt = alternateFeed(d, base: u), alt.absoluteString != u.absoluteString {
            let d2 = try await download(alt)
            if let s = RSSParser().parse(d2, feed: alt.absoluteString), !s.episodes.isEmpty || !s.title.isEmpty { return s }
        }
        throw URLError(.cannotParseResponse)
    }

    nonisolated private static func download(_ u: URL) async throws -> Data {
        var req = URLRequest(url: u, timeoutInterval: 25)
        req.setValue("HarkPlayer/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        let (d, resp) = try await URLSession.shared.data(for: req)
        // 939 验 HTTP 状态：404/500 的旧缓存页不再当刷新成功
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return d
    }

    nonisolated private static func alternateFeed(_ d: Data, base: URL) -> URL? {
        guard let html = String(data: d.prefix(400_000), encoding: .utf8) ?? String(data: d.prefix(400_000), encoding: .isoLatin1) else { return nil }
        guard html.range(of: "<html", options: .caseInsensitive) != nil else { return nil }
        let pattern = "<link[^>]+type=[\"']application/(rss|atom)\\+xml[\"'][^>]*>"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = html as NSString
        guard let m = re.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let tag = ns.substring(with: m.range)
        guard let hre = try? NSRegularExpression(pattern: "href=[\"']([^\"']+)[\"']", options: [.caseInsensitive]) else { return nil }
        let tns = tag as NSString
        guard let hm = hre.firstMatch(in: tag, range: NSRange(location: 0, length: tns.length)), hm.numberOfRanges > 1 else { return nil }
        let href = tns.substring(with: hm.range(at: 1)).replacingOccurrences(of: "&amp;", with: "&")
        return URL(string: href, relativeTo: base)?.absoluteURL
    }

    // MARK: 1.23.277 链接识别

    /// 不认得的平台：主机名片段 → 平台名（这些都拿不到公开 RSS，只能提示改用 RSS 地址）
    nonisolated static let unsupportedHosts: [(String, String)] = [
        ("xiaoyuzhoufm.com", "小宇宙"), ("xyzfm.link", "小宇宙"), ("spotify.com", "Spotify"), ("spotify.link", "Spotify"),
        ("ximalaya.com", "喜马拉雅"), ("music.163.com", "网易云音乐"), ("163cn.tv", "网易云音乐"), ("qtfm.cn", "蜻蜓 FM"),
        ("lizhi.fm", "荔枝"), ("youtube.com", "YouTube"), ("youtu.be", "YouTube"), ("bilibili.com", "哔哩哔哩"),
        ("b23.tv", "哔哩哔哩"), ("music.youtube.com", "YouTube Music"), ("castbox.fm", "Castbox"), ("pca.st", "Pocket Casts"),
    ]

    nonisolated static func classify(_ raw: String) -> PodcastLinkKind {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return .empty }
        let low = s.lowercased()
        if low.contains("podcasts.apple.com") || low.contains("itunes.apple.com") {
            return .apple(appleId(s))
        }
        for (h, name) in unsupportedHosts where low.contains(h) { return .unsupported(name) }
        guard !s.contains(" "), let u = url(normalized(s)), let host = u.host, host.contains(".") else { return .invalid }
        guard u.scheme == "http" || u.scheme == "https" else { return .invalid }
        return .rss
    }

    /// 没写 http 的补上 https://
    nonisolated static func normalized(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = s.lowercased()
        if low.hasPrefix("http://") || low.hasPrefix("https://") { return s }
        if low.hasPrefix("feed://") { return "https://" + String(s.dropFirst(7)) }
        return "https://" + s
    }

    nonisolated static func appleId(_ s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "id(\\d{5,})") else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    /// 已经在书架上的（按原始链接 / Apple id / RSS 地址）
    func existing(forLink raw: String) -> PodcastShow? {
        let k = Self.classify(raw)
        switch k {
        case .apple(let aid):
            if let aid, let s = shows.first(where: { $0.appleId == aid }) { return s }
            let key = Self.feedKey(raw)
            return shows.first { $0.link.map(Self.feedKey) == key }
        case .rss:
            let key = Self.feedKey(Self.normalized(raw))
            return shows.first { Self.feedKey($0.feed) == key || $0.link.map(Self.feedKey) == key }
        default:
            return nil
        }
    }

    /// 识别：Apple 链接先查公开的 iTunes lookup 拿 RSS 地址；然后读 RSS。不保存。
    nonisolated static func recognize(_ raw: String) async throws -> PodcastShow {
        let kind = classify(raw)
        switch kind {
        case .empty, .invalid: throw PodcastAddError.unrecognized
        case .unsupported(let n): throw PodcastAddError.unsupported(n)
        case .apple(let aid):
            guard let aid else { throw PodcastAddError.unrecognized }
            let hit: PodcastSearchHit
            do { hit = try await lookup(aid) } catch { throw mapError(error) }
            var s: PodcastShow
            do { s = try await fetch(hit.feed) } catch { throw mapError(error) }
            if s.artwork == nil { s.artwork = hit.artwork }
            if s.genre == nil { s.genre = hit.genre }
            if s.author.isEmpty { s.author = hit.author }
            s.appleId = aid
            s.link = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            s.via = "Apple Podcasts"
            return s
        case .rss:
            var s: PodcastShow
            do { s = try await fetch(normalized(raw)) } catch { throw mapError(error) }
            s.via = "RSS"
            return s
        }
    }

    /// iTunes lookup（公开接口，不用登录）
    nonisolated static func lookup(_ id: String) async throws -> PodcastSearchHit {
        guard let u = URL(string: "https://itunes.apple.com/lookup?id=\(id)&entity=podcast") else { throw PodcastAddError.unrecognized }
        let d = try await download(u)
        struct R: Decodable { var results: [H] }
        struct H: Decodable { var feedUrl: String?; var collectionName: String?; var artistName: String?; var artworkUrl600: String?; var artworkUrl100: String?; var primaryGenreName: String? }
        let r = try JSONDecoder().decode(R.self, from: d)
        guard let h = r.results.first(where: { $0.feedUrl?.isEmpty == false }), let f = h.feedUrl else { throw PodcastAddError.unrecognized }
        return PodcastSearchHit(feed: f, title: h.collectionName ?? "播客", author: h.artistName ?? "", artwork: h.artworkUrl600 ?? h.artworkUrl100, genre: h.primaryGenreName)
    }

    nonisolated static func mapError(_ e: Error) -> PodcastAddError {
        if let p = e as? PodcastAddError { return p }
        if let u = e as? URLError {
            switch u.code {
            case .notConnectedToInternet, .timedOut, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
                 .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed, .secureConnectionFailed:
                return .network
            default:
                return .unrecognized
            }
        }
        return .unrecognized
    }

    nonisolated static func failText(_ e: Error) -> String {
        // 941 刷新没真跑的原因明说，不冒充读不出单集
        if let r = e as? PodcastRefreshError941 {
            switch r {
            case .notFound: return "节目已不存在"
            case .alreadyRefreshing: return "正在刷新这个节目"
            }
        }
        switch mapError(e) {
        case .network: return "网络错误"
        case .unsupported: return "暂不支持"
        case .unrecognized: return "读不出单集"
        }
    }

    // MARK: 播放

    func track(_ e: PodcastEpisode, show: PodcastShow) -> MusicTrack {
        let u = Self.url(e.url)
        let ext = u?.pathExtension.isEmpty == false ? u!.pathExtension : "mp3"
        let name = e.title.replacingOccurrences(of: "/", with: " ") + "." + ext
        // 939 已下载的单集走本机文件，离线可播；RemoteFile.id 仍用原地址保身份
        let local939 = PodcastDownloads939.shared.localURL939(showId: show.id, episodeId: e.id)
        let f = RemoteFile(id: e.url, name: name, path: local939?.path ?? e.url, isDir: false)
        return MusicTrack(id: Self.trackId(e, show), sourceId: Self.sid, folderId: show.id, file: f,
                          title: e.title, artist: show.author.isEmpty ? show.title : show.author, album: show.title,
                          track: nil, disc: nil, duration: e.duration, cover: e.image ?? show.artwork)
    }

    nonisolated static func trackId(_ e: PodcastEpisode, _ show: PodcastShow) -> String { "pod:" + show.id.uuidString + ":" + e.id }

    func tracks(_ show: PodcastShow) -> [MusicTrack] { show.episodes.map { track($0, show: show) } }

    /// 播放器里的这一轨是哪个节目的哪一集
    func episode(for t: MusicTrack?) -> (show: PodcastShow, episode: PodcastEpisode)? {
        guard let t, Self.isPodcast(t), let s = show(t.folderId) else { return nil }
        let pre = "pod:" + s.id.uuidString + ":"
        guard let e = s.episodes.first(where: { pre + $0.id == t.id }) else { return nil }
        return (s, e)
    }

    /// 所有节目的最新单集（新的在前）
    struct Latest: Identifiable { var show: PodcastShow; var episode: PodcastEpisode; var id: String { show.id.uuidString + episode.id } }
    func latest(_ n: Int) -> [Latest] {
        Array(shelf.flatMap { s in s.episodes.prefix(20).map { Latest(show: s, episode: $0) } }   // 939 日更节目不漏
            .sorted { ($0.episode.date ?? .distantPast) > ($1.episode.date ?? .distantPast) }
            .prefix(n))
    }

    /// 本周（7 天内）新出的期数
    func weekCount() -> Int {
        let since = Date().addingTimeInterval(-7 * 86400)
        let now939 = Date()
        return shelf.reduce(0) { n, s in n + s.episodes.filter { let d = $0.date ?? .distantPast; return d >= since && d <= now939 }.count }
    }

    /// 最近收听（有进度、没听完的，最近听的在前）
    func recentListening(_ n: Int) -> [Latest] {
        let r = MusicResume.podcasts
        let ids = r.items.filter { $0.value.dur <= 0 || $0.value.dur - $0.value.pos >= 20 }
            .sorted { $0.value.at > $1.value.at }.map(\.key)
        var out: [Latest] = []
        for id in ids {
            let parts = id.split(separator: ":", maxSplits: 2).map(String.init)
            guard parts.count == 3, let sid = UUID(uuidString: parts[1]), let s = show(sid), s.onShelf,
                  let e = s.episodes.first(where: { $0.id == parts[2] }) else { continue }
            out.append(Latest(show: s, episode: e))
            if out.count >= n { break }
        }
        return out
    }

    // MARK: 1.23.277 OPML

    struct OPMLItem: Identifiable, Hashable {
        var id: String { feed }
        var title: String
        var feed: String
    }

    nonisolated static func parseOPML(_ text: String) -> [OPMLItem] {
        parseOPML939(text).items
    }

    /// 939 OPML 解析结果带完整性：截断/损坏明说，只读到几条；无 RSS 地址条目计数
    nonisolated static func parseOPML939(_ text: String) -> (items: [OPMLItem], incomplete: Bool, skippedNoFeed: Int) {
        guard let d = text.data(using: .utf8) else { return ([], true, 0) }
        let p = OPMLParser()
        return p.parse939(d)
    }

    func exportOPML() -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var lines: [String] = ["<?xml version=\"1.0\" encoding=\"UTF-8\"?>", "<opml version=\"2.0\">",
                               "  <head><title>拾音 · 我的订阅</title></head>", "  <body>"]
        for s in shelf {   // 939 导出与文案一致只含书架，隐藏不混入
            lines.append("    <outline type=\"rss\" text=\"\(esc(s.title))\" title=\"\(esc(s.title))\" xmlUrl=\"\(esc(s.feed))\" />")
        }
        lines += ["  </body>", "</opml>"]
        return lines.joined(separator: "\n")
    }

    /// 更新频率（按最近几期的间隔估算）
    nonisolated static func cadence(_ s: PodcastShow) -> String {
        let ds: [Date] = s.episodes.prefix(12).compactMap(\.date)
        guard ds.count >= 3 else { return "不定期更新" }
        var gaps: [Double] = []
        for i in 0..<(ds.count - 1) { gaps.append(abs(ds[i].timeIntervalSince(ds[i + 1])) / 86400) }
        gaps.sort()
        let mid: Double = gaps[gaps.count / 2]
        if mid <= 1.5 { return "每日更新" }
        if mid <= 8 {
            var counts: [Int: Int] = [:]
            let cal = Calendar.current
            for d in ds { counts[cal.component(.weekday, from: d), default: 0] += 1 }
            let names = ["", "日", "一", "二", "三", "四", "五", "六"]
            if let top = counts.max(by: { $0.value < $1.value }), top.value * 2 >= ds.count, mid >= 5 {
                return "每周" + names[top.key] + "更新"
            }
            return "每周更新"
        }
        if mid <= 16 { return "双周更新" }
        if mid <= 35 { return "每月更新" }
        return "不定期更新"
    }

    /// 单集平均时长（分钟）
    nonisolated static func avgMinutes(_ s: PodcastShow) -> Int? {
        let ds: [Double] = s.episodes.prefix(20).compactMap(\.duration)
        guard !ds.isEmpty else { return nil }
        return max(1, Int((ds.reduce(0, +) / Double(ds.count) / 60).rounded()))
    }
}

/// 导出 OPML（分享面板）
struct PodcastOPMLFile: Transferable {
    var text: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .xml) { f in
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("拾音订阅.opml")
            try Data(f.text.utf8).write(to: u, options: .atomic)
            return SentTransferredFile(u)
        }
    }
}

private final class OPMLParser: NSObject, XMLParserDelegate {
    private var items: [PodcastStore.OPMLItem] = []
    private var seen = Set<String>()
    private var skipped939 = 0

    func parse(_ d: Data) -> [PodcastStore.OPMLItem] { parse939(d).items }

    func parse939(_ d: Data) -> (items: [PodcastStore.OPMLItem], incomplete: Bool, skippedNoFeed: Int) {
        let p = XMLParser(data: d)
        p.delegate = self
        let ok = p.parse()
        return (items, !ok, skipped939)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        guard name.lowercased() == "outline" else { return }
        let feed = a["xmlUrl"] ?? a["xmlurl"] ?? a["url"] ?? ""
        if feed.isEmpty {
            // 939 只有 htmlUrl 的条目计数明说，不静默消失（文件夹 outline 无地址不算）
            if a["htmlUrl"] != nil || a["htmlurl"] != nil { skipped939 += 1 }
            return
        }
        guard seen.insert(PodcastStore.feedKey(feed)).inserted else { return }
        let title = a["title"] ?? a["text"] ?? feed
        items.append(PodcastStore.OPMLItem(title: title.isEmpty ? feed : title, feed: feed))
    }
}

// MARK: RSS 解析（RSS 2.0 + iTunes 扩展）

private final class RSSParser: NSObject, XMLParserDelegate {
    private var show = PodcastShow(feed: "", title: "", author: "")
    private var inItem = false
    private var inImage = false
    private var text = ""
    private var ep: [String: String] = [:]
    private var epImage: String?
    private var episodes: [PodcastEpisode] = []
    private var seen = Set<String>()

    func parse(_ d: Data, feed: String) -> PodcastShow? {
        show.feed = feed
        let p = XMLParser(data: d)
        p.delegate = self
        p.shouldProcessNamespaces = false
        guard p.parse() || !episodes.isEmpty else { return nil }
        guard !show.title.isEmpty || !episodes.isEmpty else { return nil }
        if show.title.isEmpty { show.title = URL(string: feed)?.host ?? "播客" }
        // 新的在前，最多留 300 集
        show.episodes = Array(episodes.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }.prefix(300))
        show.updated = Date()
        return show
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        let n = name.lowercased()
        text = ""
        switch n {
        case "item", "entry": inItem = true; ep = [:]; epImage = nil
        case "image" where !inItem: inImage = true
        case "itunes:category" where !inItem:                                         // 1.23.277 节目类别（取第一个）
            if show.genre == nil, let t = a["text"], !t.isEmpty { show.genre = t }
        case "itunes:image":
            if let h = a["href"], !h.isEmpty { if inItem { epImage = h } else { show.artwork = h } }
        case "enclosure":
            if inItem, let u = a["url"], !u.isEmpty {
                let t = (a["type"] ?? "").lowercased()
                if ep["enclosure"] == nil || t.hasPrefix("audio") { ep["enclosure"] = u }
            }
        case "link" where inItem && (a["rel"] ?? "").lowercased() == "enclosure":     // A12 Atom
            if let u = a["href"], !u.isEmpty {
                let t = (a["type"] ?? "").lowercased()
                if ep["enclosure"] == nil || t.hasPrefix("audio") { ep["enclosure"] = u }
            }
        case "media:content" where inItem:                                              // A12 Media RSS
            if let u = a["url"], !u.isEmpty {
                let t = (a["type"] ?? "").lowercased(), m = (a["medium"] ?? "").lowercased()
                if ep["enclosure"] == nil, t.hasPrefix("audio") || m == "audio" || t.isEmpty && m.isEmpty { ep["enclosure"] = u }
            }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
    func parser(_ parser: XMLParser, foundCDATA d: Data) { text += String(decoding: d, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let n = name.lowercased()
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if inItem {
            switch n {
            case "item", "entry":
                inItem = false
                if let u = ep["enclosure"] {
                    let title = ep["title"].flatMap { $0.isEmpty ? nil : $0 } ?? "单集"
                    // A12 没有 GUID：用去掉参数的地址当 id（签名参数每次刷新都变）
                    var id = ep["guid"].flatMap { $0.isEmpty ? nil : $0 } ?? PodcastStore.stripQuery(u)
                    if seen.contains(id) { id = u }
                    guard seen.insert(id).inserted else { break }
                    episodes.append(PodcastEpisode(id: id, title: title, url: u, date: Self.date(ep["pubdate"]),
                                                   duration: Self.duration(ep["itunes:duration"]),
                                                   summary: Self.plain(ep["itunes:summary"] ?? ep["description"]), image: epImage,
                                                   number: ep["itunes:episode"].flatMap { Int($0) }))
                }
            case "id": if ep["guid"] == nil { ep["guid"] = v }                     // A12 Atom
            case "published", "updated": if ep["pubdate"] == nil { ep["pubdate"] = v }
            case "summary", "content": if ep["description"] == nil { ep["description"] = v }
            case "title", "guid", "pubdate", "itunes:duration", "description", "itunes:summary", "itunes:episode":
                if ep[n] == nil || n == "title" && ep[n]?.isEmpty == true { ep[n] = v }
            default: break
            }
        } else if inImage {
            if n == "url", show.artwork == nil, !v.isEmpty { show.artwork = v }
            if n == "image" { inImage = false }
        } else {
            switch n {
            case "title": if show.title.isEmpty { show.title = v }
            case "itunes:author": if show.author.isEmpty { show.author = v }
            case "link": if show.website == nil, v.hasPrefix("http") { show.website = v }
            case "description", "itunes:summary": if show.summary == nil, !v.isEmpty { show.summary = Self.plain(v) }
            default: break
            }
        }
        text = ""
    }

    private static let fmts: [DateFormatter] = ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss Z",
                                                 "EEE, dd MMM yyyy HH:mm Z", "EEE, d MMM yyyy HH:mm Z", "d MMM yyyy HH:mm:ss Z",
                                                 "EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, d MMM yyyy HH:mm:ss zzz", "yyyy-MM-dd'T'HH:mm:ssZ",
                                                 "yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd'T'HH:mm:ss.SSSSSSZ", "yyyy-MM-dd"].map {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = $0; return f
    }
    static func date(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        for f in fmts { if let d = f.date(from: s) { return d } }
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        return nil
    }
    static func duration(_ s: String?) -> Double? {
        guard let s, !s.isEmpty else { return nil }
        let parts = s.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty else { return nil }
        let v = parts.reduce(0) { $0 * 60 + $1 }
        return v > 0 ? v : nil
    }
    static func plain(_ s: String?) -> String? {
        guard var t = s, !t.isEmpty else { return nil }
        t = t.replacingOccurrences(of: "<br ?/?>|</p>", with: "\n", options: .regularExpression)
        t = t.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (a, b) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : String(t.prefix(600))
    }
}


// MARK: - 939 播客下载离线（真做：入口在单集行长按/播放页，进度、取消、删除、离线播）

@MainActor
final class PodcastDownloads939: ObservableObject {
    static let shared = PodcastDownloads939()
    enum State939: Equatable {
        case downloading(Double)   // 0...1，-1 = 不定进度
        case done(Int64)
        case failed(String)
    }
    private struct Entry939: Codable {
        var showId: UUID
        var episodeId: String
        var fileName: String
        var bytes: Int64
        var date: Date
    }
    @Published private(set) var states939: [String: State939] = [:]
    private var entries939: [String: Entry939] = [:]
    /// 941 在途下载：key → (代次, 后台 downloadTask)。代次每次下载/取消/删除递增，
    /// 旧任务的完成回调凭代次被丢弃，不清新任务状态（939 逐字节 MainActor 循环 +
    /// 取消后立刻重试时旧 catch 会把新状态清掉、part 同名互相删）。
    private var tasks939: [String: (gen: Int, task: URLSessionDownloadTask)] = [:]
    private var generations941: [String: Int] = [:]
    private var progressMark941: [String: (at: Date, frac: Double)] = [:]
    private var session941: URLSession?
    private var delegate941: PodDownloadDelegate941?
    /// 941 索引串行写队列 + 代次：快照按代次有序落盘，旧快照永不覆盖新快照
    /// （939 DispatchQueue.global 并发写，后发的旧表可能盖掉新表）
    private let indexQueue941 = DispatchQueue(label: "podcast.downloads.index941", qos: .utility)
    private var indexSeq941 = 0
    private let indexSeqBox941 = PodIndexSeqBox941()
    nonisolated static var dir939: URL { PodcastStore.dir.appendingPathComponent("Downloads939", isDirectory: true) }
    private static var indexFile939: URL { PodcastStore.dir.appendingPathComponent("downloads939.json") }

    /// 941 索引损坏且备份失败：暂停写索引，绝不覆盖原件
    private var indexBlocked941 = false

    private init() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.dir939, withIntermediateDirectories: true)
        // 941 索引是否完整读出：只有完整读出才许做孤儿清理。939 索引一损坏
        // entries 为空，紧接着的孤儿清理把已下载单集全删光，与注释正相反。
        var indexIntact941 = false
        var notice941: String?
        if fm.fileExists(atPath: Self.indexFile939.path) {
            if let d = try? Data(contentsOf: Self.indexFile939),
               let list = try? JSONDecoder().decode([Entry939].self, from: d) {
                indexIntact941 = true
                for e in list {
                    let u = Self.dir939.appendingPathComponent(e.fileName)
                    if fm.fileExists(atPath: u.path) {
                        entries939[key939(e.showId, e.episodeId)] = e
                        states939[key939(e.showId, e.episodeId)] = .done(e.bytes)
                    }
                }
            } else {
                // 941 索引损坏：备份原件 + 逐条抢救能解的条目；备份失败暂停写索引。
                // 已下载文件一律不清（见下方清理门控）。
                let backup = PodcastStore.dir.appendingPathComponent("downloads-corrupt-\(PodcastStore.stamp939()).json")
                do { try fm.copyItem(at: Self.indexFile939, to: backup) }
                catch { indexBlocked941 = true }
                if let d = try? Data(contentsOf: Self.indexFile939),
                   let arr = (try? JSONSerialization.jsonObject(with: d)) as? [Any] {
                    for item in arr {
                        guard let one = try? JSONSerialization.data(withJSONObject: item),
                              let e = try? JSONDecoder().decode(Entry939.self, from: one),
                              URL(fileURLWithPath: e.fileName).lastPathComponent == e.fileName,
                              fm.fileExists(atPath: Self.dir939.appendingPathComponent(e.fileName).path)
                        else { continue }
                        entries939[key939(e.showId, e.episodeId)] = e
                        states939[key939(e.showId, e.episodeId)] = .done(e.bytes)
                    }
                }
                notice941 = indexBlocked941
                    ? "播客下载索引损坏且备份失败，已暂停写入；已下载文件未删除，抢救回 \(entries939.count) 集"
                    : "播客下载索引损坏，已备份原文件；已下载文件未删除，抢救回 \(entries939.count) 集"
            }
        }
        // 清理不在索引里的孤儿文件与 .part 半成品；941 索引没完整读出
        // （损坏/缺失但目录有文件）时未知完整文件移入隔离子目录保留：
        // 只留在原地的话，写回残表索引后下次启动索引「完整」，
        // 孤儿清理照样把未抢救的集删掉（延迟删除链）。隔离后清理
        // 扫不到，用户可在文件里找回，App 不自动删。
        let keep = Set(entries939.values.map(\.fileName))
        if let files = try? fm.contentsOfDirectory(atPath: Self.dir939.path) {
            var quarantined941 = 0
            for f in files where !keep.contains(f) && f != "Quarantine941" {
                if indexIntact941 || f.hasSuffix(".part") {
                    try? fm.removeItem(at: Self.dir939.appendingPathComponent(f))
                } else {
                    let qdir = Self.dir939.appendingPathComponent("Quarantine941", isDirectory: true)
                    try? fm.createDirectory(at: qdir, withIntermediateDirectories: true)
                    var dest = qdir.appendingPathComponent(f)
                    if fm.fileExists(atPath: dest.path) {
                        dest = qdir.appendingPathComponent("\(PodcastStore.stamp939())-\(f)")
                    }
                    if (try? fm.moveItem(at: Self.dir939.appendingPathComponent(f), to: dest)) != nil {
                        quarantined941 += 1
                    }
                }
            }
            if quarantined941 > 0 {
                notice941 = (notice941 ?? "播客下载索引缺失") + "；\(quarantined941) 个未知下载文件已隔离保留，未删除"
            }
        }
        if let notice941 {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                MusicToast851.shared.show(notice941, seconds: 6)
            }
        }
        // 941 建后台 session：上次杀进程时还在下的任务由系统接着下，
        // 这里认领回 tasks939/状态，完成回调凭 taskDescription 里的信息落盘
        let session = session941Make()
        session.getAllTasks { tasks in
            let found: [(PodDownloadInfo941, URLSessionDownloadTask)] = tasks.compactMap { t in
                guard let dt = t as? URLSessionDownloadTask,
                      t.state == .running || t.state == .suspended,
                      let d = t.taskDescription?.data(using: .utf8),
                      let info = try? JSONDecoder().decode(PodDownloadInfo941.self, from: d)
                else { return nil }
                return (info, dt)
            }
            guard !found.isEmpty else { return }
            Task { @MainActor in PodcastDownloads939.shared.adopt941(found) }
        }
    }

    /// 941 后台下载 session（单例一份，同 identifier 不重复建）。
    /// sessionSendsLaunchEvents=false：没接 AppDelegate 后台唤醒，
    /// 杀进程后完成事件在下次打开 App 时补送，不假装能唤醒。
    private func session941Make() -> URLSession {
        if let session941 { return session941 }
        let d = PodDownloadDelegate941()
        delegate941 = d
        let cfg = URLSessionConfiguration.background(withIdentifier: "hark.podcast.downloads941")
        cfg.sessionSendsLaunchEvents = false
        cfg.isDiscretionary = false
        cfg.timeoutIntervalForRequest = 60
        let s = URLSession(configuration: cfg, delegate: d, delegateQueue: nil)
        session941 = s
        return s
    }

    /// 941 认领杀进程前留下的在途任务；节目已不存在的直接取消不落盘
    fileprivate func adopt941(_ found: [(PodDownloadInfo941, URLSessionDownloadTask)]) {
        for (info, task) in found {
            if let cur = generations941[info.key], cur != info.gen { continue }
            guard PodcastStore.shared.show(info.showId) != nil else { task.cancel(); continue }
            generations941[info.key] = info.gen
            if tasks939[info.key] == nil { tasks939[info.key] = (info.gen, task) }
            if entries939[info.key] == nil, states939[info.key] == nil {
                states939[info.key] = .downloading(-1)
            }
        }
    }

    /// 941 已下载集 id（封顶 300 保留用）
    func downloadedEpisodeIds941(showId: UUID) -> Set<String> {
        Set(entries939.values.filter { $0.showId == showId }.map(\.episodeId))
    }

    func key939(_ showId: UUID, _ episodeId: String) -> String { showId.uuidString + "|" + episodeId }
    func state939(showId: UUID, episodeId: String) -> State939? { states939[key939(showId, episodeId)] }

    func localURL939(showId: UUID, episodeId: String) -> URL? {
        guard let e = entries939[key939(showId, episodeId)] else { return nil }
        let u = Self.dir939.appendingPathComponent(e.fileName)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    var totalBytes939: Int64 { entries939.values.reduce(0) { $0 + $1.bytes } }
    var count939: Int { entries939.count }

    func download939(show: PodcastShow, episode: PodcastEpisode) {
        let k = key939(show.id, episode.id)
        if case .downloading = states939[k] { return }
        if tasks939[k] != nil { return }
        if localURL939(showId: show.id, episodeId: episode.id) != nil { return }
        guard let u = PodcastStore.url(episode.url), u.scheme?.hasPrefix("http") == true else {
            states939[k] = .failed("单集地址无效")
            MusicToast851.shared.show("下载失败：单集地址无效")
            return
        }
        // 941 文件名 = 节目 id + episode.id 完整 SHA256：939 只取清洗后前 80 字符，
        // 长 GUID/同前缀集会撞名互相覆盖。旧已下载文件靠索引里的旧名照常播。
        let hash941 = SHA256.hash(data: Data(episode.id.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let rawExt = u.pathExtension.lowercased().filter { $0.isLetter || $0.isNumber }
        let ext = rawExt.isEmpty ? "mp3" : String(rawExt.prefix(10))
        let fileName = show.id.uuidString + "-" + hash941 + "." + ext
        let gen = (generations941[k] ?? 0) + 1
        let info = PodDownloadInfo941(key: k, gen: gen, showId: show.id,
                                      episodeId: episode.id, fileName: fileName, title: episode.title)
        guard let desc = (try? JSONEncoder().encode(info)).flatMap({ String(data: $0, encoding: .utf8) }) else {
            states939[k] = .failed("下载任务创建失败")
            MusicToast851.shared.show("下载失败：任务创建失败")
            return
        }
        generations941[k] = gen
        states939[k] = .downloading(-1)
        progressMark941[k] = nil
        var req = URLRequest(url: u, timeoutInterval: 60)
        req.setValue("HarkPlayer/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        // 941 后台 URLSessionDownloadTask：系统分块写盘，不再 MainActor 逐字节迭代；
        // App 退后台下载继续，进度回调节流后才刷界面（见 noteProgress941）
        let task = session941Make().downloadTask(with: req)
        task.taskDescription = desc
        tasks939[k] = (gen, task)
        task.resume()
    }

    /// 941 进度节流：最多约 0.3 秒刷一次（变化够大才提前），旧代次进度直接丢
    fileprivate func noteProgress941(_ info: PodDownloadInfo941, frac: Double) {
        let k = info.key
        if let cur = generations941[k], cur != info.gen { return }
        if generations941[k] == nil { generations941[k] = info.gen }   // 杀进程后补送
        guard case .downloading = states939[k] else {
            if entries939[k] == nil { states939[k] = .downloading(frac) }
            return
        }
        if frac >= 0, frac < 1, let mark = progressMark941[k],
           Date().timeIntervalSince(mark.at) < 0.3, abs(frac - mark.frac) < 0.02 {
            return
        }
        progressMark941[k] = (Date(), frac)
        states939[k] = .downloading(frac)
    }

    /// 941 下载完成/失败统一入口：先验代次（旧任务不清新状态），
    /// 成功再验节目仍存在（deleteAll/取消订阅/同步删节目后不落盘复活）
    fileprivate func finish941(_ info: PodDownloadInfo941,
                               _ result: Result<(part: URL, bytes: Int64), Error>) {
        let k = info.key
        if let cur = generations941[k], cur != info.gen {
            if case .success(let v) = result { try? FileManager.default.removeItem(at: v.part) }
            return
        }
        generations941[k] = info.gen
        if tasks939[k]?.gen == info.gen { tasks939[k] = nil }
        progressMark941[k] = nil
        switch result {
        case .success(let v):
            guard PodcastStore.shared.show(info.showId) != nil else {
                try? FileManager.default.removeItem(at: v.part)
                states939[k] = nil
                return
            }
            let dest = Self.dir939.appendingPathComponent(info.fileName)
            do {
                if let old = entries939[k], old.fileName != info.fileName {
                    try? FileManager.default.removeItem(at: Self.dir939.appendingPathComponent(old.fileName))
                }
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: v.part, to: dest)
            } catch {
                try? FileManager.default.removeItem(at: v.part)
                states939[k] = .failed("保存下载文件失败")
                MusicToast851.shared.show("下载失败：保存文件失败（长按单集可重试）", seconds: 4)
                return
            }
            entries939[k] = Entry939(showId: info.showId, episodeId: info.episodeId,
                                     fileName: info.fileName, bytes: v.bytes, date: Date())
            states939[k] = .done(v.bytes)
            saveIndex939()
            MusicToast851.shared.show("已下载「\(info.title)」，可离线收听")
        case .failure(let error):
            if (error as? URLError)?.code == .cancelled {
                // 用户取消已在 cancel939 清状态+提示；这里只处理系统取消
                if case .downloading = states939[k] {
                    states939[k] = nil
                    MusicToast851.shared.show("下载已取消")
                }
            } else {
                let msg = PodcastStore.mapError(error) == .network ? "网络错误" : error.localizedDescription
                states939[k] = .failed(msg)
                MusicToast851.shared.show("下载失败：\(msg)（长按单集可重试）", seconds: 4)
            }
        }
    }

    /// 941 取消在途任务并递增代次作废其完成回调；返回是否真有在途任务
    @discardableResult
    private func cancelInFlight941(_ k: String) -> Bool {
        if let t = tasks939.removeValue(forKey: k) {
            generations941[k] = t.gen + 1
            progressMark941[k] = nil
            t.task.cancel()
            return true
        }
        if case .downloading = states939[k] {
            // 状态在下但任务没认领回来（杀进程补送间隙）：递增代次，
            // 之后补送的完成回调凭代次丢弃
            generations941[k] = (generations941[k] ?? 0) + 1
            progressMark941[k] = nil
            return true
        }
        return false
    }

    func cancel939(showId: UUID, episodeId: String) {
        let k = key939(showId, episodeId)
        guard cancelInFlight941(k) else { return }
        states939[k] = nil
        MusicToast851.shared.show("已取消下载")
    }

    func delete939(showId: UUID, episodeId: String) {
        let k = key939(showId, episodeId)
        cancelInFlight941(k)
        if let e = entries939.removeValue(forKey: k) {
            try? FileManager.default.removeItem(at: Self.dir939.appendingPathComponent(e.fileName))
        }
        states939[k] = nil
        saveIndex939()
    }

    /// 941 删整节目下载：已下载 + 在途任务一起取消作废（939 只删已完成条目，
    /// 在途的下完照样落盘，取消订阅后文件和索引又复活），索引只写一次
    func deleteAll939(showId: UUID) {
        let pre = showId.uuidString + "|"
        var keys = Set(entries939.filter { $0.value.showId == showId }.map(\.key))
        keys.formUnion(tasks939.keys.filter { $0.hasPrefix(pre) })
        keys.formUnion(states939.keys.filter { $0.hasPrefix(pre) })
        guard !keys.isEmpty else { return }
        for k in keys {
            cancelInFlight941(k)
            if let e = entries939.removeValue(forKey: k) {
                try? FileManager.default.removeItem(at: Self.dir939.appendingPathComponent(e.fileName))
            }
            states939[k] = nil
            progressMark941[k] = nil
        }
        saveIndex939()
    }

    private func saveIndex939() {
        if indexBlocked941 {
            // 941 每次写前重试备份原件，成功才解除暂停（照 940 MYZImporter 口径）
            let backup = PodcastStore.dir.appendingPathComponent("downloads-corrupt-\(PodcastStore.stamp939()).json")
            if (try? FileManager.default.copyItem(at: Self.indexFile939, to: backup)) != nil {
                indexBlocked941 = false
            } else { return }
        }
        // 941 串行队列 + 代次有序写：快照在主线程拍、编码写盘在串行队列，
        // 代次小的旧快照永不覆盖新快照；写失败明说不静默
        indexSeq941 += 1
        let seq = indexSeq941
        let list = Array(entries939.values)
        let file = Self.indexFile939
        let box = indexSeqBox941
        indexQueue941.async {
            guard seq > box.written else { return }
            do {
                let d = try JSONEncoder().encode(list)
                try d.write(to: file, options: .atomic)
                box.written = seq
            } catch {
                Task { @MainActor in
                    MusicToast851.shared.show("播客下载索引保存失败：\(error.localizedDescription)", seconds: 4)
                }
            }
        }
    }
}

/// 941 索引已写代次（只在串行 indexQueue941 上读写，文件作用域避 MainActor 隔离）
private final class PodIndexSeqBox941: @unchecked Sendable { var written = 0 }

/// 941 下载任务身份：编码进 taskDescription，杀进程后系统补送完成事件时
/// 靠它认领（key/代次/节目/单集/落盘文件名/标题）
private struct PodDownloadInfo941: Codable, Sendable {
    var key: String
    var gen: Int
    var showId: UUID
    var episodeId: String
    var fileName: String
    var title: String
}

/// 941 后台下载 delegate：回调在系统队列，验状态/搬 part 文件同步做完
/// （location 回调返回即删），状态更新跳回 MainActor 凭代次处理。
/// part 文件名带 UUID：取消后立刻重试的新旧任务不共用半成品文件。
private final class PodDownloadDelegate941: NSObject, URLSessionDownloadDelegate {
    private let lock941 = NSLock()
    private var finished941 = Set<Int>()

    private func info941(_ task: URLSessionTask) -> PodDownloadInfo941? {
        guard let d = task.taskDescription?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(PodDownloadInfo941.self, from: d)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard let info = info941(downloadTask) else { return }
        let frac = totalBytesExpectedToWrite > 0
            ? min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) : -1
        Task { @MainActor in PodcastDownloads939.shared.noteProgress941(info, frac: frac) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let info = info941(downloadTask) else { return }
        lock941.lock(); finished941.insert(downloadTask.taskIdentifier); lock941.unlock()
        let result: Result<(part: URL, bytes: Int64), Error>
        if let http = downloadTask.response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            result = .failure(URLError(.badServerResponse))
        } else if let ct = downloadTask.response?.mimeType, ct.hasPrefix("text/html") {
            result = .failure(URLError(.cannotParseResponse))
        } else {
            let part = PodcastDownloads939.dir939
                .appendingPathComponent(info.fileName + "." + UUID().uuidString + ".part")
            do {
                try FileManager.default.createDirectory(at: PodcastDownloads939.dir939,
                                                        withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: location, to: part)
                let size = ((try? FileManager.default.attributesOfItem(atPath: part.path))?[.size] as? NSNumber)?.int64Value ?? 0
                if size > 0 {
                    result = .success((part, size))
                } else {
                    try? FileManager.default.removeItem(at: part)
                    result = .failure(URLError(.zeroByteResource))
                }
            } catch {
                result = .failure(error)
            }
        }
        Task { @MainActor in PodcastDownloads939.shared.finish941(info, result) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock941.lock()
        let alreadyFinished = finished941.remove(task.taskIdentifier) != nil
        lock941.unlock()
        guard !alreadyFinished, let info = info941(task) else { return }
        let err = error ?? URLError(.unknown)
        Task { @MainActor in PodcastDownloads939.shared.finish941(info, .failure(err)) }
    }
}
