import SwiftUI
import Observation
import QuartzCore

// 1.23.252 第四阶段：播放器展开
// 音乐播放页不再用 sheet 弹出，改成根视图同一层的覆盖层（RootView 的 TabView 上面），从迷你条「长」出来：
// 迷你条封面是共享元素，飞到大封面位置；容器从迷你条的胶囊框和圆角插值到全屏。
// 进度 progress（0 = 迷你条，1 = 全屏）只放在这个小 @Observable 里，只有覆盖层的外壳读它，
// 播放页本身（NowPlayingView）不读，所以拖动时不会整页重排；播放状态只在 MusicPlayer，展开收起不碰它。
// 有声书 / 播客的播放页不动，仍用原来的 sheet（MusicPresence.showBookPlayer）。

@MainActor @Observable
final class MusicExpand {
    static let shared = MusicExpand()

    /// 0 = 迷你条，1 = 全屏（拖过头时略大于 1，有橡皮筋）
    var progress: CGFloat = 0
    /// 覆盖层挂着（展开中 / 已展开 / 收起中）
    private(set) var presented = false
    /// 歌词态：换歌、收起再展开都保留
    var lyrics = false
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

    static func isBook(_ t: MusicTrack) -> Bool {
        let k = MusicStore.shared.kind(of: t)
        return k == .audiobook || k == .podcast
    }

    // MARK: 位置上报（只在变化时写）

    func reportBar(_ r: CGRect) { if r != barFrame { barFrame = r } }
    func reportMiniCover(_ r: CGRect) { if r != miniCover { miniCover = r } }
    func reportCover(_ r: CGRect) { if r != coverTarget, r.width > 1 { coverTarget = r } }

    // MARK: 展开 / 收起

    func expand() {
        presented = true
        animate(to: 1, velocity: 0)
    }

    func collapse() {
        guard presented else { return }
        animate(to: 0, velocity: 0)
    }

