import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// 墨与纸 · 漫画导入阅读
// 米白纸感 + 墨黑 + 朱红。导入你自己的漫画：ZIP / CBZ、RAR / CBR、EPUB、PDF、图片文件夹，
// 来源支持「文件」App、分享/用本 App 打开、拖放（iPad）、共享文件夹自动导入、WebDAV。
// iOS 18+。同一 target 里还有：Importer.swift（书库与解析）、WebDAV.swift、ReaderPro.swift（画质增强 / 智能裁边 / 本机上色 / 翻译）。
// 需要的 Swift Package 和 Info.plist 配置写在 Importer.swift 开头。

// MARK: - 主题

enum Ink {
    static let paper   = Color(red: 0.961, green: 0.941, blue: 0.910)   // #F5F0E8
    static let surface = Color(red: 1.000, green: 0.992, blue: 0.976)   // #FFFDF9
    static let ink     = Color(red: 0.106, green: 0.102, blue: 0.090)   // #1B1A17
    static let muted   = Color(red: 0.420, green: 0.392, blue: 0.357)   // #6B645B
    static let line    = Color(red: 0.894, green: 0.863, blue: 0.812)   // #E4DCCF
    static let seal    = Color(red: 0.761, green: 0.212, blue: 0.122)   // #C2361F 朱红
    // MARK: 字号表（全 App 统一，只用这 6 档）
    // 大标题 28 · 标题 20 · 小标题 15 粗 · 正文 15 · 辅助 13 · 说明/角标 12
    static let large    = Font.system(size: 28, weight: .bold)
    static let title    = Font.system(size: 20, weight: .semibold)
    static let headline = Font.system(size: 15, weight: .semibold)
    static let body     = Font.system(size: 15)
    static let sub      = Font.system(size: 13)
    static let caption  = Font.system(size: 12)
    static let tiny     = Font.system(size: 12, weight: .medium)  // 角标，与说明同号、略粗

    /// 标题字：系统苹方（PingFang SC）。中文粗宋体在手机上发闷，和正文的黑体也不搭，统一用一套字体，靠字号和字重分层。
    /// 名字保留 serif 是为了少改调用处。
    static func serif(_ size: CGFloat, _ w: Font.Weight = .bold) -> Font {
        .system(size: size, weight: w == .heavy || w == .black ? .bold : w == .bold ? .semibold : w)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(Ink.seal).frame(width: 8, height: 8)
            Text(text).font(Ink.title).foregroundStyle(Ink.ink)
            Spacer()
        }
    }
}

// MARK: - 毛玻璃（墨与纸版）
// 不是系统默认的灰玻璃：底下垫一层「封面晕染」，玻璃本身带一点暖纸色，
// 顶边一道高光、四周极淡的墨色描边，看起来像宣纸覆在画上。

extension View {
    /// 卡片玻璃：ultraThinMaterial + 暖纸色 + 高光描边 + 柔和投影
    func glass(_ radius: CGFloat = 16, tint: Double = 0.38) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Ink.surface.opacity(tint)))
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.15), Ink.ink.opacity(0.06)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            }
            .shadow(color: Color(red: 0.24, green: 0.16, blue: 0.08).opacity(0.10), radius: 18, y: 10)
    }

    /// 圆形玻璃按钮
    func glassCircle(_ size: CGFloat = 44) -> some View {
        self.frame(width: size, height: size)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
    }
}

/// 背景晕染：取一本书的封面放大、重度模糊，再盖一层纸色。没有书时用朱红/墨色水墨团。
/// 毛玻璃要「有东西可透」才好看，这层就是那个东西。
struct AmbientBackground: View {
    var book: Book?
    var strength: Double = 0.55      // 封面透出来的程度
    var body: some View {
        ZStack {
            Ink.paper
            if let book, let img = UIImage(contentsOfFile: Store.cover(book.id).path) {
                Color.clear
                    .overlay { Image(uiImage: img).resizable().scaledToFill() }   // 1.23.254 不撑大布局
                    .scaleEffect(1.4)
                    .blur(radius: 60)
                    .opacity(strength)
                    .clipped()
                    .id(book.id)
                    .transition(.opacity)
            } else {
                Circle().fill(Ink.seal.opacity(0.22)).frame(width: 340).blur(radius: 90).offset(x: 120, y: -260)
                Circle().fill(Ink.ink.opacity(0.10)).frame(width: 380).blur(radius: 100).offset(x: -140, y: 220)
                Circle().fill(Color(red: 0.85, green: 0.66, blue: 0.40).opacity(0.25)).frame(width: 300).blur(radius: 90).offset(x: -60, y: -40)
            }
            // 纸纹：上浅下深一点点，避免整屏发灰
            LinearGradient(colors: [Ink.paper.opacity(0.35), Ink.paper.opacity(0.65)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: book?.id)
    }
}

enum ReadMode: String, CaseIterable, Identifiable {
    case manga = "日漫", comic = "美漫", webtoon = "条漫"
    var id: String { rawValue }
    var isPaged: Bool { self != .webtoon }
    var isRightToLeft: Bool { self == .manga }
    var arrow: String {
        switch self { case .manga: "arrow.left"; case .comic: "arrow.right"; case .webtoon: "arrow.down" }
    }
    var footer: String {
        switch self {
        case .manga:   return "日漫：从右往左翻，点左侧是下一页。"
        case .comic:   return "美漫：从左往右翻，点右侧是下一页。"
        case .webtoon: return "条漫：上下连续滑动。"
        }
    }
}

// MARK: - App 入口

// 1.23.250 Hark 影音：App 入口去掉，MYZRootView 作为漫画频道根视图（MYZBridge.swift 里的 MYZComicChannel 挂载）

struct MYZRootView: View {
    /// 1.23.270 封面 → 详情页 zoom 转场的 Namespace（书架栈根，经环境值 detailZoomNS 传下去）
    @Namespace private var zoomNS
    init() {
        let a = UITabBarAppearance()
        a.configureWithTransparentBackground()
        a.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterialLight)
        a.backgroundColor = UIColor(Ink.surface).withAlphaComponent(0.35)
        a.shadowColor = UIColor.white.withAlphaComponent(0.6)
        UITabBar.appearance().standardAppearance = a
        UITabBar.appearance().scrollEdgeAppearance = a
    }
    var body: some View {
        TabView {
            NavigationStack { ShelfView() }.environment(\.detailZoomNS, zoomNS).tabItem { Label("书架", systemImage: "books.vertical") }
            NavigationStack { MeView() }.tabItem { Label("我的", systemImage: "person") }
        }
        .tint(Ink.seal)
    }
}

// MARK: - 封面（导入时从第一页生成；没有就用墨色书脊）

struct Cover: View {
    let book: Book
    var radius: CGFloat = 8
    var progress: Double? = nil      // 0…1，书架上在封面底部画一条朱红进度
    var badge = false                // 右上角格式角标
    var body: some View {
        // 1.23.254 修：原来 scaledToFill 的图直接套 aspectRatio，封面不是 2:3 时会报出比格子大的尺寸，
        // 书架被撑宽、整页内容被推到左边；详情页封面也超出 120pt。改为 2:3 的透明底定尺寸、图片放 overlay 裁切
        Color.clear
        .aspectRatio(2/3, contentMode: .fit)
        .overlay {
            if let img = UIImage(contentsOfFile: Store.cover(book.id).path) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                ZStack {
                    Ink.ink
                    Text(book.title).font(Ink.headline).foregroundStyle(Ink.paper)
                        .multilineTextAlignment(.center).padding(10)
                }
            }
        }
        .clipped()
        .overlay(alignment: .topTrailing) {
            if badge {
                Text(book.format.rawValue).font(Ink.tiny.weight(.bold)).foregroundStyle(Ink.paper)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Ink.ink.opacity(0.78), in: RoundedRectangle(cornerRadius: 3))
                    .padding(5)
            }
        }
        .overlay(alignment: .bottom) {
            if let progress, progress > 0 {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.black.opacity(0.35))
                        Rectangle().fill(Ink.seal).frame(width: g.size.width * progress)
                    }
                }
                .frame(height: 3)
            }
        }
        .overlay(alignment: .topLeading) {
            // 刚导入、还没翻开过的书：朱红小圆点
            if badge, book.progress == nil, Date().timeIntervalSince(book.addedAt) < 86_400 * 3 {
                Circle().fill(Ink.seal).frame(width: 8, height: 8).padding(6)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .shadow(color: Color(red: 0.24, green: 0.16, blue: 0.08).opacity(0.18), radius: 12, y: 8)
    }
}

