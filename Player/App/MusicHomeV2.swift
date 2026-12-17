import SwiftUI

// MARK: - 1.23.288 音乐主页重写（参考图 01 / 02 / 03）
// 旧 MusicHomeSections 在真机（440pt）上与参考图（393pt）差距过大：整页棕灰底（HomeStyle.bg）、
// 尺寸按屏宽放大、Cover Flow 从第 0 张起步导致左侧没封面、领奖台粉色实心、常听艺术家空灰圈。
// 本文件是干净重写：固定深蓝紫极光背景 + 蓝紫通透玻璃卡 + 参考图绝对尺寸（440 宽不放大），
// 数据 / 点击 / 路由全部复用 MusicStore / MusicPlayer / MusicUserData 与现有路由。
// 旧 MusicHome.swift 保留（听歌排行整页 MusicChartView、最近添加整页等还在用），主页入口切到这里。
// 顶部通道分类 / 导航栏、底部标签栏不动。

// MARK: 背景：随机专辑封面主角 + 弱极光环境光（1.23.295 精细化打磨）
// 1.23.290–293 是蓝紫极光为主、随机封面只做 0.13 透明度纹理；1.23.295 按用户新规格翻过来：
// 随机一张专辑封面全屏放大铺满（Gaussian Blur 等效约 56pt，只提供色彩氛围）做背景主角，
// 上面叠弱极光光晕（Canvas RadialGradient，透明度减半）做环境光，再叠深色渐变遮罩保文字清晰。
// 背景与 Cover Flow 两套独立：切 Cover Flow 背景不跟随，播放切歌也不跟随；
// 首次打开随机一张，每次重新进入主页 / 下拉刷新重新随机（MusicHomeBackdropShuffle 代次），
// 两层交叉切换 1000ms（下一张提前加载好再淡入，背景缩放 1.04→1.0），
// 环境光主色从背景封面提取、1200ms 过渡；音乐库为空 / 无封面用默认极光渐变。
// 背景是固定层（不随滚动），无颜色断层；小尺寸绘制再放大，blur 成本约 1/9，滚动不掉帧。

struct AuroraRGB: Equatable {
    var r: Double, g: Double, b: Double
    var color: Color { Color(red: r, green: g, blue: b) }
    func mix(_ o: AuroraRGB, _ t: Double) -> AuroraRGB {
        AuroraRGB(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t)
    }
}

/// 1.23.295 背景随机代次：首次打开随机一张，之后每次重新进入主页 / 下拉刷新 +1 触发换一张。
/// 主页内容（MusicHomeV2.onAppear / 下拉刷新）和背景层不在同一棵子树，用共享状态传代次。
@MainActor
final class MusicHomeBackdropShuffle: ObservableObject {
    static let shared = MusicHomeBackdropShuffle()
    @Published private(set) var generation = 0
    private var entered = false
    private init() {}
    /// 主页出现：第一次只记下（背景首次加载本身就是随机的，不多换一次），之后每次进入重新随机
    func enter() {
        if entered { generation += 1 } else { entered = true }
    }
    /// 下拉刷新手动重新随机
    func reshuffle() { generation += 1 }
}

/// 1.23.295 主页滚动收缩进度 0…1（滚动 180pt 到顶格）：MusicView 通道页 ScrollView 量 offset 喂进来，
/// 主页标题 / Cover Flow / 播放按钮和顶部通道胶囊按它连续变化（不是阈值跳变）。
/// 量化到 0.01 才发布，避免滚动时每像素整页重算。
@MainActor
final class MusicHomeScrollState: ObservableObject {
    static let shared = MusicHomeScrollState()
    @Published private(set) var progress: CGFloat = 0
    private init() {}
    func update(offsetY y: CGFloat) {
        let p = min(max(y / 180, 0), 1)
        let q = (p * 100).rounded() / 100
        if abs(q - progress) > 0.001 { progress = q }
    }
}

/// 1.23.295 顶部通道胶囊随主页滚动连续淡出（只动透明度，不动结构 / 功能）：
/// 单独小视图订阅滚动进度，MusicView 本体不订阅，滚动时不整页重算。
/// 淡到 0.35 后停住；进度过 0.6 禁用点按防误触，滚回顶部自动恢复。
struct MusicHomeScrollFade<Content: View>: View {
    var active: Bool
    @ViewBuilder var content: Content
    @ObservedObject private var scroll = MusicHomeScrollState.shared
    var body: some View {
        let p = active ? scroll.progress : 0
        content
            .opacity(1 - 0.65 * p)
            .allowsHitTesting(p < 0.6)
    }
}

// 注意：不能叫 MusicHomeAurora——MusicCoverFlowV10.swift 已有同名 View（旧主页在用），重名导致 1.23.293 编译失败
@MainActor
final class MusicHomeAuroraEngine: ObservableObject {
    static let shared = MusicHomeAuroraEngine()
    /// 参考图默认极光：粉紫 / 蓝 / 青 / 深紫
    static let fallback: [AuroraRGB] = [
        AuroraRGB(r: 0.85, g: 0.35, b: 0.95),
        AuroraRGB(r: 0.15, g: 0.35, b: 0.95),
        AuroraRGB(r: 0.05, g: 0.75, b: 0.85),
        AuroraRGB(r: 0.45, g: 0.25, b: 0.90),
    ]
    @Published private(set) var key: String?
    private var from = MusicHomeAuroraEngine.fallback
    private var to = MusicHomeAuroraEngine.fallback
    private var start = Date.distantPast
    private var memo: [String: [AuroraRGB]] = [:]

    private init() {}

    /// 某一时刻的 4 个光晕色（背景换封面后 1200ms 交叉渐变，smoothstep 缓入缓出）
    func colors(at date: Date) -> [Color] {
        let p = min(max(date.timeIntervalSince(start) / 1.2, 0), 1)
        let e = p * p * (3 - 2 * p)
        return zip(from, to).map { $0.mix($1, e).color }
    }

    private func currentRGB(at date: Date) -> [AuroraRGB] {
        let p = min(max(date.timeIntervalSince(start) / 1.2, 0), 1)
        let e = p * p * (3 - 2 * p)
        return zip(from, to).map { $0.mix($1, e) }
    }

    /// 在 .task 里调用（不要在 body 里）；cover = 背景随机封面，nil / 空 = 曲库空，回默认极光
    func update(_ cover: String?) async {
        let k = cover ?? ""
        if k == key { return }
        var target = Self.fallback
        if !k.isEmpty {
            if let m = memo[k] {
                target = m
            } else if let p = await Self.palette(k) {
                target = Self.targets(p)
                memo[k] = target
            }
        }
        if Task.isCancelled { return }
        let now = Date()
        from = currentRGB(at: now)     // 从当前显示色接着渐变，中途切歌也不跳
        to = target
        start = now
        key = k
    }

    private static func palette(_ k: String) async -> AlbumPalette? {
        if let p = AlbumPaletteStore.cached(k) { return p }
        await AlbumPaletteStore.ready()
        if let p = AlbumPaletteStore.cached(k) { return p }
        guard let img = await ArtworkManager.shared.image(k, .thumb), let cg = img.cgImage else { return nil }
        let p: AlbumPalette? = await Task.detached(priority: .utility) { () -> AlbumPalette? in
            AlbumLook.dominant(cg)
        }.value
        if let p { AlbumPaletteStore.put(p, k) }
        return p
    }

    /// 专辑主色 + 次色 → 4 个光晕色；次色不够时按色相 ±0.09 / +0.18 推
    private static func targets(_ p: AlbumPalette) -> [AuroraRGB] {
        var cands: [[Double]] = [[p.r, p.g, p.b]]
        if let alts = p.alts { cands.append(contentsOf: alts.filter { $0.count >= 3 }) }
        // 主色发灰时先找有颜色的（同 AudiobookTint.accent 的挑法）
        var main = cands[0]
        for c in cands where hsb(c).s >= 0.12 { main = c; break }
        let rest = cands.filter { $0 != main }
        let m = vivid(main)
        let second = rest.first.map(vivid) ?? hueShift(m, 0.09)
        let third = rest.dropFirst().first.map(vivid) ?? hueShift(m, -0.09)
        return [m, second, third, hueShift(second, 0.12)]
    }

