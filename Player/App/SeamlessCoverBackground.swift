import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import os

// 794 用户 SeamlessCoverBackground 最终版做播放页底图接缝，793 流动+律动叠下半保留。
// 层级从下到上：① 无缝底层（重模糊 60）② 793 流动层（mask 下半才显）
// ③ 过渡层（模糊 22）④ 清晰封面（现有 morphCover 承担，动态封面/切歌滑动保留，
// 在 MusicPages 的 background 层叠在本视图之上）⑤ 歌词区压暗（挂在 morphCover
// 封面之上、控件之下，数值照用户原版）。用户数值逐字不动；唯一编译适配：
// .task(id: image) 的 UIImage 非 Equatable，改用传入的 imageKey（封面来源）作 id，
// 切歌 key 变先清旧 edge，旧底边色不配新图。
// 795 C 组：①③ 改 1/4 降采样预渲染（blur 半径等比 15/5.5，视觉等效，见下）；
// 切歌保留上一套 ①③ 0.4s 交叉淡化（与封面横滑 spring 0.42 同步，不闪黑）；
// ② 亮度上限相对 strip 峰值（ceilingCap 下传 Fluid，公式见 ceiling795）；
// edge 缓存键拼图指纹 + 同步命中 + LRU 触摸；失败打日志不再永久静默黑。

/// 795 edge/预渲染失败诊断日志
private let seamlessLog795 = Logger(subsystem: "HarkPlayer", category: "SeamlessCover795")

