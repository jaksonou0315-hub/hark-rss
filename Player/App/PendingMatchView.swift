import SwiftUI

/// 1.23.47「待确认匹配」：自动刮削没把握的条目，列出最多 3 个候选，点一下确定。
/// 确定后走「编辑信息」同一条路（applyMatch），以后重扫也保留。
struct PendingMatchView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    private struct Row: Identifiable { var item: LibraryItem; var cands: [TMDBMatch]; var id: String { item.id } }
    @State private var rows: [Row] = []
    @State private var busy: String?

    var body: some View {
        NavigationStack {
            List { Group {
                if rows.isEmpty {
                    Text("没有需要确认的条目").foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    Section {
                        ForEach(row.cands, id: \.self) { m in
                            Button { pick(row.item.id, m) } label: { candidate(m) }
                                .disabled(busy != nil)
                        }
                        Button(role: .destructive) { skip(row.item.id) } label: {
                            Label("都不对，先放着", systemImage: "xmark.circle")
                        }
                        .disabled(busy != nil)
                    } header: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.item.title + (row.item.year.map { " (\($0))" } ?? "")).font(.system(size: 15, weight: .bold)).textCase(nil)
                            if let f = row.item.files.first {
                                Text(f.file.path.isEmpty ? f.file.name : f.file.path + "/" + f.file.name)
                                    .font(.system(size: 12)).lineLimit(1).truncationMode(.middle).textCase(nil)
                            }
                        }
                    }
                }
            }.glassRows() }.videoSheet942(poster: rows.first?.item.flatMap { itemArtURL1031($0) })   // 942 海报底分组卡取代海军蓝
            .navigationTitle("待确认匹配")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .onAppear(perform: load)
        }
    }

    private func candidate(_ m: TMDBMatch) -> some View {
        HStack(spacing: 12) {
            PosterImage(url: Device.isPad ? m.backdrop : m.poster, title: m.title)
                .frame(width: 46, height: 69)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 4) {
                Text(m.title).font(.system(size: 15)).foregroundStyle(.primary).lineLimit(2)
                if let o = m.originalTitle, o != m.title {
                    Text(o).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(tags(m)).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if busy == key(m) { ProgressView() }
        }
    }

    private func tags(_ m: TMDBMatch) -> String {
        var t: [String] = []
        if let y = m.year { t.append(String(y)) }
        t.append(m.kind == "tv" ? "剧集" : "电影")
        t.append(m.genreIds.contains(16) ? "动画" : "真人")
        return t.joined(separator: " · ")
    }
    private func key(_ m: TMDBMatch) -> String { "\(m.kind):\(m.id)" }

    private func load() {
        PendingMatches.shared.prune(keeping: Set(library.items.map(\.id)))
        let all = PendingMatches.shared.all
        rows = library.items.compactMap { it in
            guard it.tmdbId == nil || (it.tmdbId ?? 0) <= 0, let cs = all[it.id], !cs.isEmpty else { return nil }
            return Row(item: it, cands: cs)
        }
        library.refreshPending()
    }

    private func pick(_ id: String, _ m: TMDBMatch) {
        busy = key(m)
        Task {
            await library.applyMatch(id, m)
            busy = nil
            load()
        }
    }
    private func skip(_ id: String) {
        PendingMatches.shared.clear(id)
        load()
    }
}
