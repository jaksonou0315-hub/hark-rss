import SwiftUI

// MARK: - 1.23.553 播客首页去掉与「我的播客」平齐的搜索钮+三点钮（顶部频道行右端三点保留，
// 播客菜单项并入顶部三点；搜索走底栏播客搜索/添加播客页目录搜索）。标题行只剩标题+副题。
// MARK: - 1.23.528 播客主页整理成基本一屏：订阅只一行+查看全部、分类单行横滑、
// 节目/专辑名单行截断、继续听卡/分类胶囊/封面框换 527 同款强清玻璃。
// MARK: - 1.23.377 播客主页照参考图改版：奶油白杂志风（我的播客 / 继续听大卡 / 最近更新横滑 /
// 我的书架分类胶囊 / 订阅播客网格），液态玻璃 2.0 透明清玻璃，字号按手机屏宽收小自动缩字。
// 功能不变：搜索、⋯（订阅源 / 导入记录 / OPML 导入导出 / 刷新全部，553 起在顶部频道行三点）、继续听、最近收听展开、
// 最近更新播放、书架全部 / 收藏 / 最近更新 / 分类筛选、长按菜单、添加播客。顶部 / 底部原菜单不动。

/// 1.23.401 播客通道整屏奶油背景（含顶部通道按钮 / 导航栏后面，跟着分页左右滑；同电台页做法）。
/// 原播客通道没有整屏背景，顶部露根部深色底成一块颜色模块，用户要求去掉、奶油延到顶部。
struct PodcastChannelBackdrop: View {
    var index: Int?
    @ObservedObject private var drift = MusicChannelDrift.shared

    var body: some View {
        if let index, drift.width > 0 {
            let d: CGFloat = CGFloat(index) - drift.position
            if abs(d) < 1 {
                PodAddBackground()
                    .offset(x: d * drift.width)
            }
        }
    }
}

struct MusicPodcastSection: View {
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var resume = MusicResume.podcasts
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var width: CGFloat = 0
    @State private var showPlayer = false
    @State private var showRecent = false

    var body: some View {
        let m = PodMetrics(width: width, regular: hSize == .regular)
        VStack(alignment: .leading, spacing: 0) { // 675 按代码：节头自带 top18/bottom10
            PodHomeTopBar(m: m)
            if m.wide && width >= 1080 {          // 1084 横屏两栏（1087 用户1086包门槛900→1080）
                wideBody1084(m)
            } else if m.wide {                    // 1087 iPad 竖屏（用户1086包）
                portraitBody1087(m)
            } else {                              // 手机原样
                continueBlock(m)
                PodRecentUpdates(m: m, openPlayer: { showPlayer = true })
                PodShelf(m: m)
            }
        }
        .frame(maxWidth: 1100)   // 978 iPad 内容封顶居中（量宽量封顶后，列数/继续卡按封顶宽算；手机不变）
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
        .frame(maxWidth: .infinity)
        // 1000 内容层重复背景删：与通道层 PodcastChannelBackdrop 同图双铺、裁切
        // 不一致，页中横向接缝（iPad 截图实证）；背景只留通道层整屏一张
        .foregroundStyle(PodAddTheme.ink)
        .tint(PodAddTheme.acc)
        .environment(\.colorScheme, .light)
        .podToastHost()
        .fullScreenCover(isPresented: $showPlayer) { PodcastPlayerView() }
        .onAppear { store.autoRefreshIfDue() }
    }

