import SwiftUI

// MARK: - 1.23.226 整张专辑手动刮削：专辑 ⋯「刮削元数据（整张专辑）」弹窗 → 自动 / 手动搜索专辑 → 配对页 → 套用
// 只动音乐库。请求走 LyricSrc.json（统一 UA、按主机限速、连不上暂停），MusicBrainz 另走每秒 1 次的排队。

struct AlbumHit: Identifiable, Hashable {
    var id: String          // 来源前缀 + 各家 id
    var key: String         // 各家自己的 id，取曲目用
    var source: String
    var title: String
    var artist: String
    var year: Int?
    var count: Int?
    var art: URL?
}

struct AlbumSong: Hashable {
    var title: String
    var artist: String
    var track: Int
    var disc: Int
    var duration: Double?
}

enum AlbumSrc {
    private static func s(_ x: Any?) -> String { MetaSrc.s(x) }
    private static func j(_ u: URL?, _ timeout: Double = 10, referer: String? = nil) async -> Any? {
        guard let u else { return nil }
        return await LyricSrc.json(u, timeout: timeout, referer: referer)
    }
    private static func year(_ x: Any?) -> Int? {
        if let d = x as? Double, d > 0 { return Calendar.current.component(.year, from: Date(timeIntervalSince1970: d / 1000)) }
        return Int(s(x).prefix(4))
    }

    // MARK: 搜索
    static func apple(_ q: String, _ n: Int) async -> [AlbumHit] {
        for c in ["cn", "us"] {
            guard let o = await j(LyricSrc.url("https://itunes.apple.com/search", [("term", q), ("entity", "album"), ("limit", "\(n)"), ("country", c)]), 8) as? [String: Any],
                  let rs = o["results"] as? [[String: Any]], !rs.isEmpty else { continue }
            return rs.map { x in
                AlbumHit(id: "am-\(s(x["collectionId"]))", key: c + ":" + s(x["collectionId"]), source: "Apple Music",
                         title: s(x["collectionName"]), artist: s(x["artistName"]), year: year(x["releaseDate"]),
                         count: x["trackCount"] as? Int,
                         art: URL(string: s(x["artworkUrl100"]).replacingOccurrences(of: "100x100bb", with: "600x600bb")))
            }
        }
        return []
    }
    static func musicBrainz(_ album: String, _ artist: String, _ n: Int) async -> [AlbumHit] {
        func q(_ x: String) -> String { String(x.map { "+-&|!(){}[]^\"~*?:\\/".contains($0) ? " " : $0 }).trimmed }
        guard !q(album).isEmpty else { return [] }
        var query = "release:\"\(q(album))\""
        if !q(artist).isEmpty, artist != "未知歌手" { query += " AND artist:\"\(q(artist))\"" }
        await MusicBrainzGate.shared.wait()
        guard let o = await j(LyricSrc.url("https://musicbrainz.org/ws/2/release", [("query", query), ("fmt", "json"), ("limit", "\(n)")]), 8) as? [String: Any],
              let rs = o["releases"] as? [[String: Any]] else { return [] }
        return rs.compactMap { x in
            let id = s(x["id"]); guard !id.isEmpty else { return nil }
            let ar = ((x["artist-credit"] as? [[String: Any]]) ?? []).map { s($0["name"]) + s($0["joinphrase"]) }.joined().trimmed
            return AlbumHit(id: "mb-" + id, key: id, source: "MusicBrainz", title: s(x["title"]), artist: ar, year: year(x["date"]),
                            count: x["track-count"] as? Int, art: URL(string: "https://coverartarchive.org/release/\(id)/front-500"))
        }
    }
    static func netease(_ q: String, _ n: Int) async -> [AlbumHit] {
        guard let o = await j(LyricSrc.url("https://music.163.com/api/cloudsearch/pc", [("s", q), ("type", "10"), ("limit", "\(n)"), ("offset", "0")]), referer: "https://music.163.com/") as? [String: Any],
              let rs = (o["result"] as? [String: Any])?["albums"] as? [[String: Any]] else { return [] }
        return rs.map { x in
            AlbumHit(id: "ne-\(s(x["id"]))", key: s(x["id"]), source: "网易云音乐", title: s(x["name"]),
                     artist: s((x["artist"] as? [String: Any])?["name"]), year: year(x["publishTime"]),
                     count: x["size"] as? Int, art: URL(string: s(x["picUrl"])))
        }
    }
    static func qq(_ q: String, _ n: Int) async -> [AlbumHit] {
        guard let o = await j(LyricSrc.url("https://c.y.qq.com/soso/fcgi-bin/client_search_cp", [("w", q), ("format", "json"), ("p", "1"), ("n", "\(n)"), ("t", "8"), ("cr", "1")]), referer: "https://y.qq.com/") as? [String: Any],
              let rs = ((o["data"] as? [String: Any])?["album"] as? [String: Any])?["list"] as? [[String: Any]] else { return [] }
        return rs.map { x in
            let mid = s(x["albumMID"])
            return AlbumHit(id: "qq-" + mid, key: mid, source: "QQ 音乐", title: LyricSrc.htmlUnescape(s(x["albumName"])),
                            artist: LyricSrc.htmlUnescape(s(x["singerName"])), year: year(x["publicTime"]), count: x["song_count"] as? Int,
                            art: URL(string: "https://y.gtimg.cn/music/photo_new/T002R500x500M000\(mid).jpg"))
        }
    }

