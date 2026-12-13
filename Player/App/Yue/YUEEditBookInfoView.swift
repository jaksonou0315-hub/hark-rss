// 封面与简介（2026-12-13）：编辑书籍信息 —— 书名、作者、出版社、简介；相册换封面 / 恢复默认 / 联网查找
import SwiftUI
import PhotosUI

@MainActor
struct YUEEditBookInfoView: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    let book: YUEBook

    @State private var title: String
    @State private var author: String
    @State private var publisher: String
    @State private var summary: String
    @State private var coverChange: CoverChange = .unchanged
    @State private var photoItem: PhotosPickerItem?

    @State private var candidates: [YUEMetadataCandidate] = []
    @State private var searching = false
    @State private var searched = false
    @State private var applyingID: UUID?
    @State private var saving = false
    @State private var message: String?

    /// 封面的待保存改动（点「保存」才写文件）
    enum CoverChange {
        case unchanged
        case image(Data)          // 相册或联网候选的图片
        case restoreDefault       // EPUB/PDF 回到导入时的 cover.jpg；TXT 回到纯色封面
    }

    init(book: YUEBook) {
        self.book = book
        _title = State(initialValue: book.title)
        _author = State(initialValue: book.author)
        _publisher = State(initialValue: book.publisher ?? "")
        _summary = State(initialValue: book.summary ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    coverCard
                    infoCard
                    summaryCard
                    onlineCard
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("编辑书籍信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("保存") { save() }.fontWeight(.semibold)
                    }
                }
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), UIImage(data: data) != nil {
                        coverChange = .image(data)
                    } else {
                        message = "无法读取这张照片"
                    }
                    photoItem = nil
                }
            }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") { message = nil }
            } message: { Text(message ?? "") }
        }
        .tint(Color.bookAccent(book))
    }

    // MARK: 卡片

    private func card<Content: View>(_ header: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(header).font(.system(.title3, design: .serif).weight(.bold))
            content()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var coverCard: some View {
        card("封面") {
            HStack(alignment: .top, spacing: 18) {
                coverPreview.frame(width: 96, height: 140)
                VStack(alignment: .leading, spacing: 12) {
                    PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                        Label("从相册选择", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        coverChange = .restoreDefault
                    } label: {
                        Label("恢复默认封面", systemImage: "arrow.uturn.backward")
                    }
                    if hasCoverChange {
                        Button(role: .destructive) {
                            coverChange = .unchanged
                        } label: {
                            Label("撤销封面改动", systemImage: "xmark.circle")
                        }
                    }
                }
                .font(.subheadline)
                Spacer(minLength: 0)
            }
        }
    }

    private var hasCoverChange: Bool {
        if case .unchanged = coverChange { return false }
        return true
    }

    /// 预览：新图片 / 默认封面 / 当前封面
    @ViewBuilder private var coverPreview: some View {
        switch coverChange {
        case .image(let data):
            if let img = UIImage(data: data) {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(width: 96, height: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            } else {
                YUECover(book: previewBook)
            }
        case .restoreDefault:
            YUECover(book: defaultCoverBook)
        case .unchanged:
            YUECover(book: previewBook)
        }
    }

    /// 当前封面 + 正在编辑的书名作者（纯色封面上的字跟着变）
    private var previewBook: YUEBook {
        var b = book
        b.title = title.isEmpty ? book.title : title
        b.author = author
        return b
    }

    private var defaultCoverBook: YUEBook {
        var b = previewBook
        b.coverFile = YUECoverArt.defaultCoverFile(for: book)
        return b
    }

    private var infoCard: some View {
        card("信息") {
            field("书名", text: $title)
            Divider()
            field("作者", text: $author)
            Divider()
            field("出版社", text: $publisher)
        }
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.subheadline).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
            TextField(label, text: text).font(.body)
        }
    }

    private var summaryCard: some View {
        card("简介") {
            TextEditor(text: $summary)
                .font(.system(size: 15))
                .frame(minHeight: 140)
                .scrollContentBackground(.hidden)
                .overlay(alignment: .topLeading) {
                    if summary.isEmpty {
                        Text("写几句这本书讲什么…")
                            .font(.system(size: 15)).foregroundStyle(.tertiary)
                            .padding(.top, 8).padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private var onlineCard: some View {
        card("联网查找") {
            Text("按书名和作者查 Google Books / Open Library，点选一项应用其封面、简介与出版社。")
                .font(.footnote).foregroundStyle(.secondary)
            Button {
                Task { await search() }
            } label: {
                HStack(spacing: 8) {
                    if searching { ProgressView() } else { Image(systemName: "magnifyingglass") }
                    Text(searching ? "正在查找…" : "联网查找")
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .disabled(searching)

            if searched && candidates.isEmpty && !searching {
                Text("没有找到匹配的书目，可以改改书名或作者再试。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(candidates) { c in
                Button { Task { await apply(c) } } label: { candidateRow(c) }
                    .buttonStyle(.plain)
                    .disabled(applyingID != nil)
                if c.id != candidates.last?.id { Divider() }
            }
        }
    }

    private func candidateRow(_ c: YUEMetadataCandidate) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: c.coverURL) { phase in
                if let img = phase.image {
                    img.resizable().scaledToFill()
                } else {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(.tertiarySystemFill))
                        .overlay(Image(systemName: "book.closed").foregroundStyle(.secondary))
                }
            }
            .frame(width: 44, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(c.title).font(.subheadline.weight(.medium)).lineLimit(2)
                if !c.author.isEmpty {
                    Text(c.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let p = c.publisher, !p.isEmpty {
                    Text(p).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(c.summary == nil ? c.source : "\(c.source) · 有简介")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            if applyingID == c.id {
                ProgressView()
            } else {
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 4)
    }

    // MARK: 动作

    private func search() async {
        searching = true
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        candidates = await YUEMetadataFetcher.search(title: t.isEmpty ? book.title : t, author: author)
        searching = false
        searched = true
    }

    /// 应用候选：封面（下载成功才换）、简介、出版社
    private func apply(_ c: YUEMetadataCandidate) async {
        applyingID = c.id
        defer { applyingID = nil }
        var applied: [String] = []
        if let url = c.coverURL {
            if let data = await YUEMetadataFetcher.downloadImage(url) {
                coverChange = .image(data)
                applied.append("封面")
            }
        }
        if let s = c.summary, !s.isEmpty { summary = s; applied.append("简介") }
        if let p = c.publisher, !p.isEmpty { publisher = p; applied.append("出版社") }
        if applied.isEmpty { message = "这一项没有可用的封面、简介或出版社" }
    }

    private func save() {
        var b = library.books.first { $0.id == book.id } ?? book
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = publisher.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        b.title = t.isEmpty ? b.title : t
        b.author = a.isEmpty ? "未知作者" : a
        b.publisher = p.isEmpty ? nil : p
        b.summary = s.isEmpty ? nil : s

        switch coverChange {
        case .unchanged:
            library.update(b)
            dismiss()
        case .restoreDefault:
            let def = YUECoverArt.defaultCoverFile(for: b)
            b.coverFile = def
            if def != nil {
                var probe = b
                probe.coverFile = def
                if let c = YUECoverArt.averageColor(for: probe) { b.coverHex = YUECoverArt.hex(of: c) }
            } else {
                // 没有默认封面图：回到按书名固定的纯色
                b.coverHex = YUEBookParser.stableColor(for: b.title)
            }
            library.update(b)
            dismiss()
        case .image(let data):
            saving = true
            let bookID = b.id
            let edited = b
            Task {
                let stored = await Task.detached(priority: .userInitiated) {
                    YUECoverArt.storeNew(data, for: bookID, tag: "custom")
                }.value
                var final = edited
                if let stored {
                    final.coverFile = stored.file
                    final.coverHex = stored.hex
                } else {
                    message = "封面保存失败，其余信息已保存"
                }
                library.update(final)
                saving = false
                if stored != nil { dismiss() }
            }
        }
    }
}
