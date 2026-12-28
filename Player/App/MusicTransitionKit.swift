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

/// 1.23.495 海报背景两种样式：cinematic494 为 492-494 新参数（音乐各页/歌手页/有声书首页详情作者页）；
/// legacy449 为 449-450 原海报背景，只给有声书播放页（用户指令：有声书播放界面不可以改动，恢复原样）。
enum PosterBgStyle495 {
    case cinematic494
    case legacy449
}

/// 1.23.449 海报颗粒（492 曾删除，495 随有声书播放页恢复原背景一并恢复原实现）
struct PosterGrain449: View {
    var body: some View {
        Canvas { ctx, size in
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func rnd() -> Double {
                seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
                return Double(seed % 10000) / 10000
            }
            for _ in 0..<900 {
                let x = rnd() * size.width, y = rnd() * size.height
                let white = rnd() > 0.5
                ctx.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)),
                         with: .color(white ? Color.white.opacity(0.045) : Color.black.opacity(0.05)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 1.23.494 海报背景调到用户参考图感觉（492 Cinematic 原参数 opacity0.48+黑35/72/纯黑渲染太黑，
/// 用户要封面模糊色明显透出、整页有色彩氛围、越往下越暗但不大面积纯黑）：
/// 纯黑底兜底 + 封面放大超出屏幕 50pt scaledToFill + blur 42 + saturation 1.15 提封面自身色
/// + opacity 0.92 + 黑渐变顶 0.22 → 中 0.42 → 底 0.82（底部暗但封面色仍透）。
/// 音乐首页/搜索/专辑详情/歌手页/播放页、有声书首页/详情/作者页共用一处生效；喂图规则不变。
/// 1.23.495 有声书播放页例外走 legacy449 原背景（见下），其余页面不变。
struct DynamicAlbumBackground: View {
    let image: UIImage?
    let accentColor: Color?   // cinematic494 不再取色光影；legacy449 取色光影用
    var navy = false          // 兼容旧调用
    var style: PosterBgStyle495 = .cinematic494

    var body: some View {
        if style == .legacy449 {
            legacy449Body
        } else {
            cinematic494Body
        }
    }

    /// 1.23.449-450 原海报背景（495 逐字恢复，只给有声书播放页）：
    /// 石墨渐变底 + 海报 scale1.18 blur40 saturation1.05 + 取色光影双 Radial
    /// + 黑遮罩 55%→65%→75% + 石墨玻璃斜光 + PosterGrain449 颗粒
    private var legacy449Body: some View {
        ZStack {
            // 石墨底（无海报时也是石墨玻璃质感，不露纯黑）
            LinearGradient(colors: [Color(red: 0.145, green: 0.153, blue: 0.173),
                                    Color(red: 0.075, green: 0.080, blue: 0.094)] as [Color],
                           startPoint: .top, endPoint: .bottom)
            if let image {
                Color.clear.overlay {
                    Image(uiImage: image).resizable().scaledToFill()
                }
                .scaleEffect(1.18)
                .blur(radius: 40)          // 海报模糊 35–45 取 40
                .saturation(1.05)
                .clipped()
            }
            // 取色光影：主色上光 + 下影
            if let accentColor {
                RadialGradient(colors: [accentColor.opacity(0.30), Color.clear] as [Color],
                               center: UnitPoint(x: 0.5, y: 0.12), startRadius: 0, endRadius: 480)
                RadialGradient(colors: [accentColor.opacity(0.16), Color.clear] as [Color],
                               center: UnitPoint(x: 0.85, y: 0.92), startRadius: 0, endRadius: 420)
            }
            // 黑遮罩 55% → 65% → 75%
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0),
                                   .init(color: .black.opacity(0.65), location: 0.5),
                                   .init(color: .black.opacity(0.75), location: 1)] as [Gradient.Stop],
                           startPoint: .top, endPoint: .bottom)
            // 石墨玻璃斜光
            LinearGradient(colors: [Color.white.opacity(0.06), Color.clear, Color.black.opacity(0.18)] as [Color],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            PosterGrain449()
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var cinematic494Body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: proxy.size.width + 50, height: proxy.size.height + 50)
                        .clipped()
                        .blur(radius: 42)
                        .saturation(1.15)
                        .opacity(0.92)
                }
                LinearGradient(colors: [Color.black.opacity(0.22),
                                        Color.black.opacity(0.42),
                                        Color.black.opacity(0.82)] as [Color],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .ignoresSafeArea()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
    /// 1.23.267 交叉淡入时长（有声书 / 播客播放页 0.42 秒，其余照旧 0.5 秒）
    var fade: Double = 0.65   // 1.23.449 切换 0.65 秒
    /// 1.23.310 音乐页（专辑/歌手/播放）传 true：深蓝紫统一背景，封面只透氛围
    var navy = false
    /// 1.23.495 背景样式：默认 494 新参数；有声书播放页传 legacy449 恢复原背景
    var style: PosterBgStyle495 = .cinematic494
    var onLook: ((AlbumLook.Look) -> Void)? = nil

    @State private var current: AlbumLook.Look?
    @State private var incoming: AlbumLook.Look?
    @State private var token = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // 1.23.494 海报背景参考图感觉（纯黑底+blur42+saturation1.15+0.92+黑渐变22/42/82）
        ZStack {
            DynamicAlbumBackground(image: nil, accentColor: nil, style: style)
            if let c = current { layer(c) }
            if let n = incoming { layer(n).id(n.key).transition(.opacity) }
        }
        .allowsHitTesting(false)
        .onDisappear {
            if incoming != nil { current = nil }
        }
        .task(id: key + "|" + (fallback ?? "")) { await load() }
    }

    private func layer(_ l: AlbumLook.Look) -> some View {
        DynamicAlbumBackground(image: l.img, accentColor: l.pal?.main, navy: navy, style: style)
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
    /// 935 正在登记的音乐页面（按进入顺序排，末尾最新）。
    /// 注意保活的隐藏搜索页（593 hidden854 只降透明度）不会 onDisappear，
    /// 登记表里同时有 home 与 search 两栈，不能任取一个推——会推到隐藏栈，
    /// 收起播放页后用户看不见推入的页（点不开）。推哪栈由根层当前归属定。
    private static var visible935: [(id: UUID, stack: String)] = []
    /// 935 根层当前归属对应的栈：外层 nil = 根层还没报过（启动初期），
    /// .some(nil) = 当前 tab 没有音乐栈（直播/来源/设置/非音乐搜索），
    /// .some("home"/"search") = 当前正显示的音乐栈。RootView 同步。
    private static var activeStack935: String?? = nil
    /// 935 待推入任务 + 代次：连点前往只推最后一次；延迟期间用户重新
    /// 展开播放页 / 切 tab / 开始拖动即取消，不在背后偷偷推页。
    private static var pending935: Task<Void, Never>?
    private static var pendingGen935 = 0

    static func enter(_ id: UUID, _ stack: String?) {
        guard let stack else { return }
        visible935.removeAll { $0.id == id }
        visible935.append((id, stack))
    }
    static func leave(_ id: UUID) { visible935.removeAll { $0.id == id } }

    /// 935 根层归属同步（HarkPlayerApp.RootView 按 tab + 搜索模式调）
    static func setActiveStack935(_ stack: String?) {
        if let cur = activeStack935, cur == stack { return }
        activeStack935 = .some(stack)
        cancelPending935()   // 切 tab 后旧的待推入作废，不推到已隐藏的栈
    }

    /// 935 取消待推入（重新展开播放页 / 打开电台播客全屏 / 开始拖动时调）
    static func cancelPending935() {
        pendingGen935 += 1
        pending935?.cancel()
        pending935 = nil
    }

    /// 当前真正显示着的音乐栈：根层报过归属就只认归属栈（且该栈确有
    /// 音乐页登记）；没报过（启动初期）退回最新登记的栈。
    private static func currentStack935() -> String? {
        if let active = activeStack935 {
            guard let active, visible935.contains(where: { $0.stack == active }) else { return nil }
            return active
        }
        return visible935.last?.stack
    }

    /// 有音乐页面正显示着的栈：收起播放页（共享封面反向缩回迷你条），等收起动画走完再推入；没有就返回 false（调用方退回原来的 sheet）
    static func open(_ route: MusicRoute) -> Bool {
        // 播放页不在覆盖层（有声书 sheet 里中途换成音乐的情况）或当前 tab 没有正显示的音乐栈：退回原来的 sheet
        guard MusicExpand.shared.isOpen, let stack = currentStack935() else { return false }
        cancelPending935()
        let gen = pendingGen935
        MusicExpand.shared.collapse()
        pending935 = Task { @MainActor in
            // 941 收起弹簧（omega 2π/0.42、zeta 0.86）落定常超 380ms，
            // 935 固定等 380ms 复检 !isOpen 几乎必失败、前往被丢弃点不开。
            // 改轮询等 presented 真落下（上限 2.5 秒），期间代次/归属栈
            // 变了或用户重新展开（expand 会 cancelPending）即作废不推。
            for _ in 0..<50 {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard !Task.isCancelled, gen == pendingGen935 else { return }   // 用户重展开/切 tab 主动作废，不提示
                guard currentStack935() == stack else {
                    // 941 归属栈没了（页面被移除等）不是用户作废：明说，不静默丢弃
                    if gen == pendingGen935 { pending935 = nil }
                    MusicToast851.shared.show("前往已取消：当前页面已切换，请再点一次", seconds: 3.5)
                    return
                }
                if !MusicExpand.shared.isOpen { break }
            }
            guard !Task.isCancelled, gen == pendingGen935 else { return }
            if MusicExpand.shared.isOpen {
                // 941 2.5 秒收起动画还没落定（弹簧被打断/显示链停摆）：
                // 原直接 return 静默丢弃、pending 还留着。兜底强制收掉
                // 覆盖层再推入——能走到这里说明期间用户没重展开（那会
                // cancelPending），强制收起不违背用户意图。
                MusicExpand.shared.dismissNow()
            }
            guard currentStack935() == stack else {
                if gen == pendingGen935 { pending935 = nil }
                MusicToast851.shared.show("前往已取消：当前页面已切换，请再点一次", seconds: 3.5)
                return
            }
            pending935 = nil
            NotificationCenter.default.post(name: .musicOpenRoute, object: nil, userInfo: ["stack": stack, "route": route])
        }
        return true
    }
}

/// 栈根：收到属于自己的「前往」请求就推入
struct MusicStackRoot: ViewModifier {
    let id: String
    @Binding var path: NavigationPath
    /// 935 同一路由 1 秒内重复到达只推一次（菜单延迟动作 + 前往通知
    /// 双路到达时不叠推两页同页，返回要退两次）
    @State private var lastRoute935: MusicRoute?
    @State private var lastAt935 = Date.distantPast
    func body(content: Content) -> some View {
        content
            .environment(\.musicStackID, id)
            .onReceive(NotificationCenter.default.publisher(for: .musicOpenRoute)) { n in
                guard n.userInfo?["stack"] as? String == id, let r = n.userInfo?["route"] as? MusicRoute else { return }
                let now = Date()
                if lastRoute935 == r, now.timeIntervalSince(lastAt935) < 1 { return }
                lastRoute935 = r; lastAt935 = now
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