    /// 按专辑文字排来源（同单曲刮削的规则）；手动模式并发查，结果按这个顺序排
    static func search(_ q: String, album: String, artist: String, limit: Int) async -> [AlbumHit] {
        let text = album + artist
        typealias F = @Sendable () async -> [AlbumHit]
        let mb: F = { await musicBrainz(album.isEmpty ? q : album, artist, limit) }
        let ap: F = { await apple(q, limit) }, ne: F = { await netease(q, limit) }, qqF: F = { await qq(q, limit) }
        let fs: [F]
        if LyricSrc.hasHangul(text) { fs = [ap, ne, mb] }
        else if text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) { fs = [ne, qqF, ap, mb] }
        else { fs = [ap, mb, ne] }
        let res = await withTaskGroup(of: (Int, [AlbumHit]).self) { g in
            for (i, f) in fs.enumerated() { g.addTask { (i, await f()) } }
            var out: [(Int, [AlbumHit])] = []
            for await r in g { out.append(r) }
            return out
        }
        return res.sorted { $0.0 < $1.0 }.flatMap(\.1)
    }

    // MARK: 取曲目（点进去才取）
    static func songs(_ h: AlbumHit) async -> [AlbumSong] {
        switch h.source {
        case "Apple Music":
            let p = h.key.split(separator: ":").map(String.init)
            guard p.count == 2, let o = await j(LyricSrc.url("https://itunes.apple.com/lookup", [("id", p[1]), ("entity", "song"), ("country", p[0])]), 8) as? [String: Any],
                  let rs = o["results"] as? [[String: Any]] else { return [] }
            return rs.filter { s($0["wrapperType"]) == "track" }.map {
                AlbumSong(title: s($0["trackName"]), artist: s($0["artistName"]), track: $0["trackNumber"] as? Int ?? 0,
                          disc: $0["discNumber"] as? Int ?? 1, duration: ($0["trackTimeMillis"] as? Double).map { $0 / 1000 })
            }
        case "MusicBrainz":
            await MusicBrainzGate.shared.wait()
            guard let o = await j(LyricSrc.url("https://musicbrainz.org/ws/2/release/\(h.key)", [("inc", "recordings+artist-credits"), ("fmt", "json")]), 10) as? [String: Any],
                  let media = o["media"] as? [[String: Any]] else { return [] }
            var out: [AlbumSong] = []
            for (di, m) in media.enumerated() {
                for t in (m["tracks"] as? [[String: Any]]) ?? [] {
                    let ar = ((t["artist-credit"] as? [[String: Any]]) ?? []).map { s($0["name"]) + s($0["joinphrase"]) }.joined().trimmed
                    out.append(AlbumSong(title: s(t["title"]), artist: ar.isEmpty ? h.artist : ar, track: t["position"] as? Int ?? Int(s(t["number"])) ?? 0,
                                         disc: m["position"] as? Int ?? di + 1, duration: (t["length"] as? Double).map { $0 / 1000 }))
                }
            }
            return out
        case "网易云音乐":
            guard let o = await j(URL(string: "https://music.163.com/api/v1/album/\(h.key)"), referer: "https://music.163.com/") as? [String: Any],
                  let songs = o["songs"] as? [[String: Any]] else { return [] }
            return songs.enumerated().map { i, x in
                let ar = ((x["ar"] as? [[String: Any]]) ?? (x["artists"] as? [[String: Any]]) ?? []).map { s($0["name"]) }.joined(separator: " / ")
                let cd = Int(s(x["cd"]).prefix { $0.isNumber }) ?? 1
                return AlbumSong(title: s(x["name"]), artist: ar, track: (x["no"] as? Int).flatMap { $0 > 0 ? $0 : nil } ?? i + 1,
                                 disc: max(cd, 1), duration: ((x["dt"] ?? x["duration"]) as? Double).map { $0 / 1000 })
            }
        case "QQ 音乐":
            guard let o = await j(LyricSrc.url("https://c.y.qq.com/v8/fcg-bin/fcg_v8_album_info_cp.fcg", [("albummid", h.key), ("format", "json")]), referer: "https://y.qq.com/") as? [String: Any],
                  let list = (o["data"] as? [String: Any])?["list"] as? [[String: Any]] else { return [] }
            return list.enumerated().map { i, x in
                let ar = ((x["singer"] as? [[String: Any]]) ?? []).map { s($0["name"]) }.joined(separator: " / ")
                return AlbumSong(title: LyricSrc.htmlUnescape(s(x["songname"])), artist: ar, track: (x["belongCD"] as? Int).flatMap { $0 > 0 ? $0 : nil } ?? i + 1,
                                 disc: max((x["cdIdx"] as? Int ?? 0) + 1, 1), duration: x["interval"] as? Double)
            }
        default: return []
        }
    }
}

