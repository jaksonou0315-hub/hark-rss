import SwiftUI

// 1.23.755 电子书首页按用户新版 EbookHomeView 代码整换 750（头图上移/渐隐/标题无底框，见下）；
// 1.23.750 电子书首页整换（用户 EbookHome.zip / EbookHomeView.swift 原样数值适配）：
// 头图 ebook_hero（@3x 原字节 b64 资源 ebook_hero.b64.txt，BgImages467.ebookHero750，
// 等效 Assets 命名 ebook_hero）+ 我的书架 + 最近阅读 + 我的收藏 + 分类导航；
// 768 精选分区改名我的收藏：只显真实收藏、无收藏整区隐藏、「全部」进收藏页。
// 不含底栏（用 App 现有频道底栏）；字号锁定 dynamicTypeSize(.large) 不跟系统文字大小；
// 390 设计宽等比缩放 S750（原 S 改名防撞，Ink 与漫画 Ink 撞名改 EbookInk750，
// Size/TextStyle/HeroMetrics/各 Section 同加 750 后缀；Color(hex:) 工程已有不重复定义）。
// 数据真实：书架数=library.books、最近阅读=lastRead 倒序、我的收藏=library.favoriteBooks、
// 无评分字段不造星级（收藏显已收藏）、无通知不造铃铛（右上三点接原菜单：导入/Wi-Fi/
// 刷新/书架/收藏/继续/阅读目标/联网补全，功能不丢）；四格为阅读状态筛选，带筛选进书架。
// 旧主页 hero733/736 猫图与 720 三图零调用已清理（收藏页 720 图保留）。
// 769 首页颜色按参考图对齐（EbookHomeInk769 专属色板，EbookInk750 共用不动不连带）；
// 767 首页整体收尺寸约 82%（真机截图：标题被返回钮压、卡占小半屏、目标卡一屏装不下）：
// 只改首页专属数值，S750/EbookSize750 共用项（margin/featuredCover 等书架详情搜索在用）不动。

enum EbookScale750 {
    static let designWidth: CGFloat = 390
    /// 按当前窗口宽算（iPad 分屏/台前调度时 UIScreen 是整屏宽，会把 320 窄窗按
    /// 全屏比例放大溢出）；每次取都重算，窗口尺寸变了比例跟着变。
    /// S750 只在主线程 UI 里调用，assumeIsolated 取 Device.windowSize。
    static var factor: CGFloat {
        let w = MainActor.assumeIsolated { Device.windowSize.width }
        let width = w > 0 ? w : UIScreen.main.bounds.width
        return min(max(width / designWidth, 0.82), 1.15)
    }
}
@inline(__always) func S750(_ v: CGFloat) -> CGFloat { v * EbookScale750.factor }

/// 771 详情/搜索/收藏颜色对齐769色板：共用色值直接改等值（只被首页/详情/搜索/书架四文件用），
/// card750/ProgressBar750 随之对齐，不逐处改调用点。border/shadow/track/onAccent 沿用750。
enum EbookInk750 {
    static let bg        = Color(hex: 0xF6EDE0)
    static let card      = Color(hex: 0xFBF4E9)
    static let tile      = Color(hex: 0xF3E7D7)
    static let border    = Color(hex: 0xE2D3C1)
    static let shadow    = Color(hex: 0x5A3E28).opacity(0.10)
    static let primary   = Color(hex: 0x3B2A20)
    static let secondary = Color(hex: 0x8A7663)
    static let tertiary  = Color(hex: 0x8A7663)
    static let accent    = Color(hex: 0x9A6A45)
    static let onAccent  = Color.white
    static let track     = Color(hex: 0xE3D5C4)
}

