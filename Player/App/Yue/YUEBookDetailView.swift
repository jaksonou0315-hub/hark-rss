import SwiftUI

// 页面 2：书籍详情 —— 封面、出版社、简介、进度、目录，点任意章节直接读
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
        let p = library.progress(of: book)
        List {
            Section {
                // 1.23.258：间距固定（封面 118×172 → 16 → 书名/作者 → 18 → 统计 → 20 → 主按钮 160×44），
                // 统计三列等宽 72，数字变化不推动左右；主按钮不再通栏
                VStack(spacing: 0) {
                    YUECover(book: book).frame(width: 118, height: 172)
                    VStack(spacing: 4) {
                        Text(book.title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                            .lineLimit(2)
                        authorLine(book)
                        if let pub = book.publisher, !pub.isEmpty {
                            Text(pub).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .staggerIn(shown, 0, reduceMotion)
                    .padding(.top, 16)
                    HStack(spacing: 12) {
                        if book.format == .pdf {
                            stat("\(book.pageCount ?? 0)", "页数")
                            stat("\(book.chapters.count)", "目录")
                        } else {
                            stat("\(book.chapters.count)", "章节")
                            stat(wordText(book), "字数")
                        }
                        stat("\(Int(library.percent(of: book) * 100))%", "已读")
                    }
                    .padding(.top, 18)
                    Button(p.lastRead == nil ? "开始阅读" : "继续阅读") { onRead(book) }
                        .buttonStyle(YUECapsuleButtonStyle(fill: Color.bookAccent(book), foreground: .white,
                                                           width: .fixed(YUECapsuleMetrics.primaryWidth)))
                        .padding(.top, 20)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, isPhone ? 4 : 8)
                .padding(.bottom, 8)
                .listRowBackground(Color.clear)
            }

            if let intro = introText(book) {
                Section {
                    introCard(title: intro.title, text: intro.text, accent: Color.bookAccent(book))
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            Section("目录") {
                ForEach(book.chapters) { c in
                    Button {
                        // PDF 的进度按页记，目录项跳到它所在的页
                        library.update(book, chapter: book.format == .pdf ? (c.pageIndex ?? 0) : c.id, offset: 0)
                        onRead(book)
                    } label: {
                        HStack {
                            Text(c.title).foregroundStyle(c.id < p.chapter ? Color.secondary : Color.primary)
                            Spacer()
                            if c.id == p.chapter && p.lastRead != nil {
                                Text("读到这里").font(.caption).foregroundStyle(.tint)
                            }
                        }
                    }
                }
            }
        }
        .modifier(DetailChrome(isPhone: isPhone, accent: Color.bookAccent(book),
                               back: { dismiss() }, edit: { editing = true }))
        .sheet(isPresented: $editing) {
            YUEEditBookInfoView(book: current).environmentObject(library)
        }
        .navigationDestination(item: $person) { YUEAuthorView(name: $0) }
        .onAppear { if !shown { shown = true } }
        .tint(Color.bookAccent(book))          // 按钮、「读到这里」跟随封面色
    }

    // MARK: 作者（1.23.269 原位置的作者文字改为可点，后面一个小箭头；没有可识别人名时照旧纯文字）

    @ViewBuilder private func authorLine(_ book: YUEBook) -> some View {
        let text = book.format == .txt ? book.author : "\(book.author) · \(book.format.displayName)"
        let names = YUEZhFold.people(book.author)
        if names.isEmpty {
            Text(text)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else if names.count == 1 {
            Button { person = names[0] } label: { authorLabel(text) }
                .buttonStyle(.plain)
        } else {
            // 作者 + 译者等多人：点了先选是哪一位
            Menu {
                ForEach(names, id: \.self) { n in
                    Button(n) { person = n }
                }
            } label: { authorLabel(text) }
            .menuStyle(.button)
            .buttonStyle(.plain)
        }
    }

    private func authorLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1)
            Image(systemName: "chevron.right").font(.caption.bold())
        }
        .foregroundStyle(.secondary)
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
            Text(title).font(.system(.title3, design: .serif).weight(.bold))
            Text(text)
                .font(.system(size: 15))
                .lineSpacing(4)
                .foregroundStyle(Color.primary.opacity(0.85))
                .lineLimit(summaryExpanded ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if long {
                Button(summaryExpanded ? "收起" : "更多") {
                    withAnimation(.easeInOut(duration: 0.2)) { summaryExpanded.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .buttonStyle(.plain)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func wordText(_ book: YUEBook) -> String {
        let n = book.wordCount
        return n >= 10_000 ? String(format: "%.1f万", Double(n) / 10_000) : "\(n)"
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            Text(l).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 72)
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
                        Button(action: back) { YUECircleIcon(systemName: "chevron.left") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("返回")
                        Spacer(minLength: 0)
                        Button("编辑", action: edit)
                            .buttonStyle(YUECapsuleButtonStyle(fill: .clear, foreground: accent, glass: true))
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
