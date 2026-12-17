import SwiftUI
import UniformTypeIdentifiers

// MARK: - 音乐页共用件（顶部分类胶囊 / 最近添加排序 / 玻璃心 / 听歌排行整页 / 最近添加整页）
// 1.23.299 死代码清理：旧主页 MusicHomeSections + MusicAccent 已删（主页入口早已切 MusicHomeV2，全工程零引用）；
// MusicCoverFlowV10.swift 整文件随之删除（MusicFlowHero/MusicHomeAurora 等只被旧主页引用）。

/// 顶部分类：选中的显示图标 + 名字，其他只显示图标（和视频首页一样）
struct MusicKindChips: View {
    var kinds: [MusicKind]
    @Binding var kind: MusicKind
    /// 「电台」不是文件夹类型，单独一个标签
    @Binding var radio: Bool
    /// 1.23.36 在线播客，排在电台后面
    @Binding var podcast: Bool
    /// 1.23.282 报告胶囊一行的自然宽度（导航栏里按可用宽度整体缩放用；外观 / 动效 / 点击不变）
    var onRowWidth: ((CGFloat) -> Void)? = nil
    /// 用户拖动排好的顺序（"music,radio,audiobook…"），存本机
    @AppStorage("musicChipOrder") private var orderRaw = ""
    @State private var dragging: String?
    /// 1.23.245 环境音：单独通道，点标签打开「静」页面
    @State private var showJing = false
    /// 1.23.273 选中底块只有一个，用 matchedGeometryEffect 在胶囊之间滑动
    @Namespace private var sliderNS
    /// 1.23.273 切换瞬间底块横向拉长，随后弹回 1
    @State private var stretch: CGFloat = 1
    /// 1.23.273 横向分页拖动进度（底块跟手偏一点）
    @ObservedObject private var drift = MusicChannelDrift.shared

    /// 现有的标签按用户的顺序排；没排过的接在后面（默认：第一个类型、电台、其余类型）。音乐页的分页顺序也用它
    static func orderedKeys(_ kinds: [MusicKind], _ orderRaw: String) -> [String] {
        var present: [String] = kinds.map(\.rawValue)
        if !present.contains("ambient") { present.append("ambient") }
        present.insert("radio", at: min(1, present.count))
        present.insert("podcast", at: min(2, present.count))
        let saved: [String] = orderRaw.split(separator: ",").map(String.init)
        return saved.filter { present.contains($0) } + present.filter { !saved.contains($0) }
    }

    private var keys: [String] { Self.orderedKeys(kinds, orderRaw) }

    /// 选中的 key（和音乐页分页 key 一样）
    private var selectedKey: String {
        if radio { return "radio" }
        if podcast { return "podcast" }
        if kind != .ambient && kinds.contains(kind) { return kind.rawValue }
        return MusicKind.music.rawValue
    }

