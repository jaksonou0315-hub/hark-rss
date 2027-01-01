import SwiftUI

// MARK: - 935 音乐 Medium/Low 共用小件（只在本批七个文件内用）

/// 935 菜单/弹窗收起后延迟执行的动作只认最新一次：旧回调（如先点编辑、
/// 又重开菜单点刮削）不再在新动作之后补弹，编辑转刮削不被旧回调抢呈现。
/// 941 原全局单代次：任意宿主的任意延迟动作都会吞掉先前动作——先点
/// 「加入歌单/下载/扫描」等数据动作，0.45 秒内又在别处点开一页，数据
/// 动作静默丢弃。改按宿主+动作类型分代次：呈现类（推页/弹 sheet/
/// 确认框）只在同一宿主内最新胜出；数据类（扫描/下载/加歌单/播放/
/// 改分类等）不参与胜出、到时必执行，任何延迟动作都吞不掉它。
@MainActor
enum MusicDelayedRun935 {
    enum Kind941 { case present, data }
    private static var seq941: [String: Int] = [:]
    static func schedule(host: String, kind: Kind941 = .data, delay: Double = 0.45,
                         _ action: @escaping @MainActor () -> Void) {
        var mine941: Int? = nil
        if kind == .present {
            let next941 = (seq941[host] ?? 0) + 1
            seq941[host] = next941
            mine941 = next941
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated {
                if let mine941, seq941[host] != mine941 { return }   // 同宿主呈现类只认最新
                action()
            }
        }
    }
}

extension View {
    /// 935 多选态不挂空 contextMenu：空菜单长按会吞触摸/弹空菜单，
    /// 多选时整行只走勾选，退出多选才恢复长按菜单。
    @ViewBuilder func lockedMenu935<M: View>(enabled: Bool, @ViewBuilder menu: @escaping () -> M) -> some View {
        if enabled {
            lockedContextMenu { menu() }
        } else {
            self
        }
    }
}

/// 935 封面解码并发上限：长列表一屏几十格同时 .task 解码会抢满后台线程，
/// 缩略图档最多 6 张并行，其余排队；格子滑走任务取消后排队自动放弃。
actor MusicCoverGate935 {
    static let shared = MusicCoverGate935()
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let limit = 6
    func acquire() async {
        if running < limit {
            running += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        if waiters.isEmpty {
            running = max(0, running - 1)
        } else {
            // 名额直接转交队首，running 不变
            waiters.removeFirst().resume()
        }
    }
}

// 889 音乐主页 / 分类页 iPad 适配（分区 B）：列数与宽屏判定只看实际量到的内容宽，
// 不再被 horizontalSizeClass 门控——分屏 / 台前调度把窗口拖过 sizeClass 边界时，
// 旧版会在同一宽度附近整页跳变（专辑 2↔4 列、歌手 4↔7 列、主页单↔双栏），
// 且 gridColumns 在 1000 处最小列宽 132→150 还会让列数随变宽反而减少一列。
// 新公式：列数 = max(手机列数, floor((宽+间距)/(最小格宽+间距)))，随宽连续增列，
// 手机宽（内容 ≈408）逐项验算与旧版一致（专辑 2 / 格子 3 / 歌手 4 / MV 2 / 文件夹 2）。
// 播放页 / 歌手 / 专辑详情仍走 MusicLayout 原口径，本批不动。
@MainActor
enum MusicAdaptive889 {
    /// 还没量到宽（首帧）用窗口宽兜底，避免 iPad 首帧先按手机列数闪一下
    static func eff(_ width: CGFloat) -> CGFloat {
        width > 0 ? width : max(0, Device.windowSize.width - 32)
    }
    /// 主页双栏断点：只认内容宽 ≥700（与旧 wide 同阈值，去掉 sizeClass 门控后
    /// 分屏窗口宽够就双栏、窄就单栏，不再同宽两种样子）
    static func wide(_ width: CGFloat) -> Bool { eff(width) >= 700 }
    static func columns(_ width: CGFloat, minItem: CGFloat, spacing: CGFloat,
                        phoneCount: Int) -> [GridItem] {
        let w = eff(width)
        let n = max(phoneCount, Int((w + spacing) / (minItem + spacing)))
        return Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: n)
    }
    /// 专辑 / OST 两列网格（旧 albumCols：regular≥560 自适应 min150，compact 恒 2 列）
    static func albumColumns(_ width: CGFloat, gap: CGFloat) -> [GridItem] {
        columns(width, minItem: 150, spacing: gap, phoneCount: 2)
    }
    /// 三列格子（旧 gridColumns：regular≥560 自适应 min132、≥1000 min150 掉列）
    static func gridColumns(_ width: CGFloat) -> [GridItem] {
        // 列距保旧两端：手机 3 列 10、增列后 12（旧自适应列距）
        let n = max(3, Int((eff(width) + 10) / 142))
        return Array(repeating: GridItem(.flexible(), spacing: n > 3 ? 12 : 10, alignment: .top), count: n)
    }
    /// MV（旧 mvColumns：regular≥560 自适应 min228，compact 恒 2 列）
    static func mvColumns(_ width: CGFloat) -> [GridItem] {
        columns(width, minItem: 228, spacing: 12, phoneCount: 2)
    }
    /// 歌手圆头像（旧 artistGrid 同公式，去掉 regular≥560 门控；手机 4 列、头像 76 不变）
    static func artistGrid(_ width: CGFloat, phoneInset: CGFloat) -> (count: Int, side: CGFloat) {
        let w = width > 0 ? width : max(0, Device.windowSize.width - phoneInset)
        let n = max(4, Int((w + 12) / 100))
        let side = min(68, floor((w - 12 * CGFloat(n - 1)) / CGFloat(n)) - 8)
        return (n, max(50, side))
    }
}

// MARK: - 长列表玻璃面 + 派生结果缓存（修复批 B）
// 1.23.465 长列表（整表大背景 / 行卡 / 行内圆钮 / 相框）也全部真液态玻璃 2.0：
// iOS 26 在 background 层 Color.clear.glassEffect(Glass.clear) 透明清玻璃，内容在玻璃之上；
// iOS <26 回退原静态深紫填充 + 高光描边。类型名保留（多文件在用），不再是静态面。
struct MusicRowStaticSurface<S: Shape>: View {
    var shape: S
    var on: Bool = false
    /// 额外染色（如文件夹首卡的粉、MV 时长牌的黑），nil = 纯深紫
    var tint: Color? = nil
    var glow: Bool = false
    @Environment(\.isWhitePage758) private var white781   // 781 白底行卡浅灰玻璃/灰边/淡影

    /// 玻璃染色：显式 tint 原样用（如收藏白 0.45 / MV 黑牌 0.25）；选中态白 tint（同 MusicGlassLite）；
    /// 默认深海军紫 0.28，与原静态面同色深，背景透过清玻璃可见；781 白底默认黑4%、选中黑10%
    private var glassTint: Color {
        if let tint { return tint }
        if white781 { return Color.black.opacity(on ? 0.10 : 0.04) }
        return on ? Color.white.opacity(0.28) : MusicGlassTone.deepPurple.opacity(0.28)
    }

    var body: some View {
        base
            .overlay { shape.stroke(white781 ? Self.rim781
                                    : (on || tint != nil ? MusicGlassTone.rimOn : MusicGlassTone.rim), lineWidth: 0.8) }
            .shadow(color: glow ? (white781 ? Color.black.opacity(0.10) : Color.white.opacity(0.30)) : Color.clear,
                    radius: glow ? 12 : 0)
            // 935 玻璃面/描边只做背景，恒不吃触摸（描边压在行尾 ⋯/心上时长按被玻璃吞）
            .allowsHitTesting(false)
    }