    private static func hsb(_ c: [Double]) -> (h: Double, s: Double, v: Double) {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        UIColor(red: c[0], green: c[1], blue: c[2], alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return (Double(h), Double(s), Double(v))
    }

    /// 提饱和提亮到极光能用的程度；灰封面保持低饱和，不硬上色
    private static func vivid(_ c: [Double]) -> AuroraRGB {
        let x = hsb(c)
        if x.s < 0.08 { return rgb(h: x.h, s: x.s, v: 0.55) }
        return rgb(h: x.h, s: min(x.s * 1.35 + 0.18, 0.92), v: max(x.v, 0.78))
    }

    private static func hueShift(_ c: AuroraRGB, _ d: Double) -> AuroraRGB {
        let x = hsb([c.r, c.g, c.b])
        return rgb(h: (x.h + d).truncatingRemainder(dividingBy: 1), s: x.s, v: x.v)
    }

    private static func rgb(h: Double, s: Double, v: Double) -> AuroraRGB {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(hue: h < 0 ? h + 1 : h, saturation: s, brightness: v, alpha: 1)
            .getRed(&r, green: &g, blue: &b, alpha: &a)
        return AuroraRGB(r: Double(r), g: Double(g), b: Double(b))
    }
}

struct MusicHomeBackdrop: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var aurora = MusicHomeAuroraEngine.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 1.23.292 音频能量包络：播放时渐入、暂停时渐出（手动按时间插值，
    /// Canvas 里的值不走 SwiftUI 动画系统，同极光颜色交叉渐变的做法）
    @State private var envelopeFrom: Double = 0
    @State private var envelopeTo: Double = 0
    @State private var envelopeStart = Date.distantPast

    private func energyEnvelope(at date: Date) -> Double {
        let p = min(max(date.timeIntervalSince(envelopeStart) / 1.4, 0), 1)
        let e = p * p * (3 - 2 * p)
        return envelopeFrom + (envelopeTo - envelopeFrom) * e
    }

    /// 基础背景：深蓝紫（参考图整页底色；曲库空时默认极光也铺在这上面）
    private static let base = Color(red: 0.05, green: 0.05, blue: 0.15)

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                Self.base
                // 背景主角：随机专辑封面全屏放大 + 强模糊（曲库空时不显示，露出默认极光）
                MusicHomeRandomBackdrop(width: w, height: h)
                // 弱极光环境光（颜色来自背景封面主色，只做氛围不喧宾夺主）
                TimelineView(.animation(minimumInterval: 1 / 15, paused: reduceMotion)) { tl in
                    canvas(w, h, tl.date)
                }
                // 深蓝紫渐变遮罩（保文字清晰，只压背景不遮内容）：别压太黑，
                // 顶部较透、隐约透出封面人像和粉紫蓝光，往下渐深托住卡片区
                LinearGradient(stops: [.init(color: Color(red: 0.04, green: 0.04, blue: 0.14).opacity(0.38), location: 0),
                                       .init(color: Color(red: 0.04, green: 0.04, blue: 0.14).opacity(0.50), location: 0.45),
                                       .init(color: Color(red: 0.03, green: 0.03, blue: 0.12).opacity(0.64), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                LinearGradient(colors: [Self.base.opacity(0.5), .clear],
                               startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.16))
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            envelopeFrom = player.playing ? 1 : 0
            envelopeTo = envelopeFrom
        }
        .onChange(of: player.playing) { _, playing in
            let now = Date()
            envelopeFrom = energyEnvelope(at: now)
            envelopeTo = playing ? 1 : 0
            envelopeStart = now
        }
    }

    /// Canvas 小尺寸绘制（0.34 倍）+ blur 32 再放大，等效 blur 约 94pt，成本低得多
    private func canvas(_ w: CGFloat, _ h: CGFloat, _ date: Date) -> some View {
        let s: CGFloat = 0.34
        // 减弱动态效果：漂移停在 t=0，颜色直接到位（不交叉渐变）
        let colors = aurora.colors(at: reduceMotion ? .distantFuture : date)
        let t = reduceMotion ? 0 : date.timeIntervalSinceReferenceDate
        // 1.23.292 光晕随音频能量轻微呼吸（借鉴 v11 audioEnergy；能量来源见 MusicAudioEnergy，
        // 本版是播放状态模拟 + 真实 FFT 接口预留，不挂 tap 以免影响杜比/空间音频）
        let bands = MusicAudioEnergy.shared.bands(at: date, playing: player.playing,
                                                  envelope: energyEnvelope(at: date), reduceMotion: reduceMotion)
        return Canvas { ctx, size in
            // 1.23.295 弱环境光：封面已是主角，光晕透明度约为旧极光的一半
            blob(&ctx, size, colors[0], 0.15, x: 0.74, y: 0.04, r: 0.68, t: t, period: 16, phase: 0, energy: bands.low)
            blob(&ctx, size, colors[1], 0.12, x: 0.16, y: 0.50, r: 0.72, t: t, period: 19, phase: 2.1, energy: bands.mid)
            blob(&ctx, size, colors[2], 0.09, x: 0.36, y: 0.82, r: 0.60, t: t, period: 14, phase: 4.2, energy: bands.high)
            blob(&ctx, size, colors[3], 0.07, x: 0.92, y: 0.74, r: 0.55, t: t, period: 17.5, phase: 1.3, energy: bands.overall * 0.7)
            // 参考图左右边缘霓虹：左粉紫、右蓝，固定色透出（不随封面主色变）
            blob(&ctx, size, Color(red: 1, green: 0.35, blue: 0.85), 0.13, x: -0.05, y: 0.42, r: 0.55, t: t, period: 18, phase: 0.7, energy: bands.low * 0.6)
            blob(&ctx, size, Color(red: 0.25, green: 0.55, blue: 1), 0.13, x: 1.05, y: 0.38, r: 0.55, t: t, period: 15, phase: 3.4, energy: bands.mid * 0.6)
        }
        .frame(width: w * s, height: h * s)
        .blur(radius: 32)
        .scaleEffect(1 / s)
        .frame(width: w, height: h)
    }

    private func blob(_ ctx: inout GraphicsContext, _ size: CGSize, _ c: Color, _ a: Double,
                      x: Double, y: Double, r: Double, t: Double, period: Double, phase: Double,
                      energy: Double = 0) {
        // 缓慢漂移：横向周期 14–19s、幅度约屏宽 4.5%，纵向更慢更小，不闪烁
        let dx = sin(t * 2 * Double.pi / period + phase) * 0.045
        let dy = cos(t * 2 * Double.pi / (period * 1.27) + phase * 1.7) * 0.03
        let center = CGPoint(x: (x + dx) * size.width, y: (y + dy) * size.height)
        // 能量调制克制：透明度 0.90–1.20 倍、半径 ±3.5%
        let e = min(max(energy, 0), 1)
        let alpha = a * (0.90 + 0.30 * e)
        let rad = r * size.width * (0.97 + 0.07 * e)
        let rect = CGRect(x: center.x - rad, y: center.y - rad, width: rad * 2, height: rad * 2)
        ctx.fill(Path(ellipseIn: rect), with: .radialGradient(
            Gradient(stops: [.init(color: c.opacity(alpha), location: 0),
                             .init(color: c.opacity(alpha * 0.42), location: 0.55),
                             .init(color: .clear, location: 1)]),
            center: center, startRadius: 0, endRadius: rad))
    }
}

/// 1.23.295 背景主角：随机专辑封面全屏放大铺满 + Gaussian Blur（等效约 56pt）+ 主色环境光。
/// 与 Cover Flow / 当前播放两套独立：切 Cover Flow、切歌都不跟随；首次打开随机一张，
/// 每次重新进入主页 / 下拉刷新重新随机（MusicHomeBackdropShuffle.generation）。
/// 两层交叉切换：下一张提前加载好（显示后就预载再下一张），交叉淡入 1000ms、缩放 1.04→1.0，
/// 环境光主色同步 1200ms 过渡（MusicHomeAuroraEngine）。曲库空 / 无封面 / 都加载失败时
/// 不显示、回默认极光渐变。加载走 ArtworkManager thumb（512px 后台解码，body 不解图）；
/// 0.34 倍小尺寸绘制 + blur 再放大，模糊不阻塞主线程、成本约 1/9。
/// 减弱动态效果时直接换图不交叉、不缩放。
struct MusicHomeRandomBackdrop: View {
    var width: CGFloat
    var height: CGFloat
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var shuffle = MusicHomeBackdropShuffle.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var layers: [Layer] = []
    /// 提前加载好的下一张（换背景时直接淡入，不等解码、不闪烁）
    @State private var preloaded: Layer?
    @State private var rotating = false

    private struct Layer: Identifiable {
        var id = UUID()
        var cover: String
        var image: UIImage
    }

