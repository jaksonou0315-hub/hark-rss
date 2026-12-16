import SwiftUI

// MARK: - 1.23.277 播客通道首页「拾音」（音乐页顶部「播客」那一页；名字不变，MusicView 挂载处不用改）
// 我的播客 + 搜索 / ⋯；拾音大卡（继续收听）；添加播客；最近更新（横滑）；最近收听；我的播客书架（全部 / 最近更新 / 收藏 / 分类）。
// 背景：bg_moon 静态图（scaledToFill + clipped，不动画）。尺寸按实测宽度缩放；iPad 宽屏大卡和最近收听并排、书架多列。

struct MusicPodcastSection: View {
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var resume = MusicResume.podcasts
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var width: CGFloat = 0
    @State private var menuOpen = false
    @State private var showPlayer = false

    var body: some View {
        let m = PodMetrics(width: width, regular: hSize == .regular)
        VStack(alignment: .leading, spacing: m.f(26)) {
            PodHomeTopBar(m: m, alert: store.failedCount > 0, onMore: toggleMenu)
            topBlock(m)
            PodRecentUpdates(m: m, openPlayer: { showPlayer = true })
            if !m.wide { PodRecentListening(m: m, openPlayer: { showPlayer = true }) }
            PodShelf(m: m)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
        .background(alignment: .top) {
            PodHomeBackdrop(width: width)
                .padding(.horizontal, -16)
                .padding(.top, -8)
                .padding(.bottom, -160)
        }
        .overlay(alignment: .topTrailing) { menuLayer(m) }
        .foregroundStyle(PodTheme.ink)
        .tint(PodTheme.acc)
        .environment(\.colorScheme, .dark)
        .podToastHost()
        .fullScreenCover(isPresented: $showPlayer) { PodcastPlayerView() }
        .onAppear { store.autoRefreshIfDue() }
        .onDisappear { menuOpen = false }
    }

    @ViewBuilder private func topBlock(_ m: PodMetrics) -> some View {
        if m.wide {
            HStack(alignment: .top, spacing: m.f(24)) {
                VStack(spacing: m.f(18)) {
                    PodHeroCard(m: m, openPlayer: { showPlayer = true })
                    PodAddButton(m: m)
                }
                .frame(width: min(520, (width - m.f(24)) * 0.48))
                PodRecentListening(m: m, openPlayer: { showPlayer = true })
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            VStack(spacing: m.f(18)) {
                PodHeroCard(m: m, openPlayer: { showPlayer = true })
                PodAddButton(m: m)
            }
        }
    }

    private func toggleMenu() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { menuOpen.toggle() }
    }

    private func closeMenu() {
        withAnimation(.easeOut(duration: 0.2)) { menuOpen = false }
    }

    // ⋯ 菜单：自己画的玻璃面板，推页的几项是 NavigationLink（不靠代码跳转）
    @ViewBuilder private func menuLayer(_ m: PodMetrics) -> some View {
        if menuOpen {
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.001)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { closeMenu() }
                PodMoreMenu(m: m, close: closeMenu)
                    .padding(.top, m.tap(50) + 8)
                    .transition(.scale(scale: 0.85, anchor: .topTrailing).combined(with: .opacity))
            }
        }
    }
}

