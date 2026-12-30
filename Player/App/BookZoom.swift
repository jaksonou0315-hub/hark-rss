import SwiftUI

// 1.23.268 音乐专辑页 / 歌手页那套转场与页面搬到有声书 / 播客（数据仍各走各的：有声书库 MusicStore.books、PodcastStore，不碰音乐库和歌手别名表）
// - 封面格子 matchedTransitionSource 登记（同 MusicAlbumZoom 的 MusicZoomSource：滚出可见范围换成找不到的 id，返回走普通动画），
//   详情页由 MusicZoomDestination 按路由里的 MusicNavContext 做 .navigationTransition(.zoom)；转场 id「b|排|书 id」「p|排|节目 id」
// - 作者 / 播音 / 主播页（BookPersonView）：仿歌手页，汇集同一人的有声书和播客；名字拆分 / 括号别名 / 简繁折叠复用 ArtistAlias 的
//   norm / parts（纯函数），但不读写音乐的别名表

enum BookZoom {
    static func src(_ bookId: String, _ row: String) -> String { "b|" + row + "|" + bookId }
    static func podSrc(_ showId: UUID, _ row: String) -> String { "p|" + row + "|" + showId.uuidString }

    /// 带转场来源的有声书详情路由（cover 是格子上那张封面，详情页先用它的缓存）
    static func route(_ bookId: String, _ row: String, cover: String?) -> MusicRoute {
        let id = src(bookId, row)
        return .book(bookId, MusicNavContext(sourcePage: row, sourceID: id, targetID: id, imageKey: cover))
    }
    static func podRoute(_ showId: UUID, _ row: String, cover: String?) -> MusicRoute {
        let id = podSrc(showId, row)
        return .podcast(showId, MusicNavContext(sourcePage: row, sourceID: id, targetID: id, imageKey: cover))
    }
}

/// 封面图本身登记为缩放来源（圆角和格子一致）；没有 Namespace 的栈照常普通推入
private struct BookZoomSource: ViewModifier {
    @Environment(\.detailZoomNS) private var ns
    let id: String
    let corner: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if let ns {
            // 1.23.540 源 id 固定：转场中途可见性翻转改 id 会让 zoom 源消失/重现出重影
            content.matchedTransitionSource(id: id, in: ns) { c in
                c.clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            }
        } else {
            content
        }
    }
}

/// 1.23.540 zoom 源开关：全部书库页等更多页不登记（普通推入单一机制），主页格子登记
struct BookZoomSource540: ViewModifier {
    let enabled: Bool
    let src: String
    var corner: CGFloat = 8
    func body(content: Content) -> some View {
        if enabled { content.bookZoomSource(src, corner: corner) } else { content }
    }
}

extension View {
    /// 有声书 / 播客封面格子（src 用 BookZoom.src / podSrc 算）
    func bookZoomSource(_ src: String, corner: CGFloat = 8) -> some View {
        modifier(BookZoomSource(id: src, corner: corner))
    }
}

// MARK: - 作者 / 播音 / 主播

