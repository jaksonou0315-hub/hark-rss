import SwiftUI

// MARK: - 1.23.41 品牌入口（用户 2026-12-06 13:30 确认的设计）
// 首页「最近更新」下面一排可横滑的品牌 logo；点进去是品牌专属页：
// 导航栏标题位置是品牌 logo（1.23.42），下面 8 张大海报轮播（该品牌最近添加），再下面「电影」「动画电影」「动画」「电视剧」四排，空的不显示。

/// 首页那排 logo 里的一张卡片
/// 1.23.55（用户要求）：字标和底色同色系看不清 → 卡片底色单独定（cardBg），
/// 同色系的字标改成白色剪影（cardWhite）；Netflix 用官方配色：黑底红字。
struct BrandLogoCard: View {
    let studio: Groupings.Studio
    var body: some View {
        ZStack {
            LinearGradient(colors: [studio.cardBg, studio.cardBg.opacity(studio == .netflix ? 1 : 0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if studio.cardWhite {
                Image(studio.logo).resizable().renderingMode(.template).scaledToFit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 14)
            } else {
                Image(studio.logo).resizable().scaledToFit()
                    .padding(.horizontal, 16).padding(.vertical, 14)
            }
        }
        .frame(width: 136, height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

extension Groupings.Studio {
    /// 首页 logo 卡片底色（专属页顶部渐变仍用 tint）
    var cardBg: Color {
        switch self {
        case .netflix: .black
        case .nick: Color(red: 0.97, green: 0.45, blue: 0.05)   // 橙底白字
        case .dc: Color(red: 0.00, green: 0.33, blue: 0.75)     // 蓝底白字
        default: tint
        }
    }
    /// 字标和底色同色系的，画成白色剪影（logo PNG 有透明底才行；CN、漫威是不透明整图，保持原样）
    var cardWhite: Bool {
        switch self {
        case .nick, .dc: true      // 1.23.69 布偶去掉：它的 logo 是蓝底黄字多色，涂白后糊成一团（用户截图）
        default: false
        }
    }
}

/// 1.23.55「短剧」入口（用户 2026-12-07 给的图）：深色底，红果图标 / 渐变图标，铺满卡片，不再写「短剧」两个字。
struct ShortDramaLogoCard: View {
    var body: some View {
        ZStack {
            Color(red: 20/255, green: 20/255, blue: 23/255)
            Image("brand-duanju").resizable().scaledToFill()
        }
        .frame(width: 136, height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}


/// 品牌专属页
struct BrandPageView: View {
    let studio: Groupings.Studio
    @EnvironmentObject var library: LibraryStore
    @State private var hero: [LibraryItem] = []
    @State private var groups: [BrandGroup] = []
    @State private var pending = false
    @State private var didRebuild1023 = false   // 1023 首帧/片库未读完先骨架，不闪「还没有内容」
    @State private var prefetchTried1023 = Set<URL>()   // 1023 滚动预取网络补图防重复
    @State private var heroSync = HeroSync()   // 1.23.252
    @State private var scrollTopInset: CGFloat? = nil   // 1.23.254
    @ObservedObject private var orient1042 = PadOrientation1036.shared

    struct BrandGroup: Identifiable {
        var id: String { sub.rawValue }
        var sub: Groupings.DisneySub
        var items: [LibraryItem]
        var entries: [BrandEntry]
    }
    /// 1.23.54：电影 / 动画电影一行里同系列（TMDB collection，至少两部）合成一张，和首页电影一样
    enum BrandEntry: Identifiable {
        case item(LibraryItem)
        // 1023 合集图带兜底：合集海报 → 成员海报 → 成员 backdrop；主图加载失败（签名 URL 过期等）换兜底
        case col(Int, String, URL?, URL?, [LibraryItem])
        var id: String { switch self { case .item(let i): return i.id; case .col(let c, _, _, _, _): return "col-\(c)" } }
        /// 1023 预取用图链（主图 + 兜底）
        var artURLs1023: [URL] {
            switch self {
            case .item(let i): return homeCardChain1036(i).compactMap { $0 }   // 1046 品牌竖卡只竖海报
            case .col(_, _, let p, let f, _): return [p, f].compactMap { $0 }
            }
        }
    }
    static func entries(_ xs: [LibraryItem], group: Bool) -> [BrandEntry] {
        guard group else { return xs.map { .item($0) } }
        var members: [Int: [LibraryItem]] = [:]
        for it in xs where !it.isTV { if let c = it.collectionId { members[c, default: []].append(it) } }
        var out: [BrandEntry] = []; var done = Set<Int>()
        for it in xs {
            if !it.isTV, let c = it.collectionId, let m = members[c], m.count >= 2 {
                if done.insert(c).inserted {
                    let sorted = m.sorted { ($0.year ?? 9999) < ($1.year ?? 9999) }
                    // 1046 合集竖卡只用竖海报：合集海报 → 任一成员竖海报，
                    // 不拿成员 backdrop 兜底（无竖图显占位）。
                    var seen = Set<URL>(); var chain: [URL] = []
                    for u in sorted.compactMap({ $0.collectionPoster }) + sorted.compactMap({ $0.poster })
                    where seen.insert(u).inserted { chain.append(u) }
                    out.append(.col(c, it.collectionName ?? it.title, chain.first, chain.dropFirst().first, sorted))
                }
            } else { out.append(.item(it)) }
        }
        return out
    }

    var body: some View {
        ZStack(alignment: .top) {
            VideoBackdrop()
            if !hero.isEmpty { HeroBlurBackdrop(sync: heroSync, sharedEngine: false) }   // 1.23.252
            // 1.23.93 用户：去掉顶部品牌色渐变
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    // 1023 占位状态三态：未首建/片库未读完且无内容 = 同高骨架；读完确无 = 空文案；有内容 = 真页。
                    // 原 hero 空固定 100 高、groups 空立刻报「还没有内容」：首帧闪空文案、hero 到位高度大跳。
                    if !hero.isEmpty {
                        HeroCarousel(items: hero, sync: heroSync, topInset: scrollTopInset, padHero1038: true)   // 1042 品牌页大图跟首页 PadHero（竖竖图/横横图）
                    } else if showSkeleton1023 {
                        skeleton1023
                    } else if !groups.isEmpty {
                        Color.clear.frame(height: 100)   // hero 与 groups 同批重建，正常到不了；保留导航 logo 下的让位
                    }
                    if showSkeleton1023 {
                        // 骨架行已含在 skeleton1023 内
                    } else if groups.count == 1, let g = groups.first {
                        grid(g)        // 1.23.93 只有一个分类：直接平铺，不显示分类标题
                    } else {
                        ForEach(groups) { g in row(g) }
                    }
                    if groups.isEmpty, !showSkeleton1023 {
                        Text("这个品牌还没有内容").font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.top, 160)
                    }
                }
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, v in
                if scrollTopInset != v { scrollTopInset = v }
            }
            .posterTopFade(hero.first.flatMap { heroFirstArt1032($0) }?.absoluteString)   // 1031 本通道
        }
        .navigationBarTitleDisplayMode(.inline)
        // 1.23.42：logo 放在导航栏标题位置（和「短剧漫剧」标题同一行，用户 13:46 截图）
        .toolbar {
            ToolbarItem(placement: .principal) {
                Image(studio.logo).resizable().scaledToFit()
                    .frame(maxWidth: 150, maxHeight: 30)
                    .shadow(color: .black.opacity(0.35), radius: 4)
                    .accessibilityLabel(studio.name)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .dynamicTypeSize(.large)   // 942 品牌页字号锁定
        .onAppear { rebuild() }
        .onReceive(library.$items.debounce(for: .seconds(1.5), scheduler: RunLoop.main)) { _ in rebuild() }
        .onReceive(NotificationCenter.default.publisher(for: .categoryChanged)) { _ in rebuild() }
        .onReceive(NotificationCenter.default.publisher(for: .itemEdited)) { _ in pending = false; Groupings.invalidateCaches(); rebuild() }
        .onReceive(NotificationCenter.default.publisher(for: .menuGateFlush)) { _ in
            if pending { pending = false; rebuild() }
        }
    }

    /// 1023 还没首建、或片库还没读完且暂无内容时显示骨架（预览快照先到内容则直接真页）
    private var showSkeleton1023: Bool { hero.isEmpty && groups.isEmpty && (!didRebuild1023 || !library.loaded) }

    /// 1023 与 HeroCarousel.heroH 同口径的骨架高（手机屏宽×1.58；iPad 1003 限高公式），
    /// 再按轮播同样的负 top padding 顶到屏顶，骨架→真 hero 不跳高。
    private var heroH1023: CGFloat {
        let s = Device.windowSize
        if Device.isPad {
            // 1042 骨架跟 PadHero 公式；分屏窄窗原手机口径
            if padHeroActive1042(width: s.width) {
                return padHeroHeight1042(width: s.width, portrait: orient1042.portrait) + (scrollTopInset ?? 0)
            }
            return min(s.width * 1.58, s.height * 0.72) + (scrollTopInset ?? 0)
        }
        return min(s.width, s.height) * 1.58
    }

    /// 1023 骨架：hero 块同高 + 一排 112×168 海报块（同 row 卡尺寸）+ 标题行，不可点、无字
    private var skeleton1023: some View {
        VStack(alignment: .leading, spacing: 26) {
            RoundedRectangle(cornerRadius: 0).fill(Color.white.opacity(0.08))
                .frame(height: heroH1023)
                .padding(.top, -(scrollTopInset ?? 0))
            VStack(alignment: .leading, spacing: 10) {
                RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)).frame(width: 90, height: 22)
                HStack(alignment: .top, spacing: 12) {
                    ForEach(0..<4, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 5) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08))
                                .frame(width: 112, height: 168)
                            RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.08)).frame(width: 84, height: 14)
                            RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.08)).frame(width: 52, height: 12)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 1023 滚动预取：先把已落盘的图提前解码进内存（PosterCache.prefetch，同主页网格口径），
    /// 没落盘的（backdrop/合集兜底 precache 不下）走后台低优先补下，每 URL 本页只试一次、防重入。
    private func prefetch1023(_ entries: ArraySlice<BrandEntry>) {
        var seen = Set<URL>(); var urls: [URL] = []
        for e in entries { for u in e.artURLs1023 where seen.insert(u).inserted { urls.append(u) } }
        guard !urls.isEmpty else { return }
        PosterCache.shared.prefetch(urls)
        let missing = urls.filter { !PosterCache.onDisk($0) && !prefetchTried1023.contains($0)
            && !ScrapeFailures.shared.blocked(.image($0)) }.prefix(24)
        guard !missing.isEmpty else { return }
        if prefetchTried1023.count > 2000 { prefetchTried1023.removeAll() }
        prefetchTried1023.formUnion(missing)
        let list = Array(missing)
        Task.detached(priority: .background) {
            for u in list {
                if Task.isCancelled { return }
                await Thermal.breathe()
                if PosterCache.onDisk(u) { continue }
                if await PosterCache.fetch(u, attempts: 1, background: true) == nil, !Task.isCancelled {
                    ScrapeFailures.shared.fail(.image(u))
                }
            }
        }
    }

    private func grid(_ g: BrandGroup) -> some View {
        let w: CGFloat = Device.isPad ? 140 : floor((Device.windowSize.width - 32 - 24) / 3)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: w, maximum: w + 20), spacing: 12, alignment: .top)], alignment: .leading, spacing: 18) {
            ForEach(Array(g.entries.enumerated()), id: \.element.id) { idx, e in
                Group {
                    switch e {
                    case .item(let it):
                        NavigationLink(value: DetailRoute(it, "bgrid|" + g.id)) { BrandPosterTile1023(item: it, width: w, zoomID: DetailRoute(it, "bgrid|" + g.id).src) }.buttonStyle(.plain).categoryMenu(it)
                    case .col(_, let name, let poster, let fallback, let ms):
                        NavigationLink(value: ShelfRoute.collection(name, ms.map(\.id))) {
                            BrandCollectionTile1023(name: name, poster: poster, fallback: fallback, count: ms.count, width: w, healItemIDs1053: ms.map(\.id))   // 1053 M2
                        }.buttonStyle(.plain)
                    }
                }
                // 1023 滚动预取：每约两行提前备下一屏（同主页网格 idx%24 口径）
                .onAppear { if idx % 24 == 0 { prefetch1023(g.entries.dropFirst(idx + 24).prefix(48)) } }
            }
        }
        .padding(.horizontal, 16)
    }

    private func row(_ g: BrandGroup) -> some View {
        let title = studio.subName(g.sub)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.title3.bold())
                Spacer()
                NavigationLink(value: ShelfRoute.items("\(studio.name) · \(title)", g.items.map(\.id))) {
                    HStack(spacing: 3) { Text("全部 · \(g.items.count)"); Image(systemName: "chevron.right") }
                        .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).hit44(12)   // 663 全部·N约20高扩命中44
            }
            .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(g.entries.prefix(30)) { e in
                        switch e {
                        case .item(let it):
                            NavigationLink(value: DetailRoute(it, "brow|" + g.id)) { BrandPosterTile1023(item: it, zoomID: DetailRoute(it, "brow|" + g.id).src) }.buttonStyle(.plain).categoryMenu(it)
                        case .col(_, let name, let poster, let fallback, let ms):
                            NavigationLink(value: ShelfRoute.collection(name, ms.map(\.id))) {
                                BrandCollectionTile1023(name: name, poster: poster, fallback: fallback, count: ms.count, width: 112, healItemIDs1053: ms.map(\.id))   // 1053 M2
                            }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        // 1023 行滚入视野时提前备本行 30 张（横滑不逐张等图）
        .onAppear { prefetch1023(g.entries.prefix(30)) }
    }

    /// 长按菜单开着时不重排（MenuGate），关了再补
    private func rebuild() {
        if MenuGate.busy { pending = true; return }
        let st = studio
        let xs = library.items.filter { Groupings.category($0) == st.category }.sorted { $0.added > $1.added }
        let withArt = xs.filter { hasArt1031($0) }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            hero = Array((withArt.isEmpty ? xs : withArt).prefix(8))
            groups = st.subs.compactMap { c in
                let g = xs.filter { Groupings.studioSub($0, st) == c }
                let grp = MetaPrefs.movieSeries && (c == .movie || c == .animeMovie)
                return g.isEmpty ? nil : BrandGroup(sub: c, items: g, entries: Self.entries(g, group: grp))
            }
            didRebuild1023 = true
        }
        // 1023 首屏预取：hero 图链 + 第一组前 30（其余组滚动到再备）
        var first: [BrandEntry] = hero.map { .item($0) }
        if let g0 = groups.first { first += g0.entries.prefix(30) }
        prefetch1023(first[...])
    }
}

