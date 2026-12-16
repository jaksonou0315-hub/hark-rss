import SwiftUI

// MARK: - 1.23.277 节目详情（23–27）：封面 + PODCAST + 节目名、简介、主理人、自动更新 / 分类 / 来源卡、
// 播放全部 / 收藏 / 继续收听 / ⋯；标签 节目 · 介绍 · 相似推荐。iPad 宽屏左右两栏（左信息、右标签内容）。
// 名字 PodcastShowView 不变（MusicRouteView 的 .podcast 路由、书架 zoom 转场照旧）。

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

    /// 1.23.268 推入时就预取背景素材，背景和 zoom 同步出现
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
        .background { PodDetailBackground(artwork: store.show(id)?.artwork, wide: m.wide) }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { toolbarItems }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(PodTheme.ink)
        .tint(PodTheme.acc)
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
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let s = store.show(id) {
                Button { showMore = true } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("更多")
                if let u = URL(string: s.website ?? s.feed) {
                    ShareLink(item: u, subject: Text(s.title)) { Image(systemName: "arrowshape.turn.up.right") }
                        .accessibilityLabel("分享")
                }
            }
        }
    }

    private var gone: some View {
        VStack(spacing: 16) {
            Image(systemName: "antenna.radiowaves.left.and.right").font(.system(size: 40)).foregroundStyle(PodTheme.ink2)
            Text("已取消订阅").font(.headline)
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
                    VStack(alignment: .leading, spacing: m.f(18)) {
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
                VStack(alignment: .leading, spacing: m.f(20)) {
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
                        onMore: { showMore = true }, onIntro: { withAnimation { tab = .intro } })
    }

    private func tabs(_ m: PodMetrics) -> some View {
        PodTabs(titles: PodDetailTab.allCases.map(\.rawValue), selected: tab.rawValue, m: m) { t in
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
        let ts: [MusicTrack] = store.tracks(s)
        guard !ts.isEmpty else { return }
        MusicPlayer.shared.play(ts, start: 0)
    }

    /// 最近有进度、还没听完的那集；没有就放最新一集
    private func resume(_ s: PodcastShow) {
        let ts: [MusicTrack] = store.tracks(s)
        guard !ts.isEmpty else { return }
        let r = MusicResume.podcasts
        let i: Int = ts.firstIndex { r.position($0.id) != nil } ?? ts.firstIndex { !r.finished($0.id) } ?? 0
        MusicPlayer.shared.play(ts, start: i)
        showPlayer = true
    }

    private func refresh() async {
        do { try await store.refresh(id) } catch { PodToast.shared.show("刷新失败：" + PodcastStore.failText(error)) }
    }
}

/// 背景：封面模糊 + 主色（缓存好的素材，不在 body 里解码），下沉到近黑
struct PodDetailBackground: View {
    var artwork: String?
    var wide: Bool
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .top) {
                PodTheme.bg
                BackgroundCrossfade(key: artwork ?? "")
                    .frame(height: wide ? g.size.height : min(g.size.height, max(420, g.size.width * 1.25)))
                    .opacity(0.6)
                LinearGradient(colors: [Color.black.opacity(0.25), PodTheme.bg.opacity(0.55), PodTheme.bg],
                               startPoint: .top, endPoint: UnitPoint(x: 0.5, y: wide ? 1 : 0.55))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - 头部

struct PodDetailHeader: View {
    var show: PodcastShow
    var m: PodMetrics
    var onPlayAll: () -> Void
    var onResume: () -> Void
    var onMore: () -> Void
    var onIntro: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: m.f(16)) {
            titleRow
            if let sum = show.summary {
                Button(action: onIntro) {
                    Text(sum).font(.system(size: m.f(16))).foregroundStyle(PodTheme.ink2).lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
            hostLine
            PodInfoCard(show: show, m: m)
            actions
        }
        .padding(.top, m.f(24))
    }

    private var titleRow: some View {
        HStack(alignment: .center, spacing: m.f(18)) {
            MusicCover(cover: show.artwork, size: m.f(150), corner: m.f(22), gen: (show.title, show.author))
                .shadow(color: Color.black.opacity(0.45), radius: 16, y: 10)
            VStack(alignment: .leading, spacing: m.f(10)) {
                HStack(spacing: 5) {
                    Image(systemName: "mic.fill").font(.system(size: 11))
                    Text("PODCAST").font(.system(size: m.f(13), weight: .bold)).tracking(1.5)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .podGlassCapsule(lite: true)
                Text(show.title)
                    .font(.system(size: m.f(34), weight: .heavy))
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
            }
        }
    }

    private var hostLine: some View {
        HStack(spacing: 10) {
            Text(String(show.author.isEmpty ? show.title.prefix(1) : show.author.prefix(1)))
                .font(.system(size: m.f(14), weight: .bold))
                .foregroundStyle(PodTheme.accInk)
                .frame(width: m.f(32), height: m.f(32))
                .background(Circle().fill(PodTheme.acc))
            if show.author.isEmpty {
                Text("\(show.episodes.count) 期节目").font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2)
            } else {
                NavigationLink(value: MusicRoute.bookPerson(show.author)) {
                    Text("主理人 · \(show.author) · \(show.episodes.count) 期节目")
                        .font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2).lineLimit(1)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: m.f(12)) {
            Button(action: onPlayAll) { Label("播放全部", systemImage: "play.fill") }
                .buttonStyle(PodPrimaryStyle(height: m.f(58)))
                .frame(maxWidth: m.f(240))
            Button { PodcastStore.shared.toggleFav(show.id); PodToast.shared.show(show.isFav ? "已取消收藏" : "已收藏") } label: {
                PodRoundIcon(icon: show.isFav ? "bookmark.fill" : "bookmark", size: m.f(58), ring: true)
            }
            .buttonStyle(PodPressStyle())
            .accessibilityLabel(show.isFav ? "取消收藏" : "收藏")
            Button(action: onResume) { PodRoundIcon(icon: "gobackward", size: m.f(58), ring: true) }
                .buttonStyle(PodPressStyle())
                .accessibilityLabel("继续收听")
            Button(action: onMore) { PodRoundIcon(icon: "ellipsis", size: m.f(58), ring: true) }
                .buttonStyle(PodPressStyle())
                .accessibilityLabel("更多")
        }
    }
}

struct PodInfoCard: View {
    var show: PodcastShow
    var m: PodMetrics
    var body: some View {
        VStack(spacing: m.f(8)) {
            row("自动更新", show.auto ? "已开启" : "已关闭")
            row("分类", show.categoryLabel)
            row("来源", show.viaLabel)
        }
        .padding(.horizontal, m.f(22)).padding(.vertical, m.f(16))
        .podGlass(m.f(24))
    }
    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundStyle(PodTheme.ink2)
            Spacer()
            Text(v)
        }
        .font(.system(size: m.f(15)))
    }
}

// MARK: - 节目（单集列表）

struct PodEpisodeList: View {
    var show: PodcastShow
    var m: PodMetrics
    @Binding var sort: PodEpisodeSort
    var openPlayer: () -> Void
    @ObservedObject private var resume = MusicResume.podcasts

    var body: some View {
        let list: [PodcastEpisode] = sorted
        VStack(alignment: .leading, spacing: m.f(8)) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("全部节目").font(.system(size: m.f(26), weight: .bold))
                Text("(\(show.episodes.count))").font(.system(size: m.f(17))).foregroundStyle(PodTheme.ink2)
                Spacer()
                LockedMenu {
                    Picker("排序", selection: $sort) {
                        ForEach(PodEpisodeSort.allCases, id: \.self) { s in Text(s.rawValue).tag(s) }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: m.f(18), weight: .semibold))
                        .foregroundStyle(PodTheme.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("排序")
            }
            if list.isEmpty {
                Text(sort == .unplayed ? "全部听完了" : "还没有单集").font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2).padding(.vertical, 20)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(list) { e in
                    PodcastEpisodeRow(show: show, episode: e, m: m, openPlayer: openPlayer)
                    Rectangle().fill(PodTheme.line).frame(height: 0.6)
                }
            }
        }
    }

    private var sorted: [PodcastEpisode] {
        switch sort {
        case .newest: return show.episodes
        case .oldest: return show.episodes.reversed()
        case .unplayed:
            let r = MusicResume.podcasts
            return show.episodes.filter { !r.finished(PodcastStore.trackId($0, show)) }
        }
    }
}