/// 首页静态背景：月夜湖面（bg_moon），下沉到近黑
struct PodHomeBackdrop: View {
    var width: CGFloat
    var body: some View {
        let h: CGFloat = min(max(width * 1.5, 560), 980)
        ZStack(alignment: .top) {
            PodTheme.bg
            PodBackdropImage(name: "PodcastBgMoon", focusX: 0.3, aspect: 1600.0 / 883.0)
                .frame(height: h)
                .overlay {
                    LinearGradient(colors: [Color.black.opacity(0.35), Color.black.opacity(0.15), PodTheme.bg.opacity(0.6), PodTheme.bg],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        .allowsHitTesting(false)
    }
}

struct PodHomeTopBar: View {
    var m: PodMetrics
    var alert: Bool
    var onMore: () -> Void
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("我的播客")
                .font(.system(size: m.f(34), weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 8)
            NavigationLink(value: MusicRoute.podcastPage(.search(""))) {
                PodRoundIcon(icon: "magnifyingglass", size: m.tap(50))
            }
            .buttonStyle(PodPressStyle())
            .accessibilityLabel("搜索")
            Button(action: onMore) {
                PodRoundIcon(icon: "ellipsis", size: m.tap(50))
                    .overlay(alignment: .topTrailing) {
                        if alert {
                            Circle().fill(PodTheme.bad).frame(width: 9, height: 9)
                                .overlay { Circle().stroke(Color.black.opacity(0.5), lineWidth: 1.5) }
                                .offset(x: -6, y: 6)
                        }
                    }
            }
            .buttonStyle(PodPressStyle())
            .accessibilityLabel("更多")
        }
    }
}

/// ⋯ 面板（订阅源管理 / 导入记录 / 导入 OPML / 导出 OPML / 刷新全部）
struct PodMoreMenu: View {
    var m: PodMetrics
    var close: () -> Void
    @ObservedObject private var store = PodcastStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("更多").font(.system(size: m.f(20), weight: .bold)).padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 6)
            link("订阅源管理", "dot.radiowaves.up.forward", .sources, badge: store.failedCount)
            divider
            link("导入记录", "clock", .history, badge: 0)
            divider
            link("导入 OPML", "square.and.arrow.down", .opml, badge: 0)
            divider
            ShareLink(item: PodcastOPMLFile(text: store.exportOPML()), preview: SharePreview("拾音订阅.opml")) {
                rowLabel("导出 OPML", "square.and.arrow.up", badge: 0)
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded { close() })
            divider
            Button {
                close()
                Task { await store.refreshAll() }
            } label: { rowLabel(store.refreshing ? "正在刷新…" : "刷新全部节目", "arrow.clockwise", badge: 0) }
            .buttonStyle(.plain)
            .disabled(store.refreshing || store.shows.isEmpty)
        }
        .padding(.bottom, 8)
        .frame(width: min(300, max(250, m.f(270))))
        .podGlass(m.f(26))
    }

    private var divider: some View {
        Rectangle().fill(PodTheme.line).frame(height: 0.6).padding(.horizontal, 18)
    }

    private func link(_ t: String, _ icon: String, _ p: PodcastPage, badge: Int) -> some View {
        NavigationLink(value: MusicRoute.podcastPage(p)) { rowLabel(t, icon, badge: badge) }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded { close() })
    }

    private func rowLabel(_ t: String, _ icon: String, badge: Int) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(PodTheme.ink2).frame(width: 24)
            Text(t).font(.system(size: m.f(17)))
            Spacer(minLength: 8)
            if badge > 0 {
                Text("\(badge)").font(.system(size: 13, weight: .bold)).foregroundStyle(PodTheme.accInk)
                    .frame(minWidth: 24, minHeight: 24)
                    .background(Circle().fill(PodTheme.bad))
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: max(50, m.f(54)))
        .contentShape(Rectangle())
    }
}

// MARK: - 拾音大卡

struct PodHeroCard: View {
    var m: PodMetrics
    var openPlayer: () -> Void
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: m.f(8)) {
            Text("拾音 · 你的播客空间").font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink2)
            Text("拾音，让播客成\n为生活的一部分")
                .font(.system(size: m.f(28), weight: .bold))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Text("添加 · 收藏 · 收听 · 管理").font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2)
            Color.clear.frame(height: m.f(40))
            HStack(spacing: 12) {
                Button(action: openOrPlay) {
                    Text(continueText)
                        .font(.system(size: m.f(15)))
                        .foregroundStyle(PodTheme.ink2)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button(action: playLatest) {
                    Image(systemName: heroPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: m.f(20), weight: .bold))
                        .foregroundStyle(PodTheme.ink)
                        .frame(width: m.tap(64), height: m.tap(64))
                        .podGlassCircle()
                        .contentShape(Circle())
                }
                .buttonStyle(PodPressStyle())
                .accessibilityLabel(heroPlaying ? "暂停" : "继续收听")
            }
        }
        .padding(.horizontal, m.f(26))
        .padding(.top, m.f(26))
        .padding(.bottom, m.f(18))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .podGlass(m.f(30))
    }

    private var podcastCurrent: Bool { player.current.map(PodcastStore.isPodcast) == true }
    private var heroPlaying: Bool { podcastCurrent && player.playing }

    private var continueText: String {
        if let x = store.episode(for: player.current) { return "继续收听 · " + x.episode.title }
        if let r = store.recentListening(1).first { return "继续收听 · " + r.episode.title }
        return "继续收听最近一期"
    }

    private func openOrPlay() {
        if podcastCurrent { openPlayer() } else { playLatest() }
    }

    private func playLatest() {
        if podcastCurrent { player.toggle(); return }
        if let r = store.recentListening(1).first {
            player.play(store.tracks(r.show), start: r.show.episodes.firstIndex(of: r.episode) ?? 0)
        } else if let l = store.latest(1).first {
            player.play(store.tracks(l.show), start: l.show.episodes.firstIndex(of: l.episode) ?? 0)
        } else {
            PodToast.shared.show("先添加一个播客吧")
        }
    }
}

