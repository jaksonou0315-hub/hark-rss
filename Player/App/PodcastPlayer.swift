import SwiftUI

// MARK: - 1.23.379 播客播放页照参考图改版：奶油白杂志风（大封面盖清玻璃、衬线单集名 + 收藏圆钮、
// 细进度条、-15 / 大玻璃播放键 / +15、倍速 · 定时 · 关闭 · 播放列表胶囊、节目简介玻璃卡）。
// 功能不变：进度拖动、前后 15 秒、倍速、定时关闭、播放列表、分享、收藏节目、iPad 两栏。
// 进度只在 PodScrubber 里观察 MusicClock，整页不跟着每秒重绘。音乐播放页 / 波浪条 / 音量条没动。


// MARK: - 1.23.527 播客播放页玻璃加强：奶油底上原奶油染色玻璃与底色太接近看不出层次。
// 播放页专用强玻璃（不改其他播客页 PodAddGlassBG）：Glass.clear 只留极淡白 tint 让折射透出，
// 玻璃后叠斜向高光渐变 + 内沿折射光晕 + 上白下暖棕双色高光边 + 深一档暖影，玻璃全在内容之后不盖字。
struct PodPlayerGlassBG<S: Shape>: View {
    var shape: S
    var body: some View {
        ZStack {
            if #available(iOS 26.0, *) {
                Color.clear.glassEffect(Glass.clear.tint(Color.white.opacity(0.16)), in: shape)
            } else {
                shape.fill(.ultraThinMaterial).opacity(0.5)
                shape.fill(Color.white.opacity(0.28))
            }
            // 斜向高光面（玻璃后）：左上亮、右下暖，奶油底上拉开明暗差
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.42), Color.white.opacity(0.08),
                                               PodAddTheme.acc.opacity(0.12)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay {
            // 内沿折射光晕：粗描边模糊后裁回形状内，模拟玻璃边缘折射
            shape.stroke(LinearGradient(colors: [Color.white.opacity(0.85), Color.clear,
                                                 PodAddTheme.acc.opacity(0.35)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 5)
                .blur(radius: 3)
                .mask { shape.fill(Color.white) }
                .allowsHitTesting(false)
        }
        .overlay {
            // 高光边：上沿白、下沿暖棕，浅底上也勾得出轮廓
            shape.stroke(LinearGradient(colors: [Color.white.opacity(0.98), Color.white.opacity(0.45),
                                                 Color(red: 0.55, green: 0.38, blue: 0.22).opacity(0.38)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
                .allowsHitTesting(false)
        }
        .shadow(color: Color(red: 0.439, green: 0.322, blue: 0.204).opacity(0.30), radius: 16, y: 9)
        .shadow(color: Color.white.opacity(0.55), radius: 2, y: -1)
    }
}

extension View {
    func podPlayerGlass(_ r: CGFloat) -> some View {
        background { PodPlayerGlassBG(shape: RoundedRectangle(cornerRadius: r, style: .continuous)) }
    }
    func podPlayerGlassCapsule() -> some View { background { PodPlayerGlassBG(shape: Capsule()) } }
    func podPlayerGlassCircle() -> some View { background { PodPlayerGlassBG(shape: Circle()) } }
}

/// 播放页氛围光（静态，玻璃之后）：封面后蜜桃光 + 控制区后琥珀光，
/// 给清玻璃可折射的明暗背景，奶油底上玻璃层次才看得出来；不逐帧动画、不盖内容。
struct PodPlayerAmbient: View {
    var body: some View {
        GeometryReader { g in
            let w: CGFloat = max(g.size.width, 1)
            let h: CGFloat = max(g.size.height, 1)
            ZStack {
                RadialGradient(colors: [Color(red: 1.0, green: 0.78, blue: 0.58, opacity: 0.55),
                                        Color(red: 1.0, green: 0.78, blue: 0.58, opacity: 0)],
                               center: .center, startRadius: 0, endRadius: w * 0.62)
                    .frame(width: w * 1.25, height: w * 1.25)
                    .position(x: w * 0.78, y: h * 0.24)
                RadialGradient(colors: [Color(red: 0.96, green: 0.70, blue: 0.42, opacity: 0.42),
                                        Color(red: 0.96, green: 0.70, blue: 0.42, opacity: 0)],
                               center: .center, startRadius: 0, endRadius: w * 0.55)
                    .frame(width: w * 1.1, height: w * 1.1)
                    .position(x: w * 0.14, y: h * 0.72)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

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
            // 1.23.563 播放页背景换同图模糊版带同心弧，原比例；强玻璃/布局不变。
            PodAddBackground(playerBlur563: true)
            PodPlayerAmbient()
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
        .environment(\.colorScheme, .light)
        .foregroundStyle(PodAddTheme.ink)
        .tint(PodAddTheme.acc)
        .sheet(isPresented: $showQueue) { PodQueueSheet() }
    }

    private var wide: Bool { size.width >= 760 && size.width > size.height * 0.95 }

    private func topBar(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)?) -> some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(PodAddTheme.ink)
                    .frame(width: 38, height: 38).podPlayerGlassCircle()
            }
            .buttonStyle(PodPressStyle())
            .hit44(3)
            .accessibilityLabel("收起")
            Spacer()
            if let x, let u = PodcastStore.url(x.episode.url) {
                ShareLink(item: u, subject: Text(x.episode.title)) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(PodAddTheme.ink)
                        .frame(width: 38, height: 38).podPlayerGlassCircle()
                }
                .buttonStyle(PodPressStyle())
                .hit44(3)
                .accessibilityLabel("分享")
            }
            Button { showQueue = true } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(PodAddTheme.ink)
                    .frame(width: 38, height: 38).podPlayerGlassCircle()
            }
            .buttonStyle(PodPressStyle())
            .hit44(3)
            .accessibilityLabel("播放列表")
        }
        .padding(.horizontal, m.f(20))
        .padding(.top, 8)
    }