    private static var rim781: LinearGradient {
        LinearGradient(colors: [.black.opacity(0.10), .black.opacity(0.04), .black.opacity(0.08)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @ViewBuilder private var base: some View {
        if #available(iOS 26.0, *) {
            // 1.23.465 真透明清玻璃（background 层，内容在玻璃之上不被折射）
            Color.clear.glassEffect(Glass.clear.tint(glassTint), in: shape)
        } else if white781 {
            // 781 iOS <26 回退：浅灰卡底
            ZStack {
                shape.fill(SourceInk759.card)
                if on { shape.fill(Color.black.opacity(0.06)) }
                if let tint { shape.fill(tint) }
            }
        } else {
            // iOS <26 回退：原静态深紫渐变填充
            ZStack {
                shape.fill(LinearGradient(
                    colors: [MusicGlassTone.deepPurple.opacity(on ? 0.42 : 0.28),
                             MusicGlassTone.graphite.opacity(on ? 0.30 : 0.18)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                if on { shape.fill(Color.white.opacity(0.20)) }
                if let tint { shape.fill(tint) }
            }
        }
    }
}

extension View {
    /// 长列表行卡 / 整表大背景：真 Glass.clear 清玻璃（465 起与 musicLGRowCard / MusicGlassLite 同为真玻璃）
    func musicRowStatic(_ r: CGFloat = 18, on: Bool = false, tint: Color? = nil, glow: Bool = false, flat648: Bool = false) -> some View {
        modifier(MusicRowStaticMod781(r: r, on: on, tint: tint, glow: glow, flat648: flat648))
    }
    /// 长列表封面相框：同 musicLGFrame 的尺寸（padding inset + 背景圆角 r+inset），底走真清玻璃（在封面之下，不盖封面）
    func musicRowStaticFrame(_ r: CGFloat, inset: CGFloat = 6, on: Bool = false) -> some View {
        padding(inset)
            .background { MusicRowStaticSurface(shape: RoundedRectangle(cornerRadius: r + inset, style: .continuous), on: on) }
    }
    /// 行内小圆钮 / 小图标底：真清玻璃圆面
    func musicRowStaticCircle(on: Bool = false, tint: Color? = nil) -> some View {
        background { MusicRowStaticSurface(shape: Circle(), on: on, tint: tint) }
    }
}

private struct MusicRowStaticMod781: ViewModifier {
    var r: CGFloat
    var on: Bool
    var tint: Color?
    var glow: Bool
    var flat648: Bool
    @Environment(\.isWhitePage758) private var white781
    func body(content: Content) -> some View {
        content.background {
            if flat648 {
                // 648 排行整页平淡底；781 白底浅灰卡 #F6F6F9
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(white781 ? SourceInk759.card : Color.white.opacity(0.08))
            } else {
                MusicRowStaticSurface(shape: RoundedRectangle(cornerRadius: r, style: .continuous),
                                      on: on, tint: tint, glow: glow)
            }
        }
    }
}

/// 行内播放圆钮（真清玻璃版 MusicLGCircle，长列表每行一颗时用）
struct MusicRowStaticCircle: View {
    var icon: String
    var size: CGFloat = 28
    var on: Bool = false
    @Environment(\.isWhitePage758) private var white781   // 781 白底圆钮黑图标、选中黑底白图标
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(on && white781 ? Color.white : (white781 ? Color.black : Color.white))
            .frame(width: size, height: size)
            .contentShape(Circle())
            // 809 白底选中白图标须配深底（原 surface 白底 on 只黑10%，白压白）；深底原样
            .musicRowStaticCircle(on: on, tint: on && white781 ? Color.black.opacity(0.85) : nil)
    }
}

/// 1.23.362 专辑卡玻璃叠层（照参考图比例，取代 360 长方体）：
/// 底部横长方形透明玻璃（宽高比约 1.19）→ 中间专辑封面（约底宽 74%）→
/// 上面盖一层比海报每边长约 2.2% 底宽的透明玻璃框。两层都是透明玻璃：
/// 底走真 Glass.clear（MusicGlassSurface），上层只做透明面 + 高光边 + 斜反光，
/// 不用 glassEffect 盖封面，避免折射模糊封面与角标（309 教训）。
struct MusicAlbumGlassStack<Content: View>: View {
    /// 1.23.387 比例可调：默认 362 专辑网格原比例；收藏专辑页传长方形玻璃 1.37:1、
    /// 封面 1:1 宽 = 玻璃 66%、盖的玻璃宽 = 玻璃 74% 宽高比 1.042（389 两边长出
    /// 一点：左右每边比封面多 4% 玻璃宽、上下多 2.5%，不超出底玻璃）
    var baseRatio: CGFloat = 1.188
    var coverRatio: CGFloat = 0.74
    var topWidthRatio: CGFloat? = nil
    var topAspect: CGFloat = 1
    var offsetRatio: CGFloat = -0.018
    @ViewBuilder var content: Content
    @Environment(\.isWhitePage758) private var white781   // 781 白底玻璃叠层翻淡灰
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = w / baseRatio
            let cover = w * coverRatio
            let frameW = topWidthRatio.map { w * $0 } ?? (cover + w * 0.044)
            let frameH = frameW / topAspect
            let bottom = RoundedRectangle(cornerRadius: w * 0.055, style: .continuous)
            let top = RoundedRectangle(cornerRadius: cover * 0.075, style: .continuous)
            ZStack {
                // 底部长方形透明玻璃：深紫清玻璃 + 左上斜反光 + 右下一点白
                MusicGlassSurface(shape: bottom,
                                  tint: white781 ? Color.black.opacity(0.05) : MusicGlassTone.deepPurple.opacity(0.30),
                                  clear: true)
                    .frame(width: w, height: h)
                    .overlay {
                        bottom.fill(LinearGradient(
                            colors: white781
                                ? [.black.opacity(0.05), .black.opacity(0.01), .black.opacity(0.03)]
                                : [Color.white.opacity(0.16), Color.white.opacity(0.03), Color.white.opacity(0.07)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: w, height: h)
                    }
                    .allowsHitTesting(false)
                // 中间专辑封面（略偏左，照参考图右下露出更多底玻璃）
                content.frame(width: cover, height: cover)
                    .offset(x: w * offsetRatio)
                // 上层透明玻璃框：比海报长一点，透明面 + 高光渐变边 + 内圈细边 + 左上反光带
                ZStack {
                    top.fill((white781 ? Color.black : Color.white).opacity(0.045))
                    top.stroke(LinearGradient(
                        colors: white781
                            ? [.black.opacity(0.18), .black.opacity(0.06), .black.opacity(0.12)]
                            : [Color.white.opacity(0.75), Color.white.opacity(0.22), Color.white.opacity(0.40)],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.1)
                    top.stroke((white781 ? Color.black : Color.white).opacity(0.18), lineWidth: 0.6).padding(2)
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: frameH * 0.42))
                        p.addLine(to: CGPoint(x: frameW * 0.30, y: 0))
                        p.addLine(to: CGPoint(x: frameW * 0.52, y: 0))
                        p.addLine(to: CGPoint(x: 0, y: frameH * 0.72))
                        p.closeSubpath()
                    }
                    .fill((white781 ? Color.black : Color.white).opacity(0.07))
                    .clipShape(top)
                }
                .frame(width: frameW, height: frameH)
                .offset(x: w * offsetRatio)
                .allowsHitTesting(false)
            }
            .frame(width: w, height: h)
        }
        .aspectRatio(baseRatio, contentMode: .fit)
    }
}

/// body 里全曲库派生结果（filter+sort / 分组 / resolve 字典）的单槽缓存：
/// key 是曲库指纹 + 参数，曲库或参数一变 key 就变、自动重算；没变直接拿上次结果，
/// 不再每次 body 都全量过滤排序。引用类型放 @State，body 里写入不触发刷新。
final class MusicDerivedCache<Value> {
    private var key: Int?
    private var value: Value?
    func get(_ k: Int, _ build: () -> Value) -> Value {
        if key == k, let value { return value }
        let v = build()
        key = k
        value = v
        return v
    }
}

/// 曲库指纹：只哈希身份与显示/排序相关字段（比 filter+localized 排序便宜得多），
/// 增删歌、改标签、换专辑归属都会变。Hasher 同一进程内结果稳定，够做缓存 key。
enum MusicLibKey {
    static func mix(_ parts: [Int]) -> Int {
        var h = Hasher()
        for p in parts { h.combine(p) }
        return h.finalize()
    }
    static func tracks(_ ts: [MusicTrack]) -> Int {
        var h = Hasher()
        h.combine(ts.count)
        for t in ts {
            h.combine(t.id); h.combine(t.title); h.combine(t.artist); h.combine(t.album)
            h.combine(t.albumKey); h.combine(t.albumArtistName); h.combine(t.cover)
            h.combine(t.year); h.combine(t.added?.timeIntervalSince1970); h.combine(t.genre)
            h.combine(t.duration)   // 973 MV 时长探到后列表缓存要失效，时长牌不 stale
            h.combine(t.folderId)
        }
        return h.finalize()
    }
    static func albums(_ list: [MusicAlbum]) -> Int {
        var h = Hasher()
        h.combine(list.count)
        for a in list {
            h.combine(a.id); h.combine(a.title); h.combine(a.artist); h.combine(a.cover); h.combine(a.year)
            h.combine(a.tracks.count)
            h.combine(a.tracks.compactMap(\.added).max()?.timeIntervalSince1970)
            h.combine(a.tracks.first?.id); h.combine(a.tracks.last?.id)
        }
        return h.finalize()
    }
    static func ids(_ ids: [String]) -> Int {
        var h = Hasher()
        h.combine(ids.count)
        for id in ids { h.combine(id) }
        return h.finalize()
    }
    /// 按 id 顺序 resolve + 重复 id 去重（同步导入 / remap 可能让同一首出现两次，ForEach id 不能重复）
    /// 914 含 MV：收藏/歌单/最近播放列表以前读不出 MV，歌单还误报「没添加的文件源」
    @MainActor static func resolve(_ ids: [String]) -> [MusicTrack] {
        let lib = Dictionary(MusicStore.allTracksWithMVs914.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        return ids.compactMap { id in
            guard seen.insert(id).inserted else { return nil }
            return lib[id]
        }
    }
    static func dedup(_ ts: [MusicTrack]) -> [MusicTrack] {
        var seen = Set<String>()
        return ts.filter { seen.insert($0.id).inserted }
    }
}

// MARK: - 音乐页（媒体库右上角 ♪ 进入）

/// 1.23.252 补 ArtworkManager：格子 / 列表封面
/// - body 里只查内存（NSCache 查表），不读文件、不解图（以前 MusicCoverCache.image 在 body 里读本地封面 + 判噪点）
/// - 没缓存时 .task 里后台解码（ImageIO 缩到 512px；大于约 190pt 的封面用 1200px 那档），到了 0.18 秒淡入，
///   下面一直垫着深灰底，不闪白 / 黑；加载中不显示生成封面（只有确实没封面 / 拿不到时才显示），不会先闪一下生成封面
struct MusicCover: View {
    var cover: String?
    var size: CGFloat? = nil
    var corner: CGFloat = 8
    /// 1.23.62：没有封面时画生成封面（专辑名 + 歌手），nil = 原来的音符
    var gen: (String, String)? = nil
    /// 658 Cover Flow 专用 768 档（卡面约 231pt，原 hero 1200 档过重）
    var flow658 = false
    @State private var loaded: UIImage?
    @State private var loadedKey: String?
    @State private var failedKey: String?

    init(cover: String?, size: CGFloat? = nil, corner: CGFloat = 8, gen: (String, String)? = nil, flow658: Bool = false) {
        self.cover = cover
        self.size = size
        self.corner = corner
        self.gen = gen
        self.flow658 = flow658
    }

    private var tier: ArtworkTier {
        if flow658 { return .flow }
        return (size ?? 0) * 3 > CGFloat(ArtworkManager.thumbPixel) + 60 ? .hero : .thumb
    }

    private func memory(_ c: String?) -> UIImage? {
        // 658 flow 先查 flow 档（倒影与卡面同查同一张已解码图，不二次解码），
        // 已有 hero/thumb 时直接复用不重解
        ArtworkManager.cached(c, tier)
            ?? ArtworkManager.cached(c, .hero)
            ?? ArtworkManager.cached(c, .thumb)
    }

    var body: some View {
        let img = loadedKey == cover && loaded != nil ? loaded : memory(cover)
        let missing = cover?.isEmpty != false || failedKey == cover
        // 先定一个正方形框，图片放在 overlay 里裁切：竖版 / 横版海报都不会把格子撑高
        Color.clear
            .frame(width: size, height: size)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                ZStack {
                    if missing, img == nil, let gen {
                        GenCoverArt(title: gen.0, artist: gen.1)
                    } else {
                        LinearGradient(colors: [Color(white: 0.22), Color(white: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        if missing, img == nil {
                            Image(systemName: "music.note").font(.system(size: (size ?? 120) * 0.3)).foregroundStyle(.white.opacity(0.35))
                        }
                    }
                    if let img {
                        Image(uiImage: img).resizable().scaledToFill()
                            .transition(.opacity)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner))
            .contentShape(RoundedRectangle(cornerRadius: corner))
        .task(id: cover) {
            guard let c = cover, !c.isEmpty else { return }
            if loadedKey == c, loaded != nil { return }
            if let m = memory(c) { loaded = m; loadedKey = c; return }
            let t = tier
            // 935 缩略图档限并发（hero/flow 大图不排队，免详情/中心卡等小图）
            if t == .thumb { await MusicCoverGate935.shared.acquire() }
            if Task.isCancelled {
                if t == .thumb { await MusicCoverGate935.shared.release() }
                return
            }
            let got = await ArtworkManager.shared.image(c, t)
            if t == .thumb { await MusicCoverGate935.shared.release() }
            guard !Task.isCancelled, cover == c else { return }
            if let got {
                withAnimation(.easeOut(duration: 0.18)) { loaded = got; loadedKey = c }
            } else {
                failedKey = c
            }
        }
    }
}

struct MusicHomeView: View {
    @State private var rgMode = MusicAudioPrefs.rgMode
    @State private var fade = MusicAudioPrefs.fade
    @ObservedObject private var store = MusicStore.shared
    /// 1.23.188：有声书单独一个库（有声书页的书、扫描提示、菜单都看它）
    @ObservedObject private var bookStore = MusicStore.books
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var podStore553 = PodcastStore.shared   // 1.23.553 顶部三点播客菜单（失败数/刷新态）
    @State private var tab = 5
    /// 785 Cover Flow 中心专辑 id 放本层持有：进分类 tab 主页分支销毁也不丢，
    /// 回主页中心停在上次浏览位置，不重置到第 3 张
    @State private var flowId785: String?
    @State private var q = ""
    @State private var kind: MusicKind = .music
    @State private var radio = false
    @State private var podcast = false
    /// 1.23.273 横向分页当前页（通道 key），和 kind / radio / podcast 双向同步
    @State private var pageID: String?
    @AppStorage("musicChipOrder") private var chipOrder = ""
    /// 点胶囊触发的程序滚动进行中：途经的页不算用户选中（跨几页时 scrollPosition 可能先报中间页）
    @State private var pageGuard = MusicPageGuard()
    @State private var showAPI = false
    @State private var showPodMore675 = false // 675 播客三点贴底330
    @State private var podRoute675: MusicRoute? = nil
    // 1.23.552 音乐首页 ⋯ 底部弹窗（用户代码包 1_音乐首页）
    @State private var showHomeMenu552 = false
    @State private var homeExpand552: String? = nil
    // 1.23.554 文件夹卡 ⋯ 改底部弹窗（552 漏网补齐）
    @State private var folderMenu554: MusicFolder? = nil
    @State private var folderMenuCount554 = 0
    @State private var folderRemove554: MusicFolder? = nil
    // 1.23.556 电台首页 ⋯ 底部弹窗（开关仍走 MusicPresence，弹窗挂本层全屏）
    @ObservedObject private var presence556 = MusicPresence.shared
    @State private var showRadioImport556 = false
    @State private var showRadioSort556 = false
    @State private var showRadioPlayer556 = false
    // 1.23.555 有声书首页 ⋯ 底部弹窗
    @State private var showBookHome555 = false
    @State private var bookHomeExpand555: String? = nil
    @State private var defaultSkipTick555 = 0
    @EnvironmentObject private var artworkEngine552: CinematicArtworkBackgroundEngine
    /// 多选删除源文件：歌曲存歌曲 id，专辑存专辑 id，文件夹存文件夹 uuid
    @State private var selecting = false
    @State private var picked: Set<String> = []
    /// 1.23.114 歌手多选合并
    @State private var artistPick: Set<String>? = nil
    @State private var artistFilter811: ArtistFilter = .all   // 811 歌手横排分类
    @ObservedObject private var regions811 = MusicRegions.shared   // 811 地区分类（严格判定既有结果）
    @State private var artistRegionCache811 = MusicDerivedCache<[String: MusicRegion]>()
    @State private var askMerge = false
    @State private var deleteGroups: [MusicDeleteGroup] = []
    @State private var askDelete = false
    @State private var deleting = false
    @State private var deleteResult: String?

    // 889 列数只按实际内容宽算（MusicAdaptive889），分屏拖宽连续增列、不再 sizeClass 门控跳变
    /// 音乐页内容区量到的宽度（下面 pageContent 里量）
    @State private var contentW: CGFloat = 0
    /// 1.23.282 通道页整宽（导航栏里通道胶囊按它算可用宽度）
    @State private var barW: CGFloat = 0
    private var cols: [GridItem] { MusicAdaptive889.gridColumns(contentW) }
    @AppStorage(MusicSeriesIndex.enabledKey) private var seriesOn = true
    /// 1.23.279 参考图 08 / 09 / 10：歌曲 / 专辑 / MV 页的排序胶囊（只改显示顺序；"" = 原来的顺序）
    @AppStorage("music.songSort") private var songSortRaw = MusicLGSongSort.name.rawValue
    @AppStorage("music.albumGridSort") private var albumSortRaw = ""
    // 812 排序方向（点已选胶囊切换升/降，点新项回该项默认方向）
    @AppStorage("music.songSortAsc") private var songSortAsc = true
    @AppStorage("music.albumGridSortAsc") private var albumSortAsc = true
    // 818 OST 与专辑页排序分离（原共用 albumSortRaw/albumSortAsc，改一处另一处跟着翻）
    @AppStorage("music.ostGridSort") private var ostSortRaw = ""
    @AppStorage("music.ostGridSortAsc") private var ostSortAsc = true
    @ObservedObject private var alias818 = ArtistAlias.shared   // 818 合并/拆分后歌手列表缓存失效
    @State private var mvSort = "全部"
    /// 1.23.279 歌单页右上 ＋（参考图 11）：新建歌单的输入框在 MusicPlaylistsSection 里
    @State private var newPlaylist = false
    @ObservedObject private var user = MusicUserData.shared
    // 595 歌手列表取消国家/地区分类平铺，不再观察地区分类
    // 派生结果缓存（歌曲页 filter+sort+字母索引 / 专辑页 / 歌手列表 / MV / 文件夹计数 / 标题计数）
    @State private var songCache = MusicDerivedCache<(list: [MusicTrack], first: [String: String])>()
    @State private var albumCache = MusicDerivedCache<(list: [MusicAlbum], items: [MusicGridItem], tracks: [MusicTrack])>()
    @State private var ostCache935 = MusicDerivedCache<(list: [MusicAlbum], tracks: [MusicTrack])>()   // 935 OST 页同专辑页缓存，不再 body 里过滤排序
    @State private var artistCache = MusicDerivedCache<[MusicArtist]>()
    /// 1.23.390 歌手页背景歌手图（曲目最多歌手的候选图首张，人物照优先）
    @State private var artistBgCache = MusicDerivedCache<String?>()
    @State private var mvCache = MusicDerivedCache<[MusicTrack]>()
    @State private var folderCache = MusicDerivedCache<[UUID: Int]>()
    @State private var countCache = MusicDerivedCache<String?>()
    /// 字母索引当前字母（VoiceOver 调节用）
    @State private var indexLetter = "A"

    var body: some View {
        Group {
            if !store.loaded || !bookStore.loaded {
                ProgressView().tint(isMusic781 ? .black : .white).controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)   // 781 白底加载圈翻黑
            } else {
                // 空音乐库也进通道分页：顶部胶囊照常显示，可切电台 / 播客 / 有声书；
                // 空提示只占音乐这一页（pageContent 里），不再整页挡住通道入口
                // 1.23.273 通道分段控件：顶部胶囊固定，下面每个通道一页，左右滑 / 点胶囊切换（同一个弹簧）
                channelBody
            }
        }
        .overlay {
            if showHomeMenu552 { homeMenuSheet552 }
            if showBookHome555 { bookHomeSheet555 }
            if presence556.radioMenuOpen { radioHomeSheet556 }
            if let folder554 = folderMenu554 { folderMenuSheet554(folder554) }
        }
        .onAppear { migrateSortAsc818(); MusicArtworkQueueWatch.shared.start(); AlbumPaletteStore.warm()
            // 593 空闲预热派生列表缓存，切页/点胶囊帧不再同步全量分组排序
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                _ = MusicStore.shared.artists; _ = MusicStore.shared.ostAlbums585; _ = MusicStore.shared.recentAlbums()
            }
        }     // 1.23.252 补 换歌时预取当前 / 下一首封面（只读播放队列）；主色缓存后台预读
        // 选到哪个分类，顶部标题就是哪个
        .safeAreaInset(edge: .bottom) {
            if selecting {
                MusicSelectBar(count: pickedTracks.count, busy: deleting,
                               disabledReason: store.scanning != nil ? "正在扫描或读取标签，完成后才能删除" : nil,
                               onCancel: { endSelect() },
                               onAll: { picked = Set(selectableKeys) },
                               onDelete: {
                                   deleteGroups = store.deleteGroups(pickedTracks)
                                   askDelete = true
                               },
                               mergeCount: [0, 7].contains(tab) ? picked.count : 0,   // 690 OST 页同专辑页可多选合并为一张
                               onMerge: [0, 7].contains(tab) ? { store.mergeAlbums(Array(picked)); endSelect() } : nil)
            }
        }
        .alert(deleteTitle, isPresented: $askDelete) {
            if deleteGroups.contains(where: { $0.kind != .unsupported }) {
                Button("删除", role: .destructive) { runDelete() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(MusicStore.deleteMessage(deleteGroups))
        }
        .confirmationDialog("从音乐库移除这个文件夹？源文件不受影响。",
                            isPresented: Binding(get: { folderRemove554 != nil },
                                                 set: { if !$0 { folderRemove554 = nil } }),
                            titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                if let folder554 = folderRemove554 { store.removeFolder(folder554) }
                folderRemove554 = nil
            }
        }
        .alert("删除结果", isPresented: Binding(get: { deleteResult != nil }, set: { if !$0 { deleteResult = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(deleteResult ?? "")
        }
        .onChange(of: tab) { _, _ in
            // 1.23.345 切子页清歌手合并选择态；935 多选态一并结束（原只清 picked，
            // 选择条挂到新页成空多选吞触摸），主页/文件夹菜单不残留到新页
            if !deleting { endSelect(); artistPick = nil }
            showHomeMenu552 = false; homeExpand552 = nil; folderMenu554 = nil
            MusicHomeScrollState.shared.reset954()   // 954 离主页收缩进度复位
            MusicPagerGate.shared.set(false)         // 954 切页释放横拖 gate，防残留锁滑动
        }
        .onChange(of: q) { _, v in if !v.isEmpty, !deleting { endSelect() } }   // 935 进搜索结束多选，空选择条不压搜索结果
        .onChange(of: MusicStore.allFolders.map(\.id)) { _, ids in
            // 935 文件夹实体消失（移除/同步删）菜单与移除确认一并清，不留残菜单操作已删文件夹
            if let f = folderMenu554, !ids.contains(f.id) { folderMenu554 = nil }
            if let f = folderRemove554, !ids.contains(f.id) { folderRemove554 = nil }
        }
        .onChange(of: channelKinds) { _, ks999 in
            // 当前通道消失（文件夹移除/同步删）：kind 归一音乐，与 selectedKey 回落一致，
            // 不留旧 kind 让根背景/环境/标题各算各的；电台/播客独立开关不受影响
            if !radio, !podcast, kind != .music, kind == .ambient || !ks999.contains(kind) { kind = .music }
        }
        .onChange(of: radio) { _, r in
            MusicPresence.shared.setRadio(r)     // 1.23.399 电台通道时下方搜索只搜电台
            if !r { MusicPresence.shared.radioMenuOpen = false }   // 1.23.408 离开电台收起主页菜单
            if r && !deleting { endSelect() }
        }
        .onAppear { MusicPresence.shared.setRadio(radio); MusicPresence.shared.setPodcast(podcast); MusicPresence.shared.setAudiobook(bookPage) }
        .onChange(of: podcast) { _, r in
            MusicPresence.shared.setPodcast(r)     // 1.23.407 播客通道时下方搜索只搜播客
            if r && !deleting { endSelect() }
        }
        .onChange(of: bookPage) { _, r in
            MusicPresence.shared.setAudiobook(r)   // 1.23.409 有声书通道时下方搜索只搜有声书
            if r && !deleting { endSelect() }
        }
        // 1.23.288 音乐主页整页固定深蓝紫极光背景，顶部不再压封面色渐隐
        .posterTopFade(player.current?.cover ?? RandomBG.albumCover(), blur: tab == 6 && !radio && !podcast && kind == .music,
                       hidden: bookPage || radio || podcast || kind == .music)   // 1.23.525 播客奶油背景延到屏幕顶：顶部海军蓝渐隐罩对播客也隐藏（原漏 podcast，顶栏后露深色色块）；1.23.310 音乐页同理
        // 1.23.348 根背景：音乐通道内由通道统一背景铺（这里只垫静态底防双层镜面）；
        // 加载/空库时直接统一背景；电台/播客/有声书通道垫静态底（各自背景在上层）
        .background {
            // 592 频道切换背景交叉淡化，不再瞬时跳色闪烁；781 音乐通道纯白底
            // （通道层 MusicHomeChannelBackdrop 同步白，跟着分页滑；电台/播客/有声书原背景不变）
            // 按 selectedKey 分支（与胶囊/分页同一口径）：通道消失时 selectedKey
            // 已回落音乐，根底不再按旧 kind/bookPage 落海军蓝 else 分支露色条；
            // 原 kind==.music&&!channelOn 统一背景分支被 isMusic781 全覆盖为死分支，已删
            ZStack {
                switch selectedKey {
                case "music":
                    Color.white.ignoresSafeArea().transition(.opacity)
                case "podcast":
                    // 1000 根垫底按频道同色，滑动间隙也不露海军蓝
                    PodAddTheme.bg.ignoresSafeArea().transition(.opacity)
                case "radio":
                    Color(red: 0.10, green: 0.06, blue: 0.04).ignoresSafeArea().transition(.opacity)
                case "audiobook":
                    Color.black.ignoresSafeArea().transition(.opacity)
                default:
                    NeutralGray1001.gradient.ignoresSafeArea().transition(.opacity)   // 未知通道中性深灰，不回海军蓝
                }
            }
            .animation(.easeInOut(duration: 0.3), value: "\(selectedKey)-\(kind)-\(radio)-\(podcast)-\(channelOn)")
        }
        // 781 音乐时浅色环境 + 白底标记（共用件/菜单/选择条据此翻色），其他通道深色无标记；
        // 不用 preferredColorScheme，免得影响其他通道整窗外观。歌手/专辑详情 artworkBackground 自覆 colorScheme。
        .environment(\.colorScheme, isMusic781 ? .light : .dark)
        .environment(\.isWhitePage758, isMusic781)
        .toolbarColorScheme(isMusic781 ? .light : nil, for: .navigationBar)
        // 1.23.282 通道页：标题不再显示（导航栏中间换成通道胶囊；标题字仍留给推入页的返回键用），一律小标题栏
        .navigationTitle(radio ? "电台" : podcast ? "播客" : (channelKinds.contains(kind) ? kind.title : "音乐"))
        .navigationBarTitleDisplayMode(channelOn || bookPage ? .inline : .automatic)     // 1.23.272 有声书首页顶部是「晚上好」大标题，导航栏标题改小
        .toolbar(.visible, for: .navigationBar)
        .tint(podcast ? PodAddTheme.ink : (isMusic781 ? Color.black : Color.white))   // 808 音乐白底顶栏显式黑（primary 工具栏解析成白看不见）；播客深棕、电台/有声书白不变
        .modifier(MusicPageMark(light785: isMusic781 || podcast))   // 785 音乐白页/播客奶油页迷你条深字，电台/有声书深底白字
        .toolbar {
            // 1.23.282 通道胶囊放到导航栏中间（返回键和右上 ⋯ 之间），按可用宽度整体缩小
            if channelOn && isChannelHome && !isSearchPage {
                ToolbarItem(placement: .principal) {
                    // 1.23.295 主页滚动收缩时胶囊连续淡出（结构/功能不动，滚回顶部恢复）
                    MusicHomeScrollFade(active: kind == .music && tab == 5 && q.isEmpty && !radio && !podcast && !libraryEmpty) {
                        MusicChannelBarHeader(kinds: channelKinds, kind: $kind, radio: $radio, podcast: $podcast, barWidth: barW)
                    }
                }
            }
            // 635 分类标题移到顶部中间：歌手/歌曲/专辑/OST/MV/歌单顶栏中间
            // 分类名 17/700 + 数量 12 白60% 居中；642 五分类页右上三点取消，
            // principal 标题仍居中（同我的收藏无三点口径），原左上大标题块删掉
            if channelOn && kind == .music && !radio && !podcast && q.isEmpty && [0, 1, 2, 4, 6, 7].contains(tab) {
                ToolbarItem(placement: .principal) {
                    MusicNavTitle635(title: Self.tabTitles[tab] ?? "", sub: tabCount)
                        .environment(\.isWhitePage758, true)   // 781 顶栏标题深字
                }
            }
            // 1.23.530 子页左上返回（回音乐主页）；搜索页不显示
            if !isChannelHome && !isSearchPage {
                ToolbarItem(placement: .topBarLeading) {
                    Button { tab = 5 } label: { Image(systemName: "chevron.left").foregroundStyle(isMusic781 ? Color.black : Color.white) }   // 808 白底返回黑箭头、深底白不变
                        .accessibilityLabel("返回")
                }
            }
            // 642 歌手/专辑/MV/歌曲/OST 五页右上三点全部取消（共用音乐库菜单
            // 只留音乐主页/文件夹等其他页）；歌单「＋ 新建」与电台/播客/有声书不变
            if !isSearchPage && !(!bookPage && !radio && !podcast && kind == .music
                                  && q.isEmpty && [0, 1, 2, 6, 7].contains(tab)) {
            ToolbarItem(placement: .topBarTrailing) {
                if radio {
                    // 1.23.408 电台主页：取消右上设置齿轮，问候语旁的菜单移到这里（只这个页面，其他界面不变）
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { MusicPresence.shared.radioMenuOpen.toggle() }
                    } label: { Image(systemName: "ellipsis") }
                    .tint(Color.white)
                    .accessibilityLabel("更多操作")
                } else if podcast {
                // 675 三点改贴底菜单330（添加/订阅源管理/导入记录/OPML导入导出），下拉刷新代替刷新全部
                Button { showPodMore675 = true } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("更多")
                } else if !bookPage && kind == .music && tab == 4 && q.isEmpty {
                // 641 歌单页顶栏右侧「＋ 新建」胶囊替换三点（.nav-new 高36
                // 内边距0/14 圆角18 实心白16% 字15/600）；标题居中歌单+数量已635
                Button { newPlaylist = true } label: {
                    Text("＋ 新建").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(Color.black)   // 781 白底黑字
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(Capsule().fill(Color.black.opacity(0.06)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新建歌单")
                } else if !bookPage && kind == .music {
                // 1.23.552 音乐部分 ⋯ 改底部弹窗（有声书/播客菜单不变）
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        showHomeMenu552.toggle()
                        if !showHomeMenu552 { homeExpand552 = nil }
                    }
                } label: { Image(systemName: "ellipsis.circle").foregroundStyle(Color.black) }.accessibilityLabel("更多")   // 808 音乐白底三点黑
                } else if bookPage {
                // 1.23.555 有声书首页 ⋯ 改底部弹窗（深紫，HTML 1_有声书首页）
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        showBookHome555.toggle()
                        if !showBookHome555 { bookHomeExpand555 = nil }
                    }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("更多")
                } else {
                LockedMenu {
                    musicMenuItems
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("更多")
                }
            }
            }
        }
        .navigationBarBackButtonHidden(!isChannelHome)   // 1.23.530 子页用左上返回回主页、搜索页无返回键(右滑返回)；主页保留系统返回
        .sheet(isPresented: $showAPI) { MusicAPISettingsView().sheetSize623(.large, corner787: 38) }
        .sheet(isPresented: $showPodMore675) { podMoreSheet675 }
        .navigationDestination(item: $podRoute675) { MusicRouteView(route: $0) }
        // 1.23.556 电台首页弹窗的导入 / 排序 / 播放页（原由电台主页呈现，菜单上移本层后同移）
        .fullScreenCover(isPresented: $showRadioImport556) {
            RadioImportSheet(onOpen: { _ in
                showRadioImport556 = false
                MusicDelayedRun935.schedule(host: "radioImport556", kind: .present) { showRadioPlayer556 = true }   // 935 导入关后旧回调不补弹播放页
            })
        }
        .sheet(isPresented: $showRadioSort556) { RadioSortSheet() }
        .fullScreenCover(isPresented: $showRadioPlayer556) { RadioPlayerView() }
        .navigationDestination(for: MusicRoute.self) { MusicRouteView(route: $0) }
    }

    // MARK: 675 播客三点贴底菜单（定高330圆角26；722 奶油底，regularMaterial 深灰底白卡 OPML 组头看不清已弃）
    private var podMoreSheet675: some View {
        List {
            Section {
                podMoreRow675("plus", "添加播客", .podcastPage(.add))
                podMoreRow675("dot.radiowaves.up.forward",
                              podStore553.failedCount > 0 ? "订阅源管理（\(podStore553.failedCount) 个失败）" : "订阅源管理",
                              .podcastPage(.sources))
                podMoreRow675("clock", "导入记录", .podcastPage(.history))
            }
            Section("OPML") {
                podMoreRow675("square.and.arrow.down", "导入 OPML", .podcastPage(.opml))
                podMoreRow675("square.and.arrow.up", "导出 OPML", .podcastPage(.export))
            }
        }
        .scrollContentBackground(.hidden)
        .environment(\.colorScheme, .light)
        .presentationDetents([.height(330)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(26)
        .presentationBackground { PodAddBackground() }   // 722 同721奶油底浅底深字
    }

    private func podMoreRow675(_ icon: String, _ title: String, _ route: MusicRoute) -> some View {
        Button {
            showPodMore675 = false
            MusicDelayedRun935.schedule(host: "podMore675", kind: .present) { podRoute675 = route }   // 935 旧前往回调不补推
        } label: { Label(title, systemImage: icon) }
            .tint(Color(red: 0.78, green: 0.41, blue: 0.16))
            .foregroundStyle(.primary)
    }

    // MARK: 1.23.556 电台首页 ⋯ 底部弹窗（HTML 1_电台首页，深棕琥珀）
    private var radioHomeSheet556: some View {
        RadioHomeSheet556(
            onImport: { runRadioHome556(.present) { showRadioImport556 = true } },
            onSort: { runRadioHome556(.present) { showRadioSort556 = true } },
            onClose: { closeRadioHome556() })
    }

    private func closeRadioHome556() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            presence556.radioMenuOpen = false
        }
    }

    private func runRadioHome556(_ kind941: MusicDelayedRun935.Kind941 = .data, _ action: @escaping () -> Void) {
        closeRadioHome556()
        MusicDelayedRun935.schedule(host: "radioHome556", kind: kind941) { action() }   // 623 等系统 sheet 收完再推页/弹呈现；935 只认最新一次
    }

    // MARK: 1.23.555 有声书首页 ⋯ 底部弹窗（HTML 1_有声书首页）
    // 头「有声书」+ 真实「N 本 · 最近导入 M 本」；书库组扫描新文件/
    // 重新扫描有声书文件夹/继续读取标签（副说明）；播放组默认播放
    // 速度、默认跳过片头片尾（展开选，没单独设过的书用默认）；
    // 封面来源。功能与原系统菜单一致，一项不丢。
    // 985 有声书读取标签行标题/副题（同音乐 953 拆命名属性降推断负载）
    private var bookTagRowTitle985: String {
        guard let job = bookStore.tagJob949 else { return "读取标签" }
        return job.failed.isEmpty ? "继续读取标签" : "重试失败标签"
    }
    private var bookTagRowSubtitle985: String {
        if bookStore.folders.isEmpty { return "还没有有声书文件夹，先在文件源添加" }
        if let scanning = bookStore.scanning {
            return "正在扫描 \(scanning)，点后排队，扫完自动继续读取"
        }
        guard let job = bookStore.tagJob949 else { return "读取全部有声书标签，断点续读" }
        if job.failed.isEmpty {
            return "已读 \(job.done.count)/\(job.total) 集，点后接着读"
        }
        let why986 = bookStore.tagFailureSummary986.map { "（\($0)）" } ?? ""
        return "有 \(job.failed.count) 集读取失败\(why986)，点后重试"
    }

    private var bookHomeSheet555: some View {
        let books = bookStore.books(.audiobook)
        let recent = books.filter {
            ($0.tracks.compactMap(\.added).max() ?? .distantPast)
                > Date().addingTimeInterval(-30 * 86400)
        }.count
        return MusicSheet552(tint: AudiobookSheet555.tint,
                             glass787: true, onClose: { closeBookHome555() }) {
            MusicSheetHead552(title: "有声书",
                              subtitle: "\(Self.countText552(books.count)) 本 · 最近导入 \(recent) 本") {
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.white)
                    .frame(width: 50, height: 50)
                    .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.14)) }
            }
            MusicSheetGroupTitle552(text: "书库")
            MusicSheetGroup552 {
                MusicSheetRow552(title: "扫描新文件", icon: "arrow.clockwise",
                                 subtitle: bookStore.scanning.map { "正在扫描 \($0)，点后扫完自动接着扫" } ?? "") {
                    runBookHome555 { Task { await bookStore.rescanAll(.newOnly) } }
                }
                MusicSheetSep552()
                MusicSheetRow552(title: "重新扫描有声书文件夹", icon: "arrow.triangle.2.circlepath",
                                 subtitle: bookStore.scanning.map { "正在扫描 \($0)，点后扫完自动接着扫" } ?? "") {
                    runBookHome555 { Task { await bookStore.rescan(kind: .audiobook) } }
                }
                MusicSheetSep552()
                // 985 同音乐 951：常显读取标签，未完成显继续 x/y，失败显重试；
                // 扫描中不灰死，点按排队并写明原因
                MusicSheetRow552(title: bookTagRowTitle985, icon: "tag",
                                 subtitle: bookTagRowSubtitle985,
                                 disabled: bookStore.folders.isEmpty) {
                    runBookHome555 { Task { await bookStore.continueTags(.audiobook) } }
                }
            }
            MusicSheetGroupTitle552(text: "播放")
            MusicSheetGroup552 {
                MusicSheetRow552(title: "默认播放速度", icon: "gauge.with.dots.needle.50percent",
                                 value: String(format: "%g×", Double(player.bookRate)),
                                 chevron: true, open: bookHomeExpand555 == "rate") {
                    toggleBookHomeExpand555("rate")
                }
                if bookHomeExpand555 == "rate" {
                    ForEach([0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0] as [Float], id: \.self) { r in
                        MusicSheetSubRow552(title: String(format: "%g 倍", Double(r)),
                                            icon: player.bookRate == r ? "checkmark" : "gauge.with.dots.needle.50percent") {
                            player.setBookRate(r)
                            toggleBookHomeExpand555("rate")
                        }
                    }
                }
                MusicSheetSep552()
                MusicSheetRow552(title: "默认跳过片头片尾", icon: "forward.end",
                                 value: defaultSkipValue555,
                                 chevron: true, open: bookHomeExpand555 == "skip") {
                    toggleBookHomeExpand555("skip")
                }
                if bookHomeExpand555 == "skip" { defaultSkipRows555 }
            }
            MusicSheetGroup552(last: true) {
                MusicSheetRow552(title: "封面来源", icon: "link", chevron: true) {
                    runBookHome555(.present) { showAPI = true }
                }
            }
        }
    }

    private var defaultSkipValue555: String {
        let i = BookPrefs.defaultIntro, o = BookPrefs.defaultOutro
        if i == 0 && o == 0 { return "关" }
        return "头 \(Int(i)) 秒 · 尾 \(Int(o)) 秒"
    }

    @ViewBuilder private var defaultSkipRows555: some View {
        let _ = defaultSkipTick555
        let skips: [Double] = [0, 5, 10, 15, 20, 30, 45, 60, 90, 120]
        Text("默认跳过片头").font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.55))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 54).padding(.top, 8)
        ForEach(skips, id: \.self) { v in
            MusicSheetSubRow552(title: v == 0 ? "不跳过" : "\(Int(v)) 秒",
                                icon: BookPrefs.defaultIntro == v ? "checkmark" : "forward.end") {
                BookPrefs.defaultIntro = v
                defaultSkipTick555 += 1   // 触发重绘打勾
            }
        }
        Text("默认跳过片尾").font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.55))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 54).padding(.top, 8)
        ForEach(skips, id: \.self) { v in
            MusicSheetSubRow552(title: v == 0 ? "不跳过" : "\(Int(v)) 秒",
                                icon: BookPrefs.defaultOutro == v ? "checkmark" : "backward.end") {
                BookPrefs.defaultOutro = v
                defaultSkipTick555 += 1
            }
        }
    }

    private func toggleBookHomeExpand555(_ key: String) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            bookHomeExpand555 = bookHomeExpand555 == key ? nil : key
        }
    }

    private func closeBookHome555() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            showBookHome555 = false
            bookHomeExpand555 = nil
        }
    }

    private func runBookHome555(_ kind941: MusicDelayedRun935.Kind941 = .data, _ action: @escaping () -> Void) {
        closeBookHome555()
        MusicDelayedRun935.schedule(host: "bookHome555", kind: kind941) { action() }   // 623 等系统 sheet 收完再推页/弹呈现；935 只认最新一次
    }

    // MARK: 1.23.552 音乐首页 ⋯ 底部弹窗（用户代码包 1_音乐首页）
    // 头音符图标+「音乐库」+真实「N 首 · M 张专辑」；曲库组扫描新歌/
    // 完整重扫（副说明）/合并分期专辑（右值开/关，点按切换）；
    // 播放组随机播放全部/音量均衡（右值真实模式，展开选）/淡入淡出
    // （右值真实秒数，展开选）；歌词与封面来源；选择歌曲…（原多选删除，
    // 底栏删除+二次确认）。功能与原系统菜单一致，一项不丢。
    // 953 编译修复：951 读取标签行标题/副题拆命名计算属性+显式类型，降类型推断负载
    private var tagRowTitle953: String {
        guard let job = store.tagJob949 else { return "读取标签" }
        return job.failed.isEmpty ? "继续读取标签" : "重试失败标签"
    }
    private var tagRowSubtitle953: String {
        if store.folders.isEmpty { return "还没有音乐文件夹，先在文件源添加" }
        if let scanning = store.scanning {
            return "正在\(scanning)，点后排队，扫完自动继续"
        }
        guard let job = store.tagJob949 else { return "读取全部音乐标签，断点续读" }
        if job.failed.isEmpty {
            return "已读 \(job.done.count)/\(job.total) 首，点后接着读"
        }
        let why986 = store.tagFailureSummary986.map { "（\($0)）" } ?? ""
        return "有 \(job.failed.count) 首读取失败\(why986)，点后重试"
    }

    private var homeMenuSheet552: some View {
        MusicSheet552(tint: artworkEngine552.current?.primary
                        ?? Color(red: 130 / 255, green: 105 / 255, blue: 82 / 255),
                      glass787: true, onClose: { closeHomeMenu552() }) {
            MusicSheetHead552(title: "音乐库",
                              subtitle: "\(Self.countText552(store.musicTracks.count)) 首 · \(Self.countText552(store.albums.count)) 张专辑") {
                Image(systemName: "music.note")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.primary)   // 781 白菜单深图标
                    .frame(width: 50, height: 50)
                    .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)) }
            }
            MusicSheetGroupTitle552(text: "曲库")
            MusicSheetGroup552 {
                MusicSheetRow552(title: "扫描新歌", icon: "arrow.clockwise",
                                 subtitle: store.folders.isEmpty ? "还没有音乐文件夹，先在文件源添加"
                                     : (store.scanning.map { "正在扫描 \($0)，点后扫完自动接着扫" } ?? ""),
                                 disabled: store.folders.isEmpty) {
                    runHome552 { Task { await store.rescanAll(.newOnly) } }
                }
                MusicSheetSep552()
                MusicSheetRow552(title: "完整重扫", icon: "arrow.triangle.2.circlepath",
                                 subtitle: store.folders.isEmpty ? "还没有音乐文件夹，先在文件源添加"
                                     : (store.scanning != nil ? "正在扫描，点后扫完自动完整重扫" : "重新读取全部标签，耗时较长"),
                                 disabled: store.folders.isEmpty) {
                    runHome552 { Task { await store.rescanAll(.full) } }
                }
                MusicSheetSep552()
                // 951 主页三点菜单常显「读取标签」：点开始读全部，未完成显继续 x/y，失败显重试
                MusicSheetRow552(title: tagRowTitle953,
                                 icon: "tag",
                                 subtitle: tagRowSubtitle953,
                                 disabled: store.folders.isEmpty) {
                    runHome552 { Task { await store.readAllTags951() } }
                }
                MusicSheetSep552()
                MusicSheetRow552(title: "合并分期专辑", icon: "square.stack.3d.up",
                                 subtitle: "把上下集合成一个系列",
                                 value: seriesOn ? "开" : "关") {
                    seriesOn.toggle()
                }
                if seriesOn && !MusicSeriesIndex.off.isEmpty {
                    MusicSheetSep552()
                    MusicSheetRow552(title: "恢复已拆开的系列", icon: "arrow.uturn.backward") {
                        runHome552 { MusicSeriesIndex.resetOff(); store.objectWillChange.send() }
                    }
                }
            }
            MusicSheetGroupTitle552(text: "播放")
            MusicSheetGroup552 {
                if !store.musicTracks.isEmpty {
                    MusicSheetRow552(title: "随机播放全部音乐", icon: "shuffle") {
                        runHome552 { player.play(store.musicTracks, shuffled: true) }
                    }
                    MusicSheetSep552()
                }
                MusicSheetRow552(title: "音量均衡", icon: "speaker.wave.2",
                                 value: rgMode.title, chevron: true,
                                 open: homeExpand552 == "rg") {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        homeExpand552 = homeExpand552 == "rg" ? nil : "rg"
                    }
                }
                if homeExpand552 == "rg" {
                    ForEach(MusicAudioPrefs.RG.allCases) { m in
                        MusicSheetSubRow552(title: m.title,
                                            icon: m == rgMode ? "checkmark" : "speaker.wave.2") {
                            rgMode = m; MusicAudioPrefs.rgMode = m
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { homeExpand552 = nil }
                        }
                    }
                }
                MusicSheetSep552()
                MusicSheetRow552(title: "淡入淡出", icon: "waveform.path",
                                 value: fade == 0 ? "关闭" : "\(Int(fade)) 秒",
                                 chevron: true, open: homeExpand552 == "fade") {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        homeExpand552 = homeExpand552 == "fade" ? nil : "fade"
                    }
                }
                if homeExpand552 == "fade" {
                    MusicSheetSubRow552(title: "关闭", icon: fade == 0 ? "checkmark" : "waveform.path") {
                        fade = 0; MusicAudioPrefs.fade = 0
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { homeExpand552 = nil }
                    }
                    ForEach([1.0, 2, 3, 5, 8], id: \.self) { v in
                        MusicSheetSubRow552(title: "\(Int(v)) 秒",
                                            icon: fade == v ? "checkmark" : "waveform.path") {
                            fade = v; MusicAudioPrefs.fade = v
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { homeExpand552 = nil }
                        }
                    }
                }
            }
            MusicSheetGroup552 {
                MusicSheetRow552(title: "歌词与封面来源", icon: "link", chevron: true) {
                    runHome552(.present) { showAPI = true }
                }
            }
            if canSelect {
                MusicSheetGroup552(last: true) {
                    MusicSheetRow552(title: "选择歌曲…", icon: "checkmark.circle") {
                        runHome552(.present) { picked = []; selecting = true }
                    }
                }
            }
        }
    }

    private static func countText552(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    private func closeHomeMenu552() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            showHomeMenu552 = false
            homeExpand552 = nil
        }
    }

    private func runHome552(_ kind941: MusicDelayedRun935.Kind941 = .data, _ action: @escaping () -> Void) {
        closeHomeMenu552()
        MusicDelayedRun935.schedule(host: "homeMenu552", kind: kind941) { action() }   // 623 等系统 sheet 收完再推页/弹呈现；935 只认最新一次
    }

    // MARK: 1.23.554 文件夹卡 ⋯ 底部弹窗（552 漏网补齐）
    // 头文件夹图标 + 文件夹名 + 真实「来源 · 类型 · N 首」；刷新一组、
    // 目录里的内容展开选（原 MusicKindPicker 子菜单）、移除红字垫底二次确认。
    private func folderMenuSheet554(_ folder: MusicFolder) -> some View {
        let src: String = SourceStore.shared.source(folder.sourceId)?.name ?? ""
        let sub: String = [src, folder.k.title, "\(MusicLG.count(folderMenuCount554)) 首"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return MusicSheet552(tint: artworkEngine552.current?.primary
                               ?? Color(red: 84 / 255, green: 104 / 255, blue: 128 / 255),
                             glass787: true, onClose: { closeFolderMenu554() }) {
            MusicSheetHead552(title: folder.title, subtitle: sub) {
                Image(systemName: folder.k == .music ? "folder.fill" : folder.k.icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.primary)   // 781 白菜单深图标
                    .frame(width: 50, height: 50)
                    .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)) }
            }
            MusicSheetGroup552 {
                MusicSheetRow552(title: "刷新此文件夹", icon: "arrow.clockwise") {
                    runFolder554 { Task { await store.scan(folder) } }
                }
            }
            MusicSheetGroupTitle552(text: "目录里的内容")
            MusicSheetGroup552 {
                ForEach(Array(MusicKind.folderKinds.enumerated()), id: \.element.id) { i, k in
                    if i > 0 { MusicSheetSep552() }
                    MusicSheetRow552(title: k.title,
                                     icon: folder.k == k ? "checkmark" : k.icon,
                                     value: folder.k == k ? "当前" : "") {
                        runFolder554 { MusicStore.shared.setKind(folder, k) }
                    }
                }
            }
            MusicSheetGroup552(last: true) {
                MusicSheetRow552(title: "从音乐库移除", icon: "trash", red: true) {
                    runFolder554(.present) { folderRemove554 = folder }
                }
            }
            MusicSheetNote552(text: "只从音乐库移除，不删除源文件，移除前会再次确认")
        }
    }

    private func closeFolderMenu554() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { folderMenu554 = nil }
    }

    /// 关弹窗后再执行（移除确认不被弹窗动画盖住）
    private func runFolder554(_ kind941: MusicDelayedRun935.Kind941 = .data, _ action: @escaping () -> Void) {
        closeFolderMenu554()
        MusicDelayedRun935.schedule(host: "folderMenu554", kind: kind941) { action() }   // 623 等系统 sheet 收完再推页/弹呈现；935 只认最新一次
    }

    /// 1.23.286 音乐通道导航栏右上 ⋯ 菜单的选项（内容 / 功能不变）
    @ViewBuilder private var musicMenuItems: some View {
                    // 1.23.65：增量扫描为默认
                    Button { Task { await store.rescanAll(.newOnly) } } label: { Label(store.scanning != nil ? "扫描新歌（正在扫描，点后排队）" : "扫描新歌", systemImage: "arrow.clockwise") }
                        .disabled(store.folders.isEmpty)
                    Button { Task { await store.rescanAll(.full) } } label: { Label(store.scanning != nil ? "完整重扫（正在扫描，点后排队）" : "完整重扫（重读全部标签）", systemImage: "arrow.triangle.2.circlepath") }
                        .disabled(store.folders.isEmpty)
                    if !store.musicTracks.isEmpty {
                        Button { player.play(store.musicTracks, shuffled: true) } label: { Label("随机播放全部音乐", systemImage: "shuffle") }
                    }
                    Toggle(isOn: $seriesOn) { Label("分期专辑合成系列", systemImage: "square.stack.3d.up") }
                    if seriesOn && !MusicSeriesIndex.off.isEmpty {
                        Button { MusicSeriesIndex.resetOff(); store.objectWillChange.send() } label: { Label("恢复已拆开的系列", systemImage: "arrow.uturn.backward") }
                    }
                    Picker(selection: Binding(get: { rgMode }, set: { rgMode = $0; MusicAudioPrefs.rgMode = $0 })) {
                        ForEach(MusicAudioPrefs.RG.allCases) { Text($0.title).tag($0) }
                    } label: { Label("音量均衡（ReplayGain）", systemImage: "speaker.wave.2") }
                        .pickerStyle(.menu)
                    Picker(selection: Binding(get: { fade }, set: { fade = $0; MusicAudioPrefs.fade = $0 })) {
                        Text("关闭").tag(0.0)
                        ForEach([1.0, 2, 3, 5, 8], id: \.self) { Text("\(Int($0)) 秒").tag($0) }
                    } label: { Label("淡入淡出", systemImage: "waveform.path") }
                        .pickerStyle(.menu)
                    Button { showAPI = true } label: { Label("自定义歌词 / 封面接口", systemImage: "link") }
                    if canSelect {
                        Button(role: .destructive) { picked = []; selecting = true } label: {
                            Label("多选删除源文件…", systemImage: "checkmark.circle")
                        }
                    }
    }

    // MARK: 1.23.273 通道分页（音乐 / 有声书 / 电台 / 播客 …，顺序跟胶囊一样；环境音点了是打开「静」，不是页）

    /// 音乐库完全为空（没歌也没文件夹）
    private var libraryEmpty: Bool {
        MusicStore.allTracks.isEmpty && MusicStore.allFolders.isEmpty
    }

    /// 通道胶囊 / 分页用的类型：空库时也带上有声书（没文件夹时 kindsPresent 里没有它），
    /// 这样空库也能切到有声书页；库不空时原样用 kindsPresent，结构不变
    private var channelKinds: [MusicKind] {
        let ks: [MusicKind] = store.kindsPresent
        if libraryEmpty && !ks.contains(.audiobook) { return ks + [.audiobook] }
        return ks
    }

    /// 1.23.282 是否显示通道分页（加载完就显示，空库也显示）；显示时导航栏中间放通道胶囊
    private var channelOn: Bool {
        store.loaded && bookStore.loaded
    }

    /// 1.23.530 顶部一排频道菜单只在每个频道主页显示：音乐主页(tab5)/电台/播客/有声书主页；
    /// 音乐子页(专辑/歌手/歌曲/歌单/文件夹/MV)只显示左上返回+右上按钮；搜索(q非空)都不显示
    private var isChannelHome: Bool {
        radio || podcast || bookPage || (kind == .music && tab == 5 && q.isEmpty)
    }
    private var isSearchPage: Bool { !q.isEmpty }

    /// 781 当前是音乐通道（主页 tab5 与专辑/歌手/歌曲/歌单/MV/OST/文件夹子页同属）；
    /// 电台/播客/有声书为 false，白底/浅色环境/标记只挂音乐
    private var isMusic781: Bool { selectedKey == MusicKind.music.rawValue }   // 通道消失回落音乐时白底/浅色环境同步回落，不按旧 kind 停深色

    /// 当前选中的通道 key（和胶囊的 key 一样："music" / "audiobook" / "radio" / "podcast"）
    private var selectedKey: String {
        if radio { return "radio" }
        if podcast { return "podcast" }
        let ks: [MusicKind] = channelKinds
        if kind != .ambient && ks.contains(kind) { return kind.rawValue }
        return MusicKind.music.rawValue
    }

    private func pageKeys(_ kinds: [MusicKind]) -> [String] {
        MusicKindChips.orderedKeys(kinds, chipOrder).filter { $0 != MusicKind.ambient.rawValue }
    }

    private var channelBody: some View {
        let kinds: [MusicKind] = channelKinds
        let keys: [String] = pageKeys(kinds)
        let cur: String = selectedKey
        let bookIndex: Int? = keys.firstIndex(of: MusicKind.audiobook.rawValue)
        let radioIndex: Int? = keys.firstIndex(of: "radio")
        let podcastIndex: Int? = keys.firstIndex(of: "podcast")
        let musicIndex: Int? = keys.firstIndex(of: MusicKind.music.rawValue)
        // 1.23.282 原来的胶囊行删掉（胶囊在导航栏中间），分页直接接在导航栏下面
        return VStack(spacing: 0) {
            MusicChannelPager(keys: keys, current: cur, pageID: $pageID, onUserDrag970: { pageGuard.clear() }) { k in   // 970 用户接手拖动即撤程序滚动守卫
                channelPage(k)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - barW) > 0.5 { barW = w }
        }
        // 1.23.273 有声书背景只铺在有声书这一页后面，跟着页面左右滑（整屏，含顶部胶囊 / 导航栏后面）
        // 1000 clipped 全删：970 的 ignoresSafeArea().clipped() 实测把背景裁回
        // channelBody 帧（导航栏以下），顶部状态栏+胶囊后露根部海军蓝垫底成色条
        // （iPad 截图实证有声书/电台/播客三页，手机同理）。不裁，背景整屏铺到
        // 状态栏与底栏后；横向滑移溢出由窗口边界自然裁。
        .background { MusicChannelBookBackdrop(index: bookIndex).ignoresSafeArea() }
        // 1.23.279 电台：蓝湖整屏铺在电台这一页后面（含顶部胶囊 / 导航栏），跟着页面滑，和下面内容是同一张图
        .background { RadioChannelBackdrop(index: radioIndex).ignoresSafeArea() }   // 1000 去 clipped，背景到屏顶
        // 1.23.401 播客奶油背景整屏铺到顶部，去掉顶部深色颜色块（通道按钮结构不变）
        .background { PodcastChannelBackdrop(index: podcastIndex).ignoresSafeArea() }   // 1000 去 clipped，背景到屏顶
        // 1.23.361 音乐通道全部标签与主页统一毛玻璃放大专辑背景，跟着分页滑
        // 1.23.390 歌手页背景换歌手图 + 播放页标准（放大轻中度模糊 + 晕开），其他标签主页随机封面照旧
        .background { MusicHomeChannelBackdrop(index: musicIndex, on: true,
                                               artistCover: kind == .music && tab == 1 && q.isEmpty ? artistBgCover : nil).ignoresSafeArea() }   // 1000 去 clipped 同上
        .onAppear {
            if pageID == nil {
                pageGuard.begin(cur)        // 首次布局时 scrollPosition 可能先报第一页，不能把选中改过去
                pageID = cur
            }
        }
        .onChange(of: pageID) { _, id in pageSettled(id) }
        .onChange(of: cur) { _, new in selectionChanged(new) }
        // 932 扫描提示浮动胶囊：原音乐主页只有内容区顶部一行 12pt 小字，
        // 压在频道胶囊下/滚出屏就看不见，用户以为没在扫。改底部浮胶囊
        // （同阅读924口径，底距96在迷你条底栏上方，不挡内容不吃点按），
        // 按当前频道只报自己的：音乐/有声书报文件夹+已看数，播客报刷新订阅；
        // 电台无文件夹扫描不显。扫完 scanning 置空自动消失。
        .overlay(alignment: .bottom) {
            if let t = scanCapsule932, !selecting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(t).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 14).frame(height: 36)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.horizontal, 16).padding(.bottom, 96)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: scanCapsule932)
    }

    /// 932 当前频道扫描胶囊文案（nil 不显）；不依赖 activeKind 判定，
    /// 所在频道对应的库在扫就显，防 activeKind 对不上时整页无提示
    private var scanCapsule932: String? {
        if podcast { return podStore553.refreshing ? "正在刷新播客订阅…" : nil }
        if radio { return nil }
        if kind == .music { return store.scanning.map { $0.contains("继续读取标签") ? $0 : "正在扫描 \($0)" } }
        return bookStore.scanning.map { $0.contains("读取标签") ? $0 : "正在扫描 \($0)" }   // 985 读取/继续/重试标签进度原样显胶囊
    }

    /// 用户左右滑停在某一页：把选中状态改过去
    private func pageSettled(_ id: String?) {
        guard let id else { return }
        if id == selectedKey { pageGuard.clear(); return }
        if pageGuard.blocks(id) { return }
        withAnimation(MusicChannel.spring) { applyChannel(id) }
    }

    private func applyChannel(_ id: String) {
        if id == "radio" {
            podcast = false; radio = true
        } else if id == "podcast" {
            radio = false; podcast = true
        } else if let k = MusicKind(rawValue: id) {
            radio = false; podcast = false; kind = k
        }
    }

    /// 选中变了（点胶囊 / 滑页）：轻触反馈；点胶囊时页面用同一个弹簧滑过去
    private func selectionChanged(_ new: String) {
        UISelectionFeedbackGenerator().selectionChanged()
        if pageID != new {
            pageGuard.begin(new)
            withAnimation(MusicChannel.spring) { pageID = new }
        }
    }

    /// 一个通道一页，各自竖向滚动
    private func channelPage(_ k: String) -> some View {
        // 1.23.520 有声书首页已收成一屏（内容约624pt），底部只留20，不再用100把整页撑成可上下滑；
        // 其他通道页照旧留迷你播放器 clearance
        let home586: Bool = k == MusicKind.music.rawValue && tab == 5 && q.isEmpty
        let bottom: CGFloat = (k == MusicKind.audiobook.rawValue || k == "radio" || k == "podcast") && q.isEmpty ? 20 : (player.current == nil ? 30 : 100) + (home586 ? 50 : 0)   // 586 主页内容底部多留白不被底栏挡
        // 1.23.282 电台页顶部 22pt 渐隐现在紧贴导航栏：静止时 NOW PLAYING 留在渐隐下面
        // 635 分类页内容起点紧接顶栏下方 16（HTML safe-area+64+16，系统导航栏已占顶栏高）
        let top: CGFloat = k == "radio" ? 22 // 669 原电台顶部渐隐高度保留布局，遮罩已删
            : (k == MusicKind.music.rawValue && q.isEmpty && [0, 1, 2, 4, 6, 7].contains(tab) ? 16 : 8)
        let home: Bool = k == MusicKind.music.rawValue && tab == 5 && q.isEmpty
        return ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Color.clear.frame(height: 0).id("top954")   // 954 切分类回顶锚点
                pageContent(k)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, top)
            .padding(.bottom, bottom)
        }
        // 781 音乐页白底语义（白底+浅色+标记+深 tint+字号锁定，不带 preferredColorScheme）；
        // 电台/播客/有声书页不挂，原背景原字色
        .modifier(MusicChannelWhite781(on: k == MusicKind.music.rawValue))
        // 1.23.295 主页滚动收缩进度（连续计算，量化发布）；其他页不喂
        .onScrollGeometryChange(for: CGFloat.self) { g in
            (g.contentOffset.y + g.contentInsets.top).rounded()
        } action: { _, y in
            if home { MusicHomeScrollState.shared.update(offsetY: y) }
        }
        // 1.23.295 主页下拉刷新 = 背景重新随机一张封面（只主页，其他页无下拉刷新不变）
        .modifier(MusicHomeRefresh(on: home))
        .modifier(BookTagRefresh(on: k == MusicKind.audiobook.rawValue))
        .modifier(PodRefresh675(on: k == "podcast" && q.isEmpty)) // 675 播客下拉刷新
        // 669 主页顶栏/底栏自加深色渐隐删除，背景透到顶底，玻璃钮保留
        // 1.23.305 歌曲页右侧字母索引 A–Z（参考图）：点字母滚到该字母第一首
        .onChange(of: tab) { _, _ in
            // 954 同一 ScrollView 切分类保留主页滚动偏移：歌手页打开在半截、内容压顶栏。
            // 切页立即回顶（无动画），新页从筛选条开始
            if k == MusicKind.music.rawValue { proxy.scrollTo("top954", anchor: .top) }
        }
        .overlay(alignment: .trailing) {
            // 非名称排序（歌手/年份/最近添加）顺序和字母无关，索引隐藏
            if k == MusicKind.music.rawValue && tab == 2 && q.isEmpty && songSort == .name {
                songLetterIndex(proxy)
            }
        }
        }
    }

    @ViewBuilder private func pageContent(_ k: String) -> some View {
        if k == "radio" {
            MusicRadioSection()
        } else if k == "podcast" {
            MusicPodcastSection()
        } else if let mk = MusicKind(rawValue: k), mk != .music {
            bookPageContent(mk)
        } else if libraryEmpty {
            // 空音乐库：空提示只占音乐页，顶部胶囊 / 左右滑仍可切电台 / 播客 / 有声书
            ContentUnavailableView {
                Label("音乐库是空的", systemImage: "music.note.list")
            } description: {
                Text("在「文件源」里长按存放音乐的文件夹，选「添加到音乐库」，再选目录里的内容（音乐、有声书、环境音）。所有网盘、WebDAV、SMB、Emby 和 Jellyfin 都可以。也可以先点顶部胶囊去电台、播客或有声书。")
            }
            .frame(maxWidth: .infinity, minHeight: 420)
            .padding(.top, 32)
        } else {
            // 1.23.275 iPad：音乐页内容量宽度（主页排行 / 最近添加并排、格子列数），全屏很宽时限宽居中
            VStack(alignment: .leading, spacing: 16) { musicPageContent }
                .frame(maxWidth: .infinity, alignment: .leading)
                .musicWidthProbe()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                    if abs(w - contentW) > 0.5 { contentW = w }
                }
                // 889 限宽居中只认实际宽（旧 musicReadable 只在 regular 生效，
                // compact 宽窗口不限宽整页拉长）；手机宽 <1100 不受影响
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var musicPageContent: some View {
        // 顶部分段标签已去掉（1.23.12），入口在主页「收藏」卡片里；子页面返回走顶部返回键
        if tab == 3 || (tab == 1 && artistPick != nil) { musicTabHeader }   // 642 歌手「选择」钮去掉、页内不留空行；长按进合并态才显合并/取消，文件夹页头不变
        musicScanNote
        musicTabBody
    }

    /// 635 分类标题移到顶部中间（顶栏 principal，见 toolbar）：左上大标题 32
    /// + 数量块整块删掉；642 歌手页「选择」钮去掉，只在长按进合并态后
    /// 右侧显「合并/取消」一行；641 歌单「＋ 新建」上顶栏右上；其余分类页无页头。
    /// 文件夹保持原标题。
    private var musicTabHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            if tab == 1 {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    artistPickButtons
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else if [0, 2, 6, 7].contains(tab) {
                EmptyView()   // 635 标题已在顶栏中间，页内不留大标题块
            } else {
                MusicLGPageTitle(title: Self.tabTitles[tab] ?? "", count: tabCount, width: contentW,
                                 inlineCount: tab == 7)
            }
        }
        .buttonStyle(.plain)
        .confirmationDialog("合并后显示哪个名字？", isPresented: $askMerge, titleVisibility: .visible) {
            ForEach(Array(visibleArtistPick818).sorted(), id: \.self) { n in   // 818 只合并当前可见已选
                Button(n) {
                    for o in visibleArtistPick818 where o != n { ArtistAlias.shared.merge(o, into: n) }
                    artistPick = nil
                }
            }
            Button("取消", role: .cancel) {}
        } message: { Text("只改归类，不改歌曲标签；歌曲、专辑、MV 都归到这位歌手。可在歌手页 ⋯ 里取消合并。") }
    }

    /// 标题下的数量（真实数）；artists/albums 每次访问都要分组排序，缓存到曲库变化为止
    private var tabCount: String? {
        let key = MusicLibKey.mix([tab, store.tracksRevision954, bookStore.tracksRevision954,
                                   store.mvs.count, user.playlists.count, MusicStore.allFolders.count,
                                   tab == 1 ? artistFilterEffective818.rawValue.hashValue : 0,
                                   tab == 1 ? regions811.regionRevision : 0, tab == 1 ? q.hashValue : 0,
                                   tab == 1 ? alias818.map.hashValue : 0])   // 811 歌手数量跟随筛选；818 合并后失效
        return countCache.get(key) { computeTabCount() }
    }

    private func computeTabCount() -> String? {
        switch tab {
        case 0: return "\(MusicLG.count(store.nonOSTAlbums643.count)) 张"   // 643 专辑页不含 OST，数量同步
        case 1: return "\(MusicLG.count(artistShown811.count)) 位"   // 811 数量跟随筛选
        case 2: return "\(MusicLG.count(store.musicTracks.count)) 首"
        case 4: return "\(user.playlists.count) 个"
        case 6: return "\(MusicLG.count(store.mvs.count)) 个"
        case 7: return "\(MusicLG.count(store.ostAlbums585.count)) 张"
        case 3: return "\(MusicStore.allFolders.count) 个"
        default: return nil
        }
    }

    private static let tabTitles: [Int: String] = [0: "专辑", 1: "歌手", 2: "歌曲", 4: "歌单", 3: "文件夹", 6: "MV", 7: "OST"]

    /// 818 合并态被筛选/搜索隐藏的已选不计入合并数（保留勾选，清筛选后恢复计入）
    private var visibleArtistPick818: Set<String> {
        (artistPick ?? []).intersection(Set(artistShown811.map(\.name)))
    }
    @ViewBuilder private var artistPickButtons: some View {
        if artistPick != nil {
            let sel = visibleArtistPick818
            HStack(spacing: 8) {
                MusicSubAct597(title: "合并（\(sel.count)）", disabled: sel.count < 2) {
                    askMerge = true
                }
                MusicSubAct597(title: "取消") { artistPick = nil }
            }
        }
        // 642 初始「选择」钮去掉；合并入口只走歌手长按菜单「选择合并…」
    }

    @ViewBuilder private var musicScanNote: some View {
        // 932 扫描中改底部浮胶囊显（scanCapsule932），这里只留结果提示防重复
        if let r = store.lastResult, store.showsNote(.music) {
            Text(r).font(.system(size: 12)).foregroundStyle(.secondary).onTapGesture { store.lastResult = nil }
        }
    }

    @ViewBuilder private var musicTabBody: some View {
        switch tab == 5 && !q.isEmpty ? 2 : tab {
        case 5: MusicHomeV2(flowId: $flowId785, openTab: { t in tab = t })   // 954 切页不带动画，防大视图树动画冻帧+顶栏双显错位   // 1.23.288 主页重写；1.23.323 自绘标题行已取消；785 flowId 父层持有防进分类回来重置
        case 0: albumPage
        case 1: artistList
        case 2: songPage
        case 4: MusicPlaylistsSection(naming: $newPlaylist)
        case 6: mvPage
        case 7: ostPage585
        default: folderList
        }
    }

    /// 有声书 / 其他书类：扫描提示 + 有声书首页或书格子
    @ViewBuilder private func bookPageContent(_ k: MusicKind) -> some View {
        let ks: MusicStore = MusicStore.store(forKind: k)
        // 932 扫描中改底部浮胶囊显（scanCapsule932），这里只留结果提示防重复
        if let r = ks.lastResult, ks.showsNote(k) {
            Text(r).font(.system(size: 12)).foregroundStyle(.secondary).onTapGesture { ks.lastResult = nil }
        }
        if k == .audiobook && q.isEmpty {
            AudiobookHome(books: store.books(.audiobook))
        } else {
            bookGrid(filtered(store.books(k)), kind: k)
        }
    }

    private func match(_ s: String) -> Bool { store.matches(s, q) }
    private var bookPage: Bool { !radio && !podcast && kind == .audiobook && channelKinds.contains(.audiobook) }

    // MARK: 多选删除源文件

    /// 只在「音乐」类型的 专辑 / 歌曲 / 文件夹 视图里能多选
    private var canSelect: Bool { !radio && !podcast && (kind == .music || !store.kindsPresent.contains(kind)) && [0, 2, 3, 7].contains(tab) && q.isEmpty }
    private var selectableKeys: [String] {
        switch tab {
        case 0: return store.nonOSTAlbums643.map(\.id)   // 643 多选范围同专辑页可见列表
        case 7: return store.ostAlbums585.map(\.id)
        case 3: return MusicStore.allFolders.map(\.id.uuidString)
        default: return store.musicTracks.prefix(3000).map(\.id)
        }
    }
    private var pickedTracks: [MusicTrack] {
        guard !picked.isEmpty else { return [] }
        switch tab {
        case 0: return store.nonOSTAlbums643.filter { picked.contains($0.id) }.flatMap(\.tracks)   // 643 不删不可见 OST
        case 7: return store.ostAlbums585.filter { picked.contains($0.id) }.flatMap(\.tracks)
        case 3:
            let ids = Set(picked.compactMap(UUID.init(uuidString:)))
            return MusicStore.allTracks.filter { ids.contains($0.folderId) }
        default: return store.tracks.filter { picked.contains($0.id) }
        }
    }
    private var deleteTitle: String {
        let n = deleteGroups.filter { $0.kind != .unsupported }.reduce(0) { $0 + $1.tracks.count }
        return n == 0 ? "选中的歌都不能删除" : "删除 \(n) 首歌的源文件？"
    }
    private func toggle(_ k: String) { if picked.contains(k) { picked.remove(k) } else { picked.insert(k) } }
    private func endSelect() { selecting = false; picked = [] }
    private func runDelete() {
        let ts = deleteGroups.filter { $0.kind != .unsupported }.flatMap(\.tracks)
        let skipped: [(title: String, why: String)] = deleteGroups.filter { $0.kind == .unsupported }.flatMap(\.tracks).map { ($0.title, "这个文件源暂不支持删除") }
        guard !ts.isEmpty else { return }
        deleting = true
        Task {
            let failed = await store.deleteSourceFiles(ts) + skipped
            let ok = ts.count - failed.count + skipped.count
            var lines = ["已删除 \(ok) 首" + (failed.isEmpty ? "。" : "，失败 \(failed.count) 首：")]
            lines += failed.prefix(30).map { "\($0.0)：\($0.1)" }
            if failed.count > 30 { lines.append("……还有 \(failed.count - 30) 首") }
            deleting = false
            endSelect()
            deleteResult = lines.joined(separator: "\n")
        }
    }
    private func filtered(_ a: [MusicAlbum]) -> [MusicAlbum] { q.isEmpty ? a : a.filter { match($0.title) || match($0.artist) } }

    // MARK: 1.23.279 专辑页（参考图 09）：排序胶囊 + 两列玻璃相框卡（iPad 自适应多列）

    private var albumSort: MusicLGAlbumSort? { MusicLGAlbumSort(rawValue: albumSortRaw) }
    private var ostSort818: MusicLGAlbumSort? { MusicLGAlbumSort(rawValue: ostSortRaw) }

    /// 818 812 方向升级迁移：Asc 键不存在 = 老用户（812 前无此键，或升级后没点过胶囊），
    /// 按已选排序项的旧默认方向落键（年份/最近添加降序），不再被 Asc 默认 true 翻成升序；
    /// OST 独立键首次以当时专辑页排序播种，分离后互不影响。已有点选记录的不动。
    private func migrateSortAsc818() {
        let d = UserDefaults.standard
        if d.object(forKey: "music.songSortAsc") == nil { songSortAsc = songSort.defaultAscending }
        if d.object(forKey: "music.albumGridSortAsc") == nil { albumSortAsc = albumSort?.defaultAscending ?? true }
        if d.object(forKey: "music.ostGridSort") == nil {
            ostSortRaw = albumSortRaw
            ostSortAsc = albumSortAsc
        }
    }

    @ViewBuilder private var albumPage: some View {
        // 597 按代码包 4_专辑：排序胶囊下距 16 → 两列封面网格
        // 603 按代码包 专辑.html：播放对下距 14 → 排序胶囊下距 16 → 两列网格
        let tracks603 = cachedAlbums.tracks   // 935 缓存内预拼，body 不再 flatMap 全专辑
        return VStack(alignment: .leading, spacing: 0) {
            // 638 专辑页/639 OST 页 .btn-play-all 实心白16%（复用 solidPlay630，随机播放白色不变）
            MusicSubPlayPair597(disabled: tracks603.isEmpty, solidPlay630: true,
                                onPlay: { player.play(tracks603) },
                                onShuffle: { player.play(tracks603, shuffled: true) })
                .padding(.bottom, 14)
            albumSortChips597(flat638: true).padding(.bottom, 16)
            albumGrid(cachedAlbums.items, sub597: true, flat638: true)
        }
    }

    /// 597 专辑排序胶囊（包内四颗）；812 居中版：放得下居中、箭头占位，
    /// 点已选切换升/降、点新项设默认方向（原再点回原顺序改此口径，用户代码③）
    /// 638 专辑页/639 OST 页 .sort-chips 未选平淡底白10%无亮边（复用 flat637）、选中白底 #111
    private func albumSortChips597(flat638: Bool = false, ost818: Bool = false) -> some View {
        MusicSubChips597(items: MusicLGAlbumSort.allCases.map(\.rawValue),
                         selected: ost818 ? ostSort818?.rawValue : albumSort?.rawValue, flat637: flat638,
                         ascending: ost818 ? ostSortAsc : albumSortAsc) { raw in
            withAnimation(.snappy(duration: 0.25)) {
                if ost818 {
                    if raw == ostSortRaw { ostSortAsc.toggle() }
                    else {
                        ostSortRaw = raw
                        ostSortAsc = MusicLGAlbumSort(rawValue: raw)?.defaultAscending ?? true
                    }
                } else if raw == albumSortRaw { albumSortAsc.toggle() }
                else {
                    albumSortRaw = raw
                    albumSortAsc = MusicLGAlbumSort(rawValue: raw)?.defaultAscending ?? true
                }
            }
        }
    }

    /// 1.23.585 OST 页：全部音乐专辑里只显示 OST（判定见 MusicAlbum.isOST585），
    /// 排序胶囊/网格/点按进专辑/长按菜单与专辑页同一套
    @ViewBuilder private var ostPage585: some View {
        // 935 OST 过滤+排序+拼曲目走派生缓存（原 body 每次全量跑，搜索时逐键卡）
        let ost935 = ostCache935.get(MusicLibKey.mix([MusicLibKey.albums(store.ostAlbums585), q.hashValue,
                                                      ostSortRaw.hashValue, ostSortAsc ? 1 : 0])) {
            let list = filtered(store.ostAlbums585)
            let sorted: [MusicAlbum] = ostSort818?.apply(list, ascending: ostSortAsc) ?? list   // 818 OST 独立排序/方向
            return (sorted, sorted.flatMap(\.tracks))
        }
        let sorted: [MusicAlbum] = ost935.list
        // 603 按代码包 OST.html：与专辑页同款播放对 + 排序胶囊 + 两列网格
        // 639 OST 页与专辑页统一：播放全部实心白16%（solidPlay630，随机白不变）、
        // 排序未选白10%无亮边（flat638→flat637）；间距 .play-btns 下14/.sort-chips 下16
        let tracks603 = ost935.tracks
        MusicSubPlayPair597(disabled: tracks603.isEmpty, solidPlay630: true,
                            onPlay: { player.play(tracks603) },
                            onShuffle: { player.play(tracks603, shuffled: true) })
            .padding(.bottom, 14)
        albumSortChips597(flat638: true, ost818: true).padding(.bottom, 16)   // 818 OST 独立方向
        if sorted.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "film.fill").font(.system(size: 30))
                    .foregroundStyle(Color.primary.opacity(0.35))
                Text(q.isEmpty ? "还没有 OST 专辑" : "没有搜到 OST 专辑")
                    .font(.system(size: 15, weight: .semibold))
                Text("专辑名、歌手、流派或文件夹名带 OST / 原声 / Soundtrack 的专辑会自动归到这里")
                    .font(.system(size: 12.5)).foregroundStyle(Color.primary.opacity(0.55))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 60).padding(.horizontal, 32)
        } else {
            albumGrid(sorted.map { .album($0) }, sub597: true, flat638: true)   // 639 OST 两列网格同专辑页：封面去白边方形圆角14影、行20列14、标题15/600副题12白55%
        }
    }

    /// 专辑页派生：filter + 排序 + 系列合并，曲库/搜索词/排序/系列开关/多选任一变化才重算
    private var cachedAlbums: (list: [MusicAlbum], items: [MusicGridItem], tracks: [MusicTrack]) {
        let key = MusicLibKey.mix([MusicLibKey.albums(store.nonOSTAlbums643), q.hashValue, albumSortRaw.hashValue,   // 643
                                   seriesOn ? 1 : 0, selecting ? 1 : 0, albumSortAsc ? 1 : 0])   // 812 方向进缓存键
        return albumCache.get(key) {
            let list: [MusicAlbum] = filtered(store.nonOSTAlbums643)   // 643 专辑页过滤 OST，播放/随机/排序/系列合并都只含非 OST
            let sorted: [MusicAlbum] = albumSort?.apply(list, ascending: albumSortAsc) ?? list
            // 1.23.53：Pt./Vol./第N期 这种分期专辑合成「系列」卡；搜索和多选时不合并
            let items: [MusicGridItem] = (selecting || !q.isEmpty || !seriesOn) ? sorted.map { .album($0) } : MusicSeriesIndex.items(sorted)
            return (sorted, items, sorted.flatMap(\.tracks))
        }
    }

    /// 手机两列（参考图 09）；889 按实际宽连续增列（每张 ≥150），分屏 compact 宽够也增列
    private func albumCols(sub597: Bool) -> [GridItem] {
        // 597 列距 14；OST 原 13
        MusicAdaptive889.albumColumns(contentW, gap: sub597 ? 14 : 13)
    }

    @ViewBuilder private func albumGrid(_ items: [MusicGridItem], sub597: Bool, flat638: Bool = false) -> some View {
        // 597/638 行距 20、列距 14（albumCols）；OST 原 13
        LazyVGrid(columns: albumCols(sub597: sub597), spacing: sub597 ? 20 : 13) {
            ForEach(items) { item in
                switch item {
                case .series(let s):
                    NavigationLink(value: MusicRoute.series(s.id)) {
                        MusicSeriesTile(series: s, sub597: sub597, flat638: flat638)
                    }.buttonStyle(.plain)
                        .lockedContextMenu { MusicSeriesMenu(series: s) }
                case .album(let a):
                    albumTile(a, sub597: sub597, flat638: flat638)
                }
            }
        }
    }

    @ViewBuilder private func albumTile(_ a: MusicAlbum, sub597: Bool, flat638: Bool = false) -> some View {
        // 597 按代码包 4_专辑：方封面圆角 14、阴影黑 35% 半径 20 下移 8、
        // 专辑名 15/600 左对齐上距 9、次行「歌手 · 年份」12 白 55% 上距 2
        // （无年份只歌手，不写假年份）。638 专辑页/639 OST 页封面去白细边（flat638 关 rim）。
        let tile597 = VStack(alignment: .leading, spacing: 0) {
            MusicCover(cover: a.cover, corner: 14, gen: (a.title, a.artist))
                .musicZoomSource(a.id, row: "grid", corner: 14)
                .musicCoverRim(14, enabled: !flat638)
                .overlay(alignment: .topTrailing) {
                    if selecting { MusicCheck(on: picked.contains(a.id)).padding(6).background(Circle().fill(.white.opacity(0.85)).padding(4)) }   // 781 白底黑勾配白圆底
                }
                .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
            AlbumTitle886(rawTitle: a.title, size: 15, weight: .semibold, tint: Color.primary)   // 886
                .padding(.top, 9)
            Text([ArtistAlias.display(a.artist), a.year.map(String.init)]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.55))
                .lineLimit(1).truncationMode(.tail).padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        let tile = VStack(spacing: 3) {
            // 1.23.362 玻璃叠层照参考图：底长方形玻璃近满列宽，字体大小统一 13
            MusicAlbumGlassStack {
                MusicCover(cover: a.cover, corner: 10, gen: (a.title, a.artist))
                    .musicZoomSource(a.id, row: "grid", corner: 10)
                    .musicCoverRim(10)
                    .overlay(alignment: .topTrailing) {
                        if selecting { MusicCheck(on: picked.contains(a.id)).padding(6).background(Circle().fill(.white.opacity(0.85)).padding(4)) }   // 781 白底黑勾配白圆底
                    }
            }
            .shadow(color: .black.opacity(0.35), radius: 9, y: 5)
            .padding(.horizontal, 4)
            .padding(.bottom, 6)
            AlbumTitle886(rawTitle: a.title, size: 12, weight: .semibold, alignment: .center, minScale: 0.8)   // 886
            Text(ArtistAlias.display(a.artist)).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.65)).lineLimit(1).minimumScaleFactor(0.8)
            if let y = a.year { Text(String(y)).font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.5)) }
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        if selecting {
            Button { toggle(a.id) } label: { if sub597 { tile597 } else { tile } }.buttonStyle(.plain)
        } else {
            NavigationLink(value: MusicZoom.route(a.id, "grid")) {
                if sub597 { tile597 } else { tile }
            }.buttonStyle(.plain)
                .albumLongPress807(a, onSelect: canSelect ? { picked = [a.id]; selecting = true } : nil)   // 807 长按底部弹窗
        }
    }

    // 1.23.302 歌手列表改主页「常听艺术家」同款：大圆头像 + 厚玻璃环（白灰下缘辉光）、
    // 姓名居中、专辑数灰字居中；手机 4 列、头像总直径约 82（1.23.335 厚玻璃环约占 12%、内径约 62）。
    // 旧版只取第一张专辑封面喂 MusicCover 还登记 zoom 来源——真机整圆被藏掉只剩描边空圈
    // （同 1.23.289 主页头像教训），且那张图失败就没兜底。改用 MusicHomeArtistAvatar 多级兜底：
    // 缓存歌手照 → 专辑封面 → 曲目封面 → 联网核对歌手照 → 渐变首字母，不登记 zoom、普通推入
    /// 1.23.390 歌手页背景图：曲目最多歌手的候选图首张（缓存人物照优先，其次专辑/曲目封面），
    /// 背景走播放页标准（放大轻中度模糊 + 晕开）；按曲库指纹缓存，不逐帧算
    @MainActor private var artistBgCover: String? {
        let key = MusicLibKey.mix([store.tracksRevision954, alias818.map.hashValue])   // 954 版本号键
        return artistBgCache.get(key) {
            let top = store.artists.max { a, b in
                a.albums.reduce(0) { $0 + $1.tracks.count } < b.albums.reduce(0) { $0 + $1.tracks.count }
            }
            return top.flatMap { MusicHomeArtistAvatar.candidateCovers(for: $0).first }
        }
    }

    /// 595 歌手列表取消国家/地区分类，平铺网格（原顺序）；
    /// 642 右上三点与「选择」钮去掉，长按合并（artistTile 长按菜单）保留
    /// 811 筛选后歌手（搜索词 + 横排分类）；地区走 MusicRegions 严格判定多数票，缓存防逐帧全库遍历
    private var artistBase811: [MusicArtist] {
        let key = MusicLibKey.mix([store.tracksRevision954, q.hashValue, alias818.map.hashValue])   // 954 版本号键
        return artistCache.get(key) { store.artists.filter { match($0.name) } }
    }
    private var artistRegions811: [String: MusicRegion] {
        let key = MusicLibKey.mix([store.tracksRevision954, regions811.regionRevision, alias818.map.hashValue])   // 954 版本号键
        return artistRegionCache811.get(key) { regions811.regions(for: store.artists) }
    }
    private var artistFilters811: [ArtistFilter] {
        let base = artistBase811, map = artistRegions811
        return ArtistFilter.allCases.filter { f in
            f == .all || base.contains { f.matches(region: map[$0.name]) }
        }
    }
    /// 818 当前搜索下所选分类无歌手时显示回「全部」，但存储选择保留；
    /// 清掉搜索词、分类重新出现后自动恢复原筛选（原 onChange 直接清成全部不恢复）
    private var artistFilterEffective818: ArtistFilter {
        artistFilters811.contains(artistFilter811) ? artistFilter811 : .all
    }
    private var artistShown811: [MusicArtist] {
        let map = artistRegions811
        return artistBase811.filter { artistFilterEffective818.matches(region: map[$0.name]) }
    }

    private var artistList: some View {
        let g = MusicAdaptive889.artistGrid(contentW, phoneInset: 40 + 28)   // 889 列数按实际宽
        let side: CGFloat = g.side
        let filters = artistFilters811
        let list = artistShown811
        // 811 用户代码：筛选条上 10（页顶已有 16，条内高 52 含上下留白）、网格列距 12/行距 20、上 12；
        // 636 头像 76 圆形无环保留；选择合并态与筛选共存（筛选只缩列表）
        let cols811 = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
                            count: g.count)
        return VStack(alignment: .leading, spacing: 0) {
            // 933 后台别名/地区整理状态可见（原全无提示，失败也不知道）
            if let st933 = alias818.status933 {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text(st933).font(.system(size: 12)).foregroundStyle(.secondary) }
                    .padding(.top, 8)
            } else if regions811.computing933 {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("正在整理歌手地区分类…").font(.system(size: 12)).foregroundStyle(.secondary) }
                    .padding(.top, 8)
            }
            ArtistFilterBar(filters: filters, selection: Binding(
                get: { artistFilterEffective818 }, set: { artistFilter811 = $0 }))   // 818 隐藏时高亮全部、原选择保留待恢复
                .padding(.top, 10)
                .padding(.horizontal, -16)   // 811 条横滑出血到屏边，胶囊首距仍 20（16 页距+4）
            LazyVGrid(columns: cols811, spacing: 20) {
                ForEach(list) { a in artistTile(a, side: min(76, side + 8)) }
            }
            .padding(.top, 12)
            .animation(.smooth(duration: 0.3), value: artistFilter811)
        }
        // 818 不再 onChange 清筛选：见 artistFilterEffective818
    }

    @ViewBuilder
    private func artistTile(_ a: MusicArtist, side: CGFloat) -> some View {
        // 636 名 15/600 上距 8、副题 12 白 55% 上距 2，居中截断；
        // 头像去玻璃光环只留圆形照片（noRing633），影 0/6/16 黑 30%
        let tile = VStack(spacing: 0) {
            MusicHomeArtistAvatar(name: a.name,
                                  candidates: MusicHomeArtistAvatar.candidateCovers(for: a),
                                  side: side, noRing633: true)
                .shadow(color: .black.opacity(0.3), radius: 8, y: 6)
                .overlay(alignment: .topTrailing) {
                    if let sel = artistPick { MusicCheck(on: sel.contains(a.name)).background(Circle().fill(.white.opacity(0.85))) }   // 781
                }
            Text(ArtistAlias.display(a.name)).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.primary)   // 781 白底深字
                .lineLimit(1).truncationMode(.tail).padding(.top, 8)
            Text("\(a.albums.count) 张专辑").font(.system(size: 12))
                .foregroundStyle(Color.primary.opacity(0.55)).lineLimit(1)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        if artistPick != nil {
            Button {
                if artistPick!.contains(a.name) { artistPick!.remove(a.name) } else { artistPick!.insert(a.name) }
            } label: { tile }.buttonStyle(.plain)
        } else {
            // 1.23.345 长按歌手进选择合并（预选这位，再点选重复歌手如 4minute/4Minute，右上「合并」持久化）
            NavigationLink(value: MusicZoom.artistRoute(a.name, "grid")) { tile }.buttonStyle(.plain)
                .lockedContextMenu {
                    Button { artistPick = [a.name] } label: { Label("选择合并…", systemImage: "arrow.triangle.merge") }
                }
        }
    }

    /// 有声书 / 播客 / 环境音：每个子文件夹一本
    @ViewBuilder private func bookGrid(_ books: [MusicAlbum], kind k: MusicKind) -> some View {
        if books.isEmpty {
            Text(store.scanning == nil ? "这个类型的文件夹里还没扫到音频。" : "扫描中…").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 20)
        }
        LazyVGrid(columns: cols, spacing: 15) {
            ForEach(books) { a in
                NavigationLink(value: BookZoom.route(a.id, "bgrid", cover: a.cover)) {
                    VStack(alignment: .leading, spacing: 4) {
                        MusicCover(cover: a.cover, gen: (a.title, a.artist))
                            .bookZoomSource(BookZoom.src(a.id, "bgrid"), corner: 8)      // 1.23.268 封面 → 详情页 zoom
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 3).padding(.bottom, 2)
                        Text(a.title.isEmpty ? "未命名" : a.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(k.spoken ? BookProgress.text(a) : "\(a.tracks.count) 个").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: 1.23.279 歌曲页（参考图 08）：播放 / 随机大胶囊 → 排序胶囊 → 一整张大卡（每行封面 / 歌名 / 歌手 · 专辑 / 格式 / ⋯，细分隔线）
    // 整表大背景 465 起真清玻璃；播放/随机与排序胶囊同为真玻璃

    private var songSort: MusicLGSongSort { MusicLGSongSort(rawValue: songSortRaw) ?? .name }

    /// 歌曲页派生：filter + sort + 字母索引首现位置，一起缓存。
    /// 有搜索词时不缓存：拼音键是后台异步算的，算好后没有发布信号，缓存会把旧结果钉死。
    private var cachedSongs: (list: [MusicTrack], first: [String: String]) {
        if !q.isEmpty {
            let list = songSort.apply(store.musicTracks.filter { match($0.title) || match($0.artist) || match($0.album) }, ascending: songSortAsc)
            return (list, [:])
        }
        let key = MusicLibKey.mix([MusicLibKey.tracks(store.musicTracks), songSortRaw.hashValue, songSortAsc ? 1 : 0])   // 812
        return songCache.get(key) {
            let list = songSort.apply(store.musicTracks, ascending: songSortAsc)
            var first: [String: String] = [:]
            if songSort == .name {
                for t in list.prefix(3000) {
                    let k = Self.letterKey(for: t.title)
                    if first[k] == nil { first[k] = t.id }
                }
            }
            return (list, first)
        }
    }

    /// 字母索引键：拉丁首字母大写；汉字取拼音首字母（复用 PinyinKey）；数字/符号/其他文字归 #
    private static func letterKey(for title: String) -> String {
        let t = title.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "《〈「『【（(［[〈\"'“‘·-—_")))
        guard let c = t.first else { return "#" }
        if c.isASCII, let v = c.asciiValue, (65...90).contains(Int(v)) || (97...122).contains(Int(v)) {
            return String(c).uppercased()
        }
        let key = PinyinKey.key(t)
        if let f = key.first, f.isASCII, f.isLetter { return String(f).uppercased() }
        return "#"
    }

    private var songPage: some View {
        // 597 按代码包 3_歌曲：随机/播放全部高 44 下距 14 → 排序胶囊下距 16
        // → 列表容器（行封面 44、歌名 15、歌手 · 专辑 12、格式牌、三点）。
        // 排序选中态是用户真实偏好（包内「年份」只是示例态，不改默认）。
        let list: [MusicTrack] = cachedSongs.list
        return VStack(alignment: .leading, spacing: 0) {
            // 637 .btn-play-all 实心白16%无描边（随机播放白色不变）；排序标签未选平淡底去亮边
            MusicSubPlayPair597(disabled: list.isEmpty, solidPlay630: true,
                                onPlay: { player.play(list) },
                                onShuffle: { player.play(list, shuffled: true) })
                .padding(.bottom, 14)
            // 812 居中版排序条：点已选切换升/降、点新项设默认方向
            MusicSubChips597(items: MusicLGSongSort.allCases.map(\.rawValue),
                             selected: songSort.rawValue, flat637: true,
                             ascending: songSortAsc) { raw in
                withAnimation(.snappy(duration: 0.25)) {
                    if raw == songSortRaw { songSortAsc.toggle() }
                    else {
                        songSortRaw = raw
                        songSortAsc = MusicLGSongSort(rawValue: raw)?.defaultAscending ?? true
                    }
                }
            }
                .padding(.bottom, 16)
            songList(list)
        }
    }

    private func songList(_ list: [MusicTrack]) -> some View {
        let shown: [MusicTrack] = Array(list.prefix(3000))
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, t in
                MusicSubTrackRow597(track: t,
                                    subtitle: [t.artist, t.album].filter { !$0.isEmpty }
                                        .joined(separator: " · "),
                                    trailing: .formatMenu,
                                    select: MusicSelect(on: selecting, picked: picked.contains(t.id),
                                                        toggle: { toggle(t.id) },
                                                        begin: { picked = [t.id]; selecting = true })) {
                    player.play(list, start: i)
                }
                .id(t.id)   // 1.23.305 右侧字母索引跳转锚点
                if i < shown.count - 1 { MusicSubDivider597(opacity: 0.08) }
            }
        }
        // 935 字母索引显示时列表右让 20，行尾 ⋯ 命中区不被索引条压住
        .padding(.trailing, songSort == .name && q.isEmpty ? 20 : 0)
        // 637 .song-list 平淡底圆角20、无玻璃亮边/描边/影；781 白底浅灰卡 #F6F6F9
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(SourceInk759.card))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// 1.23.305 歌曲页字母索引：只在名称排序时显示（调用处已挡非名称排序），
    /// 汉字按拼音首字母归组；点按滚动定位，VoiceOver 用调节手势逐字母移动
    private func songLetterIndex(_ proxy: ScrollViewProxy) -> some View {
        let first: [String: String] = cachedSongs.first
        let letters: [String] = (65...90).map { String(UnicodeScalar(UInt8($0))) } + ["#"]
        let available: [String] = letters.filter { first[$0] != nil }
        func jump(_ l: String) {
            guard let id = first[l] else { return }
            indexLetter = l
            withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(id, anchor: .top) }
        }
        return VStack(spacing: 0) {
            ForEach(letters, id: \.self) { l in
                Button { jump(l) } label: {
                    Text(l).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(first[l] == nil ? Color.primary.opacity(0.25)
                                         : l == indexLetter ? Color.primary : Color.primary.opacity(0.70))   // 781 白底深字
                        // 点击区放大到 30×16（总高和原来 27×(15+1) 一样，不撑高索引条）
                        .frame(width: 30, height: 16).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(first[l] == nil)
            }
        }
        .padding(.vertical, 6)
        // 637 .az-index 去掉底板玻璃，只留字母（字 10/600 白70%，当前字母白、无歌字母白25%）
        .padding(.trailing, 2)
        // 935 单字母命中只有 16 高：整条可拖动 scrub，按 y 位置连续跳字母，不必逐个点准
        .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { v in
            let i = Int((v.location.y - 6) / 16)
            guard letters.indices.contains(i), first[letters[i]] != nil, letters[i] != indexLetter else { return }
            jump(letters[i])
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("字母索引")
        .accessibilityValue(indexLetter)
        .accessibilityHint("上下调节跳到该字母的第一首歌")
        .accessibilityAdjustableAction { direction in
            guard !available.isEmpty else { return }
            let cur: Int = available.firstIndex(of: indexLetter) ?? 0
            switch direction {
            case .increment: jump(available[min(cur + 1, available.count - 1)])
            case .decrement: jump(available[max(cur - 1, 0)])
            @unknown default: break
            }
        }
    }

    // MARK: 1.23.279 MV 页（参考图 10）：排序胶囊 + 两列相框 16:9（真清玻璃面）

    private func computeMVList() -> [MusicTrack] {
        let all: [MusicTrack] = store.allMVs
        switch mvSort {
        case "按歌手": return all   // allMVs 本就是歌手→歌名
        case "最近添加": return all.sorted { ($0.added ?? .distantPast) > ($1.added ?? .distantPast) }
        // 973 「全部」改按歌名：原与「按歌手」同结果（allMVs 已按歌手排），
        // 删了「其他」假筛选后这对仍是假区分
        default: return all.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    private var mvPage: some View {
        // allMVs 每次访问都全量排序；按 MV 指纹 + 排序方式缓存
        let key = MusicLibKey.mix([MusicLibKey.tracks(store.mvs), mvSort.hashValue])
        let list: [MusicTrack] = mvCache.get(key) { computeMVList() }
        let all: [MusicTrack] = store.mvs
        // 597 按代码包 5_MV：胶囊下距 16 → 两列 16:9 网格（行距 18 列距 12）
        return VStack(alignment: .leading, spacing: 0) {
            if !all.isEmpty {
                // 640 筛选标签 .mv-chips 未选平淡底白10%无亮边（flat637）、选中白底 #111，下距16
                // 973 删「其他」假筛选：原先与「全部」同结果（computeMVList 无此分支），
                // 无真实分类数据不编造过滤口径；剩下三项都是真排序
                MusicSubChips597(items: ["全部", "按歌手", "最近添加"],
                                 selected: mvSort, flat637: true) { mvSort = $0 }
                    .padding(.bottom, 16)
            }
            // 973 MV 格子补长按菜单（同歌曲行 TrackMenu：下一首/队列/收藏/歌单/缓存/前往歌手/标签/删除；
            // MV 适配在 TrackMenu 内隐藏前往专辑与移到有声书）。网格口径与 MusicMVGrid 一致：
            // mvColumns 列数、行距 18、sub597 格子；空态与来源已删提示仍走 MusicMVGrid 原件
            if list.isEmpty {
                MusicMVGrid(list: list, sub597: true)
            } else {
                if let r973 = store.lastResult, r973.contains("文件源已删除") {
                    Text(r973).font(.system(size: 13)).foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 10)
                        .onTapGesture { store.lastResult = nil }
                }
                LazyVGrid(columns: MusicAdaptive889.mvColumns(contentW), alignment: .leading, spacing: 18) {
                    ForEach(list) { mv973 in
                        MusicMVTile(mv: mv973, showArtist: true, sub597: true, queue914: list)   // 长按菜单在格子本体
                    }
                }
            }
        }
    }

    // MARK: 1.23.279 文件夹页（参考图 12）：文件夹卡（第一张白色，真清玻璃面）→ 白色光带 → 本机缓存玻璃卡 + 说明

    private var folderList: some View {
        let folders: [MusicFolder] = MusicStore.allFolders
        // 每张卡原来都全曲库 filter 数一遍（卡数 × 曲数）；计数表只算一次并按曲库指纹缓存
        let countsKey = MusicLibKey.mix([MusicLibKey.tracks(store.tracks), MusicLibKey.tracks(bookStore.tracks)])
        let counts: [UUID: Int] = folderCache.get(countsKey) {
            var c: [UUID: Int] = [:]
            for t in MusicStore.allTracks { c[t.folderId, default: 0] += 1 }
            return c
        }
        // 889 文件夹卡按实际宽增列（每张 ≥220；手机仍 2 列、列距 12 不变）
        let cols: [GridItem] = MusicAdaptive889.columns(contentW, minItem: 220, spacing: 12, phoneCount: 2)
        return VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: cols, spacing: 12) {
                ForEach(Array(folders.enumerated()), id: \.element.id) { i, f in
                    folderCard(f, first: i == 0, count: counts[f.id] ?? 0)
                }
            }
            LinearGradient(colors: [Color.primary.opacity(0), Color.primary.opacity(0.25), Color.primary.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 1.5)
                .shadow(color: Color.primary.opacity(0.15), radius: 6)   // 781 白底淡灰光带
                .padding(.horizontal, 20)
                .accessibilityHidden(true)
            OfflineCacheRow()
            Text("在「文件源」里长按文件夹 ›「添加到音乐库」可以继续添加。重新扫描 115 时每个文件夹间隔约 1 秒。")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func folderCard(_ f: MusicFolder, first: Bool, count n: Int) -> some View {
        let src: String = SourceStore.shared.source(f.sourceId)?.name ?? ""
        let when: String = f.scannedAt.map { "扫描于 " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: f.k == .music ? "folder.fill" : f.k.icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(LinearGradient(colors: [Color.primary, Color.primary.opacity(0.6)], startPoint: .top, endPoint: .bottom))   // 781 白底深图标
                    .frame(width: 50, height: 44)
                    .musicRowStatic(14, on: first)
                Spacer(minLength: 4)
                if selecting {
                    MusicCheck(on: picked.contains(f.id.uuidString)).frame(width: 44, height: 44)
                } else {
                    Button {
                        folderMenuCount554 = n
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { folderMenu554 = f }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.primary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("更多")
                }
            }
            Text(f.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(2)
            Text([src, when].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.5)).lineLimit(2)
            Text("\(MusicLG.count(n)) 首").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.primary.opacity(0.8))
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
        // 文件夹网格可长：真清玻璃面（781 白底首卡淡灰染色 + 淡影，余卡浅灰玻璃）
        .musicRowStatic(22, tint: first ? Color.black.opacity(0.08) : nil, glow: first)
        .contentShape(Rectangle())
        .onTapGesture {
            // 935 文件夹卡整卡可点：多选勾选，非多选打开同 ⋯ 的文件夹菜单（原整卡无动作）
            if selecting { toggle(f.id.uuidString) } else {
                folderMenuCount554 = n
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { folderMenu554 = f }
            }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(selecting ? "选择文件夹 \(f.title)" : "文件夹 \(f.title)，点按打开菜单")
    }
}

/// 音乐各页面的目的地（音乐页和播放页的「前往艺术家 / 专辑」共用）
struct MusicRouteView: View {
    var route: MusicRoute
    var body: some View {
        Group {
        switch route {
        case .album(let id, let ctx): MusicAlbumView(albumId: id, row: ctx?.sourcePage)
        case .artist(let aid, _): MusicArtistView(name: MusicEntity.name(aid))
        case .book(let id, _): MusicBookView(albumId: id)
        case .bookPerson(let n): BookPersonView(name: n)
        case .artistSongs(let aid): MusicArtistSongsView(name: MusicEntity.name(aid))
        case .artistAlbums(let aid): MusicArtistAlbumsView(name: MusicEntity.name(aid))
        case .artistMVs(let aid): MusicArtistMVsView(name: MusicEntity.name(aid))
        case .recentAlbums: MusicRecentAlbumsView()
        case .favorites: MyFavoritesView()       // 1.23.291 我的收藏三分类（歌曲 / 专辑 / 歌手）
        case .favoriteAlbums: FavoriteAlbumsView()
        case .favoriteArtists: FavoriteArtistsView()
        case .chart: MusicChartView()       // 1.23.279 听歌排行 › 查看全部
        case .radioManage: RadioManageView()
        case .radio(let p): RadioPageView(page: p)     // 1.23.276 电台通道推入页
        case .podcast(let id, _): PodcastShowView(id: id)
        case .podcastPage(let p): PodcastPageView(page: p)     // 1.23.277 播客通道「拾音」推入页
        case .series(let id): MusicSeriesView(seriesId: id)
        case .region(let r): MusicRegionView(region: MusicRegion(rawValue: r) ?? .other)
        case .failedTags987: FailedTagsView987()   // 987 失败标签列表
        default: MusicListView(route: route)
        }
        }
        // 1.23.275 iPad：列表 / 网格页很宽时限宽居中（专辑 / 歌手详情自己分两栏，不加）；量内容宽给里面的格子 / 两栏用
        .modifier(MusicReadableMargins(on: route.musicReadableList))
        .musicWidthProbe()
        .modifier(MusicPageMark(light785: route.miniLight785, detail785: !route.miniLight785))   // 785 推入页浅/深决定迷你条字色，深详情让根层白 tab 判定让位
        .scanCapsule933()   // 933 推入页也看得见扫描/刮削/导入进度（932 只在频道主页）
        .modifier(MusicZoomDestination(route: route))      // 1.23.252 专辑封面 → 专辑页 / 歌手头像 → 歌手页 zoom 转场；1.23.268 有声书 / 播客封面 → 详情页
    }
}

extension MusicRoute {
    /// 785 迷你播放条浅底深字判定：音乐白二级页（收藏/最近/缓存/歌单/歌手二级/
    /// 最近专辑/排行/系列/地区/列表页）与播客奶油子页为浅；专辑/歌手详情取色页、
    /// 有声书、播客节目封面页、电台页为深（迷你条保持白字）。
    var miniLight785: Bool {
        switch self {
        case .album, .artist, .book, .bookPerson, .radioManage, .radio, .podcast:
            return false
        default:
            return true
        }
    }

    /// 1.23.275 iPad 很宽时限宽居中的音乐列表 / 网格页（专辑 / 歌手详情自己分两栏；有声书 / 播客 / 电台页不动）
    var musicReadableList: Bool {
        switch self {
        case .favorites, .favoriteTracks, .favoriteAlbums, .favoriteArtists, .recent, .offline, .playlist, .artistSongs, .artistAlbums, .artistMVs, .recentAlbums, .series, .region, .chart, .failedTags987:
            return true
        default:
            return false
        }
    }
}

enum MusicRoute: Hashable {
    /// 专辑页（专辑 id, 转场上下文）。1.23.252 补：原 album / albumZoom 合并；有上下文 = 从那个共享元素 zoom 进来
    case album(String, MusicNavContext? = nil)
    /// 歌手页（artistID = MusicEntity.artistID(名字), 转场上下文）。1.23.252 补：原 artist / artistZoom 合并，不再传名字
    case artist(String, MusicNavContext? = nil)
    case favorites, recent, offline
    /// 1.23.291 我的收藏三分类子页（favorites = 三分类入口）
    case favoriteTracks, favoriteAlbums, favoriteArtists
    case playlist(UUID)
    /// 有声书 / 播客 / 环境音的一本（1.23.268 带转场上下文 = 从那张封面 zoom 进来）
    case book(String, MusicNavContext? = nil)
    /// 1.23.268 有声书作者 / 播音、播客主播：汇集同一人作品（参数是点进来的那串署名）
    case bookPerson(String)
    /// 歌手页 › 查看全部（1.23.252 补：参数是 artistID）
    case artistSongs(String)
    case artistAlbums(String)
    /// 1.23.142 歌手页 › MV › 查看全部
    case artistMVs(String)
    case recentAlbums
    /// 1.23.279 听歌排行整页（主页「听歌排行榜 › 查看全部」）
    case chart
    case radioManage
    /// 1.23.276 电台通道：更多电台 / 整理电台 / 我的收藏 / 电台订阅 / 设置
    case radio(RadioPage)
    /// 1.23.36 在线播客的一个节目（1.23.268 带转场上下文）
    case podcast(UUID, MusicNavContext? = nil)
    /// 1.23.277 播客通道「拾音」：添加播客 / 搜索 / 播客源管理 / 导入记录 / 导入 OPML
    case podcastPage(PodcastPage)
    /// 1.23.53 专辑系列
    case series(String)
    /// 1.23.62 地区分类
    case region(String)
    /// 987 失败标签列表
    case failedTags987
}

struct TrackRow: View {
    var track: MusicTrack
    var showCover = false
    var number: Int? = nil
    var select: MusicSelect? = nil
    var action: () -> Void
    // 935 行本体不观察 player/offline（原每行随播放进度/缓存发布整行重绘）：
    // 正在播放/缓存指示拆成小子视图各自订阅，行其余部分静态。

    var body: some View {
        Button { if let select, select.on { select.toggle() } else { action() } } label: {
            HStack(spacing: 12) {
                if let select, select.on { MusicCheck(on: select.picked) }
                if showCover {
                    MusicCover(cover: track.cover, size: MusicLG.rowCover, corner: 8)
                } else {
                    Text(number.map(String.init) ?? "").font(.system(size: 13)).monospacedDigit().foregroundStyle(.secondary).frame(width: 28)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                        .foregroundStyle(Color.primary)   // 781 白底深字
                    Text(showCover ? "\(track.artist) · \(track.album)" : track.artist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                TrackRowBadges935(track: track)
            }
            .padding(.vertical, 4).frame(minHeight: MusicLG.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lockedMenu935(enabled: select?.on != true) { TrackMenu(tracks: [track], onSelect: select?.begin) }   // 935 多选不挂空菜单
    }
}

/// 935 TrackRow 行尾指示（缓存/正在播放/时长）：只有它订阅 player/offline
private struct TrackRowBadges935: View {
    var track: MusicTrack
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var offline = MusicOffline.shared
    var body: some View {
        HStack(spacing: 12) {
            if offline.downloading.contains(track.id) {
                ProgressView().controlSize(.mini)
            } else if offline.cachedIds.contains(track.id) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if player.current?.id == track.id {
                Image(systemName: player.playing ? "speaker.wave.2.fill" : "speaker.fill").font(.system(size: 12)).foregroundStyle(Color.primary)
            } else if let d = track.duration {
                Text(MusicTime.text(d)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

/// 长按歌曲 / 专辑、各页 ⋯ 共用的菜单。1.23.47 起所有音乐菜单按同一顺序分组（用户 2026-12-07 要求「排列规则一点」）：
/// ① 播放　② 收藏 · 歌单 · 缓存　③ 前往（播放页）　④ 信息：编辑标签 / 刮削 / 封面　⑤ 整理：多选 / 移到有声书　⑥ 删除（红色，永远最后）
struct TrackMenu: View {
    var tracks: [MusicTrack]
    /// 有就显示「多选」
    var onSelect: (() -> Void)? = nil
    /// 整张专辑的菜单：播放 / 随机播放、专辑级的编辑和封面
    var album: MusicAlbum? = nil
    /// 播放页：前往艺术家 / 专辑、在线搜索歌词
    var onGoto: ((MusicRoute) -> Void)? = nil
    var onLyrics: (() -> Void)? = nil
    /// 有声书单集用自己的「编辑标签」
    var onEdit: (() -> Void)? = nil
    @ObservedObject private var user = MusicUserData.shared
    // 935 删未用 regions 观察（菜单内从未读，地区发布白白重建长按菜单）
    @ObservedObject private var offline = MusicOffline.shared
    /// 1.23.550 前往歌手推入所在导航栈
    @Environment(\.musicStackID) private var stack550
    /// 785 长按所在页是否白页：编辑/刮削弹窗据此翻白底/海军蓝（宿主在根部，环境传不进）
    @Environment(\.isWhitePage758) private var white785

    private var isRadio: Bool { tracks.contains(where: RadioStore.isRadio) }
    private var single: MusicTrack? { tracks.count == 1 ? tracks.first : nil }

    var body: some View {
        // ① 播放
        Section {
            if album != nil || (tracks.count > 1) {
                Button { MusicPlayer.shared.play(tracks) } label: { Label("播放", systemImage: "play.fill") }
                Button { MusicPlayer.shared.play(tracks, shuffled: true) } label: { Label("随机播放", systemImage: "shuffle") }
            }
            if let t = single {
                Button { MusicPlayer.shared.playNext(t) } label: { Label("下一首播放", systemImage: "text.insert") }
                // 1.23.550 单曲菜单补加入播放队列（与行尾 ⋯ 锚定菜单一致）
                Button { MusicPlayer.shared.addToQueue([t]) } label: { Label("加入播放队列", systemImage: "text.append") }
            }
        }
        // ② 收藏 · 歌单 · 缓存
        Section {
            if let t = single {
                Button { FavoriteManager.shared.toggleTrack(t.id) } label: {
                    FavoriteManager.shared.isTrackFavorite(t.id) ? Label("取消收藏", systemImage: "heart.slash") : Label("收藏", systemImage: "heart")
                }
            }
            LockedMenu {
                Button { user.newPlaylist("新歌单 \(user.playlists.count + 1)", tracks: tracks.map(\.id)) } label: { Label("新建歌单并加入", systemImage: "plus") }
                ForEach(user.playlists) { p in
                    Button(p.name) { user.add(tracks.map(\.id), to: p.id) }
                }
            } label: { Label("加入歌单", systemImage: "text.badge.plus") }
            if !tracks.isEmpty, !tracks.allSatisfy({ offline.isCached($0) }) {
                Button { offline.download(tracks) } label: { Label(tracks.count == 1 ? "缓存到本机" : "全部缓存到本机", systemImage: "arrow.down.circle") }
            }
        }
        // ③ 前往（播放页 onGoto / 行长按推入所在栈，1.23.550 补前往歌手）
        if let t0 = single, onGoto != nil || onLyrics != nil
            || (!isRadio && stack550 != nil && !t0.albumArtistName.isEmpty
                && MusicStore.shared.kind(of: t0) == .music) {
            // 1.23.64：播放队列里的是旧副本，专辑分组可能已重算；用曲库里最新的这首定位专辑 / 艺术家
            let t = MusicStore.track(t0.id) ?? t0
            Section {
                if let onGoto {
                    if MusicStore.shared.kind(of: t) == .music {
                        if !t.albumArtistName.isEmpty {
                            Button { onGoto(.artist(MusicEntity.artistID(t.albumArtistName))) } label: { Label("前往艺术家", systemImage: "music.mic") }
                        }
                        // 973 MV 无专辑页，前往专辑落空白页，隐藏（前往艺术家保留）
                        if !t.isMV914 {
                            Button { onGoto(.album(t.albumKey)) } label: { Label("前往专辑", systemImage: "square.stack") }
                        }
                    } else {
                        Button { onGoto(.book(t.albumKey)) } label: { Label("前往专辑", systemImage: "square.stack") }
                    }
                }
                if onGoto == nil, let stack550, !isRadio, !t.albumArtistName.isEmpty,
                   MusicStore.shared.kind(of: t) == .music {
                    Button {
                        NotificationCenter.default.post(name: .musicOpenRoute, object: nil,
                                                        userInfo: ["stack": stack550,
                                                                   "route": MusicRoute.artist(MusicEntity.artistID(t.albumArtistName))])
                    } label: { Label("前往歌手", systemImage: "person") }
                }
                if let onLyrics { Button(action: onLyrics) { Label("在线搜索歌词", systemImage: "text.magnifyingglass") } }
            }
        }
        // ④ 信息：编辑标签 / 刮削 / 封面
        if !isRadio {
            Section {
                if let album {
                    Button { MusicEditCenter.shared.show(.album(album), white785: white785) } label: { Label("编辑专辑标签", systemImage: "pencil") }
                    // 1.23.62 地区分类：手动改这张专辑
                    if let f = album.tracks.first, MusicStore.shared.kind(of: f) == .music {
                        RegionPickMenu(current: MusicRegions.shared.manualTag(album: album.id)) { MusicRegions.shared.setAlbum(album.id, $0) }
                    }
                    if MusicScrapeJob.shared.albumId == album.id {
                        Button(role: .destructive) { MusicScrapeJob.shared.cancel() } label: { Label("停止刮削", systemImage: "stop.circle") }
                    } else if MusicScrapeJob.shared.albumId != nil {
                        // 933 别专刮削中点按明说，不灰钮无解释
                        Button { MusicToast851.shared.show("「\(MusicScrapeJob.shared.albumTitle933)」正在刮削，完成后才能刮另一张", seconds: 3.5) } label: { Label("刮削元数据（整张专辑）", systemImage: "wand.and.stars") }
                    } else {
                        Button { MusicEditCenter.shared.show(.scrapeAlbum(album), white785: white785) } label: { Label("刮削元数据（整张专辑）", systemImage: "wand.and.stars") }
                    }
                    // 1.23.209（用户要求）：专辑 ⋯ 里也能单独手动刮削某一首
                    if album.tracks.count == 1, let t = album.tracks.first {
                        Button { MusicEditCenter.shared.show(.scrape(t), white785: white785) } label: { Label("刮削元数据（手动选）", systemImage: "magnifyingglass") }
                    } else if !album.tracks.isEmpty {
                        Menu {
                            ForEach(album.tracks, id: \.id) { t in
                                Button(t.title.isEmpty ? "未知歌曲" : t.title) { MusicEditCenter.shared.show(.scrape(t), white785: white785) }
                            }
                        } label: { Label("刮削单曲元数据（手动选）", systemImage: "magnifyingglass") }
                    }
                    Button { MusicEditCenter.shared.pickCover(album.id) } label: { Label("更换封面（相册）", systemImage: "photo") }
                    Button { MusicEditCenter.shared.show(.onlineCover(album), white785: white785) } label: { Label("在线找封面", systemImage: "photo.on.rectangle") }
                } else if let t = single {
                    // 1.23.550 单曲编辑/刮削/重新读取收进「标签与元数据 ›」
                    Menu {
                        if let onEdit {
                            Button(action: onEdit) { Label("编辑标签", systemImage: "pencil") }
                        } else {
                            Button { MusicEditCenter.shared.show(.track(t), white785: white785) } label: { Label("编辑标签", systemImage: "pencil") }
                            Button { MusicEditCenter.shared.show(.scrape(t), white785: white785) } label: { Label("刮削元数据", systemImage: "wand.and.stars") }
                        }
                        Button {
                            readTagsToast933([t], title: "「\(t.title)」")
                        } label: { Label("重新读取标签", systemImage: "tag") }
                    } label: { Label("标签与元数据", systemImage: "tag") }
                }
                // 1.23.59（用户要求）：专辑内页 ⋯ / 单曲长按也能重新读取标签（只读这些文件，115 不批量读）
                // 1.23.550 单曲的重新读取已收进上面二级，这里只剩专辑/多曲
                if !tracks.isEmpty, single == nil {
                    Button {
                        let title = album.map { "「\($0.title)」" } ?? (single.map { "「\($0.title)」" } ?? "这 \(tracks.count) 首")
                        let list = tracks
                        readTagsToast933(list, title: title)
                    } label: { Label("重新读取标签", systemImage: "tag") }
                }
            }
        }
        // ⑤ 整理
        Section {
            // 1.23.550 单首菜单去掉多选删除（多选只走页面选择模式），整张/多曲保留
            if let onSelect, tracks.count > 1 {
                Button(action: onSelect) { Label("多选删除源文件…", systemImage: "checkmark.circle") }
            }
            // 整张专辑换到有声书 / 音乐（单曲长按也是整张一起移）
            // 973 MV 不能移到有声书（albumKey 是整组 MV 假专辑，一移全组错位），隐藏
            if let t = tracks.first, !isRadio, !t.isMV914, Set(tracks.map(\.albumKey)).count == 1 {
                KindMarkButton(track: t)
            }
        }
        // ⑥ 删除（永远最后）
        Section {
            if !tracks.isEmpty, tracks.allSatisfy({ offline.isCached($0) }) {
                Button(role: .destructive) { tracks.forEach { offline.remove($0) } } label: { Label("删除本机缓存", systemImage: "arrow.down.circle.dotted") }
            }
            if !tracks.isEmpty, !isRadio {
                Button(role: .destructive) { MusicDelayedRun935.schedule(host: "trackMenu", kind: .present) { MusicDeleteCenter.shared.request(tracks) } } label: {
                    Label(tracks.count == 1 ? "删除源文件…" : "删除这 \(tracks.count) 首歌曲（源文件）…", systemImage: "trash")
                }
            }
        }
    }
}

struct OfflineCacheRow: View {
    @ObservedObject private var offline = MusicOffline.shared
    @State private var confirm = false

    var body: some View {
        HStack {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
            VStack(alignment: .leading) {
                Text("本机缓存").font(.system(size: 15, weight: .medium))
                Text("\(offline.musicCachedIds.count) 首 · " + ByteCountFormatter.string(fromByteCount: offline.totalBytes, countStyle: .file)
                     + (offline.downloading.isEmpty ? "" : " · 正在缓存 \(offline.downloading.count) 首"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                if let e = offline.lastError { Text(e).font(.system(size: 12)).foregroundStyle(.red).lineLimit(2) }
            }
            Spacer()
            Button("清空") { confirm = true }.disabled(offline.musicCachedIds.isEmpty)
        }
        .padding(12)
        .musicGlass(16)       // 1.23.275 液态玻璃
        .confirmationDialog("删除全部缓存的歌曲？", isPresented: $confirm, titleVisibility: .visible) {
            Button("全部删除", role: .destructive) { offline.removeAll() }
        }
    }
}

/// 641 歌单页按 HTML：顶栏右上「＋ 新建」胶囊（toolbar）+ 标题居中歌单+数量（635）；
/// 列表 .pl-list 平淡底白8% 圆角20、行高64、封面48 圆角10 占位白12% 音符、
/// 分割线左78、箭头白40%；空态 .pl-empty 平淡底；同步说明 12 白40% 居中；
/// 新建走 623 fit 底部弹窗（取消/新建歌单/创建禁用态、输入高48 圆角14 白8%）。
struct MusicPlaylistsSection: View {
    /// 顶栏右上「＋ 新建」开这个 fit 底部弹窗
    @Binding var naming: Bool
    @ObservedObject private var user = MusicUserData.shared
    // 935 删未用 regions 观察（菜单内从未读，地区发布白白重建长按菜单）
    @ObservedObject private var fav = FavoriteManager.shared
    @ObservedObject private var offline = MusicOffline.shared
    @State private var name = ""
    @FocusState private var nameFocused641: Bool

    init(naming: Binding<Bool> = .constant(false)) {
        _naming = naming
    }

    var body: some View {
        // 641 三入口与歌单列表同 .pl-list 平淡底（白8% 圆角20 上下内边距2，
        // 无玻璃无描边无影）；行 .pl-row 高64 内边距8/14 间距12、封面48
        // 圆角10 占位白12%、名15/600、副题12白55%上距2、箭头白40%；
        // 分割线左78（14+48+12+4）右14 白8%。心形白、时钟橙/缓存绿保留。
        VStack(alignment: .leading, spacing: 0) {
            LazyVStack(alignment: .leading, spacing: 0) {
                row(.favorites, "我的收藏", "heart.fill", Color.primary, "\(MusicLG.count(fav.totalCount)) 项")   // 781 白底深图标
                MusicSubDivider597(leading: 78, trailing: 14, opacity: 0.08)
                row(.recent, "最近播放", "clock", Color(red: 1, green: 162 / 255, blue: 74 / 255),
                    "\(MusicLG.count(user.recent.count)) 首")
                MusicSubDivider597(leading: 78, trailing: 14, opacity: 0.08)
                row(.offline, "已缓存到本机", "arrow.down",
                    Color(red: 76 / 255, green: 211 / 255, blue: 138 / 255),
                    "\(MusicLG.count(offline.musicCachedIds.count)) 首")
            }
            .flatList641()
            Text("我的歌单").musicSubSection597()
                .padding(.top, 26).padding(.bottom, 12)
            if user.playlists.isEmpty {
                emptyState
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(user.playlists.enumerated()), id: \.element.id) { i, pl in
                        row(.playlist(pl.id), pl.name, "music.note",
                            Color.primary.opacity(0.8), "\(MusicLG.count(pl.tracks.count)) 首")
                        if i < user.playlists.count - 1 {
                            MusicSubDivider597(leading: 78, trailing: 14, opacity: 0.08)
                        }
                    }
                }
                .flatList641()
            }
            Text("歌单跟着「多设备同步」同步；Emby / Jellyfin 的歌只存在本机。")
                .font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.45))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
        }
        .onChange(of: naming) { _, v in if v { name = "" } }
        // 641 新建歌单底部弹窗（623 fit 机制，底 #1f1f22、系统抓手/下滑关闭、
        // 键盘上移系统 sheet 自带）；原 alert 输入功能不变
        .bookSheetGlass787(isPresented: $naming, size: .fit) {   // 787 玻璃底圆角38白字
            newSheet641
                .environment(\.colorScheme, .dark)
                .environment(\.isWhitePage758, false)
                .environment(\.isSheetGlass787, true)
                .preferredColorScheme(.dark)
                .dynamicTypeSize(.large)   // 字号锁定
        }
    }

    /// .sheet 头行（取消/新建歌单/创建 三列高44）+ 输入（高48 圆角14 白8%）
    private var newSheet641: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button("取消") { naming = false }
                    .font(.system(size: 16)).foregroundStyle(Color.white.opacity(0.5))
                    .frame(width: 64, alignment: .leading)
                Text("新建歌单").font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.white).frame(maxWidth: .infinity)
                Button("创建") {
                    guard !name.trimmed.isEmpty else { return }
                    user.newPlaylist(name)
                    naming = false
                }
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(name.trimmed.isEmpty ? Color.white.opacity(0.3) : Color.white)
                .disabled(name.trimmed.isEmpty)
                .frame(width: 64, alignment: .trailing)
            }
            .frame(height: 44)
            TextField("", text: $name,
                      prompt: Text("歌单名").foregroundStyle(Color.white.opacity(0.5))).tint(.textSelection833)
                .font(.system(size: 16)).foregroundStyle(Color.white)
                .padding(.horizontal, 14).frame(height: 48)
                .sheetGroupGlass()   // 787 白7.5%圆角22无描边
                .focused($nameFocused641)
                .submitLabel(.done)
                .onSubmit {
                    guard !name.trimmed.isEmpty else { return }
                    user.newPlaylist(name)
                    naming = false
                }
                .onChange(of: name) { _, v in
                    if v.count > 40 { name = String(v.prefix(40)) }   // maxlength 40
                }
                .padding(.top, 10)
        }
        .padding(.bottom, 16)
        .task {
            try? await Task.sleep(nanoseconds: 350_000_000)   // 等 sheet 滑入再弹键盘
            nameFocused641 = true
        }
    }

    /// .pl-empty：平淡底白8% 圆角20、内边距28/20、图标26、题16/700、说明12白55%
    private var emptyState: some View {
        VStack(spacing: 0) {
            Image(systemName: "music.note")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.7))
            Text("还没有歌单").font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color.primary).padding(.top, 6)
            Text("点右上角「新建」，或长按歌曲、专辑选「加入歌单」")
                .font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.55))
                .multilineTextAlignment(.center).padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28).padding(.horizontal, 20)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(SourceInk759.card))   // 781 白底浅灰卡
    }

    /// .pl-row：高64 内边距8/14 间距12；封面 .pl-cover 48 圆角10
    /// 占位白12% 音符20 白80%（入口图标色保留）；名15/600、副题12白55%
    /// 上距2、箭头 › 白40%
    private func row(_ r: MusicRoute, _ title: String, _ icon: String, _ color: Color, _ sub: String) -> some View {
        NavigationLink(value: r) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                    .foregroundStyle(color).frame(width: 48, height: 48)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.06)))   // 781 图标底淡灰（橙/绿入口图标色保留）
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.primary).lineLimit(1).truncationMode(.tail)
                    Text(sub).font(.system(size: 12))
                        .foregroundStyle(Color.primary.opacity(0.55))
                        .monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.4))
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// 641 歌单 .pl-list：平淡底、圆角20、上下内边距2，无玻璃无描边无影；781 白底浅灰卡 #F6F6F9
    func flatList641() -> some View {
        modifier(FlatList641Mod781())
    }
}