/// 一行配对：远端第 i 首 ↔ 本地文件
struct AlbumPair: Hashable {
    var song: AlbumSong
    var local: String?      // 本地曲目 id
    var diff: Double?
    var ok: Bool            // 会套用
}

enum AlbumPairing {
    /// 时长优先（≤3 秒），其次曲序；差 8 秒以上标黄不套用
    static func pair(_ songs: [AlbumSong], _ locals: [MusicTrack]) -> [AlbumPair] {
        let rs = songs.sorted { ($0.disc, $0.track) < ($1.disc, $1.track) }
        let ls = locals.sorted { x, y in
            let a = (x.disc ?? 1, x.track ?? 0), b = (y.disc ?? 1, y.track ?? 0)
            return a < b
        }
        var used = Set<String>()
        var out = rs.map { AlbumPair(song: $0, local: nil, diff: nil, ok: false) }
        func d(_ s: AlbumSong, _ t: MusicTrack) -> Double? {
            guard let a = s.duration, let b = t.duration else { return nil }
            return abs(a - b)
        }
        for i in out.indices {
            let s = out[i].song
            var best: MusicTrack?
            var bestD = 99.0
            for t in ls where !used.contains(t.id) {
                guard let x = d(s, t), x <= 3 else { continue }
                let sameNo = (t.track ?? -1) == s.track
                if x < bestD || (x == bestD && sameNo) { best = t; bestD = x }
            }
            if let c = best { out[i].local = c.id; used.insert(c.id) }
        }
        for i in out.indices where out[i].local == nil {
            let s = out[i].song
            var t: MusicTrack? = ls.first { x in !used.contains(x.id) && (x.track ?? -1) == s.track && (x.disc ?? 1) == s.disc }
            if t == nil, i < ls.count, !used.contains(ls[i].id) { t = ls[i] }
            if let t { out[i].local = t.id; used.insert(t.id) }
        }
        for i in out.indices {
            guard let id = out[i].local, let t = ls.first(where: { $0.id == id }) else { continue }
            out[i].diff = d(out[i].song, t)
            out[i].ok = (out[i].diff ?? 0) < 8
        }
        return out
    }
}

