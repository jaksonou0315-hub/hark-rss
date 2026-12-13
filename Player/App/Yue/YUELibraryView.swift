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
            : base.filter { $0.title.contains(query) || $0.author.contains(query) }
    }

    var body: some View {
        Group {
            if isPad {
                NavigationSplitView {
                    sidebar
                } detail: {
                    NavigationStack { content }
                }
            } else {
                // iPhone：仿 Apple 图书 —— 「主页」+「书库」两个标签
                TabView(selection: $tab) {
                    NavigationStack { home }
                        .tabItem { Label("主页", systemImage: "house.fill") }
                        .tag(0)
                    NavigationStack { content }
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
            ScrollView {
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
                .padding(.horizontal, isPad ? 32 : 20).padding(.bottom, 40)
            }
            .navigationTitle(isPad ? (shelf ?? .all).rawValue : "书库")
            // 从「文件」或其他 App 拖 TXT / EPUB / PDF 到书架即可导入（iPad 分屏好用）
            .dropDestination(for: URL.self) { urls, _ in
                let ok = urls.filter { YUELibrary.isSupported($0) }
                library.importBooks(ok)
                return !ok.isEmpty
            }
            .searchable(text: $query, prompt: "书名或作者")
            .toolbar {
                Menu {
                    Button { importing = true } label: { Label("从「文件」导入", systemImage: "folder") }
                    Button { showWiFi = true } label: { Label("Wi‑Fi 传书", systemImage: "wifi") }
                    Divider()
                    Toggle(isOn: $autoFetchMetadata) { Label("导入后联网补全封面与简介", systemImage: "sparkles") }
                } label: { Image(systemName: "plus") }
            }
            .navigationDestination(for: YUEBook.self) { YUEBookDetailView(book: $0, onRead: { reading = $0 }) }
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
        .navigationTitle("主页")
        .navigationDestination(for: YUEBook.self) { YUEBookDetailView(book: $0, onRead: { homeReading = $0 }) }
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
                            NavigationLink(value: b) {
                                VStack(alignment: .leading, spacing: 6) {
                                    YUECover(book: b).aspectRatio(0.69, contentMode: .fit)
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
                    Button { homeReading = b } label: {
                        Text("继续").font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 22).padding(.vertical, 8)
                            .background(Color.bookAccent(b), in: Capsule()).foregroundStyle(.white)
                    }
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
        LazyVGrid(columns: [GridItem(.adaptive(minimum: isPad ? 140 : 100), spacing: isPad ? 28 : 18)], spacing: isPad ? 30 : 22) {
            ForEach(shown) { b in
                NavigationLink(value: b) {
                    VStack(alignment: .leading, spacing: 8) {
                        YUECover(book: b).aspectRatio(0.69, contentMode: .fit)
                        Text(b.title).font(.subheadline.weight(.medium)).lineLimit(1)
                        Text(percentText(b)).font(.caption).foregroundStyle(.secondary)
                    }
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
                NavigationLink(value: b) {
                    HStack(spacing: 14) {
                        YUECover(book: b).frame(width: 44, height: 64)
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