// MARK: - 1023 品牌页海报卡（PosterTile/CollectionTile 在 HomeView，只用 poster：
// poster 为 nil 或加载失败（Emby/云盘签名 URL 过期）时有 backdrop 也整卡占位。
// 这里同尺寸/同字号复刻，只把图链换成 poster → backdrop 失败兜底；主页卡待同批统一。）

struct BrandPosterTile1023: View {
    let item: LibraryItem
    var width: CGFloat = 112
    var zoomID: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            PosterChain1023(urls: homeCardChain1036(item), title: item.title, fillOnly1027: true, strict1028: true, healItemID1050: item.id)   // 1046 品牌竖卡只竖海报；1050 失败自愈
                .frame(width: width, height: width * 1.5)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .detailZoomSource(zoomID, cornerRadius: 12)
                .overlay(alignment: .bottomTrailing) {
                    if let r = item.shownRating, r > 0 {
                        Text(String(format: "%.1f", r)).font(.caption.weight(.heavy)).foregroundStyle(.white)
                            .shadow(color: .black, radius: 3).padding(6)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if ItemMarks.shared.watched.contains(item.id) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.white).shadow(radius: 2).padding(6)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if item.tmdbId == nil, item.poster == nil, LibraryStore.shared.matching {
                        Text("匹配中").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color.black.opacity(0.55), in: Capsule()).padding(6)
                    }
                }
            Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(item.isTV ? "共\(max(1, item.seasons.count))季" : (item.year.map { String($0) } ?? "电影"))
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .onAppear { LibraryStore.shared.markVisible(item.id, true) }
        .onDisappear { LibraryStore.shared.markVisible(item.id, false) }
    }
}

struct BrandCollectionTile1023: View {
    let name: String
    let poster: URL?
    var fallback: URL? = nil
    let count: Int
    var width: CGFloat = 104
    var healItemIDs1053: [String] = []   // 1053 M2 合集卡全链失败报成员自愈
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.12))
                    .frame(width: width - 16, height: width * 1.5).offset(y: -8)
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.2))
                    .frame(width: width - 8, height: width * 1.5).offset(y: -4)
                // 1053 M2 原 PosterImage 无自愈通道：改同 CollectionTile 的
                // PosterChain（竖位只竖海报口径不变），全链失败报成员自愈。
                PosterChain1023(urls: [poster, fallback], title: name, fillOnly1027: true, strict1028: true, healItemIDs1053: healItemIDs1053)
                    .frame(width: width, height: width * 1.5)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Text("\(count)").font(.caption.weight(.heavy).monospacedDigit()).foregroundStyle(.white)
                            .padding(.horizontal, 7).frame(height: 22).background(Capsule().fill(.black.opacity(0.55))).padding(6)
                    }
            }
            .padding(.top, 8)
            Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text("\(count) 部电影").font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .frame(width: width)
        .contentShape(Rectangle())
    }
}
