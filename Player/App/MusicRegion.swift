import SwiftUI

// MARK: - 1.23.62 音乐地区分类（用户 2026-12-07 要求）
// 音乐主页一排可横滑的地区：华语（可再分国语 / 粤语）、K-Pop、J-Pop、T-Pop、V-Pop、欧美、拉丁、印度、动漫歌曲、其他；空的不显示。
// 按歌手归类（同一歌手含合并的别名一致），专辑 / 歌曲自己的流派标签可以覆盖。
// 判定顺序：手动（歌手页 / 专辑 ⋯ › 修改分类）> 文件自带流派标签 > 文件夹路径 > 歌手 / 专辑 / 歌名的文字
//          > 歌手别名查询时顺带记下的 Apple Music 流派（不额外联网）> 拉丁字母默认欧美。
// 全部在后台算，结果存本机，启动时先用上次的结果。

enum MusicRegion: String, CaseIterable, Codable, Hashable {
    case cpop, kpop, jpop, tpop, vpop, west, latin, india, anime, other
    var title: String {
        switch self {
        case .cpop: "华语"; case .kpop: "K-Pop"; case .jpop: "J-Pop"; case .tpop: "T-Pop"; case .vpop: "V-Pop"
        case .west: "欧美"; case .latin: "拉丁"; case .india: "印度"; case .anime: "动漫歌曲"; case .other: "其他"
        }
    }
    var subtitle: String {
        switch self {
        case .cpop: "C-Pop"; case .kpop: "韩语"; case .jpop: "日语"; case .tpop: "泰语"; case .vpop: "越南语"
        case .west: "Western"; case .latin: "Latin"; case .india: "Bollywood"; case .anime: "Anime"; case .other: "Other"
        }
    }
    var colors: [Color] {
        switch self {
        case .cpop: [Color(red: 0.86, green: 0.18, blue: 0.22), Color(red: 0.98, green: 0.55, blue: 0.20)]
        case .kpop: [Color(red: 0.93, green: 0.30, blue: 0.62), Color(red: 0.55, green: 0.33, blue: 0.95)]
        case .jpop: [Color(red: 0.98, green: 0.45, blue: 0.55), Color(red: 0.99, green: 0.75, blue: 0.80)]
        case .tpop: [Color(red: 0.15, green: 0.42, blue: 0.85), Color(red: 0.85, green: 0.22, blue: 0.30)]
        case .vpop: [Color(red: 0.90, green: 0.20, blue: 0.15), Color(red: 0.98, green: 0.80, blue: 0.15)]
        case .west: [Color(red: 0.20, green: 0.35, blue: 0.80), Color(red: 0.25, green: 0.70, blue: 0.90)]
        case .latin: [Color(red: 0.95, green: 0.50, blue: 0.10), Color(red: 0.20, green: 0.70, blue: 0.40)]
        case .india: [Color(red: 0.98, green: 0.55, blue: 0.15), Color(red: 0.10, green: 0.55, blue: 0.30)]
        case .anime: [Color(red: 0.40, green: 0.30, blue: 0.95), Color(red: 0.25, green: 0.80, blue: 0.85)]
        case .other: [Color(white: 0.45), Color(white: 0.65)]
        }
    }
}

/// 华语再分：国语 / 粤语
enum MusicCSub: String, CaseIterable, Codable, Hashable {
    case mandarin, cantonese
    var title: String { self == .mandarin ? "国语" : "粤语" }
}

/// 一首歌的分类结果；存成 "cpop" / "cpop.cantonese" 这种短字符串
struct RegionTag: Hashable {
    var region: MusicRegion
    var sub: MusicCSub? = nil
    var code: String { sub.map { region.rawValue + "." + $0.rawValue } ?? region.rawValue }
    init(_ r: MusicRegion, _ s: MusicCSub? = nil) { region = r; sub = r == .cpop ? s : nil }
    init?(code: String) {
        let p = code.split(separator: ".").map(String.init)
        guard let r = p.first.flatMap(MusicRegion.init(rawValue:)) else { return nil }
        self.init(r, p.count > 1 ? MusicCSub(rawValue: p[1]) : nil)
    }
    var title: String { sub.map { region.title + " · " + $0.title } ?? region.title }
}

// MARK: - 判定规则（纯函数，后台线程可用）