    var body: some View {
        ZStack {
            ForEach(layers) { layer in
                MusicHomeBackdropLayer(image: layer.image, width: width, height: height,
                                       reduceMotion: reduceMotion)
                    .transition(.opacity)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        // 首次 / 重新进入 / 下拉刷新（代次变化）换一张；曲库后加载完且还没背景时补一张
        .task(id: shuffle.generation) { await rotate() }
        .onChange(of: store.albums.count) { _, _ in
            if layers.isEmpty { Task { await rotate() } }
        }
    }

    /// 随机换一张：优先用预载好的；候选 = 曲库专辑封面（去重），避开当前背景那张，
    /// 逐个试加载（最多 6 张）；没候选 / 都失败就清空回默认极光。换完预载再下一张。
    private func rotate() async {
        guard !rotating else { return }
        rotating = true
        defer { rotating = false }
        if let next = preloaded, next.cover != layers.last?.cover {
            preloaded = nil
            show(next)
            await preload()
            return
        }
        preloaded = nil
        guard let layer = await loadRandom(excluding: layers.last?.cover) else {
            // 只有一张有封面的专辑时换不出新的：保留当前背景，别清掉
            if !layers.isEmpty, store.albums.contains(where: { !($0.cover ?? "").isEmpty }) { return }
            if !layers.isEmpty {
                if reduceMotion { layers = [] }
                else { withAnimation(.easeInOut(duration: 1.0)) { layers = [] } }
            }
            await MusicHomeAuroraEngine.shared.update(nil)
            return
        }
        if Task.isCancelled { return }
        show(layer)
        await preload()
    }

    private func show(_ layer: Layer) {
        if reduceMotion {
            layers = [layer]
        } else {
            // 新封面淡入、旧封面淡出同时进行（交叉 1000ms），旧层由 transition 移除
            withAnimation(.easeInOut(duration: 1.0)) { layers = [layer] }
        }
        // 环境光主色跟背景封面同步过渡（引擎内 1200ms 交叉渐变）
        Task { await MusicHomeAuroraEngine.shared.update(layer.cover) }
    }

    /// 显示后提前加载下一张随机封面，下次换背景零等待
    private func preload() async {
        guard preloaded == nil else { return }
        preloaded = await loadRandom(excluding: layers.last?.cover)
    }

    private func loadRandom(excluding: String?) async -> Layer? {
        var pool: [String] = []
        var seen = Set<String>()
        for a in store.albums {
            guard let c = a.cover, !c.isEmpty, c != excluding,
                  seen.insert(c).inserted else { continue }
            pool.append(c)
        }
        for cover in pool.shuffled().prefix(6) {
            if Task.isCancelled { return nil }
            guard let img = await ArtworkManager.shared.image(cover, .thumb) else { continue }
            if Task.isCancelled { return nil }
            return Layer(cover: cover, image: img)
        }
        return nil
    }
}

/// 背景封面一层：全屏放大铺满，0.34 倍小尺寸 + blur 19 再放大（等效约 56pt），
/// 出现时缩放 1.04→1.0 缓慢落定（与交叉淡入同为 1000ms）；减弱动态效果时不缩放。
private struct MusicHomeBackdropLayer: View {
    var image: UIImage
    var width: CGFloat
    var height: CGFloat
    var reduceMotion: Bool
    @State private var scale: CGFloat = 1.04

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: width * 0.34, height: height * 0.34)
            .clipped()
            .blur(radius: 19)
            .scaleEffect(1 / 0.34)
            .frame(width: width, height: height)
            .clipped()
            .scaleEffect(reduceMotion ? 1 : scale)
            .onAppear {
                if reduceMotion { scale = 1; return }
                withAnimation(.easeOut(duration: 1.0)) { scale = 1 }
            }
    }
}

/// 1.23.288 音乐主页背景整屏铺在音乐通道后面，跟着分页左右滑（同有声书 / 电台页的做法）；
/// 只在主页标签时显示，子页面 / 其他通道保持原背景
struct MusicHomeChannelBackdrop: View {
    var index: Int?
    var on: Bool
    @ObservedObject private var drift = MusicChannelDrift.shared

    var body: some View {
        if on, let index, drift.width > 0 {
            let d: CGFloat = CGFloat(index) - drift.position
            if abs(d) < 1 {
                MusicHomeBackdrop()
                    .offset(x: d * drift.width)
            }
        }
    }
}

// MARK: 毛玻璃卡（ultraThinMaterial 叠蓝紫深色半透明 + 粉蓝高光边；1.23.295 按参考图色彩降亮去塑料感）
// Material 让卡片真正透出后面的极光并带层次；深色叠层压住 Material 在深底上发灰的问题。

struct MusicHomeGlass<S: Shape>: View {
    var shape: S
    var tint: Color? = nil

    var body: some View {
        ZStack {
            shape.fill(.ultraThinMaterial).opacity(0.6)
            // 蓝紫半透明玻璃（参考图）：深蓝紫底色让卡片和背景同色系
            shape.fill(Color(red: 0.07, green: 0.08, blue: 0.20).opacity(0.48))
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.07), Color.white.opacity(0.015),
                                               Color(red: 0.45, green: 0.35, blue: 0.95).opacity(0.05)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            if let tint { shape.fill(tint) }
        }
        .overlay {
            // 1.23.295 边框粉→白→蓝高光渐变、亮度克制（约 12%→5%），玻璃更通透不塑料
            shape.stroke(LinearGradient(colors: [Color(red: 1, green: 0.45, blue: 0.85).opacity(0.14),
                                                 Color.white.opacity(0.08),
                                                 Color(red: 0.40, green: 0.65, blue: 1).opacity(0.12)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
        }
        .shadow(color: Color.black.opacity(0.28), radius: 10, y: 5)
    }
}

extension View {
    /// 1.23.288 主页玻璃卡
    func musicHomeGlass(_ r: CGFloat = 18, tint: Color? = nil) -> some View {
        background { MusicHomeGlass(shape: RoundedRectangle(cornerRadius: r, style: .continuous), tint: tint) }
    }
    func musicHomeGlassCapsule(tint: Color? = nil) -> some View {
        background { MusicHomeGlass(shape: Capsule(), tint: tint) }
    }
}

/// 1.23.295 专辑按压（用户 AlbumPressStyle 规格）：scale 0.94、高光增强、阴影半径缩小，
/// spring(response 0.28, damping 0.68) 弹性恢复。border=true 时再叠一圈高光边框
/// （最近添加整卡用；Cover Flow 卡自带玻璃框，只用缩放/高光/阴影）。
/// 减弱动态效果时只轻微缩放。NavigationLink / Button 都能用，不影响长按菜单。
struct MusicHomeAlbumPressStyle: ButtonStyle {
    var border = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .scaleEffect(pressed ? (reduceMotion ? 0.98 : 0.94) : 1)
            .brightness(pressed ? 0.05 : 0)
            .overlay {
                if border {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(pressed ? 0.35 : 0), lineWidth: 1)
                }
            }
            .shadow(color: Color.white.opacity(pressed ? 0.24 : 0.08),
                    radius: pressed ? 5 : 15)
            .animation(.spring(response: 0.28, dampingFraction: 0.68), value: pressed)
    }
}

/// 1.23.295 卡片按压（动画规范 220ms）：比专辑按压更轻，scale 0.97 + 轻高光
struct MusicHomeCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .brightness(pressed ? 0.04 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.75), value: pressed)
    }
}

/// 1.23.288 主页播放小圆钮（参考图直径约 28，触摸区 36）
struct MusicHomePlayCircle: View {
    var icon = "play.fill"
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: 28, height: 28)
            .background { MusicHomeGlass(shape: Circle()) }
            .frame(width: 36, height: 36)
            .contentShape(Circle())
    }
}

/// 1.23.288 分区标题：20pt 粗 + 右边「查看全部 ›」
private struct MusicHomeHeader<Dest: Hashable>: View {
    var title: String
    var route: Dest?
    var body: some View {
        HStack(alignment: .center) {
            Text(title).font(.system(size: 20, weight: .bold)).lineLimit(1)
            Spacer()
            if let route {
                NavigationLink(value: route) { MusicLGSeeAll() }
                    .buttonStyle(.plain)
            }
        }
        .padding(.top, 22).padding(.bottom, 8)
    }
}

// MARK: 主页内容区（标题行 → Cover Flow → 随机/全部播放 → 继续听 → 我的收藏 →
// 听歌排行榜 → 常听艺术家 → 最近添加专辑 → 地区）

struct MusicHomeV2: View {
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var scrollState = MusicHomeScrollState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flowId: String?
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize
    private var wide: Bool { MusicLayout.wide(mWidth, hSize) }
    @AppStorage(RecentAlbumSort.key) private var recentSort: RecentAlbumSort = .added
    /// 收藏六格：切到音乐页对应标签（与旧版同一组入口）
    var openTab: ((Int) -> Void)? = nil
    /// 标题行右边 ⋯：导航栏 ⋯ 的同一组菜单选项
    var moreMenu: AnyView? = nil

    /// 内容区宽度（量到的；还没量到用窗口宽 − 两边 16）。尺寸一律用参考图绝对值，不随它放大
    private var contentW: CGFloat { mWidth > 0 ? mWidth : max(0, Device.windowSize.width - 32) }

    private var entries: [(Int, String, String, String)] {
        [(1, "歌手", "music.mic", "\(MusicLG.count(store.artists.count)) 位"),
         (2, "歌曲", "music.note", "\(MusicLG.count(store.musicTracks.count)) 首"),
         (0, "专辑", "opticaldisc.fill", "\(MusicLG.count(store.albums.count)) 张"),
         (6, "MV", "play.tv", "\(MusicLG.count(store.mvs.count)) 个"),
         (4, "歌单", "music.note.list", "\(user.playlists.count) 个"),
         (3, "文件夹", "folder.fill", "\(MusicStore.allFolders.count) 个")]
    }

