import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

// 1051 歌手页 Apple Music 式（用户代码 + 无缝修正）：
// 底色 = 边缘取色（左右 12% + 顶边 10%，上部 69% 行）HSV 压亮度，
// outS=min(0.55,s*0.9)（1053 去饱和下限：灰边图 s≈0 时旧下限 0.18 把任意
// 色相放大成暗红棕），恒深底白字。
// 1056 修浅色/白底黑白照露馅（4minute 真机：下半页平灰+头图底横线）：
// 旧 outV=min(v*0.78,0.44) 对近白边缘压成 0.44 中灰，模糊层 38% 再掺浅图
// 抬到约 0.58，白字对比约 3:1 且整片死灰。改三处：①亮度封顶随饱和度
// （灰/白边 cap 0.30 炭灰，有色 cap 0.44 不变，IU 绿底一字不动）；
// ②模糊层按边缘亮度自适应压暗（白边压约 0.31、IU 几乎不压）后以 50%
// 铺底，流动感保留、复合亮度回到白字对比 ≥4.5；③背景层加向下渐深
// （顶透明→底黑 38%），下半页有纵深不再平灰。头图底横线根因在
// MusicPages 头图 mask/offset 顺序，同批修。
// 只歌手页用；专辑页继续旧 ArtworkBackground（平均色）不动。

final class ArtistAssets1051: @unchecked Sendable {
    let red: Double, green: Double, blue: Double
    let blurred: CGImage?
    init(red: Double, green: Double, blue: Double, blurred: CGImage?) {
        self.red = red; self.green = green; self.blue = blue; self.blurred = blurred
    }
    static let fallback = ArtistAssets1051(red: 0.13, green: 0.14, blue: 0.13, blurred: nil)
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

    private nonisolated func key(_ source: String, _ cg: CGImage, solid1065: Bool = false) -> String {
        // 1056 底色/压暗公式变，旧缓存作废；1065 iPad 纯色版单独键（无模糊图）
        (solid1065 ? "1065solid|" : "1056|") + source + "|" + ArtworkFingerprint.of(cg)
    }
    nonisolated func cachedAssets(for source: String, solid1065: Bool = false) -> ArtistAssets1051? {
        guard let cg = ArtworkManager.cached(source, .thumb)?.cgImage else { return nil }
        return cache.object(forKey: key(source, cg, solid1065: solid1065) as NSString)?.assets
    }
    func assets(for source: String, solid1065: Bool = false) async -> ArtistAssets1051? {
        guard let img = await ArtworkManager.shared.image(source, .thumb),
              let cg = img.cgImage, !Task.isCancelled else { return nil }
        let k = key(source, cg, solid1065: solid1065)
        if let hit = cache.object(forKey: k as NSString) { return hit.assets }
        if let running = inflight[k] { return await running.value }
        let task = Task.detached(priority: .utility) { Self.compute(img, solid1065: solid1065) }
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
    private nonisolated static func compute(_ image: UIImage, solid1065: Bool = false) -> ArtistAssets1051? {
        guard let edge = edgeAverage1051(image) else { return nil }
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        edge.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        // 1053 M7：不设饱和下限。s≥0.2 时与旧公式相同（s*0.9≥0.18），
        // 只收掉低饱和/灰边被硬抬到 0.18 的假色相，灰边出中性深灰。
        let outS = min(0.55, s * 0.9)
        // 1056 亮度封顶随饱和度：无色相的灰/白边没有颜色撑场面，0.44 是死灰，
        // cap 收到 0.30 出炭灰；饱和度 ≥0.5 的有色边 cap 仍 0.44（IU 不变）。
        let cap1056 = 0.30 + 0.14 * min(s * 2, 1)
        let outV = max(min(v * 0.78, cap1056), 0.18)
        let base = UIColor(hue: h, saturation: outS, brightness: outV, alpha: 1)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, al: CGFloat = 0
        base.getRed(&r, green: &g, blue: &b, alpha: &al)
        // 1056 模糊层自适应压暗：边缘越亮压得越多（白边 v≈1 压 0.31，
        // IU v≈0.46 压约 0.01，贝多芬 v≈0.55 压约 0.06），浅图不再把
        // 复合背景抬成浅灰。压暗在预模糊图上一次做完，滚动零实时滤镜。
        let darken1056 = min(max((v - 0.44) * 0.55, 0), 0.32)
        // 1065 iPad 纯色底：只读边缘色，不生成模糊图
        return ArtistAssets1051(red: Double(r), green: Double(g), blue: Double(b),
                                blurred: solid1065 ? nil : blurredCopy1051(image, darken: Float(darken1056)))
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
    private nonisolated static func blurredCopy1051(_ image: UIImage, darken: Float) -> CGImage? {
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
        guard var out = blur.outputImage else { return nil }
        // 1056 自适应压暗 + 微提饱和/对比，浅图模糊层不再洗白背景
        let controls = CIFilter.colorControls()
        controls.inputImage = out
        controls.brightness = -darken
        controls.saturation = 1.06
        controls.contrast = 1.04
        out = controls.outputImage ?? out
        return context.createCGImage(out.cropped(to: ci.extent.integral), from: ci.extent.integral,
                                     format: .RGBA8, colorSpace: colorSpace)
    }
}

/// 歌手页无缝背景：底色 + 同图大模糊层（1056 压暗后 50%）+ 向下渐深，
/// 固定铺满不随内容滚动，无分割线。渐深只在背景层，不压头图本体。
struct ArtistSeamlessBackground1051: ViewModifier {
    let artworkSource: String?
    var solid1065 = false   // 1065 iPad：纯边缘色底，无模糊层无渐深（手机默认关不变）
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
                let cached = provider.cachedAssets(for: source, solid1065: solid1065)
                let loaded: ArtistAssets1051?
                if let cached { loaded = cached } else { loaded = await provider.assets(for: source, solid1065: solid1065) }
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
            if !solid1065, let img = p.blurred {
                Image(decorative: img, scale: 1)
                    .resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .opacity(0.50)   // 1056 模糊层已自适应压暗，占比 38%→50% 保流动感
            }
            // 1056 向下渐深：名字/卡片区往下逐段沉下去，下半页不再整片平灰；
            // 顶部为零，头图淡出区背景仍是同图模糊色，不制造新交界。
            if !solid1065 {
                LinearGradient(stops: [.init(color: .clear, location: 0),
                                       .init(color: .black.opacity(0.22), location: 0.45),   // 1064 中段渐深加深，暗边白中心图名字区不发灰
                                       .init(color: .black.opacity(0.38), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

extension View {
    func artistSeamlessBackground1051(_ source: String?, solid1065: Bool = false) -> some View {
        modifier(ArtistSeamlessBackground1051(artworkSource: source, solid1065: solid1065))
    }

    /// 1051 分区卡：白 10% 底、圆角 26、白 14% 描边 1（不加 padding，调用方内边距不变）
    /// 1068 old1068=true（手机恢复1051前）：628 平淡底白 8%、圆角 20、无描边无影，
    /// 浅底时随 colorScheme 翻黑 8%（旧卡墨色口径）；iPad 默认 false 保持 1051 卡。
    func artistCard1051(old1068: Bool = false) -> some View {
        modifier(ArtistCard1068(old: old1068))
    }
}


/// 1068 分区卡两档（见 artistCard1051 注释）
private struct ArtistCard1068: ViewModifier {
    var old: Bool
    @Environment(\.colorScheme) private var scheme1068
    func body(content: Content) -> some View {
        if old {
            content
                .background {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill((scheme1068 == .dark ? Color.white : Color.black).opacity(0.08))
                }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            content
                .background {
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
}