enum RegionGuess {
    /// 流派标签 / Apple Music 流派里的关键词（小写 contains）。先具体后笼统。
    private static let genreRules: [(RegionTag, [String])] = [
        (RegionTag(.anime), ["anime", "anison", "アニメ", "动漫", "動漫", "动画", "動畫", "acg", "vocaloid", "ボカロ", "game music", "游戏音乐"]),
        (RegionTag(.kpop), ["k-pop", "kpop", "k pop", "korean", "k-indie", "k-rock", "k-ballad", "k-hip", "韩语", "韓語", "韩国", "韓國", "韩流", "가요"]),
        (RegionTag(.jpop), ["j-pop", "jpop", "j pop", "j-rock", "jrock", "japanese", "city pop", "enka", "演歌", "日语", "日語", "日本", "邦楽"]),
        (RegionTag(.cpop, .cantonese), ["cantopop", "cantonese", "canto-pop", "粤语", "粵語", "广东", "廣東", "港乐", "港樂"]),
        (RegionTag(.cpop, .mandarin), ["mandopop", "mandarin", "国语", "國語", "普通话", "普通話"]),
        (RegionTag(.cpop), ["c-pop", "cpop", "chinese", "华语", "華語", "中文", "taiwanese", "台语", "台語", "闽南", "閩南", "hokkien", "国风", "國風", "中国风", "中國風"]),
        (RegionTag(.tpop), ["t-pop", "tpop", "thai", "泰语", "泰語", "泰国", "泰國", "luk thung", "ลูกทุ่ง"]),
        (RegionTag(.vpop), ["v-pop", "vpop", "vietnam", "越南", "nhạc"]),
        (RegionTag(.latin), ["latin", "reggaeton", "reggaetón", "salsa", "bachata", "cumbia", "bossa", "merengue", "tango", "flamenco", "拉丁", "música"]),
        (RegionTag(.india), ["bollywood", "indian", "filmi", "bhangra", "punjabi", "tamil", "telugu", "hindi", "宝莱坞", "寶萊塢", "印度"]),
    ]
    /// 文件夹名里另外认的词（只在路径里用）
    private static let pathExtra: [(RegionTag, [String])] = [
        (RegionTag(.west), ["欧美", "歐美", "英文歌", "英文", "western", "billboard"]),
        (RegionTag(.cpop), ["华语", "華語", "中文歌", "内地", "內地", "台湾", "台灣", "流行华语"]),
        (RegionTag(.kpop), ["韩语", "韓語", "韩国", "韓國", "韩文"]),
        (RegionTag(.jpop), ["日语", "日語", "日本", "日文"]),
    ]

    static func fromGenre(_ s: String?) -> RegionTag? {
        guard let s = s?.trimmed.lowercased(), !s.isEmpty else { return nil }
        for (t, ks) in genreRules where ks.contains(where: { s.contains($0) }) { return t }
        return nil
    }
    static func fromPath(_ s: String) -> RegionTag? {
        let l = s.lowercased()
        // 只看文件夹部分，按词边界粗略过滤：拉丁关键词要两边不是字母
        for (t, ks) in genreRules + pathExtra {
            for k in ks where contains(l, k) { return t }
        }
        return nil
    }
    private static func contains(_ s: String, _ k: String) -> Bool {
        guard k.unicodeScalars.allSatisfy({ $0.isASCII }) else { return s.contains(k) }
        var from = s.startIndex
        while let r = s.range(of: k, range: from..<s.endIndex) {
            let before = r.lowerBound == s.startIndex ? nil : s[s.index(before: r.lowerBound)]
            let after = r.upperBound == s.endIndex ? nil : s[r.upperBound]
            if !(before?.isLetter ?? false) && !(after?.isLetter ?? false) { return true }
            from = r.upperBound
        }
        return false
    }

    enum Script { case hangul, kana, thai, viet, indic, han, latin }
    /// 一段文字里出现了哪些文字
    static func scripts(_ s: String) -> Set<Script> {
        var out = Set<Script>()
        for u in s.unicodeScalars {
            let v = u.value
            switch v {
            case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F: out.insert(.hangul)
            case 0x3040...0x30FF, 0x31F0...0x31FF: out.insert(.kana)
            case 0x0E00...0x0E7F: out.insert(.thai)
            case 0x0900...0x0DFF: out.insert(.indic)
            case 0x4E00...0x9FFF, 0x3400...0x4DBF: out.insert(.han)
            case 0x1EA0...0x1EF9, 0x01A0, 0x01A1, 0x01AF, 0x01B0, 0x0110, 0x0111: out.insert(.viet)   // ạ ả ấ … ơ ư đ
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: out.insert(.latin)
            default: break
            }
        }
        return out
    }
}

// MARK: - 存储与后台计算

@MainActor
final class MusicRegions: ObservableObject {
    static let shared = MusicRegions()

