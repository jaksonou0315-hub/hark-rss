import SwiftUI
import UIKit

// 1.23.252 音乐专辑页 Cinematic Transition（第二阶段，沿用 DetailZoom.swift 的做法）
// - 封面格子本身用 matchedTransitionSource 登记（带格子自己的圆角），专辑页用 navigationTransition(.zoom) 从那张封面放大进来，
//   返回 / 侧滑返回自动反向缩回原格子，可中途打断。Namespace 复用环境值 detailZoomNS（影视首页 / 影视搜索栈根已有，音乐搜索栈根新加）。
// - 转场 id = 「m|哪一排|专辑 id」，通过 MusicRoute.album(专辑 id, MusicNavContext) 压栈带过去，同一张专辑出现在几排时缩回到点的那一张。
// - 没有 Namespace 的栈（播放页「前往专辑」sheet、有声书栈）照常普通推入。
// - 专辑页背景：1.23.252 补 改为 MusicTransitionKit.swift 的 BackgroundCrossfade（小模糊图 + 主色渐变 + 专辑页专用慢速流动渐变，换封面 0.5 秒交叉淡入）。

enum MusicZoom {
    static func src(_ albumId: String, _ row: String) -> String { "m|" + row + "|" + albumId }
    /// 带转场来源的专辑页路由
    @MainActor static func route(_ albumId: String, _ row: String) -> MusicRoute {
        let id = src(albumId, row)
        return .album(albumId, MusicNavContext(sourcePage: row, sourceID: id, targetID: id, imageKey: MusicStore.shared.album(albumId)?.cover))
    }
    /// 1.23.252 补 歌手 ID：MusicEntity.artistID（别名合并后的主名规整后取哈希）。中文 / 英文等不同写法是同一个 ID，
    /// zoom id、路由、背景 / 主色缓存键都用它；来源和目的地同一个函数算，永远一致
    @MainActor static func artistID(_ name: String) -> String { MusicEntity.artistID(name) }
    /// 转场 id「a|排|歌手 ID」
    @MainActor static func artistSrc(_ name: String, _ row: String) -> String { "a|" + row + "|" + artistID(name) }
    @MainActor static func artistRoute(_ name: String, _ row: String) -> MusicRoute {
        let id = artistSrc(name, row)
        return .artist(artistID(name), MusicNavContext(sourcePage: row, sourceID: id, targetID: id, imageKey: RelatedArtistsRow.cover(ArtistAlias.canon(name))))
    }
    /// 歌手页背景 / 主色按歌手 ID 另存的缓存键
    @MainActor static func artistLookKey(_ name: String) -> String { "artist|" + artistID(name) }
}

/// 1.23.252 补 圆形歌手头像登记为缩放来源：圆 → 歌手页全宽大图（系统 zoom 负责圆角过渡，不拉伸）
private struct MusicArtistZoomSource: ViewModifier {
    @Environment(\.detailZoomNS) private var ns
    let id: String
    @State private var visible = true
    @ViewBuilder func body(content: Content) -> some View {
        if let ns {
            content.matchedTransitionSource(id: visible ? id : id + "|off", in: ns) { c in
                c.clipShape(RoundedRectangle(cornerRadius: 999))   // 只支持 RoundedRectangle：大圆角即圆形
            }
            .onScrollVisibilityChange(threshold: 0.2) { visible = $0 }      // 1.23.252 补 滚出可见范围 → 返回用普通动画
        } else {
            content
        }
    }
}

/// 封面图本身登记为缩放来源（圆角和格子一致，MusicCover 用的是非 continuous 圆角）
/// 1.23.252 补：格子滚出横向排 / 列表可见范围时换成一个不会被找到的 id，返回时系统改用普通返回动画，不会飞到错的位置
private struct MusicZoomSource: ViewModifier {
    @Environment(\.detailZoomNS) private var ns
    let id: String
    let corner: CGFloat
    @State private var visible = true
    /// 1.23.252 补 ArtworkManager：记下这一排出现过的专辑（顺序），专辑页用来预取相邻专辑
    var albumId: String = ""
    var row: String = ""
    @ViewBuilder func body(content: Content) -> some View {
        if let ns {
            content.matchedTransitionSource(id: visible ? id : id + "|off", in: ns) { c in
                c.clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))   // 1.23.252 补 格子圆角 → 0 连续过渡
            }
            .onScrollVisibilityChange(threshold: 0.2) { visible = $0 }
            .onAppear { MusicRowMemory.saw(row, albumId) }
        } else {
            content
                .onAppear { MusicRowMemory.saw(row, albumId) }
        }
    }
}

