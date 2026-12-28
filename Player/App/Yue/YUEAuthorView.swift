import SwiftUI

// 1.23.269 阅：详情页封面放大转场 + 作者页（用户授权的界面破例，只这两项；阅其它界面不动）
// - 转场 id「y|排|书 id」：书库网格 ygrid / 书库列表 ylist / 主页书库排 yhome / 作者页 yperson#页实例
// - 作者页仿歌手页（MusicArtistView / BookPersonView）：顶部大图（第一本有封面的书）0.5x 视差缩小淡出、名字随滚动缩小淡出、
//   顶栏小标题淡入、顶栏毛玻璃；背景沿用阅书库的 YUEBackdrop（静态，不加动态背景）；下面是同一作者的书，点封面 zoom 进详情。
// - 署名拆分用 YUEZhFold.people（去国籍标记、著/译/编等后缀），比较键 ReadingPeople.keys（简繁折叠 + 括号别名）；只读阅自己的书库

/// 带转场来源的详情页路由。相等 / 哈希只看书 id + 来源，不对整本书（含正文）做哈希
struct YUEBookRoute: Hashable {
    let book: YUEBook
    let src: String
    static func == (a: YUEBookRoute, b: YUEBookRoute) -> Bool { a.book.id == b.book.id && a.src == b.src }
    func hash(into h: inout Hasher) { h.combine(book.id); h.combine(src) }
}

/// 1.23.487 作者页路由：详情↔作者页互推递归时靠栈根（YUELibraryView iPhone/iPad 两分支各一份）注册，
/// 详情页不再每层挂 item 推送
struct YUEAuthorRoute: Hashable {
    let name: String
}

enum YUEZoom {
    static func src(_ id: UUID, _ row: String) -> String { "y|" + row + "|" + id.uuidString }
    static func route(_ b: YUEBook, _ row: String) -> YUEBookRoute { YUEBookRoute(book: b, src: src(b.id, row)) }
}

