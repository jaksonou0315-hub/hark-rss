import SwiftUI

// MARK: - 1.23.396 播客专辑页照定版图改版：背景原封面颜色渐变（1.23.447 改中性深海军蓝，见下），
// 全部液态玻璃 2.0 透明清玻璃（封面盖略大玻璃框、播放全部/继续收听/收藏分享更多/排序/单集行），
// 文字白 / 浅灰，布局功能不变。简介「更多」原地展开/收起（原切介绍标签在折叠下方看不见，像没反应）。
// 功能不变：播放全部、继续收听、收藏、分享、更多（刷新 / 自动更新 / 编辑 / 拷贝 RSS / 取消订阅）、
// 节目 · 介绍 · 相似推荐标签、单集排序与长按菜单、下拉刷新、iPad 两栏。顶部 / 底部原菜单不动。


// MARK: - 专辑页深色主题（只给本页及更多弹窗，播客其他页奶油风不动）
// 1.23.447 封面色 / 极光色全清：背景中性深海军蓝，强调改浅蓝灰，粉只留收藏 / 正在播放；
// good / bad 是语义色（已听 / 取消订阅），不随封面变，保留。

enum PodDetailTheme {
    static let ink: Color = .white
    static let ink2: Color = Color(white: 0.78)
    static let ink3: Color = Color(white: 0.58)
    static let line: Color = Color.white.opacity(0.14)
    /// 中性强调（链接 / 剩余时长 / 标签 / 开关 tint）：浅蓝灰，同有声书 accent
    static let acc: Color = AudiobookTheme.accent
    /// 粉：只留收藏 / 正在播放等重点
    static let pink: Color = AudiobookTheme.pink
    static let glass: Color = Color.white.opacity(0.10)
    static let good: Color = Color(red: 0.35, green: 0.85, blue: 0.45)
    static let bad: Color = Color(red: 0.95, green: 0.42, blue: 0.34)
}

/// 透明清玻璃底（background 用，内容在玻璃之上）：iOS 26 真 Glass.clear（含 lite 单集行，465），旧系统静态面回退
struct PodDetailGlassBG<S: Shape>: View {
    var shape: S
    var lite = false
    var body: some View {
        ZStack {
            if #available(iOS 26.0, *) {
                // 465 lite 同走真清玻璃，tint 按原静态面浓度收淡（无阴影差异保留）
                Color.clear.glassEffect(Glass.clear.tint(lite ? PodDetailTheme.glass.opacity(0.8) : PodDetailTheme.glass), in: shape)
            } else if lite {
                shape.fill(PodDetailTheme.glass.opacity(0.8))
            } else {
                shape.fill(.ultraThinMaterial).opacity(0.30)
                shape.fill(PodDetailTheme.glass)
            }
        }
        .overlay {
            shape.stroke(LinearGradient(colors: [Color.white.opacity(0.75), Color.white.opacity(0.22),
                                                 Color.white.opacity(0.08)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.9)
        }
        .shadow(color: lite ? Color.clear : Color.black.opacity(0.28), radius: 14, y: 8)
    }
}

extension View {
    func podDetailGlass(_ r: CGFloat, lite: Bool = false) -> some View {
        background { PodDetailGlassBG(shape: RoundedRectangle(cornerRadius: r, style: .continuous), lite: lite) }
    }
    func podDetailGlassCapsule(lite: Bool = false) -> some View {
        background { PodDetailGlassBG(shape: Capsule(), lite: lite) }
    }
    func podDetailGlassCircle() -> some View { background { PodDetailGlassBG(shape: Circle()) } }
}

/// 播放全部：定版图清玻璃胶囊白字（不再黑胶囊）
struct PodDetailPrimaryStyle: ButtonStyle {
    var height: CGFloat = 47
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: max(13, height * 0.30), weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: max(44, height))
            .background { PodDetailGlassBG(shape: Capsule()) }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct PodDetailSecondaryStyle: ButtonStyle {
    var height: CGFloat = 44
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: max(13, height * 0.30), weight: .medium))
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: max(44, height))
            .background { PodDetailGlassBG(shape: Capsule()) }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// 背景：1.23.524 封面颜色（用户指定，不再藏青）。与歌手/专辑/播放器同一套