struct TagChip: View {
    let text: String
    var body: some View {
        Text(text).font(Ink.caption).foregroundStyle(Ink.ink)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.6), lineWidth: 0.6))
    }
}

// MARK: - 导入进度卡片

struct ImportJobsCard: View {
    @Environment(Library.self) private var library
    var body: some View {
        VStack(spacing: 10) {
            ForEach(library.jobs) { job in
                HStack(spacing: 12) {
                    Image(systemName: job.error == nil ? "tray.and.arrow.down" : "exclamationmark.circle")
                        .foregroundStyle(Ink.seal).frame(width: 22)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(job.name).font(Ink.body.bold()).foregroundStyle(Ink.ink).lineLimit(1)
                        if let e = job.error {
                            Text(e).font(Ink.caption).foregroundStyle(Ink.seal).lineLimit(2)
                        } else {
                            ProgressView(value: job.fraction).tint(Ink.seal)
                            Text(job.status).font(Ink.tiny).foregroundStyle(Ink.muted)
                        }
                    }
                    if job.error != nil {
                        Button { withAnimation { library.dismissJob(job) } } label: {
                            Image(systemName: "xmark").font(Ink.caption.bold()).foregroundStyle(Ink.muted).frame(width: 32, height: 32)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .glass(14)
    }
}

// MARK: - 书架（Apple Books 式木纹书架）

enum ImportPicker { case files, folder }

struct ShelfView: View {
    @Environment(Library.self) private var library
    @State private var tab = 0
    @AppStorage("shelfSort") private var sort: ShelfSort = .recent
    @State private var query = ""
    @State private var picker: ImportPicker?
    @State private var showDAV = false
    @State private var renaming: Book?
    @State private var newTitle = ""
    @State private var deleting: Book?
    @State private var dropTargeted = false
    @AppStorage("shelfList") private var listLayout = false
    @Namespace private var zoom

    private let tabs = ["全部", "在读", "收藏"]
    var items: [Book] {
        let base = [library.books, library.reading, library.favorited][tab]
        let q = query.trimmingCharacters(in: .whitespaces)
        return library.sorted(q.isEmpty ? base : base.filter { $0.title.localizedCaseInsensitiveContains(q) }, by: sort)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline) {
                    Text("书架").font(Ink.large).foregroundStyle(Ink.ink)
                    Text("\(library.books.count) 本").font(Ink.body).foregroundStyle(Ink.muted)
                    Spacer()
                    sortMenu
                    importMenu
                }

                if !library.books.isEmpty {
                    HStack(spacing: 24) {
                        ForEach(tabs.indices, id: \.self) { i in
                            Button { withAnimation(.snappy) { tab = i } } label: {
                                VStack(spacing: 6) {
                                    Text(tabs[i]).font(Ink.headline.weight(tab == i ? .bold : .regular))
                                        .foregroundStyle(tab == i ? Ink.ink : Ink.muted)
                                    Rectangle().fill(tab == i ? Ink.seal : .clear).frame(width: 20, height: 3)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                        TextField("搜索书名", text: $query).foregroundStyle(Ink.ink)
                    }
                    .padding(.horizontal, 14).frame(height: 42)
                    .glass(21, tint: 0.25)
                }

                if tab == 0, query.isEmpty, let last = library.lastRead { continueCard(last) }

                if !library.jobs.isEmpty { ImportJobsCard() }

                if library.books.isEmpty && library.jobs.isEmpty {
                    emptyState
                } else if items.isEmpty {
                    Text(query.isEmpty ? "这里还没有书" : "没有找到「\(query)」").foregroundStyle(Ink.muted)
                        .frame(maxWidth: .infinity).padding(.top, 60)
                } else if listLayout {
                    list
                } else {
                    shelf
                }
            }
            .padding(20)
        }
        .background(AmbientBackground(book: library.lastRead ?? library.books.first))
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 20).stroke(Ink.seal, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .padding(8).allowsHitTesting(false)
            }
        }
        // iPad：从「文件」直接拖进来
        .dropDestination(for: DroppedFile.self) { files, _ in
            library.importItems(files.map(\.url), source: "拖放", deleteSource: true); return true
        } isTargeted: { dropTargeted = $0 }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: Book.self) {
            BookDetailView(bookID: $0.id).navigationTransition(.zoom(sourceID: $0.id, in: zoom))
        }
        // 1.23.270 带转场来源的详情页：从点的那一张封面 zoom 进来、返回缩回（滚出可见范围走普通返回，转场途中不接点击）
        .navigationDestination(for: MYZBookRoute.self) { r in
            BookDetailView(bookID: r.id).readingZoomDestination(r.src)
        }
        .navigationDestination(isPresented: $showDAV) { WebDAVServersView() }
        .fileImporter(isPresented: Binding(get: { picker != nil }, set: { if !$0 { picker = nil } }),
                      allowedContentTypes: picker == .folder ? [.folder] : Importer.fileTypes,
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { library.importItems(urls, source: "文件") }
        }
        .alert("重命名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("书名", text: $newTitle)
            Button("取消", role: .cancel) {}
            Button("好") { if let b = renaming { library.rename(b, to: newTitle) } }
        }
        .confirmationDialog("删除「\(deleting?.title ?? "")」？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) { if let b = deleting { withAnimation { library.delete(b) } } }
        } message: { Text("会同时删掉导入的文件和阅读进度。") }
    }

    private var importMenu: some View {
        Menu {
            Button { picker = .files } label: { Label("从「文件」导入", systemImage: "doc") }
            Button { picker = .folder } label: { Label("导入图片文件夹", systemImage: "folder") }
            Button { showDAV = true } label: { Label("从 WebDAV 导入", systemImage: "externaldrive.connected.to.line.below") }
        } label: {
            Image(systemName: "plus").font(Ink.headline).foregroundStyle(.white)
                .frame(width: 40, height: 40).background(Ink.seal, in: Circle())
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("排序", selection: $sort) { ForEach(ShelfSort.allCases) { Text($0.rawValue).tag($0) } }
            Divider()
            Picker("显示", selection: $listLayout) {
                Label("书架", systemImage: "square.grid.3x2").tag(false)
                Label("列表", systemImage: "list.bullet").tag(true)
            }
        } label: {
            Image(systemName: listLayout ? "list.bullet" : "square.grid.3x2").font(Ink.body).foregroundStyle(Ink.ink)
                .glassCircle(40)
        }
        .opacity(library.books.isEmpty ? 0 : 1)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "books.vertical").font(.system(size: 44)).foregroundStyle(Ink.line)
            Text("书架空空的").font(Ink.title).foregroundStyle(Ink.ink)
            Text("ZIP / CBZ · RAR / CBR · EPUB · PDF · 图片文件夹").font(Ink.caption).foregroundStyle(Ink.muted)
            VStack(spacing: 10) {
                importButton("从「文件」导入", "doc", filled: true) { picker = .files }
                importButton("导入图片文件夹", "folder") { picker = .folder }
                importButton("从 WebDAV 导入", "externaldrive.connected.to.line.below") { showDAV = true }
            }
            .padding(.top, 6)
            Text("也可以在其他 App 里分享到本 App，或把文件放进「文件 › 我的 iPhone › 漫画」，打开时自动导入。")
                .font(Ink.caption).foregroundStyle(Ink.muted).multilineTextAlignment(.center).padding(.top, 4)
        }
        .frame(maxWidth: .infinity).padding(.top, 50).padding(.horizontal, 12)
    }

    private func importButton(_ t: String, _ icon: String, filled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(t, systemImage: icon).font(Ink.headline)
                .foregroundStyle(filled ? .white : Ink.ink)
                .frame(maxWidth: 280, minHeight: 48)
                .background { if filled { RoundedRectangle(cornerRadius: 14).fill(Ink.seal) } }
                .glass(14, tint: filled ? 0 : 0.38)
        }
        .buttonStyle(.plain)
    }

    // 继续阅读：最近读的一本
    // 1.23.270 卡片套用音乐首页「最近添加专辑」样式：封面宽 150 / 圆角 14 → 书名 → 读到哪 → 已读 / 剩余，行距 3；横排左右出血到屏幕边。
    // 仍只放最近读的那一本，点了照旧进详情（封面 zoom 放大进去）
    private func continueCard(_ b: Book) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("继续阅读").font(Ink.caption.bold()).foregroundStyle(Ink.seal)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    NavigationLink(value: MYZZoom.route(b.id, "mcont")) {
                        VStack(alignment: .leading, spacing: 3) {
                            Cover(book: b, radius: 14)
                                .bookZoomSource(MYZZoom.src(b.id, "mcont"), corner: 14)
                                .padding(.bottom, 4)
                            Text(b.title).font(Ink.body.weight(.medium)).foregroundStyle(Ink.ink).lineLimit(1)
                            Text(library.progressText(b) ?? "").font(Ink.caption).foregroundStyle(Ink.muted).lineLimit(1)
                            Text("已读 \(Int(library.fraction(b) * 100))% · 剩 \(b.pageCount - library.readPages(b)) 页")
                                .font(Ink.caption.monospacedDigit()).foregroundStyle(Ink.muted.opacity(0.75)).lineLimit(1)
                        }
                        .frame(width: 150, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
            .padding(.horizontal, -20)
        }
    }

    // 列表视图：小封面 + 进度，适合书多的时候
    private var list: some View {
        VStack(spacing: 0) {
            ForEach(items) { b in
                NavigationLink(value: MYZZoom.route(b.id, "mlist")) {
                    HStack(spacing: 14) {
                        Cover(book: b, radius: 4).frame(width: 48)
                            .bookZoomSource(MYZZoom.src(b.id, "mlist"), corner: 4)      // 1.23.270 封面 → 详情页 zoom
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(b.title).font(Ink.body.bold()).foregroundStyle(Ink.ink).lineLimit(1)
                                if b.favorite { Image(systemName: "heart.fill").font(Ink.tiny).foregroundStyle(Ink.seal) }
                            }
                            Text("\(b.format.rawValue) · \(b.isSingleChapter ? "" : "\(b.chapters.count)话 · ")\(b.pageCount)页 · \(b.bytes.fileSizeText)")
                                .font(Ink.caption).foregroundStyle(Ink.muted)
                            if b.progress != nil {
                                HStack(spacing: 8) {
                                    ProgressView(value: library.fraction(b)).tint(Ink.seal)
                                    Text("\(Int(library.fraction(b) * 100))%").font(Ink.tiny.monospacedDigit()).foregroundStyle(Ink.seal)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { bookMenu(b) }
                if b.id != items.last?.id { Divider().overlay(Ink.line).padding(.leading, 62) }
            }
        }
    }

    @ViewBuilder private func bookMenu(_ b: Book) -> some View {
        Button { library.toggleFavorite(b) } label: {
            Label(b.favorite ? "取消收藏" : "收藏", systemImage: b.favorite ? "heart.slash" : "heart")
        }
        Button { newTitle = b.title; renaming = b } label: { Label("重命名", systemImage: "pencil") }
        Button(role: .destructive) { deleting = b } label: { Label("删除", systemImage: "trash") }
    }

    private var shelf: some View {
        let rows = stride(from: 0, to: items.count, by: 3).map { Array(items[$0..<min($0 + 3, items.count)]) }
        return ForEach(rows.indices, id: \.self) { r in
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 16) {
                    ForEach(rows[r]) { b in
                        NavigationLink(value: MYZZoom.route(b.id, "mshelf")) {
                            Cover(book: b, radius: 4, progress: library.fraction(b), badge: true)
                                .bookZoomSource(MYZZoom.src(b.id, "mshelf"), corner: 4)      // 1.23.270 封面 → 详情页 zoom
                        }
                            .buttonStyle(.plain)
                            .contextMenu { bookMenu(b) }
                    }
                    ForEach(0..<(3 - rows[r].count), id: \.self) { _ in Color.clear.aspectRatio(2/3, contentMode: .fit) }
                }
                .padding(.horizontal, 6)
                // 玻璃搁板：一条磨砂亮边，代替原来的木色书架线
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.ultraThinMaterial)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
                    .frame(height: 10).padding(.horizontal, -6)
                    .shadow(color: Color(red: 0.24, green: 0.16, blue: 0.08).opacity(0.14), radius: 10, y: 6)
                HStack(alignment: .top, spacing: 16) {
                    ForEach(rows[r]) { b in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b.title).font(Ink.caption.bold()).foregroundStyle(Ink.ink).lineLimit(1)
                            if let p = library.progressText(b) {
                                Text(p).font(Ink.tiny).foregroundStyle(Ink.seal).lineLimit(1)
                            } else {
                                Text("\(b.format.rawValue) · \(b.pageCount)页").font(Ink.tiny).foregroundStyle(Ink.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(0..<(3 - rows[r].count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                }
                .padding(.horizontal, 6).padding(.top, 8)
            }
        }
    }
}

// MARK: - 详情

struct ReaderTarget: Identifiable { let id = UUID(); let chapter: Int; let page: Int }

struct BookDetailView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let bookID: UUID
    @State private var reading: ReaderTarget?
    @State private var ascending = true
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var confirmDelete = false
    @State private var showMatch = false
    @State private var showEdit = false
    @State private var showPagePicker = false
    @State private var showPhotos = false
    @State private var photo: PhotosPickerItem?
    /// 1.23.270 点作者 → 作者页（值 = 点的那一个人名）
    @State private var person: String?
    /// 1.23.270 标题区淡入（减弱动态效果时只淡入不位移）
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let book = library.book(bookID) { content(book) } else { Color.clear.onAppear { dismiss() } }
    }

    private func content(_ book: Book) -> some View {
        let progress = book.progress
        let chapters = ascending ? book.chapters : book.chapters.reversed()
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ZStack(alignment: .bottomLeading) {
                    // 1.23.254 修：图片放 overlay，模糊头图不再把整页撑得比屏幕宽
                    Color.clear
                    .frame(height: 300).frame(maxWidth: .infinity)
                    .overlay {
                        if let img = UIImage(contentsOfFile: Store.cover(book.id).path) {
                            Image(uiImage: img).resizable().scaledToFill()
                        } else { Ink.ink }
                    }
                    .clipped()
                    .blur(radius: 30).opacity(0.7)
                    .mask(LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .center, endPoint: .bottom))

                    // 封面 + 信息：信息块底对齐封面，从上到下 书名 / 作者 / 数据 / 标签
                    HStack(alignment: .bottom, spacing: 16) {
                        Cover(book: book).frame(width: 120)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(book.title).font(Ink.title).foregroundStyle(Ink.ink).lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                            if let a = book.author { authorLine(a) }
                            Text("\(book.isSingleChapter ? "" : "\(book.chapters.count)话 · ")\(book.pageCount)页 · \(book.bytes.fileSizeText)")
                                .font(Ink.caption.monospacedDigit()).foregroundStyle(Ink.muted)
                            HStack(spacing: 6) {
                                TagChip(text: book.format.rawValue); TagChip(text: "来自\(book.source)")
                                if let sc = book.score {
                                    Label("\(sc, specifier: "%.1f")", systemImage: "star.fill")
                                        .font(Ink.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Ink.seal)
                                        .labelStyle(.titleAndIcon)
                                }
                            }
                            .padding(.top, 4)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .staggerIn(shown, 0, reduceMotion)
                    }
                    .padding(.horizontal, 20)
                }

                HStack(spacing: 12) {
                    Button {
                        reading = ReaderTarget(chapter: progress?.chapter ?? 0, page: progress?.page ?? 0)
                    } label: {
                        Text(progress == nil ? "开始阅读" : "继续阅读 \(library.progressText(book) ?? "")")
                            .font(Ink.headline).foregroundStyle(.white).lineLimit(1)
                            .frame(maxWidth: .infinity).frame(height: 48)
                            .background(Ink.seal, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .shadow(color: Ink.seal.opacity(0.35), radius: 14, y: 8)
                    }
                    Button { withAnimation(.bouncy) { library.toggleFavorite(book) } } label: {
                        Image(systemName: book.favorite ? "heart.fill" : "heart")
                            .font(Ink.headline).foregroundStyle(book.favorite ? Ink.seal : Ink.ink)
                            .frame(width: 48, height: 48)
                            .glass(14)
                    }
                    .sensoryFeedback(.impact(weight: .light), trigger: book.favorite)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)

                // 阅读进度紧跟在按钮下面，一行：进度条 + 已读/剩余
                if progress != nil {
                    HStack(spacing: 10) {
                        ProgressView(value: library.fraction(book)).tint(Ink.seal)
                        Text("已读 \(Int(library.fraction(book) * 100))% · 剩 \(book.pageCount - library.readPages(book)) 页")
                            .font(Ink.caption.monospacedDigit()).foregroundStyle(Ink.muted).fixedSize()
                    }
                    .padding(.horizontal, 20).padding(.top, -10)
                }

                // 简介和目录用同一种分区标题
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(text: "简介")
                    SummaryBlock(book: book) { showMatch = true }
                }
                .padding(.horizontal, 20)

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        SectionTitle(text: book.isSingleChapter ? "目录 · 全卷" : "目录 · 共\(book.chapters.count)话")
                        if !book.isSingleChapter {
                            Button(ascending ? "正序" : "倒序") { withAnimation(.snappy) { ascending.toggle() } }
                                .font(Ink.sub).foregroundStyle(Ink.muted)
                        }
                    }
                    VStack(spacing: 0) {
                        ForEach(chapters) { ch in
                            let current = progress?.chapter == ch.index
                            let done = (progress?.chapter ?? -1) > ch.index
                            Button { reading = ReaderTarget(chapter: ch.index, page: current ? (progress?.page ?? 0) : 0) } label: {
                                HStack(spacing: 12) {
                                    Text(String(format: "%02d", ch.index + 1)).font(Ink.caption.monospacedDigit())
                                        .foregroundStyle(current ? Ink.seal : Ink.muted).frame(width: 26, alignment: .leading)
                                    Text(ch.title).font(Ink.body.weight(current ? .bold : .regular))
                                        .foregroundStyle(done ? Ink.muted : Ink.ink).lineLimit(1)
                                    Spacer()
                                    if current { Text("上次读到").font(Ink.tiny.bold()).foregroundStyle(Ink.seal) }
                                    if done { Image(systemName: "checkmark").font(Ink.tiny.bold()).foregroundStyle(Ink.muted) }
                                    Text("\(ch.pages.count)页").font(Ink.caption).foregroundStyle(Ink.muted)
                                }
                                .padding(.horizontal, 14).frame(minHeight: 48)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if ch.id != chapters.last?.id { Divider().overlay(Ink.line).padding(.leading, 52) }
                        }
                    }
                    .glass(18)
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 30)
        }
        .background(AmbientBackground(book: book, strength: 0.7))
        .ignoresSafeArea(edges: .top)
        .navigationBarBackButtonHidden()
        // 1.23.262：返回 / ⋯ 不再放系统 toolbar（iOS 26 会给 toolbar 按钮自动套一层玻璃，再加自绘圆底就成了双层圈），
        // 改成浮在页面顶部的单层 44×44 玻璃圆按钮，安全区内
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .top) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(Ink.headline).foregroundStyle(Ink.ink)
                        .glassCircle()
                }
                .buttonStyle(.plain)
                Spacer()
                Menu {
                    Button { showMatch = true } label: { Label(book.bangumiID == nil ? "联网匹配信息" : "重新匹配", systemImage: "sparkle.magnifyingglass") }
                    Button { showEdit = true } label: { Label("编辑信息", systemImage: "square.and.pencil") }
                    Menu {
                        Button { showPagePicker = true } label: { Label("从书里选一页", systemImage: "book.pages") }
                        Button { showPhotos = true } label: { Label("从相册选", systemImage: "photo") }
                    } label: { Label("更换封面", systemImage: "photo.on.rectangle") }
                    Divider()
                    Button { newTitle = book.title; renaming = true } label: { Label("重命名", systemImage: "pencil") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("删除", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis").font(Ink.headline).foregroundStyle(Ink.ink)
                        .glassCircle()
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16).padding(.top, 4)
        }
        .alert("重命名", isPresented: $renaming) {
            TextField("书名", text: $newTitle)
            Button("取消", role: .cancel) {}
            Button("好") { library.rename(book, to: newTitle) }
        }
        .sheet(isPresented: $showMatch) { MatchView(book: book) }
        .sheet(isPresented: $showEdit) { MYZEditInfoView(book: book) }
        .sheet(isPresented: $showPagePicker) { PagePickerView(book: book) }
        .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    await library.setCover(img, for: book.id)
                }
                photo = nil
            }
        }
        .confirmationDialog("删除「\(book.title)」？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { library.delete(book); dismiss() }
        } message: { Text("会同时删掉导入的文件和阅读进度。") }
        .fullScreenCover(item: $reading) { t in
            ReaderView(book: book, chapterIndex: t.chapter, startPage: t.page)
        }
        .navigationDestination(item: $person) { MYZPersonView(name: $0) }
        .onAppear { if !shown { shown = true } }
    }

    // 1.23.270 作者：原位置的作者文字改为可点，后面一个小箭头；拆不出人名时照旧纯文字；多人合著点了弹菜单选人
    @ViewBuilder private func authorLine(_ a: String) -> some View {
        let names = MYZPeople.names(a)
        if names.isEmpty {
            Text(a).font(Ink.sub).foregroundStyle(Ink.muted).lineLimit(1)
        } else if names.count == 1 {
            Button { person = names[0] } label: { authorLabel(a) }
                .buttonStyle(.plain)
        } else {
            Menu {
                ForEach(names, id: \.self) { n in
                    Button(n) { person = n }
                }
            } label: { authorLabel(a) }
            .menuStyle(.button)
            .buttonStyle(.plain)
        }
    }

    private func authorLabel(_ a: String) -> some View {
        HStack(spacing: 4) {
            Text(a).font(Ink.sub).foregroundStyle(Ink.muted).lineLimit(1)
            Image(systemName: "chevron.right").font(Ink.caption.bold()).foregroundStyle(Ink.muted)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - 阅读器

struct ReaderView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let book: Book
    @State var chapterIndex: Int
    @State private var page: Int
    @State private var showUI = true
    @State private var showChapters = false
    @State private var scrubbing = false
    @State private var showStrip = false
    @State private var showTools = true
    @State private var optionBar: OptionBar?          // 滤镜 的二级选项条（1.23.256 上色改成单个开关）
    @State private var showTranslate = false
    @State private var showCruise = false
    @State private var confirmApplyAll = false
    @State private var cruising = false

    @AppStorage("readMode") private var mode: ReadMode = .manga
    @AppStorage("cruiseSeconds") private var cruiseSeconds = 5
    @AppStorage("translateEngine") private var engine: TranslateMode = .local

    /// 画面设置：每本书单独记住；和默认值一样时不单独存
    @State private var cfg: ReaderConfig
    @State private var bookHasOwn: Bool

    enum OptionBar { case filter }

    init(book: Book, chapterIndex: Int, startPage: Int) {
        self.book = book
        _chapterIndex = State(initialValue: min(max(chapterIndex, 0), max(book.chapters.count - 1, 0)))
        _page = State(initialValue: startPage)
        let own = ReaderConfigStore.book(book.id)
        _cfg = State(initialValue: own ?? ReaderConfigStore.global())
        _bookHasOwn = State(initialValue: own != nil)
    }

    var chapter: Chapter { book.chapters[chapterIndex] }
    func item(_ ref: PageRef) -> PageItem { PageItem(book: book.id, ref: ref, pdf: book.pdfFile) }
    var hasPrev: Bool { chapterIndex > 0 }
    var hasNext: Bool { chapterIndex + 1 < book.chapters.count }
    var options: PageOptions {
        PageOptions(enhance: cfg.enhance, autoCrop: cfg.autoCrop, colorize: cfg.colorize,
                    translate: cfg.translate, targetLang: cfg.targetLang, sourceLang: cfg.sourceLang)
    }

    // 双页：第 1 页单独作封面，之后两两成对
    var spreads: [[Int]] {
        let n = chapter.pages.count
        guard mode.isPaged, cfg.doublePage, n > 1 else { return (0..<n).map { [$0] } }
        var r: [[Int]] = [[0]]; var i = 1
        while i < n { r.append(i + 1 < n ? [i, i + 1] : [i]); i += 2 }
        return r
    }
    var spreadIndex: Binding<Int> {
        Binding(get: { spreads.firstIndex { $0.contains(page) } ?? 0 },
                set: { page = spreads[min(max($0, 0), spreads.count - 1)][0] })
    }
    var pageLabel: String {
        let s = spreads[spreadIndex.wrappedValue]
        let txt = s.count == 2 ? "\(s[0] + 1)-\(s[1] + 1)" : "\(s[0] + 1)"
        return "\(txt) / \(chapter.pages.count)"
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geo in
                Group {
                    if mode.isPaged { pagedReader } else { verticalReader }
                }
                .readerFilter(cfg.filter)
                .onTapGesture(coordinateSpace: .local) { loc in handleTap(x: loc.x, width: geo.size.width) }
            }
            .ignoresSafeArea()

            if showUI {
                VStack(spacing: 0) {
                    topBar.transition(.move(edge: .top).combined(with: .opacity))
                    Spacer()
                    bottomBar.transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .foregroundStyle(.white)
        .statusBarHidden(!showUI)
        .onChange(of: page) { _, p in library.setProgress(book.id, chapter: chapterIndex, page: p) }
        .onChange(of: chapterIndex) { _, c in library.setProgress(book.id, chapter: c, page: 0) }
        .onAppear {
            library.setProgress(book.id, chapter: chapterIndex, page: page)
            // EPUB 里写明了翻页方向就跟着它
            if let rtl = book.rightToLeft, mode.isPaged { mode = rtl ? .manga : .comic }
        }
        .sensoryFeedback(.selection, trigger: page)
        .onChange(of: cfg) { _, c in
            // 和默认值一样就不单独存，页脚显示「本书使用默认设置」
            if c == ReaderConfigStore.global() { ReaderConfigStore.clearBook(book.id); bookHasOwn = false }
            else { ReaderConfigStore.saveBook(book.id, c); bookHasOwn = true }
        }
        // 自动巡航：每隔 N 秒翻一页，到本话末尾自动进下一话，全书读完停下
        .task(id: cruising) {
            guard cruising else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(cruiseSeconds))
                guard cruising, !Task.isCancelled else { break }
                cruiseStep()
            }
        }
        .onDisappear { cruising = false }
        .sheet(isPresented: $showChapters) { chapterSheet.presentationBackground(.ultraThinMaterial) }
        .sheet(isPresented: $showTranslate) { translateSheet.presentationBackground(.ultraThinMaterial) }
        .sheet(isPresented: $showCruise) { cruiseSheet.presentationBackground(.ultraThinMaterial) }
    }

    // 点击分区：中间显隐工具栏；两侧翻页（日漫左侧是下一页，美漫右侧是下一页）
    private func handleTap(x: CGFloat, width: CGFloat) {
        guard mode.isPaged, x < width / 3 || x > width * 2 / 3 else {
            withAnimation(.easeInOut(duration: 0.2)) { showUI.toggle() }; return
        }
        let leftSide = x < width / 3
        (leftSide == mode.isRightToLeft) ? next() : prev()
    }

    private func next() {
        let i = spreadIndex.wrappedValue
        if i + 1 < spreads.count { withAnimation(.snappy) { spreadIndex.wrappedValue = i + 1 } }
        else if hasNext { chapterIndex += 1; page = 0 }
    }
    private func prev() {
        let i = spreadIndex.wrappedValue
        if i > 0 { withAnimation(.snappy) { spreadIndex.wrappedValue = i - 1 } }
    }

    private func cruiseStep() {
        if mode.isPaged {
            let i = spreadIndex.wrappedValue
            if i + 1 < spreads.count { withAnimation(.easeInOut(duration: 0.35)) { spreadIndex.wrappedValue = i + 1 } }
            else if hasNext { chapterIndex += 1; page = 0 }
            else { cruising = false }
        } else {
            if page + 1 < chapter.pages.count { withAnimation(.easeInOut(duration: 0.6)) { page += 1 } }
            else if hasNext { chapterIndex += 1; page = 0 }
            else { cruising = false }
        }
    }

    private func startCruise() {
        showCruise = false
        cruising = true
        withAnimation(.easeInOut(duration: 0.2)) { showUI = false }   // 开始巡航时收起工具栏，专心看
    }

    private var verticalReader: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(chapter.pages.enumerated()), id: \.offset) { i, ref in
                    PageView(page: item(ref), options: options).id(i)
                }
                chapterEnd
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: Binding<Int?>(get: { page }, set: { if let v = $0 { page = v } }), anchor: .top)
    }

    private var pagedReader: some View {
        TabView(selection: spreadIndex) {
            ForEach(Array(spreads.enumerated()), id: \.offset) { i, s in
                HStack(spacing: 0) {
                    // 日漫双页：页码小的在右边
                    ForEach(mode.isRightToLeft ? s.reversed() : s, id: \.self) { p in
                        PageView(page: item(chapter.pages[p]), options: options)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        // 日漫：整个翻页方向改成从右往左
        .environment(\.layoutDirection, mode.isRightToLeft ? .rightToLeft : .leftToRight)
        .id("\(mode.rawValue)-\(cfg.doublePage)-\(chapterIndex)")
    }

    private var chapterEnd: some View {
        VStack(spacing: 12) {
            Text("\(chapter.title) 完").font(Ink.headline).foregroundStyle(.white.opacity(0.7))
            if hasNext {
                Button("下一话 ›") { chapterIndex += 1; page = 0 }
                    .font(Ink.headline).padding(.horizontal, 22).padding(.vertical, 10)
                    .background(Ink.seal, in: Capsule())
            }
        }
        .padding(.vertical, 60)
    }

    // MARK: 工具栏（参考截图：顶部玻璃圆按钮 + 底部进度胶囊 + 缩略图条 + 可收起的工具面板）

    var liveBook: Book { library.books.first { $0.id == book.id } ?? book }
    var percent: Int {
        let n = max(chapter.pages.count, 1)
        return Int((Double(page + 1) / Double(n) * 100).rounded())
    }

    private func glassCircle<L: View>(_ active: Bool = false, action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button(action: action) {
            label().font(.system(size: 15, weight: .medium))
                .frame(width: Self.barHeight, height: Self.barHeight)
                .foregroundStyle(.white)
                .nativeGlass(Circle(), active: active)
        }
        .buttonStyle(.plain)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            glassCircle(action: { dismiss() }) { Image(systemName: "xmark") }
            // 点标题打开目录（多话的书用）
            Button { if book.chapters.count > 1 { showChapters = true } } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(book.chapters.count > 1 ? chapter.title : book.title).font(Ink.headline).lineLimit(1)
                        if book.chapters.count > 1 { Image(systemName: "chevron.down").font(Ink.tiny) }
                    }
                    Text("第 \(page + 1) / \(chapter.pages.count) 页 · \(percent)%")
                        .font(Ink.sub.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 4)
            // 收起 / 展开下方工具面板
            glassCircle(action: { withAnimation(.snappy) { showTools.toggle() } }) {
                Image(systemName: "chevron.down").rotationEffect(.degrees(showTools ? 0 : 180))
            }
            glassCircle(liveBook.favorite, action: { withAnimation(.bouncy) { library.toggleFavorite(liveBook) } }) {
                Image(systemName: liveBook.favorite ? "heart.fill" : "heart")
            }
        }
        .padding(.horizontal, 14).padding(.top, 4)
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .environment(\.colorScheme, .dark)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if showStrip { thumbStrip.transition(.move(edge: .bottom).combined(with: .opacity)) }
            if scrubbing, !showStrip, let p = chapter.pages[safe: page] {
                PageThumb(page: item(p)).frame(width: 96, height: 136)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.25)))
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
            if let bar = optionBar {
                // 二级选项条：替换掉进度条和工具面板，只留一排选项 + ✕
                optionStrip(bar).transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                progressCapsule
                if showTools { toolPanel.transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 4)
        .environment(\.colorScheme, .dark)
    }

    // 缩略图条：当前页描朱红边，打开时自动滚到当前页；日漫从右往左排
    private var thumbStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(chapter.pages.enumerated()), id: \.offset) { i, ref in
                        Button { withAnimation(.snappy) { page = i } } label: {
                            VStack(spacing: 4) {
                                PageThumb(page: item(ref)).frame(width: 66, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(i == page ? Color.white : .white.opacity(0.12), lineWidth: i == page ? 2.5 : 0.8))
                                Text("\(i + 1)").font(Ink.tiny.weight( i == page ? .semibold : .regular).monospacedDigit())
                                    .foregroundStyle(i == page ? .white : .white.opacity(0.55))
                            }
                            .environment(\.layoutDirection, .leftToRight)
                        }
                        .buttonStyle(.plain).id(i)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
            .environment(\.layoutDirection, mode.isRightToLeft ? .rightToLeft : .leftToRight)
            .onAppear { proxy.scrollTo(page, anchor: .center) }
            .onChange(of: page) { _, p in withAnimation(.snappy) { proxy.scrollTo(p, anchor: .center) } }
        }
        .frame(height: 130)
        .nativeGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // 进度胶囊：«10  页码  滑杆  10»  |  缩略图
    private var progressCapsule: some View {
        HStack(spacing: 10) {
            jumpButton("chevron.left.2", "10", leading: true) { jump(-10) }
            Text(pageLabel).font(.system(size: Self.textSize).monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                .frame(minWidth: 48)
            Slider(value: Binding(get: { Double(spreadIndex.wrappedValue) },
                                  set: { spreadIndex.wrappedValue = Int($0.rounded()) }),
                   in: 0...Double(max(spreads.count - 1, 1)), step: 1,
                   onEditingChanged: { e in withAnimation(.easeOut(duration: 0.15)) { scrubbing = e } })
                .tint(.white)
                .environment(\.layoutDirection, mode.isRightToLeft ? .rightToLeft : .leftToRight)
            jumpButton("chevron.right.2", "10", leading: false) { jump(10) }
            Rectangle().fill(.white.opacity(0.2)).frame(width: 0.8, height: 24)
            // 进度条最右边的图标：点一下弹出本话所有页的缩略图，再点收起；打开时图标变朱红
            Button { withAnimation(.snappy) { showStrip.toggle() } } label: {
                Image(systemName: "list.bullet.rectangle").font(.system(size: 18))
                    .foregroundStyle(.white)
                    .background(showStrip ? Color.white.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .frame(width: 36, height: 44)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 4).frame(height: Self.barHeight)
        .nativeGlass(Capsule())
    }

    private func jumpButton(_ icon: String, _ n: String, leading: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if leading { Image(systemName: icon) }
                Text(n).monospacedDigit()
                if !leading { Image(systemName: icon) }
            }
            .font(.system(size: Self.textSize, weight: .semibold))
            .padding(.horizontal, 10).frame(height: Self.chipHeight)
            .nativeGlass(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 前后跳 10 页，到头就停在首页/末页
    private func jump(_ d: Int) {
        withAnimation(.snappy) { page = min(max(page + d, 0), max(chapter.pages.count - 1, 0)) }
    }

    // 工具面板（在进度条下面）：阅读模式 + 画面处理 + 底部「默认设置」行，没有整块背景
    private var toolPanel: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            HStack(spacing: Self.gap) {
                ForEach(ReadMode.allCases) { m in
                    chip("\(m.rawValue)模式", m.arrow, on: mode == m, tag: false) { withAnimation(.snappy) { mode = m } }
                }
            }
            // 第二行 4 等分、第三行 3 等分，所有胶囊同高；条漫下「双页」变灰不隐藏
            HStack(spacing: Self.gap) {
                chip("画质增强", "sparkles", on: cfg.enhance) { cfg.enhance.toggle() }
                chip("智能裁边", "crop", on: cfg.autoCrop) { cfg.autoCrop.toggle() }
                chip("漫画上色", "paintpalette", on: cfg.colorize) { cfg.colorize.toggle() }
                chip(cfg.filter == .original ? "滤镜" : cfg.filter.rawValue, "camera.filters",
                     on: cfg.filter != .original) { withAnimation(.snappy) { optionBar = .filter } }
            }
            HStack(spacing: Self.gap) {
                Button { showTranslate = true } label: {
                    chipLabel(cfg.translate == .off ? "翻译" : langName(cfg.targetLang), "character.bubble",
                              on: cfg.translate != .off, trailing: "chevron.down", tag: true)
                }
                .buttonStyle(.plain)
                chip(cruising ? "巡航中 \(cruiseSeconds)s" : "自动巡航", cruising ? "pause.fill" : "play.fill", on: cruising) {
                    if cruising { cruising = false } else { showCruise = true }
                }
                chip("双页", "book.pages", on: cfg.doublePage && mode.isPaged) { cfg.doublePage.toggle() }
                    .disabled(!mode.isPaged).opacity(mode.isPaged ? 1 : 0.4)
            }
            // 页脚：设置按书记住；「应用到所有书」把当前设置设为默认并清掉其他书单独存的
            HStack(spacing: 6) {
                Image(systemName: "bookmark.fill").font(Ink.caption).foregroundStyle(.white.opacity(0.7))
                Text(bookHasOwn ? "设置已为本书记住" : "本书使用默认设置")
                    .font(Ink.caption).foregroundStyle(.white.opacity(0.8))
                Spacer()
                Button("应用到所有书") { confirmApplyAll = true }
                    .font(Ink.caption.weight(.medium))
                    .foregroundStyle(bookHasOwn ? .white : .white.opacity(0.4)).disabled(!bookHasOwn)
                    .popover(isPresented: $confirmApplyAll) { applyAllPopover.presentationCompactAdaptation(.popover) }
                Text("|").font(Ink.caption).foregroundStyle(.white.opacity(0.3))
                Button("恢复默认") { withAnimation(.snappy) { cfg = ReaderConfigStore.global() } }
                    .font(Ink.caption.weight(.medium))
                    .foregroundStyle(bookHasOwn ? .white : .white.opacity(0.4)).disabled(!bookHasOwn)
            }
            .padding(.top, 2)
        }
        // 不要大玻璃底板：只留一颗颗玻璃胶囊直接浮在漫画上，文字加阴影保证看得清
        .padding(.horizontal, 2).padding(.top, 2)
        .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
    }

    // 统一尺寸：所有玻璃按钮、胶囊、进度条同一个高度和字号
    // 2026-12-13 用户嫌胶囊太大：缩小一档。胶囊 32、进度条和圆按钮 40（内部 ±10 胶囊同为 32）
    static let chipHeight: CGFloat = 32
    static let barHeight: CGFloat = 40
    static let textSize: CGFloat = 12
    static let gap: CGFloat = 6

    private func langName(_ code: String) -> String {
        ["zh-Hans": "简体中文", "zh-Hant": "繁体中文", "en": "英语", "ja": "日语", "ko": "韩语"][code] ?? code
    }

    private var applyAllPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("把当前设置用于所有书？").font(Ink.headline)
            Text("画质增强、裁边、滤镜、漫画上色、翻译和双页会成为每本书的默认值。其他书单独保存的这些设置会被清除。")
                .font(Ink.sub).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button {
                ReaderConfigStore.saveGlobal(cfg); ReaderConfigStore.clearAllBooks()
                bookHasOwn = false; confirmApplyAll = false
            } label: {
                Text("应用到所有书").font(Ink.headline).frame(maxWidth: .infinity).frame(height: Self.barHeight)
            }
            .buttonStyle(.plain).nativeGlass(Capsule(), active: true)
        }
        .padding(16).frame(width: 260)
        .environment(\.colorScheme, .dark)
    }

    // MARK: 二级选项条（滤镜）

    private func optionStrip(_ bar: OptionBar) -> some View {
        HStack(spacing: Self.gap) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Self.gap) {
                    switch bar {
                    case .filter:
                        ForEach(ReaderFilter.allCases) { f in
                            optionPill(f.rawValue, f.icon, on: cfg.filter == f) { cfg.filter = f }
                        }
                    }
                }
                .padding(.horizontal, 4)
            }
            Button { withAnimation(.snappy) { optionBar = nil } } label: {
                Image(systemName: "xmark").font(Ink.caption.weight(.semibold))
                    .frame(width: Self.chipHeight, height: Self.chipHeight).nativeGlass(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(4).frame(height: Self.barHeight)
        .nativeGlass(Capsule())
    }

    private func optionPill(_ t: String, _ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: { chipLabel(t, icon, on: on, fill: false) }.buttonStyle(.plain)
    }

    // MARK: 翻译设置（底部弹出）

    private var translateSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Toggle(isOn: Binding(get: { cfg.translate != .off },
                                         set: { cfg.translate = $0 ? engine : .off })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开启漫画自动翻译").font(Ink.headline)
                            Text("识别画面文字，把译文贴回气泡").font(Ink.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tint(.white.opacity(0.85))
                    .padding(14).nativeGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    gridSection("翻译方式", [("local", "本地离线"), ("ai", "AI 翻译")],
                                selected: engine == .ai ? "ai" : "local") { v in
                        engine = v == "ai" ? .ai : .local
                        if cfg.translate != .off { cfg.translate = engine }
                    }
                    gridSection("原文语言", [("auto", "自动"), ("ja", "日语"), ("ko", "韩语"), ("en", "英语")],
                                selected: cfg.sourceLang) { cfg.sourceLang = $0 }
                    gridSection("译成", [("zh-Hans", "简体中文"), ("zh-Hant", "繁体中文"), ("en", "英语"), ("ja", "日语"), ("ko", "韩语")],
                                selected: cfg.targetLang) { cfg.targetLang = $0 }

                    Text(engine.footer).font(Ink.caption).foregroundStyle(.secondary)
                    if engine == .ai {
                        NavigationLink { AISettingsView() } label: {
                            HStack { Text("AI 服务设置").font(Ink.body); Spacer(); Image(systemName: "chevron.right").font(Ink.caption) }
                                .padding(.horizontal, 16).frame(height: Self.barHeight + 4)
                                .nativeGlass(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .navigationTitle("AI 漫画翻译").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showTranslate = false } } }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    /// 网格选项（3 列），选中的是更亮的玻璃
    private func gridSection(_ title: String, _ items: [(String, String)], selected: String,
                             onPick: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Ink.sub).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: 3), spacing: Self.gap) {
                ForEach(items, id: \.0) { v, label in
                    Button { withAnimation(.snappy) { onPick(v) } } label: {
                        HStack(spacing: 4) {
                            Text(label).font(Ink.sub.weight(.medium))
                            if v == selected { Image(systemName: "checkmark").font(Ink.tiny) }
                        }
                        .frame(maxWidth: .infinity).frame(height: Self.barHeight - 4)
                        .foregroundStyle(v == selected ? .white : .white.opacity(0.75))
                        .nativeGlass(Capsule(), active: v == selected)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: 自动巡航（底部弹出）

    private var cruiseSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("每页停留多久，到时间自动翻到下一页；读到本话结尾会接着下一话。")
                    .font(Ink.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: 3), spacing: Self.gap) {
                    ForEach([(5, "快速"), (15, "标准"), (30, "慢读"), (60, "细看"), (120, "条漫"), (300, "长页")], id: \.0) { sec, note in
                        Button { withAnimation(.snappy) { cruiseSeconds = sec } } label: {
                            VStack(spacing: 2) {
                                Text("\(sec) 秒").font(Ink.headline.monospacedDigit())
                                Text(note).font(Ink.tiny).foregroundStyle(.white.opacity(0.6))
                            }
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .nativeGlass(RoundedRectangle(cornerRadius: 14, style: .continuous), active: cruiseSeconds == sec)
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    Text("微调时长").font(Ink.body)
                    Spacer()
                    Button { cruiseSeconds = max(1, cruiseSeconds - 1) } label: {
                        Image(systemName: "minus").frame(width: Self.chipHeight, height: Self.chipHeight).nativeGlass(Circle())
                    }.buttonStyle(.plain)
                    Text("\(cruiseSeconds) 秒").font(Ink.headline.monospacedDigit()).frame(minWidth: 56)
                    Button { cruiseSeconds = min(600, cruiseSeconds + 1) } label: {
                        Image(systemName: "plus").frame(width: Self.chipHeight, height: Self.chipHeight).nativeGlass(Circle())
                    }.buttonStyle(.plain)
                }
                Button { startCruise() } label: {
                    Label("以 \(cruiseSeconds) 秒开始巡航", systemImage: "play.fill")
                        .font(Ink.headline).frame(maxWidth: .infinity).frame(height: 48)
                        .nativeGlass(Capsule(), active: true)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("自动巡航").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showCruise = false } } }
        }
        .presentationDetents([.medium])
        .preferredColorScheme(.dark)
    }

    /// tag：开关类芯片已开时尾部显示「ON」小胶囊（位置一直预留，开关时芯片和文字都不跳）；模式三选一不显示
    private func chip(_ t: String, _ icon: String, on: Bool, tag: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) { chipLabel(t, icon, on: on, tag: tag) }.buttonStyle(.plain)
    }
    // 1.23.262 照参考视频的开关样式，颜色用墨与纸自己的朱红：
    // 未开 = 深灰半透明底 + 白字图标；已开 = 朱红淡色填充 + 1pt 朱红描边 + 朱红文字 +「ON」胶囊
    private func chipLabel(_ t: String, _ icon: String, on: Bool, trailing: String? = nil, fill: Bool = true, tag: Bool = false) -> some View {
        HStack(spacing: tag ? 3 : 4) {
            Image(systemName: icon).font(.system(size: Self.textSize))
            Text(t).font(.system(size: Self.textSize, weight: .medium)).lineLimit(1).minimumScaleFactor(0.65)
            if tag { ChipOnTag().opacity(on ? 1 : 0) }
            if let trailing { Image(systemName: trailing).font(.system(size: 10, weight: .semibold)) }
        }
        .foregroundStyle(on ? Self.chipAccentText : .white)
        .padding(.horizontal, fill ? 5 : 14)
        .frame(maxWidth: fill ? .infinity : nil).frame(height: Self.chipHeight)
        .background { Capsule().fill(Self.chipOffFill).overlay(Capsule().fill(on ? Self.chipOnFill : Color.clear)) }
        .overlay(Capsule().strokeBorder(on ? Ink.seal : Color.white.opacity(0.08), lineWidth: 1))
        .contentShape(Capsule().inset(by: -6))
        .animation(.easeOut(duration: 0.15), value: on)
    }

    // 芯片配色（墨与纸 accent = Ink.seal 朱红；文字在深底上提亮一点保证看得清）
    static let chipOffFill = Color(white: 0.16).opacity(0.78)
    static let chipOnFill = Ink.seal.opacity(0.22)
    static let chipAccentText = Ink.seal.mix(with: .white, by: 0.28)

    private var chapterSheet: some View {
        NavigationStack {
            List(book.chapters) { ch in
                Button { chapterIndex = ch.index; page = 0; showChapters = false } label: {
                    HStack {
                        Text(ch.title).foregroundStyle(Ink.ink)
                        Spacer()
                        Text("\(ch.pages.count)页").font(Ink.caption).foregroundStyle(Ink.muted)
                        if ch.index == chapterIndex { Text("正在读").font(Ink.caption).foregroundStyle(Ink.seal) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("目录 · 共\(book.chapters.count)话")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}
/// 小缩略图（进度条预览用），后台解码、缩到 300px
struct PageThumb: View {
    let page: PageItem
    @State private var img: UIImage?
    var body: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let img { Image(uiImage: img).resizable().scaledToFit() } else { ProgressView().tint(.white) }
        }
        .task(id: page) {
            let item = page
            img = await MYZDrive.thumb(item)   // 1.23.250 网盘页等下载；后台解码、缩到 300px 不变
        }
    }
}

// MARK: - 我的

struct MeView: View {
    @Environment(Library.self) private var library
    @AppStorage("readMode") private var mode: ReadMode = .manga
    @AppStorage("autoMatch") private var autoMatch = true
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    Text("读").font(.system(size: 26, weight: .semibold)).foregroundStyle(Ink.paper)
                        .frame(width: 64, height: 64).background(Ink.ink, in: Circle())
                    VStack(alignment: .leading, spacing: 6) {
                        Text("我的书库").font(Ink.title).foregroundStyle(Ink.ink)
                        Text("\(library.books.count) 本 · 在读 \(library.reading.count) · 收藏 \(library.favorited.count)")
                            .font(Ink.body).foregroundStyle(Ink.muted)
                    }
                }
                .padding(.top, 20)

                group {
                    row("默认阅读模式") {
                        Picker("", selection: $mode) {
                            ForEach(ReadMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented).frame(width: 170)
                    }
                    Divider().overlay(Ink.line)
                    link("AI 上色", value: MYZModels.shared.state(.colorize) == .ready ? "模型已就绪" : "未下载模型") { ColorServiceView() }
                    Divider().overlay(Ink.line)
                    link("AI 翻译服务", value: "") { AISettingsView() }
                    Divider().overlay(Ink.line)
                    row("导入时联网匹配封面简介") { Toggle("", isOn: $autoMatch).labelsHidden().tint(Ink.seal) }
                }

                group {
                    link("WebDAV 服务器", value: "\(DAVServers.shared.list.count) 个") { WebDAVServersView() }
                    Divider().overlay(Ink.line)
                    row("书库占用") { Text(library.totalBytes.fileSizeText).foregroundStyle(Ink.muted) }
                    Divider().overlay(Ink.line)
                    Button { confirmClear = true } label: {
                        row("清除阅读记录") { Image(systemName: "trash").foregroundStyle(Ink.seal) }
                            .foregroundStyle(Ink.seal)
                    }
                    .buttonStyle(.plain)
                }

                Text("支持 ZIP / CBZ · RAR / CBR · EPUB · PDF · 图片文件夹\n共享文件夹：文件 › 我的 iPhone › 漫画")
                    .font(Ink.caption).foregroundStyle(Ink.muted).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                Text("墨与纸 · 漫画导入阅读 · 版本 2.0").font(Ink.caption).foregroundStyle(Ink.muted).frame(maxWidth: .infinity)
            }
            .padding(20)
        }
        .background(AmbientBackground(book: library.lastRead))
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("确定清除所有阅读记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { withAnimation { library.clearProgress() } }
        } message: { Text("导入的漫画会保留。") }
    }

    private func group<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) { c() }.glass(18)
    }

    private func row<T: View>(_ title: String, @ViewBuilder trailing: () -> T) -> some View {
        HStack { Text(title).foregroundStyle(Ink.ink); Spacer(); trailing() }
            .padding(.horizontal, 16).frame(minHeight: 54)
    }

    private func link<D: View>(_ title: String, value: String, @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink(destination: destination) {
            row(title) {
                Text(value).foregroundStyle(Ink.muted)
                Image(systemName: "chevron.right").font(Ink.sub).foregroundStyle(Ink.muted.opacity(0.6))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#Preview { MYZRootView().environment(Library()) }


/// 阅读器芯片尾部「ON」小胶囊（1.23.262）
struct ChipOnTag: View {
    var body: some View {
        Text("ON").font(.system(size: 8, weight: .bold)).foregroundStyle(ReaderView.chipAccentText)
            .padding(.horizontal, 3).frame(height: 13)
            .background(Ink.seal.opacity(0.3), in: Capsule())
            .fixedSize()
    }
}

// MARK: - 阅读器原生玻璃
// 阅读器工具栏用苹果原生 Liquid Glass（iOS 26 的 glassEffect），选中态是更亮的玻璃，不加颜色。
// iOS 17–25 退回系统材质。需要 Xcode 26 SDK 编译。
extension View {
    @ViewBuilder
    func nativeGlass<S: Shape>(_ shape: S, active: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(active ? .regular.tint(.white.opacity(0.28)).interactive() : .regular.interactive(), in: shape)
        } else {
            self.background(active ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.ultraThinMaterial), in: shape)
                .overlay(shape.stroke(.white.opacity(active ? 0.4 : 0.14), lineWidth: 0.8))
        }
    }
}


// MARK: - 阅读设置（按书记住）

/// 阅读器画面设置。每本书改过就单独存一份；「应用到所有书」把它设为默认并清掉各书单独存的。
struct ReaderConfig: Codable, Equatable {
    var enhance = false
    var autoCrop = true
    var colorize = false          // 1.23.256 ColorUNet-Manga 上色开关（替代 colorStyle 画风）
    var filter: ReaderFilter = .original
    var translate: TranslateMode = .off
    var sourceLang = "auto"
    var targetLang = "zh-Hans"
    var doublePage = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enhance, autoCrop, colorize, colorStyle, filter, translate, sourceLang, targetLang, doublePage
    }

    /// 缺的键用默认值；旧版存的 colorStyle（"原图" / "赛璐璐" / "水彩" / "厚涂" / "复古印刷"）迁移成开 / 关
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enhance = try c.decodeIfPresent(Bool.self, forKey: .enhance) ?? false
        autoCrop = try c.decodeIfPresent(Bool.self, forKey: .autoCrop) ?? true
        if let on = try? c.decodeIfPresent(Bool.self, forKey: .colorize) {
            colorize = on
        } else {
            colorize = ReaderConfig.legacyColorOn((try? c.decodeIfPresent(String.self, forKey: .colorStyle)) ?? nil)
        }
        filter = (try? c.decodeIfPresent(ReaderFilter.self, forKey: .filter)) ?? .original
        translate = (try? c.decodeIfPresent(TranslateMode.self, forKey: .translate)) ?? .off
        sourceLang = try c.decodeIfPresent(String.self, forKey: .sourceLang) ?? "auto"
        targetLang = try c.decodeIfPresent(String.self, forKey: .targetLang) ?? "zh-Hans"
        doublePage = try c.decodeIfPresent(Bool.self, forKey: .doublePage) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enhance, forKey: .enhance)
        try c.encode(autoCrop, forKey: .autoCrop)
        try c.encode(colorize, forKey: .colorize)
        try c.encode(filter, forKey: .filter)
        try c.encode(translate, forKey: .translate)
        try c.encode(sourceLang, forKey: .sourceLang)
        try c.encode(targetLang, forKey: .targetLang)
        try c.encode(doublePage, forKey: .doublePage)
    }

    static func legacyColorOn(_ style: String?) -> Bool {
        guard let style, !style.isEmpty else { return false }
        return style != "原图"
    }
}
extension TranslateMode: Codable {}

