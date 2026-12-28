import SwiftUI
import UniformTypeIdentifiers

/// iPad 侧边栏的书架分类
enum YUEShelf: String, CaseIterable, Identifiable {
    case all = "全部书籍", reading = "在读", unread = "未读", done = "已读完"
    case favorites = "我的收藏"   // 937 iPad 侧栏补收藏入口（原 iPad 无处进收藏）
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .all: "books.vertical"
        case .reading: "book"
        case .unread: "book.closed"
        case .done: "checkmark.circle"
        case .favorites: "heart"
        }
    }
}

// 页面 1：书架 —— 继续阅读卡片 + 两种布局（网格 / 列表）+ 导入 TXT
// iPhone：单栏 NavigationStack；iPad（regular 宽度）：侧边栏分类 + 右侧书架
struct YUELibraryView: View {
    /// 613 电子书首页左上返回（频道层注入回媒体库）；iPad 侧边栏不用
    var onExit613: () -> Void = {}
    @EnvironmentObject var library: YUELibrary
    @EnvironmentObject var stats: YUEReadingStats
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var shelf: YUEShelf? = .all
    @State private var grid = true
    @State private var importing = false
    @State private var query = ""
    @State private var reading: YUEBook?
    @State private var homeReading: YUEBook?   // 主页标签单独的阅读器状态，避免两个 fullScreenCover 抢同一状态
    @State private var phonePath613 = NavigationPath()   // 613 首页三点弹窗推页（书架管理/收藏/继续阅读）
    @State private var importError: String?
    @State private var importNotice933: String? = nil   // 933 成功/跳过重复也要提示
    @State private var pendingRemove: YUEBook?   // 长按删除先二次确认，同首页/书架口径
    @State private var showWiFi = false
    /// 导入后自动联网补全封面与简介（与 Library.autoFetchMetadata 同一个 UserDefaults 键）
    @AppStorage("autoFetchMetadata") private var autoFetchMetadata = true
    /// 1.23.269 封面 → 详情页 zoom 转场的 Namespace（阅自己的栈根，经环境值 detailZoomNS 传下去）
    @Namespace private var zoomNS

    private var isPad: Bool { sizeClass == .regular }

