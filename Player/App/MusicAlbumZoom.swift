import SwiftUI
import UIKit

// 1.23.252 音乐专辑页 Cinematic Transition（第二阶段，沿用 DetailZoom.swift 的做法）
// - 封面格子本身用 matchedTransitionSource 登记（带格子自己的圆角），专辑页用 navigationTransition(.zoom) 从那张封面放大进来，
//   返回 / 侧滑返回自动反向缩回原格子，可中途打断。Namespace 复用环境值 detailZoomNS（影视首页 / 影视搜索栈根已有，音乐搜索栈根新加）。
// - 转场 id = 「m|哪一排|专辑 id」，通过 MusicRoute.albumZoom 压栈带过去，同一张专辑出现在几排时缩回到点的那一张。
// - 没有 Namespace 的栈（播放页「前往专辑」sheet、有声书栈）照常普通推入。
// - 专辑页背景：封面缩小高斯模糊（HeroSync.blur）+ 封面主色深色遮罩，静态独立图层；主色从小图算一次，内存 + 小 JSON 磁盘缓存。

enum MusicZoom {
    static func src(_ albumId: String, _ row: String) -> String { "m|" + row + "|" + albumId }
    /// 带转场来源的专辑页路由
    static func route(_ albumId: String, _ row: String) -> MusicRoute { .albumZoom(albumId, src(albumId, row)) }
    /// 1.23.252 补 歌手：转场 id「a|排|歌手名」
    static func artistSrc(_ name: String, _ row: String) -> String { "a|" + row + "|" + name }
    static func artistRoute(_ name: String, _ row: String) -> MusicRoute { .artistZoom(name, artistSrc(name, row)) }
}

/// 1.23.252 补 圆形歌手头像登记为缩放来源：圆 → 歌手页全宽大图（系统 zoom 负责圆角过渡，不拉伸）
private struct MusicArtistZoomSource: ViewModifier {
    @Environment(\.detailZoomNS) private var ns
    let id: String
    @ViewBuilder func body(content: Content) -> some View {
        if let ns {
            content.matchedTransitionSource(id: id, in: ns) { c in
                c.clipShape(Circle())
            }
        } else {
            content
        }
    }
}

/// 封面图本身登记为缩放来源（圆角和格子一致，MusicCover 用的是非 continuous 圆角）
private struct MusicZoomSource: ViewModifier {
    @Environment(\.detailZoomNS) private var ns
    let id: String
    let corner: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if let ns {
            content.matchedTransitionSource(id: id, in: ns) { c in
                c.clipShape(RoundedRectangle(cornerRadius: corner))
            }
        } else {
            content
        }
    }
}

/// 专辑页：从对应封面 zoom 进来（只有 albumZoom 路由才有来源）
struct MusicZoomDestination: ViewModifier {
    @Environment(\.detailZoomNS) private var ns
    let route: MusicRoute
    @ViewBuilder func body(content: Content) -> some View {
        if let ns, let src = Self.src(route) {
            content.navigationTransition(.zoom(sourceID: src, in: ns))
        } else {
            content
        }
    }
    private static func src(_ r: MusicRoute) -> String? {
        switch r {
        case .albumZoom(_, let s), .artistZoom(_, let s): return s
        default: return nil
        }
    }
}

extension View {
    /// 专辑封面格子：row = 哪一排（同一张专辑在不同排里 id 不同）
    func musicZoomSource(_ albumId: String, row: String, corner: CGFloat = 8) -> some View {
        modifier(MusicZoomSource(id: MusicZoom.src(albumId, row), corner: corner))
    }
    /// 1.23.252 补 圆形歌手头像（放在头像图本身上，不含名字）
    func musicArtistZoomSource(_ name: String, row: String) -> some View {
        modifier(MusicArtistZoomSource(id: MusicZoom.artistSrc(name, row)))
    }

    /// 专辑页歌曲行渐次出现：每行错开 40ms，只错开前 12 行，后面的和第 12 行一起出现；减弱动态效果时只淡入
    func musicRowIn(_ shown: Bool, _ i: Int, _ reduceMotion: Bool = false) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            .animation(.easeOut(duration: 0.28).delay(0.06 + Double(min(max(i, 0), 12)) * 0.04), value: shown)
    }
}

// MARK: - 封面主色

/// 封面主色（存 RGB，0…1）。深色遮罩 / 播放按钮颜色都由它推出来，色相不变，只调饱和度和亮度：
/// 例 Midnights 主色 (171,118,104) → 遮罩 (56,31,25)，按钮 (209,127,106)
struct AlbumPalette: Equatable, Codable {
    var r: Double
    var g: Double
    var b: Double

    private var hsb: (h: CGFloat, s: CGFloat, v: CGFloat) {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        UIColor(red: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return (h, s, v)
    }
    var main: Color { Color(red: r, green: g, blue: b) }
    /// 背景遮罩（深）
    var dark: Color {
        let c = hsb
        if c.s < 0.08 { return Color(hue: c.h, saturation: c.s, brightness: 0.16) }
        return Color(hue: c.h, saturation: min(max(c.s * 1.4, 0.2), 0.6), brightness: 0.22)
    }
    /// 「播放」胶囊按钮（亮，配黑字）
    var button: Color {
        let c = hsb
        if c.s < 0.08 { return Color(white: 0.9) }
        return Color(hue: c.h, saturation: min(max(c.s * 1.25, 0.3), 0.62), brightness: 0.82)
    }
}

/// 主色缓存：内存 + Caches/album-palette.json（按封面字符串：本地封面文件名或网络地址）
@MainActor
enum AlbumPaletteStore {
    private static var mem: [String: AlbumPalette] = [:]
    private static var diskLoaded = false
    private static var flushPending = false
    private static var fileURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("album-palette.json")
    }

