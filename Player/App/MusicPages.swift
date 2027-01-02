import SwiftUI
import AVKit
import MediaPlayer

// MARK: - 专辑页 / 歌手页 / 播放页（1.22.98 重做）

/// 1.23.447 封面取色已撤：API 兼容保留，一律返回中性海军蓝/白/灰，
/// 不再加载封面算主色；外部调用方（顶部渐隐等）因此也只得到海军蓝
@MainActor
enum CoverTint {
    /// 中性海军蓝 #171937（顶部渐隐压暗后仍是海军蓝）
    private static let navy = UIColor(red: 0.090, green: 0.098, blue: 0.216, alpha: 1)
    static func cached(_ cover: String?) -> UIColor? { navy }
    static func color(_ cover: String?) async -> UIColor? { navy }
    static func vivid(_ c: UIColor?) -> Color { Color(white: 0.85) }
    static func m3Strong(_ c: UIColor?) -> Color { Color(white: 0.32) }
    static func thumb(_ c: UIColor?) -> Color { Color.white }
    static func button(_ c: UIColor?) -> Color { Color(white: 0.35) }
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

/// 1.23.275 玻璃圆钮（已开 = 白色染色玻璃、黑图标，1.23.464 粉删）
struct RoundIcon: View {
    var system: String
    var on = false
    var body: some View {
        Image(systemName: system).font(.title3.weight(.semibold))
            .foregroundStyle(on ? Color.black : Color.white)   // 1.23.464 白圆钮配黑图标
            .frame(width: 50, height: 50)
            .contentShape(Circle())
            .musicGlassCircle(on, tint: MusicGlassTone.accent)
            .accessibilityLabel(IconA11y443.label(system))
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
    @ObservedObject private var job = MusicScrapeJob.shared
    // 935 删死呈现器 pickCover（从未置 true，换封面走 MusicEditCenter.pickCover）：死 sheet 占呈现链
    @State private var shown = false
    @State private var darkArt791 = true   // 791 封面背景明暗（顶栏/迷你条跟随，亮封面黑图标）
    private var ink806: Color { darkArt791 ? .white : .black }   // 806 前景墨色随封面明暗
    @State private var scroll = ArtistHeaderScroll()      // 1.23.252 补 和歌手页同一套滚动 / 收起组件
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selecting = false
    @State private var showMore = false   // 1.23.397 专辑页更多改播客396同款弹窗（原系统菜单）
    @State private var picked: Set<String> = []
    @ObservedObject private var del = MusicDeleteCenter.shared
    @ObservedObject private var regions = MusicRegions.shared   // 1.23.354 你可能也喜欢按地区推荐，分类算好后刷新
    @ObservedObject private var fav606 = FavoriteManager.shared   // 606 专辑详情心形收藏（代码包 .btn.h）
    @State private var likeCache = MusicDerivedCache<[MusicAlbum]>()
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize
    // 745 专辑页背景改用户 ArtworkBackground 取色（播放/主页/常听二级页仍走引擎）
    private var aid: String { job.moved[albumId] ?? albumId }
    private var album935: MusicAlbum? { store.album(aid) }
    private func sel(_ t: MusicTrack) -> MusicSelect {
        MusicSelect(on: selecting, picked: picked.contains(t.id),
                    toggle: { if picked.contains(t.id) { picked.remove(t.id) } else { picked.insert(t.id) } },
                    begin: { picked = [t.id]; selecting = true })
    }

    /// 1.23.252 补 推入时（点封面那一刻）就预取模糊背景 + 主色，背景和 zoom 同步出现
    init(albumId: String, row: String? = nil) {
        self.albumId = albumId
        self.row = row
        // 935 init 不再同步扫专辑+预取（视图 struct 每次父级重绘都 init）：
        // 大图预取改 onAppear 发起，仍在 zoom 途中后台解码
    }

    var body: some View {
        let w = Device.windowSize.width
        let album935 = album935   // 935 专辑只查一次（原 body 内六处 store.album 全表扫）
        // 606 专辑详情代码包 .cov：封面 250×250 居中圆角 20（窄屏收进页边距 16 内）
        let side: CGFloat = min(250, max(w - 32, 176))
        let top: CGFloat = MusicLG.safeTop + 52
        let heroH: CGFloat = top + side
        ZStack(alignment: .top) {
            // 745 背景由下方 .artworkBackground(封面字符串) 提供（不透明兜底，push/zoom 不透主页）。
        if wideAlbum, let a = album935 {
            albumWide(a, heroH: 430)   // 1064 宽屏阈值按封面300+标题块，顶栏小标题不与大标题同屏重复
        } else {
        ScrollView {
            if let a = album935 {
                VStack(spacing: 0) {
                    albumHero(a, side: side, top: top)
                        .modifier(ArtistParallaxHero(height: heroH))
                    albumTitle(a)
                    .padding(.horizontal, 16)
                    albumActions(a)
                    .padding(.horizontal, 16).padding(.top, 18)
                    .musicStagger(shown, 3, reduceMotion)
                    albumTracks(a)
                    .padding(.horizontal, 16).padding(.top, 14)
                    AlbumBlurb(title: a.title, artist: a.artist, ink806: ink806)   // 1.23.223 专辑简介（606 包内无此块，保留真实功能移曲目下）
                        .musicStagger(shown, 4, reduceMotion)
                    albumMore(a)
                    albumLike(a)
                }
                .musicReadable(720)   // 889 iPad 窄窗单栏限宽居中（按钮/曲目卡不再拉满）；手机 compact 原样
                .padding(.bottom, 140)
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
        // 745 用户接入：一行 artworkBackground(封面字符串)，本地封面走 ArtworkManager 真图；
        // colorScheme 由它覆盖，字色用 .primary。
        .foregroundStyle(.primary)
        .artworkBackground(album935?.cover) { dark in
            darkArt791 = dark
            MusicPresence.shared.setDetailLight791(light: !dark)   // 791 亮封面迷你条深字
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .hideTopEdge()
        .toolbar {
            if let a = album935 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMore = true } } label: { Image(systemName: "ellipsis").foregroundStyle(ink806) }.accessibilityLabel("更多")   // 806 顶栏三点随墨色
                }
            }
        }
        .toolbar {
            // 1.23.252 补 收起后的顶栏：32pt 小封面 + 专辑名，按滚动进度淡入（不加新按钮）
            if let a = album935 {
                ToolbarItem(placement: .principal) {
                    ArtistTitleChip(scroll: scroll, name: a.title.isEmpty ? "未知专辑" : ReleaseType886.clean(a.title), cover: a.cover,
                                    tint: .black, canPlay: false, corner: 5) {}
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting, let a = album935 {
                MusicSelectBar(count: picked.count, busy: del.busy,
                               disabledReason: store.scanning != nil ? "正在扫描或读取标签，完成后才能删除" : nil,
                               onCancel: { selecting = false; picked = [] },
                               onAll: { picked = Set(a.tracks.map(\.id)) },
                               onDelete: { MusicDeleteCenter.shared.request(a.tracks.filter { picked.contains($0.id) }) { selecting = false; picked = [] } },
                               ink806: ink806)   // 818 选择条 accent 随封面明暗
            }
        }
        // 933 刮削进度统一走推入页共享胶囊（原专辑页自带 overlay 会与之双胶囊重叠）；
        // 结果改全局 toast（离页也收到），不再只在本页 alert 与 toast 重复弹
        .overlay {
            // 1.23.552 专辑页 ⋯ 统一底部弹窗（原系统 sheet）
            if showMore, let a = album935 {
                MusicAlbumMoreSheet(album: a, onSelect: { picked = []; selecting = true },
                                    onClose: { withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMore = false } })
            }
        }
        .onAppear { if !shown { shown = true }; ArtworkPrefetch.hero(album935?.cover) }   // 935 预取从 init 移到出现时
        // 1.23.252 补 进页 0.6 秒后（zoom 放大完）预取这一排里的相邻专辑（大图 + 背景素材）；页面离开时任务自动取消
        .task(id: aid) {
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            let covers = MusicRowMemory.neighbors(row, albumId).compactMap { MusicStore.shared.album($0)?.cover }
            await ArtworkPrefetch.run(covers)
        }
        // 781 专辑详情是 ArtworkBackground 取色页（非白页）：根部显式清白页标记，
        // 从白页推入也不串色——背景/文字/⋯菜单/选择条/行菜单保持原样（白二级页自挂 whitePage758）
        // 785 只清标记不够：白页浅色环境漏进来，ArtworkBackground 兜底按浅色取
        // 0.88 浅灰（进页闪浅灰、无封面整页浅灰）、顶栏 tint primary 也翻黑。
        // 根部同时清浅色环境回深色：兜底恢复深灰、顶栏白字；封面取色后
        // artworkBackground 仍按封面明暗覆写内容 colorScheme，背景设计不动。
        .environment(\.isWhitePage758, false)
        // 806 不再根部钉死深色环境（会盖过 artworkBackground 的明暗翻字，浅封面曲目行白字压浅卡）；兜底深灰由 ArtworkBackground 自带
        .toolbarColorScheme(darkArt791 ? .dark : .light, for: .navigationBar)   // 791 亮封面顶栏黑图标，不再钉死深色白压浅
        .tint(ink806)   // 818 H7 返回钮随封面/背景明暗翻（浅黑深白），不再吃共享 accent
    }

    // MARK: 1.23.275 抽出来的标题块 / 按钮行 / 曲目卡（手机单栏和 iPad 两栏共用）

    /// 1.23.279 居中封面：圆角 20 + 黑影（606 .cov，无玻璃框/无倒影——978 核：手机与宽屏 albumWide 同款无框，已统一，不另加框；zoom 落点是整页，不受影响）
    private func albumHero(_ a: MusicAlbum, side: CGFloat, top: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: top)
            MusicCoverFill(cover: a.cover, hiRes: true)
                .frame(width: side, height: side)
                .overlay { AlbumMotionOverlay(album: a) }      // 动态封面优先保留（594 认文件名+缓存）
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: Color.black.opacity(0.5), radius: 22, y: 20)   // 606 .cov 阴影 0 20 44 黑 50%
        }
        .frame(maxWidth: .infinity)
    }

    private func albumTitle(_ a: MusicAlbum, wide1062: Bool = false) -> some View {   // 1062 iPad 标题28/歌手17，手机22/16不变
        // 1.23.300 流派只取第一段（真机「K-Pop / 音乐 / 国际流行 / 摇滚」整串太长），元信息一行截断
        let rawGenre: String? = a.tracks.compactMap(\.genre).first { !$0.isEmpty }
        let genre: String? = rawGenre?.components(separatedBy: CharacterSet(charactersIn: "/／、,，")).first?.trimmingCharacters(in: .whitespaces)
        let meta: String = ([genre, a.year.map { String($0) }] + ["\(a.tracks.count) 首", MusicMeta.minutes(a.duration)]).compactMap { $0 }.joined(separator: " · ")
        // 606 .ti 22/800 上距 20 居中；.ar 16/600 上距 6（包内紫 #e9c7ff 按音乐删粉规则改白）；
        // .mt 13 白 55% 上距 6。歌手名带 › 进歌手页（真实跳转）
        return VStack(spacing: 0) {
            AlbumTitle886(rawTitle: a.title, size: wide1062 ? 28 : 22, weight: .heavy, alignment: .center, lineLimit: 2, minScale: 0.7)   // 886 类型胶囊标
                .modifier(MusicHeaderTitle())
                .padding(.top, 20)
                .musicStagger(shown, 0, reduceMotion)
            NavigationLink(value: MusicRoute.artist(MusicEntity.artistID(a.artist))) {
                HStack(spacing: 2) {
                    Text(ArtistAlias.display(a.artist)).font(.system(size: wide1062 ? 17 : 16, weight: .semibold)).foregroundStyle(Color.primary)   // 745
                        .lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.primary)   // 745
                }
                .frame(minHeight: 28).contentShape(Rectangle()).hit44(8)   // 935 查看全部命中补满 44（视觉/布局不变）
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            .musicStagger(shown, 1, reduceMotion)
            Text(meta)
                .font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.55))   // 745
                .lineLimit(1).truncationMode(.tail).multilineTextAlignment(.center)
                .padding(.top, 2)
                .musicStagger(shown, 2, reduceMotion)
        }
    }

    /// 627 用户 CSS：播放全部 .btn-play-all 与收藏 .btn-like 实心白 16%、无描边无玻璃无影、
    /// 高 46 圆角 23、收藏宽 46；随机播放保留白底黑字同高对齐（专辑页专用，不动 597 共用件）
    @ViewBuilder private func albumActions(_ a: MusicAlbum, wide1062: Bool = false) -> some View {   // 1062 iPad 胶囊118x44心44，手机46高不变
        HStack(spacing: 10) {
            albumPill627("随机播放", "shuffle", iconSize: 17, white: true, fixedW1062: wide1062 ? 118 : nil, h1062: wide1062 ? 44 : 46) { player.play(a.tracks, shuffled: true) }
            albumPill627("播放全部", "play.fill", iconSize: 15, white: false, fixedW1062: wide1062 ? 118 : nil, h1062: wide1062 ? 44 : 46) { player.play(a.tracks) }
            heart627(isFavorite: fav606.isAlbumFavorite(a.id), size1062: wide1062 ? 44 : 46) { fav606.toggleAlbum(a.id) }
        }
        .disabled(a.tracks.isEmpty)
        .opacity(a.tracks.isEmpty ? 0.5 : 1)
    }

    private func albumPill627(_ title: String, _ icon: String, iconSize: CGFloat,
                              white: Bool, fixedW1062: CGFloat? = nil, h1062: CGFloat = 46,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: iconSize, weight: .semibold))
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(white ? Color(UIColor.systemBackground) : Color.primary)   // 745 随机钮 primary 底反色字
            .frame(width: fixedW1062).frame(maxWidth: fixedW1062 == nil ? .infinity : nil).frame(height: h1062)
            .contentShape(RoundedRectangle(cornerRadius: h1062 / 2, style: .continuous))
            .background {
                RoundedRectangle(cornerRadius: h1062 / 2, style: .continuous)
                    .fill(white ? Color.primary : Color.primary.opacity(0.12))   // 745
            }
        }
        .buttonStyle(MusicHomeCardPressStyle())
    }

    /// 627 .btn-like：46×46、实心白 16%、无描边无玻璃无影、圆角 23、心 20
    private func heart627(isFavorite: Bool, size1062: CGFloat = 46, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 20))
                .foregroundStyle(Color.primary)   // 745
                .frame(width: size1062, height: size1062)
                .contentShape(RoundedRectangle(cornerRadius: size1062 / 2, style: .continuous))
                .background {
                    RoundedRectangle(cornerRadius: size1062 / 2, style: .continuous)
                        .fill(Color.primary.opacity(0.16))   // 745
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")
    }

    @ViewBuilder private func albumTracks(_ a: MusicAlbum, wide1062: Bool = false) -> some View {   // 1062 iPad 行45歌名15，手机48不变
        let multiDisc = Set(a.tracks.map { $0.disc ?? 1 }).count > 1
        VStack(spacing: 0) {
            ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
                Group {
                if multiDisc, i == 0 || (a.tracks[i - 1].disc ?? 1) != (t.disc ?? 1) {
                    Text("碟 \(t.disc ?? 1)").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)   // 889 字号锁定（原 subheadline 跟系统变）
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
                }
                AlbumTrackRow(track: t, number: t.track ?? (i + 1), select: sel(t), height: wide1062 ? 45 : nil, albumArtist606: a.artist, ink806: ink806) { player.play(a.tracks, start: i) }
                if i < a.tracks.count - 1 {
                    // 627 .track-row + .track-row::before：分割线左 46（14 内边距+20 序号+12 间距）右 14、白 8%
                    Rectangle().fill(ink806.opacity(0.10)).frame(height: 1)   // 806 分割线随墨色
                        .padding(.leading, 46).padding(.trailing, 14)
                }
                }
                .musicRowIn(shown, i, reduceMotion)      // 1.23.252 补 标题块之后逐行出现（每行 0.32 秒，前 12 行错开 30ms）
            }
        }
        // 627 .track-list：平的淡底白 8%、圆角 20、上下内边距 2，无玻璃亮边/高光/描边/阴影
        .padding(.vertical, 2)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(ink806.opacity(0.08))   // 806 曲目卡底随墨色（浅底黑8%灰卡、深底白8%）
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .musicStagger(shown, 4, reduceMotion)
    }

    /// 606 .sec 20/700 上距 26 下距 12 + 查看全部 14 白 50%；.hs 间距 12 页边距 16；
    /// .alb 宽 132 封面圆角 12 阴影黑 35%、名 14/600 上距 8、次行 12 白 55% 上距 2（无玻璃相框）
    @ViewBuilder private func albumRail(title: String, albums: [MusicAlbum], row: String,
                                        seeAll: MusicRoute? = nil, wide1062: Bool = false,
                                        subtitle: @escaping (MusicAlbum) -> String?) -> some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).musicSubSection597()
                    Spacer(minLength: 8)
                    if let seeAll {
                        NavigationLink(value: seeAll) { seeAll606 }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, wide1062 ? 32 : 16).padding(.top, 26).padding(.bottom, 12)   // 1062 iPad 整宽边距32标题20，手机16不变
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: wide1062 ? 15 : 12) {   // 1062 iPad 142x5+15x4=770整宽，手机132/12不变
                        ForEach(albums) { o in
                            NavigationLink(value: MusicZoom.route(o.id, row)) {
                                VStack(alignment: .leading, spacing: 0) {
                                    MusicCover(cover: o.cover, size: wide1062 ? 142 : 132, corner: 12, gen: (o.title, o.artist))
                                        .musicZoomSource(o.id, row: row, corner: 12)
                                        .shadow(color: Color.black.opacity(0.35), radius: 10, y: 8)
                                    AlbumTitle886(rawTitle: o.title, size: 14, weight: .semibold)   // 886
                                        .padding(.top, 8)
                                    if let sub = subtitle(o), !sub.isEmpty {
                                        Text(sub).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.55))   // 745
                                            .lineLimit(1).truncationMode(.tail)
                                            .padding(.top, 2)
                                    }
                                }
                                .frame(width: wide1062 ? 142 : 132, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .albumLongPress807(o)   // 807 长按底部弹窗
                        }
                    }
                    .padding(.horizontal, wide1062 ? 32 : 16)
                }
            }
        }
    }

    /// 606 .sec small：查看全部 14 白 50%
    private var seeAll606: some View {
        HStack(spacing: 2) {
            Text("查看全部")
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
        }
        .font(.system(size: 14)).foregroundStyle(Color.primary.opacity(0.5))   // 745
        .frame(minHeight: 28).contentShape(Rectangle()).hit44(8)   // 935 查看全部命中补满 44（视觉/布局不变）
    }

    /// 1.23.354「更多 XX 的作品」：同一歌手的其他专辑（旧「XX 的专辑」小卡 84 改大卡横滚）
    @ViewBuilder private func albumMore(_ a: MusicAlbum, wide1062: Bool = false) -> some View {
        let others: [MusicAlbum] = MusicArtistData.albums(a.artist).filter { $0.id != a.id }
        albumRail(title: "更多 \(ArtistAlias.display(a.artist)) 的作品", albums: others, row: "albumMore",
                  seeAll: .artistAlbums(MusicEntity.artistID(a.artist)), wide1062: wide1062) { o in
            o.year.map { String($0) }
        }
        .musicStagger(shown, 5, reduceMotion)
    }

    /// 1.23.354「你可能也喜欢」：本地推荐——同地区 +3、同流派 +2、年份接近 +1、本机常听加权；
    /// 排除本专辑与同歌手（同歌手已在「更多作品」），走派生缓存不进滚动帧全库扫描
    @ViewBuilder private func albumLike(_ a: MusicAlbum, wide1062: Bool = false) -> some View {
        albumRail(title: "你可能也喜欢", albums: likeAlbums(a), row: "albumLike", wide1062: wide1062) { o in
            ArtistAlias.display(o.artist)
        }
        .musicStagger(shown, 6, reduceMotion)
    }

    private func likeAlbums(_ a: MusicAlbum) -> [MusicAlbum] {
        let key = MusicLibKey.mix([MusicLibKey.albums(store.albums), regions.regionRevision, user.plays.count, a.id.hashValue])   // 935 key 补专辑指纹/地区版本/播放数（原只有计数，内容变了推荐 stale）
        return likeCache.get(key) {
            let mine = ArtistAlias.canon(a.artist)
            let myTag = regions.tag(album: a)
            let myGenre = Self.genreHead(a)
            let plays = user.plays
            var scored: [(MusicAlbum, Int)] = []
            for o in store.albums where o.id != a.id && ArtistAlias.canon(o.artist) != mine {
                var score = 0
                if let myTag, let t = regions.tag(album: o), t.region == myTag.region { score += 3 }
                if let myGenre, Self.genreHead(o) == myGenre { score += 2 }
                if let y = a.year, let oy = o.year, abs(y - oy) <= 3 { score += 1 }
                guard score > 0 else { continue }
                score += min(o.tracks.reduce(0) { $0 + (plays[$1.id] ?? 0) }, 10)
                scored.append((o, score))
            }
            return scored.sorted {
                if $0.1 != $1.1 { return $0.1 > $1.1 }
                if ($0.0.year ?? 0) != ($1.0.year ?? 0) { return ($0.0.year ?? 0) > ($1.0.year ?? 0) }
                return $0.0.title.localizedStandardCompare($1.0.title) == .orderedAscending
            }.prefix(12).map(\.0)
        }
    }

    /// 流派第一段（小写）：「Pop / 音乐」取 pop，和标题元信息同口径
    private static func genreHead(_ a: MusicAlbum) -> String? {
        let raw: String? = a.tracks.compactMap(\.genre).first { !$0.isEmpty }
        let head = raw?.components(separatedBy: CharacterSet(charactersIn: "/／、,，")).first?
            .trimmingCharacters(in: .whitespaces).lowercased()
        return (head?.isEmpty == false) ? head : nil
    }

    /// iPad 宽屏两栏：左 封面 + 标题 + 按钮 + 简介，右 曲目（各自滚动）；窄屏 / 手机走原来的大海报单栏
    private var wideAlbum: Bool { MusicLayout.wide(mWidth, hSize) }

    /// 1062 iPad 专辑页按预览：单滚动，上左封面300/标题28/歌手17/信息13/胶囊118x44心44 + 右曲目卡（竖屏438/行45/歌名15），
    /// 更多作品+你可能也喜欢整宽排两栏下方（142x5/标题20/边距32），底部140迷你条安全距；横屏同理整宽下方、右栏随宽展开。手机单栏不动。
    private func albumWide(_ a: MusicAlbum, heroH: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 32) {
                    VStack(spacing: 0) {
                        MusicCover(cover: a.cover, size: 300, corner: 20, gen: (a.title, a.artist))
                            .overlay { AlbumMotionOverlay(album: a).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)) }
                            .shadow(color: .black.opacity(0.5), radius: 22, y: 20)
                        albumTitle(a, wide1062: true)
                        albumActions(a, wide1062: true).padding(.top, 18)
                            .musicStagger(shown, 3, reduceMotion)
                    }
                    .frame(width: 300)
                    albumTracks(a, wide1062: true)
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 32).padding(.top, 16)
                AlbumBlurb(title: a.title, artist: a.artist, inset889: 32)
                    .musicStagger(shown, 4, reduceMotion)
                albumMore(a, wide1062: true)
                albumLike(a, wide1062: true)
            }
            .frame(maxWidth: 1200)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 140)   // 1062 迷你条安全距，推荐不被压
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat.self) { g in
            (g.contentOffset.y + g.contentInsets.top).rounded()
        } action: { _, y in
            scroll.update(y, hero: heroH)
        }
    }
}

