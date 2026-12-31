import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

// 1051 歌手页 Apple Music 式（用户代码 + 无缝修正）：
// 底色 = 边缘取色（左右 12% + 顶边 10%，上部 69% 行）HSV 压亮度
// outV=min(v*0.78,0.44) 下限 0.22，outS=min(0.55,s*0.9)（1053 去饱和下限：
// 灰边图 s≈0 时旧下限 0.18 把任意色相（多为 0）放大成暗红棕），恒深底白字。
// 无缝：整页底下铺同图大模糊层（缩图预模糊，38%）+ 底色（62%）延续到页底，
// 头图淡进这层，名字/控件/卡片后面是流动模糊色，禁止横向分割线。
// 只歌手页用；专辑页继续旧 ArtworkBackground（平均色）不动。

final class ArtistAssets1051: @unchecked Sendable {
    let red: Double, green: Double, blue: Double
    let blurred: CGImage?
    init(red: Double, green: Double, blue: Double, blurred: CGImage?) {
        self.red = red; self.green = green; self.blue = blue; self.blurred = blurred
    }
    static let fallback = ArtistAssets1051(red: 0.16, green: 0.17, blue: 0.16, blurred: nil)
    var base: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: 1) }
}

actor ArtistBackgroundProvider1051 {
    static let shared = ArtistBackgroundProvider1051()
    private final class Box: NSObject {
        let assets: ArtistAssets1051
        init(_ a: ArtistAssets1051) { assets = a }
    }
    private nonisolated(unsafe) let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 60
        c.totalCostLimit = 8 * 1_024 * 1_024
        return c
    }()
    private var inflight: [String: Task<ArtistAssets1051?, Never>] = [:]

    private nonisolated func key(_ source: String, _ cg: CGImage) -> String {
        "1051|" + source + "|" + ArtworkFingerprint.of(cg)
    }
    nonisolated func cachedAssets(for source: String) -> ArtistAssets1051? {
        guard let cg = ArtworkManager.cached(source, .thumb)?.cgImage else { return nil }
        return cache.object(forKey: key(source, cg) as NSString)?.assets
    }
    func assets(for source: String) async -> ArtistAssets1051? {
        guard let img = await ArtworkManager.shared.image(source, .thumb),
              let cg = img.cgImage, !Task.isCancelled else { return nil }
        let k = key(source, cg)
        if let hit = cache.object(forKey: k as NSString) { return hit.assets }
        if let running = inflight[k] { return await running.value }
        let task = Task.detached(priority: .utility) { Self.compute(img) }
        inflight[k] = task
        let result = await task.value
        inflight[k] = nil
        if let result {
            cache.setObject(Box(result), forKey: k as NSString,
                            cost: result.blurred.map { $0.width * $0.height * 4 } ?? 0)
        }
        return result
    }

    /// 边缘取色 + HSV 压亮度 + 缩图大模糊。nonisolated，只在 detached 跑。
    private nonisolated static func compute(_ image: UIImage) -> ArtistAssets1051? {
        guard let edge = edgeAverage1051(image) else { return nil }
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        edge.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        let outV = max(min(v * 0.78, 0.44), 0.22)
        // 1053 M7：不设饱和下限。s≥0.2 时与旧公式相同（s*0.9≥0.18），
        // 只收掉低饱和/灰边被硬抬到 0.18 的假色相，灰边出中性深灰。
        let outS = min(0.55, s * 0.9)
        let base = UIColor(hue: h, saturation: outS, brightness: outV, alpha: 1)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, al: CGFloat = 0
        base.getRed(&r, green: &g, blue: &b, alpha: &al)
        return ArtistAssets1051(red: Double(r), green: Double(g), blue: Double(b),
                                blurred: blurredCopy1051(image))
    }

    /// 左右 12% + 顶边 10%，上部 69% 行（60×75 网格：左右各 7 列、顶 7 行、行 0..<52）。
    /// UIImage.draw 尊重 orientation；渲染失败安全回退 nil，不强制解包；
    /// premultiplied alpha 逐像素去预乘，透明像素不参与平均。
    private nonisolated static func edgeAverage1051(_ image: UIImage) -> UIColor? {
        let w = 60, h = 75
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let small = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        guard let cg = small.cgImage,
              let data = cg.dataProvider?.data,
              let ptr = CFDataGetBytePtr(data) else { return nil }
        let bpr = cg.bytesPerRow
        let bpp = cg.bitsPerPixel / 8
        // 1053 H1：渲染器实际给 BGRA（premultipliedFirst + byteOrder32Little），
        // 旧代码按 RGBA 直读致红蓝互换。按 bitmapInfo 的字节序+alpha 位置定通道偏移，
        // 认不出的格式宁可回退 nil（兜底底色），不读错色。
        guard bpp == 4, cg.bitsPerComponent == 8, cg.width >= w, cg.height >= h else { return nil }
        let alphaFirst: Bool
        let premultiplied: Bool
        switch cg.alphaInfo {
        case .premultipliedFirst: alphaFirst = true; premultiplied = true
        case .premultipliedLast: alphaFirst = false; premultiplied = true
        case .first, .noneSkipFirst: alphaFirst = true; premultiplied = false
        case .last, .noneSkipLast: alphaFirst = false; premultiplied = false
        default: return nil   // .none/.alphaOnly 等无 RGB 通道可读
        }
        let hasAlpha = cg.alphaInfo != .noneSkipFirst && cg.alphaInfo != .noneSkipLast
        // 逻辑序（alphaFirst ? ARGB : RGBA）按字节序落到内存：大端同序，小端逆序。
        // byteOrderDefault 在小端机（iPhone/iPad）等同 32Little。
        let order = cg.bitmapInfo.intersection(.byteOrderMask)
        // 注意不能 switch：CGBitmapInfo 是 OptionSet，~= 是 contains 匹配，
        // .byteOrderDefault（rawValue 0）恒命中会把大端误判小端，必须精确等值比。
        let littleEndian: Bool
        if order == .byteOrder32Little || order == .byteOrderDefault {
            littleEndian = true
        } else if order == .byteOrder32Big {
            littleEndian = false
        } else {
            return nil
        }
        // 逻辑通道序下标：A=alphaFirst?0:3, R/G/B 依次排其余位；内存偏移 = 大端同下标、小端 3-下标
        func off(_ logical: Int) -> Int { littleEndian ? 3 - logical : logical }
        let rOff = off(alphaFirst ? 1 : 0), gOff = off(alphaFirst ? 2 : 1)
        let bOff = off(alphaFirst ? 3 : 2), aOff = off(alphaFirst ? 0 : 3)
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        func add(_ x: Int, _ y: Int) {
            let i = y * bpr + x * bpp
            var pr = Double(ptr[i + rOff]), pg = Double(ptr[i + gOff]), pb = Double(ptr[i + bOff])
            if hasAlpha {
                let pa = Double(ptr[i + aOff])
                guard pa > 8 else { return }
                if premultiplied, pa < 255 { pr = pr * 255 / pa; pg = pg * 255 / pa; pb = pb * 255 / pa }
            }
            r += min(pr, 255); g += min(pg, 255); b += min(pb, 255); n += 1
        }
        for y in 0..<52 { for x in 0..<7 { add(x, y); add(w - 1 - x, y) } }
        for y in 0..<7 { for x in 0..<w { add(x, y) } }
        guard n > 0 else { return nil }
        return UIColor(red: r / n / 255, green: g / n / 255, blue: b / n / 255, alpha: 1)
    }

    /// 无缝层模糊图：先缩到长边 120 再 CI 模糊，铺满全屏等效大半径，滚动零实时 blur。
    private nonisolated static func blurredCopy1051(_ image: UIImage) -> CGImage? {
        guard let cg = image.cgImage else { return nil }
        let context = CIContext(options: [.cacheIntermediates: false])
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        // 1053 M8：CIImage(cgImage:) 不带 EXIF 方向，带方向的歌手照模糊层会躺倒/
        // 与头图（UIImage 显示尊重 orientation）错位。先按 orientation 转正，
        // 再把 extent 原点归零，后面缩放/裁切口径不变。
        let exif1053: Int32
        switch image.imageOrientation {
        case .up: exif1053 = 1
        case .upMirrored: exif1053 = 2
        case .down: exif1053 = 3
        case .downMirrored: exif1053 = 4
        case .leftMirrored: exif1053 = 5
        case .right: exif1053 = 6
        case .rightMirrored: exif1053 = 7
        case .left: exif1053 = 8
        @unknown default: exif1053 = 1
        }
        var ci = CIImage(cgImage: cg).oriented(forExifOrientation: exif1053)
        if ci.extent.origin != .zero {
            ci = ci.transformed(by: CGAffineTransform(translationX: -ci.extent.origin.x,
                                                      y: -ci.extent.origin.y))
        }
        let dim = max(ci.extent.width, ci.extent.height)
        if dim > 120 {
            let scale = CIFilter.lanczosScaleTransform()
            scale.inputImage = ci
            scale.scale = Float(120 / dim)
            scale.aspectRatio = 1
            ci = scale.outputImage ?? ci
        }
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = ci.clampedToExtent()
        blur.radius = 24
        guard let out = blur.outputImage else { return nil }
        return context.createCGImage(out.cropped(to: ci.extent.integral), from: ci.extent.integral,
                                     format: .RGBA8, colorSpace: colorSpace)
    }
}

