import SwiftUI

// 页面 2：书籍详情 —— 封面、出版社、简介、进度、目录，点任意章节直接读
// 1.23.444 书籍主页真入口按定版图改：奶油暖底 + 深棕字，返回 /「书籍详情」/ 编辑，
// 头部玻璃大卡（左 2:3 封面盖略大玻璃框、右格式/出版社胶囊、衬线书名、作者、简介、真实统计），
// 琥珀「继续阅读」大胶囊（无播放钮，评分/人数无数据不写）；
// 1.23.482 继续阅读胶囊右侧加心形收藏圆钮（真功能：toggleFavorite 持久化，
// 收藏后进主页「我的收藏」层与收藏页；实心琥珀=已收藏，空心=未收藏）。
// 已读进度线，目录默认从正在读章列 5 章、可查看全部，当前章蜜桃高亮、章节旁播放圆钮。
// 液态玻璃 2.0：.glass（Glass.clear）在内容之下，封面盖在略大玻璃框之上不被折射。
// 491 章节名显示清理（§ 等首尾装饰符号剥掉，YUEChapterTitle491）；顶栏加奶油玻璃底衬防滚动重叠。
struct YUEBookDetailView: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let book: YUEBook
    var onRead: (YUEBook) -> Void

    @State private var summaryExpanded = false
    @State private var tocExpanded = false
    @State private var editing = false
    /// 标题区淡入（减弱动态效果时只淡入不位移）
    @State private var shown = false

    // 1.23.444 奶油定版配色（与电子书主页 YUEPhoneHome 一致）
    private static let ink = Color(red: 0.23, green: 0.16, blue: 0.11)
    private static let sub = Color(red: 0.45, green: 0.36, blue: 0.28)
    private static let amber = ReadingHomeView.amber
    private static let peach = Color(red: 0.98, green: 0.83, blue: 0.64)
    private static let creamTint = Color(red: 1.0, green: 0.85, blue: 0.72)

    /// 书库里的最新版本（编辑后标题 / 封面 / 简介立即刷新）；书被删时退回传入的副本
    private var current: YUEBook { library.books.first { $0.id == book.id } ?? book }
    private var isPhone: Bool { sizeClass != .regular }

    var body: some View {
        let book = current
        GeometryReader { g in
            ScrollView(.vertical) {
                page(book, width: max(0, min(g.size.width - 32, 640)))
                    .frame(maxWidth: .infinity)
                    .padding(.top, isPhone ? 6 : 16)
                    .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
        .background { EbookCreamBackground() }
        .foregroundStyle(Self.ink)
        .modifier(DetailChrome(isPhone: isPhone,
                               back: { dismiss() }, edit: { editing = true }))
        .sheet(isPresented: $editing) {
            YUEEditBookInfoView(book: current).environmentObject(library)
        }
        // 1.23.487 作者页走 value 链接 + 栈根 YUEAuthorRoute 单份注册，本页不注册 destination
        .onAppear { if !shown { shown = true } }
        .tint(Self.amber)
        .environment(\.colorScheme, .light)
    }

    private func page(_ book: YUEBook, width: CGFloat) -> some View {
        VStack(spacing: 14) {
            headerCard(book, width: width)
                .staggerIn(shown, 0, reduceMotion)
            readSection(book)
                .staggerIn(shown, 1, reduceMotion)
            tocSection(book)
                .staggerIn(shown, 2, reduceMotion)
        }
        .frame(width: width)
    }

    // MARK: 头部玻璃大卡：左封面，右胶囊 / 书名 / 作者 / 简介，底部真实统计

    private func headerCard(_ book: YUEBook, width: CGFloat) -> some View {
        let coverW: CGFloat = min(width * 0.28, 118) // 1.23.459 封面缩小（原 0.34/150）
        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 13) {
                cover(book, width: coverW)
                VStack(alignment: .leading, spacing: 6) {
                    metaChip(book)
                    Text(book.title)
                        .font(YUEInk.serif(23, .semibold))
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    authorLine(book)
                    introBlock(book)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Rectangle().fill(Self.sub.opacity(0.18)).frame(height: 0.6)
            statsRow(book)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.38)) }
        .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), tint: Self.creamTint.opacity(0.20))
    }

    /// 2:3 封面盖在略大一圈的透明玻璃框之上（玻璃在封面之下，不折射封面），书脊侧阴影 + 页边高光
    private func cover(_ book: YUEBook, width: CGFloat) -> some View {
        let height: CGFloat = width * 1.5
        return ZStack {
            Color.clear
                .frame(width: width + 10, height: height + 10)
                .background { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.35)) }
                .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: Self.creamTint.opacity(0.20))
            YUECover(book: book)
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.18)).frame(width: 5) }
                .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.35)).frame(width: 1.5) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 10, x: 0, y: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(book.title)封面")
    }

    /// 分类胶囊：只写真实的格式与出版社（有才显示），不编流派
    private func metaChip(_ book: YUEBook) -> some View {
        let publisher = book.publisher?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text = publisher.isEmpty ? book.format.displayName : "\(book.format.displayName) · \(publisher)"
        return Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(Self.sub)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(.white.opacity(0.55)))
            .overlay(Capsule().stroke(Self.sub.opacity(0.15), lineWidth: 0.6))
    }

    // MARK: 作者（可点进作者页；多人先选一位；没有可识别人名时纯文字）

    @ViewBuilder private func authorLine(_ book: YUEBook) -> some View {
        let author = book.author.trimmingCharacters(in: .whitespacesAndNewlines)
        if !author.isEmpty {
            let names = YUEZhFold.people(book.author)
            if names.isEmpty {
                Text(author)
                    .font(.subheadline)
                    .foregroundStyle(Self.sub)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            } else if names.count == 1 {
                NavigationLink(value: YUEAuthorRoute(name: names[0])) { authorLabel(author, chevron: "chevron.right") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("作者 \(author)，查看作者页")
            } else {
                // 作者 + 译者等多人：点了先选是哪一位
                Menu {
                    ForEach(names, id: \.self) { n in
                        NavigationLink(n, value: YUEAuthorRoute(name: n))
                    }
                } label: { authorLabel(author, chevron: "chevron.down") }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .accessibilityLabel("作者 \(author)，选择一位查看作者页")
            }
        }
    }

    private func authorLabel(_ author: String, chevron: String) -> some View {
        HStack(spacing: 4) {
            Text(author)
                .font(.subheadline)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
            Image(systemName: chevron)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Self.amber)
        }
        .foregroundStyle(Self.sub)
        .frame(minHeight: 30, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: 简介 / 开篇（默认 4 行，展开 / 收起）

    @ViewBuilder private func introBlock(_ book: YUEBook) -> some View {
        if let intro = introText(book) {
            let long = intro.text.count > 56 || intro.text.filter { $0 == "\n" }.count >= 4
            VStack(alignment: .leading, spacing: 2) {
                if intro.title == "开篇" {
                    Text("开篇")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Self.amber)
                }
                Text(intro.text)
                    .font(YUEInk.serif(13.5))
                    .lineSpacing(3)
                    .foregroundStyle(Self.ink.opacity(0.82))
                    .lineLimit(summaryExpanded ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if long {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { summaryExpanded.toggle() }
                    } label: {
                        HStack(spacing: 3) {
                            Text(summaryExpanded ? "收起" : "展开")
                            Image(systemName: summaryExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.semibold))
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Self.sub)
                        .frame(minHeight: 30)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(summaryExpanded ? "收起简介" : "展开简介")
                }
            }
        }
    }

    /// 有简介显示「简介」；没有时显示正文前 120 字作为「开篇」（PDF 无正文文本则不显示）
    private func introText(_ book: YUEBook) -> (title: String, text: String)? {
        if let s = book.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return ("简介", s)
        }
        // EPUB 第一节常是封面 / 扉页，跳过太短的
        var firstShort: String?
        var body: String?
        for chapter in book.chapters {
            let text = chapter.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.count >= 40 { body = text; break }
            if firstShort == nil, !text.isEmpty { firstShort = text }
        }
        guard let body = body ?? firstShort else { return nil }
        let flat = body.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{3000}"))) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !flat.isEmpty else { return nil }
        return ("开篇", flat.count > 120 ? String(flat.prefix(120)) + "…" : flat)
    }

    // MARK: 真实统计：总章节或总页数 / 总字数（PDF 为目录条数）/ 预计或还剩时长

    private func statsRow(_ book: YUEBook) -> some View {
        let p = library.progress(of: book)
        let pct = library.percent(of: book)
        let minutes = library.minutesLeft(of: book)
        return HStack(alignment: .top, spacing: 8) {
            if book.format == .pdf {
                stat(icon: "doc.text", value: "\(book.pageCount ?? 0)页", label: "总页数")
                statDivider
                stat(icon: "list.bullet", value: book.chapters.isEmpty ? "—" : "\(book.chapters.count)条", label: "目录")
            } else {
                stat(icon: "list.bullet", value: "\(book.chapters.count)章", label: "总章节")
                statDivider
                stat(icon: "text.alignleft",
                     value: book.wordCount > 0 ? "\(wordText(book.wordCount))字" : "—",
                     label: "总字数")
            }
            statDivider
            if pct >= 0.999 {
                stat(icon: "checkmark.circle", value: "已读完", label: "阅读状态")
            } else if minutes > 0 {
                stat(icon: "clock", value: durationText(minutes),
                     label: p.lastRead == nil ? "预计时长" : "还剩时长")
            } else {
                stat(icon: "clock", value: "—", label: "预计时长")
            }
        }
    }

    private var statDivider: some View {
        Rectangle().fill(Self.sub.opacity(0.18)).frame(width: 0.6, height: 28)
    }

    private func stat(icon: String, value: String, label: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(Self.amber)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(Self.sub)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(value)")
    }

    // MARK: 继续阅读 / 开始阅读琥珀大胶囊（无播放图标）+ 心形收藏 + 已读进度线

    private func readSection(_ book: YUEBook) -> some View {
        let p = library.progress(of: book)
        let pct = min(1, max(0, library.percent(of: book)))
        let loc = library.locationTitle(of: book)
        let title = p.lastRead == nil ? "开始阅读" : "继续阅读"
        return VStack(spacing: 9) {
            HStack(spacing: 10) {
            Button { onRead(book) } label: {
                ZStack {
                    VStack(spacing: 2) {
                        Text(title)
                            .font(YUEInk.serif(17, .semibold))
                        if !loc.isEmpty {
                            Text(loc)
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 36)
                        }
                    }
                    HStack {
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .padding(.trailing, 20)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(minHeight: loc.isEmpty ? 48 : 56)
                .background {
                    Capsule().fill(LinearGradient(colors: [Self.peach, Self.amber],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .glass(in: Capsule(), tint: Self.amber.opacity(0.35), interactive: true)
                .shadow(color: Self.amber.opacity(0.35), radius: 12, x: 0, y: 6)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc.isEmpty ? title : "\(title)，\(loc)")
            favoriteButton(book)
            }

            HStack(spacing: 10) {
                Text("已读 \(percentText(pct))%")
                Capsule().fill(Self.sub.opacity(0.18)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule()
                                .fill(LinearGradient(colors: [Self.peach, Self.amber],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: pct > 0 ? max(4, g.size.width * pct) : 0)
                        }
                    }
                if pct >= 0.999 {
                    Text("已读完")
                } else if library.minutesLeft(of: book) > 0 {
                    Text("还剩约\(durationText(library.minutesLeft(of: book)))")
                }
            }
            .font(.caption)
            .foregroundStyle(Self.sub)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(pct >= 0.999 ? "已读完" : "已读 \(percentText(pct))%")
        }
    }

    /// 482 心形收藏圆钮：奶油玻璃圆，实心琥珀=已收藏 / 空心深棕=未收藏，点按即时切换并持久化
    private func favoriteButton(_ book: YUEBook) -> some View {
        let fav = library.books.first { $0.id == book.id }?.isFavorite ?? book.isFavorite
        return Button { library.toggleFavorite(book) } label: {
            Image(systemName: fav ? "heart.fill" : "heart")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(fav ? Self.amber : Self.sub)
                .frame(width: 48, height: 48)
                .background { Circle().fill(.white.opacity(0.45)) }
                .glass(in: Circle(), tint: Self.creamTint.opacity(0.25), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
        .accessibilityAddTraits(fav ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }

    // MARK: 目录：默认从正在读章列 5 章，查看全部展开 / 收起

    private func tocSection(_ book: YUEBook) -> some View {
        let p = library.progress(of: book)
        let currentPos = currentChapterPos(book, p)
        let visible = visibleChapters(book, currentPos: currentPos)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("目录")
                    .font(YUEInk.serif(20, .semibold))
                    .accessibilityAddTraits(.isHeader)
                Circle().fill(Self.amber).frame(width: 6, height: 6)
                    .offset(y: -7)
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                Text("共 \(book.chapters.count) 章")
                    .font(.subheadline)
                    .foregroundStyle(Self.sub)
            }
            VStack(spacing: 0) {
                if book.chapters.isEmpty {
                    Text("这本书没有目录，可点上方按钮开始阅读。")
                        .font(.subheadline)
                        .foregroundStyle(Self.sub)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(visible.indices, id: \.self) { i in
                            let item = visible[i]
                            tocRow(book, item.chapter, pos: item.pos, currentPos: currentPos, started: p.lastRead != nil)
                            if i != visible.count - 1 {
                                Rectangle().fill(Self.sub.opacity(0.14)).frame(height: 0.6)
                                    .padding(.leading, 52)
                            }
                        }
                    }
                    if book.chapters.count > 5 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { tocExpanded.toggle() }
                        } label: {
                            HStack(spacing: 4) {
                                Text(tocExpanded ? "收起章节" : "查看全部章节")
                                Image(systemName: tocExpanded ? "chevron.up" : "chevron.down")
                                    .font(.caption.weight(.semibold))
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Self.sub)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tocExpanded ? "收起章节" : "查看全部 \(book.chapters.count) 章")
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.38)) }
            .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: Self.creamTint.opacity(0.20))
        }
    }

    /// 正在读的章节在目录里的位置（没开始读为 nil）；PDF 按大纲页码找当前条目
    private func currentChapterPos(_ book: YUEBook, _ p: YUEProgress) -> Int? {
        guard p.lastRead != nil, !book.chapters.isEmpty else { return nil }
        if book.format == .pdf {
            var found: Int?
            for (i, c) in book.chapters.enumerated() {
                if let page = c.pageIndex, page <= p.chapter { found = i }
            }
            return found
        }
        if let i = book.chapters.firstIndex(where: { $0.id == p.chapter }) { return i }
        return min(max(p.chapter, 0), book.chapters.count - 1)
    }

    /// 默认从正在读章起列 5 章（未开始从第一章）；展开后全部
    private func visibleChapters(_ book: YUEBook, currentPos: Int?) -> [(pos: Int, chapter: YUEChapter)] {
        let all = Array(book.chapters.enumerated()).map { (pos: $0.offset, chapter: $0.element) }
        if tocExpanded { return all }
        let start = currentPos ?? 0
        return Array(all.dropFirst(start).prefix(5))
    }

    private func tocRow(_ book: YUEBook, _ c: YUEChapter, pos: Int, currentPos: Int?, started: Bool) -> some View {
        let here = started && currentPos == pos
        let done = started && (currentPos.map { pos < $0 } ?? false)
        let meta = chapterMeta(book, c)
        return HStack(spacing: 8) {
            Button { openChapter(book, c) } label: {
                HStack(spacing: 10) {
                    Text("\(pos + 1)")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(here ? .white : Self.sub.opacity(done ? 0.65 : 1))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: 32, height: 32)
                        .background {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(here
                                      ? AnyShapeStyle(LinearGradient(colors: [Self.peach, Self.amber],
                                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                                      : AnyShapeStyle(Self.peach.opacity(done ? 0.25 : 0.45)))
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(c.displayTitle491)
                                .font(YUEInk.serif(14, here ? .semibold : .regular))
                                .foregroundStyle(done ? Self.sub.opacity(0.75) : Self.ink)
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                                .multilineTextAlignment(.leading)
                            if done {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(Self.amber.opacity(0.8))
                                    .accessibilityHidden(true)
                            }
                        }
                        if here {
                            Text("正在读")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .frame(height: 17)
                                .background(Capsule().fill(Self.amber))
                        }
                    }
                    Spacer(minLength: 8)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(.caption)
                            .foregroundStyle(Self.sub.opacity(done ? 0.75 : 1))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: here ? 54 : 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(chapterLabel(c, pos: pos, here: here, done: done, meta: meta))

            Button { openChapter(book, c) } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(here ? .white : Self.amber)
                    .frame(width: 30, height: 30)
                    .background {
                        Circle().fill(here ? AnyShapeStyle(Self.amber) : AnyShapeStyle(.white.opacity(0.55)))
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("从\(c.displayTitle491)开始读")
        }
        .padding(.horizontal, 6)
        .background {
            if here {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [Self.peach.opacity(0.55), Self.peach.opacity(0.25)],
                                         startPoint: .leading, endPoint: .trailing))
            }
        }
    }

    /// 点行或播放钮都走原逻辑：PDF 的进度按页记，目录项跳到它所在的页
    private func openChapter(_ book: YUEBook, _ c: YUEChapter) {
        library.update(book, chapter: book.format == .pdf ? (c.pageIndex ?? 0) : c.id, offset: 0)
        onRead(book)
    }

    /// 章节右侧真实数据：字数 / 分钟；PDF 为大纲所在页码
    private func chapterMeta(_ book: YUEBook, _ c: YUEChapter) -> String {
        if book.format == .pdf {
            guard let page = c.pageIndex else { return "" }
            return "第\(page + 1)页"
        }
        let count = c.text.count
        guard count > 0 else { return "" }
        let minutes = max(1, Int((Double(count) / 400).rounded(.up)))
        return "\(wordText(count))字 · \(minutes)分钟"
    }

    private func chapterLabel(_ c: YUEChapter, pos: Int, here: Bool, done: Bool, meta: String) -> String {
        var parts = ["第\(pos + 1)章", c.displayTitle491]
        if here { parts.append("正在读") }
        if done { parts.append("已读") }
        if !meta.isEmpty { parts.append(meta) }
        return parts.joined(separator: "，")
    }

    // MARK: 数字格式

    private func wordText(_ n: Int) -> String {
        guard n >= 10_000 else { return "\(n)" }
        let text = String(format: "%.1f万", Double(n) / 10_000)
        return text.hasSuffix(".0万") ? String(text.dropLast(3)) + "万" : text
    }

    private func durationText(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)分钟" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60)小时" : "\(minutes / 60)小时\(rest)分"
    }

    private func percentText(_ pct: Double) -> Int {
        if pct >= 0.999 { return 100 }
        if pct <= 0 { return 0 }
        return min(99, max(1, Int((pct * 100).rounded())))
    }
}

