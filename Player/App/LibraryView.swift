import SwiftUI

struct LibraryFoldersView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var sources: SourceStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear933 = false
    @State private var deletingFolder933: LibraryFolder?

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    ForEach(library.folders) { f in
                        VStack(alignment: .leading) {
                            Text(f.dir.name)
                            Text(sources.source(f.sourceId)?.name ?? "已删除的来源").font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                    }
                    // 933 左滑移除先确认（会连带移除该文件夹的片库条目）
                    .onDelete { idx in deletingFolder933 = idx.first.map { library.folders[$0] } }
                } footer: {
                    Text("在「浏览」中长按文件夹即可添加。左滑可移除。")
                }
                Section {
                    Button("立即重新扫描") { Task { await library.scan(manual: true) } }
                        .disabled(library.scanning)
                    if library.scanning {
                        Text("正在扫描，扫完才能重新扫描或清空重建").font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    // 933 原按钮无确认直接清掉全部片库条目（不只是海报）：先确认并明说范围
                    Button("清空海报缓存并重建", role: .destructive) { confirmClear933 = true }
                        .disabled(library.scanning)
                }
            }.glassRows() }.videoSheet942()   // 942 主页海报色底分组卡取代海军蓝（与设置资源库白底版功能重叠、长相随影视弹窗）
            .navigationTitle("媒体库文件夹")
            .confirmationDialog("清空并重建媒体库？", isPresented: $confirmClear933, titleVisibility: .visible) {
                Button("清空全部条目并重新扫描", role: .destructive) {
                    PosterCache.clearDisk(); PosterCache.shared.clearMemory()
                    library.clear()
                    Task { await library.scan(manual: true) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("这会清掉海报缓存和媒体库里全部 \(library.items.count) 部影片条目（匹配信息一并去掉），然后重新扫描文件夹重建。网盘/服务器里的原文件不会被删除。")
            }
            .confirmationDialog("移除这个媒体库文件夹？",
                                isPresented: Binding(get: { deletingFolder933 != nil },
                                                     set: { if !$0 { deletingFolder933 = nil } }),
                                titleVisibility: .visible) {
                Button("移除", role: .destructive) {
                    if let f = deletingFolder933 { library.removeFolder(f) }
                    deletingFolder933 = nil
                }
                Button("取消", role: .cancel) { deletingFolder933 = nil }
            } message: {
                Text("「\(deletingFolder933?.dir.name ?? "")」里的影片会从媒体库移除，原文件不会被删除，重新添加文件夹可扫回来。")
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
