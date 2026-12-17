import SwiftUI
import AVKit
import MediaPlayer

// MARK: - 专辑页 / 歌手页 / 播放页（1.22.98 重做）

/// 封面主色：专辑页、歌手页、播放页的背景
@MainActor
enum CoverTint {
    private static var cache: [String: UIColor] = [:]

    /// 1.23.252 已经算过的直接同步拿（播放页展开第一帧就是对的按钮颜色）
    static func cached(_ cover: String?) -> UIColor? {
        guard let c = cover, !c.isEmpty else { return nil }
        return cache[c]
    }

    static func color(_ cover: String?) async -> UIColor? {
        guard let c = cover, !c.isEmpty else { return nil }
        if let v = cache[c] { return v }
        // 1.23.252 补 改走 ArtworkManager 缩略图（后台解码；以前在主线程读文件 + 判噪点）
        guard let cg = await ArtworkManager.shared.image(c, .thumb)?.cgImage else { return nil }
        let col = await Task.detached(priority: .utility) { CoverTint.average(cg) }.value
        if let col { cache[c] = col }
        return col
    }

    nonisolated static func average(_ cg: CGImage) -> UIColor? {
        let n = 8
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        var r = 0, g = 0, b = 0
        for i in stride(from: 0, to: px.count, by: 4) { r += Int(px[i]); g += Int(px[i + 1]); b += Int(px[i + 2]) }
        let c = Double(n * n) * 255
        return UIColor(red: Double(r) / c, green: Double(g) / c, blue: Double(b) / c, alpha: 1)
    }

    private static func hsb(_ c: UIColor?) -> (h: CGFloat, s: CGFloat, b: CGFloat) {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard let c, c.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return (0, 0, 0.3) }
        return (h, s, b)
    }

    /// 深色背景（专辑页、歌手页）
    static func dark(_ c: UIColor?) -> Color {
        guard c != nil else { return Color(white: 0.1) }
        let v = hsb(c)
        return Color(hue: v.h, saturation: min(v.s, 0.55), brightness: 0.26)
    }

    /// 歌手页 / 歌词页：比 dark 更鲜艳的主色，白字仍看得清（1.23.25）
    static func vivid(_ c: UIColor?) -> Color {
        guard c != nil else { return Color(white: 0.14) }
        let v = hsb(c)
        return Color(hue: v.h, saturation: min(v.s * 1.15, 0.62), brightness: 0.42)
    }
    /// 1.23.83 波浪进度条：封面主色提亮，深色背景上看得清
    static func accent(_ c: UIColor?) -> Color {
        guard c != nil else { return .white }
        let v = hsb(c)
        return v.s < 0.07 ? .white : Color(hue: v.h, saturation: min(max(v.s, 0.45), 0.75), brightness: 0.95)
    }
    /// 1.23.97 M3 按钮：深色 = 主色，浅色 = 主色浅调（灰封面用中性灰）
    static func m3Strong(_ c: UIColor?) -> Color {
        let v = hsb(c)
        return c == nil || v.s < 0.07 ? Color(white: 0.28) : Color(hue: v.h, saturation: min(max(v.s, 0.45), 0.7), brightness: 0.45)
    }
    static func m3Soft(_ c: UIColor?) -> Color {
        let v = hsb(c)
        return c == nil || v.s < 0.07 ? Color(white: 0.86) : Color(hue: v.h, saturation: 0.22, brightness: 0.9)
    }
    static func vividDeep(_ c: UIColor?) -> Color {
        guard c != nil else { return Color(white: 0.06) }
        let v = hsb(c)
        return Color(hue: v.h, saturation: min(v.s * 1.15, 0.62), brightness: 0.18)
    }

    /// 播放页：亮封面用浅色背景、深色字
    static func isLight(_ c: UIColor?) -> Bool { c != nil && hsb(c).b > 0.58 }

    static func player(_ c: UIColor?) -> [Color] {
        guard c != nil else { return [Color(white: 0.16), Color(white: 0.07)] }
        let v = hsb(c)
        if isLight(c) {
            return [Color(hue: v.h, saturation: min(v.s, 0.3) * 0.7, brightness: 0.93),
                    Color(hue: v.h, saturation: min(v.s, 0.3), brightness: 0.84)]
        }
        return [Color(hue: v.h, saturation: min(v.s, 0.6), brightness: 0.34),
                Color(hue: v.h, saturation: min(v.s, 0.6), brightness: 0.14)]
    }
}

/// 铺满的封面（专辑页、歌手页顶部大图，播放页大封面）
/// 1.23.252 补 ArtworkManager：
/// - 第一帧：init 里查内存（只查表），有大图直接用大图；没有先用缩略图（和点的格子同一个键）；都没有用模糊小图 / 占位垫底
/// - 大图后台解码好（ArtworkManager.hero，网络图有磁盘 JPEG 缓存）后在缩略图上面 0.35 秒交叉淡入；下层一直保持不透明，不闪黑 / 白
/// - 换封面：hiRes（专辑页 / 歌手页）把上一张留作底，新图到了再淡入；其他地方（播放页、有声书、MV）直接换成新封面已缓存的那份
/// - 主图拿不到用 fallback（歌手高清照失败 → 普通照片）；只认最后一次的加载结果
/// - 页面消失（被盖住 / 离开）丢掉自己持有的大图（缓存里有上限的那份还在），回来时从缓存同步补回，没有再淡入
/// - body 只读 @State（不查缓存、不解图），父视图因播放进度等原因重算时不会让大图跳过淡入直接出现
struct MusicCoverFill: View {
    var cover: String?
    var fallback: String? = nil
    var hiRes = false

    struct Art {
        var key: String?
        /// 换封面时留着的上一张（hiRes），新封面淡入完成后丢掉
        var held: UIImage?
        /// 缩略图
        var low: UIImage?
        /// 大图
        var high: UIImage?
        /// 大图淡入完成：下面几层不再画
        var settled = false
    }
    @State private var art: Art

    init(cover: String?, fallback: String? = nil, hiRes: Bool = false) {
        self.cover = cover
        self.fallback = fallback
        self.hiRes = hiRes
        let high = ArtworkManager.cached(cover, .hero) ?? ArtworkManager.cached(fallback, .hero)
        let low = high == nil ? (ArtworkManager.cached(cover, .thumb) ?? ArtworkManager.cached(fallback, .thumb)) : nil
        _art = State(initialValue: Art(key: cover, low: low, high: high, settled: high != nil))
    }

    var body: some View {
        let a = art
        // 层次（下 → 上）：垫底（模糊小图 / 占位）→ 上一张 → 缩略图 → 大图。新的一层总是在不透明的旧层上淡入，中途不露黑底
        ZStack {
            if !a.settled {
                if let blur = AlbumLook.cachedBlur(a.key) {      // 只查内存
                    Image(uiImage: blur).resizable().scaledToFill()
                } else {
                    LinearGradient(colors: [Color(white: 0.25), Color(white: 0.1)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "music.note").font(.system(size: 70)).foregroundStyle(.white.opacity(0.3))
                }
                if let held = a.held {
                    Image(uiImage: held).resizable().scaledToFill()
                        .transition(.opacity)
                }
                if let low = a.low {
                    Image(uiImage: low).resizable().scaledToFill()
                        .transition(.opacity)
                }
            }
            if let high = a.high {
                Image(uiImage: high).resizable().scaledToFill()
                    .transition(.opacity)
            }
        }
        .task(id: cover) { await load() }
        .onAppear { restore() }
        .onDisappear { release() }
    }

    private static var still: Transaction { var t = Transaction(); t.disablesAnimations = true; return t }

    private func load() async {
        let c = cover
        if art.key != c {
            if hiRes {
                // 专辑页 / 歌手页换封面：上一张留作底，新图到了在它上面淡入
                let prev = art.high ?? art.low ?? art.held
                withTransaction(Self.still) { art = Art(key: c, held: prev) }
            } else {
                let high = ArtworkManager.cached(c, .hero)
                withTransaction(Self.still) {
                    art = Art(key: c, low: high == nil ? ArtworkManager.cached(c, .thumb) : nil, high: high, settled: high != nil)
                }
            }
        }
        guard let c, !c.isEmpty else {
            // 没封面：回到占位（不把别的封面留在这里）
            if art.held != nil { withAnimation(.easeInOut(duration: 0.3)) { art.held = nil } }
            return
        }
        if art.high != nil { return }
        let fb = fallback
        // 1) 缩略图：先让这张封面尽快出现
        if art.low == nil {
            var t = await ArtworkManager.shared.image(c, .thumb)
            if t == nil, let fb, !fb.isEmpty, !Task.isCancelled { t = await ArtworkManager.shared.image(fb, .thumb) }
            guard !Task.isCancelled, art.key == c else { return }
            if let t {
                withAnimation(.easeOut(duration: 0.25)) {
                    art.low = t
                } completion: {
                    if art.key == c { art.held = nil }
                }
            }
        }
        // 2) 大图：后台解码好后在缩略图上淡入
        var h = await ArtworkManager.shared.image(c, .hero)
        if h == nil, let fb, !fb.isEmpty, !Task.isCancelled { h = await ArtworkManager.shared.image(fb, .hero) }
        guard !Task.isCancelled, art.key == c else { return }
        guard let h else {
            // 彻底拿不到：缩略图也没有就回到占位
            if art.low == nil, art.held != nil { withAnimation(.easeInOut(duration: 0.3)) { art.held = nil } }
            return
        }
        withAnimation(.easeInOut(duration: 0.35)) {
            art.high = h
        } completion: {
            if art.key == c, art.high === h {
                withTransaction(Self.still) { art.settled = true; art.held = nil }
            }
        }
    }

    /// 回到页面：缓存里还有大图就同步补回（同一帧，不淡入）
    private func restore() {
        guard art.high == nil, art.key == cover else { return }
        if let h = ArtworkManager.cached(cover, .hero) ?? ArtworkManager.cached(fallback, .hero) {
            withTransaction(Self.still) { art.high = h; art.settled = true; art.held = nil }
        }
    }

    /// 页面消失：丢掉自己持有的大图，只留缩略图垫底（缓存里有上限的那份还在，回来时 restore 补回）
    private func release() {
        guard art.high != nil else { return }
        let low = art.low ?? ArtworkManager.cached(art.key, .thumb) ?? ArtworkManager.cached(fallback, .thumb)
        withTransaction(Self.still) { art = Art(key: art.key, low: low) }
    }
}

enum MusicMeta {
    static func minutes(_ s: Double) -> String? {
        guard s >= 60 else { return nil }
        let m = Int(s / 60)
        return m >= 60 ? "\(m / 60) 小时 \(m % 60) 分钟" : "\(m) 分钟"
    }
    @MainActor static func sourceName(_ t: MusicTrack) -> String { SourceStore.shared.source(t.sourceId)?.name ?? "" }
}

/// 卡片里的一行：封面、序号和歌名、歌手 · 时长 · 来源、「…」菜单
struct MusicCardRow: View {
    var track: MusicTrack
    var number: Int?
    var showAlbum = false
    var select: MusicSelect? = nil
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var offline = MusicOffline.shared

