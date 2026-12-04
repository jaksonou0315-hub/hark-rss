import SwiftUI

// MARK: - 手动刮削音乐元数据（播放页 … ›「刮削元数据」）
// 只在用户点了才查，不自动刮削；平时以文件自带的标签为准。数据来自 iTunes Search（先中国区后美区）。
// 选中后写入 metaManual，之后读标签只更新时长，不再改回去。

struct MusicSongHit: Identifiable, Hashable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var albumArtist: String
    var year: Int?
    var track: Int?
    var disc: Int?
    var art: URL?
    /// 秒
    var duration: Double?
    /// 「Apple Music」「MusicBrainz」
    var source: String
    var score = 0
    /// 和本地时长相差的秒数（两边都知道时）
    var diff: Double?
}

/// MusicBrainz 要求每秒最多 1 次请求：全局排队
actor MusicBrainzGate {
    static let shared = MusicBrainzGate()
    private var next = Date.distantPast
    func wait() async {
        let at = max(Date(), next)
        next = at.addingTimeInterval(1.1)
        let d = at.timeIntervalSinceNow
        if d > 0 { try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000)) }
    }
}

enum MusicScrape {
    /// MusicBrainz 要求带能联系到的 User-Agent
    static var userAgent: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return "HarkPlayer/\(v) ( https://github.com/jaksonou0315-hub/HarkPlayer )"
    }

    private static func json(_ u: URL) async -> Any? {
        var r = URLRequest(url: u, timeoutInterval: 15)
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }

    static func itunes(_ term: String) async -> [MusicSongHit] {
        var out: [MusicSongHit] = []
        for country in ["cn", "us"] {
            var c = URLComponents(string: "https://itunes.apple.com/search")!
            c.queryItems = [.init(name: "term", value: term), .init(name: "entity", value: "song"),
                            .init(name: "limit", value: "15"), .init(name: "country", value: country)]
            guard let u = c.url, let o = await json(u) as? [String: Any], let rs = o["results"] as? [[String: Any]] else { continue }
            for x in rs {
                guard let title = x["trackName"] as? String else { continue }
                let artist = x["artistName"] as? String ?? ""
                let art = (x["artworkUrl100"] as? String).flatMap { URL(string: $0.replacingOccurrences(of: "100x100bb", with: "600x600bb")) }
                out.append(MusicSongHit(id: "it-\(country)-\(x["trackId"] as? Int ?? out.count)", title: title, artist: artist,
                                        album: x["collectionName"] as? String ?? "",
                                        albumArtist: x["collectionArtistName"] as? String ?? artist,
                                        year: (x["releaseDate"] as? String).flatMap { Int($0.prefix(4)) },
                                        track: x["trackNumber"] as? Int, disc: x["discNumber"] as? Int, art: art,
                                        duration: (x["trackTimeMillis"] as? Double).map { $0 / 1000 }, source: "Apple Music"))
            }
            if !out.isEmpty { break }
        }
        return out
    }

    /// Lucene 查询里的特殊字符去掉
    private static func q(_ s: String) -> String {
        String(s.map { "+-&|!(){}[]^\"~*?:\\/".contains($0) ? " " : $0 }).trimmed
    }

    static func musicBrainz(title: String, artist: String, album: String) async -> [MusicSongHit] {
        let t = q(title)
        guard !t.isEmpty else { return [] }
        var query = "recording:\"\(t)\""
        let a = q(artist)
        if !a.isEmpty, a != "未知歌手" { query += " AND artist:\"\(a)\"" }
        var c = URLComponents(string: "https://musicbrainz.org/ws/2/recording")!
        c.queryItems = [.init(name: "query", value: query), .init(name: "fmt", value: "json"), .init(name: "limit", value: "10")]
        guard let u = c.url else { return [] }
        await MusicBrainzGate.shared.wait()
        guard let o = await json(u) as? [String: Any], let recs = o["recordings"] as? [[String: Any]] else { return [] }
        func credit(_ x: Any?) -> String {
            ((x as? [[String: Any]]) ?? []).map { ($0["name"] as? String ?? "") + ($0["joinphrase"] as? String ?? "") }.joined().trimmed
        }
        let wantAlbum = norm(album)
        var out: [MusicSongHit] = []
        for r in recs {
            guard let title = r["title"] as? String, let rid = r["id"] as? String else { continue }
            let artist = credit(r["artist-credit"])
            let rels = (r["releases"] as? [[String: Any]]) ?? []
            // 优先和本地专辑名对得上的发行，其次正式发行
            let rel = rels.first { !wantAlbum.isEmpty && norm($0["title"] as? String ?? "") == wantAlbum }
                ?? rels.first { ($0["status"] as? String) == "Official" } ?? rels.first
            var hit = MusicSongHit(id: "mb-" + rid, title: title, artist: artist, album: "", albumArtist: artist,
                                   duration: (r["length"] as? Double).map { $0 / 1000 }, source: "MusicBrainz")
            if let rel {
                hit.album = rel["title"] as? String ?? ""
                let aa = credit(rel["artist-credit"])
                if !aa.isEmpty { hit.albumArtist = aa }
                hit.year = (rel["date"] as? String).flatMap { Int($0.prefix(4)) }
                if let m = (rel["media"] as? [[String: Any]])?.first {
                    hit.disc = m["position"] as? Int
                    if let tr = (m["track"] as? [[String: Any]])?.first {
                        hit.track = (tr["number"] as? String).flatMap { Int($0) } ?? (tr["position"] as? Int)
                    } else if let off = m["track-offset"] as? Int { hit.track = off + 1 }
                }
                if let id = rel["id"] as? String { hit.art = URL(string: "https://coverartarchive.org/release/\(id)/front-500") }
            }
            out.append(hit)
        }
        return out
    }

    static func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

    static func norm(_ s: String) -> String {
        s.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }

    private static func near(_ a: String, _ b: String, full: Int, part: Int) -> Int {
        let x = norm(a), y = norm(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        if x == y { return full }
        if x.contains(y) || y.contains(x) { return part }
        return 0
    }

    /// 标题 40、歌手 30、专辑 15；时长差 3 秒内 +25、8 秒内 +10、超过 15 秒 −30
    static func score(_ h: MusicSongHit, title: String, artist: String, album: String, duration: Double?) -> MusicSongHit {
        var h = h
        var s = near(h.title, title, full: 40, part: 25)
        if artist != "未知歌手" { s += max(near(h.artist, artist, full: 30, part: 15), near(h.albumArtist, artist, full: 30, part: 15)) }
        if !album.isEmpty { s += near(h.album, album, full: 15, part: 8) }
        if let d = duration, d > 0, let hd = h.duration, hd > 0 {
            let diff = abs(d - hd)
            h.diff = diff
            if diff <= 3 { s += 25 } else if diff <= 8 { s += 10 } else if diff > 15 { s -= 30 }
        }
        h.score = s
        return h
    }

    /// 时长对得上（8 秒内）才算确定；本地不知道时长时看分数
    static func confident(_ h: MusicSongHit) -> Bool {
        if let d = h.diff { return d <= 8 && h.score >= 70 }
        return h.score >= 80
    }

    /// Apple Music + MusicBrainz，按分数排好
    static func search(term: String, title: String, artist: String, album: String, duration: Double?) async -> [MusicSongHit] {
        async let a = itunes(term.trimmed.isEmpty ? title : term)
        async let b = musicBrainz(title: title, artist: artist, album: album)
        let all = await a + b
        return all.map { score($0, title: title, artist: artist, album: album, duration: duration) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : ($0.diff ?? 99) < ($1.diff ?? 99) }
    }
}

