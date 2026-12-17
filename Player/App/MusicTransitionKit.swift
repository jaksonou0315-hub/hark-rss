import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

// 1.23.252 补 音乐专用的转场 / 背景小组件（只给音乐主页、专辑页、歌手页、播放页用；影视 / 有声书 / 播客 / 电台 / 阅读不碰）
// - MusicMotion（MotionEngine）：统一的时长 / 弹簧 / 错开间隔 + 一个归一化插值函数（视差、顶栏收起都用它）
// - ArtworkManager：1.23.252 补 移到 MusicArtworkManager.swift（actor，thumb / hero 两档 + 磁盘 JPEG + 合并并发请求）
// - MusicBlur + AlbumLook.look（BackgroundEngine）：每张封面只生成一次小模糊图（长边 200px，CIGaussianBlur + clampedToExtent，
//   裁回原范围，不出黑边），内存 NSCache + Caches/music-blur 磁盘缓存；主色后台算、内存 + 磁盘缓存；同一张图同时只算一次（点的时候就预取）
// - DynamicAlbumBackground + BackgroundCrossfade：专辑页 / 歌手页 / 播放页共用的背景，两层叠放 0.5 秒交叉淡入，
//   旧图留到新图准备好，版本号保证只有最后一次换图生效
// - MusicZoomGate（TransitionCoordinator 的一部分）：zoom 推入的页面在转场途中不接点击（防止连点在转场中再推一页），返回 / 侧滑不受影响

// MARK: - MotionEngine

enum MusicMotion {
    /// 标题块每一项：淡入 + 上移
    static let fade: Double = 0.3
    /// 标题块各项错开
    static let stagger: Double = 0.06
    /// 上移距离
    static let rise: CGFloat = 10
    /// 歌曲行：标题块开始后 0.3 秒起，每行 0.32 秒，前 12 行每行再错开 30ms
    static let rowStart: Double = 0.3
    static let rowDuration: Double = 0.32
    static let rowStep: Double = 0.03
    /// 背景 / 主色交叉淡入
    static let crossfade: Double = 0.5
    /// 顶栏小播放键出现 / 消失
    static let settle = Animation.easeInOut(duration: 0.2)
    /// 播放 / 暂停键按下回弹
    static let press = Animation.spring(response: 0.28, dampingFraction: 0.5)
    /// 图标切换
    static let swap = Animation.spring(response: 0.32, dampingFraction: 0.62)

    /// v 从 a 走到 b 的进度，夹在 0…1
    static func progress(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
        guard b != a else { return v >= b ? 1 : 0 }
        return min(max((v - a) / (b - a), 0), 1)
    }
    static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
}

extension View {
    /// 标题块 / 分区一次性错开出现：每项 0.3 秒淡入 + 轻微上移，错开 60ms；减弱动态效果时只淡入
    func musicStagger(_ shown: Bool, _ i: Int, _ reduceMotion: Bool = false) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : MusicMotion.rise)
            .animation(.easeOut(duration: MusicMotion.fade).delay(Double(min(max(i, 0), 10)) * MusicMotion.stagger), value: shown)
    }
}

/// 页面上的大标题：随自己在滚动视图里的位置连续缩小、上移、淡出（顶栏小标题同时按进度淡入，两者重叠，不是一隐一显）。
/// 只用 visualEffect，不读滚动状态，滚动时整页不重算
struct MusicHeaderTitle: ViewModifier {
    func body(content: Content) -> some View {
        content.visualEffect { c, proxy in
            let m = proxy.frame(in: .scrollView).minY
            let f = MusicMotion.progress(250 - m, 0, 170)
            return c
                .scaleEffect(1 - 0.22 * f, anchor: .bottom)
                .offset(y: -18 * f)
                .opacity(Double(1 - f))
        }
    }
}

// MARK: - TransitionCoordinator：转场途中不接点击

/// zoom 推入的音乐页在放大途中（约 0.35 秒）不接内容点击，连点不会在转场中途再推一页；
/// 只挡内容区，导航栏返回键和系统左边缘侧滑照常（转场仍可打断）
struct MusicZoomGate: ViewModifier {
    @State private var settled = false
    func body(content: Content) -> some View {
        content
            .allowsHitTesting(settled)
            .task {
                guard !settled else { return }
                try? await Task.sleep(nanoseconds: 350_000_000)
                settled = true
            }
    }
}

