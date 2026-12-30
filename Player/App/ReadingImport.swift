import SwiftUI

// MARK: - 1.23.216 阅读通道「扫描详情」：每个文件夹 / 新书的导入状态（只在本次运行里记，不落盘）

enum ImportStage: Int {
    case queued, copying, parsing, searchingMetadata, matching, downloadingCover, saving, completed, failed, skipped
    /// 对用户只显示 5 种
    var label: String {
        switch self {
        case .queued: return "排队"
        case .copying, .parsing: return "读取中"
        case .searchingMetadata, .matching, .downloadingCover, .saving: return "补全资料"
        case .completed: return "完成"
        case .failed: return "失败"
        case .skipped: return "跳过"
        }
    }
    var active: Bool { self != .completed && self != .failed && self != .skipped }
    var color: Color {
        // 969 扫描详情改浅纸底：系统蓝/橙/绿压同色 16% 胶囊对比不足，换深一档同色相
        switch self {
        case .queued: return Color(red: 0.42, green: 0.40, blue: 0.38)
        case .copying, .parsing: return Color(red: 0.05, green: 0.35, blue: 0.85)
        case .searchingMetadata, .matching, .downloadingCover, .saving: return Color(red: 0.82, green: 0.42, blue: 0.02)
        case .completed: return Color(red: 0.08, green: 0.52, blue: 0.24)
        case .failed: return Color(red: 0.85, green: 0.16, blue: 0.14)
        case .skipped: return Color(red: 0.42, green: 0.40, blue: 0.38)
        }
    }
}

@MainActor
final class ReadImport: ObservableObject {
    static let shared = ReadImport()
    struct Item: Identifiable {
        var id: String
        var name: String
        var kind: ReadKind
        var stage: ImportStage
        var error: String?
        var bookId: String?
        var folderId: String?
        var updated = Date()
    }
    @Published private(set) var items: [Item] = []
    /// 1.23.243 扫描中的实时进度（按阅读文件夹 id）
    struct Live { var path = ""; var dirs = 0; var files = 0; var start = Date(); var recent: [String] = [] }
    @Published private(set) var live: [String: Live] = [:]
    func liveStart(_ fid: String) { live[fid] = Live() }
    func liveSet(_ fid: String, _ l: Live) { live[fid] = l }
    func liveEnd(_ fid: String) { live[fid] = nil }

    var activeCount: Int { items.filter { $0.stage.active }.count }
    var failedCount: Int { items.filter { $0.stage == .failed }.count }

    private func put(_ it: Item) {
        var it = it
        it.updated = Date()
        if let i = items.firstIndex(where: { $0.id == it.id }) { items[i] = it } else { items.insert(it, at: 0) }
        // 已完成最多留 200 条
        let done = items.enumerated().filter { $0.element.stage == .completed }.map(\.offset)
        if done.count > 200 { let drop = Set(done.suffix(done.count - 200)); items = items.enumerated().filter { !drop.contains($0.offset) }.map(\.element) }
    }

    // 文件夹
    func folder(_ f: ReadFolder, _ stage: ImportStage, error: String? = nil) {
        put(Item(id: "f|" + f.id, name: f.name, kind: f.kind, stage: stage, error: error, bookId: nil, folderId: f.id))
    }
    // 扫描出来的新书：网盘 / SMB / WebDAV 直读，没有复制阶段，直接从读取中开始
    func book(_ b: ReadBook, _ stage: ImportStage, error: String? = nil) {
        let name = b.chapters.count == 1 ? (b.chapters[0].file.name) : b.title
        put(Item(id: "b|" + b.id, name: name, kind: b.kind, stage: stage, error: error, bookId: b.id, folderId: b.folderId))
    }
    /// 从「文件」导入的书（还没入库时也能记）
    func track(_ bookId: String, name: String, kind: ReadKind, stage: ImportStage, error: String? = nil) {
        put(Item(id: "b|" + bookId, name: name, kind: kind, stage: stage, error: error, bookId: bookId, folderId: nil))
    }
    /// 扫描时跳过的文件（分卷 RAR、暂不能读的格式）记「跳过」；读不到的子文件夹记「失败」
    func file(_ name: String, _ f: ReadFolder, error: String, stage: ImportStage = .skipped) {
        put(Item(id: "x|" + f.id + "|" + name, name: name, kind: f.kind, stage: stage, error: error, bookId: nil, folderId: f.id))
    }
    /// 只更新已经在列表里的书（资料补全进度）
    func update(bookId: String, _ stage: ImportStage, error: String? = nil) {
        guard let i = items.firstIndex(where: { $0.bookId == bookId }) else { return }
        var it = items[i]
        it.stage = stage; it.error = error
        put(it)
    }

    func retry(_ it: Item) {
        if let bid = it.bookId, let b = ReadingStore.shared.book(bid) {
            update(bookId: bid, .searchingMetadata)
            ReadingMeta.shared.retry(b)
        } else if let fid = it.folderId, let f = ReadingStore.shared.folders.first(where: { $0.id == fid }) {
            ReadingStore.shared.enqueue(f)
        } else {
            // 940 重试不了也要明说原因，不点了没反应
            var nit = it
            nit.stage = .failed
            nit.error = it.folderId != nil
                ? "这个文件夹已不在阅读库里，无法重试；重新添加该文件夹后再扫。"
                : "这本书已不在阅读库里，无法重试补全；重新导入或刷新书库后再试。"
            put(nit)
        }
    }
}

