import SwiftUI

// MARK: - 1.23.288 音乐主页重写（参考图 01 / 02 / 03）
// 旧 MusicHomeSections 在真机（440pt）上与参考图（393pt）差距过大：整页棕灰底（HomeStyle.bg）、
// 尺寸按屏宽放大、Cover Flow 从第 0 张起步导致左侧没封面、领奖台粉色实心、常听艺术家空灰圈。
// 本文件是干净重写：固定深蓝紫极光背景 + 蓝紫通透玻璃卡 + 参考图绝对尺寸（440 宽不放大），
// 数据 / 点击 / 路由全部复用 MusicStore / MusicPlayer / MusicUserData 与现有路由。
// MusicHome.swift 只留共用件（听歌排行整页 MusicChartView、最近添加整页等），旧主页本体已于 1.23.299 删除。
// 顶部通道分类 / 导航栏、底部标签栏不动。

// MARK: - Cinematic Neon Glassmorphism 设计系统（1.23.315 定版，用户定义）
// 不是简单渐变背景，而是六层组合，缺一不可：
// 1 动态专辑封面：主页随机封面交叉淡入 1000ms 预载下一张；播放页当前 cover；
//   专辑/歌手封面氛围。封面只在顶部隐约透出人物氛围，深海军蓝占主导，不整页染色。
// 2 环境光：封面主色提取后向色板靠（主页 80%），Canvas 极光 14-19s 缓慢漂移，
//   音频能量模拟呼吸（不挂 FFT tap，保杜比/空间音频），播放渐入暂停渐出。
// 3 霓虹辉光：紫/粉/电光蓝边缘光与卡片高光边、领奖台椭圆光环、主按钮辉光，
//   夜间音乐厅感但克制，辉光分软/热两档（见 MusicGlassTone），不刺眼不盖字。
// 4 3D 空间：Cover Flow 中间正面、两侧 32 度透视旋转缩放纵深，侧卡光学衰减
//   （变暗降饱和代替变透）；领奖台后仰站台；卡片按压下沉景深；滚动差速收缩。
// 5 玻璃材质：真 Liquid Glass 2.0 只做 background，内容在玻璃之上清晰；
//   禁 GlassEffectContainer 包内容卡（309 真机盖字教训）；深蓝紫 tint 防发白。
// 6 景深：海军蓝底 -> 封面模糊层（顶 mask）-> 深蓝紫遮罩 -> 中层极光光晕 ->
//   前景玻璃卡；镜面倒影在专辑下方渐隐模糊加接触影，高级音响展厅地面感。
// 背景有层次不空洞；比例/字体/结构照参考图，不随本系统改动。

// MARK: 背景：随机专辑封面主角 + 弱极光环境光（1.23.295 精细化打磨）
// 1.23.290–293 是蓝紫极光为主、随机封面只做 0.13 透明度纹理；1.23.295 按用户新规格翻过来：
// 随机一张专辑封面全屏放大铺满（Gaussian Blur 等效约 56pt，只提供色彩氛围）做背景主角，
// 上面叠弱极光光晕（Canvas RadialGradient，透明度减半）做环境光，再叠深色渐变遮罩保文字清晰。
// 背景与 Cover Flow 两套独立：切 Cover Flow 背景不跟随，播放切歌也不跟随；
// 首次打开随机一张，每次重新进入主页 / 下拉刷新重新随机（MusicHomeBackdropShuffle 代次），
// 两层交叉切换 1000ms（下一张提前加载好再淡入，背景缩放 1.04→1.0），
// 环境光主色从背景封面提取、1200ms 过渡；音乐库为空 / 无封面用默认极光渐变。
// 背景是固定层（不随滚动），无颜色断层；小尺寸绘制再放大，blur 成本约 1/9，滚动不掉帧。

/// 1.23.316 色板定版（用户从目标图提取，核心不是彩虹色，而是深海军蓝+午夜紫+玫瑰粉+电光蓝）。
/// 比例：55% 深蓝 / 20% 深紫 / 12% 紫 / 8% 粉 / 5% 蓝。
/// 分配：背景深蓝深紫压画面；背景光紫粉造氛围；主按钮粉紫渐变吸睛；
/// 次按钮透明深紫玻璃；文字白+淡紫白；专辑保留原色成视觉中心。
/// 粉不能铺满界面（会廉价），只出现在光晕、按钮、重点交互。
enum MusicHomePalette {
    // 主色调
    static let midnightNavy = Color(red: 0.090, green: 0.098, blue: 0.216)  // #171937 午夜海军蓝 55%
    static let deepPurple = Color(red: 0.106, green: 0.118, blue: 0.200)    // 1.23.383 取消极光：中性深海军蓝（原深紫 #32294E）
    static let twilightPurple = AuroraRGB(r: 0.290, g: 0.220, b: 0.380)     // 1.23.383 降饱和暗梅，只做随机播放渐变尾色
    static let bluePurple = AuroraRGB(r: 0.137, g: 0.165, b: 0.302)         // 1.23.383 中性海军蓝
    // 霓虹强调（克制使用，粉 8% / 蓝 5%）
    static let fluorescentPink = AuroraRGB(r: 0.882, g: 0.357, b: 0.714)    // #E15BB6 荧光粉
    static let electricBlue = AuroraRGB(r: 0.290, g: 0.353, b: 0.541)       // 1.23.383 降饱和钢蓝（原电光蓝）
    // 辅助/文字
    static let mistGrayWhite = Color(red: 0.70, green: 0.70, blue: 0.70)     // 1.23.385 主页文字/数字浅紫改浅灰（真中性灰，原雾紫白 #A19AC1）
    static let textPrimary = Color.white                                     // #FFFFFF
    static let textSecondary = mistGrayWhite                                 // 次要文字/数字：浅灰
    /// 主按钮粉紫渐变（随机播放等重点交互专用，不铺满）
    static var primaryGradient: LinearGradient {
        LinearGradient(colors: [fluorescentPink.color, twilightPurple.color],
                       startPoint: .leading, endPoint: .trailing)
    }
    /// 次按钮/卡片透明深紫玻璃 tint
    /// 主页/音乐玻璃统一 tint：深紫 #32294E 与电光蓝 #3E5EAD 各半混合（不发白、不偏饱和蓝）
    static let glassTint = Color(red: 0.176, green: 0.208, blue: 0.353) // 1.23.383 中性海军蓝玻璃 tint
    // 旧名兼容别名（全工程调用点不动，值已切新色板）：
    // base = 午夜海军蓝（55% 主底），baseDeep = 深紫（20%，与 base 组成蓝→紫纵深）；
    // 霓虹别名 = 荧光粉 #E15BB6 系亮粉紫（光晕在低透明度下仍可见，粉只做光晕/按钮/重点交互）；
    // violet = 暮光紫（12% 氛围），blue = 电光蓝（5%），cyan = 蓝紫（左下冷光，非真青色）
    static let baseDeep = deepPurple
    static let base = midnightNavy
    static let neonPinkPurple = fluorescentPink
    static let neonPurple = AuroraRGB(r: 0.882, g: 0.357, b: 0.714) // 1.23.383 与荧光粉同值，只剩重点交互引用
    static let accentPink = fluorescentPink
    static let violet = twilightPurple
    static let blue = electricBlue
    static let cyan = bluePurple
}

struct AuroraRGB: Equatable {
    var r: Double, g: Double, b: Double
    var color: Color { Color(red: r, green: g, blue: b) }
}