enum ReaderConfigStore {
    private static let globalKey = "reader.defaults"
    private static let bookPrefix = "reader.book."
    private static var ud: UserDefaults { .standard }

    static func global() -> ReaderConfig {
        if let d = ud.data(forKey: globalKey), let c = try? JSONDecoder().decode(ReaderConfig.self, from: d) { return c }
        // 第一次：从旧版的单项设置迁移过来
        var c = ReaderConfig()
        if ud.object(forKey: "enhance") != nil { c.enhance = ud.bool(forKey: "enhance") }
        if ud.object(forKey: "autoCrop") != nil { c.autoCrop = ud.bool(forKey: "autoCrop") }
        if let v = ud.string(forKey: "colorStyle") { c.colorize = ReaderConfig.legacyColorOn(v) }
        if let v = ud.string(forKey: "targetLang") { c.targetLang = v }
        if ud.object(forKey: "doublePage") != nil { c.doublePage = ud.bool(forKey: "doublePage") }
        return c
    }
    static func saveGlobal(_ c: ReaderConfig) { ud.set(try? JSONEncoder().encode(c), forKey: globalKey) }

    static func book(_ id: UUID) -> ReaderConfig? {
        guard let d = ud.data(forKey: bookPrefix + id.uuidString) else { return nil }
        return try? JSONDecoder().decode(ReaderConfig.self, from: d)
    }
    static func saveBook(_ id: UUID, _ c: ReaderConfig) { ud.set(try? JSONEncoder().encode(c), forKey: bookPrefix + id.uuidString) }
    static func clearBook(_ id: UUID) { ud.removeObject(forKey: bookPrefix + id.uuidString) }
    static func clearAllBooks() {
        for k in ud.dictionaryRepresentation().keys where k.hasPrefix(bookPrefix) { ud.removeObject(forKey: k) }
    }
}