extension MusicStore {
    /// 写入刮削结果。wholeAlbum：同文件夹同专辑的其他歌一起改专辑名、专辑艺人、年份和封面。
    /// withCover = false 时不动封面（整张专辑刮削时封面最后统一处理）。
    func applyScrape(_ id: String, _ h: MusicSongHit, wholeAlbum: Bool, withCover: Bool = true) async -> Bool {
        var coverName: String?
        if withCover, let u = h.art { coverName = await Self.downloadArt(u, key: h.id + ":" + h.album) }
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return false }
        var all = tracks
        let old = all[i]
        func fillAlbum(_ t: inout MusicTrack) {
            if !h.album.isEmpty { t.album = h.album }
            if !h.albumArtist.isEmpty { t.albumArtist = h.albumArtist }
            if let y = h.year { t.year = y }
            if let c = coverName { t.cover = c; t.coverManual = true }
            t.tagged = true
            t.metaManual = true
        }
        all[i].title = h.title
        if !h.artist.isEmpty { all[i].artist = h.artist }
        if let n = h.track, n > 0 { all[i].track = n }
        if let n = h.disc, n > 0 { all[i].disc = n }
        fillAlbum(&all[i])
        var touched = [all[i]]
        if wholeAlbum {
            for j in all.indices where j != i && all[j].folderId == old.folderId && all[j].albumKey == old.albumKey {
                fillAlbum(&all[j])
                touched.append(all[j])
            }
        }
        tracks = all
        save()
        MusicPlayer.shared.refreshInfo(touched)
        return true
    }

    /// 下载封面缩成 600px 存本机，返回文件名（Cover Art Archive 没图时返回 nil）
    static func downloadArt(_ u: URL, key: String) async -> String? {
        var r = URLRequest(url: u, timeoutInterval: 20)
        r.setValue(MusicScrape.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        guard let jpg = await Task.detached(priority: .utility, operation: { MusicStore.shrinkArt(d) }).value else { return nil }
        let name = Hash.md5("scrape:" + key) + ".jpg"
        guard (try? jpg.write(to: coverDir.appendingPathComponent(name))) != nil else { return nil }
        return name
    }
}

