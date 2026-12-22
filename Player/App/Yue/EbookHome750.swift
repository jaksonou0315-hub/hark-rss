import SwiftUI

// 1.23.755 电子书首页按用户新版 EbookHomeView 代码整换 750（头图上移/渐隐/标题无底框，见下）；
// 1.23.750 电子书首页整换（用户 EbookHome.zip / EbookHomeView.swift 原样数值适配）：
// 头图 ebook_hero（@3x 原字节 b64 资源 ebook_hero.b64.txt，BgImages467.ebookHero750，
// 等效 Assets 命名 ebook_hero）+ 我的书架 + 最近阅读 + 精选推荐 + 分类导航；
// 不含底栏（用 App 现有频道底栏）；字号锁定 dynamicTypeSize(.large) 不跟系统文字大小；
// 390 设计宽等比缩放 S750（原 S 改名防撞，Ink 与漫画 Ink 撞名改 EbookInk750，
// Size/TextStyle/HeroMetrics/各 Section 同加 750 后缀；Color(hex:) 工程已有不重复定义）。
// 数据真实：书架数=library.books、最近阅读=lastRead 倒序、精选=收藏优先否则书架书、
// 无评分字段不造星级（收藏显已收藏）、无通知不造角标（铃铛接原三点菜单：导入/Wi-Fi/
// 刷新/书架/收藏/继续/阅读目标/联网补全，功能不丢）；分类无字段，点按进书架。
// 旧主页 hero733/EbookHero736 主页调用删除（书架仍用 EbookHero736 猫图，不动）。

enum EbookScale750 {
    static let designWidth: CGFloat = 390
    static var factor: CGFloat = {
        let w = UIScreen.main.bounds.width
        return min(max(w / designWidth, 0.82), 1.15)
    }()
}
@inline(__always) func S750(_ v: CGFloat) -> CGFloat { v * EbookScale750.factor }

enum EbookInk750 {
    static let bg        = Color(hex: 0xF3EADF)
    static let card      = Color(hex: 0xFCF8F3)
    static let tile      = Color(hex: 0xEEE2D3)
    static let border    = Color(hex: 0xE2D3C1)
    static let shadow    = Color(hex: 0x5A3E28).opacity(0.10)
    static let primary   = Color(hex: 0x2B2118)
    static let secondary = Color(hex: 0x6B5A4C)
    static let tertiary  = Color(hex: 0x735F50)
    static let accent    = Color(hex: 0x8B5A3C)
    static let onAccent  = Color.white
    static let track     = Color(hex: 0xE3D5C4)
}

enum EbookSize750 {
    static let margin: CGFloat = S750(20)
    static let sectionGap: CGFloat = S750(28)
    static let headerToContent: CGFloat = S750(12)
    static let shelfIcon: CGFloat = S750(44)
    static let shelfRadius: CGFloat = S750(20)
    static let recentCard = CGSize(width: S750(300), height: S750(176))
    static let recentCover = CGSize(width: S750(100), height: S750(144))
    static let recentRadius: CGFloat = S750(20)
    static let recentSpacing: CGFloat = S750(12)
    static let progressHeight: CGFloat = S750(4)
    static let pillButton = CGSize(width: S750(128), height: S750(36))
    static let featuredCover = CGSize(width: S750(104), height: S750(156))
    static let featuredSpacing: CGFloat = S750(19)
    static let coverRadius: CGFloat = S750(8)
    static let categoryTile = CGSize(width: S750(77), height: S750(84))
    static let categorySpacing: CGFloat = S750(14)
    static let categoryIcon: CGFloat = S750(26)
    static let tileRadius: CGFloat = S750(18)
    static let contentBottomInset: CGFloat = S750(110)
}

enum EbookText750 {
    static let heroTitle = Font.system(size: S750(26), weight: .bold, design: .serif)
    static let heroSub   = Font.system(size: S750(15), design: .serif).italic()
    static let section   = Font.system(size: S750(20), weight: .bold, design: .serif)
    static let cardTitle = Font.system(size: S750(18), weight: .semibold)
    static let bookTitle = Font.system(size: S750(15), weight: .semibold)
    static let meta      = Font.system(size: S750(13))
    static let button    = Font.system(size: S750(15), weight: .semibold)
}

