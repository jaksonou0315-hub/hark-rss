import SwiftUI

// 771 详情颜色对齐769色板（EbookInk750改等值：底#F6EDE0/卡#FBF4E9/主字#3B2A20/副字#8A7663/棕#9A6A45/格#F3E7D7）。
// 1.23.751 电子书详情按用户 EbookDetail.zip 换样式（只改样式不加新功能）：
// 依赖 750 首页 EbookInk750/EbookSize750/EbookText750/S750/card750/ProgressBar750，
// 不重复定义；符号防撞加 751 后缀（EbookDetailView→EbookDetailView751，
// ChapterTitle→ChapterTitle751，Chip/DetailHeader/CircleButton/ScrollOffsetKey 同）。
// 只删旧详情页文件 BookDetailView.swift（735）；书模型/阅读器/EPUB 解析/收藏/进度不动。
// 不含频道底栏（进页藏现有底栏、离页恢复，同 735）；字号锁定 dynamicTypeSize(.large)；
// 390 设计宽等比缩放。真实数据：无评分/出版时间/译者不造假，信息行只显真实字段，
// 编辑走现有 YUEEditBookInfoView，目录点章直达+查看全部展开，收藏/继续/移除真接，
// 作者页链接保留，去分享按钮。章节名 ChapterTitle751 清洗只改显示不改数据。

// MARK: - 章节标题清洗（用户 ChapterTitle.swift 原样，改名防撞）
enum ChapterTitle751 {
    private static let num = "[0-9０-９零〇一二三四五六七八九十百千万两]+"
    private static let junkChars   = re("[\\x{FFFD}\\x{200B}-\\x{200F}\\x{FEFF}\\x{3000}]")
    private static let controlChars = re("[\\x{0000}-\\x{001F}\\x{007F}\\x{E000}-\\x{F8FF}]")
    private static let siteTag     = re("[【\\[（(][^】\\]）)]*(?:网|下载|txt|小说|书屋|首发|整理|www|com)[^】\\]）)]*[】\\]）)]", caseInsensitive: true)
    private static let url         = re("(?:https?://)?(?:www\\.)?[A-Za-z0-9-]+\\.(?:com|net|org|cc|cn|la|info|me|tw)\\S*", caseInsensitive: true)
    private static let backtickMark = re("[\\x{4E00}-\\x{9FFF}]?(?:[`´][\\x{4E00}-\\x{9FFF}])+[\\]】)）]?[、，,.:：\\s]*")
    private static let chapterNo   = re("第\(num)[章节回卷集部篇]")
    private static let junkPrefix  = re("[`\\]】\\[【]|网|www|txt|下载|书|小说", caseInsensitive: true)
    private static let edgePunct   = re("^[\\s、，,.:：\\-_|]+|[\\s、，,.:：\\-_|]+$")
    private static let multiSpace  = re("\\s{2,}")

    static func clean(_ raw: String) -> String {
        var s = raw
        s = replace(junkChars, in: s, with: " ")
        s = replace(controlChars, in: s, with: "")
        s = replace(siteTag, in: s, with: "")
        s = replace(url, in: s, with: "")
        s = replace(backtickMark, in: s, with: "")
        if let m = chapterNo.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let r = Range(m.range, in: s), r.lowerBound > s.startIndex {
            let prefix = String(s[..<r.lowerBound])
            if junkPrefix.firstMatch(in: prefix, range: NSRange(prefix.startIndex..., in: prefix)) != nil {
                s = String(s[r.lowerBound...])
            }
        }
        s = replace(edgePunct, in: s, with: "")
        s = replace(multiSpace, in: s, with: " ")
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? trimmed : s
    }

    private static func re(_ p: String, caseInsensitive: Bool = false) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p, options: caseInsensitive ? [.caseInsensitive] : [])
    }
    private static func replace(_ r: NSRegularExpression, in s: String, with t: String) -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }
}

