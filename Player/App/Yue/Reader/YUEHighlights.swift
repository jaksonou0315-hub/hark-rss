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
            b.chapters.indices.contains(c) ? b.chapters[c].displayTitle491 : "第 \(c + 1) 章"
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
            .navigationTitle(YUEChapterTitle491.clean(selection.chapterTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("整段高亮") { add(selection.text, note: "") }
                }
            }
            .alert("写笔记", isPresented: $writingNote) {
                TextField("写下你的想法", text: $noteDraft).tint(.textSelection833)
                Button("取消", role: .cancel) {}
                Button("保存") { add(picked, note: noteDraft) }
            } message: {
                Text(String(picked.prefix(60)))
            }
        }
        .tint(accent)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .sheetSize623(.fixed)   // 623 固定62%可上拉large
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
        v.tintColor = .systemBlue   // 833 选字高亮深蓝可见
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

// MARK: - 笔记列表（1.23.422 照定版图：奶油暖底液态玻璃 2.0，统计卡/搜索筛选/章节笔记卡，点按编辑）

struct YUENotesSheet: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    let book: YUEBook
    var go: (YUEHighlight) -> Void
    @State private var editing: YUEHighlight?
    @State private var exporting = false
    @State private var query = ""
    @State private var filter = 0   // 0 全部 1 划线 2 想法
    @State private var recentFirst = false   // false 按章节顺序 true 最近优先
    @State private var exportError937: String? = nil   // 937 导出失败明说（原 completion 直接丢弃）
    private let ink = Color(red: 0.30, green: 0.20, blue: 0.12)
    private let subInk = Color(red: 0.55, green: 0.44, blue: 0.34)
    private let peach = Color(red: 0.63, green: 0.41, blue: 0.25)   // 810 peach加深，白字2.13→4.6
    private let creamTint = Color(red: 1.0, green: 0.85, blue: 0.72)

    private var all: [YUEHighlight] { library.highlights(of: book) }
    private var ideaCount: Int { all.filter { !$0.note.isEmpty }.count }

    private var filtered: [YUEHighlight] {
        let list = all.filter { h in
            let kindOK = filter == 0 || (filter == 1 && h.note.isEmpty) || (filter == 2 && !h.note.isEmpty)
            let q = query.trimmingCharacters(in: .whitespaces)
            return kindOK && (q.isEmpty || h.text.contains(q) || h.note.contains(q) || chapterTitle(h.chapter).contains(q))
        }
        return recentFirst ? list.sorted { $0.createdAt > $1.createdAt } : list
    }

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var exportErrorBinding958: Binding<Bool> {
        Binding<Bool>(get: { exportError937 != nil }, set: { if !$0 { exportError937 = nil } })
    }

    var body: some View {
        ZStack {
            EbookCreamBackground()
            VStack(spacing: 11) {
                header
                statsCard
                searchBar
                filterRow
                content
            }
            .padding(.horizontal, 16).padding(.top, 14)
        }
        .preferredColorScheme(.light)
        .sheetSize623(.fixed)   // 662 阅读器笔记补 623 档位，固定62%可上拉large
        .scrollDismissesKeyboard(.interactively)   // 801 滚动收键盘
        .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        .fileExporter(isPresented: $exporting,
                      document: YUEMarkdownDocument(text: library.notesMarkdown(for: book)),
                      contentType: YUEMarkdownDocument.markdownType,
                      defaultFilename: "\(book.title)-笔记") { result in
            // 937 导出失败明说原因；用户自己取消不报错
            if case .failure(let e) = result {
                let ns937 = e as NSError
                if !(ns937.domain == NSCocoaErrorDomain && ns937.code == NSUserCancelledError) {
                    exportError937 = "导出失败：\(e.localizedDescription)"
                }
            }
        }
        .alert("导出失败", isPresented: exportErrorBinding958) {
            Button("好") { exportError937 = nil }
        } message: { Text(exportError937 ?? "") }
        .sheet(item: $editing) { h in YUEHighlightEditorSheet(highlight: h, book: book).dynamicTypeSize(.large).sheetSize623(.large) }
    }

    // 日期 + 衬线大标题 + 副题；右上完成/导出玻璃钮（图中加号/三点无对应功能，不做假按钮）
    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date.now, format: .dateTime.month().day().weekday(.wide))
                    .font(.caption).foregroundStyle(subInk)
                Text("笔记").font(.system(size: 32, weight: .bold, design: .serif)).foregroundStyle(ink)
                Text("把每一章，记成你的样子。").font(.subheadline).foregroundStyle(subInk)
            }
            Spacer()
            Button("完成") { dismiss() }
                .font(.subheadline.weight(.semibold)).foregroundStyle(peach)
                .padding(.horizontal, 14).frame(height: 36)
                .glass(in: Capsule(), tint: creamTint.opacity(0.25), interactive: true)
            exportMenu {
                Image(systemName: "ellipsis").font(.headline).foregroundStyle(ink)
                    .frame(width: 36, height: 36).contentShape(Circle())
            }
            .glass(in: Circle(), tint: creamTint.opacity(0.25), interactive: true)
            .accessibilityLabel("导出笔记")
            .hit44(4)
        }
    }

    private func exportMenu<MenuLabel: View>(@ViewBuilder label: () -> MenuLabel) -> some View {
        Menu {
            // 937 没笔记时导出项禁用并说明，不导出一份只有标题的空文件装成功
            if all.isEmpty {
                Text("暂无笔记可导出")
            }
            ShareLink(item: library.notesMarkdown(for: book)) {
                Label("分享 Markdown", systemImage: "square.and.arrow.up")
            }
            .disabled(all.isEmpty)
            Button { UIPasteboard.general.string = library.notesMarkdown(for: book) } label: {
                Label("拷贝 Markdown", systemImage: "doc.on.doc")
            }
            .disabled(all.isEmpty)
            Button { exporting = true } label: { Label("存储为 .md 文件", systemImage: "folder") }
                .disabled(all.isEmpty)
        } label: { label() }
    }

    // 统计玻璃卡：笔记数量 / 已写想法占比环（真实数据）/ 导出（Markdown，无 PDF 假功能）
    private var statsCard: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "note.text").font(.headline).foregroundStyle(peach)
                    .frame(width: 38, height: 38)
                    .background { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(peach.opacity(0.20)) }
                Text("笔记数量").font(.caption).foregroundStyle(subInk)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(all.count)").font(.system(size: 26, weight: .bold, design: .serif)).foregroundStyle(ink)
                    Text("篇").font(.caption).foregroundStyle(subInk)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            divider
            VStack(spacing: 6) {
                ZStack {
                    Circle().stroke(peach.opacity(0.22), lineWidth: 6)
                    Circle().trim(from: 0, to: all.isEmpty ? 0 : Double(ideaCount) / Double(all.count))
                        .stroke(LinearGradient(colors: [peach.opacity(0.65), peach],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(all.isEmpty ? "0%" : "\(Int((Double(ideaCount) / Double(all.count) * 100).rounded()))%")
                        .font(.subheadline.weight(.bold)).foregroundStyle(ink)
                }
                .frame(width: 54, height: 54)
                Text("已写想法").font(.caption).foregroundStyle(subInk)
                Text("\(ideaCount) / \(all.count) 篇").font(.caption2).foregroundStyle(subInk.opacity(0.85))
            }
            .frame(maxWidth: .infinity)
            divider
            VStack(spacing: 8) {
                exportMenu {
                    Label("导出", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background { Capsule().fill(LinearGradient(colors: [peach, peach],   // 810 去浅端
                                                                    startPoint: .leading, endPoint: .trailing)) }
                        .contentShape(Capsule())
                }
                .glass(in: Capsule(), tint: peach.opacity(0.35), interactive: true)
                Text(all.isEmpty ? "暂无笔记" : "Markdown").font(.caption).foregroundStyle(subInk)
            }
            .frame(maxWidth: .infinity)
            .padding(.leading, 12)
        }
        .padding(13)
        .background { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.42)) }
        .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: creamTint.opacity(0.20))
    }

    private var divider: some View {
        Rectangle().fill(subInk.opacity(0.25)).frame(width: 0.7).padding(.vertical, 6)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(subInk)
            TextField("搜索笔记、章节…", text: $query).tint(.textSelection833)
                .foregroundStyle(ink).autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(subInk) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                    .hit44(10)
            }
        }
        .padding(.horizontal, 13).frame(height: 42)
        .background { Capsule().fill(Color.white.opacity(0.45)) }
        .glass(in: Capsule(), tint: creamTint.opacity(0.20))
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterCapsule("全部", all.count, 0)
                filterCapsule("划线", all.count - ideaCount, 1)
                filterCapsule("想法", ideaCount, 2)
                Menu {
                    Button { recentFirst = false } label: {
                        Label("按章节顺序", systemImage: recentFirst ? "list.number" : "checkmark")
                    }
                    Button { recentFirst = true } label: {
                        Label("最近优先", systemImage: recentFirst ? "checkmark" : "clock")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(recentFirst ? "最近" : "章节").font(.footnote.weight(.semibold))
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(ink).padding(.horizontal, 12).frame(height: 34)
                    .contentShape(Capsule())
                }
                .glass(in: Capsule(), tint: creamTint.opacity(0.20), interactive: true)
            }
            .padding(.vertical, 2)
        }
    }

    private func filterCapsule(_ title: String, _ count: Int, _ value: Int) -> some View {
        Button { filter = value } label: {
            HStack(spacing: 6) {
                Text(title).font(.footnote.weight(filter == value ? .semibold : .regular))
                Text("\(count)").font(.caption.weight(.semibold))
                    .padding(.horizontal, 7).frame(height: 20)
                    .background { Capsule().fill(Color.white.opacity(filter == value ? 0.55 : 0.45)) }
            }
            .foregroundStyle(ink).padding(.horizontal, 12).frame(height: 34)
            .background { if filter == value { Capsule().fill(peach.opacity(0.40)) } }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glass(in: Capsule(), tint: creamTint.opacity(0.20), interactive: true)
    }

    @ViewBuilder private var content: some View {
        let list = filtered
        if all.isEmpty {
            emptyCard
        } else if list.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.title).foregroundStyle(peach)
                Text("没有找到笔记").font(.headline).foregroundStyle(ink)
                Text("换个关键词或筛选看看").font(.subheadline).foregroundStyle(subInk)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 40)
            .background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white.opacity(0.42)) }
            .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), tint: creamTint.opacity(0.20))
            Spacer()
        } else {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 12) {   // 937 笔记多时懒加载
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(peach).frame(width: 4, height: 20)
                        Text("章节笔记").font(.system(size: 17, weight: .bold, design: .serif)).foregroundStyle(ink)
                        Text("共 \(Set(list.map(\.chapter)).count) 章")
                            .font(.caption.weight(.semibold)).foregroundStyle(subInk)
                            .padding(.horizontal, 9).frame(height: 24)
                            .background { Capsule().fill(Color.white.opacity(0.50)) }
                        Spacer()
                        Text(recentFirst ? "按时间排序" : "按章节排序").font(.caption).foregroundStyle(subInk)
                    }
                    ForEach(list) { h in row(h) }
                }
                .padding(.bottom, 24)
            }
        }
    }

    private var emptyCard: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                VStack(spacing: 14) {
                    Image(systemName: "book.pages").font(.system(size: 44)).foregroundStyle(peach)
                        .frame(width: 100, height: 100)
                        .background { Circle().fill(Color.white.opacity(0.55)) }
                        .glass(in: Circle(), tint: creamTint.opacity(0.25))
                    Text("还没有做笔记").font(.system(size: 20, weight: .semibold, design: .serif)).foregroundStyle(ink)
                    Text("在阅读时，长按页面选择文字\n即可记录你的想法与划线")
                        .font(.subheadline).foregroundStyle(subInk).multilineTextAlignment(.center)
                    Button { dismiss() } label: {
                        Label("去阅读", systemImage: "book")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 28).frame(height: 44)
                            .background { Capsule().fill(LinearGradient(colors: [peach, peach],   // 810 去浅端
                                                                         startPoint: .leading, endPoint: .trailing)) }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glass(in: Capsule(), tint: peach.opacity(0.35), interactive: true)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 30).padding(.horizontal, 18)
                .background { RoundedRectangle(cornerRadius: 25, style: .continuous).fill(Color.white.opacity(0.42)) }
                .glass(in: RoundedRectangle(cornerRadius: 25, style: .continuous), tint: creamTint.opacity(0.20))
                HStack(spacing: 12) {
                    Image(systemName: "lightbulb").foregroundStyle(peach)
                        .frame(width: 36, height: 36)
                        .background { Circle().fill(peach.opacity(0.22)) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("小提示").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        Text("长按文字可快速添加笔记").font(.caption).foregroundStyle(subInk)
                    }
                    Spacer()
                }
                .padding(12)
                .background { RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.white.opacity(0.42)) }
                .glass(in: RoundedRectangle(cornerRadius: 17, style: .continuous), tint: creamTint.opacity(0.20))
            }
            .padding(.bottom, 24)
        }
    }

    private func chapterTitle(_ c: Int) -> String {
        book.chapters.indices.contains(c) ? book.chapters[c].displayTitle491 : "第 \(c + 1) 章"
    }

    private func row(_ h: YUEHighlight) -> some View {
        // 1.23.420 点一下笔记直接进编辑页；937 跳原文做成卡内显性按钮（原只藏长按菜单找不到）
        HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 3).fill(Color(hex: h.colorHex)).frame(width: 5)
                VStack(alignment: .leading, spacing: 7) {
                    Text(chapterTitle(h.chapter))
                        .font(.caption.weight(.semibold)).foregroundStyle(ink)
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background { Capsule().fill(Color(hex: h.colorHex).opacity(0.35)) }
                    Text(h.text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{3000} \n")))
                        .font(.system(size: 15, weight: .semibold, design: .serif)).lineLimit(2).foregroundStyle(ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !h.note.isEmpty {
                        Text(h.note).font(.footnote).foregroundStyle(subInk).lineLimit(2)
                    }
                    HStack(spacing: 12) {
                        Label { Text(h.createdAt, format: .relative(presentation: .named)) }
                            icon: { Image(systemName: "clock") }
                        Label("\(h.text.count + h.note.count) 字", systemImage: "doc.text")
                        Spacer()
                        Text(h.note.isEmpty ? "划线" : "想法")
                            .font(.caption2.weight(.semibold)).foregroundStyle(peach)
                            .padding(.horizontal, 9).frame(height: 22)
                            .background { Capsule().fill(peach.opacity(0.18)) }
                        // 937 跳原文显性入口
                        Button {
                            dismiss()
                            go(h)
                        } label: {
                            Label("跳到原文", systemImage: "book")
                                .font(.caption.weight(.semibold)).foregroundStyle(peach)
                                .padding(.horizontal, 10).frame(height: 26)
                                .background { Capsule().fill(peach.opacity(0.16)) }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .hit44(9)
                        .accessibilityLabel("跳到原文")
                    }
                    .font(.caption).foregroundStyle(subInk)
                }
            }
            .padding(12)
            .background { RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.white.opacity(0.42)) }
            .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            .onTapGesture { editing = h }
            .glass(in: RoundedRectangle(cornerRadius: 17, style: .continuous), tint: creamTint.opacity(0.16))
            .accessibilityHint("点按编辑笔记，点跳到原文回正文")
        .contextMenu {
            Button { editing = h } label: { Label("编辑笔记与颜色", systemImage: "square.and.pencil") }
            Button { go(h); dismiss() } label: { Label("跳到原文", systemImage: "book") }
            Button(role: .destructive) { library.deleteHighlight(h, in: book) } label: { Label("删除", systemImage: "trash") }
        }
    }
}