/// 一集（节目详情）
struct PodcastEpisodeRow: View {
    var show: PodcastShow
    var episode: PodcastEpisode
    var m: PodMetrics
    var openPlayer: () -> Void
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        let tid: String = PodcastStore.trackId(episode, show)
        let now: Bool = player.current?.id == tid
        HStack(alignment: .center, spacing: m.f(14)) {
            Button { open(now) } label: { info(tid, now: now) }
                .buttonStyle(PodPressStyle())
            Button { toggle(now) } label: {
                Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: m.f(14), weight: .bold))
                    .foregroundStyle(PodTheme.ink)
                    .frame(width: m.tap(48), height: m.tap(48))
                    .podGlassCircle()
                    .contentShape(Circle())
            }
            .buttonStyle(PodPressStyle())
            .accessibilityLabel(now && player.playing ? "暂停" : "播放")
        }
        .padding(.vertical, m.f(14))
        .lockedContextMenu { menuItems(tid) }
    }

    private func info(_ tid: String, now: Bool) -> some View {
        HStack(alignment: .top, spacing: m.f(14)) {
            MusicCover(cover: episode.image ?? show.artwork, size: m.f(104), corner: m.f(18))
            VStack(alignment: .leading, spacing: m.f(5)) {
                Text(titleText).font(.system(size: m.f(17), weight: .bold))
                    .foregroundStyle(now ? PodTheme.acc : PodTheme.ink).lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(meta(tid)).font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2).lineLimit(1)
                if let sum = episode.summary {
                    Text(sum).font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink2).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private var titleText: String {
        if let n = episode.number, !episode.title.contains("\(n)") { return "第\(n)期：" + episode.title }
        return episode.title
    }

    private func meta(_ tid: String) -> String {
        var parts: [String] = []
        if let mm = PodText.minutes(episode.duration) { parts.append(mm) }
        if episode.date != nil { parts.append(PodText.day(episode.date)) }
        if let r = PodText.remain(tid, episode.duration) { parts.append(r) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func menuItems(_ tid: String) -> some View {
        let t: MusicTrack = PodcastStore.shared.track(episode, show: show)
        if MusicResume.podcasts.finished(tid) {
            Button { MusicResume.podcasts.reset([tid]) } label: { Label("标记为未听", systemImage: "circle") }
        } else {
            Button { MusicResume.podcasts.markDone([t]) } label: { Label("标记为已听完", systemImage: "checkmark.circle") }
        }
        Button { MusicPlayer.shared.playNext(t) } label: { Label("下一个播放", systemImage: "text.insert") }
        Button { UIPasteboard.general.string = episode.url } label: { Label("拷贝音频地址", systemImage: "doc.on.doc") }
    }

    private func start() {
        let i: Int = show.episodes.firstIndex(of: episode) ?? 0
        player.play(PodcastStore.shared.tracks(show), start: i)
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
        VStack(alignment: .leading, spacing: m.f(14)) {
            Text("关于这个播客").font(.system(size: m.f(26), weight: .bold))
            if let sum = show.summary {
                Text(sum).font(.system(size: m.f(16))).foregroundStyle(PodTheme.ink2).lineSpacing(4)
            }
            PodFlow(spacing: 10) {
                ForEach(tags, id: \.self) { t in PodChip(title: t, height: m.f(40)) }
            }
        }
        .padding(.top, m.f(18))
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
            if let sum = show.summary {
                Text(sum).font(.system(size: m.f(16))).foregroundStyle(PodTheme.ink2).lineSpacing(4)
                    .padding(.top, m.f(20))
                    .textSelection(.enabled)
            }
            if let w = show.website, let u = URL(string: w) {
                Link(destination: u) { Label("节目官网", systemImage: "safari").font(.system(size: m.f(15))) }
                    .frame(minHeight: 44)
                    .padding(.top, 8)
            }
        }
    }
    private func row(_ k: String, _ v: String) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                Text(k).foregroundStyle(PodTheme.ink2)
                Spacer(minLength: 16)
                Text(v).multilineTextAlignment(.trailing)
            }
            .font(.system(size: m.f(17)))
            .padding(.vertical, m.f(16))
            Rectangle().fill(PodTheme.line).frame(height: 0.6)
        }
    }
}

