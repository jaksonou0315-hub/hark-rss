import SwiftUI

// 页面 2：书籍详情 —— 封面、出版社、简介、进度、目录，点任意章节直接读
struct YUEBookDetailView: View {
    @EnvironmentObject var library: YUELibrary
    let book: YUEBook
    var onRead: (YUEBook) -> Void

    @State private var summaryExpanded = false
    @State private var editing = false

    /// 书库里的最新版本（编辑后标题 / 封面 / 简介立即刷新）；书被删时退回传入的副本
    private var current: YUEBook { library.books.first { $0.id == book.id } ?? book }

    var body: some View {
        let book = current
        let p = library.progress(of: book)
        List {
            Section {
                VStack(spacing: 14) {
                    YUECover(book: book).frame(width: 118, height: 172)
                    VStack(spacing: 4) {
                        Text(book.title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                        Text(book.format == .txt ? book.author : "\(book.author) · \(book.format.displayName)")
                            .foregroundStyle(.secondary)
                        if let pub = book.publisher, !pub.isEmpty {
                            Text(pub).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 28) {
                        if book.format == .pdf {
                            stat("\(book.pageCount ?? 0)", "页数")
                            stat("\(book.chapters.count)", "目录")
                        } else {
                            stat("\(book.chapters.count)", "章节")
                            stat(wordText(book), "字数")
                        }
                        stat("\(Int(library.percent(of: book) * 100))%", "已读")
                    }
                    Button {
                        onRead(book)
                    } label: {
                        Text(p.lastRead == nil ? "开始阅读" : "继续阅读")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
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
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("编辑") { editing = true }
            }
        }
        .sheet(isPresented: $editing) {
            YUEEditBookInfoView(book: current).environmentObject(library)
        }
        .tint(Color.bookAccent(book))          // 按钮、「读到这里」跟随封面色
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
            Text(v).font(.headline.monospacedDigit())
            Text(l).font(.caption).foregroundStyle(.secondary)
        }
    }
}
