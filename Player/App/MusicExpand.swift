import SwiftUI
import Observation
import QuartzCore

// 1.23.252 第四阶段：播放器展开
// 音乐播放页不再用 sheet 弹出，改成根视图同一层的覆盖层（RootView 的 TabView 上面），从迷你条「长」出来：
// 迷你条封面是共享元素，飞到大封面位置；容器从迷你条的胶囊框和圆角插值到全屏。
// 进度 progress（0 = 迷你条，1 = 全屏）只放在这个小 @Observable 里，只有覆盖层的外壳读它，
// 播放页本身（NowPlayingView）不读，所以拖动时不会整页重排；播放状态只在 MusicPlayer，展开收起不碰它。
// 1.23.267 有声书也走这个覆盖层（原来是 MusicPresence.showBookPlayer 的 sheet）：外壳、手势、共享封面同一套，
// 里面换成有声书播放页（AudiobookNowPlayingView，按钮和布局照旧）；中途换成音乐 / 换回有声书只换里面的页面，不收起。
// 播客统一走奶油播客播放页（PodcastPlayerView）：迷你条点开 / 上拖和播客主页、详情单集进的是同一页
// （同电台的全屏入口，不进这个覆盖层），免得同一集从迷你条展开是深色有声书页、从播客页进是奶油页两个样子。

/// 1.23.266 歌词态左上小封面的尺寸与位置（播放页占位、测量、共享封面飞行终点共用一份）
enum LyricsMiniArt {
    /// 边长（原 56）
    static let size: CGFloat = 66
    /// 左边距 = 歌词行左边距（LyricsPane .padding(.horizontal, 28)）
    static let leading: CGFloat = 24
    /// 顶栏（NowPlayingChrome.top）下方到小封面顶（有声书文稿态用）
    static let top: CGFloat = 24
    /// 1.23.366 音乐歌词态小封面往上提，贴近把手（照用户图2位置；原 24）
    static let musicTop: CGFloat = 6
    /// 封面底到歌词列表顶
    static let below: CGFloat = 24
}

@MainActor @Observable
final class MusicExpand {
    static let shared = MusicExpand()

    /// 0 = 迷你条，1 = 全屏（拖过头时略大于 1，有橡皮筋）
    var progress: CGFloat = 0
    /// 覆盖层挂着（展开中 / 已展开 / 收起中）
    private(set) var presented = false
    /// 歌词态：换歌、收起再展开都保留
    var lyrics = false
    /// 1.23.267 有声书 / 播客的文稿态（封面缩到左上、下面文字稿 / 节目简介），换章、收起再展开都保留；和音乐的歌词态分开
    var bookText = false
    /// 1.23.267 有声书章节自己没封面时用书的封面（播放页报上来；单条缓存，只认当前这一章）
    private(set) var bookCover: (id: String, cover: String?) = ("", nil)
    /// 迷你条、迷你条封面、播放页上封面现在的位置（全局坐标）
    private(set) var barFrame: CGRect = .zero
    private(set) var miniCover: CGRect = .zero
    private(set) var coverTarget: CGRect = .zero

    @ObservationIgnored private var target: CGFloat = 0
    @ObservationIgnored private var velocity: CGFloat = 0
    @ObservationIgnored private var lastTick: CFTimeInterval = 0
    @ObservationIgnored private var link: CADisplayLink?
    private let proxy = ExpandLinkProxy()
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var dragFrom: CGFloat = 0
    /// 0 未定，1 横向（不管），2 竖向（拖展开 / 收起）
    @ObservationIgnored private var axis = 0
    /// 935 手势取消兜底：SwiftUI DragGesture 被系统打断（来电/切后台/
    /// 弹窗抢手势/视图被移除）时 onEnded 可能不来，dragging/axis 卡住、
    /// 进度停在半路、下一拖方向误判。记录上次位移与时刻：长时间无
    /// 变化由看门狗落定；被外部打断后本指剩余位移忽略（ignoreDrag935），
    /// 下一指位移从小重新开始时按不连续识别为新拖、自动恢复。
    @ObservationIgnored private var lastDragTranslation935: CGSize = .zero
    @ObservationIgnored private var ignoreDrag935 = false
    @ObservationIgnored private var dragWatch935: Task<Void, Never>?
    @ObservationIgnored private var dragGen935 = 0
    @ObservationIgnored private var dragWatchArmedAt935 = Date.distantPast

    var isOpen: Bool { presented }

    /// 935 全屏呈现仲裁：radioOpen/podcastOpen 是「想要打开」（desired），
    /// 真正呈现由 Radio/PodcastPlayerPresenter 内部态驱动并确认。
    /// 菜单 sheet 开着时自动切电台/播客，旧版直接置 true 被系统吞、
    /// 状态卡 true，之后点迷你条置 true 无变化、永远打不开。现在
    /// presenter 等菜单关了再呈现、被吞自动重试；重复点迷你条
    /// （openRadio/openPodcast 再调）递增 retryGen935 立刻再试。
    var retryGen935 = 0

    /// 1.23.279 电台在放时，迷你条点开 / 上拖打开的是电台播放页（RadioPlayerView，根视图上的全屏页），不是这个覆盖层
    var radioOpen = false
    @ObservationIgnored private var radioDrag = false

    private var currentIsRadio: Bool {
        guard let t = MusicPlayer.shared.current else { return false }
        return RadioStore.isRadio(t)
    }