/// CinematicArtworkBackgroundEngine：封面模糊扩散 + 主辅色渐变 + 自适应暗度；
/// 本页自有引擎实例，不污染音乐首页共享背景；无封面/加载中 1001 退回奶油色系
/// 深棕兜底（PodAddTheme.ink 家族，原 AudiobookNavyBackdrop 藏青清理；
/// 本页白字/清玻璃，不用浅奶油实底以免白字压浅底）。
/// 引擎自带暗度之上再叠一层上下遮罩，白字在亮封面上也可读；玻璃仍液态玻璃 2.0。
struct PodDetailBackdrop: View {
    var cover: String?
    @StateObject private var engine = CinematicArtworkBackgroundEngine()

    var body: some View {
        ZStack {
            // 1001 无封面兜底：奶油色系深棕渐变 + RSS 橙极淡辉光（保白字可读）
            ZStack {
                LinearGradient(colors: [PodAddTheme.ink,
                                        Color(red: 0.10, green: 0.075, blue: 0.055),
                                        Color(red: 0.05, green: 0.04, blue: 0.03)] as [Color],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [PodAddTheme.acc.opacity(0.16), Color.clear] as [Color],
                               center: UnitPoint(x: 0.5, y: 0.10), startRadius: 0, endRadius: 420)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            if engine.current != nil {
                CinematicArtworkBackground(engine: engine)
                    .transition(.opacity)
            }
            // 文字可读遮罩：顶部压暗衬顶栏，底部渐暗衬单集列表，中部透封面色
            LinearGradient(colors: [.black.opacity(0.22), .clear, .black.opacity(0.42)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .animation(.easeInOut(duration: 0.8), value: engine.current?.id)
        .task(id: cover ?? "") {
            if let source = ArtworkSource.fromCover(cover) {
                await engine.setArtwork(source)
            } else {
                engine.clear() // 无封面清背景，露出奶油色系深棕兜底，不留上一节目封面
            }
        }
    }
}

enum PodDetailTab: String, CaseIterable {
    case episodes = "节目", intro = "介绍", similar = "相似推荐"
}

enum PodEpisodeSort: String, CaseIterable {
    case newest = "最新在前", oldest = "最早在前", unplayed = "只看未听完"
}

struct PodcastShowView: View {
    var id: UUID
    @ObservedObject private var store = PodcastStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var width: CGFloat = 0
    @State private var tab: PodDetailTab = .episodes
    @State private var sort: PodEpisodeSort = .newest
    @State private var showMore = false
    @State private var showEdit = false
    @State private var askRemove = false
    @State private var pendingRemove = false
    @State private var pendingEdit = false
    @State private var showPlayer = false

    init(id: UUID) {
        self.id = id
        let art = PodcastStore.shared.show(id)?.artwork
        AlbumLook.prefetch(art)
        ArtworkPrefetch.hero(art)
    }

    var body: some View {
        let m = PodMetrics(width: width, regular: hSize == .regular)
        Group {
            if let s = store.show(id) {
                page(s, m)
            } else {
                gone
            }
        }
        .frame(maxWidth: 1100, maxHeight: .infinity)   // 978 节目详情封顶居中（量宽量封顶后；手机不变）
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { PodDetailBackdrop(cover: store.show(id)?.artwork) }   // 978 背景挂全宽帧，仍整屏铺
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar { toolbarItems }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(PodDetailTheme.ink)
        .tint(PodDetailTheme.acc)
        .podToastHost()
        .sheet(isPresented: $showMore, onDismiss: afterMore) {
            PodDetailMoreSheet(id: id, onEdit: { pendingEdit = true; showMore = false },
                               onRemove: { pendingRemove = true; showMore = false })
        }
        .sheet(isPresented: $showEdit) { PodEditSheet(id: id) }
        .confirmationDialog("取消订阅这个播客？", isPresented: $askRemove, titleVisibility: .visible) {
            Button("取消订阅", role: .destructive) { store.unsubscribe(id); dismiss() }
            Button("保留", role: .cancel) {}
        } message: { Text("单集列表会从书架移除，收听进度保留在本机。") }
        .fullScreenCover(isPresented: $showPlayer) { PodcastPlayerView() }
    }

    private func afterMore() {
        if pendingEdit { pendingEdit = false; showEdit = true }
        if pendingRemove { pendingRemove = false; askRemove = true }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(PodDetailTheme.ink)
                    .frame(width: 38, height: 38).podDetailGlassCircle()
            }
            .buttonStyle(PodPressStyle())
            .hit44(3)
            .accessibilityLabel("返回")
        }
        ToolbarItem(placement: .topBarTrailing) {
            NavigationLink(value: MusicRoute.podcastPage(.search(""))) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(PodDetailTheme.ink)
                    .frame(width: 38, height: 38).podDetailGlassCircle()
            }
            .buttonStyle(PodPressStyle())
            .hit44(3)
            .accessibilityLabel("搜索")
        }
    }

    private var gone: some View {
        VStack(spacing: 14) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 32)).foregroundStyle(PodDetailTheme.ink2)
            Text("已取消订阅").font(.system(size: 15, weight: .semibold))
            Button { dismiss() } label: { Text("返回") }
                .buttonStyle(PodDetailSecondaryStyle(height: 48)).frame(maxWidth: 220)
        }
    }

    @ViewBuilder private func page(_ s: PodcastShow, _ m: PodMetrics) -> some View {
        if m.wide {
            HStack(alignment: .top, spacing: m.f(28)) {
                ScrollView {
                    header(s, m).padding(.bottom, 120)
                }
                .frame(width: min(460, max(340, width * 0.4)))
                ScrollView {
                    VStack(alignment: .leading, spacing: m.f(16)) {
                        tabs(m)
                        tabContent(s, m)
                    }
                    .padding(.bottom, 120)
                }
                .refreshable { await refresh() }
            }
            .padding(.horizontal, m.f(28))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: m.f(18)) {
                    header(s, m)
                    tabs(m)
                    tabContent(s, m)
                }
                .padding(.horizontal, m.f(20))
                .padding(.bottom, 120)
            }
            .refreshable { await refresh() }
        }
    }

    private func header(_ s: PodcastShow, _ m: PodMetrics) -> some View {
        PodDetailHeader(show: s, m: m, onPlayAll: { playAll(s) }, onResume: { resume(s) },
                        onMore: { showMore = true })
    }

    private func tabs(_ m: PodMetrics) -> some View {
        PodTabs(titles: PodDetailTab.allCases.map(\.rawValue), selected: tab.rawValue, m: m, dark: true) { t in
            withAnimation(.easeOut(duration: 0.2)) { tab = PodDetailTab(rawValue: t) ?? .episodes }
        }
    }

    @ViewBuilder private func tabContent(_ s: PodcastShow, _ m: PodMetrics) -> some View {
        switch tab {
        case .episodes:
            PodEpisodeList(show: s, m: m, sort: $sort, openPlayer: { showPlayer = true })
            PodAboutBlock(show: s, m: m)
        case .intro:
            PodIntroBlock(show: s, m: m)
        case .similar:
            PodSimilarBlock(show: s, m: m)
        }
    }

    private func playAll(_ s: PodcastShow) {
        // 939 播放全部从最旧一集顺着听
        let ts: [MusicTrack] = s.episodes.reversed().map { store.track($0, show: s) }
        guard !ts.isEmpty else { PodToast.shared.show("还没有单集，下拉刷新试试"); return }
        MusicPlayer.shared.play(ts, start: 0)
    }

    /// 最近有进度、还没听完的那集；没有就放最新一集
    private func resume(_ s: PodcastShow) {
        let ts: [MusicTrack] = store.tracks(s)
        guard !ts.isEmpty else { PodToast.shared.show("还没有单集，下拉刷新试试"); return }
        let r = MusicResume.podcasts
        let i: Int = ts.firstIndex { r.position($0.id) != nil } ?? ts.firstIndex { !r.finished($0.id) } ?? 0
        MusicPlayer.shared.play(ts, start: i)
        showPlayer = true
    }

    private func refresh() async {
        do { try await store.refresh(id) } catch { PodToast.shared.show("刷新失败：" + PodcastStore.failText(error)) }
    }
}