// MARK: - 专辑页 ⋯ 底部弹窗（1.23.552 统一 MusicSheet552，原系统 sheet）

struct MusicAlbumMoreSheet: View {
    var album: MusicAlbum
    var onSelect: () -> Void
    var onClose: () -> Void
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var offline = MusicOffline.shared
    @ObservedObject private var job = MusicScrapeJob.shared
    @State private var open: String? = nil

    private var tracks: [MusicTrack] { album.tracks }
    private var isRadio: Bool { tracks.contains(where: RadioStore.isRadio) }
    private var allCached: Bool { !tracks.isEmpty && tracks.allSatisfy { offline.isCached($0) } }

    // 1.23.549 专辑页 ⋯ 底部弹窗按用户 HTML 重排：一屏看完不滚动。
    // 去播放/随机（与页面按钮重复）；顶部一排快捷按钮（下一首/加入队列/
    // 加入歌单/缓存）；其余分「专辑信息」「元数据与封面」两组卡，
    // 两个封面入口并成「更换封面 ›」；选择歌曲… 独立一组；
    // 删除单独最底红字。功能与条件同原（电台隐藏编辑/刮削/封面/标签/
    // 移到/删除，全缓存时快捷钮切删除缓存，刮削中切停止刮削）。
    // 552 统一浮动弹窗：圆角 38、左右底距 8、抓手下滑关闭，一屏看完。
    var body: some View {
        MusicSheet552(tint: Color(white: 0.16),   // 745 不再读引擎主色（会是上一页颜色），菜单仍深底
                      glass787: true, onClose: onClose) {
                header549
                quickRow549
                if open == "playlist" { playlistExpand549 }
                if !isRadio {
                    MusicSheetGroupTitle552(text: "专辑信息")
                    MusicSheetGroup552 {
                        MusicSheetRow552(title: "编辑专辑信息", icon: "pencil") { run(.present) { MusicEditCenter.shared.show(.album(album)) } }
                        if let f = tracks.first, MusicStore.shared.kind(of: f) == .music {
                            MusicSheetSep552()
                            MusicSheetRow552(title: "修改分类", icon: "globe.asia.australia", chevron: true, open: open == "region") { withAnimation(.easeInOut(duration: 0.2)) { open = open == "region" ? nil : "region" } }
                            if open == "region" { regionExpand549 }
                        }
                        if let t = tracks.first {
                            MusicSheetSep552()
                            MusicSheetRow552(title: kindTitle(t), icon: kindIcon(t)) { run { markKind(t) } }
                        }
                    }
                    MusicSheetGroupTitle552(text: "元数据与封面")
                    MusicSheetGroup552 {
                        if job.albumId == album.id {
                            MusicSheetRow552(title: "停止刮削", icon: "stop.circle", red: true) { run { job.cancel() } }
                        } else {
                            MusicSheetRow552(title: "刮削整张专辑", icon: "wand.and.stars",
                                             subtitle: job.albumId != nil ? "「\(job.albumTitle933)」正在刮削，完成后可用" : "") {
                                run(.present) { MusicEditCenter.shared.show(.scrapeAlbum(album)) }
                            }
                            .disabled(job.albumId != nil)
                            .opacity(job.albumId != nil ? 0.4 : 1)
                        }
                        if tracks.count == 1, let t = tracks.first {
                            MusicSheetSep552()
                            MusicSheetRow552(title: "逐首刮削…", icon: "magnifyingglass") {
                                run(.present) { MusicEditCenter.shared.show(.scrape(t)) }
                            }
                        } else if !tracks.isEmpty {
                            MusicSheetSep552()
                            MusicSheetRow552(title: "逐首刮削…", icon: "magnifyingglass", chevron: true, open: open == "scrape") { withAnimation(.easeInOut(duration: 0.2)) { open = open == "scrape" ? nil : "scrape" } }
                            if open == "scrape" { scrapeExpand549 }
                        }
                        MusicSheetSep552()
                        MusicSheetRow552(title: "更换封面", icon: "photo.on.rectangle", chevron: true, open: open == "cover") { withAnimation(.easeInOut(duration: 0.2)) { open = open == "cover" ? nil : "cover" } }
                        if open == "cover" {
                            MusicSheetSep552()
                            MusicSheetSubRow552(title: "从相册选择", icon: "photo") { run(.present) { MusicEditCenter.shared.pickCover(album.id) } }
                            MusicSheetSep552()
                            MusicSheetSubRow552(title: "在线找封面", icon: "photo.on.rectangle") {
                                run(.present) { MusicEditCenter.shared.show(.onlineCover(album)) }
                            }
                        }
                        if !tracks.isEmpty {
                            MusicSheetSep552()
                            MusicSheetRow552(title: "重新读取标签", icon: "tag") {
                                let list = tracks
                                let title = "「\(album.title)」"
                                run { readTagsToast933(list, title: title) }
                            }
                        }
                    }
                }
                MusicSheetGroup552 {
                    MusicSheetRow552(title: "选择歌曲…", icon: "checkmark.circle") { run { onSelect() } }
                }
                if !tracks.isEmpty, !isRadio {
                    MusicSheetGroup552(last: true) {
                        MusicSheetRow552(title: "删除 \(tracks.count) 首源文件…", icon: "trash", red: true) {
                            let list = tracks
                            run(.present) { MusicDeleteCenter.shared.request(list) }
                        }
                    }
                }
        }
    }

    private var header549: some View {
        MusicSheetHead552(title: album.title.isEmpty ? "未知专辑" : ReleaseType886.clean(album.title),
                          subtitle: "\(ArtistAlias.display(album.artist)) · \(tracks.count) 首") {
            MusicCover(cover: album.cover, size: 50, corner: 10, gen: (album.title, album.artist))
        }
    }

    private var quickRow549: some View {
        HStack(spacing: 8) {
            MusicSheetQuick552(title: "下一首", icon: "text.insert") { run { MusicPlayer.shared.playNext(tracks) } }
            MusicSheetQuick552(title: "加入队列", icon: "text.append") { run { MusicPlayer.shared.addToQueue(tracks) } }
            MusicSheetQuick552(title: "加入歌单", icon: "text.badge.plus", open: open == "playlist") {
                withAnimation(.easeInOut(duration: 0.2)) { open = open == "playlist" ? nil : "playlist" }
            }
            if allCached {
                MusicSheetQuick552(title: "删缓存", icon: "arrow.down.circle.dotted") {
                    run { tracks.forEach { offline.remove($0) } }
                }
            } else {
                MusicSheetQuick552(title: "缓存", icon: "arrow.down.circle") { run { offline.download(tracks) } }
            }
        }
        .padding(.bottom, 12)
        .disabled(tracks.isEmpty)
        .opacity(tracks.isEmpty ? 0.4 : 1)
    }

    private var playlistExpand549: some View {
        MusicSheetGroup552 {
            ScrollView {
                VStack(spacing: 0) {
                    MusicSheetSubRow552(title: "新建歌单并加入", icon: "plus") {
                        run { user.newPlaylist("新歌单 \(user.playlists.count + 1)", tracks: tracks.map(\.id)) }
                    }
                    ForEach(user.playlists) { p in
                        MusicSheetSep552()
                        MusicSheetSubRow552(title: p.name, icon: "music.note.list") { run { user.add(tracks.map(\.id), to: p.id) } }
                    }
                }
            }
            .frame(maxHeight: 184)
        }
    }

    private var regionExpand549: some View {
        ScrollView {
            VStack(spacing: 0) {
                MusicSheetSep552()
                MusicSheetSubRow552(title: "自动", icon: currentRegion == nil ? "checkmark" : "wand.and.stars") {
                    run { MusicRegions.shared.setAlbum(album.id, nil) }
                }
                ForEach(regionOptions, id: \.code) { t in
                    MusicSheetSep552()
                    MusicSheetSubRow552(title: t.title, icon: currentRegion == t ? "checkmark" : "globe") {
                        run { MusicRegions.shared.setAlbum(album.id, t) }
                    }
                }
            }
        }
        .frame(maxHeight: 184)
    }

    private var scrapeExpand549: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(tracks, id: \.id) { t in
                    MusicSheetSep552()
                    MusicSheetSubRow552(title: t.title.isEmpty ? "未知歌曲" : t.title, icon: "music.note") {
                        run { MusicEditCenter.shared.show(.scrape(t)) }
                    }
                }
            }
        }
        .frame(maxHeight: 220)
    }

    private var currentRegion: RegionTag? { MusicRegions.shared.manualTag(album: album.id) }
    private var regionOptions: [RegionTag] {
        var o = [RegionTag(.cpop), RegionTag(.cpop, .mandarin), RegionTag(.cpop, .cantonese)]
        o += MusicRegion.allCases.filter { $0 != .cpop }.map { RegionTag($0) }
        return o
    }

    private func kindTitle(_ t: MusicTrack) -> String {
        MusicStore.shared.kind(of: t) == .music ? "移到有声书" : "移到音乐"
    }
    private func kindIcon(_ t: MusicTrack) -> String {
        MusicStore.shared.kind(of: t) == .music ? "book" : "music.note"
    }
    private func markKind(_ t: MusicTrack) {
        let folderMusic = MusicStore.shared.folderKind(of: t) == .music
        if MusicStore.shared.kind(of: t) == .music {
            BookPrefs.shared.update(t.albumKey) { $0.asMusic = false; $0.asBook = folderMusic }
        } else {
            BookPrefs.shared.update(t.albumKey) { $0.asBook = false; $0.asMusic = !folderMusic }
        }
    }

    private func run(_ kind941: MusicDelayedRun935.Kind941 = .data, _ action: @escaping () -> Void) {
        onClose()
        // 941 宿主=本专辑弹窗：呈现类同宿主最新胜出，数据类（加歌单/缓存/改地区）必执行不被吞
        MusicDelayedRun935.schedule(host: "albumMore." + album.id, kind: kind941, delay: 0.35) { action() }
    }

}

// MARK: - 歌手页

enum MusicArtistData {
    // 935 派生缓存：歌手详情/专辑页 body 每帧调用，原每次全歌手表查找+排序、
    // collabs 每次全曲库扫+knownNames 重建。按曲库指纹+歌手名缓存，库变自动失效。
    @MainActor private static var albumsCache935: [String: (key: Int, value: [MusicAlbum])] = [:]
    @MainActor private static var collabsCache935: [String: (key: Int, value: [MusicTrack])] = [:]