    @ViewBuilder private func continueBlock(_ m: PodMetrics) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("继续听").font(.title3.bold()) // 675 代码节头
                Spacer()
                if !m.wide {   // 939 iPad 右侧常驻，全部钮不再假切换
                Button { withAnimation(.easeOut(duration: 0.2)) { showRecent.toggle() } } label: {
                    Text(showRecent ? "收起 ‹" : "全部 ›")
                        .font(.footnote.weight(.medium)).foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27))
                        .frame(minHeight: 36)
                }
                .buttonStyle(.plain)
                .hit44(4)   // 663 全部›文字钮 36 触控扩至 44
                }
            }
            .padding(.top, 18).padding(.bottom, 10) // 675 节头距
            if m.wide {
                HStack(alignment: .top, spacing: m.f(20)) {
                    PodContinueCard(m: m, openPlayer: { showPlayer = true })
                        .frame(width: min(560, max(380, width * 0.52)))
                    PodRecentListening(m: m, openPlayer: { showPlayer = true })
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                PodContinueCard(m: m, openPlayer: { showPlayer = true })
                if showRecent {
                    PodRecentListening(m: m, openPlayer: { showPlayer = true })
                }
            }
        }
    }

    // MARK: - 1084 iPad 横屏两栏（用户1082包，符号随批1084）：左栏420继续听竖版大卡，
    // 右栏最近收听2条并排·最近更新一行5个·订阅播客胶囊+一行6个
    @ViewBuilder private func wideBody1084(_ m: PodMetrics) -> some View {
        let rightW: CGFloat = max(300, width - 420 - 32)
        HStack(alignment: .top, spacing: 32) {
            // 左栏
            VStack(alignment: .leading, spacing: 0) {
                Text("继续听").font(.title3.bold())
                    .padding(.top, 18).padding(.bottom, 10)
                PodContinueTall1084(m: m, openPlayer: { showPlayer = true })
            }
            .frame(width: 420)

            // 右栏
            VStack(alignment: .leading, spacing: 0) {
                recentPair1084(m)
                updatesRow1084(m, rightW: rightW)
                PodShelf(m: m, wide1084: true, rightW1084: rightW)
            }
            .frame(width: rightW, alignment: .leading)
        }
    }

    /// 最近收听：两条并排
    @ViewBuilder private func recentPair1084(_ m: PodMetrics) -> some View {
        let list: [PodcastStore.Latest] = store.recentListening(2)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("最近收听").font(.title3.bold())
                Spacer()
            }
            .padding(.top, 18).padding(.bottom, 10)
            if list.isEmpty {
                Text("听过的单集会出现在这里，下次接着听。")
                    .font(.footnote).foregroundStyle(PodAddTheme.ink3)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(list) { x in
                        PodListenRow(item: x, m: m, openPlayer: { showPlayer = true })
                            .frame(maxWidth: .infinity)
                    }
                    if list.count == 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
        }
    }

    /// 最近更新：一行 5 个，格宽按右栏算
    @ViewBuilder private func updatesRow1084(_ m: PodMetrics, rightW: CGFloat) -> some View {
        let list: [PodcastStore.Latest] = store.latest(5)
        let gap: CGFloat = 12
        let side: CGFloat = floor((rightW - gap * 4) / 5)
        VStack(alignment: .leading, spacing: 0) {
            PodSectionHeader(title: "最近更新", trailing: "近 7 天 \(store.weekCount()) 期", m: m)
            if list.isEmpty {
                Text("添加播客后，新出的单集会出现在这里。")
                    .font(.footnote).foregroundStyle(PodAddTheme.ink3)
            } else {
                HStack(alignment: .top, spacing: gap) {
                    ForEach(list) { x in PodUpdateCard(item: x, side: side, m: m) }
                }
            }
        }
    }

    // MARK: - 1087 iPad 竖屏（用户1086包，符号随批1087）：继续听整宽大卡 + 最近收听 2×2
    @ViewBuilder private func portraitBody1087(_ m: PodMetrics) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("继续听").font(.title3.bold())
                .padding(.top, 18).padding(.bottom, 10)
            PodContinueWide1087(m: m, openPlayer: { showPlayer = true })
            recentGrid1087(m)
            PodRecentUpdates(m: m, openPlayer: { showPlayer = true })   // 原样
            PodShelf(m: m)                                               // 原样（oneRow）
        }
    }

    /// 最近收听：2×2，固定行高 72
    @ViewBuilder private func recentGrid1087(_ m: PodMetrics) -> some View {
        let list: [PodcastStore.Latest] = store.recentListening(4)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("最近收听").font(.title3.bold())
                Spacer()
            }
            .padding(.top, 18).padding(.bottom, 10)
            if list.isEmpty {
                Text("听过的单集会出现在这里，下次接着听。")
                    .font(.footnote).foregroundStyle(PodAddTheme.ink3)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16),
                                    GridItem(.flexible(), spacing: 16)],
                          alignment: .leading, spacing: 12) {
                    ForEach(list) { x in
                        PodListenRow(item: x, m: m, openPlayer: { showPlayer = true })
                            .frame(height: 72)
                    }
                }
            }
        }
    }

}

struct PodHomeTopBar: View {
    var m: PodMetrics
    @ObservedObject private var store = PodcastStore.shared
    var body: some View {
        // 1.23.553 只剩标题+副题（搜索/三点已去掉，入口见顶部频道行三点与底栏搜索）
        VStack(alignment: .leading, spacing: 2) {
            Text("我的播客")
                .font(.system(size: 28, weight: .heavy)) // 675 代码 28 heavy
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(subtitle).font(.footnote).foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27)).lineLimit(1) // 675 sub
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var subtitle: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEE，M月d日"
        var s = "\(store.shelf.count) 个订阅 · " + f.string(from: Date())
        // 933 刷新状态/失败在主页明说（原失败只藏在订阅源管理里）
        if store.hiddenCount939 > 0 { s += " · 另有 \(store.hiddenCount939) 个已隐藏" }
        if store.refreshing {
            if let pr = store.refreshProgress939 { s += " · 正在刷新 \(pr.done)/\(pr.total)…" }
            else { s += " · 正在刷新…" }
        }
        else if store.failedCount > 0 { s += " · \(store.failedCount) 个刷新失败（订阅源管理看原因）" }
        return s
    }
}

// MARK: - 继续听大卡

struct PodContinueCard: View {
    var m: PodMetrics
    var openPlayer: () -> Void
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var resume = MusicResume.podcasts

    var body: some View {
        if let x = item {
            card(x)
        } else {
            emptyCard
        }
    }

    private var item: PodcastStore.Latest? {
        if let x = store.episode(for: player.current) {
            return PodcastStore.Latest(show: x.show, episode: x.episode)
        }
        return store.recentListening(1).first ?? store.latest(1).first
    }

