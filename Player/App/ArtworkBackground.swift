// SPDX-License-Identifier: GPL-3.0-only
// Standalone extraction of Coda's DetailArtworkBackground (adapted from MeloX).
// ============================================================
// 用途：专辑页 / 歌手页的封面取色背景（平均色 + 中性色混合 + 模糊封面层）
// 745 接入适配：本工程封面是「封面字符串」（本地封面文件名或网络地址），
// 不是统一 URL——不造 URL，loadThumbnail 改走现有 ArtworkManager 真图缓存
// （本地文件/网络统一，thumb 档），其余取色/缓存/过渡数值照用户代码。
// 页面一行：.artworkBackground(album.cover) / .artworkBackground(artistPhoto)
// 子视图 colorScheme 由它覆盖（深封面白字），写死黑/白的文字用 .primary。
// ============================================================
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO

// MARK: - Assets

final class ArtworkBackgroundAssets: @unchecked Sendable {
    let red: Double
    let green: Double
    let blue: Double
    let isDark: Bool
    let blurredImage: CGImage?

    init(red: Double, green: Double, blue: Double, isDark: Bool, blurredImage: CGImage?) {
        self.red = red; self.green = green; self.blue = blue
        self.isDark = isDark; self.blurredImage = blurredImage
    }

    static func fallback(dark: Bool) -> ArtworkBackgroundAssets {
        let v = dark ? 0.16 : 0.88
        return ArtworkBackgroundAssets(red: v, green: v, blue: v, isDark: dark, blurredImage: nil)
    }

    var background: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: 1) }
}

// MARK: - Provider

actor ArtworkBackgroundProvider {
    static let shared = ArtworkBackgroundProvider()

    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private final class Box: NSObject {
        let assets: ArtworkBackgroundAssets
        init(_ a: ArtworkBackgroundAssets) { assets = a }
    }
    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 80
        c.totalCostLimit = 12 * 1_024 * 1_024
        return c
    }()
    private var inflight: [String: Task<ArtworkBackgroundAssets?, Never>] = [:]

    func cachedAssets(for source: String) -> ArtworkBackgroundAssets? {
        cache.object(forKey: source as NSString)?.assets
    }

    func assets(for source: String) async -> ArtworkBackgroundAssets? {
        if let hit = cache.object(forKey: source as NSString) { return hit.assets }
        if let running = inflight[source] { return await running.value }
        let task = Task<ArtworkBackgroundAssets?, Never> { await compute(source) }
        inflight[source] = task
        let result = await task.value
        inflight[source] = nil
        return result
    }

    /// 745 真图：走 ArtworkManager（本地封面文件/网络地址统一、已有缓存），不造 URL。
    private func loadThumbnail(_ source: String) async -> CGImage? {
        await ArtworkManager.shared.image(source, .thumb)?.cgImage
    }

    private func compute(_ source: String) async -> ArtworkBackgroundAssets? {
        guard let cg = await loadThumbnail(source), !Task.isCancelled else { return nil }
        var image = CIImage(cgImage: cg)
        let dimension = max(image.extent.width, image.extent.height)
        if dimension > 160 {
            let scale = CIFilter.lanczosScaleTransform()
            scale.inputImage = image
            scale.scale = Float(160 / dimension)
            scale.aspectRatio = 1
            image = scale.outputImage ?? image
        }

        // 1. Average color of the whole image.
        let average = CIFilter.areaAverage()
        average.inputImage = image
        average.extent = image.extent
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let avg = average.outputImage else { return nil }
        context.render(avg, toBitmap: &pixel, rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: colorSpace)
        let r = Double(pixel[0]) / 255
        let g = Double(pixel[1]) / 255
        let b = Double(pixel[2]) / 255

        // 2. Light or dark verdict, then blend toward a neutral.
        let isDark = r * 0.2126 + g * 0.7152 + b * 0.0722 < 0.52
        let weight = isDark ? 0.38 : 0.30
        let neutral = isDark ? 0.055 * 0.62 : 0.94 * 0.70

        // 3. Blurred copy of the artwork for the texture layer.
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = image.clampedToExtent()
        blur.radius = 18
        let blurred = blur.outputImage.flatMap {
            context.createCGImage($0.cropped(to: image.extent.integral), from: image.extent.integral,
                                  format: .RGBA8, colorSpace: colorSpace)
        }

        let assets = ArtworkBackgroundAssets(red: r * weight + neutral,
                                             green: g * weight + neutral,
                                             blue: b * weight + neutral,
                                             isDark: isDark, blurredImage: blurred)
        cache.setObject(Box(assets), forKey: source as NSString,
                        cost: blurred.map { $0.width * $0.height * 4 } ?? 0)
        return assets
    }
}

// MARK: - Modifier

struct ArtworkBackground: ViewModifier {
    /// 封面字符串（本地文件名或网络地址），nil/空 = 无封面退兜底
    let artworkSource: String?

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var assets: ArtworkBackgroundAssets?
    @State private var backgroundID = 0
    @State private var foregroundScheme: ColorScheme?

    private var palette: ArtworkBackgroundAssets {
        assets ?? .fallback(dark: systemScheme == .dark)
    }

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { geo in
                    ZStack {
                        // Opaque base so the dissolve never shows through.
                        ArtworkBackgroundAssets.fallback(dark: systemScheme == .dark).background
                        layer(palette, size: geo.size)
                            .id(backgroundID)
                            // Outgoing layer stays opaque until the new one covers it,
                            // avoiding a gray dip mid-dissolve.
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
            .environment(\.colorScheme, foregroundScheme ?? systemScheme)
            .task(id: artworkSource ?? "") {
                guard let source = artworkSource, !source.isEmpty else {
                    // 745 无封面不留上一张背景/字色
                    assets = nil; foregroundScheme = nil; backgroundID += 1
                    return
                }
                let provider = ArtworkBackgroundProvider.shared
                let cached = await provider.cachedAssets(for: source)
                let loaded: ArtworkBackgroundAssets?
                if let cached { loaded = cached } else { loaded = await provider.assets(for: source) }
                guard !Task.isCancelled else { return }
                guard let loaded else {
                    assets = nil; foregroundScheme = nil; backgroundID += 1
                    return
                }

                let duration = assets == nil ? 0.4 : 0.55
                let animation: Animation? = reduceMotion || (assets == nil && cached != nil)
                    ? nil
                    : .timingCurve(0.25, 0, 0.2, 1, duration: duration)
                withAnimation(animation) {
                    assets = loaded
                    backgroundID += 1
                }
                var t = Transaction(animation: nil)
                t.disablesAnimations = true
                withTransaction(t) { foregroundScheme = loaded.isDark ? .dark : .light }
            }
    }

    private func layer(_ p: ArtworkBackgroundAssets, size: CGSize) -> some View {
        ZStack {
            p.background
            if let img = p.blurredImage {
                Image(decorative: img, scale: 1)
                    .resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .opacity(0.22)
            }
            LinearGradient(colors: p.isDark
                ? [.black.opacity(0.08), .black.opacity(0.24), .black.opacity(0.40)]
                : [.white.opacity(0.06), .white.opacity(0.16), .white.opacity(0.30)],
                startPoint: .top, endPoint: .bottom)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

extension View {
    /// Album or artist page background tinted from its artwork.
    /// source：封面字符串（本地文件名或网络地址）
    func artworkBackground(_ source: String?) -> some View {
        modifier(ArtworkBackground(artworkSource: source))
    }
}