    func openRadio() {
        MusicNav.cancelPending935()
        interruptDrag935()
        if presented { dismissNow() }
        podcastOpen = false   // 935 两全屏互斥，不叠呈现
        radioOpen = true
        retryGen935 += 1      // 935 已是 true 时也触发 presenter 重试
    }

    /// 播客在放时，迷你条点开 / 上拖打开的是奶油播客播放页（PodcastPlayerView，根视图上的全屏页），不是这个覆盖层
    var podcastOpen = false
    @ObservationIgnored private var podcastDrag = false

    /// 当前轨是能对上订阅单集的播客（对不上——节目已删 / 单集已下架——仍走覆盖层的有声书页，播放功能不丢）
    private var currentIsPodcast: Bool {
        PodcastStore.shared.episode(for: MusicPlayer.shared.current) != nil
    }

    func openPodcast() {
        MusicNav.cancelPending935()
        interruptDrag935()
        if presented { dismissNow() }
        radioOpen = false   // 935 两全屏互斥
        podcastOpen = true
        retryGen935 += 1
    }

    /// 935 外部呈现（影视全屏/分类面板）抢占时关掉电台/播客全屏意图，
    /// presenter 随之收起，不与新呈现叠抢被吞
    func closeFullscreen935() {
        radioOpen = false
        podcastOpen = false
    }

    static func isBook(_ t: MusicTrack) -> Bool {
        let k = MusicStore.shared.kind(of: t)
        return k == .audiobook || k == .podcast
    }

    // MARK: 位置上报（只在变化时写）

    func reportBar(_ r: CGRect) { if r != barFrame { barFrame = r } }
    func reportMiniCover(_ r: CGRect) { if r != miniCover { miniCover = r } }
    func reportCover(_ r: CGRect) { if r != coverTarget, r.width > 1 { coverTarget = r } }
    func reportBookCover(_ id: String, _ c: String?) { if bookCover.id != id || bookCover.cover != c { bookCover = (id, c) } }

    /// 覆盖层（飞行封面 / 背景）用的封面：有声书章节没封面时用播放页报上来的书封面
    func cover(for t: MusicTrack) -> String? {
        if let c = t.cover { return c }
        return bookCover.id == t.id ? bookCover.cover : nil
    }

    // MARK: 展开 / 收起

    func expand() {
        if currentIsRadio { openRadio(); return }
        if currentIsPodcast { openPodcast(); return }
        MusicNav.cancelPending935()   // 935 用户又展开播放页，待推入的「前往」作废
        interruptDrag935()
        closeFullscreen935()          // 935 音乐覆盖层与电台/播客全屏互斥，旧意图不清会迟到弹出
        presented = true
        animate(to: 1, velocity: 0)
    }

    func collapse() {
        guard presented else { return }
        interruptDrag935()
        animate(to: 0, velocity: 0)
    }

    /// 不要动画直接收掉
    func dismissNow() {
        stopLink()
        interruptDrag935()
        progress = 0; target = 0; velocity = 0
        presented = false
    }

    /// 935 外部动作打断拖动：清拖动态，本指剩余位移忽略到松手，
    /// 不与展开/收起动画抢进度；松手（dragEnded）清忽略标记。
    private func interruptDrag935() {
        if dragging || radioDrag || podcastDrag || axis != 0 { ignoreDrag935 = true }
        dragging = false; radioDrag = false; podcastDrag = false; axis = 0
        dragGen935 += 1
        dragWatch935?.cancel(); dragWatch935 = nil
    }

    /// 935 手势被取消（GestureState 复位但 onEnded 没来 / 切后台）：
    /// 按当前进度就近落定（同 dragEnded 无速度口径），状态全清，
    /// 不停在半路、不卡方向。电台/播客上拖取消则不开页。
    func dragCancelled935() {
        let wasDragging = dragging
        interruptDrag935()
        if wasDragging {
            animate(to: progress > 0.5 ? 1 : 0, velocity: 0)
        }
    }

    /// 935 GestureState 复位后延迟检查：正常松手 onEnded 先清状态，
    /// 这里无事；取消（onEnded 没来）才落定，不抢正常松手的甩动判定
    func dragCancelledIfStuck935() {
        if dragging || radioDrag || podcastDrag || axis != 0 { dragCancelled935() }
    }

    // MARK: 手指拖动（迷你条往上拖展开；播放页往下拖收起；动画途中按住可打断）

    private var travel: CGFloat { max(320, Device.windowSize.height * 0.72) }

    func dragChanged(_ translation: CGSize) {
        // 935 被打断的本指剩余位移忽略；位移突然回到小量（新一指从头
        // 开始，上一指的 onEnded 被系统吞了）识别为新拖、解除忽略，
        // 不让忽略标记把后续所有拖动都吞掉。
        if ignoreDrag935 {
            let last935 = max(abs(lastDragTranslation935.width), abs(lastDragTranslation935.height))
            let now935 = max(abs(translation.width), abs(translation.height))
            if now935 < 24, last935 > 48 {
                ignoreDrag935 = false
            } else {
                lastDragTranslation935 = translation
                return
            }
        }
        lastDragTranslation935 = translation
        armDragWatch935()
        if axis == 0 {
            guard abs(translation.width) > 4 || abs(translation.height) > 4 else { return }
            axis = abs(translation.width) > abs(translation.height) ? 1 : 2
        }
        guard axis == 2 else { return }
        // 1.23.279 电台：不拖覆盖层，松手时往上拖够了就打开电台播放页
        if radioDrag { return }
        if !dragging && !presented && currentIsRadio {
            radioDrag = true
            return
        }
        // 播客同电台：不拖覆盖层，松手时往上拖够了就打开奶油播客播放页
        if podcastDrag { return }
        if !dragging && !presented && currentIsPodcast {
            podcastDrag = true
            return
        }
        if !dragging {
            dragging = true
            MusicNav.cancelPending935()   // 935 用户接手拖播放页，待推入的「前往」作废
            stopLink()
            presented = true
            dragFrom = progress
            velocity = 0
        }
        var p = dragFrom - translation.height / travel
        if p > 1 { p = 1 + (p - 1) * 0.15 }
        progress = max(0, p)
    }

