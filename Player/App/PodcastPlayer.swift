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
    func podPlayerGlassCircle() -> some View { background { PodPlayerGlassBG(shape: Circle()) } }
}

struct PodcastPlayerView: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var store = PodcastStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var size: CGSize = .zero
    @State private var showQueue = false
    @State private var showShow678 = false
    @State private var showMore724 = false   // 724 三点改底部 fit 奶油弹窗（原系统 Menu 粉玻璃大空框）

    var body: some View {
        let m = PodMetrics(width: size.width, regular: hSize == .regular)
        let x: (show: PodcastShow, episode: PodcastEpisode)? = store.episode(for: player.current)
        ZStack {
            // 1.23.679 播放页背景按用户代码：当前单集封面模糊60压暗8%，
            // 无封面退麦克风图模糊22压暗3%；布局/玻璃/深字不变。
            PodcastPlayerBackground679(cover: x?.episode.image ?? x?.show.artwork)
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
        .podToastHost()   // 933 播放页是 fullScreenCover，根部/主页 toast 宿主被盖住看不见，本页自挂
        .scanCapsule933() // 933 扫描/刷新/导入进度在播放页也看得见
        .sheet(isPresented: $showQueue) { PodQueueSheet() }
        .sheet(isPresented: $showMore724) {
            if let x = store.episode(for: player.current) {
                PodPlayerMoreSheet724(show939: x.show, episode: x.episode, onShow: {
                    // 先关三点弹窗再推节目页，避免 sheet 叠 sheet 冲突
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showShow678 = true }
                })
            }
        }
        .sheet(isPresented: $showShow678) {
            if let x = store.episode(for: player.current) {
                // 680 sheet 是独立导航栈：不注册 MusicRoute，详情页里
                // NavigationLink(value: MusicRoute...)（如搜索）点了没反应
                NavigationStack {
                    PodcastShowView(id: x.show.id)
                        .navigationDestination(for: MusicRoute.self) { MusicRouteView(route: $0) }
                }
            }
        }
    }

    private var wide: Bool { size.width >= 760 && size.width > size.height * 0.95 }

    private func topBar(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)?) -> some View {
        // 678 顶栏：左收起玻璃圆42，右三点（724 改底部 fit 奶油弹窗：分享/查看节目/标为已听）
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.body.weight(.semibold))
                    .foregroundStyle(PodAddTheme.ink)
                    .frame(width: 42, height: 42).podPlayerGlassCircle()
            }
            .buttonStyle(PodPressStyle()).hit44(1).accessibilityLabel("收起")
            Spacer()
            if x != nil {
                Button { showMore724 = true } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold))
                        .foregroundStyle(PodAddTheme.ink)
                        .frame(width: 42, height: 42).podPlayerGlassCircle()
                }
                .buttonStyle(PodPressStyle()).hit44(1).accessibilityLabel("更多")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    // 1.23.526 播客播放页固定一屏（440x956 预算，含安全区约 93）：
    // 顶栏 46 + 间距 40 + 封面含玻璃框约 263（59.8% 屏宽）+ 标题定高 68
    // + 进度/控制/胶囊约 207 + 简介卡定高 188 + 底部留白 12 ≈ 917，余量约 39 防矮屏挤压；
    // 整页不再上下滑动，长标题两行截断、长简介只在卡内滚动。
    private func narrowBody(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)) -> some View {
        Group {
            if size.width >= 600 {
                padPortrait1088(m, x)          // 1088 iPad 竖屏固定尺寸（用户1087包，符号随批）
            } else {
                // 手机：原 678/978 代码原样
                VStack(spacing: 0) {
                    cover678(x, side: min(260, size.width - 80, max(180, size.height * 0.30)))
                        .padding(.top, 14)
                    titles(m, x).padding(.horizontal, 26).padding(.top, 22)
                    controlsBlock(m, x, compact: true).padding(.horizontal, 26).padding(.top, 18)
                    PodIntroCard678(show: x.show, text: x.episode.summary ?? x.show.summary ?? "这一期没有简介。")
                        .padding(.horizontal, 18).padding(.top, 22)
                    Spacer(minLength: 0)
                    PodPlayerOptions(m: m, show: x.show, onQueue: { showQueue = true })
                        .padding(.horizontal, 28).padding(.bottom, 8)
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    /// 1088 iPad 竖屏：封面 420、列宽 560，底栏跟在简介卡后面，整组上下居中
    private func padPortrait1088(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)) -> some View {
        GeometryReader { g in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    cover678(x, side: 420)
                    titles(m, x).padding(.horizontal, 26).padding(.top, 22)
                    controlsBlock(m, x, compact: true).padding(.horizontal, 26).padding(.top, 18)
                    PodIntroCard678(show: x.show, text: x.episode.summary ?? x.show.summary ?? "这一期没有简介。")
                        .padding(.horizontal, 18).padding(.top, 22)
                    PodPlayerOptions(m: m, show: x.show, onQueue: { showQueue = true })
                        .padding(.horizontal, 28).padding(.top, 28)
                }
                .frame(width: 560)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .frame(minHeight: g.size.height)       // 够高就居中，不够就滚
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func cover678(_ x: (show: PodcastShow, episode: PodcastEpisode), side: CGFloat) -> some View {
        MusicCover(cover: x.episode.image ?? x.show.artwork, size: side, corner: 22,
                   gen: (x.show.title, x.show.author))
            .shadow(color: Color.brown.opacity(0.3), radius: 17, y: 14)
    }

    /// 1088 iPad 横屏 A 版（用户1087包）：封面 520（宽<1100 用 440）·右栏 440·间距 72·标题 30 两行·播放键 92·整组居中
    private func wideBody(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)) -> some View {
        let side: CGFloat = size.width >= 1100 ? 520 : 440
        let colW: CGFloat = 440
        let dur: Double = player.duration > 0 ? player.duration : (x.episode.duration ?? 0)
        return GeometryReader { g in
            ScrollView(.vertical, showsIndicators: false) {
                HStack(alignment: .center, spacing: 72) {
                    cover678(x, side: side)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(subtitle(x))
                            .font(.system(size: 15)).foregroundStyle(PodAddTheme.ink2).lineLimit(1)
                        Text(x.episode.title)
                            .font(.system(size: 30, weight: .semibold))
                            .lineLimit(2).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                        errorLine1088.padding(.top, 6)
                        PodScrubber(duration: dur, m: m).padding(.top, 24)
                        PodTransport(m: m, big1088: true)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 24)
                        PodPlayerOptions(m: m, show: x.show, onQueue: { showQueue = true })
                            .padding(.top, 28)
                        PodIntroCard678(show: x.show, text: x.episode.summary ?? x.show.summary ?? "这一期没有简介。")
                            .padding(.top, 24)
                    }
                    .frame(width: colW, alignment: .leading)
                }
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .frame(minHeight: g.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// 横屏标题左对齐后，错误 / 加载行单独放（titles() 是居中版，横屏不用它）
    @ViewBuilder private var errorLine1088: some View {
        if let e = player.error {
            Button { player.retryCurrent933() } label: {
                Text("\(e) · 点按重试").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 0.75, green: 0.15, blue: 0.1))
                    .lineLimit(2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(e)，点按重试")
        } else if player.loading {
            Text("正在加载…").font(.system(size: 13)).foregroundStyle(PodAddTheme.ink2)
        }
    }

    private func titles(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)) -> some View {
        // 678 标题居中：title3 heavy 一行 + 节目·日期 footnote
        VStack(spacing: 4) {
            Text(x.episode.title).font(.title3.weight(.heavy)).lineLimit(1)
                .multilineTextAlignment(.center)
            Text(subtitle(x)).font(.footnote).foregroundStyle(PodAddTheme.ink2).lineLimit(1)
            // 933 播放错误明说+可重试（原 player.error 本页不显，只停转圈像假死）
            if let e = player.error {
                Button { player.retryCurrent933() } label: {
                    Text("\(e) · 点按重试").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(red: 0.75, green: 0.15, blue: 0.1))
                        .lineLimit(2).multilineTextAlignment(.center)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(e)，点按重试")
            } else if player.loading {
                Text("正在加载…").font(.system(size: 13)).foregroundStyle(PodAddTheme.ink2)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func subtitle(_ x: (show: PodcastShow, episode: PodcastEpisode)) -> String {
        var parts: [String] = [x.show.title]
        if let d = x.episode.date {
            parts.append(d.formatted(.dateTime.year().month().day()))
        } else if let n = x.episode.number { parts.append("第 \(n) 期") }
        return parts.joined(separator: " · ")
    }

    private func controlsBlock(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode),
                               compact: Bool = false) -> some View {
        let dur: Double = player.duration > 0 ? player.duration : (x.episode.duration ?? 0)
        return VStack(spacing: compact ? 14 : 16) {
            PodScrubber(duration: dur, m: m)
            PodTransport(m: m)
            if !compact { PodPlayerOptions(m: m, show: x.show, onQueue: { showQueue = true }) }
        }
    }

    private func empty(_ m: PodMetrics) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "waveform").font(.system(size: 34)).foregroundStyle(PodAddTheme.ink2)
            Text("现在没有在放播客").font(.system(size: m.f(16), weight: .semibold))
            if player.playing, let cur = player.current {
                // 939 别的在放时明说并可暂停，不装没声音
                Text("正在播放：\(cur.title)").font(.system(size: m.f(13)))
                    .foregroundStyle(PodAddTheme.ink2).lineLimit(2).multilineTextAlignment(.center)
                Button { player.pause() } label: { Text("暂停") }
                    .buttonStyle(PodAddSecondaryStyle(height: m.f(48)))
                    .frame(maxWidth: 220)
            }
            Button { dismiss() } label: { Text("返回") }
                .buttonStyle(PodAddSecondaryStyle(height: m.f(48)))
                .frame(maxWidth: 220)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// 678 进度 Slider（只有这一块观察 MusicClock），拖动预览松手 seek
struct PodScrubber: View {
    var duration: Double
    var m: PodMetrics
    @State private var dragging: Double?

    var body: some View {
        // 851 时长未知（还没读到）时禁用拖动并标注，不拿 0.01 秒假时长可拖
        let known851 = duration > 0
        MusicClockView { t in
            let shown: Double = dragging ?? t
            VStack(spacing: 6) {
                Slider(value: Binding(get: { min(shown, max(duration, 0.01)) },
                                      set: { dragging = $0 }),
                       in: 0...max(duration, 0.01)) { editing in
                    if !editing, let d = dragging { MusicPlayer.shared.seek(d); dragging = nil }
                }
                .tint(PodAddTheme.ink)
                .disabled(!known851)
                .opacity(known851 ? 1 : 0.45)
                HStack {
                    Text(MusicTime.text(shown)); Spacer()
                    Text(known851 ? "-" + MusicTime.text(max(0, duration - shown)) : "时长未知")
                }
                .font(.caption.monospacedDigit()).foregroundStyle(PodAddTheme.ink2)
            }
        }
        .accessibilityLabel("播放进度")
        .accessibilityValue(Text(known851 ? "共 \(MusicTime.text(duration))" : "时长未知"))
    }
}

/// 678 快退15玻璃圆56 / 深圆播放80白图标 / 快进15
struct PodTransport: View {
    var m: PodMetrics
    var big1088 = false   // 1088 iPad 横屏大档（间距44/播放92/图标32/圆60）；默认手机竖屏原样
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        HStack(spacing: big1088 ? 44 : 34) {
            round678("gobackward.15", "后退 15 秒") { skip(-15) }
            Button { player.toggle() } label: {
                Group {
                    if player.loading { ProgressView().tint(.white) }
                    else {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: big1088 ? 32 : 28)).foregroundStyle(.white)
                            .offset(x: player.playing ? 0 : 2)
                    }
                }
                .frame(width: big1088 ? 92 : 80, height: big1088 ? 92 : 80)
                .background(PodAddTheme.ink, in: Circle())
                .contentShape(Circle())
            }
            .accessibilityLabel(player.playing ? "暂停" : "播放")
            round678("goforward.15", "前进 15 秒") { skip(15) }
        }
        .buttonStyle(PodPressStyle())
    }

    private func round678(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title3.weight(.semibold))
                .foregroundStyle(PodAddTheme.ink)
                .frame(width: big1088 ? 60 : 56, height: big1088 ? 60 : 56).podPlayerGlassCircle()
                .contentShape(Circle())
        }
        .accessibilityLabel(label)
    }

    private func skip(_ d: Double) {
        let now: Double = MusicClock.shared.elapsed
        player.seek(max(0, now + d))
    }
}