/// 1.23.295 背景随机代次：首次打开随机一张，之后每次重新进入主页 / 下拉刷新 +1 触发换一张。
/// 主页内容（MusicHomeV2.onAppear / 下拉刷新）和背景层不在同一棵子树，用共享状态传代次。
@MainActor
final class MusicHomeBackdropShuffle: ObservableObject {
    static let shared = MusicHomeBackdropShuffle()
    @Published private(set) var generation = 0
    /// 1.23.348 当前镜面 cover：各音乐页统一背景共用同一张，进子页不换图
    @Published var currentCover: String?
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
/// Cover Flow / 播放按钮和顶部通道胶囊按它连续变化（不是阈值跳变）。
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
/// 1.23.296 真机淡到 0.35 仍透字压内容：淡到 0.12 + 背后垫深色毛玻璃底，进度过 0.6 禁用点按，滚回恢复。
struct MusicHomeScrollFade<Content: View>: View {
    var active: Bool
    @ViewBuilder var content: Content
    @ObservedObject private var scroll = MusicHomeScrollState.shared
    var body: some View {
        let p = active ? scroll.progress : 0
        content
            .background {
                MusicHomeGlass(shape: Capsule(), tint: Color.black.opacity(0.55), clear: false)
                    .padding(.horizontal, -8).padding(.vertical, -4)
                    .opacity(p)
            }
            .opacity(1 - 0.88 * p)
            .allowsHitTesting(p < 0.6)
    }
}

/// 1.23.344 滚动收缩隔离：只有这个小包装订阅滚动进度，MusicHomeV2 本体不订阅。
/// 旧版进度量化 0.01（每滚约 1.8pt 发布一次）触发整页 body 重算——flowAlbums 排序洗牌、
/// topArtists 全曲库扫描、排行榜 entries、recentAlbums 排序全在滚动帧里跑，是主页卡顿主因。
/// 现在滚动帧只改 hero / 播放按钮的 scale/offset/opacity（纯变换，不重排不重算数据）。
struct MusicHomeShrink<Content: View>: View {
    var hero: Bool
    @ViewBuilder var content: Content
    @ObservedObject private var scroll = MusicHomeScrollState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let p = scroll.progress
        let shrink = reduceMotion ? 0 : p
        content
            .scaleEffect(hero ? 1 - 0.22 * shrink : 1 - 0.06 * shrink, anchor: .top)
            .offset(y: hero ? -26 * shrink : -16 * shrink)
            .opacity(hero ? 1 - 0.85 * p : 1 - 0.45 * p)
            .allowsHitTesting(!hero || p < 0.7)
    }
}