    /// 歌名 id → 分类代码
    @Published private(set) var byTrack: [String: String] = [:]
    private let artistKey = "music.region.artist"   // 歌手主名小写 → 代码
    private let albumKey = "music.region.album"     // 专辑 key → 代码
    private(set) var manualArtist: [String: String]
    private(set) var manualAlbum: [String: String]
    private var task: Task<Void, Never>?
    private static var file: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("music-regions.json")
    }

    private init() {
        manualArtist = (UserDefaults.standard.dictionary(forKey: artistKey) as? [String: String]) ?? [:]
        manualAlbum = (UserDefaults.standard.dictionary(forKey: albumKey) as? [String: String]) ?? [:]
        if let d = try? Data(contentsOf: Self.file), let m = try? JSONDecoder().decode([String: String].self, from: d) { byTrack = m }
    }

    func tag(_ t: MusicTrack) -> RegionTag? { byTrack[t.id].flatMap(RegionTag.init(code:)) }

    /// 一张专辑的分类：多数歌的分类
    func tag(album a: MusicAlbum) -> RegionTag? {
        var c: [String: Int] = [:]
        for t in a.tracks { if let x = byTrack[t.id] { c[x, default: 0] += 1 } }
        return c.max { $0.value < $1.value }.flatMap { RegionTag(code: $0.key) }
    }
    func tag(artist name: String) -> RegionTag? {
        let albums = MusicStore.shared.albums.filter { $0.artist == name }
        var c: [String: Int] = [:]
        for a in albums { for t in a.tracks { if let x = byTrack[t.id] { c[x, default: 0] += 1 } } }
        return c.max { $0.value < $1.value }.flatMap { RegionTag(code: $0.key) }
    }
    func manualTag(artist name: String) -> RegionTag? { manualArtist[name.lowercased()].flatMap(RegionTag.init(code:)) }
    func manualTag(album key: String) -> RegionTag? { manualAlbum[key].flatMap(RegionTag.init(code:)) }

    /// nil = 改回自动
    func setArtist(_ name: String, _ t: RegionTag?) {
        manualArtist[name.lowercased()] = t?.code
        UserDefaults.standard.set(manualArtist, forKey: artistKey)
        schedule(delay: 0)
    }
    func setAlbum(_ key: String, _ t: RegionTag?) {
        manualAlbum[key] = t?.code
        UserDefaults.standard.set(manualAlbum, forKey: albumKey)
        schedule(delay: 0)
    }

    /// 片库变了：防抖后在后台重算
    func schedule(delay: Double = 2) {
        task?.cancel()
        task = Task { @MainActor in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            await MenuGate.waitClosed()
            let store = MusicStore.shared
            // 主线程只做快照（别名表、专辑 key 是主线程的东西）
            let ins: [RegionInput] = store.musicTracks.map { t in
                RegionInput(id: t.id, artist: ArtistAlias.canon(MusicCoverSearch.cleanArtist(t.albumArtistName)).lowercased(), albumKey: t.albumKey,
                            names: [t.albumArtistName, t.artist], album: t.albumTitle, title: t.title, genre: t.genre,
                            path: (t.file.path.contains("/") ? (t.file.path as NSString).deletingLastPathComponent : "") + "/" + (t.dir ?? ""))
            }
            var itunes: [String: String] = [:]
            for (k, v) in (UserDefaults.standard.dictionary(forKey: ArtistAlias.genreKey) as? [String: String]) ?? [:] {
                itunes[ArtistAlias.canon(k).lowercased()] = v
            }
            let ma = manualArtist, mb = manualAlbum
            let result = await Task.detached(priority: .utility) { RegionCompute.run(ins, manualArtist: ma, manualAlbum: mb, itunes: itunes) }.value
            guard !Task.isCancelled else { return }
            if result != byTrack {
                await MenuGate.waitClosed()
                byTrack = result
                let f = Self.file
                Task.detached(priority: .background) { if let d = try? JSONEncoder().encode(result) { try? d.write(to: f, options: .atomic) } }
            }
        }
    }
}

struct RegionInput: Sendable {
    var id: String
    var artist: String          // 主名小写
    var albumKey: String
    var names: [String]
    var album: String
    var title: String
    var genre: String?
    var path: String
}

enum RegionCompute {
    static func run(_ ins: [RegionInput], manualArtist: [String: String], manualAlbum: [String: String], itunes: [String: String]) -> [String: String] {
        struct Votes { var genre: [RegionTag: Int] = [:]; var path: [RegionTag: Int] = [:]; var script: [RegionGuess.Script: Int] = [:]; var subs: [MusicCSub: Int] = [:] }
        var byArtist: [String: Votes] = [:]
        var albumGenre: [String: [RegionTag: Int]] = [:]
        var albumCount: [String: Int] = [:]
        var pathMemo: [String: RegionTag?] = [:]
        for t in ins {
            autoreleasepool {
                var v = byArtist[t.artist] ?? Votes()
                if let g = RegionGuess.fromGenre(t.genre) {
                    v.genre[RegionTag(g.region), default: 0] += 1
                    if let s = g.sub { v.subs[s, default: 0] += 1 }
                    albumGenre[t.albumKey, default: [:]][g, default: 0] += 1
                }
                albumCount[t.albumKey, default: 0] += 1
                let p: RegionTag?
                if let m = pathMemo[t.path] { p = m } else { p = RegionGuess.fromPath(t.path); pathMemo[t.path] = p }
                if let p {
                    v.path[RegionTag(p.region), default: 0] += 1
                    if let s = p.sub { v.subs[s, default: 0] += 1 }
                }
                // 歌手名算 3 票，专辑名、歌名各 1 票
                for n in t.names { for s in RegionGuess.scripts(n) { v.script[s, default: 0] += 3 } }
                for s in RegionGuess.scripts(t.album) { v.script[s, default: 0] += 1 }
                for s in RegionGuess.scripts(t.title) { v.script[s, default: 0] += 1 }
                byArtist[t.artist] = v
            }
        }
        func top<K: Hashable>(_ d: [K: Int]) -> K? { d.max { $0.value < $1.value }?.key }

        var artistTag: [String: RegionTag] = [:]
        for (a, v) in byArtist {
            if let m = manualArtist[a].flatMap(RegionTag.init(code:)) { artistTag[a] = m; continue }
            var r: MusicRegion?
            if let g = top(v.genre) { r = g.region }
            else if let p = top(v.path) { r = p.region }
            else { r = scriptRegion(v.script) }
            let it = itunes[a].flatMap { RegionGuess.fromGenre($0) }
            if r == nil, let it { r = it.region }
            if r == nil { r = (v.script[.latin] ?? 0) > 0 ? .west : .other }
            var sub = top(v.subs)
            if sub == nil, r == .cpop, let s = it?.sub { sub = s }
            artistTag[a] = RegionTag(r ?? .other, sub)
        }
        var out: [String: String] = [:]
        out.reserveCapacity(ins.count)
        for t in ins {
            if let m = manualAlbum[t.albumKey] { out[t.id] = m; continue }
            var tag = artistTag[t.artist] ?? RegionTag(.other)
            // 专辑自己的流派标签（过半的歌）盖过歌手
            if manualArtist[t.artist] == nil, let g = albumGenre[t.albumKey], let best = g.max(by: { $0.value < $1.value }),
               best.value * 2 > (albumCount[t.albumKey] ?? 0) {
                if best.key.region != tag.region || best.key.sub != nil { tag = best.key }
            }
            // 这首歌自己的流派标签再盖过专辑
            if manualArtist[t.artist] == nil, let g = RegionGuess.fromGenre(t.genre), g.region != tag.region || g.sub != nil { tag = g }
            out[t.id] = tag.code
        }
        return out
    }

