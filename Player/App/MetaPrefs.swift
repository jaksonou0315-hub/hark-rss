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

private struct ChoiceRow: View {
    let title: String
    let key: String
    let options: [(String, String)]      // (value, label)
    let def: String
    @State private var ask = false
    @AppStorage private var value: String
    init(_ title: String, key: String, options: [(String, String)], def: String) {
        self.title = title; self.key = key; self.options = options; self.def = def
        _value = AppStorage(wrappedValue: def, key)
    }
    var body: some View {
        Button { ask = true } label: {
            LabeledContent(title) { Text(options.first { $0.0 == value }?.1 ?? "").foregroundStyle(.orange) }
        }
        .foregroundStyle(.primary)
        .confirmationDialog(title, isPresented: $ask, titleVisibility: .visible) {
            ForEach(options, id: \.0) { o in Button(o.1) { value = o.0 } }
            Button("取消", role: .cancel) {}
        }
    }
}

struct MetadataSettingsView: View {
    @AppStorage("meta.autoFetch") private var autoFetch = true
    @AppStorage("meta.localFirst") private var localFirst = true
    @AppStorage(MetaSource.key) private var source = "tmdb"
    private let showOpts = [("on", "开启"), ("movie", "仅电影显示"), ("tv", "仅电视剧显示"), ("off", "关闭")]
    var body: some View {
        Form { Group {
            Section {
                Toggle("自动下载元数据", isOn: $autoFetch)
                Toggle("本地元数据优先", isOn: $localFirst)
                ChoiceRow("显示 Logo", key: "meta.logo", options: showOpts, def: "on")
                ChoiceRow("显示外部评分", key: "meta.rating", options: showOpts, def: "on")
                Picker("评分源", selection: $source) {
                    Text("TMDB").tag("tmdb")
                    Text("豆瓣").tag("douban")
                }
                NavigationLink("缓存大小") { StorageDetailView() }
            } footer: {
                Text("关掉「自动下载元数据」后，扫描只显示文件信息，不再自动去 TMDB 匹配；详情页的「重新扫描文件」仍会匹配。「本地元数据优先」打开时，文件夹里有 NFO 或海报就直接用本地的。")
            }
        }.glassRows() }.glassPage()
        .navigationTitle("元数据和封面")
    }
}

struct SeriesVersionSettingsView: View {
    @AppStorage("ser.movies") private var movieSeries = true
    @AppStorage("ver.merge") private var merge = true
    var body: some View {
        Form { Group {
            Section {
                Toggle("电影列表中显示系列", isOn: $movieSeries)
                Toggle("电影多版本合并", isOn: $merge)
                ChoiceRow("合并后默认选择版本", key: "ver.default", options: [("auto", "自动"), ("quality", "画质优先"), ("smooth", "流畅度优先")], def: "auto")
                ChoiceRow("播放版本", key: "ver.play", options: [("auto", "自动"), ("ask", "询问"), ("quality", "画质优先"), ("smooth", "流畅度优先")], def: "auto")
            } footer: {
                Text("「电影多版本合并」关掉后，同一部电影的不同文件会分开显示（下次扫描后生效）。画质优先选分辨率和文件最大的版本，流畅度优先选最小的。")
            }
        }.glassRows() }.glassPage()
        .navigationTitle("系列与版本")
    }
}
