import SwiftUI
import UniformTypeIdentifiers

/// iPad 侧边栏的书架分类
enum YUEShelf: String, CaseIterable, Identifiable {
    case all = "全部书籍", reading = "在读", unread = "未读", done = "已读完"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .all: "books.vertical"
        case .reading: "book"
        case .unread: "book.closed"
        case .done: "checkmark.circle"
        }
    }
}

// 页面 1：书架 —— 继续阅读卡片 + 两种布局（网格 / 列表）+ 导入 TXT
// iPhone：单栏 NavigationStack；iPad（regular 宽度）：侧边栏分类 + 右侧书架
struct YUELibraryView: View {
    @EnvironmentObject var library: YUELibrary
    @EnvironmentObject var stats: YUEReadingStats
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var shelf: YUEShelf? = .all
    @State private var grid = true
    @State private var importing = false
    @State private var query = ""
    @State private var reading: YUEBook?
    @State private var homeReading: YUEBook?   // 主页标签单独的阅读器状态，避免两个 fullScreenCover 抢同一状态
    @State private var importError: String?
    @State private var showWiFi = false
    /// 导入后自动联网补全封面与简介（与 Library.autoFetchMetadata 同一个 UserDefaults 键）
    @AppStorage("autoFetchMetadata") private var autoFetchMetadata = true
    /// iPhone 标签：0 主页 / 1 书库（主页「显示更多」切到书库）
    @State private var tab = 0
    /// 1.23.269 封面 → 详情页 zoom 转场的 Namespace（阅自己的栈根，经环境值 detailZoomNS 传下去）
    @Namespace private var zoomNS

    private var isPad: Bool { sizeClass == .regular }

    private func books(in s: YUEShelf) -> [YUEBook] {
        switch s {
        case .all: library.books
        case .reading: library.books.filter { let p = library.percent(of: $0); return p > 0 && p < 0.99 }
        case .unread: library.books.filter { library.percent(of: $0) == 0 }
        case .done: library.books.filter { library.percent(of: $0) >= 0.99 }
        }
    }

    private var shown: [YUEBook] {
        let base = books(in: isPad ? (shelf ?? .all) : .all)
        return query.isEmpty ? base
            : base.filter { YUEZhFold.contains([$0.title, $0.author], query: query) }   // 简繁/全半角/标点空格不敏感（1.23.263）
    }

    var body: some View {
        Group {
            if isPad {
                NavigationSplitView {
                    sidebar
                } detail: {
                    NavigationStack { content }
                        .environment(\.detailZoomNS, zoomNS)
                }
            } else {
                // iPhone：仿 Apple 图书 —— 「主页」+「书库」两个标签
                TabView(selection: $tab) {
                    NavigationStack { home }
                        .environment(\.detailZoomNS, zoomNS)
                        .tabItem { Label("主页", systemImage: "house.fill") }
                        .tag(0)
                    NavigationStack { content }
                        .environment(\.detailZoomNS, zoomNS)
                        .tabItem { Label("书库", systemImage: "books.vertical.fill") }
                        .tag(1)
                }
            }
        }
        .tint(.yueAccent)
    }

    // MARK: iPad 侧边栏

    private var sidebar: some View {
        List(selection: $shelf) {
            Section("书架") {
                ForEach(YUEShelf.allCases) { s in
                    Label(s.rawValue, systemImage: s.icon)
                        .badge(books(in: s).count)
                        .tag(s)
                }
            }
            Section("阅读目标") {
                Label("今日 \(stats.todayMinutes) / \(stats.dailyGoal) 分钟", systemImage: "target")
                Label("连续阅读 \(stats.streak) 天", systemImage: "flame")
                Label("今年读完 \(stats.finishedThisYear) / \(stats.yearlyGoal) 本", systemImage: "books.vertical.fill")
            }
        }
        .navigationTitle("阅")
    }

    // MARK: 书架内容（两端共用）