    private func card(_ x: PodcastStore.Latest) -> some View {
        let tid: String = PodcastStore.trackId(x.episode, x.show)
        let now: Bool = player.current?.id == tid
        let frac: Double = resume.progress(tid) ?? 0
        return HStack(spacing: 12) { // 675 代码继续听卡
            Button { open(x, now: now) } label: {
                HStack(spacing: 12) {
                    MusicCover(cover: x.episode.image ?? x.show.artwork, size: 64, corner: 12,
                               gen: (x.show.title, x.show.author))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(x.episode.title).font(.subheadline.bold()).lineLimit(1)
                        Text(x.show.title + " · " + meta(x)).font(.caption)
                            .foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27)).lineLimit(1)
                        ProgressView(value: frac).tint(Color(red: 0.78, green: 0.41, blue: 0.16))
                        Text(PodText.remain(tid, x.episode.duration) ?? "最新一集 · 未开始").font(.caption)
                            .foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PodPressStyle())
            Button { toggle(x, now: now) } label: {
                Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color(red: 0.17, green: 0.11, blue: 0.07), in: Circle()) // 675 深圆播放
                    .contentShape(Circle())
            }
            .buttonStyle(PodPressStyle())
            .hit44(4)
            .accessibilityLabel(now && player.playing ? "暂停" : "继续收听")
        }
        .padding(12)
        .podAddGlass(20) // 675 glassCard20 清玻璃2.0
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: m.f(10)) {
            Text("还没有在听的播客").font(.system(size: m.f(15), weight: .bold, design: .serif))
            Text("添加播客后，最近收听会出现在这里。")
                .font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink2)
            NavigationLink(value: MusicRoute.podcastPage(.add)) {
                Label("添加播客", systemImage: "plus")
                    .font(.system(size: m.f(13), weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(minHeight: 37)
                    .background(Capsule().fill(PodAddTheme.acc))
            }
            .buttonStyle(PodPressStyle())
            .hit44(4)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .podAddGlass(20)
    }

    private func meta(_ x: PodcastStore.Latest) -> String {
        var parts: [String] = []
        if x.episode.date != nil { parts.append(PodText.ago(x.episode.date)) }
        if let mm = PodText.minutes(x.episode.duration) { parts.append(mm) }
        if parts.isEmpty { parts.append(x.show.author) }
        return parts.joined(separator: " · ")
    }

    private func start(_ x: PodcastStore.Latest) {
        player.play(store.tracks(x.show), start: x.show.episodes.firstIndex(of: x.episode) ?? 0)
    }

    private func open(_ x: PodcastStore.Latest, now: Bool) {
        if !now { start(x) }
        openPlayer()
    }

    private func toggle(_ x: PodcastStore.Latest, now: Bool) {
        if now { player.toggle() } else { start(x) }
    }
}

// MARK: - 1084 继续听竖版大卡（iPad 横屏左栏）

struct PodContinueTall1084: View {
    var m: PodMetrics
    var openPlayer: () -> Void
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var resume = MusicResume.podcasts

    private var item: PodcastStore.Latest? {
        if let x = store.episode(for: player.current) {
            return PodcastStore.Latest(show: x.show, episode: x.episode)
        }
        return store.recentListening(1).first ?? store.latest(1).first
    }

    var body: some View {
        if let x = item {
            card(x)
        } else {
            PodContinueCard(m: m, openPlayer: openPlayer)   // 空态沿用原卡
        }
    }

    private func card(_ x: PodcastStore.Latest) -> some View {
        let tid: String = PodcastStore.trackId(x.episode, x.show)
        let now: Bool = player.current?.id == tid
        let frac: Double = resume.progress(tid) ?? 0
        let ink2 = Color(red: 0.42, green: 0.34, blue: 0.27)
        return VStack(spacing: 0) {
            Button { open(x, now: now) } label: {
                VStack(spacing: 0) {
                    MusicCover(cover: x.episode.image ?? x.show.artwork, size: 220, corner: 18,
                               gen: (x.show.title, x.show.author))
                        .shadow(color: .black.opacity(0.15), radius: 10, y: 5)
                    Text(x.episode.title)
                        .font(.system(size: 19, weight: .semibold)).lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.top, 24)
                    Text(x.show.title + " · " + meta(x))
                        .font(.footnote).foregroundStyle(ink2).lineLimit(1)
                        .padding(.top, 6)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PodPressStyle())

            ProgressView(value: frac).tint(Color(red: 0.78, green: 0.41, blue: 0.16))
                .padding(.top, 24)
            Text(PodText.remain(tid, x.episode.duration) ?? "最新一集 · 未开始")
                .font(.caption).foregroundStyle(ink2)
                .padding(.top, 8)

            Spacer(minLength: 16)

            HStack(spacing: 44) {
                skipButton("gobackward.15", -15, enabled: now)
                Button { toggle(x, now: now) } label: {
                    Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 60, height: 60)
                        .background(Color(red: 0.17, green: 0.11, blue: 0.07), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PodPressStyle())
                .accessibilityLabel(now && player.playing ? "暂停" : "继续收听")
                skipButton("goforward.30", 30, enabled: now)
            }
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 28).padding(.top, 28).padding(.bottom, 22)
        .frame(maxWidth: .infinity, minHeight: 500)
        .podAddGlass(24)
    }

    /// 只在这一集正在播放器里时可用（没起播时 seek 无意义）
    private func skipButton(_ icon: String, _ step: Double, enabled: Bool) -> some View {
        Button {
            let target = min(max(0, player.elapsed + step), max(0, player.duration - 1))
            player.seek(target)
        } label: {
            Image(systemName: icon).font(.system(size: 22, weight: .medium))
                .foregroundStyle(PodAddTheme.ink)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PodPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(step < 0 ? "后退 15 秒" : "前进 30 秒")
    }

    private func meta(_ x: PodcastStore.Latest) -> String {
        var parts: [String] = []
        if x.episode.date != nil { parts.append(PodText.ago(x.episode.date)) }
        if let mm = PodText.minutes(x.episode.duration) { parts.append(mm) }
        if parts.isEmpty { parts.append(x.show.author) }
        return parts.joined(separator: " · ")
    }
    private func start(_ x: PodcastStore.Latest) {
        player.play(store.tracks(x.show), start: x.show.episodes.firstIndex(of: x.episode) ?? 0)
    }
    private func open(_ x: PodcastStore.Latest, now: Bool) { if !now { start(x) }; openPlayer() }
    private func toggle(_ x: PodcastStore.Latest, now: Bool) { if now { player.toggle() } else { start(x) } }
}


// MARK: - 1087 iPad 竖屏继续听整宽大卡（用户1086包 PodContinueWide1086，符号随批1087；
// 卡高168·封面120·播放键52·标题19 固定尺寸，宽度跟内容列走）
struct PodContinueWide1087: View {
    var m: PodMetrics
    var openPlayer: () -> Void
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var resume = MusicResume.podcasts

