import SwiftUI

// MARK: - 1.23.53 专辑系列：综艺 / 企划这种分期发的专辑合成一张「系列」卡（像电影系列）
// 规则：
// 1. 专辑名末尾的期数：Pt.1 / Part 2 / Vol.3 / EP.4 / No.5 / #6 / 第7期（集、弹、辑）/ 8회（화、탄）
// 2. 期数前面的季数：Season 2 / 시즌 2 / S2 / 第二季 / 末尾单个数字（슈가맨 2、슈가맨3）
// 3. 去掉期数和季数后剩下的名字归一（繁简、大小写、去空格标点）相同 → 同一个系列；
//    「투유 프로젝트 - 슈가맨」和「슈가맨 2」这种前面多一段「xx - 」的，按「 - 」后面那段也能对上
// 4. 至少两张、且至少两张带期数或季数才合并；没写期数的那张（第一季正片）名字对得上也收进来
// 5. 每张专辑的歌手不动，歌手页照旧只显示自己那期；搜索和多选时不合并
// 6. ⋯ 菜单可整体关闭；单个系列长按「不合并这个系列」（music.seriesOff 记在本机）

struct MusicSeries: Identifiable, Hashable {
    var id: String            // 归一后的名字
    var title: String
    var seasons: [(season: Int, albums: [MusicAlbum])]
    var albums: [MusicAlbum] { seasons.flatMap(\.albums) }
    var cover: String? { albums.first { $0.cover != nil }?.cover }
    var tracks: [MusicTrack] { albums.flatMap(\.tracks) }
    static func == (a: MusicSeries, b: MusicSeries) -> Bool { a.id == b.id && a.albums.map(\.id) == b.albums.map(\.id) }
    func hash(into h: inout Hasher) { h.combine(id) }
}

enum MusicGridItem: Identifiable {
    case album(MusicAlbum)
    case series(MusicSeries)
    var id: String {
        switch self {
        case .album(let a): return a.id
        case .series(let s): return "series:" + s.id
        }
    }
}

@MainActor
enum MusicSeriesIndex {
    static let enabledKey = "music.series"
    static let offKey = "music.seriesOff"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var off: Set<String> { Set(UserDefaults.standard.stringArray(forKey: offKey) ?? []) }
    static func turnOff(_ id: String) {
        var s = off; s.insert(id)
        UserDefaults.standard.set(Array(s), forKey: offKey)
        cacheSig = ""
    }
    static func resetOff() { UserDefaults.standard.removeObject(forKey: offKey); cacheSig = "" }

    private static var cacheSig = ""
    private static var cache: [MusicSeries] = []

    // MARK: 解析