struct PodAddButton: View {
    var m: PodMetrics
    var body: some View {
        NavigationLink(value: MusicRoute.podcastPage(.add)) {
            Label("添加播客", systemImage: "plus")
        }
        .buttonStyle(PodPrimaryStyle(height: m.f(60)))
    }
}

// MARK: - 最近更新（横滑）

struct PodRecentUpdates: View {
    var m: PodMetrics
    var openPlayer: () -> Void
    @ObservedObject private var store = PodcastStore.shared

    var body: some View {
        let list: [PodcastStore.Latest] = store.latest(12)
        let side: CGFloat = cardSide
        VStack(alignment: .leading, spacing: m.f(14)) {
            PodSectionHeader(title: "最近更新", trailing: "本周 \(store.weekCount()) 期", m: m)
            if list.isEmpty {
                Text("添加播客后，新出的单集会出现在这里。").font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink3)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: m.gap) {
                        ForEach(list) { x in PodUpdateCard(item: x, side: side, m: m) }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    private var cardSide: CGFloat {
        let w: CGFloat = m.width > 0 ? m.width : 360
        if m.regular { return min(240, max(170, w / 5.2)) }
        return min(max((w - m.gap * 2) / 2.3, 120), 200)
    }
}

struct PodUpdateCard: View {
    var item: PodcastStore.Latest
    var side: CGFloat
    var m: PodMetrics
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        let tid: String = PodcastStore.trackId(item.episode, item.show)
        let now: Bool = player.current?.id == tid
        VStack(alignment: .leading, spacing: 6) {
            Button { play(now) } label: {
                MusicCover(cover: item.episode.image ?? item.show.artwork, size: side, corner: m.f(20))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: m.f(15), weight: .bold))
                            .foregroundStyle(PodTheme.ink)
                            .frame(width: m.tap(48), height: m.tap(48))
                            .podGlassCircle()
                            .padding(m.f(10))
                    }
                    .shadow(color: Color.black.opacity(0.35), radius: 10, y: 6)
            }
            .buttonStyle(PodPressStyle())
            .accessibilityLabel("播放 " + item.episode.title)
            NavigationLink(value: MusicRoute.podcast(item.show.id)) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.episode.title).font(.system(size: m.f(16), weight: .medium)).lineLimit(1)
                    Text(item.show.title + " · " + PodText.monthDay(item.episode.date))
                        .font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2).lineLimit(1)
                }
                .frame(width: side, alignment: .leading)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(width: side)
    }

    private func play(_ now: Bool) {
        if now { player.toggle(); return }
        let s: PodcastShow = item.show
        player.play(PodcastStore.shared.tracks(s), start: s.episodes.firstIndex(of: item.episode) ?? 0)
    }
}

struct PodSectionHeader: View {
    var title: String
    var trailing: String
    var m: PodMetrics
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: m.f(24), weight: .bold))
            Spacer()
            Text(trailing).font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink2)
        }
    }
}

// MARK: - 最近收听

struct PodRecentListening: View {
    var m: PodMetrics
    var openPlayer: () -> Void
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var resume = MusicResume.podcasts

    var body: some View {
        let list: [PodcastStore.Latest] = store.recentListening(m.wide ? 4 : 3)
        VStack(alignment: .leading, spacing: m.f(14)) {
            Text("最近收听").font(.system(size: m.f(24), weight: .bold))
            if list.isEmpty {
                Text("听过的单集会出现在这里，下次接着听。").font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink3)
            }
            ForEach(list) { x in PodListenRow(item: x, m: m, openPlayer: openPlayer) }
        }
    }
}