    /// 不要动画直接收掉（例如换成有声书，交给 sheet）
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
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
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
            let radius: CGFloat = p >= 0.999 ? 0 : bar.height / 2 + (48 - bar.height / 2) * cp
            let shape = BoxShape(rect: box, radius: radius)
            let contentAlpha = Self.smooth((cp - 0.3) / 0.55)
            let settled = p >= 0.98
            ZStack(alignment: .topLeading) {
                // 接手势的底：只在容器框内（mask 不影响点击，所以单独画一层）
                shape.fill(Color.black.opacity(0.001))
                NowPlayingBackdrop(track: player.current)
                    .frame(width: size.width, height: size.height)
                    .opacity(min(1, cp * 4))
                    .allowsHitTesting(false)
                NowPlayingView()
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
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ghostBar(bar: bar, cp: cp, origin: origin)
                    flyingCover(cp: cp, origin: origin, bar: bar, size: size)
                }
                .allowsHitTesting(false)
            }
            // 展开 / 收起途中按住容器可以打断接着拖；停稳后交给播放页自己的手势
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                        .onChanged { ex.dragChanged($0.translation) }
                        .onEnded { ex.dragEnded($0) },
                     including: settled ? .subviews : .all)
        }
        .onChange(of: player.current?.id) { _, _ in
            // 换成有声书 / 播客：交给原来的有声书播放页（sheet）
            if let t = player.current, MusicExpand.isBook(t) {
                ex.dismissNow()
                presence.showBookPlayer = true
            }
        }
        .onChange(of: presence.active) { _, v in if !v { ex.collapse() } }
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

    /// 迷你条上的歌名，随展开淡出（真的迷你条内容在展开期间藏起来了）
    @ViewBuilder private func ghostBar(bar: CGRect, cp: CGFloat, origin: CGPoint) -> some View {
        if let t = player.current, cp < 0.34 {
            let cover = miniCoverRect(origin: origin, bar: bar)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(t.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .foregroundStyle(.white)
            .frame(width: max(10, bar.maxX - cover.maxX - 110), alignment: .leading)
            .position(x: cover.maxX + 10 + max(10, bar.maxX - cover.maxX - 110) / 2, y: bar.midY)
            .opacity(Double(max(0, 1 - cp * 3)))
        }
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
            let from = miniCoverRect(origin: origin, bar: bar)
            let to: CGRect = {
                if ex.coverTarget.width > 1 { return ex.coverTarget.offsetBy(dx: -origin.x, dy: -origin.y) }
                let cs = min(size.width - 56, 400)
                return ex.lyrics ? CGRect(x: 28, y: insets.top + 27, width: 56, height: 56)
                                 : CGRect(x: (size.width - cs) / 2, y: insets.top + 120, width: cs, height: cs)
            }()
            let r = Self.lerp(from, to, radio ? 0 : cp)
            let corner: CGFloat = 6 + ((ex.lyrics ? 8 : 12) - 6) * cp
            MusicCoverFill(cover: t.cover)
                .frame(width: r.width, height: r.height)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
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

// MARK: - 播放页背景（静态独立图层）

/// 固定深色底 → 模糊封面 + 封面主色深色遮罩。换歌时新的一层在上面淡入 0.42 秒，
/// 下面留着上一张已经准备好的图，没准备好之前不换（连切不会闪白）；模糊图 / 主色按封面缓存（AlbumLook / AlbumPaletteStore）
struct NowPlayingBackdrop: View {
    let track: MusicTrack?
    @State private var top: Layer?
    @State private var under: Layer?
    @State private var radioTint: UIColor?

    struct Layer {
        let key: String
        let img: UIImage?
        let pal: AlbumPalette?
    }

    private static let base = Color(red: 0.06, green: 0.06, blue: 0.07)

    var body: some View {
        let isRadio = track.map(RadioStore.isRadio) ?? false
        ZStack {
            Self.base
            if isRadio {
                LinearGradient(colors: [CoverTint.vivid(radioTint), CoverTint.vividDeep(radioTint)], startPoint: .top, endPoint: .bottom)
            } else {
                if let u = under { layer(u) }
                if let t = top { layer(t).id(t.key).transition(.opacity) }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task(id: (track?.id ?? "") + "|" + (track?.cover ?? "")) { await load() }
    }

    private func layer(_ l: Layer) -> some View {
        ZStack {
            if let img = l.img {
                Color.clear.overlay { Image(uiImage: img).resizable().scaledToFill() }.clipped()
                    .saturation(1.35)
            }
            if let pal = l.pal { pal.dark.opacity(l.img == nil ? 0.85 : 0.38) }
            LinearGradient(stops: [.init(color: .black.opacity(0.05), location: 0),
                                   .init(color: .black.opacity(0.18), location: 0.5),
                                   .init(color: .black.opacity(0.45), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private func load() async {
        guard let t = track else { return }
        if RadioStore.isRadio(t) {
            if t.cover == nil { radioTint = UIColor(hue: RadioLogo.hue(t.title), saturation: 0.6, brightness: 0.55, alpha: 1) }
            else { radioTint = await CoverTint.color(t.cover) }
            return
        }
        let key = t.cover ?? ""
        guard !key.isEmpty else { show(Layer(key: "", img: nil, pal: nil)); return }
        let cp = AlbumPaletteStore.cached(key)
        if let cb = AlbumLook.cachedBlur(key), cp != nil { show(Layer(key: key, img: cb, pal: cp)); return }
        guard let src = await AlbumLook.source(key), let cg = src.cgImage, !Task.isCancelled else { return }   // 拿不到就留着上一张
        let cb = AlbumLook.cachedBlur(key)
        let needPal = cp == nil, needBlur = cb == nil
        let out = await Task.detached(priority: .userInitiated) {
            (needPal ? AlbumLook.dominant(cg) : nil, needBlur ? HeroSync.blur(src) : nil)
        }.value
        guard !Task.isCancelled else { return }
        if let p = out.0 { AlbumPaletteStore.put(p, key) }
        if let b = out.1 { AlbumLook.setBlur(b, key) }
        show(Layer(key: key, img: out.1 ?? cb, pal: out.0 ?? cp))
    }

    private func show(_ l: Layer) {
        if top?.key == l.key { top = l; return }
        under = top
        withAnimation(.easeInOut(duration: 0.42)) { top = l }
    }
}