/// 1.23.361 毛玻璃雾面层，1.23.386 减轻：白雾收一档让封面轮廓透出来，
/// 中段补一层淡淡深压保白字 / 浅灰次要字对比，顶部 / 底部压深保状态栏与底部文字。
/// 静态渐变不跑 Material 逐帧采样，滚动不掉帧。音乐页统一背景 / 专辑 / 歌手共用同一层
struct MusicFrostedVeil: View {
    var body: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .white.opacity(0.08), location: 0),
                                   .init(color: .white.opacity(0.04), location: 0.45),
                                   .init(color: .white.opacity(0.01), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [.init(color: MusicHomePalette.baseDeep.opacity(0.20), location: 0),
                                   .init(color: MusicHomePalette.baseDeep.opacity(0.12), location: 0.25),
                                   .init(color: MusicHomePalette.baseDeep.opacity(0.14), location: 0.72),
                                   .init(color: MusicHomePalette.baseDeep.opacity(0.34), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 1.23.361 音乐页统一背景改毛玻璃 + 放大专辑，1.23.386 减轻模糊：随机专辑封面放大铺满整屏，
/// 主层轻模糊能看到大概封面轮廓（不再是重模糊色块），底层放大强模糊做晕开 + 白雾面纱；
/// 无极光光带 / 光幕 / 动态 Canvas / 镜面光泽，主页与全部子页面同一套静态实现。
/// 曲库空 / 无封面时露出深海军蓝底 + 中性白晕垫底，同样压一层雾面
struct MusicHomeBackdrop: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                LinearGradient(colors: [MusicHomePalette.base, MusicHomePalette.baseDeep],
                               startPoint: .top, endPoint: .bottom)
                // 无封面垫底色晕（有封面时被毛玻璃封面盖住）
                RadialGradient(colors: [Color.white.opacity(0.10), .clear],
                               center: UnitPoint(x: 0.85, y: 0.05), startRadius: 0, endRadius: w * 0.85)
                RadialGradient(colors: [Color.white.opacity(0.07), .clear],
                               center: UnitPoint(x: 0.02, y: 0.55), startRadius: 0, endRadius: w * 0.80)
                RadialGradient(colors: [Color.white.opacity(0.05), .clear],
                               center: UnitPoint(x: 0.60, y: 0.95), startRadius: 0, endRadius: w * 0.90)
                MusicHomeRandomBackdrop(width: w, height: h)
                MusicFrostedVeil()
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 1.23.295 背景主角：随机专辑封面全屏放大铺满 + Gaussian Blur + 主色环境光。
/// 与 Cover Flow / 当前播放两套独立：切 Cover Flow、切歌都不跟随；首次打开随机一张，
/// 每次重新进入主页 / 下拉刷新重新随机（MusicHomeBackdropShuffle.generation）。
/// 1.23.298 真机反馈「背景完全没变」后重写保证必然可见，排查结论：
/// ① 封面加载路径与 MusicCover 完全相同（ArtworkManager.image(.thumb)，本地文件名/网络地址都认），
///    Cover Flow 封面能显示说明 cover 格式没问题；
/// ② 真正可疑的是旧 rotate() 的 rotating 布尔守卫 + .task(id:) 取消互相吞：
///    代次变化时新 task 进 rotate 被守卫挡回、旧 task 被取消后 loadRandom 返回 nil，
///    两边都没人再重试，layers 永远为空，只剩底色+极光（整页深灰紫）；
/// ③ 候选逐个串行 await，网络封面（Emby 等）一张慢/失败要等满 20s 超时才试下一张；
/// ④ 0.34 小尺寸 + scaleEffect 放大图层结构脆弱。
/// 修法：序号（seq）代替布尔守卫、后到者胜不互相吞；候选优先已在内存缓存的封面（立刻显示），
/// 未缓存的并发竞速取第一个成功的（6s 超时兜底）；候选池专辑封面 + 曲目封面；
/// 图层 cover 放大铺满整屏 + 镜面贴图光泽（1.23.338，轻雾化 blur 3 仍看得清图）；
/// 两层显式共存交叉淡入、旧层延时移除；遮罩再减、封面提亮提饱和。
/// 曲库空 / 无封面 / 都加载失败时不显示、回默认极光渐变。减弱动态效果直接换图。
struct MusicHomeRandomBackdrop: View {
    var width: CGFloat
    var height: CGFloat
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var shuffle = MusicHomeBackdropShuffle.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var layers: [Layer] = []
    /// 提前加载好的下一张（换背景时直接淡入，不等解码、不闪烁）
    @State private var preloaded: Layer?
    /// 换背景序号：每次 rotate +1，await 回来序号变了就丢弃结果（后到者胜，不用布尔守卫）
    @State private var seq = 0
    @State private var preloading = false

    private struct Layer: Identifiable {
        var id = UUID()
        var cover: String
        var image: UIImage
    }

    var body: some View {
        ZStack {
            ForEach(layers) { layer in
                MusicHomeBackdropLayer(image: layer.image, width: width, height: height)
                    .transition(.opacity)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        // 首次 / 重新进入 / 下拉刷新（代次变化）换一张；曲库从空加载完（isEmpty 翻转）补一张。
        // 只跟 isEmpty 不跟 albums.count，避免扫描中数量变化反复重随机
        .task(id: "\(shuffle.generation)-\(store.albums.isEmpty)") { await rotate() }
    }

    /// 随机换一张：优先用预载好的；没有就现加载（缓存优先 + 并发竞速）。
    /// 没候选 / 都失败：已有背景就保留（别清掉），没有才回默认极光。
    private func rotate() async {
        seq += 1
        let my = seq
        // 1.23.348 新页面首次出现：先用当前共用镜面 cover（多半已在缓存），与主页同一张图
        if layers.isEmpty, let cur = shuffle.currentCover {
            if let img = ArtworkManager.cached(cur, .thumb) ?? ArtworkManager.cached(cur, .hero) {
                let layer = await frostedLayer(cover: cur, image: img)
                guard my == seq else { return }
                show(layer)
                Task { await preload() }
                return
            }
            if let img = await ArtworkManager.shared.image(cur, .thumb) {
                let layer = await frostedLayer(cover: cur, image: img)
                guard my == seq else { return }
                show(layer)
                Task { await preload() }
                return
            }
        }
        if let next = preloaded, next.cover != layers.last?.cover {
            preloaded = nil
            show(next)
            Task { await preload() }
            return
        }
        preloaded = nil
        guard let layer = await loadRandom(excluding: layers.last?.cover) else { return }
        guard my == seq else { return }
        show(layer)
        Task { await preload() }
    }

    private func show(_ layer: Layer) {
        if shuffle.currentCover != layer.cover { shuffle.currentCover = layer.cover }
        if reduceMotion || layers.isEmpty {
            if reduceMotion { layers = [layer] }
            else { withAnimation(.easeInOut(duration: 1.0)) { layers = [layer] } }
        } else {
            // 新旧两层显式共存交叉淡入 1000ms，旧层延时移除（不靠 transition 替换猜动画）
            let old = layers
            withAnimation(.easeInOut(duration: 1.0)) { layers = old + [layer] }
            Task {
                try? await Task.sleep(for: .seconds(1.1))
                if layers.count > 1, layers.last?.id == layer.id { layers = [layer] }
            }
        }
    }

    /// 显示后提前加载下一张随机封面，下次换背景零等待（独立 Task，不占 rotate）
    private func preload() async {
        guard preloaded == nil, !preloading else { return }
        preloading = true
        let layer = await loadRandom(excluding: layers.last?.cover)
        preloading = false
        // 在途期间已换过背景：这张若与当前同封面就丢弃，不占预载位
        if preloaded == nil, layer?.cover != layers.last?.cover { preloaded = layer }
    }

    /// 候选池：专辑封面 + 曲目封面去重。先扫内存缓存（thumb/hero 任一命中立刻用，
    /// Cover Flow 显示过的封面都在缓存里，必然有图）；都没有才并发竞速加载最多 8 张，
    /// 第一个成功就用，6 秒还没成功就放弃这一轮（图进缓存后下一轮命中）。
    private func loadRandom(excluding: String?) async -> Layer? {
        var pool: [String] = []
        var seen = Set<String>()
        for c in store.albums.compactMap(\.cover) + store.musicTracks.compactMap(\.cover) {
            guard !c.isEmpty, c != excluding, seen.insert(c).inserted else { continue }
            pool.append(c)
        }
        guard !pool.isEmpty else { return nil }
        let shuffled = pool.shuffled()
        for cover in shuffled {
            if let img = ArtworkManager.cached(cover, .thumb) ?? ArtworkManager.cached(cover, .hero) {
                return await frostedLayer(cover: cover, image: img)
            }
        }
        let tries = Array(shuffled.prefix(8))
        enum LoadResult { case layer(Layer), failed, timeout }
        let raced: Layer? = await withTaskGroup(of: LoadResult.self) { group in
            for cover in tries {
                group.addTask {
                    if let img = await ArtworkManager.shared.image(cover, .thumb) {
                        return .layer(Layer(cover: cover, image: img))
                    }
                    if let img = await ArtworkManager.shared.image(cover, .hero) {
                        return .layer(Layer(cover: cover, image: img))
                    }
                    return .failed
                }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(6))
                return .timeout
            }
            var failed = 0
            for await r in group {
                switch r {
                case .layer(let layer):
                    group.cancelAll()
                    return layer
                case .timeout:
                    group.cancelAll()
                    return nil
                case .failed:
                    failed += 1
                    if failed >= tries.count { group.cancelAll(); return nil }
                }
            }
            return nil
        }
        guard let raced else { return nil }
        return await frostedLayer(cover: raced.cover, image: raced.image)
    }

    /// 1.23.386 背景图改用原封面（thumb）：不再换 AlbumLook 200px 预模糊小图拉伸成重模糊色块，
    /// 模糊程度交给图层两档 .blur 控制（主层轻、晕开层强），能看到大概封面轮廓
    private func frostedLayer(cover: String, image: UIImage) async -> Layer {
        Layer(cover: cover, image: image)
    }
}

/// 1.23.386 主页背景封面层（同播放页 382 两档做法）：底层放大更多、强模糊做晕开，
/// 颜色向四周晕染；主层轻模糊（blur 12）放大铺满，能看到大概封面轮廓，不重度糊成色块；
/// 边缘径向渐隐进深底收边。先放大再模糊，模糊的透明边缘裁在屏外不露边。
/// 白雾面纱在 MusicHomeBackdrop 上层统一压；静态不动画（换图靠外层交叉淡入）
struct MusicHomeBackdropLayer: View {
    var image: UIImage
    var width: CGFloat
    var height: CGFloat
    /// 1.23.390 播放页标准档位可调（默认主页 386 档：主层 1.12/blur12、晕开 1.45/blur32；
    /// 播放页 382 档：主层 1.18/blur15、晕开 1.5/blur36）
    var mainScale: CGFloat = 1.12
    var mainBlur: CGFloat = 12
    var bleedScale: CGFloat = 1.45
    var bleedBlur: CGFloat = 32

    var body: some View {
        ZStack {
            poster(scale: bleedScale, blur: bleedBlur, opacity: 0.90)
            poster(scale: mainScale, blur: mainBlur, opacity: 0.96)
            // 边缘渐隐：中心透出封面，四周晕进深底（晕开感的收边）
            RadialGradient(colors: [Color.clear, MusicHomePalette.baseDeep.opacity(0.38)],
                           center: UnitPoint(x: 0.5, y: 0.38), startRadius: width * 0.30, endRadius: width * 1.35)
        }
        .frame(width: width, height: height)
        .clipped()
    }

    private func poster(scale: CGFloat, blur: CGFloat, opacity: Double) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: width, height: height)
            .clipped()
            .scaleEffect(scale)
            .blur(radius: blur)
            .saturation(1.08)
            .opacity(opacity)
            .frame(width: width, height: height)
            .clipped()
    }
}

/// 1.23.387 指定封面版主页背景（收藏专辑页用）：同一套放大封面轻模糊 + 晕开 + 白雾面纱，
/// 但封面由调用方指定（收藏专辑里面的封面），不随机曲库；无封面时中性深海军蓝底 + 白晕
struct MusicCoverBackdrop: View {
    var cover: String?
    /// 1.23.390 true = 播放页 382 标准（中度模糊 + 晕开 + 上轻下重深压，无白雾面纱）；
    /// false = 主页 386 标准（轻模糊 + 晕开 + 白雾面纱，收藏专辑页用）
    var playerStyle = false
    @State private var image: UIImage?
    @State private var loadedCover: String?

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                LinearGradient(colors: [MusicHomePalette.base, MusicHomePalette.baseDeep],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Color.white.opacity(0.10), .clear],
                               center: UnitPoint(x: 0.85, y: 0.05), startRadius: 0, endRadius: w * 0.85)
                RadialGradient(colors: [Color.white.opacity(0.07), .clear],
                               center: UnitPoint(x: 0.02, y: 0.55), startRadius: 0, endRadius: w * 0.80)
                if let image, loadedCover == cover {
                    if playerStyle {
                        MusicHomeBackdropLayer(image: image, width: w, height: h,
                                               mainScale: 1.18, mainBlur: 15,
                                               bleedScale: 1.5, bleedBlur: 36)
                    } else {
                        MusicHomeBackdropLayer(image: image, width: w, height: h)
                    }
                }
                if playerStyle {
                    // 播放页同款深压：顶部轻、底部重，托白字与浅灰次要字
                    LinearGradient(stops: [
                        Gradient.Stop(color: Color.black.opacity(0.22), location: 0),
                        Gradient.Stop(color: Color.black.opacity(0.10), location: 0.35),
                        Gradient.Stop(color: Color.black.opacity(0.34), location: 0.62),
                        Gradient.Stop(color: MusicHomePalette.baseDeep.opacity(0.62), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                } else {
                    MusicFrostedVeil()
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: cover) { await load() }
    }

    private func load() async {
        guard let cover, !cover.isEmpty else { image = nil; loadedCover = nil; return }
        if let img = ArtworkManager.cached(cover, .thumb) ?? ArtworkManager.cached(cover, .hero) {
            image = img; loadedCover = cover; return
        }
        let img = await ArtworkManager.shared.image(cover, .thumb)
        guard !Task.isCancelled else { return }
        if let img { image = img; loadedCover = cover }
    }
}

/// 1.23.361 音乐页统一背景：与主页同一张放大专辑封面（386 轻模糊 + 晕开，主页子页一致）。
/// 歌手详情 / 专辑详情与单曲 EP / 播放页保留各自海报，不用这个
struct MusicUnifiedBackdrop: View {
    var body: some View { MusicHomeBackdrop() }
}

/// 1.23.288 音乐背景整屏铺在音乐通道后面，跟着分页左右滑（同有声书 / 电台页的做法）；
/// 1.23.361 全部音乐标签统一放大专辑背景（同一张封面，主页子页无差别）
struct MusicHomeChannelBackdrop: View {
    var index: Int?
    var on: Bool
    /// 1.23.390 歌手页指定歌手图（人物照优先、封面兜底）：非空时背景换播放页标准 + 这张图，
    /// 不再用主页随机专辑封面；其他标签传 nil 照旧
    var artistCover: String? = nil
    @ObservedObject private var drift = MusicChannelDrift.shared

    var body: some View {
        if on, let index, drift.width > 0 {
            let d: CGFloat = CGFloat(index) - drift.position
            if abs(d) < 1 {
                Group {
                    if let artistCover, !artistCover.isEmpty {
                        MusicCoverBackdrop(cover: artistCover, playerStyle: true)
                    } else {
                        MusicHomeBackdrop()
                    }
                }
                .offset(x: d * drift.width)
            }
        }
    }
}

/// 静态色板背景：与主页同一色板（海军蓝→深紫底 + 亮粉紫/荧光粉/电光蓝/蓝紫光晕），
/// 静态 RadialGradient 不跑动画。1.23.348 起歌手列表已改统一镜面背景，
/// 本体只供 MusicBackdrop 垫底/sheet 用
struct MusicArtistListBackdrop: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                LinearGradient(colors: [MusicHomePalette.base, MusicHomePalette.baseDeep],
                               startPoint: .top, endPoint: .bottom)
                glow(Color.white, 0.08, x: 0.88, y: 0.02, r: w * 0.85)
                glow(Color.white, 0.05, x: -0.08, y: 0.38, r: w * 0.75)
                glow(Color.white, 0.06, x: 1.08, y: 0.42, r: w * 0.80)
                glow(Color.white, 0.04, x: 0.05, y: 0.92, r: w * 0.70)
                glow(Color.white, 0.05, x: 0.55, y: 0.72, r: w * 0.90)
                MusicFrostedVeil()   // 1.23.361 垫底 / sheet 同步毛玻璃雾面
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func glow(_ c: Color, _ a: Double, x: CGFloat, y: CGFloat, r: CGFloat) -> some View {
        RadialGradient(colors: [c.opacity(a), c.opacity(a * 0.35), .clear],
                       center: UnitPoint(x: x, y: y), startRadius: 0, endRadius: r)
    }
}

// MARK: Liquid Glass 2.0 主页玻璃（1.23.297 全部真 glassEffect，不再 ultraThinMaterial 模拟）
// 大卡片 Glass.clear（通透、背景封面/极光折射透出），胶囊/圆钮 Glass.regular + interactive
// （按压真玻璃形变）；tint 默认深蓝紫与参考图同色系，粉色场景传粉 tint。
// iOS 26 以下退回原 Material 模拟（ultraThinMaterial + 蓝紫叠层 + 粉蓝高光边）。

struct MusicHomeGlass<S: Shape>: View {
    var shape: S
    var tint: Color? = nil
    /// true = Glass.clear 大卡片；false = Glass.regular 胶囊/圆钮
    var clear: Bool = true
    var interactive: Bool = false
    /// 1.23.391 领奖台透明光滑玻璃不要任何线段：rim=false 时不画高光描边
    var rim: Bool = true

    private var glassTint: Color {
        // 默认深紫+电光蓝混合 tint（色板 token），与子页 MusicGlassSurface 同一档
        tint ?? MusicHomePalette.glassTint.opacity(0.14)
    }

    var body: some View {
        base
            .overlay {
                if rim {
                    // 边框粉→白→蓝高光渐变、亮度克制（约 12%→5%），玻璃更通透不塑料
                    // 1.23.315 高光边向子页靠拢一半（粉 0.28/白 0.16/蓝 0.24），两套玻璃质感汇合
                    shape.stroke(LinearGradient(colors: [Color.white.opacity(0.42),
                                                         Color.white.opacity(0.16),
                                                         Color.white.opacity(0.28)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                }
            }
            .shadow(color: Color.black.opacity(0.28), radius: 10, y: 5)
    }

    @ViewBuilder private var base: some View {
        if #available(iOS 26.0, *) {
            // 1.23.322 全部透明清玻璃，极光透过卡片清晰可见
            Color.clear.glassEffect(Glass.clear.tint(glassTint).interactive(interactive), in: shape)
        } else {
            // 旧系统回退与真玻璃同 tint：深紫+电光蓝压住 material，不发白
            ZStack {
                shape.fill(.ultraThinMaterial).opacity(0.22)
                shape.fill(MusicHomePalette.glassTint.opacity(0.16))
                shape.fill(LinearGradient(colors: [Color.white.opacity(0.07), Color.white.opacity(0.015),
                                                   Color.white.opacity(0.05)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                if let tint { shape.fill(tint) }
            }
        }
    }
}

extension View {
    /// 1.23.288 主页玻璃卡
    func musicHomeGlass(_ r: CGFloat = 18, tint: Color? = nil) -> some View {
        background { MusicHomeGlass(shape: RoundedRectangle(cornerRadius: r, style: .continuous), tint: tint) }
    }
    func musicHomeGlassCapsule(tint: Color? = nil) -> some View {
        background { MusicHomeGlass(shape: Capsule(), tint: tint, clear: false, interactive: true) }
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
            .offset(y: pressed && !reduceMotion ? 2 : 0)   // 1.23.315 压入玻璃：变小加下沉加影收缩
            .brightness(pressed ? 0.03 : 0)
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
            .offset(y: pressed && !reduceMotion ? 1 : 0)
            .brightness(pressed ? 0.03 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.75), value: pressed)
    }
}

/// 主页播放小圆钮（1.23.333 统一行卡播放钮 26，触摸区 36；1.23.347 继续听传 22 收小）
struct MusicHomePlayCircle: View {
    var icon = "play.fill"
    var size: CGFloat = MusicLG.rowPlay
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: size, height: size)
            .background { MusicHomeGlass(shape: Circle(), clear: false, interactive: true) }
            .frame(width: size + 10, height: size + 10)
            .contentShape(Circle())
    }
}

/// 分区标题：字阶 19pt 粗（主页字阶 26 标题/19 分区/16 Cover 标题/15 正文按钮/13 次标题/12 说明/11 脚注/10 角标） + 右边「查看全部 ›」
private struct MusicHomeHeader<Dest: Hashable>: View {
    var title: String
    var route: Dest?
    var body: some View {
        HStack(alignment: .center) {
            Text(title).font(.system(size: 19, weight: .bold)).lineLimit(1)
            Spacer()
            if let route {
                NavigationLink(value: route) { MusicLGSeeAll() }
                    .buttonStyle(.plain)
            }
        }
        .padding(.top, 12).padding(.bottom, 5)   // 1.23.351 分区间距/标题到内容收紧照参考图紧凑密度
    }
}

// MARK: 主页内容区（Cover Flow → 随机/全部播放 → 继续听 → 我的收藏 →
// 听歌排行榜 → 常听艺术家 → 最近添加专辑 → 地区）

struct MusicHomeV2: View {
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    // 1.23.344 不订阅滚动进度（MusicHomeShrink 隔离），滚动帧不重算整页
    @State private var flowCache = MusicDerivedCache<[MusicAlbum]>()
    @State private var artistCache = MusicDerivedCache<[ArtistStat]>()
    @State private var recentCache = MusicDerivedCache<[MusicAlbum]>()
    @State private var flowId: String?
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize
    private var wide: Bool { MusicLayout.wide(mWidth, hSize) }
    @AppStorage(RecentAlbumSort.key) private var recentSort: RecentAlbumSort = .added
    /// 收藏六格：切到音乐页对应标签（与旧版同一组入口）
    var openTab: ((Int) -> Void)? = nil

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
        VStack(alignment: .leading, spacing: 0) {
            // 1.23.323 自绘「音乐」标题/搜索/⋯ 已取消（系统导航顶部已有），内容直接从 Cover Flow 开始上移不留空白
            // 1.23.344 滚动收缩走 MusicHomeShrink 隔离订阅，数值与旧版一致
            if !flow.isEmpty {
                MusicHomeShrink(hero: true) {
                    MusicHomeFlowHero(albums: flow, current: $flowId, width: contentW + 32, wide: wide)
                        .padding(.horizontal, -16)
                }
            }
            MusicHomeShrink(hero: false) {
                playButtons(all)
                    .padding(.top, flow.isEmpty ? 0 : 8)
            }
            continueSection
            favoritesSection
            if wide {
                HStack(alignment: .top, spacing: 16) {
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

    /// 轮播：每次打开随机 20 张（同一次运行内顺序不变，与旧版一致）
    /// 1.23.344 缓存：旧版每次 body 都全专辑排序+洗牌（1750 张），现按曲库规模指纹缓存
    private func flowAlbums() -> [MusicAlbum] {
        let key = MusicLibKey.mix([store.albums.count, store.musicTracks.count,
                                   store.albums.first?.id.hashValue ?? 0, store.albums.last?.id.hashValue ?? 0])
        return flowCache.get(key) {
            Array(LaunchShuffle.shuffled(store.albums.sorted { $0.id < $1.id }, salt: 2).prefix(20))
        }
    }

    // MARK: 随机播放 / 全部播放（1.23.334 与专辑/歌手统一 MusicLGPlayPair：高 38 压扁、
    // 随机粉紫渐变+辉光、全部播放透明深紫玻璃、两颗等宽间距 12）

    private func playButtons(_ all: [MusicTrack]) -> some View {
        MusicLGPlayPair(playTitle: "全部播放", shuffleTitle: "随机播放",
                        disabled: all.isEmpty, shuffleFirst: true,
                        onPlay: { player.play(all) },
                        onShuffle: { player.play(all, shuffled: true) })
        .frame(maxWidth: 520)
        .padding(.horizontal, wide ? 20 : max(20, floor(contentW * 0.07)))
        .frame(maxWidth: .infinity)
    }

    // MARK: 继续听（1.23.384 歌名 15/歌手 10/时长 8.5，卡面压暗保对比；347 自动缩字、播放钮 22；高 54，封面 36）

    @ViewBuilder private var continueSection: some View {
        let cols: Int = wide ? 3 : 2
        let list = Array(user.resolve(user.recent).filter { store.kind(of: $0) == .music }.prefix(cols * 2))
        if !list.isEmpty {
            MusicHomeHeader(title: "继续听", route: MusicRoute.recent)
            let gap: CGFloat = 7
            let cardW: CGFloat = floor((contentW - gap * CGFloat(cols - 1)) / CGFloat(cols))
            let grid: [GridItem] = Array(repeating: GridItem(.fixed(cardW), spacing: gap), count: cols)
            GlassGroup(spacing: gap) {
                LazyVGrid(columns: grid, alignment: .leading, spacing: gap) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                        continueCard(t, list: list, index: i, width: cardW)
                    }
                }
            }
        }
    }

    private func continueCard(_ t: MusicTrack, list: [MusicTrack], index i: Int, width: CGFloat) -> some View {
        let now: Bool = player.current?.id == t.id
        return Button { player.play(list, start: i) } label: {
            HStack(spacing: 7) {
                MusicCover(cover: t.cover, size: MusicLG.rowCover, corner: 9, gen: (t.title, t.artist)).musicCoverRim(9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.system(size: 15, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.6).allowsTightening(true)
                        .foregroundStyle(now ? MusicGlassTone.pink : Color.white)
                    // 1.23.350 歌手名缩小一档并提亮：雾紫白在亮粉紫卡面上看不清
                    Text(t.artist).font(.system(size: 10))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .lineLimit(1).minimumScaleFactor(0.7).allowsTightening(true)
                    continueProgress(t, now: now)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                MusicHomePlayCircle(icon: now && player.playing ? "speaker.wave.2.fill" : "play.fill", size: 22)
            }
            .padding(.leading, 8).padding(.trailing, 4)
            .frame(width: width, height: 54)
            .contentShape(Rectangle())
            // 1.23.350 卡面压暗：清玻璃 tint 0.14 挡不住亮粉紫镜面背景透入，
            // 深紫 tint 抬到 0.30、玻璃后垫午夜海军蓝 0.32，歌手名/时长才看得清；
            // 只压继续听卡，全局玻璃与背景不动，极光仍透过
            .musicHomeGlass(16, tint: MusicHomePalette.deepPurple.opacity(0.30))
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(MusicHomePalette.midnightNavy.opacity(0.32))
            }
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
                        .font(.system(size: 8.5)).monospacedDigit().foregroundStyle(Color.white.opacity(0.75))
                }
            }
            .padding(.top, 1)
        } else if let d = t.duration {
            VStack(alignment: .trailing, spacing: 2) {
                MusicHairline(frac: 0)
                Text(MusicTime.text(d)).font(.system(size: 8.5)).monospacedDigit().foregroundStyle(Color.white.opacity(0.75))
            }
            .padding(.top, 1)
        }
    }

    // MARK: 我的收藏（参考图：左「我喜欢的」大卡约 132 宽，右 3×2 格高 52）

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            MusicHomeHeader(title: "我的收藏", route: MusicRoute.favorites)
            if wide {
                HStack(spacing: 10) {
                    if let openTab {
                        ForEach(entries, id: \.0) { e in entryTile(e, open: openTab, height: 78) }
                    }
                    likedTile(height: 78, compact: true).frame(width: 142)
                }
            } else {
                let gap: CGFloat = 7
                let likedW: CGFloat = min(140, floor(contentW * 0.355))   // 1.23.305 我喜欢的大卡约屏宽 35%
                let tileH: CGFloat = 52
                GlassGroup(spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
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
    }

    private func entryTile(_ e: (Int, String, String, String), open: @escaping (Int) -> Void, height: CGFloat) -> some View {
        Button { open(e.0) } label: {
            VStack(spacing: 1) {
                // 1.23.342 我的收藏标志图标与字体调小（满了）：图标 17→14、名 12→11、数量 11→10
                Image(systemName: e.2).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.white)
                    .frame(height: 16)
                Text(e.1).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Text(e.3).font(.system(size: 10)).foregroundStyle(MusicHomePalette.textSecondary)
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
                    MusicLGHeart(size: compact ? 22 : 30)
                    Text("我喜欢的").font(.system(size: compact ? 11 : 12, weight: .semibold)).lineLimit(1)
                    Text("\(MusicLG.count(user.favorites.count)) 首")
                        .font(.system(size: 10))
                        .foregroundStyle(MusicHomePalette.textSecondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity).frame(height: height)
                .contentShape(Rectangle())
                .background {
                    MusicHomeGlass(shape: RoundedRectangle(cornerRadius: 20, style: .continuous),
                                   tint: Color.white.opacity(0.08))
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

    // MARK: 常听艺术家（1.23.296 头像总直径 104=96+玻璃环，间距 10，393 宽也露第 4 个）

    @ViewBuilder private var artistsSection: some View {
        let top = topArtists()
        if !top.isEmpty {
            HStack(alignment: .center) {
                Text("常听艺术家").font(.system(size: 19, weight: .bold)).lineLimit(1)
                Spacer()
                if let openTab {
                    Button { withAnimation { openTab(1) } } label: { MusicLGSeeAll() }
                        .buttonStyle(.plain)
                }
            }
            .padding(.top, 12).padding(.bottom, 5)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(top, id: \.name) { a in
                        NavigationLink(value: MusicZoom.artistRoute(a.name, "home")) {
                            VStack(spacing: 4) {
                                // 1.23.289 不再把整个头像复合视图登记为 zoom 来源（真机整圆不可见），
                                // 点进歌手页走普通推入；头像本身改用 MusicCover，保证必然显示
                                MusicHomeArtistAvatar(name: a.name, candidates: a.covers, side: 84)   // 1.23.352 头像增大：总直径约 92（屏宽 23%），厚玻璃环按总直径 12% 同步
                                Text(ArtistAlias.display(a.name)).font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Color.white)
                                    .lineLimit(1).truncationMode(.tail)
                                Text("\(a.plays) 次").font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.78))
                            }
                            .frame(width: 92)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }
            .padding(.horizontal, -16)
        }
    }

    private struct ArtistStat { var name: String; var covers: [String]; var plays: Int }

    /// 1.23.288 头像兜底链：已缓存歌手照 → 最常听那首歌的封面 → 任一专辑封面 → 任一曲目封面。
    /// 旧版只取「第一张有封面的专辑」，那张图加载失败 / 还在下载时就是空灰圈
    private func topArtists() -> [ArtistStat] {
        // 1.23.344 缓存：旧版每次 body 全歌手/专辑/曲目扫描算播放数（9211 首），
        // 现按曲库规模+总播放数指纹缓存，播放数变化才重算
        let key = MusicLibKey.mix([store.artists.count, store.musicTracks.count,
                                   user.plays.count, user.plays.values.reduce(0, +)])
        return artistCache.get(key) { computeTopArtists() }
    }

    private func computeTopArtists() -> [ArtistStat] {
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

    // MARK: 最近添加专辑（1.23.296 相框外宽 96、间距 10，露第 4 张；标题旁排序胶囊）

    @ViewBuilder private var recentAlbumsSection: some View {
        // 1.23.344 缓存：recentAlbums 全曲目建索引+全专辑排序，旧版每次 body 跑
        let list = recentCache.get(MusicLibKey.mix([store.albums.count, store.musicTracks.count,
                                                    recentSort.rawValue.hashValue])) {
            recentSort.apply(Array(store.recentAlbums().prefix(15)))
        }
        if !list.isEmpty {
            HStack(alignment: .center, spacing: 10) {
                Text("最近添加专辑").font(.system(size: 19, weight: .bold)).lineLimit(1)
                LockedMenu {
                    Button { player.play(list.flatMap(\.tracks)) } label: { Label("播放这些专辑", systemImage: "play.fill") }
                    Picker("排序", selection: $recentSort) { ForEach(RecentAlbumSort.allCases) { Text($0.rawValue).tag($0) } }
                } label: {
                    Text(recentSort == .added ? "排序" : recentSort.rawValue)
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.white)
                        .padding(.horizontal, 11).frame(height: 26).musicHomeGlassCapsule()
                        .frame(height: 44).contentShape(Rectangle())
                }
                Spacer(minLength: 4)
                NavigationLink(value: MusicRoute.recentAlbums) { MusicLGSeeAll() }
                    .buttonStyle(.plain)
            }
            .padding(.top, 12).padding(.bottom, 5)
            if wide {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10, alignment: .top)],
                          alignment: .leading, spacing: 10) {
                    ForEach(list) { a in
                        NavigationLink(value: MusicZoom.route(a.id, "recent")) { recentTile(a, outer: nil) }
                            .buttonStyle(MusicHomeAlbumPressStyle(border: true))
                            .lockedContextMenu { MusicAlbumMenu(album: a) }
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 8) {
                        ForEach(list) { a in
                            NavigationLink(value: MusicZoom.route(a.id, "recent")) { recentTile(a, outer: 80) }   // 1.23.305 最近添加封面约屏宽 20%（4 张+露下一张）
                                .buttonStyle(MusicHomeAlbumPressStyle(border: true))
                                .lockedContextMenu { MusicAlbumMenu(album: a) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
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
            Text(a.title.isEmpty ? "未知专辑" : a.title).font(.system(size: 13, weight: .medium))
                .lineLimit(1).truncationMode(.tail)
            Text(a.artist).font(.system(size: 12)).foregroundStyle(MusicHomePalette.textSecondary)
                .lineLimit(1).truncationMode(.tail)
            Text("\(a.tracks.count) 首").font(.system(size: 11)).foregroundStyle(MusicHomePalette.textSecondary)
        }
        .frame(width: outer, alignment: .leading)
    }
}

/// 1.23.296 艺术家头像：候选图逐个试真实封面/歌手照（缓存歌手照 → 最常听曲目 → 专辑 → 曲目，
/// 都拿不到再联网核对歌手照），全部失败才露渐变 + 首字母垫底。
/// 旧版把第一张候选交给 MusicCover，它的生成封面兜底会画「纯色块 + 歌手名文字」（真机 Secret），
/// 不像头像；新版不用生成封面。结构保持简单（无 zoom 登记，1.23.289 整圆不可见的教训）。
struct MusicHomeArtistAvatar: View {
    var name: String
    var candidates: [String]
    var side: CGFloat

    /// 1.23.302 歌手列表 / 地区页共用候选链（与主页常听艺术家同一套）：
    /// 已缓存歌手照 → 专辑封面 → 曲目封面，去重封顶 6 张；都失败组件内再联网核对歌手照，
    /// 最后渐变 + 首字母垫底，不会出现空圆。只扫到凑满为止，649 位长列表不全量遍历曲目
    @MainActor static func candidateCovers(for a: MusicArtist) -> [String] {
        var out: [String] = []
        func add(_ c: String?) {
            if let c, !c.isEmpty, !out.contains(c), out.count < 6 { out.append(c) }
        }
        add(ArtistPhotoStore.cachedPhoto(ArtistAlias.canon(a.name)))
        for al in a.albums {
            add(al.cover)
            if out.count >= 6 { break }
        }
        if out.count < 6 {
            for al in a.albums {
                for t in al.tracks {
                    add(t.cover)
                    if out.count >= 6 { break }
                }
                if out.count >= 6 { break }
            }
        }
        return out
    }
    @State private var image: UIImage?
    @State private var loadedKey: String?

    private var hue: Double {
        let h = name.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return Double(h % 360) / 360
    }

    // 1.23.335 厚玻璃环照参考图：总直径不变（side + 8，与各调用点既有占位一致），
    // 环宽约总直径 12%（旧版固定 4pt 只剩细粉边），头像内径相应收小
    private var outer: CGFloat { side + 8 }
    private var ring: CGFloat { outer * 0.12 }
    private var inner: CGFloat { outer - ring * 2 }

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.55),
                                                  Color(hue: (hue + 0.14).truncatingRemainder(dividingBy: 1),
                                                        saturation: 0.65, brightness: 0.32)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: inner, height: inner)
            Text(String(ArtistAlias.display(name).prefix(1)))
                .font(.system(size: inner * 0.36, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.9))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: inner, height: inner)
                    .clipped()
                    .transition(.opacity)
            }
        }
        .frame(width: inner, height: inner)
        .clipShape(Circle())
        .padding(ring)
        // 深紫透明清玻璃厚环（真 Glass.clear，极光透过环身；玻璃只做 background 不盖头像）
        .background { MusicHomeGlass(shape: Circle(), tint: MusicHomePalette.deepPurple.opacity(0.52)) }
        .overlay {
            ZStack {
                // 外缘高光描边：左上白高光 → 右下粉紫/电光蓝，照参考图下缘粉色反光
                Circle().stroke(LinearGradient(colors: [Color.white.opacity(0.70),
                                                        Color.white.opacity(0.12),
                                                        Color.white.opacity(0.38),
                                                        Color.white.opacity(0.20)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                lineWidth: max(1, ring * 0.14))
                    .padding(max(0.6, ring * 0.07))
                // 内缘描边压住照片边缘，环身厚度一眼可见
                Circle().stroke(LinearGradient(colors: [Color.white.opacity(0.50),
                                                        Color.white.opacity(0.28)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    .padding(ring)
            }
        }
        .shadow(color: Color.black.opacity(0.35), radius: 10, y: 3)
        .task(id: name + "|" + candidates.joined(separator: ",")) { await load() }
    }

    private func load() async {
        let key = name + "|" + candidates.joined(separator: ",")
        if loadedKey == key, image != nil { return }
        // 先同步查内存缓存，命中立刻显示
        for c in candidates {
            if let m = ArtworkManager.cached(c, .thumb) ?? ArtworkManager.cached(c, .hero) {
                image = m; loadedKey = key; return
            }
        }
        // 候选逐个试：一张坏了 / 下不到就换下一张（不显示生成封面）
        for c in candidates {
            if Task.isCancelled { return }
            if let got = await ArtworkManager.shared.image(c, .thumb) {
                if Task.isCancelled { return }
                withAnimation(.easeOut(duration: 0.18)) { image = got }
                loadedKey = key
                return
            }
        }
        // 还没有：联网查核对过的歌手照（与歌手页同一套），查到再换上
        if let photo = await ArtistPhotoStore.photo(ArtistAlias.canon(name)),
           let got = await ArtworkManager.shared.image(photo, .thumb) {
            if Task.isCancelled { return }
            withAnimation(.easeOut(duration: 0.18)) { image = got }
            loadedKey = key
        }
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

    private var card: CGFloat { wide ? 240 : min(184, max(140, width * 0.46)) }   // 1.23.329 中间卡稍大：屏宽 46%（393 宽约 181），侧卡 first/step 按卡宽比例同步放大
    private var first: CGFloat { card * 0.84 }   // 1.23.295 旋转收至 32° 后侧卡变宽，间距略放避免压住中间卡
    private var step: CGFloat { card * 0.36 }
    private var selected: MusicAlbum? { albums.indices.contains(pos) ? albums[pos] : albums.first }

    var body: some View {
        VStack(spacing: 0) {
            flow
            dots
            if let a = selected {
                VStack(spacing: 1) {
                    Text(a.title.isEmpty ? "未知专辑" : a.title)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.75)
                    Text(ArtistAlias.display(a.artist))
                        .font(.system(size: 12))
                        .foregroundStyle(MusicHomePalette.textSecondary)
                        .lineLimit(1).truncationMode(.tail)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 32)
                .padding(.top, 4)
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
        .frame(width: width, height: card + 28, alignment: .top)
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
                                     rim: Double(max(0, 1 - abs(d) * 1.4)),
                                     reflection: abs(d) <= 2.5)   // 倒影只建可见的（中间+两侧），远卡不重复加载封面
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
        // 1.23.315 光学衰减：侧卡变暗降饱和做大气透视，opacity 不再降到幽灵感
        .brightness(-0.05 * Double(min(abs(d), 2)))
        .saturation(1 - 0.10 * Double(min(abs(d), 2)))
        .opacity(max(0.70, 1 - Double(abs(d)) * 0.07))
        .zIndex(100 - Double(abs(d)))
    }

    private var dots: some View {
        let count = albums.count
        let lo: Int = max(0, min(pos - 2, count - 5))
        let hi: Int = min(count - 1, lo + 4)
        return HStack(spacing: 4) {
            if count > 1, lo <= hi {
                ForEach(lo...hi, id: \.self) { i in
                    let on = i == pos
                    let edge = (i == lo && lo > 0) || (i == hi && hi < count - 1)
                    Capsule()
                        .fill(Color.white.opacity(on ? 0.9 : 0.35))
                        .frame(width: on ? 12 : (edge ? 3 : 4), height: edge && !on ? 3 : 4)
                }
            }
        }
        .frame(height: 5)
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
    var reflection = true

    private var inset: CGFloat { (width * 0.045).rounded() }
    private var outerR: CGFloat { width * 0.1 }
    private var innerR: CGFloat { max(6, width * 0.1 - inset) }

    var body: some View {
        VStack(spacing: 0) {
            face
            if reflection { reflectionView } else { Color.clear.frame(height: 28) }
        }
        .frame(width: width, height: width + 28, alignment: .top)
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
        .background { if rim > 0.01 { glassRim.opacity(rim) } }   // 远卡不建玻璃层
        .shadow(color: .black.opacity(0.45), radius: 16, y: 12)
    }

    private var glassRim: some View {
        let shape = RoundedRectangle(cornerRadius: outerR, style: .continuous)
        return ZStack {
            // 1.23.304 Cover Flow 厚玻璃边也走真 Liquid Glass（clear + 淡紫 tint），
            // 只保留粉→白→蓝高光描边；3D 旋转下折射稳定性需真机确认
            MusicHomeGlass(shape: shape, tint: MusicHomePalette.glassTint.opacity(0.30))
            // 参考图玻璃边框：荧光粉→白→电光蓝高光，亮度克制
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.55),
                                                       Color.white.opacity(0.22),
                                                       Color.white.opacity(0.40)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
        }
        .shadow(color: Color.black.opacity(0.40), radius: 12)
    }

    private var reflectionView: some View {
        MusicCover(cover: album.cover, size: width - inset * 2, corner: innerR, gen: (album.title, album.artist))
            .scaleEffect(x: 1, y: -1, anchor: .center)
            .frame(width: width - inset * 2, height: 28, alignment: .top)
            .clipped()
            .mask {
                // 镜面倒影：顶部有效 alpha 约 0.30 渐隐（alpha 全在 mask，不再叠 opacity 双重压暗）
                LinearGradient(stops: [.init(color: .white.opacity(0.30), location: 0),
                                       .init(color: .white.opacity(0.10), location: 0.55),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .blur(radius: 1.2)
            .overlay(alignment: .top) {
                // 接触影：压扁椭圆 + blur 羽化（旧版径向渐变被椭圆裁出硬边），卡站在地面上不飘
                Ellipse()
                    .fill(RadialGradient(colors: [Color.black.opacity(0.34), .clear],
                                         center: .center, startRadius: 0, endRadius: width * 0.43))
                    .frame(width: width * 0.86, height: 12)
                    // 1.23.344 径向渐变代替 blur 6 羽化（5 张卡同屏少 5 次模糊合成）
                    .offset(y: -6)
                    .allowsHitTesting(false)
            }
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
    @State private var entriesCache = MusicDerivedCache<[ChartEntry]>()

    var body: some View {
        let list = entries()
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Text("听歌排行榜").font(.system(size: 19, weight: .bold)).lineLimit(1)
                Image(systemName: "crown.fill").font(.system(size: 15)).foregroundStyle(.yellow)
                    .shadow(color: .yellow.opacity(0.45), radius: 5)
                Spacer(minLength: 8)
                NavigationLink(value: MusicRoute.chart) { MusicLGSeeAll() }.buttonStyle(.plain)
            }
            .padding(.top, 12)
            filters.padding(.top, 6)
            if list.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 28)).foregroundStyle(MusicHomePalette.textSecondary)
                    Text("\(period.rawValue)还没有播放记录").font(.system(size: 15, weight: .medium))
                        .foregroundStyle(MusicHomePalette.textSecondary)
                    Text("听过的歌会按次数排在这里").font(.system(size: 12)).foregroundStyle(MusicHomePalette.textSecondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 26)
                .musicHomeGlass(20).padding(.top, 8)
            } else {
                podium(Array(list.prefix(3))).padding(.top, 8)
                rows(list)
                Text("根据本机的播放记录统计。").font(.system(size: 11)).foregroundStyle(MusicHomePalette.textSecondary)
                    .frame(maxWidth: .infinity).padding(.top, 6)
            }
        }
    }

    /// 1.23.346 类型与时段平排一行（照参考图）：左歌曲/艺术家/专辑胶囊，右本周/本月/今年/全部玻璃分段，字号内距压小放得下
    private var filters: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(ChartKind.allCases) { k in
                    let on: Bool = kind == k
                    Button { kind = k; expanded = false } label: {
                        Text(k.rawValue).font(.system(size: 12, weight: on ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(on ? Color.black : Color.white.opacity(0.78))
                            .padding(.horizontal, 10).frame(height: 26)
                            .background {
                                if on { MusicHomeGlass(shape: Capsule(), tint: Color.white.opacity(0.85), clear: false, interactive: true) }
                                else { MusicHomeGlass(shape: Capsule(), clear: false, interactive: true) }
                            }
                            .frame(height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Spacer(minLength: 6)
            HStack(spacing: 0) {
                ForEach(Array(ChartPeriod.allCases.enumerated()), id: \.element.id) { i, p in
                    let on: Bool = period == p
                    if i > 0 {
                        Rectangle().fill(Color.white.opacity(on || period == ChartPeriod.allCases[i - 1] ? 0 : 0.15))
                            .frame(width: 0.5, height: 13)
                    }
                    Button { period = p; expanded = false } label: {
                        Text(p.rawValue).font(.system(size: 12, weight: on ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(on ? Color.black : Color.white.opacity(0.72))
                            .padding(.horizontal, 8).frame(height: 24)
                            .background {
                                if on {
                                    Capsule().fill(Color.white.opacity(0.92))
                                        .shadow(color: Color.white.opacity(0.25), radius: 7)
                                }
                            }
                            .frame(height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 3)
            .frame(height: 29)
            .background { MusicHomeGlass(shape: Capsule(), clear: false, interactive: true) }
            .frame(height: 40)
            .fixedSize()
        }
    }

    // MARK: 领奖台

    /// 1.23.391 领奖台：柱子缩短三分之一，液态玻璃 2.0 透明光滑、无任何线段
    /// （无描边/台面椭圆线/基线），封面大小不变移到柱子中央，
    /// 1/2/3 名顶部恢复皇冠+数字，歌名白、歌手/次数/数字浅灰落柱下。
    private func podium(_ top: [ChartEntry]) -> some View {
        let order: [Int] = [1, 0, 2].filter { $0 < top.count }
        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(order, id: \.self) { i in
                podiumColumn(top[i], rank: i + 1)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 2)
    }

    private func podiumColumn(_ e: ChartEntry, rank: Int) -> some View {
        let first: Bool = rank == 1
        let side: CGFloat = first ? 96 : 80
        let round: Bool = kind == .artists
        let corner: CGFloat = round ? side / 2 : 14
        // 柱高缩短三分之一：168/150/140 → 112/100/93
        let cylH: CGFloat = rank == 1 ? 112 : (rank == 2 ? 100 : 93)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(spacing: 6) {
            // 顶部皇冠 + 名次数字
            HStack(spacing: 4) {
                Image(systemName: "crown.fill")
                    .font(.system(size: first ? 17 : 14))
                    .foregroundStyle(.yellow)
                    .shadow(color: .yellow.opacity(0.45), radius: 5)
                Text("\(rank)").font(.system(size: first ? 17 : 15, weight: .heavy))
                    .monospacedDigit()
                    .foregroundStyle(MusicHomePalette.textSecondary)
            }
            .frame(height: 22)
            // 透明光滑玻璃柱，封面居中
            ZStack {
                MusicHomeGlass(shape: shape, tint: Color.white.opacity(first ? 0.12 : 0.09), rim: false)
                    .overlay {
                        shape.fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.02)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                tap(e) {
                    MusicCover(cover: e.cover, size: side, corner: corner, gen: (e.title, e.sub))
                        .shadow(color: Color.black.opacity(0.30), radius: first ? 10 : 7, y: 4)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: cylH)
            // 歌名白，歌手/次数浅灰
            VStack(spacing: 1) {
                Text(e.title).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.75).allowsTightening(true)
                    .frame(height: 32, alignment: .top)
                Text(e.sub.isEmpty ? " " : e.sub).font(.system(size: 11))
                    .foregroundStyle(MusicHomePalette.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.75).allowsTightening(true)
                    .frame(height: 14)
                Text("\(e.count) 次").font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(MusicHomePalette.textSecondary)
                    .frame(height: 14)
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: 4 名以后行卡（1.23.333 高 48，封面 36，播放圆钮 26）

    @ViewBuilder private func rows(_ list: [ChartEntry]) -> some View {
        if list.count > 3 {
            let rest = Array(list.dropFirst(3).prefix(expanded ? 17 : 3))
            GlassGroup(spacing: 6) {
                VStack(spacing: 6) {
                    ForEach(Array(rest.enumerated()), id: \.element.id) { i, e in
                        row(e, rank: i + 4)
                    }
                }
            }
            .padding(.top, 8)
            if list.count > 6 {
                Button { withAnimation { expanded.toggle() } } label: {
                    Text(expanded ? "收起" : "展开前 \(min(20, list.count)) 名")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white)
                        .padding(.horizontal, 16).frame(height: 30).musicHomeGlassCapsule()
                        .frame(height: 42).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
            }
        }
    }

    private func row(_ e: ChartEntry, rank: Int) -> some View {
        let round: Bool = kind == .artists
        return HStack(spacing: 8) {
            tap(e) {
                HStack(spacing: 10) {
                    Text("\(rank)").font(.system(size: 15, weight: .medium)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85)).frame(width: 22)
                    MusicCover(cover: e.cover, size: MusicLG.rowCover, corner: round ? MusicLG.rowCover / 2 : 9, gen: (e.title, e.sub))
                        .musicCoverRim(round ? MusicLG.rowCover / 2 : 9)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(e.title).font(.system(size: 15, weight: .medium))
                                .lineLimit(1).minimumScaleFactor(0.7).allowsTightening(true)
                            if e.isNew {
                                Text("新上榜").font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.85))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background { MusicHomeGlass(shape: Capsule(), clear: false) }
                            }
                        }
                        if !e.sub.isEmpty {
                            Text(e.sub).font(.system(size: 12)).foregroundStyle(MusicHomePalette.textSecondary)
                                .lineLimit(1).minimumScaleFactor(0.75).allowsTightening(true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(e.count) 次").font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(MusicHomePalette.textSecondary).lineLimit(1).fixedSize()
                }
                .contentShape(Rectangle())
            }
            if kind == .songs {
                Button { player.play(e.tracks) } label: { MusicHomePlayCircle() }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放")
            }
        }
        .padding(.horizontal, 11)
        .frame(height: MusicLG.rowHeight)   // 1.23.333 排行 4 名后行卡压扁统一 48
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
        // 1.23.344 缓存：旧版每次 body 全曲目建字典+播放日志扫描+排序
        let key = MusicLibKey.mix([store.musicTracks.count, user.plays.count,
                                   user.plays.values.reduce(0, +), user.playLog.count,
                                   period.rawValue.hashValue, kind.rawValue.hashValue])
        return entriesCache.get(key) { computeEntries() }
    }

    private func computeEntries() -> [ChartEntry] {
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