    var body: some View {
        let all = store.musicTracks
        let flow = flowAlbums()
        // 1.23.295 滚动收缩：进度 0…1 连续驱动（只做视觉变换，不改布局高度、不每帧重排）；
        // 减弱动态效果时只淡出、不缩放位移
        let p = scrollState.progress
        let shrink = reduceMotion ? 0 : p
        VStack(alignment: .leading, spacing: 0) {
            titleRow
                .scaleEffect(1 - 0.16 * shrink, anchor: .leading)
                .offset(y: -6 * shrink)
                .opacity(1 - 0.30 * p)
            if !flow.isEmpty {
                MusicHomeFlowHero(albums: flow, current: $flowId, width: contentW + 32, wide: wide)
                    .padding(.horizontal, -16)
                    .padding(.top, 12)
                    .scaleEffect(1 - 0.22 * shrink, anchor: .top)
                    .offset(y: -26 * shrink)
                    .opacity(1 - 0.85 * p)
                    .allowsHitTesting(p < 0.7)
            }
            playButtons(all)
                .padding(.top, 12)
                .scaleEffect(1 - 0.06 * shrink, anchor: .top)
                .offset(y: -16 * shrink)
                .opacity(1 - 0.45 * p)
            continueSection
            favoritesSection
            if wide {
                HStack(alignment: .top, spacing: 24) {
                    MusicHomeChart().frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 0) { recentAlbumsSection }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                artistsSection
            } else {
                MusicHomeChart()
                artistsSection
                recentAlbumsSection
            }
            MusicRegionRow()
        }
        .foregroundStyle(Color.white)
        // 每次重新进入主页背景重新随机（首次进入不额外换，见 MusicHomeBackdropShuffle）
        .onAppear { MusicHomeBackdropShuffle.shared.enter() }
    }