/// 从封面取底边颜色条和平均色（用户原版，逐字；795 只加失败日志，算法不动）
struct CoverEdge {
    let strip: UIImage      // 12×1 像素，拉伸后是平滑的横向渐变
    let average: Color
    var bright1077: Double = 0   // 1077 12×12网格90分位相对亮度（局部亮区口径，平均色会漏）

    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func make(from image: UIImage) async -> CoverEdge? {
        await Task.detached(priority: .userInitiated) { () -> CoverEdge? in
            guard let cg = image.cgImage else {
                seamlessLog795.error("795 CoverEdge failed: image has no cgImage, bottom strip unavailable")
                return nil
            }
            let ci = CIImage(cgImage: cg)
            let e = ci.extent

            // 底部 10%（CI 坐标原点在左下）
            let bottom = ci.cropped(to: CGRect(x: e.minX, y: e.minY,
                                              width: e.width, height: e.height * 0.10))
            let sx = 12 / e.width
            let sy = 1 / (e.height * 0.10)
            let small = bottom
                .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            guard let stripCG = context.createCGImage(small, from: CGRect(x: 0, y: 0, width: 12, height: 1))
            else {
                seamlessLog795.error("795 CoverEdge failed: strip render returned nil")
                return nil
            }

            // 整张平均色
            let avg = CIFilter.areaAverage()
            avg.inputImage = ci
            avg.extent = e
            var px = [UInt8](repeating: 0, count: 4)
            if let out = avg.outputImage {
                context.render(out, toBitmap: &px, rowBytes: 4,
                               bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                               format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            }
            let color = Color(red: Double(px[0]) / 255,
                              green: Double(px[1]) / 255,
                              blue: Double(px[2]) / 255)
            // 1077 区域亮度：整图缩12×12逐格相对亮度取90分位，
            // 上白下黑封面平均色亮度低估、strip只看底边，都测不到顶部亮区。
            var grid = [UInt8](repeating: 0, count: 12 * 12 * 4)
            let scaled1077 = ci.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                .transformed(by: CGAffineTransform(scaleX: 12 / e.width, y: 12 / e.height))
            context.render(scaled1077, toBitmap: &grid, rowBytes: 12 * 4,
                           bounds: CGRect(x: 0, y: 0, width: 12, height: 12),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            func lin1077(_ v: UInt8) -> Double {
                let x = Double(v) / 255
                return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            var lums1077: [Double] = []
            for i in 0..<(12 * 12) {
                lums1077.append(0.2126 * lin1077(grid[i * 4]) + 0.7152 * lin1077(grid[i * 4 + 1]) + 0.0722 * lin1077(grid[i * 4 + 2]))
            }
            lums1077.sort()
            let bright1077 = lums1077[min(lums1077.count - 1, Int(Double(lums1077.count) * 0.9))]
            return CoverEdge(strip: UIImage(cgImage: stripCG), average: color, bright1077: bright1077)
        }.value
    }
}

/// 794 edge 按封面来源缓存：切回听过的歌底边色即时就绪，不闪占位黑。
/// 只缓存 12×1 条带 + 平均色，内存可忽略；上限 16 条防无限涨。
/// 795：键 = imageKey|图指纹（同名换图不命中旧 strip）；get 触摸 LRU 顺序；
/// body 同步 get 命中即用，不等 task 跑完那一帧（命中闪帧消除）。
private final class CoverEdgeCache794: @unchecked Sendable {
    static let shared = CoverEdgeCache794()
    private let lock = NSLock()
    private var store: [String: CoverEdge] = [:]
    private var order: [String] = []

    func get(_ key: String) -> CoverEdge? {
        lock.lock(); defer { lock.unlock() }
        guard let hit = store[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)   // 795 LRU：命中刷新新近度，常听的歌不被挤掉
        return hit
    }

    func set(_ edge: CoverEdge, for key: String) {
        lock.lock(); defer { lock.unlock() }
        order.removeAll { $0 == key }
        order.append(key)
        store[key] = edge
        while order.count > 16 { store.removeValue(forKey: order.removeFirst()) }
    }
}

/// 795 ①③ 预渲染结果：1/4 尺寸已模糊图，放大显示。
/// 等效性：高斯模糊与降采样近似可交换——先缩到 1/4 再 blur 半径 60/4=15（③ 22/4=5.5），
/// 放大后等效模糊半径仍是 60/22pt；blur 60 本就抹掉全部细节，1/4 采样（约 110×240）
/// + 线性插值放大与全屏 blur 的差异在 8-bit 显示下不可见。mask 渐变仍走 SwiftUI
/// 原 stops（定版数值不动）。clampedToExtent 对应 opaque:true 不出透明边。
/// 收益：去掉两层全屏 blur 的逐帧 GPU 滤镜遍，静态层只剩纹理合成。
private struct SeamlessPrerender795 {
    let base: UIImage        // ① blur60 等效
    let transition: UIImage  // ③ blur22 等效
}

private final class SeamlessPrerenderCache795: @unchecked Sendable {
    static let shared = SeamlessPrerenderCache795()
    private let lock = NSLock()
    private var store: [String: SeamlessPrerender795] = [:]
    private var order: [String] = []

    func get(_ key: String) -> SeamlessPrerender795? {
        lock.lock(); defer { lock.unlock() }
        guard let hit = store[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return hit
    }

    func set(_ value: SeamlessPrerender795, for key: String) {
        lock.lock(); defer { lock.unlock() }
        order.removeAll { $0 == key }
        order.append(key)
        store[key] = value
        while order.count > 6 { store.removeValue(forKey: order.removeFirst()) }
    }
}

private enum SeamlessPrerenderMaker795 {
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    /// extended 拼图（封面 + strip→平均色渐变）缩到 1/4 后分别 blur 15 / 5.5。
    static func make(image: UIImage, edge: CoverEdge,
                     w: CGFloat, h: CGFloat, ch: CGFloat) async -> SeamlessPrerender795? {
        await Task.detached(priority: .userInitiated) { () -> SeamlessPrerender795? in
            let sw = max(1, (w / 4).rounded())
            let sh = max(1, (h / 4).rounded())
            let sch = min(sh, sh * ch / max(h, 1))
            let size = CGSize(width: sw, height: sh)
            let extended = UIGraphicsImageRenderer(size: size).image { ctx in
                // 封面 scaledToFill 到 (0,0,sw,sch)
                let iw = image.size.width, ih = image.size.height
                if iw > 0, ih > 0 {
                    let scale = max(sw / iw, sch / ih)
                    let dw = iw * scale, dh = ih * scale
                    ctx.cgContext.saveGState()
                    ctx.cgContext.clip(to: CGRect(x: 0, y: 0, width: sw, height: sch))
                    image.draw(in: CGRect(x: (sw - dw) / 2, y: (sch - dh) / 2, width: dw, height: dh))
                    ctx.cgContext.restoreGState()
                }
                // 下半：strip 拉伸 + clear→average 渐变（同 extended 视图口径）
                if sh > sch {
                    let bottomRect = CGRect(x: 0, y: sch, width: sw, height: sh - sch)
                    edge.strip.draw(in: bottomRect)
                    let colors = [UIColor.clear.cgColor, UIColor(edge.average).cgColor] as CFArray
                    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                                 colors: colors, locations: [0, 1]) {
                        ctx.cgContext.drawLinearGradient(gradient,
                            start: CGPoint(x: 0, y: sch), end: CGPoint(x: 0, y: sh), options: [])
                    }
                }
            }
            guard let cg = extended.cgImage else {
                seamlessLog795.error("795 prerender failed: extended image has no cgImage")
                return nil
            }
            func blurred(_ radius: Double) -> UIImage? {
                let ci = CIImage(cgImage: cg).clampedToExtent()
                    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
                    .cropped(to: CGRect(x: 0, y: 0, width: sw, height: sh))
                guard let out = context.createCGImage(ci, from: ci.extent) else { return nil }
                return UIImage(cgImage: out)
            }
            guard let base = blurred(15), let transition = blurred(5.5) else {
                seamlessLog795.error("795 prerender failed: gaussian blur render returned nil")
                return nil
            }
            return SeamlessPrerender795(base: base, transition: transition)
        }.value
    }
}

/// 795 切歌交叉淡化的上一套快照（图 + 缓存键 + edge 成对保留）
private struct SeamlessSnap795 {
    let image: UIImage
    let key: String        // imageKey|指纹
    let edge: CoverEdge?
}

struct SeamlessCoverBackground<Fluid: View>: View {
    let image: UIImage
    let imageKey: String
    var coverHeight: CGFloat? = nil     // 默认 = 屏宽
    /// ② 793 流动+律动层（颜色只来自封面纹理/palette，不引入封面外颜色）
    @ViewBuilder let fluid: () -> Fluid

    @State private var edge: CoverEdge?
    @State private var edgeKey795: String?   // edge 与图成对校验（键含指纹），旧值不配新图
    @State private var prev795: SeamlessSnap795?
    @State private var prevOpacity795: Double = 0
    @State private var lastImage795: UIImage?
    @State private var prerender795: SeamlessPrerender795?
    @State private var prerenderKey795: String?

    var body: some View {
        // 795 缓存键拼图指纹：同 imageKey 换图（同名文件替换/URL 内容更新）即新键
        let fingerprint795 = image.cgImage.map { ArtworkFingerprint.of($0) } ?? "nocg"
        let cacheKey795 = imageKey + "|" + fingerprint795
        // 同步命中优先：切回听过的歌第一帧就有 strip，不闪 black0.4 占位
        let realEdge795 = (edgeKey795 == cacheKey795 ? edge : nil)
            ?? CoverEdgeCache794.shared.get(cacheKey795)
        // 新 edge 未就绪时下半暂用上一首 strip 占位（交叉淡化盖着），不闪黑
        let shownEdge795 = realEdge795 ?? prev795?.edge
        // 795 High6：流动层亮度上限相对 strip 峰值。
        // ceilingCap = min(0.46, max(0.12, stripPeak))（1075 原 0.68：浅色封面
        // stripPeak≈1 时流动层峰值 0.68 灰，白字对比只有约 2.2:1 洗灰；
        // 0.46 灰相对亮度约 0.18，白字对比约 4.6:1，饱和色亮度更低对比更高），
        // stripPeak = strip 12 像素最大通道值（与 shader highlight 同口径）。
        // shader 里 ceiling 取 min(原深色上限, ceilingCap)，流动层最亮通道
        // ≤ stripPeak；再乘 opacity 0.85 与 ①（strip 色）混合，合成最亮
        // ≤ stripPeak，不超封面底边，接缝不出放光带。stripPeak < 0.12 时
        // floor 0.12 生效保流动可见，绝对亮度 ≤0.12 仍是暗底。edge 未就绪
        // 先按 floor 压住，就绪后 Fluid 内 0.25s 平滑升到目标，不跳。
        // 律动仍只动 scale/offset/opacity，不叠白、不动 brightness。
        let ceiling795: Float = shownEdge795.map {
            Float(min(0.46, max(0.12, Self.stripPeak795($0))))
        } ?? 0.12
        // 1075 自适应压暗（浅色封面洗灰根因：①③ 模糊层近白、上半无压暗，
        // ⑤ 只压下半 0.28–0.35，歌词态标题/歌词白字压在浅灰上看不清）。
        // 按封面相对亮度（整图平均与底边 strip 最大像素取大）算黑罩不透明度：
        // RGB 等比缩放保色相/饱和，只降亮度；目标相对亮度 0.15
        // （白字对比 (1.05)/(0.20)≈5.25:1，留余量给局部亮斑），
        // 缩放系数 k=(0.15/L)^(1/2.4) 近似 gamma 还原，罩=1-k 封顶 0.62。
        // 深色/饱和封面 L≤0.15 罩为 0 不动原样；edge 未就绪先罩 0.35 防闪浅。
        let scrim1075: Double = shownEdge795.map { Self.scrim1075($0) } ?? 0.35

        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let ch = min(coverHeight ?? w, h)
            let r = ch / h
            let sizeKey795 = "\(Int(w.rounded()))x\(Int(h.rounded()))x\(Int(ch.rounded()))"
            let prerenderKey = cacheKey795 + "|" + sizeKey795
            let prerender = (prerenderKey795 == prerenderKey ? prerender795 : nil)
                ?? SeamlessPrerenderCache795.shared.get(prerenderKey)

            ZStack(alignment: .top) {
                // ① 底层：先拼好再一次性重模糊（795 预渲染等效图优先，未就绪走原实时 blur）
                if let prerender {
                    Image(uiImage: prerender.base)
                        .resizable()
                        .frame(width: w, height: h)
                } else {
                    extended(w: w, h: h, ch: ch, image: image, edge: shownEdge795)
                        .blur(radius: 60, opaque: true)
                }

                // ② 793 流动层：1075 去下半 mask 全屏铺满（原 r*0.9 以上透明、
                // r*1.3 起才显，律动只有下半部分，用户截图指出）；光斑分布
                // 同批在 shader 里上下铺开（fullSpots1075，MV 不入）。
                // 整体 opacity 0.85 叠在①封面色底上；795 ceiling 相对 strip
                // 峰值（见 ceiling795），暗底边亮主体也不在接缝下亮出光带；
                // 律动只动 scale/offset/opacity。③ 过渡层半透，顶部律动透出。
                fluid()
                    .frame(width: w, height: h)
                    .opacity(0.85)
                    .environment(\.fluidCeiling795, ceiling795)
                    .environment(\.colorScheme, .dark)   // 795 Low：流动层显式钉深色，不随外界翻白

                // ③ 过渡层
                transitionLayer(w: w, h: h, ch: ch, r: r,
                                image: image, edge: shownEdge795,
                                prerendered: prerender?.transition)

                // 1077 新罩只盖新层（上一首淡出层自带旧罩，见下），
                // 切歌不再亮闪/双压。
                Color.black.opacity(scrim1075)
                    .frame(width: w, height: h)
                    .allowsHitTesting(false)
                    .animation(.easeInOut(duration: 0.35), value: scrim1075)

                // 795 High7：上一套 ①③ 盖在新层上 0.4s 淡出（与封面横滑
                // spring 0.42 同步），切歌背景交叉淡化而非瞬切；淡出期间
                // ② 流动层在下面已按自身 0.6s 纹理交叉过渡，露出时已是新图。
                if let prev795 {
                    let prevPrerender = SeamlessPrerenderCache795.shared.get(prev795.key + "|" + sizeKey795)
                    ZStack(alignment: .top) {
                        if let prevPrerender {
                            Image(uiImage: prevPrerender.base)
                                .resizable()
                                .frame(width: w, height: h)
                        } else {
                            extended(w: w, h: h, ch: ch, image: prev795.image, edge: prev795.edge)
                                .blur(radius: 60, opaque: true)
                        }
                        transitionLayer(w: w, h: h, ch: ch, r: r,
                                        image: prev795.image, edge: prev795.edge,
                                        prerendered: prevPrerender?.transition)
                        // 1077 上一首自带它自己的压暗罩随淡出层一起走
                        Color.black.opacity(prev795.edge.map { Self.scrim1075($0) } ?? 0.35)
                            .frame(width: w, height: h)
                    }
                    .frame(width: w, height: h)
                    .opacity(prevOpacity795)
                    .allowsHitTesting(false)
                }

            }
            .frame(width: w, height: h)
            .clipped()
            // 794 定版保留：整组先合成再与上层 morphCover 叠，不留缝。
            // 口径（795 对齐）：compositingGroup 只决定组内 alpha 合成方式，
            // 不冻结 ② 的 Metal 动画；代价是流动层每帧带动整组离屏合成，
            // ①③ 预渲染后组内只剩纹理合成、无逐帧 blur 滤镜遍。
            .compositingGroup()
            .task(id: prerenderKey + (realEdge795 == nil ? "|noedge" : "|edge")) {
                guard let realEdge795 else { return }
                if let cached = SeamlessPrerenderCache795.shared.get(prerenderKey) {
                    prerender795 = cached; prerenderKey795 = prerenderKey; return
                }
                let made = await SeamlessPrerenderMaker795.make(
                    image: image, edge: realEdge795, w: w, h: h, ch: ch)
                guard !Task.isCancelled, let made else { return }
                SeamlessPrerenderCache795.shared.set(made, for: prerenderKey)
                prerender795 = made; prerenderKey795 = prerenderKey
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)   // 795 Low：纯背景不进无障碍树
        .onAppear { if lastImage795 == nil { lastImage795 = image } }
        .onChange(of: cacheKey795) { oldKey, _ in
            // 795 切歌/换图：上一套快照淡出 0.4s；旧图取 lastImage795
            // （onChange 时 image 已是新图），旧 edge 按旧键查缓存/状态。
            if let oldImage = lastImage795 {
                let oldEdge = CoverEdgeCache794.shared.get(oldKey)
                    ?? (edgeKey795 == oldKey ? edge : nil)
                prev795 = SeamlessSnap795(image: oldImage, key: oldKey, edge: oldEdge)
                prevOpacity795 = 1
                withAnimation(.easeInOut(duration: 0.4)) { prevOpacity795 = 0 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    if prev795?.key == oldKey, prevOpacity795 == 0 { prev795 = nil }
                }
            }
            lastImage795 = image
        }
        .task(id: cacheKey795) {
            if let cached = CoverEdgeCache794.shared.get(cacheKey795) {
                edge = cached; edgeKey795 = cacheKey795; return
            }
            // 不清旧 edge 状态：effective 校验按 cacheKey 匹配，旧值不会配新图；
            // 保留它供交叉淡化快照取用。下半占位走 prev strip，不闪黑。
            let made = await CoverEdge.make(from: image)
            guard !Task.isCancelled else { return }
            guard let made else {
                seamlessLog795.error("795 CoverEdge unavailable for key \(imageKey, privacy: .public), keeping placeholder strip")
                return
            }
            CoverEdgeCache794.shared.set(made, for: cacheKey795)
            edge = made; edgeKey795 = cacheKey795
        }
    }

    /// strip 12 像素最大通道值 0...1（与 shader highlight=peak 通道同口径）
    private static func stripPeak795(_ edge: CoverEdge) -> Double {
        stripStats1075(edge).peak
    }

    /// 1075 sRGB 分量线性化（相对亮度公式）
    private static func linear1075(_ v: Double) -> Double {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    /// 1075 strip 峰值通道 + 12 像素最大相对亮度（局部亮斑口径）
    private static func stripStats1075(_ edge: CoverEdge) -> (peak: Double, luminance: Double) {
        guard let cg = edge.strip.cgImage else { return (0, 0) }
        var raw = [UInt8](repeating: 0, count: 12 * 4)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(data: &raw, width: 12, height: 1, bitsPerComponent: 8,
                                  bytesPerRow: 12 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: info) else { return (0, 0) }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 12, height: 1))
        var peak: UInt8 = 0
        var luminance = 0.0
        for i in 0..<12 {
            peak = max(peak, raw[i * 4], raw[i * 4 + 1], raw[i * 4 + 2])
            let l = 0.2126 * linear1075(Double(raw[i * 4]) / 255)
                + 0.7152 * linear1075(Double(raw[i * 4 + 1]) / 255)
                + 0.0722 * linear1075(Double(raw[i * 4 + 2]) / 255)
            luminance = max(luminance, l)
        }
        return (Double(peak) / 255, luminance)
    }

    /// 1075 自适应压暗罩不透明度：封面相对亮度（平均色与 strip 亮斑取大）
    /// 压到目标 0.15（白字对比约 5.25:1）；深色/饱和封面不罩保原色。
    private static func scrim1075(_ edge: CoverEdge) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(edge.average).getRed(&r, green: &g, blue: &b, alpha: &a)
        let avgLuminance = 0.2126 * linear1075(Double(r))
            + 0.7152 * linear1075(Double(g))
            + 0.0722 * linear1075(Double(b))
        let luminance = max(avgLuminance, stripStats1075(edge).luminance, edge.bright1077)   // 1077 区域亮区入账
        guard luminance > 0.15 else { return 0 }
        return min(0.62, 1 - pow(0.15 / luminance, 1 / 2.4))
    }

    /// ③ 过渡层：预渲染图或实时 extended+blur22，mask stops 定版不动
    @ViewBuilder
    private func transitionLayer(w: CGFloat, h: CGFloat, ch: CGFloat, r: CGFloat,
                                 image: UIImage, edge: CoverEdge?,
                                 prerendered: UIImage?) -> some View {
        Group {
            if let prerendered {
                Image(uiImage: prerendered)
                    .resizable()
                    .frame(width: w, height: h)
            } else {
                extended(w: w, h: h, ch: ch, image: image, edge: edge)
                    .blur(radius: 22, opaque: true)
            }
        }
        .mask(
            // 1075 ③ 半透（原上半全不透明盖死②，顶部只有一片模糊灰、
            // 律动透不出）：顶段 0.55 让流动律动透出约一半，接缝仍由
            // ①+③ 叠合抹平；下段渐隐口径不变。
            LinearGradient(stops: [
                .init(color: .black.opacity(0.55), location: 0),
                .init(color: .black.opacity(0.55), location: r * 0.60),
                .init(color: .black.opacity(0.30), location: r * 0.95),
                .init(color: .clear, location: min(1, r * 1.25))
            ], startPoint: .top, endPoint: .bottom)
        )
    }

    @ViewBuilder
    private func extended(w: CGFloat, h: CGFloat, ch: CGFloat,
                          image: UIImage, edge: CoverEdge?) -> some View {
        VStack(spacing: 0) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: w, height: ch)
                .clipped()

            ZStack {
                if let edge {
                    Image(uiImage: edge.strip)
                        .resizable()
                        .interpolation(.high)
                    LinearGradient(colors: [.clear, edge.average],
                                   startPoint: .top, endPoint: .bottom)
                } else {
                    Color.black.opacity(0.4)
                }
            }
            .frame(width: w, height: max(0, h - ch))
        }
    }
}