// MARK: - 滤镜（本机实时，不联网、不跑模型）

enum ReaderFilter: String, CaseIterable, Identifiable, Codable {
    case original = "原始", ink = "纯正墨感", deyellow = "智能去黄", warm = "暖色护眼", night = "暗夜柔光", eink = "电子墨水"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .original: "circle.slash"
        case .ink:      "drop.fill"
        case .deyellow: "wand.and.stars"
        case .warm:     "sun.max"
        case .night:    "moon"
        case .eink:     "doc.plaintext"
        }
    }
}

extension View {
    /// 用 SwiftUI 自带的颜色调整实现，GPU 实时渲染，翻页不卡
    @ViewBuilder
    func readerFilter(_ f: ReaderFilter) -> some View {
        switch f {
        case .original: self
        case .ink:      self.grayscale(1).contrast(1.35)                         // 黑更黑、灰阶更干净
        case .deyellow: self.saturation(0).brightness(0.04).contrast(1.12)       // 去掉扫描纸发黄
        case .warm:     self.colorMultiply(Color(red: 1.0, green: 0.93, blue: 0.80)) // 降蓝光
        case .night:    self.grayscale(1).colorInvert().brightness(-0.06).contrast(0.92) // 黑底白字，夜里不刺眼
        case .eink:     self.grayscale(1).contrast(1.7).brightness(0.05)         // 像墨水屏的高对比
        }
    }
}
