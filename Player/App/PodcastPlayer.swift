import SwiftUI

// MARK: - 1.23.277 播客播放页（28）和播放列表（29）
// 从首页「拾音」大卡 / 最近收听 / 节目页单集进入（fullScreenCover）。音乐迷你条、音乐播放页、进度条 / 音量条都没动：
// 迷你条点开仍是原来的播放页。这里用 MusicPlayer 现有接口（toggle / seek / setBookRate / setSleep / jump），不加钩子。
// 进度只在 PodScrubber 里观察 MusicClock，整页不跟着每秒重绘（倍速 / 定时菜单不会跳）。
// iPad 宽（宽 ≥ 760 且宽 > 高×0.95）：左封面、右信息 + 控制 + 简介。

struct PodcastPlayerView: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var store = PodcastStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var size: CGSize = .zero
    @State private var showQueue = false

    var body: some View {
        let m = PodMetrics(width: size.width, regular: hSize == .regular)
        let x: (show: PodcastShow, episode: PodcastEpisode)? = store.episode(for: player.current)
        ZStack {
            PodPlayerBackground(artwork: x.flatMap { $0.episode.image ?? $0.show.artwork })
            VStack(spacing: 0) {
                topBar(m, x)
                if let x {
                    if wide { wideBody(m, x) } else { narrowBody(m, x) }
                } else {
                    empty(m)
                }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { s in
            if abs(s.width - size.width) > 0.5 || abs(s.height - size.height) > 0.5 { size = s }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(PodTheme.ink)
        .tint(PodTheme.acc)
        .sheet(isPresented: $showQueue) { PodQueueSheet() }
    }

    private var wide: Bool { size.width >= 760 && size.width > size.height * 0.95 }

    private func topBar(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)?) -> some View {
        HStack {
            Button { dismiss() } label: { PodRoundIcon(icon: "chevron.down", size: m.tap(50)) }
                .buttonStyle(PodPressStyle())
                .accessibilityLabel("收起")
            Spacer()
            Text("正在播放").font(.system(size: m.f(16))).foregroundStyle(PodTheme.ink2)
            Spacer()
            if let x, let u = PodcastStore.url(x.episode.url) {
                ShareLink(item: u, subject: Text(x.episode.title)) { PodRoundIcon(icon: "arrowshape.turn.up.right", size: m.tap(50)) }
                    .buttonStyle(PodPressStyle())
                    .accessibilityLabel("分享")
            } else {
                Color.clear.frame(width: m.tap(50), height: m.tap(50))
            }
        }
        .padding(.horizontal, m.f(20))
        .padding(.top, 8)
    }

    private func narrowBody(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)) -> some View {
        ScrollView {
            VStack(spacing: m.f(22)) {
                cover(x, side: min(size.width - m.f(56), size.height * 0.42, 560))
                    .padding(.top, m.f(16))
                titles(m, x)
                controlsBlock(m, x)
                PodIntroCard(text: x.episode.summary ?? x.show.summary ?? "这一期没有简介。", m: m)
            }
            .padding(.horizontal, m.f(28))
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
    }

    private func wideBody(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)) -> some View {
        HStack(alignment: .center, spacing: m.f(48)) {
            cover(x, side: min(size.width * 0.42, size.height - 160, 620))
            ScrollView {
                VStack(spacing: m.f(22)) {
                    titles(m, x)
                    controlsBlock(m, x)
                    PodIntroCard(text: x.episode.summary ?? x.show.summary ?? "这一期没有简介。", m: m)
                }
                .padding(.vertical, m.f(30))
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: 560)
        }
        .padding(.horizontal, m.f(40))
        .frame(maxHeight: .infinity)
    }

    private func cover(_ x: (show: PodcastShow, episode: PodcastEpisode), side: CGFloat) -> some View {
        MusicCover(cover: x.episode.image ?? x.show.artwork, size: max(160, side), corner: max(20, side * 0.08), gen: (x.show.title, x.show.author))
            .shadow(color: Color.black.opacity(0.5), radius: 28, y: 16)
    }

    private func titles(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)) -> some View {
        VStack(spacing: m.f(8)) {
            Text(x.episode.title).font(.system(size: m.f(28), weight: .bold)).multilineTextAlignment(.center).lineLimit(3)
            Text(PodText.showLine(x.show, x.episode)).font(.system(size: m.f(17))).foregroundStyle(PodTheme.ink2).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private func controlsBlock(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)) -> some View {
        let dur: Double = player.duration > 0 ? player.duration : (x.episode.duration ?? 0)
        return VStack(spacing: m.f(22)) {
            PodScrubber(duration: dur, m: m)
            PodTransport(m: m)
            PodPlayerOptions(m: m, onQueue: { showQueue = true })
        }
    }

    private func empty(_ m: PodMetrics) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "waveform").font(.system(size: 44)).foregroundStyle(PodTheme.ink2)
            Text("现在没有在放播客").font(.system(size: m.f(20), weight: .semibold))
            Button { dismiss() } label: { Text("返回") }
                .buttonStyle(PodSecondaryStyle(height: m.f(52)))
                .frame(maxWidth: 240)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