/// 769 首页色板（参考图色值）；771 起 EbookInk750 已改等值，详情/搜索/收藏/书架同色。
/// border/track/shadow/onAccent 参考图未给，沿用750。
enum EbookHomeInk769 {
    static let bg        = Color(hex: 0xF6EDE0)
    static let card      = Color(hex: 0xFBF4E9)
    static let tile      = Color(hex: 0xF3E7D7)
    static let border    = EbookInk750.border
    static let shadow    = EbookInk750.shadow
    static let primary   = Color(hex: 0x3B2A20)
    static let secondary = Color(hex: 0x8A7663)
    static let tertiary  = Color(hex: 0x8A7663)
    static let accent    = Color(hex: 0x9A6A45)
    static let onAccent  = Color.white
    static let track     = EbookInk750.track
}

/// 777 电子书三点菜单统一底（图三正确样式）：纸纹暖米#F6EDE0+噪点，
/// 详情/书架/收藏共用；首页经 MusicSheet552 cream614 同底同噪点。
struct EbookMenuBg777: View {
    var body: some View {
        ZStack {
            EbookHomeInk769.bg
            Image(uiImage: YUEPkg621.noiseTile621).resizable(resizingMode: .tile).opacity(0.5)
        }
        .ignoresSafeArea()
    }
}

enum EbookSize750 {
    static var margin: CGFloat { S750(20) }
    static var sectionGap: CGFloat { S750(20) }
    static var headerToContent: CGFloat { S750(10) }
    static var shelfIcon: CGFloat { S750(38) }
    static var shelfRadius: CGFloat { S750(18) }
    static var recentCard: CGSize { CGSize(width: S750(260), height: S750(148)) }
    static var recentCover: CGSize { CGSize(width: S750(84), height: S750(120)) }
    static var recentRadius: CGFloat { S750(18) }
    static var recentSpacing: CGFloat { S750(12) }
    static var progressHeight: CGFloat { S750(4) }
    static var pillButton: CGSize { CGSize(width: S750(110), height: S750(32)) }
    static var featuredCover: CGSize { CGSize(width: S750(104), height: S750(156)) }
    static var featuredSpacing: CGFloat { S750(19) }
    static var coverRadius: CGFloat { S750(8) }
    static var categoryTile: CGSize { CGSize(width: S750(77), height: S750(72)) }
    static var categorySpacing: CGFloat { S750(12) }
    static var categoryIcon: CGFloat { S750(22) }
    static var tileRadius: CGFloat { S750(16) }
    static var contentBottomInset: CGFloat { S750(110) }
}

enum EbookText750 {
    static var heroTitle: Font { Font.system(size: S750(26), weight: .bold, design: .serif) }
    static var heroSub: Font { Font.system(size: S750(15), design: .serif).italic() }
    static var section: Font { Font.system(size: S750(20), weight: .bold, design: .serif) }
    static var cardTitle: Font { Font.system(size: S750(16), weight: .semibold) }
    static var bookTitle: Font { Font.system(size: S750(15), weight: .semibold) }
    static var meta: Font { Font.system(size: S750(13)) }
    static var button: Font { Font.system(size: S750(13.5), weight: .semibold) }
}

enum HeroMetrics750 {
    static let imageAspect: CGFloat = 521.0 / 390.0
    static var titleTop: CGFloat { S750(88) }
    static var bellCenterY: CGFloat { S750(82) }
    static var bellSize: CGFloat { S750(36) }
    static var bellTrailing: CGFloat { S750(9) }
    static var shelfTop: CGFloat { S750(196) }     // 和书架页数字卡同一位置
    static var shelfHeight: CGFloat { S750(72) }    // 和书架页数字卡同高
    static var imageShift: CGFloat { S750(44) }     // 头图上移量，两页一致
    static var fadeStart: CGFloat { S750(230) }     // 从这里开始渐变成底色，两页一致
    static var fadeLength: CGFloat { S750(80) }
}

