import SwiftUI

// MARK: - 播客（1.23.36）：在线订阅。搜索 Apple 播客目录（iTunes Search API，免费、不用登录），或粘贴 RSS 地址。
// 网盘里的「播客」文件夹不再单独显示（用户要求）。单集直接放 RSS 里的音频地址，记播放进度、按顺序播。

struct PodcastEpisode: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var url: String
    var date: Date?
    var duration: Double?
    var summary: String?
    var image: String?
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
}

struct PodcastSearchHit: Identifiable, Hashable {
    var id: String { feed }
    var feed: String
    var title: String
    var author: String
    var artwork: String?
    var genre: String?
}

@MainActor
final class PodcastStore: ObservableObject {
    static let shared = PodcastStore()
    /// 播客单集不属于任何文件源，播放器靠这个 id 认出来
    nonisolated static let sid = UUID(uuidString: "5A1D0000-0000-4000-8000-00000000B0D0")!
    nonisolated static func isPodcast(_ t: MusicTrack) -> Bool { t.sourceId == sid }

    @Published private(set) var shows: [PodcastShow] = []
    @Published private(set) var refreshing = false
    /// 1.23.188：播客自己的目录（订阅、收听进度），旧的 Music/podcasts.json 第一次启动时复制过来
    nonisolated static var dir: URL { ChannelDirs.podcasts }
    private static var file: URL { dir.appendingPathComponent("podcasts.json") }

    private init() {
        ChannelDirs.adopt(MusicStore.dir.appendingPathComponent("podcasts.json"), Self.file)
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode([PodcastShow].self, from: d) { shows = s }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(shows) { try? d.write(to: Self.file, options: .atomic) }
    }

    func show(_ id: UUID) -> PodcastShow? { shows.first { $0.id == id } }
    func subscribed(_ feed: String) -> UUID? { shows.first { $0.feed == feed }?.id }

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
    func subscribe(_ feed: String, artwork: String? = nil) async throws -> UUID {
        let f = feed.trimmed
        guard let u = Self.url(f), u.scheme?.hasPrefix("http") == true else { throw URLError(.badURL) }
        if let id = subscribed(f) { return id }
        var s = try await Self.fetch(f)
        if s.artwork == nil { s.artwork = artwork }
        if let id = subscribed(f) { return id }
        shows.insert(s, at: 0)
        save()
        return s.id
    }

    func refresh(_ id: UUID) async throws {
        guard let old = show(id) else { return }
        var s = try await Self.fetch(old.feed)
        s.id = old.id
        if s.artwork == nil { s.artwork = old.artwork }
        // A12 刷新与旧列表合并：同一集（同 id 或同地址去掉参数）沿用旧 id，进度不丢；新 feed 里没了的旧集保留
        let oldByURL = Dictionary(old.episodes.map { (Self.stripQuery($0.url), $0.id) }, uniquingKeysWith: { a, _ in a })
        let oldIds = Set(old.episodes.map(\.id))
        for i in s.episodes.indices where !oldIds.contains(s.episodes[i].id) {
            if let oid = oldByURL[Self.stripQuery(s.episodes[i].url)] { s.episodes[i].id = oid }
        }
        let newIds = Set(s.episodes.map(\.id))
        s.episodes += old.episodes.filter { !newIds.contains($0.id) }
        s.episodes.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        if let i = shows.firstIndex(where: { $0.id == id }) { shows[i] = s; save() }
    }

    func refreshAll() async {
        guard !refreshing else { return }
        refreshing = true
        for s in shows { try? await refresh(s.id) }
        refreshing = false
    }

    func unsubscribe(_ id: UUID) {
        shows.removeAll { $0.id == id }
        save()
    }