/// 整张专辑刮削弹窗（样式同单曲）
struct MusicAlbumScrapeSheet: View {
    var album: MusicAlbum
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var job = MusicScrapeJob.shared
    @AppStorage("music.albumScrape.meta") private var wantMeta = true
    @AppStorage("music.albumScrape.cover") private var wantCover = true
    @AppStorage("music.albumScrape.lyrics") private var wantLyrics = false
    @AppStorage("music.scrape.limit") private var limit = 20
    @State private var manual = false
    @State private var changed = false
    private var nothing: Bool { !wantMeta && !wantCover && !wantLyrics }

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    HStack(spacing: 13) {
                        MusicCover(cover: album.cover, size: 50, corner: 12)
                        VStack(alignment: .leading, spacing: 3) {
                            AlbumTitle886(rawTitle: album.title, size: 19, weight: .semibold)   // 886 headline 锁定等值
                            Text(album.artist).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                            Text("\(album.tracks.count) 首 · \(Int((album.duration / 60).rounded())) 分钟").font(.system(size: 14)).foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("刮削内容") {
                    Toggle("元数据（专辑名、艺术家、年份、曲名）", isOn: $wantMeta)
                    Toggle("封面", isOn: $wantCover)
                    Toggle("歌词", isOn: $wantLyrics)
                }
                Section {
                    if job.albumId == album.id {
                        Button(role: .destructive) { job.cancel() } label: {
                            HStack { Label("停止刮削", systemImage: "stop.circle"); Spacer(); Text(job.progress).font(.system(size: 13)).foregroundStyle(.secondary) }
                        }
                    } else {
                        Button {
                            job.run(album, meta: wantMeta, cover: wantCover, lyrics: wantLyrics)
                            dismiss()
                        } label: { Label("自动刮削", systemImage: "wand.and.stars") }
                            .disabled(nothing || job.albumId != nil)
                    }
                    Button { manual = true } label: { Label("手动搜索专辑", systemImage: "magnifyingglass") }
                        .disabled(nothing || job.albumId != nil)
                    Picker(selection: $limit) {
                        ForEach([5, 10, 20, 30, 50], id: \.self) { Text("\($0)").tag($0) }
                    } label: { Label("每个源结果上限", systemImage: "list.number") }
                } footer: {
                    // 933 禁用写因：没勾内容 / 别专正在刮削都明说，不只灰钮
                    if nothing {
                        Text("先在上面勾选至少一项刮削内容，才能开始。")
                    } else if let other = job.albumId, other != album.id {
                        Text("「\(job.albumTitle933)」正在刮削，完成后才能刮这张；进度在底部胶囊，可先离开本页。")
                    } else {
                        Text("自动刮削逐首匹配，时长对不上的不改，封面只补缺；手动选专辑后可逐首调整配对，封面会替换。开始后可离开本页，进度在底部胶囊、结果会提示。")
                    }
                }
            }.glassRows() }.musicSheetPage785()   // 785 白页进白底/934 深页统一播放菜单 glass787
            .navigationTitle("刮削整张专辑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(changed ? "完成" : "取消") { dismiss() } } }
            .navigationDestination(isPresented: $manual) {
                AlbumScrapeResults(album: album, meta: wantMeta, cover: wantCover, lyrics: wantLyrics, limit: limit) { changed = true; dismiss() }
            }
        }
    }
}

/// 手动搜索专辑：结果是整张专辑，右侧「N/M 首对上」（行出现时才取那张的曲目）
struct AlbumScrapeResults: View {
    var album: MusicAlbum
    var meta: Bool, cover: Bool, lyrics: Bool
    var limit: Int
    var done: () -> Void
    @State private var q = ""
    @State private var hits: [AlbumHit] = []
    @State private var loading = false
    @State private var searched = false
    @State private var match: [String: (Int, Int)] = [:]
    @State private var songsCache: [String: [AlbumSong]] = [:]
    @Environment(\.colorScheme) private var scheme809   // 809 白底状态绿/橙字加深，深底原系统色
    private var green809: Color { scheme809 == .dark ? Color.green : Color(red: 0.05, green: 0.45, blue: 0.15) }
    private var orange809: Color { scheme809 == .dark ? Color.orange : Color(red: 0.72, green: 0.38, blue: 0) }