/// 详情页顶栏。iPhone 自绘：返回玻璃圆钮 +「书籍详情」居中 + 右上「编辑」玻璃胶囊，
/// 浮在列表上方固定不动，边缘右滑返回由 SwipeBack.swift 保留。
/// iPad 保留系统导航栏（侧栏按钮还在）+ 工具栏「编辑」，标题同为「书籍详情」。
private struct DetailChrome: ViewModifier {
    let isPhone: Bool
    let back: () -> Void
    let edit: () -> Void

    private static let ink = Color(red: 0.23, green: 0.16, blue: 0.11)
    private static let creamTint = Color(red: 1.0, green: 0.85, blue: 0.72)

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPhone {
            content
                .toolbar(.hidden, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
                .safeAreaInset(edge: .top, spacing: 0) {
                    ZStack {
                        HStack(spacing: 5) {
                            Text("书籍详情")
                                .font(.headline.weight(.medium))
                            Circle().fill(ReadingHomeView.amber).frame(width: 6, height: 6)
                                .offset(y: -7)
                        }
                        .foregroundStyle(Self.ink)
                        .accessibilityAddTraits(.isHeader)
                        HStack {
                            Button(action: back) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Self.ink)
                                    .frame(width: 36, height: 36)
                                    .background { Circle().fill(.white.opacity(0.45)) }
                                    .glass(in: Circle(), tint: Self.creamTint.opacity(0.25), interactive: true)
                                    .contentShape(Circle())
                                    .hit44(4)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("返回")
                            Spacer(minLength: 0)
                            Button(action: edit) {
                                Text("编辑")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Self.ink)
                                    .padding(.horizontal, 14)
                                    .frame(height: 36)
                                    .background { Capsule().fill(.white.opacity(0.45)) }
                                    .glass(in: Capsule(), tint: Self.creamTint.opacity(0.25), interactive: true)
                                    .contentShape(Capsule())
                                    .hit44(4)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("编辑书籍信息")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity)
                    // 491 顶栏奶油玻璃底衬：滚动时章节行不再透到「书籍详情」标题下面重叠
                    .background {
                        ZStack(alignment: .bottom) {
                            Color(red: 0.98, green: 0.94, blue: 0.88).opacity(0.94)
                            Rectangle().fill(Self.ink.opacity(0.08)).frame(height: 0.6)
                        }
                        .glass(in: Rectangle(), tint: Self.creamTint.opacity(0.20))
                        .ignoresSafeArea(.container, edges: .top)
                    }
                }
        } else {
            content
                .navigationTitle("书籍详情")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("编辑", action: edit)
                    }
                }
        }
    }
}