    /// 文字判断：韩文 → K-Pop，假名 → J-Pop（有假名就算日文，避免日文汉字歌名算成华语），泰文、越南文、印度文字，只有汉字 → 华语
    static func scriptRegion(_ s: [RegionGuess.Script: Int]) -> MusicRegion? {
        let order: [(RegionGuess.Script, MusicRegion)] = [(.hangul, .kpop), (.kana, .jpop), (.thai, .tpop), (.viet, .vpop), (.indic, .india)]
        let found: [(MusicRegion, Int)] = order.compactMap { pair in
            let n = s[pair.0] ?? 0
            return n > 0 ? (pair.1, n) : nil
        }
        if let best = found.max(by: { $0.1 < $1.1 }) {
            // 越南文只看到零星几个字母时（外文名里的 đ 等）不算，汉字多的照样算华语
            if best.0 == .vpop, (s[.latin] ?? 0) > best.1 * 6 { return (s[.han] ?? 0) > 0 ? .cpop : nil }
            return best.0
        }
        if (s[.han] ?? 0) > 0 { return .cpop }
        return nil
    }
}

// MARK: - 主页那一排

struct MusicRegionRow: View {
    @ObservedObject private var regions = MusicRegions.shared
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var user = MusicUserData.shared
    @State private var statsCache = MusicDerivedCache<([MusicRegion: Int], [MusicRegion: [String]])>()

    var body: some View {
        let (cnt, covers) = regionStats()
        let list = MusicRegion.allCases.filter { (cnt[$0] ?? 0) > 0 }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("地区").font(.system(size: 18.5, weight: .bold)).padding(.top, 18).padding(.bottom, 7)   // 1.23.288 参考图分区标题 20pt
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(list, id: \.self) { r in
                            NavigationLink(value: MusicRoute.region(r.rawValue)) { card(r, count: cnt[r] ?? 0, covers: covers[r] ?? []) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.horizontal, -16)
            }
        }
    }

    /// 每个地区：歌数 + 最常听 / 歌最多的 3 张专辑封面（1.23.69 卡片上叠几张海报）
    private func regionStats() -> ([MusicRegion: Int], [MusicRegion: [String]]) {
        // 全曲库分组统计原来每次 body 都跑；按曲库+地区表+播放次数指纹缓存
        var ph = Hasher(); ph.combine(user.plays.count)
        for (k, v) in user.plays { ph.combine(k); ph.combine(v) }
        var rh = Hasher(); rh.combine(regions.byTrack.count)
        for (k, v) in regions.byTrack { rh.combine(k); rh.combine(v) }
        let key = MusicLibKey.mix([MusicLibKey.tracks(store.musicTracks), ph.finalize(), rh.finalize()])
        return statsCache.get(key) { computeRegionStats() }
    }

    private func computeRegionStats() -> ([MusicRegion: Int], [MusicRegion: [String]]) {
        var c: [MusicRegion: Int] = [:]
        var regOf: [String: MusicRegion] = [:]
        for t in store.musicTracks { if let r = regions.byTrack[t.id].flatMap(RegionTag.init(code:)) { c[r.region, default: 0] += 1; regOf[t.id] = r.region } }
        let plays = MusicUserData.shared.plays
        var best: [MusicRegion: [(String, Int)]] = [:]
        for a in store.albums {
            guard let cover = a.cover else { continue }
            var per: [MusicRegion: Int] = [:]
            for t in a.tracks { if let r = regOf[t.id] { per[r, default: 0] += 1 } }
            guard let top = per.max(by: { $0.value < $1.value }), top.value * 2 > a.tracks.count else { continue }
            let r = top.key
            let score = a.tracks.reduce(0) { $0 + (plays[$1.id] ?? 0) } * 100 + a.tracks.count
            best[r, default: []].append((cover, score))
        }
        return (c, best.mapValues { Array($0.sorted { $0.1 > $1.1 }.map(\.0).prefix(3)) })
    }

    /// 1.23.94 用户：越来越丑，要小——小胶囊卡：左边一张小封面，右边名字 + 首数，玻璃底
    /// 1.23.275 液态玻璃小胶囊：方形小封面 + 名字 / 首数，仍是一排横滑
    private func card(_ r: MusicRegion, count: Int, covers: [String]) -> some View {
        // 1.23.288 参考图：固定 112 × 48 蓝紫玻璃胶囊卡，左边方形小封面 36，右边 地区名 13 / 「3,210 首」11
        HStack(spacing: 8) {
            if let c = covers.first {
                MusicCover(cover: c, size: 36, corner: 9).musicCoverRim(9)
            } else {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: r.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 36, height: 36)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(r.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                Text("\(MusicLG.count(count)) 首").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 7).padding(.trailing, 10)
        .frame(width: 112, height: 48)
        .contentShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        .background { MusicHomeGlass(shape: RoundedRectangle(cornerRadius: 25, style: .continuous)) }
    }
}