    nonisolated static func stripQuery(_ u: String) -> String { u.split(separator: "?", maxSplits: 1).first.map(String.init) ?? u }
    /// A12 带中文 / 空格的地址先百分号编码
    nonisolated static func url(_ s: String) -> URL? {
        URL(string: s) ?? s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(CharacterSet(charactersIn: "#%"))).flatMap { URL(string: $0) }
    }

    nonisolated static func fetch(_ feed: String) async throws -> PodcastShow {
        guard let u = url(feed) else { throw URLError(.badURL) }
        var req = URLRequest(url: u, timeoutInterval: 25)
        req.setValue("HarkPlayer/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        let (d, _) = try await URLSession.shared.data(for: req)
        guard let s = RSSParser().parse(d, feed: feed), !s.episodes.isEmpty else { throw URLError(.cannotParseResponse) }
        return s
    }

    func track(_ e: PodcastEpisode, show: PodcastShow) -> MusicTrack {
        let u = Self.url(e.url)
        let ext = u?.pathExtension.isEmpty == false ? u!.pathExtension : "mp3"
        let name = e.title.replacingOccurrences(of: "/", with: " ") + "." + ext
        let f = RemoteFile(id: e.url, name: name, path: e.url, isDir: false)
        return MusicTrack(id: "pod:" + show.id.uuidString + ":" + e.id, sourceId: Self.sid, folderId: show.id, file: f,
                          title: e.title, artist: show.author.isEmpty ? show.title : show.author, album: show.title,
                          track: nil, disc: nil, duration: e.duration, cover: e.image ?? show.artwork)
    }

    func tracks(_ show: PodcastShow) -> [MusicTrack] { show.episodes.map { track($0, show: show) } }

    /// 所有节目的最新单集（新的在前）
    struct Latest: Identifiable { var show: PodcastShow; var episode: PodcastEpisode; var id: String { show.id.uuidString + episode.id } }
    func latest(_ n: Int) -> [Latest] {
        Array(shows.flatMap { s in s.episodes.prefix(5).map { Latest(show: s, episode: $0) } }
            .sorted { ($0.episode.date ?? .distantPast) > ($1.episode.date ?? .distantPast) }
            .prefix(n))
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
                                                   summary: Self.plain(ep["itunes:summary"] ?? ep["description"]), image: epImage))
                }
            case "id": if ep["guid"] == nil { ep["guid"] = v }                     // A12 Atom
            case "published", "updated": if ep["pubdate"] == nil { ep["pubdate"] = v }
            case "summary", "content": if ep["description"] == nil { ep["description"] = v }
            case "title", "guid", "pubdate", "itunes:duration", "description", "itunes:summary":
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

// MARK: 音乐页顶部「播客」分类

struct MusicPodcastSection: View {
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var q = ""
    @State private var hits: [PodcastSearchHit] = []
    @State private var searching = false
    @State private var busy: String?
    @State private var err: String?
    @State private var showRSS = false
    @State private var rss = ""

