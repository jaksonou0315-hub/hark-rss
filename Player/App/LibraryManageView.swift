import SwiftUI

/// 设置 › 资源库: library counts, rescan / refresh online data, cache sizes, and which folders feed the library.
struct LibraryManageView: View {
    @EnvironmentObject var library: LibraryStore
    @ObservedObject private var sourceStore = SourceStore.shared
    @State private var mediaCache: Int64 = 0
    @State private var subCache: Int64 = 0
    @State private var askClear: String?
    @State private var removeFolder: LibraryFolder?

    private var movies: Int { library.items.filter { $0.tmdbId != nil && !$0.isTV }.count }
    private var shows: Int { library.items.filter { $0.tmdbId != nil && $0.isTV }.count }
    private var others: Int { library.items.filter { $0.tmdbId == nil }.count }
    private var fileCount: Int { library.items.reduce(0) { $0 + $1.files.count } }
    private func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    var body: some View {
        Form { Group {
            Section {
                VStack(spacing: 12) {
                    Text("媒体库").font(.headline)
                    HStack(spacing: 10) {
                        countTile(movies, "电影"); countTile(shows, "电视剧"); countTile(others, "其他")
                    }
                    (Text("总视频文件数：").foregroundStyle(.secondary) + Text("\(fileCount)").foregroundStyle(.green))
                        .font(.subheadline)
                    if let d = library.lastScan {
                        Text("上次更新时间：\(d.formatted(.dateTime.year().month().day().hour().minute()))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)

                Button {
                    Task { await library.scan(force: true, manual: true) }
                } label: {
                    HStack { Text(library.scanning ? "正在扫描…" : "重新扫描文件"); if library.scanning { Spacer(); ProgressView() } }
                }
                .tint(.green).disabled(library.scanning)

                Button {
                    Task { await library.refreshOnlineData() }
                } label: {
                    HStack { Text(library.refreshingOnline ? "正在刷新…" : "刷新在线影视数据"); if library.refreshingOnline { Spacer(); ProgressView() } }
                }
                .tint(.green).disabled(library.scanning || library.refreshingOnline)

                NavigationLink { ScanLogView() } label: { Text("刮削日志") }
                HStack {
                    Text("缓存图片和视频数据 (\(fmt(mediaCache)))")
                    Spacer()
                    Button("清除") { askClear = "media" }.tint(.green).buttonStyle(.borderless)
                }
                HStack {
                    Text("缓存字幕文件 (\(fmt(subCache)))")
                    Spacer()
                    Button("清除") { askClear = "subs" }.tint(.green).buttonStyle(.borderless)
                }
            }

            ForEach(sourceGroups, id: \.0.id) { src, folders in
                Section {
                    ForEach(folders) { f in
                        Button { removeFolder = f } label: {
                            HStack {
                                Text(f.dir.meta["root"] == "1" ? "全部" : f.dir.name).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "checkmark.square.fill").font(.title2).foregroundStyle(.green)
                            }
                        }
                    }
                } header: {
                    if src.id == sourceGroups.first?.0.id {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("文件源").font(.headline).foregroundStyle(.primary).frame(maxWidth: .infinity)
                            Text(src.name)
                        }
                    } else { Text(src.name) }
                }
            }
            if sourceGroups.isEmpty {
                Section("文件源") {
                    Text("还没有添加到媒体库的文件夹。到「文件源」里长按文件夹，选择「添加到媒体库」。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }.glassRows() }.glassPage()
        .navigationTitle("资源库").navigationBarTitleDisplayMode(.inline)
        .task { await measure() }
        .alert(askClear == "subs" ? "要清除字幕缓存吗？" : "要清除图片和视频缓存吗？",
               isPresented: Binding(get: { askClear != nil }, set: { if !$0 { askClear = nil } })) {
            Button("取消", role: .cancel) { askClear = nil }
            Button("清除", role: .destructive) { clear(askClear ?? ""); askClear = nil }
        } message: {
            if askClear == "media" { Text("海报会在下次打开时重新下载。") }
        }
        .alert("从媒体库移除「\(removeFolder?.dir.name ?? "")」吗？",
               isPresented: Binding(get: { removeFolder != nil }, set: { if !$0 { removeFolder = nil } })) {
            Button("取消", role: .cancel) { removeFolder = nil }
            Button("移除", role: .destructive) { if let f = removeFolder { library.removeFolder(f) }; removeFolder = nil }
        } message: { Text("只会从媒体库移除，网盘里的文件不受影响。") }
    }

    private var sourceGroups: [(MediaSource, [LibraryFolder])] {
        var order: [UUID] = []
        var map: [UUID: [LibraryFolder]] = [:]
        for f in library.folders { if map[f.sourceId] == nil { order.append(f.sourceId) }; map[f.sourceId, default: []].append(f) }
        return order.compactMap { id in sourceStore.source(id).map { ($0, map[id] ?? []) } }
    }

    private func countTile(_ n: Int, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text("\(n)").font(.title2.weight(.semibold)).foregroundStyle(.green).monospacedDigit()
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemGroupedBackground)))
    }

    nonisolated private static func size(_ u: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue { return Int64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
        var t: Int64 = 0
        guard let e = fm.enumerator(at: u, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]) else { return 0 }
        for case let f as URL in e {
            let v = try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if v?.isRegularFile == true { t += Int64(v?.totalFileAllocatedSize ?? 0) }
        }
        return t
    }

    private func measure() async {
        let r = await Task.detached(priority: .utility) { () -> (Int64, Int64) in
            let fm = FileManager.default
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            let tmp = fm.temporaryDirectory
            let subs = Self.size(tmp.appendingPathComponent("subs"))
            return (Self.size(caches) + max(0, Self.size(tmp) - subs), subs)
        }.value
        mediaCache = r.0; subCache = r.1
    }

    private func clear(_ what: String) {
        let fm = FileManager.default
        func empty(_ d: URL, except: String? = nil) {
            for u in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent != except { try? fm.removeItem(at: u) }
        }
        if what == "media" {
            URLCache.shared.removeAllCachedResponses()
            PosterCache.clearDisk(); PosterCache.shared.clearMemory(); ScrapeFailures.shared.reset()
            empty(fm.urls(for: .cachesDirectory, in: .userDomainMask)[0])
            empty(fm.temporaryDirectory, except: "subs")
        } else if what == "subs" {
            empty(fm.temporaryDirectory.appendingPathComponent("subs"))
        }
        Task { await measure() }
    }
}