@MainActor
enum BookPeople {
    /// 一串署名拆成人名：「[美] 张三 著 / 李四 播」→ 张三、李四（去国籍标记、角色后缀；「张三（Zhang San）」整体保留，括号在 keys 里拆）
    static func names(_ credit: String) -> [String] {
        var s = credit
        for sep in [" feat. ", " ft. ", " Feat. ", " FT. "] { s = s.replacingOccurrences(of: sep, with: "/") }
        let parts = s.components(separatedBy: CharacterSet(charactersIn: "/／、,，;；&＆|｜"))
        var out: [String] = []
        var seen = Set<String>()
        for p in parts {
            var n = p.trimmingCharacters(in: .whitespacesAndNewlines)
            // 「作者：」「播音:」前缀
            if let r = n.range(of: #"^(作者|原著|著者|播音|演播|主播|朗读|讲述|主讲|配音)\s*[:：]\s*"#, options: .regularExpression) { n.removeSubrange(r) }
            // 行首国籍标记 [日]（美）【英】
            if let r = n.range(of: #"^[\[［【\(（][^\]］】\)）]{1,3}[\]］】\)）]\s*"#, options: .regularExpression) { n.removeSubrange(r) }
            // 行尾角色：著 / 编著 / 主编 / 译 / 播 / 演播 / 播音 / 朗读 / 主播 / 讲
            if let r = n.range(of: #"\s*(编著|主编|原著|演播|播音|朗读|主播|主讲|讲述|配音|著|译|编|播|讲)$"#, options: .regularExpression),
               n.distance(from: n.startIndex, to: r.lowerBound) >= 2 { n.removeSubrange(r) }
            n = n.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !n.isEmpty, n != "未知歌手", n != "未知作者", n != "佚名" else { continue }
            if seen.insert(ArtistAlias.norm(n)).inserted { out.append(n) }
        }
        return out
    }

    /// 一个人名的比较键：整体 + 括号外 + 括号里，各自繁→简、小写、去标点空格
    static func keys(_ name: String) -> Set<String> {
        Set(ArtistAlias.parts(name).map { ArtistAlias.norm($0) }.filter { !$0.isEmpty })
    }

    struct Works {
        var names: [String]
        var books: [MusicAlbum]
        var shows: [PodcastShow]
    }

    /// 汇集作品：署名里任一人名和这一页的人名键对得上就算；键先按「括号别名」扩一轮
    /// （库里有「李四（Li Si）」时，点「Li Si」也能找到只署「李四」的书），每个人名单独算，合署的两个人不会被并成一个
    static func works(for credit: String) -> Works {
        let pageNames = names(credit)
        var want = pageNames.reduce(into: Set<String>()) { $0.formUnion(keys($1)) }
        let books = MusicStore.shared.books(.audiobook)
        let shows = PodcastStore.shared.shows
        let all: [Set<String>] = (books.map(\.artist) + shows.map(\.author)).flatMap { names($0) }.map { keys($0) }
        for _ in 0..<3 {
            var grew = false
            for k in all where !k.isDisjoint(with: want) && !k.isSubset(of: want) { want.formUnion(k); grew = true }
            if !grew { break }
        }
        func hit(_ c: String) -> Bool { names(c).contains { !keys($0).isDisjoint(with: want) } }
        var spell: [String] = []
        var seen = Set<String>()
        func add(_ n: String) { if seen.insert(n.lowercased()).inserted { spell.append(n) } }
        pageNames.forEach(add)
        let bs = books.filter { hit($0.artist) }
        let ss = shows.filter { hit($0.author) }
        for c in bs.map(\.artist) + ss.map(\.author) {
            for n in names(c) where !keys(n).isDisjoint(with: want) { add(n) }
        }
        return Works(names: spell, books: bs, shows: ss)
    }
}

/// 作者 / 播音 / 主播页：仿歌手页（MusicArtistView）——顶部大图（第一部作品封面）0.5x 视差缩小淡出、模糊封面 + 主色遮罩静态背景（只 0.2x 平移）、
/// 名字随滚动缩小淡出、顶栏小标题淡入；下面是有声书 / 播客两排封面，点了 zoom 进详情页。没有新按钮
struct BookPersonView: View {
    let name: String
    @ObservedObject private var books = MusicStore.books
    @ObservedObject private var music = MusicStore.shared
    @ObservedObject private var podcasts = PodcastStore.shared
    @ObservedObject private var resume = MusicResume.shared
    @State private var scroll = ArtistHeaderScroll()
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 本页实例标记：栈里同一个人的页面出现两次也不会有两个同 id 的 zoom 来源
    @State private var scope = String(UUID().uuidString.prefix(6))
    @Environment(\.horizontalSizeClass) private var hSize442
    @State private var paneW978: CGFloat = 0   // 983 本页窗格实宽（分屏量窗格不量整窗）
    private var pane978: CGFloat { paneW978 > 0 ? paneW978 : Device.windowSize.width }
    /// 1.23.442 列数按宽算：手机 3 列原样，regular 宽屏多列，分屏窄回 3 列（原按 isPad 定死 6 列）
    private var cols: [GridItem] {
        let w = min(pane978, 900) - 32   // 978 正文封顶 900，列数按封顶宽算；983 分屏按窗格宽不挤小封面
        let n = (Device.isPad && hSize442 == .regular && w >= 560) ? max(3, Int((w + 12) / 162)) : 3
        return Array(repeating: GridItem(.flexible(), spacing: 10), count: n)
    }

    var body: some View {
        let w = BookPeople.works(for: name)
        let title = w.names.first ?? name
        let heroCover = w.books.first { $0.cover != nil }?.cover ?? w.shows.first { $0.artwork != nil }?.artwork
        let width = min(pane978, 720)   // 978 hero 限宽 720 居中（背景全宽；手机不变）；983 分屏不超窗格宽
        let heroH = min(width * 0.96, 520)
        ZStack(alignment: .top) {
            ArtistParallaxBackdrop(scroll: scroll) {
                BackgroundCrossfade(key: heroCover ?? "", navy: true) // 1.23.447 背景海军蓝，封面本体保留
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    MusicCoverFill(cover: heroCover, hiRes: true)
                        .frame(width: width, height: heroH)
                        .clipped()
                        .mask(LinearGradient(stops: [.init(color: .white, location: 0.55), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                        .modifier(ArtistParallaxHero(height: heroH))
                        .frame(maxWidth: .infinity)   // 978 hero 在正文内居中
                    VStack(spacing: 8) {
                        Text(title).font(.system(size: 29, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.6)
                            .multilineTextAlignment(.center).shadow(color: .black.opacity(0.35), radius: 8, y: 2)
                            .modifier(MusicHeaderTitle())
                            .musicStagger(shown, 0, reduceMotion)
                        Text([w.books.isEmpty ? nil : "\(w.books.count) 本有声书", w.shows.isEmpty ? nil : "\(w.shows.count) 个播客"]
                                .compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                            .musicStagger(shown, 1, reduceMotion)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16).padding(.top, -72)

                    if w.books.isEmpty && w.shows.isEmpty {
                        Text("没有找到这个人的其它作品").font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.top, 40)
                    }
                    if !w.books.isEmpty {
                        Group {
                            sectionTitle("有声书")
                            LazyVGrid(columns: cols, spacing: 14) {
                                ForEach(Array(w.books.enumerated()), id: \.element.id) { i, b in
                                    bookTile(b).musicRowIn(shown, i, reduceMotion)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .musicStagger(shown, 2, reduceMotion)
                    }
                    if !w.shows.isEmpty {
                        Group {
                            sectionTitle("播客")
                            LazyVGrid(columns: cols, spacing: 14) {
                                ForEach(Array(w.shows.enumerated()), id: \.element.id) { i, s in
                                    showTile(s).musicRowIn(shown, i, reduceMotion)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .musicStagger(shown, 3, reduceMotion)
                    }
                    if w.names.count > 1 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("名字写法").font(.headline)
                            Text(w.names.joined(separator: "  ·  ")).font(.subheadline).foregroundStyle(.white.opacity(0.7))
                                .fixedSize(horizontal: false, vertical: true)
                            Text("有声书和播客署名里这些写法都归到这一页。").font(.caption).foregroundStyle(.white.opacity(0.45))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.top, 30)
                        .musicStagger(shown, 4, reduceMotion)
                    }
                }
                .padding(.bottom, 120)
                .frame(maxWidth: 900)   // 978 正文封顶居中（背景全宽；手机不变）
                .frame(maxWidth: .infinity)
            }
            .ignoresSafeArea(edges: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                if abs(w - paneW978) > 0.5 { paneW978 = w }   // 983 分屏/旋转跟随
            }
            .onScrollGeometryChange(for: CGFloat.self) { g in
                (g.contentOffset.y + g.contentInsets.top).rounded()
            } action: { _, y in
                scroll.update(y, hero: heroH)
            }
            ArtistTopGlass(scroll: scroll)
        }
        .environment(\.colorScheme, .dark)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .hideTopEdge()
        .toolbar {
            ToolbarItem(placement: .principal) {
                ArtistTitleChip(scroll: scroll, name: title, cover: heroCover, tint: .black, canPlay: false, corner: 16) {}
            }
        }
        .onAppear { if !shown { shown = true } }
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(.title2.bold()).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, 30).padding(.bottom, 12)
    }

    private func bookTile(_ b: MusicAlbum) -> some View {
        let row = "person#" + scope
        return NavigationLink(value: BookZoom.route(b.id, row, cover: b.cover)) {
            VStack(alignment: .leading, spacing: 4) {
                MusicCover(cover: b.cover, gen: (b.title, b.artist))
                    .bookZoomSource(BookZoom.src(b.id, row), corner: 8)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3).padding(.bottom, 2)
                Text(b.title.isEmpty ? "未命名" : b.title).font(.footnote.weight(.semibold)).lineLimit(1)
                Text(BookProgress.text(b)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    private func showTile(_ s: PodcastShow) -> some View {
        let row = "person#" + scope
        return NavigationLink(value: BookZoom.podRoute(s.id, row, cover: s.artwork)) {
            VStack(alignment: .leading, spacing: 4) {
                MusicCover(cover: s.artwork, corner: 12)
                    .bookZoomSource(BookZoom.podSrc(s.id, row), corner: 12)
                Text(s.title).font(.footnote.weight(.semibold)).lineLimit(1)
                Text("\(s.episodes.count) 集").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}