// MARK: - ArtworkManager
// 1.23.252 补：原 MusicArtwork（只有内存、解码在 MainActor 上排队、没有磁盘大图缓存）换成 MusicArtworkManager.swift 的
// ArtworkManager actor（thumb / hero 两档 + 磁盘 JPEG + 合并并发请求），大图升级在 MusicCoverFill 里交叉淡入

// MARK: - BackgroundEngine

enum MusicBlur {
    nonisolated(unsafe) private static let ctx = CIContext(options: [.useSoftwareRenderer: false])

    /// 缩到长边 200px 再 CIGaussianBlur（clampedToExtent 避免边缘发黑，裁回原范围）；显示时拉伸铺满，不做逐帧 .blur
    nonisolated static func make(_ img: UIImage) -> UIImage? {
        guard let cg = img.cgImage else { return nil }
        let long = CGFloat(max(cg.width, cg.height, 1))
        let s = min(1, 200 / long)
        let ci = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: s, y: s))
        let f = CIFilter.gaussianBlur()
        f.inputImage = ci.clampedToExtent()
        f.radius = 10
        guard let o = f.outputImage?.cropped(to: ci.extent), let r = ctx.createCGImage(o, from: ci.extent) else { return nil }
        return UIImage(cgImage: r)
    }

    private static var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("music-blur", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    nonisolated static func disk(_ key: String) -> UIImage? {
        let u = dir.appendingPathComponent(Hash.md5(key) + ".jpg")
        guard let i = UIImage(contentsOfFile: u.path) else { return nil }
        return i.preparingForDisplay() ?? i
    }
    nonisolated static func save(_ img: UIImage, _ key: String) {
        let u = dir.appendingPathComponent(Hash.md5(key) + ".jpg")
        Task.detached(priority: .utility) {
            if let d = img.jpegData(compressionQuality: 0.85) { try? d.write(to: u, options: .atomic) }
        }
    }
}

extension AlbumLook {
    /// 一张封面（或歌手图）的背景素材：小模糊图 + 主色
    struct Look: @unchecked Sendable {
        let key: String
        let img: UIImage?
        let pal: AlbumPalette?
    }

    /// 已缓存的（同步，进页面第一帧就能用；只查内存）
    @MainActor static func cachedLook(_ key: String?) -> Look? {
        guard let key, !key.isEmpty, let b = cachedBlur(key) else { return nil }
        return Look(key: key, img: b, pal: AlbumPaletteStore.cached(key))
    }

    /// 拿背景素材：内存 → 磁盘 → 后台生成；同一张图同时只生成一次（ArtworkManager actor 里合并，预取和页面共用）
    @MainActor static func look(_ key: String) async -> Look? {
        guard !key.isEmpty else { return nil }
        if let l = cachedLook(key), l.pal != nil { return l }
        return await ArtworkManager.shared.look(key)
    }

    /// 点格子 / 头像时预取，页面背景和 zoom 同步出现
    @MainActor static func prefetch(_ key: String?) {
        guard let key, !key.isEmpty, cachedLook(key)?.pal == nil, prefetching.insert(key).inserted else { return }
        Task.detached(priority: .userInitiated) {
            _ = await ArtworkManager.shared.look(key)
            await MainActor.run { _ = AlbumLook.prefetching.remove(key) }
        }
    }
    /// 视图 init 会反复调 prefetch：已发起的不再起新任务
    @MainActor private static var prefetching = Set<String>()

    /// 同一份素材另存一个键（歌手页按歌手 ID 存，下次进来照片地址还没查到时也能先用上）
    @MainActor static func remember(_ l: Look, as alias: String) {
        guard !alias.isEmpty, alias != l.key else { return }
        if let i = l.img { setBlur(i, alias) }
        if let p = l.pal { AlbumPaletteStore.put(p, alias) }
    }
}