    /// 935 拖动看门狗：位移 4 秒无变化且 onEnded 没来（手势被取消/
    /// 视图被移除），按取消落定。正常拖动每次位移都重新计时；
    /// 按住不动超过 4 秒也会就近落定，剩余位移忽略到松手。
    private func armDragWatch935() {
        // 935 节流：位移事件很密，0.5 秒内不重复建任务（落定时机差 <0.5 秒无碍）
        let now935 = Date()
        if dragWatch935 != nil, now935.timeIntervalSince(dragWatchArmedAt935) < 0.5 { return }
        dragWatchArmedAt935 = now935
        dragGen935 += 1
        let gen = dragGen935
        dragWatch935?.cancel()
        dragWatch935 = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, !Task.isCancelled, gen == self.dragGen935 else { return }
            if self.dragging || self.radioDrag || self.podcastDrag || self.axis != 0 {
                self.dragCancelled935()
            }
        }
    }

    func dragEnded(_ v: DragGesture.Value) {
        dragGen935 += 1
        dragWatch935?.cancel(); dragWatch935 = nil
        ignoreDrag935 = false   // 935 本指已松手，忽略标记清掉，下一拖照常
        lastDragTranslation935 = .zero
        // 935 defer 再清一次：dragEnded 内 openRadio/openPodcast 的
        // interruptDrag935 会因 axis 未复位又置忽略，不清会吞掉下一整拖
        defer { axis = 0; ignoreDrag935 = false; lastDragTranslation935 = .zero }
        if radioDrag {
            radioDrag = false
            if v.translation.height < -60 || v.predictedEndTranslation.height < -180 { openRadio() }
            return
        }
        if podcastDrag {
            podcastDrag = false
            if v.translation.height < -60 || v.predictedEndTranslation.height < -180 { openPodcast() }
            return
        }
        guard dragging else { return }
        dragging = false
        let vel = min(max(-v.velocity.height / travel, -8), 8)   // 每秒多少进度
        let open: Bool
        if vel > 1.1 { open = true }
        else if vel < -1.1 { open = false }
        else { open = dragFrom < 0.5 ? progress > 0.35 : progress > 0.65 }
        animate(to: open ? 1 : 0, velocity: vel)
    }

    // MARK: 弹簧（自己逐帧算，进度就是画面，随时可以接手）

    private func animate(to t: CGFloat, velocity v: CGFloat) {
        target = t
        velocity = v
        if UIAccessibility.isReduceMotionEnabled {
            stopLink(); progress = t
            if t == 0 { presented = false }
            return
        }
        guard link == nil else { return }
        lastTick = 0
        proxy.tick = { [weak self] l in
            MainActor.assumeIsolated { self?.step(l) }
        }
        let l = CADisplayLink(target: proxy, selector: #selector(ExpandLinkProxy.fire(_:)))
        // 1.23.252 补 不强制 120：给范围、不设 preferred，由系统按屏幕 / 电量 / 温度调度（ProMotion 上可到 120）
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: nil)
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    private func step(_ l: CADisplayLink) {
        let now = l.timestamp
        var dt = lastTick == 0 ? 1.0 / 60 : now - lastTick
        lastTick = now
        dt = min(max(dt, 1.0 / 240), 1.0 / 30)
        let omega: CGFloat = 2 * .pi / 0.42, zeta: CGFloat = 0.86
        var x = progress, v = velocity
        let n = 4
        let h = CGFloat(dt) / CGFloat(n)
        for _ in 0..<n {
            let a = -omega * omega * (x - target) - 2 * zeta * omega * v
            v += a * h
            x += v * h
        }
        velocity = v
        if abs(x - target) < 0.0015 && abs(v) < 0.02 {
            stopLink()
            progress = target
            if target == 0 { presented = false }
            return
        }
        progress = max(0, x)
    }
}

private final class ExpandLinkProxy: NSObject {
    var tick: (CADisplayLink) -> Void = { _ in }
    @objc func fire(_ l: CADisplayLink) { tick(l) }
}

// MARK: - 环境值：播放页在不在覆盖层里、封面这会儿是不是由覆盖层那张飞行封面代画

private struct NowPlayingInOverlayKey: EnvironmentKey { static let defaultValue = false }
private struct NowPlayingCoverHiddenKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var nowPlayingInOverlay: Bool {
        get { self[NowPlayingInOverlayKey.self] }
        set { self[NowPlayingInOverlayKey.self] = newValue }
    }
    var nowPlayingCoverHidden: Bool {
        get { self[NowPlayingCoverHiddenKey.self] }
        set { self[NowPlayingCoverHiddenKey.self] = newValue }
    }
}

// MARK: - 覆盖层