    /// 新专辑在前（没年份的放后面）
    @MainActor static func albums(_ raw: String) -> [MusicAlbum] {
        let name = ArtistAlias.canon(raw)
        let key = MusicLibKey.mix([MusicLibKey.albums(MusicStore.shared.albums), name.hashValue])
        if let hit = albumsCache935[name], hit.key == key { return hit.value }
        let value = (MusicStore.shared.artists.first { $0.name == name }?.albums ?? []).sorted {
            switch ($0.year, $1.year) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
        if albumsCache935.count > 64 { albumsCache935.removeAll() }
        albumsCache935[name] = (key, value)
        return value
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
        let key935 = MusicLibKey.mix([MusicLibKey.tracks(MusicStore.shared.tracks), name.hashValue,
                                      ArtistAlias.shared.map.hashValue])
        if let hit = collabsCache935[name], hit.key == key935 { return hit.value }
        let value935 = collabsUncached935(name)
        if collabsCache935.count > 64 { collabsCache935.removeAll() }
        collabsCache935[name] = (key935, value935)
        return value935
    }
    @MainActor private static func collabsUncached935(_ name: String) -> [MusicTrack] {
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

/// 1068 歌手页背景分流：iPad 保持 1065 边缘色纯色底（solid1065）；
/// 手机恢复 1051 前旧 ArtworkBackground 平均色取色，明暗经 onDark 回报。
private struct ArtistBg1068: ViewModifier {
    var wide: Bool
    var cover: String?
    var onDark: (Bool) -> Void
    func body(content: Content) -> some View {
        if wide {
            content.artistSeamlessBackground1051(cover, solid1065: true)
        } else {
            content.artworkBackground(cover, onDarkChange791: onDark)
        }
    }
}

struct MusicArtistView: View {
    var name: String
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var fav = FavoriteManager.shared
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
    @State private var darkArt1068 = true   // 1068 手机旧背景明暗（顶栏/名字/迷你条跟随）
    private var ink806: Color { wideArtist ? .white : (darkArt1068 ? .white : .black) }   // 1068 iPad恒白不变，手机随旧背景翻
    @State private var showAbout1051 = false   // 1051 i 钮打开关于卡
    // 1.23.252 补 歌手页 Cinematic：滚动位置放独立小对象（只有背景 / 顶栏读它，整页不跟着每帧重算）；模糊背景按图片缓存
    @State private var scroll = ArtistHeaderScroll()
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 本页实例标记：页里的 zoom 来源 id 带上它，栈里同一位歌手的页面出现两次也不会有两个同 id 的来源
    @State private var scope = String(UUID().uuidString.prefix(6))

    @ObservedObject private var alias = ArtistAlias.shared
    @State private var merging = false
    @State private var photoPick = false
    // 1.23.552 歌手页 ⋯ 底部弹窗：快捷排+选择歌曲/编辑歌手信息，
    // 照片/分类/标签/合并/取消合并/删除全部收进「编辑歌手信息」弹窗
    @State private var showMenu548 = false
    @State private var playlistOpen548 = false
    @State private var editOpen548 = false
    @State private var regionOpen548 = false
    @State private var confirmUnmerge548 = false
    @ObservedObject private var offline548 = MusicOffline.shared
    @ObservedObject private var regions548 = MusicRegions.shared
    // 935 歌手详情派生包缓存（原 body 每帧全库扫：专辑/全曲/常听排序/MV/合作/写法）
    @State private var artistCache935 = MusicDerivedCache<(albums: [MusicAlbum], all: [MusicTrack],
        songs: (list: [MusicTrack], played: Bool), full: [MusicAlbum], small: [MusicAlbum],
        videos: [MusicTrack], collabs: [MusicTrack], spellings: [String])>()
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize
    // 745 歌手页背景改用户 ArtworkBackground 取色（播放/主页/常听二级页仍走引擎）

    /// 1.23.252 补 推入时就用已缓存的照片地址（第一帧就是歌手照，不从专辑封面换过去），并预取大图
    init(name: String) {
        self.name = name
        let canon = ArtistAlias.canon(name)
        let p = ArtistPhotoStore.cachedPhoto(canon)
        _photo = State(initialValue: p)
        // 935 init 不再查专辑表+预取（struct 每次父级重绘都 init）；大图预取改 onAppear
    }

    var body: some View {
        let name = ArtistAlias.canon(self.name)
        // 935 派生包走缓存：key 覆盖曲库/MV 指纹、播放表、别名表、歌手名
        let derived935 = artistCache935.get(MusicLibKey.mix([
            MusicLibKey.albums(store.albums), MusicLibKey.tracks(store.mvs),
            user.plays.hashValue, alias.map.hashValue, name.hashValue])) {
            let albums = MusicArtistData.albums(name)
            return (albums, albums.flatMap(\.tracks), MusicArtistData.songs(albums),
                    albums.filter { $0.tracks.count > 6 }, albums.filter { $0.tracks.count <= 6 },
                    store.mvs(artist: name), MusicArtistData.collabs(name), alias.spellings(of: name))
        }
        let albums = derived935.albums
        let all = derived935.all
        let songs = derived935.songs
        let full = derived935.full
        let small = derived935.small
        let videos = derived935.videos
        let collabs = derived935.collabs
        let latest = albums.first
        let w = Device.windowSize.width
        // 606 歌手详情代码包 .hero 高 400 全宽；745 背景改 ArtworkBackground 按歌手照取色
        let heroH: CGFloat = 400   // 1068 手机恢复1051前 hero 高400全宽（iPad走wideArtist自有尺寸）
        let heroCover = photo ?? latest?.cover
        // 1.23.252 补 歌手照用能拿到的最高清版本（Deezer 1800px，拿不到退回原地址）；先显示已缓存的普通版
        let heroHi = ArtistPhotoStore.hiRes(heroCover)
        let spellings = derived935.spellings
        ZStack(alignment: .top) {
            // 1051 背景由下方无缝背景提供（不透明兜底）。
        if wideArtist {
            // 1065 iPad 歌手页：横屏恢复原两栏（左头图/名字/三钮/最新发行可滚，
            // 右热门/专辑/单曲固定不滚，最新发行上移贴近三钮、1066简介紧随其下）；竖屏保持 1063
            // 单栏整宽。两边都不用任何模糊：头图清晰图、背景只读边缘色纯色
            // （artistSeamlessBackground1051 solid1065，公式同手机 1051）。
            let land1065 = Device.windowSize.width > Device.windowSize.height
            if land1065 {
                HStack(alignment: .top, spacing: 32) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            MusicCover(cover: heroHi ?? heroCover, size: 300, corner: 20, gen: (name, ""))
                                .frame(width: 300, height: 300, alignment: .top)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                                .overlay { ArtistMotionOverlay596(name: name, albums: albums) }
                            artistHead(name: name, all: all, pad1063: true, land1065: true)
                                .padding(.top, 14)
                            if let a = latest { artistLatest(a, inset889: 0, top1065: 10, cover1065: 72) }
                            // 1066 横屏左栏最新发行下加歌手简介：复用1048关于卡同宽300
                            // （简介四行15、更多右下、出生/流派两列），原左栏底部关于移此不重复
                            ArtistAboutCard(name: name, ink806: ink806, inset1063: 0)
                            if !collabs.isEmpty {
                                sectionTitle("参与作品", inset889: 0)
                                trackList606(Array(collabs.prefix(4)), all: collabs, inset1063: 0, pad1063: true) { ArtistAlias.display($0.artist) }
                            }
                            if !videos.isEmpty {
                                header("MV", .artistMVs(MusicEntity.artistID(name)), inset1063: 0)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(alignment: .top, spacing: 12) {
                                        ForEach(videos) { MusicMVTile(mv: $0, showArtist: true, sub597: true, queue914: videos).frame(width: 250) }
                                    }
                                }
                            }
                            RelatedArtistsRow(name: name, row: "related#" + scope, inset1063: 0)
                            if spellings.count > 1 { ArtistSpellingsBlock(names: spellings, inset1063: 0) }
                        }
                        .frame(width: 300, alignment: .leading)
                        .padding(.bottom, 140)
                    }
                    .scrollIndicators(.hidden)
                    .frame(width: 300)
                    .onScrollGeometryChange(for: CGFloat.self) { g in
                        (g.contentOffset.y + g.contentInsets.top).rounded()
                    } action: { _, y in
                        scroll.update(y, hero: 500)
                    }
                    // 右边固定：不套 ScrollView，纵向不滚动（横排专辑行仍可横滑）
                    VStack(alignment: .leading, spacing: 0) {
                        if !songs.list.isEmpty {
                            header(songs.played ? "常听歌曲" : "热门歌曲", .artistSongs(MusicEntity.artistID(name)), inset1063: 0, top1065: 0)
                            trackList606(Array(songs.list.prefix(4)), all: songs.list, inset1063: 0, pad1063: true) { t in
                                let n = user.plays[t.id] ?? 0
                                return n > 0 ? "播放 \(n) 次" : t.album
                            }
                        }
                        if !full.isEmpty {
                            header("专辑", .artistAlbums(MusicEntity.artistID(name)), inset1063: 0, top1065: 18)
                            albumRow(full, "albums#" + scope, size1063: 140, inset1063: 0)
                        }
                        if !small.isEmpty {
                            header("单曲与 EP", .artistAlbums(MusicEntity.artistID(name)), inset1063: 0, top1065: 18)
                            albumRow(small, "singles#" + scope, size1063: 140, inset1063: 0)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                let contentW1063 = min(w, 1200)
                let heroH1063 = min(760, contentW1063 * 760 / 834)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        // 1065 竖屏头图清晰图不用 CoverBlur，只留底部透明淡出进纯色底
                        MusicCover(cover: heroHi ?? heroCover, size: contentW1063, corner: 0, gen: (name, ""))
                            .frame(width: contentW1063, height: heroH1063, alignment: .top)
                            .clipped()
                            .overlay { ArtistMotionOverlay596(name: name, albums: albums) }
                            .mask {
                                LinearGradient(stops: [.init(color: .white, location: 0),
                                                       .init(color: .white, location: 0.52),
                                                       .init(color: .white.opacity(0.72), location: 0.72),
                                                       .init(color: .white.opacity(0.34), location: 0.88),
                                                       .init(color: .clear, location: 1)],
                                               startPoint: .top, endPoint: .bottom)
                            }
                        artistHead(name: name, all: all, pad1063: true)
                            .padding(.horizontal, 32).padding(.top, -64)
                        artistSections1063(name: name, latest: latest, songs: songs, full: full,
                                           small: small, collabs: collabs, videos: videos,
                                           spellings: spellings, contentW: contentW1063)
                    }
                    .frame(width: contentW1063)
                    .padding(.bottom, 140)
                }
                .scrollIndicators(.hidden)
                .ignoresSafeArea(edges: .top)
                .frame(maxWidth: .infinity)
                .onScrollGeometryChange(for: CGFloat.self) { g in
                    (g.contentOffset.y + g.contentInsets.top).rounded()
                } action: { _, y in
                    scroll.update(y, hero: heroH1063)
                }
            }
        } else {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // 1068 手机恢复1051改之前样子：hero高400全宽，静态大图+动态海报596
                // 一起底部alpha渐隐（55%后渐隐到透明）融入旧ArtworkBackground取色
                // 背景，无黑带；名字34/800居中压hero底部（签名1049同位保留，
                // 只加文字阴影保可读，不铺黑渐变）；旧胶囊按钮排在其下。
                ZStack(alignment: .bottom) {
                    MusicCoverFill(cover: heroHi, fallback: heroCover, hiRes: true)
                        .frame(width: w, height: heroH)
                        .clipped()
                        .overlay { ArtistMotionOverlay596(name: name, albums: albums) }
                        .mask {
                            LinearGradient(stops: [.init(color: .white, location: 0),
                                                   .init(color: .white, location: 0.55),
                                                   .init(color: .clear, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                    ArtistSignatureName1049(name: name, ink: ink806, dark: darkArt1068,
                                            maxWidth: min(356, max(200, w - 48)), maxHeight: 92) {
                        Text(ArtistAlias.display(name))
                            .font(.system(size: 34, weight: .heavy))
                            .foregroundStyle(ink806)
                            .multilineTextAlignment(.center)
                            .lineLimit(2).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity)
                            .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
                    }
                    .modifier(MusicHeaderTitle())
                    .musicStagger(shown, 0, reduceMotion)
                    .padding(.horizontal, 16).padding(.bottom, 14)
                }
                .frame(width: w, height: heroH)
                .modifier(ArtistParallaxHero(height: heroH))
                VStack(alignment: .leading, spacing: 0) {   // 889 iPad 窄窗单栏：hero 全宽不变，下方限宽居中；手机 compact 原样
                    artistButtons1068(name: name, all: all)
                    .padding(.horizontal, 16).padding(.top, 14)
                    artistSections(name: name, latest: latest, songs: songs, full: full, small: small, collabs: collabs, videos: videos, spellings: spellings, w: w)
                }
                .musicReadable(720)
            }
            .padding(.bottom, 140)   // 606 main 下距 140
        }
        .ignoresSafeArea(edges: .top)
        .onScrollGeometryChange(for: CGFloat.self) { g in
            (g.contentOffset.y + g.contentInsets.top).rounded()
        } action: { _, y in
            scroll.update(y, hero: heroH)
        }
        }
            // 顶栏毛玻璃：按滚动距离从透明连续过渡到毛玻璃（只读 scroll.glass）；
            // 1065 iPad 不用任何模糊，顶栏玻璃层不挂
            if !wideArtist { ArtistTopGlass(scroll: scroll) }
        }
        .overlay {
            // 1.23.552 ⋯ 底部弹窗
            if showMenu548 { menuSheet552(name: name, all: all, albumCount: albums.count, cover: photo ?? albums.first?.cover) }
        }
        // 1068 背景分流：iPad保持1065边缘色纯色底；手机恢复1051前旧
        // ArtworkBackground（歌手照平均色取色，缺失兜底首张专辑封面），
        // 明暗回调翻名字/顶栏/迷你条墨色（同专辑页791口径）。
        .foregroundStyle(.primary)
        .modifier(ArtistBg1068(wide: wideArtist, cover: heroCover) { dark in
            darkArt1068 = dark
            MusicPresence.shared.setDetailLight791(light: !dark)
        })
        .onAppear { if wideArtist { MusicPresence.shared.setDetailLight791(light: false) } }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // 1.23.552 ⋯ 底部弹窗：
                // 552 主弹窗去重复播放/随机，编辑类收进编辑歌手信息弹窗
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        showMenu548.toggle()
                        if !showMenu548 { playlistOpen548 = false; editOpen548 = false; regionOpen548 = false }
                    }
                } label: { Image(systemName: "ellipsis").foregroundStyle(ink806) }.accessibilityLabel("更多")   // 806 顶栏三点随墨色
            }
        }
        .toolbar {
            // 1.23.252 补 收起后的顶栏：32pt 圆头像 + 小名字；大播放键滚出后出现小播放键（同一个播放动作）。始终占位，返回 / ⋯ 不移动
            ToolbarItem(placement: .principal) {
                ArtistTitleChip(scroll: scroll, name: ArtistAlias.display(name), cover: heroCover, tint: .black, canPlay: !all.isEmpty) { player.play(all) }
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .hideTopEdge()
        .task(id: name) { photo = await ArtistPhotoStore.photo(ArtistAlias.canon(name)) }
        .onAppear { ArtworkPrefetch.hero(ArtistPhotoStore.hiRes(photo ?? albums.first?.cover)) }   // 935 预取从 init 移到出现时
        .onChange(of: albums.isEmpty && collabs.isEmpty) { _, gone in
            // 935 歌手实体消失（合并/删除/同步）菜单与多选一并清，不留残菜单
            if gone {
                showMenu548 = false; playlistOpen548 = false; editOpen548 = false
                regionOpen548 = false; confirmUnmerge548 = false
                selecting = false; picked = []
            }
        }
        .sheet(isPresented: $merging) { ArtistMergeSheet(name: name).sheetSize623(.fixed, corner787: 38) } // 608 无档位短列表补三分之一可上拉
        .sheet(isPresented: $photoPick) { ArtistPhotoSheet(name: ArtistAlias.display(name)) { u in ArtistPhotoStore.set(ArtistAlias.canon(name), u); photo = u }.sheetSize623(.fixed, corner787: 38) }
        .sheet(isPresented: $showAbout1051) {   // 1051 i 钮：现有关于卡 1048 原样打开；1053 无简介显暂无+facts 不空白
            ScrollView { ArtistAboutCard(name: name, ink806: .white, showEmpty1053: true).padding(.bottom, 32) }
                .background(Color(white: 0.14))
                .environment(\.colorScheme, .dark)
                .sheetSize623(.fixed, corner787: 38)
        }
        // 1.23.548 取消合并确认：名字串放弹窗正文（菜单行只写「取消合并…」白字，不删文件）
        .confirmationDialog("取消合并？", isPresented: $confirmUnmerge548, titleVisibility: .visible) {
            Button("取消合并") { alias.split(name) }
            Button("不取消", role: .cancel) {}
        } message: {
            Text("将拆开已合并的 \(alias.aliases(of: name).count) 个名字：\(alias.aliases(of: name).joined(separator: "、"))。只改归类，不删文件，歌曲会按原名字分开显示。")
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                MusicSelectBar(count: pickedTracks(albums).count, busy: del.busy,
                               disabledReason: store.scanning != nil ? "正在扫描或读取标签，完成后才能删除" : nil,
                               onCancel: { selecting = false; picked = [] },
                               onAll: { picked = Set(albums.map { "album:" + $0.id }) },
                               onDelete: { MusicDeleteCenter.shared.request(pickedTracks(albums)) { selecting = false; picked = [] } },
                               ink806: ink806)   // 818 选择条 accent 随背景明暗
            }
        }
        .onAppear { if !shown { shown = true } }
        // 781 歌手详情是 ArtworkBackground 取色页（非白页）：根部显式清白页标记，
        // 从白页推入也不串色——背景/文字/⋯菜单/选择条/行菜单保持原样（常听歌曲等白二级页自挂 whitePage758）
        // 785 同专辑页：连浅色环境一起清回深色，免兜底浅灰闪/整页浅灰与顶栏黑字；
        // 歌手照取色后 artworkBackground 按明暗覆写内容 colorScheme，背景设计不动。
        .environment(\.isWhitePage758, false)
        // 806 不再根部钉死深色环境（会盖过 artworkBackground 的明暗翻字，浅封面曲目行白字压浅卡）；兜底深灰由 ArtworkBackground 自带
        .toolbarColorScheme(wideArtist || darkArt1068 ? .dark : .light, for: .navigationBar)   // 1068 iPad恒深，手机随旧背景明暗
        .tint(ink806)
    }

    // MARK: 1.23.552 歌手页 ⋯ 底部弹窗（用户代码包 2_歌手页 / 3_编辑歌手信息）
    // 主弹窗：头圆图+歌手名+「N 首 · M 张专辑」真实数；快捷排下一首/加入队列/
    // 加入歌单/缓存；组卡选择歌曲…/编辑歌手信息›。编辑弹窗（头带返回钮）：
    // 资料组更换照片/修改分类›/重新读取标签，合并组合并/取消合并（白字+右值
    // 「N 个名字」，名字串进确认弹窗），删除全部源文件唯一红字垫底+说明小字。
    private func menuSheet552(name: String, all: [MusicTrack], albumCount: Int, cover: String?) -> some View {
        // 745 不再喂共享引擎，菜单 tint 不读引擎主色（会是上一页颜色），改中性深灰
        return MusicSheet552(tint: Color(white: 0.16), glass787: true, onClose: { closeMenu548() }) {
            if editOpen548 {
                editSheet552(name: name, all: all, cover: cover)
            } else {
                mainSheet552(name: name, all: all, albumCount: albumCount, cover: cover)
            }
        }
    }

    private func closeMenu548() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            showMenu548 = false
            playlistOpen548 = false
            editOpen548 = false
            regionOpen548 = false
        }
    }

    /// 关弹窗后再执行（删除/取消合并确认、多选栏、sheet 不被弹窗动画盖住）
    private func run548(_ kind941: MusicDelayedRun935.Kind941 = .data, _ action: @escaping () -> Void) {
        closeMenu548()
        MusicDelayedRun935.schedule(host: "artistMore548", kind: kind941) { action() }   // 623 等系统 sheet 收完再推页/弹呈现；935 只认最新一次
    }

    @ViewBuilder private func mainSheet552(name: String, all: [MusicTrack], albumCount: Int, cover: String?) -> some View {
        let allCached = !all.isEmpty && all.allSatisfy { offline548.isCached($0) }
        MusicSheetHead552(title: ArtistAlias.display(name),
                          subtitle: "\(all.count) 首 · \(albumCount) 张专辑") {
            MusicCover(cover: cover, size: 50, corner: 25, gen: (name, ""))
        }
        if !all.isEmpty {
            HStack(spacing: 8) {
                MusicSheetQuick552(title: "下一首", icon: "text.insert") {
                    run548 { MusicPlayer.shared.playNext(all) }
                }
                MusicSheetQuick552(title: "加入队列", icon: "text.append") {
                    run548 { MusicPlayer.shared.addToQueue(all) }
                }
                MusicSheetQuick552(title: "加入歌单", icon: "text.badge.plus", open: playlistOpen548) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        playlistOpen548.toggle()
                    }
                }
                if allCached {
                    MusicSheetQuick552(title: "删缓存", icon: "arrow.down.circle.dotted") {
                        run548 { all.forEach { offline548.remove($0) } }
                    }
                } else {
                    MusicSheetQuick552(title: "缓存", icon: "arrow.down.circle") {
                        run548 { offline548.download(all) }
                    }
                }
            }
            .padding(.bottom, 12)
            if playlistOpen548 {
                MusicSheetGroup552 {
                    MusicSheetSubRow552(title: "新建歌单并加入", icon: "plus") {
                        run548 { user.newPlaylist("新歌单 \(user.playlists.count + 1)", tracks: all.map(\.id)) }
                    }
                    if user.playlists.count > 4 {
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 0) { playlistRows548(all) }
                        }
                        .frame(height: 184)
                    } else {
                        playlistRows548(all)
                    }
                }
            }
        }
        MusicSheetGroup552(last: true) {
            if !all.isEmpty {
                MusicSheetRow552(title: "随机播放", icon: "shuffle") {   // 1051 随机移入三点菜单
                    run548 { player.play(all, shuffled: true) }
                }
                MusicSheetSep552()
                MusicSheetRow552(title: "选择歌曲…", icon: "checkmark.circle") {
                    run548(.present) { picked = []; selecting = true }
                }
                MusicSheetSep552()
            }
            MusicSheetRow552(title: "编辑歌手信息", icon: "person.crop.circle", chevron: true) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    editOpen548 = true
                    playlistOpen548 = false
                }
            }
        }
    }

    @ViewBuilder private func editSheet552(name: String, all: [MusicTrack], cover: String?) -> some View {
        let isRadio = all.contains(where: RadioStore.isRadio)
        let al = alias.aliases(of: name)
        let currentRegion = regions548.manualTag(artist: name)
        MusicSheetHead552(title: "编辑歌手信息", subtitle: ArtistAlias.display(name),
                          onBack: {
                              withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                  editOpen548 = false
                                  regionOpen548 = false
                              }
                          }) {
            MusicCover(cover: cover, size: 50, corner: 25, gen: (name, ""))
        }
        MusicSheetGroupTitle552(text: "资料")
        MusicSheetGroup552 {
            MusicSheetRow552(title: "更换歌手照片…", icon: "photo.on.rectangle") {
                run548(.present) { photoPick = true }
            }
            MusicSheetSep552()
            MusicSheetRow552(title: "修改分类", icon: "globe.asia.australia",
                             chevron: true, open: regionOpen548) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    regionOpen548.toggle()
                }
            }
            if regionOpen548 {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        MusicSheetSubRow552(title: "自动",
                                            icon: currentRegion == nil ? "checkmark" : "wand.and.stars") {
                            run548 { MusicRegions.shared.setArtist(name, nil) }
                        }
                        ForEach(regionOptions548, id: \.code) { t in
                            MusicSheetSubRow552(title: t.title,
                                                icon: currentRegion == t ? "checkmark" : "globe") {
                                run548 { MusicRegions.shared.setArtist(name, t) }
                            }
                        }
                    }
                }
                .frame(height: 184)
            }
            if !all.isEmpty, !isRadio {
                MusicSheetSep552()
                MusicSheetRow552(title: "重新读取标签", icon: "tag") {
                    let list = all
                    run548 { readTagsToast933(list, title: "这 \(list.count) 首") }
                }
            }
            // 原单曲/单专辑条件项（歌手只有一首/一张专辑时才有，功能不丢）
            if all.count == 1, let t = all.first, !isRadio {
                MusicSheetSep552()
                MusicSheetRow552(title: fav.isTrackFavorite(t.id) ? "取消收藏" : "收藏",
                                 icon: fav.isTrackFavorite(t.id) ? "heart.slash" : "heart") {
                    run548 { FavoriteManager.shared.toggleTrack(t.id) }
                }
                MusicSheetSep552()
                MusicSheetRow552(title: "编辑标签", icon: "pencil") {
                    run548(.present) { MusicEditCenter.shared.show(.track(t)) }
                }
                MusicSheetSep552()
                MusicSheetRow552(title: "刮削元数据", icon: "wand.and.stars") {
                    run548(.present) { MusicEditCenter.shared.show(.scrape(t)) }
                }
            }
            if let t = all.first, !isRadio, Set(all.map(\.albumKey)).count == 1 {
                let asBook = MusicStore.shared.kind(of: t) == .music
                MusicSheetSep552()
                MusicSheetRow552(title: asBook ? "移到有声书" : "移到音乐",
                                 icon: asBook ? "book" : "music.note") {
                    run548 {
                        let folderMusic = MusicStore.shared.folderKind(of: t) == .music
                        BookPrefs.shared.update(t.albumKey) {
                            if asBook { $0.asMusic = false; $0.asBook = folderMusic }
                            else { $0.asBook = false; $0.asMusic = !folderMusic }
                        }
                    }
                }
            }
        }
        MusicSheetGroupTitle552(text: "合并")
        MusicSheetGroup552 {
            MusicSheetRow552(title: "合并到其他歌手…", icon: "person.2") {
                run548(.present) { merging = true }
            }
            if !al.isEmpty {
                MusicSheetSep552()
                // 取消合并白字不红（不删文件）；名字串进确认弹窗正文
                MusicSheetRow552(title: "取消合并…", icon: "person.2.slash",
                                 value: "\(al.count) 个名字") {
                    run548(.present) { confirmUnmerge548 = true }
                }
            }
        }
        if !all.isEmpty, !isRadio {
            MusicSheetGroup552(last: true) {
                MusicSheetRow552(title: "删除全部源文件…", icon: "trash", red: true) {
                    let list = all
                    run548(.present) { MusicDeleteCenter.shared.request(list) }
                }
            }
            MusicSheetNote552(text: "共 \(all.count) 首，删除前会再次确认")
        }
    }

    private var regionOptions548: [RegionTag] {
        var o = [RegionTag(.cpop), RegionTag(.cpop, .mandarin), RegionTag(.cpop, .cantonese)]
        o += MusicRegion.allCases.filter { $0 != .cpop }.map { RegionTag($0) }
        return o
    }

    @ViewBuilder private func playlistRows548(_ all: [MusicTrack]) -> some View {
        ForEach(user.playlists) { p in
            MusicSheetSubRow552(title: p.name, icon: "music.note.list") {
                run548 { user.add(all.map(\.id), to: p.id) }
            }
        }
    }

    /// 606 .sec：20/700，上距 26 下距 12，页边距 16
    private func sectionTitle(_ t: String, inset889: CGFloat = 16, top1065: CGFloat = 26) -> some View {
        Text(t).musicSubSection597()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, inset889).padding(.top, top1065).padding(.bottom, 12)
    }

    /// 628 .see-all：查看全部 15 白 55% + › 18（gap2+margin2），文字不带 ›
    private func header(_ title: String, _ route: MusicRoute, inset1063: CGFloat = 16, top1065: CGFloat = 26) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).musicSubSection597()
            Spacer(minLength: 8)
            NavigationLink(value: route) {
                HStack(spacing: 4) {
                    Text("查看全部").font(.system(size: 15))
                    Text("›").font(.system(size: 18)).lineLimit(1)
                }
                .foregroundStyle(Color.primary.opacity(0.55))   // 745
                .frame(minHeight: 28).contentShape(Rectangle()).hit44(8)   // 935 查看全部命中补满 44（视觉/布局不变）
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, inset1063).padding(.top, top1065).padding(.bottom, 12)
    }

    /// 606 .hs 间距 12 页边距 16；.alb 宽 132 封面圆角 12 阴影黑 35%、
    /// 名 14/600 上距 8、年份 12 白 55% 上距 2（无玻璃相框）
    private func albumRow(_ list: [MusicAlbum], _ row: String, size1063: CGFloat = 132, inset1063: CGFloat = 16) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: size1063 > 132 ? 18 : 12) {
                ForEach(list) { a in
                    let tile = VStack(alignment: .leading, spacing: 0) {
                        MusicCover(cover: a.cover, size: size1063, corner: 12, gen: (a.title, a.artist))
                            .musicZoomSource(a.id, row: row, corner: 12)
                            .overlay(alignment: .topTrailing) {
                                if selecting { MusicCheck(on: picked.contains("album:" + a.id)).padding(6).background(Circle().fill(.black.opacity(0.35)).padding(4)) }
                            }
                            .shadow(color: Color.black.opacity(0.35), radius: 10, y: 8)
                        AlbumTitle886(rawTitle: a.title, size: 14, weight: .semibold)   // 886
                            .padding(.top, 8)
                        Text(a.year.map { String($0) } ?? "\(a.tracks.count) 首")
                            .font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.55)).lineLimit(1)   // 745
                            .padding(.top, 2)
                    }
                    .frame(width: size1063, alignment: .leading)
                    if selecting {
                        Button { flip("album:" + a.id) } label: { tile }.buttonStyle(.plain)
                    } else {
                        NavigationLink(value: MusicZoom.route(a.id, row)) { tile }
                            .buttonStyle(.plain)
                            .albumLongPress807(a, onSelect: { picked = ["album:" + a.id]; selecting = true })   // 807 长按底部弹窗
                    }
                }
            }
            .padding(.horizontal, inset1063)
        }
    }

    /// 628 .top-songs/.featured-list：平淡底白 8% 圆角 20，无玻璃亮边/描边/影；
    /// .song-row 高 56、内边距 6/14（597 共用行 artist628 档），分割线左 72 右 14 白 8%
    private func trackList606(_ list: [MusicTrack], all: [MusicTrack], inset1063: CGFloat = 16, pad1063: Bool = false,
                              subtitle: @escaping (MusicTrack) -> String) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                MusicSubTrackRow597(track: t, subtitle: subtitle(t), trailing: .menuOnly,
                                    select: sel(t), artist628: true, ink806: ink806, pad1063: pad1063) {
                    player.play(all, start: all.firstIndex { $0.id == t.id } ?? 0)
                }
                if i < list.count - 1 {
                    MusicSubDivider597(leading: 72, trailing: 14, opacity: 0.10, ink806: ink806)   // 806 分割线随墨色
                }
            }
        }
        .artistCard1051(old1068: !pad1063)   // 1068 手机回628平淡底白8%圆角20无描边；iPad保持1051卡
        .padding(.horizontal, inset1063)
    }

    // MARK: 606 歌手详情（用户代码包 歌手详情.html；包内无 !important/zoom，单层 CSS 即最终级联）

    /// 1068 手机旧胶囊按钮排（606/628）：随机白底黑字 / 播放全部实心白16% /
    /// 心46实心白16%圆角23，高46间距10无描边无玻璃；收藏粉心不变。
    /// 关于入口回分区底部关于卡（1048），i圆随1051三钮一并撤下（手机）。
    private func artistButtons1068(name: String, all: [MusicTrack]) -> some View {
        HStack(spacing: 10) {
            Button { player.play(all, shuffled: true) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "shuffle").font(.system(size: 15, weight: .semibold))
                    Text("随机播放").font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(Color(white: 0.16))
                .frame(maxWidth: .infinity).frame(height: 46)
                .background { Capsule().fill(Color.white) }
                .contentShape(Capsule())
            }
            .buttonStyle(MusicHomeCardPressStyle()).accessibilityLabel("随机播放")
            .disabled(all.isEmpty).opacity(all.isEmpty ? 0.5 : 1)
            Button { player.play(all) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill").font(.system(size: 15, weight: .semibold))
                    Text("播放全部").font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(ink806)
                .frame(maxWidth: .infinity).frame(height: 46)
                .background { Capsule().fill(ink806.opacity(0.16)) }
                .contentShape(Capsule())
            }
            .buttonStyle(MusicHomeCardPressStyle()).accessibilityLabel("播放全部")
            .disabled(all.isEmpty).opacity(all.isEmpty ? 0.5 : 1)
            Button { fav.toggleArtist(MusicEntity.artistID(name)) } label: {
                let isFav = fav.isArtistFavorite(MusicEntity.artistID(name))
                Image(systemName: isFav ? "heart.fill" : "heart")
                    .font(.system(size: 19))
                    .foregroundStyle(isFav ? Color(red: 1, green: 107/255, blue: 139/255) : ink806)
                    .frame(width: 46, height: 46)
                    .background { RoundedRectangle(cornerRadius: 23, style: .continuous).fill(ink806.opacity(0.16)) }
                    .contentShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(fav.isArtistFavorite(MusicEntity.artistID(name)) ? "取消收藏" : "收藏")
        }
        .musicStagger(shown, 2, reduceMotion)
    }

    /// 1051 名字在头图下方居中（宽屏 34，签名 1049 同位替换；手机1068已回旧版），
    /// 控件排：左 i 圆 52（关于）/ 中播放圆 76 白底（播放全部，长按随机）/ 右心圆 52（收藏粉心）
    private func artistHead(name: String, all: [MusicTrack], pad1063: Bool = false, land1065: Bool = false) -> some View {
        VStack(spacing: 0) {
            ArtistSignatureName1049(name: name, ink: .white, dark: true,
                                    maxWidth: land1065 ? 300 : (pad1063 ? 640 : min(356, max(200, Device.windowSize.width - 48))),
                                    maxHeight: pad1063 ? 100 : 92) {
                Text(ArtistAlias.display(name))
                    .font(.system(size: land1065 ? 32 : (pad1063 ? 40 : 31), weight: .heavy))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
            }
            .modifier(MusicHeaderTitle())
            .musicStagger(shown, 0, reduceMotion)
            HStack(spacing: land1065 ? 28 : 44) {
                Button { showAbout1051 = true } label: {
                    Image(systemName: "info")
                        .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: land1065 ? 52 : (pad1063 ? 48 : 52), height: land1065 ? 52 : (pad1063 ? 48 : 52))
                        .background { Circle().fill(Color.white.opacity(0.14)) }
                        .overlay { Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1) }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("关于")
                Button { player.play(all) } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(Color(white: 0.16))
                        .frame(width: land1065 ? 68 : (pad1063 ? 64 : 76), height: land1065 ? 68 : (pad1063 ? 64 : 76))
                        .background { Circle().fill(Color.white) }
                        .contentShape(Circle())
                }
                .buttonStyle(MusicHomeCardPressStyle())
                .accessibilityLabel("播放全部")
                .contextMenu {   // 1051 随机播放移长按播放钮
                    Button { player.play(all, shuffled: true) } label: {
                        Label("随机播放", systemImage: "shuffle")
                    }
                }
                .disabled(all.isEmpty).opacity(all.isEmpty ? 0.5 : 1)
                Button { fav.toggleArtist(MusicEntity.artistID(name)) } label: {
                    let isFav = fav.isArtistFavorite(MusicEntity.artistID(name))
                    Image(systemName: isFav ? "heart.fill" : "heart")
                        .font(.system(size: 23))
                        .foregroundStyle(isFav ? Color(red: 1, green: 107/255, blue: 139/255) : .white)   // 粉心口径不变
                        .frame(width: land1065 ? 52 : (pad1063 ? 48 : 52), height: land1065 ? 52 : (pad1063 ? 48 : 52))
                        .background { Circle().fill(Color.white.opacity(0.14)) }
                        .overlay { Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1) }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(fav.isArtistFavorite(MusicEntity.artistID(name)) ? "取消收藏" : "收藏")
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 18)
            .musicStagger(shown, 2, reduceMotion)
        }
    }

    /// 628 最新发行 .latest-card：平淡底白 8% 圆角 20 无玻璃亮边（原 606 白 6% 清玻璃圆角 18），
    /// 内边距 12，封面 84 圆角 12，
    /// 年份·类型 12 白 55%、名 17/600、歌手 12，右白圆播放钮 40（真播这张）
    private func artistLatest(_ a: MusicAlbum, inset889: CGFloat = 16, top1065: CGFloat = 26, cover1065: CGFloat = 84) -> some View {
        Group {
            sectionTitle("最新发行", inset889: inset889, top1065: top1065)
            HStack(spacing: 14) {
                NavigationLink(value: MusicZoom.route(a.id, "latest#" + scope)) {
                    HStack(spacing: 14) {
                        MusicCover(cover: a.cover, size: cover1065, corner: 12, gen: (a.title, a.artist))
                            .musicZoomSource(a.id, row: "latest#" + scope, corner: 12)
                        VStack(alignment: .leading, spacing: 0) {
                            Text([a.year.map { String($0) }, a.tracks.count <= 6 ? "单曲" : "专辑"]
                                    .compactMap { $0 }.joined(separator: " · "))
                                .font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.55)).lineLimit(1)   // 745
                                .padding(.bottom, 4)
                            AlbumTitle886(rawTitle: a.title, size: 17, weight: .semibold)   // 886
                            Text(ArtistAlias.display(a.artist))
                                .font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.55)).lineLimit(1)   // 745
                                .padding(.top, 2)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button { player.play(a.tracks) } label: {
                    Image(systemName: "play.fill").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MusicSub597.ink)
                        .frame(width: 40, height: 40)
                        .background { Circle().fill(Color.white) }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放").hit44(2)   // 663 专辑行播放钮40扩命中44
                .disabled(a.tracks.isEmpty)
            }
            .padding(14)
        .artistCard1051(old1068: inset889 == 16)   // 1068 手机回628旧卡；iPad横屏inset0保持1051卡
            .padding(.horizontal, inset889)   // 889 宽屏左栏传 0 对齐边缘，其余仍 16
            .albumLongPress807(a, onSelect: { picked = ["album:" + a.id]; selecting = true })   // 807 长按底部弹窗
        }
        .musicStagger(shown, 3, reduceMotion)
    }

    @ViewBuilder private func artistSections(name: String, latest: MusicAlbum?,
                                             songs: (list: [MusicTrack], played: Bool),
                                             full: [MusicAlbum], small: [MusicAlbum],
                                             collabs: [MusicTrack], videos: [MusicTrack],
                                             spellings: [String], w: CGFloat,
                                             skipLatest606: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 606 顺序：最新发行 → 常听歌曲 → 专辑 → 单曲与 EP → 参与作品 → MV → 名字写法
            if !skipLatest606, let a = latest { artistLatest(a) }
            if !songs.list.isEmpty {
                Group {
                    header(songs.played ? "常听歌曲" : "热门歌曲", .artistSongs(MusicEntity.artistID(name)))
                    trackList606(Array(songs.list.prefix(4)), all: songs.list) { t in
                        let n = user.plays[t.id] ?? 0
                        return n > 0 ? "播放 \(n) 次" : t.album
                    }
                }
                .musicStagger(shown, 4, reduceMotion)
            }
            if !full.isEmpty {
                Group { header("专辑", .artistAlbums(MusicEntity.artistID(name))); albumRow(full, "albums#" + scope) }
                    .musicStagger(shown, 5, reduceMotion)
            }
            if !small.isEmpty {
                Group { header("单曲与 EP", .artistAlbums(MusicEntity.artistID(name))); albumRow(small, "singles#" + scope) }
                    .musicStagger(shown, 6, reduceMotion)
            }
            if !collabs.isEmpty {
                Group {
                    sectionTitle("参与作品")
                    trackList606(Array(collabs.prefix(4)), all: collabs) { ArtistAlias.display($0.artist) }
                }
                .musicStagger(shown, 8, reduceMotion)
            }
            // MV：.mvc 宽 250、16:9 圆角 14、时长牌右下（597 tile），名 15/600 上距 8、歌手 12
            if !videos.isEmpty {
                header("MV", .artistMVs(MusicEntity.artistID(name)))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(videos) { MusicMVTile(mv: $0, showArtist: true, sub597: true, queue914: videos).frame(width: 250) }
                    }
                    .padding(.horizontal, 16)
                }
            }
            RelatedArtistsRow(name: name, row: "related#" + scope)
                .musicStagger(shown, 7, reduceMotion)
            if spellings.count > 1 { ArtistSpellingsBlock(names: spellings) }
            ArtistAboutCard(name: name, ink806: ink806)   // 歌手简介（包内无此块，保留真实功能）
        }
    }


    /// 1063 iPad 整宽分区：最新发行/歌曲排行平排，其余整宽（边距32、标题20）。
    @ViewBuilder private func artistSections1063(name: String, latest: MusicAlbum?,
                                                 songs: (list: [MusicTrack], played: Bool),
                                                 full: [MusicAlbum], small: [MusicAlbum],
                                                 collabs: [MusicTrack], videos: [MusicTrack],
                                                 spellings: [String], contentW: CGFloat) -> some View {
        let colW = (contentW - 64 - 24) / 2
        VStack(alignment: .leading, spacing: 0) {
            if latest != nil || !songs.list.isEmpty {
                HStack(alignment: .top, spacing: 24) {
                    if let a = latest {
                        VStack(alignment: .leading, spacing: 0) {
                            sectionTitle("最新发行", inset889: 0)
                            HStack(alignment: .top, spacing: 16) {
                                // 1064 多选时最新封面切换勾选不推页（同 albumRow 口径）
                                if selecting {
                                    Button { flip("album:" + a.id) } label: {
                                        MusicCover(cover: a.cover, size: 200, corner: 16, gen: (a.title, a.artist))
                                            .overlay(alignment: .topTrailing) {
                                                MusicCheck(on: picked.contains("album:" + a.id)).padding(8)
                                                    .background(Circle().fill(.black.opacity(0.35)).padding(4))
                                            }
                                            .shadow(color: Color.black.opacity(0.35), radius: 12, y: 8)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    NavigationLink(value: MusicZoom.route(a.id, "latest#" + scope)) {
                                        MusicCover(cover: a.cover, size: 200, corner: 16, gen: (a.title, a.artist))
                                            .musicZoomSource(a.id, row: "latest#" + scope, corner: 16)
                                            .shadow(color: Color.black.opacity(0.35), radius: 12, y: 8)
                                    }
                                    .buttonStyle(.plain)
                                    .albumLongPress807(a, onSelect: { picked = ["album:" + a.id]; selecting = true })
                                }
                                VStack(alignment: .leading, spacing: 6) {
                                    Text([a.year.map { "\($0)年" }, a.tracks.count <= 6 ? "单曲" : "专辑"]
                                            .compactMap { $0 }.joined(separator: " · "))
                                        .font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.55)).lineLimit(1)
                                    // 1064 文字列仅约157pt：标题三行+可缩字，长标题不再大面积截断
                                    AlbumTitle886(rawTitle: a.title, size: 17, weight: .semibold, lineLimit: 3, minScale: 0.8)
                                    Text("\(a.tracks.count) 首歌曲")
                                        .font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.55)).lineLimit(1)
                                    Button { player.play(a.tracks) } label: {
                                        Image(systemName: "play.fill").font(.system(size: 18, weight: .semibold))
                                            .foregroundStyle(MusicSub597.ink)
                                            .frame(width: 52, height: 52)
                                            .background { Circle().fill(Color.white) }
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(.plain).accessibilityLabel("播放最新发行")
                                    .disabled(a.tracks.isEmpty).padding(.top, 8)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                        .frame(width: songs.list.isEmpty ? contentW - 64 : colW, alignment: .leading)
                    }
                    if !songs.list.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            header(songs.played ? "常听歌曲" : "歌曲排行", .artistSongs(MusicEntity.artistID(name)), inset1063: 0)
                            trackList606(Array(songs.list.prefix(3)), all: songs.list, inset1063: 0, pad1063: true) { t in
                                let n = user.plays[t.id] ?? 0
                                return n > 0 ? "播放 \(n) 次" : t.album
                            }
                        }
                        .frame(width: latest == nil ? contentW - 64 : colW, alignment: .leading)
                    }
                }
                .padding(.horizontal, 32)
            }
            if !full.isEmpty {
                header("专辑", .artistAlbums(MusicEntity.artistID(name)), inset1063: 32)
                albumRow(full, "albums#" + scope, size1063: 170, inset1063: 32)
            }
            if !small.isEmpty {
                header("单曲与 EP", .artistAlbums(MusicEntity.artistID(name)), inset1063: 32)
                albumRow(small, "singles#" + scope, size1063: 170, inset1063: 32)
            }
            if !collabs.isEmpty {
                sectionTitle("参与作品", inset889: 32)
                trackList606(Array(collabs.prefix(4)), all: collabs, inset1063: 32, pad1063: true) { ArtistAlias.display($0.artist) }
            }
            if !videos.isEmpty {
                header("MV", .artistMVs(MusicEntity.artistID(name)), inset1063: 32)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(videos) { MusicMVTile(mv: $0, showArtist: true, sub597: true, queue914: videos).frame(width: 246) }
                    }
                    .padding(.horizontal, 32)
                }
            }
            RelatedArtistsRow(name: name, row: "related#" + scope, inset1063: 32)
            if spellings.count > 1 { ArtistSpellingsBlock(names: spellings, inset1063: 32) }
            ArtistAboutCard(name: name, ink806: ink806, inset1063: 32)
        }
    }

    /// 1063 iPad 宽屏闸门（原两栏已换苹果式单滚动整宽）
    private var wideArtist: Bool { MusicLayout.wide(mWidth, hSize) }

}