// MARK: - 详情页（原 EbookDetailView，数据换真实 YUEBook）
struct EbookDetailView751: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    let book: YUEBook
    var onRead: (YUEBook) -> Void

    @State private var introExpanded = false
    @State private var tocExpanded = false
    @State private var showOptions = false
    @State private var showEdit = false
    @State private var coverImg: UIImage?
    @State private var heldBottomHide = false   // 本页是否已 acquire 藏底栏（引用计数配对）
    @State private var fileSize751: String?     // 文件大小后台算好缓存，不在 body 里同步遍历目录
    @State private var openingChapter937 = false   // 937 点章预打开中（防连点/进度先清）
    @State private var openChapterError937: String?   // 937 点章打开失败明说，进度不动
    private let previewChapterCount = 3

    private var current: YUEBook { library.books.first { $0.id == book.id } ?? book }
    private var pct: Double { min(1, max(0, library.percent(of: current))) }
    private var percent: Int { Int((pct * 100).rounded()) }

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var openChapterErrorBinding958: Binding<Bool> {
        Binding<Bool>(get: { openChapterError937 != nil }, set: { if !$0 { openChapterError937 = nil } })
    }

    var body: some View {
        let b = current
        ZStack(alignment: .bottom) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: S750(24)) {
                    header(b)
                    introCard(b)
                    progressCard(b)
                    infoSection(b)
                    chapterSection(b)
                }
                // 798 底部留白改 studyChrome contentMargins 110（原 padding S750(120)，
                // 390 宽 -10、440 宽约 -25；本页自带底部收藏/继续条高约 S750(76)，
                // 末项仍在其上方约 24 不被压）
                .frame(maxWidth: 640, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            // 798 头图模糊封面仍铺到屏顶，只让 ScrollView 忽略顶安全区；
            // studyChrome 顶栏 overlay 落在 ZStack 安全区内（安全区顶+8），不钻状态栏
            .ignoresSafeArea(edges: .top)
            .background(EbookInk750.bg.ignoresSafeArea())

            bottomBar(b)
        }
        // 798 顶栏套 StudyChrome：返回 + 三点（原底部菜单 sheet 触发钮经 menuButton
        // 接入，菜单内容/动作/呈现不变，不改系统 Menu）；书名标题在 header 内容区
        // 与封面同排，不套 StudyHeaderTitle 居中大标题。原滚动渐变衬底随旧顶栏删除，
        // 框架顶栏无衬底、玻璃钮自带。contentMargins 110 + 隐藏导航栏 + 字号锁定在此。
        .studyChrome(onBack: { dismiss() },
                     menuButton: AnyView(
                        GlassCircleButton(systemName: "ellipsis") { showOptions = true }
                            .accessibilityLabel("更多")))
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .tabBar)   // 799 详情页藏系统底栏（同影视 DetailView；734 计数器口径不变）
        .hidesPadBar979()   // 979 iPad 胶囊同藏
        .preferredColorScheme(.light)
        .onAppear {
            if !heldBottomHide { YUEBottomHide734.shared.acquire(); heldBottomHide = true }
        }
        .onDisappear {
            // 嵌套详情/作者页多层 acquire，逐层 release，计数归零才恢复频道底栏，
            // 不再一层 disappear 就把底栏放出来悬在上层页下
            if heldBottomHide { YUEBottomHide734.shared.release(); heldBottomHide = false }
        }
        .task(id: b.coverURL?.path) {
            coverImg = YUECoverArt.cachedImage(for: b)
            if coverImg == nil { coverImg = await YUECoverArt.loadImage(for: b) }
        }
        .sheet(isPresented: $showOptions) {
            // 三点菜单走 623 fit（高度贴内容），不再手写 330 定高
            optionsSheet(b)
                .contentMargins(.bottom, 0, for: .scrollContent)   // 820 sheet 不继承 studyChrome 底 110
                .sheetSize623(.fit) { EbookMenuBg777() }   // 777 三点菜单统一图三纸纹暖米底（原灰毛玻璃底不匹配）
        }
        .sheet(isPresented: $showEdit) {
            YUEEditBookInfoView(book: current).environmentObject(library)
                .contentMargins(.bottom, 0, for: .scrollContent)   // 820 编辑 sheet 清宿主 110（其内键盘边距自设不受影响）
                .dynamicTypeSize(.large).sheetSize623(.large)
        }
        .task(id: b.id) { await loadFileSize751(b) }
        .alert("打开失败", isPresented: openChapterErrorBinding958) {
            Button("好") { openChapterError937 = nil }
        } message: {
            Text(openChapterError937 ?? "")
        }
    }

    /// 937 桥接占位书（网盘书还没打开解析）章节为空不是「共 0 章」：
    /// 文案明说打开后解析，不误导成空书/没目录
    private func isUnparsedBridge937(_ b: YUEBook) -> Bool {
        b.chapters.isEmpty && YUEBridge.isBridged(b.id)
    }
    private func chapterCountText937(_ b: YUEBook) -> String {
        if isUnparsedBridge937(b) { return "打开后解析目录" }
        return b.format == .pdf ? "共 \(b.pageCount ?? 0) 页" : "共 \(b.chapters.count) 章"
    }

    // MARK: 顶部：模糊封面背景 + 封面 + 书名
    private func header(_ b: YUEBook) -> some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { geo in
                ZStack {
                    Group {
                        if let img = coverImg {
                            Image(uiImage: img).resizable().scaledToFill()
                        } else {
                            EbookInk750.tile
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .blur(radius: S750(30))
                    .clipped()
                    EbookInk750.bg.opacity(0.55)
                    LinearGradient(colors: [EbookInk750.bg.opacity(0), EbookInk750.bg],
                                   startPoint: .center, endPoint: .bottom)
                }
            }
            .frame(height: S750(330))

            HStack(alignment: .bottom, spacing: S750(18)) {
                BookCover750(book: b, size: CGSize(width: S750(120), height: S750(176)))
                    .shadow(color: EbookInk750.shadow, radius: S750(14), y: S750(8))
                VStack(alignment: .leading, spacing: S750(8)) {
                    Text(b.title)
                        .font(.system(size: S750(24), weight: .bold, design: .serif))
                        .foregroundStyle(EbookInk750.primary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    authorLine(b)
                    HStack(spacing: S750(6)) {
                        Chip751(text: b.format.displayName)
                        Chip751(text: "已读 \(percent)%")
                        Chip751(text: chapterCountText937(b))
                    }
                    .padding(.top, S750(4))
                }
                .padding(.bottom, S750(4))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, EbookSize750.margin)
        }
    }

    @ViewBuilder private func authorLine(_ b: YUEBook) -> some View {
        let author = b.author.trimmingCharacters(in: .whitespacesAndNewlines)
        if !author.isEmpty {
            let names = YUEZhFold.people(b.author)
            if names.count == 1 {
                NavigationLink(value: YUEAuthorRoute(name: names[0])) {
                    HStack(spacing: S750(2)) {
                        Text(author)
                        Image(systemName: "chevron.right").font(.system(size: S750(10), weight: .semibold))
                    }
                    .font(.system(size: S750(15), weight: .medium))
                    .foregroundStyle(EbookInk750.secondary)
                    .lineLimit(1)
                }
                .buttonStyle(.plain)
            } else {
                Text(author)
                    .font(.system(size: S750(15), weight: .medium))
                    .foregroundStyle(EbookInk750.secondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: 简介（无简介退开篇节选并标注，不冒充简介）
    private func introCard(_ b: YUEBook) -> some View {
        let hasSummary = !(b.summary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let text = summaryText(b)
        return VStack(alignment: .leading, spacing: S750(8)) {
            if !text.isEmpty {
                Text(hasSummary ? "简介" : "开篇节选")
                    .font(.system(size: S750(13), weight: .semibold))
                    .foregroundStyle(EbookInk750.accent)
            }
            Text(text.isEmpty ? "暂无简介，可在编辑信息里联网补全。" : text)
                .font(.system(size: S750(15)))
                .foregroundStyle(EbookInk750.primary)
                .lineSpacing(S750(5))
                .lineLimit(introExpanded ? nil : 3)
                .frame(maxWidth: .infinity, alignment: .leading)
            if text.count > 60 {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { introExpanded.toggle() }
                } label: {
                    HStack(spacing: S750(4)) {
                        Text(introExpanded ? "收起" : "展开")
                        Image(systemName: introExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: S750(11), weight: .semibold))
                    }
                    .font(.system(size: S750(14), weight: .medium))
                    .foregroundStyle(EbookInk750.accent)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(S750(16))
        .card750(radius: S750(18))
        .padding(.horizontal, EbookSize750.margin)
    }

    private func summaryText(_ b: YUEBook) -> String {
        if let s = b.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
        for chapter in b.chapters where chapter.text.count >= 40 {
            let flat = chapter.text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                .joined(separator: " ")
            return flat.count > 300 ? String(flat.prefix(300)) + "…" : flat
        }
        return ""
    }

    // MARK: 阅读进度
    private func progressCard(_ b: YUEBook) -> some View {
        VStack(alignment: .leading, spacing: S750(10)) {
            HStack(alignment: .firstTextBaseline) {
                Text("已读 \(percent)%")
                    .font(.system(size: S750(16), weight: .semibold))
                    .foregroundStyle(EbookInk750.primary)
                Spacer()
                Text(pct >= 0.999 ? "已读完" : "还剩约 \(durationText(library.minutesLeft(of: b)))")
                    .font(EbookText750.meta)
                    .foregroundStyle(EbookInk750.secondary)
            }
            ProgressBar750(value: pct)
        }
        .padding(S750(16))
        .card750(radius: S750(18))
        .padding(.horizontal, EbookSize750.margin)
    }

    private func durationText(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) 小时" : "\(minutes / 60) 小时 \(rest) 分"
    }

    // MARK: 图书信息（真实字段，无出版时间不造）
    private func infoSection(_ b: YUEBook) -> some View {
        let rows: [(String, String)] = [
            ("书名", b.title),
            ("作者", b.author),
            ("出版社", b.publisher ?? ""),
            ("格式", b.format.displayName),
            ("文件大小", fileSize751 ?? "计算中…"),
            ("加入时间", b.addedAt.formatted(date: .abbreviated, time: .omitted))
        ]
        return VStack(alignment: .leading, spacing: S750(10)) {
            DetailHeader751(title: "图书信息", trailing: "编辑信息") { showEdit = true }
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(row.0)
                            .font(.system(size: S750(14)))
                            .foregroundStyle(EbookInk750.secondary)
                            .frame(width: S750(84), alignment: .leading)
                        Text(row.1.isEmpty ? "—" : row.1)
                            .font(.system(size: S750(14), weight: .medium))
                            .foregroundStyle(EbookInk750.primary)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, S750(9))
                    if i < rows.count - 1 { Divider().overlay(EbookInk750.border) }
                }
            }
            .padding(.horizontal, EbookSize750.margin)
        }
    }

    /// 文件大小：后台遍历书目录算一次缓存到 State，body 只读缓存（原 body 同步遍历，
    /// EPUB 解压目录文件多时每次重绘都卡）
    private func loadFileSize751(_ b: YUEBook) async {
        fileSize751 = nil
        let dir = b.directoryURL
        let text = await Task.detached(priority: .utility) { () -> String in
            let fm = FileManager.default
            var total: Int64 = 0
            if let en = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let url as URL in en {
                    total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                }
            }
            guard total > 0 else { return "" }
            return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        }.value
        guard !Task.isCancelled else { return }
        fileSize751 = text
    }

    // MARK: 目录（点章直达，查看全部展开）
    private func chapterSection(_ b: YUEBook) -> some View {
        let p = library.progress(of: b)
        let currentPos = currentChapterPos(b, p)
        let visible = tocExpanded ? Array(b.chapters.enumerated())
                                  : Array(b.chapters.enumerated().prefix(previewChapterCount))
        return VStack(alignment: .leading, spacing: S750(10)) {
            chapterHeader958(b)
            chapterList958(b, visible: visible, currentPos: currentPos, p: p)
        }
    }

    // 958 拆 chapterSection 避 swift-frontend 崩：目录头/列表原样搬出，布局/颜色/功能不变
    @ViewBuilder private func chapterHeader958(_ b: YUEBook) -> some View {
        // 937 目录展开钮：原「共 N 章 ›」是展开钮却看不出、≤3 章点了没反应；
        // 可展开时文案随状态（共 N 章/收起），不可展开只显文案不挂钮
        if b.chapters.count > previewChapterCount {
            DetailHeader751(title: "目录",
                            trailing: tocExpanded ? "收起" : chapterCountText937(b)) {
                withAnimation(.snappy) { tocExpanded.toggle() }
            }
        } else {
            DetailHeader751(title: "目录", trailing: chapterCountText937(b), action: nil)
        }
    }

    private func chapterList958(_ b: YUEBook, visible: [(offset: Int, element: YUEChapter)], currentPos: Int?, p: YUEProgress) -> some View {
        VStack(spacing: 0) {
            if b.chapters.isEmpty {
                Text(isUnparsedBridge937(b)
                     ? "这本书还没解析，点下方「开始阅读」打开后会自动生成目录。"
                     : "这本书没有目录，可点下方按钮开始阅读。")
                    .font(.system(size: S750(14)))
                    .foregroundStyle(EbookInk750.secondary)
                    .padding(.vertical, S750(11))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(visible, id: \.offset) { i, ch in
                    Button { openChapter(b, ch) } label: {
                        HStack(spacing: S750(8)) {
                            Text(ChapterTitle751.clean(ch.displayTitle491))
                                .font(.system(size: S750(15)))
                                .foregroundStyle(EbookInk750.primary)
                                .lineLimit(1)
                            Spacer(minLength: S750(8))
                            if i == currentPos, p.lastRead != nil {
                                HStack(spacing: S750(5)) {
                                    Circle().fill(EbookInk750.accent)
                                        .frame(width: S750(6), height: S750(6))
                                    Text("读到这里")
                                }
                                .font(.system(size: S750(13), weight: .medium))
                                .foregroundStyle(EbookInk750.accent)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: S750(12), weight: .semibold))
                                .foregroundStyle(EbookInk750.tertiary)
                        }
                        .padding(.vertical, S750(11))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(openingChapter937)   // 937 预打开中防连点多章
                    .opacity(openingChapter937 ? 0.55 : 1)
                    if i != visible.last?.offset { Divider().overlay(EbookInk750.border) }
                }
                if b.chapters.count > previewChapterCount {
                    Divider().overlay(EbookInk750.border)
                    Button { withAnimation(.snappy) { tocExpanded.toggle() } } label: {
                        Text(tocExpanded ? "收起章节" : "查看全部 \(b.chapters.count) 章")
                            .font(.system(size: S750(14), weight: .medium))
                            .foregroundStyle(EbookInk750.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, S750(12))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, EbookSize750.margin)
    }

    private func currentChapterPos(_ b: YUEBook, _ p: YUEProgress) -> Int? {
        guard p.lastRead != nil, !b.chapters.isEmpty else { return nil }
        if b.format == .pdf {
            var found: Int?
            for (i, c) in b.chapters.enumerated() where (c.pageIndex ?? 0) <= p.chapter { found = i }
            return found
        }
        if let i = b.chapters.firstIndex(where: { $0.id == p.chapter }) { return i }
        return min(max(p.chapter, 0), b.chapters.count - 1)
    }

    private func openChapter(_ b: YUEBook, _ c: YUEChapter) {
        // 937 点章先清进度修：原先写进度（offset 清零）再打开，网盘书下载/解析
        // 失败时人没进阅读器、原进度却已丢。需预打开的先真打开，成功才写进度
        // 并进阅读器；失败明说、进度原样保留。已解析本地书打开不会失败，直走。
        guard !openingChapter937 else { return }
        let target937 = b.format == .pdf ? (c.pageIndex ?? 0) : c.id
        if YUEBridge.needsOpen(b.id) {
            openingChapter937 = true
            Task { @MainActor in
                do {
                    _ = try await YUEBridge.open(b.id)
                    openingChapter937 = false
                    library.update(b, chapter: target937, offset: 0)
                    onRead(b)
                } catch {
                    openingChapter937 = false
                    openChapterError937 = "没能打开《\(b.title)》：\(error.localizedDescription)。阅读进度未改动，可检查网络后重试。"
                }
            }
        } else {
            library.update(b, chapter: target937, offset: 0)
            onRead(b)
        }
    }

    // MARK: 底部：收藏 + 继续阅读
    private func bottomBar(_ b: YUEBook) -> some View {
        HStack(spacing: S750(12)) {
            Button { library.toggleFavorite(b) } label: {
                VStack(spacing: S750(3)) {
                    Image(systemName: b.isFavorite ? "star.fill" : "star")
                        .font(.system(size: S750(20), weight: .medium))
                        .foregroundStyle(EbookInk750.accent)
                    Text(b.isFavorite ? "已收藏" : "收藏")
                        .font(.system(size: S750(11), weight: .medium))
                        .foregroundStyle(EbookInk750.secondary)
                }
                .frame(width: S750(64), height: S750(56))
                .background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: S750(18), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: S750(18), style: .continuous)
                    .strokeBorder(EbookInk750.border, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button { onRead(b) } label: {
                HStack(spacing: S750(8)) {
                    Image(systemName: "book")
                        .font(.system(size: S750(16), weight: .semibold))
                    Text(pct > 0 ? "继续阅读 · \(percent)%" : "开始阅读")
                        .font(.system(size: S750(17), weight: .semibold))
                }
                .foregroundStyle(EbookInk750.onAccent)
                .frame(maxWidth: .infinity)
                .frame(height: S750(56))
                .background(EbookInk750.accent, in: Capsule())
                .shadow(color: EbookInk750.accent.opacity(0.3), radius: S750(10), y: S750(4))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, EbookSize750.margin)
        .padding(.top, S750(12))
        .padding(.bottom, S750(8))
        .frame(maxWidth: 640)   // 978 详情底条封顶640居中与内容同宽（渐变衬底仍整宽），手机不变
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(colors: [EbookInk750.bg.opacity(0), EbookInk750.bg.opacity(0.95), EbookInk750.bg],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: 三点面板（编辑/收藏/移除真功能，同 735）
    private func optionsSheet(_ b: YUEBook) -> some View {
        // sheet 关闭后推页/弹新 sheet/退页都等关闭动画走完（0.45，同首页菜单口径），
        // 不与关闭同帧叠跑（原移除是关 sheet+删书+dismiss 同帧，竞态会丢退页或闪底栏）
        OptionsSheet751(book: b, cover: coverImg,
                        onEdit: { showOptions = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { showEdit = true } },
                        onFavorite: { showOptions = false; library.toggleFavorite(b) },
                        onRemove: { showOptions = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                                library.remove(b); dismiss()
                            } })
    }
}

private struct OptionsSheet751: View {
    let book: YUEBook
    let cover: UIImage?
    var onEdit: () -> Void
    var onFavorite: () -> Void
    var onRemove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemove = false

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Group {
                    if let c = cover { Image(uiImage: c).resizable().scaledToFill() }
                    else { Color.gray.opacity(0.2) }
                }
                .frame(width: 44, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title)
                        .font(.system(size: 17, weight: .bold, design: .serif))
                        .foregroundStyle(EbookInk750.primary).lineLimit(1)
                    Text(book.author).font(.system(size: 13))
                        .foregroundStyle(EbookInk750.secondary).lineLimit(1)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(EbookInk750.secondary)
                        .frame(width: 32, height: 32)
                        .background(Color.black.opacity(0.07), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 22)

            VStack(spacing: 0) {
                row751("pencil", "编辑书籍信息", action: onEdit)
                Divider().padding(.leading, 54).opacity(0.5)
                row751(book.isFavorite ? "star.fill" : "star",
                       book.isFavorite ? "取消收藏" : "收藏", action: onFavorite)
            }
            .background(EbookInk750.tile, in: RoundedRectangle(cornerRadius: 20, style: .continuous))   // 777 分组卡奶茶圆角20

            row751("trash", "从书架移除", tint: Color(red: 0.75, green: 0.22, blue: 0.17),
                   chevron: false) { confirmRemove = true }
                .background(EbookInk750.tile, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .dynamicTypeSize(.large)
        .confirmationDialog("从书架移除「\(book.title)」？", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("移除", role: .destructive, action: onRemove)
            Button("取消", role: .cancel) {}
        } message: {
            Text("只移出阅读库，不删除源文件。")
        }
    }

    private func row751(_ icon: String, _ title: String, tint: Color = EbookInk750.primary,
                        chevron: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 17))
                    .foregroundStyle(tint == EbookInk750.primary ? EbookInk750.accent : tint)
                    .frame(width: 24)
                Text(title).font(.system(size: 16)).foregroundStyle(tint)
                Spacer()
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(EbookInk750.secondary)
                }
            }
            .padding(.horizontal, 16).frame(minHeight: 56).contentShape(Rectangle())   // 777 行高56字16图标棕
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 小组件
private struct Chip751: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.system(size: S750(12), weight: .medium))
            .foregroundStyle(EbookInk750.secondary)
            .padding(.horizontal, S750(10))
            .frame(height: S750(26))
            .background(EbookInk750.tile, in: Capsule())
    }
}

private struct DetailHeader751: View {
    var title: String
    var trailing: String
    var action: (() -> Void)?   // 937 nil=纯文案不挂钮（目录不可展开时不做死钮）
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(EbookText750.section).foregroundStyle(EbookInk750.primary)
            Spacer()
            if let action {
                Button(action: action) {
                    HStack(spacing: S750(2)) {
                        Text(trailing)
                        Image(systemName: "chevron.right").font(.system(size: S750(11), weight: .semibold))
                    }
                    .font(.system(size: S750(14)))
                    .foregroundStyle(EbookInk750.tertiary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Text(trailing)
                    .font(.system(size: S750(14)))
                    .foregroundStyle(EbookInk750.tertiary)
            }
        }
        .padding(.horizontal, EbookSize750.margin)
    }
}

