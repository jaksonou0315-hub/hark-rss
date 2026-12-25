// 全文搜索（改编自「书斋」ReaderSession+Search / SearchView，合并进「阅」2026-12-13）
// 在 Book.chapters 的正文里搜（TXT 原文、EPUB 纯文本），可选繁简不敏感
import SwiftUI

struct YUESearchHit: Identifiable, Hashable, Sendable {
    let id = UUID()
    let chapter: Int
    let offset: Int          // 章内 UTF-16 偏移
    let length: Int
    let snippet: String      // 前后文
    let anchor: String       // 从命中处起、到行尾为止的最多 16 字，用于在分页里定位
}

enum YUEBookSearch {
    static let limit = 500

    static func search(_ query: String, in chapters: [YUEChapter], ignoreVariant: Bool) -> [YUESearchHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let mode: YUEConversionMode = ignoreVariant ? .toSimplified : .none
        let needle = YUEChineseConverter.convert(q, mode: mode)
        var hits: [YUESearchHit] = []
        for c in chapters where hits.count < limit {
            let orig = c.text as NSString
            let ns = YUEChineseConverter.convertPreservingLength(c.text, mode: mode) as NSString
            var from = 0
            while from < ns.length, hits.count < limit {
                let r = ns.range(of: needle, options: .caseInsensitive,
                                 range: NSRange(location: from, length: ns.length - from))
                if r.location == NSNotFound { break }
                let s = max(0, r.location - 20), e = min(orig.length, NSMaxRange(r) + 30)
                let snip = orig.substring(with: NSRange(location: s, length: e - s))
                    .replacingOccurrences(of: "\n", with: " ")
                let tail = orig.substring(with: NSRange(location: r.location, length: min(16, orig.length - r.location)))
                let anchor = tail.components(separatedBy: "\n").first ?? tail
                hits.append(YUESearchHit(chapter: c.id, offset: r.location, length: r.length,
                                      snippet: snip, anchor: anchor))
                from = NSMaxRange(r)
            }
        }
        return hits
    }
}

struct YUEBookSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let book: YUEBook
    var onSelect: (YUESearchHit) -> Void
    @State private var query = ""
    @AppStorage("searchIgnoreVariant") private var ignoreVariant = true
    @State private var hits: [YUESearchHit] = []
    @State private var searching = false
    @State private var searched = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("繁简不敏感", isOn: $ignoreVariant)
                        .onChange(of: ignoreVariant) { _, _ in run() }
                        .listRowBackground(Color.clear)
                }
                if searching {
                    HStack { ProgressView(); Text("搜索中…").foregroundStyle(.secondary) }
                        .listRowBackground(Color.clear)
                } else if searched {
                    Section(hits.count >= YUEBookSearch.limit ? "结果过多，仅显示前 \(YUEBookSearch.limit) 条" : "共 \(hits.count) 条") {
                        ForEach(hits) { hit in
                            Button {
                                onSelect(hit)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(title(hit.chapter)).font(.caption).foregroundStyle(.secondary)
                                    Text(hit.snippet).font(.subheadline).foregroundStyle(.primary).lineLimit(3)
                                }
                            }
                            .listRowBackground(Color.clear)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { EbookCreamBackground() }   // 1.23.455 电子书恢复之前：奶油暖底，撤销450海报背景
            .environment(\.colorScheme, .light)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索全文")
            .tint(.textSelection833)   // 833 搜索框选区深蓝可见
            .onSubmit(of: .search) { run() }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)   // 518 取消上方返回/完成键，右滑返回，搜索框整宽
            .onDisappear { task?.cancel() }
        }
        .searchSwipeBack518 { dismiss() }
        .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        // 605 初始空态约180(导航栏44+搜索框+繁简开关行), 固定200档不空; 结果出来不自动长高
        // (防键盘顶起时跳动), 用户上拉 large 看结果。档位集合恒定, 无状态切换跳变。
        .environment(\.colorScheme, .light)   // 849 奶油底标题/搜索框同钉浅色，夜间主题不白字压奶油
        .preferredColorScheme(.light)
        .sheetSize623(.fixed)   // 623 搜索结果固定62%
    }

    private func title(_ c: Int) -> String {
        book.chapters.indices.contains(c) ? book.chapters[c].displayTitle491 : "第 \(c + 1) 章"
    }

    private func run() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        task?.cancel()
        searching = true
        let ignore = ignoreVariant
        let chapters = book.chapters
        task = Task {
            let result = await Task.detached(priority: .userInitiated) {
                YUEBookSearch.search(q, in: chapters, ignoreVariant: ignore)
            }.value
            if Task.isCancelled { return }
            hits = result
            searching = false
            searched = true
        }
    }
}