struct PodPlayerBackground: View {
    var artwork: String?
    var body: some View {
        ZStack {
            PodTheme.bg
            BackgroundCrossfade(key: artwork ?? "").opacity(0.55)
            LinearGradient(colors: [Color.black.opacity(0.25), PodTheme.bg.opacity(0.7), PodTheme.bg.opacity(0.95)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// 进度（只有这一块观察 MusicClock）
struct PodScrubber: View {
    var duration: Double
    var m: PodMetrics
    @State private var dragging: Double?

    var body: some View {
        MusicClockView { t in
            let shown: Double = dragging ?? t
            VStack(spacing: 6) {
                bar(shown)
                HStack {
                    Text(MusicTime.text(shown))
                    Spacer()
                    Text("-" + MusicTime.text(max(0, duration - shown)))
                }
                .font(.system(size: m.f(14), design: .monospaced))
                .foregroundStyle(PodTheme.ink2)
            }
        }
    }

    private func bar(_ shown: Double) -> some View {
        GeometryReader { g in
            let w: CGFloat = max(1, g.size.width)
            let frac: CGFloat = duration > 0 ? CGFloat(min(1, max(0, shown / duration))) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(PodTheme.ink.opacity(0.18)).frame(height: 4)
                Capsule().fill(PodTheme.acc).frame(width: w * frac, height: 4)
                Circle().fill(Color.white).frame(width: dragging == nil ? 16 : 22, height: dragging == nil ? 16 : 22)
                    .shadow(color: Color.black.opacity(0.3), radius: 4)
                    .offset(x: w * frac - (dragging == nil ? 8 : 11))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard duration > 0 else { return }
                        dragging = Double(min(1, max(0, v.location.x / w))) * duration
                    }
                    .onEnded { v in
                        guard duration > 0 else { dragging = nil; return }
                        let target: Double = Double(min(1, max(0, v.location.x / w))) * duration
                        MusicPlayer.shared.seek(target)
                        dragging = nil
                    }
            )
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("播放进度")
        .accessibilityValue(MusicTime.text(shown))
        .accessibilityAdjustableAction { d in
            let now: Double = MusicClock.shared.elapsed
            MusicPlayer.shared.seek(d == .increment ? now + 15 : max(0, now - 15))
        }
    }
}

/// -15 / 播放 / +15
struct PodTransport: View {
    var m: PodMetrics
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        HStack(spacing: m.f(46)) {
            Button { skip(-15) } label: {
                Image(systemName: "gobackward.15").font(.system(size: m.f(30), weight: .regular)).frame(width: m.tap(60), height: m.tap(60))
            }
            .accessibilityLabel("后退 15 秒")
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(Color.white).shadow(color: Color.black.opacity(0.35), radius: 16, y: 8)
                    if player.loading {
                        ProgressView().tint(PodTheme.accInk)
                    } else {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: m.f(32), weight: .bold))
                            .foregroundStyle(PodTheme.accInk)
                            .offset(x: player.playing ? 0 : 3)
                    }
                }
                .frame(width: m.f(100), height: m.f(100))
            }
            .accessibilityLabel(player.playing ? "暂停" : "播放")
            Button { skip(15) } label: {
                Image(systemName: "goforward.15").font(.system(size: m.f(30), weight: .regular)).frame(width: m.tap(60), height: m.tap(60))
            }
            .accessibilityLabel("前进 15 秒")
        }
        .buttonStyle(PodPressStyle())
        .foregroundStyle(PodTheme.ink)
    }

    private func skip(_ d: Double) {
        let now: Double = MusicClock.shared.elapsed
        player.seek(max(0, now + d))
    }
}

/// 倍速 · 定时关闭 · 列表
struct PodPlayerOptions: View {
    var m: PodMetrics
    var onQueue: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    private let sleeps: [Int] = [15, 30, 45, 60, 90]

