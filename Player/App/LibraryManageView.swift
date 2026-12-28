import SwiftUI

/// 设置 › 资源库: library counts, rescan / refresh online data, cache sizes, and which folders feed the library.
struct LibraryManageView: View {
    @EnvironmentObject var library: LibraryStore
    @ObservedObject private var sourceStore = SourceStore.shared
    @State private var mediaCache: Int64 = 0
    @State private var subCache: Int64 = 0
    @State private var measuring933 = true    // 933 测量中不显 0 KB
    @State private var clearing933 = false
    @State private var cacheNote933: String?
    @State private var askClear: String?
    @State private var removeFolder: LibraryFolder?

    private var movies: Int { library.items.filter { $0.tmdbId != nil && !$0.isTV }.count }
    private var shows: Int { library.items.filter { $0.tmdbId != nil && $0.isTV }.count }
    private var others: Int { library.items.filter { $0.tmdbId == nil }.count }
    private var fileCount: Int { library.items.reduce(0) { $0 + $1.files.count } }

    var body: some View {
        SettingsPage(title: "资源库") {
            // 媒体库标题下是统计瓦片（非卡片行），保留 SectionHeader684
            SectionHeader684("媒体库")
                .frame(maxWidth: .infinity, alignment: .leading)   // SettingsPage VStack 居中，标题保持左对齐
            HStack(spacing: 12) {
                StatTile695(value: movies, label: "电影")
                StatTile695(value: shows, label: "电视剧")
                StatTile695(value: others, label: "其他")
            }
            .padding(.horizontal, 16)

            Text("共 \(fileCount.formatted()) 个视频文件" + (library.lastScan.map { " · 更新于 \($0.formatted(.dateTime.month().day().hour().minute()))" } ?? ""))
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.45))
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
                .padding(.bottom, 16)

            SettingsSection(dividerInset: 16) {
                ActionRow695(title: library.scanning ? "正在扫描…" : "重新扫描文件", busy: library.scanning,
                             subtitle: library.refreshingOnline ? "正在刷新在线数据，刷完才能扫描" : library.lastResult,
                             disabled: library.refreshingOnline) {
                    Task { await library.scan(force: true, manual: true) }
                }
                ActionRow695(title: library.refreshingOnline ? "正在刷新…" : "刷新在线影视数据",
                             busy: library.refreshingOnline,
                             subtitle: library.scanning ? "正在扫描文件，扫完才能刷新" : nil,
                             disabled: library.scanning) {
                    Task { await library.refreshOnlineData() }
                }
                NavigationLink { ScanLogView() } label: {
                    PlainRow687(title: "刮削日志") { chevron695 }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            SettingsSection(title: "缓存", dividerInset: 16) {
                CacheRow695(title: "图片和视频数据", bytes: mediaCache, measuring: measuring933, clearing: clearing933) { askClear = "media" }
                CacheRow695(title: "字幕文件", bytes: subCache, measuring: measuring933, clearing: clearing933) { askClear = "subs" }
                if let cacheNote933 {
                    Text(cacheNote933).font(.system(size: 13)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                }
            }

            ForEach(Array(sourceGroups.enumerated()), id: \.element.0.id) { gi, group in
                SettingsSection(title: gi == 0 ? "文件源 · \(group.0.name)" : group.0.name,
                                footer: gi == sourceGroups.count - 1
                                    ? "关闭开关会把文件夹从媒体库移除，网盘里的文件不受影响。" : nil,
                                dividerInset: 16) {
                    ForEach(group.1) { f in
                        PlainToggleRow687(
                            title: f.dir.meta["root"] == "1" ? "全部" : f.dir.name,
                            subtitle: isDuplicate695(f, in: group.1) ? f.dir.path : nil,
                            isOn: Binding(get: { true }, set: { if !$0 { removeFolder = f } }))
                    }
                }
            }
            if sourceGroups.isEmpty {
                SettingsSection(title: "文件源",
                                footer: "关闭开关会把文件夹从媒体库移除，网盘里的文件不受影响。",
                                dividerInset: 16) {
                    Text("还没有添加到媒体库的文件夹。到「文件源」里长按文件夹，选择「添加到媒体库」。")
                        .font(.system(size: 13)).foregroundStyle(.primary.opacity(0.55))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
            }
        }
        .task { await measure() }
        .confirmationDialog(askClear == "subs" ? "清除字幕缓存？" : "清除图片和视频缓存？",
               isPresented: Binding(get: { askClear != nil }, set: { if !$0 { askClear = nil } }),
               titleVisibility: .visible) {
            Button("清除", role: .destructive) { clear(askClear ?? ""); askClear = nil }
            Button("取消", role: .cancel) { askClear = nil }
        } message: {
            Text(askClear == "subs" ? "字幕会在下次播放时重新下载。" : "海报和剧照会在下次浏览时重新下载。")
        }
        .alert("从媒体库移除「\(removeFolder?.dir.name ?? "")」吗？",
               isPresented: Binding(get: { removeFolder != nil }, set: { if !$0 { removeFolder = nil } })) {
            Button("取消", role: .cancel) { removeFolder = nil }
            Button("移除", role: .destructive) { if let f = removeFolder { library.removeFolder(f) }; removeFolder = nil }
        } message: { Text("只会从媒体库移除，网盘里的文件不受影响。") }
    }

    private var chevron695: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.primary.opacity(0.35))
    }