    private let cols = [GridItem(.adaptive(minimum: Device.isPad ? 130 : 100), spacing: 14)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索 Apple 播客", text: $q)
                        .submitLabel(.search).onSubmit(search)
                        .autocorrectionDisabled()
                    if !q.isEmpty || !hits.isEmpty {
                        Button { q = ""; hits = [] } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12).frame(height: 40)
                .background(Color.primary.opacity(0.08), in: Capsule())
                LockedMenu {
                    Button { rss = ""; showRSS = true } label: { Label("粘贴 RSS 地址", systemImage: "link") }
                    if !store.shows.isEmpty {
                        Button { Task { await store.refreshAll() } } label: { Label("刷新全部节目", systemImage: "arrow.clockwise") }
                    }
                } label: {
                    Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 40, height: 40)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }
            if searching || store.refreshing {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(searching ? "正在搜索…" : "正在刷新节目…").font(.footnote).foregroundStyle(.secondary) }
            }
            if let err { Text(err).font(.footnote).foregroundStyle(.red).onTapGesture { self.err = nil } }

            if !hits.isEmpty {
                Text("搜索结果").font(.title3.bold())
                VStack(spacing: 10) { ForEach(hits) { h in hitRow(h) } }
            }

            if store.shows.isEmpty {
                if hits.isEmpty && !searching {
                    VStack(spacing: 12) {
                        Image(systemName: "antenna.radiowaves.left.and.right").font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("还没有订阅播客").font(.headline)
                        Text("在上面搜索 Apple 播客目录里的节目，或点 ＋ 粘贴 RSS 地址订阅。单集在线播放，会记住听到哪里。")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                }
            } else {
                let latest = store.latest(8)
                if !latest.isEmpty && hits.isEmpty {
                    Text("最新单集").font(.title3.bold())
                    VStack(spacing: 8) {
                        ForEach(latest) { x in
                            let s = x.show, e = x.episode
                            PodcastEpisodeRow(show: s, episode: e, showArt: true) {
                                let all = store.tracks(s)
                                player.play(all, start: s.episodes.firstIndex(of: e) ?? 0)
                            }
                        }
                    }
                }
                Text("我的订阅").font(.title3.bold())
                LazyVGrid(columns: cols, alignment: .leading, spacing: 16) {
                    ForEach(store.shows) { s in
                        NavigationLink(value: BookZoom.podRoute(s.id, "psubs", cover: s.artwork)) {
                            VStack(alignment: .leading, spacing: 4) {
                                MusicCover(cover: s.artwork, corner: 12)
                                    .bookZoomSource(BookZoom.podSrc(s.id, "psubs"), corner: 12)      // 1.23.268 封面 → 节目页 zoom
                                Text(s.title).font(.footnote.weight(.semibold)).lineLimit(1)
                                Text(s.author.isEmpty ? "\(s.episodes.count) 集" : s.author).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .lockedContextMenu {
                            Button { Task { try? await store.refresh(s.id) } } label: { Label("刷新", systemImage: "arrow.clockwise") }
                            Button(role: .destructive) { store.unsubscribe(s.id) } label: { Label("取消订阅", systemImage: "trash") }
                        }
                    }
                }
            }
        }
        .alert("粘贴 RSS 地址", isPresented: $showRSS) {
            TextField("https://", text: $rss).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("订阅") { subscribe(rss, artwork: nil) }
            Button("取消", role: .cancel) {}
        } message: { Text("播客的 RSS 订阅地址，一般在节目官网或其他播客 App 的「分享」里能找到。") }
    }

    private func hitRow(_ h: PodcastSearchHit) -> some View {
        HStack(spacing: 12) {
            MusicCover(cover: h.artwork, size: 56, corner: 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(h.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text([h.author, h.genre ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if store.subscribed(h.feed) != nil {
                Text("已订阅").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            } else if busy == h.feed {
                ProgressView().controlSize(.small)
            } else {
                Button("订阅") { subscribe(h.feed, artwork: h.artwork) }
                    .font(.caption.weight(.semibold)).buttonStyle(.borderedProminent).tint(.pink).controlSize(.small)
            }
        }
    }

    private func search() {
        let t = q.trimmed
        guard !t.isEmpty else { return }
        if t.hasPrefix("http") { subscribe(t, artwork: nil); return }   // 搜索框里直接贴 RSS 也行
        searching = true; err = nil
        Task {
            do {
                let r = try await PodcastStore.search(t)
                hits = r
                if r.isEmpty { err = "没有找到「\(t)」相关的播客" }
            } catch { err = "搜索失败：\(error.localizedDescription)" }
            searching = false
        }
    }

    private func subscribe(_ feed: String, artwork: String?) {
        let f = feed.trimmed
        guard !f.isEmpty else { return }
        busy = f; err = nil
        Task {
            do { try await store.subscribe(f, artwork: artwork) }
            catch { err = "订阅失败：这个地址读不出播客单集（\(error.localizedDescription)）" }
            busy = nil
        }
    }
}

/// 一集
struct PodcastEpisodeRow: View {
    var show: PodcastShow
    var episode: PodcastEpisode
    var showArt = false
    var play: () -> Void
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        let tid = "pod:" + show.id.uuidString + ":" + episode.id
        let now = player.current?.id == tid
        Button(action: play) {
            HStack(spacing: 12) {
                if showArt { MusicCover(cover: episode.image ?? show.artwork, size: 48, corner: 6) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title).font(.subheadline.weight(now ? .bold : .regular)).foregroundStyle(now ? Color.pink : Color.primary).lineLimit(2)
                    Text(meta(tid)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: now && player.playing ? "speaker.wave.2.fill" : "play.circle").foregroundStyle(Color.pink)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lockedContextMenu {
            if let d = episode.duration {
                Button {
                    MusicResume.podcasts.save(PodcastStore.shared.track(episode, show: show), pos: d, dur: d)
                } label: { Label("标记为已听完", systemImage: "checkmark.circle") }
            }
            Button { UIPasteboard.general.string = episode.url } label: { Label("拷贝音频地址", systemImage: "doc.on.doc") }
        }
    }

    private func meta(_ tid: String) -> String {
        var parts: [String] = []
        if showArt { parts.append(show.title) }
        if let d = episode.date { parts.append(d.formatted(.dateTime.year().month().day())) }
        if let d = episode.duration { parts.append(MusicTime.text(d)) }
        if MusicResume.podcasts.finished(tid) { parts.append("已听完") }
        else if let p = MusicResume.podcasts.progress(tid), p > 0.01 { parts.append("听到 \(Int(p * 100))%") }
        return parts.joined(separator: " · ")
    }
}

/// 一个节目的全部单集
struct PodcastShowView: View {
    var id: UUID
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var loading = false
    @State private var err: String?
    @State private var expand = false
    // 1.23.268 同专辑页：模糊封面 + 主色遮罩静态背景、标题区逐项淡入上移、单集逐行出现（前 12 行错开）
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 1.23.268 推入时就预取背景素材，背景和 zoom 同步出现
    init(id: UUID) {
        self.id = id
        let art = PodcastStore.shared.show(id)?.artwork
        AlbumLook.prefetch(art)
        ArtworkPrefetch.hero(art)
    }

    var body: some View {
        Group {
            if let s = store.show(id) {
                List { Group {
                    // 1.23.123 节目页改版：居中大封面 + 封面主色背景 + 胶囊按钮（用户：播客界面很丑）
                    VStack(spacing: 12) {
                        MusicCover(cover: s.artwork, size: 210, corner: 16)
                            .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
                            .padding(.top, 8)
                            .musicStagger(shown, 0, reduceMotion)
                        Text(s.title).font(.title2.bold()).multilineTextAlignment(.center).lineLimit(3)
                            .musicStagger(shown, 1, reduceMotion)
                        if !s.author.isEmpty {
                            // 1.23.268 主播文字可点 → 汇集同一人的播客和有声书
                            NavigationLink(value: MusicRoute.bookPerson(s.author)) {
                                HStack(spacing: 4) {
                                    Text(s.author).lineLimit(2)
                                    Image(systemName: "chevron.right").font(.caption.bold())
                                }
                                .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                            }
                            .buttonStyle(.plain)
                            .musicStagger(shown, 2, reduceMotion)
                        }
                        Text("\(s.episodes.count) 集").font(.caption).foregroundStyle(.white.opacity(0.6))
                            .musicStagger(shown, 3, reduceMotion)
                        HStack(spacing: 12) {
                            Button { player.play(store.tracks(s), start: 0) } label: {
                                Label("播放最新", systemImage: "play.fill").font(.headline).foregroundStyle(.black)
                                    .frame(maxWidth: .infinity).frame(height: 50).background(Capsule().fill(.white))
                            }
                            Button { resumeLast(s) } label: {
                                Label("继续收听", systemImage: "gobackward").font(.headline).foregroundStyle(.white)
                                    .frame(maxWidth: .infinity).frame(height: 50).background(GlassPane(shape: Capsule()))
                            }
                        }
                        .buttonStyle(.plain).padding(.top, 6)
                        .musicStagger(shown, 4, reduceMotion)
                        if let sum = s.summary {
                            Text(sum).font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(expand ? nil : 3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .onTapGesture { withAnimation { expand.toggle() } }
                                .musicStagger(shown, 5, reduceMotion)
                        }
                        if let err { Text(err).font(.footnote).foregroundStyle(.red) }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 8)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    ForEach(Array(s.episodes.enumerated()), id: \.element.id) { i, e in
                        PodcastEpisodeRow(show: s, episode: e) {
                            player.play(store.tracks(s), start: i)
                        }
                        .glassListRow()
                        .musicRowIn(shown, i, reduceMotion)
                    }
                } }
                .scrollContentBackground(.hidden)
                .background {
                    BackgroundCrossfade(key: s.artwork ?? "").ignoresSafeArea()
                }
                .environment(\.colorScheme, .dark)
                .onAppear { if !shown { shown = true } }
                .listStyle(.plain)
                .refreshable { await refresh() }
                .navigationTitle(s.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        LockedMenu {
                            Button { Task { await refresh() } } label: { Label("刷新", systemImage: "arrow.clockwise") }
                            Button { UIPasteboard.general.string = s.feed } label: { Label("拷贝 RSS 地址", systemImage: "link") }
                            Button(role: .destructive) { store.unsubscribe(s.id); dismiss() } label: { Label("取消订阅", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
            } else {
                ContentUnavailableView("已取消订阅", systemImage: "antenna.radiowaves.left.and.right")
            }
        }
    }

    /// 最近有进度、还没听完的那集；没有就放最新一集
    private func resumeLast(_ s: PodcastShow) {
        let ts = store.tracks(s)
        let r = MusicResume.podcasts
        let i = ts.firstIndex { r.position($0.id) != nil } ?? ts.firstIndex { !r.finished($0.id) } ?? 0
        player.play(ts, start: i)
    }

    private func refresh() async {
        loading = true; err = nil
        do { try await store.refresh(id) } catch { err = "刷新失败：\(error.localizedDescription)" }
        loading = false
    }
}
