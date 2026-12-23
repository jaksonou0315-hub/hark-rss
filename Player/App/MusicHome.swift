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
        .foregroundStyle(on ? Color.black : (podcast ? PodAddTheme.ink : Color.primary))   // 1.23.525 播客奶油底未选中胶囊图标改深棕（原 primary 在深色环境=白，奶油上看不清）
        .background { chipBackground(on) }
    }

    /// 1.23.304 选中：唯一的滑块（matchedGeometryEffect 跟着选中项走）真 Liquid Glass 白 tint；
    /// 没选中：无色真玻璃胶囊（旧版粉实心/灰实心模拟）
    @ViewBuilder private func chipBackground(_ on: Bool) -> some View {
        if on {
            MusicGlassSurface(shape: Capsule(), tint: Color.white.opacity(0.85), glow: true, interactive: true)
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


/// 白灰「玻璃心」（我喜欢的；SF 心形 + 白灰渐变 + 高光，不用图片，1.23.464 粉删）
struct MusicLGHeart: View {
    var size: CGFloat
    var pink634 = false   // 634 仅音乐主页「我喜欢的」大格 .heart 粉 #ff6b8b、filter none（其余页白灰玻璃心不变）
    @Environment(\.colorScheme) private var scheme781   // 781 浅色（白页/白菜单）白灰心看不见，改深灰；粉心口径不变
    var body: some View {
        ZStack {
            if pink634 {
                Image(systemName: "heart.fill")
                    .font(.system(size: size))
                    .foregroundStyle(Color(red: 1, green: 107 / 255, blue: 139 / 255))
            } else {
                Image(systemName: "heart.fill")
                    .font(.system(size: size))
                    .foregroundStyle(LinearGradient(colors: scheme781 == .light
                                                        ? [Color(white: 0.28), Color(white: 0.48)]   // 781 浅色深灰渐变，白底可读
                                                        : [Color.white, Color(red: 0.72, green: 0.72, blue: 0.75)],
                                                    startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: scheme781 == .light ? Color.black.opacity(0.18) : MusicGlassTone.accent.opacity(0.6),
                            radius: size * 0.25)
                Image(systemName: "heart.fill")
                    .font(.system(size: size * 0.42))
                    .foregroundStyle(Color.white.opacity(0.35))
                    .blur(radius: size * 0.05)
                    .offset(x: -size * 0.18, y: -size * 0.14)
            }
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
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 25)).foregroundStyle(.tertiary)
                    Text("\(period.rawValue)还没有播放记录").font(.system(size: 13.5, weight: .medium)).foregroundStyle(.secondary)
                    Text("听过的歌会按次数排在这里").font(.system(size: 12)).foregroundStyle(full ? Color.black.opacity(0.55) : Color.secondary)   // 809 整页白底副字黑55%（原 tertiary 黑~30%太淡）
                }
                .frame(maxWidth: .infinity).padding(.vertical, 22)
                .background {   // 781 整页白底浅灰卡，主页节原玻璃不变
                    if full { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(SourceInk759.card) }
                    else { MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), clear: true) }
                }
                .padding(.top, 14)
            } else {
                podium(Array(list.prefix(3)))
                    .padding(.top, 20)
                rows(list)
                if !full { Text("根据本机的播放记录统计。").font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity).padding(.top, 10) } // 648 整页删底部说明（已进顶栏副题）
            }
        }
    }

    @ViewBuilder private var title: some View {
        if full {
            EmptyView() // 648 标题移到顶栏中间，左上大标题删
        } else {
            HStack(alignment: .center, spacing: 6) {
                Text("听歌排行榜").font(.system(size: 16.5, weight: .bold)).lineLimit(1)
                Image(systemName: "crown.fill").font(.system(size: 16)).foregroundStyle(.yellow)   // 1.23.287 参考图 01 金皇冠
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
        .dynamicTypeSize(.large)   // 802 字号锁定，大字体下胶囊行不溢出切边
        .padding(.top, 12)
    }

    private var kindChips: some View {
        HStack(spacing: 6) {
            ForEach(ChartKind.allCases) { k in
                let on: Bool = kind == k
                Button { kind = k; expanded = false } label: {
                    Text(k.rawValue).font(.system(size: 12, weight: on ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(on ? (full ? Color.white : Color.black) : (full ? Color.black.opacity(0.75) : Color.white.opacity(0.75)))   // 781 整页选中黑胶囊白字、未选深字；主页不变
                        .padding(.horizontal, 9).frame(height: 25)   // 1.23.303 主页排行榜胶囊同高
                        .background {
                            if full { Capsule().fill(on ? Color.black : Color.black.opacity(0.05)) } // 781 整页黑选中/浅灰未选
                            else if on { MusicGlassSurface(shape: Capsule(), tint: Color.white.opacity(0.85), interactive: true) } else { MusicGlassSurface(shape: Capsule(), interactive: true) }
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
                if i > 0 { Rectangle().fill((full ? Color.black : Color.white).opacity(on || period == ChartPeriod.allCases[i - 1] ? 0 : 0.15)).frame(width: 0.5, height: 14) }   // 781 整页分隔翻黑
                Button { period = p; expanded = false } label: {
                    // 1.23.346 照参考图：选中的时段是白灰渐变辉光胶囊 + 白字
                    Text(p.rawValue).font(.system(size: 12, weight: on ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(on ? (full ? Color.white : Color.black) : (full ? Color.black.opacity(0.7) : Color.white.opacity(0.7)))   // 781 整页选中白字未选深字
                        .padding(.horizontal, 7).frame(height: 23)
                        .background {
                            if on {
                                Capsule().fill(full ? Color.black : Color.white)   // 781 整页选中黑胶囊
                                    .shadow(color: Color.white.opacity(full ? 0 : 0.25), radius: 7)
                            }
                        }
                        .frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        .frame(height: 28)
        .background { if full { Capsule().fill(Color.black.opacity(0.05)) } else { MusicGlassSurface(shape: Capsule()) } } // 781 整页时段条浅灰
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
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.black)   // 808 排行白底展开钮黑字（原白字压白胶囊）
                        .padding(.horizontal, 16).frame(height: 28).musicGlassCapsule()
                        .frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
            }
        }
    }

    private func badge() -> some View {
        // 1.23.287 参考图 01：「新上榜」是灰色小胶囊 + 白字（原来白色）
        Text("新上榜").font(.system(size: 10, weight: .medium)).foregroundStyle(full ? Color.black.opacity(0.65) : Color.white.opacity(0.85))   // 781 整页徽章深字
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background { if full { Capsule().fill(Color.black.opacity(0.06)) } else { MusicRowStaticSurface(shape: Capsule()) } } // 781 整页徽章浅灰
    }

    private func row(_ e: ChartEntry, rank: Int) -> some View {
        let round: Bool = kind == .artists
        return HStack(spacing: 12) {
            tap(e) {
                // 1.23.303 行高约 50（屏宽 12.7%）：名次 15 / 封面 38 / 歌名 14 / 歌手 12 / 次数 12.5
                HStack(spacing: 10) {
                    Text("\(rank)").font(.system(size: 13.5, weight: .medium)).monospacedDigit()
                        .foregroundStyle(full ? Color.black.opacity(0.85) : Color.white.opacity(0.85)).frame(width: 22)   // 781 整页名次深字
                    MusicCover(cover: e.cover, size: MusicLG.rowCover, corner: round ? MusicLG.rowCover / 2 : 9, gen: (e.title, e.sub))
                        .musicCoverRim(round ? MusicLG.rowCover / 2 : 9, enabled: !full)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(e.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7).allowsTightening(true)
                            if e.isNew { badge() }
                        }
                        if !e.sub.isEmpty { Text(e.sub).font(.system(size: 12)).foregroundStyle(full ? Color.black.opacity(0.55) : Color.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.75).allowsTightening(true) }   // 781
                    }
                    Spacer(minLength: 4)
                    Text("\(e.count) 次").font(.system(size: 11)).monospacedDigit().foregroundStyle(full ? Color.black.opacity(0.55) : Color.white.opacity(0.55)).fixedSize()   // 781
                }
                .contentShape(Rectangle())
            }
            if kind == .songs && !full {
                Button { player.play(e.tracks) } label: { MusicRowStaticCircle(icon: "play.fill", size: MusicLG.rowPlay).frame(width: 36, height: 40) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放").hit44(4)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .frame(minHeight: MusicLG.rowHeight)
        .background {   // 781 整页浅灰卡圆角14（原 flat648 白8%白底不可见），主页原样
            if full { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(SourceInk759.card) }
            else { MusicRowStaticSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
        }
    }

    /// 歌曲：点了就放；艺术家 / 专辑：进对应页面
    @ViewBuilder private func tap<V: View>(_ e: ChartEntry, @ViewBuilder _ content: () -> V) -> some View {
        if kind != .songs, let r = e.route {
            NavigationLink(value: r) { content() }.buttonStyle(.plain)
        } else {
            Button { player.play(e.tracks) } label: { content() }.buttonStyle(.plain)
        }
    }

    // MARK: 平面领奖台（2 1 3；1.23.466，同主页）

    /// 1.23.466 领奖台（同主页）：海报玻璃贴合封面；
    /// 下方增加平面台阶（液态玻璃 2.0、只要平面不要 3D），三台共用一条平面基线。
    /// 1.23.467 封面上方去掉 1/2/3 数字和 2/3 名皇冠，只留第一名的皇冠。
    private func podium(_ top: [ChartEntry]) -> some View {
        let order: [Int] = [1, 0, 2].filter { $0 < top.count }
        let k: CGFloat = MusicLG.k(min(w, 520))
        return VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 6 * k) { // 682 三列间距6
                ForEach(order, id: \.self) { i in
                    podiumColumn(top[i], rank: i + 1, k: k)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
    }

    private func podiumColumn(_ e: ChartEntry, rank: Int, k: CGFloat) -> some View {
        let first: Bool = rank == 1
        let side: CGFloat = (first ? 88 : 72) * k // 682 封面88/72
        let round: Bool = kind == .artists
        let corner: CGFloat = round ? side / 2 : 14 * k
        return VStack(spacing: 0) { // 682 收紧：组内固定距
            // 1.23.467 封面上方只留第一名的皇冠，1/2/3 数字和 2/3 名皇冠去掉；
            // 682 无占位，三列底部对齐
            if first {
                Image(systemName: "crown.fill")
                    .font(.system(size: 20 * k))
                    .foregroundStyle(.yellow)
                    .padding(.bottom, 4 * k)
                    .accessibilityHidden(true)
            }
            tap(e) {
                MusicCover(cover: e.cover, size: side, corner: corner, gen: (e.title, e.sub))
                    .shadow(color: Color.black.opacity(0.3), radius: 8, y: 6)
            }
            // 713 同主页：歌名自然高、歌手紧贴下3*k，不再共用预留行高拉开间距
            VStack(spacing: 3 * k) {
                Text(e.title).font(.system(size: full ? 13 : 12.5, weight: .semibold))
                    .foregroundStyle(full ? Color.primary : Color.white)   // 781 整页领奖台题深字，金银铜台保留
                    .multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.75).allowsTightening(true)
                Text(e.sub.isEmpty ? "\(e.count) 次" : "\(e.sub) · \(e.count) 次")
                    .font(.caption2).monospacedDigit()
                    .foregroundStyle(full ? Color.black.opacity(0.55) : Color.white.opacity(0.72))   // 781
                    .lineLimit(1).minimumScaleFactor(0.75).allowsTightening(true)
            }
            .padding(.top, 10 * k) // 713 封面到歌名10，歌名歌手间距3
            .padding(.horizontal, 4 * k)
            // 下方平面台阶：1 最高、2 次之、3 最低，底边与基线齐平
            MusicFlatPodiumStep466(rank: rank,
                                   height: (rank == 1 ? 74 : (rank == 2 ? 56 : 44)) * k, // 682 台高74/56/44
                                   scale: k, cover: e.cover, flat644: !full, medal648: full)
                .padding(.top, 12 * k) // 713 文字组到台子12
        }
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
            let notArtist648: Set<String> = ["影视", "群星", "Various Artists", "未知歌手", "Unknown Artist"] // 648 艺术家榜排除占位名
            return counts.filter { !(full && kind == .artists && notArtist648.contains($0.key.trimmingCharacters(in: .whitespaces))) }.map { k, v -> ChartEntry in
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
        .whitePage758()   // 781 听歌排行白底+light+字号锁定（原统一深底）
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { MusicWhiteNavTitle781(title: "听歌排行 👑", sub: "根据本机播放记录") } } // 648 标题居中；781 深字版
    }
}

/// 最近添加专辑 › 查看全部
struct MusicRecentAlbumsView: View {
    @ObservedObject private var store = MusicStore.shared
    @State private var recentCache = MusicDerivedCache<[MusicAlbum]>()
    @AppStorage(RecentAlbumSort.key) private var sort: RecentAlbumSort = .added
    // 1.23.554 右上 ⋯（排序）改底部弹窗（552 漏网补齐）
    @State private var showMenu554 = false
    @EnvironmentObject private var artworkEngine554: CinematicArtworkBackgroundEngine
    /// 1.23.275 iPad 适配：按实际内容宽 + 宽度类别排列数（手机仍一行三张；分屏变窄也回到三张）
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize
    private var cols: [GridItem] { MusicLayout.gridColumns(mWidth, hSize) }

    var body: some View {
        let list: [MusicAlbum] = recentCache.get(MusicLibKey.mix([MusicLibKey.albums(store.albums), sort.rawValue.hashValue])) {
            sort.apply(store.recentAlbums())
        }
        return ScrollView {
            // 603 按代码包 最近添加专辑.html：大标题「最近添加」32/800 + 副题「专辑」14
            // 下距 16 → 三列网格列距 10 行距 18，封面圆角 12 阴影，EP 牌右下
            // （专辑名带独立 EP 才标，不造假），名 13 上距 7、歌手 11.5 上距 2。
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {   // 781 同 MusicSubHead597 尺寸，副题改深字（共用件写死白55%）
                    Text("最近添加").font(.system(size: 32, weight: .heavy)).lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("专辑").font(.system(size: 14)).foregroundStyle(Color.black.opacity(0.55))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 16)
                LazyVGrid(columns: cols, spacing: 18) {
                    ForEach(list) { a in
                        NavigationLink(value: MusicZoom.route(a.id, "recentAll")) {
                            VStack(alignment: .leading, spacing: 0) {
                                MusicCover(cover: a.cover, corner: 12, gen: (a.title, a.artist))
                                    .musicZoomSource(a.id, row: "recentAll", corner: 12)
                                    .musicCoverRim(12)
                                    .overlay(alignment: .bottomTrailing) {
                                        if Self.isEP603(a.title) {
                                            Text("EP").font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(Color.white)
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .fill(Color.black.opacity(0.55)))
                                                .padding(6)
                                        }
                                    }
                                    .shadow(color: .black.opacity(0.18), radius: 16, y: 6)   // 781 白底影收浅
                                Text(a.title.isEmpty ? "未知专辑" : a.title)
                                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.primary)   // 781 白底深字
                                    .lineLimit(1).truncationMode(.tail).padding(.top, 7)
                                Text(ArtistAlias.display(a.artist))
                                    .font(.system(size: 11.5)).foregroundStyle(Color.black.opacity(0.55))
                                    .lineLimit(1).truncationMode(.tail).padding(.top, 2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .albumLongPress807(a)   // 807 长按底部弹窗
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 140)
        }
        .whitePage758()   // 781 最近专辑白底+light+字号锁定（原封面深底撤）
        .navigationTitle("")  // 603 页内大标题，导航栏不重复
        .overlay {
            // 781 overlay 在 whitePage758 之后挂、吃不到它的标记，菜单显式补 true 白底深字（见下 environment）
            if showMenu554 {
                MusicSheet552(tint: artworkEngine554.current?.primary
                                ?? Color(red: 84 / 255, green: 104 / 255, blue: 128 / 255),
                              glass787: true, onClose: { closeMenu554() }) {
                    MusicSheetHead552(title: "最近添加专辑",
                                      subtitle: "\(list.count) 张专辑 · 按\(sort.rawValue)排序") {
                        MusicCover(cover: list.first(where: { $0.cover?.isEmpty == false })?.cover,
                                   size: 50, corner: 10)
                    }
                    MusicSheetGroupTitle552(text: "排序")
                    MusicSheetGroup552(last: true) {
                        ForEach(Array(RecentAlbumSort.allCases.enumerated()), id: \.element.id) { i, s in
                            if i > 0 { MusicSheetSep552() }
                            MusicSheetRow552(title: s.rawValue,
                                             icon: sort == s ? "checkmark" : "arrow.up.arrow.down",
                                             value: sort == s ? "当前" : "") {
                                sort = s
                                closeMenu554()
                            }
                        }
                    }
                }
                .environment(\.isWhitePage758, true)   // 781 最近专辑白页菜单白底深字
            }
        }
        // 1.23.392 右上三点（排序，沿用既有 RecentAlbumSort）；1.23.554 改底部弹窗
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu554.toggle() }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("排序")
            }
        }
    }

    /// 603 EP 牌：专辑名带独立词 EP（前后非英文字母）才标
    private static func isEP603(_ t: String) -> Bool {
        t.range(of: "(?<![A-Za-z])EP(?![A-Za-z])",
                options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func closeMenu554() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu554 = false }
    }
}