/// 背景本体（一层）：底色 → 模糊封面（铺满裁切）→ [专辑页才有] 慢速主色流动渐变（低不透明度）
/// → 一道竖向压暗渐变（navy 时换深蓝紫遮罩 + 固定光晕）
/// 1.23.252 补 第五阶段：cinematic 不为 nil 时叠电影级图层（MusicCinematic.swift）：模糊封面跟陀螺仪轻微视差 →
/// 封面 4 色流动 Mesh（替代专辑页原来的流动渐变）→ 漂移光斑（陀螺仪 + 滚动视差）→ 两道遮罩渐变 → 胶片层（Metal 颗粒 / 暗角 / 光扫）
struct DynamicAlbumBackground: View {
    let image: UIImage?
    let accentColor: Color?
    /// 专辑页：传主色，叠一层慢速流动渐变；其他页面 nil
    var flow: AlbumPalette? = nil
    /// false = 流动渐变静止（减弱动态效果 / 页面不可见 / 正在被盖住的那一层）
    var animated = true
    /// 电影级图层用的颜色（三个页面都传）
    var palette: AlbumPalette? = nil
    /// nil = 静态模糊（总开关关 / 自动降级）
    var cinematic: CinematicMode? = nil
    /// 1.23.310 音乐页统一深蓝紫背景：深海军蓝底占主导，封面模糊层降透明度且只顶部渐隐透出，
    /// 深蓝紫遮罩顶 0.32/中 0.52/底 0.78 + 固定亮粉紫/荧光粉/电光蓝/蓝紫光晕，封面颜色不整页染色。
    /// 有声书/播客不传，保持原封面氛围
    var navy = false