struct PodListenRow: View {
    var item: PodcastStore.Latest
    var m: PodMetrics
    var openPlayer: () -> Void
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        let tid: String = PodcastStore.trackId(item.episode, item.show)
        let now: Bool = player.current?.id == tid
        HStack(spacing: m.f(14)) {
            Button { open(now) } label: { info(tid) }
                .buttonStyle(PodPressStyle())
            Button { toggle(now) } label: {
                Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: m.f(15), weight: .bold))
                    .foregroundStyle(PodTheme.ink)
                    .frame(width: m.tap(50), height: m.tap(50))
                    .podGlassCircle()
                    .contentShape(Circle())
            }
            .buttonStyle(PodPressStyle())
            .accessibilityLabel(now && player.playing ? "暂停" : "播放")
        }
        .padding(m.f(16))
        .podGlass(m.f(26))
    }

    private func info(_ tid: String) -> some View {
        let r = MusicResume.podcasts
        let frac: Double = r.progress(tid) ?? 0
        return HStack(spacing: m.f(14)) {
            MusicCover(cover: item.episode.image ?? item.show.artwork, size: m.f(84), corner: m.f(16))
            VStack(alignment: .leading, spacing: m.f(6)) {
                Text(PodText.showLine(item.show, item.episode)).font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2).lineLimit(1)
                Text(item.episode.title).font(.system(size: m.f(17), weight: .medium)).lineLimit(1)
                PodBar(frac: frac)
                Text(PodText.remain(tid, item.episode.duration) ?? "未开始").font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private func start() {
        let s: PodcastShow = item.show
        player.play(PodcastStore.shared.tracks(s), start: s.episodes.firstIndex(of: item.episode) ?? 0)
    }

    private func open(_ now: Bool) {
        if !now { start() }
        openPlayer()
    }

    private func toggle(_ now: Bool) {
        if now { player.toggle() } else { start() }
    }
}

// MARK: - 我的播客书架

enum PodShelfTab: String, CaseIterable, Identifiable {
    case all = "全部", recent = "最近更新", fav = "收藏", category = "分类"
    var id: String { rawValue }
}

struct PodShelf: View {
    var m: PodMetrics
    @ObservedObject private var store = PodcastStore.shared
    @AppStorage("podcast.shelfTab") private var tabRaw = PodShelfTab.all.rawValue

    private var tab: PodShelfTab { PodShelfTab(rawValue: tabRaw) ?? .all }

    var body: some View {
        VStack(alignment: .leading, spacing: m.f(14)) {
            PodSectionHeader(title: "我的播客", trailing: "\(store.shelf.count) 个节目", m: m)
            PodTabs(titles: PodShelfTab.allCases.map(\.rawValue), selected: tabRaw, m: m) { t in
                withAnimation(.easeOut(duration: 0.2)) { tabRaw = t }
            }
            content
        }
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .all: PodShelfGrid(shows: store.shelf, row: "pshelf", m: m, addTile: true)
        case .recent: PodShelfGrid(shows: recentSorted, row: "precent", m: m, addTile: false)
        case .fav: favContent
        case .category: categoryContent
        }
    }

    private var recentSorted: [PodcastShow] {
        store.shelf.sorted { ($0.latestDate ?? .distantPast) > ($1.latestDate ?? .distantPast) }
    }

    @ViewBuilder private var favContent: some View {
        let favs: [PodcastShow] = store.shelf.filter(\.isFav)
        if favs.isEmpty {
            Text("还没有收藏的节目，在节目页点 ⋯ 即可收藏")
                .font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2)
                .frame(maxWidth: .infinity).padding(.vertical, m.f(30))
        } else {
            PodShelfGrid(shows: favs, row: "pfav", m: m, addTile: false)
        }
    }

    @ViewBuilder private var categoryContent: some View {
        let groups: [PodGroup] = grouped
        if groups.isEmpty {
            PodShelfGrid(shows: [], row: "pcat", m: m, addTile: true)
        }
        ForEach(groups) { g in
            VStack(alignment: .leading, spacing: m.f(10)) {
                Text(g.id).font(.system(size: m.f(15), weight: .semibold)).foregroundStyle(PodTheme.acc)
                PodShelfGrid(shows: g.shows, row: "pcat-" + g.id, m: m, addTile: false)
            }
        }
    }

    private var grouped: [PodGroup] {
        var order: [String] = []
        var map: [String: [PodcastShow]] = [:]
        for s in store.shelf {
            let c: String = s.categoryLabel
            if map[c] == nil { order.append(c) }
            map[c, default: []].append(s)
        }
        return order.map { PodGroup(id: $0, shows: map[$0] ?? []) }
    }
}