// MARK: - 头部

struct PodDetailHeader: View {
    var show: PodcastShow
    var m: PodMetrics
    var onPlayAll: () -> Void
    var onResume: () -> Void
    var onMore: () -> Void
    @ObservedObject private var resume = MusicResume.podcasts
    @State private var expanded = false

    var body: some View {
        VStack(spacing: m.f(12)) {
            cover
            Text(show.title)
                .font(.system(size: m.f(26), weight: .bold, design: .serif))
                .multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.75)
                .padding(.top, m.f(4))
            Text("播客 · " + show.categoryLabel + (show.author.isEmpty ? "" : " · " + show.author))
                .font(.system(size: m.f(12))).foregroundStyle(PodDetailTheme.ink2)
                .lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: 6) {
                Circle().fill(PodDetailTheme.good).frame(width: 6, height: 6)
                Text(PodcastStore.cadence(show) + " · 已更新至 \(show.episodes.count) 集")
                    .font(.system(size: m.f(12))).foregroundStyle(PodDetailTheme.ink2).lineLimit(1)
            }
            if let sum = show.summary, !sum.isEmpty {
                // 1.23.396 简介原地展开/收起；短简介三行内放得下就不显示「更多」，点了没变化像没反应
                let long: Bool = sum.count > 72
                Button {
                    if long { withAnimation(.easeInOut(duration: 0.25)) { expanded.toggle() } }
                } label: {
                    VStack(spacing: 4) {
                        Text(sum).font(.system(size: m.f(13))).foregroundStyle(PodDetailTheme.ink2)
                            .lineSpacing(3).lineLimit(expanded ? nil : 3)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if long {
                            Text(expanded ? "收起 ⌃" : "更多 ⌄").font(.system(size: m.f(12)))
                                .foregroundStyle(PodDetailTheme.ink3)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .frame(minHeight: 28)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(long ? (expanded ? "收起简介" : "展开简介") : "节目简介")
            }
            playRow.padding(.top, m.f(6))
            actionRow.padding(.top, m.f(2))
        }
        .padding(.top, m.f(6))
    }

    private var cover: some View {
        let side: CGFloat = min(m.f(252), max(176, m.width * 0.58))   // 460 封面 66%→58% 屏宽上限
        return MusicCover(cover: show.artwork, size: side, corner: m.f(20), gen: (show.title, show.author))
            .padding(m.f(7))
            .background { PodDetailGlassBG(shape: RoundedRectangle(cornerRadius: m.f(26), style: .continuous)) }
            .overlay {
                RoundedRectangle(cornerRadius: m.f(26), style: .continuous)
                    .stroke(LinearGradient(colors: [Color.white.opacity(0.95), Color.white.opacity(0.3),
                                                    Color.white.opacity(0.18)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                Label("\(show.episodes.count) 集", systemImage: "play.fill")
                    .font(.system(size: m.f(11), weight: .semibold)).foregroundStyle(PodDetailTheme.ink)
                    .padding(.horizontal, 9).frame(minHeight: 27)
                    .podDetailGlassCapsule()
                    .padding(m.f(14))
            }
    }

    private var resumeEpisode: PodcastEpisode? {
        let r = MusicResume.podcasts
        let ts: [MusicTrack] = PodcastStore.shared.tracks(show)
        if let i = ts.firstIndex(where: { r.position($0.id) != nil }) { return show.episodes[i] }
        if let i = ts.firstIndex(where: { !r.finished($0.id) }) { return show.episodes[i] }
        return show.episodes.first
    }

    private var playRow: some View {
        HStack(spacing: m.f(12)) {
            Button(action: onPlayAll) { Label("播放全部", systemImage: "play.fill") }
                .buttonStyle(PodDetailPrimaryStyle(height: m.f(52)))
                .frame(maxWidth: .infinity)
            Button(action: onResume) { resumeCard }
                .buttonStyle(PodPressStyle())
                .frame(maxWidth: .infinity)
                .accessibilityLabel("继续收听")
        }
    }

    private var resumeCard: some View {
        let e: PodcastEpisode? = resumeEpisode
        let tid: String = e.map { PodcastStore.trackId($0, show) } ?? ""
        let frac: Double = resume.progress(tid) ?? 0
        return HStack(spacing: m.f(10)) {
            MusicCover(cover: e?.image ?? show.artwork, size: m.f(38), corner: m.f(10),
                       gen: (show.title, show.author))
            VStack(alignment: .leading, spacing: 3) {
                Text("继续收听 ›").font(.system(size: m.f(13), weight: .semibold))
                    .foregroundStyle(PodDetailTheme.ink).lineLimit(1)
                Text(e?.title ?? "还没有单集").font(.system(size: m.f(11))).foregroundStyle(PodDetailTheme.ink2)
                    .lineLimit(1).minimumScaleFactor(0.85)
                HStack(spacing: 8) {
                    PodBar(frac: frac, dark: true)
                    if let remain = PodText.remain(tid, e?.duration) {
                        Text(remain).font(.system(size: m.f(10))).foregroundStyle(PodDetailTheme.ink3).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, m.f(12))
        .frame(minHeight: m.f(52))
        .podDetailGlass(m.f(26))
        .contentShape(Rectangle())
    }

    private var actionRow: some View {
        HStack(spacing: 0) {
            actionItem(show.isFav ? "heart.fill" : "heart", "收藏", a11y: show.isFav ? "取消收藏" : "收藏") {
                PodcastStore.shared.toggleFav(show.id)
                PodToast.shared.show(show.isFav ? "已取消收藏" : "已收藏")
            }
            if let u = URL(string: show.website ?? show.feed) {
                ShareLink(item: u, subject: Text(show.title)) {
                    actionLabel("square.and.arrow.up", "分享")
                }
                .buttonStyle(PodPressStyle())
                .frame(maxWidth: .infinity)
                .accessibilityLabel("分享")
            }
            actionItem("ellipsis", "更多", action: onMore)
        }
    }

    private func actionItem(_ icon: String, _ t: String, a11y: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) { actionLabel(icon, t) }
            .buttonStyle(PodPressStyle())
            .frame(maxWidth: .infinity)
            .accessibilityLabel(a11y ?? t)
    }

    private func actionLabel(_ icon: String, _ t: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(icon == "heart.fill" ? PodDetailTheme.pink : PodDetailTheme.ink)
                .frame(width: 42, height: 42).podDetailGlassCircle()
            Text(t).font(.system(size: m.f(11))).foregroundStyle(PodDetailTheme.ink2)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - 全部单集

struct PodEpisodeList: View {
    var show: PodcastShow
    var m: PodMetrics
    @Binding var sort: PodEpisodeSort
    var openPlayer: () -> Void
    @ObservedObject private var resume = MusicResume.podcasts

    var body: some View {
        let list: [PodcastEpisode] = sorted
        VStack(alignment: .leading, spacing: m.f(6)) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("全部单集").font(.system(size: m.f(17), weight: .bold, design: .serif))
                Text("\(show.episodes.count)").font(.system(size: m.f(13))).foregroundStyle(PodDetailTheme.ink2)
                Spacer()
                LockedMenu {
                    Picker("排序", selection: $sort) {
                        ForEach(PodEpisodeSort.allCases, id: \.self) { s in Text(s.rawValue).tag(s) }
                    }
                } label: {
                    Label("排序", systemImage: "arrow.up.arrow.down")
                        .font(.system(size: m.f(12), weight: .medium)).foregroundStyle(PodDetailTheme.ink)
                        .padding(.horizontal, 10).frame(minHeight: 33)
                        .podDetailGlassCapsule(lite: true)
                }
                .hit44(6)
                .accessibilityLabel("排序")
            }
            if list.isEmpty {
                Text(sort == .unplayed ? "全部听完了" : "还没有单集")
                    .font(.system(size: m.f(13))).foregroundStyle(PodDetailTheme.ink2).padding(.vertical, 18)
            }
            LazyVStack(alignment: .leading, spacing: m.f(10)) {
                ForEach(list) { e in
                    PodcastEpisodeRow(show: show, episode: e, m: m, openPlayer: openPlayer, queue939: list)
                }
            }
        }
    }

    private var sorted: [PodcastEpisode] {
        switch sort {
        case .newest: return show.episodes
        case .oldest:
            // 939 按日期真排序，无日期沉底
            return show.episodes.sorted {
                switch ($0.date, $1.date) {
                case let (a?, b?): return a < b
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return false
                }
            }
        case .unplayed:
            let r = MusicResume.podcasts
            return show.episodes.filter { !r.finished(PodcastStore.trackId($0, show)) }
        }
    }
}

struct PodcastEpisodeRow: View {
    var show: PodcastShow
    var episode: PodcastEpisode
    var m: PodMetrics
    var openPlayer: () -> Void
    var queue939: [PodcastEpisode] = []
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var resume = MusicResume.podcasts
    @ObservedObject private var downloads939 = PodcastDownloads939.shared

    var body: some View {
        let tid: String = PodcastStore.trackId(episode, show)
        let now: Bool = player.current?.id == tid
        HStack(alignment: .center, spacing: m.f(12)) {
            Button { open(now) } label: { info(tid, now: now) }
                .buttonStyle(PodPressStyle())
            VStack(spacing: 5) {
                Button { toggle(now) } label: {
                    Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(PodDetailTheme.ink)
                        .offset(x: now && player.playing ? 0 : 1.5)
                        .frame(width: 41, height: 41).podDetailGlassCircle()
                        .contentShape(Circle())
                }
                .buttonStyle(PodPressStyle())
                .hit44(2)
                .accessibilityLabel(now && player.playing ? "暂停" : "播放")
                if let dst = downloads939.state939(showId: show.id, episodeId: episode.id) {
                    switch dst {
                    case .done:
                        Text("已下载").font(.system(size: m.f(10), weight: .medium))
                            .foregroundStyle(PodDetailTheme.good).lineLimit(1)
                    case .downloading(let f):
                        Text(f >= 0 ? "下载 \(Int(f * 100))%" : "下载中")
                            .font(.system(size: m.f(10), weight: .medium))
                            .foregroundStyle(PodDetailTheme.acc).lineLimit(1)
                    case .failed:
                        Text("下载失败").font(.system(size: m.f(10), weight: .medium))
                            .foregroundStyle(Color(red: 0.85, green: 0.3, blue: 0.25)).lineLimit(1)
                    }
                }
                if resume.finished(tid) {
                    Text("已听").font(.system(size: m.f(10), weight: .medium))
                        .foregroundStyle(PodDetailTheme.good)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(PodDetailTheme.good.opacity(0.14)))
                } else if let remain = PodText.remain(tid, episode.duration) {
                    Text(remain).font(.system(size: m.f(10))).foregroundStyle(PodDetailTheme.acc)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(width: m.f(58))
        }
        .padding(.horizontal, m.f(12))
        .padding(.vertical, m.f(12))
        .podDetailGlass(m.f(20), lite: true)
        .lockedContextMenu { menuItems(tid) }
    }

    private func info(_ tid: String, now: Bool) -> some View {
        HStack(alignment: .top, spacing: m.f(12)) {
            MusicCover(cover: episode.image ?? show.artwork, size: m.f(62), corner: m.f(12),
                       gen: (show.title, show.author))
                .padding(3)
                .background { PodDetailGlassBG(shape: RoundedRectangle(cornerRadius: m.f(14), style: .continuous), lite: true) }
            VStack(alignment: .leading, spacing: 3) {
                Text(titleText)
                    .font(.system(size: m.f(14), weight: .semibold))
                    .foregroundStyle(now ? PodDetailTheme.pink : PodDetailTheme.ink)
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)
                if let sum = episode.summary, !sum.isEmpty {
                    Text(sum).font(.system(size: m.f(12))).foregroundStyle(PodDetailTheme.ink2)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
                Text(meta).font(.system(size: m.f(11))).foregroundStyle(PodDetailTheme.ink3).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private var titleText: String {
        if let n = episode.number, !episode.title.contains("\(n)") { return "E\(n) · " + episode.title }
        return episode.title
    }

    private var meta: String {
        var parts: [String] = []
        if episode.date != nil { parts.append(PodText.ago(episode.date)) }
        if let mm = PodText.minutes(episode.duration) { parts.append(mm) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func menuItems(_ tid: String) -> some View {
        let t: MusicTrack = PodcastStore.shared.track(episode, show: show)
        if MusicResume.podcasts.finished(tid) {
            Button { MusicResume.podcasts.reset([tid]) } label: { Label("标记为未听", systemImage: "circle") }
        } else {
            Button {
                // 851 正在放这一集时标已听要停播防续播覆盖（同播放页）
                if MusicPlayer.shared.current?.id == t.id { MusicPlayer.shared.markCurrentDone851() }
                else { MusicResume.podcasts.markDone([t]) }
            } label: { Label("标记为已听完", systemImage: "checkmark.circle") }
        }
        Button { MusicPlayer.shared.playNext(t) } label: { Label("下一个播放", systemImage: "text.insert") }
        // 939 下载离线入口
        switch downloads939.state939(showId: show.id, episodeId: episode.id) {
        case .done:
            Button(role: .destructive) {
                downloads939.delete939(showId: show.id, episodeId: episode.id)
                PodToast.shared.show("已删除下载")
            } label: { Label("删除下载", systemImage: "trash") }
        case .downloading:
            Button { downloads939.cancel939(showId: show.id, episodeId: episode.id) } label: {
                Label("取消下载", systemImage: "xmark.circle")
            }
        default:
            Button { downloads939.download939(show: show, episode: episode) } label: {
                Label("下载这一集（离线听）", systemImage: "arrow.down.circle")
            }
        }
        Button {
            UIPasteboard.general.string = episode.url
            PodToast.shared.show("已拷贝音频地址")
        } label: { Label("拷贝音频地址", systemImage: "doc.on.doc") }
    }

    private func start() {
        // 939 队列跟随当前排序（最旧在前/未听），不再倒序连播
        let eps: [PodcastEpisode] = queue939.isEmpty ? show.episodes : queue939
        let i: Int = eps.firstIndex(of: episode) ?? 0
        player.play(eps.map { PodcastStore.shared.track($0, show: show) }, start: i)
    }

    private func open(_ now: Bool) {
        if !now { start() }
        openPlayer()
    }

    private func toggle(_ now: Bool) {
        if now { player.toggle() } else { start() }
    }
}

// MARK: - 关于 / 介绍 / 相似推荐

struct PodAboutBlock: View {
    var show: PodcastShow
    var m: PodMetrics
    var body: some View {
        VStack(alignment: .leading, spacing: m.f(10)) {
            Text("关于这个播客").font(.system(size: m.f(16), weight: .bold, design: .serif))
            if let sum = show.summary, !sum.isEmpty {
                Text(sum).font(.system(size: m.f(13))).foregroundStyle(PodDetailTheme.ink2).lineSpacing(3)
            }
            PodFlow(spacing: 8) {
                ForEach(tags, id: \.self) { t in PodChip(title: t, height: m.f(36), dark: true) }
            }
        }
        .padding(.top, m.f(14))
    }
    private var tags: [String] {
        var out: [String] = [show.categoryLabel]
        if let g = show.genre { let z = PodcastGenre.zh(g); if !out.contains(z) { out.append(z) } }
        out.append(show.viaLabel)
        return out.filter { $0 != "未分类" }
    }
}

struct PodIntroBlock: View {
    var show: PodcastShow
    var m: PodMetrics
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("主理人", show.author.isEmpty ? "未知" : show.author)
            row("分类", show.categoryLabel)
            row("节目数", "\(show.episodes.count) 期")
            row("更新", PodcastStore.cadence(show))
            row("自动更新", show.auto ? "已开启" : "已关闭")
            row("来源", show.viaLabel)
            row("添加于", PodText.day(show.addedAt).isEmpty ? "—" : PodText.day(show.addedAt))
            if let n = show.note, !n.isEmpty { row("备注", n) }
            if let sum = show.summary, !sum.isEmpty {
                Text(sum).font(.system(size: m.f(13))).foregroundStyle(PodDetailTheme.ink2).lineSpacing(3)
                    .padding(.top, m.f(16))
                    .textSelection(.enabled)
            }
            if let w = show.website, let u = URL(string: w) {
                Link(destination: u) {
                    Label("节目官网", systemImage: "safari").font(.system(size: m.f(13), weight: .medium))
                }
                .foregroundStyle(PodDetailTheme.acc)
                .frame(minHeight: 44)
                .padding(.top, 6)
            }
        }
    }
    private func row(_ k: String, _ v: String) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                Text(k).foregroundStyle(PodDetailTheme.ink2)
                Spacer(minLength: 16)
                Text(v).foregroundStyle(PodDetailTheme.ink).multilineTextAlignment(.trailing)
            }
            .font(.system(size: m.f(13)))
            .padding(.vertical, m.f(13))
            Rectangle().fill(PodDetailTheme.line).frame(height: 0.6)
        }
    }
}

struct PodSimilarBlock: View {
    var show: PodcastShow
    var m: PodMetrics
    @ObservedObject private var store = PodcastStore.shared
    var body: some View {
        let list: [PodcastShow] = similar
        VStack(alignment: .leading, spacing: m.f(12)) {
            Text("来自你的书架").font(.system(size: m.f(11), weight: .medium)).foregroundStyle(PodDetailTheme.acc)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().stroke(PodDetailTheme.acc.opacity(0.6), lineWidth: 1))
            if list.isEmpty {
                Text("书架上还没有别的节目。").font(.system(size: m.f(13))).foregroundStyle(PodDetailTheme.ink2)
            }
            ForEach(list) { s in PodShowRow(show: s, m: m, dark: true) }
            NavigationLink(value: MusicRoute.podcastPage(.search(query))) {
                Label("在 Apple 播客目录找相似的", systemImage: "magnifyingglass")
            }
            .buttonStyle(PodDetailSecondaryStyle(height: m.f(48)))
            .padding(.top, 6)
        }
    }
    private var query: String {
        if let g = show.genre, !g.isEmpty { return PodcastGenre.zh(g) }
        return show.categoryLabel == "未分类" ? show.title : show.categoryLabel
    }
    private var similar: [PodcastShow] {
        let others: [PodcastShow] = store.shows.filter { $0.id != show.id }
        let same: [PodcastShow] = others.filter { $0.categoryLabel == show.categoryLabel }
        let rest: [PodcastShow] = others.filter { $0.categoryLabel != show.categoryLabel }
        return Array((same + rest).prefix(12))
    }
}

// MARK: - 更多 / 编辑（奶油版 sheet）

struct PodDetailMoreSheet: View {
    var id: UUID
    var onEdit: () -> Void
    var onRemove: () -> Void
    @ObservedObject private var store = PodcastStore.shared
    @State private var refreshing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(store.show(id)?.title ?? "播客")
                .font(.system(size: 18, weight: .bold, design: .serif)).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 6)
            row("刷新", "arrow.clockwise", trailing: refreshing ? AnyView(ProgressView().controlSize(.small)) : nil) { refresh() }
            divider
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath").frame(width: 24)
                Toggle("自动更新", isOn: autoBinding).tint(.green)   // 723 开关绿
            }
            .font(.system(size: 13))
            .padding(.horizontal, 20).frame(minHeight: 47)
            divider
            Group {
                row(isFav ? "取消收藏" : "收藏", isFav ? "heart.fill" : "heart", trailing: nil) {
                    store.toggleFav(id)
                }
                divider
                row("编辑分类、备注与收藏", "pencil", trailing: nil, action: onEdit)
                divider
                row("拷贝 RSS 地址", "link", trailing: nil) {
                    if let feed = store.show(id)?.feed, !feed.isEmpty {
                        UIPasteboard.general.string = feed
                        PodToast.shared.show("已拷贝 RSS 地址")
                    } else {
                        PodToast.shared.show("这个节目已不在书架，没有地址可拷贝")
                    }
                }
                divider
                row("取消订阅", "trash", trailing: nil, red: true, action: onRemove)
            }
        }
        .padding(.bottom, 16)
        .foregroundStyle(PodAddTheme.ink)   // 723 奶油底深字
        .sheetSize623(.fit)   // 662 短菜单贴内容高，不再 fixed 62% 空一截
        .presentationDragIndicator(.visible)
        .presentationBackground { PodAddBackground() }   // 723 奶油底同721/722，去玻璃模糊太透
        .environment(\.colorScheme, .light)
    }

    private var isFav: Bool { store.show(id)?.isFav == true }
    private var autoBinding: Binding<Bool> {
        Binding(get: { store.show(id)?.auto ?? true }, set: { store.setAuto(id, $0) })
    }

    private var divider: some View { Rectangle().fill(PodAddTheme.line).frame(height: 0.6).padding(.horizontal, 20) }

    private func row(_ t: String, _ icon: String, trailing: AnyView?, red: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 24)
                    .foregroundStyle(icon == "heart.fill" ? PodDetailTheme.pink : (red ? PodAddTheme.bad : PodAddTheme.ink))
                Text(t)
                Spacer()
                if let trailing { trailing }
            }
            .font(.system(size: 13))
            .foregroundStyle(red ? PodAddTheme.bad : PodAddTheme.ink)
            .padding(.horizontal, 20).frame(minHeight: 47)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func refresh() {
        guard !refreshing else { return }
        refreshing = true
        Task {
            do { try await store.refresh(id); PodToast.shared.show("已刷新") }
            catch { PodToast.shared.show("刷新失败：" + PodcastStore.failText(error)) }
            refreshing = false
        }
    }
}

/// 编辑分类、备注与收藏
struct PodEditSheet: View {
    var id: UUID
    @ObservedObject private var store = PodcastStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var opts = PodOptions()
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            PodMeasure { m in
                ScrollView {
                    PodOptionsForm(opts: $opts, m: m, cream: true)
                        .padding(.horizontal, m.f(20))
                        .padding(.vertical, 13)
                }
            }
            .background { PodAddBackground() }
            .navigationTitle("编辑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save(); dismiss() }.fontWeight(.semibold) }
            }
        }
        .foregroundStyle(PodAddTheme.ink)
        .tint(PodAddTheme.acc)
        .sheetSize623(.fixed)   // 623 固定62%可上拉large；编辑表单带 NavigationStack+键盘，fit 外壳 ScrollView 会撑坏导航栏高度，故不 fit
        .presentationDragIndicator(.visible)
        .presentationBackground { PodAddBackground() }
        .environment(\.colorScheme, .light)
        .onAppear {
            guard !loaded, let s = store.show(id) else { return }
            loaded = true
            opts = PodOptions(show: s)
        }
    }

    private func save() {
        guard store.show(id) != nil else {
            PodToast.shared.show("节目已不在书架，没有保存")
            return
        }
        let o: PodOptions = opts
        if store.update(id, { o.apply(to: &$0) }) {
            PodToast.shared.show(store.saveError939 == nil ? "已保存" : "已改，但保存到文件失败")
        } else {
            PodToast.shared.show("节目已不在书架，没有保存")
        }
    }
}