/// 收藏 / 最近播放 / 已缓存 / 某个歌单
struct MusicListView: View {
    var route: MusicRoute
    @ObservedObject private var user = MusicUserData.shared
    // 935 删未用 regions 观察（菜单内从未读，地区发布白白重建长按菜单）
    @ObservedObject private var offline = MusicOffline.shared
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var bookStore = MusicStore.books
    @ObservedObject private var player = MusicPlayer.shared
    @State private var listCache = MusicDerivedCache<[MusicTrack]>()
    @State private var favSortRecent = true   // 1.23.305 我喜欢的排序胶囊：最近添加 / 名称
    @State private var recentRange597 = "今天"   // 597 最近播放 今天/本周/更早筛选
    @State private var renaming = false
    @State private var name = ""
    @State private var confirmDelete = false
    // 1.23.554 右上 ⋯ 改底部弹窗（552 漏网补齐）
    @State private var showMenu554 = false
    @State private var confirmClear554 = false
    @EnvironmentObject private var artworkEngine554: CinematicArtworkBackgroundEngine
    @Environment(\.dismiss) private var dismiss

    private var playlist: MusicPlaylist? {
        if case .playlist(let id) = route { return user.playlists.first { $0.id == id } }
        return nil
    }
    private var title: String {
        switch route {
        case .favorites: return "我的收藏"
        case .favoriteTracks: return "我喜欢的"   // 1.23.305 参考图标题
        case .recent: return "最近播放"
        case .offline: return "已缓存到本机"
        default: return playlist?.name ?? "歌单"
        }
    }
    /// resolve 原来每次 body 都全曲库建字典；按 id 列表 + 两库指纹缓存，重复 id 去重
    private var tracks: [MusicTrack] {
        let ids: [String]
        switch route {
        case .favorites, .favoriteTracks: ids = user.favorites
        case .recent: ids = user.recent
        case .offline: ids = []
        default: ids = playlist?.tracks ?? []
        }
        let key = MusicLibKey.mix([MusicLibKey.ids(ids), MusicLibKey.tracks(store.tracks),
                                   MusicLibKey.tracks(bookStore.tracks),
                                   // 914 MV 指纹：MV 后加载/新扫到时收藏/歌单/最近列表要刷新
                                   MusicLibKey.tracks(store.mvs), MusicLibKey.tracks(bookStore.mvs),
                                   route == .offline ? MusicLibKey.ids(Array(offline.cachedIds).sorted()) : 0,
                                   favSortRecent ? 1 : 0])
        return listCache.get(key) {
            let raw: [MusicTrack] = route == .offline
                // 973 已缓存页含 MV（原只列音频，缓存的 MV 看不见也删不掉占空间）
                ? MusicLibKey.dedup((store.tracks + store.mvs).filter { offline.cachedIds.contains($0.id) })
                : MusicLibKey.resolve(ids)
            return (route == .favorites || route == .favoriteTracks) && !favSortRecent
                ? raw.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } : raw
        }
    }

    var body: some View {
        let list: [MusicTrack] = tracks
        let del: ((IndexSet) -> Void)? = deletable ? { delete($0, list) } : nil
        let pid = playlist?.id
        // 649 最近播放顶栏副标题跟当前标签（今天/本周/更早）变：N 首 · 时长
        let recentShown649 = route == .recent ? recentFiltered597(list) : []
        let recentMeta649: String = {
            let secs = recentShown649.compactMap(\.duration).reduce(0, +)
            return ["\(MusicLG.count(recentShown649.count)) 首", MusicLG.total(secs)]
                .compactMap { $0 }.joined(separator: " · ")
        }()
        let mov: ((IndexSet, Int) -> Void)? = (pid != nil && list.count == (playlist?.tracks.count ?? -1)) ? { from, to in
            if let pid { user.move(from: from, to: to, in: pid) }
        } : nil
        // 597 最近播放按代码包 7_最近播放单独走 ScrollView（本页原不可左滑删除，
        // 无功能损失）；收藏/缓存/歌单详情不在七页内，保持 1.23.279 List 原样：
        // 大玻璃图块 + 标题 + 「N 首 · 时长」→ 播放 / 随机 → 行卡，左滑删除、编辑排序照旧
        Group {
        if route == .recent {
            recentBody597(list, shown: recentShown649)   // 935 与顶栏共用一次过滤，不再扫第二遍 playLog
        } else {
        List { Group {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    listHeader(list)
                    if route == .favorites || route == .favoriteTracks {
                        LockedMenu {
                            Button { favSortRecent = true } label: { Label("最近添加", systemImage: favSortRecent ? "checkmark" : "clock") }
                            Button { favSortRecent = false } label: { Label("名称", systemImage: favSortRecent ? "textformat" : "checkmark") }
                        } label: {
                            HStack(spacing: 4) {
                                Text(favSortRecent ? "最近添加" : "名称").font(.system(size: 13, weight: .semibold))
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .bold))
                            }
                            .foregroundStyle(Color.primary)   // 781 白底深字
                            .padding(.horizontal, 11).frame(height: 27)
                            .background {   // 631 我喜欢的 .btn-sort 实心淡底无描边无玻璃（781 浅灰卡色）
                                if route == .favoriteTracks {
                                    Capsule().fill(SourceInk759.card)
                                } else {
                                    Color.clear.musicGlassCapsule()
                                }
                            }
                            .frame(height: 44).contentShape(Rectangle())   // 935 命中补满 44（视觉胶囊 27 不变）
                        }
                        .buttonStyle(.plain)
                    }
                }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
            }
            Section {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                    if route == .favoriteTracks {
                        // 631 我喜欢的 .liked-list：一首一胶囊改整块列表白8%圆角20（首尾行圆角、中间直角拼整块），
                        // 行高56 内边距6/14、分割线左72右14白8%、粉心仅本页；左滑删除/长按菜单保留
                        MusicSubTrackRow597(track: t, subtitle: t.artist, trailing: .heart,
                                            artist628: true, pinkHeart630: true) {
                            player.play(list, start: i)
                        }
                        .background {
                            UnevenRoundedRectangle(topLeadingRadius: i == 0 ? 20 : 0,
                                                   bottomLeadingRadius: i == list.count - 1 ? 20 : 0,
                                                   bottomTrailingRadius: i == list.count - 1 ? 20 : 0,
                                                   topTrailingRadius: i == 0 ? 20 : 0,
                                                   style: .continuous)
                                .fill(SourceInk759.card)   // 781 我喜欢的整块浅灰卡（粉心不变）
                        }
                        .overlay(alignment: .top) {
                            if i > 0 {
                                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                                    .padding(.leading, 72).padding(.trailing, 14)
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    } else {
                        MusicLGTrackCard(track: t, heart: route == .favorites) { player.play(list, start: i) }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    }
                }
                .onDelete(perform: del)
                .onMove(perform: mov)
            } footer: {
                if let p = playlist, p.tracks.count > list.count {
                    Text("有 \(p.tracks.count - list.count) 首在这台设备没添加的文件源里。")
                }
            }
        }.glassRows() }
        }
        }.musicWhite781()   // 781 收藏/最近/缓存/歌单详情白底深字（原统一封面底退役）
        .whiteTopBar922()   // 922 顶部白衬底，滚动行不压标题/状态栏
        .toolbarColorScheme(.light, for: .navigationBar)
        .overlay {
            // 781 overlay 在 musicWhite781 之后挂、吃不到它的标记（从搜索/前往页推入时祖先亦无标记），
            // 显式补 true 使歌单/收藏/最近/缓存详情菜单白底深字（头心走 MusicLGHeart 浅色深灰）
            if showMenu554 {
                listMenuSheet554(list)
                    .environment(\.isWhitePage758, true)
            }
        }
        .listStyle(.plain)
        .listSectionSpacing(0)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
        .toolbar {
            if route == .recent {
                // 649 标题移到顶栏中间，左上大标题删；右上三点保留
                ToolbarItem(placement: .principal) {
                    MusicNavTitle635(title: "最近播放", sub: recentMeta649)
                        .environment(\.isWhitePage758, true)   // 781 顶栏标题深字
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu554.toggle() }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("更多")
            }
            if playlist != nil { ToolbarItem(placement: .topBarTrailing) { ZhEditButton() } }
        }
        .alert("重命名歌单", isPresented: $renaming) {
            TextField("歌单名", text: $name).tint(.textSelection833)
            Button("取消", role: .cancel) {}
            Button("保存") { if let p = playlist { user.rename(p.id, name) } }
        }
        .confirmationDialog("删除这个歌单？歌曲文件不受影响。", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { if let p = playlist { user.deletePlaylist(p.id); dismiss() } }
        }
        .confirmationDialog("清空最近播放？播放次数不受影响。", isPresented: $confirmClear554, titleVisibility: .visible) {
            Button("清空", role: .destructive) { user.clearRecent() }
        }
        .onChange(of: playlist?.id) { _, id in
            // 935 歌单实体消失（别处删除/同步）菜单与确认一并清，不留残菜单操作已删歌单
            if case .playlist = route, id == nil {
                showMenu554 = false; renaming = false; confirmDelete = false
            }
        }
    }

    // MARK: 597 最近播放（代码包 7_最近播放），649 按 HTML 改平淡底
    // 顶栏中间标题 + 跟标签变的「N 首 · 时长」→ 随机白/播放全部实心白16%
    // 高 44 下距 14 → 今天/本周/更早未选白10%无亮边下距 16 → 列表平淡底
    // 白8%圆角20、分割线白8%（封面 44、歌名 15、歌手 12、时长 12、三点）。
    // 筛选按本机 playLog 每首最近一次播放时间真实分档且互不重叠：今天 =
    // 今日 0 点后，本周 = 本周一至今天 0 点（不含今天），更早 = 其余
    // （含多设备同步过来、本机无播放记录的）。播放按钮播当前筛选列表。
    // 右上三点底部弹窗（清空最近播放等）走既有 listMenuSheet554，不变。
    private func recentFiltered597(_ list: [MusicTrack]) -> [MusicTrack] {
        var last: [String: Date] = [:]
        for m in user.playLog { if (last[m.id] ?? .distantPast) < m.at { last[m.id] = m.at } }
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        // 649 本周一 0 点（不随系统周历首日变）；分组互不重叠：
        // 今天 = 今日 0 点后，本周 = 本周一至今天 0 点（不含今天），更早 = 本周一前
        let mondayOffset649 = (cal.component(.weekday, from: todayStart) + 5) % 7
        let weekStart = cal.date(byAdding: .day, value: -mondayOffset649, to: todayStart) ?? todayStart
        return list.filter { t in
            let at = last[t.id] ?? .distantPast
            switch recentRange597 {
            case "今天": return at >= todayStart
            case "本周": return at >= weekStart && at < todayStart
            default: return at < weekStart
            }
        }
    }

    private func recentBody597(_ list: [MusicTrack], shown: [MusicTrack]) -> some View {
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // 649 左上大标题删（标题在顶栏中间）；播放全部实心白16%，随机白不变
                MusicSubPlayPair597(disabled: shown.isEmpty, solidPlay630: true,
                                    onPlay: { player.play(shown) },
                                    onShuffle: { player.play(shown, shuffled: true) })
                    .padding(.bottom, 14)
                MusicSubChips597(items: ["今天", "本周", "更早"],
                                 selected: recentRange597, flat637: true) { recentRange597 = $0 }
                    .padding(.bottom, 16)
                if shown.isEmpty {
                    Text(list.isEmpty ? "还没有播放记录" : "\(recentRange597)还没有播放记录")
                        .font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.55))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, t in
                            MusicSubTrackRow597(track: t, subtitle: t.artist,
                                                trailing: .durationMenu,
                                                playingTitle649: true) {
                                player.play(shown, start: i)
                            }
                            if i < shown.count - 1 { MusicSubDivider597(opacity: 0.08) }
                        }
                    }
                    .flatList641()   // 649 .recent-list 平淡底白8%圆角20无玻璃
                }
            }
            .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 120)
        }
    }

    // MARK: 1.23.554 歌单详情/收藏/最近/缓存页 ⋯ 底部弹窗（552 漏网补齐）
    // 头图标 + 标题 + 真实「N 首 · 时长」；全部缓存/重命名一组，
    // 清空最近播放/删除歌单红字单独垫底、走二次确认（删除歌单原确认保留）。
    private func listMenuSheet554(_ list: [MusicTrack]) -> some View {
        let secs: Double = list.compactMap(\.duration).reduce(0, +)
        let meta: String = ["\(MusicLG.count(list.count)) 首", MusicLG.total(secs)]
            .compactMap { $0 }.joined(separator: " · ")
        let canCache = !list.isEmpty && route != .offline
        let hasRed = route == .recent || playlist != nil
        return MusicSheet552(tint: artworkEngine554.current?.primary
                               ?? Color(red: 84 / 255, green: 104 / 255, blue: 128 / 255),
                             glass787: true, onClose: { closeMenu554() }) {
            MusicSheetHead552(title: title, subtitle: meta) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.06))   // 781 白菜单头图标底淡灰
                    if route == .favorites || route == .favoriteTracks {
                        MusicLGHeart(size: 22)
                    } else {
                        Image(systemName: icon).font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Color.primary)
                    }
                }
                .frame(width: 50, height: 50)
            }
            if canCache || playlist != nil {
                MusicSheetGroup552(last: !hasRed) {
                    if canCache {
                        MusicSheetRow552(title: "全部缓存到本机", icon: "arrow.down.circle",
                                         subtitle: "共 \(list.count) 首，下载后可离线播放") {
                            runMenu554 { offline.download(list) }
                        }
                    }
                    if canCache && playlist != nil { MusicSheetSep552() }
                    if let p = playlist {
                        MusicSheetRow552(title: "重命名", icon: "pencil") {
                            runMenu554(.present) { name = p.name; renaming = true }
                        }
                    }
                }
            }
            if hasRed {
                MusicSheetGroup552(last: true) {
                    if route == .recent {
                        MusicSheetRow552(title: "清空最近播放", icon: "trash", red: true) {
                            runMenu554(.present) { confirmClear554 = true }
                        }
                    }
                    if playlist != nil {
                        MusicSheetRow552(title: "删除歌单", icon: "trash", red: true) {
                            runMenu554(.present) { confirmDelete = true }
                        }
                    }
                }
                if playlist != nil {
                    MusicSheetNote552(text: "删除歌单不会删除歌曲文件，删除前会再次确认")
                }
            }
            if !canCache && !hasRed {
                MusicSheetNote552(text: "暂无可操作项")
            }
        }
    }

    private func closeMenu554() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu554 = false }
    }

    /// 关弹窗后再执行（重命名输入框/删除确认不被弹窗动画盖住）
    private func runMenu554(_ kind941: MusicDelayedRun935.Kind941 = .data, _ action: @escaping () -> Void) {
        closeMenu554()
        MusicDelayedRun935.schedule(host: "listMenu554", kind: kind941) { action() }   // 623 等系统 sheet 收完再推页/弹呈现；935 只认最新一次
    }

    private var icon: String {
        switch route {
        case .favorites, .favoriteTracks: return "heart.fill"
        case .recent: return "clock.fill"
        case .offline: return "arrow.down.circle.fill"
        default: return "music.note.list"
        }
    }

    /// 参考图 06 顶部：白色玻璃大方块（心 / 时钟 / 下载 / 歌单图标）+ 标题 + 「175 首 · 11 小时」+ 播放 / 随机
    private func listHeader(_ list: [MusicTrack]) -> some View {
        let w: CGFloat = Device.windowSize.width
        let side: CGFloat = min(164, max(124, w * 0.41))   // 1.23.305 大玻璃心卡约屏宽 46%（393 宽约 181）
        let secs: Double = list.compactMap(\.duration).reduce(0, +)
        let meta: String = ["\(MusicLG.count(list.count)) 首", MusicLG.total(secs)].compactMap { $0 }.joined(separator: " · ")
        return VStack(spacing: 10) {
            Group {
                if route == .favorites {
                    MusicLGHeart(size: side * 0.42)
                } else {
                    Image(systemName: icon).font(.system(size: side * 0.32, weight: .semibold)).foregroundStyle(Color.primary)   // 781 白底深图标
                }
            }
            .frame(width: side, height: side)
            .background {
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: side * 0.17, style: .continuous),
                                  tint: Color.black.opacity(0.05), clear: true, glow: true)   // 781 大图块淡灰玻璃
            }
            .padding(.top, 4)
            Text(title).font(.system(size: 21, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6).padding(.top, 4)
            Text(meta).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.5)).monospacedDigit()
            MusicLGPlayPair(disabled: list.isEmpty, solidPlay631: route == .favoriteTracks, onPlay: { player.play(list) }, onShuffle: { player.play(list, shuffled: true) })
                .frame(maxWidth: 268)   // 1.23.305 两颗胶囊合计约屏宽 76%
                .padding(.horizontal, 16)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
    }

    private var deletable: Bool {
        switch route {
        case .favorites, .favoriteTracks, .offline: return true
        case .playlist: return true
        default: return false
        }
    }

    private func delete(_ offsets: IndexSet, _ list: [MusicTrack]) {
        let picked = offsets.map { list[$0] }
        switch route {
        case .favorites, .favoriteTracks: FavoriteManager.shared.removeTracks(picked.map(\.id))
        case .offline: picked.forEach { offline.remove($0) }
        case .playlist(let id):
            guard let p = user.playlists.first(where: { $0.id == id }) else { return }
            let idx = IndexSet(picked.compactMap { t in p.tracks.firstIndex(of: t.id) })
            user.remove(at: idx, from: id)
        default: break
        }
    }
}