/// 678 底五项：倍速 · 定时 · 收藏节目 · 投放 · 列表（851 原「书签」实为收藏节目，改名换图标）
struct PodPlayerOptions: View {
    var m: PodMetrics
    var show: PodcastShow
    var onQueue: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var store = PodcastStore.shared
    private let rates: [Float] = [0.75, 0.8, 1.0, 1.25, 1.5, 1.75, 2.0]   // 939 与锁屏档位对齐
    private let sleeps: [Int] = [15, 30, 45, 60]
    @State private var sheet724: PodOptionSheet724?   // 724 倍速/定时改底部 fit 奶油弹窗

    var body: some View {
        HStack {
            Button { sheet724 = .rate } label: { item(text: rateText(player.podRate939), "倍速") }
            .buttonStyle(.plain)
            Spacer()
            Button { sheet724 = .sleep } label: {
                item(player.sleepOwner939 != "podcast" || (player.sleepAt == nil && !player.sleepChapterEnd) ? "moon" : "moon.fill", sleepText)
            }
            .buttonStyle(.plain)
            Spacer()
            Button {
                store.toggleFav(show.id)
                PodToast.shared.show(show.isFav ? "已取消收藏" : "已收藏")
            } label: { item(show.isFav ? "heart.fill" : "heart", "收藏") }
            .buttonStyle(.plain)
            Spacer()
            // 724 投放保留系统 RoutePicker（AirPlay 系统选择器无法自绘替代，样式随系统）
            // 851 命中区扩到整格：透明 RoutePicker 盖住图标+文字，点文字也能投放
            ZStack {
                VStack(spacing: 2) {
                    Image(systemName: "airplayaudio").font(.system(size: 19)).frame(height: 24)
                    Text("投放").font(.caption).foregroundStyle(PodAddTheme.ink2)
                }
                .allowsHitTesting(false)
                RoutePickerButton(tint: .clear)
                    .frame(width: 56, height: 48)
                    .opacity(0.02)
            }
            .frame(minWidth: 56, minHeight: 48)
            .contentShape(Rectangle())
            .accessibilityLabel("投放")
            Spacer()
            Button(action: onQueue) { item("list.bullet", "列表") }
            .buttonStyle(.plain)
        }
        .foregroundStyle(PodAddTheme.ink)
        .sheet(item: $sheet724) { kind in
            PodOptionSheetView724(kind: kind, rates: rates, sleeps: sleeps)
        }
    }