/// 935 根部全屏呈现仲裁（电台/播客共用）：desired（radioOpen/
/// podcastOpen）与实际呈现分开。菜单 sheet 开着、影视全屏占着或
/// 另一全屏意图在时先等，不抢呈现被系统吞；呈现后以内容 onAppear
/// 确认，1.2 秒没确认（被吞）自动关开重试；desired 期间持续驱动，
/// 菜单关掉后自动呈现，不再状态卡 true 点迷你条也不重试。
private struct RootFullscreen935<Cover: View>: ViewModifier {
    let desired935: Bool
    let retryGen935: Int
    let otherDesired935: Bool
    var name941: String = "播放页"   // 941 等待超时提示里点名哪个页
    let onUserDismiss935: () -> Void
    @State private var presented935 = false
    @State private var confirmed935 = false
    @State private var lastAttempt935 = Date.distantPast
    @ViewBuilder var cover935: () -> Cover

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: Binding(
                get: { presented935 },
                set: { v in
                    if !v {
                        presented935 = false
                        confirmed935 = false
                        onUserDismiss935()
                    }
                })) {
                cover935()
                    .onAppear { confirmed935 = true }
                    .onDisappear { confirmed935 = false }
            }
            .onChange(of: desired935) { _, v in
                if !v { presented935 = false; confirmed935 = false }
            }
            .task(id: "\(desired935)-\(retryGen935)") { await drive935() }
    }

    @MainActor private var canPresent935: Bool {
        !MenuGate.isOpen && !otherDesired935 && PlaybackRouter.shared.request == nil
    }

    /// 941 当前挡住呈现的原因（明说用）：菜单/另一全屏意图/影视全屏
    @MainActor private var blocker941: String? {
        if MenuGate.isOpen { return "菜单还开着" }
        if otherDesired935 { return "另一个播放页正在打开" }
        if PlaybackRouter.shared.request != nil { return "影视播放页还开着" }
        return nil
    }

    @MainActor private func drive935() async {
        guard desired935 else { return }
        lastAttempt935 = .distantPast   // 935 新意图/点迷你条重试：立刻试，不等上一轮计时
        // 941 等待超阈值明说不静默卡：被挡满 6 秒提示一次原因（挡因
        // 变了再提示），呈现被吞重试满 4 次提示一次；期间照常自恢复
        // （挡因消失自动呈现、被吞自动关开重试），不放弃意图。
        let waitStart941 = Date()
        var notifiedBlocker941: String? = nil
        var swallowRetries941 = 0
        var notifiedSwallow941 = false
        while desired935, !confirmed935, !Task.isCancelled {
            if canPresent935 {
                if !presented935 {
                    presented935 = true
                    lastAttempt935 = Date()
                } else if Date().timeIntervalSince(lastAttempt935) > 1.2 {
                    // 935 已置呈现但内容没出现 = 被系统吞：关开重试
                    swallowRetries941 += 1
                    if swallowRetries941 >= 4, !notifiedSwallow941 {
                        notifiedSwallow941 = true
                        MusicToast851.shared.show("\(name941)打开被系统拦截，正在重试；也可以再点一次迷你条", seconds: 4)
                    }
                    presented935 = false
                    try? await Task.sleep(nanoseconds: 180_000_000)
                    if desired935, !confirmed935, canPresent935 {
                        presented935 = true
                        lastAttempt935 = Date()
                    }
                }
            } else if Date().timeIntervalSince(waitStart941) > 6,
                      let blocker941, blocker941 != notifiedBlocker941 {
                notifiedBlocker941 = blocker941
                MusicToast851.shared.show("\(name941)等\(blocker941)，关掉后自动打开", seconds: 4)
            }
            try? await Task.sleep(nanoseconds: 550_000_000)
        }
    }
}

/// 1.23.279 电台播放页的全屏入口（迷你条点开 / 上拖电台时）：挂在根视图背景里的透明层上
struct RadioPlayerPresenter: View {
    private let ex = MusicExpand.shared
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .modifier(RootFullscreen935(desired935: ex.radioOpen,
                                        retryGen935: ex.retryGen935,
                                        otherDesired935: ex.podcastOpen, name941: "电台播放页",
                                        onUserDismiss935: { MusicExpand.shared.radioOpen = false }) {
                RadioPlayerView()
            })
            // 935 开着时队列换成了非电台（混合队列自动下一首等）：收掉
            // 本页，同播客口径，不停在电台页放音乐（原只有播客有此路）
            .onChange(of: player.current?.id) { _, _ in
                if ex.radioOpen, let t = player.current, !RadioStore.isRadio(t) {
                    ex.radioOpen = false
                }
            }
    }
}

/// 播客播放页的全屏入口（迷你条点开 / 上拖播客时）：和播客主页、详情单集打开的是同一个
/// PodcastPlayerView，关闭（chevron / 下滑）、队列、倍速、定时、收藏、分享都照旧；
/// 挂在根视图背景里的透明层上，同 RadioPlayerPresenter
struct PodcastPlayerPresenter: View {
    private let ex = MusicExpand.shared
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .modifier(RootFullscreen935(desired935: ex.podcastOpen,
                                        retryGen935: ex.retryGen935,
                                        otherDesired935: ex.radioOpen, name941: "播客播放页",
                                        onUserDismiss935: { MusicExpand.shared.podcastOpen = false }) {
                PodcastPlayerView()
            })
            // 开着时队列换成了音乐 / 有声书 / 电台（混合队列自动下一首等）：收掉本页，
            // 回迷你条点开就是对应播放页，不停在「现在没有在放播客」空页
            .onChange(of: player.current?.id) { _, _ in
                if ex.podcastOpen, let t = player.current, !PodcastStore.isPodcast(t) {
                    ex.podcastOpen = false
                }
            }
    }
}