enum HeroMetrics750 {
    static let imageAspect: CGFloat = 521.0 / 390.0
    static let titleTop: CGFloat = S750(88)
    static let bellCenterY: CGFloat = S750(82)
    static let bellSize: CGFloat = S750(36)
    static let bellTrailing: CGFloat = S750(9)
    static let shelfTop: CGFloat = S750(196)     // 和书架页数字卡同一位置
    static let shelfHeight: CGFloat = S750(72)    // 和书架页数字卡同高
    static let imageShift: CGFloat = S750(44)     // 头图上移量，两页一致
    static let fadeStart: CGFloat = S750(230)     // 从这里开始渐变成底色，两页一致
    static let fadeLength: CGFloat = S750(80)
}

struct EbookCategory750: Identifiable, Hashable {
    let id: String
    var name: String
    var systemImage: String
    static let all: [EbookCategory750] = [
        .init(id: "lit", name: "文学", systemImage: "book.closed"),
        .init(id: "novel", name: "小说", systemImage: "star"),
        .init(id: "history", name: "历史", systemImage: "graduationcap"),
        .init(id: "all", name: "全部", systemImage: "square.grid.2x2")
    ]
}

/// 750 首页本体（原 EbookHomeView）：数据由宿主 YUEPhoneHome 真实映射传入
struct EbookHomeView750: View {
    @EnvironmentObject var library: YUELibrary
    var recent: [YUEBook]
    var featured: [YUEBook]
    var onShelf: () -> Void = {}
    var onBell: () -> Void = {}
    var onRead: (YUEBook) -> Void = { _ in }
    var onSeeAllRecent: () -> Void = {}
    var onSeeAllFeatured: () -> Void = {}
    var onCategory: (EbookCategory750) -> Void = { _ in }
    var onToggleFavorite: (YUEBook) -> Void = { _ in }
    var onRemove: (YUEBook) -> Void = { _ in }
    @ViewBuilder var footer750: () -> AnyView = { AnyView(EmptyView()) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: EbookSize750.sectionGap) {
                EbookHeroHeader750(shelfCount: library.books.count, onShelf: onShelf, onBell: onBell)
                if !recent.isEmpty {
                    RecentSection750(books: recent, onRead: onRead, onSeeAll: onSeeAllRecent,
                                     onToggleFavorite: onToggleFavorite, onRemove: onRemove)
                }
                if !featured.isEmpty {
                    FeaturedSection750(books: featured, onSeeAll: onSeeAllFeatured,
                                       onToggleFavorite: onToggleFavorite, onRemove: onRemove)
                }
                CategorySection750(categories: EbookCategory750.all, onTap: onCategory)
                footer750().padding(.horizontal, EbookSize750.margin)
            }
            .padding(.bottom, EbookSize750.contentBottomInset)
            .frame(maxWidth: 640, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(EbookInk750.bg.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.light)
        .dynamicTypeSize(.large)
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct EbookHeroHeader750: View {
    var shelfCount: Int
    var onShelf: () -> Void = {}
    var onBell: () -> Void = {}

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                Group {
                    if let img = BgImages467.ebookHero750 {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                    } else {
                        EbookInk750.tile
                    }
                }
                .frame(width: w, height: w * HeroMetrics750.imageAspect, alignment: .top)
                .clipped()
                .offset(y: -HeroMetrics750.imageShift)
                .overlay(alignment: .top) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: HeroMetrics750.fadeStart)
                        LinearGradient(colors: [EbookInk750.bg.opacity(0), EbookInk750.bg],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: HeroMetrics750.fadeLength)
                        EbookInk750.bg
                    }
                }
                // 标题后面一层左浓右淡的奶油光晕，文字在任何背景上都清楚（两页一致）
                .overlay(alignment: .topLeading) {
                    LinearGradient(colors: [EbookInk750.bg.opacity(0.7), EbookInk750.bg.opacity(0)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: S750(300), height: S750(120))
                        .blur(radius: S750(10))
                        .offset(y: S750(60))
                }

                // 标题：和书架页同一套样式（无底框，24 衬线 + 13 副标题）
                VStack(alignment: .leading, spacing: S750(4)) {
                    Text("阅读 · 让生活更有温度")
                        .font(.system(size: S750(24), weight: .bold, design: .serif))
                        .foregroundStyle(EbookInk750.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("Read More, Live Better")
                        .font(.system(size: S750(13), design: .serif).italic())
                        .foregroundStyle(EbookInk750.secondary)
                }
                .padding(.leading, EbookSize750.margin)
                .offset(y: HeroMetrics750.titleTop)

                HStack {
                    Spacer()
                    BellButton750(action: onBell)
                        .padding(.trailing, HeroMetrics750.bellTrailing)
                }
                .offset(y: HeroMetrics750.bellCenterY - HeroMetrics750.bellSize / 2)

                ShelfCard750(count: shelfCount, action: onShelf)
                    .padding(.horizontal, EbookSize750.margin)
                    .offset(y: HeroMetrics750.shelfTop)
            }
            .frame(width: w, alignment: .topLeading)
        }
        .frame(height: HeroMetrics750.shelfTop + HeroMetrics750.shelfHeight)
    }
}