    private func item(_ icon: String = "", text: String? = nil, _ label: String) -> some View {
        VStack(spacing: 2) {
            if let text {
                Text(text).font(.system(size: 17, weight: .semibold)).frame(height: 24)
            } else {
                Image(systemName: icon).font(.system(size: 19)).frame(height: 24)
            }
            Text(label).font(.caption).foregroundStyle(PodAddTheme.ink2)
        }
        .contentShape(Rectangle())
    }

    private func rateText(_ r: Float) -> String {
        String(format: "%g×", Double(r))
    }

    private var sleepText: String {
        if player.sleepOwner939 != "podcast" { return "定时" }
        if player.sleepChapterEnd { return "本期结束" }
        if let remain = player.sleepRemaining939 {
            let mins: Int = max(1, Int((remain / 60).rounded(.up)))   // 939 向上取整+暂停冻结
            return "\(mins) 分"
        }
        return "定时"
    }
}

// MARK: - 724 播放页三点/倍速/定时底部 fit 奶油弹窗（原系统 Menu 粉玻璃大空框，截图）
// 同 721-723 统一播客弹窗：PodAddBackground 奶油底 + 深棕字 + light，功能档位不变。
// 投放保留系统 RoutePicker（AirPlay 选择器系统件，不自绘）。

enum PodOptionSheet724: Identifiable {
    case rate, sleep
    var id: Int { self == .rate ? 0 : 1 }
}