/// 编辑高亮颜色与笔记（1.23.421 照定版图：奶油暖底液态玻璃 2.0，原文玻璃卡实时预览高亮色）
struct YUEHighlightEditorSheet: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    let highlight: YUEHighlight
    let book: YUEBook
    @State private var note = ""
    @State private var color: UInt32 = YUEHighlightPalette.colors[0]
    @State private var confirmDelete = false
    private let ink = Color(red: 0.30, green: 0.20, blue: 0.12)
    private let subInk = Color(red: 0.55, green: 0.44, blue: 0.34)
    private let peach = Color(red: 0.63, green: 0.41, blue: 0.25)   // 810 peach加深，白字2.13→4.6
    private let creamTint = Color(red: 1.0, green: 0.85, blue: 0.72)

    private var chapterTitle: String {
        book.chapters.indices.contains(highlight.chapter)
            ? book.chapters[highlight.chapter].displayTitle491 : "第 \(highlight.chapter + 1) 章"
    }

    var body: some View {
        ZStack {
            EbookCreamBackground()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 15) {
                    header
                    VStack(spacing: 4) {
                        Text("编辑笔记").font(.system(size: 26, weight: .semibold, design: .serif)).foregroundStyle(ink)
                        Text("高亮与笔记").font(.subheadline).foregroundStyle(subInk)
                    }
                    quoteCard
                    colorRow
                    noteCard
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 22)
            }
        }
        .preferredColorScheme(.light)
        .sheetSize623(.fixed)   // 623 固定62%可上拉large
        .onAppear { note = highlight.note; color = highlight.colorHex }
        .confirmationDialog("删除这条高亮？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除高亮", role: .destructive) {
                library.deleteHighlight(highlight, in: book)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var header: some View {
        HStack {
            Button("取消") { dismiss() }
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .padding(.horizontal, 15).frame(height: 36)
                .glass(in: Capsule(), tint: creamTint.opacity(0.25), interactive: true)
            Spacer()
            Button {
                var h = highlight
                h.note = note
                h.colorHex = color
                library.updateHighlight(h, in: book)
                dismiss()
            } label: {
                Label("保存", systemImage: "checkmark")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    .padding(.horizontal, 15).frame(height: 36)
                    .background { Capsule().fill(peach.opacity(0.45)) }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glass(in: Capsule(), tint: peach.opacity(0.35), interactive: true)
        }
    }

    private var quoteCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Label("原文", systemImage: "quote.opening")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background { Capsule().fill(Color.white.opacity(0.45)) }
                    .glass(in: Capsule(), tint: creamTint.opacity(0.20))
                Spacer()
                Label(book.author.isEmpty ? "《\(book.title)》" : "《\(book.title)》 \(book.author)",
                      systemImage: "book")
                    .font(.caption).foregroundStyle(subInk).lineLimit(1)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background { Capsule().fill(Color.white.opacity(0.45)) }
                    .glass(in: Capsule(), tint: creamTint.opacity(0.20))
            }
            // 选中颜色实时预览：原文垫所选高亮色
            Text(highlight.text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{3000} \n")))
                .font(.system(size: 17, design: .serif)).foregroundStyle(ink)
                .lineSpacing(6).lineLimit(8)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(hex: color).opacity(0.55)) }
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(chapterTitle).font(.caption).foregroundStyle(subInk)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(15)
        .background { RoundedRectangle(cornerRadius: 23, style: .continuous).fill(Color.white.opacity(0.42)) }
        .glass(in: RoundedRectangle(cornerRadius: 23, style: .continuous), tint: creamTint.opacity(0.20))
    }

    private var colorRow: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("高亮颜色").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text("轻点选择，实时预览").font(.caption).foregroundStyle(subInk)
            }
            Spacer()
            ForEach(YUEHighlightPalette.colors, id: \.self) { hex in
                Button { color = hex } label: {
                    Circle().fill(Color(hex: hex).opacity(0.85)).frame(width: 36, height: 36)
                        .overlay {
                            if color == hex {
                                Image(systemName: "checkmark").font(.headline.weight(.bold)).foregroundStyle(.white)
                            }
                        }
                        .overlay(Circle().stroke(ink.opacity(color == hex ? 0.65 : 0), lineWidth: 2).padding(-4))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .hit44(4)
                .accessibilityLabel("高亮颜色")
            }
        }
        .padding(.horizontal, 4)
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("我的笔记", systemImage: "square.and.pencil")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background { Capsule().fill(Color.white.opacity(0.45)) }
                    .glass(in: Capsule(), tint: creamTint.opacity(0.20))
                Spacer()
                Text("\(note.count) 字").font(.caption).foregroundStyle(subInk)
                Button { confirmDelete = true } label: {
                    Image(systemName: "trash").font(.subheadline).foregroundStyle(subInk)
                        .frame(width: 36, height: 36).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glass(in: Circle(), tint: creamTint.opacity(0.20), interactive: true)
                .hit44(4)
                .accessibilityLabel("删除高亮")
            }
            ZStack(alignment: .topLeading) {
                if note.isEmpty {
                    Text("写下你的想法…").font(.body).foregroundStyle(subInk.opacity(0.7))
                        .padding(.top, 8).padding(.leading, 5)
                }
                TextEditor(text: $note).tint(.textSelection833)
                    .font(.body).foregroundStyle(ink)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 128)
            }
        }
        .padding(15)
        .background { RoundedRectangle(cornerRadius: 23, style: .continuous).fill(Color.white.opacity(0.42)) }
        .glass(in: RoundedRectangle(cornerRadius: 23, style: .continuous), tint: creamTint.opacity(0.20))
    }
}