    private var content: some View {
            libraryChrome(ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if query.isEmpty && isPad && shelf == .all {
                        if isPad {
                            // iPad：继续阅读与阅读目标并排
                            HStack(alignment: .top, spacing: 20) {
                                if let b = library.currentlyReading { continueCard(b).frame(maxWidth: .infinity) }
                                YUEReadingGoalsCard().frame(maxWidth: .infinity)
                            }
                        }
                    }
                    HStack {
                        Text(isPad ? (shelf ?? .all).rawValue : "全部书籍").font(.system(.title3, design: .serif).weight(.bold))
                        Text("\(shown.count)").foregroundStyle(.secondary)
                        Spacer()
                        Picker("", selection: $grid) {
                            Image(systemName: "square.grid.2x2").tag(true)
                            Image(systemName: "list.bullet").tag(false)
                        }
                        .pickerStyle(.segmented).frame(width: 96)
                    }
                    if grid { gridView } else { listView }
                }
                .padding(.horizontal, isPad ? 32 : 20).padding(.top, isPad ? 0 : 8).padding(.bottom, 40)
            }
            .background { YUEBackdrop(books: library.books) })
            // 从「文件」或其他 App 拖 TXT / EPUB / PDF 到书架即可导入（iPad 分屏好用）
            .dropDestination(for: URL.self) { urls, _ in
                let ok = urls.filter { YUELibrary.isSupported($0) }
                library.importBooks(ok)
                return !ok.isEmpty
            }
            .navigationDestination(for: YUEBook.self) { YUEBookDetailView(book: $0, onRead: { reading = $0 }) }
            // 1.23.269 带转场来源的详情页（封面 zoom 放大进来、返回缩回）
            .navigationDestination(for: YUEBookRoute.self) { r in
                YUEBookDetailView(book: r.book, onRead: { reading = $0 }).readingZoomDestination(r.src)
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .epub, .pdf], allowsMultipleSelection: true) { r in
                do { library.importBooks(try r.get()) }
                catch { importError = error.localizedDescription }
            }
            .alert("导入失败", isPresented: Binding(
                get: { importError != nil || library.importError != nil },
                set: { if !$0 { importError = nil; library.importError = nil } })) {
                Button("好") { importError = nil; library.importError = nil }
            } message: { Text(importError ?? library.importError ?? "") }
            .overlay(alignment: .bottom) {
                if library.importingCount > 0 {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在导入 \(library.importingCount) 本…").font(.footnote)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: library.importingCount)
            .sheet(isPresented: $showWiFi) { YUEWiFiTransferView() }
            .fullScreenCover(item: $reading) { YUEBookReader(book: $0).environmentObject(stats) }
    }

    /// 「＋」菜单内容（导入 / Wi‑Fi 传书 / 自动补全开关），iPad 工具栏与 iPhone 顶栏共用
    @ViewBuilder private var addMenuItems: some View {
        Button { importing = true } label: { Label("从「文件」导入", systemImage: "folder") }
        Button { showWiFi = true } label: { Label("Wi‑Fi 传书", systemImage: "wifi") }
        Divider()
        Toggle(isOn: $autoFetchMetadata) { Label("导入后联网补全封面与简介", systemImage: "sparkles") }
    }

    /// 1.23.258：iPad 保持原样（分类大标题 + 系统 searchable + 工具栏 ＋）；
    /// iPhone 隐藏导航栏（不再显示「书库」二字），顶部固定一行「搜索框 + ＋」，始终可见、不随滚动隐藏。
    @ViewBuilder private func libraryChrome<V: View>(_ v: V) -> some View {
        if isPad {
            v.navigationTitle((shelf ?? .all).rawValue)
                .searchable(text: $query, prompt: "书名或作者")
                .toolbar {
                    Menu { addMenuItems } label: { Image(systemName: "plus") }
                }
        } else {
            v.toolbar(.hidden, for: .navigationBar)
                .scrollDismissesKeyboard(.immediately)
                .safeAreaInset(edge: .top, spacing: 0) { phoneSearchBar }
        }
    }

    /// iPhone 书库顶栏：44pt 高胶囊搜索框 + 44×44 圆形「＋」
    private var phoneSearchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("书名或作者", text: $query)
                    .font(.system(size: 17))
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: YUECapsuleMetrics.height)
            .background(Color(.tertiarySystemFill), in: Capsule())
            Menu { addMenuItems } label: {
                YUECircleIcon(systemName: "plus", foreground: .yueAccent)
            }
            .accessibilityLabel("添加书籍")
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 8)
        // 1.23.262：有随机封面背景时顶栏用系统磨砂，透出背景；没有封面时照旧纯色
        .background {
            if YUERandomBG.cover(library.books) != nil { Rectangle().fill(.bar).ignoresSafeArea(edges: .top) }
            else { Color(.systemBackground).ignoresSafeArea(edges: .top) }
        }
    }

    // MARK: iPhone 主页（仿 Apple 图书「主页」）

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let b = library.currentlyReading { currentHero(b) }
                YUEReadingGoalsCard()
                libraryRow
            }
            .padding(.horizontal, 20).padding(.bottom, 40)
        }
        .background { YUEBackdrop(books: library.books) }
        .navigationTitle("主页")
        .navigationDestination(for: YUEBook.self) { YUEBookDetailView(book: $0, onRead: { homeReading = $0 }) }
        .navigationDestination(for: YUEBookRoute.self) { r in
            YUEBookDetailView(book: r.book, onRead: { homeReading = $0 }).readingZoomDestination(r.src)
        }
        .fullScreenCover(item: $homeReading) { YUEBookReader(book: $0).environmentObject(stats) }
    }

    /// 全部书按最近阅读排序（读过的按最后阅读时间，未读的按加入时间）
    private var recentBooks: [YUEBook] {
        library.books.sorted { a, b in
            let ra = library.progress[a.id]?.lastRead, rb = library.progress[b.id]?.lastRead
            switch (ra, rb) {
            case let (x?, y?): return x > y
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return a.addedAt > b.addedAt
            }
        }
    }

    /// 主页「书库」：一行 3 本（三等分、不滚动），右侧「显示更多 ›」切到书库标签
    @ViewBuilder private var libraryRow: some View {
        let items = Array(recentBooks.prefix(3))
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    sectionTitle("书库")
                    Spacer()
                    Button { tab = 1 } label: {
                        HStack(spacing: 2) {
                            Text("显示更多")
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        }
                        .font(.subheadline)
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    ForEach(0..<3, id: \.self) { i in
                        if i < items.count {
                            let b = items[i]
                            NavigationLink(value: YUEZoom.route(b, "yhome")) {
                                VStack(alignment: .leading, spacing: 6) {
                                    YUECover(book: b).aspectRatio(0.69, contentMode: .fit)
                                        .bookZoomSource(YUEZoom.src(b.id, "yhome"), corner: 4)      // 1.23.269 封面 → 详情页 zoom
                                    Text(b.title).font(.footnote.weight(.medium)).lineLimit(1)
                                    Text(percentText(b)).font(.caption2).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    /// 主页区块标题：.title3 衬线粗体
    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.system(.title3, design: .serif).weight(.bold))
    }

    /// 「当前阅读」大卡：封面色渐变背景 + 大封面 + 「继续」胶囊按钮
    private func currentHero(_ b: YUEBook) -> some View {
        let pct = library.percent(of: b)
        return VStack(alignment: .leading, spacing: 14) {
            sectionTitle("当前阅读")
            HStack(alignment: .bottom, spacing: 18) {
                YUECover(book: b).frame(width: 118, height: 172)
                VStack(alignment: .leading, spacing: 6) {
                    Text(b.title).font(.system(.title3, design: .serif).weight(.semibold)).lineLimit(2)
                    Text(b.author).font(.subheadline).foregroundStyle(.secondary)
                    Text("已读 \(Int(pct * 100))% · 剩余约 \(library.minutesLeft(of: b)) 分钟")
                        .font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                    Button("继续") { homeReading = b }
                        .buttonStyle(YUECapsuleButtonStyle(fill: Color.bookAccent(b), foreground: .white))
                        .padding(.top, 6)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(colors: [Color(hex: b.coverHex).opacity(0.28), Color(.secondarySystemBackground)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(.top, 8)
    }

    private func continueCard(_ b: YUEBook) -> some View {
        return Button { reading = b } label: {
            HStack(spacing: 16) {
                YUECover(book: b).frame(width: 44, height: 64)
                VStack(alignment: .leading, spacing: 6) {
                    Text("继续阅读").font(.caption).foregroundStyle(.secondary)
                    Text(b.title).font(.headline)
                    Text(library.locationTitle(of: b))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    ProgressView(value: library.percent(of: b)).tint(Color.bookAccent(b))
                    Text("已读 \(Int(library.percent(of: b) * 100))% · 剩余约 \(library.minutesLeft(of: b)) 分钟").font(.caption2).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(16)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
    }

    private var gridView: some View {
        // 1.23.258：iPhone 固定一行 3 本（三等分），iPad 仍为自适应列
        let columns = isPad
            ? [GridItem(.adaptive(minimum: 140), spacing: 28)]
            : Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: isPad ? 30 : 20) {
            ForEach(shown) { b in
                NavigationLink(value: YUEZoom.route(b, "ygrid")) {
                    VStack(alignment: .leading, spacing: isPad ? 8 : 6) {
                        YUECover(book: b).aspectRatio(0.69, contentMode: .fit)
                            .bookZoomSource(YUEZoom.src(b.id, "ygrid"), corner: 4)      // 1.23.269 封面 → 详情页 zoom
                        Text(b.title).font(isPad ? .subheadline.weight(.medium) : .footnote.weight(.medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(percentText(b)).font(isPad ? .caption : .caption2).foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .buttonStyle(.plain)
                .hoverEffect(.lift)                       // iPad 触控板/鼠标悬停浮起
                .contextMenu { Button("删除", role: .destructive) { library.remove(b) } }
            }
        }
    }

    private var listView: some View {
        VStack(spacing: 0) {
            ForEach(shown) { b in
                NavigationLink(value: YUEZoom.route(b, "ylist")) {
                    HStack(spacing: 14) {
                        YUECover(book: b).frame(width: 44, height: 64)
                            .bookZoomSource(YUEZoom.src(b.id, "ylist"), corner: 4)      // 1.23.269 封面 → 详情页 zoom
                        VStack(alignment: .leading, spacing: 4) {
                            Text(b.title).font(.body.weight(.medium))
                            Text(metaText(b)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(percentText(b)).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .contextMenu { Button("删除", role: .destructive) { library.remove(b) } }
                Divider()
            }
        }
    }

    /// 列表副标题：作者 · 章数（PDF 为页数）· 格式
    private func metaText(_ b: YUEBook) -> String {
        let size = b.format == .pdf ? "\(b.pageCount ?? 0) 页" : "\(b.chapters.count) 章"
        let fmt = b.format == .txt ? "" : " · " + b.format.displayName
        return "\(b.author) · " + size + fmt
    }

    private func percentText(_ b: YUEBook) -> String {
        let p = library.percent(of: b)
        return p == 0 ? "未读" : (p >= 0.99 ? "已读完" : "\(Int(p * 100))%")
    }
}

/// 封面（仿 Apple 图书）：小圆角、书脊高光、上浅下深光泽、双层投影。
/// 有封面图（EPUB 内置封面 / PDF 首页）时显示图片，否则为纯色封面 + 书名作者。
struct YUECover: View {
    let book: YUEBook
    var body: some View {
        ZStack(alignment: .topLeading) {
            if let img = YUECoverArt.image(for: book) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(hex: book.coverHex))
                    .overlay(Image(uiImage: img).resizable().scaledToFill())
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(hex: book.coverHex))
            }
            // 光泽：上浅下深
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(LinearGradient(colors: [.white.opacity(0.14), .clear, .black.opacity(0.12)],
                                     startPoint: .top, endPoint: .bottom))
            // 书脊：左侧压痕高光
            HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.22), .white.opacity(0.18), .clear],
                               startPoint: .leading, endPoint: .trailing).frame(width: 10)
                Spacer()
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            if book.coverFile == nil || YUECoverArt.image(for: book) == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text(book.title).font(.system(size: 15, weight: .semibold, design: .serif))
                        .foregroundStyle(.white).lineLimit(3).minimumScaleFactor(0.6)
                    Spacer()
                    Text(book.author).font(.system(size: 10)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                .padding(.leading, 16).padding([.top, .bottom, .trailing], 10)
            }
        }
        .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
        .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
    }
}

// MARK: - 1.23.262 阅 背景：照音乐通道 1.23.95 那套（随机一张封面、磨砂模糊、每次启动换一张、静态不动画）

/// 随机挑一本有封面的电子书，整个启动期间固定这一张；没有书 / 都没封面时返回 nil，背景退回原来的系统底色
@MainActor enum YUERandomBG {
    private static var picked: URL?
    private static var unreadable: Set<URL> = []      // 读不出来的封面不再每次重试
    static func cover(_ books: [YUEBook]) -> UIImage? {
        if let picked, let b = books.first(where: { $0.coverURL == picked }), let img = YUECoverArt.image(for: b) { return img }
        let withCover = books.filter { $0.coverURL.map { !unreadable.contains($0) } ?? false }.shuffled()
        for b in withCover {
            if let img = YUECoverArt.image(for: b) { picked = b.coverURL; return img }
            if let u = b.coverURL { unreadable.insert(u) }
        }
        return nil
    }
}

struct YUEBackdrop: View {
    let books: [YUEBook]
    var body: some View {
        if let img = YUERandomBG.cover(books) {
            GeometryReader { g in
                ZStack {
                    Color(.systemBackground)
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: g.size.width, height: g.size.height).clipped()
                        .blur(radius: 50).opacity(0.9)
                    // 音乐那套是黑色压暗；阅 的文字跟随系统深浅色，所以压一层系统底色保证字看得清
                    Color(.systemBackground).opacity(0.55)
                }
                .frame(width: g.size.width, height: g.size.height).clipped()
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        } else {
            Color(.systemBackground).ignoresSafeArea()
        }
    }
}

extension Color {
    /// 仿 Apple 图书的橙色强调色
    static let yueAccent = Color(red: 0.98, green: 0.47, blue: 0.13)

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

#Preview { YUELibraryView().environmentObject(YUELibrary()).environmentObject(YUEReadingStats()) }
