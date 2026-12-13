// 高亮与笔记（改编自「书斋」Highlight / HighlightEditorView / NotesView / MarkdownExporter，合并进「阅」2026-12-13）
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum YUEHighlightPalette {
    static let colors: [UInt32] = [0xFFD54F, 0x81C784, 0x64B5F6, 0xF48FB1, 0xCE93D8]
}

// MARK: - 书库：高亮数据

extension YUELibrary {
    func highlights(of b: YUEBook) -> [YUEHighlight] {
        (highlights[b.id] ?? []).sorted { ($0.chapter, $0.createdAt) < ($1.chapter, $1.createdAt) }
    }

    func addHighlight(to b: YUEBook, chapter: Int, text: String, note: String = "", colorHex: UInt32 = YUEHighlightPalette.colors[0]) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        highlights[b.id, default: []].append(YUEHighlight(chapter: chapter, text: t, note: note, colorHex: colorHex))
        save()
    }

    func updateHighlight(_ h: YUEHighlight, in b: YUEBook) {
        guard let i = highlights[b.id]?.firstIndex(where: { $0.id == h.id }) else { return }
        highlights[b.id]?[i] = h
        save()
    }

    func deleteHighlight(_ h: YUEHighlight, in b: YUEBook) {
        highlights[b.id]?.removeAll { $0.id == h.id }
        save()
    }

    /// 导出 Markdown：# 书名 / ## 章节 / > 原文 / 笔记：…
    func notesMarkdown(for b: YUEBook) -> String {
        func title(_ c: Int) -> String {
            b.chapters.indices.contains(c) ? b.chapters[c].title : "第 \(c + 1) 章"
        }
        var out = "# \(b.title)\n"
        if !b.author.isEmpty { out += "\n作者：\(b.author)\n" }
        let items = highlights(of: b)
        var current = -1
        for h in items {
            if h.chapter != current {
                current = h.chapter
                out += "\n## \(title(current))\n"
            }
            let quote = h.text.trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: .newlines)
                .map { "> " + $0.trimmingCharacters(in: CharacterSet(charactersIn: "\u{3000} ")) }
                .joined(separator: "\n")
            out += "\n\(quote)\n"
            let note = h.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !note.isEmpty { out += "\n笔记：\(note)\n" }
        }
        if items.isEmpty { out += "\n（暂无高亮与笔记）\n" }
        return out
    }
}

/// 导出用的 Markdown 文档（fileExporter）
struct YUEMarkdownDocument: FileDocument {
    static let markdownType: UTType = UTType("net.daringfireball.markdown") ?? .plainText
    static var readableContentTypes: [UTType] { [markdownType, .plainText] }
    var text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        let data = configuration.file.regularFileContents ?? Data()
        text = String(decoding: data, as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

// MARK: - 长按后的选择面板：选中文字 → 菜单「高亮」「笔记」

/// 长按页面（翻页模式）或段落（滚动模式）时要选择的文字
struct YUEPassageSelection: Identifiable {
    let id = UUID()
    let chapter: Int
    let chapterTitle: String
    let text: String
}

struct YUEPassageSelectSheet: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    let selection: YUEPassageSelection
    let book: YUEBook
    let theme: YUEReaderTheme
    let font: YUEReaderFont
    let fontSize: Double
    let lineSpacing: Double
    var accent: Color = .yueAccent

    @State private var picked = ""
    @State private var noteDraft = ""
    @State private var writingNote = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                YUESelectableTextView(text: selection.text,
                                   font: font.uiFont(fontSize),
                                   textColor: UIColor(theme.fg),
                                   lineSpacing: lineSpacing,
                                   onHighlight: { add($0, note: "") },
                                   onNote: { t in picked = t; noteDraft = ""; writingNote = true })
                Text("拖动选择文字，在弹出的菜单里点「高亮」或「笔记」")
                    .font(.footnote).foregroundStyle(theme.fg.opacity(0.55))
                    .padding(.vertical, 12)
            }
            .background(theme.bg.ignoresSafeArea())
            .navigationTitle(selection.chapterTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("整段高亮") { add(selection.text, note: "") }
                }
            }
            .alert("写笔记", isPresented: $writingNote) {
                TextField("写下你的想法", text: $noteDraft)
                Button("取消", role: .cancel) {}
                Button("保存") { add(picked, note: noteDraft) }
            } message: {
                Text(String(picked.prefix(60)))
            }
        }
        .tint(accent)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .presentationDetents([.medium, .large])
    }

    private func add(_ text: String, note: String) {
        library.addHighlight(to: book, chapter: selection.chapter, text: text, note: note)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}