    // 1.23.526 播客播放页固定一屏（440x956 预算，含安全区约 93）：
    // 顶栏 46 + 间距 40 + 封面含玻璃框约 263（59.8% 屏宽）+ 标题定高 68
    // + 进度/控制/胶囊约 207 + 简介卡定高 188 + 底部留白 12 ≈ 917，余量约 39 防矮屏挤压；
    // 整页不再上下滑动，长标题两行截断、长简介只在卡内滚动。
    private func narrowBody(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)) -> some View {
        VStack(spacing: m.f(10)) {
            cover(x, side: min(size.width * 0.57, size.height * 0.27, 270))
            titles(m, x)
            controlsBlock(m, x, compact: true)
            PodIntroCard(show: x.show, text: x.episode.summary ?? x.show.summary ?? "这一期没有简介。", m: m,
                         fixedHeight: min(max(size.height * 0.197, 150), 196))
        }
        .padding(.horizontal, m.f(24))
        .padding(.top, m.f(8))
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func wideBody(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)) -> some View {
        HStack(alignment: .center, spacing: m.f(44)) {
            cover(x, side: min(size.width * 0.36, size.height - 170, 540))
            ScrollView {
                VStack(spacing: m.f(18)) {
                    titles(m, x)
                    controlsBlock(m, x)
                    PodIntroCard(show: x.show, text: x.episode.summary ?? x.show.summary ?? "这一期没有简介。", m: m)
                }
                .padding(.vertical, m.f(26))
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: 540)
        }
        .padding(.horizontal, m.f(40))
        .frame(maxHeight: .infinity)
    }

    private func cover(_ x: (show: PodcastShow, episode: PodcastEpisode), side: CGFloat) -> some View {
        let s: CGFloat = max(150, side)
        return MusicCover(cover: x.episode.image ?? x.show.artwork, size: s, corner: max(18, s * 0.07),
                          gen: (x.show.title, x.show.author))
            .padding(mPad(s))
            .background { PodPlayerGlassBG(shape: RoundedRectangle(cornerRadius: max(24, s * 0.09), style: .continuous)) }
            .overlay {
                RoundedRectangle(cornerRadius: max(24, s * 0.09), style: .continuous)
                    .stroke(LinearGradient(colors: [Color.white.opacity(0.95), Color.white.opacity(0.3),
                                                    PodAddTheme.acc.opacity(0.20)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.4)
                    .allowsHitTesting(false)
            }
    }

    private func mPad(_ s: CGFloat) -> CGFloat { max(6, s * 0.025) }

    private func titles(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(x.episode.title)
                    .font(.system(size: m.f(21), weight: .bold, design: .serif))
                    .lineLimit(2).truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                Text(subtitle(x)).font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink2)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                store.toggleFav(x.show.id)
                PodToast.shared.show(x.show.isFav ? "已取消收藏" : "已收藏")
            } label: {
                Image(systemName: x.show.isFav ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(x.show.isFav ? PodAddTheme.acc : PodAddTheme.ink)
                    .frame(width: 39, height: 39).podPlayerGlassCircle()
            }
            .buttonStyle(PodPressStyle())
            .hit44(3)
            .accessibilityLabel(x.show.isFav ? "取消收藏" : "收藏")
        }
        .frame(maxWidth: .infinity)
        .frame(height: m.f(68), alignment: .top)
    }

    private func subtitle(_ x: (show: PodcastShow, episode: PodcastEpisode)) -> String {
        var parts: [String] = [x.show.title]
        if let n = x.episode.number { parts.append("第 \(n) 期") }
        if !x.show.author.isEmpty { parts.append(x.show.author) }
        return parts.joined(separator: " · ")
    }

    private func controlsBlock(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode),
                               compact: Bool = false) -> some View {
        let dur: Double = player.duration > 0 ? player.duration : (x.episode.duration ?? 0)
        return VStack(spacing: m.f(compact ? 10 : 16)) {
            PodScrubber(duration: dur, m: m)
            PodTransport(m: m)
            PodPlayerOptions(m: m, onQueue: { showQueue = true })
        }
    }

    private func empty(_ m: PodMetrics) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "waveform").font(.system(size: 34)).foregroundStyle(PodAddTheme.ink2)
            Text("现在没有在放播客").font(.system(size: m.f(16), weight: .semibold))
            Button { dismiss() } label: { Text("返回") }
                .buttonStyle(PodAddSecondaryStyle(height: m.f(48)))
                .frame(maxWidth: 220)
            Spacer()
        }
        .frame(maxWidth: .infinity)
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
            VStack(spacing: 4) {
                bar(shown)
                HStack {
                    Text(MusicTime.text(shown))
                    Spacer()
                    Text("-" + MusicTime.text(max(0, duration - shown)))
                }
                .font(.system(size: m.f(12), design: .monospaced))
                .foregroundStyle(PodAddTheme.ink2)
            }
        }
    }

    private func bar(_ shown: Double) -> some View {
        GeometryReader { g in
            let w: CGFloat = max(1, g.size.width)
            let frac: CGFloat = duration > 0 ? CGFloat(min(1, max(0, shown / duration))) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(PodAddTheme.ink.opacity(0.14)).frame(height: 4)
                Capsule().fill(Color(red: 0.780, green: 0.627, blue: 0.463)).frame(width: w * frac, height: 4)
                Circle().fill(Color.white).frame(width: dragging == nil ? 14 : 19, height: dragging == nil ? 14 : 19)
                    .shadow(color: Color.black.opacity(0.22), radius: 4)
                    .overlay { Circle().stroke(PodAddTheme.line, lineWidth: 0.6) }
                    .offset(x: w * frac - (dragging == nil ? 7 : 9.5))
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

/// -15 / 播放 / +15（清玻璃圆钮）
struct PodTransport: View {
    var m: PodMetrics
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        HStack(spacing: m.f(34)) {
            Button { skip(-15) } label: {
                Image(systemName: "gobackward.15")
                    .font(.system(size: m.f(24), weight: .regular)).foregroundStyle(PodAddTheme.ink)
                    .frame(width: m.f(62), height: m.f(62)).podPlayerGlassCircle()
                    .contentShape(Circle())
            }
            .accessibilityLabel("后退 15 秒")
            Button { player.toggle() } label: {
                ZStack {
                    PodPlayerGlassBG(shape: Circle())
                    if player.loading {
                        ProgressView().tint(PodAddTheme.ink)
                    } else {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: m.f(30), weight: .bold))
                            .foregroundStyle(PodAddTheme.ink)
                            .offset(x: player.playing ? 0 : 3)
                    }
                }
                .frame(width: m.f(92), height: m.f(92))
                .contentShape(Circle())
            }
            .accessibilityLabel(player.playing ? "暂停" : "播放")
            Button { skip(15) } label: {
                Image(systemName: "goforward.15")
                    .font(.system(size: m.f(24), weight: .regular)).foregroundStyle(PodAddTheme.ink)
                    .frame(width: m.f(62), height: m.f(62)).podPlayerGlassCircle()
                    .contentShape(Circle())
            }
            .accessibilityLabel("前进 15 秒")
        }
        .buttonStyle(PodPressStyle())
    }

    private func skip(_ d: Double) {
        let now: Double = MusicClock.shared.elapsed
        player.seek(max(0, now + d))
    }
}

