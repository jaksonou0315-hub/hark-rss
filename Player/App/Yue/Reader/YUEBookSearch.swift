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
        guard !needle.isEmpty else { return [] }
        var hits: [YUESearchHit] = []
        for c in chapters where hits.count < limit {
            // 937 搜索任务真取消：逐章查取消（改词/清空/关页后旧搜索立刻停，不再整本扫完）
            if Task.isCancelled { return hits }
            let orig = c.text as NSString
            let ns = YUEChineseConverter.convertPreservingLength(c.text, mode: mode) as NSString
            var from = 0
            while from < ns.length, hits.count < limit {
                if Task.isCancelled { return hits }   // 937 章内命中循环同样查取消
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
                from = max(NSMaxRange(r), r.location + 1)   // 937 零长命中不死循环
            }
        }
        return hits
    }
}

struct YUEBookSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let book: YUEBook
    /// 返回是否定位成功；失败时本页明说且不关闭（937 定位失败不明说=点了没反应像假钮）
    var onSelect: (YUESearchHit) -> Bool
    @State private var query = ""
    @AppStorage("searchIgnoreVariant") private var ignoreVariant = true
    @State private var hits: [YUESearchHit] = []
    @State private var searching = false
    @State private var searched = false
    @State private var task: Task<Void, Never>?
    @State private var searchTask937: Task<[YUESearchHit], Never>?   // 937 可真取消的后台搜索
    @State private var searchSeq937 = 0                              // 937 旧结果序号，过期不回填
    @State private var locateError937: String? = nil

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var locateErrorBinding958: Binding<Bool> {
        Binding<Bool>(get: { locateError937 != nil }, set: { if !$0 { locateError937 = nil } })
    }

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
                                if onSelect(hit) {
                                    dismiss()
                                } else {
                                    locateError937 = "没能在正文里定位到这处原文（内容可能已变化），已停留在搜索结果。"
                                }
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
            // 937 改词重搜（防抖）+ 旧结果立即清除：输入一变旧 hits 就撤下，
            // 不留上一词的结果可点；清空 query 同样清干净不留旧 hits
            .onChange(of: query) { _, _ in scheduleSearch937() }
            .alert("定位失败", isPresented: locateErrorBinding958) {
                Button("好") { locateError937 = nil }
            } message: { Text(locateError937 ?? "") }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)   // 518 取消上方返回/完成键，右滑返回，搜索框整宽
            .onDisappear { task?.cancel(); searchTask937?.cancel() }   // 937 关页真取消后台搜索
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

    /// 937 改词防抖重搜：先清旧结果，停手约 0.35 秒再搜；清空立即清干净
    private func scheduleSearch937() {
        task?.cancel()
        searchTask937?.cancel()
        searchSeq937 += 1
        hits = []
        searched = false
        locateError937 = nil
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { searching = false; return }
        searching = true
        let seq937 = searchSeq937
        task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, seq937 == searchSeq937 else { return }
            run()
        }
    }

    private func run() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            // 937 空 query 不留旧 hits（原 guard 直接 return，旧结果还挂着）
            task?.cancel(); searchTask937?.cancel(); searchSeq937 += 1
            hits = []; searched = false; searching = false
            return
        }
        task?.cancel()
        searchTask937?.cancel()   // 937 旧后台搜索真取消（原 detached 取消外层也停不下来）
        searchSeq937 += 1
        let seq937 = searchSeq937
        searching = true
        let ignore = ignoreVariant
        let chapters = book.chapters
        let bg937 = Task.detached(priority: .userInitiated) {
            YUEBookSearch.search(q, in: chapters, ignoreVariant: ignore)
        }
        searchTask937 = bg937
        task = Task { @MainActor in
            let result = await bg937.value
            // 937 过期结果不回填（改词后旧搜索即使跑完也不覆盖新状态）
            guard !Task.isCancelled, seq937 == searchSeq937 else { return }
            hits = result
            searching = false
            searched = true
        }
    }
}