    private let cardH: CGFloat = 168
    private let coverSide: CGFloat = 120
    private let playSide: CGFloat = 52
    private let ink2 = Color(red: 0.42, green: 0.34, blue: 0.27)

    private var item: PodcastStore.Latest? {
        if let x = store.episode(for: player.current) {
            return PodcastStore.Latest(show: x.show, episode: x.episode)
        }
        return store.recentListening(1).first ?? store.latest(1).first
    }

    var body: some View {
        if let x = item {
            card(x)
        } else {
            PodContinueCard(m: m, openPlayer: openPlayer)   // 空态沿用原卡
        }
    }

    private func card(_ x: PodcastStore.Latest) -> some View {
        let tid: String = PodcastStore.trackId(x.episode, x.show)
        let now: Bool = player.current?.id == tid
        let frac: Double = resume.progress(tid) ?? 0
        return HStack(alignment: .center, spacing: 24) {
            Button { open(x, now: now) } label: {
                MusicCover(cover: x.episode.image ?? x.show.artwork, size: coverSide, corner: 16,
                           gen: (x.show.title, x.show.author))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
            }
            .buttonStyle(PodPressStyle())

            VStack(alignment: .leading, spacing: 0) {
                Button { open(x, now: now) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(x.episode.title)
                            .font(.system(size: 19, weight: .semibold)).lineLimit(1)
                        Text(x.show.title + " · " + meta(x))
                            .font(.system(size: 13)).foregroundStyle(ink2).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PodPressStyle())

                ProgressView(value: frac).tint(Color(red: 0.78, green: 0.41, blue: 0.16))
                    .padding(.top, 16)
                HStack {
                    Text(now ? PodText.clock(player.elapsed) : "")   // 只有正在播这集时显示已播时间
                    Spacer()
                    Text(PodText.remain(tid, x.episode.duration) ?? "最新一集 · 未开始")
                }
                .font(.system(size: 11)).foregroundStyle(ink2).monospacedDigit()
                .padding(.top, 6)

                HStack(spacing: 24) {
                    skipButton("gobackward.15", -15, enabled: now)
                    Button { toggle(x, now: now) } label: {
                        Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                            .frame(width: playSide, height: playSide)
                            .background(Color(red: 0.17, green: 0.11, blue: 0.07), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(PodPressStyle())
                    .accessibilityLabel(now && player.playing ? "暂停" : "继续收听")
                    skipButton("goforward.30", 30, enabled: now)
                }
                .padding(.top, 8)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: cardH, maxHeight: cardH, alignment: .leading)
        .podAddGlass(24)
    }

    private func skipButton(_ icon: String, _ step: Double, enabled: Bool) -> some View {
        Button {
            let target = min(max(0, player.elapsed + step), max(0, player.duration - 1))
            player.seek(target)
        } label: {
            Image(systemName: icon).font(.system(size: 20, weight: .medium))
                .foregroundStyle(PodAddTheme.ink)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PodPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(step < 0 ? "后退 15 秒" : "前进 30 秒")
    }

    private func meta(_ x: PodcastStore.Latest) -> String {
        var parts: [String] = []
        if x.episode.date != nil { parts.append(PodText.ago(x.episode.date)) }
        if let mm = PodText.minutes(x.episode.duration) { parts.append(mm) }
        if parts.isEmpty { parts.append(x.show.author) }
        return parts.joined(separator: " · ")
    }
    private func start(_ x: PodcastStore.Latest) {
        player.play(store.tracks(x.show), start: x.show.episodes.firstIndex(of: x.episode) ?? 0)
    }
    private func open(_ x: PodcastStore.Latest, now: Bool) { if !now { start(x) }; openPlayer() }
    private func toggle(_ x: PodcastStore.Latest, now: Bool) { if now { player.toggle() } else { start(x) } }
}

// 1087 PodText 原无 clock(_:)（PodcastPages.swift 只有 ago/day/stamp/minutes/remain/showLine），按用户包补
extension PodText {
    static func clock(_ t: Double) -> String {
        let s = max(0, Int(t.rounded()))
        let h = s / 3600, m = (s % 3600) / 60, ss = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, ss) : String(format: "%d:%02d", m, ss)
    }
}

// MARK: - 最近更新（横滑）

struct PodRecentUpdates: View {
    var m: PodMetrics
    var openPlayer: () -> Void
    @ObservedObject private var store = PodcastStore.shared

    var body: some View {
        let list: [PodcastStore.Latest] = store.latest(12)
        VStack(alignment: .leading, spacing: 0) {
            PodSectionHeader(title: "最近更新", trailing: "近 7 天 \(store.weekCount()) 期", m: m)
            if list.isEmpty {
                Text("添加播客后，新出的单集会出现在这里。")
                    .font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink3)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(list) { x in PodUpdateCard(item: x, side: cardSide, m: m) }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    private var cardSide: CGFloat { m.regular ? 126 : 112 } // 675 代码最近更新 112
}

struct PodUpdateCard: View {
    var item: PodcastStore.Latest
    var side: CGFloat
    var m: PodMetrics
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        let tid: String = PodcastStore.trackId(item.episode, item.show)
        let now: Bool = player.current?.id == tid
        VStack(alignment: .leading, spacing: 5) {
            Button { play(now) } label: {
                MusicCover(cover: item.episode.image ?? item.show.artwork, size: side, corner: 14,
                           gen: (item.show.title, item.show.author))
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 3) // 675 去玻璃框
                    .overlay {   // 939 播放中标识
                        if now {
                            Image(systemName: player.playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(.black.opacity(0.45)))
                        }
                    }
            }
            .buttonStyle(PodPressStyle())
            .accessibilityLabel((now && player.playing ? "暂停 " : "播放 ") + item.episode.title)
            NavigationLink(value: MusicRoute.podcast(item.show.id)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.episode.title)
                        .font(.footnote.weight(.semibold)).foregroundStyle(PodAddTheme.ink)
                        .lineLimit(1).padding(.top, 3)
                        .multilineTextAlignment(.leading)
                    Text(item.show.title + (meta.isEmpty ? "" : " · " + meta)).font(.caption2)
                        .foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27)).lineLimit(1)
                }
                .frame(width: side, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(width: side)
        .lockedContextMenu {
            PodShowMenuItems(id: item.show.id, fav: item.show.isFav, auto: item.show.auto)
        }
    }

    private var meta: String {
        var parts: [String] = []
        if item.episode.date != nil { parts.append(PodText.ago(item.episode.date)) }
        if let mm = PodText.minutes(item.episode.duration) { parts.append(mm) }
        return parts.joined(separator: " · ")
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
            Text(title).font(.title3.bold())
            Spacer()
            // 939 去假箭头（不可点）；947 注释曾吞 font 修饰符，移出恢复
            Text(trailing).font(.footnote.weight(.medium))
                .foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27))
        }
        .padding(.top, 18).padding(.bottom, 10) // 675 节头距
    }
}