// MARK: - 地区页：歌手 / 专辑 / 歌曲

struct MusicRegionView: View {
    var region: MusicRegion
    @ObservedObject private var regions = MusicRegions.shared
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    /// 1.23.279 参考图 13：多一个「全部」（歌手 / 专辑 / 歌曲 三块叠在一页），默认打开它；0 歌手 1 专辑 2 歌曲 照旧
    @State private var tab = 3
    /// 华语子分类：nil = 全部（默认国语/粤语都不选，再点已选胶囊取消回 nil）
    @State private var sub: MusicCSub?
    /// 1.23.275 iPad 适配：按实际内容宽 + 宽度类别排列数（手机仍一行三张；分屏变窄也回到三张）
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var organizedCache = MusicDerivedCache<([MusicArtist], [MusicAlbum], [MusicTrack])>()
    private var cols: [GridItem] { MusicLayout.gridColumns(mWidth, hSize) }
    private var w: CGFloat { mWidth > 0 ? MusicLayout.readable(mWidth, hSize) : Device.windowSize.width }

    private func match(_ t: MusicTrack) -> Bool {
        guard let g = regions.tag(t), g.region == region else { return false }
        return sub == nil || g.sub == sub
    }

    var body: some View {
        let (artists, albumsSorted, tracks) = organized()
        ScrollView {
            // 1.23.313 地区页紧凑化（参考图一屏看到 Cover/地区名/按钮/分段/歌手/专辑/歌曲开头）：
            // Cover 卡 34%≈134、地区名 22、播放钮高 38、头像总直径 58、专辑外宽 76、歌曲行 44
            VStack(alignment: .center, spacing: 10) {
                RegionFan(covers: Array(albumsSorted.compactMap(\.cover).prefix(5)), colors: region.colors, width: w)
                VStack(spacing: 2) {
                    Text(region.title).font(.system(size: 22, weight: .heavy))
                    Text("\(MusicLG.count(tracks.count)) 首 · \(MusicLG.count(artists.count)) 位歌手")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).monospacedDigit()
                }
                MusicLGPlayPair(playTitle: "全部播放", shuffleTitle: "随机播放", disabled: tracks.isEmpty,
                                onPlay: { player.play(tracks) }, onShuffle: { player.play(tracks, shuffled: true) })
                    .frame(maxWidth: 268)   // 每颗约 128
                regionTabs
                    .frame(maxWidth: 300)
                if region == .cpop {
                    // 1.23.314 参考图：分类分段已有「全部」，下面只留国语/粤语两颗胶囊，不再多一颗「全部」
                    HStack(spacing: 8) {
                        ForEach(MusicCSub.allCases, id: \.self) { subChip($0.title, $0) }
                    }
                }
                Group {
                    switch tab {
                    case 0: artistGrid(artists)
                    case 1: albumGrid(albumsSorted)
                    case 2: songCard(tracks, limit: nil)
                    default: overview(artists, albumsSorted, tracks)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if tracks.isEmpty {
                    Text("这里还没有歌").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding(.horizontal, 16).padding(.top, 6)
            .padding(.bottom, 110)
        }
        // 1.23.303 背景必然可见：旧版 .background(MusicBackdrop()) → TimeMeshBackground
        // 自 1.23.252 起只是 HomeStyle.bg 暖灰纯色（动态背景已取消），所以地区页没背景。
        // 改地区页自带背景（同歌手列表页修法）：深海军蓝底 + 地区封面模糊氛围 + 粉紫蓝光晕，
        // 封面加载失败也还有底色+光晕，不会退回棕灰
        .background { MusicRegionBackdrop(cover: albumsSorted.first { $0.cover != nil }?.cover) }
        .scrollContentBackground(.hidden)
        .environment(\.colorScheme, .dark)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: 全部：歌手一排 → 专辑一排 → 歌曲（前 30 首，查看全部切到歌曲）

    @ViewBuilder private func overview(_ artists: [MusicArtist], _ albums: [MusicAlbum], _ tracks: [MusicTrack]) -> some View {
        if !artists.isEmpty {
            sectionHeader("歌手") { tab = 0 }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(artists.prefix(30)) { a in artistTile(a, side: 50) }   // +玻璃环总直径约 58，5 个横排露下一个
                }
                .padding(.horizontal, 16).padding(.vertical, 2)
            }
            .padding(.horizontal, -16)
        }
        if !albums.isEmpty {
            sectionHeader("专辑") { tab = 1 }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(albums.prefix(30)) { a in albumTile(a, side: 66) }   // 外宽约 76
                }
                .padding(.horizontal, 16).padding(.vertical, 2)
            }
            .padding(.horizontal, -16)
        }
        if !tracks.isEmpty {
            sectionHeader("歌曲") { tab = 2 }
            songCard(tracks, limit: 30)
        }
    }