/// 歌手页 › 查看全部歌曲
/// 1.23.545 常听歌曲二级页重做：歌手页那块的展开版——两行标题、歌手图模糊背景、
/// 播放实心白/随机实心白16%（629）、分区行+排序、一整块圆角 20 平淡底卡排行（629）（排名/封面/专辑名/
/// 次数进度条/N 次/⋯），点整行播放，完整排行无查看全部。
struct MusicArtistSongsView: View {
    var name: String
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @ObservedObject private var del = MusicDeleteCenter.shared
    @EnvironmentObject private var artworkEngine: CinematicArtworkBackgroundEngine
    @State private var photo: String?
    @State private var sort545: Sort545 = .plays
    // 1.23.552 右上 ⋯ 底部弹窗，功能与原菜单本页项一致
    @State private var showMenu546 = false
    @State private var playlistOpen546 = false
    @ObservedObject private var offline546 = MusicOffline.shared
    @State private var songsCache935 = MusicDerivedCache<(albums: [MusicAlbum], played: Bool, list: [MusicTrack], topPlays: Double)>()   // 935 常听派生缓存

    private enum Sort545: String, CaseIterable {
        case plays = "播放次数"
        case recent = "最近播放"
        case title = "歌名"
        var caption: String {
            switch self {
            case .plays: return "按你的播放次数"
            case .recent: return "按最近播放"
            case .title: return "按歌名"
            }
        }
    }

    init(name: String) {
        self.name = name
        _photo = State(initialValue: ArtistPhotoStore.cachedPhoto(ArtistAlias.canon(name)))
    }

    var body: some View {
        let canon = ArtistAlias.canon(name)
        // 935 专辑/常听/排序/最高次数走缓存（原 body 每帧全算，播放发布也重排）
        let derived935 = songsCache935.get(MusicLibKey.mix([
            MusicLibKey.albums(store.albums), user.plays.hashValue, user.playLog.count,
            sort545.rawValue.hashValue, canon.hashValue])) {
            let albums = MusicArtistData.albums(canon)
            let base = MusicArtistData.songs(albums)
            let list = sorted545(base.list)
            return (albums, base.played, list, Double(list.map { user.plays[$0.id] ?? 0 }.max() ?? 0))
        }
        let albums = derived935.albums
        let base = (list: derived935.list, played: derived935.played)
        let list = derived935.list
        let topPlays = derived935.topPlays
        let rankTint: Color = (artworkEngine.current?.primary ?? Color.black).mix(with: Color.black, by: 0.65)   // 781 白底前三/正在播放改主色压深；809 压深65%防浅封面主色混完仍是浅灰压浅灰卡
        // 781 常听歌曲二级页白底：545 封面引擎深底撤，不再喂图（歌手详情背景不受影响）
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                playPair545(list)
                    .padding(.horizontal, 16)
                    .musicReadable(640)   // 889 iPad 播放/随机钮限宽居中不再拉满；手机 compact 原样
                    .padding(.top, 10)
                sectionRow545(count: list.count)
                    .padding(.horizontal, 16)
                    .padding(.top, 20)
                    .padding(.bottom, 10)
                if list.isEmpty {
                    Text("还没有歌曲").font(.system(size: 15))
                        .foregroundStyle(Color.black.opacity(0.6))   // 781 白底深字
                        .frame(maxWidth: .infinity).padding(.vertical, 40)
                } else {
                    rankCard545(list, topPlays: topPlays, rankTint: rankTint)
                        .padding(.horizontal, 16)
                }
            }
            // 1.23.545 底部留迷你播放条 + Tab 高，最后一首不被遮
            .padding(.bottom, 156)
        }
        .scrollIndicators(.hidden)
        .whitePage758()   // 781 常听歌曲白底+light+isWhitePage标记+字号锁定
        .whiteTopBar922()   // 922 顶部白衬底，滚动内容不压标题/状态栏
        .overlay {
            // 1.23.552 ⋯ 底部弹窗；781 overlay 在 whitePage758 之后挂、吃不到它的标记
            // （且歌手详情已清标记），显式补 true 使菜单白底深字
            if showMenu546 {
                menuSheet552(list, played: base.played, cover: photo ?? albums.first?.cover)
                    .environment(\.isWhitePage758, true)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 1.23.545 两行标题：常听歌曲 + 歌手名（781 白底改深字）
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(base.played ? "常听歌曲" : "热门歌曲")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.primary).lineLimit(1)
                    Text(ArtistAlias.display(name))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.black.opacity(0.6)).lineLimit(1)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                // 1.23.552 ⋯ 底部弹窗，再点 ⋯ 或点暗幕关闭
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        showMenu546.toggle()
                        if !showMenu546 { playlistOpen546 = false }
                    }
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel("更多")
                .disabled(list.isEmpty)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .hideTopEdge()
        .task(id: canon) { photo = await ArtistPhotoStore.photo(canon) }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                MusicSelectBar(count: picked.count, busy: del.busy,
                               disabledReason: store.scanning != nil ? "正在扫描或读取标签，完成后才能删除" : nil,
                               onCancel: { selecting = false; picked = [] },
                               onAll: { picked = Set(list.map(\.id)) },
                               onDelete: { MusicDeleteCenter.shared.request(list.filter { picked.contains($0.id) }) { selecting = false; picked = [] } })
                    .environment(\.isWhitePage758, true)   // 781 safeAreaInset 在 whitePage758 之后挂，显式补标记使选择条白底深字
            }
        }
    }

    // MARK: 1.23.552 常听歌曲页 ⋯ 底部弹窗（用户代码包 4_常听歌曲页）
    // 头封面+「常听歌曲」+「歌手 · N 首」真实数；快捷排下一首/加入队列/
    // 加入歌单/缓存；组卡选择歌曲…/重新读取标签。删光源文件红项没有
    // （547 定版：删除只走选择歌曲多选底栏+二次确认）。
    private func menuSheet552(_ list: [MusicTrack], played: Bool, cover: String?) -> some View {
        let tint552 = artworkEngine.current?.primary
            ?? Color(red: 70 / 255, green: 88 / 255, blue: 60 / 255)
        let isRadio = list.contains(where: RadioStore.isRadio)
        let allCached = !list.isEmpty && list.allSatisfy { offline546.isCached($0) }
        return MusicSheet552(tint: tint552, glass787: true, onClose: { closeMenu546() }) {
            MusicSheetHead552(title: played ? "常听歌曲" : "热门歌曲",
                              subtitle: "\(ArtistAlias.display(name)) · \(list.count) 首") {
                MusicCover(cover: cover, size: 50, corner: 10, gen: (name, ""))
            }
            HStack(spacing: 8) {
                MusicSheetQuick552(title: "下一首", icon: "text.insert") {
                    run546 { MusicPlayer.shared.playNext(list) }
                }
                MusicSheetQuick552(title: "加入队列", icon: "text.append") {
                    run546 { MusicPlayer.shared.addToQueue(list) }
                }
                MusicSheetQuick552(title: "加入歌单", icon: "text.badge.plus", open: playlistOpen546) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        playlistOpen546.toggle()
                    }
                }
                if allCached {
                    MusicSheetQuick552(title: "删缓存", icon: "arrow.down.circle.dotted") {
                        run546 { list.forEach { offline546.remove($0) } }
                    }
                } else {
                    MusicSheetQuick552(title: "缓存", icon: "arrow.down.circle") {
                        run546 { offline546.download(list) }
                    }
                }
            }
            .padding(.bottom, 12)
            if playlistOpen546 {
                MusicSheetGroup552 {
                    MusicSheetSubRow552(title: "新建歌单并加入", icon: "plus") {
                        run546 { user.newPlaylist("新歌单 \(user.playlists.count + 1)", tracks: list.map(\.id)) }
                    }
                    if user.playlists.count > 4 {
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 0) { playlistRows546(list) }
                        }
                        .frame(height: 184)
                    } else {
                        playlistRows546(list)
                    }
                }
            }
            MusicSheetGroup552(last: true) {
                MusicSheetRow552(title: "选择歌曲…", icon: "checkmark.circle") {
                    run546(.present) { picked = []; selecting = true }
                }
                if !isRadio {
                    MusicSheetSep552()
                    MusicSheetRow552(title: "重新读取标签", icon: "tag") {
                        let tracks = list
                        run546 { readTagsToast933(tracks, title: "这 \(tracks.count) 首") }
                    }
                }
            }
        }
    }

    private func closeMenu546() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            showMenu546 = false
            playlistOpen546 = false
        }
    }

    /// 关弹窗后再执行（删除确认/多选栏等不被弹窗动画盖住）
    private func run546(_ kind941: MusicDelayedRun935.Kind941 = .data, _ action: @escaping () -> Void) {
        closeMenu546()
        MusicDelayedRun935.schedule(host: "listMore546", kind: kind941) { action() }   // 623 等系统 sheet 收完再推页/弹呈现；935 只认最新一次
    }

    @ViewBuilder private func playlistRows546(_ list: [MusicTrack]) -> some View {
        ForEach(user.playlists) { p in
            MusicSheetSubRow552(title: p.name, icon: "music.note.list") {
                run546 { user.add(list.map(\.id), to: p.id) }
            }
        }
    }

    /// 1.23.545 真实排序：播放次数（MusicUserData.plays）/ 最近播放（playLog 最新时间）/ 歌名
    private func sorted545(_ list: [MusicTrack]) -> [MusicTrack] {
        switch sort545 {
        case .plays:
            return list.sorted { (user.plays[$0.id] ?? 0) > (user.plays[$1.id] ?? 0) }
        case .recent:
            var last: [String: Date] = [:]
            for m in user.playLog { if (last[m.id] ?? .distantPast) < m.at { last[m.id] = m.at } }
            return list.sorted { (last[$0.id] ?? .distantPast) > (last[$1.id] ?? .distantPast) }
        case .title:
            return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    /// 1.23.545 播放实心白（黑字、无外发光）/ 随机 629 实心白16%，高 48、间距 12、无 ♡
    private func playPair545(_ list: [MusicTrack]) -> some View {
        HStack(spacing: 12) {
            Button { player.play(list) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill").font(.system(size: 15, weight: .semibold))
                    Text("播放").font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(Color.white)   // 781 播放黑实心白字（原白胶囊白底不可见）
                .frame(maxWidth: .infinity).frame(height: 48)
                .background { Capsule().fill(Color.black) }
                .contentShape(Capsule())
            }
            Button { player.play(list, shuffled: true) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "shuffle").font(.system(size: 15, weight: .semibold))
                    Text("随机").font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(Color.primary)   // 781 随机浅灰底黑字
                .frame(maxWidth: .infinity).frame(height: 48)
                .background { Capsule().fill(Color.black.opacity(0.06)) }
                .contentShape(Capsule())
            }
        }
        .buttonStyle(.plain)
        .disabled(list.isEmpty)
        .opacity(list.isEmpty ? 0.5 : 1)
    }

    /// 1.23.545 分区行：左「共 N 首 · 按…」+ 右「排序 ⌄」胶囊（真切换）
    private func sectionRow545(count: Int) -> some View {
        HStack(alignment: .center) {
            Text("共 \(count) 首 · \(sort545.caption)")
                .font(.system(size: 15))
                .foregroundStyle(Color.black.opacity(0.6))   // 781 白底深字
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            LockedMenu {
                ForEach(Sort545.allCases, id: \.self) { s in
                    Button { sort545 = s } label: {
                        if s == sort545 { Label(s.rawValue, systemImage: "checkmark") }
                        else { Text(s.rawValue) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("排序").font(.system(size: 13, weight: .medium))
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color.black.opacity(0.85))   // 781 排序胶囊深字浅灰底
                .padding(.horizontal, 12).frame(height: 30)
                .contentShape(Capsule())
                .background { Capsule().fill(Color.black.opacity(0.06)) }
            }
            .accessibilityLabel("排序")
        }
    }

    /// 1.23.545 一整块卡排行，629 改平淡底白8%圆角20，行间细分隔线从歌名左开始
    private func rankCard545(_ list: [MusicTrack], topPlays: Double, rankTint: Color) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                if i > 0 {
                    Rectangle().fill(Color.black.opacity(0.08))   // 781 白底分隔翻黑
                        .frame(height: 0.5)
                        .padding(.leading, 108).padding(.trailing, 16)
                }
                rankRow545(t, rank: i + 1, list: list, index: i, topPlays: topPlays, rankTint: rankTint)
            }
        }
        .padding(.vertical, 6)
        // 781 白底浅灰卡圆角20（原 629 白8%）
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(SourceInk759.card)
        }
    }

    private func rankRow545(_ t: MusicTrack, rank: Int, list: [MusicTrack], index: Int,
                            topPlays: Double, rankTint: Color) -> some View {
        let plays = user.plays[t.id] ?? 0
        let now: Bool = player.current?.id == t.id
        return HStack(spacing: 0) {
            Button {
                if selecting {
                    if picked.contains(t.id) { picked.remove(t.id) } else { picked.insert(t.id) }
                } else {
                    player.play(list, start: index)
                }
            } label: {
                HStack(spacing: 0) {
                    // 排名：前三主色派生浅亮色，其余白 45%
                    if selecting {
                        MusicCheck(on: picked.contains(t.id)).frame(width: 26)
                    } else {
                        Text("\(rank)")
                            .font(.system(size: 15, weight: rank <= 3 ? .bold : .medium))
                            .monospacedDigit()
                            .foregroundStyle(rank <= 3 ? rankTint : Color.black.opacity(0.45))   // 781
                            .frame(width: 26)
                    }
                    MusicCover(cover: t.cover, size: 44, corner: 8, gen: (t.title, t.artist))
                        .musicCoverRim(8)
                        .padding(.leading, 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title.isEmpty ? "未知歌曲" : t.title)
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(now ? rankTint : Color.primary)   // 781 白底深字，正在播放压深主色
                            .lineLimit(1).minimumScaleFactor(0.8)
                        AlbumTitle886(rawTitle: t.albumTitle, size: 12.5, weight: .regular, tint: Color.black.opacity(0.55), badgeTint: Color.black.opacity(0.45), minScale: 0.8)   // 886
                        // 沿用歌手页播放次数进度条：高 3、底白 14%、填充白 75%、按第一名换算
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.black.opacity(0.10))   // 781 次数条翻黑
                                Capsule().fill(Color.black.opacity(0.75))
                                    .frame(width: g.size.width * CGFloat(min(1, Double(plays) / max(topPlays, 1))))
                            }
                        }
                        .frame(height: 3)
                        .padding(.top, 2)
                        .opacity(plays > 0 ? 1 : 0.35)
                    }
                    .padding(.leading, 12)
                    Spacer(minLength: 8)
                    Text("\(plays) 次")
                        .font(.system(size: 13)).monospacedDigit()
                        .foregroundStyle(Color.black.opacity(0.45))   // 781
                        .fixedSize()
                }
                .padding(.leading, 16)
                .frame(height: 66)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // 935 长按菜单只挂主区：长按 ⋯ 不再触发行菜单；多选不挂空菜单吞触摸
            .lockedMenu935(enabled: !selecting) { TrackMenu(tracks: [t], onSelect: { picked = [t.id]; selecting = true }) }
            // 最右 ⋯ 真实菜单（点整行播放，无 ▶ 圆钮）
            TrackMenu550Button(track: t, hideArtist: true) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.7))   // 781
                    .frame(width: 40, height: 66)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多").hit44(2)   // 935 ⋯ 命中 40→44 宽
            .padding(.trailing, 6)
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
            LazyVGrid(columns: cols, spacing: 14) {
                ForEach(MusicArtistData.albums(name)) { a in
                    NavigationLink(value: MusicZoom.route(a.id, "artistAll#" + scope)) {
                        VStack(alignment: .leading, spacing: 4) {
                            MusicCover(cover: a.cover, gen: (a.title, a.artist))
                                .musicZoomSource(a.id, row: "artistAll#" + scope, corner: 8)
                                .musicCoverRim(8)
                            AlbumTitle886(rawTitle: a.title, size: 13.5, weight: .medium)   // 886
                            Text([a.year.map { String($0) }, "\(a.tracks.count) 首"].compactMap { $0 }.joined(separator: " · "))
                                .font(.system(size: 12)).foregroundStyle(.secondary)   // 889 字号锁定（原 caption 跟系统变）
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .padding(.bottom, 90)
        }
        .whitePage758()   // 781 歌手专辑二级页白底+light+字号锁定（题 primary/次行 secondary 随 light 翻深）
        .whiteTopBar922()   // 922 顶部白衬底，滚动内容不压标题/状态栏
        .navigationTitle("\(name) 的专辑")
        .navigationBarTitleDisplayMode(.inline)   // 922 同歌手 MV 页，标题居中顶栏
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
        v.activeTintColor = .white   // 1.23.383 取消极光：AirPlay 激活色改白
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
    /// 1.23.509 手机大封面边长加大：屏宽约 74%（440 屏约 326、393 屏约 291），
    /// 玻璃框再 +16；矮屏按屏高 36% 封顶防挤标题/进度/控制（667 高约 240）。
    /// 上下 Spacer 吸收增高，上方留白自然收掉。iPad regular 仍走 300 分支不变。
    /// 653 大封面播放页：手机铺满宽度正方形（顶到状态栏）；iPad regular 仍 300 不超屏
    @MainActor static func cover(_ width: CGFloat) -> CGFloat {
        width >= 700 ? 300 : min(width, Device.windowSize.height * 0.55)
    }

    /// 大海报判定唯一口径（播放页 phone654 与 MusicExpand 飞行封面共用，
    /// 两处不再各写一套尺寸/电台/有声书条件）：手机竖屏、非电台非有声书。
    /// 889 横屏半屏误入大海报：iPad 横屏分屏半屏窗口宽<高（如 590×820、宽高比 0.72），
    /// 旧判定只看宽<高+宽<700 就进手机大海报，封面 590+控件约 355 超高、底部四键被裁。
    /// 改宽高比判定：手机竖屏宽高比 ≤0.563（SE/Plus 375/667、414/736），阈值 0.58
    /// 留余量、手机竖屏样子不变；半屏 0.67~0.76 落回卡片单栏并按可用高压缩封面。
    /// 1/3 分屏（375×820、比 0.46）与手机同宽同形仍走大海报且装得下，不在本批范围。
    static func bigPoster654(width: CGFloat, height: CGFloat, isRadio: Bool, isBook: Bool = false) -> Bool {
        !isRadio && !isBook && width < 700 && width <= height * 0.58
    }

    /// 宽矮封面区（高 < 宽的 390 区）判定唯一口径，morphCover 与飞行封面共用。
    static func bigPosterZone654(_ r: CGRect) -> Bool {
        r.width > 200 && r.height < r.width
    }
}

/// 651 播放队列正在播放三柱动画（.q-eq：宽 3 粉 #ff6b8b、高 4↔14、错峰 0/.2/.4s）
struct QueueEq651: View {
    @State private var up651 = false
    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color(red: 0xFF / 255, green: 0x6B / 255, blue: 0x8B / 255))
                    .frame(width: 3, height: up651 ? 14 : 4)
                    .animation(.easeInOut(duration: 0.45)
                        .repeatForever(autoreverses: true)
                        .delay(Double(i) * 0.2), value: up651)
            }
        }
        .frame(height: 14, alignment: .bottom)
        .onAppear { up651 = true }
        .accessibilityHidden(true)
    }
}