/// 可选择、不可编辑的 UITextView，编辑菜单加「高亮」「笔记」（iOS 16+ editMenuForTextIn）
struct YUESelectableTextView: UIViewRepresentable {
    let text: String
    let font: UIFont
    let textColor: UIColor
    let lineSpacing: Double
    var onHighlight: (String) -> Void
    var onNote: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false
        v.isSelectable = true
        v.backgroundColor = .clear
        v.textContainerInset = UIEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        v.delegate = context.coordinator
        v.attributedText = attributed()
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        context.coordinator.parent = self
    }

    private func attributed() -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = CGFloat(lineSpacing)
        return NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: textColor, .paragraphStyle: style
        ])
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: YUESelectableTextView
        init(_ p: YUESelectableTextView) { parent = p }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            let full = (textView.text ?? "") as NSString
            guard range.length > 0, NSMaxRange(range) <= full.length else { return nil }
            let selected = full.substring(with: range)
            let highlight = UIAction(title: "高亮", image: UIImage(systemName: "highlighter")) { [weak self] _ in
                self?.parent.onHighlight(selected)
            }
            let note = UIAction(title: "笔记", image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
                self?.parent.onNote(selected)
            }
            return UIMenu(children: [highlight, note] + suggestedActions)
        }
    }
}

// MARK: - 笔记列表（按章分组，点按跳转，左滑删除，导出 Markdown）

struct YUENotesSheet: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    let book: YUEBook
    var go: (YUEHighlight) -> Void
    @State private var editing: YUEHighlight?
    @State private var exporting = false

    var body: some View {
        NavigationStack {
            Group {
                let list = library.highlights(of: book)
                if list.isEmpty {
                    ContentUnavailableView("还没有高亮", systemImage: "highlighter",
                                           description: Text("阅读时长按页面，选择文字后点「高亮」或「笔记」"))
                } else {
                    List {
                        ForEach(groupedChapters(list), id: \.self) { c in
                            Section(chapterTitle(c)) {
                                ForEach(list.filter { $0.chapter == c }) { h in
                                    row(h)
                                }
                                .onDelete { idx in
                                    let items = list.filter { $0.chapter == c }
                                    idx.map { items[$0] }.forEach { library.deleteHighlight($0, in: book) }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("笔记 · \(library.highlights(of: book).count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ShareLink(item: library.notesMarkdown(for: book)) {
                            Label("分享 Markdown", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            UIPasteboard.general.string = library.notesMarkdown(for: book)
                        } label: { Label("拷贝 Markdown", systemImage: "doc.on.doc") }
                        Button { exporting = true } label: {
                            Label("存储为 .md 文件", systemImage: "folder")
                        }
                    } label: { Image(systemName: "square.and.arrow.up") }
                }
            }
            .fileExporter(isPresented: $exporting,
                          document: YUEMarkdownDocument(text: library.notesMarkdown(for: book)),
                          contentType: YUEMarkdownDocument.markdownType,
                          defaultFilename: "\(book.title)-笔记") { _ in }
            .sheet(item: $editing) { h in YUEHighlightEditorSheet(highlight: h, book: book) }
        }
    }

    private func groupedChapters(_ list: [YUEHighlight]) -> [Int] {
        Array(Set(list.map(\.chapter))).sorted()
    }

    private func chapterTitle(_ c: Int) -> String {
        book.chapters.indices.contains(c) ? book.chapters[c].title : "第 \(c + 1) 章"
    }

    private func row(_ h: YUEHighlight) -> some View {
        Button { go(h); dismiss() } label: {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(Color(hex: h.colorHex)).frame(width: 4)
                VStack(alignment: .leading, spacing: 6) {
                    Text(h.text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{3000} \n")))
                        .font(.callout).lineLimit(4).foregroundStyle(.primary)
                    if !h.note.isEmpty {
                        Text(h.note).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                    }
                    Text(h.createdAt, format: .relative(presentation: .named))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
        .contextMenu {
            Button { editing = h } label: { Label("编辑笔记与颜色", systemImage: "square.and.pencil") }
            Button(role: .destructive) { library.deleteHighlight(h, in: book) } label: { Label("删除", systemImage: "trash") }
        }
        .swipeActions(edge: .leading) {
            Button { editing = h } label: { Label("编辑", systemImage: "square.and.pencil") }.tint(.orange)
        }
    }
}

/// 编辑高亮颜色与笔记
struct YUEHighlightEditorSheet: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    let highlight: YUEHighlight
    let book: YUEBook
    @State private var note = ""
    @State private var color: UInt32 = YUEHighlightPalette.colors[0]

    var body: some View {
        NavigationStack {
            Form {
                Section("原文") { Text(highlight.text).font(.callout).lineLimit(8) }
                Section("颜色") {
                    HStack(spacing: 16) {
                        ForEach(YUEHighlightPalette.colors, id: \.self) { hex in
                            Circle().fill(Color(hex: hex)).frame(width: 32, height: 32)
                                .overlay(Circle().stroke(Color.primary, lineWidth: color == hex ? 2 : 0))
                                .onTapGesture { color = hex }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("笔记") { TextEditor(text: $note).frame(minHeight: 120) }
                Section {
                    Button("删除高亮", role: .destructive) {
                        library.deleteHighlight(highlight, in: book)
                        dismiss()
                    }
                }
            }
            .navigationTitle("高亮与笔记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var h = highlight
                        h.note = note
                        h.colorHex = color
                        library.updateHighlight(h, in: book)
                        dismiss()
                    }
                }
            }
            .onAppear { note = highlight.note; color = highlight.colorHex }
        }
        .presentationDetents([.medium, .large])
    }
}