struct ReadingImportSheet: View {
    /// 969 分频道背景：漫画进分镜纸、电子书进暖纸（调用方传当前频道 kind）
    var kind969: ReadKind   // 969 必传：默认漫画会让电子书入口忘传时错铺分镜纸
    @ObservedObject private var imp = ReadImport.shared
    @Environment(\.dismiss) private var dismiss
    /// 969 浅纸底上的强调色（完成/重试）：漫画朱红、电子书暖棕，不吃呈现方白 tint
    private var accent969: Color { kind969 == .comic ? Ink.seal : Color(red: 0.42, green: 0.26, blue: 0.12) }

    var body: some View {
        let running = imp.items.filter { $0.stage.active }
        let failed = imp.items.filter { $0.stage == .failed }
        let skipped = imp.items.filter { $0.stage == .skipped }
        let done = imp.items.filter { $0.stage == .completed }
        NavigationStack {
            List {
                Group {
                    if imp.items.isEmpty { Text("现在没有扫描任务。").foregroundStyle(.secondary) }
                    if !running.isEmpty {
                        Section {
                            ForEach(running) { it in
                                row(it)
                                if let fid = it.folderId, it.bookId == nil, it.stage == .parsing, let l = imp.live[fid] {
                                    liveRow(l)
                                    ForEach(l.recent.reversed(), id: \.self) { n in foundRow(n) }
                                }
                            }
                        } header: { Text("进行中") }
                    }
                    if !failed.isEmpty { Section { ForEach(failed) { row($0) } } header: { Text("失败") } }
                    if !skipped.isEmpty { Section { ForEach(skipped) { row($0) } } header: { Text("跳过（\(skipped.count)）") } }
                    if !done.isEmpty { Section { ForEach(done) { row($0) } } header: { Text("已完成") } }
                }
                .glassRows()
            }
            .scrollContentBackground(.hidden).hideTopEdge()
            .background {
                // 969 扫描详情不再海军蓝：漫画分镜纸 / 电子书暖纸#F6EDE0
                if kind969 == .comic { MangaPaperBackground() }
                else { Color(red: 0.965, green: 0.929, blue: 0.878).ignoresSafeArea() }
            }
            .environment(\.colorScheme, .light)   // 969 浅纸底钉深色墨字
            .environment(\.isWhitePage758, true)   // 969 行卡走浅色实卡，分镜图案不透到文字下
            .toolbarColorScheme(.light, for: .navigationBar)   // 969 标题/完成钮深字（environment 管不到导航栏，原白字压浅纸）
            .tint(accent969)   // 969 重试/完成不吃呈现方白 tint
            .navigationTitle("扫描详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    /// 1.23.243 正在读的子文件夹、已读文件夹数、找到的文件数、用时
    private func liveRow(_ l: ReadImport.Live) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let sec = max(0, Int(ctx.date.timeIntervalSince(l.start)))
            VStack(alignment: .leading, spacing: 4) {
                Text(l.path.isEmpty ? "正在列出文件…" : "正在读：\(l.path)").font(.caption).lineLimit(1).truncationMode(.middle)
                Text("已读 \(l.dirs) 个文件夹 · 找到 \(l.files) 个文件 · 用时 \(sec / 60):\(String(format: "%02d", sec % 60))")
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
    private func foundRow(_ n: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "book.closed").font(.caption).foregroundStyle(.secondary).frame(width: 36)
            Text(n).font(.subheadline).lineLimit(1)
            Spacer(minLength: 6)
            Text("已找到").font(.caption2.weight(.semibold)).foregroundStyle(Color(red: 0.38, green: 0.36, blue: 0.34))   // 969 浅纸上深灰
                .padding(.horizontal, 8).frame(height: 22).background(Capsule().fill(Color.gray.opacity(0.16)))
        }
    }

    private func row(_ it: ReadImport.Item) -> some View {
        HStack(spacing: 12) {
            Group {
                if let bid = it.bookId, let b = ReadingStore.shared.book(bid) {
                    ReadingCoverView(book: b)
                } else {
                    ZStack { Color.black.opacity(0.06); Image(systemName: "folder.fill").foregroundStyle(.secondary) }
                }
            }
            .frame(width: 36, height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(it.name).font(.subheadline).lineLimit(1)
                if it.stage == .failed || it.stage == .skipped, let e = it.error { Text(e).font(.caption).foregroundStyle(it.stage == .failed ? AnyShapeStyle(.red.opacity(0.85)) : AnyShapeStyle(.secondary)).lineLimit(3) }
            }
            Spacer(minLength: 6)
            if it.stage == .failed {
                Button("重试") { ReadImport.shared.retry(it) }
                    .font(.caption.weight(.semibold)).buttonStyle(.borderless)
                    .foregroundStyle(accent969)   // 969 明示墨色，不靠 tint 继承
                    .hit44(10)   // 969 小字按钮命中区扩到 44
            }
            Text(it.stage.label).font(.caption2.weight(.semibold))
                .foregroundStyle(it.stage.color)
                .padding(.horizontal, 8).frame(height: 22)
                .background(Capsule().fill(it.stage.color.opacity(0.16)))
        }
    }
}