    // MARK: 标题行（保留原样：左大标题「音乐」，右搜索 / ⋯ 圆形玻璃钮）

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("音乐").font(.system(size: 30, weight: .heavy)).lineLimit(1)
            Spacer(minLength: 8)
            Button { NotificationCenter.default.post(name: .musicOpenSearch, object: nil) } label: {
                MusicLGCircle(icon: "magnifyingglass", size: 40).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索音乐")
            if let moreMenu {
                LockedMenu { moreMenu } label: {
                    MusicLGCircle(icon: "ellipsis", size: 40).frame(width: 44, height: 44)
                }
                .accessibilityLabel("更多")
            }
        }
        .padding(.top, 2)
    }

    /// 轮播：每次打开随机 20 张（同一次运行内顺序不变，与旧版一致）
    private func flowAlbums() -> [MusicAlbum] {
        Array(LaunchShuffle.shuffled(store.albums.sorted { $0.id < $1.id }, salt: 2).prefix(20))
    }

    // MARK: 随机播放 / 全部播放（参考图：两颗等宽玻璃胶囊，高 46）

    private func playButtons(_ all: [MusicTrack]) -> some View {
        HStack(spacing: 14) {
            Button { player.play(all, shuffled: true) } label: { pill("随机播放", "shuffle", hot: true) }
            Button { player.play(all) } label: { pill("全部播放", "play.fill") }
        }
        .buttonStyle(MusicHomeCardPressStyle())
        .disabled(all.isEmpty)
        .frame(maxWidth: 520)
        .padding(.horizontal, wide ? 20 : max(20, floor(contentW * 0.07)))
        .frame(maxWidth: .infinity)
    }

    private func pill(_ title: String, _ icon: String, hot: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(Color.white)
        .frame(maxWidth: .infinity).frame(height: 46)
        .contentShape(Capsule())
        .background {
            if hot {
                // 1.23.295 参考图：随机播放亮粉→紫渐变 + 粉色辉光，全部播放保持玻璃
                Capsule().fill(LinearGradient(colors: [Color(red: 1, green: 0.30, blue: 0.75),
                                                       Color(red: 0.62, green: 0.30, blue: 0.98)],
                                              startPoint: .leading, endPoint: .trailing))
                    .overlay { Capsule().stroke(Color.white.opacity(0.25), lineWidth: 0.8) }
                    .shadow(color: Color(red: 1, green: 0.35, blue: 0.80).opacity(0.45), radius: 12, y: 4)
            } else {
                MusicHomeGlass(shape: Capsule())
            }
        }
    }

    // MARK: 继续听（参考图：2×2 玻璃卡，高 62，封面 42，播放圆钮 28）

    @ViewBuilder private var continueSection: some View {
        let cols: Int = wide ? 3 : 2
        let list = Array(user.resolve(user.recent).filter { store.kind(of: $0) == .music }.prefix(cols * 2))
        if !list.isEmpty {
            MusicHomeHeader(title: "继续听", route: MusicRoute.recent)
            let gap: CGFloat = 10
            let cardW: CGFloat = floor((contentW - gap * CGFloat(cols - 1)) / CGFloat(cols))
            let grid: [GridItem] = Array(repeating: GridItem(.fixed(cardW), spacing: gap), count: cols)
            LazyVGrid(columns: grid, alignment: .leading, spacing: gap) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                    continueCard(t, list: list, index: i, width: cardW)
                }
            }
        }
    }

    private func continueCard(_ t: MusicTrack, list: [MusicTrack], index i: Int, width: CGFloat) -> some View {
        let now: Bool = player.current?.id == t.id
        return Button { player.play(list, start: i) } label: {
            HStack(spacing: 7) {
                MusicCover(cover: t.cover, size: 42, corner: 9, gen: (t.title, t.artist)).musicCoverRim(9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.system(size: 13, weight: .semibold))
                        .lineLimit(1).truncationMode(.tail)
                        .foregroundStyle(now ? MusicGlassTone.pink : Color.white)
                    Text(t.artist).font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1).truncationMode(.tail)
                    continueProgress(t, now: now)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                MusicHomePlayCircle(icon: now && player.playing ? "speaker.wave.2.fill" : "play.fill")
            }
            .padding(.leading, 8).padding(.trailing, 4)
            .frame(width: width, height: 62)
            .contentShape(Rectangle())
            .musicHomeGlass(16)
        }
        .buttonStyle(MusicHomeCardPressStyle())
        .lockedContextMenu { TrackMenu(tracks: [t]) }
    }

    /// 正在放：真实进度 + 已播/总长；没在放：粉色最短一截 + 灰底 + 总长（不记每首进度，不画假进度）
    @ViewBuilder private func continueProgress(_ t: MusicTrack, now: Bool) -> some View {
        if now {
            MusicClockView { e in
                VStack(alignment: .trailing, spacing: 2) {
                    MusicHairline(frac: e / max(player.duration, 1))
                    Text("\(MusicTime.text(e)) / \(MusicTime.text(player.duration))")
                        .font(.system(size: 9.5)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                }
            }
            .padding(.top, 1)
        } else if let d = t.duration {
            VStack(alignment: .trailing, spacing: 2) {
                MusicHairline(frac: 0)
                Text(MusicTime.text(d)).font(.system(size: 9.5)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
            }
            .padding(.top, 1)
        }
    }

    // MARK: 我的收藏（参考图：左「我喜欢的」大卡约 132 宽，右 3×2 格高 52）

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            MusicHomeHeader(title: "我的收藏", route: MusicRoute.favorites)
            if wide {
                HStack(spacing: 12) {
                    if let openTab {
                        ForEach(entries, id: \.0) { e in entryTile(e, open: openTab, height: 84) }
                    }
                    likedTile(height: 84, compact: true).frame(width: 150)
                }
            } else {
                let gap: CGFloat = 8
                let likedW: CGFloat = min(132, floor(contentW * 0.34))
                let tileH: CGFloat = 52
                HStack(alignment: .top, spacing: 10) {
                    likedTile(height: tileH * 2 + gap, compact: false)
                        .frame(width: likedW)
                    if let openTab {
                        VStack(spacing: gap) {
                            HStack(spacing: gap) { ForEach(entries.prefix(3), id: \.0) { entryTile($0, open: openTab, height: tileH) } }
                            HStack(spacing: gap) { ForEach(entries.suffix(3), id: \.0) { entryTile($0, open: openTab, height: tileH) } }
                        }
                    }
                }
            }
        }
    }

    private func entryTile(_ e: (Int, String, String, String), open: @escaping (Int) -> Void, height: CGFloat) -> some View {
        Button { open(e.0) } label: {
            VStack(spacing: 1) {
                Image(systemName: e.2).font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.white)
                    .frame(height: 21)
                Text(e.1).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Text(e.3).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity).frame(height: height)
            .contentShape(Rectangle())
            .musicHomeGlass(16)
        }
        .buttonStyle(MusicHomeCardPressStyle())
    }

    private func likedTile(height: CGFloat, compact: Bool) -> some View {
        let favs: [MusicTrack] = user.resolve(user.favorites)
        return ZStack(alignment: .bottomTrailing) {
            NavigationLink(value: MusicRoute.favorites) {
                VStack(spacing: compact ? 2 : 4) {
                    MusicLGHeart(size: compact ? 28 : 38)
                    Text("我喜欢的").font(.system(size: compact ? 13 : 14, weight: .semibold)).lineLimit(1)
                    Text("\(MusicLG.count(user.favorites.count)) 首")
                        .font(.system(size: compact ? 11 : 12))
                        .foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                .frame(maxWidth: .infinity).frame(height: height)
                .contentShape(Rectangle())
                .background {
                    MusicHomeGlass(shape: RoundedRectangle(cornerRadius: 20, style: .continuous),
                                   tint: MusicGlassTone.pink.opacity(0.14))
                }
            }
            .buttonStyle(.plain)
            if !compact {
                Button { player.play(favs) } label: { MusicHomePlayCircle() }
                    .buttonStyle(.plain)
                    .disabled(favs.isEmpty)
                    .padding(3)
                    .accessibilityLabel("播放我喜欢的")
            }
        }
    }

    // MARK: 常听艺术家（参考图：头像直径 100，露第 4 个；必须有图，多级兜底）

    @ViewBuilder private var artistsSection: some View {
        let top = topArtists()
        if !top.isEmpty {
            HStack(alignment: .center) {
                Text("常听艺术家").font(.system(size: 20, weight: .bold)).lineLimit(1)
                Spacer()
                if let openTab {
                    Button { withAnimation { openTab(1) } } label: { MusicLGSeeAll() }
                        .buttonStyle(.plain)
                }
            }
            .padding(.top, 22).padding(.bottom, 8)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(top, id: \.name) { a in
                        NavigationLink(value: MusicZoom.artistRoute(a.name, "home")) {
                            VStack(spacing: 5) {
                                // 1.23.289 不再把整个头像复合视图登记为 zoom 来源（真机整圆不可见），
                                // 点进歌手页走普通推入；头像本身改用 MusicCover，保证必然显示
                                MusicHomeArtistAvatar(name: a.name, candidates: a.covers, side: 100)
                                Text(ArtistAlias.display(a.name)).font(.system(size: 14, weight: .medium))
                                    .lineLimit(1).truncationMode(.tail)
                                Text("\(a.plays) 次").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                            }
                            .frame(width: 108)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            .padding(.horizontal, -16)
        }
    }

    private struct ArtistStat { var name: String; var covers: [String]; var plays: Int }

    /// 1.23.288 头像兜底链：已缓存歌手照 → 最常听那首歌的封面 → 任一专辑封面 → 任一曲目封面。
    /// 旧版只取「第一张有封面的专辑」，那张图加载失败 / 还在下载时就是空灰圈
    private func topArtists() -> [ArtistStat] {
        store.artists.compactMap { a -> ArtistStat? in
            let tracks = a.albums.flatMap(\.tracks)
            let n = tracks.reduce(0) { $0 + (user.plays[$1.id] ?? 0) }
            guard n > 0 else { return nil }
            var covers: [String] = []
            func add(_ c: String?) {
                if let c, !c.isEmpty, !covers.contains(c) { covers.append(c) }
            }
            add(ArtistPhotoStore.cachedPhoto(ArtistAlias.canon(a.name)))
            add(tracks.max { (user.plays[$0.id] ?? 0) < (user.plays[$1.id] ?? 0) }?.cover)
            a.albums.forEach { add($0.cover) }
            tracks.forEach { add($0.cover) }
            return ArtistStat(name: a.name, covers: Array(covers.prefix(6)), plays: n)
        }
        .sorted { $0.plays > $1.plays }
        .prefix(15).map { $0 }
    }

    // MARK: 最近添加专辑（参考图：相框外宽 100，露第 4 张；标题旁排序胶囊）

    @ViewBuilder private var recentAlbumsSection: some View {
        let list = recentSort.apply(Array(store.recentAlbums().prefix(15)))
        if !list.isEmpty {
            HStack(alignment: .center, spacing: 10) {
                Text("最近添加专辑").font(.system(size: 20, weight: .bold)).lineLimit(1)
                LockedMenu {
                    Button { player.play(list.flatMap(\.tracks)) } label: { Label("播放这些专辑", systemImage: "play.fill") }
                    Picker("排序", selection: $recentSort) { ForEach(RecentAlbumSort.allCases) { Text($0.rawValue).tag($0) } }
                } label: {
                    Text(recentSort == .added ? "排序" : recentSort.rawValue)
                        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color.white)
                        .padding(.horizontal, 12).frame(height: 28).musicHomeGlassCapsule()
                        .frame(height: 44).contentShape(Rectangle())
                }
                Spacer(minLength: 4)
                NavigationLink(value: MusicRoute.recentAlbums) { MusicLGSeeAll() }
                    .buttonStyle(.plain)
            }
            .padding(.top, 22).padding(.bottom, 8)
            if wide {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 14, alignment: .top)],
                          alignment: .leading, spacing: 16) {
                    ForEach(list) { a in
                        NavigationLink(value: MusicZoom.route(a.id, "recent")) { recentTile(a, outer: nil) }
                            .buttonStyle(MusicHomeAlbumPressStyle(border: true))
                            .lockedContextMenu { MusicAlbumMenu(album: a) }
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(list) { a in
                            NavigationLink(value: MusicZoom.route(a.id, "recent")) { recentTile(a, outer: 100) }
                                .buttonStyle(MusicHomeAlbumPressStyle(border: true))
                                .lockedContextMenu { MusicAlbumMenu(album: a) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                }
                .padding(.horizontal, -16)
            }
        }
    }

    private func recentTile(_ a: MusicAlbum, outer: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            MusicCover(cover: a.cover, size: outer.map { $0 - 10 }, corner: 11, gen: (a.title, a.artist))
                .musicZoomSource(a.id, row: "recent", corner: 11)
                .musicCoverRim(11)
                .padding(5)
                .background { MusicHomeGlass(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
                .padding(.bottom, 4)
            Text(a.title.isEmpty ? "未知专辑" : a.title).font(.system(size: 14, weight: .medium))
                .lineLimit(1).truncationMode(.tail)
            Text(a.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                .lineLimit(1).truncationMode(.tail)
            Text("\(a.tracks.count) 首").font(.system(size: 12)).foregroundStyle(.white.opacity(0.4))
        }
        .frame(width: outer, alignment: .leading)
    }
}

/// 1.23.289 艺术家头像：改用现有 MusicCover（其他页面证明能正常显示）做圆形头像，
/// 渐变 + 首字母垫底。旧版自定义 ZStack + Image scaledToFill + .task 逐个试候选图，
/// 再把整个复合视图登记为 zoom 来源，真机上整圆完全不可见（连垫底渐变都看不到）。
/// 新版结构简单可靠：候选里优先选已缓存的一张，没有就用第一张，MusicCover 自己负责加载；
/// 加载中 / 失败时显示生成封面，垫底渐变保证永远不是空圈。
struct MusicHomeArtistAvatar: View {
    var name: String
    var candidates: [String]
    var side: CGFloat

    private var hue: Double {
        let h = name.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return Double(h % 360) / 360
    }

    /// 优先已在内存缓存里的候选（立刻显示），否则第一张候选交给 MusicCover 加载
    private var cover: String? {
        candidates.first { ArtworkManager.cached($0, .thumb) != nil || ArtworkManager.cached($0, .hero) != nil }
            ?? candidates.first
    }

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.55),
                                                  Color(hue: (hue + 0.14).truncatingRemainder(dividingBy: 1),
                                                        saturation: 0.65, brightness: 0.32)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: side, height: side)
            Text(String(ArtistAlias.display(name).prefix(1)))
                .font(.system(size: side * 0.36, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.9))
            if let cover {
                MusicCover(cover: cover, size: side, corner: side / 2,
                           gen: (ArtistAlias.display(name), ""))
            }
        }
        .frame(width: side, height: side)
        .clipShape(Circle())
        .padding(4)
        .background { MusicHomeGlass(shape: Circle()) }
        .overlay {
            Circle().stroke(LinearGradient(colors: [Color(red: 1, green: 0.55, blue: 0.85).opacity(0.55),
                                                    Color.white.opacity(0.18),
                                                    Color(red: 0.45, green: 0.85, blue: 0.95).opacity(0.5)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
                .padding(1)
        }
        .shadow(color: MusicGlassTone.pink.opacity(0.25), radius: 10)
    }
}

// MARK: Cover Flow（1.23.288 重写，1.23.292 借鉴 CinematicMusicApp v3/v10 手感）
// 旧版问题：初始 pos = 0，左边没有专辑，整排看起来偏右；标题宽度不够被硬截断。
// 新版：中间卡固定约 150pt 居中，从第 3 张起步（左右都有封面），两侧斜放露出，
// 标题居中 + 省略号 + 可缩字号。拖动 / 点侧卡 / 点中间进专辑 / 长按菜单与旧版一致。
// 1.23.292 没有换成 v3 的 ScrollView + scrollTransition + viewAligned 吸附，原因：
// 参考图是「第一张侧卡露出较多、第二张只露边」的非均匀间距（first=0.80 卡宽、之后每张
// 只再走 0.36 卡宽），ScrollView 只能均匀 spacing，做不出这个压缩排布；且中间卡要登记
// zoom 来源、侧卡点按居中、横拖要暂停外层通道翻页（MusicPagerGate），换滚动实现风险大。
// 改为吸收 v3/v10 的吸附手感：速度投影（predictedEndTranslation 估算落点，
// 可甩 1–3 张、小拖动回弹到原位），手指位移与第一张侧卡 1:1 跟随，
// 首尾橡皮筋阻尼，居中卡变化时轻触觉反馈。
// 1.23.295 按用户 Motion 规格定版几何：中间缩放 1.0、左右 0.80、透视旋转 32°、
// Spring response 0.45 / damping 0.82（滑动约 450ms），倒影跟随封面同步变化。

struct MusicHomeFlowHero: View {
    let albums: [MusicAlbum]
    @Binding var current: String?
    /// 全宽（内容宽 + 两边 16）
    var width: CGFloat
    var wide: Bool

    @State private var pos: Int = 2
    @State private var dragX: CGFloat = 0
    @State private var horizontal = false
    @GestureState private var touching = false

    private var card: CGFloat { wide ? 230 : min(150, max(118, width * 0.36)) }
    private var first: CGFloat { card * 0.84 }   // 1.23.295 旋转收至 32° 后侧卡变宽，间距略放避免压住中间卡
    private var step: CGFloat { card * 0.36 }
    private var selected: MusicAlbum? { albums.indices.contains(pos) ? albums[pos] : albums.first }

    var body: some View {
        VStack(spacing: 0) {
            flow
            dots.padding(.top, 2)
            if let a = selected {
                VStack(spacing: 2) {
                    Text(a.title.isEmpty ? "未知专辑" : a.title)
                        .font(.system(size: 19, weight: .semibold))
                        .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.75)
                    Text(ArtistAlias.display(a.artist))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1).truncationMode(.tail)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 32)
                .padding(.top, 8)
                .animation(.easeInOut(duration: 0.25), value: pos)
            }
        }
        .foregroundStyle(Color.white)
        .onAppear { sync(animated: false) }
        .onChange(of: current) { _, _ in sync(animated: true) }
        .onChange(of: albums.map(\.id)) { _, _ in sync(animated: false) }
    }

    /// 拖动时手指与第一张侧卡 1:1 跟随（除数 = first），不再比手指跑得快
    private var center: CGFloat { CGFloat(pos) - dragX / max(first, 1) }
    /// 当前最接近居中的卡（触觉反馈触发用）
    private var nearest: Int { min(max(0, Int(center.rounded())), max(0, albums.count - 1)) }

    private var flow: some View {
        let c = center
        return ZStack(alignment: .top) {
            ForEach(window(c), id: \.self) { i in
                let d: CGFloat = CGFloat(i) - c
                if abs(d) <= 4.5 {
                    flowCard(i, d: d)
                }
            }
        }
        .frame(width: width, height: card + 42, alignment: .top)
        .clipped()
        .contentShape(Rectangle())
        .gesture(dragGesture)
        .sensoryFeedback(.selection, trigger: nearest)
        .onChange(of: touching) { _, t in if !t { endTouch() } }
        .onDisappear { MusicPagerGate.shared.set(false) }
    }

    private func window(_ c: CGFloat) -> [Int] {
        guard !albums.isEmpty else { return [] }
        let mid = Int(c.rounded())
        let lo = max(0, mid - 5), hi = min(albums.count - 1, mid + 5)
        guard lo <= hi else { return [] }
        return Array(lo...hi)
    }

    @ViewBuilder private func flowCard(_ i: Int, d: CGFloat) -> some View {
        let a = albums[i]
        // 1.23.295 用户参数：中间 1.0、左右 0.80，之后每张再小一点
        let scale: CGFloat = abs(d) <= 1 ? 1 - abs(d) * 0.20 : max(0.62, 0.80 - (abs(d) - 1) * 0.06)
        let off: CGFloat = {
            let ad = abs(d)
            let r = ad <= 1 ? ad * first : first + (ad - 1) * step
            return d < 0 ? -r : r
        }()
        let face = MusicHomeFlowCard(album: a, width: card, zoom: i == pos,
                                     rim: Double(max(0, 1 - abs(d) * 1.4)))
        Group {
            if i == pos {
                NavigationLink(value: MusicZoom.route(a.id, "flow")) { face }
                    .buttonStyle(MusicHomeAlbumPressStyle())
                    .lockedContextMenu { MusicAlbumMenu(album: a) }
                    .accessibilityAddTraits(.isSelected)
            } else {
                Button { go(to: i) } label: { face }
                    .buttonStyle(.plain)
            }
        }
        .accessibilityLabel("\(a.title)，\(a.artist)")
        .scaleEffect(scale, anchor: .top)
        // 1.23.295 用户参数：透视旋转 32°（旧 46°），侧卡更正、空间感更真实；倒影在卡内跟随
        .rotation3DEffect(.degrees(Double(min(max(d, -1), 1)) * -32),
                          axis: (x: 0, y: 1, z: 0), perspective: 0.45)
        .offset(x: off, y: card * (1 - scale) * 0.35)
        .opacity(max(0.55, 1 - Double(abs(d)) * 0.10))
        .zIndex(100 - Double(abs(d)))
    }

    private var dots: some View {
        let count = albums.count
        let lo: Int = max(0, min(pos - 2, count - 5))
        let hi: Int = min(count - 1, lo + 4)
        return HStack(spacing: 5) {
            if count > 1, lo <= hi {
                ForEach(lo...hi, id: \.self) { i in
                    let on = i == pos
                    let edge = (i == lo && lo > 0) || (i == hi && hi < count - 1)
                    Capsule()
                        .fill(Color.white.opacity(on ? 0.9 : 0.35))
                        .frame(width: on ? 14 : (edge ? 3 : 4), height: edge && !on ? 3 : 4)
                }
            }
        }
        .frame(height: 6)
        .animation(.easeInOut(duration: 0.25), value: pos)
        .accessibilityHidden(true)
    }

    // 手势：横拖暂停外层翻页；1.23.292 吸附借鉴 v3 viewAligned 的落点感——
    // 用 predictedEndTranslation 做速度投影估算松手后会滑到哪，投影落点决定吸附到哪张：
    // 小拖动回弹原位，正常拖动换 1 张，快速甩动最多 3 张。首尾橡皮筋阻尼。
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { v in
                if !horizontal {
                    guard abs(v.translation.width) > abs(v.translation.height) else { return }
                    horizontal = true
                    MusicPagerGate.shared.set(true)
                }
                let t = v.translation.width
                let atEdge = (pos == 0 && t > 0) || (pos == albums.count - 1 && t < 0)
                // 橡皮筋：越拉越紧（导数从 0.6 衰减），比固定 0.35 倍更像系统滚动
                dragX = atEdge ? (t < 0 ? -1 : 1) * 140 * (1 - exp(-abs(t) / 140)) * 0.6 : t
            }
            .onEnded { v in
                MusicPagerGate.shared.set(false)
                guard horizontal else { return }
                horizontal = false
                // 速度投影：实际位移 + 预测惯性位移的一部分（全用 predicted 会过冲）
                let inertia = v.predictedEndTranslation.width - v.translation.width
                let projected = v.translation.width + inertia * 0.55
                let stepWidth = max(first * 0.9, 1)
                var steps = Int((abs(projected) / stepWidth).rounded())
                // 拖够小半张就换一张（不用拖满整张才吸附），但纯轻触/微拖回弹
                if steps == 0, abs(v.translation.width) > card * 0.22 { steps = 1 }
                steps = min(steps, 3)
                go(to: pos + (projected < 0 ? steps : -steps))
            }
    }

    private func endTouch() {
        MusicPagerGate.shared.set(false)
        if horizontal || dragX != 0 {
            horizontal = false
            withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { dragX = 0 }
        }
    }

    private func go(to i: Int) {
        guard !albums.isEmpty else { return }
        let k = min(max(0, i), albums.count - 1)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
            pos = k
            dragX = 0
        }
        if current != albums[k].id { current = albums[k].id }
    }

    /// 首次 / 列表变化：current 没定就从第 3 张起步，保证左右两侧都有封面露出
    private func sync(animated: Bool) {
        guard !albums.isEmpty else { return }
        if current == nil || !albums.contains(where: { $0.id == current }) {
            let start = min(2, albums.count - 1)
            current = albums[start].id
            pos = start
            return
        }
        let i = albums.firstIndex { $0.id == current } ?? 0
        guard i != pos, dragX == 0 else { return }
        if animated {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { pos = i }
        } else {
            pos = i
        }
    }
}