    private var subtitle: String {
        var parts: [String] = [track.artist]
        if showAlbum { parts.append(track.album) }
        if let d = track.duration { parts.append(MusicTime.text(d)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        let now = player.current?.id == track.id
        let sel = select?.on == true
        HStack(spacing: 12) {
            Button { if sel { select?.toggle() } else { action() } } label: {
                HStack(spacing: 12) {
                    if sel { MusicCheck(on: select?.picked == true) }
                    MusicCover(cover: track.cover, size: 50, corner: 8)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            if let number { Text("\(number)").monospacedDigit().foregroundStyle(.secondary) }
                            Text(track.title).lineLimit(1).foregroundStyle(now ? Color.pink : .primary)
                            if now {
                                Image(systemName: player.playing ? "speaker.wave.2.fill" : "speaker.fill").font(.caption2).foregroundStyle(.pink)
                            }
                        }
                        .font(.body)
                        HStack(spacing: 4) {
                            Text(subtitle).lineLimit(1)
                            let src = MusicMeta.sourceName(track)
                            if !src.isEmpty {
                                Text("·")
                                Image(systemName: offline.cachedIds.contains(track.id) ? "arrow.down.circle.fill" : "cloud.fill").font(.caption2)
                                Text(src).lineLimit(1)
                            }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if offline.downloading.contains(track.id) { ProgressView().controlSize(.mini) }
            if !sel {
                LockedMenu { TrackMenu(tracks: [track], onSelect: select?.begin) } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(.secondary).frame(width: 34, height: 40)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .lockedContextMenu { if !sel { TrackMenu(tracks: [track], onSelect: select?.begin) } }
    }
}

/// 1.23.275 专辑页曲目卡 / 歌手页卡片：液态玻璃（通透 + 高光描边）
private struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.musicGlass(24)
    }
}

/// 1.23.275 玻璃圆钮（收藏已开 = 粉色染色玻璃）
struct RoundIcon: View {
    var system: String
    var on = false
    var body: some View {
        Image(systemName: system).font(.title3.weight(.semibold))
            .foregroundStyle(Color.white)
            .frame(width: 58, height: 58)
            .contentShape(Circle())
            .musicGlassCircle(on)
    }
}

// MARK: - 专辑页

struct MusicAlbumView: View {
    var albumId: String
    /// 1.23.252 补 从哪一排点进来（MusicNavContext.sourcePage），用来预取这一排里的相邻专辑
    var row: String? = nil
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var bookStore = MusicStore.books      // 1.23.188 标记为音乐的书在有声书库
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var fav = FavoriteManager.shared
    @ObservedObject private var job = MusicScrapeJob.shared
    @State private var pickCover = false
    // 1.23.252 Cinematic Transition：模糊封面背景 + 封面主色（按封面缓存），标题区 / 歌曲行一次性渐次出现
    @State private var palette: AlbumPalette?
    @State private var lookKey: String?
    @State private var shown = false
    @State private var scroll = ArtistHeaderScroll()      // 1.23.252 补 和歌手页同一套滚动 / 收起组件
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @ObservedObject private var del = MusicDeleteCenter.shared
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize
    private var aid: String { job.moved[albumId] ?? albumId }
    private func sel(_ t: MusicTrack) -> MusicSelect {
        MusicSelect(on: selecting, picked: picked.contains(t.id),
                    toggle: { if picked.contains(t.id) { picked.remove(t.id) } else { picked.insert(t.id) } },
                    begin: { picked = [t.id]; selecting = true })
    }

    /// 1.23.252 补 推入时（点封面那一刻）就预取模糊背景 + 主色，背景和 zoom 同步出现
    init(albumId: String, row: String? = nil) {
        self.albumId = albumId
        self.row = row
        let cover = MusicStore.shared.album(albumId)?.cover
        AlbumLook.prefetch(cover)
        ArtworkPrefetch.hero(cover)      // 1.23.252 补 大图也在点的那一刻开始后台解码，zoom 放大途中就能换上
    }

    var body: some View {
        let w = Device.windowSize.width
        // 主色：缓存里有就同步用上（进来就是最终颜色）；背景层换图时通过 onLook 同步过渡
        let coverKey = store.album(aid)?.cover ?? ""
        let pal = (lookKey == coverKey ? palette : nil) ?? AlbumPaletteStore.cached(coverKey)
        // 1.23.279 参考图 14：居中封面（约 0.46 宽，玻璃厚边 + 淡倒影），不再整宽大海报
        let side: CGFloat = min(max(w * 0.42, 140), 170)   // 1.23.305 专辑封面约屏宽 42%（393 宽约 165）
        let top: CGFloat = MusicLG.safeTop + 52
        let heroH: CGFloat = top + side + side * 0.16
        ZStack(alignment: .top) {
            // 1.23.252 补 背景：黑底 → 模糊封面 → 慢速主色流动渐变（只有专辑页）→ 渐变遮罩；换封面 0.5 秒交叉淡入；只 0.2x 平移
            ArtistParallaxBackdrop(scroll: scroll) {
                BackgroundCrossfade(key: coverKey, flow: true, cinematic: true, navy: true) { l in
                    withAnimation(.easeInOut(duration: MusicMotion.crossfade)) { palette = l.pal; lookKey = l.key }
                }
            }
            // 1.23.300 专辑内页按参考图：封面模糊铺底之上叠深蓝紫遮罩 + 粉/蓝光晕，
            // 封面棕灰只留在顶部氛围区、往下融进深海军蓝（真机整页棕灰浑浊 + 横带硬边）；
            // 多段平滑渐变无斜率突变，同歌手页 1.23.297/299 修法，顶栏毛玻璃已无硬边
            ZStack {
                // 1.23.310 背景层已是深蓝紫统一遮罩（顶 0.45/中 0.65/底 0.85），这里只轻压底部托卡片
                LinearGradient(stops: [.init(color: MusicHomePalette.base.opacity(0.05), location: 0),
                                       .init(color: MusicHomePalette.baseDeep.opacity(0.20), location: 0.45),
                                       .init(color: MusicHomePalette.baseDeep.opacity(0.45), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [MusicHomePalette.neonPinkPurple.color.opacity(0.22), .clear],   // #D94FD8 顶部粉光晕
                               center: UnitPoint(x: 0.5, y: -0.05), startRadius: 0, endRadius: 340)
                RadialGradient(colors: [MusicHomePalette.accentPink.color.opacity(0.14), .clear],       // #FF4FC3 左粉
                               center: UnitPoint(x: 0.02, y: 0.45), startRadius: 0, endRadius: 300)
                RadialGradient(colors: [MusicHomePalette.blue.color.opacity(0.16), .clear],             // #2456E6 右蓝
                               center: UnitPoint(x: 0.98, y: 0.65), startRadius: 0, endRadius: 320)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        if wideAlbum, let a = store.album(aid) {
            albumWide(a, pal: pal)
        } else {
        ScrollView {
            if let a = store.album(aid) {
                VStack(spacing: 0) {
                    albumHero(a, side: side, top: top)
                        .modifier(ArtistParallaxHero(height: heroH))
                    albumTitle(a)
                    .padding(.horizontal, 24)
                    .padding(.top, 4)
                    albumActions(a, pal: pal)
                    .padding(.horizontal, 16).padding(.top, 14)
                    .musicStagger(shown, 3, reduceMotion)
                    AlbumBlurb(title: a.title, artist: a.artist)   // 1.23.223 专辑简介
                        .musicStagger(shown, 4, reduceMotion)
                    albumTracks(a)
                    .padding(.horizontal, 16).padding(.top, 16)
                    albumMore(a)
                }
                .padding(.bottom, 120)
            } else {
                ContentUnavailableView("专辑不存在", systemImage: "music.note").padding(.top, 120)
            }
        }
        .ignoresSafeArea(edges: .top)
        // 1.23.252 补 滚动位置只写进 scroll（背景平移 / 顶栏毛玻璃 / 顶栏小标题读），整页不跟着重算
        .onScrollGeometryChange(for: CGFloat.self) { g in
            (g.contentOffset.y + g.contentInsets.top).rounded()
        } action: { _, y in
            scroll.update(y, hero: heroH)
        }
        }
            ArtistTopGlass(scroll: scroll)
        }
        .environment(\.colorScheme, .dark)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .hideTopEdge()
        .toolbar {
            if let a = store.album(aid) {
                ToolbarItem(placement: .topBarTrailing) {
                    LockedMenu {
                        MusicAlbumMenu(album: a, onSelect: { picked = []; selecting = true })
                    } label: { Image(systemName: "ellipsis") }
                }
            }
        }
        .toolbar {
            // 1.23.252 补 收起后的顶栏：32pt 小封面 + 专辑名，按滚动进度淡入（不加新按钮）
            if let a = store.album(aid) {
                ToolbarItem(placement: .principal) {
                    ArtistTitleChip(scroll: scroll, name: a.title.isEmpty ? "未知专辑" : a.title, cover: a.cover,
                                    tint: .black, canPlay: false, corner: 5) {}
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting, let a = store.album(aid) {
                MusicSelectBar(count: picked.count, busy: del.busy,
                               disabledReason: store.scanning != nil ? "正在扫描或读取标签，完成后才能删除" : nil,
                               onCancel: { selecting = false; picked = [] },
                               onAll: { picked = Set(a.tracks.map(\.id)) },
                               onDelete: { MusicDeleteCenter.shared.request(a.tracks.filter { picked.contains($0.id) }) { selecting = false; picked = [] } })
            }
        }
        .overlay(alignment: .bottom) {
            if job.albumId != nil, job.albumId == aid || job.albumId == albumId {
                Text(job.progress).font(.footnote).padding(.horizontal, 14).padding(.vertical, 8)
                    .background { MusicGlassSurface(shape: Capsule(), tint: Color.black.opacity(0.35)) }.padding(.bottom, 90)
            }
        }
        .alert("整张专辑刮削", isPresented: Binding(get: { job.result != nil }, set: { if !$0 { job.result = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(job.result ?? "") }
        .sheet(isPresented: $pickCover) {
            if let a = store.album(aid) { CoverPickerView(albumKey: a.id, album: a.title, artist: a.artist) }
        }
        .onAppear { if !shown { shown = true } }
        // 1.23.252 补 进页 0.6 秒后（zoom 放大完）预取这一排里的相邻专辑（大图 + 背景素材）；页面离开时任务自动取消
        .task(id: aid) {
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            let covers = MusicRowMemory.neighbors(row, albumId).compactMap { MusicStore.shared.album($0)?.cover }
            await ArtworkPrefetch.run(covers)
        }
    }

    // MARK: 1.23.275 抽出来的标题块 / 按钮行 / 曲目卡（手机单栏和 iPad 两栏共用）

    /// 1.23.279 居中封面：厚玻璃边 + 粉色柔光阴影 + 下方淡倒影（zoom 落点是整页，不受影响）
    private func albumHero(_ a: MusicAlbum, side: CGFloat, top: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: top)
            MusicCoverFill(cover: a.cover, hiRes: true)
                .frame(width: side, height: side)
                .overlay { AlbumMotionOverlay(album: a) }      // 1.23.71 动态封面
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .musicCoverRim(18)
                .musicLGFrame(18, inset: 3, live: true)   // 1.23.300 细玻璃边（旧 inset 6 厚粉框）
                .shadow(color: MusicGlassTone.pink.opacity(0.28), radius: 16, y: 8)
            MusicCoverFill(cover: a.cover)
                .frame(width: side, height: side)
                .scaleEffect(x: 1, y: -1, anchor: .center)
                .frame(width: side, height: side * 0.16, alignment: .top)
                .clipped()
                .mask { LinearGradient(colors: [Color.white.opacity(0.22), Color.clear], startPoint: .top, endPoint: .bottom) }
                .blur(radius: 1.5)
                .padding(.top, 6)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    private func albumTitle(_ a: MusicAlbum) -> some View {
        // 1.23.300 流派只取第一段（真机「K-Pop / 音乐 / 国际流行 / 摇滚」整串太长），元信息一行截断
        let rawGenre: String? = a.tracks.compactMap(\.genre).first { !$0.isEmpty }
        let genre: String? = rawGenre?.components(separatedBy: CharacterSet(charactersIn: "/／、,，")).first?.trimmingCharacters(in: .whitespaces)
        let meta: String = ([genre, a.year.map { String($0) }] + ["\(a.tracks.count) 首", MusicMeta.minutes(a.duration)]).compactMap { $0 }.joined(separator: " · ")
        return VStack(spacing: 4) {
            Text(a.title.isEmpty ? "未知专辑" : a.title).font(.system(size: 24, weight: .heavy)).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.7)
                .modifier(MusicHeaderTitle())
                .musicStagger(shown, 0, reduceMotion)
            NavigationLink(value: MusicRoute.artist(MusicEntity.artistID(a.artist))) {
                Text(ArtistAlias.display(a.artist)).font(.system(size: 17, weight: .bold)).foregroundStyle(MusicGlassTone.pink)
                    .lineLimit(1).frame(minHeight: 28)
            }
            .buttonStyle(.plain)
            .musicStagger(shown, 1, reduceMotion)
            Text(meta)
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                .lineLimit(1).truncationMode(.tail).multilineTextAlignment(.center)
                .musicStagger(shown, 2, reduceMotion)
        }
        .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
    }

    /// 播放（粉色玻璃）/ 随机（无色玻璃）两颗大胶囊 + 收藏专辑的玻璃圆钮
    @ViewBuilder private func albumActions(_ a: MusicAlbum, pal: AlbumPalette?) -> some View {
        HStack(spacing: 12) {
            MusicLGPlayPair(height: 44, fontSize: 15, onPlay: { player.play(a.tracks) }, onShuffle: { player.play(a.tracks, shuffled: true) })   // 1.23.300 高 44、每颗约 150
            // 1.23.291 专辑收藏进统一收藏系统（不再把整张专辑的歌逐首塞进歌曲收藏）
            FavoriteButton(isFavorite: fav.isAlbumFavorite(a.id), size: 18, glass: true, frameSize: 44) {
                fav.toggleAlbum(a.id)
            }
        }
        .frame(maxWidth: 380)
    }

    @ViewBuilder private func albumTracks(_ a: MusicAlbum) -> some View {
        let multiDisc = Set(a.tracks.map { $0.disc ?? 1 }).count > 1
        VStack(spacing: 0) {
            ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
                Group {
                if multiDisc, i == 0 || (a.tracks[i - 1].disc ?? 1) != (t.disc ?? 1) {
                    Text("碟 \(t.disc ?? 1)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                }
                AlbumTrackRow(track: t, number: t.track ?? (i + 1), select: sel(t)) { player.play(a.tracks, start: i) }
                if i < a.tracks.count - 1 { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.leading, 48).padding(.trailing, 14) }
                }
                .musicRowIn(shown, i, reduceMotion)      // 1.23.252 补 标题块之后逐行出现（每行 0.32 秒，前 12 行错开 30ms）
            }
        }
        .padding(.vertical, 6)
        .modifier(CardBackground())
        .musicStagger(shown, 4, reduceMotion)
    }

    /// 参考图 14 底部「XX 的专辑」：同一歌手的其他专辑，一排玻璃相框封面（不画底座）
    @ViewBuilder private func albumMore(_ a: MusicAlbum) -> some View {
        let others: [MusicAlbum] = MusicArtistData.albums(a.artist).filter { $0.id != a.id }
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(ArtistAlias.display(a.artist))的专辑").font(.system(size: 18.5, weight: .bold))
                    .padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(others) { o in
                            NavigationLink(value: MusicZoom.route(o.id, "albumMore")) {
                                VStack(alignment: .leading, spacing: 3) {
                                    MusicCover(cover: o.cover, size: 84, corner: 12, gen: (o.title, o.artist))   // 1.23.305 底部专辑约屏宽 21%
                                        .musicZoomSource(o.id, row: "albumMore", corner: 12)
                                        .musicCoverRim(12)
                                        .musicLGFrame(12, inset: 3, live: true)
                                        .padding(.bottom, 3)
                                    Text(o.title.isEmpty ? "未知专辑" : o.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                    if let y = o.year { Text(String(y)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)) }
                                }
                                .frame(width: 100, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .lockedContextMenu { MusicAlbumMenu(album: o) }
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 4)
                }
            }
            .padding(.top, 20)
            .musicStagger(shown, 5, reduceMotion)
        }
    }

    /// iPad 宽屏两栏：左 封面 + 标题 + 按钮 + 简介，右 曲目（各自滚动）；窄屏 / 手机走原来的大海报单栏
    private var wideAlbum: Bool { MusicLayout.wide(mWidth, hSize) }

    private func albumWide(_ a: MusicAlbum, pal: AlbumPalette?) -> some View {
        let lw: CGFloat = min(max(mWidth * 0.4, 340), 440)
        let cs: CGFloat = lw - 56
        return HStack(alignment: .top, spacing: 8) {
            ScrollView {
                VStack(spacing: 0) {
                    MusicCover(cover: a.cover, size: cs, corner: 18, gen: (a.title, a.artist))
                        .overlay { AlbumMotionOverlay(album: a).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)) }
                        .musicCoverRim(18)
                        .shadow(color: .black.opacity(0.4), radius: 18, y: 10)
                        .padding(.top, 16)
                    albumTitle(a).padding(.top, 18)
                    albumActions(a, pal: pal).padding(.top, 20)
                        .musicStagger(shown, 3, reduceMotion)
                    AlbumBlurb(title: a.title, artist: a.artist)
                        .musicStagger(shown, 4, reduceMotion)
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .frame(width: lw)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    albumTracks(a)
                        .padding(.trailing, 20).padding(.top, 16)
                    albumMore(a)
                }
                .padding(.bottom, 120)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: 1200)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 歌手页

enum MusicArtistData {
    /// 新专辑在前（没年份的放后面）
    @MainActor static func albums(_ raw: String) -> [MusicAlbum] {
        let name = ArtistAlias.canon(raw)
        return (MusicStore.shared.artists.first { $0.name == name }?.albums ?? []).sorted {
            switch ($0.year, $1.year) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
    }
    /// 本机播放次数多的在前；都没听过就按专辑顺序
    @MainActor static func songs(_ albums: [MusicAlbum]) -> (list: [MusicTrack], played: Bool) {
        let all = albums.flatMap(\.tracks)
        let plays = MusicUserData.shared.plays
        let played = all.filter { (plays[$0.id] ?? 0) > 0 }.sorted { (plays[$0.id] ?? 0) > (plays[$1.id] ?? 0) }
        if played.isEmpty { return (all, false) }
        let rest = all.filter { (plays[$0.id] ?? 0) == 0 }
        return (played + rest, true)
    }
    /// 1.23.67 合作：歌手栏里有这位歌手（含别名）又有别人的歌（「A & B」「A feat. B」等），整个曲库里找
    @MainActor static func collabs(_ raw: String) -> [MusicTrack] {
        let name = ArtistAlias.canon(raw)
        var mine = ArtistAlias.shared.names(of: name)
        mine.insert(name.lowercased())
        var seen = Set<String>()
        // 1.23.222 ARTISTS 多值标签优先；按分隔符拆的，拆出的名字都得是库里已有的歌手 / 别名（整体乐队名不拆）
        let known = ArtistAlias.knownNames(MusicStore.shared.albums.map(\.artist))
        return MusicStore.shared.tracks.filter { t in
            var ns: Set<String>
            if let a = t.artistsTag, a.count > 1 {
                ns = Set(a.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }).union([t.artist.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)])
            } else {
                ns = MusicStore.artistNames(t.artist)
                guard ns.count >= 3, ArtistAlias.isTrueCollab(t.artist, known: known) else { return false }
            }
            guard ns.count >= 3 else { return false }   // 真有两个以上歌手
            // 「아이유 (IU)」：括号外和括号里都算名字
            for n in ns where n.contains("(") || n.contains("（") {
                let bits = n.components(separatedBy: CharacterSet(charactersIn: "()（）")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if bits.count > 1 { ns.formUnion(bits) }
            }
            guard !ns.isDisjoint(with: mine) else { return false }
            // 去掉整串和自己的名字，还剩别人才算合作
            let others = ns.subtracting(mine).subtracting([t.artist.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)])
            return !others.isEmpty && seen.insert(t.title.lowercased() + "|" + t.artist.lowercased()).inserted
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

}

struct MusicArtistView: View {
    var name: String
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var fav = FavoriteManager.shared
    @State private var tint: UIColor?
    /// 多选：歌曲存歌曲 id，专辑存 "album:" + 专辑 id
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @ObservedObject private var del = MusicDeleteCenter.shared
    private func flip(_ k: String) { if picked.contains(k) { picked.remove(k) } else { picked.insert(k) } }
    private func sel(_ t: MusicTrack) -> MusicSelect {
        MusicSelect(on: selecting, picked: picked.contains(t.id), toggle: { flip(t.id) }, begin: { picked = [t.id]; selecting = true })
    }
    private func pickedTracks(_ albums: [MusicAlbum]) -> [MusicTrack] {
        var seen = Set<String>()
        var out: [MusicTrack] = []
        for a in albums {
            let whole = picked.contains("album:" + a.id)
            for t in a.tracks where (whole || picked.contains(t.id)) && seen.insert(t.id).inserted { out.append(t) }
        }
        return out
    }

    /// 1.23.25 仿 Apple Music：热门歌曲 / 专辑 / 单曲·EP 三个分段
    @State private var photo: String?
    // 1.23.252 补 歌手页 Cinematic：滚动位置放独立小对象（只有背景 / 顶栏读它，整页不跟着每帧重算）；模糊背景按图片缓存
    @State private var scroll = ArtistHeaderScroll()
    /// 1.23.252 补 这位歌手的主色（来自顶部大图：遮罩 / 底部渐变 / 播放键颜色），按歌手 ID 另存缓存
    @State private var palette: AlbumPalette?
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 本页实例标记：页里的 zoom 来源 id 带上它，栈里同一位歌手的页面出现两次也不会有两个同 id 的来源
    @State private var scope = String(UUID().uuidString.prefix(6))

    @ObservedObject private var alias = ArtistAlias.shared
    @State private var merging = false
    @State private var photoPick = false
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize

    /// 1.23.252 补 推入时就用已缓存的照片地址（第一帧就是歌手照，不从专辑封面换过去），并预取模糊背景 + 主色
    init(name: String) {
        self.name = name
        let canon = ArtistAlias.canon(name)
        let p = ArtistPhotoStore.cachedPhoto(canon)
        _photo = State(initialValue: p)
        let hero = ArtistPhotoStore.hiRes(p ?? MusicArtistData.albums(canon).first?.cover)
        AlbumLook.prefetch(hero)
        ArtworkPrefetch.hero(hero)       // 1.23.252 补
    }

    var body: some View {
        let name = ArtistAlias.canon(self.name)
        let albums = MusicArtistData.albums(name)
        let all = albums.flatMap(\.tracks)
        let songs = MusicArtistData.songs(albums)
        // 6 首及以下算单曲 / EP，其余算专辑
        let full = albums.filter { $0.tracks.count > 6 }
        let small = albums.filter { $0.tracks.count <= 6 }
        let videos = store.mvs(artist: name)
        let collabs = MusicArtistData.collabs(name)
        let latest = albums.first
        let w = Device.windowSize.width
        // 1.23.297 头图收至约屏高 38%（旧 w*1.25 铺太满，整页被封面棕色吞掉）
        let heroH = min(max(Device.windowSize.height * 0.38, 300), 430)
        let heroCover = photo ?? latest?.cover
        // 1.23.252 补 歌手照用能拿到的最高清版本（Deezer 1800px，拿不到退回原地址）；先显示已缓存的普通版
        let heroHi = ArtistPhotoStore.hiRes(heroCover)
        let lookAlias = MusicZoom.artistLookKey(name)
        let accent = palette?.accent ?? CoverTint.vivid(tint)
        let spellings = alias.spellings(of: name)
        ZStack(alignment: .top) {
            // 背景：黑底 → 高清歌手照小模糊图 → 主色 / 黑渐变遮罩；换图 0.5 秒交叉淡入，只随滚动 0.2x 平移
            ArtistParallaxBackdrop(scroll: scroll) {
                BackgroundCrossfade(key: heroHi ?? "", fallback: heroCover, interim: [heroCover ?? "", lookAlias], alias: lookAlias, cinematic: true, navy: true) { l in
                    withAnimation(.easeInOut(duration: MusicMotion.crossfade)) { palette = l.pal }
                }
            }
            // 1.23.297 整页底深蓝紫 + 粉/蓝光晕：头图区透出歌手照，往下强渐隐到深蓝紫，
            // 封面棕色只留在头图区（真机整页棕黄浑浊）
            ZStack {
                LinearGradient(stops: [.init(color: MusicHomePalette.baseDeep.opacity(0.30), location: 0),   // 1.23.309 头图顶部加深，亮图上状态栏/圆钮可读
                                       .init(color: MusicHomePalette.base.opacity(0.30), location: 0.22),
                                       .init(color: MusicHomePalette.base.opacity(0.45), location: 0.38),
                                       .init(color: MusicHomePalette.baseDeep.opacity(0.72), location: 0.50),
                                       .init(color: MusicHomePalette.baseDeep.opacity(0.88), location: 0.60),
                                       .init(color: MusicHomePalette.baseDeep.opacity(0.97), location: 1)],   // 1.23.299 多段平滑，无横带
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [MusicHomePalette.neonPinkPurple.color.opacity(0.20), .clear],   // #D94FD8
                               center: UnitPoint(x: 0.02, y: 0.42), startRadius: 0, endRadius: 300)
                RadialGradient(colors: [MusicHomePalette.blue.color.opacity(0.16), .clear],   // #2456E6
                               center: UnitPoint(x: 0.98, y: 0.62), startRadius: 0, endRadius: 320)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        if wideArtist {
            HStack(alignment: .top, spacing: 8) {
                ScrollView {
                    VStack(spacing: 0) {
                        artistPhoto(heroHi, heroCover, side: artistLeftW - 56).padding(.top, 16)
                        artistHead(name: name, all: all, accent: accent).padding(.top, 18)
                        if let a = latest { artistLatest(a) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 120)
                }
                .scrollIndicators(.hidden)
                .frame(width: artistLeftW)
                ScrollView {
                    artistSections(name: name, songs: songs, full: full, small: small, collabs: collabs, videos: videos, spellings: spellings, w: w)
                        .padding(.bottom, 120)
                }
                .frame(maxWidth: .infinity)
            }
        } else {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // 1.23.111 仿 Apple Music 歌手页：大头图 → 最新发行 → 歌曲排行 → 专辑 / 单曲与 EP / 参与作品 / MV
                MusicCoverFill(cover: heroHi, fallback: heroCover, hiRes: true)
                    .frame(width: w, height: heroH)
                    .clipped()
                    // 1.23.132 底部渐隐到毛玻璃背景（不再盖一块纯色）
                    .mask(LinearGradient(stops: [.init(color: .white, location: 0), .init(color: .white, location: 0.55), .init(color: .white.opacity(0.72), location: 0.78), .init(color: .white.opacity(0.32), location: 0.92), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))   // 1.23.299 多段平滑渐隐，中段无斜率突变横带
                    .modifier(ArtistParallaxHero(height: heroH))   // 1.23.252 补 0.5x 视差 + 1.0→0.85 缩小 + 淡出，下拉最多放大 1.15x
                artistHead(name: name, all: all, accent: accent)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16).padding(.top, -104)

                // 1.23.279 参考图 15：最新发行（左）| 常听歌曲（右，每页 4 首，可横滑翻页）
                artistDuo(latest, songs: songs, name: name, all: all, w: w)
                artistSections(name: name, songs: songs, full: full, small: small, collabs: collabs, videos: videos, spellings: spellings, w: w, skipSongs: true)
            }
            .padding(.bottom, 132)
        }
        .ignoresSafeArea(edges: .top)
        .onScrollGeometryChange(for: CGFloat.self) { g in
            (g.contentOffset.y + g.contentInsets.top).rounded()
        } action: { _, y in
            scroll.update(y, hero: heroH)
        }
        }
            // 顶栏毛玻璃：按滚动距离从透明连续过渡到毛玻璃（只读 scroll.glass）
            ArtistTopGlass(scroll: scroll)
        }
        .environment(\.colorScheme, .dark)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                LockedMenu {
                    if !all.isEmpty { TrackMenu(tracks: all, onSelect: { picked = []; selecting = true }) }
                    // 1.23.49 中英文名合并
                    Section {
                        Button { photoPick = true } label: { Label("更换歌手照片…", systemImage: "photo.on.rectangle") }
                        Button { merging = true } label: { Label("合并到其他歌手…", systemImage: "person.2") }
                        // 1.23.62 地区分类：这位歌手（含合并的别名）整体改
                        RegionPickMenu(current: MusicRegions.shared.manualTag(artist: name)) { MusicRegions.shared.setArtist(name, $0) }
                        let al = alias.aliases(of: name)
                        if !al.isEmpty {
                            Button(role: .destructive) { alias.split(name) } label: {
                                Label("取消合并（\(al.joined(separator: "、"))）", systemImage: "person.2.slash")
                            }
                        }
                    }
                } label: { Image(systemName: "ellipsis") }
            }
        }
        .toolbar {
            // 1.23.252 补 收起后的顶栏：32pt 圆头像 + 小名字；大播放键滚出后出现小播放键（同一个播放动作）。始终占位，返回 / ⋯ 不移动
            ToolbarItem(placement: .principal) {
                ArtistTitleChip(scroll: scroll, name: ArtistAlias.display(name), cover: heroCover, tint: accent, canPlay: !all.isEmpty) { player.play(all) }
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .hideTopEdge()
        .task(id: name) { photo = await ArtistPhotoStore.photo(ArtistAlias.canon(name)) }
        .sheet(isPresented: $merging) { ArtistMergeSheet(name: name) }
        .sheet(isPresented: $photoPick) { ArtistPhotoSheet(name: ArtistAlias.display(name)) { u in ArtistPhotoStore.set(ArtistAlias.canon(name), u); photo = u } }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                MusicSelectBar(count: pickedTracks(albums).count, busy: del.busy,
                               disabledReason: store.scanning != nil ? "正在扫描或读取标签，完成后才能删除" : nil,
                               onCancel: { selecting = false; picked = [] },
                               onAll: { picked = Set(albums.map { "album:" + $0.id }) },
                               onDelete: { MusicDeleteCenter.shared.request(pickedTracks(albums)) { selecting = false; picked = [] } })
            }
        }
        .task(id: latest?.cover) { tint = await CoverTint.color(latest?.cover) }
        .onAppear { if !shown { shown = true } }
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.system(size: 18.5, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 7)
    }

    /// 歌曲横向分页：每列 4 首，一屏一列
    private func trackPager(_ list: [MusicTrack], all: [MusicTrack]) -> some View {
        let cols = stride(from: 0, to: list.count, by: 4).map { Array(list[$0..<min($0 + 4, list.count)]) }
        let gap: CGFloat = cols.count > 1 ? 48 : 16
        // 1.23.275 iPad：一列最宽 520（原来按整个窗口宽，iPad 上一列会拉得很长）；手机照旧
        let colW: CGFloat = hSize == .regular ? min(artistAvail - gap, 520) : Device.windowSize.width - gap
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 8) {
                ForEach(cols.indices, id: \.self) { c in
                    VStack(spacing: 0) {
                        ForEach(cols[c]) { t in
                            MusicCardRow(track: t, number: nil, showAlbum: true, select: sel(t)) {
                                player.play(all, start: all.firstIndex { $0.id == t.id } ?? 0)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .musicGlass(20)       // 1.23.297 每列一张真 Liquid Glass 卡
                    .frame(width: colW, alignment: .top)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 4)
        }
        .scrollTargetBehavior(.viewAligned)
    }

    /// 专辑 / 单曲与 EP：一排玻璃相框封面（参考图 15：一屏约 4 张，名字 +（年份））
    private func albumRow(_ list: [MusicAlbum], _ row: String) -> some View {
        let base: CGFloat = hSize == .regular ? artistAvail : Device.windowSize.width
        let side: CGFloat = min(max(floor((base - 32 - 3 * 12) / 4) - 10, 68), 80)   // 1.23.297 参考图 4 列小封面
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(list) { a in
                    let tile = VStack(spacing: 2) {
                        MusicCover(cover: a.cover, corner: 10, gen: (a.title, a.artist))
                            .frame(width: side, height: side)
                            .musicZoomSource(a.id, row: row, corner: 10)
                            .musicCoverRim(10)
                            .overlay(alignment: .topTrailing) {
                                if selecting { MusicCheck(on: picked.contains("album:" + a.id)).padding(6).background(Circle().fill(.black.opacity(0.35)).padding(4)) }
                            }
                            .musicLGFrame(10, inset: 5, live: true)
                            .padding(.bottom, 4)
                        Text(a.title.isEmpty ? "未知专辑" : a.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Text(a.year.map { "(\($0))" } ?? "\(a.tracks.count) 首")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                    }
                    .frame(width: side + 10)
                    if selecting {
                        Button { flip("album:" + a.id) } label: { tile }.buttonStyle(.plain)
                    } else {
                        NavigationLink(value: MusicZoom.route(a.id, row)) { tile }
                            .buttonStyle(.plain)
                            .lockedContextMenu { MusicAlbumMenu(album: a, onSelect: { picked = ["album:" + a.id]; selecting = true }) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
    }

    // MARK: 1.23.279 最新发行 | 常听歌曲（手机）

    @ViewBuilder private func artistDuo(_ latest: MusicAlbum?, songs: (list: [MusicTrack], played: Bool), name: String, all: [MusicTrack], w: CGFloat) -> some View {
        let inner: CGFloat = max(0, w - 32)
        let leftW: CGFloat = min(155, floor(inner * 0.44))   // 1.23.298 最新发行卡宽约 155
        let rightW: CGFloat = latest == nil ? inner : inner - leftW - 10
        GlassGroup(spacing: 10) {
        HStack(alignment: .top, spacing: 10) {
            if let a = latest {
                VStack(alignment: .leading, spacing: 8) {
                    Text("最新发行").font(.system(size: 18.5, weight: .bold)).lineLimit(1).frame(minHeight: 28)
                    latestCard(a, width: leftW)
                }
                .frame(width: leftW, alignment: .leading)
            }
            if !songs.list.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(songs.played ? "常听歌曲" : "热门歌曲").font(.system(size: 18.5, weight: .bold)).lineLimit(1)
                        Spacer(minLength: 4)
                        NavigationLink(value: MusicRoute.artistSongs(MusicEntity.artistID(name))) { MusicLGSeeAll() }
                            .buttonStyle(.plain)
                    }
                    .frame(minHeight: 28)
                    songPages(Array(songs.list.prefix(20)), all: songs.list, width: rightW)
                }
                .frame(width: rightW, alignment: .leading)
            }
        }
        }
        .padding(.horizontal, 16).padding(.top, 14)
        .musicStagger(shown, 3, reduceMotion)
    }

    private func latestCard(_ a: MusicAlbum, width: CGFloat) -> some View {
        let side: CGFloat = max(60, width - 20)
        return NavigationLink(value: MusicZoom.route(a.id, "latest#" + scope)) {
            VStack(spacing: 4) {
                MusicCover(cover: a.cover, size: side, corner: 12, gen: (a.title, a.artist))
                    .musicZoomSource(a.id, row: "latest#" + scope, corner: 12)
                    .musicCoverRim(12)
                    .musicLGFrame(12, inset: 5)
                    .padding(.bottom, 6)
                Text(a.title.isEmpty ? "未知专辑" : a.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(a.year.map { String($0) } ?? "\(a.tracks.count) 首歌曲").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
            }
            .padding(.vertical, 8).padding(.horizontal, 8)
            .frame(width: width)
            .background {
                // 1.23.297 玻璃相框：半透明深色真玻璃 + 粉色高光边辉光（旧版粉 tint 太重像实心粉）
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 20, style: .continuous),
                                  tint: MusicGlassTone.pink.opacity(0.16), clear: true, glow: true)
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(LinearGradient(colors: [Color(red: 1, green: 0.45, blue: 0.85).opacity(0.55),
                                                            Color.white.opacity(0.15),
                                                            Color(red: 0.40, green: 0.65, blue: 1).opacity(0.35)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    }
            }
        }
        .buttonStyle(.plain)
        .lockedContextMenu { MusicAlbumMenu(album: a, onSelect: { picked = ["album:" + a.id]; selecting = true }) }
    }

    /// 每页 4 首，横滑翻页（原来的歌曲横向分页照旧，只是放进右栏）
    private func songPages(_ list: [MusicTrack], all: [MusicTrack], width: CGFloat) -> some View {
        let cols = stride(from: 0, to: list.count, by: 4).map { Array(list[$0..<min($0 + 4, list.count)]) }
        let top: Double = Double(list.map { user.plays[$0.id] ?? 0 }.max() ?? 0)
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(cols.indices, id: \.self) { c in
                    VStack(spacing: 6) {
                        ForEach(cols[c]) { t in
                            ArtistSongMini(track: t, plays: user.plays[t.id] ?? 0, top: top, select: sel(t)) {
                                player.play(all, start: all.firstIndex { $0.id == t.id } ?? 0)
                            }
                        }
                    }
                    .frame(width: width, alignment: .top)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .frame(width: width)
    }

    private func header(_ title: String, _ route: MusicRoute) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 18.5, weight: .bold))
            Spacer()
            NavigationLink(value: route) { MusicLGSeeAll() }
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 7)
    }

    // MARK: 1.23.275 抽出来的分块（手机单栏 / iPad 宽屏两栏共用）

    private func artistHead(name: String, all: [MusicTrack], accent: Color) -> some View {
        VStack(spacing: 12) {
            // 1.23.297 名字 34 居中 + 下方渐隐暗罩（真机名字压封面文字看不清）；随滚动连续缩小淡出
            Text(ArtistAlias.display(name)).font(.system(size: 34, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.6)
                .multilineTextAlignment(.center).shadow(color: .black.opacity(0.45), radius: 8, y: 2)
                .padding(.horizontal, 18).padding(.vertical, 6)
                .background {
                    Capsule().fill(LinearGradient(colors: [.clear, Color.black.opacity(0.62), .clear],   // 1.23.309 名字暗罩加强（亮头图上白字看不清）
                                                  startPoint: .leading, endPoint: .trailing))
                        .blur(radius: 16)
                }
                .modifier(MusicHeaderTitle())
                .musicStagger(shown, 0, reduceMotion)
            ArtistBlurb(name: name)
                .musicStagger(shown, 1, reduceMotion)
            // 1.23.279 参考图 15：播放（粉色玻璃）/ 随机（无色玻璃）两颗胶囊；右边玻璃圆钮
            // 1.23.291 改为收藏歌手本身（进统一收藏系统，不再逐首收藏全部歌曲）
            GlassGroup(spacing: 10) {
                HStack(spacing: 10) {
                    MusicLGPlayPair(height: 44, fontSize: 15, disabled: all.isEmpty, onPlay: { player.play(all) }, onShuffle: { player.play(all, shuffled: true) })
                    FavoriteButton(isFavorite: fav.isArtistFavorite(MusicEntity.artistID(name)),
                                   size: 18, glass: true, frameSize: 44) {
                        fav.toggleArtist(MusicEntity.artistID(name))
                    }
                }
            }
            .frame(maxWidth: 380)
            .padding(.horizontal, 4)
            .musicStagger(shown, 2, reduceMotion)
        }
    }

    private func artistLatest(_ a: MusicAlbum) -> some View {
        Group {
        sectionTitle("最新发行")
        NavigationLink(value: MusicZoom.route(a.id, "latest#" + scope)) {
            HStack(spacing: 14) {
                MusicCover(cover: a.cover, corner: 10, gen: (a.title, a.artist)).frame(width: 110, height: 110)
                    .musicZoomSource(a.id, row: "latest#" + scope, corner: 10)
                    .musicCoverRim(10)
                VStack(alignment: .leading, spacing: 4) {
                    if let y = a.year { Text(String(y)).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.6)) }
                    Text(a.title.isEmpty ? "未知专辑" : a.title).font(.headline).lineLimit(2)
                    Text("\(a.tracks.count) 首歌曲").font(.subheadline).foregroundStyle(.white.opacity(0.6))
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .modifier(CardBackground())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .lockedContextMenu { MusicAlbumMenu(album: a, onSelect: { picked = ["album:" + a.id]; selecting = true }) }
        }
        .musicStagger(shown, 3, reduceMotion)
    }

    @ViewBuilder private func artistSections(name: String, songs: (list: [MusicTrack], played: Bool), full: [MusicAlbum], small: [MusicAlbum],
                                             collabs: [MusicTrack], videos: [MusicTrack], spellings: [String], w: CGFloat, skipSongs: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 1.23.252 补 下面各分区依次出现：热门歌曲 → 专辑 → 单曲与 EP → 相关艺人 → 其余
            // 歌曲排行：横向分页，每列 4 首
            if !songs.list.isEmpty && !skipSongs {
                Group {
                header(songs.played ? "常听歌曲" : "热门歌曲", .artistSongs(MusicEntity.artistID(name)))
                trackPager(Array(songs.list.prefix(20)), all: songs.list)
                }
                .musicStagger(shown, 4, reduceMotion)
            }
            if !full.isEmpty { Group { header("专辑", .artistAlbums(MusicEntity.artistID(name))); albumRow(full, "albums#" + scope) }.musicStagger(shown, 5, reduceMotion) }
            if !small.isEmpty { Group { sectionTitle("单曲与 EP"); albumRow(small, "singles#" + scope) }.musicStagger(shown, 6, reduceMotion) }
            RelatedArtistsRow(name: name, row: "related#" + scope)
                .musicStagger(shown, 7, reduceMotion)
            if !collabs.isEmpty { Group { sectionTitle("参与作品"); trackPager(Array(collabs.prefix(20)), all: collabs) }.musicStagger(shown, 8, reduceMotion) }
            // MV：曲库/文件源里和这位歌手匹配的视频
            if !videos.isEmpty {
                header("MV", .artistMVs(MusicEntity.artistID(name)))   // 1.23.142 可进全部 MV
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(videos) { MusicMVTile(mv: $0, showArtist: false).frame(width: min(w * 0.7, 320)) }
                    }
                    .padding(.horizontal, 16)
                }
            }
            // 1.23.252 补 同一位歌手在曲库标签里的各种写法（多语言 / 简繁 / 昵称合并后），只展示
            if spellings.count > 1 { ArtistSpellingsBlock(names: spellings) }
            ArtistAboutCard(name: name)   // 1.23.223 歌手简介
        }
    }

    /// iPad 宽屏两栏：左 歌手照（1:1 圆角）+ 名字 / 简介 / 播放键 + 最新发行，右 歌曲 / 专辑 / 单曲 / 相关 / MV / 简介（各自滚动）
    private var wideArtist: Bool { MusicLayout.wide(mWidth, hSize) }
    private var artistLeftW: CGFloat { min(max(mWidth * 0.38, 330), 420) }
    /// 横向歌曲分页一列的可用宽度：宽屏 = 右栏，其余 = 内容宽（手机仍按窗口宽，和原来一样）
    private var artistAvail: CGFloat {
        if wideArtist { return mWidth - artistLeftW }
        return mWidth > 0 ? mWidth : Device.windowSize.width
    }

    private func artistPhoto(_ hi: String?, _ fallback: String?, side: CGFloat) -> some View {
        MusicCoverFill(cover: hi, fallback: fallback, hiRes: true)
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .musicCoverRim(22)
            .shadow(color: .black.opacity(0.4), radius: 18, y: 10)
    }
}

/// 歌手页 › 查看全部歌曲
struct MusicArtistSongsView: View {
    var name: String
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @ObservedObject private var del = MusicDeleteCenter.shared

    var body: some View {
        let songs = MusicArtistData.songs(MusicArtistData.albums(name))
        List { Group {
            Section {
                // 1.23.275 播放 = 粉色玻璃，随机 = 无色玻璃
                HStack(spacing: 12) {
                    Button { player.play(songs.list) } label: { MusicGlassPill(title: "播放", icon: "play.fill", primary: true) }
                    Button { player.play(songs.list, shuffled: true) } label: { MusicGlassPill(title: "随机", icon: "shuffle", primary: false) }
                }
                .buttonStyle(.plain).disabled(songs.list.isEmpty)
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(Array(songs.list.enumerated()), id: \.element.id) { i, t in
                    TrackRow(track: t, showCover: true,
                             select: MusicSelect(on: selecting, picked: picked.contains(t.id),
                                                 toggle: { if picked.contains(t.id) { picked.remove(t.id) } else { picked.insert(t.id) } },
                                                 begin: { picked = [t.id]; selecting = true })) { player.play(songs.list, start: i) }
                }
            } header: {
                if songs.played { Text("按播放次数") }
            }
        }.glassRows() }.glassPage(music: true)
        .navigationTitle(name)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                LockedMenu {
                    TrackMenu(tracks: songs.list, onSelect: { picked = []; selecting = true })
                } label: { Image(systemName: "ellipsis") }
                .disabled(songs.list.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                MusicSelectBar(count: picked.count, busy: del.busy,
                               disabledReason: store.scanning != nil ? "正在扫描或读取标签，完成后才能删除" : nil,
                               onCancel: { selecting = false; picked = [] },
                               onAll: { picked = Set(songs.list.map(\.id)) },
                               onDelete: { MusicDeleteCenter.shared.request(songs.list.filter { picked.contains($0.id) }) { selecting = false; picked = [] } })
            }
        }
    }
}

/// 歌手页 › 查看全部专辑
struct MusicArtistAlbumsView: View {
    var name: String
    @ObservedObject private var store = MusicStore.shared
    /// 1.23.252 补 本页实例标记（栈里同一位歌手的全部专辑页出现两次时，来源 id 不重复）
    @State private var scope = String(UUID().uuidString.prefix(6))
    /// 1.23.275 iPad 适配：按实际内容宽 + 宽度类别排列数（手机仍一行三张；分屏变窄也回到三张）
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize
    private var cols: [GridItem] { MusicLayout.gridColumns(mWidth, hSize) }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: cols, spacing: 18) {
                ForEach(MusicArtistData.albums(name)) { a in
                    NavigationLink(value: MusicZoom.route(a.id, "artistAll#" + scope)) {
                        VStack(alignment: .leading, spacing: 4) {
                            MusicCover(cover: a.cover, gen: (a.title, a.artist))
                                .musicZoomSource(a.id, row: "artistAll#" + scope, corner: 8)
                                .musicCoverRim(8)
                            Text(a.title.isEmpty ? "未知专辑" : a.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            Text([a.year.map { String($0) }, "\(a.tracks.count) 首"].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .padding(.bottom, 90)
        }
        .navigationTitle("\(name) 的专辑")
    }
}

// MARK: - 播放页

/// 系统音量（拖动直接改手机音量）
struct SystemVolumeSlider: UIViewRepresentable {
    var tint: UIColor
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.tintColor = tint
        return v
    }
    func updateUIView(_ v: MPVolumeView, context: Context) { v.tintColor = tint }
}

/// AirPlay / 蓝牙输出选择
struct RoutePickerButton: UIViewRepresentable {
    var tint: UIColor
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = tint
        v.activeTintColor = .systemPink
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) { v.tintColor = tint }
}

/// 1.23.279 播放页顶栏 / 封面尺寸（MusicExpand 的飞行封面落点也读这里）
enum NowPlayingChrome {
    /// 顶栏总高（原来是把手 top 8 + 高 5）
    static let top: CGFloat = 56
    /// 大封面圆角（原 12）
    static let corner: CGFloat = 16
    /// 1.23.301 手机大封面边长：参考图约 240（393 宽 × 0.61），上限 250
    static func cover(_ width: CGFloat) -> CGFloat { min(max(width * 0.56, 170), 232) }   // 1.23.305 播放封面约屏宽 56%（393 宽约 220）
}

struct NowPlayingView: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var fav = FavoriteManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var showQueue = false
    // 1.23.151 只有两态：封面卡 ⇄ 歌词；原 1.23.77：打开播放页直接是大封面 + 播放控制（用户要图二样式）
    // 1.23.252 第四阶段：歌词态放进 MusicExpand（换歌、收起再展开都保留）；这里只读 lyrics，不读展开进度
    private let ex = MusicExpand.shared
    private var showLyrics: Bool { ex.lyrics }
    @Environment(\.nowPlayingInOverlay) private var inOverlay
    @Environment(\.nowPlayingCoverHidden) private var coverHidden
    @State private var tint: UIColor? = CoverTint.cached(MusicPlayer.shared.current?.cover)
    @State private var goto: MusicGoto?
    @State private var scrape: MusicTrack?
    /// 歌词全屏时控制区是否显示（停 4 秒自动收起，点一下再出来）
    @State private var chrome = true
    @State private var cardFrame: CGRect = .zero   // 1.23.151 封面卡在全局坐标的位置
    @State private var rootOrigin: CGPoint = .zero
    @State private var chromeTick = 0
    @State private var lyricsFrame: CGRect = .zero   // 1.23.252 歌词态左上小封面的位置
    /// 1.23.252 封面换歌横滑：封面上显示的这首（先定方向再换，旧的往一边滑走、新的从另一边进来）
    @State private var shown: MusicTrack?
    @State private var slideDir: CGFloat = 1
    @State private var lastIndex = 0
    @State private var pendingDir: CGFloat = 0
    @State private var dragX: CGFloat = 0
    @State private var cardAxis = 0
    /// 1.23.275 iPad：播放页实际大小（分屏 / 台前调度改大小时跟着变）+ 宽度类别，决定是否分两栏
    @State private var box: CGSize = .zero
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        // 歌词全屏固定深色：上面是封面大图，往下融进主色
        // 1.23.32：背景改成放大封面的毛玻璃，统一用浅色字
        let light = false
        let fg: Color = light ? .black : .white
        let fgUI: UIColor = light ? .black : .white
        VStack(spacing: 0) {
            // 1.23.279 参考图 16：左上 ⌄ 玻璃圆钮 +「收起播放页」，右上 ⋯（原来在歌名旁的菜单移到这里，内容不变）
            nowPlayingHeader(fg: fg)
            if let t = player.current, splitWide, radioStation(t) == nil {
                wideLayout(t, fg: fg)
            } else if let t = player.current {
                if let st = radioStation(t) {
                    // 1.23.124 电台：居中台标卡（没台标就按台名生成），没有歌词
                    Spacer(minLength: 12)
                    RadioLogo(station: st, size: min(Device.windowSize.width - 120, 300))
                        .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
                    Spacer(minLength: 12)
                } else if showLyrics {
                    // 1.23.151：歌词态；1.23.252 第四阶段：封面（下面 overlay 那张）缩到左上角、歌名在旁边，下面歌词淡入
                    // 点小封面 / 歌名或歌词空白处回到封面卡；覆盖层里在这一行往下拖收起
                    HStack(spacing: 12) {
                        Color.clear.frame(width: LyricsMiniArt.size, height: LyricsMiniArt.size)   // 1.23.266 56 → 74
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t.title).font(.headline).lineLimit(1)
                            Text([t.artist, t.album].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    // 1.23.266 左边距与歌词行一致（28）；把手下留 24；歌词从小封面下 24 开始
                    .padding(.horizontal, LyricsMiniArt.leading).padding(.top, LyricsMiniArt.top)
                    .padding(.bottom, LyricsMiniArt.below)
                    .contentShape(Rectangle())
                    .onTapGesture { flip(false) }
                    .gesture(collapseDrag, including: inOverlay ? .all : .subviews)
                    .transition(.opacity)
                    LyricsPane(big: true, onActivity: nil, onBlank: { flip(false) })
                        .frame(maxHeight: .infinity).clipped()
                        .transition(.opacity)
                } else {
                    Spacer(minLength: 12)
                    // 占位：真正的封面画在 overlay 里，按这里的位置摆放，切换时平滑放大/缩回
                    coverSlot(NowPlayingChrome.cover(Device.windowSize.width))
                    Spacer(minLength: 12)
                }
                if !showLyrics || RadioStore.isRadio(t) {
                    controlsBlock(t, width: Device.windowSize.width, fg: fg)
                }
            } else {
                Spacer()
                Text("没有在播放").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.bottom, 16)
        .frame(width: Device.windowSize.width)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { s in if s != box { box = s } }
        .overlay(alignment: .topLeading) {
            // 1.23.252 歌词态小封面的位置：一直量着（不占布局，和歌词态那一行的占位重合），切换时封面直接飞到准确位置
            // 1.23.266 修：原来 onGeometryChange 挂在 padding 外面，量到的是「左边距+封面」整块（≈84×83，原点贴屏幕左上），
            // 小封面因此贴死左边、偏大；改为先量封面本身再加 padding
            Color.clear.frame(width: LyricsMiniArt.size, height: LyricsMiniArt.size)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { lyricsFrame = $0; if showLyrics && !splitWide { ex.reportCover($0) } }
                .padding(.leading, LyricsMiniArt.leading).padding(.top, NowPlayingChrome.top + LyricsMiniArt.top)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) { morphCover.opacity(coverHidden ? 0 : 1) }
        .clipped()
        .contentShape(Rectangle())
        // 1.23.252 覆盖层里：封面卡态整页往下拖收起（按钮、进度条、音量条自己的手势优先）；歌词态只在顶部那一行拖
        .gesture(collapseDrag, including: inOverlay && !showLyrics ? .all : .subviews)
        .environment(\.colorScheme, light ? .light : .dark)
        // 1.23.252 背景不再是 sheet 的 presentationBackground：由覆盖层画（NowPlayingBackdrop，模糊封面 + 主色遮罩，换歌交叉淡入）
        .animation(.easeInOut(duration: 0.3), value: chrome)
        .animation(flipSpring, value: showLyrics)
        // 1.23.32：点歌词按钮 / 封面 → 直接整页歌词（不带播放器）；歌词页里点上面封面区域才把播放控制叫出来
        .onChange(of: ex.lyrics) { _, v in
            chrome = !v
            ex.reportCover(v && !splitWide ? lyricsFrame : cardFrame)
        }
        .onAppear { shown = player.current; lastIndex = player.index }
        .onChange(of: player.current?.id) { _, _ in trackChanged() }
        .task(id: player.current?.id) {
            // 1.23.124 没台标的电台：背景用台名生成的颜色，不再是一片灰
            if let c = player.current, RadioStore.isRadio(c), c.cover == nil {
                tint = UIColor(hue: RadioLogo.hue(c.title), saturation: 0.6, brightness: 0.55, alpha: 1); return
            }
            tint = await CoverTint.color(player.current?.cover)
        }
        .sheet(item: $goto) { g in
            NavigationStack {
                MusicRouteView(route: g.route)
                    .navigationDestination(for: MusicRoute.self) { MusicRouteView(route: $0) }
                    .toolbar { ToolbarItem(placement: .topBarLeading) { Button { goto = nil } label: { Image(systemName: "chevron.down") } } }
            }
            .modifier(MusicDeleteHost())
            .modifier(MusicEditHost())
        }
        .sheet(item: $scrape) { MusicScrapeSheet(track: $0) }
        .sheet(isPresented: $showQueue) {
            NavigationStack {
                List { Group {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { i, t in
                        TrackRow(track: t, showCover: true) { player.jump(to: i) }
                    }
                }.glassRows() }.glassPage(music: true)
                .navigationTitle("播放队列")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showQueue = false } } }
            }
            .modifier(MusicDeleteHost())
            .modifier(MusicEditHost())
            .presentationDetents([.medium, .large])
        }
    }

    /// 1.23.279 播放页顶栏：⌄ 收起（覆盖层里收回迷你条；sheet 里关闭）+「收起播放页」，右边 ⋯ 菜单
    private func nowPlayingHeader(fg: Color) -> some View {
        HStack(spacing: 10) {
            Button { if inOverlay { ex.collapse() } else { dismiss() } } label: {
                HStack(spacing: 10) {
                    MusicLGCircle(icon: "chevron.down", size: 44)
                    Text("收起播放页").font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起播放页")
            Spacer(minLength: 8)
            if let t = player.current {
                LockedMenu {
                    TrackMenu(tracks: [t], onGoto: { r in
                        // 1.23.252 补 先收起播放页（共享封面缩回迷你条），再在当前音乐导航栈推入；当前没有音乐页面时退回原来的 sheet
                        if !MusicNav.open(r) { goto = MusicGoto(route: r) }
                    }, onLyrics: { player.searchLyricsOnline() })
                } label: {
                    Image(systemName: "ellipsis").font(.title3.weight(.semibold)).foregroundStyle(fg).frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .musicGlassCircle()
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, NowPlayingChrome.top - 44)
        .frame(height: NowPlayingChrome.top, alignment: .bottom)
    }

    private func poke() { chrome = true; chromeTick += 1 }

    /// 1.23.311 音质胶囊占位（真实数据）：容器格式（文件扩展名）+ 当前解码引擎，
    /// player.quality 读到真实规格（codec/位深/采样率/码率/声道）后自动替换
    private static func qualityFallback(_ t: MusicTrack, engine: String) -> String {
        let ext = t.file.ext.uppercased()
        let codec = ext.isEmpty ? "Audio" : ext
        return engine.isEmpty ? codec : codec + " · " + engine
    }

    /// 封面卡占位（真正的封面画在 overlay 的 morphCover 里，按这里量到的位置摆放）
    private func coverSlot(_ cs: CGFloat) -> some View {
        Color.clear.frame(width: cs, height: cs)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { cardFrame = $0; if !showLyrics || splitWide { ex.reportCover($0) } }
            .contentShape(Rectangle())
            .onTapGesture { flip(splitWide ? !showLyrics : true) }     // 手机：点封面进歌词（原样）；iPad 宽屏：B ⇄ A
            .gesture(cardDrag)   // 1.23.252 左右滑 = 下一首 / 上一首；覆盖层里往下拖收起
    }

    // MARK: 1.23.275 iPad 横屏 / 宽窗口：B（默认，居中单栏）⇄ A（左半 封面 + 控制，右半 完整歌词）

    /// 横屏宽窗口（regular 宽度、窗口宽 ≥ 900 且横向）才用 A / B；竖屏 / 分屏变窄 / 手机 = 原来的单栏（歌词照原样）
    private var splitWide: Bool {
        let sz: CGSize = box == .zero ? Device.windowSize : box
        return hSize == .regular && sz.width >= 900 && sz.width > sz.height
    }

    /// 宽屏两态的切换弹簧（约 0.45 秒）；手机仍是原来的 0.6 秒
    private var flipSpring: Animation {
        splitWide ? .spring(response: 0.45, dampingFraction: 0.86) : .spring(duration: 0.6, bounce: 0.05)
    }

    /// 宽屏封面 / 控制块的宽度 = 半屏；大封面边长
    private func wideMetrics() -> (half: CGFloat, cover: CGFloat) {
        let sz: CGSize = box == .zero ? Device.windowSize : box
        let half: CGFloat = floor(sz.width / 2)
        let cs: CGFloat = max(200, min(half - 112, sz.height * 0.46, 460))
        return (half, cs)
    }

    /// B：只有封面 + 控制这一栏（半屏宽），整行居中；A（ex.lyrics = true）：同一栏（同一个视图，不复制）
    /// 被挤到左半边，右半边歌词淡入。栏本身身份不变，位置变化由同一个弹簧动画过去——效果等同 matchedGeometryEffect，
    /// 但不会同时存在两份进度条 / 音量条（音量条底下是唯一一个 MPVolumeView）
    private func wideLayout(_ t: MusicTrack, fg: Color) -> some View {
        let m = wideMetrics()
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                Spacer(minLength: 12)
                coverSlot(m.cover)
                Spacer(minLength: 12)
                controlsBlock(t, width: m.half, fg: fg)
            }
            .frame(width: m.half)
            if showLyrics {
                LyricsPane(big: true, onActivity: nil, onBlank: nil)
                    .padding(.trailing, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// morphCover 在宽屏时的位置：竖直位置用量到的封面占位（两态一样高），横向按状态算
    /// （B = 页面正中，A = 左半边正中），这样和左移的那一栏在同一个动画里走，不会等量完再跳
    private func wideCardRect(local: CGRect, pageWidth: CGFloat) -> CGRect {
        let m = wideMetrics()
        let cx: CGFloat = showLyrics ? m.half / 2 : pageWidth / 2
        let side: CGFloat = local.width > 1 ? local.width : m.cover
        return CGRect(x: cx - side / 2, y: local.minY, width: side, height: side)
    }

    /// 1.23.275 iPad 适配：歌名 / 进度 / 时间 / 控制键 / 音量 / 功能方块整块抽出来，W = 这一块的宽度
    /// （手机 = 窗口宽，和原来一样；iPad 横屏左半边 = 半宽）。进度条 / 音量条本身一点没改，只是宽度跟着 W
    @ViewBuilder private func controlsBlock(_ t: MusicTrack, width W: CGFloat, fg: Color) -> some View {
        VStack(spacing: 0) {
        // 1.23.279 参考图 16：歌名 / 歌手居中，右边玻璃心（⋯ 菜单移到右上角）
        ZStack {
            VStack(spacing: 4) {
                Text(t.title).font(.system(size: 24, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                Text(RadioStore.isRadio(t) ? (t.artist == "电台" ? "网络电台" : t.artist) : [t.artist, t.album].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 15)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            .padding(.horizontal, 58)
            .frame(maxWidth: .infinity)
            HStack {
                Spacer()
                // 1.23.291 统一收藏按钮（spring 弹跳 + 触觉 + 玻璃圆钮）
                FavoriteButton(isFavorite: fav.isTrackFavorite(t.id),
                               size: 18, glass: true, frameSize: 40) {
                    fav.toggleTrack(t.id)
                }
            }
        }
        .padding(.horizontal, 24)
        if let e = player.error {
            Text(e).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28)
        }
        if RadioStore.isRadio(t) {
            // 1.23.124 电台是直播：不显示进度条和时间，只显示「直播」
            HStack(spacing: 8) {
                Circle().fill(Color.red).frame(width: 8, height: 8)
                Text("直播").font(.subheadline.weight(.semibold))
                if !player.quality.isEmpty { QualityPill(text: player.quality, accent: CoverTint.m3Strong(tint)) }
                Spacer()
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 28).padding(.top, 22).frame(height: 66)
        } else {
        scrubber.padding(.horizontal, 28).padding(.top, 18)
        // 1.23.301 参考图：时间在进度条两端下方（左已播 / 右剩余，拖动时预览），音质胶囊居中在下一行
        MusicClockView { e in
        VStack(spacing: 6) {
            HStack {
                Text(MusicTime.text(scrub ?? e))
                Spacer()
                Text("-" + MusicTime.text(max(0, player.duration - (scrub ?? e))))
            }
            .font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.75))
            // 1.23.311 音质胶囊常驻恢复：数据读到前先显示真实容器格式 + 解码引擎占位，
            // 不再因 player.quality 暂时为空整行消失（真机看着像被取消）；读到后换真实规格
            QualityPill(text: player.quality.isEmpty ? Self.qualityFallback(t, engine: player.engine) : player.quality,
                        accent: MusicGlassTone.pink)
                .frame(maxWidth: .infinity)
        }
        }
        .padding(.horizontal, 28).padding(.top, 4)
        }
        // 1.23.311 播放控制键照参考图：液态玻璃长胶囊（宽约屏宽 63%、高 58），
        // 中间圆形播放钮凸起（直径约屏宽 18%≈72，比胶囊高、上下各鼓出约 7），
        // 左右双三角上一首/下一首；整体通透玻璃 + 高光边，不要粉色实心圆
        ZStack {
            MusicGlassSurface(shape: Capsule(), tint: Color.white.opacity(0.10), clear: true, interactive: true)
                .frame(height: 58)
            HStack(spacing: 0) {
                Button { let id = player.current?.id; pendingDir = -1; player.previous(); if player.current?.id == id { pendingDir = 0 } } label: {
                    Image(systemName: "backward.fill").font(.system(size: 25, weight: .semibold)).foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity).frame(height: 72).contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("上一首")
                Button { player.toggle() } label: {
                    ZStack {
                        if player.loading { ProgressView().tint(.white) } else {
                            Image(systemName: player.playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 30, weight: .semibold)).foregroundStyle(.white)
                                .offset(x: player.playing ? 0 : 2)
                                .contentTransition(.symbolEffect(.replace))
                                .animation(MusicMotion.swap, value: player.playing)
                        }
                    }
                    .frame(width: min(W * 0.18, 76), height: min(W * 0.18, 76))
                    .contentShape(Circle())
                    .background {
                        MusicGlassSurface(shape: Circle(), tint: Color.white.opacity(0.16), clear: true, interactive: true)
                    }
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                }
                .buttonStyle(PressScale())
                .accessibilityLabel(player.playing ? "暂停" : "播放")
                Button { let id = player.current?.id; pendingDir = 1; player.next(); if player.current?.id == id { pendingDir = 0 } } label: {
                    Image(systemName: "forward.fill").font(.system(size: 25, weight: .semibold)).foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity).frame(height: 72).contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("下一首")
            }
            .padding(.horizontal, 6)
        }
        .frame(width: min(W * 0.63, 264), height: 72)
        .padding(.top, 16)
        // 1.23.301 音量：细轨 + 圆 thumb（同进度条）
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill").font(.subheadline)
            M3VolumeBar()
            Image(systemName: "speaker.wave.3.fill").font(.subheadline)
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 28).padding(.top, 14)
        // 1.23.279 参考图 16：歌词 / 输出设备 / 播放模式 三颗玻璃圆钮 +「播放队列」玻璃胶囊（行高 44 不变）
        // 1.23.304 相邻玻璃钮用 GlassEffectContainer 合并折射
        GlassGroup(spacing: 8) {
        HStack(spacing: 0) {
            Button { flip(!showLyrics) } label: {
                Image(systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble").font(.body)
                    .frame(width: 44, height: 44).contentShape(Circle()).musicGlassCircle(showLyrics)
            }
            .accessibilityLabel("歌词")
            Spacer(minLength: 8)
            RoutePickerButton(tint: .white).frame(width: 30, height: 30)
                .frame(width: 44, height: 44).musicGlassCircle()
            Spacer(minLength: 8)
            Button { player.cycleMode() } label: {
                Image(systemName: player.mode.icon).font(.body)
                    .frame(width: 44, height: 44).contentShape(Circle()).musicGlassCircle(player.mode != .order)
            }
            .accessibilityLabel(player.mode.title)
            Spacer(minLength: 8)
            Button { showQueue = true } label: {
                Label("播放队列", systemImage: "list.bullet").font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 16).frame(height: 40).contentShape(Capsule()).musicGlassCapsule()
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(PressScale())
        .padding(.horizontal, 28).padding(.top, 14)
        }
        }
        .frame(width: W)   // 1.23.96 定宽，左右 28pt 边距不再被撑没
        .transition(.opacity)
    }


    // MARK: 1.23.252 封面换歌横滑 / 拖动收起

    /// 换歌：先定方向（下一首从右进、上一首从左进），下一拍再换封面，旧封面按新方向滑走
    private func trackChanged() {
        let n = player.index
        let c = player.queue.count
        var d: CGFloat = n >= lastIndex ? 1 : -1
        if c > 2 {
            if lastIndex == c - 1 && n == 0 { d = 1 } else if lastIndex == 0 && n == c - 1 { d = -1 }
        }
        if pendingDir != 0 { d = pendingDir }
        pendingDir = 0
        lastIndex = n
        slideDir = d
        DispatchQueue.main.async {
            withAnimation(.spring(duration: 0.42, bounce: 0.08)) {
                shown = MusicPlayer.shared.current
                dragX = 0
            }
        }
    }

    /// 播放页往下拖：交给 MusicExpand（手指跟着走，松手过 35% 或快速下划就收起，否则弹回）
    private var collapseDrag: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { v in if inOverlay { ex.dragChanged(v.translation) } }
            .onEnded { v in if inOverlay { ex.dragEnded(v) } }
    }

    /// 大封面：横向拖 = 封面跟手，松手过 22% 或快速甩 → 下一首 / 上一首；竖向 = 拖动收起
    private var cardDrag: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { v in
                if cardAxis == 0 { cardAxis = abs(v.translation.width) > abs(v.translation.height) ? 1 : 2 }
                if cardAxis == 1 { dragX = v.translation.width }
                else if inOverlay { ex.dragChanged(v.translation) }
            }
            .onEnded { v in
                defer { cardAxis = 0 }
                if cardAxis == 2 { if inOverlay { ex.dragEnded(v) }; return }
                guard cardAxis == 1 else { return }
                let W = Device.windowSize.width
                let dx = v.translation.width, pdx = v.predictedEndTranslation.width
                let before = player.current?.id
                if dx < -W * 0.22 || pdx < -W * 0.5 {
                    pendingDir = 1; player.next()
                } else if dx > W * 0.22 || pdx > W * 0.5 {
                    pendingDir = -1; player.previous()
                } else {
                    withAnimation(.spring(duration: 0.35, bounce: 0.1)) { dragX = 0 }
                    return
                }
                // 没换成（到头了 / 上一首只是回到开头）：封面弹回
                if player.current?.id == before {
                    pendingDir = 0
                    withAnimation(.spring(duration: 0.35, bounce: 0.1)) { dragX = 0 }
                }
            }
    }

    /// 1.23.151 封面卡 ⇄ 歌词，两态来回；封面缓慢放大/缩回，标题控件与歌词交叉淡入淡出
    private func flip(_ lyrics: Bool) {
        withAnimation(flipSpring) { ex.lyrics = lyrics }
    }

    /// 唯一一张封面：封面卡态在卡片位置、圆角 12；1.23.252 第四阶段：歌词态缩到左上角小封面（歌名旁边），
    /// 原 1.23.151/244 歌词态是铺满顶部 + 下半段渐隐。换歌时整张卡横滑（歌词态小封面改为淡入淡出），可以左右拖着切歌
    @ViewBuilder private var morphCover: some View {
        if let t = player.current, !RadioStore.isRadio(t) {
            GeometryReader { g in
                let W = Device.windowSize.width
                let o = g.frame(in: .global).origin
                let card = cardFrame == .zero
                    ? CGRect(x: (W - NowPlayingChrome.cover(W)) / 2, y: 120, width: NowPlayingChrome.cover(W), height: NowPlayingChrome.cover(W))
                    : cardFrame.offsetBy(dx: -o.x, dy: -o.y)
                let small = lyricsFrame == .zero
                    ? CGRect(x: LyricsMiniArt.leading, y: 59 + 8 + 5 + LyricsMiniArt.top, width: LyricsMiniArt.size, height: LyricsMiniArt.size)
                    : lyricsFrame.offsetBy(dx: -o.x, dy: -o.y)
                // 1.23.275 iPad 宽屏：一直是大封面（A / B 只是横向位置不同）
                let wide = splitWide
                let lyr = showLyrics && !wide
                let r = wide ? wideCardRect(local: card, pageWidth: g.size.width) : (lyr ? small : card)
                // 同一首只是信息变了（换封面）就用最新的；换歌时先显示旧的那首，下一拍再换（见 trackChanged）
                let disp: MusicTrack = (shown?.id == t.id ? t : (shown ?? t))
                let slide: AnyTransition = lyr
                    ? .opacity
                    : .asymmetric(insertion: .offset(x: slideDir * (W + 40)), removal: .offset(x: -slideDir * (W + 40)))
                ZStack {
                    MusicCoverFill(cover: disp.cover)
                        .overlay { TrackMotionOverlay(track: disp) }   // 1.23.152 有动态封面就播动态封面
                        .frame(width: r.width, height: r.height)
                        .clipShape(RoundedRectangle(cornerRadius: lyr ? 8 : NowPlayingChrome.corner, style: .continuous))
                        .overlay {
                            // 1.23.279 参考图 16：封面玻璃厚边（高光描边 + 内侧一圈淡白）
                            if !lyr {
                                RoundedRectangle(cornerRadius: NowPlayingChrome.corner, style: .continuous)
                                    .stroke(MusicGlassTone.rim, lineWidth: 1.2)
                                RoundedRectangle(cornerRadius: NowPlayingChrome.corner - 3, style: .continuous)
                                    .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
                                    .padding(2)
                            }
                        }
                        .shadow(color: .black.opacity(lyr ? 0.2 : 0.25), radius: lyr ? 6 : 18, y: lyr ? 3 : 8)
                        .position(x: r.midX, y: r.midY)
                        .id(disp.id)
                        .transition(slide)
                }
                .offset(x: lyr ? 0 : dragX)
                .allowsHitTesting(false)
            }
            .ignoresSafeArea()
        }
    }

    /// 粗进度条：按住拖动，松手跳转
    private func radioStation(_ t: MusicTrack) -> RadioStation? {
        guard RadioStore.isRadio(t) else { return nil }
        return RadioStore.shared.stations.first { "radio:" + $0.id.uuidString == t.id }
    }

    /// 1.23.312 恢复之前的 M3 波浪进度条（1.23.128 样式）：已播 = 流动粗波浪，
    /// 空隙 + 竖杠 thumb，未播 = 淡色直线 + 末端圆点；播放时波浪流动、暂停变直。
    /// 保留 301 修好的功能：elapsed 0.25s 更新 + linear 0.3s 插值连续推进不跳秒、
    /// 拖动预览松手 seek、highPriorityGesture 不被整页下拖收起吞掉。
    /// 颜色改白→亮粉渐变已播 / 半透明白未播，不再跟封面同色分不清（301 根因）。
    private var scrubber: some View {
        MusicClockView { e in
            GeometryReader { g in
                let dur = max(player.duration, 1)
                let frac = min(1, max(0, (scrub ?? e) / dur))
                let W = max(g.size.width, 1), x = W * CGFloat(frac)
                let moving = player.playing && scrub == nil
                let gap: CGFloat = 7
                let waveW = max(0, x - gap - 2.5), restX = min(W, x + gap + 2)
                let played = LinearGradient(
                    colors: [Color.white, Color(red: 1, green: 0.31, blue: 0.76)],
                    startPoint: .leading, endPoint: .trailing)
                ZStack(alignment: .topLeading) {
                    TimelineView(.animation(minimumInterval: 1 / 60, paused: !moving)) { tl in
                        let ph = tl.date.timeIntervalSinceReferenceDate
                            .truncatingRemainder(dividingBy: 3600) * 2.4
                        M3Wave(phase: ph, wavelength: 40, amp: moving ? 4 : 0)
                            .stroke(played, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                            .frame(width: waveW, height: 32)
                            .opacity(x - gap > 4 ? 1 : 0)
                    }
                    .frame(width: W, height: 32, alignment: .leading)
                    .animation(.easeInOut(duration: 0.5), value: moving)
                    Capsule().fill(Color.white.opacity(0.25))
                        .frame(width: max(0, W - restX), height: 5)
                        .position(x: restX + max(0, W - restX) / 2, y: 16)
                    Circle().fill(Color.white.opacity(0.55))
                        .frame(width: 5, height: 5)
                        .position(x: W - 2.5, y: 16)
                    Capsule().fill(Color(red: 1, green: 0.31, blue: 0.76))
                        .frame(width: 5, height: scrub == nil ? 24 : 32)
                        .shadow(color: Color(red: 1, green: 0.31, blue: 0.76).opacity(0.55), radius: 5)
                        .position(x: min(max(2.5, x), W - 2.5), y: 16)
                }
                .frame(width: W, height: 32, alignment: .topLeading)
                .clipped()
                .scaleEffect(y: scrub == nil ? 1 : 1.2)
                .frame(height: 32)
                .contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        scrub = Double(min(1, max(0, v.location.x / W))) * dur
                    }
                    .onEnded { _ in
                        if let s = scrub { player.seek(s) }
                        scrub = nil
                    })
                .animation(scrub == nil ? .linear(duration: 0.3) : nil, value: frac)
                .animation(.easeOut(duration: 0.15), value: scrub == nil)
            }
            .frame(height: 34)
        }
    }

}


/// 1.23.312 音量条恢复之前的 M3 样式（1.23.97）：粗胶囊已播 + 空隙 + 竖杠 thumb
/// （拖动变高）+ 未播淡胶囊 + 末端圆点；颜色白→亮粉 / 半透明白，分得清。
/// 读写系统音量（借 MPVolumeView 里的 UISlider），保留 301 修好的功能。
/// 真机「音量条不变」根因：① 观察的通知名 "SystemVolumeDidChange" 不存在，系统音量键变化收不到，
/// 只剩 0.5s 轮询；② MPVolumeView 宿主只有 1×1 且从未 layout，内部 UISlider 可能还没生成，
/// setValue 落空后轮询又把 vol 拉回系统值，拖了等于没拖；③ 拖动手势与整页下拖收起竞争。
/// 修：正确通知名 + 0.25s 轮询 + 宿主给真实尺寸并强制 layout、递归找 slider、
/// 拖动后 1s 内不被轮询拉回、highPriorityGesture。
struct M3VolumeBar: View {
    @State private var vol = Double(AVAudioSession.sharedInstance().outputVolume)
    @State private var drag = false
    @State private var dragEndedAt = Date.distantPast
    private static let host = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 160, height: 40))
    private static var slider: UISlider? {
        host.showsRouteButton = false
        host.layoutIfNeeded()
        func find(_ v: UIView) -> UISlider? {
            if let sl = v as? UISlider { return sl }
            for sub in v.subviews { if let r = find(sub) { return r } }
            return nil
        }
        return find(host)
    }
    var body: some View {
        GeometryReader { g in
            let W = max(g.size.width, 1), x = W * CGFloat(min(1, max(0, vol)))
            let played = LinearGradient(
                colors: [Color.white, Color(red: 1, green: 0.31, blue: 0.76)],
                startPoint: .leading, endPoint: .trailing)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25))
                    .frame(width: max(0, W - x - 10), height: 6)
                    .offset(x: min(W, x + 8))
                Circle().fill(Color.white.opacity(0.55))
                    .frame(width: 5, height: 5)
                    .offset(x: W - 6)
                Capsule().fill(played)
                    .frame(width: max(0, x - 8), height: 6)
                Capsule().fill(Color(red: 1, green: 0.31, blue: 0.76))
                    .frame(width: 5, height: drag ? 30 : 24)
                    .shadow(color: Color(red: 1, green: 0.31, blue: 0.76).opacity(0.55), radius: 5)
                    .offset(x: max(0, x - 2.5))
            }
            .frame(width: W, height: 34, alignment: .leading)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    drag = true
                    vol = Double(min(1, max(0, v.location.x / W)))
                    Self.slider?.setValue(Float(vol), animated: false)
                    Self.slider?.sendActions(for: .valueChanged)
                }
                .onEnded { _ in
                    drag = false
                    dragEndedAt = Date()
                })
            .animation(drag ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: vol)
            .animation(.easeOut(duration: 0.15), value: drag)
        }
        .frame(height: 34)
        .background(VolumeHostView().frame(width: 1, height: 1).opacity(0.01))
        .onReceive(NotificationCenter.default.publisher(
            for: Notification.Name("AVSystemController_SystemVolumeDidChangeNotification"))) { _ in
            syncFromSystem()
        }
        .onReceive(Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()) { _ in
            syncFromSystem()
        }
        .onAppear { vol = Double(AVAudioSession.sharedInstance().outputVolume) }
    }
    /// 系统音量键 / 控制中心改音量时 thumb 跟随；拖动中和刚松手 1s 内不拉回（setValue 生效有延迟）
    private func syncFromSystem() {
        guard !drag, Date().timeIntervalSince(dragEndedAt) > 1 else { return }
        let v = Double(AVAudioSession.sharedInstance().outputVolume)
        if abs(v - vol) > 0.001 { vol = v }
    }
    /// 把共用的 MPVolumeView 挂进视图层级（不在层级里 setValue 不生效，也会弹系统音量 HUD）
    struct VolumeHostView: UIViewRepresentable {
        func makeUIView(context: Context) -> UIView {
            let v = UIView()
            M3VolumeBar.host.showsRouteButton = false
            v.addSubview(M3VolumeBar.host)
            M3VolumeBar.host.layoutIfNeeded()
            return v
        }
        func updateUIView(_ v: UIView, context: Context) {
            if M3VolumeBar.host.superview !== v { v.addSubview(M3VolumeBar.host) }
            M3VolumeBar.host.layoutIfNeeded()
        }
    }
}

/// 1.23.312 恢复 M3 波浪（1.23.128）：等幅正弦，phase 让波向右流动；amp 为 0 时是直线
struct M3Wave: Shape {
    var phase: Double
    var wavelength: CGFloat
    var amp: CGFloat
    var animatableData: CGFloat { get { amp } set { amp = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let mid = r.midY, k = 2 * Double.pi / Double(wavelength)
        var x: CGFloat = 0
        p.move(to: CGPoint(x: 0, y: mid + CGFloat(sin(-phase)) * amp))
        while x < r.width {
            x = min(r.width, x + 1.5)
            p.addLine(to: CGPoint(x: x, y: mid + CGFloat(sin(Double(x) * k - phase)) * amp))
        }
        return p
    }
}

extension View {
    /// 1.23.97 底部功能键：浅色圆角方形底板
    /// 1.23.275 改为液态玻璃方块（开着 = 粉色染色玻璃），尺寸不变
    func m3Square(on: Bool) -> some View {
        frame(width: 54, height: 44)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .background {
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                  tint: on ? MusicGlassTone.pink.opacity(0.55) : nil, glow: on)
            }
    }
}

/// 1.23.98 波形柱高度：按 id 做种子，同一首歌每次一样
enum WaveformBars {
    static func heights(_ id: String, count: Int) -> [CGFloat] {
        var h: UInt64 = 1469598103934665603
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        var out: [CGFloat] = []
        for i in 0..<count {
            h = h &* 6364136223846793005 &+ 1442695040888963407
            let r = CGFloat((h >> 33) % 1000) / 1000
            let env = 0.55 + 0.45 * sin(CGFloat(i) / CGFloat(count) * .pi)
            out.append(max(0.15, min(1, (0.3 + 0.7 * r) * env)))
        }
        return out
    }
}

struct SmoothWave: Shape {
    var phase: Double
    var wavelength: CGFloat
    var amp: CGFloat
    var animatableData: CGFloat { get { amp } set { amp = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let mid = r.midY, k = 2 * Double.pi / Double(wavelength)
        var x: CGFloat = 0
        while x <= r.width {
            let t = Double(x)
            let edge = min(1, min(x, r.width - x) / 18)
            let breathe = 0.8 + 0.2 * sin(phase * 0.35 + t * 0.012)
            let y = sin(t * k - phase) * 0.85 + sin(t * k * 0.5 - phase * 0.6) * 0.15
            let pt = CGPoint(x: x, y: mid + CGFloat(y * breathe) * amp * r.height * edge)
            if x == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            x += 2
        }
        return p
    }
}

/// 1.23.104 Line Waveform：用柱高做振幅的平滑曲线（Catmull-Rom），phase 让线轻微流动
struct LineWaveShape: Shape {
    var levels: [CGFloat]
    var phase: Double
    func path(in r: CGRect) -> Path {
        var p = Path()
        let n = levels.count
        guard n > 1 else { return p }
        let mid = r.midY, step = r.width / CGFloat(n - 1)
        let pts: [CGPoint] = (0..<n).map { i in
            let sign: CGFloat = i % 2 == 0 ? -1 : 1
            let wob = CGFloat(0.85 + 0.15 * sin(phase + Double(i) * 0.7))
            return CGPoint(x: CGFloat(i) * step, y: mid + sign * levels[i] * r.height * 0.46 * wob)
        }
        p.move(to: pts[0])
        for i in 0..<(n - 1) {
            let p0 = pts[max(0, i - 1)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(n - 1, i + 2)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            p.addCurve(to: p2, control1: c1, control2: c2)
        }
        return p
    }
}

/// 1.23.104 Media Control Buttons · Shape Morphing：按下时胶囊变圆角方形并略微变宽
struct MorphPress: ButtonStyle {
    var fill: Color
    var width: CGFloat
    var height: CGFloat
    /// 1.23.252 补 播放 / 暂停键：图标再多一点按下缩放，松手弹簧回弹（外形、位置、尺寸不变）
    var bounce = false
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isPressed
        return configuration.label
            .scaleEffect(bounce && on ? 0.86 : 1)
            .animation(MusicMotion.press, value: on)
            .frame(width: on ? width * 1.08 : width, height: height)
            // 1.23.275 液态玻璃：按封面色染色的玻璃（按下变圆角方形照旧）
            .background {
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: on ? height * 0.28 : height / 2, style: .continuous),
                                  tint: fill.opacity(bounce ? 0.78 : 0.5), glow: bounce)
            }
            .contentShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
            .scaleEffect(on ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: on)
    }
}

/// 1.23.104 Audio Quality Pill Badge：格式实心小胶囊 + 规格文字（「FLAC · 24bit · 96kHz」→ [FLAC] 24bit · 96kHz）
struct QualityPill: View {
    let text: String
    let accent: Color
    var body: some View {
        let parts = text.components(separatedBy: " · ")
        let codec = parts.first ?? text, rest = parts.dropFirst().joined(separator: " · ")
        let lossless = ["FLAC", "ALAC", "WAV", "AIFF", "APE", "WV", "DSD", "PCM"].contains { codec.uppercased().contains($0) }
        // 1.23.126：不再显示「无损」「Hi-Res」字样；格式小胶囊 + 「24-bit · 44.1 kHz · 1,019 kbps」一行
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: lossless ? "waveform" : "music.note").font(.caption2.weight(.bold))
                Text(codec).font(.system(size: 11, weight: .heavy))
            }
            .padding(.horizontal, 7).frame(height: 18)
            .background { MusicGlassSurface(shape: Capsule(), tint: accent.opacity(0.72)) }
            .foregroundStyle(.white)
            if !rest.isEmpty {
                Text(rest).font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .padding(.leading, 3).padding(.trailing, rest.isEmpty ? 3 : 10).frame(height: 26)
        .background { MusicGlassSurface(shape: Capsule()) }      // 1.23.275 液态玻璃
    }
}

/// 1.23.98 播放页按钮：按下时缩放
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

/// 1.23.82 播放页：波浪进度线
struct WaveLine: Shape {
    var amp: CGFloat
    var phase: Double
    var animatableData: CGFloat { get { amp } set { amp = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let mid = r.midY, len: CGFloat = 26
        p.move(to: CGPoint(x: r.minX, y: mid))
        var x = r.minX
        while x <= r.maxX {
            p.addLine(to: CGPoint(x: x, y: mid + amp * CGFloat(sin(Double(x / len) * .pi * 2 - phase))))
            x += 1.5
        }
        return p
    }
}

/// 细颗粒哑光：一次生成的噪点图平铺
struct GrainOverlay: View {
    private static let img: UIImage = {
        let n = 128
        let f = UIGraphicsImageRenderer(size: CGSize(width: n, height: n))
        return f.image { c in
            for y in 0..<n { for x in 0..<n {
                let v = CGFloat.random(in: 0...1)
                UIColor(white: v, alpha: 0.09).setFill()
                c.fill(CGRect(x: x, y: y, width: 1, height: 1))
            } }
        }
    }()
    var body: some View {
        Image(uiImage: Self.img).resizable(resizingMode: .tile).blendMode(.overlay).allowsHitTesting(false)
    }
}

extension View {
    /// 播放页按钮底板：半透明磨砂 + 封面色
    func npGlass(_ tint: UIColor?, deep: Bool, r: CGFloat = 26) -> some View {
        // 1.23.297 播放页按钮底板走真 Liquid Glass（regular + interactive，封面色 tint）
        background {
            MusicGlassSurface(shape: RoundedRectangle(cornerRadius: r, style: .continuous),
                              tint: (deep ? CoverTint.vividDeep(tint) : CoverTint.vivid(tint)).opacity(deep ? 0.60 : 0.28),
                              interactive: true)
        }
    }
}


/// 1.23.110：下拉时顶部海报往上拉伸放大（只在顶端回弹时生效）
struct StretchyHero: ViewModifier {
    var height: CGFloat
    func body(content: Content) -> some View {
        content.visualEffect { c, proxy in
            let y = proxy.frame(in: .scrollView).minY
            let pull = max(0, y)
            return c.scaleEffect(1 + pull / max(height, 1), anchor: .bottom)
        }
    }
}


/// 1.23.111 歌手照片：Deezer 公开接口，按歌手名缓存（找不到也记下，避免反复请求）
enum ArtistPhotoStore {
    // 1.23.133 换新 key：旧缓存里有按名字模糊匹配配错的照片，作废重查；手动换的单独存，不会被清
    private static let key = "artist.photo.cache2"
    private static let manualKey = "artist.photo.manual"
    // 1.23.302 内存缓存：歌手列表 649 格每格都要查已缓存歌手照，原来每查一次就把
    // UserDefaults 整个字典拷贝出来，长列表滚动会卡；改只读一次进内存，写入时同步更新
    nonisolated(unsafe) private static var memManual: [String: String]?
    nonisolated(unsafe) private static var memCache: [String: String]?
    private static let memLock = NSLock()
    private static func manualMap() -> [String: String] {
        memLock.lock(); defer { memLock.unlock() }
        if let m = memManual { return m }
        let m = UserDefaults.standard.dictionary(forKey: manualKey) as? [String: String] ?? [:]
        memManual = m; return m
    }
    private static func cacheMap() -> [String: String] {
        memLock.lock(); defer { memLock.unlock() }
        if let m = memCache { return m }
        let m = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        memCache = m; return m
    }
    @MainActor static func photo(_ name: String) async -> String? {
        if let m = manualMap()[name] { return m }
        var map = cacheMap()
        if let v = map[name] { return v.isEmpty ? nil : v }
        let names = MusicCoverSearch.wanted(name)
        let store = MusicStore.shared
        let albums = Set(store.artists.filter { names.contains(MusicCoverSearch.norm($0.name)) || ArtistAlias.canon($0.name) == name }
            .flatMap(\.albums).map { MusicCoverSearch.norm($0.title) }.filter { !$0.isEmpty })
        let hit = await MusicCoverSearch.verifiedArtistPhoto(names: names, albums: albums)
        map[name] = hit?.absoluteString ?? ""
        memLock.lock(); memCache = map; memLock.unlock()
        UserDefaults.standard.set(map, forKey: key)
        return hit?.absoluteString
    }
    /// 1.23.252 补 已缓存的照片地址（同步，不联网）：手动换的优先
    static func cachedPhoto(_ name: String) -> String? {
        if let m = manualMap()[name] { return m }
        let v = cacheMap()[name]
        return v?.isEmpty == false ? v : nil
    }
    /// 1.23.252 补 最高清版本：Deezer 图床 picture_xl 是 1000px，同一路径换成 1800px（图床能给的最大尺寸，2000 会 403；
    /// 原图小于 1800 时图床放大）。拿不到时 MusicCoverFill / BackgroundCrossfade 退回原地址。其他来源原样返回
    static func hiRes(_ url: String?) -> String? {
        guard let u = url else { return nil }
        if u.contains("dzcdn.net/images/artist/"), u.contains("/1000x1000-") {
            return u.replacingOccurrences(of: "/1000x1000-", with: "/1800x1800-")
        }
        return u
    }
    /// 1.23.132 手动换照片
    @MainActor static func set(_ name: String, _ url: String) {
        var map = manualMap()
        map[name] = url
        memLock.lock(); memManual = map; memLock.unlock()
        UserDefaults.standard.set(map, forKey: manualKey)
    }
}

/// 1.23.132 歌手页 ⋯ › 更换歌手照片：搜索 Deezer 歌手图片，点一张就换
struct ArtistPhotoSheet: View {
    let name: String
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var hits: [MusicCoverSearch.Hit] = []
    @State private var loading = false
    private let cols = [GridItem(.adaptive(minimum: 100), spacing: 12)]
    var body: some View {
        NavigationStack {
            ScrollView {
                if loading { ProgressView().padding(.top, 40) }
                else if hits.isEmpty { Text("没有找到图片，换个名字试试").font(.footnote).foregroundStyle(.secondary).padding(.top, 40) }
                LazyVGrid(columns: cols, spacing: 14) {
                    ForEach(hits) { h in
                        Button { if let u = h.url { onPick(u.absoluteString); dismiss() } } label: {
                            VStack(spacing: 6) {
                                MusicCoverFill(cover: h.url?.absoluteString).aspectRatio(1, contentMode: .fill)
                                    .frame(maxWidth: .infinity).clipShape(Circle())
                                Text(h.artist).font(.caption).lineLimit(1).foregroundStyle(.primary)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
            }
            .appBackground()
            .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索歌手图片")
            .onSubmit(of: .search) { Task { await search() } }
            .task { if q.isEmpty { q = name; await search() } }
            .navigationTitle("更换歌手照片").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
    private func search() async { loading = true; hits = await MusicCoverSearch.artistPhotos(q); loading = false }
}
