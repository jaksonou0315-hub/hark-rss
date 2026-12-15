import SwiftUI

// 页面 2：书籍详情 —— 封面、出版社、简介、进度、目录，点任意章节直接读
// 1.23.274 液态玻璃 2.0：背景 = 本书封面铺满模糊；竖排书名 + 印章、竖排作者（仍可点进作者页）/ 出版社，统计玻璃胶囊，朱红玻璃主按钮，简介玻璃卡，目录轻玻璃卡
struct YUEBookDetailView: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dismiss) private var dismiss
    let book: YUEBook
    var onRead: (YUEBook) -> Void

    @State private var summaryExpanded = false
    @State private var editing = false
    /// 1.23.269 点作者 → 作者页（值 = 点的那一个人名）
    @State private var person: String?
    /// 1.23.269 标题区淡入（减弱动态效果时只淡入不位移）
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 书库里的最新版本（编辑后标题 / 封面 / 简介立即刷新）；书被删时退回传入的副本
    private var current: YUEBook { library.books.first { $0.id == book.id } ?? book }

    var body: some View {
        let book = current
        GeometryReader { g in
            ScrollView(.vertical) {
                page(book, width: max(0, min(g.size.width - 40, 620)))
                    .frame(maxWidth: .infinity)
                    .padding(.top, isPhone ? 4 : 16)
                    .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
        .background { YUECoverBackdrop(book: book) }
        .modifier(DetailChrome(isPhone: isPhone, accent: YUEInk.gold,
                               back: { dismiss() }, edit: { editing = true }))
        .sheet(isPresented: $editing) {
            YUEEditBookInfoView(book: current).environmentObject(library)
        }
        .navigationDestination(item: $person) { YUEAuthorView(name: $0) }
        .onAppear { if !shown { shown = true } }
        .tint(YUEInk.gold)
        .environment(\.colorScheme, .dark)
    }

    // MARK: 1.23.274 液态玻璃 2.0：竖排书名 + 印章、竖排作者 / 出版社、统计玻璃胶囊、朱红「继续阅读」、简介玻璃卡、目录

    private func page(_ book: YUEBook, width: CGFloat) -> some View {
        VStack(spacing: 20) {
            header(book, width: width)
            statsCapsule(book)
            readButton(book)
            introSection(book)
            tocCard(book)
        }
        .frame(width: width)
    }

    private func header(_ book: YUEBook, width: CGFloat) -> some View {
        let coverW: CGFloat = min(width * 0.52, 250)
        let coverH: CGFloat = coverW * 1.5
        return HStack(alignment: .top, spacing: 12) {
            titleColumn(book, height: coverH)
            infoColumns(book, height: coverH)
                .staggerIn(shown, 0, reduceMotion)
            Spacer(minLength: 0)
            YUECover(book: book)
                .frame(width: coverW, height: coverH)
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(YUEInk.rim, lineWidth: 0.8))
        }
        .frame(width: width, alignment: .topLeading)
    }

    /// 竖排书名（按封面高自动缩字号，太长截断加「︙」）+ 印章
    private func titleColumn(_ book: YUEBook, height: CGFloat) -> some View {
        VStack(spacing: 10) {
            YUEVerticalText(text: book.title, size: 32, weight: .bold, color: YUEInk.ivory,
                            maxLength: max(60, height - 36), minSize: 16)
            YUESeal(text: "书", size: 24)
        }
        .staggerIn(shown, 0, reduceMotion)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// 竖排作者（可点 → 作者页）和出版社
    private func infoColumns(_ book: YUEBook, height: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 6) {
            authorLine(book, height: height)
            if let pub = book.publisher, !pub.isEmpty {
                YUEVerticalText(text: pub, size: 14, color: YUEInk.ivory.opacity(0.7),
                                maxLength: height, minSize: 11)
                    .padding(.top, 10)
            }
        }
    }

    private func statsCapsule(_ book: YUEBook) -> some View {
        HStack(spacing: 0) {
            if book.format == .pdf {
                stat("\(book.pageCount ?? 0)", "页数")
                statDivider
                stat("\(book.chapters.count)", "目录")
            } else {
                stat("\(book.chapters.count)", "章节")
                statDivider
                stat(wordText(book), "字数")
            }
            statDivider
            stat("\(Int(library.percent(of: book) * 100))%", "已读")
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 10)
        .yueGlass(Capsule())
    }

    private var statDivider: some View {
        Rectangle().fill(YUEInk.gold.opacity(0.45)).frame(width: 0.8, height: 28)
    }

    private func readButton(_ book: YUEBook) -> some View {
        let p = library.progress(of: book)
        return Button(p.lastRead == nil ? "开始阅读" : "继续阅读") { onRead(book) }
            .buttonStyle(YUEVermilionButtonStyle(minWidth: 180))
    }

    @ViewBuilder private func introSection(_ book: YUEBook) -> some View {
        if let intro = introText(book) {
            introCard(title: intro.title, text: intro.text, accent: YUEInk.gold)
        }
    }

    /// 目录：轻玻璃卡，行高 ≥ 44，读过的章节变淡，当前章「读到这里」
    private func tocCard(_ book: YUEBook) -> some View {
        let p = library.progress(of: book)
        return VStack(alignment: .leading, spacing: 4) {
            Text("目录")
                .font(YUEInk.serif(20, .bold))
                .foregroundStyle(YUEInk.gold)
                .accessibilityAddTraits(.isHeader)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(book.chapters) { c in
                    tocRow(book, c, p)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .yuePlainGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func tocRow(_ book: YUEBook, _ c: YUEChapter, _ p: YUEProgress) -> some View {
        let here: Bool = c.id == p.chapter && p.lastRead != nil
        let done: Bool = c.id < p.chapter
        return Button {
            // PDF 的进度按页记，目录项跳到它所在的页
            library.update(book, chapter: book.format == .pdf ? (c.pageIndex ?? 0) : c.id, offset: 0)
            onRead(book)
        } label: {
            HStack {
                Text(c.title)
                    .font(YUEInk.serif(16))
                    .foregroundStyle(done ? YUEInk.ivory.opacity(0.45) : YUEInk.ivory)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if here {
                    Text("读到这里").font(.caption).foregroundStyle(YUEInk.vermilionLight)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Rectangle().fill(YUEInk.gold.opacity(0.15)).frame(height: 0.5)
        }
    }

    // MARK: 作者（1.23.269 作者文字可点，后面一个小箭头；没有可识别人名时照旧纯文字。1.23.274 改竖排）

    @ViewBuilder private func authorLine(_ book: YUEBook, height: CGFloat) -> some View {
        let text = book.format == .txt ? book.author : "\(book.author) · \(book.format.displayName)"
        let names = YUEZhFold.people(book.author)
        if names.isEmpty {
            YUEVerticalText(text: text, size: 15, color: YUEInk.gold, maxLength: height, minSize: 11)
                .frame(minWidth: 44)
        } else if names.count == 1 {
            Button { person = names[0] } label: { authorLabel(text, height: height) }
                .buttonStyle(.plain)
        } else {
            // 作者 + 译者等多人：点了先选是哪一位
            Menu {
                ForEach(names, id: \.self) { n in
                    Button(n) { person = n }
                }
            } label: { authorLabel(text, height: height) }
            .menuStyle(.button)
            .buttonStyle(.plain)
        }
    }

    private func authorLabel(_ text: String, height: CGFloat) -> some View {
        VStack(spacing: 4) {
            YUEVerticalText(text: text, size: 15, color: YUEInk.gold, maxLength: max(40, height - 20), minSize: 11)
            Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(YUEInk.gold)
        }
        .frame(minWidth: 44)
        .contentShape(Rectangle())
    }

    // MARK: 简介 / 开篇

    /// 有简介显示「简介」；没有时显示正文前 120 字作为「开篇」（PDF 无正文文本则不显示）
    private func introText(_ book: YUEBook) -> (title: String, text: String)? {
        if let s = book.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return ("简介", s)
        }
        let texts = book.chapters.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        // EPUB 第一节常是封面 / 扉页，跳过太短的
        guard let body = texts.first(where: { $0.count >= 40 }) ?? texts.first(where: { !$0.isEmpty }) else { return nil }
        let flat = body.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{3000}"))) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !flat.isEmpty else { return nil }
        return ("开篇", flat.count > 120 ? String(flat.prefix(120)) + "…" : flat)
    }

    /// 简介卡：.title3 衬线粗体标题，正文 15，默认折叠 3 行，「更多」/「收起」用封面强调色
    private func introCard(title: String, text: String, accent: Color) -> some View {
        let long = text.count > 66 || text.filter { $0 == "\n" }.count >= 3
        return VStack(alignment: .leading, spacing: 10) {
            Text(title).font(YUEInk.serif(20, .bold)).foregroundStyle(YUEInk.gold)
            Text(text)
                .font(YUEInk.serif(15))
                .lineSpacing(4)
                .foregroundStyle(YUEInk.ivory.opacity(0.9))
                .lineLimit(summaryExpanded ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if long {
                Button(summaryExpanded ? "收起" : "更多") {
                    withAnimation(.easeInOut(duration: 0.2)) { summaryExpanded.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .yueGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func wordText(_ book: YUEBook) -> String {
        let n = book.wordCount
        return n >= 10_000 ? String(format: "%.1f万", Double(n) / 10_000) : "\(n)"
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(YUEInk.serif(18, .semibold).monospacedDigit()).foregroundStyle(YUEInk.ivory)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(l).font(YUEInk.serif(12)).foregroundStyle(YUEInk.gold).lineLimit(1)
        }
        .frame(width: 80)
    }

    private var isPhone: Bool { sizeClass != .regular }
}

/// 1.23.258 详情页顶栏。iPhone：隐藏系统导航栏，左 44×44 圆形返回、右「编辑」统一胶囊（44 高 / 17 semibold / 左右 22），
/// 浮在列表上方固定不动；边缘右滑返回由 SwipeBack.swift 保留。iPad：保持系统导航栏与「编辑」不变（侧栏按钮还在）。
private struct DetailChrome: ViewModifier {
    let isPhone: Bool
    let accent: Color
    let back: () -> Void
    let edit: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPhone {
            content
                .toolbar(.hidden, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
                .safeAreaInset(edge: .top, spacing: 0) {
                    HStack {
                        Button(action: back) { YUEGlassCircle(systemName: "chevron.left") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("返回")
                        Spacer(minLength: 0)
                        Button("编辑", action: edit)
                            .buttonStyle(YUECapsuleButtonStyle(fill: YUEInk.glassTint, foreground: accent, glass: true))
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                }
        } else {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("编辑", action: edit)
                    }
                }
        }
    }
}