    var body: some View {
        List { Group {
            if loading { HStack { Spacer(); ProgressView(); Spacer() } }
            else if searched && hits.isEmpty { Text("没有找到，换个关键词试试").foregroundStyle(.secondary) }
            ForEach(hits) { h in
                NavigationLink {
                    AlbumPairView(album: album, hit: h, preloaded: songsCache[h.id], meta: meta, cover: cover, lyrics: lyrics, done: done)
                } label: { row(h) }
                .task(id: h.id) { await count(h) }
            }
        }.glassRows() }.musicSheetPage785()   // 785 白页进白底/934 深页统一播放菜单 glass787
        .navigationTitle("搜索专辑")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $q, placement: Device.isPad ? .navigationBarDrawer(displayMode: .always) : .automatic, prompt: "专辑名、歌手")
        .tint(.textSelection833)   // 833 搜索框选区深蓝可见
        .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        // 808 不再 tint(.primary)（工具栏解析成白）；取消钮随 musicSheetPage785 宿主 tint：白页黑、深页白
        .onSubmit(of: .search) { search() }
        .task {
            guard !searched, q.isEmpty else { return }
            q = [album.title, album.artist == "未知歌手" ? "" : album.artist].filter { !$0.isEmpty }.joined(separator: " ")
            search()
        }
    }

    private func row(_ h: AlbumHit) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: h.art) { $0.resizable().scaledToFill() } placeholder: {
                ZStack { Color(white: 0.2); Image(systemName: "square.stack").foregroundStyle(.secondary) }
            }
            .frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(h.title).font(.system(size: 16)).lineLimit(1)
                Text(([h.artist] + [h.year.map { "\($0)" }, h.count.map { "\($0) 首" }].compactMap { $0 }).joined(separator: " · "))
                    .font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                Text(h.source).font(.system(size: 12)).foregroundStyle(green809)
            }
            Spacer(minLength: 6)
            if let m = match[h.id] {
                Text("\(m.0)/\(m.1) 首对上").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(m.0 == m.1 && m.1 == album.tracks.count ? green809 : orange809)
            }
        }
    }

    private func search() {
        let term = q.trimmed
        guard !term.isEmpty else { return }
        loading = true; searched = true; match = [:]
        Task {
            hits = await AlbumSrc.search(term, album: album.title, artist: album.artist, limit: limit)
            loading = false
        }
    }
    private func count(_ h: AlbumHit) async {
        guard match[h.id] == nil else { return }
        var s = songsCache[h.id] ?? []
        if s.isEmpty { s = await AlbumSrc.songs(h) }
        guard !s.isEmpty else { return }
        songsCache[h.id] = s
        let ps = AlbumPairing.pair(s, album.tracks)
        match[h.id] = (ps.filter(\.ok).count, s.count)
    }
}

/// 配对页：每首远端曲目 ← 本地文件，点行可改；右上「套用」
struct AlbumPairView: View {
    var album: MusicAlbum
    var hit: AlbumHit
    var preloaded: [AlbumSong]?
    var meta: Bool, cover: Bool, lyrics: Bool
    var done: () -> Void
    @State private var pairs: [AlbumPair] = []
    @State private var loading = true
    @State private var busy: String?
    @State private var note: String?
    @Environment(\.colorScheme) private var scheme809   // 809 白底刮削警告黄字看不见，浅色改深橙、深底原黄
    private var warn809: Color { scheme809 == .dark ? Color.yellow : Color(red: 0.72, green: 0.42, blue: 0) }

    private func local(_ id: String?) -> MusicTrack? { id.flatMap { i in album.tracks.first { $0.id == i } } }
    private func fileName(_ t: MusicTrack) -> String { t.file.name }