enum MusicTime {
    static func text(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "0:00" }
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

struct MiniPlayerBar: View {
    /// 放在系统标签栏附件里：背景由系统画
    var embedded = false
    /// 1.23.65：标签栏收起时附件和「视频」「搜索」两个浮钮挤在一行：只留封面、歌名、播放/暂停
    var compact = false
    /// 785 当前页浅底（白页/奶油页）：字/图标/进度线翻深色，免白字压浅玻璃；深页原白字
    var light785 = false
    var open: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    /// 1.23.252 第四阶段：展开进度在这里（这里只读 presented，不读逐帧进度）
    private let ex = MusicExpand.shared
    /// 拖动方向：0 未定，1 横向（切歌），2 竖向（拖着展开；1.23.267 有声书 / 播客也一样，不再松手打开 sheet）
    @State private var axis = 0
    /// 展开进度头 12% 的 smoothstep（与覆盖层背景淡入同段）
    private static func fade(_ p: CGFloat) -> Double {
        let t = Double(min(max(p / 0.12, 0), 1))
        return t * t * (3 - 2 * t)
    }

    var body: some View {
        if let t = player.current {
            HStack(spacing: compact ? 8 : 12) {
                // 换歌时小封面交叉淡入；位置报给展开覆盖层（共享元素起点）
                // 1.23.268 有声书 / 播客：按「哪本书 / 哪个节目 + 封面」淡入，换书 / 换节目淡入，换章 / 换集同封面不闪
                let book = MusicExpand.isBook(t)
                let cover = book ? (ex.cover(for: t) ?? MusicStore.shared.album(t.albumKey)?.cover) : t.cover
                let key = book ? t.albumKey + "|" + (cover ?? "") : t.id
                ZStack {
                    MusicCover(cover: cover, size: compact ? 26 : embedded ? 32 : 44, corner: compact ? 5 : 6)
                        .id(key)
                        .transition(.opacity)
                }
                .animation(.easeInOut(duration: 0.42), value: key)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ex.reportMiniCover($0) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(compact ? .footnote.weight(.medium) : .subheadline.weight(.medium)).lineLimit(1)
                    if !compact {
                        Text(player.error ?? t.artist).font(.caption).foregroundStyle(player.error == nil ? (light785 ? Color.black.opacity(0.55) : Color.secondary) : Color.red).lineLimit(1)   // 785 浅底次字翻黑55%（secondary 在根部深色环境是浅灰）
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                // 973 compact 也显状态：加载/缓冲转圈、失败红叹号（原 compact 全藏，卡住/失败像没反应）
                if player.loading || player.buffering973 {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(player.loading ? "正在加载" : "正在缓冲")
                } else if compact, player.error != nil, !player.playing {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.body).foregroundStyle(.red)
                        .accessibilityLabel("播放失败，点按打开播放页重试")
                }
                Button { player.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(compact ? .body : .title3).frame(width: compact ? 30 : 40, height: compact ? 30 : 40) }
                    .accessibilityLabel(player.playing ? "暂停" : "播放").hit44(compact ? 7 : 2)
                if !compact {
                    Button { player.next() } label: { Image(systemName: "forward.fill").font(.title3).frame(width: 40, height: 40) }
                        .accessibilityLabel("下一首").hit44(2)
                }
            }
            .foregroundStyle(light785 ? Color.black : Color.white)   // 785 白页深字、深页白字（原写死白）
            .tint(light785 ? Color.black : Color.white)   // 785 加载圈/按钮 tint 同翻
            .padding(.horizontal, 10).padding(.vertical, embedded ? 2 : 8)
            .overlay(alignment: .bottom) {
                MusicClockView { e in
                    GeometryReader { g in
                        Capsule().fill((light785 ? Color.black : MusicGlassTone.accent).opacity(0.55))   // 785 浅底进度线翻黑
                            .frame(width: g.size.width * min(1, e / max(player.duration, 1)), height: 1.5)
                    }
                }
                .frame(height: 1.5)       // 1.23.275 细线
                .padding(.horizontal, embedded ? 14 : 18)
            }
            .modifier(MiniBarBackground(embedded: embedded))
            // 1.23.363 整条（含玻璃底+进度线，原来只藏内容、玻璃底残影重叠）随展开进度头 12% 淡出、
            // 收起尾 12% 淡回，与覆盖层背景交叉淡入淡出，落点不跳变
            .opacity(1 - Self.fade(ex.progress))
            // 935 展开淡出后不再吃点按/拖拽（原隐形迷你条仍可点开/横滑切歌，与播放页手势打架）
            .allowsHitTesting(ex.progress < 0.03)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ex.reportBar($0) }
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            // 横向：切歌（和原来一样，至少 30pt）；竖向往上：手指拖着展开播放页，过 35% 或快速上划就展开
            .gesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .onChanged { v in
                    if axis == 0 {
                        axis = abs(v.translation.width) > abs(v.translation.height) ? 1 : 2
                    }
                    if axis == 2 { ex.dragChanged(v.translation) }
                }
                .onEnded { v in
                    defer { axis = 0 }
                    switch axis {
                    case 1:
                        guard abs(v.translation.width) >= 30 else { return }
                        if v.translation.width < 0 { player.next() } else { player.previous() }
                    case 2:
                        ex.dragEnded(v)
                    default:
                        break
                    }
                })
        }
    }
}