/// 歌手页无缝背景：底色 + 同图大模糊层（38%）固定铺满，不随内容滚动，无黑渐变、无分割线。
struct ArtistSeamlessBackground1051: ViewModifier {
    let artworkSource: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var assets: ArtistAssets1051?
    @State private var backgroundID = 0

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { geo in
                    ZStack {
                        ArtistAssets1051.fallback.base
                        layer(assets ?? .fallback, size: geo.size)
                            .id(backgroundID)
                            .transition(reduceMotion ? .identity : .asymmetric(
                                insertion: .opacity,
                                removal: .opacity.animation(.linear(duration: 0.001).delay(0.55))))
                            .zIndex(Double(backgroundID))
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
            .environment(\.colorScheme, .dark)   // 1051 底色亮度封顶 0.44 恒深底，白字恒定
            .task(id: artworkSource ?? "") {
                guard let source = artworkSource, !source.isEmpty else {
                    assets = nil; backgroundID += 1
                    return
                }
                let provider = ArtistBackgroundProvider1051.shared
                let cached = provider.cachedAssets(for: source)
                let loaded: ArtistAssets1051?
                if let cached { loaded = cached } else { loaded = await provider.assets(for: source) }
                guard !Task.isCancelled else { return }
                guard let loaded else {
                    assets = nil; backgroundID += 1
                    return
                }
                let animation: Animation? = reduceMotion || (assets == nil && cached != nil)
                    ? nil
                    : .timingCurve(0.25, 0, 0.2, 1, duration: assets == nil ? 0.4 : 0.55)
                withAnimation(animation) {
                    assets = loaded
                    backgroundID += 1
                }
            }
    }

    private func layer(_ p: ArtistAssets1051, size: CGSize) -> some View {
        ZStack {
            p.base
            if let img = p.blurred {
                Image(decorative: img, scale: 1)
                    .resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .opacity(0.38)   // 预览口径：模糊图 38% + 底色 62%
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

extension View {
    func artistSeamlessBackground1051(_ source: String?) -> some View {
        modifier(ArtistSeamlessBackground1051(artworkSource: source))
    }

    /// 1051 分区卡：白 10% 底、圆角 26、白 14% 描边 1（不加 padding，调用方内边距不变）
    func artistCard1051() -> some View {
        background {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color.white.opacity(0.10))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}
