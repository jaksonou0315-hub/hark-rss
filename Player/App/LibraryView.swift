import SwiftUI

struct LibraryFoldersView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var sources: SourceStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    ForEach(library.folders) { f in
                        VStack(alignment: .leading) {
                            Text(f.dir.name)
                            Text(sources.source(f.sourceId)?.name ?? "已删除的来源").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { idx in idx.map { library.folders[$0] }.forEach(library.removeFolder) }
                } footer: {
                    Text("在「浏览」中长按文件夹即可添加。左滑可移除。")
                }
                Section {
                    Button("立即重新扫描") { Task { await library.scan(manual: true) } }
                    Button("清空海报缓存并重建", role: .destructive) { library.clear(); Task { await library.scan(manual: true) } }
                }
            }.glassRows() }.glassPage()
            .navigationTitle("媒体库文件夹")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