    private static let partRes: [NSRegularExpression] = [
        #"[\s\-_:·,]*[\[\(（【]?\s*(?<![a-z])(?:pt|part|vol|volume|ep|episode|no|#)\s*[\.\-]?\s*(\d{1,3})\s*[\]\)）】]?\s*$"#,
        #"[\s\-_:·,]*[\[\(（【]?\s*第\s*([0-9一二三四五六七八九十百两]{1,4})\s*(?:期|集|弹|彈|辑|輯|部分)\s*[\]\)）】]?\s*$"#,
        #"[\s\-_:·,]*[\[\(（【]?\s*(\d{1,3})\s*(?:회|화|탄)\s*[\]\)）】]?\s*$"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    private static let seasonRes: [NSRegularExpression] = [
        #"[\s\-_:·,]*[\[\(（【]?\s*(?:season|시즌|s)\s*[\.\-]?\s*(\d{1,2})\s*[\]\)）】]?\s*$"#,
        #"[\s\-_:·,]*[\[\(（【]?\s*第\s*([0-9一二三四五六七八九十]{1,3})\s*季\s*[\]\)）】]?\s*$"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    /// 末尾单个数字当季数（슈가맨 2 / 슈가맨3），前面不能是数字（1992-1995 不算）
    private static let softSeasonRe = try! NSRegularExpression(pattern: #"(?<![0-9.])\s*([2-9])\s*$"#)

    static func cnNum(_ s: String) -> Int? {
        if let n = Int(s) { return n }
        let d: [Character: Int] = ["零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        var total = 0, cur = 0
        for c in s {
            if let v = d[c] { cur = v }
            else if c == "十" { total += max(cur, 1) * 10; cur = 0 }
            else if c == "百" { total += max(cur, 1) * 100; cur = 0 }
            else { return nil }
        }
        let r = total + cur
        return r > 0 ? r : nil
    }

    private static func strip(_ s: String, _ res: [NSRegularExpression]) -> (String, Int)? {
        let ns = s as NSString
        for re in res {
            if let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.range.location > 0,
               let n = cnNum(ns.substring(with: m.range(at: 1))) {
                let rest = ns.substring(to: m.range.location).trimmingCharacters(in: CharacterSet(charactersIn: " -_:·,"))
                if !rest.isEmpty { return (rest, n) }
            }
        }
        return nil
    }

    struct Parsed { var base: String; var season: Int?; var soft: Bool; var part: Int? }

    static func parse(_ title: String) -> Parsed {
        var s = MusicGrouping.stripDisc(title)
        var part: Int?
        if let (r, n) = strip(s, partRes) { s = r; part = n }
        if let (r, n) = strip(s, seasonRes) { return Parsed(base: r, season: n, soft: false, part: part) }
        if let (r, n) = strip(s, [softSeasonRe]), r.count >= 2 { return Parsed(base: r, season: n, soft: true, part: part) }
        return Parsed(base: s, season: nil, soft: false, part: part)
    }

    static func key(_ s: String) -> String {
        var t = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        t = t.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? t
        return String(t.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
    /// 「投유 프로젝트 - 슈가맨」的后半段
    private static func tailKey(_ s: String) -> String? {
        for sep in [" - ", " – ", " — ", "-", "：", ": "] {
            if let r = s.range(of: sep, options: .backwards) {
                let k = key(String(s[r.upperBound...]))
                if k.count >= 2 { return k }
            }
        }
        return nil
    }

    // MARK: 组装

    static func series(_ albums: [MusicAlbum]) -> [MusicSeries] {
        let sig = albums.map(\.id).joined(separator: "|").hashValue.description + "\(albums.count)"
        if sig == cacheSig { return cache }
        let offs = off
        var groups: [String: [(MusicAlbum, Parsed)]] = [:]
        var order: [String] = []
        for a in albums where !a.title.isEmpty {
            let p = parse(a.title)
            let k = key(p.base)
            guard k.count >= 2 else { continue }
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append((a, p))
        }
        // 前面多一段「xx - 」的并到短名字那组（或反过来）
        var keys = Set(order)
        for k in order {
            guard let members = groups[k], let base = members.first?.1.base, let t = tailKey(base), t != k, keys.contains(t) else { continue }
            groups[t, default: []].append(contentsOf: members)
            groups[k] = nil
            keys.remove(k)
        }
        var out: [MusicSeries] = []
        for k in order where keys.contains(k) && !offs.contains(k) {
            guard let ms = groups[k], ms.count >= 2 else { continue }
            let marked = ms.filter { $0.1.part != nil || ($0.1.season != nil && !$0.1.soft) }.count
            let softSeasons = Set(ms.compactMap { $0.1.soft ? $0.1.season : nil })
            guard marked >= 2 || (marked >= 1 && !softSeasons.isEmpty) || softSeasons.count >= 2 else { continue }
            var bySeason: [Int: [(MusicAlbum, Parsed)]] = [:]
            for m in ms { bySeason[m.1.season ?? 1, default: []].append(m) }
            let seasons = bySeason.keys.sorted().map { s in
                (season: s, albums: bySeason[s]!.sorted {
                    let (pa, pb) = ($0.1.part ?? 0, $1.1.part ?? 0)
                    if pa != pb { return pa < pb }
                    return ($0.0.year ?? 0, $0.0.title) < ($1.0.year ?? 0, $1.0.title)
                }.map(\.0))
            }
            // 名字取第一季里最短的那个
            let first = bySeason[seasons[0].season]!.map(\.1.base).min { $0.count < $1.count } ?? ms[0].1.base
            out.append(MusicSeries(id: k, title: first, seasons: seasons))
        }
        cacheSig = sig
        cache = out
        return out
    }

    /// 专辑列表 → 格子：系列放在它第一张专辑原来的位置
    static func items(_ albums: [MusicAlbum]) -> [MusicGridItem] {
        guard enabled else { return albums.map { .album($0) } }
        let ss = series(albums)
        guard !ss.isEmpty else { return albums.map { .album($0) } }
        var owner: [String: MusicSeries] = [:]
        for s in ss { for a in s.albums { owner[a.id] = s } }
        var placed = Set<String>()
        var out: [MusicGridItem] = []
        for a in albums {
            if let s = owner[a.id] {
                if placed.insert(s.id).inserted { out.append(.series(s)) }
            } else { out.append(.album(a)) }
        }
        return out
    }

    static func find(_ id: String, in albums: [MusicAlbum]) -> MusicSeries? { series(albums).first { $0.id == id } }
}

// MARK: - 系列卡片

struct MusicSeriesTile: View {
    var series: MusicSeries
    /// 597 专辑页系列卡与专辑卡同款（方封面圆角 14、题 15/600 左对齐上距 9、
    /// 次行 12 白 55% 上距 2，集数牌保留）；OST 页保持原玻璃叠层居中卡
    var sub597 = false
    /// 638 专辑页封面去白细边，与专辑卡同口径；默认关，其余页不变
    var flat638 = false
    @Environment(\.colorScheme) private var scheme781   // 781 系列卡随所在页浅/深翻字色，深底原样
    var body: some View {
        if sub597 {
            VStack(alignment: .leading, spacing: 0) {
                MusicCover(cover: series.cover, corner: 14)
                    .musicCoverRim(14, enabled: !flat638)
                    .overlay(alignment: .bottomTrailing) {
                        Text("\(series.albums.count)")
                            .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background { MusicGlassSurface(shape: Capsule(), tint: Color.black.opacity(0.45)) }   // 809 白字集数牌底加深，亮封面不白压白
                            .padding(6)
                    }
                    .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
                Text(series.title).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(scheme781 == .dark ? Color.white : Color.primary).lineLimit(1).truncationMode(.tail)   // 781
                    .padding(.top, 9)
                Text(MusicSeriesView.summary(series)).font(.system(size: 12))
                    .foregroundStyle((scheme781 == .dark ? Color.white : Color.black).opacity(0.55)).lineLimit(1).truncationMode(.tail)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            legacyTile
        }
    }

    private var legacyTile: some View {
        // 1.23.279 和专辑列表同款（1.23.362 玻璃叠层）+ 居中两行字
        VStack(spacing: 3) {
            // 1.23.362 与专辑同款玻璃叠层，字体大小统一 13
            MusicAlbumGlassStack {
                MusicCover(cover: series.cover, corner: 10)
                    .musicCoverRim(10)
                    .overlay(alignment: .bottomTrailing) {
                        Text("\(series.albums.count)")
                            .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background { MusicGlassSurface(shape: Capsule(), tint: Color.black.opacity(0.45)) }   // 809 白字集数牌底加深，亮封面不白压白
                            .padding(6)
                    }
            }
            .shadow(color: .black.opacity(0.35), radius: 9, y: 5)
            .padding(.horizontal, 4)
            .padding(.bottom, 6)
            Text(series.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Text(MusicSeriesView.summary(series)).font(.system(size: 12)).foregroundStyle((scheme781 == .dark ? Color.white : Color.black).opacity(0.65)).lineLimit(1).minimumScaleFactor(0.8)   // 781
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }
}

struct MusicSeriesMenu: View {
    var series: MusicSeries
    var body: some View {
        Section {
            Button { MusicPlayer.shared.play(series.tracks) } label: { Label("播放整个系列", systemImage: "play.fill") }
            Button { MusicPlayer.shared.play(series.tracks, shuffled: true) } label: { Label("随机播放", systemImage: "shuffle") }
        }
        Section {
            Button { MusicSeriesIndex.turnOff(series.id); MusicStore.shared.objectWillChange.send() } label: {
                Label("不合并这个系列", systemImage: "square.stack.3d.down.right")
            }
        }
    }
}

// MARK: - 系列页

struct MusicSeriesView: View {
    var seriesId: String
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.dismiss) private var dismiss
    // 1.23.554 右上 ⋯ 改底部弹窗（552 漏网补齐）
    @State private var showMenu554 = false
    @EnvironmentObject private var artworkEngine554: CinematicArtworkBackgroundEngine
    /// 889 列数按实际宽连续增（手机仍一行三张；旧版 sizeClass 门控 + 1000 处掉列）
    @Environment(\.musicWidth) private var mWidth
    private var cols: [GridItem] {
        MusicAdaptive889.gridColumns(min(MusicAdaptive889.eff(mWidth), 1000) - 28)   // 页内边距 14×2、限宽 1000
    }
    /// 889 系列封面按实际宽收（旧版按 idiom：iPad 分屏窄窗 300 封面溢出；手机 230 不变）
    private var coverSide: CGFloat {
        min(Device.isPad ? 300 : 230, max(200, min(MusicAdaptive889.eff(mWidth), 1000) - 28))
    }

    static func summary(_ s: MusicSeries) -> String {
        let n = s.tracks.count
        return (s.seasons.count > 1 ? "\(s.seasons.count) 季 · " : "") + "共 \(s.albums.count) 期 · \(n) 首"
    }

    var body: some View {
        ScrollView {
            if let s = MusicSeriesIndex.find(seriesId, in: store.albums) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(spacing: 8) {
                        MusicCover(cover: s.cover, size: coverSide, corner: 14)
                        // 889 字号锁定（语义字体跟系统大小变 → 固定原值 22/15/20/12）
                        Text(s.title).font(.system(size: 22, weight: .bold)).multilineTextAlignment(.center)
                        Text(Self.summary(s)).font(.system(size: 15)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    HStack(spacing: 16) {
                        Button { player.play(s.tracks, shuffled: true) } label: {
                            // 781 白底随机圆钮同 RoundIcon 尺寸（50/title3），浅灰底黑图标（原白图标玻璃白底不可见）
                            Image(systemName: "shuffle").font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(Color.primary)
                                .frame(width: 50, height: 50)
                                .background { Circle().fill(Color.black.opacity(0.06)) }
                                .contentShape(Circle())
                                .accessibilityLabel("随机播放")
                        }
                        Button { player.play(s.tracks) } label: {
                            Label("播放整个系列", systemImage: "play.fill").font(.system(size: 20, weight: .bold)).foregroundStyle(Color.white)   // 781 黑胶囊白字（原白胶囊白底不可见）
                                .frame(maxWidth: .infinity).frame(height: 50)
                                .contentShape(Capsule())
                                .background { Capsule().fill(Color.black) }
                        }
                    }
                    .buttonStyle(.plain)
                    ForEach(s.seasons, id: \.season) { sec in
                        if s.seasons.count > 1 {
                            Text("第 \(sec.season) 季").font(.system(size: 20, weight: .bold))
                        }
                        LazyVGrid(columns: cols, spacing: 14) {
                            ForEach(sec.albums) { a in
                                NavigationLink(value: MusicZoom.route(a.id, "series")) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        MusicCover(cover: a.cover, gen: (a.title, a.artist))
                                            .musicZoomSource(a.id, row: "series", corner: 8)
                                        AlbumTitle886(rawTitle: a.title, size: 15, weight: .medium)   // 886 subheadline 锁定等值
                                        Text(a.artist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                                .albumLongPress807(a)   // 807 长按底部弹窗
                            }
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: 1000)   // 889 iPad 限宽居中（compact 宽窗口旧版不限宽；手机不变）
                .frame(maxWidth: .infinity)
            } else {
                ContentUnavailableView("这个系列已经不存在", systemImage: "square.stack")
                    .padding(.top, 80)
            }
        }
        .whitePage758()   // 781 系列页白底+light+字号锁定（原统一深底）
        .whiteTopBar922()   // 922 顶部白衬底，滚动内容不压标题/状态栏
        .overlay {
            // 781 overlay 在 whitePage758 之后挂、吃不到它的标记，菜单显式补 true 白底深字（见下 environment）
            if showMenu554, let s = MusicSeriesIndex.find(seriesId, in: store.albums) {
                MusicSheet552(tint: artworkEngine554.current?.primary
                                ?? Color(red: 84 / 255, green: 104 / 255, blue: 128 / 255),
                              glass787: true, onClose: { closeMenu554() }) {
                    MusicSheetHead552(title: s.title, subtitle: Self.summary(s)) {
                        MusicCover(cover: s.cover, size: 50, corner: 10)
                    }
                    MusicSheetGroup552(last: true) {
                        MusicSheetRow552(title: "不合并这个系列", icon: "square.stack.3d.down.right",
                                         subtitle: "拆开后按单张专辑显示，可在音乐首页菜单恢复") {
                            closeMenu554()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                MusicSeriesIndex.turnOff(seriesId)
                                store.objectWillChange.send()
                                dismiss()
                            }
                        }
                    }
                }
                .environment(\.isWhitePage758, true)   // 781 系列白页菜单白底深字
            }
        }
        .navigationTitle("系列")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu554.toggle() }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("更多")
            }
        }
    }
    private func closeMenu554() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu554 = false }
    }
}