    var body: some View {
        let cine = cinematic
        let gyro = cine?.parallax == true && cine?.animated == true
        ZStack {
            if navy {
                LinearGradient(colors: [MusicHomePalette.base, MusicHomePalette.baseDeep],
                               startPoint: .top, endPoint: .bottom)
            } else {
                Color.black
            }
            if let image {
                Color.clear.overlay {
                    Image(uiImage: image).resizable().scaledToFill()
                        .modifier(CinematicGyroShift(depth: 7, on: gyro, zoom: 1.06))
                }.clipped()
                // navy：当前封面模糊只透氛围（有效 alpha 顶 0.40 顶部渐隐，中部以下基本消失），
                // alpha 并入 mask，不再 opacity+mask 双重压暗
                .mask {
                    if navy {
                        LinearGradient(stops: [.init(color: .white.opacity(0.40), location: 0),
                                               .init(color: .white.opacity(0.34), location: 0.30),
                                               .init(color: .white.opacity(0.10), location: 0.55),
                                               .init(color: .clear, location: 0.72)],
                                       startPoint: .top, endPoint: .bottom)
                    } else {
                        Color.white
                    }
                }
            }
            if let cine, cine.mesh, let pal = palette {
                CinematicAmbient(colors: pal.cinematic, animated: cine.animated)
                    .opacity(navy ? (image == nil ? 0.35 : 0.16) : (image == nil ? 0.5 : 0.3))
                if cine.stress {
                    CinematicAmbient(colors: Array(pal.cinematic.reversed()), animated: cine.animated, phase: 37)
                        .opacity(navy ? 0.10 : 0.18)
                        .blendMode(.plusLighter)
                }
            } else if let flow {
                AlbumDynamicGlow(palette: flow, animated: animated)
                    .opacity(navy ? (image == nil ? 0.30 : 0.14) : (image == nil ? 0.45 : 0.24))
            }
            if let cine, cine.blobs, let pal = palette {
                CinematicBlobs(colors: pal.flow, animated: cine.animated, count: cine.stress ? 12 : 3)
                    .modifier(CinematicGyroShift(depth: 16, on: gyro))
                    .modifier(CinematicScrollDepth())
                    .opacity(navy ? (image == nil ? 0.28 : 0.14) : (image == nil ? 0.4 : 0.26))
                    .blendMode(.plusLighter)
            }
            if navy {
                // 深蓝紫遮罩压住封面色 + 固定光晕布局（亮粉紫右上/荧光粉左/电光蓝右/蓝紫左下）
                // 双重遮罩减轻：与主页同一档（顶 0.32/中 0.52/底 0.78），封面 mask 已压过一层
                LinearGradient(stops: [.init(color: MusicHomePalette.baseDeep.opacity(0.32), location: 0),
                                       .init(color: MusicHomePalette.base.opacity(0.52), location: 0.45),
                                       .init(color: MusicHomePalette.base.opacity(0.78), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [MusicHomePalette.neonPinkPurple.color.opacity(0.12), .clear],
                               center: UnitPoint(x: 0.88, y: 0.02), startRadius: 0, endRadius: 340)
                RadialGradient(colors: [MusicHomePalette.accentPink.color.opacity(0.10), .clear],
                               center: UnitPoint(x: -0.05, y: 0.42), startRadius: 0, endRadius: 300)
                RadialGradient(colors: [MusicHomePalette.blue.color.opacity(0.14), .clear],
                               center: UnitPoint(x: 1.05, y: 0.40), startRadius: 0, endRadius: 320)
                RadialGradient(colors: [MusicHomePalette.cyan.color.opacity(0.12), .clear],
                               center: UnitPoint(x: 0.05, y: 0.95), startRadius: 0, endRadius: 280)
            } else {
                // 原两道黑渐变叠加合并为一道（等效压暗不变，少一层全屏渐变）
                LinearGradient(stops: [.init(color: .black.opacity(0.18), location: 0),
                                       .init(color: (accentColor ?? .black).opacity(0.18), location: 0.33),
                                       .init(color: .black.opacity(0.72), location: 0.66),
                                       .init(color: .black.opacity(0.93), location: 0.85),
                                       .init(color: .black, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            if let cine, cine.shader {
                CinematicFilm(animated: cine.animated)
            }
        }
    }
}

/// 专辑页专用：封面 2–3 个颜色慢慢流动（约 40–60 秒一圈），低不透明度；减弱动态效果时静止
struct AlbumDynamicGlow: View {
    let palette: AlbumPalette
    var animated: Bool

    var body: some View {
        let cs = palette.flow
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !animated)) { tl in
            mesh(t: animated ? tl.date.timeIntervalSinceReferenceDate : 0, cs)
        }
    }

    private func mesh(t: Double, _ c: [Color]) -> some View {
        func s(_ k: Double, _ a: Double) -> Float { Float(sin(t * k + a) * 0.16) }
        let pts: [SIMD2<Float>] = [
            [0, 0], [0.5 + s(0.11, 0), 0], [1, 0],
            [0, 0.5 + s(0.09, 1)], [0.5 + s(0.13, 2), 0.5 + s(0.1, 3)], [1, 0.5 + s(0.12, 4)],
            [0, 1], [0.5 + s(0.1, 5), 1], [1, 1]
        ]
        return MeshGradient(width: 3, height: 3, points: pts,
                            colors: [c[0], c[1], c[2],
                                     c[2], c[0], c[1],
                                     c[1], c[2], c[0]],
                            smoothsColors: true)
    }
}

/// 背景交叉淡入：currentImage（下层）+ incoming（上层，.id(key) 换图时淡入 0.5 秒），新图生成 / 解码好之前一直显示旧图；
/// 淡入完成后下层清掉（上层就是新的 current）。版本号 token：只有最后一次换图的结果会显示，过期的加载结果丢掉。
/// 主色在同一层里，所以和图片同步过渡
struct BackgroundCrossfade: View {
    let key: String
    /// 主图拿不到时用它（歌手高清照失败 → 普通照片）
    var fallback: String? = nil
    /// 主图还在准备时，先显示这些键里已缓存的（低清 / 歌手 ID 缓存）
    var interim: [String] = []
    /// 拿到后另存在这个键下（歌手 ID）
    var alias: String? = nil
    /// 专辑页：叠流动渐变
    var flow = false
    /// 1.23.252 补 第五阶段：专辑页 / 歌手页 / 播放页传 true，叠电影级图层（受总开关和自动降级控制）
    var cinematic = false
    /// 1.23.267 交叉淡入时长（有声书 / 播客播放页 0.42 秒，其余照旧 0.5 秒）
    var fade: Double = MusicMotion.crossfade
    /// 1.23.310 音乐页（专辑/歌手/播放）传 true：深蓝紫统一背景，封面只透氛围
    var navy = false
    var onLook: ((AlbumLook.Look) -> Void)? = nil

    @State private var current: AlbumLook.Look?
    @State private var incoming: AlbumLook.Look?
    @State private var token = 0
    @State private var visible = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @AppStorage(CinematicPrefs.master) private var cineOn = true
    @AppStorage(CinematicPrefs.mesh) private var cineMesh = true
    @AppStorage(CinematicPrefs.blobs) private var cineBlobs = true
    @AppStorage(CinematicPrefs.shader) private var cineShader = true
    @AppStorage(CinematicPrefs.parallax) private var cineParallax = true
    @AppStorage(CinematicPrefs.stress) private var cineStress = false

    var body: some View {
        let mode = cineMode
        ZStack {
            if navy { MusicHomePalette.baseDeep } else { Color.black }
            if let c = current { layer(c, live: false, mode: mode) }
            if let n = incoming { layer(n, live: true, mode: mode).id(n.key).transition(.opacity) }
        }
        // 开 / 关 / 降级时各层淡入淡出（不闪）；陀螺仪偏移不在这个值里，不被动画
        .animation(.easeInOut(duration: 0.6), value: mode)
        .modifier(CinematicGyroLease(active: mode?.parallax == true && mode?.animated == true))
        .allowsHitTesting(false)
        .onAppear {
            visible = true
            if cinematic { CinematicEnv.shared.prewarm(); CinematicHUD.shared.sync() }
        }
        .onDisappear {
            visible = false
            // 被盖住 / 离开：丢掉正在淡出的旧层（只留当前这张，回来不闪）
            if incoming != nil { current = nil }
        }
        .task(id: key + "|" + (fallback ?? "")) { await load() }   // 1.23.315 fallback 变化也重载
    }

    /// 电影级图层这一刻的状态：nil = 静态模糊。页面被盖住时图层保留但暂停（animated = false）
    private var cineMode: CinematicMode? {
        guard cinematic, cineOn else { return nil }
        guard CinematicEnv.shared.calm(reduceMotion: reduceMotion, phase: phase) else { return nil }
        return CinematicMode(mesh: cineMesh, blobs: cineBlobs, shader: cineShader, parallax: cineParallax,
                             stress: cineStress, animated: visible)
    }

    private func layer(_ l: AlbumLook.Look, live: Bool, mode: CinematicMode?) -> some View {
        // 原来的专辑页流动渐变：总开关开着但降级时也停（静态模糊）；后台 / 非活跃一律停
        let degraded = cinematic && cineOn && mode == nil
        let flowOn = live && visible && !reduceMotion && phase == .active && !degraded
        // 1.23.315 旧层停电影级动画：交叉淡入时不再两层 Mesh/光斑/胶片同时全帧率跑
        var layerMode = mode
        if !live, var m = layerMode { m.animated = false; layerMode = m }
        return DynamicAlbumBackground(image: l.img, accentColor: l.pal?.main, flow: flow ? l.pal : nil,
                                      animated: flowOn, palette: l.pal, cinematic: layerMode, navy: navy)
    }

    private func load() async {
        token &+= 1
        let my = token
        // 1.23.315 key 空时用 fallback；都空就清掉旧封面回海军蓝底，不残留上一首氛围
        let k = key.isEmpty ? (fallback ?? "") : key
        guard !k.isEmpty else {
            withAnimation(.easeInOut(duration: reduceMotion ? 0 : fade)) {
                incoming = nil
                current = nil
            }
            return
        }
        if let l = AlbumLook.cachedLook(k), l.pal != nil { show(l, my); return }
        if incoming == nil {
            for ik in interim { if let l = AlbumLook.cachedLook(ik) { show(l, my); break } }
        }
        var l = await AlbumLook.look(k)
        if l == nil, let fb = fallback, fb != k, !Task.isCancelled, my == token { l = await AlbumLook.look(fb) }
        guard let l, !Task.isCancelled, my == token else { return }
        show(l, my)
    }

    private func show(_ l: AlbumLook.Look, _ my: Int) {
        if let a = alias { AlbumLook.remember(l, as: a) }
        onLook?(l)
        if incoming?.key == l.key { incoming = l; return }
        current = incoming
        withAnimation(.easeInOut(duration: reduceMotion ? 0 : fade)) {   // 1.23.315 尊重减弱动态
            incoming = l
        } completion: {
            if token == my { current = nil }
        }
    }
}

/// 背景层随滚动 0.2x 平移：只有这个修饰读滚动位置，背景图本身不重画
struct MusicBackdropParallax: ViewModifier {
    let scroll: ArtistHeaderScroll
    func body(content: Content) -> some View {
        content.offset(y: min(max(-scroll.y * 0.2, -160), 40))
    }
}

// MARK: - 实体索引（MusicEntity）

/// 从现有曲库现算的轻量索引（不建数据库）。页面身份只用 ID：专辑 = 专辑 id，歌手 = artistID（别名合并后的主名规整后取哈希），
/// 中文 / 英文 / 日文等写法都是同一个 artistID；图片地址只是素材，不当页面身份。别名合并 / 拆开（ArtistAlias.save）后重建
@MainActor
enum MusicEntity {
    struct Album: Hashable {
        let albumID: String
        let title: String
        let artistID: String
        let artworkURL: String?
        let backdropURL: String?
    }
    struct Artist: Hashable {
        let artistID: String
        let canonicalName: String
        let localizedNames: [String]
        let portraitURL: String?
        let backdropURL: String?
    }
    struct Track: Hashable {
        let trackID: String
        let albumID: String
        let artistID: String
        let artworkURL: String?
    }

    /// artistID → 算 ID 时用的名字（合并前打开的页面也能找回，显示时再 canon 一次）
    private static var seen: [String: String] = [:]
    private static var sig = ""
    private static var artistIdx: [String: Artist] = [:]
    private static var albumIdx: [String: Album] = [:]

    /// 歌手 ID：ArtistAlias.canon(名字) 去空白转小写后的 MD5 前 16 位（稳定，跨启动不变）
    static func artistID(_ name: String) -> String {
        let c = ArtistAlias.canon(name)
        let id = "ar_" + String(Hash.md5(c.trimmed.lowercased()).prefix(16))
        if seen[id] == nil { seen[id] = c }
        return id
    }

    /// 歌手 ID → 现在的主名（页面显示 / 查曲库用）
    static func name(_ artistID: String) -> String {
        rebuildIfNeeded()
        if let n = seen[artistID] { return ArtistAlias.canon(n) }
        if let a = artistIdx[artistID] { return a.canonicalName }
        return artistID
    }

    static func artist(_ id: String) -> Artist? { rebuildIfNeeded(); return artistIdx[id] }
    static func album(_ id: String) -> Album? { rebuildIfNeeded(); return albumIdx[id] }
    static func track(_ id: String) -> Track? {
        guard let t = MusicStore.track(id) else { return nil }
        return Track(trackID: t.id, albumID: t.albumKey, artistID: artistID(t.albumArtistName), artworkURL: t.cover)
    }

    /// 别名合并 / 拆开后调用
    static func invalidate() { sig = "" }

    private static func rebuildIfNeeded() {
        let s = MusicStore.shared
        let now = "\(s.tracks.count)|\(ArtistAlias.shared.map.count)"
        guard now != sig else { return }
        sig = now
        var ar: [String: Artist] = [:]
        var al: [String: Album] = [:]
        for a in s.artists {
            let id = artistID(a.name)
            let photo = ArtistPhotoStore.cachedPhoto(a.name)
            ar[id] = Artist(artistID: id, canonicalName: a.name, localizedNames: ArtistAlias.shared.spellings(of: a.name),
                            portraitURL: photo, backdropURL: ArtistPhotoStore.hiRes(photo) ?? a.albums.first { $0.cover != nil }?.cover)
            for b in a.albums where al[b.id] == nil {
                al[b.id] = Album(albumID: b.id, title: b.title, artistID: id, artworkURL: b.cover, backdropURL: b.cover)
            }
        }
        artistIdx = ar
        albumIdx = al
    }
}

/// 页面路由的转场上下文：来源页、来源 / 目标共享元素 id（系统 zoom 用同一个 id）、原图缓存键（目标页先显示它）
struct MusicNavContext: Hashable {
    var sourcePage: String
    var sourceID: String
    var targetID: String
    var imageKey: String?
}

// MARK: - 播放页「前往专辑 / 艺术家」：先收起播放页，再在当前音乐导航栈里推入

extension Notification.Name {
    static let musicOpenRoute = Notification.Name("hark.musicOpenRoute")
}

/// 栈根的标识（首页导航栈 "home"、音乐搜索 "search"），音乐页通过环境值知道自己在哪个栈
private struct MusicStackIDKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    var musicStackID: String? {
        get { self[MusicStackIDKey.self] }
        set { self[MusicStackIDKey.self] = newValue }
    }
}

@MainActor
enum MusicNav {
    /// 正在显示的音乐页面 → 所在栈
    private static var visible: [UUID: String] = [:]
    static func enter(_ id: UUID, _ stack: String?) { if let stack { visible[id] = stack } }
    static func leave(_ id: UUID) { visible[id] = nil }

    /// 有音乐页面正显示着的栈：收起播放页（共享封面反向缩回迷你条），等收起动画走完再推入；没有就返回 false（调用方退回原来的 sheet）
    static func open(_ route: MusicRoute) -> Bool {
        // 播放页不在覆盖层（有声书 sheet 里中途换成音乐的情况）或当前没有音乐页面：退回原来的 sheet
        guard MusicExpand.shared.isOpen, let stack = visible.values.first else { return false }
        if case .album(let id, _) = route { AlbumLook.prefetch(MusicStore.shared.album(id)?.cover) }
        MusicExpand.shared.collapse()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 380_000_000)
            NotificationCenter.default.post(name: .musicOpenRoute, object: nil, userInfo: ["stack": stack, "route": route])
        }
        return true
    }
}

/// 栈根：收到属于自己的「前往」请求就推入
struct MusicStackRoot: ViewModifier {
    let id: String
    @Binding var path: NavigationPath
    func body(content: Content) -> some View {
        content
            .environment(\.musicStackID, id)
            .onReceive(NotificationCenter.default.publisher(for: .musicOpenRoute)) { n in
                guard n.userInfo?["stack"] as? String == id, let r = n.userInfo?["route"] as? MusicRoute else { return }
                path.append(r)
            }
    }
}

/// 音乐搜索栈根本身也算「正在显示的音乐页面」（只登记到 MusicNav，不影响标签栏搜索范围）
struct MusicNavMark: ViewModifier {
    @Environment(\.musicStackID) private var stack
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content
            .onAppear { MusicNav.enter(id, stack) }
            .onDisappear { MusicNav.leave(id) }
    }
}

