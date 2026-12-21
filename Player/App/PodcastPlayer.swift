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
        .sheet(isPresented: $showQueue) { PodQueueSheet() }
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
        // 678 顶栏：左收起玻璃圆42，右三点菜单（分享/查看节目/标为已听）
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.body.weight(.semibold))
                    .foregroundStyle(PodAddTheme.ink)
                    .frame(width: 42, height: 42).podPlayerGlassCircle()
            }
            .buttonStyle(PodPressStyle()).hit44(1).accessibilityLabel("收起")
            Spacer()
            if let x {
                Menu {
                    if let u = PodcastStore.url(x.episode.url) {
                        ShareLink(item: u, subject: Text(x.episode.title)) {
                            Label("分享", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button { showShow678 = true } label: { Label("查看节目", systemImage: "rectangle.stack") }
                    Button {
                        if let t = player.current { MusicResume.podcasts.markDone([t]) }
                        PodToast.shared.show("已标为已听")
                    } label: { Label("标为已听", systemImage: "checkmark.circle") }
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold))
                        .foregroundStyle(PodAddTheme.ink)
                        .frame(width: 42, height: 42).podPlayerGlassCircle()
                }
                .hit44(1).accessibilityLabel("更多")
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
        // 678 按代码：封面260圆角22、标题居中、Slider、快退15/深圆80、简介卡、底五项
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func cover678(_ x: (show: PodcastShow, episode: PodcastEpisode), side: CGFloat) -> some View {
        MusicCover(cover: x.episode.image ?? x.show.artwork, size: side, corner: 22,
                   gen: (x.show.title, x.show.author))
            .shadow(color: Color.brown.opacity(0.3), radius: 17, y: 14)
    }

    private func wideBody(_ m: PodMetrics, _ x: (show: PodcastShow, episode: PodcastEpisode)) -> some View {
        HStack(alignment: .center, spacing: m.f(44)) {
            cover(x, side: min(size.width * 0.36, size.height - 170, 540))
            ScrollView {
                VStack(spacing: m.f(18)) {
                    titles(m, x)
                    controlsBlock(m, x)
                    PodIntroCard678(show: x.show, text: x.episode.summary ?? x.show.summary ?? "这一期没有简介。")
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
        // 678 标题居中：title3 heavy 一行 + 节目·日期 footnote
        VStack(spacing: 4) {
            Text(x.episode.title).font(.title3.weight(.heavy)).lineLimit(1)
                .multilineTextAlignment(.center)
            Text(subtitle(x)).font(.footnote).foregroundStyle(PodAddTheme.ink2).lineLimit(1)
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
        MusicClockView { t in
            let shown: Double = dragging ?? t
            VStack(spacing: 6) {
                Slider(value: Binding(get: { min(shown, max(duration, 0.01)) },
                                      set: { dragging = $0 }),
                       in: 0...max(duration, 0.01)) { editing in
                    if !editing, let d = dragging { MusicPlayer.shared.seek(d); dragging = nil }
                }
                .tint(PodAddTheme.ink)
                HStack {
                    Text(MusicTime.text(shown)); Spacer()
                    Text("-" + MusicTime.text(max(0, duration - shown)))
                }
                .font(.caption.monospacedDigit()).foregroundStyle(PodAddTheme.ink2)
            }
        }
        .accessibilityLabel("播放进度")
    }
}

/// 678 快退15玻璃圆56 / 深圆播放80白图标 / 快进15
struct PodTransport: View {
    var m: PodMetrics
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        HStack(spacing: 34) {
            round678("gobackward.15", "后退 15 秒") { skip(-15) }
            Button { player.toggle() } label: {
                Group {
                    if player.loading { ProgressView().tint(.white) }
                    else {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 28)).foregroundStyle(.white)
                            .offset(x: player.playing ? 0 : 2)
                    }
                }
                .frame(width: 80, height: 80)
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
                .frame(width: 56, height: 56).podPlayerGlassCircle()
                .contentShape(Circle())
        }
        .accessibilityLabel(label)
    }

    private func skip(_ d: Double) {
        let now: Double = MusicClock.shared.elapsed
        player.seek(max(0, now + d))
    }
}

/// 678 底五项：倍速 · 定时 · 书签(收藏节目) · 投放 · 列表
struct PodPlayerOptions: View {
    var m: PodMetrics
    var show: PodcastShow
    var onQueue: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var store = PodcastStore.shared
    private let rates: [Float] = [0.8, 1.0, 1.25, 1.5, 2.0]
    private let sleeps: [Int] = [15, 30, 45, 60]

    var body: some View {
        HStack {
            Menu {
                ForEach(rates, id: \.self) { r in
                    Button { player.setBookRate(r) } label: {
                        if abs(player.bookRate - r) < 0.01 { Label(rateText(r), systemImage: "checkmark") }
                        else { Text(rateText(r)) }
                    }
                }
            } label: { item(text: rateText(player.bookRate), "倍速") }
            Spacer()
            Menu {
                Button("关闭") { player.setSleep(minutes: nil) }
                ForEach(sleeps, id: \.self) { s in
                    Button("\(s) 分钟") { player.setSleep(minutes: s) }
                }
                Button("本期结束时") { player.setSleep(minutes: nil, chapterEnd: true) }
            } label: {
                item(player.sleepAt == nil && !player.sleepChapterEnd ? "moon" : "moon.fill", sleepText)
            }
            Spacer()
            Button {
                store.toggleFav(show.id)
                PodToast.shared.show(show.isFav ? "已取消收藏" : "已收藏")
            } label: { item(show.isFav ? "bookmark.fill" : "bookmark", "书签") }
            .buttonStyle(.plain)
            Spacer()
            VStack(spacing: 2) {
                RoutePickerButton(tint: UIColor(PodAddTheme.ink)).frame(width: 26, height: 24)
                Text("投放").font(.caption).foregroundStyle(PodAddTheme.ink2)
            }
            Spacer()
            Button(action: onQueue) { item("list.bullet", "列表") }
            .buttonStyle(.plain)
        }
        .foregroundStyle(PodAddTheme.ink)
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
        String(format: "%.2g×", Double(r))
    }

    private var sleepText: String {
        if player.sleepChapterEnd { return "本期结束" }
        if let d = player.sleepAt {
            let mins: Int = max(1, Int(d.timeIntervalSinceNow / 60))
            return "\(mins) 分"
        }
        return "定时"
    }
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
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("节目简介").font(.title3.bold())
                    Text(text).font(.body).foregroundStyle(PodAddTheme.ink2)
                        .lineSpacing(4).textSelection(.enabled)
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(PodAddTheme.ink)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(26)
            .presentationBackground { PodAddBackground() }
            .environment(\.colorScheme, .light)
        }
    }
}

// MARK: - 678 播放列表贴底 70%：正在播放卡 + 接下来拖排序/左滑删除/清空确认

struct PodQueueSheet: View {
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
        .presentationDetents([.fraction(0.7), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(26)
        .presentationBackground(.regularMaterial)
        .environment(\.colorScheme, .light)
        .confirmationDialog("清空接下来 \(upcoming.count) 期？", isPresented: $askClear678,
                            titleVisibility: .visible) {
            Button("清空", role: .destructive) { player.clearUpcoming678() }
            Button("取消", role: .cancel) {}
        } message: { Text("正在播放的这一期不受影响。") }
    }

    private func jump678(_ t: MusicTrack) {
        if let i = player.queue.firstIndex(where: { $0.id == t.id }) { player.jump(to: i) }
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