// MARK: - 最近收听（继续听「全部」展开）

struct PodRecentListening: View {
    var m: PodMetrics
    var openPlayer: () -> Void
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var resume = MusicResume.podcasts

    var body: some View {
        let list: [PodcastStore.Latest] = store.recentListening(m.wide ? 4 : 3)
        VStack(alignment: .leading, spacing: m.f(10)) {
            if m.wide {
                Text("最近收听").font(.system(size: m.f(16), weight: .bold, design: .serif))
            }
            if list.isEmpty {
                Text("听过的单集会出现在这里，下次接着听。")
                    .font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink3)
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
        HStack(spacing: m.f(12)) {
            Button { open(now) } label: { info(tid) }
                .buttonStyle(PodPressStyle())
            Button { toggle(now) } label: {
                Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(PodAddTheme.ink)
                    .frame(width: 40, height: 40).podAddGlassCircle()
                    .contentShape(Circle())
            }
            .buttonStyle(PodPressStyle())
            .hit44(2)
            .accessibilityLabel(now && player.playing ? "暂停" : "播放")
        }
        .padding(m.f(12))
        .podAddGlass(m.f(20), lite: true)
    }

    private func info(_ tid: String) -> some View {
        let frac: Double = MusicResume.podcasts.progress(tid) ?? 0
        return HStack(spacing: m.f(12)) {
            MusicCover(cover: item.episode.image ?? item.show.artwork, size: m.f(48), corner: m.f(12),
                       gen: (item.show.title, item.show.author))
            VStack(alignment: .leading, spacing: 4) {
                Text(PodText.showLine(item.show, item.episode))
                    .font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink2).lineLimit(1)
                Text(item.episode.title)
                    .font(.system(size: m.f(13), weight: .medium)).foregroundStyle(PodAddTheme.ink)
                    .lineLimit(1).minimumScaleFactor(0.85)
                PodBar(frac: frac, cream: true)
                Text(PodText.remain(tid, item.episode.duration) ?? "未开始")
                    .font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink2)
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

// MARK: - 我的书架（分类胶囊筛选 + 订阅播客网格）

struct PodShelf: View {
    var m: PodMetrics
    var wide1084 = false          // 1084 iPad 横屏右栏：一行 6 个（默认手机原样）
    var rightW1084: CGFloat = 0
    @ObservedObject private var store = PodcastStore.shared
    @AppStorage("podcast.shelfTab") private var selRaw = "全部"

    private var sel: String {
        // 旧版「分类」标签迁移到全部；分类名不在书架里了也回全部
        if selRaw == "分类" { return "全部" }
        if ["全部", "收藏", "最近更新"].contains(selRaw) { return selRaw }   // 939 分类页最近更新真生效
        return categories.contains(selRaw) ? selRaw : "全部"
    }

    private var categories: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for s in store.shelf where seen.insert(s.categoryLabel).inserted {
            out.append(s.categoryLabel)   // 939 未分类也可筛
        }
        return out.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var filtered: [PodcastShow] {
        let base: [PodcastShow]
        switch sel {
        case "全部": base = store.shelf
        case "收藏": base = store.shelf.filter(\.isFav)
        case "最近更新": base = store.shelf
        default: base = store.shelf.filter { $0.categoryLabel == sel }
        }
        // 939 主页与查看全部同序（最近更新序）
        return base.sorted { ($0.latestDate ?? .distantPast) > ($1.latestDate ?? .distantPast) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("订阅播客").font(.title3.bold())
                Spacer()
                NavigationLink(value: MusicRoute.podcastPage(.shelf(sel))) {
                    Text("全部 \(filtered.count) 个 ›").font(.footnote.weight(.medium))
                        .foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27))
                        .frame(minHeight: 36)
                }
                .buttonStyle(.plain).hit44(4)
            }
            .padding(.top, 18).padding(.bottom, 10)
            capsuleRow.padding(.bottom, 12)
            if filtered.isEmpty {
                VStack(spacing: 10) {
                    Text(sel == "收藏" ? "还没有收藏的节目，在节目页点收藏即可"
                         : store.shelf.isEmpty ? "还没有订阅播客" : "这个分类下还没有节目")
                        .font(.footnote).foregroundStyle(PodAddTheme.ink2)
                    NavigationLink(value: MusicRoute.podcastPage(.add)) {
                        Label("添加播客", systemImage: "plus")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 16).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 18)
            }
            if wide1084 {
                let gap: CGFloat = 14
                let side: CGFloat = floor((rightW1084 - gap * 5) / 6)
                HStack(alignment: .top, spacing: gap) {
                    ForEach(Array(filtered.prefix(6))) { s in
                        PodShelfTile(show: s, row: "pshelf-" + sel, side: side, m: m)
                    }
                }
            } else {
                // 1084 补 oneRow: true（528 主页只一行，原来漏传）；675 全量四列格
                PodShelfGrid(shows: filtered, row: "pshelf-" + sel, m: m, addTile: false, oneRow: true)
            }
        }
    }