// MARK: - 整张专辑刮削（用户点了才跑）：一首一首查，限速，手机过热时暂停；时长对不上的不套用

@MainActor
final class MusicScrapeJob: ObservableObject {
    static let shared = MusicScrapeJob()
    @Published private(set) var albumId: String?
    @Published private(set) var progress = ""
    @Published var result: String?
    /// 刮削后专辑名变了：旧专辑 id → 新 id（专辑页据此继续显示）
    @Published private(set) var moved: [String: String] = [:]
    private var task: Task<Void, Never>?

    func cancel() { task?.cancel() }

    func run(_ a: MusicAlbum) {
        guard albumId == nil else { return }
        albumId = a.id
        progress = "准备中"
        let tracks = a.tracks
        task = Task(priority: .utility) { @MainActor in
            var picks: [(String, MusicSongHit)] = []
            var unsure: [String] = []
            for (n, t) in tracks.enumerated() {
                if Task.isCancelled { break }
                // 手机发烫就等它降下来
                while ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue, !Task.isCancelled {
                    progress = "手机温度偏高，暂停中（\(n)/\(tracks.count)）"
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                }
                progress = "正在匹配 \(n + 1)/\(tracks.count)"
                let hits = await MusicScrape.search(term: [t.title, t.artist].joined(separator: " "), title: t.title,
                                                    artist: t.artist, album: t.album, duration: t.duration)
                if let best = hits.first, MusicScrape.confident(best) { picks.append((t.id, best)) } else { unsure.append(t.title) }
            }
            // 专辑名 / 专辑艺人 / 年份按多数票统一，避免一张专辑被拆开
            func top<T: Hashable>(_ xs: [T]) -> T? { Dictionary(xs.map { ($0, 1) }, uniquingKeysWith: +).max { $0.value < $1.value }?.key }
            let album = top(picks.map { $0.1.album }.filter { !$0.isEmpty })
            let albumArtist = top(picks.map { $0.1.albumArtist }.filter { !$0.isEmpty })
            let year = top(picks.compactMap { $0.1.year })
            let store = MusicStore.shared
            for p in picks {
                var h = p.1
                if let album { h.album = album }
                if let albumArtist { h.albumArtist = albumArtist }
                if let year { h.year = year }
                _ = await store.applyScrape(p.0, h, wholeAlbum: false, withCover: false)
            }
            // 封面：专辑原来没有封面才补（文件自带 / 文件夹里的封面优先）
            let coverSrc = picks.first { $0.1.album == album && $0.1.art != nil }?.1 ?? picks.first { $0.1.art != nil }?.1
            if let first = picks.first, let t = store.tracks.first(where: { $0.id == first.0 }),
               !store.tracks.contains(where: { $0.albumKey == t.albumKey && $0.cover != nil }),
               let h = coverSrc, let u = h.art, let name = await MusicStore.downloadArt(u, key: h.id + ":" + h.album) {
                var all = store.tracks
                for j in all.indices where all[j].albumKey == t.albumKey && all[j].cover == nil { all[j].cover = name }
                store.tracks = all
                store.save()
            }
            if let first = picks.first, let nk = store.tracks.first(where: { $0.id == first.0 })?.albumKey, nk != a.id { moved[a.id] = nk }
            var msg = "匹配并写入 \(picks.count) 首"
            if !unsure.isEmpty { msg += "；\(unsure.count) 首不确定（时长或名字对不上），没有改，可在播放页「刮削元数据」手动选" }
            if Task.isCancelled { msg = "已停止。" + msg }
            result = msg
            albumId = nil
            progress = ""
        }
    }
}