/// 放在 RootView 的 TabView 上面（.overlay），收起时什么都不画，不挡任何点击
struct MusicExpandHost: View {
    private let ex = MusicExpand.shared
    @Environment(\.scenePhase) private var scenePhase935
    static var windowInsets: UIEdgeInsets {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets ?? .zero
    }
    var body: some View {
        Group {
        if ex.presented {
            GeometryReader { outer in
                // 覆盖层可能整个落在安全区里（量出来是 0），所以和窗口的安全区取大的
                let w = Self.windowInsets
                let i = outer.safeAreaInsets
                MusicExpandStage(insets: EdgeInsets(top: max(i.top, w.top), leading: 0,
                                                    bottom: max(i.bottom, w.bottom), trailing: 0))
                    .ignoresSafeArea()
            }
        }
        }
        // 935 切后台/来电打断拖动：手势取消不回调 onEnded 时就近落定，
        // 回前台不停在半展开、方向不卡
        .onChange(of: scenePhase935) { _, v in
            if v != .active { ex.dragCancelledIfStuck935() }
        }
    }
}

private struct MusicExpandStage: View {
    var insets: EdgeInsets
    @Environment(\.horizontalSizeClass) private var hSize1022
    private let ex = MusicExpand.shared
    /// 935 拖动 GestureState 兜底：手势被取消时系统自动复位，
    /// onEnded 却可能不来；复位后延迟检查仍卡着才按取消落定
    @GestureState private var stageDrag935 = false
    @State private var cancelCheck935: Task<Void, Never>?
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var presence = MusicPresence.shared