    var body: some View {
        let ks: [String] = keys
        let sel: String = selectedKey
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                chipRow(ks)
                    .padding(.vertical, 2)
                    .animation(MusicChannel.spring, value: sel)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                        onRowWidth?(w)
                    }
            }
            .onChange(of: sel) { _, new in
                pulse()
                withAnimation(MusicChannel.spring) { proxy.scrollTo(new) }
            }
        }
        .fullScreenCover(isPresented: $showJing) { JingAmbientRoot() }
    }

    private func chipRow(_ ks: [String]) -> some View {
        // 1.23.304 相邻玻璃胶囊用 GlassEffectContainer 合并折射
        GlassGroup(spacing: 10) {
        HStack(spacing: 10) {
            ForEach(ks, id: \.self) { key in
                chipFor(key)
                    .opacity(dragging == key ? 0.5 : 1)
                    // 长按拖动换位置
                    .onDrag {
                        dragging = key
                        return NSItemProvider(object: key as NSString)
                    }
                    .onDrop(of: [.text], delegate: ChipDrop(key: key, keys: ks, dragging: $dragging) { orderRaw = $0.joined(separator: ",") })
                    .id(key)
            }
        }
        }
    }

    @ViewBuilder private func chipFor(_ key: String) -> some View {
        if key == "radio" {
            chip("电台", "dot.radiowaves.left.and.right", on: radio) { podcast = false; radio = true }
        } else if key == "podcast" {
            chip("播客", MusicKind.podcast.icon, on: podcast) { radio = false; podcast = true }
        } else if key == "ambient" {
            chip(MusicKind.ambient.title, MusicKind.ambient.icon, on: false) { showJing = true }
        } else if let k = MusicKind(rawValue: key) {
            chip(k.title, k.icon, on: !radio && !podcast && kind == k) { radio = false; podcast = false; kind = k }
        }
    }

    private func chip(_ title: String, _ icon: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button { withAnimation(MusicChannel.spring) { act() } } label: {
            chipLabel(title, icon, on: on)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func chipLabel(_ title: String, _ icon: String, on: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.body.weight(.semibold))
            if on { Text(title).font(.subheadline.weight(.semibold)).lineLimit(1) }
        }
        .padding(.horizontal, on ? 16 : 14).frame(height: 44)
        .foregroundStyle(on ? Color.white : Color.primary)
        .background { chipBackground(on) }
    }

    /// 1.23.304 选中：唯一的滑块（matchedGeometryEffect 跟着选中项走）真 Liquid Glass 粉 tint；
    /// 没选中：无色真玻璃胶囊（旧版粉实心/灰实心模拟）
    @ViewBuilder private func chipBackground(_ on: Bool) -> some View {
        if on {
            MusicGlassSurface(shape: Capsule(), tint: MusicGlassTone.pink.opacity(0.55), glow: true, interactive: true)
                .matchedGeometryEffect(id: "musicChannelSlider", in: sliderNS)
                .scaleEffect(x: sliderScale, y: 1)
                .offset(x: drift.frac * 16)
        } else {
            MusicGlassSurface(shape: Capsule(), interactive: true)
        }
    }

    private var sliderScale: CGFloat {
        let dragged: CGFloat = 1 + min(abs(drift.frac), 1) * (MusicChannel.maxStretch - 1)
        return max(stretch, dragged)
    }

    /// 切换时底块先拉长一点，再带回弹落回原比例
    private func pulse() {
        withAnimation(.easeOut(duration: 0.12)) { stretch = MusicChannel.maxStretch }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            withAnimation(MusicChannel.settle) { stretch = 1 }
        }
    }
}