/// 倍速 · 定时 · 关闭 · 播放列表（清玻璃胶囊）
struct PodPlayerOptions: View {
    var m: PodMetrics
    var onQueue: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    private let sleeps: [Int] = [15, 30, 45, 60, 90]

    var body: some View {
        HStack(spacing: 7) {
            LockedMenu {
                ForEach(rates, id: \.self) { r in
                    Button { player.setBookRate(r) } label: {
                        if abs(player.bookRate - r) < 0.01 { Label(rateText(r), systemImage: "checkmark") } else { Text(rateText(r)) }
                    }
                }
            } label: { capsule(rateText(player.bookRate) + " 倍速", icon: nil) }
            LockedMenu {
                Button { player.setSleep(minutes: nil, chapterEnd: true) } label: { Label("本集结束", systemImage: "stop.circle") }
                ForEach(sleeps, id: \.self) { s in
                    Button { player.setSleep(minutes: s) } label: { Text("\(s) 分钟") }
                }
                if player.sleepAt != nil || player.sleepChapterEnd {
                    Button(role: .destructive) { player.setSleep(minutes: nil) } label: { Label("关闭定时", systemImage: "xmark") }
                }
            } label: { capsule(sleepText, icon: "clock") }
            Button { player.setSleep(minutes: nil) } label: { capsule("关闭", icon: "xmark") }
                .buttonStyle(PodPressStyle())
                .disabled(player.sleepAt == nil && !player.sleepChapterEnd)
                .opacity(player.sleepAt == nil && !player.sleepChapterEnd ? 0.45 : 1)
                .accessibilityLabel("关闭定时")
            Button(action: onQueue) { capsule("播放列表", icon: "list.bullet") }
                .buttonStyle(PodPressStyle())
        }
    }