    var body: some View {
        GeometryReader { g in
            let size = g.size
            let origin = g.frame(in: .global).origin
            let p = ex.progress
            let cp = min(max(p, 0), 1)
            let full = CGRect(origin: .zero, size: size)
            let bar = barRect(size: size, origin: origin)
            // 731 关闭缩方盒修复：缩放目标只绑迷你条方形封面，不绑整条（整条又宽又矮会把整页压成宽盒）
            let box = Self.lerp(miniCoverRect(origin: origin, bar: bar), full, cp)
            // 1.23.363 圆角连续收到 0（原 p>=0.999 时 48→0 跳变闪一下）
            let radius: CGFloat = cp < 0.85 ? 8 + (44 - 8) * (cp / 0.85)   // 731 起点=迷你封面圆角8
                                            : 44 * (1 - (cp - 0.85) / 0.15)
            let shape = BoxShape(rect: box, radius: radius)
            // 1.23.363 内容晚淡入：框还没长满时不露被裁掉的标题/控件（原 0.3 起淡入，中途标题被框边切掉）
            let contentAlpha = Self.smooth((cp - 0.5) / 0.45)
            let settled = p >= 0.98
            ZStack(alignment: .topLeading) {
                // 接手势的底：只在容器框内（mask 不影响点击，所以单独画一层）
                shape.fill(Color.black.opacity(0.001))
                let book = player.current.map { MusicExpand.isBook($0) } ?? false
                NowPlayingBackdrop(track: player.current, cover: player.current.flatMap { ex.cover(for: $0) }, book: book)
                    .frame(width: size.width, height: size.height)
                    // 1.23.363 与迷你条同段交叉淡入淡出（迷你条 progress<0.12 淡出），收起落点不跳变/不双影
                    .opacity(Self.smooth(cp / 0.12))
                    .allowsHitTesting(false)
                // 1.23.267 有声书：同一个外壳里放有声书播放页（原来是 sheet）；播客已改走奶油页全屏入口，
                // 这里 book 仍含对不上单集的播客轨，兜底用有声书页（功能不丢）
                Group {
                    if book { AudiobookNowPlayingView() } else { NowPlayingView() }
                }
                    .padding(.top, insets.top)
                    .padding(.bottom, insets.bottom)
                    .frame(width: size.width, height: size.height)
                    .environment(\.nowPlayingInOverlay, true)
                    .environment(\.nowPlayingCoverHidden, p < 0.999)
                    .modifier(MusicDeleteHost())   // 和原来 sheet 里一样：播放页挂着时由它弹删除 / 编辑
                    .modifier(MusicEditHost())
                    .opacity(contentAlpha)
                    .allowsHitTesting(settled)
            }
            .frame(width: size.width, height: size.height)
            .mask { shape.fill(Color.black) }
            // 1.23.363 遮罩在 mask 外：展开/收起途中压暗底层页面，不透出原页面与播放卡重叠残影
            .background { Color.black.opacity(0.45 * Self.smooth(cp / 0.6)).allowsHitTesting(false) }
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    flyingCover(cp: cp, origin: origin, bar: bar, size: size)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)   // 飞行封面 + 幽灵迷你条是过渡装饰，VoiceOver 不重复读
            }
            // 展开 / 收起途中按住容器可以打断接着拖；停稳后交给播放页自己的手势
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                        .updating($stageDrag935) { _, state, _ in state = true }
                        .onChanged { ex.dragChanged($0.translation) }
                        .onEnded { ex.dragEnded($0) },
                     including: settled ? .subviews : .all)
            .onChange(of: stageDrag935) { _, v in
                cancelCheck935?.cancel(); cancelCheck935 = nil
                if !v {
                    cancelCheck935 = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 80_000_000)
                        guard !Task.isCancelled else { return }
                        ex.dragCancelledIfStuck935()
                    }
                }
            }
        }
        .onChange(of: presence.active) { _, v in if !v { ex.collapse() } }
        // 1.23.279 覆盖层不给电台用：展开着时换成了电台，就收掉换电台播放页
        // 播客同理：展开着时换成了播客，就收掉换奶油播客播放页
        .onChange(of: player.current?.id) { _, _ in
            if let t = player.current, RadioStore.isRadio(t) { ex.openRadio() }
            else if PodcastStore.shared.episode(for: player.current) != nil { ex.openPodcast() }
        }
        .onAppear {
            if let t = player.current, RadioStore.isRadio(t) { ex.openRadio() }
            else if PodcastStore.shared.episode(for: player.current) != nil { ex.openPodcast() }
        }
    }

    /// 迷你条在覆盖层里的位置；拿不到（或附件位坐标不在同一个窗口坐标系）时按标签栏上方估一个
    private func barRect(size: CGSize, origin: CGPoint) -> CGRect {
        let r = ex.barFrame.offsetBy(dx: -origin.x, dy: -origin.y)
        if Self.barValid(r, size: size) { return r }
        return Self.fallbackBar(size: size, bottomInset: insets.bottom)
    }

    static func barValid(_ r: CGRect, size: CGSize) -> Bool {
        r.width > 40 && r.height > 20 && r.minY > size.height * 0.5 && r.maxY <= size.height + 2 && r.minX >= -2 && r.maxX <= size.width + 2
    }

    static func fallbackBar(size: CGSize, bottomInset: CGFloat) -> CGRect {
        CGRect(x: 16, y: size.height - bottomInset - 49 - 8 - 48, width: size.width - 32, height: 48)
    }

    private func miniCoverRect(origin: CGPoint, bar: CGRect) -> CGRect {
        let raw = ex.barFrame.offsetBy(dx: -origin.x, dy: -origin.y)
        var c = ex.miniCover.offsetBy(dx: -origin.x, dy: -origin.y)
        if ex.miniCover.width < 1 {
            c = CGRect(x: bar.minX + 10, y: bar.midY - 16, width: 32, height: 32)
        } else if raw != bar {
            // 迷你条坐标不可信：按封面在条里的相对位置挪到估算的条上
            c = c.offsetBy(dx: bar.minX - raw.minX, dy: bar.minY - raw.minY)
        }
        return c
    }

    /// 共享元素：迷你条小封面 → 播放页大封面（歌词态是左上小封面）；到 1 时交还给播放页自己的封面
    @ViewBuilder private func flyingCover(cp: CGFloat, origin: CGPoint, bar: CGRect, size: CGSize) -> some View {
        if let t = player.current, ex.progress < 0.999 {
            let radio = RadioStore.isRadio(t)
            let book = MusicExpand.isBook(t)
            // 1019/1020 有声书浅色版：非文稿态落方封面（手机/iPad竖/横居中，边长按一屏预算），
            // 文稿态飞行封面淡出；iPad横屏分栏左封面常显，不淡出飞向左封面。
            // 闸门与版式一致：isPad+regular才走iPad版（原按宽>=700猜，分屏regular窄窗会飞错落点）；
            // 窄regular宽<760版式回退上下，飞行同步不走分栏
            let padRegular1022 = Device.isPad && hSize1022 == .regular
            let padLand1020 = book && padRegular1022 && size.width > size.height && size.width >= 760
            let small = book ? (ex.bookText && !padLand1020 && !(ex.coverTarget.height > 1 && ex.coverTarget.height < ex.coverTarget.width)) : ex.lyrics
            let from = miniCoverRect(origin: origin, bar: bar)
            // 719 手机竖屏音乐直接判定大海报（同 morphCover phone654），不靠 coverTarget 尺寸猜：
            // 落点上报可能还是旧方卡尺寸，猜错时飞行封面整段带玻璃框+高光边（用户视频）
            let phoneBig719 = NowPlayingChrome.bigPoster654(width: size.width, height: size.height,
                                                            isRadio: radio, isBook: book)
            // 1060 iPad 竖屏大海报飞行同口径：regular 竖向非电台非有声书非 MV，落点方图贴顶、
            // 全程无玻璃框/高光边、五段渐隐+⑤压暗同落定 morphCover（1061 避脸模糊已去）；横屏/分屏/手机不变
            let padBig1060 = Device.isPad && hSize1022 == .regular && size.width >= 700 && size.width <= size.height
                && !radio && !book && !t.isMV914
            let phone1067 = phoneBig719 && !t.isMV914   // 1067 手机音乐封面348居中，MV不动
            // 1078 iPad 横屏宽窗（同 splitWide 口径）封面去玻璃框，只留圆角+影，飞行同步
            let padWide1078 = padRegular1022 && !book && !radio && !t.isMV914
                && size.width >= 900 && size.width > size.height
            let to: CGRect = {
                if phone1067 {
                    if small { return CGRect(x: LyricsMiniArt.leading, y: insets.top + LyricsMiniArt.musicTop,
                                             width: LyricsMiniArt.size, height: LyricsMiniArt.size) }
                    let side = min(348, size.width * 348 / 440)
                    return CGRect(x: (size.width - side) / 2, y: insets.top + (size.width - side) / 2,
                                  width: side, height: side)
                }
                if phoneBig719 || padBig1060 { return CGRect(x: 0, y: 0, width: size.width, height: size.width) }   // 749/1060 飞行落点屏顶 y=0 正方形
                if ex.coverTarget.width > 1 { return ex.coverTarget.offsetBy(dx: -origin.x, dy: -origin.y) }
                // 889 飞行落点兜底（coverTarget 未上报时）与播放页 singleCover889 同口径按可用高压缩，
                // 横屏半屏不再落到旧 451 大卡再跳回 340；有声书分支不动，手机大海报已在上面分支返回。
                let budget889 = max(160, size.height - insets.top - insets.bottom - 436)
                // 1019 有声书兜底落点同浅色版左置方封面（coverTarget未上报时估算）
                let cs = min(NowPlayingChrome.cover(size.width), budget889, max(160, size.width - 48))
                if small {
                    return book ? CGRect(x: (size.width - 58) / 2, y: insets.top + 92, width: 58, height: 58)
                        : CGRect(x: LyricsMiniArt.leading, y: insets.top + NowPlayingChrome.top + LyricsMiniArt.musicTop,
                                 width: LyricsMiniArt.size, height: LyricsMiniArt.size)
                }
                if book {
                    if padRegular1022 {
                        if size.width > size.height && size.width >= 760 {
                            // 1020 横屏兜底：文稿分栏左封面居中于左半，初始态660组内封面；
                            // 边长同一屏预算（左半固定高451/初始固定高546）
                            if ex.bookText {
                                let side = min(270, max(176, size.height - insets.top - insets.bottom - 451))
                                return CGRect(x: (size.width / 2 - side) / 2, y: insets.top + 58,
                                              width: side, height: side)
                            }
                            let side = min(320, max(200, size.height - insets.top - insets.bottom - 546))
                            return CGRect(x: (size.width - min(660, size.width - 96)) / 2,
                                          y: insets.top + 108, width: side, height: side)
                        }
                        // 竖屏/窄regular回退上下：封面预算同padPortrait1019（固定高662）
                        let side: CGFloat = min(480, size.width - 266,
                                                max(240, size.height - insets.top - insets.bottom - 662))
                        return CGRect(x: 48, y: insets.top + 116, width: side, height: side)
                    }
                    // 手机封面预算同coverRow1018（固定高656，下限172）
                    let side = min(size.width * 0.58, 340,
                                   max(172, size.height - insets.top - insets.bottom - 656))
                    return CGRect(x: 32, y: insets.top + 116, width: side, height: side)
                }
                return CGRect(x: (size.width - cs) / 2, y: insets.top + 120, width: cs, height: cs)
            }()
            let r = Self.lerp(from, to, radio ? 0 : cp)
            // 654 音乐大封面区落点圆角0、76%后渐隐；1019有声书方封面圆角4/6、无渐隐
            let big653 = phoneBig719 || padBig1060 || (!book && NowPlayingChrome.bigPosterZone654(to))   // 1060 无玻璃框/圆角0
            let corner: CGFloat = book
                ? 6 + ((padRegular1022 ? 6 : 4) - 6) * cp
                : 6 + ((phone1067 ? (small ? 12 : 18) : (big653 ? 0 : (small ? 8 : NowPlayingChrome.corner))) - 6) * cp   // 1067 落定圆角18
            ZStack(alignment: .topLeading) {
                // 795 High5：794 后落定层已删 blur26 溢出（接缝由无缝背景
                // ①③承担），飞行封面同步删 blur26 层；mask 改与落定 morphCover
                // 同五段剖面（0.72 全显→0.82/0.90/0.96 渐隐→1 透明），
                // 落定瞬间下沿剖面不跳变。749 几何 (0,0,W,W) 不动。
            // 1061 飞行封面同落定 morphCover 去掉避脸模糊，只清晰底，
            // 落定剖面只靠外层五段渐隐 mask，不再变糊。
            CoverBlurB1037(cover: ex.cover(for: t),
                           size: CGSize(width: r.width,
                                        height: (phoneBig719 || padBig1060 || book) ? r.height : (big653 ? r.width : r.height)),
                           blurActive: false,
                           faceActive: false,
                           motionTrack: book ? nil : t)   // 1064 飞行同落定动态封面，落定不跳图
                .frame(width: r.width, height: (phoneBig719 || padBig1060 || book) ? r.height : (big653 ? r.width : r.height))   // 1019 有声书方封面用实高   // 749/1060 飞行封面落点正方形
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                .mask {
                    LinearGradient(stops: (phoneBig719 && !phone1067) || padBig1060
                                   ? [.init(color: .white, location: 0),
                                      .init(color: .white, location: 0.72),   // 795 五段同 morphCover 落定剖面
                                      .init(color: .white.opacity(0.8), location: 0.82),
                                      .init(color: .white.opacity(0.45), location: 0.90),
                                      .init(color: .white.opacity(0.15), location: 0.96),
                                      .init(color: .clear, location: 1)]
                                   : big653
                                   ? [.init(color: .white, location: 0),
                                      .init(color: .white, location: 0.76),
                                      .init(color: .white.opacity(0.75), location: 0.86),
                                      .init(color: .white.opacity(0.35), location: 0.94),
                                      .init(color: .clear, location: 1)]
                                   : [.init(color: .white, location: 0),
                                      .init(color: .white, location: 1),
                                      .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .background {
                    // 1.23.382 飞行途中也带略大一圈的清玻璃框，落定与播放页大封面玻璃框衔接不跳
                    // 1019 有声书浅色版封面无玻璃框；1078 iPad 横屏同去框
                    if !big653 && !book && !padWide1078 {
                        RoundedRectangle(cornerRadius: corner + 8, style: .continuous)
                            .fill(Color.white.opacity(0.07 * Double(cp)))
                            .frame(width: r.width + 16 * cp, height: r.height + 16 * cp)
                    }
                }
                .overlay {
                    if !big653 && !book && !padWide1078 {   // 1078 iPad 横屏去玻璃框描边
                        RoundedRectangle(cornerRadius: corner + 8, style: .continuous)
                            .stroke(Color.white.opacity(0.55 * Double(cp)), lineWidth: 1.2)
                            .frame(width: r.width + 16 * cp, height: r.height + 16 * cp)
                    }
                }
                .shadow(color: .black.opacity(phone1067 ? 0.35 * Double(cp) : (big653 ? 0 : (book ? 0.2 : 0.25) * Double(cp))), radius: phone1067 ? 18 * cp : (big653 ? 0 : (book ? 14 : 18) * cp), y: phone1067 ? 8 * cp : (big653 ? 0 : 8 * cp))   // 1067 飞行带影同落定   // 719 大海报过渡全程无影无边；1019有声书落定阴影黑20%r14y8
                .position(x: r.midX, y: (phoneBig719 || padBig1060 || book) ? r.midY : (big653 ? r.minY + r.width / 2 : r.midY))
                // 795 High5：⑤ 歌词区压暗随飞行进度 cp 淡入（数值/位置同
                // morphCover ⑤：r*0.9 透明→r*1.6 黑0.28→底黑0.35，r=W/H），
                // cp=1 与落定 ⑤ 重合交接，展开途中下半不再突然变暗。
                if phoneBig719 || padBig1060 {   // 1060 ⑤ 压暗随飞行淡入同落定
                    let r795 = size.width / max(size.height, 1)
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .clear, location: r795 * 0.9),
                        .init(color: .black.opacity(0.28), location: min(1, r795 * 1.6)),
                        .init(color: .black.opacity(0.35), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                    .frame(width: size.width, height: size.height)
                    .position(x: size.width / 2, y: size.height / 2)
                    .opacity(Double(cp))
                    .allowsHitTesting(false)
                }
            }
            .opacity(radio ? Double(max(0, 1 - cp * 3)) : (book && small ? Double(max(0, 1 - cp)) : 1))   // 文稿态飞行封面淡出
        }
    }

    static func lerp(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX) * t,
               y: a.minY + (b.minY - a.minY) * t,
               width: a.width + (b.width - a.width) * t,
               height: a.height + (b.height - a.height) * t)
    }

    static func smooth(_ x: CGFloat) -> Double {
        let t = Double(min(max(x, 0), 1))
        return t * t * (3 - 2 * t)
    }
}

