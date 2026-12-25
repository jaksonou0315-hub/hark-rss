import SwiftUI

/// 设置 › 元数据和封面 / 系列与版本 (modelled on Infuse's pages; only the options this app can honour).
enum MetaPrefs {
    private static var d: UserDefaults { .standard }
    private static func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }

    // 元数据和封面
    static var autoFetch: Bool { bool("meta.autoFetch", true) }
    static var localFirst: Bool { bool("meta.localFirst", true) }   // V13 默认本地 NFO 优先
    /// 1.23.170 刮削流水线分层开关（暂无界面）：豆瓣兜底按用户要求默认关；Bangumi 动画兜底默认开
    static var layerDouban: Bool { bool("meta.layer.douban", false) }
    static var layerBangumi: Bool { bool("meta.layer.bangumi", true) }
    /// "on" | "movie" | "tv" | "off"
    static func shows(_ key: String, tv: Bool) -> Bool {
        switch d.string(forKey: key) ?? "on" {
        case "off": return false
        case "movie": return !tv
        case "tv": return tv
        default: return true
        }
    }
    static func showLogo(tv: Bool) -> Bool { shows("meta.logo", tv: tv) }
    static func showRating(tv: Bool) -> Bool { shows("meta.rating", tv: tv) }

    // 系列与版本
    static var movieSeries: Bool { bool("ser.movies", true) }
    static var mergeVersions: Bool { bool("ver.merge", true) }
    /// "auto" | "quality" | "smooth"
    static var defaultVersion: String { d.string(forKey: "ver.default") ?? "auto" }
    /// "auto" | "ask" | "quality" | "smooth"
    static var playVersion: String { d.string(forKey: "ver.play") ?? "auto" }

    /// 画质优先 = the biggest file (higher resolution / bitrate), 流畅度优先 = the smallest; 自动 = the first as listed.
    static func pick(_ files: [LibraryFile], mode: String) -> LibraryFile? {
        switch mode {
        case "quality": return files.max { score($0) < score($1) }
        case "smooth": return files.min { score($0) < score($1) }
        default: return files.first
        }
    }
    private static func score(_ f: LibraryFile) -> Double {
        let n = f.file.name.lowercased()
        let res: Double = n.contains("2160") || n.contains("4k") ? 4 : n.contains("1080") ? 3 : n.contains("720") ? 2 : 1
        return res * 1e13 + Double(f.file.size)
    }
}

// MARK: - 784 元数据和封面（按用户代码整页替换，真实四档显示/评分源/缓存全保留）
struct MetadataSettingsView: View {
    @AppStorage("meta.autoFetch") private var autoFetch = true
    @AppStorage("meta.localFirst") private var localFirst = true
    @AppStorage("meta.logo") private var logoMode = "on"
    @AppStorage("meta.rating") private var ratingMode = "on"
    @AppStorage(MetaSource.key) private var source = "tmdb"
    @State private var cacheBytes: Int64 = 0
    private let showOpts = [("on", "开启"), ("movie", "仅电影显示"), ("tv", "仅电视剧显示"), ("off", "关闭")]

    var body: some View {
        SettingsPage(title: "元数据和封面") {
            SettingsSection(title: "刮削",
                            footer: "关掉自动下载后不再自动匹配 TMDB，详情页重新扫描仍会匹配。本地优先时，文件夹里有 NFO 或海报就直接用。",
                            dividerInset: 16) {
                SettingsToggleRow(title: "自动下载元数据", isOn: $autoFetch)
                SettingsToggleRow(title: "本地元数据优先", isOn: $localFirst)
            }

            SettingsSection(title: "显示", dividerInset: 16) {
                SettingsPickerRow(title: "显示 Logo", selection: $logoMode, options: showOpts)
                SettingsPickerRow(title: "显示外部评分", selection: $ratingMode, options: showOpts)
                SettingsPickerRow(title: "评分源", selection: $source,
                                  options: [("tmdb", "TMDB"), ("douban", "豆瓣")])
                    .disabled(ratingMode == "off")
                    .opacity(ratingMode == "off" ? 0.4 : 1)
            }

            SettingsSection(title: "缓存", dividerInset: 16) {
                NavigationLink { StorageDetailView() } label: {
                    SettingsRowLayout(title: "缓存大小") {
                        HStack(spacing: 6) {
                            Text(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                                .font(.system(size: SettingsMetrics.valueSize))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            SettingsChevron()
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .animation(.easeOut(duration: 0.2), value: ratingMode)
        // C路850 存储占用不显旧数：原 .task 只在首次挂载测一次，进存储页清理后返回仍显旧值；
        // 改 onAppear 每次回到本页重测（后台测量，不冻界面）。
        .onAppear { Task { cacheBytes = await Self.measureCache696() } }
    }

    /// 海报缓存 + TMDB 数据缓存的真实占用（点进去是存储与缓存全量页）
    private static func measureCache696() async -> Int64 {
        await Task.detached(priority: .utility) { () -> Int64 in
            let fm = FileManager.default
            let sup = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            var total: Int64 = 0
            for u in [PosterCache.dir, sup.appendingPathComponent("tmdb-cache.json"), sup.appendingPathComponent("scan")] {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
                if !isDir.boolValue {
                    total += Int64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
                    continue
                }
                guard let e = fm.enumerator(at: u, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]) else { continue }
                for case let f as URL in e {
                    let v = try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
                    if v?.isRegularFile == true { total += Int64(v?.totalFileAllocatedSize ?? 0) }
                }
            }
            return total
        }.value
    }
}

// MARK: - 784 系列与版本（同标准整页替换，真实键和禁用逻辑全保留）
struct SeriesVersionSettingsView: View {
    @AppStorage("ser.movies") private var movieSeries = true
    @AppStorage("ver.merge") private var merge = true
    @AppStorage("ver.default") private var mergedDefault = "auto"
    @AppStorage("ver.play") private var playVersion = "auto"
    private let defaultOpts = [("auto", "自动"), ("quality", "画质优先"), ("smooth", "流畅优先")]
    private let playOpts = [("auto", "自动"), ("ask", "每次询问"), ("quality", "画质优先"), ("smooth", "流畅优先")]

    var body: some View {
        SettingsPage(title: "系列与版本") {
            SettingsSection(title: "系列", dividerInset: 16) {
                SettingsToggleRow(title: "电影列表中显示系列", isOn: $movieSeries)
            }

            SettingsSection(title: "多版本",
                            footer: "画质优先选分辨率和文件最大的版本，流畅优先选最小的。",
                            dividerInset: 16) {
                SettingsToggleRow(title: "电影多版本合并",
                                  subtitle: "关掉后不同文件分开显示，下次扫描生效",
                                  isOn: $merge)
                SettingsPickerRow(title: "合并后默认显示", selection: $mergedDefault, options: defaultOpts)
                    .disabled(!merge)
                    .opacity(merge ? 1 : 0.4)
                SettingsPickerRow(title: "播放版本", selection: $playVersion, options: playOpts)
            }
        }
        .animation(.easeOut(duration: 0.2), value: merge)
    }
}
