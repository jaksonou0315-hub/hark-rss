import SwiftUI

// 1.23.735 电子书书籍详情按用户代码重做（新建 BookDetailView.swift）。
// 工程里漫画已有同名 struct BookDetailView（MYZComicApp），电子书结构体改名
// YUEBookDetailView735 防重名；旧 YUEBookDetailView.swift 已清空删除。
// 真实字段转换：无评分/出版时间/册数字段不造假（评分行隐藏、信息卡显加入时间）；
// 封面传原图 UIImage 顶部铺满；编辑走现有 YUEEditBookInfoView（相册/联网/网页查找
// 真功能全在里面）；加入书单无真实功能，三点面板改收藏真功能。

private enum DT735 {
    static let ink    = Color(red: 0.169, green: 0.129, blue: 0.094)
    static let sub    = Color(red: 0.420, green: 0.357, blue: 0.302)
    static let brown  = Color(red: 0.545, green: 0.353, blue: 0.235)
    static let brownL = Color(red: 0.604, green: 0.392, blue: 0.251)
    static let link   = Color(red: 0.455, green: 0.275, blue: 0.169)
    static let cream  = Color(red: 0.984, green: 0.961, blue: 0.918)
    static let group  = Color(red: 0.84, green: 0.77, blue: 0.66).opacity(0.35)
    static let danger = Color(red: 0.75, green: 0.22, blue: 0.17)
    static func song(_ s: CGFloat, _ w: Font.Weight = .bold) -> Font { .custom("Songti SC", size: s).weight(w) }
}