private struct MiniBarBackground: ViewModifier {
    var embedded: Bool
    @ViewBuilder
    func body(content: Content) -> some View {
        if embedded { content } else { content.glass(in: RoundedRectangle(cornerRadius: 18)) }
    }
}

/// 歌词：当前句高亮并居中，点一句跳到那里
/// big = 播放页歌词全屏（1.23.25 仿 Apple Music：大字左对齐，离当前句越远越淡越糊，手动滑动时不糊）
struct LyricsPane: View {
    var big = false
    /// 654 播放页下半歌词：30 heavy、当前句居中靠左逐字填白、远句越淡越虚、上下渐隐
    var full654 = false
    var plain1060 = false   // 1060 iPad竖屏大海报歌词空态按钮平面去玻璃（其余恒 false）
    var onActivity: (() -> Void)? = nil
    /// 1.23.151 点空白处（或没时间轴的歌词行）回调，用于全屏播放页切回封面卡
    var onBlank: (() -> Void)? = nil
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var clock = MusicClock.shared
    /// 手动滑动后 3 秒内不自动跟随
    @State private var touchedAt: Date = .distantPast
    @State private var scrolling = false
    @State private var paneH654: CGFloat = 0

    var body: some View {
        let cur = player.lyricIndex(at: clock.elapsed)
        // 935 不再每 tick 建整表 id→序号字典：当前行位置一次 firstIndex，行序号走 enumerated
        let curPos = cur.flatMap { id in player.lyrics.firstIndex { $0.id == id } }
        Group {
            if player.lyrics.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    if player.lyricsLoading { ProgressView() }
                    Text(player.lyricsLoading ? "正在找歌词" : (player.lyricsNote ?? "没有歌词")).foregroundStyle(.secondary)
                    if !player.lyricsLoading {
                        Text("默认只用和歌曲同名的 .lrc / .ttml 或文件内嵌歌词。").font(.system(size: 12)).foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center).padding(.horizontal, 40)
                        if plain1060 {
                            Button { player.searchLyricsOnline() } label: {
                                Label("在线搜索歌词", systemImage: "magnifyingglass")
                                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                                    .padding(.horizontal, 18).frame(height: 44)
                                    .background(Capsule().fill(.white.opacity(0.18)))
                            }
                            .buttonStyle(PressFade()).padding(.top, 4)
                        } else {
                            Button { player.searchLyricsOnline() } label: { Label("在线搜索歌词", systemImage: "magnifyingglass") }
                                .glassButton().padding(.top, 4)
                        }
                    }
                    Spacer()
                }
                // 935 空态点空白翻回封面只挂背景层：「在线搜索歌词」按钮点按不再同时触发翻转
                .background { Color.clear.contentShape(Rectangle()).onTapGesture { onActivity?(); onBlank?() } }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: big ? 22 : 16) {
                            ForEach(Array(player.lyrics.enumerated()), id: \.element.id) { idx935, l in
                                let isCur = l.id == cur
                                let dist = curPos.map { abs(idx935 - $0) } ?? 0
                                VStack(alignment: .leading, spacing: 4) {
                                    if isCur, l.time != nil {
                                        // 1.23.517 当前行永远逐字：有逐字数据按字级时间，
                                        // 只有逐行 LRC 时按本行时长均分到每个字兜底。
                                        KaraokeLine(line: l,
                                                    end: player.lyrics.indices.contains(idx935 + 1) ? player.lyrics[idx935 + 1].time : nil,
                                                    playing: player.playing, base654: full654 ? 0.42 : 0.32)
                                    } else {
                                        Text(l.text)
                                    }
                                    if let tr = l.translation {
                                        Text(tr).font(big ? .title3.weight(.semibold) : .subheadline.weight(.medium))
                                    }
                                }
                                // 1.23.587 换行不重叠：字重恒定（原当前行变粗→换行数/行高跳变）、
                                // 去 scaleEffect（不占布局、视觉压邻行）、行高下限固定，
                                // 当前/非当前只差透明度与模糊，布局尺寸全程不变。
                                .font(full654 ? .system(size: 30, weight: .heavy) : (big ? .system(size: 26, weight: .bold) : .title3.weight(.bold)))
                                .lineSpacing(big ? 6 : 4)
                                .foregroundStyle(Color.primary.opacity(alpha(isCur: isCur, dist: dist, synced: cur != nil || l.time != nil)))
                                .blur(radius: blurRadius(isCur: isCur, dist: dist, synced: cur != nil))
                                .frame(maxWidth: .infinity, minHeight: full654 ? 38 : (big ? 34 : 26), alignment: .topLeading)
                                .animation(.easeInOut(duration: 0.3), value: cur)
                                .contentShape(Rectangle())
                                .onTapGesture { if let t = l.time { player.seek(t) } else { onBlank?() }; onActivity?() }
                                .id(l.id)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, full654 ? max(paneH654 / 2, 76) : (big ? 76 : 104))  // 654 首尾句也能滚到中间
                        .background(Color.clear.contentShape(Rectangle()).onTapGesture { onActivity?(); onBlank?() })
                    }
                    .scrollIndicators(.hidden)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { paneH654 = $0 }
                    .mask(LinearGradient(stops: full654
                                         ? [.init(color: .clear, location: 0), .init(color: .black, location: 0.14), .init(color: .black, location: 0.82), .init(color: .clear, location: 1)]
                                         : big
                                         ? [.init(color: .clear, location: 0), .init(color: .black, location: 0.3), .init(color: .black, location: 0.85), .init(color: .clear, location: 1)]
                                         : [.init(color: .clear, location: 0), .init(color: .black, location: 0.33), .init(color: .black, location: 0.67), .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .simultaneousGesture(DragGesture(minimumDistance: 8)
                        .onChanged { _ in touchedAt = Date(); if !scrolling { scrolling = true; onActivity?() } }
                        .onEnded { _ in touchedAt = Date() })
                    .task(id: touchedAt) {
                        guard scrolling else { return }
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if !Task.isCancelled { withAnimation(.easeOut(duration: 0.4)) { scrolling = false } }
                    }
                    // 1.23.587 删整页 .animation(value: cur)：它把行高/字重/缩放等布局变化
                    // 与 scrollTo 滚动动画叠在一起，行在滚动中改尺寸→上下行重叠残影。
                    // 只保留 scrollTo 一条滚动动画，行内透明度/模糊各自过渡。
                    .onChange(of: cur) { _, v in
                        guard let v, Date().timeIntervalSince(touchedAt) > 3 else { return }
                        withAnimation(full654 ? .spring(response: 0.65, dampingFraction: 1.0) : .easeInOut(duration: 0.45)) { proxy.scrollTo(v, anchor: full654 ? .center : (big ? UnitPoint(x: 0.5, y: 0.42) : .center)) }
                    }
                    .onAppear { if let cur { proxy.scrollTo(cur, anchor: full654 ? .center : (big ? UnitPoint(x: 0.5, y: 0.42) : .center)) } }
                }
            }
        }
    }
    private func alpha(isCur: Bool, dist: Int, synced: Bool) -> Double {
        if isCur { return 1 }
        if !synced { return 0.85 }
        // 654 非当前句白 42% 底 × 距离衰减 max(0.85-d*0.15, 0.35)
        if full654 { return 0.42 * max(0.85 - Double(dist) * 0.15, 0.35) }
        return big ? max(0.18, 0.5 - Double(dist) * 0.06) : 0.4
    }

    private func blurRadius(isCur: Bool, dist: Int, synced: Bool) -> CGFloat {
        guard big, !scrolling, synced, !isCur else { return 0 }
        return full654 ? min(CGFloat(dist) * 0.8, 2.6) : CGFloat(min(dist, 4)) * 0.7
    }
}