/// 拖到别的标签上时就地换位置
private struct ChipDrop: DropDelegate {
    let key: String
    let keys: [String]
    @Binding var dragging: String?
    let save: ([String]) -> Void

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != key, let from = keys.firstIndex(of: d), let to = keys.firstIndex(of: key) else { return }
        var k = keys
        k.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        withAnimation(.snappy) { save(k) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}

enum RecentAlbumSort: String, CaseIterable, Identifiable {
    case added = "最近添加", name = "名称", artist = "歌手", year = "年份"
    var id: String { rawValue }
    static let key = "music.recentSort"
    @MainActor func apply(_ list: [MusicAlbum]) -> [MusicAlbum] {
        switch self {
        case .added: return list
        case .name: return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist: return list.sorted {
            let c = $0.artist.localizedStandardCompare($1.artist)
            return c != .orderedSame ? c == .orderedAscending : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .year: return list.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        }
    }
}


/// 粉色「玻璃心」（我喜欢的；SF 心形 + 渐变 + 高光，不用图片）
struct MusicLGHeart: View {
    var size: CGFloat
    var body: some View {
        ZStack {
            Image(systemName: "heart.fill")
                .font(.system(size: size))
                .foregroundStyle(LinearGradient(colors: [Color(red: 1, green: 0.55, blue: 0.75), Color(red: 0.86, green: 0.18, blue: 0.5)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: MusicGlassTone.pink.opacity(0.6), radius: size * 0.25)
            Image(systemName: "heart.fill")
                .font(.system(size: size * 0.42))
                .foregroundStyle(Color.white.opacity(0.35))
                .blur(radius: size * 0.05)
                .offset(x: -size * 0.18, y: -size * 0.14)
        }
        .frame(width: size * 1.2, height: size * 1.1)
        .accessibilityHidden(true)
    }
}

// MARK: - 听歌排行

enum ChartPeriod: String, CaseIterable, Identifiable {
    case week = "本周", month = "本月", year = "今年", all = "全部"
    var id: String { rawValue }
    /// (开始, 上一段的开始)；全部 = nil
    var window: (Date, Date)? {
        let cal = Calendar.current, now = Date()
        switch self {
        case .week:
            let s = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? now
            return (s, cal.date(byAdding: .day, value: -7, to: s) ?? s)
        case .month:
            let s = cal.dateInterval(of: .month, for: now)?.start ?? now
            return (s, cal.date(byAdding: .month, value: -1, to: s) ?? s)
        case .year:
            let s = cal.dateInterval(of: .year, for: now)?.start ?? now
            return (s, cal.date(byAdding: .year, value: -1, to: s) ?? s)
        case .all: return nil
        }
    }
}

enum ChartKind: String, CaseIterable, Identifiable {
    case songs = "歌曲", artists = "艺术家", albums = "专辑"
    var id: String { rawValue }
}

struct ChartEntry: Identifiable {
    var id: String
    var title: String
    var sub: String
    var cover: String?
    var count: Int
    var seconds: Double
    var isNew: Bool
    var route: MusicRoute?
    var tracks: [MusicTrack]
}

/// 1.23.279 听歌排行：主页一节（参考图 01 / 02）和「查看全部」整页（参考图 04）共用。
/// 歌曲 / 艺术家 / 专辑 胶囊 + 本周 / 本月 / 今年 / 全部 玻璃分段 → 玻璃领奖台（前三）→ 每行一张静态行卡
struct MusicChartSection: View {
    /// 整页（听歌排行页）：大标题、前 20 名全部列出、没有展开键
    var full = false
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var period: ChartPeriod = .week
    @State private var kind: ChartKind = .songs
    @State private var expanded = false
    @State private var entriesCache = MusicDerivedCache<[ChartEntry]>()
    @Environment(\.musicWidth) private var mWidth

    private var w: CGFloat { mWidth > 0 ? mWidth : max(0, Device.windowSize.width - 32) }

    var body: some View {
        let list = entries()
        VStack(alignment: .leading, spacing: 0) {
            title
            filters
            if list.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 30)).foregroundStyle(.tertiary)
                    Text("\(period.rawValue)还没有播放记录").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                    Text("听过的歌会按次数排在这里").font(.system(size: 12)).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 28)
                .musicGlass(22).padding(.top, 14)
            } else {
                podium(Array(list.prefix(3)))
                    .padding(.top, 20)
                rows(list)
                Text("根据本机的播放记录统计。").font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity).padding(.top, 10)
            }
        }
    }

    @ViewBuilder private var title: some View {
        if full {
            HStack(spacing: 10) {
                Text("听歌排行").font(.system(size: MusicLG.titleSize(w), weight: .heavy))
                Image(systemName: "crown.fill").font(.system(size: 26)).foregroundStyle(.yellow)
                    .shadow(color: .yellow.opacity(0.5), radius: 6)
            }
            .padding(.top, 4)
        } else {
            HStack(alignment: .center, spacing: 6) {
                Text("听歌排行榜").font(.system(size: 18.5, weight: .bold)).lineLimit(1)
                Image(systemName: "crown.fill").font(.system(size: 18)).foregroundStyle(.yellow)   // 1.23.287 参考图 01 金皇冠
                    .shadow(color: .yellow.opacity(0.45), radius: 5)
                Spacer(minLength: 8)
                NavigationLink(value: MusicRoute.chart) { MusicLGSeeAll() }.buttonStyle(.plain)
            }
            .padding(.top, 18)
        }
    }

    /// 1.23.346 类型与时段平排一行（照参考图，主页整页同步）：左胶囊，右分段，字号内距压小放得下
    private var filters: some View {
        HStack(spacing: 6) {
            kindChips
            Spacer(minLength: 6)
            periodBar
        }
        .padding(.top, 12)
    }

    private var kindChips: some View {
        HStack(spacing: 6) {
            ForEach(ChartKind.allCases) { k in
                let on: Bool = kind == k
                Button { kind = k; expanded = false } label: {
                    Text(k.rawValue).font(.system(size: 12, weight: on ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(on ? Color.black : Color.white.opacity(0.75))
                        .padding(.horizontal, 10).frame(height: 28)   // 1.23.303 主页排行榜胶囊同高
                        .background {
                            if on { MusicGlassSurface(shape: Capsule(), tint: Color.white.opacity(0.85), interactive: true) } else { MusicGlassSurface(shape: Capsule(), interactive: true) }
                        }
                        .frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .fixedSize()
    }

    /// 本周 | 本月 | 今年 | 全部（原来的时段菜单改成一条玻璃分段，同样四项）
    private var periodBar: some View {
        HStack(spacing: 0) {
            ForEach(Array(ChartPeriod.allCases.enumerated()), id: \.element.id) { i, p in
                let on: Bool = period == p
                if i > 0 { Rectangle().fill(Color.white.opacity(on || period == ChartPeriod.allCases[i - 1] ? 0 : 0.15)).frame(width: 0.5, height: 14) }
                Button { period = p; expanded = false } label: {
                    // 1.23.346 照参考图：选中的时段是粉紫渐变辉光胶囊 + 白字
                    Text(p.rawValue).font(.system(size: 12, weight: on ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(on ? Color.white : Color.white.opacity(0.7))
                        .padding(.horizontal, 8).frame(height: 26)
                        .background {
                            if on {
                                Capsule().fill(MusicGlassTone.primaryGradient).opacity(0.9)
                                    .shadow(color: MusicGlassTone.pink.opacity(0.55), radius: 7)
                            }
                        }
                        .frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        .frame(height: 32)
        .background { MusicGlassSurface(shape: Capsule()) }
        .frame(height: 44)
        .fixedSize()
    }

    @ViewBuilder private func rows(_ list: [ChartEntry]) -> some View {
        if list.count > 3 {
            let shown: Int = full || expanded ? 17 : 3
            let rest = Array(list.dropFirst(3).prefix(shown))
            VStack(spacing: 6) {
                ForEach(Array(rest.enumerated()), id: \.element.id) { i, e in
                    row(e, rank: i + 4)
                }
            }
            .padding(.top, 12)
            if !full && list.count > 6 {
                Button { withAnimation { expanded.toggle() } } label: {
                    Text(expanded ? "收起" : "展开前 \(min(20, list.count)) 名")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white)
                        .padding(.horizontal, 20).frame(height: 32).musicGlassCapsule()
                        .frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
            }
        }
    }

    private func badge() -> some View {
        // 1.23.287 参考图 01：「新上榜」是灰色小胶囊 + 白字（原来粉色）
        Text("新上榜").font(.system(size: 10, weight: .medium)).foregroundStyle(Color.white.opacity(0.85))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background { MusicRowStaticSurface(shape: Capsule()) }
    }

    private func row(_ e: ChartEntry, rank: Int) -> some View {
        let round: Bool = kind == .artists
        return HStack(spacing: 12) {
            tap(e) {
                // 1.23.303 行高约 50（屏宽 12.7%）：名次 15 / 封面 38 / 歌名 14 / 歌手 12 / 次数 12.5
                HStack(spacing: 10) {
                    Text("\(rank)").font(.system(size: 15, weight: .medium)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85)).frame(width: 22)
                    MusicCover(cover: e.cover, size: MusicLG.rowCover, corner: round ? MusicLG.rowCover / 2 : 9, gen: (e.title, e.sub))
                        .musicCoverRim(round ? MusicLG.rowCover / 2 : 9)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(e.title).font(.system(size: 15, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7).allowsTightening(true)
                            if e.isNew { badge() }
                        }
                        if !e.sub.isEmpty { Text(e.sub).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.75).allowsTightening(true) }
                    }
                    Spacer(minLength: 4)
                    Text("\(e.count) 次").font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.55)).fixedSize()
                }
                .contentShape(Rectangle())
            }
            if kind == .songs && !full {
                Button { player.play(e.tracks) } label: { MusicRowStaticCircle(icon: "play.fill", size: MusicLG.rowPlay).frame(width: 36, height: 40) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .frame(minHeight: MusicLG.rowHeight)
        .musicRowStatic(16)
    }

    /// 歌曲：点了就放；艺术家 / 专辑：进对应页面
    @ViewBuilder private func tap<V: View>(_ e: ChartEntry, @ViewBuilder _ content: () -> V) -> some View {
        if kind != .songs, let r = e.route {
            NavigationLink(value: r) { content() }.buttonStyle(.plain)
        } else {
            Button { player.play(e.tracks) } label: { content() }.buttonStyle(.plain)
        }
    }

    // MARK: 玻璃领奖台（2 1 3；第一名大一号、皇冠，二 / 三名角标；不画假底座文字以外的东西）

    private func podium(_ top: [ChartEntry]) -> some View {
        let order: [Int] = [1, 0, 2].filter { $0 < top.count }
        let k: CGFloat = MusicLG.k(min(w, 520))
        return HStack(alignment: .bottom, spacing: 8 * k) {
            ForEach(order, id: \.self) { i in
                podiumColumn(top[i], rank: i + 1, k: k)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 2)   // 1.23.287 参考图 01：台面几乎铺满内容宽
        .padding(.bottom, 2)
        .background(alignment: .bottom) { podiumStage(k) }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
    }

    // 1.23.287 参考图 01 领奖台：封面缩小（1 号约 82、2/3 号约 67，手机宽），微微后仰，
    // 1 号头顶金皇冠压住封面上沿，2/3 号外上角斜放小号牌（在封面后面露出上半截），
    // 歌名 / 歌手贴在台面前沿，台面下方金 / 银 / 铜名次圆章；台上不显示次数 / 新上榜
    private func podiumColumn(_ e: ChartEntry, rank: Int, k: CGFloat) -> some View {
        let first: Bool = rank == 1
        let side: CGFloat = (first ? 92 : 78) * k   // 1.23.305 领奖台同主页比例
        let round: Bool = kind == .artists
        let corner: CGFloat = round ? side / 2 : (first ? 12 : 10)
        return VStack(spacing: 3) {
            if first {
                ZStack {
                    Image(systemName: "crown.fill").font(.system(size: 25 * k)).foregroundStyle(
                        LinearGradient(colors: [Color(red: 1, green: 0.85, blue: 0.35), Color(red: 0.95, green: 0.62, blue: 0.1)],
                                       startPoint: .top, endPoint: .bottom))
                        .shadow(color: .yellow.opacity(0.6), radius: 8)
                    Text("1").font(.system(size: 12 * k, weight: .heavy)).foregroundStyle(Color.black.opacity(0.75)).offset(y: 3)
                }
                .frame(height: 24 * k)
                .offset(y: 7 * k)
                .zIndex(1)
            }
            tap(e) {
                ZStack(alignment: rank == 2 ? .topLeading : .topTrailing) {
                    if !first { rankTag(rank, k: k) }
                    MusicCover(cover: e.cover, size: side, corner: corner, gen: (e.title, e.sub))
                        .musicCoverRim(corner)
                        .shadow(color: (first ? MusicGlassTone.pink : Color.black).opacity(0.4), radius: first ? 14 : 8, y: 4)
                }
                // 封面微微后仰（上边往后倒），和参考图一样有一点 3D 台面感
                .rotation3DEffect(.degrees(-7), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.45)
            }
            Text(e.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).padding(.top, 5)
            if !e.sub.isEmpty { Text(e.sub).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1) }
            medal(rank, k: k).padding(.top, 6).padding(.bottom, 10 * k)
        }
    }

    /// 二 / 三名封面外上角的斜放小号牌（深色玻璃 + 银 / 铜描边，露出封面上方一截）
    private func rankTag(_ rank: Int, k: CGFloat) -> some View {
        let c: Color = rank == 2 ? Color(white: 0.85) : Color(red: 0.92, green: 0.62, blue: 0.45)
        return Text("\(rank)").font(.system(size: 13 * k, weight: .heavy)).foregroundStyle(Color.white)
            .frame(width: 23 * k, height: 20 * k)
            .background {
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 5, style: .continuous),
                                  tint: Color(red: 0.16, green: 0.15, blue: 0.24).opacity(0.55))
                    .overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(c.opacity(0.65), lineWidth: 0.8) }
            }
            .rotationEffect(.degrees(rank == 2 ? -8 : 8))
            .offset(x: rank == 2 ? -5 * k : 5 * k, y: -11 * k)
    }

    /// 台面前沿的名次圆章：1 号金色 + 两侧月桂，2 号银、3 号铜
    private func medal(_ rank: Int, k: CGFloat) -> some View {
        let c: Color = rank == 1 ? Color(red: 1, green: 0.78, blue: 0.25)
            : (rank == 2 ? Color(white: 0.88) : Color(red: 0.92, green: 0.62, blue: 0.45))
        return ZStack {
            if rank == 1 {
                HStack(spacing: 20 * k) {
                    Image(systemName: "laurel.leading")
                    Image(systemName: "laurel.trailing")
                }
                .font(.system(size: 15 * k, weight: .semibold))
                .foregroundStyle(c)
                .shadow(color: c.opacity(0.5), radius: 4)
            }
            Text("\(rank)").font(.system(size: 15 * k, weight: .bold)).foregroundStyle(c)
                .frame(width: 30 * k, height: 30 * k)
                .background { MusicGlassSurface(shape: Circle(), tint: c.opacity(0.22)) }
                .overlay { Circle().stroke(c.opacity(rank == 1 ? 0.95 : 0.65), lineWidth: rank == 1 ? 1.4 : 1) }
                .shadow(color: c.opacity(rank == 1 ? 0.45 : 0.2), radius: 5)
        }
        .frame(height: 30 * k)
    }

    /// 1.23.337 透明凸形领奖台（同主页）：1 号台最高凸起、2/3 号低台，
    /// 台身透明清玻璃，不要霓虹色边，只留白色高光反光描边与台面反光，歌名/名次章在台前。
    private func podiumStage(_ k: CGFloat) -> some View {
        GeometryReader { g in
            HStack(alignment: .bottom, spacing: 8 * k) {
                podiumBlock(rank: 2, height: 88 * k, k: k)
                podiumBlock(rank: 1, height: 116 * k, k: k)
                podiumBlock(rank: 3, height: 76 * k, k: k)
            }
            .padding(.horizontal, 2)
            .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
        }
        .frame(height: 116 * k)
        .allowsHitTesting(false)
    }

    private func podiumBlock(rank: Int, height: CGFloat, k: CGFloat) -> some View {
        // 1.23.337 去霓虹色边：台身透明清玻璃，只靠白色反光塑形（rank 只决定台高）
        _ = rank
        return ZStack(alignment: .top) {
            MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 12 * k, style: .continuous),
                              tint: Color(red: 0.20, green: 0.16, blue: 0.31).opacity(0.08), clear: true)
                .overlay {
                    RoundedRectangle(cornerRadius: 12 * k, style: .continuous)
                        .fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.03),
                                                      Color.white.opacity(0.09)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 12 * k, style: .continuous)
                        .stroke(LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0.22),
                                                        Color.white.opacity(0.50)],
                                               startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
                .shadow(color: Color.black.opacity(0.25), radius: 8, y: 3)
            Ellipse()
                .fill(LinearGradient(colors: [Color.white.opacity(0.38), Color.white.opacity(0.08)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay {
                    Ellipse()
                        .fill(Color.white.opacity(0.35))
                        .frame(height: 7 * k)
                        .padding(.horizontal, 18 * k)
                        .blur(radius: 3)
                        .offset(y: -4 * k)
                }
                .overlay { Ellipse().stroke(Color.white.opacity(0.9), lineWidth: 1) }
                .frame(height: 18 * k)
                .padding(.horizontal, 3)
                .offset(y: -8 * k)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }

    private func entries() -> [ChartEntry] {
        // 全曲库建字典 + 扫播放日志原来每次 body 都跑；按曲库+时段/类型+播放记录指纹缓存
        let key = MusicLibKey.mix([MusicLibKey.tracks(store.musicTracks), period.rawValue.hashValue,
                                   kind.rawValue.hashValue, user.playLog.count,
                                   user.playLog.last?.id.hashValue ?? 0,
                                   Int(user.playLog.last?.at.timeIntervalSince1970 ?? 0),
                                   user.plays.count, user.plays.values.reduce(0, +),
                                   Int(period.window?.0.timeIntervalSince1970 ?? 0)])
        return entriesCache.get(key) { computeEntries() }
    }

    private func computeEntries() -> [ChartEntry] {
        let lib = Dictionary(store.musicTracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var cur: [String: Int] = [:], prev: [String: Int] = [:]
        if let (start, prevStart) = period.window {
            for m in user.playLog {
                if m.at >= start { cur[m.id, default: 0] += 1 } else if m.at >= prevStart { prev[m.id, default: 0] += 1 }
            }
        } else {
            cur = user.plays
        }
        let showNew = period != .all
        switch kind {
        case .songs:
            let prevTop = Set(prev.sorted { $0.value > $1.value }.prefix(20).map(\.key))
            return cur.compactMap { id, n -> ChartEntry? in
                guard let t = lib[id] else { return nil }
                return ChartEntry(id: id, title: t.title, sub: t.artist, cover: t.cover, count: n, seconds: Double(n) * (t.duration ?? 0),
                                  isNew: showNew && !prevTop.contains(id), route: nil, tracks: [t])
            }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.title < $1.title }
            .prefix(20).map { e in
                // 1.23.65：歌曲用专辑封面（单曲自带的图坏了会显示成雪花噪点）
                var e = e
                if let t = e.tracks.first, let c = store.album(t.albumKey)?.cover { e.cover = c }
                return e
            }
        case .artists, .albums:
            func group(_ t: MusicTrack) -> String { kind == .artists ? t.albumArtistName : t.albumKey }
            var counts: [String: (Int, Double, [MusicTrack])] = [:]
            for (id, n) in cur { if let t = lib[id] { let k = group(t); var v = counts[k] ?? (0, 0, []); v.0 += n; v.1 += Double(n) * (t.duration ?? 0); v.2.append(t); counts[k] = v } }
            var pc: [String: Int] = [:]
            for (id, n) in prev { if let t = lib[id] { pc[group(t), default: 0] += n } }
            let prevTop = Set(pc.sorted { $0.value > $1.value }.prefix(20).map(\.key))
            return counts.map { k, v -> ChartEntry in
                let t = v.2[0]
                return ChartEntry(id: k, title: kind == .artists ? t.albumArtistName : (t.album.isEmpty ? "未知专辑" : t.album),
                                  sub: kind == .artists ? "" : t.albumArtistName,
                                  cover: v.2.first { $0.cover != nil }?.cover, count: v.0, seconds: v.1,
                                  isNew: showNew && !prevTop.contains(k),
                                  route: kind == .artists ? .artist(MusicEntity.artistID(t.albumArtistName)) : .album(k), tracks: v.2)
            }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.title < $1.title }
            .prefix(20).map { $0 }
        }
    }
}

/// 1.23.279 听歌排行 › 查看全部（参考图 04）：大标题 + 皇冠、胶囊 + 分段、领奖台、前 20 名行卡
struct MusicChartView: View {
    @ObservedObject private var player = MusicPlayer.shared
    var body: some View {
        ScrollView {
            MusicChartSection(full: true)
                .padding(.horizontal, 16)
                .padding(.bottom, player.current == nil ? 40 : 110)
        }
        .scrollIndicators(.hidden)
        .background(MusicUnifiedBackdrop())   // 1.23.348 与主页统一
        .environment(\.colorScheme, .dark)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 最近添加专辑 › 查看全部
struct MusicRecentAlbumsView: View {
    @ObservedObject private var store = MusicStore.shared
    @State private var recentCache = MusicDerivedCache<[MusicAlbum]>()
    @AppStorage(RecentAlbumSort.key) private var sort: RecentAlbumSort = .added
    /// 1.23.275 iPad 适配：按实际内容宽 + 宽度类别排列数（手机仍一行三张；分屏变窄也回到三张）
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize
    private var cols: [GridItem] { MusicLayout.gridColumns(mWidth, hSize) }

    var body: some View {
        let list: [MusicAlbum] = recentCache.get(MusicLibKey.mix([MusicLibKey.albums(store.albums), sort.rawValue.hashValue])) {
            sort.apply(store.recentAlbums())
        }
        return ScrollView {
            LazyVGrid(columns: cols, spacing: 14) {
                ForEach(list) { a in
                    NavigationLink(value: MusicZoom.route(a.id, "recentAll")) {
                        VStack(alignment: .leading, spacing: 4) {
                            MusicCover(cover: a.cover, gen: (a.title, a.artist))
                                .musicZoomSource(a.id, row: "recentAll", corner: 8)
                                .musicCoverRim(8)
                            Text(a.title.isEmpty ? "未知专辑" : a.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(ArtistAlias.display(a.artist)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .padding(.bottom, 90)
        }
        .background(MusicUnifiedBackdrop())   // 1.23.348 与主页统一（原无自有背景）
        .navigationTitle("最近添加专辑")
    }
}