/// 专辑页 / 歌手页：从对应封面 / 头像 zoom 进来（只有带 MusicNavContext 的路由才有来源）
struct MusicZoomDestination: ViewModifier {
    @Environment(\.detailZoomNS) private var ns
    let route: MusicRoute
    @ViewBuilder func body(content: Content) -> some View {
        if let ns, let src = Self.src(route) {
            content.navigationTransition(.zoom(sourceID: src, in: ns))
                .modifier(MusicZoomGate())      // 1.23.252 补 放大途中不接内容点击（防连点再推一页），返回 / 侧滑照常
        } else {
            content
        }
    }
    private static func src(_ r: MusicRoute) -> String? {
        switch r {
        case .album(_, let c?), .artist(_, let c?), .book(_, let c?), .podcast(_, let c?): return c.targetID
        default: return nil
        }
    }
}

extension View {
    /// 专辑封面格子：row = 哪一排（同一张专辑在不同排里 id 不同）
    func musicZoomSource(_ albumId: String, row: String, corner: CGFloat = 8) -> some View {
        modifier(MusicZoomSource(id: MusicZoom.src(albumId, row), corner: corner, albumId: albumId, row: row))
    }
    /// 1.23.252 补 圆形歌手头像（放在头像图本身上，不含名字）
    func musicArtistZoomSource(_ name: String, row: String) -> some View {
        modifier(MusicArtistZoomSource(id: MusicZoom.artistSrc(name, row)))
    }

    /// 专辑页歌曲行渐次出现：标题块开始 0.3 秒后起，每行 0.32 秒淡入 + 上移，错开 30ms，只错开前 12 行；减弱动态效果时只淡入
    func musicRowIn(_ shown: Bool, _ i: Int, _ reduceMotion: Bool = false) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : MusicMotion.rise)
            .animation(.easeOut(duration: MusicMotion.rowDuration)
                .delay(MusicMotion.rowStart + Double(min(max(i, 0), 12)) * MusicMotion.rowStep), value: shown)
    }
}

// MARK: - 封面主色