/// 一张 Cover Flow 卡：玻璃边方框 + 1:1 封面 + 下方倒影
private struct MusicHomeFlowCard: View {
    let album: MusicAlbum
    let width: CGFloat
    let zoom: Bool
    var rim: Double = 0

    private var inset: CGFloat { (width * 0.045).rounded() }
    private var outerR: CGFloat { width * 0.1 }
    private var innerR: CGFloat { max(6, width * 0.1 - inset) }

    var body: some View {
        VStack(spacing: 0) {
            face
            reflection
        }
        .frame(width: width, height: width + 42, alignment: .top)
        .contentShape(Rectangle())
    }

    private var face: some View {
        let side: CGFloat = width - inset * 2
        let shape = RoundedRectangle(cornerRadius: innerR, style: .continuous)
        let img = MusicCover(cover: album.cover, size: side, corner: innerR, gen: (album.title, album.artist))
            .clipShape(shape)
            .overlay { shape.stroke(Color.white.opacity(0.12), lineWidth: 0.8) }
        return Group {
            if zoom {
                img.musicZoomSource(album.id, row: "flow", corner: innerR)
            } else {
                img
            }
        }
        .padding(inset)
        .frame(width: width, height: width)
        .background { glassRim.opacity(rim) }
        .shadow(color: .black.opacity(0.45), radius: 16, y: 12)
    }