/// 首页四格：书模型没有文学/小说/历史分类字段，原四格点哪格都进同一书架是假入口；
/// 改成书架真实存在的阅读状态筛选（filterIndex 与书架 shelfFilters 同序：
/// 0全部/1在读/2已读/3想读），点按带筛选进书架。
struct EbookCategory750: Identifiable, Hashable {
    let id: String
    var name: String
    var systemImage: String
    var filterIndex: Int
    static let all: [EbookCategory750] = [
        .init(id: "all", name: "全部", systemImage: "square.grid.2x2", filterIndex: 0),
        .init(id: "reading", name: "在读", systemImage: "book", filterIndex: 1),
        .init(id: "done", name: "已读", systemImage: "checkmark.circle", filterIndex: 2),
        .init(id: "want", name: "想读", systemImage: "book.closed", filterIndex: 3)
    ]
}

/// 750 首页本体（原 EbookHomeView）：数据由宿主 YUEPhoneHome 真实映射传入
struct EbookHomeView750: View {
    @EnvironmentObject var library: YUELibrary
    var recent: [YUEBook]
    /// 我的收藏：真实收藏书（无收藏整区隐藏，不拿书架书冒充）
    var favorites: [YUEBook]
    var onShelf: () -> Void = {}
    var onBell: () -> Void = {}
    var onRead: (YUEBook) -> Void = { _ in }
    var onSeeAllRecent: () -> Void = {}
    var onSeeAllFavorites: () -> Void = {}
    var onCategory: (EbookCategory750) -> Void = { _ in }
    var onToggleFavorite: (YUEBook) -> Void = { _ in }
    var onRemove: (YUEBook) -> Void = { _ in }
    var footer750: () -> AnyView = { AnyView(EmptyView()) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: EbookSize750.sectionGap) {
                EbookHeroHeader750(shelfCount: library.shelfBookCount, onShelf: onShelf, onBell: onBell)   // 示例书不计入书架数
                if !recent.isEmpty {
                    RecentSection750(books: recent, onRead: onRead, onSeeAll: onSeeAllRecent,
                                     onToggleFavorite: onToggleFavorite, onRemove: onRemove)
                }
                if !favorites.isEmpty {
                    FavoritesSection750(books: favorites, onSeeAll: onSeeAllFavorites,
                                       onToggleFavorite: onToggleFavorite, onRemove: onRemove)
                }
                CategorySection750(categories: EbookCategory750.all, onTap: onCategory)
                footer750().padding(.horizontal, EbookSize750.margin)
            }
            .padding(.bottom, EbookSize750.contentBottomInset)
            .frame(maxWidth: 640, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(EbookHomeInk769.bg.ignoresSafeArea())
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
                        EbookHomeInk769.tile
                    }
                }
                .frame(width: w, height: w * HeroMetrics750.imageAspect, alignment: .top)
                .clipped()
                .offset(y: -HeroMetrics750.imageShift)
                .overlay(alignment: .top) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: S750(208))   // 767 首页 fade 本地值（HeroMetrics750 书架/搜索共用不动）
                        LinearGradient(colors: [EbookHomeInk769.bg.opacity(0), EbookHomeInk769.bg],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: S750(64))
                        EbookHomeInk769.bg
                    }
                }
                // 标题后面一层左浓右淡的奶油光晕，文字在任何背景上都清楚（两页一致）
                .overlay(alignment: .topLeading) {
                    LinearGradient(colors: [EbookHomeInk769.bg.opacity(0.7), EbookHomeInk769.bg.opacity(0)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: S750(280), height: S750(96))
                        .blur(radius: S750(10))
                        .offset(y: S750(84))
                }

                // 标题：和书架页同一套样式（无底框，24 衬线 + 13 副标题）
                VStack(alignment: .leading, spacing: S750(4)) {
                    Text("阅读 · 让生活更有温度")
                        .font(.system(size: S750(21), weight: .bold, design: .serif))
                        .foregroundStyle(EbookHomeInk769.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("Read More, Live Better")
                        .font(.system(size: S750(12), design: .serif).italic())
                        .foregroundStyle(EbookHomeInk769.secondary)
                }
                .padding(.leading, EbookSize750.margin)
                .offset(y: S750(102))   // 767 标题下移到返回钮（安全区+6+44）下方，不再被压

                HStack {
                    Spacer()
                    BellButton750(action: onBell)
                        .padding(.trailing, HeroMetrics750.bellTrailing)
                }
                .offset(y: S750(82) - S750(17))

                ShelfCard750(count: shelfCount, action: onShelf)
                    .padding(.horizontal, EbookSize750.margin)
                    .offset(y: S750(182))   // 767 首页书架卡上移（HeroMetrics750.shelfTop 书架/搜索共用不动）
            }
            .frame(width: w, alignment: .topLeading)
        }
        .frame(height: S750(182) + S750(60))
    }
}