struct MusicScrapeSheet: View {
    var track: MusicTrack
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var hits: [MusicSongHit] = []
    @State private var loading = false
    @State private var searched = false
    @State private var wholeAlbum = true
    @State private var applying = false
    @State private var failed = false

    private var unsure: Bool { searched && !hits.isEmpty && !hits.contains(where: MusicScrape.confident) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("歌名", text: $title).submitLabel(.search).onSubmit { search() }
                    TextField("歌手", text: $artist).submitLabel(.search).onSubmit { search() }
                    Button("搜索") { search() }.disabled(title.trimmed.isEmpty || loading)
                    Toggle("同专辑的其他歌一起改专辑、年份和封面", isOn: $wholeAlbum)
                } header: {
                    Text("现在：\(track.title) · \(track.artist)" + (track.album.isEmpty ? "" : " · \(track.album)")
                         + (track.duration.map { " · " + MusicScrape.clock($0) } ?? ""))
                } footer: {
                    Text("只在你点了才查。来源 Apple Music 和 MusicBrainz（封面来自 Cover Art Archive），按歌名、歌手、专辑和时长打分排序。选中一条会覆盖歌名、歌手、专辑、年份、曲序和封面，以后重新读标签也不会改回去。")
                }
                Section {
                    if loading {
                        HStack { Spacer(); ProgressView(); Spacer() }
                    } else if searched && hits.isEmpty {
                        Text("没有找到，换个关键词试试").foregroundStyle(.secondary)
                    }
                    if unsure {
                        Label("时长都对不上，结果不确定，请自己确认是不是同一首", systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    ForEach(hits) { h in
                        Button { apply(h) } label: { row(h) }.buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("刮削元数据")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .disabled(applying)
            .overlay { if applying { ProgressView("正在写入").padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
            .alert("写入失败，这首歌已不在音乐库里", isPresented: $failed) { Button("好", role: .cancel) {} }
            .task {
                guard !searched, title.isEmpty else { return }
                title = track.title
                artist = track.artist == "未知歌手" ? "" : track.artist
                search()
            }
        }
    }

    private func row(_ h: MusicSongHit) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: h.art.flatMap { URL(string: $0.absoluteString.replacingOccurrences(of: "600x600bb", with: "100x100bb").replacingOccurrences(of: "front-500", with: "front-250")) }) { img in
                img.resizable().scaledToFill()
            } placeholder: { Color(white: 0.2) }
            .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(h.title).lineLimit(1)
                Text([h.artist, h.album].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 6) {
                    Text(([h.source] + [h.year.map { "\($0) 年" }, h.track.map { "第 \($0) 首" }, h.duration.map { MusicScrape.clock($0) }].compactMap { $0 })
                        .joined(separator: " · "))
                        .foregroundStyle(.tertiary)
                    if let d = h.diff {
                        Text(d <= 3 ? "时长吻合" : "时长差 \(Int(d.rounded())) 秒").foregroundStyle(d <= 8 ? .green : .orange)
                    }
                }
                .font(.caption2)
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }

    private func search() {
        let t = title.trimmed, a = artist.trimmed
        guard !t.isEmpty else { return }
        loading = true
        Task {
            let r = await MusicScrape.search(term: [t, a].filter { !$0.isEmpty }.joined(separator: " "), title: t, artist: a,
                                             album: track.album, duration: track.duration)
            hits = Array(r.prefix(30))
            loading = false
            searched = true
        }
    }

    private func apply(_ h: MusicSongHit) {
        applying = true
        Task {
            let ok = await MusicStore.shared.applyScrape(track.id, h, wholeAlbum: wholeAlbum)
            applying = false
            if ok { dismiss() } else { failed = true }
        }
    }
}

/// 播放页「前往艺术家 / 专辑」用的 sheet 项
struct MusicGoto: Identifiable {
    let id = UUID()
    var route: MusicRoute
}