/// 724 共用行：图标(可选) + 标题 + 选中勾，行高 52，奶油分隔线
struct PodSheetRow724: View {
    var title: String
    var icon: String? = nil
    var selected: Bool = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 16))
                        .foregroundStyle(PodAddTheme.acc).frame(width: 24)
                }
                Text(title).font(.system(size: 16))
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PodAddTheme.acc)
                }
            }
            .padding(.horizontal, 20).frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PodSheetDivider724: View {
    var body: some View {
        Rectangle().fill(PodAddTheme.line).frame(height: 0.6).padding(.horizontal, 20)
    }
}

extension View {
    /// 724 fit 奶油弹窗统一口径（623 fit 贴内容高 + 奶油底 + light）
    func podSheet724() -> some View {
        self.sheetSize623(.fit)
            .presentationBackground { PodAddBackground() }
            .environment(\.colorScheme, .light)
            .foregroundStyle(PodAddTheme.ink)
    }
}

/// 724 播放页三点：分享 / 查看节目 / 标为已听（功能同原 Menu）
struct PodPlayerMoreSheet724: View {
    var show939: PodcastShow? = nil
    var episode: PodcastEpisode
    @ObservedObject private var downloads939 = PodcastDownloads939.shared
    var onShow: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(episode.title)
                .font(.system(size: 17, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 8)
            if let u = PodcastStore.url(episode.url) {
                ShareLink(item: u, subject: Text(episode.title)) {
                    HStack(spacing: 12) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 16))
                            .foregroundStyle(PodAddTheme.acc).frame(width: 24)
                        Text("分享").font(.system(size: 16))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 20).frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                PodSheetDivider724()
            }
            PodSheetRow724(title: "查看节目", icon: "rectangle.stack") {
                dismiss(); onShow()
            }
            PodSheetDivider724()
            if let show939 {
                let st939 = downloads939.state939(showId: show939.id, episodeId: episode.id)
                PodSheetDivider724()
                switch st939 {
                case .done:
                    PodSheetRow724(title: "已下载 · 删除下载", icon: "checkmark.circle.fill") {
                        downloads939.delete939(showId: show939.id, episodeId: episode.id)
                        PodToast.shared.show("已删除下载")
                        dismiss()
                    }
                case .downloading(let f):
                    PodSheetRow724(title: f >= 0 ? "下载中 \(Int(f * 100))% · 点按取消" : "下载中… · 点按取消",
                                   icon: "arrow.down.circle") {
                        downloads939.cancel939(showId: show939.id, episodeId: episode.id)
                        dismiss()
                    }
                default:
                    PodSheetRow724(title: "下载这一集（离线听）", icon: "arrow.down.circle") {
                        downloads939.download939(show: show939, episode: episode)
                        dismiss()
                    }
                }
            }
            PodSheetDivider724()
            PodSheetRow724(title: "标为已听", icon: "checkmark.circle") {
                // 851 播放中标已听：停播 + 已听守卫，续播保存不再覆盖（见 MusicPlayer）
                MusicPlayer.shared.markCurrentDone851()
                PodToast.shared.show("已标为已听")
                dismiss()
            }
        }
        .padding(.bottom, 16)
        .podSheet724()
    }
}