struct BellButton750: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "bell")
                .font(.system(size: S750(16), weight: .medium))
                .foregroundStyle(EbookInk750.primary)
                .frame(width: HeroMetrics750.bellSize, height: HeroMetrics750.bellSize)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("更多")
    }
}

struct ShelfCard750: View {
    var count: Int
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: S750(14)) {
                Image(systemName: "book")
                    .font(.system(size: S750(22), weight: .medium))
                    .foregroundStyle(EbookInk750.onAccent)
                    .frame(width: EbookSize750.shelfIcon, height: EbookSize750.shelfIcon)
                    .background(EbookInk750.accent, in: RoundedRectangle(cornerRadius: S750(12), style: .continuous))
                VStack(alignment: .leading, spacing: S750(3)) {
                    Text("我的书架").font(EbookText750.cardTitle).foregroundStyle(EbookInk750.primary)
                    Text("共 \(count) 本书籍").font(EbookText750.meta).foregroundStyle(EbookInk750.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: S750(15), weight: .semibold))
                    .foregroundStyle(EbookInk750.tertiary)
            }
            .padding(.horizontal, S750(16))
            .frame(height: HeroMetrics750.shelfHeight)
            .card750(radius: EbookSize750.shelfRadius)
        }
        .buttonStyle(.plain)
    }
}

struct RecentSection750: View {
    var books: [YUEBook]
    var onRead: (YUEBook) -> Void
    var onSeeAll: () -> Void
    var onToggleFavorite: (YUEBook) -> Void
    var onRemove: (YUEBook) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: EbookSize750.headerToContent) {
            SectionHeader750(title: "最近阅读", action: onSeeAll)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: EbookSize750.recentSpacing) {
                    ForEach(books) { book in
                        RecentCard750(book: book, onContinue: { onRead(book) })
                            .lockedContextMenu {
                                Button { onToggleFavorite(book) } label: {
                                    Label(book.isFavorite ? "取消收藏" : "收藏",
                                          systemImage: book.isFavorite ? "heart.slash" : "heart")
                                }
                                Button(role: .destructive) { onRemove(book) } label: {
                                    Label("从阅读库移除", systemImage: "trash")
                                }
                            }
                    }
                }
                .padding(.horizontal, EbookSize750.margin)
                .padding(.vertical, S750(8))
            }
            .padding(.vertical, S750(-8))
        }
    }
}

struct RecentCard750: View {
    @EnvironmentObject var library: YUELibrary
    var book: YUEBook
    var onContinue: () -> Void

    var body: some View {
        let pct = min(1, max(0, library.percent(of: book)))
        HStack(alignment: .top, spacing: S750(16)) {
            NavigationLink(value: YUEZoom.route(book, "yhome750")) {
                BookCover750(book: book, size: EbookSize750.recentCover)
                    .bookZoomSource(YUEZoom.src(book.id, "yhome750"), corner: 8)
            }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: S750(0)) {
                Text(book.title).font(EbookText750.cardTitle)
                    .foregroundStyle(EbookInk750.primary).lineLimit(1)
                Text(book.author.isEmpty ? "未知作者" : book.author).font(EbookText750.meta)
                    .foregroundStyle(EbookInk750.secondary).lineLimit(1).padding(.top, S750(4))
                Spacer(minLength: S750(0))
                Text("已读 \(Int((pct * 100).rounded()))%").font(EbookText750.meta)
                    .foregroundStyle(EbookInk750.secondary)
                ProgressBar750(value: pct).padding(.top, S750(6))
                Button(action: onContinue) {
                    HStack(spacing: S750(4)) {
                        Text("继续阅读")
                        Image(systemName: "chevron.right").font(.system(size: S750(12), weight: .bold))
                    }
                    .font(EbookText750.button)
                    .foregroundStyle(EbookInk750.onAccent)
                    .frame(width: EbookSize750.pillButton.width, height: EbookSize750.pillButton.height)
                    .background(EbookInk750.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, S750(12))
            }
            .frame(height: EbookSize750.recentCover.height)
        }
        .padding(S750(16))
        .frame(width: EbookSize750.recentCard.width, height: EbookSize750.recentCard.height, alignment: .leading)
        .card750(radius: EbookSize750.recentRadius)
    }
}

