import SwiftUI
import UniformTypeIdentifiers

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
        if let c = category, !c.isEmpty { return c }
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

@MainActor
final class PodcastStore: ObservableObject {
    static let shared = PodcastStore()
    /// 播客单集不属于任何文件源，播放器靠这个 id 认出来
    nonisolated static let sid = UUID(uuidString: "5A1D0000-0000-4000-8000-00000000B0D0")!
    nonisolated static func isPodcast(_ t: MusicTrack) -> Bool { t.sourceId == sid }

    @Published private(set) var shows: [PodcastShow] = []
    @Published private(set) var refreshing = false
    /// 1.23.277 导入记录
    @Published private(set) var imports: [PodcastImportRecord] = []
    /// 1.23.188：播客自己的目录（订阅、收听进度），旧的 Music/podcasts.json 第一次启动时复制过来
    nonisolated static var dir: URL { ChannelDirs.podcasts }
    private static var file: URL { dir.appendingPathComponent("podcasts.json") }
    private static var importsFile: URL { dir.appendingPathComponent("imports.json") }

    private init() {
        ChannelDirs.adopt(MusicStore.dir.appendingPathComponent("podcasts.json"), Self.file)
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode([PodcastShow].self, from: d) { shows = s }
        if let d = try? Data(contentsOf: Self.importsFile), let r = try? JSONDecoder().decode([PodcastImportRecord].self, from: d) { imports = r }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(shows) { try? d.write(to: Self.file, options: .atomic) }
    }

    private func saveImports() {
        if let d = try? JSONEncoder().encode(imports) { try? d.write(to: Self.importsFile, options: .atomic) }
    }

    func show(_ id: UUID) -> PodcastShow? { shows.first { $0.id == id } }
    func subscribed(_ feed: String) -> UUID? {
        let k = Self.feedKey(feed)
        return shows.first { $0.feed == feed || Self.feedKey($0.feed) == k }?.id
    }

    /// 书架上的（没隐藏的）
    var shelf: [PodcastShow] { shows.filter(\.onShelf) }
    /// 订阅源异常的个数
    var failedCount: Int { shows.filter { $0.failed != nil }.count }

    /// 搜索 Apple 播客目录
    nonisolated static func search(_ term: String) async throws -> [PodcastSearchHit] {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [
            .init(name: "media", value: "podcast"), .init(name: "entity", value: "podcast"),
            .init(name: "term", value: term), .init(name: "limit", value: "40"),
            .init(name: "country", value: Locale.current.region?.identifier ?? "CN"),
        ]
        guard let u = c.url else { throw URLError(.badURL) }
        let (d, _) = try await URLSession.shared.data(from: u)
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
        if let id = subscribed(show.feed) { return id }
        var s = show
        s.via = via
        if s.link == nil { s.link = link }
        s.added = Date()
        s.checked = Date()
        s.failed = nil
        shows.insert(s, at: 0)
        save()
        imports.insert(PodcastImportRecord(showId: s.id, title: s.title, artwork: s.artwork, via: via, date: Date()), at: 0)
        if imports.count > 500 { imports = Array(imports.prefix(500)) }
        saveImports()
        return s.id
    }

    /// 改用户自己的设置（收藏 / 分类 / 备注 / 自动更新 / 书架）
    func update(_ id: UUID, _ change: (inout PodcastShow) -> Void) {
        guard let i = shows.firstIndex(where: { $0.id == id }) else { return }
        change(&shows[i])
        save()
    }

    func toggleFav(_ id: UUID) { update(id) { $0.favorite = $0.isFav ? nil : true } }
    func setAuto(_ id: UUID, _ on: Bool) { update(id) { $0.autoUpdate = on ? nil : false } }

    func refresh(_ id: UUID) async throws {
        guard let old = show(id) else { return }
        let s: PodcastShow
        do {
            s = try await Self.fetch(old.feed)
        } catch {
            update(id) { $0.checked = Date(); $0.failed = Self.failText(error) }
            throw error
        }
        merge(s, into: old)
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
        if let i = shows.firstIndex(where: { $0.id == old.id }) { shows[i] = s; save() }
    }

    /// 1.23.277 订阅源管理「更换 RSS 地址」：读新地址，成功了换掉（收听进度、设置都留着）
    func changeFeed(_ id: UUID, to feed: String) async throws {
        let f = feed.trimmed
        guard let old = show(id), let u = Self.url(f), u.scheme?.hasPrefix("http") == true else { throw PodcastAddError.unrecognized }
        let fresh = try await Self.fetch(f)
        var o = old
        o.feed = f
        merge(fresh, into: o)
        update(id) { $0.feed = f }
    }