struct PodSimilarBlock: View {
    var show: PodcastShow
    var m: PodMetrics
    @ObservedObject private var store = PodcastStore.shared
    var body: some View {
        let list: [PodcastShow] = similar
        VStack(alignment: .leading, spacing: m.f(16)) {
            Text("来自你的书架").font(.system(size: m.f(13))).foregroundStyle(PodTheme.acc)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().stroke(PodTheme.acc.opacity(0.7), lineWidth: 1))
            if list.isEmpty {
                Text("书架上还没有别的节目。").font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2)
            }
            ForEach(list) { s in PodShowRow(show: s, m: m) }
            NavigationLink(value: MusicRoute.podcastPage(.search(query))) {
                Label("在 Apple 播客目录找相似的", systemImage: "magnifyingglass")
            }
            .buttonStyle(PodSecondaryStyle(height: m.f(50)))
            .padding(.top, 8)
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

// MARK: - ⋯（27）：刷新 / 自动更新 / 收藏 / 编辑分类、备注与收藏 / 拷贝 RSS / 取消订阅（只做动作，不跳页）

struct PodDetailMoreSheet: View {
    var id: UUID
    var onEdit: () -> Void
    var onRemove: () -> Void
    @ObservedObject private var store = PodcastStore.shared
    @State private var refreshing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(store.show(id)?.title ?? "播客").font(.title2.bold()).lineLimit(1)
                .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 10)
            row("刷新", "arrow.clockwise", trailing: refreshing ? AnyView(ProgressView().controlSize(.small)) : nil) { refresh() }
            divider
            HStack(spacing: 14) {
                Image(systemName: "arrow.triangle.2.circlepath").frame(width: 26)
                Toggle("自动更新", isOn: autoBinding).tint(PodTheme.acc)
            }
            .font(.system(size: 17))
            .padding(.horizontal, 24).frame(minHeight: 58)
            divider
            Group {
                row(isFav ? "取消收藏" : "收藏", isFav ? "star.fill" : "star", trailing: nil) {
                    store.toggleFav(id)
                }
                divider
                row("编辑分类、备注与收藏", "pencil", trailing: nil, action: onEdit)
                divider
                row("拷贝 RSS 地址", "link", trailing: nil) {
                    UIPasteboard.general.string = store.show(id)?.feed
                    PodToast.shared.show("已拷贝 RSS 地址")
                }
                divider
                row("取消订阅", "trash", trailing: nil, red: true, action: onRemove)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(PodTheme.ink)
        .podSheet([.medium, .large])
    }