/// 逐字歌词：一个字一个字亮起来（1.23.517 重做）
/// 旧版三宗罪：TimelineView 每 0.1 秒才刷新一次（10fps，肉眼卡）、
/// 颜色二值跳变没有过渡、多字一段整段一起亮；只有逐行 LRC 时干脆不逐字。
/// 新版：每帧 TimelineView 只重绘当前这一行（不整页重绘），
/// 每段再拆到单字均分该段时长，每字在自己的时长内平滑渐亮；
/// 无逐字数据按整行时长（到下一行）均分到每个字兜底。暂停时停表不耗电。
struct KaraokeLine: View {
    var line: LyricLine
    /// 下一行开始时间（本行结束），最后一行 nil
    var end: Double?
    var playing: Bool
    /// 654 未唱字白 42%（原 32%）
    var base654: Double = 0.32

    /// 单字时间片：(开始, 结束, 字)
    private var chars: [(Double, Double, String)] {
        let start = line.time ?? 0
        var lineEnd = max(start + 0.6, min(end ?? (start + 6), start + 12))
        // 973 长间奏不提前全亮：下一行在 12 秒外时原先把整行摊到 12 秒、唱完早已全亮干等；
        // 按字数估唱完时长封顶（约 0.45 秒/字、上限 12 秒），间奏段保持唱完状态不假装还在唱。
        // 正常行距（≤12 秒）口径不变，逐字设计不动。
        if let end, end - start > 12 {
            let sung973 = min(12, max(1.2, Double(line.text.count) * 0.45))
            lineEnd = max(start + 0.6, min(lineEnd, start + sung973))
        }
        var segs: [(Double, Double, String)] = []
        if let ws = line.words, !ws.isEmpty {
            for (i, w) in ws.enumerated() {
                let segEnd = i + 1 < ws.count ? ws[i + 1].time : lineEnd
                segs.append((w.time, max(w.time + 0.05, segEnd), w.text))
            }
        } else {
            segs = [(start, lineEnd, line.text)]
        }
        var out: [(Double, Double, String)] = []
        for (a, b, text) in segs {
            // 973 英文词整词成片：原先逐字母拆 Text 拼接，换行可在词中间断开；
            // 现拉丁词整词一个时间片（时长按字母数占比，逐字节奏不变），
            // 词内平滑渐亮、换行只在词界；中文仍逐字
            let units973 = Self.units973(text)
            let total973 = units973.reduce(0) { $0 + $1.1 }
            guard total973 > 0 else { continue }
            var t973 = a
            for (unit973, weight973) in units973 {
                let dur973 = (b - a) * weight973 / total973
                out.append((t973, t973 + dur973, unit973))
                t973 += dur973
            }
        }
        return out
    }