    var body: some View {
        HStack(spacing: 0) {
            LockedMenu {
                ForEach(rates, id: \.self) { r in
                    Button { player.setBookRate(r) } label: {
                        if abs(player.bookRate - r) < 0.01 { Label(rateText(r), systemImage: "checkmark") } else { Text(rateText(r)) }
                    }
                }
            } label: { item(rateText(player.bookRate) + " 倍速", icon: nil) }
            dot
            LockedMenu {
                Button { player.setSleep(minutes: nil, chapterEnd: true) } label: { Label("本集结束", systemImage: "stop.circle") }
                ForEach(sleeps, id: \.self) { s in
                    Button { player.setSleep(minutes: s) } label: { Text("\(s) 分钟") }
                }
                if player.sleepAt != nil || player.sleepChapterEnd {
                    Button(role: .destructive) { player.setSleep(minutes: nil) } label: { Label("关闭定时", systemImage: "xmark") }
                }
            } label: { item(sleepText, icon: "moon") }
            dot
            Button(action: onQueue) { item("列表", icon: "list.bullet") }
                .buttonStyle(.plain)
        }
        .font(.system(size: m.f(16)))
        .foregroundStyle(PodTheme.ink2)
    }

    private var dot: some View { Circle().fill(PodTheme.ink3).frame(width: 3, height: 3) }

    private func item(_ t: String, icon: String?) -> some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon) }
            Text(t).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }

    private func rateText(_ r: Float) -> String {
        let tenths: Float = (r * 10).rounded()
        return String(format: abs(r * 10 - tenths) < 0.01 ? "%.1fx" : "%.2fx", Double(r))
    }

    private var sleepText: String {
        if player.sleepChapterEnd { return "本集结束" }
        if let d = player.sleepAt {
            let f = DateFormatter()
            f.dateFormat = "HH:mm"
            return f.string(from: d) + " 关闭"
        }
        return "定时关闭"
    }
}

struct PodIntroCard: View {
    var text: String
    var m: PodMetrics
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: m.f(10)) {
            Text("节目简介").font(.system(size: m.f(18), weight: .bold))
            Text(text).font(.system(size: m.f(16))).foregroundStyle(PodTheme.ink2).lineSpacing(4)
                .lineLimit(open ? nil : 5)
                .textSelection(.enabled)
            if text.count > 120 {
                Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                    Text(open ? "收起" : "展开").font(.system(size: m.f(15), weight: .medium)).foregroundStyle(PodTheme.acc).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(m.f(22))
        .frame(maxWidth: .infinity, alignment: .leading)
        .podGlass(m.f(26))
    }
}

// MARK: - 播放列表（29）

struct PodQueueSheet: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var store = PodcastStore.shared

    var body: some View {
        let q: [MusicTrack] = player.queue
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("播放列表").font(.title.bold()).padding(.top, 28)
                    Text(subtitle(q)).font(.subheadline).foregroundStyle(PodTheme.ink2).padding(.top, 4).padding(.bottom, 12)
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(q.enumerated()), id: \.element.id) { i, t in
                            row(t, i).id(t.id)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 30)
            }
            .onAppear {
                if let c = player.current?.id { proxy.scrollTo(c, anchor: .center) }
            }
        }
        .foregroundStyle(PodTheme.ink)
        .podSheet([.medium, .large])
    }

    private func subtitle(_ q: [MusicTrack]) -> String {
        let albums = Set(q.map(\.album))
        if albums.count == 1, let a = albums.first { return "\(a) · 共 \(q.count) 期可播放" }
        return "共 \(q.count) 期可播放"
    }

    private func row(_ t: MusicTrack, _ i: Int) -> some View {
        let now: Bool = i == player.index
        let e: PodcastEpisode? = store.episode(for: t)?.episode
        return Button { if !now { player.jump(to: i) } } label: {
            HStack(spacing: 14) {
                MusicCover(cover: t.cover, size: 56, corner: 12)
                VStack(alignment: .leading, spacing: 4) {
                    Text((now ? "▶ " : "") + t.title).font(.system(size: 17, weight: now ? .semibold : .regular))
                        .foregroundStyle(now ? PodTheme.acc : PodTheme.ink).lineLimit(1)
                    Text(meta(t, e)).font(.system(size: 14)).foregroundStyle(PodTheme.ink2).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func meta(_ t: MusicTrack, _ e: PodcastEpisode?) -> String {
        var parts: [String] = []
        if let n = e?.number { parts.append("第\(n)期") }
        if let mm = PodText.minutes(t.duration) { parts.append(mm) }
        if parts.isEmpty { parts.append(t.album) }
        return parts.joined(separator: " · ")
    }
}