    private var isFav: Bool { store.show(id)?.isFav == true }
    private var autoBinding: Binding<Bool> {
        Binding(get: { store.show(id)?.auto ?? true }, set: { store.setAuto(id, $0) })
    }

    private var divider: some View { Rectangle().fill(PodTheme.line).frame(height: 0.6).padding(.horizontal, 24) }

    private func row(_ t: String, _ icon: String, trailing: AnyView?, red: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).frame(width: 26)
                Text(t)
                Spacer()
                if let trailing { trailing }
            }
            .font(.system(size: 17))
            .foregroundStyle(red ? PodTheme.bad : PodTheme.ink)
            .padding(.horizontal, 24).frame(minHeight: 58)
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
                    PodOptionsForm(opts: $opts, m: m)
                        .padding(.horizontal, m.f(20))
                        .padding(.vertical, 16)
                }
            }
            .navigationTitle("编辑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save(); dismiss() }.fontWeight(.semibold) }
            }
        }
        .foregroundStyle(PodTheme.ink)
        .tint(PodTheme.acc)
        .podSheet([.large])
        .onAppear {
            guard !loaded, let s = store.show(id) else { return }
            loaded = true
            opts = PodOptions(show: s)
        }
    }

    private func save() {
        let o: PodOptions = opts
        store.update(id) { o.apply(to: &$0) }
        PodToast.shared.show("已保存")
    }
}
