import SwiftUI

// MARK: - 1.23.378 节目页照参考图改版：奶油白杂志风（大封面盖清玻璃 + 集数胶囊、衬线标题、
// 播放全部黑胶囊 + 继续收听玻璃卡、收藏 / 分享 / 更多圆钮、全部单集列表），字号按手机收小。
// 功能不变：播放全部、继续收听、收藏、分享、更多（刷新 / 自动更新 / 编辑 / 拷贝 RSS / 取消订阅）、
// 节目 · 介绍 · 相似推荐标签、单集排序与长按菜单、下拉刷新、iPad 两栏。顶部 / 底部原菜单不动。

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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
        .background { PodAddBackground() }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar { toolbarItems }
        .environment(\.colorScheme, .light)
        .foregroundStyle(PodAddTheme.ink)
        .tint(PodAddTheme.acc)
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
                Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(PodAddTheme.ink)
                    .frame(width: 42, height: 42).podAddGlassCircle()
            }
            .buttonStyle(PodPressStyle())
            .accessibilityLabel("返回")
        }
        ToolbarItem(placement: .topBarTrailing) {
            NavigationLink(value: MusicRoute.podcastPage(.search(""))) {
                Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium))
                    .foregroundStyle(PodAddTheme.ink)
                    .frame(width: 42, height: 42).podAddGlassCircle()
            }
            .buttonStyle(PodPressStyle())
            .accessibilityLabel("搜索")
        }
    }

    private var gone: some View {
        VStack(spacing: 14) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 36)).foregroundStyle(PodAddTheme.ink2)
            Text("已取消订阅").font(.system(size: 16, weight: .semibold))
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
                        onMore: { showMore = true }, onIntro: { withAnimation { tab = .intro } })
    }

    private func tabs(_ m: PodMetrics) -> some View {
        PodTabs(titles: PodDetailTab.allCases.map(\.rawValue), selected: tab.rawValue, m: m, cream: true) { t in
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

// MARK: - 头部

struct PodDetailHeader: View {
    var show: PodcastShow
    var m: PodMetrics
    var onPlayAll: () -> Void
    var onResume: () -> Void
    var onMore: () -> Void
    var onIntro: () -> Void
    @ObservedObject private var resume = MusicResume.podcasts

    var body: some View {
        VStack(spacing: m.f(12)) {
            cover
            Text(show.title)
                .font(.system(size: m.f(26), weight: .bold, design: .serif))
                .multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.75)
                .padding(.top, m.f(4))
            Text("播客 · " + show.categoryLabel + (show.author.isEmpty ? "" : " · " + show.author))
                .font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink2)
                .lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: 6) {
                Circle().fill(PodAddTheme.good).frame(width: 6, height: 6)
                Text(PodcastStore.cadence(show) + " · 已更新至 \(show.episodes.count) 集")
                    .font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink2).lineLimit(1)
            }
            if let sum = show.summary, !sum.isEmpty {
                Button(action: onIntro) {
                    VStack(spacing: 4) {
                        Text(sum).font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2)
                            .lineSpacing(3).lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("更多 ⌄").font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink3)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            playRow.padding(.top, m.f(6))
            actionRow.padding(.top, m.f(2))
        }
        .padding(.top, m.f(6))
    }

    private var cover: some View {
        let side: CGFloat = min(m.f(252), max(200, m.width * 0.66))
        return MusicCover(cover: show.artwork, size: side, corner: m.f(20), gen: (show.title, show.author))
            .padding(m.f(7))
            .background { PodAddGlassBG(shape: RoundedRectangle(cornerRadius: m.f(26), style: .continuous)) }
            .overlay {
                RoundedRectangle(cornerRadius: m.f(26), style: .continuous)
                    .stroke(LinearGradient(colors: [Color.white.opacity(0.95), Color.white.opacity(0.3),
                                                    PodAddTheme.acc.opacity(0.22)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                Label("\(show.episodes.count) 集", systemImage: "play.fill")
                    .font(.system(size: m.f(11), weight: .semibold)).foregroundStyle(PodAddTheme.ink)
                    .padding(.horizontal, 10).frame(minHeight: 30)
                    .podAddGlassCapsule()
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
                .buttonStyle(PodAddPrimaryStyle(height: m.f(52)))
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
                    .foregroundStyle(PodAddTheme.ink).lineLimit(1)
                Text(e?.title ?? "最新一集").font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink2)
                    .lineLimit(1).minimumScaleFactor(0.85)
                HStack(spacing: 8) {
                    PodBar(frac: frac, cream: true)
                    if let remain = PodText.remain(tid, e?.duration) {
                        Text(remain).font(.system(size: m.f(10))).foregroundStyle(PodAddTheme.ink3).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, m.f(12))
        .frame(minHeight: m.f(52))
        .podAddGlass(m.f(26))
        .contentShape(Rectangle())
    }

    private var actionRow: some View {
        HStack(spacing: 0) {
            actionItem(show.isFav ? "heart.fill" : "heart", "收藏") {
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

    private func actionItem(_ icon: String, _ t: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { actionLabel(icon, t) }
            .buttonStyle(PodPressStyle())
            .frame(maxWidth: .infinity)
            .accessibilityLabel(t)
    }

    private func actionLabel(_ icon: String, _ t: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(icon == "heart.fill" ? PodAddTheme.acc : PodAddTheme.ink)
                .frame(width: 48, height: 48).podAddGlassCircle()
            Text(t).font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink2)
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
                Text("\(show.episodes.count)").font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2)
                Spacer()
                LockedMenu {
                    Picker("排序", selection: $sort) {
                        ForEach(PodEpisodeSort.allCases, id: \.self) { s in Text(s.rawValue).tag(s) }
                    }
                } label: {
                    Label("排序", systemImage: "arrow.up.arrow.down")
                        .font(.system(size: m.f(12), weight: .medium)).foregroundStyle(PodAddTheme.ink)
                        .padding(.horizontal, 12).frame(minHeight: 36)
                        .podAddGlassCapsule(lite: true)
                }
                .accessibilityLabel("排序")
            }
            if list.isEmpty {
                Text(sort == .unplayed ? "全部听完了" : "还没有单集")
                    .font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2).padding(.vertical, 18)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(list) { e in
                    PodcastEpisodeRow(show: show, episode: e, m: m, openPlayer: openPlayer)
                    Rectangle().fill(PodAddTheme.line).frame(height: 0.6)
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

struct PodcastEpisodeRow: View {
    var show: PodcastShow
    var episode: PodcastEpisode
    var m: PodMetrics
    var openPlayer: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var resume = MusicResume.podcasts

    var body: some View {
        let tid: String = PodcastStore.trackId(episode, show)
        let now: Bool = player.current?.id == tid
        HStack(alignment: .center, spacing: m.f(12)) {
            Button { open(now) } label: { info(tid, now: now) }
                .buttonStyle(PodPressStyle())
            VStack(spacing: 5) {
                Button { toggle(now) } label: {
                    Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .bold)).foregroundStyle(PodAddTheme.ink)
                        .offset(x: now && player.playing ? 0 : 1.5)
                        .frame(width: 46, height: 46).podAddGlassCircle()
                        .contentShape(Circle())
                }
                .buttonStyle(PodPressStyle())
                .accessibilityLabel(now && player.playing ? "暂停" : "播放")
                if resume.finished(tid) {
                    Text("已听").font(.system(size: m.f(10), weight: .medium))
                        .foregroundStyle(PodAddTheme.good)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(PodAddTheme.good.opacity(0.14)))
                } else if let remain = PodText.remain(tid, episode.duration) {
                    Text(remain).font(.system(size: m.f(10))).foregroundStyle(PodAddTheme.acc)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(width: m.f(58))
        }
        .padding(.vertical, m.f(12))
        .lockedContextMenu { menuItems(tid) }
    }

    private func info(_ tid: String, now: Bool) -> some View {
        HStack(alignment: .top, spacing: m.f(12)) {
            MusicCover(cover: episode.image ?? show.artwork, size: m.f(62), corner: m.f(12),
                       gen: (show.title, show.author))
                .padding(3)
                .background { PodAddGlassBG(shape: RoundedRectangle(cornerRadius: m.f(14), style: .continuous), lite: true) }
            VStack(alignment: .leading, spacing: 3) {
                Text(titleText)
                    .font(.system(size: m.f(14), weight: .semibold))
                    .foregroundStyle(now ? PodAddTheme.acc : PodAddTheme.ink)
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)
                if let sum = episode.summary, !sum.isEmpty {
                    Text(sum).font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink2)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
                Text(meta).font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink3).lineLimit(1)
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
        VStack(alignment: .leading, spacing: m.f(10)) {
            Text("关于这个播客").font(.system(size: m.f(16), weight: .bold, design: .serif))
            if let sum = show.summary, !sum.isEmpty {
                Text(sum).font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2).lineSpacing(3)
            }
            PodFlow(spacing: 8) {
                ForEach(tags, id: \.self) { t in PodChip(title: t, height: m.f(36), cream: true) }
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
                Text(sum).font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2).lineSpacing(3)
                    .padding(.top, m.f(16))
                    .textSelection(.enabled)
            }
            if let w = show.website, let u = URL(string: w) {
                Link(destination: u) {
                    Label("节目官网", systemImage: "safari").font(.system(size: m.f(13), weight: .medium))
                }
                .foregroundStyle(PodAddTheme.acc)
                .frame(minHeight: 44)
                .padding(.top, 6)
            }
        }
    }
    private func row(_ k: String, _ v: String) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                Text(k).foregroundStyle(PodAddTheme.ink2)
                Spacer(minLength: 16)
                Text(v).foregroundStyle(PodAddTheme.ink).multilineTextAlignment(.trailing)
            }
            .font(.system(size: m.f(13)))
            .padding(.vertical, m.f(13))
            Rectangle().fill(PodAddTheme.line).frame(height: 0.6)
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
            Text("来自你的书架").font(.system(size: m.f(11), weight: .medium)).foregroundStyle(PodAddTheme.acc)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().stroke(PodAddTheme.acc.opacity(0.6), lineWidth: 1))
            if list.isEmpty {
                Text("书架上还没有别的节目。").font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2)
            }
            ForEach(list) { s in PodShowRow(show: s, m: m, cream: true) }
            NavigationLink(value: MusicRoute.podcastPage(.search(query))) {
                Label("在 Apple 播客目录找相似的", systemImage: "magnifyingglass")
            }
            .buttonStyle(PodAddSecondaryStyle(height: m.f(48)))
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
                .font(.system(size: 20, weight: .bold, design: .serif)).lineLimit(1)
                .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 8)
            row("刷新", "arrow.clockwise", trailing: refreshing ? AnyView(ProgressView().controlSize(.small)) : nil) { refresh() }
            divider
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath").frame(width: 24)
                Toggle("自动更新", isOn: autoBinding).tint(PodAddTheme.acc)
            }
            .font(.system(size: 14))
            .padding(.horizontal, 24).frame(minHeight: 54)
            divider
            Group {
                row(isFav ? "取消收藏" : "收藏", isFav ? "heart.fill" : "heart", trailing: nil) {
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
        .foregroundStyle(PodAddTheme.ink)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .presentationBackground { PodAddBackground() }
        .environment(\.colorScheme, .light)
    }

    private var isFav: Bool { store.show(id)?.isFav == true }
    private var autoBinding: Binding<Bool> {
        Binding(get: { store.show(id)?.auto ?? true }, set: { store.setAuto(id, $0) })
    }

    private var divider: some View { Rectangle().fill(PodAddTheme.line).frame(height: 0.6).padding(.horizontal, 24) }

    private func row(_ t: String, _ icon: String, trailing: AnyView?, red: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 24)
                Text(t)
                Spacer()
                if let trailing { trailing }
            }
            .font(.system(size: 14))
            .foregroundStyle(red ? PodAddTheme.bad : PodAddTheme.ink)
            .padding(.horizontal, 24).frame(minHeight: 54)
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
                        .padding(.vertical, 16)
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
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .presentationBackground { PodAddBackground() }
        .environment(\.colorScheme, .light)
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