    var body: some View {
        List { Group {
            Section {
                Text([hit.source, hit.title, hit.year.map { "\($0)" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 14)).foregroundStyle(.secondary)
            }
            if loading { HStack { Spacer(); ProgressView(); Spacer() } }
            else if pairs.isEmpty { Text("取不到这张专辑的曲目，换一个结果试试").foregroundStyle(.secondary) }
            ForEach(pairs.indices, id: \.self) { i in
                Menu {
                    Button("不配") { pairs[i].local = nil; pairs[i].ok = false; pairs[i].diff = nil }
                    ForEach(album.tracks, id: \.id) { t in
                        Button(fileName(t)) { pick(i, t) }
                    }
                } label: { pairRow(pairs[i]) }
                .buttonStyle(.plain)
            }
        }.glassRows() }.musicSheetPage785()   // 785 白页进白底/934 深页统一播放菜单 glass787
        .navigationTitle("配对曲目")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("套用") { apply() }.disabled(loading || busy != nil || !pairs.contains(where: \.ok))
            }
        }
        .disabled(busy != nil)
        .overlay { if let busy { ProgressView(busy).padding(20).background { MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 12, style: .continuous), clear: true) } } }
        .alert(note ?? "", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil; done() } })) { Button("好", role: .cancel) {} }
        .task {
            guard pairs.isEmpty else { return }
            var s = preloaded ?? []
            if s.isEmpty { s = await AlbumSrc.songs(hit) }
            pairs = AlbumPairing.pair(s, album.tracks)
            loading = false
        }
    }

    private func pairRow(_ p: AlbumPair) -> some View {
        let t = local(p.local)
        let warn = p.local != nil && !p.ok
        return HStack(spacing: 10) {
            Text("\(p.song.track)").font(.system(size: 14).monospacedDigit()).foregroundStyle(.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(p.song.title).font(.system(size: 16)).lineLimit(1)
                    if let d = p.song.duration { Text(MusicScrape.clock(d)).font(.system(size: 12)).foregroundStyle(.secondary) }
                }
                Text(t.map { "← " + fileName($0) } ?? "没有对应文件").font(.system(size: 12))
                    .foregroundStyle(warn ? warn809 : Color.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: p.ok ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(p.ok ? (scheme809 == .dark ? Color.green : Color(red: 0.05, green: 0.45, blue: 0.15)) : warn ? warn809 : Color.secondary)
        }
        .contentShape(Rectangle())
    }

    private func pick(_ i: Int, _ t: MusicTrack) {
        for j in pairs.indices where j != i && pairs[j].local == t.id { pairs[j].local = nil; pairs[j].ok = false; pairs[j].diff = nil }
        pairs[i].local = t.id
        pairs[i].diff = (pairs[i].song.duration != nil && t.duration != nil) ? abs(pairs[i].song.duration! - t.duration!) : nil
        pairs[i].ok = true      // 手动选的一律套用
    }

    private func apply() {
        let ps = pairs.filter { $0.ok && $0.local != nil }
        guard !ps.isEmpty else { return }
        let store = MusicStore.store(ofAlbum: album.id) ?? MusicStore.shared
        Task { @MainActor in
            var parts: [String] = []
            if meta {
                busy = "正在写入"
                for (n, p) in ps.enumerated() {
                    let h = MusicSongHit(id: hit.id + "-\(p.song.disc)-\(p.song.track)", title: p.song.title,
                                         artist: p.song.artist.isEmpty ? hit.artist : p.song.artist, album: hit.title,
                                         albumArtist: hit.artist, year: hit.year, track: p.song.track, disc: p.song.disc,
                                         art: nil, duration: p.song.duration, source: hit.source)
                    // 第一首带上同文件夹同专辑的其他歌（含没配上的），整张专辑不被拆开
                    _ = await store.applyScrape(p.local!, h, wholeAlbum: n == 0, withCover: false)
                }
                parts.append("元数据 \(ps.count) 首")
            }
            let newKey = store.tracks.first { $0.id == ps[0].local }?.albumKey ?? album.id
            if newKey != album.id { MusicScrapeJob.shared.noteMoved(album.id, newKey) }
            if cover {
                busy = "正在下载封面"
                if let u = hit.art, let name = await MusicStore.downloadArt(u, key: hit.id + ":" + hit.title) {
                    var all = store.tracks
                    for j in all.indices where all[j].albumKey == newKey { all[j].cover = name; all[j].coverManual = true }
                    store.tracks = all
                    store.save()
                    MusicPlayer.shared.refreshInfo(all.filter { $0.albumKey == newKey })
                    parts.append("封面")
                } else { parts.append("封面（这个来源没有）") }
            }
            if lyrics {
                var got = 0
                for (n, p) in ps.enumerated() {
                    while ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
                        busy = "手机温度偏高，暂停中（\(n)/\(ps.count)）"
                        try? await Task.sleep(nanoseconds: 20_000_000_000)
                    }
                    busy = "正在找歌词 \(n + 1)/\(ps.count)"
                    guard var t = store.tracks.first(where: { $0.id == p.local }) else { continue }
                    t.title = p.song.title
                    if !p.song.artist.isEmpty { t.artist = p.song.artist }
                    t.album = hit.title
                    if let d = p.song.duration { t.duration = d }
                    if let text = await MusicOnline.lyrics(t), !text.trimmed.isEmpty {
                        MusicPlayer.shared.setLyrics(p.local!, text); got += 1
                    }
                    try? await Task.sleep(nanoseconds: 800_000_000)
                }
                parts.append("歌词 \(got)/\(ps.count) 首")
            }
            busy = nil
            note = "已写入：" + parts.joined(separator: "、")
        }
    }
}