    /// 1.23.528 分类胶囊单行左右滑动（不再两行换行）；选中分类排到分类最前，
    /// 横滑时也一眼看得到当前筛选。末尾保留「显示更多」全部分类页入口。
    private var capsuleRow: some View {
        // 939 合法排序：选中分类 partition 到首位，其余名称序
        var cats: [String] = categories
        if let i = cats.firstIndex(of: sel) { cats.insert(cats.remove(at: i), at: 0) }
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                capsule("全部", icon: nil)
                capsule("收藏", icon: "heart")
                ForEach(cats, id: \.self) { c in capsule(c, icon: nil) } // 675 分类胶囊
                NavigationLink(value: MusicRoute.podcastPage(.categories)) {
                    Text("全部分类 ›").font(.footnote).lineLimit(1)
                        .foregroundStyle(PodAddTheme.ink)
                        .padding(.horizontal, 13).padding(.vertical, 6).frame(minHeight: 34)
                        .background { PodAddGlassBG(shape: Capsule(), lite: true) }
                        .contentShape(Capsule())
                }
                .buttonStyle(PodPressStyle()).hit44(5)   // 939 分类页真入口
            }
            .padding(.vertical, 2)
        }
        // 802 去 scrollClipDisabled：胶囊不再画进页边距贴屏切，横滑在内容边距内裁切
    }

    private func capsule(_ t: String, icon: String?) -> some View {
        let on: Bool = sel == t
        return Button { withAnimation(.easeOut(duration: 0.2)) { selRaw = t } } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 11)) }
                Text(t).font(.footnote).lineLimit(1)
            }
            .foregroundStyle(on ? Color.white : PodAddTheme.ink)
            .padding(.horizontal, 13).padding(.vertical, 6).frame(minHeight: 34)
            .background {
                if on {
                    Capsule().fill(Color(red: 0.17, green: 0.11, blue: 0.07)) // 675 选中 ink 胶囊白字
                        .overlay { Capsule().stroke(Color.white.opacity(0.55), lineWidth: 1) }
                        .shadow(color: PodAddTheme.ink.opacity(0.28), radius: 8, y: 4)
                } else {
                    PodAddGlassBG(shape: Capsule(), lite: true) // 675 未选清玻璃2.0
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PodPressStyle())
        .hit44(5)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 1.23.406 书架分类「显示更多」页：背景同播客主页奶油背景，全部（含收藏/最近更新）与所有分类
/// 都列出来可点筛选，点选后回书架；液态玻璃 2.0。
struct PodcastCategoriesPage: View {
    @ObservedObject private var store = PodcastStore.shared
    @AppStorage("podcast.shelfTab") private var selRaw = "全部"
    @Environment(\.dismiss) private var dismiss

    private var categories: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for s in store.shelf where seen.insert(s.categoryLabel).inserted {
            out.append(s.categoryLabel)
        }
        return out.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func count(_ t: String) -> Int {
        switch t {
        case "全部", "最近更新": return store.shelf.count
        case "收藏": return store.shelf.filter(\.isFav).count
        default: return store.shelf.filter { $0.categoryLabel == t }.count
        }
    }

    var body: some View {
        PodMeasure { m in
            ScrollView {
                VStack(alignment: .leading, spacing: m.f(14)) {
                    Text("全部分类").font(.system(size: m.f(24), weight: .bold, design: .serif))
                    Text("点一个分类，回到书架按它筛选")
                        .font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink2)
                    row("全部", icon: "square.grid.2x2", m: m)
                    row("收藏", icon: "heart", m: m)
                    row("最近更新", icon: "clock", m: m)
                    ForEach(categories, id: \.self) { c in row(c, icon: "tag", m: m) }
                }
                .frame(maxWidth: m.regular ? 640 : .infinity, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, m.f(20))
                .padding(.top, m.f(10))
                .padding(.bottom, 120)
            }
        }
        .podPage("显示更多")
    }

    private func row(_ t: String, icon: String, m: PodMetrics) -> some View {
        let on: Bool = selRaw == t
        return Button {
            selRaw = t
            dismiss()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13))
                    .frame(width: 25, height: 25)
                    .background { PodAddGlassBG(shape: Circle(), lite: true) }
                Text(t).font(.system(size: m.f(14), weight: on ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                Text("\(count(t)) 个").font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink2)
                if on {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(PodAddTheme.acc)
                }
            }
            .foregroundStyle(PodAddTheme.ink)
            .padding(.horizontal, 12).frame(minHeight: 46)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(PodAddTheme.ink.opacity(0.08))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(PodAddTheme.acc.opacity(0.55), lineWidth: 1)
                        }
                } else {
                    PodAddGlassBG(shape: RoundedRectangle(cornerRadius: 18, style: .continuous), lite: true)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PodPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 下划线标签（节目详情用；cream = 奶油版）
struct PodTabs: View {
    var titles: [String]
    var selected: String
    var m: PodMetrics
    var cream = false
    var dark = false
    var pick: (String) -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: m.f(8)) {
                ForEach(titles, id: \.self) { t in tab(t) }
                Spacer(minLength: 0)
            }
            Rectangle().fill(dark ? PodDetailTheme.line : cream ? PodAddTheme.line : PodTheme.line).frame(height: 0.6)
        }
    }

    private func tab(_ t: String) -> some View {
        let on: Bool = t == selected
        return Button { pick(t) } label: {
            Text(t)
                .font(.system(size: cream || dark ? m.f(13) : m.f(17), weight: on ? .bold : .regular))
                .foregroundStyle(dark ? (on ? PodDetailTheme.ink : PodDetailTheme.ink2)
                                       : cream ? (on ? PodAddTheme.ink : PodAddTheme.ink2)
                                       : (on ? PodTheme.ink : PodTheme.ink2))
                .lineLimit(1).minimumScaleFactor(0.85)
                .padding(.horizontal, m.f(10))
                .frame(minHeight: cream || dark ? 36 : 44)
                .overlay(alignment: .bottom) {
                    if on { Capsule().fill(dark ? PodDetailTheme.acc : cream ? PodAddTheme.acc : PodTheme.acc).frame(height: 3) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hit44(4)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct PodShelfGrid: View {
    var shows: [PodcastShow]
    var row: String
    var m: PodMetrics
    var addTile: Bool
    var oneRow = false

    var body: some View {
        let layout: (cols: [GridItem], side: CGFloat) = m.shelfColumns()
        // 1.23.528 主页只显示一行：按当前列数截取，添加格只在不满一行时占最后一格；
        // 其余走「查看全部」页（PodcastShelfAllPage 全量网格）。
        let cap: Int = oneRow ? max(1, layout.cols.count - (addTile && shows.count < layout.cols.count ? 1 : 0)) : shows.count
        LazyVGrid(columns: layout.cols, alignment: .leading, spacing: 14) { // 675 行距14
            ForEach(Array(shows.prefix(cap))) { s in PodShelfTile(show: s, row: row, side: layout.side, m: m) }
            if addTile && (!oneRow || shows.count < layout.cols.count) { PodAddTile(side: layout.side, m: m) }
        }
    }
}

/// 1.23.677 订阅播客（查看全部）按用户 SwiftUI：三列格（iPad 多列）、封面满列宽圆角16影、
/// 标题 footnote semibold、期数·更新 caption2、末尾添加虚线格；顶栏标题居中带数量、右上排序
/// （最近更新/名称/订阅时间）。背景麦克风图不动，长按菜单保留。
struct PodcastShelfAllPage: View {
    var sel: String
    @ObservedObject private var store = PodcastStore.shared
    @AppStorage("podcast.shelfSort677") private var sort677 = 0

    private var filtered: [PodcastShow] {
        let base: [PodcastShow]
        switch sel {
        case "全部": base = store.shelf
        case "收藏": base = store.shelf.filter(\.isFav)
        case "最近更新": base = store.shelf
        default: base = store.shelf.filter { $0.categoryLabel == sel }
        }
        switch sort677 {
        case 1: return base.sorted {
            let c = $0.title.localizedStandardCompare($1.title)
            return c == .orderedSame ? $0.id.uuidString < $1.id.uuidString : c == .orderedAscending
        }
        case 2: return base.sorted { ($0.added ?? .distantPast) > ($1.added ?? .distantPast) }   // 939 订阅时间不被刷新改
        default: return base.sorted { ($0.latestDate ?? .distantPast) > ($1.latestDate ?? .distantPast) }
        }
    }

    var body: some View {
        PodMeasure { m in
            let layout677 = cols677(m)
            ScrollView {
                VStack(spacing: 0) {
                    if filtered.isEmpty {
                        Text("这里还没有节目，点下方添加。")
                            .font(.footnote).foregroundStyle(PodAddTheme.ink2)
                            .frame(maxWidth: .infinity).padding(.top, 30)
                    }
                    LazyVGrid(columns: layout677.cols, alignment: .leading, spacing: 18) {
                        ForEach(filtered) { show in tile677(show, side: layout677.side) }
                        addTile677(side: layout677.side)
                    }
                    .foregroundStyle(Color(red: 0.17, green: 0.11, blue: 0.07))
                    .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 110)
                }
                .frame(maxWidth: 1100)   // 978 订阅查看全部封顶居中（背景 podPage 全宽；手机不变）
                .frame(maxWidth: .infinity)
            }
        }
        .podPage(sel == "全部" ? "订阅播客" : sel)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(sel == "全部" ? "订阅播客" : sel).font(.headline)
                    Text("\(filtered.count)").font(.caption.weight(.medium))
                        .foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27))
                }
                .foregroundStyle(Color(red: 0.17, green: 0.11, blue: 0.07))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("排序", selection: $sort677) {
                        Text("最近更新").tag(0)
                        Text("名称").tag(1)
                        Text("订阅时间").tag(2)
                    }
                } label: { Image(systemName: "arrow.up.arrow.down") }
            }
        }
        .podToastHost()   // 660 查看全部页长按取消订阅的确认也挂这里
    }

    private func cols677(_ m: PodMetrics) -> (cols: [GridItem], side: CGFloat) {
        let avail: CGFloat = max(280, min(m.width > 0 ? m.width : 390, 1100) - 36)   // 978 按封顶宽算列数/格宽
        let n: Int = m.regular ? min(6, max(3, Int((avail + 14) / 164))) : 3
        let side: CGFloat = floor((avail - 14 * CGFloat(n - 1)) / CGFloat(n))
        return (Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: n), side)
    }

    private func tile677(_ show: PodcastShow, side: CGFloat) -> some View {
        NavigationLink(value: BookZoom.podRoute(show.id, "pshelf-all-" + sel, cover: show.artwork)) {
            VStack(alignment: .leading, spacing: 2) {
                MusicCover(cover: show.artwork, size: side, corner: 16, gen: (show.title, show.author))
                    .shadow(color: .black.opacity(0.14), radius: 6, y: 3)
                    .bookZoomSource(BookZoom.podSrc(show.id, "pshelf-all-" + sel), corner: 16)
                Text(show.title).font(.footnote.weight(.semibold)).lineLimit(1).padding(.top, 4)
                Text("\(show.episodes.count) 期 · " + PodcastStore.cadence(show))
                    .font(.caption2).foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27)).lineLimit(1)
            }
            .frame(width: side, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lockedContextMenu { PodShowMenuItems(id: show.id, fav: show.isFav, auto: show.auto) }
    }

    private func addTile677(side: CGFloat) -> some View {
        NavigationLink(value: MusicRoute.podcastPage(.add)) {
            VStack(alignment: .leading, spacing: 2) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color(red: 0.42, green: 0.34, blue: 0.27).opacity(0.4),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .frame(width: side, height: side)
                    .overlay {
                        Image(systemName: "plus").font(.title)
                            .foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27))
                    }
                Text("添加播客").font(.footnote.weight(.semibold)).padding(.top, 4)
                Text("RSS 或 OPML").font(.caption2)
                    .foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27))
            }
            .frame(width: side, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("添加播客")
    }
}

