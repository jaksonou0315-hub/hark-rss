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
    /// 1.23.225 流派 / BPM / 调性（SoundCloud、Beatport 有时给）
    var genre: String? = nil
    var bpm: Int? = nil
    var key: String? = nil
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
    /// 最多等 sec 秒，超时返回 nil（不等慢的那个任务结束）
    static func within<T: Sendable>(_ sec: Double, _ op: @escaping @Sendable () async -> T) async -> T? {
        await withTaskGroup(of: T?.self) { g in
            g.addTask { await op() }
            g.addTask { try? await Task.sleep(nanoseconds: UInt64(sec * 1_000_000_000)); return nil }
            let r = await g.next() ?? nil
            g.cancelAll()
            return r
        }
    }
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

    static func itunes(_ term: String, limit: Int = 15) async -> [MusicSongHit] {
        var out: [MusicSongHit] = []
        for country in ["cn", "us"] {
            var c = URLComponents(string: "https://itunes.apple.com/search")!
            c.queryItems = [.init(name: "term", value: term), .init(name: "entity", value: "song"),
                            .init(name: "limit", value: String(limit)), .init(name: "country", value: country)]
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

    static func musicBrainz(title: String, artist: String, album: String, limit: Int = 10) async -> [MusicSongHit] {
        let t = q(title)
        guard !t.isEmpty else { return [] }
        var query = "recording:\"\(t)\""
        let a = q(artist)
        if !a.isEmpty, a != "未知歌手" { query += " AND artist:\"\(a)\"" }
        var c = URLComponents(string: "https://musicbrainz.org/ws/2/recording")!
        c.queryItems = [.init(name: "query", value: query), .init(name: "fmt", value: "json"), .init(name: "limit", value: String(min(limit, 100)))]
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
        (s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s).lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }

    /// 935 已归一字符串直接比：原 near 每比一次两边都重跑繁→简 transform + folding，
    /// score 一首命中比 5 次、整专逐首查时是纯 CPU 浪费
    private static func nearNorm935(_ x: String, _ y: String, full: Int, part: Int) -> Int {
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        if x == y { return full }
        if x.contains(y) || y.contains(x) { return part }
        return 0
    }

    /// 标题 40、歌手 30、专辑 15；时长差 3 秒内 +25、8 秒内 +10、超过 15 秒 −30
    static func score(_ h: MusicSongHit, title: String, artist: String, album: String, duration: Double?) -> MusicSongHit {
        score935(h, titleNorm: norm(title), artist: artist, artistNorm: norm(artist),
                 album: album, albumNorm: norm(album), duration: duration)
    }
    /// 935 查询侧 norm 由调用方预计算一次，命中侧每字段只归一一次
    static func score935(_ h: MusicSongHit, titleNorm: String, artist: String, artistNorm: String,
                         album: String, albumNorm: String, duration: Double?) -> MusicSongHit {
        var h = h
        var s = nearNorm935(norm(h.title), titleNorm, full: 40, part: 25)
        if artist != "未知歌手" {
            s += max(nearNorm935(norm(h.artist), artistNorm, full: 30, part: 15),
                     nearNorm935(norm(h.albumArtist), artistNorm, full: 30, part: 15))
        }
        if !album.isEmpty { s += nearNorm935(norm(h.album), albumNorm, full: 15, part: 8) }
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
    static func search(term: String, title: String, artist: String, album: String, duration: Double?,
                       limit: Int = 15, mbTitle: String? = nil, mbArtist: String? = nil, manual: Bool = false) async -> [MusicSongHit] {
        // 1.23.225 多来源：按歌曲文字排固定顺序（中文 网易云→QQ→Apple→Deezer→MB；韩文 Bugs→Melon→Genie→VIBE→Apple→网易云→MB；
        // 其他 Apple→Deezer→MB→网易云；兜底 YouTube Music→SoundCloud→JioSaavn→Beatport）。
        // 自动：按顺序查，某一家出了确定的结果就停；手动：全部并发（每家最多等 8 秒），合并后按分数排，同分按来源顺序。
        let q = term.trimmed.isEmpty ? title : term
        let names = await MainActor.run { LyricSrc.artistWant(artist) }
        let o = MetaSrc.order(title + " " + artist + " " + album, title: mbTitle ?? title, artist: mbArtist ?? artist)
        let fns = o.main + o.fallback
        let titleNorm935 = norm(title), artistNorm935 = norm(artist), albumNorm935 = norm(album)
        func rank(_ hs: [MusicSongHit]) -> [MusicSongHit] {
            hs.map { h in
                // 歌手是别名（含繁简）也算对上
                let alias = artist != "未知歌手" && (names.contains(LyricSrc.normName(h.artist)) || LyricSrc.split(h.artist).contains { names.contains(LyricSrc.normName($0)) })
                return score935(h, titleNorm: titleNorm935, artist: alias ? h.artist : artist,
                                artistNorm: alias ? norm(h.artist) : artistNorm935,
                                album: album, albumNorm: albumNorm935, duration: duration)
            }
        }
        var all: [MusicSongHit] = []
        if manual {
            all = await withTaskGroup(of: (Int, [MusicSongHit]).self) { g in
                for (i, f) in fns.enumerated() { g.addTask { (i, await within(8) { await f(q, limit) } ?? []) } }
                var r: [(Int, [MusicSongHit])] = []
                for await x in g { r.append(x) }
                return r.sorted { $0.0 < $1.0 }.flatMap(\.1)
            }
            all = rank(all)
        } else {
            for f in fns {
                let hs = rank(await within(10) { await f(q, limit) } ?? [])
                all += hs
                if hs.contains(where: confident) { break }
            }
        }
        return all.enumerated().sorted { a, b in
            a.element.score != b.element.score ? a.element.score > b.element.score
                : (a.element.diff ?? 99) != (b.element.diff ?? 99) ? (a.element.diff ?? 99) < (b.element.diff ?? 99) : a.offset < b.offset
        }.map(\.element)
    }
}

extension MusicStore {
    /// 写入刮削结果。wholeAlbum：同文件夹同专辑的其他歌一起改专辑名、专辑艺人、年份和封面。
    /// withCover = false 时不动封面（整张专辑刮削时封面最后统一处理）。
    func applyScrape(_ id: String, _ h: MusicSongHit, wholeAlbum: Bool, withCover: Bool = true, meta: Bool = true) async -> Bool {
        if let o = MusicStore.store(ofTrack: id), o !== self { return await o.applyScrape(id, h, wholeAlbum: wholeAlbum, withCover: withCover, meta: meta) }
        var coverName: String?
        if withCover, let u = h.art { coverName = await Self.downloadArt(u, key: h.id + ":" + h.album) }
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return false }
        var all = tracks
        let old = all[i]
        // 只换封面：不动歌名、歌手、专辑
        if !meta {
            guard let c = coverName else { return false }
            var touched935: [MusicTrack] = []
            for j in all.indices where j == i || (wholeAlbum && all[j].folderId == old.folderId && all[j].albumKey == old.albumKey) {
                all[j].cover = c; all[j].coverManual = true
                touched935.append(all[j])
            }
            tracks = all
            save()
            MusicPlayer.shared.refreshInfo(touched935)   // 935 原整表 filter 找刚改的几首
            return true
        }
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
        if let g = h.genre, !g.isEmpty { all[i].genre = g }   // 1.23.225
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

    /// 935 整专刮削批量写入：一次 id 索引 + 一次整表复制/发布/落盘。
    /// 原逐首 applyScrape 每首整表复制 O(K×N)、每首触发 tracks didSet（派生失效/拼音/别名/地区全重排）。
    /// 语义与逐首 applyScrape(wholeAlbum: false, withCover: false, meta: true) 一致，返回改到的曲目（picks 顺序）。
    @discardableResult
    func applyScrapeBatch935(_ picks: [(String, MusicSongHit)]) -> [MusicTrack] {
        guard !picks.isEmpty else { return [] }
        var pos935: [String: Int] = [:]
        for (i, t) in tracks.enumerated() where pos935[t.id] == nil { pos935[t.id] = i }
        var all = tracks
        var touched935: [MusicTrack] = []
        for (id, h) in picks {
            guard let i = pos935[id] else { continue }
            all[i].title = h.title
            if !h.artist.isEmpty { all[i].artist = h.artist }
            if let g = h.genre, !g.isEmpty { all[i].genre = g }
            if let n = h.track, n > 0 { all[i].track = n }
            if let n = h.disc, n > 0 { all[i].disc = n }
            if !h.album.isEmpty { all[i].album = h.album }
            if !h.albumArtist.isEmpty { all[i].albumArtist = h.albumArtist }
            if let y = h.year { all[i].year = y }
            all[i].tagged = true
            all[i].metaManual = true
            touched935.append(all[i])
        }
        guard !touched935.isEmpty else { return [] }
        tracks = all
        save()
        MusicPlayer.shared.refreshInfo(touched935)
        return touched935
    }

    /// 下载封面缩成 600px 存本机，返回文件名（Cover Art Archive 没图时返回 nil）
    static func downloadArt(_ u: URL, key: String) async -> String? {
        var r = URLRequest(url: u, timeoutInterval: 20)
        r.setValue(MusicScrape.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let name = Hash.md5("scrape:" + key) + ".jpg"
        let url935 = coverDir.appendingPathComponent(name)
        // 935 缩图+写盘都在后台（原写盘在主线程）
        let ok935 = await Task.detached(priority: .utility, operation: { () -> Bool in
            guard let jpg = MusicStore.shrinkArt(d) else { return false }
            return (try? jpg.write(to: url935)) != nil
        }).value
        return ok935 ? name : nil
    }
}

// MARK: - 整张专辑刮削（用户点了才跑）：一首一首查，限速，手机过热时暂停；时长对不上的不套用

@MainActor
final class MusicScrapeJob: ObservableObject {
    static let shared = MusicScrapeJob()
    @Published private(set) var albumId: String?
    /// 933 正在刮的是哪张（别专灰钮/离页胶囊写明原因，不只灰着）
    @Published private(set) var albumTitle933 = ""
    @Published private(set) var progress = ""
    /// 刮削后专辑名变了：旧专辑 id → 新 id（专辑页据此继续显示）
    @Published private(set) var moved: [String: String] = [:]
    private var task: Task<Void, Never>?

    func cancel() {
        guard albumId != nil else { return }
        task?.cancel()
        MusicToast851.shared.show("正在停止刮削「\(albumTitle933)」…")   // 933 停止有反馈，结果汇总随后到
    }
    /// 1.23.226 手动整张专辑套用后专辑名变了
    func noteMoved(_ old: String, _ new: String) { moved[old] = new }

    func run(_ a: MusicAlbum, meta: Bool = true, cover: Bool = true, lyrics: Bool = false) {
        guard albumId == nil else {
            // 933 别专点刮削不再静默：明说谁在刮
            MusicToast851.shared.show("「\(albumTitle933)」正在刮削，完成后才能刮另一张", seconds: 3.5)
            return
        }
        albumId = a.id
        albumTitle933 = a.title
        progress = "准备中"
        MusicToast851.shared.show("开始刮削「\(a.title)」，可离开本页，进度在底部胶囊")   // 933 离页有进度/结果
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
                guard meta || cover else { picks.append((t.id, MusicSongHit(id: t.id, title: t.title, artist: t.artist, album: "", albumArtist: "", source: ""))); continue }
                let hits = await MusicScrape.search(term: [t.title, t.artist].joined(separator: " "), title: t.title,
                                                    artist: t.artist, album: t.album, duration: t.duration)
                if let best = hits.first, MusicScrape.confident(best) { picks.append((t.id, best)) } else { unsure.append(t.title) }
            }
            // 专辑名 / 专辑艺人 / 年份按多数票统一，避免一张专辑被拆开
            func top<T: Hashable>(_ xs: [T]) -> T? { Dictionary(xs.map { ($0, 1) }, uniquingKeysWith: +).max { $0.value < $1.value }?.key }
            let album = top(picks.map { $0.1.album }.filter { !$0.isEmpty })
            let albumArtist = top(picks.map { $0.1.albumArtist }.filter { !$0.isEmpty })
            let year = top(picks.compactMap { $0.1.year })
            let store = MusicStore.store(ofAlbum: a.id) ?? MusicStore.shared
            // 935 整专一次批量写入（原逐首整表复制+发布，K 首 × N 全库）
            var touched935: [MusicTrack] = []
            if meta {
                let batch935 = picks.map { p -> (String, MusicSongHit) in
                    var h = p.1
                    if let album { h.album = album }
                    if let albumArtist { h.albumArtist = albumArtist }
                    if let year { h.year = year }
                    return (p.0, h)
                }
                touched935 = store.applyScrapeBatch935(batch935)
            }
            // 封面：专辑原来没有封面才补（文件自带 / 文件夹里的封面优先）
            let coverSrc = picks.first { $0.1.album == album && $0.1.art != nil }?.1 ?? picks.first { $0.1.art != nil }?.1
            // 935 单遍扫全库同时定资格与待补下标（原 first+contains+整表三遍）；meta 关时 touched 为空按原口径查首曲
            let firstTrack935 = picks.first.flatMap { p in
                meta ? touched935.first(where: { $0.id == p.0 }) : store.tracks.first(where: { $0.id == p.0 })
            }
            if let t = firstTrack935, cover, let h = coverSrc, let u = h.art {
                var need935: [Int] = []
                var hasCover935 = false
                for (j, x) in store.tracks.enumerated() where x.albumKey == t.albumKey {
                    if x.cover != nil { hasCover935 = true; break }
                    need935.append(j)
                }
                if !hasCover935, let name = await MusicStore.downloadArt(u, key: h.id + ":" + h.album) {
                    var all = store.tracks
                    // 下载期间曲库可能变了：下标按 id 复核，不对就整表按 key 补（口径不变）
                    if need935.allSatisfy({ $0 < all.count && all[$0].albumKey == t.albumKey && all[$0].cover == nil }) {
                        for j in need935 { all[j].cover = name }
                    } else {
                        for j in all.indices where all[j].albumKey == t.albumKey && all[j].cover == nil { all[j].cover = name }
                    }
                    store.tracks = all
                    store.save()
                }
            }
            if let nk = firstTrack935?.albumKey, nk != a.id { moved[a.id] = nk }
            // 1.23.226 歌词开：逐首查（用匹配到的曲名 / 歌手），限速
            var lyr = 0
            let touchedById935 = Dictionary(touched935.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            if lyrics {
                for (n, p) in picks.enumerated() {
                    if Task.isCancelled { break }
                    while ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue, !Task.isCancelled {
                        progress = "手机温度偏高，暂停中（歌词 \(n)/\(picks.count)）"
                        try? await Task.sleep(nanoseconds: 20_000_000_000)
                    }
                    progress = "正在找歌词 \(n + 1)/\(picks.count)"
                    // 935 按 id 查表（原逐首全库 first 线性扫 O(K×N)）；批量写入结果已含新标题/歌手
                    guard var t = touchedById935[p.0] ?? store.tracks.first(where: { $0.id == p.0 }) else { continue }
                    if !p.1.title.isEmpty { t.title = p.1.title }
                    if !p.1.artist.isEmpty { t.artist = p.1.artist }
                    if let text = await MusicOnline.lyrics(t), !text.trimmed.isEmpty { MusicPlayer.shared.setLyrics(t.id, text); lyr += 1 }
                    try? await Task.sleep(nanoseconds: 800_000_000)
                }
            }
            var msg = meta || cover ? "匹配并写入 \(picks.count) 首" : "歌词找到 \(lyr)/\(picks.count) 首"
            if lyrics && (meta || cover) { msg += "，歌词 \(lyr) 首" }
            if !unsure.isEmpty { msg += "；\(unsure.count) 首不确定（时长或名字对不上），没有改，可在播放页「刮削元数据」手动选" }
            if Task.isCancelled { msg = "已停止。" + msg }
            // 933 离开专辑页也收到结果（原只在专辑页 alert，离页丢失）
            MusicToast851.shared.show("刮削「\(a.title)」：\(msg)", seconds: 6)
            albumId = nil
            albumTitle933 = ""
            progress = ""
        }
    }
}

/// 刮削元数据（播放页 …）：第一页选刮削内容 + 自动刮削 / 手动搜索；第二页是各来源的结果，底部搜索框
struct MusicScrapeSheet: View {
    var track: MusicTrack
    @Environment(\.dismiss) private var dismiss
    @AppStorage("music.scrape.meta") private var wantMeta = true
    @AppStorage("music.scrape.cover") private var wantCover = true
    @AppStorage("music.scrape.lyrics") private var wantLyrics = false
    @AppStorage("music.scrape.limit") private var limit = 20
    private let wholeAlbum = false
    @State private var manual = false
    @State private var autoRunning = false
    @State private var note: String?
    @State private var changed = false

    private var nothing: Bool { !wantMeta && !wantCover && !wantLyrics }
    private var cur: MusicTrack { MusicStore.track(track.id) ?? track }

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    HStack(spacing: 13) {
                        MusicCover(cover: cur.cover, size: 50, corner: 12)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(cur.title).font(.system(size: 19, weight: .semibold)).lineLimit(1)
                            Text(cur.artist).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                            if let d = cur.duration { Text(MusicScrape.clock(d)).font(.system(size: 14)).foregroundStyle(.tertiary) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("刮削内容") {
                    Toggle("元数据（标题、艺术家、专辑）", isOn: $wantMeta)
                    Toggle("封面", isOn: $wantCover)
                    Toggle("歌词", isOn: $wantLyrics)
                }
                Section {
                    Button { runAuto() } label: {
                        HStack {
                            Label("自动刮削", systemImage: "wand.and.stars")
                            if autoRunning { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(nothing || autoRunning)
                    Button { manual = true } label: { Label("手动搜索", systemImage: "magnifyingglass") }
                        .disabled(nothing || autoRunning)
                    Picker(selection: $limit) {
                        ForEach([5, 10, 20, 30, 50], id: \.self) { Text("\($0)").tag($0) }
                    } label: { Label("每个源结果上限", systemImage: "list.number") }
                } footer: {
                    if let note { Text(note) }
                }
            }.glassRows() }.musicSheetPage785()   // 785 白页进白底/934 深页统一播放菜单 glass787
            .navigationTitle("刮削元数据")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(changed ? "完成" : "取消") { dismiss() } } }
            .navigationDestination(isPresented: $manual) {
                MusicScrapeResults(track: cur, meta: wantMeta, cover: wantCover, lyrics: wantLyrics,
                                   limit: limit, wholeAlbum: wholeAlbum, changed: $changed) { dismiss() }
            }
        }
    }

    private func runAuto() {
        let t = cur
        autoRunning = true
        note = nil
        Task {
            var done: [String] = [], miss: [String] = []
            if wantMeta || wantCover {
                let hits = await MusicScrape.search(term: [t.title, t.artist == "未知歌手" ? "" : t.artist].joined(separator: " "),
                                                    title: t.title, artist: t.artist, album: t.album, duration: t.duration, limit: limit)
                if let best = hits.first(where: MusicScrape.confident) {
                    let ok = await MusicStore.shared.applyScrape(t.id, best, wholeAlbum: wholeAlbum, withCover: wantCover, meta: wantMeta)
                    if ok {
                        if wantMeta { done.append("元数据") }
                        if wantCover { done.append(best.art == nil ? "（没有封面）" : "封面") }
                    } else { miss.append(wantMeta ? "元数据" : "封面") }
                } else {
                    if wantMeta { miss.append("元数据") }
                    if wantCover { miss.append("封面") }
                }
            }
            if wantLyrics {
                if let text = await MusicOnline.lyrics(t), !text.trimmed.isEmpty {
                    MusicPlayer.shared.setLyrics(t.id, text); done.append("歌词")
                } else { miss.append("歌词") }
            }
            if !done.isEmpty { changed = true }
            var parts: [String] = []
            if !done.isEmpty { parts.append("已写入：" + done.joined(separator: "、")) }
            if !miss.isEmpty { parts.append("没找到对得上的：" + miss.joined(separator: "、") + "，可以用手动搜索自己挑") }
            note = parts.joined(separator: "。") + "。"
            autoRunning = false
        }
    }
}

/// 手动搜索结果：歌词（LRCLIB / 歌词 API）在前，元数据（Apple Music / MusicBrainz）按分数排
struct MusicScrapeResults: View {
    var track: MusicTrack
    var meta: Bool
    var cover: Bool
    var lyrics: Bool
    var limit: Int
    var wholeAlbum: Bool
    @Binding var changed: Bool
    var close: () -> Void
    @Environment(\.dismiss) private var back
    @State private var q = ""
    @State private var lyricHits: [MusicLyricHit] = []
    @State private var hits: [MusicSongHit] = []
    @State private var loading = false
    @State private var searched = false
    @State private var applying = false
    @State private var applied: Set<String> = []
    @State private var failed = false
    @Environment(\.colorScheme) private var scheme809   // 809 白底状态绿/橙字加深，深底原系统色
    private var green809: Color { scheme809 == .dark ? Color.green : Color(red: 0.05, green: 0.45, blue: 0.15) }
    private var orange809: Color { scheme809 == .dark ? Color.orange : Color(red: 0.72, green: 0.38, blue: 0) }

    var body: some View {
        List { Group {
            if loading {
                HStack { Spacer(); ProgressView(); Spacer() }
            } else if searched && hits.isEmpty && lyricHits.isEmpty {
                Text("没有找到，换个关键词试试").foregroundStyle(.secondary)
            }
            if !loading, (meta || cover), !hits.isEmpty, !hits.contains(where: MusicScrape.confident) {
                Label("时长都对不上，结果不确定，请自己确认是不是同一首", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 13)).foregroundStyle(orange809)
            }
            ForEach(lyricHits) { h in
                Button { MusicPlayer.shared.setLyrics(track.id, h.text); applied.insert(h.id); changed = true } label: {
                    row(art: nil, title: h.title.isEmpty ? track.title : h.title,
                        sub: ([h.artist, h.album].filter { !$0.isEmpty } + ["找到\(h.synced ? "逐行" : "")歌词，共 \(h.lines) 行"]).joined(separator: " · "),
                        source: h.source, time: h.duration.map(MusicScrape.clock), done: applied.contains(h.id))
                }
                .buttonStyle(.plain)
            }
            ForEach(hits) { h in
                Button { apply(h) } label: {
                    row(art: h.art, title: h.title, sub: [h.artist, h.album].filter { !$0.isEmpty }.joined(separator: " · "),
                        source: h.source, time: h.duration.map(MusicScrape.clock), done: applied.contains(h.id), diff: h.diff)
                }
                .buttonStyle(.plain)
            }
        }.glassRows() }.musicSheetPage785()   // 785 白页进白底/934 深页统一播放菜单 glass787
        .navigationTitle("刮削元数据")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(changed ? "完成" : "取消") { close() } }
            ToolbarItem(placement: .confirmationAction) { Button("返回") { back() } }
        }
        .searchable(text: $q, placement: Device.isPad ? .navigationBarDrawer(displayMode: .always) : .automatic, prompt: "歌名、歌手")
        .tint(.textSelection833)   // 833 搜索框选区深蓝可见
        .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        // 808 不再 tint(.primary)（工具栏解析成白）；取消钮随 musicSheetPage785 宿主 tint：白页黑、深页白
        .onSubmit(of: .search) { search() }
        .disabled(applying)
        .overlay { if applying { ProgressView("正在写入").padding(20).background { MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 12, style: .continuous), clear: true) } } }
        .alert("写入失败（没有封面，或这首歌已不在音乐库里）", isPresented: $failed) { Button("好", role: .cancel) {} }
        .task {
            guard !searched, q.isEmpty else { return }
            let a = track.artist == "未知歌手" ? "" : track.artist
            q = [a, track.title].filter { !$0.isEmpty }.joined(separator: " - ")
            search()
        }
    }

    private func row(art: URL?, title: String, sub: String, source: String, time: String?, done: Bool, diff: Double? = nil) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let art {
                    AsyncImage(url: URL(string: art.absoluteString.replacingOccurrences(of: "600x600bb", with: "100x100bb").replacingOccurrences(of: "front-500", with: "front-250"))) { img in
                        img.resizable().scaledToFill()
                    } placeholder: { Color(white: 0.2) }
                } else {
                    ZStack { Color(white: 0.2); Image(systemName: "music.note").foregroundStyle(.secondary) }
                }
            }
            .frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 16)).lineLimit(1)
                Text(sub).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 8) {
                    Text(source).foregroundStyle(green809)
                    if done { Label("已写入", systemImage: "checkmark.circle.fill").foregroundStyle(Color.primary) }   // 785 随弹窗浅/深翻色（原写死白，白底刮削看不见）
                }
                .font(.system(size: 14))
            }
            Spacer(minLength: 4)
            if let time { Text(time).font(.system(size: 14)).monospacedDigit().foregroundStyle(.secondary) }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func search() {
        let term = q.trimmed
        guard !term.isEmpty else { return }
        loading = true
        // 搜索词没改就按本地歌名 / 歌手查 MusicBrainz，改了就整句当歌名
        let a = track.artist == "未知歌手" ? "" : track.artist
        let untouched = term == [a, track.title].filter { !$0.isEmpty }.joined(separator: " - ")
        let plain = term.replacingOccurrences(of: " - ", with: " ")
        let wantLy = lyrics, wantMd = meta || cover, lim = limit, t = track
        let ctitle = untouched ? t.title : plain, cartist = untouched ? a : ""
        Task {
            async let ly = Self.lyricsFound(wantLy, plain, lim, ctitle, cartist, t)
            async let md = Self.metaFound(wantMd, plain, lim, ctitle, cartist, t)
            let l = await ly, m = await md
            lyricHits = l
            hits = cover && !meta ? m.filter { $0.art != nil } : m
            loading = false
            searched = true
        }
    }

    private static func lyricsFound(_ on: Bool, _ term: String, _ limit: Int, _ title: String, _ artist: String, _ t: MusicTrack) async -> [MusicLyricHit] {
        guard on else { return [] }
        async let a = MusicOnline.lrclibSearch(term, limit: limit)
        async let b = MusicOnline.customLyricsHit(title: title, artist: artist, album: t.album, duration: t.duration)
        async let c = LyricSrc.manual(term)   // 1.23.224 网易云 / QQ / 酷狗 / Bugs / Genius
        let x = await a, y = await b, z = await c
        return (y.map { [$0] } ?? []) + z + x
    }

    private static func metaFound(_ on: Bool, _ term: String, _ limit: Int, _ title: String, _ artist: String, _ t: MusicTrack) async -> [MusicSongHit] {
        guard on else { return [] }
        return await MusicScrape.search(term: term, title: t.title, artist: t.artist, album: t.album, duration: t.duration,
                                        limit: limit, mbTitle: title, mbArtist: artist, manual: true)
    }

    private func apply(_ h: MusicSongHit) {
        applying = true
        Task {
            let ok = await MusicStore.shared.applyScrape(track.id, h, wholeAlbum: wholeAlbum, withCover: cover, meta: meta)
            applying = false
            if ok { applied.insert(h.id); changed = true; close() } else { failed = true }   // 1.23.209：点选即写入并关掉，不用再点确认
        }
    }
}

/// 播放页「前往艺术家 / 专辑」用的 sheet 项
struct MusicGoto: Identifiable {
    let id = UUID()
    var route: MusicRoute
}
