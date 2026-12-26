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

    var isOpen: Bool { presented }

    /// 1.23.279 电台在放时，迷你条点开 / 上拖打开的是电台播放页（RadioPlayerView，根视图上的全屏页），不是这个覆盖层
    var radioOpen = false
    @ObservationIgnored private var radioDrag = false

    private var currentIsRadio: Bool {
        guard let t = MusicPlayer.shared.current else { return false }
        return RadioStore.isRadio(t)
    }

    func openRadio() {
        if presented { dismissNow() }
        if !radioOpen { radioOpen = true }
    }

    /// 播客在放时，迷你条点开 / 上拖打开的是奶油播客播放页（PodcastPlayerView，根视图上的全屏页），不是这个覆盖层
    var podcastOpen = false
    @ObservationIgnored private var podcastDrag = false

    /// 当前轨是能对上订阅单集的播客（对不上——节目已删 / 单集已下架——仍走覆盖层的有声书页，播放功能不丢）
    private var currentIsPodcast: Bool {
        PodcastStore.shared.episode(for: MusicPlayer.shared.current) != nil
    }

    func openPodcast() {
        if presented { dismissNow() }
        if !podcastOpen { podcastOpen = true }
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
        presented = true
        animate(to: 1, velocity: 0)
    }

    func collapse() {
        guard presented else { return }
        animate(to: 0, velocity: 0)
    }

    /// 不要动画直接收掉
    func dismissNow() {
        stopLink()
        dragging = false; axis = 0
        progress = 0; target = 0; velocity = 0
        presented = false
    }

    // MARK: 手指拖动（迷你条往上拖展开；播放页往下拖收起；动画途中按住可打断）

    private var travel: CGFloat { max(320, Device.windowSize.height * 0.72) }

    func dragChanged(_ translation: CGSize) {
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
            stopLink()
            presented = true
            dragFrom = progress
            velocity = 0
        }
        var p = dragFrom - translation.height / travel
        if p > 1 { p = 1 + (p - 1) * 0.15 }
        progress = max(0, p)
    }

    func dragEnded(_ v: DragGesture.Value) {
        defer { axis = 0 }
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

/// 1.23.279 电台播放页的全屏入口（迷你条点开 / 上拖电台时）：挂在根视图背景里的透明层上
struct RadioPlayerPresenter: View {
    private let ex = MusicExpand.shared

    var body: some View {
        let open: Bool = ex.radioOpen
        let binding: Binding<Bool> = Binding<Bool>(
            get: { open },
            set: { (v: Bool) in if MusicExpand.shared.radioOpen != v { MusicExpand.shared.radioOpen = v } })
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .fullScreenCover(isPresented: binding) { RadioPlayerView() }
    }
}

/// 播客播放页的全屏入口（迷你条点开 / 上拖播客时）：和播客主页、详情单集打开的是同一个
/// PodcastPlayerView，关闭（chevron / 下滑）、队列、倍速、定时、收藏、分享都照旧；
/// 挂在根视图背景里的透明层上，同 RadioPlayerPresenter
struct PodcastPlayerPresenter: View {
    private let ex = MusicExpand.shared
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        let open: Bool = ex.podcastOpen
        let binding: Binding<Bool> = Binding<Bool>(
            get: { open },
            set: { (v: Bool) in if MusicExpand.shared.podcastOpen != v { MusicExpand.shared.podcastOpen = v } })
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .fullScreenCover(isPresented: binding) { PodcastPlayerView() }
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
    static var windowInsets: UIEdgeInsets {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets ?? .zero
    }
    var body: some View {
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
}

private struct MusicExpandStage: View {
    var insets: EdgeInsets
    private let ex = MusicExpand.shared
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
                        .onChanged { ex.dragChanged($0.translation) }
                        .onEnded { ex.dragEnded($0) },
                     including: settled ? .subviews : .all)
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
            // 666 有声书整页新布局：文字稿态海报不缩（同音乐歌词态 654），落点为 390 大封面区
            let small = book ? (ex.bookText && !(ex.coverTarget.height > 1 && ex.coverTarget.height < ex.coverTarget.width)) : ex.lyrics
            let from = miniCoverRect(origin: origin, bar: bar)
            // 719 手机竖屏音乐直接判定大海报（同 morphCover phone654），不靠 coverTarget 尺寸猜：
            // 落点上报可能还是旧方卡尺寸，猜错时飞行封面整段带玻璃框+高光边（用户视频）
            let phoneBig719 = NowPlayingChrome.bigPoster654(width: size.width, height: size.height,
                                                            isRadio: radio, isBook: book)
            let to: CGRect = {
                if phoneBig719 { return CGRect(x: 0, y: 0, width: size.width, height: size.width) }   // 749 飞行落点屏顶 y=0 正方形，状态栏压封面上、顶部无模糊
                if ex.coverTarget.width > 1 { return ex.coverTarget.offsetBy(dx: -origin.x, dy: -origin.y) }
                // 889 飞行落点兜底（coverTarget 未上报时）与播放页 singleCover889 同口径按可用高压缩，
                // 横屏半屏不再落到旧 451 大卡再跳回 340；有声书分支不动，手机大海报已在上面分支返回。
                let budget889 = max(160, size.height - insets.top - insets.bottom - 436)
                let cs = book ? min(size.width, 640)
                    : min(NowPlayingChrome.cover(size.width), budget889, max(160, size.width - 48))
                if small {
                    return CGRect(x: LyricsMiniArt.leading, y: insets.top + (book ? 44 + LyricsMiniArt.top : NowPlayingChrome.top + LyricsMiniArt.musicTop),
                                  width: LyricsMiniArt.size, height: LyricsMiniArt.size)
                }
                return book ? CGRect(x: (size.width - cs) / 2, y: 0, width: cs, height: 390)
                            : CGRect(x: (size.width - cs) / 2, y: insets.top + 120, width: cs, height: cs)
            }()
            let r = Self.lerp(from, to, radio ? 0 : cp)
            // 654/666 大封面区高 390：落点圆角 0、无玻璃框、76% 后渐隐，飞行与落定衔接（音乐+有声书）
            let big653 = phoneBig719 || NowPlayingChrome.bigPosterZone654(to)
            let corner: CGFloat = 6 + ((big653 ? 0 : (small ? 8 : (book ? 6 : NowPlayingChrome.corner))) - 6) * cp
            ZStack(alignment: .topLeading) {
                // 795 High5：794 后落定层已删 blur26 溢出（接缝由无缝背景
                // ①③承担），飞行封面同步删 blur26 层；mask 改与落定 morphCover
                // 同五段剖面（0.72 全显→0.82/0.90/0.96 渐隐→1 透明），
                // 落定瞬间下沿剖面不跳变。749 几何 (0,0,W,W) 不动。
            MusicCoverFill(cover: ex.cover(for: t))
                .frame(width: r.width, height: phoneBig719 ? r.height : (big653 ? r.width : r.height))   // 749 手机飞行封面落点正方形
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                .mask {
                    LinearGradient(stops: phoneBig719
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
                    if !book && !big653 {
                        RoundedRectangle(cornerRadius: corner + 8, style: .continuous)
                            .fill(Color.white.opacity(0.07 * Double(cp)))
                            .frame(width: r.width + 16 * cp, height: r.height + 16 * cp)
                    }
                }
                .overlay {
                    // 1.23.358 展开途中封面也带清玻璃高光边，落定与播放页大封面衔接不跳
                    if !book && !big653 {
                        RoundedRectangle(cornerRadius: corner + 8, style: .continuous)
                            .stroke(Color.white.opacity(0.55 * Double(cp)), lineWidth: 1.2)
                            .frame(width: r.width + 16 * cp, height: r.height + 16 * cp)
                    }
                }
                .shadow(color: .black.opacity(big653 ? 0 : 0.25 * Double(cp)), radius: big653 ? 0 : 18 * cp, y: big653 ? 0 : 8 * cp)   // 719 大海报过渡全程无影无边
                .position(x: r.midX, y: phoneBig719 ? r.midY : (big653 ? r.minY + r.width / 2 : r.midY))
                // 795 High5：⑤ 歌词区压暗随飞行进度 cp 淡入（数值/位置同
                // morphCover ⑤：r*0.9 透明→r*1.6 黑0.28→底黑0.35，r=W/H），
                // cp=1 与落定 ⑤ 重合交接，展开途中下半不再突然变暗。
                if phoneBig719 {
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
            .opacity(radio ? Double(max(0, 1 - cp * 3)) : 1)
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
        let pal: AlbumPalette? = coverKey.isEmpty ? nil
            : ((lookKey == coverKey ? palette : nil) ?? AlbumPaletteStore.cached(coverKey))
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

    /// 1.23.369 封面色渐变：主色压灰压暗上亮下深 + 同色光晕（仅书模式）
    @ViewBuilder
    private func bookColorLayers(pal: AlbumPalette?) -> some View {
        let c: Color = pal.map { AudiobookTint.accent($0) } ?? AudiobookTheme.fallbackAccent
        let top: Color = c.mix(with: Color.white, by: 0.42).mix(with: MusicGlassTone.navy, by: 0.38)
        let mid: Color = c.mix(with: MusicGlassTone.navy, by: 0.55)
        let bottom: Color = c.mix(with: Color.black, by: 0.72)
        ZStack {
            LinearGradient(colors: [top, mid, bottom], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [c.opacity(0.38), Color.clear],
                           center: UnitPoint(x: 0.5, y: 0.18), startRadius: 0, endRadius: 460)
            LinearGradient(colors: [Color.white.opacity(0.10), Color.clear, Color.black.opacity(0.28)],
                           startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.45), value: lookKey)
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

    /// BackgroundCrossfade 自带一层遮罩，这里只再轻压底部托文字；
    /// 旧值底 0.96 双重叠加近乎全黑、封面层次埋没，现底 0.78
    private var bookVeil: some View {
        let stops: [Gradient.Stop] = [
            Gradient.Stop(color: Color(red: 0.03, green: 0.03, blue: 0.10).opacity(0.10), location: 0),
            Gradient.Stop(color: Color(red: 0.03, green: 0.03, blue: 0.12).opacity(0.30), location: 0.45),
            Gradient.Stop(color: Color(red: 0.02, green: 0.02, blue: 0.09).opacity(0.62), location: 0.75),
            Gradient.Stop(color: Color(red: 0.02, green: 0.02, blue: 0.08).opacity(0.78), location: 1),
        ]
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }

}
