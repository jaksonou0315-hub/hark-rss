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

/// 斜条：把宽度平均分成 count 段，顶边比底边向右错开 slant
struct DiagonalBand: Shape {
    let index: Int
    let count: Int
    let slant: CGFloat
    static func centerX(index: Int, count: Int, width: CGFloat) -> CGFloat {
        width / CGFloat(count) * (CGFloat(index) + 0.5)
    }
    func path(in r: CGRect) -> Path {
        let seg = r.width / CGFloat(count)
        func x(_ i: Int) -> CGFloat { r.minX + seg * CGFloat(i) }
        let l = index == 0 ? r.minX - slant : x(index)
        let rt = index == count - 1 ? r.maxX + slant : x(index + 1)
        var p = Path()
        p.move(to: CGPoint(x: l + slant / 2, y: r.minY))
        p.addLine(to: CGPoint(x: rt + slant / 2, y: r.minY))
        p.addLine(to: CGPoint(x: rt - slant / 2, y: r.maxY))
        p.addLine(to: CGPoint(x: l - slant / 2, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// 品牌专属页
struct BrandPageView: View {
    let studio: Groupings.Studio
    @EnvironmentObject var library: LibraryStore
    @State private var hero: [LibraryItem] = []
    @State private var groups: [BrandGroup] = []
    @State private var pending = false
    @State private var heroSync = HeroSync()   // 1.23.252
    @State private var scrollTopInset: CGFloat? = nil   // 1.23.254

    struct BrandGroup: Identifiable {
        var id: String { sub.rawValue }
        var sub: Groupings.DisneySub
        var items: [LibraryItem]
        var entries: [BrandEntry]
    }
    /// 1.23.54：电影 / 动画电影一行里同系列（TMDB collection，至少两部）合成一张，和首页电影一样
    enum BrandEntry: Identifiable {
        case item(LibraryItem)
        case col(Int, String, URL?, [LibraryItem])
        var id: String { switch self { case .item(let i): return i.id; case .col(let c, _, _, _): return "col-\(c)" } }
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
                    out.append(.col(c, it.collectionName ?? it.title, it.collectionPoster ?? sorted.first?.poster, sorted))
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
                    if !hero.isEmpty {
                        HeroCarousel(items: hero, sync: heroSync, topInset: scrollTopInset)          // 和首页一样顶到最上面
                    } else {
                        Color.clear.frame(height: 100)
                    }
                    if groups.count == 1, let g = groups.first {
                        grid(g)        // 1.23.93 只有一个分类：直接平铺，不显示分类标题
                    } else {
                        ForEach(groups) { g in row(g) }
                    }
                    if groups.isEmpty {
                        Text("这个品牌还没有内容").font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.top, 60)
                    }
                }
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, v in
                if scrollTopInset != v { scrollTopInset = v }
            }
            .posterTopFade(hero.first?.poster?.absoluteString)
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
        .onAppear { rebuild() }
        .onReceive(library.$items.debounce(for: .seconds(1.5), scheduler: RunLoop.main)) { _ in rebuild() }
        .onReceive(NotificationCenter.default.publisher(for: .categoryChanged)) { _ in rebuild() }
        .onReceive(NotificationCenter.default.publisher(for: .itemEdited)) { _ in pending = false; Groupings.invalidateCaches(); rebuild() }
        .onReceive(NotificationCenter.default.publisher(for: .menuGateFlush)) { _ in
            if pending { pending = false; rebuild() }
        }
    }

    private func grid(_ g: BrandGroup) -> some View {
        let w: CGFloat = Device.isPad ? 140 : floor((Device.windowSize.width - 32 - 24) / 3)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: w, maximum: w + 20), spacing: 12, alignment: .top)], alignment: .leading, spacing: 18) {
            ForEach(g.entries) { e in
                switch e {
                case .item(let it):
                    NavigationLink(value: DetailRoute(it, "bgrid|" + g.id)) { PosterTile(item: it, width: w, zoomID: DetailRoute(it, "bgrid|" + g.id).src) }.buttonStyle(.plain).categoryMenu(it)
                case .col(_, let name, let poster, let ms):
                    NavigationLink(value: ShelfRoute.collection(name, ms.map(\.id))) {
                        CollectionTile(name: name, poster: poster, count: ms.count, width: w)
                    }.buttonStyle(.plain)
                }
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
                            NavigationLink(value: DetailRoute(it, "brow|" + g.id)) { PosterTile(item: it, zoomID: DetailRoute(it, "brow|" + g.id).src) }.buttonStyle(.plain).categoryMenu(it)
                        case .col(_, let name, let poster, let ms):
                            NavigationLink(value: ShelfRoute.collection(name, ms.map(\.id))) {
                                CollectionTile(name: name, poster: poster, count: ms.count, width: 112)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    /// 长按菜单开着时不重排（MenuGate），关了再补
    private func rebuild() {
        if MenuGate.busy { pending = true; return }
        let st = studio
        let xs = library.items.filter { Groupings.category($0) == st.category }.sorted { $0.added > $1.added }
        let withArt = xs.filter { $0.poster != nil || $0.backdrop != nil }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            hero = Array((withArt.isEmpty ? xs : withArt).prefix(8))
            groups = st.subs.compactMap { c in
                let g = xs.filter { Groupings.studioSub($0, st) == c }
                let grp = MetaPrefs.movieSeries && (c == .movie || c == .animeMovie)
                return g.isEmpty ? nil : BrandGroup(sub: c, items: g, entries: Self.entries(g, group: grp))
            }
        }
    }
}