/// 封面主色（存 RGB，0…1）。深色遮罩 / 播放按钮颜色都由它推出来，色相不变，只调饱和度和亮度：
/// 例 Midnights 主色 (171,118,104) → 遮罩 (56,31,25)，按钮 (209,127,106)
struct AlbumPalette: Equatable, Codable {
    var r: Double
    var g: Double
    var b: Double
    /// 1.23.252 补 第二、第三多的颜色（RGB），专辑页流动渐变用；旧缓存没有就由主色推
    var alts: [[Double]]? = nil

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
    /// 歌手页大播放键图标色（白底上）
    var accent: Color {
        let c = hsb
        if c.s < 0.08 { return Color(white: 0.18) }
        return Color(hue: c.h, saturation: min(max(c.s * 1.2, 0.35), 0.7), brightness: 0.5)
    }
    /// 专辑页流动渐变的三个颜色（中等亮度，叠在模糊封面上低不透明度）
    var flow: [Color] {
        func tone(_ h: CGFloat, _ s: CGFloat) -> Color {
            Color(hue: h, saturation: s < 0.08 ? s : min(max(s * 1.2, 0.3), 0.75), brightness: 0.6)
        }
        let c = hsb
        var out = [tone(c.h, c.s)]
        for a in (alts ?? []).prefix(2) where a.count == 3 {
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, al: CGFloat = 0
            UIColor(red: a[0], green: a[1], blue: a[2], alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &al)
            out.append(tone(h, s))
        }
        let shifts: [CGFloat] = [0.07, 0.93]      // 色相 ±0.07
        var j = 0
        while out.count < 3 && j < shifts.count {
            out.append(tone((c.h + shifts[j]).truncatingRemainder(dividingBy: 1), c.s))
            j += 1
        }
        return out
    }
    /// 1.23.339 Apple Music 式歌手页：顶部歌手图什么颜色，往下滑整页背景就是什么颜色。
    /// 色相不变、饱和度略提，亮度自上而下递减（顶部衔接大图底部，向下压深保白字/清玻璃卡对比）；
    /// 灰图退中性深灰，不染假色
    var pageTop: Color { pageTone(0.40) }
    var pageMid: Color { pageTone(0.27) }
    var pageBottom: Color { pageTone(0.14) }
    private func pageTone(_ brightness: CGFloat) -> Color {
        let c = hsb
        if c.s < 0.08 { return Color(white: brightness * 0.55) }
        return Color(hue: c.h, saturation: min(max(c.s * 1.15, 0.28), 0.65), brightness: brightness)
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

    /// 只查内存。1.23.252 补：磁盘那份不再在这里同步读（以前第一次调用在 body 里读文件 + 解 JSON），改为后台预热（warm）
    static func cached(_ key: String?) -> AlbumPalette? {
        guard let key, !key.isEmpty else { return nil }
        warm()
        return mem[key]
    }

    static func put(_ p: AlbumPalette, _ key: String) {
        warm()
        mem[key] = p
        scheduleFlush()
    }

    private static func scheduleFlush() {
        guard !flushPending else { return }
        flushPending = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            flush()
        }
    }

    private static var warmTask: Task<Void, Never>?

    /// 后台读 album-palette.json 并合并进内存（只读一次）
    static func warm() {
        guard !diskLoaded, warmTask == nil else { return }
        let url = fileURL
        warmTask = Task { @MainActor in
            let m = await Task.detached(priority: .utility) { () -> [String: AlbumPalette]? in
                guard let d = try? Data(contentsOf: url) else { return nil }
                return try? JSONDecoder().decode([String: AlbumPalette].self, from: d)
            }.value
            if let m { mem.merge(m) { cur, _ in cur } }
            diskLoaded = true
        }
    }

    /// 等磁盘那份读进来（ArtworkManager 生成背景素材前调用，避免重复算已存过的主色）
    static func ready() async {
        warm()
        await warmTask?.value
    }

    private static func flush() {
        flushPending = false
        // 磁盘那份还没读进来：先别写（否则会用不全的内存覆盖文件），等读完再写
        guard diskLoaded else { scheduleFlush(); return }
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
    /// 1.23.252 补 内存警告 / 存储与缓存页清理
    static func clearBlurMemory() { blurCache.removeAllObjects() }

    /// 封面图：1.23.252 补 改走 ArtworkManager（后台 ImageIO 解码，不在主线程读文件 / 判噪点）
    static func source(_ cover: String) async -> UIImage? {
        await ArtworkManager.shared.image(cover, .thumb)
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
        let order = w.indices.sorted { w[$0] > w[$1] }
        guard let best = order.first, w[best] > 0 else {
            let c = Double(n * n)
            return AlbumPalette(r: all.r / c, g: all.g / c, b: all.b / c)
        }
        // 1.23.252 补 再取两个次多的桶（权重至少主色的 8%），给流动渐变用
        let alts = order.dropFirst().prefix(2).filter { w[$0] >= w[best] * 0.08 }.map { [sr[$0] / w[$0], sg[$0] / w[$0], sb[$0] / w[$0]] }
        return AlbumPalette(r: sr[best] / w[best], g: sg[best] / w[best], b: sb[best] / w[best], alts: alts.isEmpty ? nil : alts)
    }
}

// MARK: - 专辑页背景
// 1.23.252 补：原 MusicAlbumBackdrop 换成 MusicTransitionKit.swift 的 BackgroundCrossfade / DynamicAlbumBackground（专辑页、歌手页、播放页共用）