    private func books(in s: YUEShelf) -> [YUEBook] {
        switch s {
        case .all: library.books
        case .reading: library.books.filter { let p = library.percent(of: $0); return p > 0 && p < 0.99 }
        case .unread: library.books.filter { library.percent(of: $0) == 0 }
        case .done: library.books.filter { library.percent(of: $0) >= 0.99 }
        case .favorites: library.favoriteBooks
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
                    NavigationStack {
                        content
                            // 790 iPad 同口径：胶囊只在书架根页显示，推入详情藏
                            .onAppear { ReadingRoot790.shared.ebookAtRoot = true }
                            .onDisappear { ReadingRoot790.shared.ebookAtRoot = false }
                    }
                    .environment(\.detailZoomNS, zoomNS)
                }
                .navigationSplitViewColumnWidth(min: 240, ideal: 260, max: 300)   // 927 iPad 侧栏定宽260（原默认占近四成、标题被挤）
                .environment(\.colorScheme, .light)   // 1.23.444 奶油底配浅色（详情页自带深色覆盖）
            } else {
                // 1.23.274 iPhone：去掉底部「主页 / 书库」标签，只有主页；主页「书库」排的「显示更多 ›」推入书架页（可返回 / 侧滑返回）
                phoneStack
            }
        }
        .tint(.yueAccent)
        .dynamicTypeSize(.large)   // 字号锁定（含 iPad 书架/侧边栏），不跟系统文字大小
    }

    // MARK: iPad 侧边栏

    private var sidebar: some View {
        List(selection: $shelf) {
            Section("书架") {
                ForEach(YUEShelf.allCases) { s in
                    Label(s.rawValue, systemImage: s.icon)
                        .badge(books(in: s).filter { !library.isSample($0) }.count)   // 示例书不计入
                        .tag(s)
                }
            }
            Section("阅读目标") {
                Label("今日 \(stats.todayMinutes) / \(stats.dailyGoal) 分钟", systemImage: "target")
                Label("连续阅读 \(stats.streak) 天", systemImage: "flame")
                Label("今年读完 \(stats.finishedThisYear) / \(stats.yearlyGoal) 本", systemImage: "books.vertical.fill")
            }
        }
        .navigationTitle("阅读")   // 927 标题写全（原单字「阅」在 iPad 侧栏显截断感）
        .scrollContentBackground(.hidden)
        .background { EbookCreamBackground() }   // 1.23.444 iPad 侧边栏同主页奶油暖底
    }

    // MARK: 书架内容（两端共用）

    private var content: some View {
            libraryChrome(ScrollView {
                VStack(alignment: .leading, spacing: 23) {
                    if query.isEmpty && isPad && shelf == .all {
                        if isPad {
                            // iPad：继续阅读与阅读目标并排
                            HStack(alignment: .top, spacing: 16) {
                                if let b = library.currentlyReading { continueCard(b).frame(maxWidth: .infinity) }
                                // 927 无继续阅读时目标卡不拉满详情栏，封顶560靠左
                                YUEReadingGoalsCard().frame(maxWidth: library.currentlyReading == nil ? 560 : .infinity, alignment: .leading)
                            }
                        }
                    }
                    HStack {
                        Text(isPad ? (shelf ?? .all).rawValue : "全部书籍").font(.system(.headline, design: .serif).weight(.bold))
                        // 937 计数与侧栏徽标同口径不含示例书，示例书另标注（原标题含示例、徽标不含对不上）
                        Text(countText937).foregroundStyle(.secondary)
                        Spacer()
                        Picker("", selection: $grid) {
                            Image(systemName: "square.grid.2x2").tag(true)
                            Image(systemName: "list.bullet").tag(false)
                        }
                        .pickerStyle(.segmented).frame(width: 86)
                    }
                    // 937 iPad 空状态：原 shown 为空只剩标题+空白（空库/无收藏/搜不到都无提示无入口）
                    if shown.isEmpty { padEmpty937 }
                    else if grid { gridView } else { listView }
                }
                .padding(.horizontal, isPad ? 28 : 16).padding(.top, isPad ? 0 : 8).padding(.bottom, 32)
            }
            .background { EbookCreamBackground() })   // 1.23.444 iPad 书架同主页奶油暖底（原随机封面模糊底）
            // 从「文件」或其他 App 拖 TXT / EPUB / PDF 到书架即可导入（iPad 分屏好用）
            .dropDestination(for: URL.self) { urls, _ in
                let ok = urls.filter { YUELibrary.isSupported($0) }
                if ok.isEmpty, !urls.isEmpty { importError = "不支持的格式（仅 txt / epub / pdf）" }
                library.importBooks(ok)
                return !ok.isEmpty
            }
            .navigationDestination(for: YUEBook.self) { EbookDetailView751(book: $0, onRead: { reading = $0 }) }
            // 1.23.269 带转场来源的详情页（封面 zoom 放大进来、返回缩回）
            .navigationDestination(for: YUEBookRoute.self) { r in
                EbookDetailView751(book: r.book, onRead: { reading = $0 }).readingZoomDestination(r.src)
            }
            // 1.23.487 iPad 栈根单份注册作者页（详情↔作者互推递归靠这份）
            .navigationDestination(for: YUEAuthorRoute.self) { YUEAuthorView(name: $0.name) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .epub, .pdf], allowsMultipleSelection: true) { r in
                do { library.importBooks(try r.get()) }
                catch {
                    // 933 用户取消不是失败，不误报
                    if !isReadingImportCancel881(error) { importError = error.localizedDescription }
                }
            }
            .onChange(of: library.importSeq933) { _, _ in
                if let m = library.lastImportMessage, m.contains("导入成功") || m.contains("跳过重复") {
                    importNotice933 = m
                library.importError = nil   // 结果文案已含失败项，不再叠第二个弹窗
                }
            }
            .alert("导入结果", isPresented: Binding(
                get: { importNotice933 != nil },
                set: { if !$0 { importNotice933 = nil } })) {
                Button("好") { importNotice933 = nil }
            } message: { Text(importNotice933 ?? "") }
            .alert("导入失败", isPresented: Binding(
                get: { importError != nil || library.importError != nil },
                set: { if !$0 { importError = nil; library.importError = nil } })) {
                Button("好") { importError = nil; library.importError = nil }
            } message: { Text(importError ?? library.importError ?? "") }
            .alert("从阅读库移除《\(pendingRemove?.title ?? "")》？", isPresented: Binding(
                get: { pendingRemove != nil },
                set: { if !$0 { pendingRemove = nil } })) {
                Button("取消", role: .cancel) { pendingRemove = nil }
                Button("移除", role: .destructive) {
                    if let b = pendingRemove { library.remove(b) }
                    pendingRemove = nil
                }
            } message: { Text("只从阅读库移除，不删源文件。") }
            .overlay(alignment: .bottom) {
                if library.importingCount > 0 {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在导入 \(library.importingCount) 本…").font(.footnote)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .glass(in: Capsule())
                    .allowsHitTesting(false)   // 937 导入进度胶囊纯提示，不挡下方书格点按
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: library.importingCount)
            .sheet(isPresented: $showWiFi) { YUEWiFiTransferView().dynamicTypeSize(.large).sheetSize623(.fixed) } // 608 无档位短列表补三分之一可上拉
            .fullScreenCover(item: $reading) { YUEBookReader(book: $0).environmentObject(stats).dynamicTypeSize(.large) }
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
                .searchable(text: $query, placement: Device.isPad ? .navigationBarDrawer(displayMode: .always) : .automatic, prompt: "书名或作者")
                .tint(.textSelection833)   // 833 搜索框选区深蓝可见
                .tapBlankDismissKeyboard801()   // 801 点空白收键盘
                .toolbar {
                    // 791 iPad ＋钮与手机同规格玻璃圆钮44（原系统小 plus 图标）
                    Menu { addMenuItems } label: { GlassCircleLabel(systemName: "plus") }
                        .accessibilityLabel("添加书籍")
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
                TextField("书名或作者", text: $query).tint(.textSelection833)
                    .font(.system(size: 15))
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除").hit44(10)   // 663 搜索清除图标扩命中区
                }
            }
            .padding(.horizontal, 14)
            .frame(height: YUECapsuleMetrics.height)
            .background(Color(.tertiarySystemFill), in: Capsule())
            Menu { addMenuItems } label: {
                GlassCircleLabel(systemName: "plus")   // 789 玻璃圆钮44
            }
            .accessibilityLabel("添加书籍")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
        // 564 同详情页去掉顶栏整条玻璃色块：背景直接透到顶，搜索胶囊/＋钮靠自身玻璃
    }

    // MARK: iPhone（1.23.274 液态玻璃 2.0：只有主页；书架页从主页推入）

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
                // 1.23.487 iPhone 栈根单份注册作者页（详情↔作者互推递归靠这份）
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

    private var countText937: String {
        let own = shown.filter { !library.isSample($0) }.count
        let sample = shown.count - own
        return sample > 0 ? "\(own) · 示例 \(sample)" : "\(own)"
    }

    /// 937 iPad 书架空状态（空库给导入入口，无收藏/分类空/搜不到明说）
    private var padEmpty937: some View {
        VStack(spacing: 12) {
            Image(systemName: shelf == .favorites ? "heart" : "books.vertical")
                .font(.system(size: 40)).foregroundStyle(Color.yueAccent)
            Text(padEmptyTitle937).font(.system(size: 17, weight: .semibold, design: .serif))
            Text(padEmptyHint937).font(.system(size: 13)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if library.books.isEmpty || library.shelfBookCount == 0 {
                HStack(spacing: 10) {
                    Button { importing = true } label: {
                        Label("从「文件」导入", systemImage: "folder")
                            .font(.system(size: 13, weight: .medium))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                    }
                    .glass(in: Capsule(), interactive: true).hit44(4)
                    Button { showWiFi = true } label: {
                        Label("Wi‑Fi 传书", systemImage: "wifi")
                            .font(.system(size: 13, weight: .medium))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                    }
                    .glass(in: Capsule(), interactive: true).hit44(4)
                }
            }
        }
        .padding(28)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
    }
    private var padEmptyTitle937: String {
        if !query.isEmpty { return "没有找到「\(query)」" }
        if library.books.isEmpty { return "还没有电子书" }
        if shelf == .favorites { return "还没有收藏" }
        if library.shelfBookCount == 0 { return "还没有自己的书" }
        return "这个分类下还没有书"
    }
    private var padEmptyHint937: String {
        if !query.isEmpty { return "换个书名或作者试试，只搜电子书。" }
        if library.books.isEmpty { return "从「文件」导入，或用 Wi‑Fi 传书。支持 EPUB、PDF 和 TXT。" }
        if shelf == .favorites { return "在书架长按一本书点「收藏」，或进书籍详情点星，这里就会出现。" }
        if library.shelfBookCount == 0 { return "书架里只有示例书（在「全部书籍」里可读），导入你自己的书后会显示在这里。" }
        return "换个分类看看，或点右上角「＋」导入新书。"
    }

    private func continueCard(_ b: YUEBook) -> some View {
        return Button { reading = b } label: {
            HStack(spacing: 16) {
                YUECover(book: b).frame(width: 40, height: 58)
                VStack(alignment: .leading, spacing: 6) {
                    Text("继续阅读").font(.caption).foregroundStyle(.secondary)
                    Text(b.title).font(.subheadline.weight(.semibold))
                    Text(library.locationTitle(of: b))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    YUEHairline(value: library.percent(of: b), tint: .yueAccent)      // 1.23.274 进度条改细线
                    Text("已读 \(Int(library.percent(of: b) * 100))% · 剩余约 \(library.minutesLeft(of: b)) 分钟").font(.caption2).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(13)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
    }

    private var gridView: some View {
        // 927 iPad 按详情栏实宽算列数（封面目标140、封顶150、间距24）：
        // 原 adaptive 在书少时把列撑宽，2 本书封面巨大只剩2列；改定列数 flexible，
        // 列宽=(宽-间距)/列数 落在124…150，书多书少封面同尺寸。
        // iPhone 固定一行 3 本不变。
        if isPad {
            return AnyView(GeometryReader { geo927 in
                let cols927 = max(3, Int((geo927.size.width + 24) / 164))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .top), count: cols927),
                          alignment: .leading, spacing: 25) {
                    gridCells927
                }
            }
            .frame(height: gridHeight927))
        }
        return AnyView(LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3),
                                 alignment: .leading, spacing: 16) {
            gridCells927
        })
    }

    /// 927 iPad 网格行高估算给 GeometryReader 定高（封面宽≤150高≤218+标题两行约44+行距25）
    private var gridHeight927: CGFloat {
        // 详情栏宽≈窗宽-侧栏260-横边距56，与 gridView 同公式算列数/列宽
        let w = max(320, Device.windowSize.width - 316)
        let cols = max(3, Int((w + 24) / 164))
        let colW = (w - CGFloat(cols - 1) * 24) / CGFloat(cols)
        let rows = max(1, (shown.count + cols - 1) / cols)
        return CGFloat(rows) * (colW / 0.69 + 52) + CGFloat(rows - 1) * 25
    }

    @ViewBuilder private var gridCells927: some View {
            ForEach(shown) { b in
                NavigationLink(value: YUEZoom.route(b, "ygrid")) {
                    VStack(alignment: .leading, spacing: isPad ? 8 : 6) {
                        YUECover(book: b).aspectRatio(0.69, contentMode: .fit)
                            .bookZoomSource(YUEZoom.src(b.id, "ygrid"), corner: 8)      // 1.23.269 封面 → 详情页 zoom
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
                .contextMenu {
                    // 937 iPad 长按补收藏（原只有删除，收藏只能进详情点星）
                    Button { library.toggleFavorite(b) } label: {
                        Label(b.isFavorite ? "取消收藏" : "收藏",
                              systemImage: b.isFavorite ? "heart.slash" : "heart")
                    }
                    Button("删除", role: .destructive) { pendingRemove = b }
                }
            }
    }

    private var listView: some View {
        VStack(spacing: 0) {
            ForEach(shown) { b in
                NavigationLink(value: YUEZoom.route(b, "ylist")) {
                    HStack(spacing: 14) {
                        YUECover(book: b).frame(width: 40, height: 58)
                            .bookZoomSource(YUEZoom.src(b.id, "ylist"), corner: 8)      // 1.23.269 封面 → 详情页 zoom
                        VStack(alignment: .leading, spacing: 4) {
                            Text(b.title).font(.subheadline.weight(.medium))
                            Text(metaText(b)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(percentText(b)).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    // 937 iPad 长按补收藏（原只有删除，收藏只能进详情点星）
                    Button { library.toggleFavorite(b) } label: {
                        Label(b.isFavorite ? "取消收藏" : "收藏",
                              systemImage: b.isFavorite ? "heart.slash" : "heart")
                    }
                    Button("删除", role: .destructive) { pendingRemove = b }
                }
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

// MARK: - 阅 背景：1.23.447 随机封面模糊底全清，作者页等背景统一中性深海军蓝（奶油底页面不动，封面本体保留）

/// 旧版随机封面挑选（1.23.447 起背景不再使用，保留 API 兼容；调用它仍会同步解码，新代码不要用）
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

/// 作者页背景：1.23.447 统一中性深海军蓝渐变（books 参数保留兼容，不再读随机封面）
struct YUEBackdrop: View {
    let books: [YUEBook]
    var body: some View {
        NeutralNavyBackdrop()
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

#Preview { YUELibraryView().environmentObject(YUELibrary()).environmentObject(YUEReadingStats()) }