    private func isDuplicate695(_ f: LibraryFolder, in folders: [LibraryFolder]) -> Bool {
        folders.filter { $0.dir.name == f.dir.name }.count > 1
    }

    private var sourceGroups: [(MediaSource, [LibraryFolder])] {
        var order: [UUID] = []
        var map: [UUID: [LibraryFolder]] = [:]
        for f in library.folders { if map[f.sourceId] == nil { order.append(f.sourceId) }; map[f.sourceId, default: []].append(f) }
        return order.compactMap { id in sourceStore.source(id).map { ($0, map[id] ?? []) } }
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

    /// 711 图片和视频数据只算影视图片/视频缓存：阅读、音乐、漫画 AI 模型等
    /// 各有自己的行（存储与缓存页 ownRows 口径），测量与清理都排除，绝不连带删。
    nonisolated private static let protected711: Set<String> = [
        "reading-covers", "reading-files", "reading-translate", "reading-bgm",
        "reading-colorize", "reading-net", "music-artwork", "music-blur", "music-bio",
        "myz-models", "myz-ai", "myz-scrape", "colorized", "mvthumbs",   // 791 补 MV 缩略图（785 只补了存储页 ownRows，这里漏了会重复计数+连带删）
    ]
    nonisolated private static func mediaCacheSize711(_ caches: URL) -> Int64 {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil)) ?? [])
            .filter { !protected711.contains($0.lastPathComponent) }
            .reduce(Int64(0)) { $0 + size($1) }
    }

    private func measure() async {
        measuring933 = true
        defer { measuring933 = false }
        let r = await Task.detached(priority: .utility) { () -> (Int64, Int64) in
            let fm = FileManager.default
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            let tmp = fm.temporaryDirectory
            let subs = Self.size(tmp.appendingPathComponent("subs"))
            return (Self.mediaCacheSize711(caches) + max(0, Self.size(tmp) - subs), subs)
        }.value
        mediaCache = r.0; subCache = r.1
    }

    /// 933 清理放后台（原主线程同步删大缓存会冻结），失败计数明说
    private func clear(_ what: String) {
        guard !clearing933 else { return }
        clearing933 = true
        cacheNote933 = "正在清理…"
        if what == "media" {
            URLCache.shared.removeAllCachedResponses()
            PosterCache.shared.clearMemory(); ScrapeFailures.shared.reset()
        }
        let protected = Self.protected711
        Task {
            let failed = await Task.detached(priority: .utility) { () -> Int in
                let fm = FileManager.default
                var failed = 0
                func remove(_ u: URL) { do { try fm.removeItem(at: u) } catch { failed += 1 } }
                func empty(_ d: URL, except: String? = nil) {
                    for u in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []
                    where u.lastPathComponent != except { remove(u) }
                }
                if what == "media" {
                    PosterCache.clearDisk()
                    // 711 只清影视图片/视频子项，保护阅读/音乐/漫画 AI 模型等目录
                    for u in (try? fm.contentsOfDirectory(at: fm.urls(for: .cachesDirectory, in: .userDomainMask)[0], includingPropertiesForKeys: nil)) ?? []
                    where !protected.contains(u.lastPathComponent) { remove(u) }
                    empty(fm.temporaryDirectory, except: "subs")
                } else if what == "subs" {
                    empty(fm.temporaryDirectory.appendingPathComponent("subs"))
                }
                return failed
            }.value
            clearing933 = false
            cacheNote933 = failed == 0 ? "清理完成" : "清理完成，\(failed) 项没删掉（可能正在使用），稍后再试"
            await measure()
        }
    }
}

// MARK: - 695 资源库组件（按用户 SwiftUI）
struct StatTile695: View {
    let value: Int
    let label: String
    var body: some View {
        VStack(spacing: 4) {
            Text(value.formatted())
                .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.green)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 14))
                .foregroundStyle(.primary.opacity(0.55))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 20, style: .continuous))   // 758 白底浅灰卡
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.black.opacity(0.06), lineWidth: 0.5))
    }
}

struct ActionRow695: View {
    let title: String
    var busy = false
    var subtitle: String? = nil   // 933 禁用/忙写明原因
    var disabled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 17, weight: .medium))
                        .foregroundStyle(disabled && !busy ? Color.secondary : Color.green)
                    if let subtitle {
                        Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                if busy { ProgressView().tint(.green) }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy || disabled)
        .opacity(disabled && !busy ? 0.4 : 1)
    }
}

struct CacheRow695: View {
    let title: String
    let bytes: Int64
    var measuring = false   // 933 测量中显「测量中…」不显 0 KB，清除灰也写明
    var clearing = false
    let onClear: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 17)).foregroundStyle(.primary)
            Text(measuring ? "测量中…" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                .font(.system(size: 17).monospacedDigit())
                .foregroundStyle(.primary.opacity(0.45))
            Spacer()
            Button(clearing ? "清理中…" : "清除", action: onClear)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(!measuring && !clearing && bytes > 0 ? Color.green : Color.primary.opacity(0.25))
                .disabled(measuring || clearing || bytes == 0)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
    }
}