struct YUEBookDetailView735: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    let book: YUEBook
    var onRead: (YUEBook) -> Void

    @State private var expanded = false
    @State private var tocExpanded = false
    @State private var showOptions = false
    @State private var showEdit = false
    @State private var coverImg: UIImage?

    private var current: YUEBook { library.books.first { $0.id == book.id } ?? book }
    private var pct: Double { min(1, max(0, library.percent(of: current))) }

    var body: some View {
        let b = current
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(b)
                section("简介") { summaryCard(b) }
                section("目录", trailing: b.format == .pdf ? "共 \(b.pageCount ?? 0) 页" : "共 \(b.chapters.count) 章") { tocCard(b) }
                section("阅读进度") { progressCard(b) }
                section("图书信息", trailing: "编辑信息", action: { showEdit = true }) { infoCard(b) }
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 110)
        }
        .scrollIndicators(.hidden)
        .background(Color(red: 0.984, green: 0.961, blue: 0.918).ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .overlay(alignment: .top) {
            HStack {
                glassButton("chevron.left") { dismiss() }
                Spacer()
                glassButton("ellipsis") { showOptions = true }
            }
            .padding(.horizontal, 16).padding(.top, 4)
        }
        .overlay(alignment: .bottom) { bottomBar(b) }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .environment(\.colorScheme, .light)
        .onAppear { YUEBottomHide734.shared.hidden = true }
        .onDisappear { YUEBottomHide734.shared.hidden = false }
        .task(id: b.coverURL?.path) {
            coverImg = YUECoverArt.cachedImage(for: b)
            if coverImg == nil { coverImg = await YUECoverArt.loadImage(for: b) }
        }
        .sheet(isPresented: $showOptions) {
            optionsSheet(b)
                .presentationDetents([.height(330)])
                .presentationCornerRadius(28)
                .presentationBackground(.ultraThinMaterial)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showEdit) {
            // 现有编辑页：相册/联网查找/网页查找/保存全真功能
            YUEEditBookInfoView(book: current).environmentObject(library).sheetSize623(.large)
        }
    }

    // MARK: 顶部封面铺满
    private func header(_ b: YUEBook) -> some View {
        GeometryReader { geo in
            let top = geo.safeAreaInsets.top
            ZStack(alignment: .topLeading) {
                Group {
                    if let img = coverImg {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Color(red: 0.918, green: 0.875, blue: 0.800)
                    }
                }
                .frame(width: geo.size.width, height: 330 + top)
                .blur(radius: 2)
                .clipped()
                .mask(LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.58),
                    .init(color: .black.opacity(0.5), location: 0.8),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom))

                HStack(alignment: .bottom, spacing: 16) {
                    YUECover(book: b)
                        .frame(width: 112, height: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.6), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.28), radius: 14, y: 8)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(b.title).font(DT735.song(24)).foregroundStyle(DT735.ink).lineLimit(2)
                        authorLine(b)
                        HStack(spacing: 6) {
                            chip(b.format.displayName)
                            chip("已读 \(Int(pct * 100))%")
                            chip(b.format == .pdf ? "共 \(b.pageCount ?? 0) 页" : "共 \(b.chapters.count) 章")
                        }
                        .padding(.top, 2)
                    }
                    .shadow(color: DT735.cream.opacity(0.9), radius: 6, y: 1)
                    .padding(.bottom, 2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, top + 106)
            }
        }
        .frame(height: 330)
    }

    @ViewBuilder private func authorLine(_ b: YUEBook) -> some View {
        let author = b.author.trimmingCharacters(in: .whitespacesAndNewlines)
        if !author.isEmpty {
            let names = YUEZhFold.people(b.author)
            if names.count == 1 {
                NavigationLink(value: YUEAuthorRoute(name: names[0])) {
                    HStack(spacing: 2) {
                        Text(author)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 14)).foregroundStyle(DT735.link)
                }
                .buttonStyle(.plain)
            } else {
                Text(author).font(.system(size: 14)).foregroundStyle(DT735.link).lineLimit(2)
            }
        }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12)).foregroundStyle(DT735.sub)
            .padding(.horizontal, 10).frame(height: 24)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.7), lineWidth: 0.5))
    }

    private func glassButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(DT735.ink)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
    }

    private func section<C: View>(_ title: String, trailing: String? = nil, action: (() -> Void)? = nil,
                                  @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(DT735.song(18)).foregroundStyle(DT735.ink)
                Spacer()
                if let trailing {
                    Button { action?() } label: {
                        HStack(spacing: 2) {
                            Text(trailing)
                            if action != nil { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)) }
                        }
                        .font(.system(size: 13)).foregroundStyle(action == nil ? DT735.sub : DT735.link)
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .disabled(action == nil)
                }
            }
            content()
        }
        .padding(.horizontal, 16).padding(.top, 22)
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.7), lineWidth: 0.5))
            .shadow(color: .brown.opacity(0.1), radius: 12, y: 5)
    }

    // MARK: 简介（无简介退开篇）
    private func summaryCard(_ b: YUEBook) -> some View {
        let text = summaryText(b)
        return card {
            VStack(alignment: .leading, spacing: 8) {
                Text(text.isEmpty ? "暂无简介，可在编辑信息里联网补全。" : text)
                    .font(.system(size: 14)).lineSpacing(6)
                    .foregroundStyle(DT735.ink)
                    .lineLimit(expanded ? nil : 3)
                if text.count > 60 {
                    Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                        HStack(spacing: 3) {
                            Text(expanded ? "收起" : "展开")
                            Image(systemName: "chevron.down").rotationEffect(.degrees(expanded ? 180 : 0))
                        }
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(DT735.link)
                        .frame(minHeight: 32)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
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

    // MARK: 目录（点章直达，查看全部展开）
    private func tocCard(_ b: YUEBook) -> some View {
        let p = library.progress(of: b)
        let currentPos = currentChapterPos(b, p)
        let visible = tocExpanded ? Array(b.chapters.enumerated()) : Array(b.chapters.enumerated().prefix(3))
        return card {
            VStack(spacing: 0) {
                if b.chapters.isEmpty {
                    Text("这本书没有目录，可点下方按钮开始阅读。")
                        .font(.system(size: 14)).foregroundStyle(DT735.sub)
                        .padding(16)
                } else {
                    ForEach(visible, id: \.offset) { i, ch in
                        Button { openChapter(b, ch) } label: {
                            HStack {
                                Text(ch.displayTitle491)
                                    .font(.system(size: 15)).foregroundStyle(DT735.ink).lineLimit(1)
                                Spacer()
                                if i == currentPos, p.lastRead != nil {
                                    HStack(spacing: 4) {
                                        Circle().fill(DT735.brown).frame(width: 6, height: 6)
                                        Text("读到这里")
                                    }
                                    .font(.system(size: 12)).foregroundStyle(DT735.link)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(DT735.sub.opacity(0.7))
                            }
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if i != visible.last?.offset { Divider().padding(.leading, 16).opacity(0.5) }
                    }
                    if b.chapters.count > 3 {
                        Divider().padding(.leading, 16).opacity(0.5)
                        Button { withAnimation(.snappy) { tocExpanded.toggle() } } label: {
                            Text(tocExpanded ? "收起章节" : "查看全部 \(b.chapters.count) 章")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(DT735.link)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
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
        library.update(b, chapter: b.format == .pdf ? (c.pageIndex ?? 0) : c.id, offset: 0)
        onRead(b)
    }

    // MARK: 进度 / 信息
    private func progressCard(_ b: YUEBook) -> some View {
        let minutes = library.minutesLeft(of: b)
        return card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("已读 \(Int(pct * 100))%")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(DT735.ink)
                    Spacer()
                    Text(pct >= 0.999 ? "已读完" : "还剩约 \(durationText(minutes))")
                        .font(.system(size: 12)).foregroundStyle(DT735.sub)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(DT735.brown.opacity(0.15))
                        Capsule().fill(DT735.brown).frame(width: max(g.size.width * pct, pct > 0 ? 4 : 0))
                    }
                }
                .frame(height: 4)
            }
            .padding(16)
        }
    }

    private func durationText(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) 小时" : "\(minutes / 60) 小时 \(rest) 分"
    }

    private func infoCard(_ b: YUEBook) -> some View {
        card {
            VStack(spacing: 0) {
                infoRow("书名", b.title)
                infoRow("作者", b.author)
                infoRow("出版社", b.publisher ?? "")
                infoRow("格式", b.format.displayName)
                infoRow("文件大小", fileSizeText(b))
                infoRow("加入时间", b.addedAt.formatted(date: .abbreviated, time: .omitted), last: true)
            }
        }
    }

    private func infoRow(_ k: String, _ v: String, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                Text(k).font(.system(size: 14)).foregroundStyle(DT735.sub)
                    .frame(width: 72, alignment: .leading)
                Text(v.isEmpty ? "—" : v).font(.system(size: 14)).foregroundStyle(DT735.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            if !last { Divider().padding(.leading, 16).opacity(0.5) }
        }
    }

    private func fileSizeText(_ b: YUEBook) -> String {
        let fm = FileManager.default
        var total: Int64 = 0
        if let en = fm.enumerator(at: b.directoryURL, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let url as URL in en {
                total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        guard total > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    // MARK: 底部操作条
    private func bottomBar(_ b: YUEBook) -> some View {
        HStack(spacing: 10) {
            Button { library.toggleFavorite(b) } label: {
                VStack(spacing: 2) {
                    Image(systemName: b.isFavorite ? "star.fill" : "star").font(.system(size: 18))
                        .foregroundStyle(b.isFavorite ? DT735.brown : DT735.ink)
                    Text(b.isFavorite ? "已收藏" : "收藏").font(.system(size: 12)).foregroundStyle(DT735.sub)
                }
                .frame(width: 56, height: 56)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.7), lineWidth: 0.5))
            }
            .buttonStyle(.plain)

            Button { onRead(b) } label: {
                Text(pct > 0 ? "继续阅读 · \(Int(pct * 100))%" : "开始阅读")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(DT735.cream)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(LinearGradient(colors: [DT735.brownL, DT735.brown],
                                               startPoint: .top, endPoint: .bottom), in: Capsule())
                    .shadow(color: DT735.brown.opacity(0.3), radius: 10, y: 5)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    // MARK: 三点面板
    private func optionsSheet(_ b: YUEBook) -> some View {
        OptionsSheet735(book: b, cover: coverImg,
                        onEdit: { showOptions = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showEdit = true } },
                        onFavorite: { showOptions = false; library.toggleFavorite(b) },
                        onRemove: { showOptions = false; library.remove(b); dismiss() })
    }
}

private struct OptionsSheet735: View {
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
                    Text(book.title).font(DT735.song(17)).foregroundStyle(DT735.ink).lineLimit(1)
                    Text(book.author).font(.system(size: 13)).foregroundStyle(DT735.sub).lineLimit(1)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(DT735.sub)
                        .frame(width: 32, height: 32)
                        .background(Color.black.opacity(0.07), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 22)

            VStack(spacing: 0) {
                row("pencil", "编辑书籍信息", action: onEdit)
                Divider().padding(.leading, 54).opacity(0.5)
                row(book.isFavorite ? "star.fill" : "star",
                    book.isFavorite ? "取消收藏" : "收藏", action: onFavorite)
            }
            .background(DT735.group, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            row("trash", "从书架移除", tint: DT735.danger, chevron: false) { confirmRemove = true }
                .background(DT735.group, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .confirmationDialog("从书架移除「\(book.title)」？", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("移除", role: .destructive, action: onRemove)
            Button("取消", role: .cancel) {}
        } message: {
            Text("只移出阅读库，不删除源文件。")
        }
    }

    private func row(_ icon: String, _ title: String, tint: Color = DT735.ink,
                     chevron: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 17))
                    .foregroundStyle(tint == DT735.ink ? DT735.brown : tint).frame(width: 24)
                Text(title).font(.system(size: 16)).foregroundStyle(tint)
                Spacer()
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(DT735.sub)
                }
            }
            .padding(.horizontal, 16).frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
