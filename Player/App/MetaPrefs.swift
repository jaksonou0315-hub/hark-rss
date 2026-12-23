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

// MARK: - 696 通用子页骨架（按用户 SwiftUI，背景随主页 videoHomeBackdrop685，之后子页共用）
struct SubpageScaffold696<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .padding(.top, 8)
                    content
                    Color.clear.frame(height: 120)
                }
            }
            .scrollIndicators(.hidden)
            .mask(
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 40)
                    Color.black
                }
            )

            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 56, height: 56)
                    .glass(in: Circle(), interactive: true)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 16)
            .padding(.top, 8)
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .videoHomeBackdrop685()
    }
}

// MARK: - 696 元数据和封面（按用户 SwiftUI，真实四档显示/评分源/缓存全保留）
struct MetadataSettingsView: View {
    @AppStorage("meta.autoFetch") private var autoFetch = true
    @AppStorage("meta.localFirst") private var localFirst = true
    @AppStorage("meta.logo") private var logoMode = "on"
    @AppStorage("meta.rating") private var ratingMode = "on"
    @AppStorage(MetaSource.key) private var source = "tmdb"
    @State private var cacheBytes: Int64 = 0
    private let showOpts = [("on", "开启"), ("movie", "仅电影显示"), ("tv", "仅电视剧显示"), ("off", "关闭")]

    var body: some View {
        SubpageScaffold696(title: "元数据和封面") {
            SectionHeader684("刮削")
            Card684 {
                PlainToggleRow687(title: "自动下载元数据", isOn: $autoFetch)
                CardDivider687()
                PlainToggleRow687(title: "本地元数据优先", isOn: $localFirst)
            }
            Caption687("关掉「自动下载元数据」后，扫描只显示文件信息，不再自动去 TMDB 匹配；详情页的「重新扫描文件」仍会匹配。「本地元数据优先」打开时，文件夹里有 NFO 或海报就直接用本地的。")

            SectionHeader684("显示")
            Card684 {
                menuRow696("显示 Logo", value: $logoMode, options: showOpts)
                CardDivider687()
                menuRow696("显示外部评分", value: $ratingMode, options: showOpts)
                CardDivider687()
                PlainRow687(title: "评分源") {
                    Menu {
                        Button("TMDB") { source = "tmdb" }
                        Button("豆瓣") { source = "douban" }
                    } label: { MenuValue684(source == "douban" ? "豆瓣" : "TMDB") }
                }
                .disabled(ratingMode == "off")
                .opacity(ratingMode == "off" ? 0.4 : 1)
            }

            SectionHeader684("缓存")
            Card684 {
                NavigationLink { StorageDetailView() } label: {
                    PlainRow687(title: "缓存大小") {
                        HStack(spacing: 6) {
                            Text(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                                .foregroundStyle(.primary.opacity(0.5))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary.opacity(0.35))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .animation(.easeOut(duration: 0.2), value: ratingMode)
        .task { cacheBytes = await Self.measureCache696() }
    }

    private func menuRow696(_ title: String, value: Binding<String>, options: [(String, String)]) -> some View {
        PlainRow687(title: title) {
            Menu {
                ForEach(options, id: \.0) { o in Button(o.1) { value.wrappedValue = o.0 } }
            } label: { MenuValue684(options.first { $0.0 == value.wrappedValue }?.1 ?? "") }
        }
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

// MARK: - 697 系列与版本（按用户 SwiftUI，骨架696，背景随主页，真实选项全保留）
struct SeriesVersionSettingsView: View {
    @AppStorage("ser.movies") private var movieSeries = true
    @AppStorage("ver.merge") private var merge = true
    @AppStorage("ver.default") private var mergedDefault = "auto"
    @AppStorage("ver.play") private var playVersion = "auto"
    private let defaultOpts = [("auto", "自动"), ("quality", "画质优先"), ("smooth", "流畅优先")]
    private let playOpts = [("auto", "自动"), ("ask", "每次询问"), ("quality", "画质优先"), ("smooth", "流畅优先")]

    var body: some View {
        SubpageScaffold696(title: "系列与版本") {
            SectionHeader684("系列")
            Card684 {
                PlainToggleRow687(title: "电影列表中显示系列", isOn: $movieSeries)
            }

            SectionHeader684("多版本")
            Card684 {
                PlainToggleRow687(title: "电影多版本合并",
                                  subtitle: "关掉后不同文件分开显示，下次扫描生效",
                                  isOn: $merge)
                CardDivider687()
                menuRow697("合并后默认显示", value: $mergedDefault, options: defaultOpts)
                    .disabled(!merge)
                    .opacity(merge ? 1 : 0.4)
                CardDivider687()
                menuRow697("播放版本", value: $playVersion, options: playOpts)
            }
            Caption687("画质优先选分辨率和文件最大的版本，流畅优先选最小的。")
        }
        .animation(.easeOut(duration: 0.2), value: merge)
    }

    private func menuRow697(_ title: String, value: Binding<String>, options: [(String, String)]) -> some View {
        PlainRow687(title: title) {
            Menu {
                ForEach(options, id: \.0) { o in Button(o.1) { value.wrappedValue = o.0 } }
            } label: { MenuValue684(options.first { $0.0 == value.wrappedValue }?.1 ?? "") }
        }
    }
}