struct ProgressBar750: View {
    var value: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(EbookInk750.track)
                Capsule().fill(EbookInk750.accent)
                    .frame(width: geo.size.width * max(0, min(1, value)))
            }
        }
        .frame(height: EbookSize750.progressHeight)
    }
}

struct FeaturedSection750: View {
    var books: [YUEBook]
    var onSeeAll: () -> Void
    var onToggleFavorite: (YUEBook) -> Void
    var onRemove: (YUEBook) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: EbookSize750.headerToContent) {
            SectionHeader750(title: "精选推荐", action: onSeeAll)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: EbookSize750.featuredSpacing) {
                    ForEach(books) { book in
                        NavigationLink(value: YUEZoom.route(book, "yfeat750")) {
                            FeaturedItem750(book: book)
                                .bookZoomSource(YUEZoom.src(book.id, "yfeat750"), corner: 8)
                        }
                        .buttonStyle(.plain)
                        .lockedContextMenu {
                            Button { onToggleFavorite(book) } label: {
                                Label(book.isFavorite ? "取消收藏" : "收藏",
                                      systemImage: book.isFavorite ? "heart.slash" : "heart")
                            }
                            Button(role: .destructive) { onRemove(book) } label: {
                                Label("从阅读库移除", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, EbookSize750.margin)
                .padding(.vertical, S750(6))
            }
            .padding(.vertical, S750(-6))
        }
    }
}

struct FeaturedItem750: View {
    var book: YUEBook
    var body: some View {
        VStack(alignment: .leading, spacing: S750(0)) {
            BookCover750(book: book, size: EbookSize750.featuredCover)
            Text(book.title).font(EbookText750.bookTitle)
                .foregroundStyle(EbookInk750.primary).lineLimit(1).padding(.top, S750(10))
            Text(book.author.isEmpty ? "未知作者" : book.author).font(EbookText750.meta)
                .foregroundStyle(EbookInk750.secondary).lineLimit(1).padding(.top, S750(2))
            if book.isFavorite {
                HStack(spacing: S750(3)) {
                    Image(systemName: "heart.fill").font(.system(size: S750(11)))
                        .foregroundStyle(EbookInk750.accent)
                    Text("已收藏").font(.system(size: S750(13), weight: .semibold))
                        .foregroundStyle(EbookInk750.tertiary)
                }
                .padding(.top, S750(4))
            }
        }
        .frame(width: EbookSize750.featuredCover.width, alignment: .leading)
    }
}

struct CategorySection750: View {
    var categories: [EbookCategory750]
    var onTap: (EbookCategory750) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: EbookSize750.headerToContent) {
            SectionHeader750(title: "分类导航", action: nil)
            HStack(spacing: EbookSize750.categorySpacing) {
                ForEach(categories.prefix(4)) { c in
                    Button { onTap(c) } label: {
                        VStack(spacing: S750(8)) {
                            Image(systemName: c.systemImage)
                                .font(.system(size: EbookSize750.categoryIcon, weight: .regular))
                                .foregroundStyle(EbookInk750.accent)
                            Text(c.name)
                                .font(.system(size: S750(13), weight: .medium))
                                .foregroundStyle(EbookInk750.primary)
                        }
                        .frame(width: EbookSize750.categoryTile.width, height: EbookSize750.categoryTile.height)
                        .background(EbookInk750.tile,
                                    in: RoundedRectangle(cornerRadius: EbookSize750.tileRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, EbookSize750.margin)
        }
    }
}

struct SectionHeader750: View {
    var title: String
    var action: (() -> Void)?
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(EbookText750.section).foregroundStyle(EbookInk750.primary)
            Spacer()
            if let action {
                Button(action: action) {
                    HStack(spacing: S750(2)) {
                        Text("全部")
                        Image(systemName: "chevron.right").font(.system(size: S750(12), weight: .semibold))
                    }
                    .font(.system(size: S750(15)))
                    .foregroundStyle(EbookInk750.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, EbookSize750.margin)
    }
}

struct BookCover750: View {
    var book: YUEBook
    var size: CGSize
    var body: some View {
        YUECover(book: book)
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: EbookSize750.coverRadius, style: .continuous))
            .shadow(color: EbookInk750.shadow, radius: S750(6), y: S750(3))
    }
}

struct CardStyle750: ViewModifier {
    var radius: CGFloat = S750(20)
    func body(content: Content) -> some View {
        content
            .background(EbookInk750.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(EbookInk750.border, lineWidth: 1))
            .shadow(color: EbookInk750.shadow, radius: S750(12), y: S750(4))
    }
}

extension View {
    func card750(radius: CGFloat = S750(20)) -> some View { modifier(CardStyle750(radius: radius)) }
}