struct BellButton750: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            // 无通知数据，铃铛会误导成消息入口；本钮实际是更多菜单，图标改三点
            Image(systemName: "ellipsis")
                .font(.system(size: S750(16), weight: .medium))
                .foregroundStyle(EbookHomeInk769.primary)
                .frame(width: S750(34), height: S750(34))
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
                    .font(.system(size: S750(19), weight: .medium))
                    .foregroundStyle(EbookHomeInk769.onAccent)
                    .frame(width: EbookSize750.shelfIcon, height: EbookSize750.shelfIcon)
                    .background(EbookHomeInk769.accent, in: RoundedRectangle(cornerRadius: S750(12), style: .continuous))
                VStack(alignment: .leading, spacing: S750(3)) {
                    Text("我的书架").font(EbookText750.cardTitle).foregroundStyle(EbookHomeInk769.primary)
                    Text("共 \(count) 本书籍").font(.system(size: S750(12))).foregroundStyle(EbookHomeInk769.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: S750(15), weight: .semibold))
                    .foregroundStyle(EbookHomeInk769.tertiary)
            }
            .padding(.horizontal, S750(16))
            .frame(height: S750(60))   // 767 首页书架卡 72→60（shelfHeight 书架/搜索共用不动）
            .card769(radius: EbookSize750.shelfRadius)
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
        HStack(alignment: .top, spacing: S750(14)) {
            NavigationLink(value: YUEZoom.route(book, "yhome750")) {
                BookCover750(book: book, size: EbookSize750.recentCover)
                    .bookZoomSource(YUEZoom.src(book.id, "yhome750"), corner: 8)
            }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: S750(0)) {
                Text(book.title).font(EbookText750.cardTitle)
                    .foregroundStyle(EbookHomeInk769.primary).lineLimit(1)
                Text(book.author.isEmpty ? "未知作者" : book.author).font(.system(size: S750(12)))
                    .foregroundStyle(EbookHomeInk769.secondary).lineLimit(1).padding(.top, S750(3))
                Spacer(minLength: S750(0))
                Text("已读 \(Int((pct * 100).rounded()))%").font(.system(size: S750(12)))
                    .foregroundStyle(EbookHomeInk769.secondary)
                ProgressBar769(value: pct).padding(.top, S750(5))
                Button(action: onContinue) {
                    HStack(spacing: S750(4)) {
                        Text("继续阅读")
                        Image(systemName: "chevron.right").font(.system(size: S750(12), weight: .bold))
                    }
                    .font(EbookText750.button)
                    .foregroundStyle(EbookHomeInk769.onAccent)
                    .frame(width: EbookSize750.pillButton.width, height: EbookSize750.pillButton.height)
                    .background(EbookHomeInk769.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, S750(10))
            }
            .frame(height: EbookSize750.recentCover.height)
        }
        .padding(S750(14))
        .frame(width: EbookSize750.recentCard.width, height: EbookSize750.recentCard.height, alignment: .leading)
        .card769(radius: EbookSize750.recentRadius)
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