struct PodShelfTile: View {
    var show: PodcastShow
    var row: String
    var side: CGFloat
    var m: PodMetrics

    var body: some View {
        NavigationLink(value: BookZoom.podRoute(show.id, row, cover: show.artwork)) {
            VStack(alignment: .leading, spacing: 2) {
                MusicCover(cover: show.artwork, size: side, corner: 14, gen: (show.title, show.author))
                    .bookZoomSource(BookZoom.podSrc(show.id, row), corner: 14) // 675 封面满列宽去玻璃框
                Text(show.title)
                    .font(.caption.weight(.semibold)).foregroundStyle(PodAddTheme.ink)
                    .lineLimit(1).padding(.top, 3)
                    .multilineTextAlignment(.leading)
                Text("\(show.episodes.count) 期 · " + PodcastStore.cadence(show))
                    .font(.system(size: 10.5)).foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27)).lineLimit(1)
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
        Button {
            PodcastStore.shared.toggleFav(id)
            PodToast.shared.show(fav ? "已取消收藏" : "已收藏")
        } label: {
            Label(fav ? "取消收藏" : "收藏", systemImage: fav ? "star.slash" : "star")
        }
        Button {
            Task { @MainActor in
                do { try await PodcastStore.shared.refresh(id); PodToast.shared.show("已刷新") }
                catch { PodToast.shared.show("刷新失败，订阅源管理看原因") }
            }
        } label: { Label("刷新", systemImage: "arrow.clockwise") }
        Button {
            PodcastStore.shared.setAuto(id, !auto)
            PodToast.shared.show(auto ? "已关闭自动更新" : "已打开自动更新")
        } label: {
            Label(auto ? "关闭自动更新" : "打开自动更新", systemImage: "arrow.triangle.2.circlepath")
        }
        Button(role: .destructive) { PodUnsubscribe660.shared.ask(id: id) } label: { Label("取消订阅…", systemImage: "trash") }   // 660 长按先确认，与详情/源管理同口径
    }
}

struct PodAddTile: View {
    var side: CGFloat
    var m: PodMetrics
    var body: some View {
        NavigationLink(value: MusicRoute.podcastPage(.add)) {
            VStack(spacing: m.f(8)) {
                Image(systemName: "plus")
                    .font(.system(size: m.f(18), weight: .light)).foregroundStyle(PodAddTheme.ink)
                    .frame(width: m.f(44), height: m.f(44)).podPlayerGlassCircle()
                Text("添加播客").font(.system(size: m.f(13), weight: .medium))
                Text("从发现中订阅").font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink2)
            }
            .foregroundStyle(PodAddTheme.ink)
            .frame(width: side, height: side + m.f(35))
            .background {
                RoundedRectangle(cornerRadius: m.f(17), style: .continuous)
                    .stroke(PodAddTheme.ink2.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PodPressStyle())
        .accessibilityLabel("添加播客")
    }
}