/// 805 播放页无玻璃图标按钮（用户代码原样）：只有白色图标 + 极淡投影，按下缩放变暗。
/// tint 仅供已收藏粉心例外（#ff6b8b 既定批准），其余恒白。
struct PlainIconButton: View {
    let systemName: String
    var size: CGFloat = 22
    var weight: Font.Weight = .semibold
    var hitSize: CGFloat = 44
    var tint: Color = .white
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            PlainIconLabel(systemName: systemName, size: size, weight: weight, hitSize: hitSize, tint: tint)
        }
        .buttonStyle(PressFade())
    }
}

/// 805 无玻璃图标本体：菜单/路由等自带 Button 的标签共用同一外观
struct PlainIconLabel: View {
    let systemName: String
    var size: CGFloat = 22
    var weight: Font.Weight = .semibold
    var hitSize: CGFloat = 44
    var tint: Color = .white

    var body: some View {
        Image(systemName: systemName)
            .contentTransition(.symbolEffect(.replace))   // 818 805 symbolEffect 挂 Image 本体，挂按钮容器不生效
            .font(.system(size: size, weight: weight))
            .foregroundStyle(tint)
            .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
            .frame(minWidth: hitSize, minHeight: hitSize)
            .contentShape(.rect)
    }
}

struct PressFade: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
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
    /// 890 宽屏右栏是否显示歌词：真有歌词且用户没收起才分栏；无歌词/加载中整栏居中不留空右栏
    private var wideShowLyrics890: Bool { splitWide && wideLyrics890 && !player.lyrics.isEmpty }
    @Environment(\.nowPlayingInOverlay) private var inOverlay
    @Environment(\.nowPlayingCoverHidden) private var coverHidden
    @State private var goto: MusicGoto?
    // 935 删死呈现器 scrape（从未赋值，刮削走 MusicEditCenter）：死 sheet 占呈现链
    @State private var cardFrame: CGRect = .zero   // 1.23.151 封面卡在全局坐标的位置
    @State private var rootOrigin: CGPoint = .zero
    @State private var lyricsFrame: CGRect = .zero   // 1.23.252 歌词态左上小封面的位置
    /// 1.23.252 封面换歌横滑：封面上显示的这首（先定方向再换，旧的往一边滑走、新的从另一边进来）
    @State private var shown: MusicTrack?
    @State private var slideDir: CGFloat = 1
    @State private var lastIndex = 0
    @State private var pendingDir: CGFloat = 0
    @State private var dragX: CGFloat = 0
    @State private var cardAxis = 0
    @State private var collapseAxis935 = 0   // 935 拖收起轴锁：1=向下收起 2=其他方向不接管
    /// 1.23.275 iPad：播放页实际大小（分屏 / 台前调度改大小时跟着变）+ 宽度类别，决定是否分两栏
    @State private var box: CGSize = .zero
    /// 890 iPad 横屏歌词栏用户开关（默认开）：有歌词自动左播放右歌词，用户点歌词键/封面可收起居中
    @State private var wideLyrics890 = true
    @State private var mvFull914 = false      // 914 点 MV 画面全屏
    @State private var mvToken914 = 0         // 914 全屏退出后把画面容器搬回海报位
    private var isMV914: Bool { player.current?.isMV914 == true }
    @State private var currentCover740: UIImage?   // 740 播放页背景喂当前封面 UIImage
    @State private var coverSource741: String = ""   // 741 图与其来源成对，换歌瞬间旧图不配新 key 写缓存
    @State private var bgCover795: UIImage?   // 795 切歌背景保留上一套图，新图就绪才换（Seamless 内 0.4s 交叉淡化）
    @State private var bgKey795: String = ""   // 795 与 bgCover795 成对的来源
    @Environment(\.horizontalSizeClass) private var hSize
    /// 654 手机竖屏非电台：封面区固定高 390，下半控件/歌词同页切换（iPad/横屏/电台原样）
    private var phone654: Bool {
        player.current != nil && !splitWide && hSize != .regular
            && NowPlayingChrome.bigPoster654(width: Device.windowSize.width,
                                             height: Device.windowSize.height,
                                             isRadio: player.current.map { radioStation($0) != nil } ?? true)
    }

    /// 1067 手机音乐只改封面：348居中圆角18（440屏；小屏按比例收），
    /// 槽高/控件/背景取色律动全不动；MV锁定页不入，iPad不入。
    private var phone1067: Bool { phone654 && !isMV914 }
    private var coverSide1067: CGFloat { min(348, Device.windowSize.width * 348 / 440) }

    /// 1060 iPad 竖屏全屏大海报（用户「修改竖屏 大海报」，只竖屏）：regular 且窗口竖向、
    /// 非电台非 MV（MV 锁定页不动、横屏 splitWide/分屏窄窗现行不动、手机 phone654 零改动）。
    /// 封面贴顶铺满宽方图渐隐无玻璃框，控件居中封顶 560 走 old727 无玻璃主控，歌词同页切换参照手机。
    private var padBig1060: Bool {
        let sz: CGSize = box == .zero ? Device.windowSize : box
        return Device.isPad && hSize == .regular && !splitWide && sz.width >= 700 && sz.width <= sz.height   // 宽≥700 只全屏/近全屏竖屏，2/3分屏(≤683)现行不动
            && player.current != nil && !isMV914
            && !(player.current.map { radioStation($0) != nil } ?? true)
    }
    /// 1060 竖屏大海报布局槽高：视觉方图边长=窗宽贴顶（morphCover），槽高按可用高扣控件预留
    /// （old727 控件约 359 + 底边距 16 = 375，错误行再扣 34），标题落在渐隐尾段带投影；
    /// 834×1194 槽约 775、1024×1366 约 966、744×1133 约 714，底部四键不裁。
    private var padSlot1060: CGFloat {
        let ins = MusicExpandHost.windowInsets
        let avail = Device.windowSize.height - ins.top - ins.bottom
        // 1064 小窗（台前调度竖窗高不足）槽高下限520会把控件顶出屏，
        // 下限降360按可用高收缩，正常834/1024竖屏数值不变。
        return min(Device.windowSize.width,
                   max(360, avail - 375 - (player.error == nil ? 0 : 34)))
    }

    @Environment(\.verticalSizeClass) private var vSize889
    /// 889 可用高 = 舞台给的提案高（根部 frame(maxHeight:.infinity) 后 box 量到的就是它，
    /// 不是内容溢出后的自报高，否则预算跟着溢出走、永远算不准）；首帧 box 为零时用窗口高。
    private var availH889: CGFloat {
        box.height > 0 ? min(box.height, Device.windowSize.height) : Device.windowSize.height
    }
    /// 889 控件块预留高：标题 44+歌手 30+进度 52+时间 28+主控 76+音量 50+底部四键 60=340
    /// （实测约 335，留 5 余量；电台直播行版约 331 同样装得下），错误行出现再 +24。
    private var controlsReserve889: CGFloat { 340 + (player.error == nil ? 0 : 24) }
    /// 889 封面边长上限（宽屏/单栏/电台台标共用）：可用高-顶栏 56-上下 Spacer 24-控件预留-底边距 16。
    /// 横屏矮窗（如 iPad mini 横屏可用高约 700）封面压到约 264，底部四键不再被裁；
    /// 可用高 <596 的极矮窗封面下限 160 仍会超支（iPhone 横屏被方向锁挡住，见回报未根治）。
    private var coverBudget889: CGFloat {
        max(160, availH889 - NowPlayingChrome.top - 24 - controlsReserve889 - 16)
    }
    /// 889 手机竖屏同形窗口（宽高比口径同 bigPoster654）：这类窗口封面/控件宽一律原样不动。
    private var phonePortrait889: Bool {
        Device.windowSize.width < 700 && Device.windowSize.width <= Device.windowSize.height * 0.58
    }
    /// 889 非手机竖屏时封面再受可用高预算与窗宽-48（玻璃框 +16 两侧留边）双上限。
    private func fittedCover889(_ base: CGFloat) -> CGFloat {
        phonePortrait889 ? base : min(base, coverBudget889, max(160, Device.windowSize.width - 48))
    }
    /// 889 单栏卡片封面：原口径（iPad regular≥700 宽 300、其余 cover(宽)）再过可用高预算。
    /// 修横屏半屏/2-3 分屏：590×820 原封面 451→340、755×744 原 300→264，总高装进可用高。
    private func singleCover889() -> CGFloat {
        let base: CGFloat = hSize == .regular && Device.windowSize.width >= 700
            ? 300 : NowPlayingChrome.cover(Device.windowSize.width)
        return fittedCover889(base)
    }
    /// 889 单栏控件宽：手机竖屏整宽原样；其余封顶 560 居中（原 iPad 竖屏口径扩到
    /// 横屏半屏/手机横屏，波浪条/底部四键不再拉满窗宽）。
    private func controlsWidth889() -> CGFloat {
        phonePortrait889 ? Device.windowSize.width : min(Device.windowSize.width, 560)
    }

    var body: some View {
        // 播放页固定深色：当前 cover 模糊 + 深蓝紫遮罩（NowPlayingBackdrop），统一白字
        let fg: Color = .white
        let big653 = phone654 || padBig1060   // 1060 iPad 竖屏同大海报路径
        // 741 只有来源与当前歌曲封面一致的图才喂背景
        let coverSrc741 = player.current?.cover ?? ""
        let matchedCover741: UIImage? = coverSource741 == coverSrc741 ? currentCover740 : nil
        // 795 High7：背景用图 = 当前匹配图 ?? 上一套保留图。切歌瞬间新图未
        // 就绪时 matched 为 nil，原先直接退回流动兜底/palette fallback 闪一
        // 下且与封面横滑不同步；现在保留上一套喂 Seamless/流动层，新图就绪
        // 才切，Seamless 内部 0.4s 交叉淡化（对齐横滑 spring 0.42）。
        // 无封面歌曲由下方 cover task 清空保留图，不永久挂上一首。
        let bgCoverShown795: UIImage? = matchedCover741 ?? bgCover795
        let bgKeyShown795: String = matchedCover741 != nil ? coverSrc741 : bgKey795
        // 746 双色取色：图与来源成对才算（795 跟背景保留图成对），无封面 fallback
        let palette746: ArtworkColors = bgCoverShown795?.cgImage.map {
            ArtworkPalette.extract(from: $0, cacheKey: bgKeyShown795)
        } ?? .fallback
        VStack(spacing: 0) {
            if !big653 { nowPlayingHeader(fg: fg) }
            if let t = player.current, splitWide, radioStation(t) == nil {
                wideLayout(t, fg: fg)
            } else if let t = player.current {
                if let st = radioStation(t) {
                    // 1.23.124 电台：居中台标卡（没台标就按台名生成），没有歌词
                    Spacer(minLength: 12)
                    RadioLogo(station: st, size: fittedCover889(min(Device.windowSize.width - 120, 300)))   // 889 横屏矮窗台标同封面预算压缩，手机竖屏原样
                        .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
                    Spacer(minLength: 12)
                } else if showLyrics && !big653 {   // 1060 iPad 竖屏歌词同页切换同手机，不走小封面页
                    // 1.23.151：歌词态；1.23.252 第四阶段：封面（下面 overlay 那张）缩到左上角、歌名在旁边，下面歌词淡入
                    // 点小封面 / 歌名或歌词空白处回到封面卡；覆盖层里在这一行往下拖收起
                    // 1.23.366 照图2：小封面往上提（musicTop 6），只显示歌名 + 小字歌手名（去专辑名），
                    // 右侧心号收藏 + 三点菜单与歌名/歌手平行居中；点小封面/歌名回大海报，按钮不触发回退
                    HStack(alignment: .center, spacing: 12) {
                        HStack(spacing: 12) {
                            if isMV914 { mvSlot914(width: 160, corner: 10) }   // 914 歌词态 MV 缩小窗继续播，点按全屏
                            else { Color.clear.frame(width: LyricsMiniArt.size, height: LyricsMiniArt.size) }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(t.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                                if !t.artist.isEmpty {
                                    Text(t.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { flip(false) }
                        Spacer(minLength: 0)
                        HStack(spacing: 8) {   // 805 歌词态标题右侧无玻璃（心22/⋯20 bold，spacing8）
                            PlainIconButton(systemName: fav.isTrackFavorite(t.id) ? "heart.fill" : "heart", size: 22,
                                            tint: fav.isTrackFavorite(t.id) ? Color(red: 1, green: 107/255, blue: 139/255) : .white) {
                                fav.toggleTrack(t.id)
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                            .accessibilityLabel(fav.isTrackFavorite(t.id) ? "取消收藏" : "收藏")
                            TrackMenu550Button(track: t, onGoto: { r in
                                if !MusicNav.open(r) { goto = MusicGoto(route: r) }
                            }, onLyrics: { flip(true); player.searchLyricsOnline() }, playerSheet: true) {
                                PlainIconLabel(systemName: "ellipsis", size: 20, weight: .bold)
                            }
                            .buttonStyle(PressFade())
                            .accessibilityLabel("更多")
                        }
                    }
                    // 1.23.266 左边距与歌词行一致（28）；1.23.366 顶部上提照图2；歌词从小封面下 24 开始
                    .padding(.horizontal, LyricsMiniArt.leading).padding(.top, LyricsMiniArt.musicTop)
                    .padding(.bottom, LyricsMiniArt.below)
                    .gesture(collapseDrag, including: inOverlay ? .all : .subviews)
                    .transition(.opacity)
                    LyricsPane(big: true, onActivity: nil, onBlank: { flip(false) })
                        .frame(maxHeight: .infinity).clipped()
                        .transition(.opacity)
                } else if big653 {
                    if phone1067 && showLyrics {
                        // 1067 歌词态：下面控件淡出（下半只歌词），顶部小封面+标题歌手，
                        // 点小封面/标题或歌词空白回封面态；心/三点保留不触发回退
                        HStack(alignment: .center, spacing: 12) {
                            HStack(spacing: 12) {
                                Color.clear.frame(width: LyricsMiniArt.size, height: LyricsMiniArt.size)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(t.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                                    if !t.artist.isEmpty {
                                        Text(t.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                                    }
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { flip(false) }
                            Spacer(minLength: 0)
                            HStack(spacing: 8) {
                                PlainIconButton(systemName: fav.isTrackFavorite(t.id) ? "heart.fill" : "heart", size: 22,
                                                tint: fav.isTrackFavorite(t.id) ? Color(red: 1, green: 107/255, blue: 139/255) : .white) {
                                    fav.toggleTrack(t.id)
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                                .accessibilityLabel(fav.isTrackFavorite(t.id) ? "取消收藏" : "收藏")
                                TrackMenu550Button(track: t, onGoto: { r in
                                    if !MusicNav.open(r) { goto = MusicGoto(route: r) }
                                }, onLyrics: { flip(true); player.searchLyricsOnline() }, playerSheet: true) {
                                    PlainIconLabel(systemName: "ellipsis", size: 20, weight: .bold)
                                }
                                .buttonStyle(PressFade())
                                .accessibilityLabel("更多")
                            }
                        }
                        .padding(.horizontal, LyricsMiniArt.leading).padding(.top, LyricsMiniArt.musicTop)
                        .padding(.bottom, LyricsMiniArt.below)
                        .transition(.opacity)
                    } else if isMV914 {
                        // 914 MV：海报位换 16:9 画面（无放大钮，点画面全屏），下方控件不变
                        Spacer(minLength: 28)
                        // 973 矮窗高度预算封顶（手机竖屏预算恒够、整宽不变；Stage Manager 矮窗不裁底部四键）
                        mvSlot914(width: min(box.width > 0 ? box.width : Device.windowSize.width,
                                             coverBudget889 * 16 / 9), corner: 0)
                    } else {
                        // 732 按用户 PlayerCover：布局占正方形（边长=宽），封面高=边长+状态栏高并上推进状态栏，
                        // 歌名紧跟正方形下沿位置不变；整个 VStack 不 ignoresSafeArea，底部不压 Home 条
                        coverSlot(box.width > 0 ? box.width : Device.windowSize.width,
                                  height654: padBig1060 ? padSlot1060
                                             : (box.width > 0 ? box.width : Device.windowSize.width))   // 1060 槽高扣控件预留，视觉方图仍窗宽贴顶
                    }
                } else {
                    Spacer(minLength: 12)
                    if isMV914 {
                        mvSlot914(width: min(Device.windowSize.width - 48, singleCover889() * 16 / 9,
                                             coverBudget889 * 16 / 9), corner: 14)   // 973 高度预算封顶同上
                    } else {
                        coverSlot(singleCover889())   // 889 按可用高分配封面，横屏不再超支裁底部四键
                    }
                    Spacer(minLength: 12)
                }
                if big653 {
                    // 654 下半同页切换：控件 ⇄ 歌词交叉淡入，歌词页点海报退出（coverSlot）
                    // 731 歌词/按钮不互压：按钮先0.14秒消失，歌词延迟0.12秒再出；收起歌词先走
                    // 935 条件实例化：原控件与歌词同驻 ZStack 只靠 opacity 切，
                    // 隐藏歌词的逐字 30fps + 隐藏控件的波浪/音量轮询双跑。过渡时序不变。
                    ZStack {
                        if showLyrics {
                            LyricsPane(big: true, full654: true, plain1060: padBig1060, onActivity: nil, onBlank: { flip(false) })   // 1060 iPad 竖屏歌词空态去玻璃
                                .padding(.bottom, 8)
                                .transition(.asymmetric(
                                    insertion: .opacity.combined(with: .offset(y: 12))
                                        .animation(.easeOut(duration: 0.26).delay(0.12)),
                                    removal: .opacity.animation(.easeIn(duration: 0.12))))
                        } else {
                            controlsBlock(t, width: padBig1060 ? min(560, Device.windowSize.width) : (box.width > 0 ? box.width : Device.windowSize.width), fg: fg, old727: true, plainPill1060: padBig1060)   // 1060 控件居中封顶560
                                .transition(.opacity.animation(.easeOut(duration: 0.14)))
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .zIndex(2)   // 730 歌名/歌手/控件/歌词恒在海报渐隐之上，不被遮挡
                } else if !showLyrics || RadioStore.isRadio(t) {
                    // 1.23.442 iPad 竖屏控制块限宽 560 居中；889 扩到横屏半屏，手机竖屏整宽原样
                    controlsBlock(t, width: controlsWidth889(), fg: fg)
                }
            } else {
                Spacer()
                Text("没有在播放").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.bottom, 16)
        .frame(width: Device.windowSize.width)
        .frame(maxHeight: .infinity)   // 889 box 量到舞台提案高（可用高）而非溢出内容高；装得下时各态本就填满提案高，样子不变
        .onGeometryChange(for: CGSize.self) { $0.size } action: { s in if s != box { box = s } }
        .overlay(alignment: .topLeading) {
            // 1.23.252 歌词态小封面的位置：一直量着（不占布局，和歌词态那一行的占位重合），切换时封面直接飞到准确位置
            // 1.23.266 修：原来 onGeometryChange 挂在 padding 外面，量到的是「左边距+封面」整块（≈84×83，原点贴屏幕左上），
            // 小封面因此贴死左边、偏大；改为先量封面本身再加 padding
            Color.clear.frame(width: LyricsMiniArt.size, height: LyricsMiniArt.size)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { lyricsFrame = $0; if showLyrics && !splitWide && (!phone654 || phone1067) && !padBig1060 { ex.reportCover($0) } }   // 1067 手机歌词态落点=小封面
                .padding(.leading, LyricsMiniArt.leading).padding(.top, (phone1067 ? 0 : NowPlayingChrome.top) + LyricsMiniArt.musicTop)   // 1067 无顶栏，小封面贴把手下
                .allowsHitTesting(false)
        }
        // 730 海报改背景层（原 overlay 盖在 VStack 上，渐隐下沿压住歌名歌手）：海报顶状态栏不留空/色块，
        // 文字控件在 VStack 里恒为最上层；把手仍 overlay 在最上面
        .clipped()   // 749 先裁内容再挂背景封面，封面伸到屏顶不被裁掉
        .background(alignment: .topLeading) { morphCover.opacity(coverHidden || isMV914 ? 0 : 1).zIndex(0) }   // 914 MV 海报位是画面，不叠封面
        // 封面点按/拖动区与视觉对齐：749 视觉封面在全局 (0,0,W,W)（顶到屏顶），
        // 但布局 slot 在安全区下方（y=safeTop 起高 W），原手势挂 slot 时顶部
        // safeTop 一条点不到、底部多出 safeTop 压到歌名区。手势改挂与视觉
        // 同矩形的透明 overlay（ignoresSafeArea 顶到屏顶），slot 只占布局不再接手势；
        // 749 规格不动（清晰方形顶屏顶、顶部无模糊、中间 0.72 渐隐），把手 overlay 在其后仍最上。
        .overlay(alignment: .topLeading) {
            if big653 && !isMV914 && !(phone1067 && showLyrics) {   // 1067 歌词态透明层撤掉，顶部心/三点可点、点标题/歌词空白回封面
                Color.clear.frame(width: box.width > 0 ? box.width : Device.windowSize.width,
                                  height: padBig1060 ? padSlot1060 : (box.width > 0 ? box.width : Device.windowSize.width))   // 1060 点按区只到槽底，不压标题行
                    .contentShape(Rectangle())
                    .onTapGesture { flip(!showLyrics) }
                    .gesture(cardDrag)   // 左右滑切歌 / 竖向拖收起，同原 slot 手势
                    .accessibilityHidden(true)   // 无障碍入口保留在 coverSlot，不重复
                    .ignoresSafeArea()
            }
        }
        .overlay(alignment: .top) {
            // 653 下拉把手叠大封面顶部（安全区顶 +8），点按收起同旧顶栏
            if big653 {
                Capsule().fill(Color.white.opacity(0.7)).frame(width: 40, height: 5)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .padding(.top, 8)
                    .frame(width: 44, height: 44, alignment: .top)   // 657 视觉不变，命中区扩到 44 高
                    .opacity(showLyrics ? 0 : 1)   // 656 歌词页把手隐藏（照完整代码）
                    .contentShape(Rectangle())
                    .allowsHitTesting(!showLyrics)   // 657 歌词态隐形把手不可点
                    .onTapGesture { if inOverlay { ex.collapse() } else { dismiss() } }
                    .accessibilityLabel("收起播放页").accessibilityAddTraits(.isButton)
                    .accessibilityHidden(showLyrics)
            }
        }
        // 973 MV 全屏独立呈现锚点：恒驻 1×1 透明视图单独挂 fullScreenCover，
        // 不与根部前往/队列 sheet 同锚点、也不随四槽切换/过渡增删（原挂槽本体竞态）；
        // onDismiss  bump token 把表面搬回当前槽，dismiss 期槽内缩略图占位不黑闪
        .overlay(alignment: .topLeading) {
            Color.clear.frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .fullScreenCover(isPresented: $mvFull914, onDismiss: {
                    // 973 释放全屏表面所有权再 bump token，内嵌槽把容器搬回海报位
                    player.mvFullscreenClaim973 = false
                    mvToken914 += 1
                }) {
                    MVFullscreen914 {
                        // 973 退出先回竖屏再关 cover（同影视 leavePlayer 口径）：
                        // 原先只靠 onDisappear 请求竖屏，用户视频退出后播放页仍横向挤压；
                        // iPad 不锁方向、直关不关动画
                        if Device.isPad {
                            mvFull914 = false
                        } else {
                            OrientationLock.leavePlayer { mvFull914 = false }
                        }
                    }   // 914 退出回音乐页，进度不断
                }
        }
        // 973 High7 歌词态 loading/error 覆盖层：歌词态 controlsBlock 被条件实例化掉，
        // 转圈/错误行都在里面看不见；歌词态底部浮胶囊复用同一 player.loading/error+重试。
        // 宽屏歌词右栏时左栏控件常驻，不重复叠。电台无歌词态不叠。
        .overlay(alignment: .bottom) {
            if showLyrics, !splitWide, let cur973 = player.current, radioStation(cur973) == nil {
                lyricsState973
                    .padding(.bottom, 28)
            }
        }
        .onChange(of: showLyrics) { _, _ in mvToken914 += 1 }   // 973 歌词小窗⇄主槽换槽后强制表面搬家
        .onChange(of: splitWide) { _, _ in mvToken914 += 1 }    // 973 iPad 旋转换槽同上
        .contentShape(Rectangle())
        // 1.23.252 覆盖层里：封面卡态整页往下拖收起（按钮、进度条、音量条自己的手势优先）；歌词态只在顶部那一行拖
        .gesture(collapseDrag, including: inOverlay && !showLyrics ? .all : .subviews)
        .environment(\.colorScheme, .dark)
        // 747 用户接入：白字 + FluidArtworkBackground Metal 流动背景置于最底层
        // （铺满大封面 morphCover 在其上层保留，歌词/控制器 zIndex2 最上层不变）；
        // colors 传 746 ArtworkPalette 双色（Metal 未就绪兜底渐变）；748 audio 传
        // MusicPlayer 的 FluidAudioAnalyzer（系统解码 tap 喂真实 PCM 律动，MPV/VLC 只流动）；
        // 换歌内部 0.6 秒交叉过渡，暂停流动停。
        // 741 图与来源成对：只有 matchedCover741 才喂，旧图不配新 key。
        .foregroundStyle(.white)
        .background {
            // 794 手机大海报态五层无缝背景：①重模糊60 ②793流动律动（mask 下半）
            // ③过渡模糊22，④清晰封面 morphCover 在上层 background，⑤压暗在其上。
            // 无封面图退回原流动背景/palette 兜底；iPad/横屏/卡片态原全屏流动不变。
            if big653, !isMV914, let cover794 = bgCoverShown795 {
                SeamlessCoverBackground(image: cover794, imageKey: bgKeyShown795) {
                    fluidBackground794(artwork: bgCoverShown795, key: bgKeyShown795, palette: palette746, ceiling1077: nil)
                }
            } else {
                fluidBackground794(artwork: bgCoverShown795, key: bgKeyShown795, palette: palette746)
            }
        }
        .task(id: player.current?.cover ?? "") {
            guard let cover = player.current?.cover, !cover.isEmpty else {
                currentCover740 = nil; coverSource741 = ""
                bgCover795 = nil; bgKey795 = ""   // 795 无封面歌曲清保留图，退 palette 兜底不挂上一首
                return
            }
            if let cached = ArtworkManager.cached(cover, .thumb) ?? ArtworkManager.cached(cover, .hero) {
                currentCover740 = cached; coverSource741 = cover; return
            }
            let img = await ArtworkManager.shared.image(cover, .thumb)
            guard !Task.isCancelled, player.current?.cover == cover else { return }   // 741 图与来源一致才落
            currentCover740 = img; coverSource741 = cover
        }
        .animation(flipSpring, value: showLyrics)
        .animation(flipSpring, value: wideShowLyrics890)   // 890 歌词有无动态切换同一弹簧，左栏身份不变滑过去不跳乱
        // 1.23.32：点歌词按钮 / 封面 → 直接整页歌词（不带播放器）；歌词页里点上面封面区域才把播放控制叫出来
        .onChange(of: ex.lyrics) { _, v in
            ex.reportCover(phone1067 ? (v && !splitWide ? lyricsFrame
                                        : CGRect(x: (Device.windowSize.width - coverSide1067) / 2,
                                                 y: MusicExpandHost.windowInsets.top + (Device.windowSize.width - coverSide1067) / 2,
                                                 width: coverSide1067, height: coverSide1067))   // 1067 落点348居中/歌词小封面
                           : phone654 || padBig1060 ? CGRect(x: 0, y: 0, width: Device.windowSize.width, height: Device.windowSize.width)   // 749/1060 落点=屏顶 y=0 正方形
                           : (v && !splitWide ? lyricsFrame : cardFrame))
        }
        .onAppear {
            shown = player.current; lastIndex = player.index; player.setFluidPageVisible748(true)   // 748 播放页可见才采样
            if let m = matchedCover741 { bgCover795 = m; bgKey795 = coverSrc741 }   // 795 首帧背景保留图就位
        }
        .onChange(of: currentCover740.map { ObjectIdentifier($0) }) { _, _ in
            // 795 新封面图就绪（缓存命中/异步加载/同源换图）才更新背景保留图，
            // 与图成对的来源一起换；切歌未就绪期间背景保持上一套不闪。
            if !coverSource741.isEmpty, let img = currentCover740 {
                bgCover795 = img; bgKey795 = coverSource741
            }
        }
        .onDisappear { player.setFluidPageVisible748(false) }
        .onChange(of: player.current?.id) { _, _ in trackChanged() }
        // 930 MV 全屏呈现改挂 mvSlot914 本体（见下），根部不再挂 fullScreenCover：
        // 根部同一视图叠 fullScreenCover+前往 sheet+刮削 sheet+队列弹窗四套呈现，
        // SwiftUI 同一锚点多套呈现互相抢，点 MV 画面 mvFull914 置 true 也不弹。
        .sheet(item: $goto) { g in
            NavigationStack {
                MusicRouteView(route: g.route)
                    .navigationDestination(for: MusicRoute.self) { MusicRouteView(route: $0) }
                    .toolbar { ToolbarItem(placement: .topBarLeading) { Button { goto = nil } label: { Image(systemName: "chevron.down") }.accessibilityLabel("收起") } }
            }
            .modifier(MusicDeleteHost())
            .modifier(MusicEditHost())
            .dynamicTypeSize(.large)   // 889 字号锁定：播放页弹出的前往页同锁
            .sheetSize623(.large, corner787: 38)   // 623 前往页大弹窗
        }
        // 651 播放队列弹窗按 HTML：623 fixed 62% 贴底盖底栏、底 #1c1c1f，
        // 粉色仅此弹窗（用户 2026-12-21 批准照加，不扩散到其他音乐页）
        .bookSheetGlass787(isPresented: $showQueue, size: .fixed) {   // 787 玻璃底圆角38
            queueSheet651
                .environment(\.colorScheme, .dark)
                .environment(\.isSheetGlass787, true)
                .preferredColorScheme(.dark)
                .dynamicTypeSize(.large)   // 字号锁定
                .modifier(MusicDeleteHost())
                .modifier(MusicEditHost())
        }
        // 781 播放页恒深底（流体背景+白字）：根部显式清白页标记，
        // ⋯菜单/队列/行菜单不随打开前的白页翻白（前往页里白二级页自挂标记）
        .environment(\.isWhitePage758, false)
        .dynamicTypeSize(.large)   // 889 字号锁定补播放页根部：歌词态标题/时间/直播/错误行/歌词页/音质胶囊等语义字号恒定，不跟系统文字大小变（固定 .system(size:) 本就锁定）；.large 为默认档，默认设置下样子不变
    }

    /// 973 歌词态状态胶囊：加载转圈写明、失败明说可重试（复用 controlsBlock 同一状态/动作 player.toggle）
    @ViewBuilder private var lyricsState973: some View {
        if player.loading || player.buffering973 {
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                Text(player.loading ? "正在加载…" : "正在缓冲…").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            }
            .padding(.horizontal, 18).frame(height: 44)
            .background(Capsule().fill(.black.opacity(0.55)))
            .allowsHitTesting(false)   // 加载胶囊不挡歌词点按/翻回封面
            .accessibilityElement(children: .combine)
            .accessibilityLabel(player.loading ? "正在加载" : "正在缓冲")
        } else if let err973 = player.error, !player.playing {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 16)).foregroundStyle(.orange)
                Text(err973).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white).lineLimit(2)
                Button("重试播放") { player.toggle() }
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 16).frame(height: 36)
                    .background(Color.white, in: Capsule())
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.black.opacity(0.6)))
            .padding(.horizontal, 24)
        }
    }

    /// 914 MV 画面槽：16:9，点按自动全屏（无放大钮，用户定版）
    /// 915 暂停时画面框平滑缩小居中带圆角，播放恢复原大（spring）；
    /// 916 用户：还要再小一点，92% 改 84%，暂停圆角相应加大到至少 20（缩放后视觉约 17）。
    /// 全屏态不走此槽、不缩。布局框不变只缩放视觉，下方控件不跳动。
    private func mvSlot914(width w: CGFloat, corner: CGFloat) -> some View {
        // 930 点画面不跳全屏修复：透明 Button 盖在视频表面上接点按（AV layer/
        // MPVView/VLC drawable 都是 UIKit 表面，SwiftUI onTapGesture 挂 representable
        // 上点按可能被表面吞；Button 恒优先于父级歌词头 flip 手势与整页拖收起）。
        // 无放大钮定版不变，Button 全透明无视觉。
        // 973 全屏呈现锚点搬离槽本体：四槽（大海报/单栏/歌词小窗/宽屏左栏）共用
        // $mvFull914 绑定、过渡期两槽同存时锚点竞态，退出 dismiss 期海报位黑闪；
        // 改挂根部独立 1×1 锚点（见 body 973 overlay），槽只负责画面与点按。
        // 973 84% 只缩画面层、点按层保持整框：原先缩放含 Button，外圈一圈点不进全屏，
        // 歌词态还穿透到 flip 手势。错误/加载/播完不缩（只真暂停缩，定版 84% 不变）。
        let ended973 = player.duration > 0 && player.elapsed >= player.duration - 0.5
        let shrink973 = !player.playing && player.error == nil && !player.loading && !ended973
        return ZStack {
            ZStack {
                Color.black
                // 973 表面搬家/加载遮挡期间缩略图占位：全屏退出 dismiss 期、换支首帧前
                // 不再纯黑/上一支末帧；表面就绪后盖住缩略图，播放画面不变
                if let cur973 = player.current { MVThumbView(mv: cur973) }
                MVSurface914(token: mvToken914, trackID973: player.current?.id ?? "",
                             conceal973: player.loading)
            }
            .frame(width: w, height: w * 9 / 16)
            .clipShape(RoundedRectangle(cornerRadius: shrink973 ? max(corner, 20) : corner,
                                        style: .continuous))
            .scaleEffect(shrink973 ? 0.84 : 1)
            .animation(.spring(response: 0.42, dampingFraction: 0.82), value: shrink973)
            Button { mvFull914 = true } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("MV 画面")
            .accessibilityHint("点按全屏播放")
            // 1021 缓冲指示只留播放键转圈一处（原槽底胶囊与播放键/歌词胶囊重复叠显、压标题，删）
        }
        .frame(width: w, height: w * 9 / 16)
    }

    /// 播放队列行：稳定 id（歌曲 id + 同 id 出现序）+ 当前下标（点按跳转用）
    private var queueRows: [(key: String, index: Int, track: MusicTrack)] {
        var seen: [String: Int] = [:]
        return player.queue.enumerated().map { i, t in
            let n = seen[t.id, default: 0]
            seen[t.id] = n + 1
            return (key: t.id + "#" + String(n), index: i, track: t)
        }
    }

    private func queueRowLabel(_ row: (key: String, index: Int, track: MusicTrack)) -> String {
        let head = row.index == player.index ? "正在播放，" : "第 \(row.index + 1) 首，"
        return head + row.track.title + (row.track.artist.isEmpty ? "" : "，" + row.track.artist)
    }

    /// 651 .q-sheet：头行高 44（左空 64 / 播放队列 17/700 + N 首 12 白50% / 完成 16/700），
    /// 列表内部滚动、行高 60 内边距 8/12、封面 44 圆角 9、歌名 15/600、
    /// 副题歌手 · 专辑 12 白55%；正在播放行白8% 圆角14、歌名粉 #ff6b8b、三柱粉动画。
    /// 点行跳转播放不变，长按菜单保留。
    private var queueSheet651: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: 64, height: 1)
                HStack(spacing: 4) {
                    Text("播放队列").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.white)
                    Text("\(player.queue.count) 首")
                        .font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity)
                Button("完成") { showQueue = false }
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(Color.white)
                    .frame(width: 64, alignment: .trailing)
            }
            .frame(height: 44)
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 2) {
                        // id 用歌曲 id + 同 id 第几次出现：队列重排 / 插歌时行身份跟着歌走
                        ForEach(queueRows, id: \.key) { row in
                            queueRow651(row).id(row.key)
                        }
                    }
                    .padding(.bottom, 16)
                }
                .onAppear {
                    if let cur = queueRows.first(where: { $0.index == player.index }) {
                        proxy.scrollTo(cur.key, anchor: .center)
                    }
                }
            }
            .padding(.top, 8)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private func queueRow651(_ row: (key: String, index: Int, track: MusicTrack)) -> some View {
        let t = row.track
        let playing651 = row.index == player.index
        return Button { player.jump(to: row.index); showQueue = false } label: {   // 851 点选后关队列弹窗
            HStack(spacing: 12) {
                MusicCover(cover: t.cover, size: 44, corner: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title.isEmpty ? "未知歌曲" : t.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(playing651
                            ? Color(red: 0xFF / 255, green: 0x6B / 255, blue: 0x8B / 255)
                            : Color.white)
                        .lineLimit(1)
                    Text([ArtistAlias.display(t.artist), t.isMV914 ? "" : t.album]   // 973 MV 队列行不显假专辑
                            .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.5))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if playing651 { QueueEq651() }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minHeight: 60)
            .background {
                if playing651 {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.white.opacity(0.075))   // 787 sheetGroupGlass 同值
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(queueRowLabel(row))
        .lockedContextMenu {
            // 935 队列长按补前往：队列 sheet 无导航栈标识，原菜单没有前往歌手/专辑；
            // 先关队列再走播放页同款前往（MusicNav 推栈，推不了退 goto sheet）
            TrackMenu(tracks: [t], onGoto: { r in
                showQueue = false
                MusicDelayedRun935.schedule(host: "queueGoto", kind: .present) {
                    if !MusicNav.open(r) { goto = MusicGoto(route: r) }
                }
            })
        }
    }

    /// 1.23.342 播放页回退以前的样子：顶部小把手（点按/下拖收起），⋯ 菜单回歌名旁
    private func nowPlayingHeader(fg: Color) -> some View {
        // 1.23.382 把手清玻璃小胶囊（照定版图）
        Capsule().fill(Color.white.opacity(0.16)).frame(width: 40, height: 5)
            .overlay { Capsule().stroke(Color.white.opacity(0.40), lineWidth: 0.7) }
            .frame(maxWidth: .infinity)
            .frame(height: NowPlayingChrome.top, alignment: .center)
            .contentShape(Rectangle())
            .onTapGesture { if inOverlay { ex.collapse() } else { dismiss() } }
            .accessibilityLabel("收起播放页")
            .accessibilityAddTraits(.isButton)
    }

    /// 音质胶囊文案：只显示真实编码规格（player.quality，来自文件头 / 引擎报告）；
    /// 还没读到显示「读取中」，读完仍没有显示「格式未知」——不拿扩展名或解码引擎名充当格式
    private var qualityText: String {
        // 973 MV 胶囊显视频规格：无结构化分辨率数据，只认文件名里严格词界的规格词
        // （2160P/4K/1080P/720P/480P + HEVC/H.264/AV1，parseMV 清洗标题时认的同一批词）；
        // 文件名没写规格就只显 MV · 容器，不拿音频音质行冒充视频规格、不编造分辨率
        if isMV914, let cur973 = player.current { return Self.mvQuality973(cur973) }
        if !player.quality.isEmpty { return player.quality }
        return player.qualityPending ? "音频 · 读取中" : "音频 · 格式未知"
    }

    private static func mvQuality973(_ t: MusicTrack) -> String {
        let name973 = t.file.name.lowercased()
        func has973(_ tokens: [String]) -> Bool {
            tokens.contains { tok in
                name973.range(of: "(?<![a-z0-9])" + tok + "(?![a-z0-9])",
                              options: .regularExpression) != nil
            }
        }
        var parts973 = ["MV"]
        if has973(["2160p", "4k", "uhd"]) { parts973.append("4K") }
        else if has973(["1440p", "2k"]) { parts973.append("1440P") }
        else if has973(["1080p", "1080"]) { parts973.append("1080P") }
        else if has973(["720p", "720"]) { parts973.append("720P") }
        else if has973(["480p", "480"]) { parts973.append("480P") }
        if has973(["hevc", "x265", "h265", "h\\.265"]) { parts973.append("HEVC") }
        else if has973(["av1"]) { parts973.append("AV1") }
        else if has973(["x264", "h264", "h\\.264", "avc"]) { parts973.append("H.264") }
        if parts973.count == 1, !t.file.ext.isEmpty { parts973.append(t.file.ext.uppercased()) }
        return parts973.joined(separator: " · ")
    }

    /// 封面卡占位（真正的封面画在 overlay 的 morphCover 里，按这里量到的位置摆放）
    private func coverSlot(_ cs: CGFloat, height654: CGFloat? = nil) -> some View {
        Color.clear.frame(width: cs, height: height654 ?? cs)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { cardFrame = $0; if phone1067 && !showLyrics { ex.reportCover(CGRect(x: $0.midX - coverSide1067 / 2, y: $0.minY + ($0.height - coverSide1067) / 2, width: coverSide1067, height: coverSide1067)) } else if phone654 && !phone1067 || padBig1060 { ex.reportCover(CGRect(x: 0, y: 0, width: Device.windowSize.width, height: Device.windowSize.width)) } else if !showLyrics || splitWide { ex.reportCover($0) } }   // 1067 飞行落点348居中
            .contentShape(Rectangle())
            .onTapGesture { coverTap890() }  // 654 手机点海报进/退歌词；890 iPad 宽屏点封面收起/展开右歌词栏
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("专辑封面")
            .accessibilityHint(splitWide ? (wideShowLyrics890 ? "点按收起歌词栏" : "点按显示歌词") : (showLyrics ? "点按回到封面" : "点按显示歌词"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { coverTap890() }
            .gesture(cardDrag)   // 1.23.252 左右滑 = 下一首 / 上一首；覆盖层里往下拖收起
            // 大海报态（height654 非空）slot 在安全区下、与视觉 (0,0,W,W) 错位，
            // 点按/拖动改由同矩形 overlay 接（见 body），slot 只占布局+无障碍
            .allowsHitTesting(height654 == nil)
    }

    /// 890 封面点按：宽屏只切右歌词栏开关（无歌词时不切，免歌词加载后被旧开关挡住）；手机原样 flip
    private func coverTap890() {
        if splitWide {
            guard !player.lyrics.isEmpty else { return }
            withAnimation(flipSpring) { wideLyrics890.toggle() }
        } else {
            flip(phone654 || padBig1060 ? !showLyrics : true)   // 1060 iPad 竖屏点海报进/退歌词同手机
        }
    }

    // MARK: 890 iPad 横屏：左全部播放功能 + 右歌词；无歌词整栏居中

    /// 横屏宽窗口（regular 宽度、窗口宽 ≥ 900 且横向）才用 A / B；竖屏 / 分屏变窄 / 手机 = 原来的单栏（歌词照原样）
    /// 889 判定加垂直尺寸类：iPhone 横屏（vSize compact）不误入 iPad 两栏，iPad 各分屏 vSize 恒 regular 不受影响。
    private var splitWide: Bool {
        let sz: CGSize = box == .zero ? Device.windowSize : box
        return hSize == .regular && vSize889 == .regular && sz.width >= 900 && sz.width > sz.height
    }

    /// 宽屏两态的切换弹簧（约 0.45 秒）；手机仍是原来的 0.6 秒
    private var flipSpring: Animation {
        splitWide ? .spring(response: 0.45, dampingFraction: 0.86) : .spring(duration: 0.6, bounce: 0.05)
    }

    /// 宽屏左栏宽 + 大封面边长。1078 用户定版（图1比例）：有歌词分栏时左 40% / 右歌词 60%，
    /// 两栏之间不加竖线；无歌词整栏居中、MV 锁定页均保持原半屏宽不动。
    private func wideMetrics() -> (left: CGFloat, cover: CGFloat) {
        let sz: CGSize = box == .zero ? Device.windowSize : box
        let left: CGFloat = floor(sz.width * (wideShowLyrics890 && !isMV914 ? 0.4 : 0.5))
        // 889 横屏高度超支修：旧封面=屏高 46%（mini 横屏 342、11 寸 377）+顶栏/控件/间距
        // 总高超可用高，底部四键被裁；改按可用高预算分配（coverBudget889），
        // mini 横屏约 264、11 寸约 340、13 寸仍封顶 460 不变。1078 左栏收窄后封面同受 left-112 约束。
        let cs: CGFloat = max(160, min(left - 112, 460, coverBudget889))
        return (left, cs)
    }

    /// 890 用户定版：有歌词 = 左边全部播放功能（封面/标题/进度/播放控制/底部四键）+ 右边歌词；
    /// 没有歌词（或用户收起歌词栏）= 整个播放栏放屏幕中间，不留空右栏。同一栏同一个视图不复制，
    /// 位置变化由同一个弹簧动画过去，不会同时存在两份进度条 / 音量条（音量条底下是唯一一个 MPVolumeView）
    /// 1078 分栏比例左 40% / 右 60%，无竖线（HStack spacing 0、本就没有分隔件）。
    private func wideLayout(_ t: MusicTrack, fg: Color) -> some View {
        let m = wideMetrics()
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                Spacer(minLength: 12)
                if isMV914 { mvSlot914(width: min(m.left - 56, coverBudget889 * 16 / 9), corner: 14) }   // 914 iPad 横屏左栏 16:9 画面，右歌词不变；973 矮窗按高预算收窄不裁底部四键
                else { coverSlot(m.cover) }
                Spacer(minLength: 12)
                controlsBlock(t, width: m.left, fg: fg)
            }
            .frame(width: m.left)
            if wideShowLyrics890 {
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
    /// （B = 页面正中，A = 左栏正中），这样和左移的那一栏在同一个动画里走，不会等量完再跳
    private func wideCardRect(local: CGRect, pageWidth: CGFloat) -> CGRect {
        let m = wideMetrics()
        let cx: CGFloat = wideShowLyrics890 ? m.left / 2 : pageWidth / 2   // 890/1078 封面落点跟右栏有无及左栏宽（40%）走
        let side: CGFloat = local.width > 1 ? local.width : m.cover
        return CGRect(x: cx - side / 2, y: local.minY, width: side, height: side)
    }

    /// 1.23.275 iPad 适配：歌名 / 进度 / 时间 / 控制键 / 音量 / 功能方块整块抽出来，W = 这一块的宽度
    /// （手机 = 窗口宽，和原来一样；iPad 横屏左半边 = 半宽）。进度条 / 音量条本身一点没改，只是宽度跟着 W
    // 851 删 656 死分支：原 big653 参数三处调用恒 false（手机大海报走 old727），
    // 656 标题/进度 Slider/quality656/scrubEditing656 零引用一并删；plain656 白色音量档亦零调用已删，有声书走round1017墨色档。
    @ViewBuilder private func controlsBlock(_ t: MusicTrack, width W: CGFloat, fg: Color, old727: Bool = false, plainPill1060: Bool = false) -> some View {   // 1060 plainPill1060 只 iPad 竖屏大海报传 true，进度/音量失效提示去玻璃（音质胶囊保留玻璃）；手机恒 false
        // 1.23.342 回退以前（1.23.273 前 M3 版）：歌名左对齐+爱心+⋯、歌手左对齐、
        // 波浪进度条、时间·音质胶囊·总时长一行、M3 三胶囊（浅/深主色/浅）、
        // M3 音量条、底部四颗浅色圆角方块。波浪/音量/音质常驻功能保留现版修复
        VStack(spacing: 0) {
        HStack(alignment: .center, spacing: 14) {
            Text(t.title).font(.system(size: 20, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 8)
            // 805 标题右侧无玻璃（删玻璃圆，心22/⋯20 bold，spacing8；已收藏粉心例外）
            HStack(spacing: 8) {
                PlainIconButton(systemName: fav.isTrackFavorite(t.id) ? "heart.fill" : "heart", size: 22,
                                tint: fav.isTrackFavorite(t.id) ? Color(red: 1, green: 107/255, blue: 139/255) : .white) {
                    fav.toggleTrack(t.id)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                .accessibilityLabel(fav.isTrackFavorite(t.id) ? "取消收藏" : "收藏")
                TrackMenu550Button(track: t, onGoto: { r in
                    if !MusicNav.open(r) { goto = MusicGoto(route: r) }
                }, onLyrics: { if splitWide { wideLyrics890 = true } else { flip(true) }; player.searchLyricsOnline() }, playerSheet: true) {
                    PlainIconLabel(systemName: "ellipsis", size: 20, weight: .bold)
                }
                .buttonStyle(PressFade())
                .accessibilityLabel("更多")
            }
        }
        .shadow(color: old727 ? .black.opacity(0.45) : .clear, radius: old727 ? 6 : 0, y: 1)   // 730 歌名在渐隐上保可读
        .padding(.horizontal, 24).padding(.top, old727 ? -12 : 0)   // 729 回调上移量：728上移44歌名压进海报渐隐被挡，改上移12歌名完整露出紧贴渐隐下沿
        Text(RadioStore.isRadio(t) ? (t.artist == "电台" ? "网络电台" : t.artist) : [t.artist, t.isMV914 ? "" : t.album].filter { !$0.isEmpty }.joined(separator: " · "))   // 973 MV 副题不显假专辑「MV」
            // 1.23.382 背景是放大海报（可能偏亮），歌手字提亮保对比（原 secondary 在亮海报上发灰）
            .font(.system(size: 17)).foregroundStyle(Color.white.opacity(0.78)).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .shadow(color: old727 ? .black.opacity(0.45) : .clear, radius: old727 ? 6 : 0, y: 1)   // 730 歌手同上
            .padding(.horizontal, 24).padding(.top, 5)
        if let e = player.error {
            HStack(spacing: 10) {
                Text(e).font(.footnote).foregroundStyle(.red).lineLimit(2)
                Spacer(minLength: 0)
                // 973 错误行明说可重试（原只有播放键能重试，看不出是重试入口）
                Button("重试播放") { player.toggle() }
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 30)
                    .background(Capsule().fill(.white.opacity(0.18)))
            }
            .padding(.horizontal, 24).padding(.top, 4)
        }
        if old727 { Spacer(minLength: 8) }
        if RadioStore.isRadio(t) {
            HStack(spacing: 8) {
                Circle().fill(Color.red).frame(width: 8, height: 8)
                Text("直播").font(.subheadline.weight(.semibold))
                QualityPill(text: qualityText, accent: Color(white: 0.32))   // 1060 唯独音质胶囊保留玻璃
                Spacer()
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 24).padding(.top, 18).frame(height: 58)
        } else {
        scrubber(plain1060: plainPill1060).padding(.horizontal, 24).padding(.top, 18)
        MusicClockView { e in
        HStack {
            Text(MusicTime.text(scrub ?? e)).fixedSize().layoutPriority(1)
            Spacer(minLength: 6)
            QualityPill(text: qualityText, accent: Color(white: 0.32))   // 1060 唯独音质胶囊保留玻璃
            Spacer(minLength: 6)
            Text(player.duration > 0 ? MusicTime.text(player.duration) : "时长未知").fixedSize().layoutPriority(1)
        }
        .font(.subheadline).monospacedDigit().foregroundStyle(.white.opacity(0.75))
        }
        .padding(.horizontal, 24).padding(.top, 8)
        }
        if old727 { Spacer(minLength: 8) }
        // 805 主控制无玻璃（用户 NowPlayingTransport 原样）：手机大海报 old727 态
        // 上一首30/hit64、播放40/hit72、下一首30/hit64，Spacer 均布，删白实心圆/M3 胶囊玻璃。
        // 注：727 的 M3 三胶囊即主控制本身，手机按用户代码换无玻璃；iPad/横屏/卡片态 M3 三胶囊保留不动。
        if old727 {
            HStack {
                Spacer()
                PlainIconButton(systemName: "backward.end.fill", size: 30, hitSize: 64) {
                    let id = player.current?.id; pendingDir = -1; player.previous(); if player.current?.id == id { pendingDir = 0 }
                }
                .accessibilityLabel("上一首")
                Spacer()
                if player.loading || player.buffering973 {   // 1021 载入/缓冲只此一处转圈
                    Button { player.toggle() } label: {
                        ProgressView().tint(.white)
                            .frame(minWidth: 72, minHeight: 72)
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressFade())
                    .accessibilityLabel(player.playing ? "暂停" : "播放")
                    .accessibilityValue(player.loading ? "加载中" : "缓冲中")
                } else {
                    PlainIconButton(systemName: player.playing ? "pause.fill" : "play.fill", size: 40, hitSize: 72) {
                        player.toggle()
                    }
                    .animation(MusicMotion.swap, value: player.playing)
                    .accessibilityLabel(player.playing ? "暂停" : "播放")
                }
                Spacer()
                PlainIconButton(systemName: "forward.end.fill", size: 30, hitSize: 64) {
                    let id = player.current?.id; pendingDir = 1; player.next(); if player.current?.id == id { pendingDir = 0 }
                }
                .accessibilityLabel("下一首")
                Spacer()
            }
            .padding(.top, old727 ? 20 : 0)
        } else {
        let unit = (min(W, 430) - 40 - 20) / 4 * 0.74
        HStack(spacing: 10) {
            Button { let id = player.current?.id; pendingDir = -1; player.previous(); if player.current?.id == id { pendingDir = 0 } } label: {
                Image(systemName: "backward.end.fill").font(.system(size: 18)).foregroundStyle(.white)
            }
            .buttonStyle(MorphPress(fill: Color(white: 0.35), width: unit, height: 56, glassOpacity: 0.36))
            .accessibilityLabel("上一首")
            Button { player.toggle() } label: {
                ZStack {
                    if player.loading || player.buffering973 { ProgressView().tint(.white) } else {   // 1021 同上只留一处
                        Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 23)).foregroundStyle(.white)
                            .contentTransition(.symbolEffect(.replace))
                            .animation(MusicMotion.swap, value: player.playing)
                    }
                }
            }
            .buttonStyle(MorphPress(fill: Color(white: 0.35), width: unit * 2, height: 56, bounce: true, glassOpacity: 0.52))
            .accessibilityLabel(player.playing ? "暂停" : "播放")
            Button { let id = player.current?.id; pendingDir = 1; player.next(); if player.current?.id == id { pendingDir = 0 } } label: {
                Image(systemName: "forward.end.fill").font(.system(size: 18)).foregroundStyle(.white)
            }
            .buttonStyle(MorphPress(fill: Color(white: 0.35), width: unit, height: 56, glassOpacity: 0.36))
            .accessibilityLabel("下一首")
        }
                .padding(.top, 20)
        }
        if old727 { Spacer(minLength: 8) }
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill").font(.system(size: 15))
            // 音量 M3 条（有声书播放页走round1017墨色小圆thumb档）
            M3VolumeBar(plain1060: plainPill1060)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 15))
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 24).padding(.top, 16)
        if old727 { Spacer(minLength: 8) }
        // 805 底部四键无玻璃（用户 NowPlayingBottomBar）：歌词20/模式20/输出22/队列20，
        // Spacer 均布、横 padding 8（外层控件边距 24，合计 32）；删玻璃方块。
        // 模式键接现有 cycleMode（顺序/列表循环/单曲循环/随机四态，图标随模式），
        // 非顺序 opacity1、顺序 0.55；输出保留系统 RoutePicker 面板只换无玻璃外观。
        HStack {
            PlainIconButton(systemName: (splitWide ? wideShowLyrics890 : showLyrics) ? "quote.bubble.fill" : "quote.bubble", size: 20) {
                if splitWide {
                    // 890 宽屏歌词键切右栏开关；无歌词时点按在线找歌词（找到自动分栏），不做假按钮
                    if player.lyrics.isEmpty { wideLyrics890 = true; player.searchLyricsOnline() }
                    else { withAnimation(flipSpring) { wideLyrics890.toggle() } }
                } else { flip(!showLyrics) }
            }
            .accessibilityLabel((splitWide ? wideShowLyrics890 : showLyrics) ? "关闭歌词" : "歌词")
            Spacer()
            PlainIconButton(systemName: player.mode.icon, size: 20) {
                player.cycleMode()
                MusicToast851.shared.show(player.mode.title)   // 851 模式切换文字反馈
            }
            .opacity(player.mode != .order ? 1 : 0.55)
            .accessibilityLabel("播放模式")
            .accessibilityValue(player.mode.title)
            Spacer()
            RoutePickerButton(tint: .white)
                .frame(width: 44, height: 44)
                .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
                .accessibilityLabel("输出设备")
            Spacer()
            PlainIconButton(systemName: "list.bullet", size: 20) {
                showQueue = true
            }
            .accessibilityLabel("播放队列")
        }
        .padding(.horizontal, 32)
        .padding(.top, old727 ? 0 : 16)
        }
        .frame(width: W)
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
            .onChanged { v in
                // 935 只认向下占优的拖动：按钮上起手横拖/上拖（进度、音量、切歌）
                // 不再被拖收起接管；首次显著位移定轴，本手势不改判
                if collapseAxis935 == 0 {
                    collapseAxis935 = (v.translation.height > 0
                                       && v.translation.height > abs(v.translation.width)) ? 1 : 2
                }
                if collapseAxis935 == 1, inOverlay { ex.dragChanged(v.translation) }
            }
            .onEnded { v in
                defer { collapseAxis935 = 0 }
                if collapseAxis935 == 1, inOverlay { ex.dragEnded(v) }
            }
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

    /// 794 793 流动+律动层（无缝背景②与无封面/iPad 兜底共用同一实例口径，
    /// 颜色只来自封面纹理/palette，换歌内部 0.6 秒交叉过渡）
    private func fluidBackground794(artwork: UIImage?, key: String, palette: ArtworkColors, ceiling1077: Float? = 0.46) -> some View {
        // 1075/1077 范围收回：全屏律动+峰值封顶0.46+钉深色只给手机大海报/
        // iPad竖屏大海报（1075 截图面）；MV锁定页、电台、iPad横屏splitWide、
        // 分屏卡片态一律原样（1075 漏闸门把这三处背景也带变了）。
        let bg1077 = (phone654 || padBig1060) && !isMV914
        return FluidArtworkBackground(artwork: artwork,
                               artworkKey: key.isEmpty ? nil : key,
                               colors: palette,
                               playing: player.playing,
                               audio: player.fluidAnalyzer748,
                               fullSpots1075: bg1077)
            .environment(\.fluidCeiling795, bg1077 ? ceiling1077 : nil)   // 1077 Seamless路径传nil让strip ceiling生效，内层固定值曾覆盖外层
            .transformEnvironment(\.colorScheme) { if bg1077 { $0 = .dark } }
            .ignoresSafeArea()   // 749 流动背景铺满状态栏区，不留空块
    }

    /// 唯一一张封面：封面卡态在卡片位置、圆角 NowPlayingChrome.corner（16）；1.23.252 第四阶段：歌词态缩到左上角小封面（歌名旁边），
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
                    ? CGRect(x: LyricsMiniArt.leading, y: 59 + 8 + 5 + LyricsMiniArt.musicTop, width: LyricsMiniArt.size, height: LyricsMiniArt.size)
                    : lyricsFrame.offsetBy(dx: -o.x, dy: -o.y)
                // 1.23.275 iPad 宽屏：一直是大封面（A / B 只是横向位置不同）
                let wide = splitWide
                // 714 phone654 直接判定大海报（不等 cardFrame 量到）：点海报只切下半控件/歌词，海报不缩不变
                let big653 = phone654 || padBig1060 || (!wide && NowPlayingChrome.bigPosterZone654(card))   // 1060 iPad 竖屏大海报：无玻璃框/高光边、五段渐隐同手机（1061 避脸模糊已去）
                let lyr = showLyrics && !wide && (!big653 || phone1067)  // 1067 手机歌词态缩左上小封面；iPad/MV海报不缩
                // 749 清晰封面 W×W 正方形顶部移到屏最上方（全局 y=0），状态栏/灵动岛压在封面上，
                // 顶部不要模糊层、不要空块；正方形框完整不拉伸不裁。歌词/控制器 zIndex2 最上层不变。
                let side1067 = min(348, W * 348 / 440)
                let r = phone1067 ? (lyr ? small
                                     : CGRect(x: card.midX - side1067 / 2, y: card.minY + (card.height - side1067) / 2,
                                              width: side1067, height: side1067))   // 1067 原槽内348居中，控件位置不变
                        : phone654 || padBig1060 ? CGRect(x: -o.x, y: -o.y, width: W, height: W)   // 1060 方图贴顶铺满宽
                        : (big653 ? CGRect(x: -o.x, y: -o.y, width: W, height: 390)
                        : (wide ? wideCardRect(local: card, pageWidth: g.size.width) : (lyr ? small : card)))
                // 同一首只是信息变了（换封面）就用最新的；换歌时先显示旧的那首，下一拍再换（见 trackChanged）
                let disp: MusicTrack = (shown?.id == t.id ? t : (shown ?? t))
                let slide: AnyTransition = lyr
                    ? .opacity
                    : .asymmetric(insertion: .offset(x: slideDir * (W + 40)), removal: .offset(x: -slideDir * (W + 40)))
                ZStack {
                    // 1.23.382 封面盖略大一圈的透明清玻璃框（照定版图）：真 Glass.clear 做 background
                    // 在封面之下，不用 glassEffect 盖封面防折射糊图；常驻只淡透明度（364 框框教训），
                    // 尺寸跟封面同一个动画长缩，歌词态小封面不露框
                    // 714 大海报态整层不创建：glassEffect 不吃 opacity 0，底边仍露一圈玻璃边（截图根因）
                    // 1078 iPad 横屏（wide）去玻璃框：只留封面圆角+影，玻璃面整层不创建
                    if !big653 && !wide && !coverHidden {   // 719 过渡中 morphCover 透明隐藏，glassEffect 不吃 opacity 会露边，整层不创建
                        MusicGlassSurface(shape: RoundedRectangle(cornerRadius: NowPlayingChrome.corner + 8, style: .continuous),
                                          tint: Color.white.opacity(0.10), clear: true)
                            .frame(width: r.width + 16, height: r.height + 16)
                            .overlay {
                                RoundedRectangle(cornerRadius: NowPlayingChrome.corner + 8, style: .continuous)
                                    .stroke(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.22), .white.opacity(0.45)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.1)
                            }
                            .opacity(lyr ? 0 : 1)
                            .position(x: r.midX, y: r.midY)
                            .id(disp.id + "#glass")
                            .transition(slide)
                    }
                    // 794 654 模糊溢出层（blur26）删除，接缝由无缝背景①③承担
                    // 1061 播放页去掉 1052 避脸渐进模糊+雾化（手机+iPad 竖屏都去，
                    // 用户「添加模糊之后很奇怪」），回到 1052 前：清晰封面+动态封面
                    // 全显，只吃外层五段渐隐 mask；无缝背景/律动保留。
                    // 同一组件身份保留（big653 切换不重置图/动态封面），
                    // blur/face 恒关；歌手页 1056 的 CoverBlur 不受影响。
                    CoverBlurB1037(cover: disp.cover,
                                   size: r.size,
                                   blurActive: false,
                                   faceActive: false,
                                   visible: !coverHidden && !disp.isMV914,
                                   motionTrack: disp.isMV914 ? nil : disp)
                        .frame(width: r.width, height: r.height)   // 749 大海报正方形完整显示
                        .clipShape(RoundedRectangle(cornerRadius: phone1067 ? (lyr ? 12 : 18) : (lyr ? 8 : (big653 ? 0 : NowPlayingChrome.corner)), style: .continuous))   // 1067 圆角18
                        .mask {
                            LinearGradient(stops: big653 && !phone1067
                                           ? [.init(color: .white, location: 0),
                                              .init(color: .white, location: 0.72),   // 794 用户五段渐隐
                                              .init(color: .white.opacity(0.8), location: 0.82),
                                              .init(color: .white.opacity(0.45), location: 0.90),
                                              .init(color: .white.opacity(0.15), location: 0.96),
                                              .init(color: .clear, location: 1)]
                                           : [.init(color: .white, location: 0),
                                              .init(color: .white, location: 1),
                                              .init(color: .clear, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                        .overlay {
                            // 1.23.279 参考图 16：封面玻璃厚边（高光描边 + 内侧一圈淡白）
                            // 1.23.358 清玻璃边框反光：斜向反光带扫过封面 + 高光渐变边（左上白 → 右下粉），只改封面不动控件
                            // 1.23.364 边框常驻只淡透明度，不再 if 条件插入/移除：插入的视图一出现就是最终大尺寸，
                            // 封面还在从小长大，于是先冒出一个大框框等封面长进去（回大海报时视频里那个框）；
                            // 常驻后边框尺寸跟封面同一个动画一起长缩，歌词态只是透明
                            // 714 大海报态高光边整层不创建（同玻璃框），上半清晰海报无边
                            // 1078 iPad 横屏同去高光边/反光带，只留封面圆角+影
                            if !big653 && !wide && !coverHidden { Group {   // 719 同上，高光边过渡中不创建
                                LinearGradient(stops: [.init(color: .white.opacity(0.20), location: 0),
                                                       .init(color: .white.opacity(0.04), location: 0.38),
                                                       .init(color: .clear, location: 0.55),
                                                       .init(color: .white.opacity(0.08), location: 1)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
                                    .clipShape(RoundedRectangle(cornerRadius: lyr ? 8 : NowPlayingChrome.corner, style: .continuous))
                                    .blendMode(.screen)
                                RoundedRectangle(cornerRadius: lyr ? 8 : NowPlayingChrome.corner, style: .continuous)
                                    .stroke(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.18),
                                                                    .white.opacity(0.40)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                                            lineWidth: 1.4)
                                RoundedRectangle(cornerRadius: (lyr ? 8 : NowPlayingChrome.corner) - 3, style: .continuous)
                                    .stroke(Color.white.opacity(0.12), lineWidth: 0.8)
                                    .padding(2)
                            }
                            .opacity(lyr ? 0 : 1) } }
                        .shadow(color: .black.opacity(phone1067 ? (lyr ? 0.2 : 0.35) : (big653 ? 0 : (lyr ? 0.2 : 0.25))), radius: lyr ? 6 : 18, y: lyr ? 3 : 8)   // 1067 封面带影
                        // 1.23.382 封面辉光跟海报色走（原固定色，灰海报上发色不对版）
                        // 1078 iPad 横屏只留上面黑影，辉光同去
                        .shadow(color: lyr || big653 || wide ? .clear : Color.white.opacity(0.12),
                                radius: lyr ? 0 : 26, y: lyr ? 0 : 10)
                        .position(x: r.midX, y: r.midY)   // 732 封面矩形已含上推，中心即落点中心
                        .id(disp.id)
                        .transition(slide)
                    // 794 ⑤ 歌词区轻压暗（r=封面高/屏高，封面高=屏宽）：
                    // 在清晰封面之上、控件歌词之下；无封面兜底时同样压暗流动层保白字。
                    // 1075 下调 0.28/0.35→0.16/0.22 只给非 MV（背景已有全屏
                    // 自适应压暗罩）；1077 MV 锁定页恢复原 0.28/0.35，
                    // 1075 漏闸门曾把手机 MV 下半带亮。
                    if phone654 || padBig1060 {   // 1060 ⑤ 压暗同手机
                        let h794 = Device.windowSize.height
                        let r794 = W / h794
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .clear, location: r794 * 0.9),
                            .init(color: .black.opacity(isMV914 ? 0.28 : (padBig1060 ? 0.30 : 0.16)), location: min(1, r794 * 1.6)),   // 1077 iPad标题压封面渐隐尾段，⑤补足scrim够不到的清晰封面
                            .init(color: .black.opacity(isMV914 ? 0.35 : (padBig1060 ? 0.38 : 0.22)), location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                        .frame(width: W, height: h794)
                        .position(x: W / 2 - o.x - (lyr ? 0 : dragX), y: h794 / 2 - o.y)   // 抵消封面拖动 offset，压暗不跟着滑
                        .allowsHitTesting(false)
                    }
                }
                .offset(x: lyr ? 0 : dragX)
                .allowsHitTesting(false)
            }
            .ignoresSafeArea()
        }
    }

    private func radioStation(_ t: MusicTrack) -> RadioStation? {
        guard RadioStore.isRadio(t) else { return nil }
        return RadioStore.shared.stations.first { "radio:" + $0.id.uuidString == t.id }
    }

    /// 1.23.312 恢复之前的 M3 波浪进度条（1.23.128 样式）：已播 = 流动粗波浪，
    /// 空隙 + 竖杠 thumb，未播 = 淡色直线 + 末端圆点；播放时波浪流动、暂停变直。
    /// 保留 301 修好的功能：elapsed 0.25s 更新 + linear 0.3s 插值连续推进不跳秒、
    /// 拖动预览松手 seek、highPriorityGesture 不被整页下拖收起吞掉。
    /// 时长未知时禁用拖动；拖动 clamp 到结尾前 1.5 秒；松手后 seek 宽限期防 tick 回跳。
    /// 颜色改白→亮白渐变已播 / 半透明白未播，不再跟封面同色分不清（301 根因）。
    private func scrubber(plain1060: Bool = false) -> some View {   // 1060 plain1060 只 iPad 竖屏大海报，失效提示平面胶囊
        MusicClockView { e in
            GeometryReader { g in
                // 时长未知（还没读到 / 直播类）时整条禁用拖动，不拿 1 秒假时长算位置
                let known = player.duration > 0
                let dur = max(player.duration, 1)
                let frac = known ? min(1, max(0, (scrub ?? e) / dur)) : 0
                let W = max(g.size.width, 1), x = W * CGFloat(frac)
                let moving = player.playing && scrub == nil
                let gap: CGFloat = 7
                let waveW = max(0, x - gap - 2.5), restX = min(W, x + gap + 2)
                let played = LinearGradient(
                    colors: [Color.white, Color.white],
                    startPoint: .leading, endPoint: .trailing)
                ZStack(alignment: .topLeading) {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !moving)) { tl in   // 1.23.344 波浪 60→30fps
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
                    Capsule().fill(Color.white)
                        .frame(width: 5, height: scrub == nil ? 24 : 32)
                        .shadow(color: Color.white.opacity(0.35), radius: 5)
                        .position(x: min(max(2.5, x), W - 2.5), y: 16)
                }
                .frame(width: W, height: 32, alignment: .topLeading)
                .overlay {
                    // 851 时长未知时进度条已禁用拖动，再明确标注原因
                    if !known {
                        Text("时长未知，进度不可拖动")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 8).frame(height: 18)
                            .background { if plain1060 { Capsule().fill(.black.opacity(0.55)) } else { MusicGlassSurface(shape: Capsule()) } }
                            .allowsHitTesting(false)
                    }
                }
                .clipped()
                .scaleEffect(y: scrub == nil ? 1 : 1.2)
                .frame(height: 32)
                .opacity(known ? 1 : 0.45)
                .contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard known else { return }
                        // clamp 到结尾前 1.5 秒：拖到最右也不误触播完切歌（player.seek 还会再夹一次）
                        scrub = min(Double(min(1, max(0, v.location.x / W))) * dur, max(0, dur - 1.5))
                    }
                    .onEnded { _ in
                        if known, let s = scrub { player.seek(s) }
                        scrub = nil
                    })
                .animation(scrub == nil ? .linear(duration: 0.3) : nil, value: frac)
                .animation(.easeOut(duration: 0.15), value: scrub == nil)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("播放进度")
                .accessibilityValue(Text(known
                    ? "已播 \(MusicTime.text(scrub ?? e))，共 \(MusicTime.text(player.duration))"
                    : "时长未知"))
                .accessibilityAdjustableAction { dir in
                    guard known else { return }
                    let step: Double = dir == .increment ? 10 : -10
                    player.seek((scrub ?? e) + step)
                }
            }
            .frame(height: 34)
        }
    }

}


