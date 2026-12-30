import SwiftUI

// 1.23.269 阅：详情页封面放大转场 + 作者页（用户授权的界面破例，只这两项；阅其它界面不动）
// - 转场 id「y|排|书 id」：书库网格 ygrid / 书库列表 ylist / 主页书库排 yhome / 作者页 yperson#页实例
// - 作者页仿歌手页（MusicArtistView / BookPersonView）：顶部大图（第一本有封面的书）0.5x 视差缩小淡出、名字随滚动缩小淡出、
//   顶栏小标题淡入；978 背景改现行暖纸 #F6EDE0（YUEBackdrop）、内容封顶640居中、字号边距统一手机档、顶栏套 StudyChrome；下面是同一作者的书，点封面 zoom 进详情。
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
    @Environment(\.dismiss) private var dismiss978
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
        // 983 前景随背景分流：iPad 暖纸深字（978），手机海军蓝白字（原样）
        let ink978: Color = Device.isPad ? EbookInk750.primary : .white
        let ink978s: Color = Device.isPad ? EbookInk750.secondary : Color.white.opacity(0.62)
        let heroH = min(Device.windowSize.width * 0.92, 520)   // 1.23.460 收一档
        ZStack(alignment: .top) {
            YUEBackdrop(books: library.books)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ReadingHeroImage(url: hero?.coverURL, placeholder: Color(hex: hero?.coverHex ?? 0x8E8E93))
                        .frame(maxWidth: .infinity)   // 978 随640封顶列宽（原 containerRelativeFrame 整屏宽），手机同宽不变
                        .frame(height: heroH)
                        .clipped()
                        .mask(LinearGradient(stops: [.init(color: .white, location: 0.55), .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                        .modifier(ArtistParallaxHero(height: heroH))
                    VStack(spacing: 8) {
                        Text(title).font(.system(size: 29, weight: .bold, design: .serif)).foregroundStyle(ink978).lineLimit(2).minimumScaleFactor(0.6)
                            .multilineTextAlignment(.center)
                            .modifier(MusicHeaderTitle())
                            .musicStagger(shown, 0, reduceMotion)
                        Text("\(w.items.count) 本书").font(.subheadline).foregroundStyle(ink978s)
                            .musicStagger(shown, 1, reduceMotion)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16).padding(.top, -72)

                    if w.items.isEmpty {
                        Text("没有找到这位作者的其它书").font(.footnote).foregroundStyle(ink978s)
                            .frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        Group {
                            Text("书籍").font(.system(.title3, design: .serif).weight(.bold)).foregroundStyle(ink978)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 24).padding(.bottom, 10)
                            grid(w.items, isPad: isPad)
                        }
                        .padding(.horizontal, 16)   // 978 边距统一手机档16（原 iPad 28）
                        .musicStagger(shown, 2, reduceMotion)
                    }
                    if w.names.count > 1 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("名字写法").font(.headline).foregroundStyle(ink978)
                            Text(w.names.joined(separator: "  ·  ")).font(.subheadline).foregroundStyle(ink978s)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("书库署名里这些写法都归到这一页。").font(.caption).foregroundStyle(ink978s)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.top, 24)   // 978 边距统一手机档16
                        .musicStagger(shown, 3, reduceMotion)
                    }
                }
                .padding(.bottom, 48)
                .frame(maxWidth: 640)   // 978 内容封顶640居中（手机屏宽<640不变）
                .frame(maxWidth: .infinity)
            }
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: CGFloat.self) { g in
                (g.contentOffset.y + g.contentInsets.top).rounded()
            } action: { _, y in
                scroll.update(y, hero: heroH)
            }
        }
        // 978 顶栏套 StudyChrome（StudyTopBar 玻璃返回44+居中小标题随滚动淡入，
        // 同详情页口径）；不用 studyChrome() 整修饰，避免其 contentMargins 底110
        // 给藏底栏的作者页添死留白。系统导航栏隐藏、右滑返回同详情页。
        .overlay(alignment: .top) {
            if Device.isPad {
                StudyTopBar(onBack: { dismiss978() }, showsMenu: false,
                            center: { ReadingPersonTitle(scroll: scroll, name: title, color: EbookInk750.primary) },
                            menu: { EmptyView() })
            } else {
                // 983 手机海军蓝原样：白字玻璃返回钮+白小标题（StudyChrome 深字钮在深底看不清）
                ZStack {
                    HStack {
                        Button { dismiss978() } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: StudyMetrics.buttonSize, height: StudyMetrics.buttonSize)
                                .contentShape(Circle()).glass(in: Circle(), interactive: true)
                        }
                        .buttonStyle(.plain).accessibilityLabel("返回")
                        Spacer()
                    }
                    ReadingPersonTitle(scroll: scroll, name: title, color: .white)
                }
                .frame(height: StudyMetrics.buttonSize)
                .padding(.horizontal, StudyMetrics.sideMargin)
                .padding(.top, StudyMetrics.topBarTop)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(Device.isPad ? .light : .dark)   // 978 iPad 暖纸浅底深字；983 手机海军蓝恢复 dark 白字
        .dynamicTypeSize(.large)   // 字号锁定，不跟系统文字大小
        .toolbar(.hidden, for: .tabBar)   // 937 作者页同详情藏系统底栏
        .hidesPadBar979()   // 979 iPad 胶囊同藏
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
        // 同书库网格：iPhone 一行 3 本，iPad 自适应列（640列内约4列，封面同手机档大小）
        // 978 列间距/行距/字号统一手机档（原 iPad 24/26/subheadline/caption 放大退役，字号锁定）
        let columns = isPad
            ? [GridItem(.adaptive(minimum: 124), spacing: 12)]
            : Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)
        let row = "yperson#" + scope
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
            ForEach(Array(books.enumerated()), id: \.element.id) { i, b in
                NavigationLink(value: YUEZoom.route(b, row)) {
                    VStack(alignment: .leading, spacing: 6) {
                        YUECover(book: b).aspectRatio(0.69, contentMode: .fit)
                            .bookZoomSource(YUEZoom.src(b.id, row), corner: 8)
                        Text(b.title).font(.footnote.weight(.medium)).foregroundStyle(Device.isPad ? EbookInk750.primary : .white)   // 983 手机海军蓝白字
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(percentText(b)).font(.caption2).foregroundStyle(Device.isPad ? EbookInk750.secondary : Color.white.opacity(0.55))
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