/// 724 倍速 / 定时选择（档位同原 Menu：倍速 0.8/1/1.25/1.5/2，定时关/15/30/45/60/本期结束）
struct PodOptionSheetView724: View {
    var kind: PodOptionSheet724
    var rates: [Float]
    var sleeps: [Int]
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(kind == .rate ? "倍速" : "定时关闭")
                .font(.system(size: 17, weight: .bold))
                .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 8)
            if kind == .rate {
                ForEach(Array(rates.enumerated()), id: \.offset) { i, r in
                    if i > 0 { PodSheetDivider724() }
                    PodSheetRow724(title: rateText724(r),
                                   selected: abs(player.podRate939 - r) < 0.01) {
                        player.setPodRate939(r); dismiss()
                    }
                }
            } else {
                PodSheetRow724(title: "关闭",
                               selected: player.sleepAt == nil && !player.sleepChapterEnd) {
                    player.setSleep(minutes: nil); dismiss()
                }
                ForEach(sleeps, id: \.self) { mins in
                    PodSheetDivider724()
                    PodSheetRow724(title: "\(mins) 分钟",
                                   selected: player.sleepOwner939 == "podcast" && !player.sleepChapterEnd
                                       && player.sleepChoice939 == mins) {
                        player.setSleep(minutes: mins); dismiss()
                    }
                }
                PodSheetDivider724()
                PodSheetRow724(title: "本期结束时", selected: player.sleepChapterEnd) {
                    player.setSleep(minutes: nil, chapterEnd: true); dismiss()
                }
            }
        }
        .padding(.bottom, 16)
        .podSheet724()
    }
    private func rateText724(_ r: Float) -> String { String(format: "%g×", Double(r)) }
}