    private func capsule(_ t: String, icon: String?) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 11)) }
            Text(t).font(.system(size: m.f(12), weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(PodAddTheme.ink)
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, minHeight: 36)
        .podPlayerGlassCapsule()
        .contentShape(Capsule())
        .hit44(4)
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
        return "定时"
    }
}

struct PodIntroCard: View {
    var show: PodcastShow
    var text: String
    var m: PodMetrics
    var fixedHeight: CGFloat? = nil
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: m.f(fixedHeight == nil ? 10 : 6)) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("ABOUT").font(.system(size: m.f(10), weight: .semibold)).tracking(2)
                    .foregroundStyle(PodAddTheme.ink3)
                Text("节目简介").font(.system(size: m.f(16), weight: .bold, design: .serif))
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PodAddTheme.ink3)
            }
            ScrollView {
                Text(text).font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2).lineSpacing(3)
                    .lineLimit(fixedHeight == nil && !open ? 4 : nil)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .frame(maxHeight: fixedHeight == nil ? nil : .infinity)
            if !tags.isEmpty {
                if fixedHeight == nil {
                    PodFlow(spacing: 8) {
                        ForEach(tags, id: \.self) { t in PodChip(title: t, height: m.f(34), cream: true) }
                    }
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(tags, id: \.self) { t in PodChip(title: t, height: m.f(28), cream: true) }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: m.f(28))
                }
            }
            if text.count > 110 {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { open.toggle() }
                } label: {
                    Text(open ? "收起 ⌃" : "展开更多 ⌄")
                        .font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink2)
                        .frame(maxWidth: .infinity, minHeight: fixedHeight == nil ? 34 : 28)
                }
                .buttonStyle(.plain)
                .hit44(5)
            }
        }
        .padding(fixedHeight == nil ? m.f(18) : m.f(12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: fixedHeight, alignment: .top)
        .podPlayerGlass(m.f(22))
    }

    private var tags: [String] {
        var out: [String] = []
        if show.categoryLabel != "未分类" { out.append(show.categoryLabel) }
        if let g = show.genre {
            let z: String = PodcastGenre.zh(g)
            if !out.contains(z) { out.append(z) }
        }
        if !show.author.isEmpty, !out.contains(show.author) { out.append(show.author) }
        return out
    }
}

