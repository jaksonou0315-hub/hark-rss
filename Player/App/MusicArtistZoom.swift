import SwiftUI
import Observation

// 1.23.252 补 音乐歌手页 Cinematic Transition（第三阶段，沿用 DetailZoom / MusicAlbumZoom 的做法）
// - 圆形歌手头像用 matchedTransitionSource（clipShape(Circle())）登记，歌手页 navigationTransition(.zoom) 放大到顶部全宽大图，
//   返回 / 左边缘侧滑反向缩回原头像，可中途打断。路由 MusicRoute.artist(artistID, MusicNavContext)（转场 id「a|排|artistID」），见 MusicZoom.artistRoute。
// - 滚动位置写进 ArtistHeaderScroll（独立 @Observable 小对象），只有背景层 / 顶栏毛玻璃 / 顶栏小标题读它，整页 body 不读，滚动时不整页重算。
// - 大图视差用 visualEffect（只 offset / scaleEffect / opacity）：0.5x 上移并淡出，下拉最多放大 1.15x；
//   背景（模糊歌手图 + 深色遮罩）是静态独立图层，只随滚动 0.2x 平移；前景内容 1x。没有任何循环动画。

@MainActor @Observable
final class ArtistHeaderScroll {
    /// 归一化后的滚动距离（顶部 = 0，下拉为负）
    var y: CGFloat = 0
    /// 顶部大图高度（进度区间按它算）
    var hero: CGFloat = 480
    /// 大播放键已经滚到顶栏下面：顶栏出现小播放键
    var playGone = false

    func update(_ y: CGFloat, hero: CGFloat) {
        if self.y != y { self.y = y }
        if self.hero != hero { self.hero = hero }
        // 大播放键底部约在 hero + 34，顶栏底部约 100pt
        let p = y > max(hero - 60, 120)
        if p != playGone { withAnimation(MusicMotion.settle) { playGone = p } }
    }

    /// 1.23.252 补 连续进度（不再是 280pt 一刀切的 collapsed）：顶栏背景 透明 → 毛玻璃
    var glass: CGFloat { MusicMotion.progress(y, max(hero - 240, 60), max(hero - 120, 180)) }   // 1.23.299 顶部 y=0 必须为 0（旧 hero-380 在头图收至 38% 后为负，顶栏玻璃在顶部就半显、底边成横带）
    /// 顶栏小标题淡入（和页面大标题的缩小淡出重叠，见 MusicHeaderTitle）
    var title: CGFloat { MusicMotion.progress(y, hero - 290, hero - 170) }
}

/// 顶部大图：上滑时 0.5x 视差 + 从 1.0 缩到 shrink（默认 0.85）+ 淡出；下拉时从底部放大，最多 1.15x，超出部分整体上移盖住顶部空隙
struct ArtistParallaxHero: ViewModifier {
    var height: CGFloat
    var shrink: CGFloat = 0.85
    func body(content: Content) -> some View {
        let shrink = self.shrink
        return content.visualEffect { c, proxy in
            let h = max(height, 1)
            let m = proxy.frame(in: .scrollView).minY
            let up = min(max(-m, 0), h)
            let pull = max(m, 0)
            let grow = min(pull, h * 0.15)
            let k = up / h
            return c
                .scaleEffect(1 + grow / h, anchor: .bottom)
                .scaleEffect(MusicMotion.lerp(1, shrink, k), anchor: .center)
                .offset(y: up * 0.5 - (pull - grow))
                .opacity(1 - Double(k))
        }
    }
}

/// 背景层：黑底 → 背景内容（BackgroundCrossfade），只随滚动 0.2x 平移（只有 MusicBackdropParallax 读滚动，背景本身不重画）
struct ArtistParallaxBackdrop<Content: View>: View {
    let scroll: ArtistHeaderScroll
    let content: Content
    init(scroll: ArtistHeaderScroll, @ViewBuilder content: () -> Content) {
        self.scroll = scroll
        self.content = content()
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
                .padding(.top, -40)
                .padding(.bottom, -160)
                .modifier(MusicBackdropParallax(scroll: scroll))
                .ignoresSafeArea()
        }
        .allowsHitTesting(false)
    }
}