/// 678 节目简介卡：两行截断，点开全文 sheet
struct PodIntroCard678: View {
    var show: PodcastShow
    var text: String
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("节目简介").font(.subheadline.bold())
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(PodAddTheme.ink2)
                }
                Text(text).font(.footnote).foregroundStyle(PodAddTheme.ink2)
                    .lineLimit(2).multilineTextAlignment(.leading)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .podPlayerGlass(20)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $open) {
            // 623 fit 统一档位：简介短贴内容高、长封顶 720 可上拉 large，
            // 滚动由 fit 外壳提供，不再自套 ScrollView；奶油底不变
            VStack(alignment: .leading, spacing: 12) {
                Text("节目简介").font(.title3.bold())
                Text(text).font(.body).foregroundStyle(PodAddTheme.ink2)
                    .lineSpacing(4).textSelection(.enabled)
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(PodAddTheme.ink)
            .sheetSize623(.fit)
            .presentationBackground { PodAddBackground() }
            .environment(\.colorScheme, .light)
        }
    }
}

// MARK: - 678 播放列表贴底 623 fixed 62%：正在播放卡 + 接下来拖排序/左滑删除/清空确认

struct PodQueueSheet: View {
    @Environment(\.dismiss) private var dismiss851
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var store = PodcastStore.shared
    @State private var askClear678 = false
    // 680 原 editMode 常开 .active：拖把手常显但左滑删除被编辑模式吞掉。
    // 改默认 inactive（左滑删除可用），点「排序」才进 active 显拖把手。
    @State private var editMode680: EditMode = .inactive

