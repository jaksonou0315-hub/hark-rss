import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// 1.23.136 播放页 / 歌词页背景：Progressive Depth of Field（渐进景深）。
/// 全宽封面上半清晰，从封面约 2/3 处起模糊半径连续增大（0→≈45pt）；封面下方 = 封面翻转延伸后重度虚化，铺满到底；
/// 饱和度略高，底部最多暗 12%，不混灰。换歌时用 CIMaskedVariableBlur 生成一张图并缓存，不做实时模糊。
enum PDOF {
    nonisolated(unsafe) private static let cache = NSCache<NSString, UIImage>()
    nonisolated(unsafe) private static let ctx = CIContext(options: [.useSoftwareRenderer: false])

    @MainActor static func image(cover: String?, size: CGSize) async -> UIImage? {
        guard let c = cover, !c.isEmpty, size.width > 0 else { return nil }
        let key = "\(c)|\(Int(size.width))x\(Int(size.height))" as NSString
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
        // 翻转延伸：封面倒影接在下面，重复到铺满底部
        let flip = sq.transformed(by: CGAffineTransform(scaleX: 1, y: -1)).transformed(by: CGAffineTransform(translationX: 0, y: H - W))
        var canvas = top.composited(over: flip)
        var y = H - 2 * W
        var up = true
        while y > -W {
            let piece = (up ? sq : sq.transformed(by: CGAffineTransform(scaleX: 1, y: -1)).transformed(by: CGAffineTransform(translationX: 0, y: W)))
                .transformed(by: CGAffineTransform(translationX: 0, y: y - W))
            canvas = canvas.composited(over: piece)
            y -= W; up.toggle()
        }
        let rect = CGRect(x: 0, y: 0, width: W, height: H)
        canvas = canvas.clampedToExtent()
        // 延伸部分先整体重度虚化（封面下方），再与清晰封面按渐进遮罩合成
        let heavy = canvas.applyingGaussianBlur(sigma: Double(60 * pt)).cropped(to: rect)
        // 遮罩：白 = 模糊。封面 2/3 处开始 0，封面底边约 0.75，再往下 1
        let blurStart = H - W * 0.66, coverBottom = H - W
        let g = CIFilter.smoothLinearGradient()
        g.point0 = CGPoint(x: 0, y: blurStart); g.color0 = CIColor(red: 0, green: 0, blue: 0)
        g.point1 = CGPoint(x: 0, y: coverBottom - W * 0.12); g.color1 = CIColor(red: 1, green: 1, blue: 1)
        guard let mask = g.outputImage?.cropped(to: rect) else { return nil }
        let vb = CIFilter.maskedVariableBlur()
        vb.inputImage = canvas
        vb.mask = mask
        vb.radius = Float(45 * pt)
        guard var out = vb.outputImage?.cropped(to: rect) else { return nil }
        // 封面以下换成重度虚化层（同一遮罩 → 无硬边）
        let blend = CIFilter.blendWithMask()
        let g2 = CIFilter.smoothLinearGradient()
        g2.point0 = CGPoint(x: 0, y: coverBottom + W * 0.05); g2.color0 = CIColor(red: 0, green: 0, blue: 0)
        g2.point1 = CGPoint(x: 0, y: coverBottom - W * 0.25); g2.color1 = CIColor(red: 1, green: 1, blue: 1)
        blend.inputImage = heavy; blend.backgroundImage = out; blend.maskImage = g2.outputImage?.cropped(to: rect)
        out = blend.outputImage?.cropped(to: rect) ?? out
        // 饱和度略高
        let cc = CIFilter.colorControls(); cc.inputImage = out; cc.saturation = 1.18; cc.brightness = 0; cc.contrast = 1
        out = cc.outputImage?.cropped(to: rect) ?? out
        // 底部最多暗 12%（乘黑，不混灰）
        let shade = CIFilter.smoothLinearGradient()
        shade.point0 = CGPoint(x: 0, y: H * 0.45); shade.color0 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
        shade.point1 = CGPoint(x: 0, y: 0); shade.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 0.12)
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