/// 作者页（name = 详情页上点的那一个人名）
struct YUEAuthorView: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let name: String
    @State private var scroll = ArtistHeaderScroll()
    @State private var shown = false
    @State private var heldBottomHide937 = false   // 937 本页是否已 acquire 藏底栏
    /// 本页实例标记：栈里同一作者的页面出现两次也不会有两个同 id 的 zoom 来源
    @State private var scope = String(UUID().uuidString.prefix(6))
    /// 937 作者归集缓存：原 body 每帧（滚动 scroll 更新）全库 collect+署名折叠重算；
    /// 签名（书 id/作者/书名/封面）不变直接用缓存，书库真变了才重算
    private final class CollectCache937 {
        var sig = 0
        var items: [YUEBook] = []
        var names: [String] = []
    }
    @State private var collectCache937 = CollectCache937()

    private func collected937() -> (items: [YUEBook], names: [String]) {
        var hasher = Hasher()
        hasher.combine(name)
        hasher.combine(library.books.count)
        for b in library.books {
            hasher.combine(b.id)
            hasher.combine(b.author)
            hasher.combine(b.title)
            hasher.combine(b.coverFile)
        }
        let sig = hasher.finalize()
        if collectCache937.sig != sig {
            let w = ReadingPeople.collect(library.books, people: { YUEZhFold.people($0.author) }, for: [name])
            collectCache937.sig = sig
            collectCache937.items = w.items
            collectCache937.names = w.names
        }
        return (collectCache937.items, collectCache937.names)
    }

    var body: some View {
        let w = collected937()
        let title = w.names.first ?? name
        let hero = w.items.first { $0.coverURL != nil } ?? w.items.first
        let isPad = sizeClass == .regular
        let heroH = min(Device.windowSize.width * 0.92, 520)   // 1.23.460 收一档
        ZStack(alignment: .top) {
            YUEBackdrop(books: library.books)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ReadingHeroImage(url: hero?.coverURL, placeholder: Color(hex: hero?.coverHex ?? 0x8E8E93))
                        .containerRelativeFrame(.horizontal)
                        .frame(height: heroH)
                        .clipped()
                        .mask(LinearGradient(stops: [.init(color: .white, location: 0.55), .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                        .modifier(ArtistParallaxHero(height: heroH))
                    VStack(spacing: 8) {
                        Text(title).font(.system(size: 29, weight: .bold, design: .serif)).lineLimit(2).minimumScaleFactor(0.6)
                            .multilineTextAlignment(.center)
                            .modifier(MusicHeaderTitle())
                            .musicStagger(shown, 0, reduceMotion)
                        Text("\(w.items.count) 本书").font(.subheadline).foregroundStyle(.secondary)
                            .musicStagger(shown, 1, reduceMotion)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16).padding(.top, -72)

                    if w.items.isEmpty {
                        Text("没有找到这位作者的其它书").font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        Group {
                            Text("书籍").font(.system(.title3, design: .serif).weight(.bold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 24).padding(.bottom, 10)
                            grid(w.items, isPad: isPad)
                        }
                        .padding(.horizontal, isPad ? 28 : 16)
                        .musicStagger(shown, 2, reduceMotion)
                    }
                    if w.names.count > 1 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("名字写法").font(.headline)
                            Text(w.names.joined(separator: "  ·  ")).font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("书库署名里这些写法都归到这一页。").font(.caption).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, isPad ? 28 : 16).padding(.top, 24)
                        .musicStagger(shown, 3, reduceMotion)
                    }
                }
                .padding(.bottom, 48)
            }
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: CGFloat.self) { g in
                (g.contentOffset.y + g.contentInsets.top).rounded()
            } action: { _, y in
                scroll.update(y, hero: heroH)
            }
            // 564 同详情页去掉顶栏整条玻璃色块：背景直接透到顶，顶栏小标题无底衬
            // （ArtistTopGlass 本体保留，音乐歌手/漫画作者页照旧）
        }
        .environment(\.colorScheme, .dark) // 1.23.447 作者页背景海军蓝，文字翻白
        .dynamicTypeSize(.large)   // 字号锁定，不跟系统文字大小
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .hideTopEdge()
        .toolbar {
            ToolbarItem(placement: .principal) { ReadingPersonTitle(scroll: scroll, name: title) }
        }
        .toolbar(.hidden, for: .tabBar)   // 937 作者页同详情藏系统底栏
        .onAppear {
            if !shown { shown = true }
            // 937 底栏闪烁修：原作者页不 acquire，详情 disappear release 后
            // 频道底栏在作者页下冒出来、返回详情又藏；本页同计数器配对，
            // 详情↔作者互推全程计数≥1 不闪
            if !heldBottomHide937 { YUEBottomHide734.shared.acquire(); heldBottomHide937 = true }
        }
        .onDisappear {
            if heldBottomHide937 { YUEBottomHide734.shared.release(); heldBottomHide937 = false }
        }
    }

    private func grid(_ books: [YUEBook], isPad: Bool) -> some View {
        // 同书库网格：iPhone 一行 3 本，iPad 自适应列
        let columns = isPad
            ? [GridItem(.adaptive(minimum: 124), spacing: 24)]
            : Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)
        let row = "yperson#" + scope
        return LazyVGrid(columns: columns, alignment: .leading, spacing: isPad ? 26 : 16) {
            ForEach(Array(books.enumerated()), id: \.element.id) { i, b in
                NavigationLink(value: YUEZoom.route(b, row)) {
                    VStack(alignment: .leading, spacing: isPad ? 8 : 6) {
                        YUECover(book: b).aspectRatio(0.69, contentMode: .fit)
                            .bookZoomSource(YUEZoom.src(b.id, row), corner: 8)
                        Text(b.title).font(isPad ? .subheadline.weight(.medium) : .footnote.weight(.medium))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(percentText(b)).font(isPad ? .caption : .caption2).foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .buttonStyle(.plain)
                .musicRowIn(shown, i, reduceMotion)
            }
        }
    }

    private func percentText(_ b: YUEBook) -> String {
        let p = library.percent(of: b)
        return p == 0 ? "未读" : (p >= 0.99 ? "已读完" : "\(Int(p * 100))%")
    }
}