/// 1.23.382 播放三键清玻璃 + 按下形变（形变照 1.23.104 原值）：
/// 玻璃 tint = 中性灰（1.23.447 不再跟封面色）；玻璃在图标之下不盖图标
struct MorphPress: ButtonStyle {
    var fill: Color
    var width: CGFloat
    var height: CGFloat
    var bounce = false
    var glassOpacity: Double = 0.45
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isPressed
        return configuration.label
            .scaleEffect(bounce && on ? 0.86 : 1)
            .animation(MusicMotion.press, value: on)
            .frame(width: on ? width * 1.08 : width, height: height)
            .background {
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: on ? height * 0.28 : height / 2, style: .continuous),
                                  tint: fill.opacity(glassOpacity), glow: true, interactive: true)
            }
            .shadow(color: fill.opacity(0.35), radius: 14, y: 5)
            .scaleEffect(on ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: on)
    }
}

/// 1.23.312 音量条恢复之前的 M3 样式（1.23.97）：粗胶囊已播 + 空隙 + 竖杠 thumb
/// （拖动变高）+ 未播淡胶囊 + 末端圆点；颜色白→亮白 / 半透明白，分得清。
/// 读写系统音量（借 MPVolumeView 里的 UISlider），保留 301 修好的功能。
/// 真机「音量条不变」根因：① 观察的通知名 "SystemVolumeDidChange" 不存在，系统音量键变化收不到，
/// 只剩 0.5s 轮询；② MPVolumeView 宿主只有 1×1 且从未 layout，内部 UISlider 可能还没生成，
/// setValue 落空后轮询又把 vol 拉回系统值，拖了等于没拖；③ 拖动手势与整页下拖收起竞争。
/// 修：正确通知名 + 0.25s 轮询 + 宿主给真实尺寸并强制 layout、递归找 slider、
/// 拖动后 1s 内不被轮询拉回、highPriorityGesture。
struct M3VolumeBar: View {
    var tint: UIColor? = nil
    var round1017 = false   // 1017/1018 有声书浅色版音量：自绘墨色小圆thumb（系统Slider大白椭圆）
    var white1058 = false   // 1058 手机400版深底：白轨白thumb（默认墨色，iPad不变）
    var plain1060 = false   // 1060 iPad竖屏大海报：失效提示平面胶囊去玻璃（其余调用恒 false）
    @State private var vol = Double(AVAudioSession.sharedInstance().outputVolume)
    @State private var drag = false
    @State private var dragEndedAt = Date.distantPast
    /// MPVolumeView 里的 UISlider 一直找不到（宿主没进层级 / 系统没生成）：整条失效提示，
    /// 不再假装能拖；轮询里持续重试，找到自动恢复并补上待生效的音量
    @State private var unavailable = false
    @State private var missCount = 0
    @State private var pendingVol: Double?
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
        if round1017 {
            RoundSlider1017(fraction: vol, enabled: !unavailable, white1058: white1058,
                            onScrub: { drag = true; vol = $0; apply($0) },
                            onCommit: { drag = false; dragEndedAt = Date() })
            .onDisappear { drag = false; dragEndedAt = Date() }   // 拖动中离页/取消兜底，不卡drag态挡系统同步
            .disabled(unavailable)   // 851 失效时禁用，thumb 不停在假位置
            .opacity(unavailable ? 0.4 : 1)
            .frame(height: 34)
            .overlay(alignment: .top) {
                if unavailable {
                    Text("音量暂不可用")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(white1058 ? Color.black : Color.white)
                        .padding(.horizontal, 8).frame(height: 18)
                        .background(Capsule().fill(white1058 ? Color.white : Color(red: 0.12, green: 0.12, blue: 0.12)))   // 墨底白字/1058深底白底黑字，平面无玻璃
                        .offset(y: -14)
                        .allowsHitTesting(false)
                }
            }
            .background(VolumeHostView().frame(width: 1, height: 1).opacity(0.01))
            .onReceive(NotificationCenter.default.publisher(
                for: Notification.Name("AVSystemController_SystemVolumeDidChangeNotification"))) { _ in
                syncFromSystem()
            }
            .onReceive(Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()) { _ in
                probeSlider()
                syncFromSystem()
            }
            .onAppear {
                vol = Double(AVAudioSession.sharedInstance().outputVolume)
                missCount = 0
                probeSlider()
            }
            .accessibilityLabel("系统音量")
            .accessibilityValue(Text(unavailable ? "暂不可用" : "\(Int((vol * 100).rounded()))%"))
        } else {
        GeometryReader { g in
            let W = max(g.size.width, 1), x = W * CGFloat(min(1, max(0, vol)))
            let played = LinearGradient(
                colors: [Color.white, Color.white],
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
                Capsule().fill(Color.white)
                    .frame(width: 5, height: drag ? 30 : 24)
                    .shadow(color: Color.white.opacity(0.35), radius: 5)
                    .offset(x: max(0, x - 2.5))
            }
            .frame(width: W, height: 34, alignment: .leading)
            .opacity(unavailable ? 0.4 : 1)
            .overlay(alignment: .top) {
                if unavailable {
                    Text("音量暂不可用")   // 851 失效期间禁用拖动，探到 slider 自动恢复
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 8).frame(height: 18)
                        .background { if plain1060 { Capsule().fill(.black.opacity(0.55)) } else { MusicGlassSurface(shape: Capsule()) } }
                        .offset(y: -14)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    guard !unavailable else { return }   // 851 失效时不拖，thumb 不停假位
                    drag = true
                    vol = Double(min(1, max(0, v.location.x / W)))
                    apply(vol)
                }
                .onEnded { _ in
                    drag = false
                    dragEndedAt = Date()
                })
            .animation(drag ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: vol)
            .animation(.easeOut(duration: 0.15), value: drag)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("系统音量")
            .accessibilityValue(Text(unavailable ? "暂不可用" : "\(Int((vol * 100).rounded()))%"))
            .accessibilityAdjustableAction { dir in
                guard !unavailable else { return }
                vol = min(1, max(0, vol + (dir == .increment ? 0.05 : -0.05)))
                apply(vol)
                dragEndedAt = Date()
            }
        }
        .frame(height: 34)
        .background(VolumeHostView().frame(width: 1, height: 1).opacity(0.01))
        .onReceive(NotificationCenter.default.publisher(
            for: Notification.Name("AVSystemController_SystemVolumeDidChangeNotification"))) { _ in
            syncFromSystem()
        }
        .onReceive(Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()) { _ in
            probeSlider()
            syncFromSystem()
        }
        .onAppear {
            vol = Double(AVAudioSession.sharedInstance().outputVolume)
            missCount = 0
            probeSlider()
        }
        }
    }
    /// 把音量写进系统 slider；找不到就记待生效值，等重试找到后补上（不静默丢弃）
    private func apply(_ v: Double) {
        guard let sl = Self.slider else { pendingVol = v; return }
        pendingVol = nil
        if unavailable { unavailable = false }
        missCount = 0
        sl.setValue(Float(v), animated: false)
        sl.sendActions(for: .valueChanged)
    }
    /// 每 0.25s 探一次 slider：连续约 1 秒找不到才亮失效提示（刚进页宿主还没 layout 不误报）；
    /// 找到后自动恢复，并把拖动时待生效的音量补写进去
    private func probeSlider() {
        if Self.slider != nil {
            missCount = 0
            if unavailable { unavailable = false }
            if let p = pendingVol { apply(p) }
        } else {
            missCount += 1
            if missCount >= 4, !unavailable { unavailable = true }
        }
    }
    /// 系统音量键 / 控制中心改音量时 thumb 跟随；拖动中和刚松手 1s 内不拉回（setValue 生效有延迟）；
    /// 失效 / 待生效期间也不拉回，免得 thumb 跳回旧值看着像拖了没用
    private func syncFromSystem() {
        guard !drag, !unavailable, pendingVol == nil, Date().timeIntervalSince(dragEndedAt) > 1 else { return }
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

/// 1.23.104 Audio Quality Pill Badge：格式实心小胶囊 + 规格文字（「FLAC · 24-bit · 96 kHz」→ [FLAC] 24-bit · 96 kHz）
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
        .padding(.leading, 3).padding(.trailing, rest.isEmpty ? 3 : 9).frame(height: 24)
        // 音质胶囊清玻璃中性灰 tint，常驻不变
        // 1022 外层原 interactive:true：胶囊不是按钮，切换曲目文案变宽窄时
        // interactive 玻璃形变折射背景封面色，短暂闪一颗异色胶囊；改非交互
        .background { MusicGlassSurface(shape: Capsule(), tint: accent.opacity(0.20)) }
        .transaction { $0.animation = nil }   // 1022 文案切换不做尺寸动画，免双层玻璃错位残影
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("音质：\(text)")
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
    // 935 同一歌手并发查询去重：列表多格头像同帧查同一人只发一次联网
    @MainActor private static var inflight935: [String: Task<String?, Never>] = [:]
    @MainActor static func photo(_ name: String) async -> String? {
        if let t = inflight935[name] { return await t.value }
        let t = Task { @MainActor in await fetch935(name) }
        inflight935[name] = t
        let v = await t.value
        inflight935[name] = nil
        return v
    }
    @MainActor private static func fetch935(_ name: String) async -> String? {
        if let m = manualMap()[name] { return m }
        var map = cacheMap()
        // 1.23.349 缓存值带时间戳（地址 + tab + epoch）：查无只记 7 天，旧版查无永久缓存导致顶部永远退封面；旧空值立即重查
        if let v = map[name] {
            let parts = v.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if let first = parts.first, !first.isEmpty { return first }
            if parts.count > 1, let at = Double(parts[1]), Date().timeIntervalSince1970 - at < 7 * 86400 { return nil }
        }
        let names = MusicCoverSearch.wanted(name)
        let store = MusicStore.shared
        let mine = store.artists.filter { names.contains(MusicCoverSearch.norm($0.name)) || ArtistAlias.canon($0.name) == name }
        let albums = Set(mine.flatMap(\.albums).map { MusicCoverSearch.norm(MusicCoverSearch.cleanAlbum($0.title)) }.filter { !$0.isEmpty })
        let tracks = Set(mine.flatMap(\.albums).flatMap(\.tracks).map { MusicCoverSearch.norm($0.title) }.filter { !$0.isEmpty })
        var seen = Set<String>()
        let queries = ([ArtistAlias.display(name), name] + ArtistAlias.shared.spellings(of: name))
            .filter { !$0.trimmed.isEmpty && seen.insert($0.lowercased()).inserted }
        let hit = await MusicCoverSearch.verifiedArtistPhoto(names: names, albums: albums, queries: queries, tracks: tracks)
        map[name] = (hit?.absoluteString ?? "") + "\t" + String(Int(Date().timeIntervalSince1970))
        memLock.lock(); memCache = map; memLock.unlock()
        UserDefaults.standard.set(map, forKey: key)
        return hit?.absoluteString
    }
    /// 1.23.252 补 已缓存的照片地址（同步，不联网）：手动换的优先
    static func cachedPhoto(_ name: String) -> String? {
        if let m = manualMap()[name] { return m }
        let v = cacheMap()[name]?.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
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
    /// 895 手动照片删除（多设备同步墓碑落地）：内存缓存与落盘同步清，
    /// 立即回退自动缓存照片，不等重启
    @MainActor static func remove(_ name: String) {
        var map = manualMap()
        guard map[name] != nil else { return }
        map[name] = nil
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
                else if hits.isEmpty { Text("没有找到图片，换个名字试试").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 40) }
                LazyVGrid(columns: cols, spacing: 14) {
                    ForEach(hits) { h in
                        Button { if let u = h.url { onPick(u.absoluteString); dismiss() } } label: {
                            VStack(spacing: 6) {
                                MusicCoverFill(cover: h.url?.absoluteString).aspectRatio(1, contentMode: .fill)
                                    .frame(maxWidth: .infinity).clipShape(Circle())
                                Text(h.artist).font(.system(size: 13)).lineLimit(1).foregroundStyle(.primary)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
            }
            // 934 去海军蓝底，统一播放菜单 glass787 + 字号锁定（原连字号锁定都没有）
            .scrollContentBackground(.hidden)
            .environment(\.colorScheme, .dark)
            .environment(\.isWhitePage758, false)
            .environment(\.isSheetGlass787, true)
            .preferredColorScheme(.dark)
            .tint(.white)
            .font(.system(size: 16))
            .dynamicTypeSize(.large)
            .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索歌手图片")
            .tint(.textSelection833)   // 833 搜索框选区深蓝可见
            .scrollDismissesKeyboard(.interactively)   // 801 滚动收键盘
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
            .onSubmit(of: .search) { Task { await search() } }
            .task { if q.isEmpty { q = name; await search() } }
            .navigationTitle("更换歌手照片").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
    private func search() async { loading = true; hits = await MusicCoverSearch.artistPhotos(q); loading = false }
}