    /// onlyAuto = 只刷新打开了「自动更新」的
    func refreshAll(onlyAuto: Bool = false) async {
        guard !refreshing else { return }
        refreshing = true
        for s in shows where !onlyAuto || s.auto { try? await refresh(s.id) }
        refreshing = false
    }

    /// 打开播客页时：距上次自动刷新超过 6 小时就刷新一次（只刷新打开了自动更新的）
    func autoRefreshIfDue() {
        let key = "podcast.autoRefresh.at"
        let last = UserDefaults.standard.double(forKey: key)
        let now = Date().timeIntervalSince1970
        guard !shows.isEmpty, now - last > 6 * 3600 else { return }
        UserDefaults.standard.set(now, forKey: key)
        Task { await refreshAll(onlyAuto: true) }
    }

    func unsubscribe(_ id: UUID) {
        shows.removeAll { $0.id == id }
        save()
    }

    /// 875 iCloud 同步合并结果整表写入（对齐/保留单集缓存由调用方做好，见 ICSync875A）
    func applySync875(shows newShows: [PodcastShow]) {
        guard newShows != shows else { return }
        shows = newShows
        save()
    }

    nonisolated static func stripQuery(_ u: String) -> String { u.split(separator: "?", maxSplits: 1).first.map(String.init) ?? u }
    /// 比较两个 RSS 地址：不分 http / https、大小写主机名、末尾斜杠
    nonisolated static func feedKey(_ u: String) -> String {
        var t = u.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for p in ["https://", "http://"] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)) }
        if t.hasPrefix("www.") { t = String(t.dropFirst(4)) }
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
        if let s = RSSParser().parse(d, feed: feed), !s.episodes.isEmpty { return s }
        // 1.23.277 贴的是节目官网：找页面里的 <link rel="alternate" type="application/rss+xml">，再读一次
        if let alt = alternateFeed(d, base: u), alt.absoluteString != u.absoluteString {
            let d2 = try await download(alt)
            if let s = RSSParser().parse(d2, feed: alt.absoluteString), !s.episodes.isEmpty { return s }
        }
        throw URLError(.cannotParseResponse)
    }

    nonisolated private static func download(_ u: URL) async throws -> Data {
        var req = URLRequest(url: u, timeoutInterval: 25)
        req.setValue("HarkPlayer/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        let (d, _) = try await URLSession.shared.data(for: req)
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
        let f = RemoteFile(id: e.url, name: name, path: e.url, isDir: false)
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
        Array(shelf.flatMap { s in s.episodes.prefix(5).map { Latest(show: s, episode: $0) } }
            .sorted { ($0.episode.date ?? .distantPast) > ($1.episode.date ?? .distantPast) }
            .prefix(n))
    }

    /// 本周（7 天内）新出的期数
    func weekCount() -> Int {
        let since = Date().addingTimeInterval(-7 * 86400)
        return shelf.reduce(0) { n, s in n + s.episodes.prefix(30).filter { ($0.date ?? .distantPast) >= since }.count }
    }

    /// 最近收听（有进度、没听完的，最近听的在前）
    func recentListening(_ n: Int) -> [Latest] {
        let r = MusicResume.podcasts
        let ids = r.items.filter { $0.value.dur <= 0 || $0.value.dur - $0.value.pos >= 20 }
            .sorted { $0.value.at > $1.value.at }.map(\.key)
        var out: [Latest] = []
        for id in ids {
            let parts = id.split(separator: ":", maxSplits: 2).map(String.init)
            guard parts.count == 3, let sid = UUID(uuidString: parts[1]), let s = show(sid),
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
        guard let d = text.data(using: .utf8) else { return [] }
        let p = OPMLParser()
        return p.parse(d)
    }

    func exportOPML() -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var lines: [String] = ["<?xml version=\"1.0\" encoding=\"UTF-8\"?>", "<opml version=\"2.0\">",
                               "  <head><title>拾音 · 我的订阅</title></head>", "  <body>"]
        for s in shows {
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

    func parse(_ d: Data) -> [PodcastStore.OPMLItem] {
        let p = XMLParser(data: d)
        p.delegate = self
        _ = p.parse()
        return items
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        guard name.lowercased() == "outline" else { return }
        let feed = a["xmlUrl"] ?? a["xmlurl"] ?? a["url"] ?? ""
        guard !feed.isEmpty, seen.insert(PodcastStore.feedKey(feed)).inserted else { return }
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