    private func sectionHeader(_ title: String, more: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 18.5, weight: .bold))
            Spacer()
            Button(action: more) { MusicLGSeeAll() }.buttonStyle(.plain)
        }
        .padding(.top, 2)   // +VStack 间距 10 = 分区间距 12
    }

    private func artistTile(_ a: MusicArtist, side: CGFloat) -> some View {
        // 1.23.303 常听艺术家同款玻璃环头像（多级兜底），不再单封面+zoom 登记（真机空圆）
        NavigationLink(value: MusicZoom.artistRoute(a.name, "region")) {
            VStack(spacing: 4) {
                MusicHomeArtistAvatar(name: a.name,
                                      candidates: MusicHomeArtistAvatar.candidateCovers(for: a),
                                      side: side)
                Text(ArtistAlias.display(a.name)).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .frame(width: side + 8)
        }
        .buttonStyle(.plain)
    }

    private func albumTile(_ a: MusicAlbum, side: CGFloat?) -> some View {
        NavigationLink(value: MusicZoom.route(a.id, "region")) {
            VStack(alignment: .leading, spacing: 3) {
                MusicCover(cover: a.cover, size: side, corner: 10, gen: (a.title, a.artist))
                    .musicZoomSource(a.id, row: "region", corner: 10)
                    .musicCoverRim(10)
                    .musicRowStaticFrame(10, inset: 5)
                    .padding(.bottom, 3)
                Text(a.title.isEmpty ? "未知专辑" : a.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(ArtistAlias.display(a.artist)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            .frame(width: side.map { $0 + 10 }, alignment: .leading)
        }
        .buttonStyle(.plain)
        .lockedContextMenu { MusicAlbumMenu(album: a) }
    }

    private func artistGrid(_ artists: [MusicArtist]) -> some View {
        let g = MusicLayout.artistGrid(MusicLayout.readable(mWidth, hSize) - 32, hSize, phoneInset: 32 + 28 + 24)    // 1.23.275 iPad 多列
        let side: CGFloat = g.side
        return LazyVGrid(columns: g.cols, spacing: 16) {
            ForEach(artists) { a in
                NavigationLink(value: MusicZoom.artistRoute(a.name, "region")) {
                    // 1.23.302 与歌手列表同款头像组件（多级兜底 + 玻璃环），不再登记 zoom（真机空圆）
                    VStack(spacing: 4) {
                        MusicHomeArtistAvatar(name: a.name,
                                              candidates: MusicHomeArtistAvatar.candidateCovers(for: a),
                                              side: side)
                        Text(ArtistAlias.display(a.name)).font(.system(size: 13, weight: .medium))
                            .lineLimit(1).truncationMode(.tail)
                        Text("\(a.albums.count) 张专辑").font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func albumGrid(_ albums: [MusicAlbum]) -> some View {
        LazyVGrid(columns: cols, spacing: 18) {
            ForEach(albums) { a in albumTile(a, side: nil) }
        }
    }

    /// 歌曲：一张大卡（静态深紫面，长列表不真玻璃），每行 封面 / 歌名 / 歌手 / ▶，细分隔线（长按菜单照旧）
    private func songCard(_ tracks: [MusicTrack], limit: Int?) -> some View {
        let shown: [MusicTrack] = limit.map { Array(tracks.prefix($0)) } ?? tracks
        return LazyVStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, t in
                regionSong(t, index: i, all: tracks)
                if i < shown.count - 1 {
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.leading, 56)
                }
            }
        }
        .padding(.vertical, 4).padding(.horizontal, 10)
        .musicRowStatic(18)
    }

    private func regionSong(_ t: MusicTrack, index i: Int, all: [MusicTrack]) -> some View {
        let now: Bool = player.current?.id == t.id
        return Button { player.play(all, start: i) } label: {
            HStack(spacing: 10) {
                MusicCover(cover: t.cover, size: MusicLG.rowCover, corner: 8).musicCoverRim(8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                        .foregroundStyle(now ? MusicGlassTone.pink : Color.white)
                    Text(t.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                Spacer(minLength: 4)
                if now { MusicLGBars(playing: player.playing) } else { MusicRowStaticCircle(icon: "play.fill", size: MusicLG.rowPlay) }
            }
            .frame(minHeight: 44)   // 1.23.333 统一行高（整卡纵 padding 4，视觉行距同 48 档）
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lockedContextMenu { TrackMenu(tracks: [t]) }
    }

    private func organized() -> ([MusicArtist], [MusicAlbum], [MusicTrack]) {
        // 地区分组原来每次 body 全曲库 filter+多轮排序；按曲库+地区表+地区/子分类缓存
        var rh = Hasher(); rh.combine(regions.byTrack.count)
        for (k, v) in regions.byTrack { rh.combine(k); rh.combine(v) }
        let key = MusicLibKey.mix([MusicLibKey.tracks(store.musicTracks), rh.finalize(),
                                   region.rawValue.hashValue, sub?.rawValue.hashValue ?? 0])
        return organizedCache.get(key) { computeOrganized() }
    }

    private func computeOrganized() -> ([MusicArtist], [MusicAlbum], [MusicTrack]) {
        let tracks0 = store.musicTracks.filter(match)
        let ids = Set(tracks0.map(\.id))
        // 1.23.69 整理（用户：点进去乱七八糟）：
        // 专辑按歌手归在一起、新的在前；歌手用片库已合并好的歌手（不出现合作名 / 未知歌手），歌多的在前；歌曲按歌手 → 专辑排
        let albums = store.albums.filter { a in a.tracks.filter { ids.contains($0.id) }.count * 2 > a.tracks.count }
        let albumIds = Set(albums.map(\.id))
        let artists = store.artists.compactMap { a -> (MusicArtist, Int)? in
            guard a.name != "未知歌手", !a.name.isEmpty, !ArtistAlias.isCollab(a.name) else { return nil }
            let mine = a.albums.filter { albumIds.contains($0.id) }
            let n = mine.reduce(0) { $0 + $1.tracks.count }
            return mine.isEmpty ? nil : (MusicArtist(name: a.name, albums: mine), n)
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name.localizedStandardCompare($1.0.name) == .orderedAscending }
        .map(\.0)
        let rank = Dictionary(artists.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
        let artistKey: (String) -> Int = { name in rank[name] ?? rank[MusicGrouping.primaryArtist(name)] ?? Int.max }
        let albumsSorted = albums.sorted {
            let a = artistKey($0.artist), b = artistKey($1.artist)
            if a != b { return a < b }
            if $0.artist != $1.artist { return $0.artist.localizedStandardCompare($1.artist) == .orderedAscending }
            return ($0.year ?? 0) > ($1.year ?? 0)
        }
        let albumPos = Dictionary(albumsSorted.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var trackAlbum: [String: Int] = [:]
        for a in albumsSorted { for (i, t) in a.tracks.enumerated() { trackAlbum[t.id] = (albumPos[a.id] ?? 0) * 10_000 + i } }
        let tracks = tracks0.sorted { (trackAlbum[$0.id] ?? Int.max) < (trackAlbum[$1.id] ?? Int.max) }
        return (artists, albumsSorted, tracks)
    }

    private func subChip(_ title: String, _ s: MusicCSub) -> some View {
        let on: Bool = sub == s
        // 1.23.314 点国语/粤语筛选，再点同一颗取消（sub=nil 回到全部），切换另一颗直接换
        return Button { sub = on ? nil : s } label: {
            Text(title).font(.system(size: 13, weight: on ? .semibold : .regular))
                .padding(.horizontal, 12).frame(height: 26)
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.75))
                .contentShape(Capsule())
                .musicGlassCapsule(on)
                .frame(height: 32)
        }
        .buttonStyle(.plain)
    }

    /// 1.23.279 全部 | 歌手 | 专辑 | 歌曲 一条玻璃分段（选中 = 亮玻璃）
    private var regionTabs: some View {
        GlassGroup(spacing: 2) {
        HStack(spacing: 2) {
            regionTab("全部", 3)
            regionTab("歌手", 0)
            regionTab("专辑", 1)
            regionTab("歌曲", 2)
        }
        .padding(3)
        .background { MusicGlassSurface(shape: Capsule()) }
        }
    }

    private func regionTab(_ title: String, _ v: Int) -> some View {
        let on: Bool = tab == v
        return Button { tab = v } label: {
            Text(title).font(.system(size: 13, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.7))
                .frame(maxWidth: .infinity).frame(height: 24)   // +padding 3 分段总高 30
                .contentShape(Capsule())
                .background { if on { MusicGlassSurface(shape: Capsule(), tint: Color.white.opacity(0.35), interactive: true) } }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 1.23.279 地区页顶部：前几张专辑封面扇形叠放（中间大，两边依次缩小、往里转），下面淡倒影；只是展示
private struct RegionFan: View {
    var covers: [String]
    var colors: [Color]
    var width: CGFloat

    var body: some View {
        let big: CGFloat = min(134, max(100, width * 0.34))   // 中间卡约占屏宽 34%（1.23.313 紧凑化）
        let order: [Int] = fanOrder(covers.count)
        VStack(spacing: 2) {
        ZStack {
            if covers.isEmpty {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: big, height: big)
                    .musicCoverRim(18)
            }
            ForEach(order, id: \.self) { i in
                let d: CGFloat = slot(i)
                MusicCover(cover: covers[i], size: big, corner: 16)
                    .musicCoverRim(16)
                    .shadow(color: .black.opacity(0.45), radius: 12, y: 8)
                    .scaleEffect(max(0.66, 1 - abs(d) * 0.16))
                    .rotation3DEffect(.degrees(Double(d) * -28), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                    .offset(x: d * big * 0.50)
                    .zIndex(10 - Double(abs(d)))
            }
        }
        .frame(height: big + 4)
        // 中间卡倒影（参考图）：翻转封面 + 渐隐 mask，只露上沿一截
        if let c = covers.first {
            MusicCover(cover: c, size: big, corner: 16)
                .scaleEffect(x: 1, y: -1)
                .frame(width: big, height: 26, alignment: .top)
                .clipped()
                .mask { LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom) }
                .opacity(0.5)
        }
        }
        .frame(maxWidth: .infinity)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 第 0 张放中间，1 左、2 右、3 更左、4 更右
    private func slot(_ i: Int) -> CGFloat {
        if i == 0 { return 0 }
        let n: CGFloat = CGFloat((i + 1) / 2)
        return i % 2 == 1 ? -n : n
    }

    /// 先画外面的，后画中间的
    private func fanOrder(_ n: Int) -> [Int] {
        Array(0..<n).sorted { abs(slot($0)) > abs(slot($1)) }
    }
}

/// 1.23.303 地区页背景：深海军蓝底 + 地区第一张专辑封面全屏模糊氛围 + 粉紫/亮粉/蓝/青光晕
/// （同歌手列表页 MusicArtistListBackdrop 修法 + 主页封面氛围）。底色与光晕不依赖封面加载，
/// 必然可见；封面只叠氛围，加载失败/无封面时仍是深蓝紫+霓虹，不退回暖灰。
private struct MusicRegionBackdrop: View {
    var cover: String?
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                LinearGradient(colors: [MusicHomePalette.base, MusicHomePalette.baseDeep],
                               startPoint: .top, endPoint: .bottom)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: w, height: h).clipped()
                        .blur(radius: 55).saturation(1.05)
                        .scaleEffect(1.08)
                        // 1.23.310 封面层 0.42 只顶部渐隐透出，不整页染色
                        .opacity(0.42)
                        .mask(LinearGradient(stops: [.init(color: .white, location: 0),
                                                     .init(color: .white.opacity(0.85), location: 0.30),
                                                     .init(color: .white.opacity(0.25), location: 0.55),
                                                     .init(color: .clear, location: 0.72)],
                                             startPoint: .top, endPoint: .bottom))
                        .transition(.opacity)
                }
                // 深蓝紫遮罩：顶部透出封面氛围，往下渐深托住卡片区（多段平滑无硬边）
                LinearGradient(stops: [.init(color: MusicHomePalette.baseDeep.opacity(0.45), location: 0),
                                       .init(color: MusicHomePalette.base.opacity(0.65), location: 0.45),
                                       .init(color: MusicHomePalette.baseDeep.opacity(0.85), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                glow(MusicHomePalette.neonPinkPurple.color, 0.24, x: 0.88, y: 0.02, r: w * 0.85)
                glow(MusicHomePalette.accentPink.color, 0.12, x: -0.08, y: 0.38, r: w * 0.75)
                glow(MusicHomePalette.blue.color, 0.16, x: 1.08, y: 0.42, r: w * 0.80)
                glow(MusicHomePalette.cyan.color, 0.15, x: 0.05, y: 0.92, r: w * 0.70)
                glow(MusicHomePalette.violet.color, 0.20, x: 0.55, y: 0.72, r: w * 0.90)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: cover ?? "") { await load() }
    }

    private func glow(_ c: Color, _ a: Double, x: CGFloat, y: CGFloat, r: CGFloat) -> some View {
        RadialGradient(colors: [c.opacity(a), c.opacity(a * 0.35), .clear],
                       center: UnitPoint(x: x, y: y), startRadius: 0, endRadius: r)
    }

    private func load() async {
        guard let cover, !cover.isEmpty else { image = nil; return }
        if let m = ArtworkManager.cached(cover, .hero) ?? ArtworkManager.cached(cover, .thumb) {
            image = m; return
        }
        // 1.23.308 ?? 右侧是同步 autoclosure，不能放 async 调用（307 编译失败根因），拆两步
        var img = await ArtworkManager.shared.image(cover, .hero)
        if img == nil { img = await ArtworkManager.shared.image(cover, .thumb) }
        if Task.isCancelled { return }
        withAnimation(.easeInOut(duration: 0.8)) { image = img }
    }
}

// MARK: - 「修改分类」菜单（歌手页 ⋯、专辑 ⋯）

struct RegionPickMenu: View {
    /// 当前手动设的（nil = 自动）
    var current: RegionTag?
    var set: (RegionTag?) -> Void
    var body: some View {
        LockedMenu {
            Button { set(nil) } label: { Label("自动", systemImage: current == nil ? "checkmark" : "wand.and.stars") }
            Section {
                ForEach(options, id: \.code) { t in
                    Button { set(t) } label: {
                        if current == t { Label(t.title, systemImage: "checkmark") } else { Text(t.title) }
                    }
                }
            }
        } label: { Label("修改分类" + (current.map { "（\($0.title)）" } ?? ""), systemImage: "globe.asia.australia") }
    }
    private var options: [RegionTag] {
        var o = [RegionTag(.cpop), RegionTag(.cpop, .mandarin), RegionTag(.cpop, .cantonese)]
        o += MusicRegion.allCases.filter { $0 != .cpop }.map { RegionTag($0) }
        return o
    }
}
// 1.23.70 build trigger