    /// 973 分片：拉丁词（ASCII 字母/数字/撇号连写）整词一片，空格并入前一片，
    /// 其余字符（中文/标点）逐字一片；权重 = 字符数（空格 0.3），总时长分配与逐字版一致
    private static func units973(_ text: String) -> [(String, Double)] {
        var out: [(String, Double)] = []
        var word = ""
        func flush973() {
            if !word.isEmpty { out.append((word, Double(word.count))); word = "" }
        }
        for c in text {
            if c.isASCII, c.isLetter || c.isNumber || c == "'" {
                word.append(c)
            } else if c == " " {
                flush973()
                if out.isEmpty { out.append((" ", 0.3)) }
                else { out[out.count - 1].0 += " "; out[out.count - 1].1 += 0.3 }
            } else {
                flush973()
                out.append((String(c), 1))
            }
        }
        flush973()
        return out
    }

    var body: some View {
        // 983 平滑逐字（照 Coda/Apple Music 效果自实现，未用其代码）：旧版 30fps 上限 +
        // 每帧重拆字、逐字拼 Text 整行重排版，叠整页 blur/mask 合成 → 咔咔的。
        // 新版双层扫光：底字恒定淡色、亮字整行只排版一次，上层用渐变遮罩按已唱
        // 权重比例连续扫过（字内进度连续、边缘羽化），每帧只改遮罩停点不重排文字；
        // TimelineView 放开到屏幕刷新率。961 双驱动保留防 MV 同屏停摆。
        let cs = chars
        MusicClockView { clockElapsed961 in
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !playing)) { ctx in
            let t = max(MusicPlayer.shared.liveTime(ctx.date), clockElapsed961)
            let f983 = Self.sungFraction983(cs, t: t)
            ZStack(alignment: .topLeading) {
                Text(line.text).opacity(base654)
                Text(line.text)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: max(0, f983 - 0.04)),
                            .init(color: .clear, location: min(1, f983 + 0.04)),
                            .init(color: .clear, location: 1),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
            }
        }
        }
    }

    /// 983 已唱比例：按字片权重（时长占比）累计，当前字内连续推进
    private static func sungFraction983(_ cs: [(Double, Double, String)], t: Double) -> Double {
        guard let first = cs.first, let last = cs.last, last.1 > first.0 else { return 0 }
        var sung = 0.0, total = 0.0
        for c in cs {
            let w = max(0.01, c.1 - c.0)
            total += w
            let p = min(1, max(0, (t - c.0) / max(0.05, c.1 - c.0)))
            sung += w * (p * p * (3 - 2 * p))
        }
        return total > 0 ? min(1, sung / total) : 0
    }
}