/// 容器形状：在给定框里的圆角矩形
private struct BoxShape: Shape {
    var rect: CGRect
    var radius: CGFloat
    func path(in _: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: max(0, min(radius, min(rect.width, rect.height) / 2)), style: .continuous)
    }
}

// MARK: - 播放页背景（独立图层，音乐叠电影级动画）

/// 1.23.447 音乐/电台播放页背景 = 中性深海军蓝（MusicNavyBackdrop），封面/台标本体保留；
/// 有声书/播客兜底（book）保留原封面色渐变设计，不在本次范围
struct NowPlayingBackdrop: View {
    let track: MusicTrack?
    var cover: String? = nil
    var book = false
    /// 1.23.369 书模式封面主色（仅有声书/播客兜底页用，音乐/电台不再取色）
    @State private var palette: AlbumPalette?
    @State private var lookKey = ""

    var body: some View {
        let isRadio = track.map(RadioStore.isRadio) ?? false
        let coverKey: String = cover ?? track?.cover ?? ""
        return ZStack {
            if book && !isRadio {
                // 1.23.495 用户指令有声书播放界面不可以改动：恢复 449-450 原海报背景
                // （石墨底+scale1.18+blur40+saturation1.05+取色光影+黑遮罩55/65/75+石墨斜光+颗粒），
                // 不跟 492-494 新参数；音乐/电台播放页与有声书首页详情作者页保持新背景
                BackgroundCrossfade(key: coverKey, style: .legacy449)
            } else if isRadio {
                // 电台播放页保留原背景（台标生成图不在引擎来源内）
                BackgroundCrossfade(key: coverKey)
            } else {
                // 746 音乐播放页背景由 NowPlayingView 的 ArtworkPalette 双色渐变画
                // （铺满大封面保留）；这里只留底色托展开过渡
                Color(white: 0.16)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { MusicArtworkQueueWatch.shared.start() }
        .task(id: book && !isRadio ? coverKey : "") { await loadBookPalette(coverKey) }
    }

    /// 1.23.369 书模式取色（缓存优先，没有就后台算主色进 AlbumPaletteStore，同 AudiobookTint）
    private func loadBookPalette(_ k: String) async {
        guard book, !k.isEmpty, lookKey != k else { return }
        var p: AlbumPalette? = AlbumPaletteStore.cached(k)
        if p == nil {
            await AlbumPaletteStore.ready()
            p = AlbumPaletteStore.cached(k)
        }
        if p == nil, let img = await ArtworkManager.shared.image(k, .thumb), let cg = img.cgImage {
            p = await Task.detached(priority: .utility) { () -> AlbumPalette? in
                AlbumLook.dominant(cg)
            }.value
            if let p { AlbumPaletteStore.put(p, k) }
        }
        if Task.isCancelled { return }
        withAnimation(.easeInOut(duration: 0.45)) { palette = p; lookKey = k }
    }

}
