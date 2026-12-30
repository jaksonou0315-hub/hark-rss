import SwiftUI
import UniformTypeIdentifiers

// 页面 1：电子书现行设计（750 主页/753 书架/751 详情），iPhone/iPad 同一套，iPad 内容封顶居中
struct YUELibraryView: View {
    /// 613 电子书首页左上返回（频道层注入回媒体库）
    var onExit613: () -> Void = {}
    @EnvironmentObject var library: YUELibrary
    @EnvironmentObject var stats: YUEReadingStats
    @State private var grid = true
    @State private var query = ""
    @State private var homeReading: YUEBook?   // 主页标签单独的阅读器状态，避免两个 fullScreenCover 抢同一状态
    @State private var phonePath613 = NavigationPath()   // 613 首页三点弹窗推页（书架管理/收藏/继续阅读）
    /// 1.23.269 封面 → 详情页 zoom 转场的 Namespace（阅自己的栈根，经环境值 detailZoomNS 传下去）
    @Namespace private var zoomNS

    // 977 iPad 同步现行设计：不再走旧 NavigationSplitView 侧栏书架，
    // iPad/iPhone 同走 YUEPhoneHome750 主页+StudyChrome+753 书架+751 详情；
    // 各页内容封顶 640 居中（书架/搜索宽容器自适应列数），不拉满不变形。
    var body: some View {
        phoneStack
        .tint(.yueAccent)
        .dynamicTypeSize(.large)   // 字号锁定，不跟系统文字大小
    }

    // MARK: 现行设计栈（主页；书架页从主页推入，iPad 同步）

    private var phoneStack: some View {
        NavigationStack(path: $phonePath613) {
            YUEPhoneHome(onRead: { homeReading = $0 },
                         onExit613: onExit613,
                         onOpenRoute613: { phonePath613.append($0) })
                // 790 阅读频道胶囊只在电子书主页显示，推入子页藏
                .onAppear { ReadingRoot790.shared.ebookAtRoot = true }
                .onDisappear { ReadingRoot790.shared.ebookAtRoot = false }
                .navigationDestination(for: YUEBook.self) { EbookDetailView751(book: $0, onRead: { homeReading = $0 }) }
                .navigationDestination(for: YUEBookRoute.self) { r in
                    EbookDetailView751(book: r.book, onRead: { homeReading = $0 }).readingZoomDestination(r.src)
                }
                // 1.23.487 栈根单份注册作者页（详情↔作者互推递归靠这份）
                .navigationDestination(for: YUEAuthorRoute.self) { YUEAuthorView(name: $0.name) }
                .navigationDestination(for: YUEShelfRoute.self) { route in
                    if route == .continueReading {
                        YUEContinue612(onRead: { homeReading = $0 })
                    } else {
                        EbookShelfView753(grid: $grid, query: $query, mode: route)
                    }
                }
        }
        .environment(\.detailZoomNS, zoomNS)
        .fullScreenCover(item: $homeReading) { YUEBookReader(book: $0).environmentObject(stats).dynamicTypeSize(.large) }
    }

}

/// 封面（621 包 .cv）：纯图、圆角左 4 右 8、顶部内高光 inset 0 1px 0 白 .4、
/// 影 0 8 16 rgba(60,40,20,.22) 由组件统一一层；无光泽渐变、无左侧书脊压痕、无双重黑影。
/// 有封面图（EPUB 内置封面 / PDF 首页）时显示图片，裁切 object-position center bottom
/// （非 2:3 封面保底部）；无封面（或读不出来）为 160° 渐变 #B58A55→#98613B
/// + 居中衬线 17 #FFF8EE 书名。
/// 1.23.274：body 里只查缓存，不再同步解码；没缓存时 .task 后台读（YUECoverArt.loadImage），读到后显示。
struct YUECover: View {
    let book: YUEBook
    @State private var loaded: UIImage?
    @State private var loadedKey: String?
    @State private var failedKey: String?

    private var key: String? { book.coverURL?.path }

    private var shownImage: UIImage? {
        if let c = YUECoverArt.cachedImage(for: book) { return c }
        if let k = key, loadedKey == k { return loaded }
        return nil
    }

    /// 没有封面文件，或封面文件读不出来时，显示渐变占位 + 书名
    private var showsText: Bool {
        guard let k = key else { return true }
        return failedKey == k
    }