    private var upcoming: [MusicTrack] {
        guard player.index + 1 < player.queue.count else { return [] }
        return Array(player.queue[(player.index + 1)...])
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("播放列表").font(.title3.bold())
                Spacer()
                Text("接下来 \(upcoming.count) 期").font(.footnote).foregroundStyle(PodAddTheme.ink2)
                if upcoming.count > 1 {
                    Button(editMode680.isEditing ? "完成" : "排序") {
                        withAnimation { editMode680 = editMode680.isEditing ? .inactive : .active }
                    }
                    .font(.footnote).foregroundStyle(PodAddTheme.ink2)
                    .padding(.leading, 10)
                }
                if !upcoming.isEmpty {
                    Button("清空") { askClear678 = true }
                        .font(.footnote).foregroundStyle(PodAddTheme.ink2)
                        .padding(.leading, 10)
                }
            }
            .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 10)

            if let cur = player.current {
                HStack(spacing: 12) {
                    MusicCover(cover: cur.cover, size: 44, corner: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Label("正在播放", systemImage: "waveform")
                            .font(.caption.bold())
                            .foregroundStyle(Color(red: 0.78, green: 0.41, blue: 0.16))
                        Text(cur.title).font(.subheadline.bold()).lineLimit(1)
                        MusicClockView { t in
                            Text("剩余 \(remainText(t))").font(.caption).foregroundStyle(PodAddTheme.ink2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(Color(red: 0.78, green: 0.41, blue: 0.16).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 14)
            }

            List {
                Section {
                    ForEach(upcoming) { t in
                        Button { jump678(t) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(meta678(t)).font(.caption).foregroundStyle(PodAddTheme.ink2).lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        // 680 inactive 下左滑删除（active 时走 onDelete 红减号）
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                if let i = upcoming.firstIndex(where: { $0.id == t.id }) {
                                    player.removeUpcoming678(at: IndexSet(integer: i))
                                }
                            } label: { Label("删除", systemImage: "trash") }
                        }
                    }
                    .onMove { player.moveUpcoming678(from: $0, to: $1) }
                    .onDelete { player.removeUpcoming678(at: $0) }
                } header: {
                    Text("接下来 · \(player.current?.album ?? "")").font(.caption).textCase(nil)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, $editMode680)
        }
        .foregroundStyle(PodAddTheme.ink)
        // 623 档位统一：队列是长 List（拖排序/左滑删除），fit 外壳 ScrollView+fixedSize
        // 会把 List 撑成全高、滚动/手势打架，故用 623 fixed（62% 可上拉 large）而非 fit；
        // 原自写 fraction(0.7)/圆角26 退役，奶油底不变
        .sheetSize623(.fixed)
        // 721 regularMaterial 跟随呈现方深色环境变深底，深棕字看不清（截图）；
        // 改奶油底 PodAddBackground，同简介/编辑/链接说明弹窗，浅底深字。
        .presentationBackground { PodAddBackground() }
        .environment(\.colorScheme, .light)
        .confirmationDialog("清空接下来 \(upcoming.count) 期？", isPresented: $askClear678,
                            titleVisibility: .visible) {
            Button("清空", role: .destructive) { player.clearUpcoming678() }
            Button("取消", role: .cancel) {}
        } message: { Text("正在播放的这一期不受影响。") }
    }

    private func jump678(_ t: MusicTrack) {
        if let i = player.queue.firstIndex(where: { $0.id == t.id }) { player.jump(to: i) }
        dismiss851()   // 851 点选后关队列弹窗
    }

    private func remainText(_ t: Double) -> String {
        let r: Int = max(0, Int(player.duration - t))
        return "\(r / 60) 分 \(r % 60) 秒"
    }

    private func meta678(_ t: MusicTrack) -> String {
        let e: PodcastEpisode? = store.episode(for: t)?.episode
        var parts: [String] = []
        if let d = e?.date { parts.append(d.formatted(.dateTime.year().month().day())) }
        if let dur = t.duration, dur > 0 { parts.append("\(Int(dur / 60)) 分钟") }
        if parts.isEmpty { parts.append(t.album) }
        return parts.joined(separator: " · ")
    }
}
