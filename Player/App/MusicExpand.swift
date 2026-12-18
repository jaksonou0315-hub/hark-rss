import SwiftUI
import Observation
import QuartzCore

// 1.23.252 第四阶段：播放器展开
// 音乐播放页不再用 sheet 弹出，改成根视图同一层的覆盖层（RootView 的 TabView 上面），从迷你条「长」出来：
// 迷你条封面是共享元素，飞到大封面位置；容器从迷你条的胶囊框和圆角插值到全屏。
// 进度 progress（0 = 迷你条，1 = 全屏）只放在这个小 @Observable 里，只有覆盖层的外壳读它，
// 播放页本身（NowPlayingView）不读，所以拖动时不会整页重排；播放状态只在 MusicPlayer，展开收起不碰它。
// 1.23.267 有声书 / 播客也走这个覆盖层（原来是 MusicPresence.showBookPlayer 的 sheet）：外壳、手势、共享封面同一套，
// 里面换成有声书播放页（AudiobookNowPlayingView，按钮和布局照旧）；中途换成音乐 / 换回有声书只换里面的页面，不收起。

/// 1.23.266 歌词态左上小封面的尺寸与位置（播放页占位、测量、共享封面飞行终点共用一份）
enum LyricsMiniArt {
    /// 边长（原 56）
    static let size: CGFloat = 74
    /// 左边距 = 歌词行左边距（LyricsPane .padding(.horizontal, 28)）
    static let leading: CGFloat = 28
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
            let box = Self.lerp(bar, full, cp)
            // 1.23.363 圆角连续收到 0（原 p>=0.999 时 48→0 跳变闪一下）
            let radius: CGFloat = cp < 0.85 ? bar.height / 2 + (44 - bar.height / 2) * (cp / 0.85)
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
                // 1.23.267 有声书 / 播客：同一个外壳里放有声书播放页（原来是 sheet）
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
        .onChange(of: player.current?.id) { _, _ in
            if let t = player.current, RadioStore.isRadio(t) { ex.openRadio() }
        }
        .onAppear {
            if let t = player.current, RadioStore.isRadio(t) { ex.openRadio() }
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
            // 1.23.267 有声书：小封面态 = 文稿态（ex.bookText），大封面圆角 6（有声书播放页原来的封面圆角）
            let small = book ? ex.bookText : ex.lyrics
            let from = miniCoverRect(origin: origin, bar: bar)
            let to: CGRect = {
                if ex.coverTarget.width > 1 { return ex.coverTarget.offsetBy(dx: -origin.x, dy: -origin.y) }
                let cs = book ? max(130, min(size.width * 0.56, size.height - 610, 360)) : NowPlayingChrome.cover(size.width)
                if small {
                    return CGRect(x: LyricsMiniArt.leading, y: insets.top + (book ? 44 + LyricsMiniArt.top : NowPlayingChrome.top + LyricsMiniArt.musicTop),
                                  width: LyricsMiniArt.size, height: LyricsMiniArt.size)
                }
                return book ? CGRect(x: 26, y: insets.top + 120, width: cs, height: cs)
                            : CGRect(x: (size.width - cs) / 2, y: insets.top + 120, width: cs, height: cs)
            }()
            let r = Self.lerp(from, to, radio ? 0 : cp)
            let corner: CGFloat = 6 + ((small ? 8 : (book ? 6 : NowPlayingChrome.corner)) - 6) * cp
            MusicCoverFill(cover: ex.cover(for: t))
                .frame(width: r.width, height: r.height)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                .background {
                    // 1.23.382 飞行途中也带略大一圈的清玻璃框，落定与播放页大封面玻璃框衔接不跳
                    if !book {
                        RoundedRectangle(cornerRadius: corner + 8, style: .continuous)
                            .fill(Color.white.opacity(0.07 * Double(cp)))
                            .frame(width: r.width + 16 * cp, height: r.height + 16 * cp)
                    }
                }
                .overlay {
                    // 1.23.358 展开途中封面也带清玻璃高光边，落定与播放页大封面衔接不跳
                    if !book {
                        RoundedRectangle(cornerRadius: corner + 8, style: .continuous)
                            .stroke(Color.white.opacity(0.55 * Double(cp)), lineWidth: 1.2)
                            .frame(width: r.width + 16 * cp, height: r.height + 16 * cp)
                    }
                }
                .shadow(color: .black.opacity(0.25 * Double(cp)), radius: 18 * cp, y: 8 * cp)
                .position(x: r.midX, y: r.midY)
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

/// 改用和专辑页 / 歌手页同一个 BackgroundCrossfade（MusicTransitionKit.swift）：
/// 深海军蓝底 → 当前 cover 模糊（navy 模式顶部透氛围、往下融进深蓝紫）→ 粉紫蓝光晕；换歌两层叠放 0.5 秒交叉淡入，新图生成好之前留着上一张（连切不闪黑 / 白），
/// 版本号只认最后一首的结果；模糊图 / 主色按封面缓存（内存 + 磁盘），后台生成。电台仍是主色渐变
/// 1.23.267 有声书 / 播客也用它：cover 传书 / 节目封面（章节没封面时），book = true 时不叠电影级图层、换书 / 换节目 0.42 秒交叉淡入；
/// 换章 / 换集封面没变时键不变，不重新淡入
/// 1.23.358 音乐播放页背景动画加回：同专辑 / 歌手页叠 CinematicBackdropOverlay（主色 Mesh 流动 + 漂移光斑 + 胶片层，
/// 10/12fps 低帧保流畅，低电量 / 减弱动态 / 发热 / 非前台自动降级静态）；电台与有声书 / 播客不叠
struct NowPlayingBackdrop: View {
    let track: MusicTrack?
    var cover: String? = nil
    var book = false
    @State private var radioTint: UIColor?
    /// 1.23.358 当前封面主色（BackgroundCrossfade 换图时同步回调，动画层颜色跟着换歌交叉过渡）
    @State private var palette: AlbumPalette?
    @State private var lookKey = ""

    var body: some View {
        let isRadio = track.map(RadioStore.isRadio) ?? false
        let coverKey: String = cover ?? track?.cover ?? ""
        // 主色：缓存里有就同步用上；无封面时为 nil，动画层整层不画（不残留上一首颜色）
        let pal: AlbumPalette? = coverKey.isEmpty ? nil
            : ((lookKey == coverKey ? palette : nil) ?? AlbumPaletteStore.cached(coverKey))
        // 1.23.365 拆分图层：原 body 单表达式过大，359 CI type-check 超时（MusicExpand:489）
        return ZStack {
            MusicHomePalette.baseDeep
            if isRadio {
                radioLayers
            } else {
                coverLayers(coverKey: coverKey, pal: pal)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { MusicArtworkQueueWatch.shared.start() }     // 1.23.252 补 预取当前 / 下一首封面
        .task(id: isRadio ? (track?.id ?? "") + "|" + (track?.cover ?? "") : "") { await loadRadio() }
        .task(id: book && !isRadio ? coverKey : "") { await loadBookPalette(coverKey) }
    }

    /// 1.23.310 电台也深海军蓝底，台标色只做顶部光晕，不整页染色
    @ViewBuilder
    private var radioLayers: some View {
        LinearGradient(colors: [MusicHomePalette.base, MusicHomePalette.baseDeep],
                       startPoint: .top, endPoint: .bottom)
        RadialGradient(colors: [CoverTint.vivid(radioTint).opacity(0.35), Color.clear],
                       center: UnitPoint(x: 0.5, y: 0.18), startRadius: 10, endRadius: 340)
        RadialGradient(colors: [MusicHomePalette.accentPink.color.opacity(0.18), Color.clear],
                       center: UnitPoint(x: -0.05, y: 0.45), startRadius: 0, endRadius: 300)
        RadialGradient(colors: [MusicHomePalette.blue.color.opacity(0.22), Color.clear],
                       center: UnitPoint(x: 1.05, y: 0.40), startRadius: 0, endRadius: 320)
    }

    /// 1.23.310 播放页背景 = 当前歌曲封面模糊，但深蓝紫遮罩压住只透氛围（navy 模式）；
    /// 有声书/播客（book）保持原封面氛围 + 原遮罩
    @ViewBuilder
    private func coverLayers(coverKey: String, pal: AlbumPalette?) -> some View {
        if book {
            // 1.23.369 有声书/播客播放页背景只用封面提取的颜色渐变，不是海报图本身（同 367 首页）
            bookColorLayers(pal: pal)
            bookVeil
        } else {
            // 1.23.382 背景照定版图：放大海报铺满 + 中度模糊 + 晕开，不再叠预模糊毛玻璃色块
            musicLayers(coverKey: coverKey)
        }
    }

    /// 1.23.369 封面色渐变：主色压灰压暗上亮下深 + 同色光晕，白字对比保；换书颜色交叉过渡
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

    /// 1.23.382 定版图：放大海报铺满全屏，中度模糊（还能看出海报轮廓，不要重度毛玻璃色块），
    /// 底层再放大一档强模糊做晕开、边缘渐隐进深底；上轻下重的深压托白字。换歌交叉淡入。
    /// 原电影级动画层 / 白雾面纱 / 粉光晕 / 呼吸光撤掉，背景只剩海报本身（层数从 6 层收到 3 层）
    @ViewBuilder
    private func musicLayers(coverKey: String) -> some View {
        posterLayer(coverKey: coverKey)
        posterVignette
        musicShade
    }

    private func posterLayer(coverKey: String) -> some View {
        ZStack {
            if !coverKey.isEmpty {
                ZStack {
                    // 晕开层：放大更多、模糊更强，颜色向四周晕染
                    bleedPoster(coverKey: coverKey, scale: 1.5, blur: 36, opacity: 0.95)
                    // 主层：中度模糊，海报轮廓还在
                    bleedPoster(coverKey: coverKey, scale: 1.18, blur: 15, opacity: 0.94)
                }
                .id(coverKey)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: MusicMotion.crossfade), value: coverKey)
    }

    /// 放大海报一层：scale 先放大再模糊，模糊的透明边缘被裁在屏外，不露边
    private func bleedPoster(coverKey: String, scale: CGFloat, blur: CGFloat, opacity: Double) -> some View {
        GeometryReader { geo in
            MusicCoverFill(cover: coverKey)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .scaleEffect(scale)
                .blur(radius: blur)
                .saturation(1.08)
                .opacity(opacity)
        }
        .clipped()
    }

    /// 边缘渐隐：中心透出海报，四周晕进深底（晕开感的收边）
    private var posterVignette: some View {
        RadialGradient(colors: [Color.clear, MusicHomePalette.baseDeep.opacity(0.42)],
                       center: UnitPoint(x: 0.5, y: 0.40), startRadius: 120, endRadius: 560)
    }

    /// 深压：顶部轻压保状态栏/把手，控制区一带加重托白字，底部最深
    private var musicShade: some View {
        let stops: [Gradient.Stop] = [
            Gradient.Stop(color: Color.black.opacity(0.22), location: 0),
            Gradient.Stop(color: Color.black.opacity(0.10), location: 0.35),
            Gradient.Stop(color: Color.black.opacity(0.34), location: 0.62),
            Gradient.Stop(color: MusicHomePalette.baseDeep.opacity(0.62), location: 1),
        ]
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }

    private func loadRadio() async {
        guard let t = track, RadioStore.isRadio(t) else { return }
        if t.cover == nil { radioTint = UIColor(hue: RadioLogo.hue(t.title), saturation: 0.6, brightness: 0.55, alpha: 1) }
        else { radioTint = await CoverTint.color(t.cover) }
    }
}