    /// 包 .cv 圆角：左 4 右 8
    private var coverShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4,
                               bottomTrailingRadius: 8, topTrailingRadius: 8, style: .continuous)
    }

    var body: some View {
        base
            .overlay(alignment: .top) {   // 包 .cv inset 0 1px 0 rgba(255,255,255,.4)
                Rectangle().fill(Color.white.opacity(0.4)).frame(height: 1)
            }
            .clipShape(coverShape)
            // 包 .cv 影 0 8 16 rgba(60,40,20,.22)：组件统一一层（CSS blur 16 → SwiftUI radius 8）
            .shadow(color: Color(red: 60/255, green: 40/255, blue: 20/255).opacity(0.22),
                    radius: 8, x: 0, y: 8)
            .task(id: key) { await load() }
    }

    @ViewBuilder private var base: some View {
        if let img = shownImage {
            // 纯图；object-position center bottom：底对齐 scaledToFill，非 2:3 保底部
            coverShape.fill(Color(hex: book.coverHex))
                .overlay(alignment: .bottom) { Image(uiImage: img).resizable().scaledToFill() }
        } else if showsText {
            // 无封面占位：160° 渐变 #B58A55→#98613B + 居中衬线 17 #FFF8EE 书名
            coverShape.fill(LinearGradient(colors: [YUEPkg621.light, YUEPkg621.amber],
                                           startPoint: UnitPoint(x: 0.33, y: 0.03),
                                           endPoint: UnitPoint(x: 0.67, y: 0.97)))
                .overlay {
                    Text(book.title).font(YUEPkg621.serif(17))
                        .foregroundStyle(Color(red: 255/255, green: 248/255, blue: 238/255))   // #FFF8EE
                        .multilineTextAlignment(.center)
                        .lineLimit(4).minimumScaleFactor(0.5)   // 小封面（40pt 列表）自动缩字，大封面保持 17
                        .padding(8)
                }
        } else {
            // 有封面文件但还没读到：先 coverHex 纯色垫底，读到换图、读不出换占位，不闪书名
            coverShape.fill(Color(hex: book.coverHex))
        }
    }

    private func load() async {
        guard let k = key, YUECoverArt.cachedImage(for: book) == nil else { return }
        let img = await YUECoverArt.loadImage(for: book)
        guard !Task.isCancelled else { return }
        if let img {
            loaded = img
            loadedKey = k
            failedKey = nil
        } else {
            failedKey = k
        }
    }
}

// MARK: - 阅 背景：978 作者页同步现行暖纸（原 1.23.447 中性深海军蓝退役）

/// 作者页背景：978 iPad 暖纸 #F6EDE0 同电子书主页/详情；
/// 983 手机恢复原 447 中性深海军蓝渐变（978 本意只同步 iPad，
/// 手机背景被连带改掉恢复原样；books 参数保留兼容，不读封面）
struct YUEBackdrop: View {
    let books: [YUEBook]
    var body: some View {
        if Device.isPad {
            Color(hex: 0xF6EDE0).ignoresSafeArea()
        } else {
            NeutralNavy447.gradient.ignoresSafeArea()
        }
    }
}

extension Color {
    /// 仿 Apple 图书的橙色强调色
    static let yueAccent = Color(red: 0.732, green: 0.351, blue: 0.097)   // 810 橙加深，白字2.71→4.6（Wi-Fi复制钮）

    /// 跟随书籍封面的强调色：取封面色，太暗/太浅时调整亮度，保证按钮和文字看得清；
    /// 夜间主题提亮，日间主题压暗到能当文字色用。
    /// 有封面图的书取图片平均色，失败退回 coverHex。
    static func bookAccent(_ book: YUEBook, dark: Bool = false) -> Color {
        let ui = YUECoverArt.averageColor(for: book) ?? UIColor(Color(hex: book.coverHex))
        var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
        let s2 = max(sat, 0.35)                         // 灰色封面也给一点颜色
        let b2 = dark ? max(b, 0.80) : min(max(b, 0.35), 0.62)
        return Color(hue: h, saturation: s2, brightness: b2)
    }
}

#if DEBUG
#Preview { YUELibraryView().environmentObject(YUELibrary()).environmentObject(YUEReadingStats()) }
#endif