/// 播放页环境光呼吸：复用主页能量包络，封面后方亮粉紫光晕加右侧电光蓝光
/// 随播放状态缓慢呼吸（模拟能量，不挂 FFT tap 保杜比/空间音频）。
/// 播放 15fps；暂停包络淡出完停表，非前台/被盖/减弱动态停；只做背景层，不盖内容。
struct MusicEnergyGlow: View {
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var from: Double = 0
    @State private var to: Double = 0
    @State private var start = Date.distantPast
    @State private var visible = true
    @State private var awake = true
    @State private var wakeSeq = 0

    private func envelope(at d: Date) -> Double {
        let p = min(max(d.timeIntervalSince(start) / 1.4, 0), 1)
        let e = p * p * (3 - 2 * p)
        return from + (to - from) * e
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: reduceMotion || phase != .active || !visible || !awake)) { tl in
            let b = MusicAudioEnergy.shared.bands(at: tl.date, playing: player.playing,
                                                  envelope: envelope(at: tl.date),
                                                  reduceMotion: reduceMotion)
            ZStack {
                RadialGradient(colors: [MusicHomePalette.neonPinkPurple.color.opacity(0.10 + 0.07 * b.low), .clear],
                               center: UnitPoint(x: 0.5, y: 0.38), startRadius: 10, endRadius: 320)
                RadialGradient(colors: [MusicHomePalette.blue.color.opacity(0.08 + 0.08 * b.mid), .clear],
                               center: UnitPoint(x: 1.05, y: 0.40), startRadius: 0, endRadius: 320)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { visible = true; from = player.playing ? 1 : 0; to = from; wake() }
        .onDisappear { visible = false }
        .onChange(of: player.playing) { _, p in
            let now = Date()
            from = envelope(at: now)
            to = p ? 1 : 0
            start = now
            wake()
        }
    }

    /// 唤醒呼吸；暂停时 1.6 秒后（包络淡出走完）停表，播放时常开
    private func wake() {
        awake = true
        wakeSeq += 1
        let my = wakeSeq
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if my == wakeSeq, !player.playing { awake = false }
        }
    }
}