struct FavoritesSection750: View {
    var books: [YUEBook]
    var onSeeAll: () -> Void
    var onToggleFavorite: (YUEBook) -> Void
    var onRemove: (YUEBook) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: EbookSize750.headerToContent) {
            SectionHeader750(title: "我的收藏", action: onSeeAll)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: S750(14)) {   // 767 首页收藏间距（featuredSpacing 书架共用不动）
                    ForEach(books) { book in
                        NavigationLink(value: YUEZoom.route(book, "yfeat750")) {
                            FavoriteItem750(book: book)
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

struct FavoriteItem750: View {
    var book: YUEBook
    var body: some View {
        VStack(alignment: .leading, spacing: S750(0)) {
            BookCover750(book: book, size: CGSize(width: S750(84), height: S750(126)))   // 767 首页三列小封面（featuredCover 书架共用不动）
            Text(book.title).font(.system(size: S750(13.5), weight: .semibold))
                .foregroundStyle(EbookHomeInk769.primary).lineLimit(1).padding(.top, S750(8))
            Text(book.author.isEmpty ? "未知作者" : book.author).font(.system(size: S750(12)))
                .foregroundStyle(EbookHomeInk769.secondary).lineLimit(1).padding(.top, S750(2))
            if book.isFavorite {
                HStack(spacing: S750(3)) {
                    Image(systemName: "heart.fill").font(.system(size: S750(11)))
                        .foregroundStyle(EbookHomeInk769.accent)
                    Text("已收藏").font(.system(size: S750(13), weight: .semibold))
                        .foregroundStyle(EbookHomeInk769.tertiary)
                }
                .padding(.top, S750(4))
            }
        }
        .frame(width: S750(84), alignment: .leading)
    }
}

struct CategorySection750: View {
    var categories: [EbookCategory750]
    var onTap: (EbookCategory750) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: EbookSize750.headerToContent) {
            SectionHeader750(title: "阅读状态", action: nil)
            HStack(spacing: EbookSize750.categorySpacing) {
                ForEach(categories.prefix(4)) { c in
                    Button { onTap(c) } label: {
                        VStack(spacing: S750(6)) {
                            Image(systemName: c.systemImage)
                                .font(.system(size: EbookSize750.categoryIcon, weight: .regular))
                                .foregroundStyle(EbookHomeInk769.accent)
                            Text(c.name)
                                .font(.system(size: S750(12.5), weight: .medium))
                                .foregroundStyle(EbookHomeInk769.primary)
                        }
                        .frame(maxWidth: .infinity).frame(height: EbookSize750.categoryTile.height)
                        .background(EbookHomeInk769.tile,
                                    in: RoundedRectangle(cornerRadius: EbookSize750.tileRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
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
            Text(title).font(.system(size: S750(17), weight: .bold, design: .serif)).foregroundStyle(EbookHomeInk769.primary)   // 767 首页分区标题（section 共用不动）
            Spacer()
            if let action {
                Button(action: action) {
                    HStack(spacing: S750(2)) {
                        Text("全部")
                        Image(systemName: "chevron.right").font(.system(size: S750(12), weight: .semibold))
                    }
                    .font(.system(size: S750(13)))
                    .foregroundStyle(EbookHomeInk769.tertiary)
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

/// 769 首页卡片（card750 被详情/搜索共用不动，首页读 EbookHomeInk769.card）
struct CardStyle769: ViewModifier {
    var radius: CGFloat = S750(20)
    func body(content: Content) -> some View {
        content
            .background(EbookHomeInk769.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(EbookHomeInk769.border, lineWidth: 1))
            .shadow(color: EbookHomeInk769.shadow, radius: S750(12), y: S750(4))
    }
}

extension View {
    func card769(radius: CGFloat = S750(20)) -> some View { modifier(CardStyle769(radius: radius)) }
}

/// 769 首页进度条（ProgressBar750 被详情共用不动，填充改中棕 accent）
struct ProgressBar769: View {
    var value: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(EbookHomeInk769.track)
                Capsule().fill(EbookHomeInk769.accent)
                    .frame(width: geo.size.width * max(0, min(1, value)))
            }
        }
        .frame(height: EbookSize750.progressHeight)
    }
}