/// 顶栏毛玻璃（导航栏背景保持隐藏，这一层画在内容上面、导航栏按钮下面）；不透明度按滚动距离连续变化
struct ArtistTopGlass: View {
    let scroll: ArtistHeaderScroll
    var body: some View {
        // 1.23.299 去掉头图中间横向模糊带：旧版 46pt 矩形玻璃 + 底部 0.5pt 白线，
        // 且 glass 进度在顶部就 >0，玻璃底边在头图上切出一道硬边。
        // 现在玻璃延伸到状态栏、下沿用渐变 mask 平滑淡出、无分隔线，顶部完全透明。
        VStack(spacing: 0) {
            MusicGlassSurface(shape: Rectangle(), clear: true, rim: false)
                .frame(height: 118)
                .frame(maxWidth: .infinity)
                .mask(LinearGradient(stops: [.init(color: .white, location: 0),
                                             .init(color: .white, location: 0.62),
                                             .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
            Spacer(minLength: 0)
        }
        .ignoresSafeArea(edges: .top)
        .opacity(Double(scroll.glass))
        .allowsHitTesting(false)
    }
}

/// 顶栏中间：32pt 头像（歌手圆形 / 专辑圆角方形）+ 名字（按进度淡入）、小播放键（大播放键滚出后出现）。始终占位，不让左右按钮移动
struct ArtistTitleChip: View {
    let scroll: ArtistHeaderScroll
    let name: String
    let cover: String?
    let tint: Color
    let canPlay: Bool
    var corner: CGFloat = 16
    let play: () -> Void

    var body: some View {
        let showPlay = scroll.playGone && canPlay
        let t = scroll.title
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                MusicCover(cover: cover, size: 32, corner: corner)
                Text(name).font(.headline).lineLimit(1)
            }
            .opacity(Double(t))
            .offset(y: (1 - t) * 6)
            Button(action: play) {
                Image(systemName: "play.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background { MusicGlassSurface(shape: Circle(), tint: Color.white.opacity(0.85), interactive: true) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放").hit44(7)
            .opacity(showPlay ? 1 : 0)
            .scaleEffect(showPlay ? 1 : 0.7)
            .allowsHitTesting(showPlay)
            .accessibilityHidden(!showPlay)
        }
        .frame(maxWidth: 260)
    }
}

// MARK: - 相关艺人

/// 相关艺人：只列本机曲库里有的歌手（点了能进歌手页）。先找本地合作歌手，再用 Deezer 公开接口（不登录）的相关歌手按名字对到曲库；
/// 联网失败就只有本地结果，都没有整块不显示。按歌手 ID 内存缓存
@MainActor
enum MusicRelated {
    private static var mem: [String: [String]] = [:]

    static func names(for raw: String) async -> [String] {
        let canon = ArtistAlias.canon(raw)
        let id = MusicZoom.artistID(canon)
        if let m = mem[id] { return m }
        let lib = MusicStore.shared.artists
        var byNorm: [String: String] = [:]
        for a in lib {
            let c = ArtistAlias.canon(a.name)
            for n in [c, ArtistAlias.display(c)] + Array(ArtistAlias.shared.names(of: c)) {
                let k = MusicCoverSearch.norm(n)
                if !k.isEmpty, byNorm[k] == nil { byNorm[k] = c }
            }
        }
        let libNames = Set(lib.map(\.name))
        var out: [String] = []
        var seen: Set<String> = [id]
        func add(_ n: String) {
            let c = ArtistAlias.canon(n)
            guard libNames.contains(c), seen.insert(MusicZoom.artistID(c)).inserted else { return }
            out.append(c)
        }
        // 1. 本地：合作过的歌手
        for t in MusicArtistData.collabs(canon) {
            let ns = (t.artistsTag?.count ?? 0) > 1 ? t.artistsTag ?? [] : Array(MusicStore.artistNames(t.artist))
            for n in ns { if let hit = byNorm[MusicCoverSearch.norm(n)] { add(hit) } }
        }
        // 2. Deezer 相关歌手（公开接口，8 秒超时，失败静默）
        let want = MusicCoverSearch.wanted(canon)
        let query = ArtistAlias.display(canon)
        if let names = await deezerRelated(query, want: want) {
            for n in names { if let hit = byNorm[MusicCoverSearch.norm(n)] { add(hit) } }
        }
        let res = Array(out.prefix(15))
        mem[id] = res
        return res
    }

    nonisolated private static func json(_ base: String, _ q: [String: String]) async -> [String: Any]? {
        var c = URLComponents(string: base)
        c?.queryItems = q.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let u = c?.url else { return nil }
        let req = URLRequest(url: u, timeoutInterval: 8)
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    nonisolated private static func deezerRelated(_ q: String, want: Set<String>) async -> [String]? {
        guard !q.isEmpty, let o = await json("https://api.deezer.com/search/artist", ["q": q, "limit": "5"]),
              let rs = o["data"] as? [[String: Any]],
              let hit = rs.first(where: { want.contains(MusicCoverSearch.norm($0["name"] as? String ?? "")) }),
              let id = hit["id"] else { return nil }
        guard let r = await json("https://api.deezer.com/artist/\(id)/related", ["limit": "50"]),
              let data = r["data"] as? [[String: Any]] else { return nil }
        return data.compactMap { $0["name"] as? String }
    }
}

/// 歌手页「相关艺人」：一排圆头像（和歌手网格同一张图），点了 zoom 进那位歌手的页面
struct RelatedArtistsRow: View {
    let name: String
    /// 这一页自己的转场排名（带页面实例标记，栈里同一位歌手出现两次也不会重复登记来源）
    let row: String
    var inset1063: CGFloat = 16   // 1063 iPad 整宽边距32（默认16手机不变）
    @State private var list: [String] = []

    var body: some View {
        Group {
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("相关艺人").musicSubSection597().frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, inset1063).padding(.top, 26).padding(.bottom, 12)   // 606 .sec
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 16) {
                            ForEach(list, id: \.self) { n in
                                NavigationLink(value: MusicZoom.artistRoute(n, row)) {
                                    VStack(spacing: 6) {
                                        MusicCover(cover: Self.cover(n), size: 84, corner: 42)
                                            .musicArtistZoomSource(n, row: row)
                                        Text(ArtistAlias.display(n)).font(.subheadline.weight(.medium)).lineLimit(1)
                                    }
                                    .frame(width: 92)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, inset1063)
                    }
                }
                .transition(.opacity.combined(with: .offset(y: MusicMotion.rise)))
            }
        }
        .task(id: name) {
            let r = await MusicRelated.names(for: name)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: MusicMotion.fade)) { list = r }
        }
    }

    /// 和歌手网格一样：这位歌手第一张有封面的专辑
    @MainActor static func cover(_ n: String) -> String? {
        MusicStore.shared.artists.first { $0.name == n }?.albums.first { $0.cover != nil }?.cover
    }
}

/// 匹配到的名字写法（只展示，不能输入）
struct ArtistSpellingsBlock: View {
    let names: [String]
    var inset1063: CGFloat = 16
    @Environment(\.colorScheme) private var scheme738   // 738 歌手页浅底黑字
    var body: some View {
        // 606 名字写法：题 16/700 上距 26 下距 12，正文 13 行高 1.6 白 55%
        VStack(alignment: .leading, spacing: 0) {
            Text("名字写法").font(.system(size: 16, weight: .bold)).padding(.bottom, 12)
            Text(names.joined(separator: " · ") + "\n曲库里这些写法都归到这位歌手。")
                .font(.system(size: 13)).lineSpacing(8).foregroundStyle((scheme738 == .dark ? Color.white : Color.black).opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, inset1063).padding(.top, 26)
    }
}