private struct FlatList641Mod781: ViewModifier {
    @Environment(\.isWhitePage758) private var white781
    func body(content: Content) -> some View {
        content.padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(white781 ? SourceInk759.card : Color.white.opacity(0.08)))
    }
}

/// 781 通道页条件白底：只音乐页挂 musicWhite781，其余通道原样
private struct MusicChannelWhite781: ViewModifier {
    var on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if on { content.musicWhite781() } else { content }
    }
}

/// 1.23.295 音乐主页下拉刷新：背景重新随机一张专辑封面（交叉淡入见 MusicHomeRandomBackdrop）。
/// 只在主页标签挂，其他通道 / 子页面不加下拉刷新，行为不变。
struct MusicHomeRefresh: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        if on {
            content.refreshable {
                await MusicHomeBackdropShuffle.shared.reshuffle()
                // 给交叉淡入留一点时间，刷新圈别一闪而过
                try? await Task.sleep(for: .milliseconds(600))
            }
        } else { content }
    }
}


/// 933 忙碌胶囊（932 扫描胶囊的推入页/播放页版）：932 只挂频道主页，
/// 推入详情页/播放页被盖住看不见，详情里重新读取标签/整专刮削/文字稿/
/// OPML 导入离页就没进度。共用一份挂到 MusicRouteView（推入页）、
/// 音乐/有声书播放覆盖层（TrackMenu550Host）、播客/电台播放页。
/// 只报正在跑的活，跑完自动消失；结果另走 toast 明说。
struct ScanCapsule933: ViewModifier {
    var bottom933: CGFloat = 96
    var enabled933 = true
    // 935 观察面隔离：六个 store 的订阅只在胶囊标签子视图里，
    // 任一发布不再重跑挂胶囊的整页 content（原 modifier 观察面过宽）
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if enabled933 { ScanCapsuleLabel935(bottom933: bottom933) }
            }
    }
}

private struct ScanCapsuleLabel935: View {
    var bottom933: CGFloat
    @ObservedObject private var store933 = MusicStore.shared
    @ObservedObject private var bookStore933 = MusicStore.books
    @ObservedObject private var pod933 = PodcastStore.shared
    @ObservedObject private var scrape933 = MusicScrapeJob.shared
    @ObservedObject private var transcript933 = TranscriptJob.shared
    @ObservedObject private var opml933 = PodcastOPMLSession881.shared

    private var text933: String? {
        if let id = scrape933.albumId, !scrape933.progress.isEmpty {
            _ = id
            return "整张专辑刮削「\(scrape933.albumTitle933)」：\(scrape933.progress)"
        }
        if transcript933.running { return "文字稿：\(transcript933.progressText)" }
        if opml933.adding { return "OPML 导入中 \(opml933.progress)/\(max(1, opml933.total881))" }
        if pod933.refreshing { return "正在刷新播客订阅…" }
        if let s = store933.scanning { return s.contains("继续读取标签") ? s : "正在扫描 \(s)" }
        if let s = bookStore933.scanning { return s.contains("继续读取标签") ? s : "正在扫描 \(s)" }
        return nil
    }

    var body: some View {
        Group {
            if let t = text933 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(t).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 14).frame(height: 36)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.horizontal, 16).padding(.bottom, bottom933)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: text933)
    }
}

extension View {
    func scanCapsule933(bottom: CGFloat = 96) -> some View { modifier(ScanCapsule933(bottom933: bottom)) }
}

/// 675 播客首页下拉刷新（代替刷新全部按钮）
struct PodRefresh675: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        if on {
            content.refreshable { await PodcastStore.shared.refreshAll(announce933: true) }
        } else { content }
    }
}

/// 有声书首页下拉 = 继续读取标签（其他类型不加下拉）
struct BookTagRefresh: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        if on { content.refreshable { await MusicStore.shared.continueTags(.audiobook) } } else { content }
    }
}


// MARK: - 1.23.282 导航栏中间的通道胶囊（MusicKindChips 原样，只按可用宽度整体等比缩小）

struct MusicChannelBarHeader: View {
    let kinds: [MusicKind]
    @Binding var kind: MusicKind
    @Binding var radio: Bool
    @Binding var podcast: Bool
    /// 通道页整宽（0 = 还没量到）
    let barWidth: CGFloat

    /// 返回键 + 右上 ⋯ 各占的宽度（16 边距 + 44 圆钮 + 12 间隔），中间项居中所以两边都留
    static let reserved: CGFloat = 144
    /// 胶囊一行高度（44 + 上下 2）
    static let rowHeight: CGFloat = 48
    /// 再窄也不小于这个比例（更窄时胶囊在行内横滑，不截断）
    static let minScale: CGFloat = 0.62

    @State private var rowW: CGFloat = 0
    @State private var maxW: CGFloat = 0

    var body: some View {
        let s: CGFloat = scale
        let avail: CGFloat = available
        let natural: CGFloat = rowW > 0 ? rowW : avail / s
        let w: CGFloat = min(natural, avail / s)
        let h: CGFloat = Self.rowHeight
        // 781 音乐通道胶囊深字（未选 primary 在浅色环境=黑、选中黑字白玻璃+灰边）；
        // 电台/播客/有声书保持深色环境原样
        let music781: Bool = kind == .music && !radio && !podcast
        return MusicKindChips(kinds: kinds, kind: $kind, radio: $radio, podcast: $podcast,
                              onRowWidth: { v in rowChanged(v) })
            .environment(\.colorScheme, music781 ? .light : .dark)
            .environment(\.isWhitePage758, music781)
            .frame(width: w, height: h)
            .scaleEffect(s)
            .frame(width: w * s, height: h * s)
            .onChange(of: kinds.count) { _, _ in maxW = 0 }
    }

    /// 导航栏中间可用宽度
    private var available: CGFloat {
        let full: CGFloat = barWidth > 0 ? barWidth : 393
        return max(full - Self.reserved, 120)
    }

    /// 用出现过的最宽一行算比例，切换通道时比例不跳
    private var scale: CGFloat {
        if maxW <= 0 { return 1 }
        let r: CGFloat = available / maxW
        return max(min(r, 1), Self.minScale)
    }

    private func rowChanged(_ v: CGFloat) {
        if v > maxW + 0.5 { maxW = v }
        if abs(v - rowW) > 0.5 {
            if rowW <= 0 {
                rowW = v
            } else {
                withAnimation(MusicChannel.spring) { rowW = v }
            }
        }
    }
}