    private var glassRim: some View {
        let shape = RoundedRectangle(cornerRadius: outerR, style: .continuous)
        return ZStack {
            shape.fill(Color.white.opacity(0.07))
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.04),
                                               Color(red: 0.65, green: 0.55, blue: 1).opacity(0.12)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            // 参考图玻璃边框：粉→白→蓝高光，亮度克制（旧版白 0.75 太亮显塑料）
            shape.strokeBorder(LinearGradient(colors: [Color(red: 1, green: 0.45, blue: 0.85).opacity(0.50),
                                                       Color.white.opacity(0.28),
                                                       Color(red: 0.40, green: 0.65, blue: 1).opacity(0.45)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
        }
        .shadow(color: Color(red: 0.85, green: 0.40, blue: 0.95).opacity(0.28), radius: 12)
    }

    private var reflection: some View {
        MusicCover(cover: album.cover, size: width - inset * 2, corner: innerR, gen: (album.title, album.artist))
            .scaleEffect(x: 1, y: -1, anchor: .center)
            .frame(width: width - inset * 2, height: 42, alignment: .top)
            .clipped()
            .mask {
                LinearGradient(stops: [.init(color: .white.opacity(0.5), location: 0),
                                       .init(color: .white.opacity(0.18), location: 0.55),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .blur(radius: 0.8)
            .opacity(0.8)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: 听歌排行榜（1.23.288 重写主页版；整页仍用旧 MusicChartSection）
// 数据逻辑与旧版一致：歌曲 / 艺术家 / 专辑 × 本周 / 本月 / 今年 / 全部，前三领奖台 + 4–6 行 + 展开前 20。
// 视觉按参考图：通透椭圆玻璃台（无粉色实心填充），封面 1 号 96 / 2·3 号 80，名次章 28，行高 56。

struct MusicHomeChart: View {
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var period: ChartPeriod = .week
    @State private var kind: ChartKind = .songs
    @State private var expanded = false

    var body: some View {
        let list = entries()
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Text("听歌排行榜").font(.system(size: 20, weight: .bold)).lineLimit(1)
                Image(systemName: "crown.fill").font(.system(size: 16)).foregroundStyle(.yellow)
                    .shadow(color: .yellow.opacity(0.45), radius: 5)
                Spacer(minLength: 8)
                NavigationLink(value: MusicRoute.chart) { MusicLGSeeAll() }.buttonStyle(.plain)
            }
            .padding(.top, 22)
            filters.padding(.top, 10)
            if list.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 28)).foregroundStyle(.white.opacity(0.4))
                    Text("\(period.rawValue)还没有播放记录").font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                    Text("听过的歌会按次数排在这里").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
                }
                .frame(maxWidth: .infinity).padding(.vertical, 26)
                .musicHomeGlass(20).padding(.top, 12)
            } else {
                podium(Array(list.prefix(3))).padding(.top, 16)
                rows(list)
                Text("根据本机的播放记录统计。").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity).padding(.top, 8)
            }
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(ChartKind.allCases) { k in
                    let on: Bool = kind == k
                    Button { kind = k; expanded = false } label: {
                        Text(k.rawValue).font(.system(size: 13.5, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Color.black : Color.white.opacity(0.78))
                            .padding(.horizontal, 15).frame(height: 30)
                            .background {
                                if on { Capsule().fill(Color.white.opacity(0.92)) }
                                else { MusicHomeGlass(shape: Capsule()) }
                            }
                            .frame(height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack(spacing: 0) {
                ForEach(Array(ChartPeriod.allCases.enumerated()), id: \.element.id) { i, p in
                    let on: Bool = period == p
                    if i > 0 {
                        Rectangle().fill(Color.white.opacity(on || period == ChartPeriod.allCases[i - 1] ? 0 : 0.15))
                            .frame(width: 0.5, height: 13)
                    }
                    Button { period = p; expanded = false } label: {
                        Text(p.rawValue).font(.system(size: 13.5, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Color.black : Color.white.opacity(0.72))
                            .padding(.horizontal, 13).frame(height: 27)
                            .background { if on { Capsule().fill(Color.white.opacity(0.92)) } }
                            .frame(height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 3)
            .frame(height: 33)
            .background { MusicHomeGlass(shape: Capsule()) }
            .frame(height: 40)
            .fixedSize()
        }
    }

    // MARK: 领奖台

    /// 1.23.289 领奖台重做：封面 → 台面 → 歌名/歌手 → 名次章，上下分开不重叠。
    /// 旧版台面是 background 垫在整列后面，歌名压在台面边缘、台面像深色实心板；
    /// 新版台面是独立的一层薄玻璃（极淡填充 + 明亮高光描边 + 顶部椭圆面），
    /// 封面后仰站在台面上，歌名在台面下方，名次章在歌名下方正中。
    private func podium(_ top: [ChartEntry]) -> some View {
        let order: [Int] = [1, 0, 2].filter { $0 < top.count }
        return VStack(spacing: 0) {
            // 封面排：1 号最高（皇冠在上），2/3 号低一截，底部对齐站在台面上
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(order, id: \.self) { i in
                    podiumCover(top[i], rank: i + 1)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 2)
            // 台面：薄薄一层通透玻璃，封面下沿压住台面顶部椭圆面
            podiumStage
                .padding(.top, -10)
            // 歌名 / 歌手：台面下方，不与台面重叠
            HStack(alignment: .top, spacing: 6) {
                ForEach(order, id: \.self) { i in
                    VStack(spacing: 1) {
                        Text(top[i].title).font(.system(size: 13, weight: .semibold))
                            .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.8)
                        if !top[i].sub.isEmpty {
                            Text(top[i].sub).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1).truncationMode(.tail)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 2)
            .padding(.top, 8)
            // 名次章：歌名下方正中
            HStack(spacing: 6) {
                ForEach(order, id: \.self) { i in
                    medal(i + 1)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 2)
            .padding(.top, 6)
        }
    }

    private func podiumCover(_ e: ChartEntry, rank: Int) -> some View {
        let first: Bool = rank == 1
        let side: CGFloat = first ? 96 : 80
        let round: Bool = kind == .artists
        let corner: CGFloat = round ? side / 2 : 12
        return VStack(spacing: 0) {
            if first {
                ZStack {
                    Image(systemName: "crown.fill").font(.system(size: 28)).foregroundStyle(
                        LinearGradient(colors: [Color(red: 1, green: 0.85, blue: 0.35),
                                                Color(red: 0.95, green: 0.62, blue: 0.1)],
                                       startPoint: .top, endPoint: .bottom))
                        .shadow(color: .yellow.opacity(0.6), radius: 8)
                    Text("1").font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(Color.black.opacity(0.75)).offset(y: 3)
                }
                .frame(height: 22)
                .offset(y: 6)
                .zIndex(1)
            }
            tap(e) {
                ZStack(alignment: rank == 2 ? .topLeading : .topTrailing) {
                    if !first { rankTag(rank) }
                    MusicCover(cover: e.cover, size: side, corner: corner, gen: (e.title, e.sub))
                        .musicCoverRim(corner)
                        .shadow(color: (first ? MusicGlassTone.pink : Color.black).opacity(0.45),
                                radius: first ? 14 : 8, y: 5)
                }
                // 1.23.289 封面微微后仰站在台面上（参考图）
                .rotation3DEffect(.degrees(-8), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.45)
            }
        }
    }

    private func rankTag(_ rank: Int) -> some View {
        let c: Color = rank == 2 ? Color(white: 0.85) : Color(red: 0.92, green: 0.62, blue: 0.45)
        return Text("\(rank)").font(.system(size: 12, weight: .heavy)).foregroundStyle(Color.white)
            .frame(width: 22, height: 19)
            .background {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(red: 0.14, green: 0.15, blue: 0.28).opacity(0.9))
                    .overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(c.opacity(0.65), lineWidth: 0.8) }
            }
            .rotationEffect(.degrees(rank == 2 ? -8 : 8))
            .offset(x: rank == 2 ? -5 : 5, y: -10)
    }

    private func medal(_ rank: Int) -> some View {
        let c: Color = rank == 1 ? Color(red: 1, green: 0.78, blue: 0.25)
            : (rank == 2 ? Color(white: 0.88) : Color(red: 0.92, green: 0.62, blue: 0.45))
        return ZStack {
            if rank == 1 {
                HStack(spacing: 19) {
                    Image(systemName: "laurel.leading")
                    Image(systemName: "laurel.trailing")
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(c)
                .shadow(color: c.opacity(0.5), radius: 4)
            }
            Text("\(rank)").font(.system(size: 14, weight: .bold)).foregroundStyle(c)
                .frame(width: 28, height: 28)
                .background {
                    Circle().fill(LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.03)],
                                                 startPoint: .top, endPoint: .bottom))
                }
                .overlay { Circle().stroke(c.opacity(rank == 1 ? 0.95 : 0.65), lineWidth: rank == 1 ? 1.4 : 1) }
                .shadow(color: c.opacity(rank == 1 ? 0.45 : 0.2), radius: 5)
        }
        .frame(height: 28)
    }

    /// 通透玻璃台面 + 霓虹光环（1.23.295 按参考图：粉紫左、金色中、蓝右的椭圆光环台，
    /// 封面站在台上、皇冠在封面顶）。极淡填充，绝不是深色实心板——背景要能透出来。
    private var podiumStage: some View {
        // 霓虹横向渐变：左粉紫 → 中金 → 右蓝
        let neon = LinearGradient(stops: [.init(color: Color(red: 1, green: 0.40, blue: 0.85).opacity(0.85), location: 0),
                                          .init(color: Color(red: 1, green: 0.80, blue: 0.35).opacity(0.80), location: 0.5),
                                          .init(color: Color(red: 0.35, green: 0.65, blue: 1).opacity(0.85), location: 1)],
                                  startPoint: .leading, endPoint: .trailing)
        return GeometryReader { g in
            ZStack(alignment: .top) {
                // 台身：薄胶囊，极淡蓝紫填充 + 霓虹描边辉光
                Capsule()
                    .fill(Color(red: 0.30, green: 0.25, blue: 0.75).opacity(0.10))
                    .overlay { Capsule().stroke(neon, lineWidth: 1.4) }
                    .shadow(color: Color(red: 0.85, green: 0.40, blue: 0.95).opacity(0.45), radius: 10)
                    .frame(height: 30)
                    .padding(.top, 8)
                // 中间加高块：同样通透，只有描边和高光
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.04))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(LinearGradient(colors: [Color.white.opacity(0.50), Color.white.opacity(0.12)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    }
                    .frame(width: g.size.width * 0.34, height: 38)
                // 顶部椭圆光环面：封面站的那个面，霓虹环最亮 + 内圈弱环（双环台面感）
                Ellipse()
                    .fill(LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.02)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay { Ellipse().stroke(neon, lineWidth: 1.6) }
                    .overlay { Ellipse().stroke(neon, lineWidth: 1).opacity(0.45).padding(.horizontal, 10).padding(.vertical, 3) }
                    .shadow(color: Color(red: 0.70, green: 0.45, blue: 1).opacity(0.50), radius: 8)
                    .frame(height: 20)
                    .padding(.horizontal, 3)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .top)
        }
        .frame(height: 38)
        .allowsHitTesting(false)
    }

    // MARK: 4 名以后行卡（高 56）

    @ViewBuilder private func rows(_ list: [ChartEntry]) -> some View {
        if list.count > 3 {
            let rest = Array(list.dropFirst(3).prefix(expanded ? 17 : 3))
            VStack(spacing: 8) {
                ForEach(Array(rest.enumerated()), id: \.element.id) { i, e in
                    row(e, rank: i + 4)
                }
            }
            .padding(.top, 12)
            if list.count > 6 {
                Button { withAnimation { expanded.toggle() } } label: {
                    Text(expanded ? "收起" : "展开前 \(min(20, list.count)) 名")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.white)
                        .padding(.horizontal, 20).frame(height: 34).musicHomeGlassCapsule()
                        .frame(height: 42).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            }
        }
    }

    private func row(_ e: ChartEntry, rank: Int) -> some View {
        let round: Bool = kind == .artists
        return HStack(spacing: 8) {
            tap(e) {
                HStack(spacing: 10) {
                    Text("\(rank)").font(.system(size: 16, weight: .medium)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85)).frame(width: 22)
                    MusicCover(cover: e.cover, size: 40, corner: round ? 20 : 8, gen: (e.title, e.sub))
                        .musicCoverRim(round ? 20 : 8)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(e.title).font(.system(size: 15, weight: .medium))
                                .lineLimit(1).truncationMode(.tail)
                            if e.isNew {
                                Text("新上榜").font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.85))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background { Capsule().fill(Color.white.opacity(0.16)) }
                            }
                        }
                        if !e.sub.isEmpty {
                            Text(e.sub).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1).truncationMode(.tail)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(e.count) 次").font(.system(size: 13)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            if kind == .songs {
                Button { player.play(e.tracks) } label: { MusicHomePlayCircle() }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 56)
        .musicHomeGlass(16)
    }

    @ViewBuilder private func tap<V: View>(_ e: ChartEntry, @ViewBuilder _ content: () -> V) -> some View {
        if kind != .songs, let r = e.route {
            NavigationLink(value: r) { content() }.buttonStyle(.plain)
        } else {
            Button { player.play(e.tracks) } label: { content() }.buttonStyle(.plain)
        }
    }

    // MARK: 数据（与旧 MusicChartSection 同逻辑）

    private func entries() -> [ChartEntry] {
        let lib = Dictionary(store.musicTracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var cur: [String: Int] = [:], prev: [String: Int] = [:]
        if let (start, prevStart) = period.window {
            for m in user.playLog {
                if m.at >= start { cur[m.id, default: 0] += 1 }
                else if m.at >= prevStart { prev[m.id, default: 0] += 1 }
            }
        } else {
            cur = user.plays
        }
        let showNew = period != .all
        switch kind {
        case .songs:
            let prevTop = Set(prev.sorted { $0.value > $1.value }.prefix(20).map(\.key))
            return cur.compactMap { id, n -> ChartEntry? in
                guard let t = lib[id] else { return nil }
                return ChartEntry(id: id, title: t.title, sub: t.artist, cover: t.cover, count: n,
                                  seconds: Double(n) * (t.duration ?? 0),
                                  isNew: showNew && !prevTop.contains(id), route: nil, tracks: [t])
            }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.title < $1.title }
            .prefix(20).map { e in
                var e = e
                if let t = e.tracks.first, let c = store.album(t.albumKey)?.cover { e.cover = c }
                return e
            }
        case .artists, .albums:
            func group(_ t: MusicTrack) -> String { kind == .artists ? t.albumArtistName : t.albumKey }
            var counts: [String: (Int, Double, [MusicTrack])] = [:]
            for (id, n) in cur {
                if let t = lib[id] {
                    let k = group(t)
                    var v = counts[k] ?? (0, 0, [])
                    v.0 += n; v.1 += Double(n) * (t.duration ?? 0); v.2.append(t)
                    counts[k] = v
                }
            }
            var pc: [String: Int] = [:]
            for (id, n) in prev { if let t = lib[id] { pc[group(t), default: 0] += n } }
            let prevTop = Set(pc.sorted { $0.value > $1.value }.prefix(20).map(\.key))
            return counts.map { k, v -> ChartEntry in
                let t = v.2[0]
                // 1.23.288 艺术家榜封面同样多级兜底：缓存歌手照 → 最常听曲目 → 任一曲目
                var cover: String? = nil
                if kind == .artists {
                    cover = ArtistPhotoStore.cachedPhoto(ArtistAlias.canon(t.albumArtistName))
                }
                if cover == nil {
                    cover = v.2.max { (cur[$0.id] ?? 0) < (cur[$1.id] ?? 0) }?.cover
                        ?? v.2.first { $0.cover != nil }?.cover
                }
                return ChartEntry(id: k,
                                  title: kind == .artists ? t.albumArtistName : (t.album.isEmpty ? "未知专辑" : t.album),
                                  sub: kind == .artists ? "" : t.albumArtistName,
                                  cover: cover, count: v.0, seconds: v.1,
                                  isNew: showNew && !prevTop.contains(k),
                                  route: kind == .artists ? .artist(MusicEntity.artistID(t.albumArtistName)) : .album(k),
                                  tracks: v.2)
            }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.title < $1.title }
            .prefix(20).map { $0 }
        }
    }
}
