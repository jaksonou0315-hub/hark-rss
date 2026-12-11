import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// 1.23.136 播放页 / 歌词页背景：Progressive Depth of Field（渐进景深）。
/// 1.23.138 新规则：整张封面清晰；下方 = 底部 20% 条带翻转拉伸铺满；封面底边起 80pt 内模糊 0→36pt；
/// 饱和度随之 +45%；按下半区亮度自适应压暗（0.12…0.45）。换歌时用 CIMaskedVariableBlur 生成一张图并缓存，不做实时模糊。
enum PDOF {
    nonisolated(unsafe) private static let cache = NSCache<NSString, UIImage>()
    nonisolated(unsafe) private static let ctx = CIContext(options: [.useSoftwareRenderer: false])

    @MainActor static func image(cover: String?, size: CGSize) async -> UIImage? {
        guard let c = cover, !c.isEmpty, size.width > 0 else { return nil }
        let key = "v3|\(c)|\(Int(size.width))x\(Int(size.height))" as NSString
        if let v = cache.object(forKey: key) { return v }
        var img = MusicCoverCache.image(c)
        if img == nil, c.hasPrefix("http"), let u = URL(string: c) { img = await MusicCoverCache.load(u) }
        guard let cg = img?.cgImage else { return nil }
        let out = await Task.detached(priority: .userInitiated) { render(cg, size: size) }.value
        if let out { cache.setObject(out, forKey: key) }
        return out
    }

    nonisolated static func render(_ cg: CGImage, size: CGSize) -> UIImage? {
        // 输出宽 720 px，按屏幕比例
        let W: CGFloat = 720, H = (W * size.height / size.width).rounded()
        let pt = W / size.width                       // 1pt 对应的像素
        var src = CIImage(cgImage: cg)
        // 裁成正方形再缩放到全宽
        let e = src.extent, side = min(e.width, e.height)
        src = src.cropped(to: CGRect(x: e.midX - side / 2, y: e.midY - side / 2, width: side, height: side))
            .transformed(by: CGAffineTransform(translationX: -(e.midX - side / 2), y: -(e.midY - side / 2)))
        let s = W / side
        let sq = src.transformed(by: CGAffineTransform(scaleX: s, y: s))          // 0…W 正方形
        // CoreImage 原点在左下：封面放在顶部 [H-W, H]
        let top = sq.transformed(by: CGAffineTransform(translationX: 0, y: H - W))
        let rect = CGRect(x: 0, y: 0, width: W, height: H)
        let coverBottom = H - W
        // 1.23.138：封面下方 = 封面底部 20% 条带上下翻转后拉伸铺满到底
        var canvas = top
        if coverBottom > 1 {
            // 1.23.205：跳过封面最底 2% 的边线，避免翻转后出现一条硬分割线
            let e0 = W * 0.02
            let strip = sq.cropped(to: CGRect(x: 0, y: e0, width: W, height: W * 0.2))
                .transformed(by: CGAffineTransform(translationX: 0, y: -e0))
                .transformed(by: CGAffineTransform(scaleX: 1, y: -coverBottom / (W * 0.2)))
                .transformed(by: CGAffineTransform(translationX: 0, y: coverBottom))
            canvas = top.composited(over: strip)
        }
        canvas = canvas.clampedToExtent()
        // 模糊：封面底边 0 → 80pt 内到最大 36pt，之后保持；封面本身完全清晰
        let ramp = { (len: CGFloat) -> CIImage? in
            let g = CIFilter.smoothLinearGradient()
            g.point0 = CGPoint(x: 0, y: coverBottom + 20 * pt); g.color0   // 1.23.205：模糊从封面底边上方 20pt 开始，接缝不再是一条线
            = CIColor(red: 0, green: 0, blue: 0)
            g.point1 = CGPoint(x: 0, y: coverBottom - len); g.color1 = CIColor(red: 1, green: 1, blue: 1)
            return g.outputImage?.cropped(to: rect)
        }
        guard let mask = ramp(80 * pt) else { return nil }
        let vb = CIFilter.maskedVariableBlur()
        vb.inputImage = canvas; vb.mask = mask; vb.radius = Float(36 * pt)
        guard var out = vb.outputImage?.cropped(to: rect) else { return nil }
        // 饱和度随模糊加到 +45%
        let k = ramp(240 * pt)
        let cc = CIFilter.colorControls(); cc.inputImage = out; cc.saturation = 1.45; cc.brightness = 0; cc.contrast = 1
        if let sat = cc.outputImage?.cropped(to: rect), let k {
            let bl = CIFilter.blendWithMask(); bl.inputImage = sat; bl.backgroundImage = out; bl.maskImage = k
            out = bl.outputImage?.cropped(to: rect) ?? out
        }
        // 自适应压暗：下半区平均亮度 lum，压暗 = 0.12 + max(0, lum-0.45)*0.6，上限 0.45，随过渡带渐入
        var dark: CGFloat = 0.12
        let low = CGRect(x: 0, y: 0, width: W, height: max(1, coverBottom - 100 * pt))
        let avg = CIFilter.areaAverage(); avg.inputImage = out; avg.extent = low
        if let a = avg.outputImage {
            var px = [UInt8](repeating: 0, count: 4)
            ctx.render(a, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            let lum = (0.299 * CGFloat(px[0]) + 0.587 * CGFloat(px[1]) + 0.114 * CGFloat(px[2])) / 255
            dark = min(0.45, 0.12 + max(0, lum - 0.45) * 0.6)
        }
        let shade = CIFilter.smoothLinearGradient()
        shade.point0 = CGPoint(x: 0, y: coverBottom); shade.color0 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
        shade.point1 = CGPoint(x: 0, y: coverBottom - 240 * pt); shade.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: dark)
        if let sh = shade.outputImage?.cropped(to: rect) { out = sh.composited(over: out) }
        guard let res = ctx.createCGImage(out, from: rect) else { return nil }
        return UIImage(cgImage: res)
    }
}

/// 播放页 / 歌词页共用背景
struct PDOFBackground: View {
    var cover: String?
    var fallback: Color
    @State private var img: UIImage?
    var body: some View {
        GeometryReader { g in
            ZStack {
                fallback
                if let img {
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: g.size.width, height: g.size.height).clipped()
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.5), value: img)
            .task(id: "\(cover ?? "")|\(Int(g.size.width))") {
                let s = g.size.width > 0 ? g.size : Device.windowSize
                img = await PDOF.image(cover: cover, size: s)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