// MARK: - 播放列表（奶油版 sheet）

struct PodQueueSheet: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var store = PodcastStore.shared
    @State private var frozenCount605: Int?   // 605 打开时冻结集数, 队列变化不让弹窗跳高

    var body: some View {
        let q: [MusicTrack] = player.queue
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("播放列表").font(.system(size: 18, weight: .bold, design: .serif)).padding(.top, 24)
                    Text(subtitle(q)).font(.system(size: 12)).foregroundStyle(PodAddTheme.ink2)
                        .padding(.top, 4).padding(.bottom, 12)
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(q.enumerated()), id: \.element.id) { i, t in
                            row(t, i).id(t.id)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 26)
            }
            .onAppear {
                if let c = player.current?.id { proxy.scrollTo(c, anchor: .center) }
            }
        }
        .foregroundStyle(PodAddTheme.ink)
        // 605 初始档按集数算: 头部77(顶24+题22+距4+副15+底距12)+每行56(封面44+上下6)行距4
        // +底边距26+底部20, 封顶屏高/3, 保留 large 上拉; 集数少不再空一截
        .presentationDetents([.height(detentH605(q.count)), .large])
        .onAppear { if frozenCount605 == nil { frozenCount605 = q.count } }
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .presentationBackground { PodAddBackground() }
        .environment(\.colorScheme, .light)
    }

    private func detentH605(_ count: Int) -> CGFloat {
        let n = frozenCount605 ?? count
        let h = 77 + CGFloat(n) * 56 + CGFloat(max(n - 1, 0)) * 4 + 26 + 20
        return min(h, Device.windowSize.height / 3)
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
            HStack(spacing: 10) {
                MusicCover(cover: t.cover, size: 44, corner: 9)
                VStack(alignment: .leading, spacing: 3) {
                    Text((now ? "▶ " : "") + t.title)
                        .font(.system(size: 13, weight: now ? .semibold : .regular))
                        .foregroundStyle(now ? PodAddTheme.acc : PodAddTheme.ink)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Text(meta(t, e)).font(.system(size: 11)).foregroundStyle(PodAddTheme.ink2).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .frame(minHeight: 48)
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