    static func cached(_ key: String?) -> AlbumPalette? {
        guard let key, !key.isEmpty else { return nil }
        loadDisk()
        return mem[key]
    }

    static func put(_ p: AlbumPalette, _ key: String) {
        loadDisk()
        mem[key] = p
        guard !flushPending else { return }
        flushPending = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            flush()
        }
    }

    private static func loadDisk() {
        guard !diskLoaded else { return }
        diskLoaded = true
        if let d = try? Data(contentsOf: fileURL), let m = try? JSONDecoder().decode([String: AlbumPalette].self, from: d) {
            mem.merge(m) { cur, _ in cur }
        }
    }

    private static func flush() {
        flushPending = false
        if mem.count > 3000 {       // 很小的文件，超了就丢掉一部分
            for k in Array(mem.keys.prefix(mem.count - 2500)) { mem.removeValue(forKey: k) }
        }
        let snap = mem
        let url = fileURL
        Task.detached(priority: .utility) {
            if let d = try? JSONEncoder().encode(snap) { try? d.write(to: url, options: .atomic) }
        }
    }
}

enum AlbumLook {
    /// 模糊背景小图（按封面字符串，内存）
    nonisolated(unsafe) private static let blurCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>(); c.countLimit = 40; return c
    }()
    static func cachedBlur(_ key: String?) -> UIImage? {
        guard let key, !key.isEmpty else { return nil }
        return blurCache.object(forKey: key as NSString)
    }
    static func setBlur(_ img: UIImage, _ key: String) { blurCache.setObject(img, forKey: key as NSString) }

    /// 封面原图：用 MusicCoverCache 已解码 / 已下载的那一份，不重复解码
    @MainActor static func source(_ cover: String) async -> UIImage? {
        if let i = MusicCoverCache.image(cover) { return i }
        if cover.hasPrefix("http"), let u = URL(string: cover) { return await MusicCoverCache.load(u) }
        return nil
    }

    /// 主色：缩到 24×24，按 色相 12 档 × 亮度 3 档 + 灰色 分桶，饱和度高的像素权重大，取权重最大的桶的平均色
    nonisolated static func dominant(_ cg: CGImage) -> AlbumPalette? {
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        let buckets = 12 * 3 + 3
        var w = [Double](repeating: 0, count: buckets)
        var sr = [Double](repeating: 0, count: buckets)
        var sg = [Double](repeating: 0, count: buckets)
        var sb = [Double](repeating: 0, count: buckets)
        var all = (r: 0.0, g: 0.0, b: 0.0)
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
            all.r += r; all.g += g; all.b += b
            let mx = max(r, g, b), mn = min(r, g, b)
            let v = mx, s = mx > 0 ? (mx - mn) / mx : 0
            // 近黑 / 近白不算主色
            if v < 0.1 || (v > 0.95 && s < 0.1) { continue }
            let vb = v < 0.4 ? 0 : (v < 0.7 ? 1 : 2)
            let idx: Int
            if s < 0.12 {
                idx = 36 + vb
            } else {
                var h: Double
                let d = mx - mn
                if mx == r { h = (g - b) / d } else if mx == g { h = 2 + (b - r) / d } else { h = 4 + (r - g) / d }
                h /= 6; if h < 0 { h += 1 }
                idx = min(Int(h * 12), 11) * 3 + vb
            }
            let wt = 1 + s * 2.5
            w[idx] += wt; sr[idx] += r * wt; sg[idx] += g * wt; sb[idx] += b * wt
        }
        guard let best = w.indices.max(by: { w[$0] < w[$1] }), w[best] > 0 else {
            let c = Double(n * n)
            return AlbumPalette(r: all.r / c, g: all.g / c, b: all.b / c)
        }
        return AlbumPalette(r: sr[best] / w[best], g: sg[best] / w[best], b: sb[best] / w[best])
    }
}

// MARK: - 专辑页背景（静态独立图层）

/// 固定深色底 → 模糊封面 + 主色深色遮罩（只在第一次拿到时淡入一次，不做任何循环动画）
struct MusicAlbumBackdrop: View {
    let blurred: UIImage?
    let palette: AlbumPalette?

    var body: some View {
        ZStack {
            HomeStyle.bg
            if let blurred {
                Color.clear.overlay { Image(uiImage: blurred).resizable().scaledToFill() }.clipped()
                    .transition(.opacity)
            }
            if let palette {
                palette.dark.opacity(blurred == nil ? 0.85 : 0.55)
            }
            LinearGradient(stops: [.init(color: .black.opacity(0.15), location: 0),
                                   .init(color: .black.opacity(0.35), location: 0.5),
                                   .init(color: .black.opacity(0.62), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