struct PodGroup: Identifiable {
    var id: String
    var shows: [PodcastShow]
}

/// 下划线标签（书架 / 节目详情共用）
struct PodTabs: View {
    var titles: [String]
    var selected: String
    var m: PodMetrics
    var pick: (String) -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: m.f(8)) {
                ForEach(titles, id: \.self) { t in tab(t) }
                Spacer(minLength: 0)
            }
            Rectangle().fill(PodTheme.line).frame(height: 0.6)
        }
    }

    private func tab(_ t: String) -> some View {
        let on: Bool = t == selected
        return Button { pick(t) } label: {
            Text(t)
                .font(.system(size: m.f(17), weight: on ? .bold : .regular))
                .foregroundStyle(on ? PodTheme.ink : PodTheme.ink2)
                .padding(.horizontal, m.f(10))
                .frame(minHeight: 48)
                .overlay(alignment: .bottom) {
                    if on { Capsule().fill(PodTheme.acc).frame(height: 3) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct PodShelfGrid: View {
    var shows: [PodcastShow]
    var row: String
    var m: PodMetrics
    var addTile: Bool

    var body: some View {
        let layout: (cols: [GridItem], side: CGFloat) = m.shelfColumns()
        LazyVGrid(columns: layout.cols, alignment: .leading, spacing: m.f(18)) {
            ForEach(shows) { s in PodShelfTile(show: s, row: row, side: layout.side, m: m) }
            if addTile { PodAddTile(side: layout.side, m: m) }
        }
    }
}

struct PodShelfTile: View {
    var show: PodcastShow
    var row: String
    var side: CGFloat
    var m: PodMetrics

    var body: some View {
        NavigationLink(value: BookZoom.podRoute(show.id, row, cover: show.artwork)) {
            VStack(alignment: .leading, spacing: 4) {
                MusicCover(cover: show.artwork, size: side, corner: m.f(18), gen: (show.title, show.author))
                    .bookZoomSource(BookZoom.podSrc(show.id, row), corner: m.f(18))
                    .shadow(color: Color.black.opacity(0.35), radius: 8, y: 4)
                    .padding(.bottom, 4)
                Text(show.title + (show.isFav ? " ★" : "")).font(.system(size: m.f(16), weight: .medium)).lineLimit(1)
                Text("\(show.episodes.count) 期").font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2).lineLimit(1)
            }
            .frame(width: side, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lockedContextMenu {
            PodShowMenuItems(id: show.id, fav: show.isFav, auto: show.auto)
        }
    }
}

/// 长按菜单（只做动作，不跳页）
struct PodShowMenuItems: View {
    var id: UUID
    var fav: Bool
    var auto: Bool
    var body: some View {
        Button { PodcastStore.shared.toggleFav(id) } label: {
            Label(fav ? "取消收藏" : "收藏", systemImage: fav ? "star.slash" : "star")
        }
        Button { Task { try? await PodcastStore.shared.refresh(id) } } label: { Label("刷新", systemImage: "arrow.clockwise") }
        Button { PodcastStore.shared.setAuto(id, !auto) } label: {
            Label(auto ? "关闭自动更新" : "打开自动更新", systemImage: "arrow.triangle.2.circlepath")
        }
        Button(role: .destructive) { PodcastStore.shared.unsubscribe(id) } label: { Label("取消订阅", systemImage: "trash") }
    }
}

struct PodAddTile: View {
    var side: CGFloat
    var m: PodMetrics
    var body: some View {
        NavigationLink(value: MusicRoute.podcastPage(.add)) {
            VStack(spacing: m.f(10)) {
                Image(systemName: "plus").font(.system(size: m.f(26), weight: .light))
                Text("添加播客").font(.system(size: m.f(14)))
            }
            .foregroundStyle(PodTheme.acc)
            .frame(width: side, height: side)
            .background {
                RoundedRectangle(cornerRadius: m.f(18), style: .continuous)
                    .stroke(PodTheme.acc.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PodPressStyle())
        .accessibilityLabel("添加播客")
    }
}
