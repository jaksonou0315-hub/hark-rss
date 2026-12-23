import SwiftUI
import UniformTypeIdentifiers

// MARK: - 684 影视设置页（按用户 SwiftUI，背景共用 VideoSharedBackdrop565 不动，真实数据/入口全保留）
struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var library: LibraryStore
    @State private var tmdbStatus: String?
    @State private var testing = false
    enum Page: Hashable, Identifiable { case play, av, control, ai; var id: Self { self } }
    @State private var page: Page?
    @AppStorage(MetaSource.key) private var metaSource = "tmdb"
    @ObservedObject private var sourceStore = SourceStore.shared
    @AppStorage("scan.low115") private var low115 = true
    @State private var scrollY684: CGFloat = 0
    @State private var confirmRescan684 = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("设置")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 20)
                            .padding(.top, 8)
                            .padding(.bottom, 14)
                            .background(
                                GeometryReader { g in
                                    Color.clear.preference(key: ScrollYKey684.self,
                                                           value: g.frame(in: .named("settingsScroll684")).minY)
                                }
                            )

                        NavigationLink { StorageDetailView() } label: { StorageCard() }
                            .buttonStyle(.plain)

                        SectionHeader684("播放体验")
                        HStack(spacing: 10) {
                            SettingsTile715(title: "播放", icon: "play.fill", gradient: [Color(red: 0.85, green: 0.35, blue: 1.0), Color(red: 0.62, green: 0.20, blue: 0.90)]) { page = .play }
                            SettingsTile715(title: "音画", icon: "photo.fill", gradient: [Color(red: 1.0, green: 0.72, blue: 0.38), Color(red: 0.95, green: 0.55, blue: 0.20)]) { page = .av }
                            SettingsTile715(title: "操控", icon: "hand.point.up.left.fill", gradient: [Color(red: 0.25, green: 0.36, blue: 0.75), Color(red: 0.15, green: 0.22, blue: 0.55)]) { page = .control }
                            SettingsTile715(title: "AI 字幕", icon: "captions.bubble.fill", gradient: [Color(red: 0.50, green: 0.85, blue: 1.0), Color(red: 0.30, green: 0.70, blue: 0.95)]) { page = .ai }
                        }
                        .padding(.horizontal, 16)

                        SectionHeader684("刮削源")
                        HStack(spacing: 10) {
                            SourceCard(name: "TMDB", detail: "海报 · 评分 · 简介",
                                       color: Color(red: 0.05, green: 0.13, blue: 0.25),
                                       accent: Color(red: 0.36, green: 0.82, blue: 0.70),
                                       selected: metaSource != "douban") { metaSource = "tmdb" }
                            SourceCard(name: "豆瓣", detail: "TMDB 海报 + 豆瓣评分简介",
                                       color: Color(red: 0.20, green: 0.45, blue: 0.20),
                                       accent: .white, selected: metaSource == "douban") {
                                metaSource = "douban"
                                Task { await library.enrichDouban() }
                            }
                        }
                        .padding(.horizontal, 16)
                        Text("选豆瓣时，海报、分类和剧集仍来自 TMDB，评分和简介换成豆瓣的（找不到时沿用 TMDB）。后台会逐部查豆瓣资料，豆瓣类型含「同性」的会归到 BL。")
                            .font(.system(size: 13))
                            .foregroundStyle(.primary.opacity(0.55))
                            .padding(.horizontal, 20)
                            .padding(.top, 10)

                        SectionHeader684("海报墙 · TMDB")
                        Card684 {
                            Row684(icon: "character.bubble.fill", tint: .pink, title: "资料语言") {
                                Menu {
                                    ForEach([("简体中文", "zh-CN"), ("繁體中文", "zh-TW"), ("English", "en-US"), ("日本語", "ja-JP")], id: \.1) { l in
                                        Button(l.0) { settings.tmdbLanguage = l.1 }
                                    }
                                } label: { MenuValue684(languageName684) }
                            }
                            Divider684()
                            HStack(spacing: 14) {
                                IconTile684(icon: "key.fill", tint: .yellow)
                                SecureField("TMDB API Key 或 Read Access Token", text: $settings.tmdbKey)
                                    .font(.system(size: 15))
                                    .foregroundStyle(.primary)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 56)
                            Divider684()
                            Button {
                                Task {
                                    testing = true
                                    do { try await TMDB.test(); tmdbStatus = "✅ Key 可用" } catch { tmdbStatus = "❌ \(error.localizedDescription)" }
                                    testing = false
                                }
                            } label: {
                                Row684(icon: "point.3.connected.trianglepath.dotted", tint: .teal, title: "测试 TMDB 连接") {
                                    if testing { ProgressView().tint(.primary) }
                                    else { chevron684 }
                                }
                            }
                            .buttonStyle(.plain)
                            if let tmdbStatus {
                                Divider684()
                                Text(tmdbStatus)
                                    .font(.system(size: 13)).foregroundStyle(.primary.opacity(0.7))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 16).padding(.vertical, 10)
                            }
                        }
                        Text("在 themoviedb.org › 设置 › API 免费申请。Key 只保存在本机钥匙串中。")
                            .font(.system(size: 13)).foregroundStyle(.primary.opacity(0.55))
                            .padding(.horizontal, 20).padding(.top, 10)

                        SectionHeader684("资料")
                        Card684 {
                            NavigationLink { LibraryManageView() } label: {
                                Row684(icon: "square.stack.3d.up.fill", tint: .green, title: "资源库",
                                       subtitle: "\(library.items.count) 部影片 · \(library.folders.count) 个文件夹") { chevron684 }
                            }.buttonStyle(.plain)
                            Divider684()
                            navRow684("photo.fill", .orange, "元数据和封面") { MetadataSettingsView() }
                            Divider684()
                            navRow684("square.stack.3d.up.fill", .purple, "系列与版本") { SeriesVersionSettingsView() }
                            Divider684()
                            navRow684("bubble.left.fill", .cyan, "弹幕") { DanmakuSettingsView() }
                            Divider684()
                            navRow684("arrow.triangle.2.circlepath", .green, "多设备同步") { SyncSettingsView() }
                        }

                        SectionHeader684("媒体库")
                        Card684 {
                            Row684(icon: "film", tint: .blue, title: "影片数量") { value684("\(library.items.count)") }
                            Divider684()
                            Row684(icon: "folder.fill", tint: .indigo, title: "视频文件") {
                                value684("\(library.items.reduce(0) { $0 + $1.files.count })")
                            }
                            Divider684()
                            Row684(icon: "clock.fill", tint: .blue, title: "自动扫描（不含 115）") {
                                AutoScanPicker()
                            }
                            Divider684()
                            Row684(icon: "checkmark.shield.fill", tint: .teal, title: "115 低频扫描（降低风控）") {
                                Toggle("115 低频扫描", isOn: $low115)
                                    .labelsHidden().toggleStyle(.switch).tint(.green).fixedSize()
                            }
                            Divider684()
                            navRow684("wrench.and.screwdriver.fill", .red, "扫描诊断") { ScanDiagnosticsView() }
                            Divider684()
                            navRow684("arrow.down.to.line", .indigo, "下载管理") { DownloadsView() }
                        }

                        HStack(spacing: 10) {
                            PillButton684("完整重新扫描") { confirmRescan684 = true }
                            PillButton684("恢复已移除 (\(library.removedCount))") {
                                library.restoreRemoved()
                                Task { await library.scan(force: false) }
                            }
                            .disabled(library.removedCount == 0)
                            .opacity(library.removedCount == 0 ? 0.45 : 1)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)

                        SectionHeader684("关于 Hark 影音")
                        Card684 {
                            Text("版本 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0") · VLCKit 3.6 (FFmpeg)")
                                .font(.system(size: 15))
                                .foregroundStyle(.primary.opacity(0.55))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 22)
                        }

                        Color.clear.frame(height: 120)
                    }
                }
                .coordinateSpace(name: "settingsScroll684")
                .onPreferenceChange(ScrollYKey684.self) { scrollY684 = $0 }
                .scrollIndicators(.hidden)
                .mask(
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: 110)
                        Color.black
                    }
                    .ignoresSafeArea()
                )

                Text("设置")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.top, 8)
                    .opacity(scrollY684 < -30 ? 1 : 0)
                    .animation(.easeOut(duration: 0.2), value: scrollY684 < -30)
            }
            .whitePage758()   // 758 设置主页白底（原随主页海报）
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $page) { p in
                switch p {
                case .play: PlaybackSettingsPage()
                case .av: SubtitleSettingsPage()
                case .control: ControlSettingsPage()
                case .ai: AISettingsPage()
                }
            }
            .confirmationDialog("完整重新扫描？", isPresented: $confirmRescan684, titleVisibility: .visible) {
                Button("完整重新扫描") { Task { await library.scan(force: true, manual: true) } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会重新列出全部来源并核对影片，片库大时需要一些时间。")
            }
        }
    }

    private var languageName684: String {
        switch settings.tmdbLanguage {
        case "zh-TW": return "繁體中文"
        case "en-US": return "English"
        case "ja-JP": return "日本語"
        default: return "简体中文"
        }
    }
    private var chevron684: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.primary.opacity(0.35))
    }
    private func value684(_ s: String) -> some View {
        Text(s).font(.system(size: 17)).foregroundStyle(.primary.opacity(0.6)).monospacedDigit()
    }
    private func navRow684<D: View>(_ icon: String, _ tint: Color, _ title: String,
                                    @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink { destination() } label: {
            Row684(icon: icon, tint: tint, title: title) { chevron684 }
        }
        .buttonStyle(.plain)
    }
}

private struct ScrollYKey684: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct SectionHeader684: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(SourceInk759.header)
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 10)
    }
}

struct Card684<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: SourceInk759.radius, style: .continuous).fill(SourceInk759.card))
            .overlay(RoundedRectangle(cornerRadius: SourceInk759.radius, style: .continuous)
                        .strokeBorder(SourceInk759.cardLine, lineWidth: 1))
            .padding(.horizontal, SourceInk759.inset)
    }
}

struct IconTile684: View {
    let icon: String
    let tint: Color
    var size: CGFloat = 30
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay(Image(systemName: icon)
                        .font(.system(size: size * 0.5, weight: .semibold))
                        .foregroundStyle(.white))   // 758 彩色图标块上白图标保留
    }
}

struct Row684<Trailing: View>: View {
    let icon: String
    let tint: Color
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 14) {
            IconTile684(icon: icon, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 17)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.85).layoutPriority(1)
                if let subtitle {
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.55)).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}

struct MenuValue684: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(spacing: 4) {
            Text(text)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold))
        }
        .font(.system(size: 17))
        .foregroundStyle(.primary.opacity(0.6))
    }
}

struct Divider684: View {
    var body: some View {
        Rectangle().fill(.black.opacity(0.12)).frame(height: 0.5)
            .padding(.leading, 60)
    }
}

struct PillButton684: View {
    let title: String
    var action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Capsule().fill(SourceInk759.card))
                .overlay(Capsule().strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}

/// 715 播放体验四格（按用户 PlaybackShortcutsRow 代码）：图标块34/图形17、字14单行自动缩小、四格等宽正方形、深底 #1C1C1E 圆角20、按压缩放。
struct SettingsTile715: View {
    let title: String
    let icon: String
    let gradient: [Color]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)   // 758 渐变图标块上白图标保留
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(colors: gradient, startPoint: .top, endPoint: .bottom)))
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(white: 0.96)))   // 758 白底简洁：四格浅灰底（原 #1C1C1E）
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(TilePressStyle715())
    }
}

private struct TilePressStyle715: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// Title + grey caption row label.
struct SettingRowLabel: View {
    let title: String
    var detail: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

// MARK: - 687 播放设置页（按用户 SwiftUI，背景随主页 videoHomeBackdrop685，真实开关/内核/日志全保留）
struct PlaybackSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var mpvCrashed = MPVGuard.crashed
    @AppStorage("play.autoNext") private var autoNext = true
    @AppStorage("boot.video") private var bootVideo = true
    @AppStorage("play.skipIntro") private var skipIntro = false
    @AppStorage("play.onlineSegments") private var onlineSegs = true
    @AppStorage("play.skipCredits") private var skipCredits = false
    @AppStorage("play.skipPreview") private var skipPreview = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // 标题：在 ScrollView 里，和返回键同一行居中，上滑时一起滑走
                    Text("播放")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .padding(.top, 8)

                    SectionHeader684("播放习惯")
                    Card684 {
                        PlainToggleRow687(title: "自动播放下一集", subtitle: "剧集结束后继续下一集", isOn: $autoNext)
                        CardDivider687()
                        PlainToggleRow687(title: "记忆播放进度", subtitle: "下次从离开的位置继续", isOn: $settings.resumePlayback)
                        CardDivider687()
                        PlainToggleRow687(title: "自动跳过片头和回顾", subtitle: "按在线匹配或手动标记的时间跳过，手动修正优先", isOn: $skipIntro)
                        CardDivider687()
                        PlainToggleRow687(title: "在线匹配片头片尾", subtitle: "使用 TheIntroDB，需要影片已刮削到 TMDB", isOn: $onlineSegs)
                        CardDivider687()
                        PlainToggleRow687(title: "自动跳过片尾", subtitle: "按片尾区间跳过，保留已识别的彩蛋", isOn: $skipCredits)
                        CardDivider687()
                        PlainToggleRow687(title: "自动跳过预告", subtitle: "仅在匹配到可靠时间时自动跳过", isOn: $skipPreview)
                        CardDivider687()
                        PlainToggleRow687(title: "开机动画", subtitle: "冷启动时播放 6 秒动画，轻点可跳过", isOn: $bootVideo)
                    }
                    Caption687("播放时右上角「片头片尾」按钮可把当前位置标为片头结束或片尾开始，整部剧通用。没开自动跳过时，到片头会显示「跳过片头」按钮。")

                    SectionHeader684("播放内核")
                    Card684 {
                        PlainToggleRow687(title: "MP4/MOV 用苹果原生内核", isOn: $settings.nativeEngine)
                        CardDivider687()
                        PlainToggleRow687(title: "MKV 重封装给原生内核",
                                          subtitle: "实验：杜比视界 / 全景声走苹果原生，内封字幕暂不显示；失败自动换 VLC/MPV",
                                          isOn: $settings.nativeRemux)
                            .disabled(!settings.nativeEngine)
                            .opacity(settings.nativeEngine ? 1 : 0.45)
                        CardDivider687()
                        PlainRow687(title: "MKV 等格式播放内核") {
                            Menu {
                                ForEach(EngineKind.allCases, id: \.self) { v in
                                    Button(v.label) { settings.mkvEngine = v }
                                }
                            } label: { MenuValue684(settings.mkvEngine.label) }
                        }
                        if FileManager.default.fileExists(atPath: MPVLog.file.path) {
                            CardDivider687()
                            ShareLink(item: MPVLog.combined()) {
                                PlainRow687(title: "导出 MPV 日志") {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.primary.opacity(0.35))
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if mpvCrashed {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("MPV 上次在「\(MPVGuard.crashStep ?? "未知")」阶段闪退，自动模式已改用 VLC。",
                                  systemImage: "exclamationmark.triangle")
                                .font(.system(size: 14))
                                .foregroundStyle(.orange)
                            Button("重新启用 MPV") { MPVGuard.reset(); mpvCrashed = false }
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.teal)
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                    }

                    Caption687("原生内核支持杜比视界、HDR10、杜比全景声和空间音频（SMB 来源除外）。MKV 内核选「自动」时，文件名带杜比视界 / HDR / 4K / HEVC / Atmos / TrueHD 的用 MPV，其他用 VLC；SMB 在线播放始终用 VLC。")
                        .padding(.top, 8)

                    Color.clear.frame(height: 120)
                }
            }
            .scrollIndicators(.hidden)
            // 顶部只做透明度淡出，没有任何色块
            .mask(
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 40)
                    Color.black
                }
            )

            // 返回键：悬浮左上角圆56（清玻璃2.0，旧系统回退 material）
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

// MARK: - 687 无图标行组件
struct PlainRow687<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 17)).foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 56)
    }
}

struct PlainToggleRow687: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var body: some View {
        PlainRow687(title: title, subtitle: subtitle) {
            Toggle("", isOn: $isOn).labelsHidden().tint(.green)
        }
    }
}

struct CardDivider687: View {
    var body: some View {
        Rectangle().fill(.black.opacity(0.12)).frame(height: 0.5)
            .padding(.leading, 16)
    }
}

struct Caption687: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(.primary.opacity(0.55))
            .padding(.horizontal, 20)
            .padding(.top, 10)
    }
}

// MARK: - 692 音画设置页（按用户 SwiftUI，背景随主页 videoHomeBackdrop685，真实功能全保留）
struct SubtitleSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var style = SubtitleStyle.shared
    @AppStorage("av.fill") private var fill = 0
    @AppStorage("av.serverQuality") private var quality = 0
    @AppStorage("av.followVideo") private var followVideo = true
    @AppStorage("av.pip") private var pip = true
    @AppStorage("av.pipAuto") private var pipAuto = true
    @State private var showResetConfirm692 = false
    @State private var importing692 = false
    @State private var importError692: String?

    private let swatches692: [Int] = [0xFFFFFF, 0xFFE14D, 0x8CFF9E, 0x7FD4FF, 0xD940F2, 0xFF8FC7]

    var body: some View {
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("音画")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .padding(.top, 8)

                    SectionHeader684("画面")
                    Card684 {
                        PlainRow687(title: "默认画面", subtitle: "16:9 影片在手机上两端会留黑边；填充会裁掉上下") {
                            Menu {
                                ForEach([(0, "默认"), (1, "填充"), (2, "拉伸")], id: \.0) { v in
                                    Button(v.1) { fill = v.0 }
                                }
                            } label: { MenuValue684(["默认", "填充", "拉伸"][max(0, min(2, fill))]) }
                        }
                        CardDivider687()
                        PlainToggleRow687(title: "跟随视频方向", subtitle: "竖屏视频竖着播放", isOn: $followVideo)
                    }

                    SectionHeader684("音频与串流")
                    Card684 {
                        PlainToggleRow687(title: "杜比音轨兼容模式",
                                          subtitle: "TrueHD / E-AC3 多声道混成立体声，解决没声音",
                                          isOn: $settings.dolbyStereo)
                        CardDivider687()
                        PlainRow687(title: "媒体服务器清晰度", subtitle: "Emby / Jellyfin。原画直接播放；其他清晰度由服务器转码") {
                            Menu {
                                ForEach([(0, "原画"), (20, "1080P 20M"), (10, "1080P 10M"), (4, "720P 4M"), (2, "480P 2M")], id: \.0) { v in
                                    Button(v.1) { quality = v.0 }
                                }
                            } label: { MenuValue684(qualityLabel692) }
                        }
                    }

                    SectionHeader684("画中画")
                    Card684 {
                        PlainToggleRow687(title: "画中画", subtitle: "播放时可缩成小窗口", isOn: $pip)
                        CardDivider687()
                        PlainToggleRow687(title: "回到桌面自动画中画", subtitle: "播放中上滑回到桌面，视频以小画面继续播放", isOn: $pipAuto)
                            .disabled(!pip)
                            .opacity(pip ? 1 : 0.4)
                    }
                    Caption687("画中画目前只支持苹果原生内核（MP4 / MOV / M4V，需在「播放」里打开原生内核）。VLC / MPV 播放的 MKV 等格式暂不支持。")

                    SectionHeader684("字幕")
                    Card684 {
                        PlainToggleRow687(title: "自动加载同名外挂字幕", isOn: $settings.autoSidecar)
                        CardDivider687()
                        PlainRow687(title: "首选字幕语言") {
                            Menu {
                                ForEach([("zh", "中文"), ("en", "英文"), ("", "不自动选择")], id: \.0) { v in
                                    Button(v.1) { settings.preferredSubLang = v.0 }
                                }
                            } label: { MenuValue684(langLabel692) }
                        }
                        CardDivider687()
                        PlainRow687(title: "内封文本字幕编码") {
                            Menu {
                                ForEach([("", "自动"), ("GB18030", "GB18030（简体）"), ("Big5", "Big5（繁体）"), ("UTF-8", "UTF-8")], id: \.0) { v in
                                    Button(v.1) { settings.subtitleEncoding = v.0 }
                                }
                            } label: { MenuValue684(encodingLabel692) }
                        }
                        CardDivider687()
                        PlainToggleRow687(title: "没有字幕时自动在线搜索", isOn: $settings.autoOnlineSubtitle)
                    }
                    Caption687("外挂字幕（.srt / .ass / .ssa / .vtt）会自动转为 UTF-8，GBK / Big5 编码也能正常显示。")

                    SectionHeader684("在线字幕")
                    Card684 {
                        KeyFieldRow692(title: "射手网", placeholder: "assrt.net API Token", text: $settings.assrtToken)
                        CardDivider687()
                        KeyFieldRow692(title: "OpenSubtitles", placeholder: "API Key", text: $settings.openSubtitlesKey)
                    }
                    Caption687("射手网：assrt.net 登录后在「用户面板」获取 Token；OpenSubtitles：opensubtitles.com › API Consumers 创建 Key。")

                    SectionHeader684("字幕样式")
                    subtitlePreview692

                    Card684 {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("字幕颜色").font(.system(size: 17)).foregroundStyle(.primary)
                            HStack(spacing: 12) {
                                ForEach(swatches692, id: \.self) { c in
                                    Circle().fill(color692(c))
                                        .frame(width: 30, height: 30)
                                        .overlay(Circle().strokeBorder(.primary, lineWidth: c == style.color ? 3 : 0).padding(-4))   // 758 白底选中环改深色
                                        .contentShape(Circle())
                                        .onTapGesture { style.color = c }
                                }
                                Spacer()
                                ColorPicker("", selection: colorBinding692, supportsOpacity: false).labelsHidden()
                            }
                        }
                        .padding(16)
                        CardDivider687()
                        SliderRow692(title: "字幕大小", value: $style.scale, range: 50...200, step: 5) { "\(Int($0))%" }
                        CardDivider687()
                        SegmentRow692(title: "粗细", options: SubtitleStyle.weightNames, selection: $style.weight)
                        CardDivider687()
                        SegmentRow692(title: "描边", options: SubtitleStyle.outlineNames, selection: $style.outline)
                        CardDivider687()
                        PlainToggleRow687(title: "字幕背景", isOn: $style.background)
                        if style.background {
                            CardDivider687()
                            SliderRow692(title: "背景不透明度", value: $style.backgroundOpacity, range: 0.1...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
                        }
                        CardDivider687()
                        SliderRow692(title: "字幕位置", value: $style.position, range: 0...100, step: 1) { "\(Int($0))%" }
                        CardDivider687()
                        PlainToggleRow687(title: "忽略字幕自带位置（仅 MPV）", isOn: $style.forcePosition)
                        CardDivider687()
                        PlainRow687(title: "字体") {
                            Menu {
                                Button("系统默认") { style.font = "" }
                                ForEach(style.availableFonts, id: \.1) { f in
                                    Button(f.0) { style.font = f.1 }
                                }
                            } label: { MenuValue684(fontLabel692) }
                        }
                        CardDivider687()
                        Button { importing692 = true } label: {
                            PlainRow687(title: "导入字体", subtitle: ".ttf / .otf") {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.primary.opacity(0.35))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if let importError692 {
                            CardDivider687()
                            Text(importError692).font(.system(size: 13)).foregroundStyle(.red)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                        }
                    }
                    Caption687("对 SRT / VTT 等文本字幕生效；ASS 特效字幕保留自带样式。")

                    Card684 {
                        Button(role: .destructive) { showResetConfirm692 = true } label: {
                            Text("恢复默认样式")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, minHeight: 52)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 16)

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
        .confirmationDialog("恢复默认字幕样式？", isPresented: $showResetConfirm692, titleVisibility: .visible) {
            Button("恢复默认", role: .destructive) { resetStyle692() }
            Button("取消", role: .cancel) {}
        }
        .fileImporter(isPresented: $importing692, allowedContentTypes: UTType.fontFiles, allowsMultipleSelection: true) { r in
            importError692 = nil
            switch r {
            case .success(let urls):
                for u in urls { do { try style.importFont(u) } catch { importError692 = error.localizedDescription } }
            case .failure(let e): importError692 = e.localizedDescription
            }
        }
    }

    private var qualityLabel692: String {
        switch quality {
        case 20: return "1080P 20M"
        case 10: return "1080P 10M"
        case 4: return "720P 4M"
        case 2: return "480P 2M"
        default: return "原画"
        }
    }
    private var langLabel692: String {
        switch settings.preferredSubLang {
        case "en": return "英文"
        case "": return "不自动选择"
        default: return "中文"
        }
    }
    private var encodingLabel692: String {
        switch settings.subtitleEncoding {
        case "GB18030": return "GB18030（简体）"
        case "Big5": return "Big5（繁体）"
        case "UTF-8": return "UTF-8"
        default: return "自动"
        }
    }
    private var fontLabel692: String {
        if style.font.isEmpty { return "系统默认" }
        return style.availableFonts.first { $0.1 == style.font }?.0 ?? style.font
    }
    private func color692(_ c: Int) -> Color {
        Color(red: Double((c >> 16) & 0xFF) / 255, green: Double((c >> 8) & 0xFF) / 255, blue: Double(c & 0xFF) / 255)
    }
    private var colorBinding692: Binding<Color> {
        Binding(get: { style.swiftUIColor }, set: { new in
            let u = UIColor(new)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            u.getRed(&r, green: &g, blue: &b, alpha: &a)
            style.color = (Int(r * 255) << 16) | (Int(g * 255) << 8) | Int(b * 255)
        })
    }

    private var subtitlePreview692: some View {
        let base = 18.0 * style.scale / 100
        let f: Font = style.font.isEmpty
            ? .system(size: base, weight: style.bold ? .bold : .regular)
            : .custom(style.font, size: base).weight(style.bold ? .bold : .regular)
        let stroke = [0.0, 0.8, 1.5, 2.5][max(0, min(3, style.outline))]
        return ZStack(alignment: .init(horizontal: .center, vertical: .top)) {
            LinearGradient(colors: [Color(white: 0.28), .black], startPoint: .top, endPoint: .bottom)
            GeometryReader { g in
                Text("字幕预览 Subtitle Preview")
                    .font(f)
                    .foregroundStyle(style.swiftUIColor)
                    .shadow(color: .black, radius: stroke)
                    .shadow(color: .black, radius: stroke)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(style.background ? Color.black.opacity(style.backgroundOpacity) : .clear,
                                in: RoundedRectangle(cornerRadius: 4))
                    .frame(maxWidth: .infinity)
                    .position(x: g.size.width / 2,
                              y: max(20, min(g.size.height - 20, g.size.height * style.position / 100 - 12)))
            }
        }
        .frame(height: 110)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .animation(.easeOut(duration: 0.15), value: style.scale)
    }

    private func resetStyle692() {
        style.reset()
        style.position = 95
        style.forcePosition = false
    }
}

// MARK: - 692 新组件
struct SliderRow692: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var format: (Double) -> String
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(title).font(.system(size: 17)).foregroundStyle(.primary)
                Spacer()
                Text(format(value)).font(.system(size: 17).monospacedDigit()).foregroundStyle(.primary.opacity(0.6))
            }
            Slider(value: $value, in: range, step: step).tint(.green)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

struct SegmentRow692: View {
    let title: String
    let options: [String]
    @Binding var selection: Int
    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 17)).foregroundStyle(.primary)
            Spacer(minLength: 12)
            Picker(title, selection: $selection) {
                ForEach(Array(options.enumerated()), id: \.offset) { i, o in Text(o).tag(i) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: CGFloat(options.count) * 52)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
    }
}

struct KeyFieldRow692: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 17)).foregroundStyle(.primary)
                .frame(width: 120, alignment: .leading)
            SecureField("", text: $text, prompt: Text(placeholder).foregroundStyle(.primary.opacity(0.3)))
                .font(.system(size: 16))
                .foregroundStyle(.primary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
    }
}

// MARK: - 694 AI 字幕设置页（按用户 SwiftUI，背景随主页 videoHomeBackdrop685，真实功能全保留）
struct AISettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ai.enabled") private var aiOn = true
    @AppStorage("aitr.enabled") private var aiTrOn = true
    @State private var usage = AIUsage.rows

    var body: some View {
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("AI 字幕")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .padding(.top, 8)

                    Card684 { PlainToggleRow687(title: "启用 AI 字幕", isOn: $aiOn) }
                        .padding(.top, 8)

                    Group {
                        SectionHeader684("语音转字幕 · Beta")
                        Card684 {
                            PlainRow687(title: "影片原声语言") {
                                Menu {
                                    ForEach(AILanguages.speech, id: \.0) { l in
                                        Button(l.1) { settings.aiSpeechLocale = l.0 }
                                    }
                                } label: { MenuValue684(speechName694) }
                            }
                            CardDivider687()
                            PlainToggleRow687(title: "用系统翻译翻成目标语言", isOn: $settings.aiTranslate)
                            CardDivider687()
                            PlainToggleRow687(title: "同时显示原文", isOn: $settings.aiShowOriginal)
                                .disabled(!settings.aiTranslate)
                                .opacity(settings.aiTranslate ? 1 : 0.4)
                        }
                        Caption687("识别音轨中的语音生成字幕，在 iPhone 本机运行，会占用额外内存。播放时在字幕菜单里打开「AI 实时字幕」。")

                        SectionHeader684("字幕翻译")
                        Card684 {
                            HStack {
                                Text("翻译方式").font(.system(size: 17)).foregroundStyle(.primary)
                                Spacer(minLength: 12)
                                Picker("翻译方式", selection: $aiTrOn) {
                                    Text("AI 大模型").tag(true)
                                    Text("系统翻译").tag(false)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 190)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 56)
                        }

                        if aiTrOn {
                            AITranslateSettings(card694: true)
                        } else {
                            SectionHeader684("系统翻译")
                            Card684 {
                                PlainRow687(title: "翻译成") {
                                    Menu {
                                        ForEach(AILanguages.targets, id: \.0) { l in
                                            Button(l.1) { settings.translateTarget = l.0 }
                                        }
                                    } label: { MenuValue684(targetName694) }
                                }
                                CardDivider687()
                                PlainToggleRow687(title: "保留原文（双语）", isOn: $settings.bilingualSubs)
                            }
                            Caption687("使用 iPhone 自带的「翻译」，语言包下载后可离线使用。")
                        }

                        SectionHeader684("翻译用量")
                        Card684 {
                            if usage.isEmpty {
                                VStack(spacing: 10) {
                                    Image(systemName: "chart.line.uptrend.xyaxis")
                                        .font(.system(size: 26, weight: .semibold))
                                        .foregroundStyle(.primary.opacity(0.35))
                                    Text("还没有翻译记录")
                                        .font(.system(size: 16))
                                        .foregroundStyle(.primary.opacity(0.5))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                            } else {
                                ForEach(Array(usage.enumerated()), id: \.element.id) { i, r in
                                    if i > 0 { CardDivider687() }
                                    PlainRow687(title: r.model,
                                                subtitle: "输入 \(r.input.formatted()) · 输出 \(r.output.formatted()) · \(r.calls) 次") {
                                        Text("\((r.input + r.output).formatted()) tokens")
                                            .font(.system(size: 17).monospacedDigit())
                                            .foregroundStyle(.primary.opacity(0.6))
                                    }
                                }
                                CardDivider687()
                                Button(role: .destructive) { AIUsage.reset(); usage = [] } label: {
                                    Text("清零").foregroundStyle(.red)
                                        .frame(maxWidth: .infinity, minHeight: 52)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Caption687("记录这台设备用于字幕翻译的累计 token 用量，仅供参考。实际费用以服务商账单为准。")
                    }
                    .disabled(!aiOn)
                    .opacity(aiOn ? 1 : 0.4)
                    .animation(.easeOut(duration: 0.2), value: aiOn)
                    .animation(.easeInOut(duration: 0.25), value: aiTrOn)

                    Color.clear.frame(height: 120)
                }
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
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
        .onAppear { usage = AIUsage.rows }
    }

    private var speechName694: String {
        AILanguages.speech.first { $0.0 == settings.aiSpeechLocale }?.1 ?? settings.aiSpeechLocale
    }
    private var targetName694: String {
        AILanguages.targets.first { $0.0 == settings.translateTarget }?.1 ?? settings.translateTarget
    }
}

// MARK: - 693 操控设置页（按用户 SwiftUI，背景随主页 videoHomeBackdrop685，真实功能全保留）
struct ControlSettingsPage: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ctl.followRotation") private var followRotation = true
    @AppStorage("ctl.rotateButton") private var rotateButton = true
    @AppStorage("ctl.nextButton") private var nextButton = true
    @AppStorage("ctl.seekButtons") private var seekButtons = true
    @AppStorage("ctl.shotButton") private var shotButton = true
    @AppStorage("ctl.fwd") private var fwd = 10
    @AppStorage("ctl.back") private var back = 10
    @AppStorage("ctl.dtCenter") private var dtCenter = "play"
    @AppStorage("ctl.dtSides") private var dtSides = "seek"
    @AppStorage("ctl.swipeLevels") private var swipeLevels = true
    @AppStorage("ctl.pinch") private var pinch = true
    @AppStorage("ctl.lockGestures") private var lockGestures = true
    @AppStorage("ctl.defaultRate") private var defaultRate = 1.0
    @AppStorage("ctl.longPress") private var longPress = true
    @AppStorage("ctl.longRate") private var longRate = 2.0
    @AppStorage("ctl.longSlide") private var longSlide = true
    @AppStorage("ctl.longLock") private var longLock = true
    @AppStorage("ctl.longRestore") private var longRestore = "prev"
    @AppStorage("ctl.hide") private var hideAfter = 4.0
    private let steps = [5, 10, 15, 30, 45, 60]

    var body: some View {
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("操控")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .padding(.top, 8)

                    // iPad 跟随系统旋转，这两项在 iPad 上不起作用，不显示
                    if !Device.isPad {
                        SectionHeader684("屏幕方向")
                        Card684 {
                            PlainToggleRow687(title: "跟随设备旋转", isOn: $followRotation)
                            CardDivider687()
                            PlainToggleRow687(title: "显示转屏按钮", isOn: $rotateButton)
                        }
                    }

                    SectionHeader684("播放器按钮")
                    Card684 {
                        NavigationLink { PlayerButtonsPage() } label: {
                            PlainRow687(title: "自定义按钮顺序") { chevron693 }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        CardDivider687()
                        PlainToggleRow687(title: "下一集按钮", isOn: $nextButton)
                        CardDivider687()
                        PlainToggleRow687(title: "快进与快退按钮", isOn: $seekButtons)
                        CardDivider687()
                        PlainToggleRow687(title: "截图按钮", isOn: $shotButton)
                        CardDivider687()
                        secondsRow693(title: "快进时长", value: $fwd, options: steps)
                        CardDivider687()
                        secondsRow693(title: "快退时长", value: $back, options: steps)
                        CardDivider687()
                        PlainRow687(title: "控制栏自动隐藏") {
                            Menu {
                                ForEach([2.0, 4.0, 6.0, 10.0], id: \.self) { v in
                                    Button("\(Int(v)) 秒") { hideAfter = v }
                                }
                            } label: { MenuValue684("\(Int(hideAfter)) 秒") }
                        }
                    }

                    SectionHeader684("手势操作")
                    Card684 {
                        PlainRow687(title: "双击中间触发") {
                            Menu {
                                Button("播放 / 暂停") { dtCenter = "play" }
                                Button("无") { dtCenter = "none" }
                            } label: { MenuValue684(dtCenter == "play" ? "播放 / 暂停" : "无") }
                        }
                        CardDivider687()
                        PlainRow687(title: "双击两侧触发") {
                            Menu {
                                Button("快进 / 快退") { dtSides = "seek" }
                                Button("播放 / 暂停") { dtSides = "play" }
                                Button("无") { dtSides = "none" }
                            } label: { MenuValue684(dtSides == "seek" ? "快进 / 快退" : (dtSides == "play" ? "播放 / 暂停" : "无")) }
                        }
                        CardDivider687()
                        PlainToggleRow687(title: "全屏上下滑动调整音量和亮度", isOn: $swipeLevels)
                        CardDivider687()
                        PlainToggleRow687(title: "双指缩放画面", isOn: $pinch)
                        CardDivider687()
                        PlainToggleRow687(title: "锁定时允许长按和双击操作", isOn: $lockGestures)
                    }
                    Caption687("左半边上下滑调亮度，右半边调音量。双指张开填充屏幕，捏合恢复。")

                    SectionHeader684("倍速与快进")
                    Card684 {
                        rateRow693(title: "默认播放速度", value: $defaultRate, options: [0.75, 1.0, 1.25, 1.5, 2.0])
                        CardDivider687()
                        PlainToggleRow687(title: "长按快进", isOn: $longPress)
                        Group {
                            CardDivider687()
                            rateRow693(title: "默认长按倍速", value: $longRate, options: [1.5, 2.0, 2.5, 3.0])
                            CardDivider687()
                            PlainToggleRow687(title: "快进时左右滑动调整速度", isOn: $longSlide)
                            CardDivider687()
                            PlainToggleRow687(title: "快进时向上滑动锁定", isOn: $longLock)
                            CardDivider687()
                            PlainRow687(title: "长按松手时恢复至", subtitle: "松开后回到长按前的播放速度") {
                                Menu {
                                    Button("长按前速度") { longRestore = "prev" }
                                    Button("1.0x") { longRestore = "one" }
                                } label: { MenuValue684(longRestore == "prev" ? "长按前速度" : "1.0x") }
                            }
                        }
                        .disabled(!longPress)
                        .opacity(longPress ? 1 : 0.4)
                        .animation(.easeOut(duration: 0.2), value: longPress)
                    }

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

    private var chevron693: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.primary.opacity(0.35))
    }
    private func secondsRow693(title: String, value: Binding<Int>, options: [Int]) -> some View {
        PlainRow687(title: title) {
            Menu {
                ForEach(options, id: \.self) { v in Button("\(v) 秒") { value.wrappedValue = v } }
            } label: { MenuValue684("\(value.wrappedValue) 秒") }
        }
    }
    private func rateRow693(title: String, value: Binding<Double>, options: [Double]) -> some View {
        PlainRow687(title: title) {
            Menu {
                ForEach(options, id: \.self) { v in Button("\(v, specifier: "%g")x") { value.wrappedValue = v } }
            } label: { MenuValue684(String(format: "%gx", value.wrappedValue)) }
        }
    }
}

struct PlayerButtonsPage: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ctl.btnSkipMarks") private var marks = true
    @AppStorage("ctl.btnSub") private var sub = true
    @AppStorage("ctl.btnAudio") private var audio = true
    @AppStorage("ctl.btnSpeed") private var speed = true
    var body: some View {
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("播放器按钮")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .padding(.top, 8)
                    SectionHeader684("播放器按钮")
                    Card684 {
                        PlainToggleRow687(title: "片头片尾按钮", isOn: $marks)
                        CardDivider687()
                        PlainToggleRow687(title: "字幕按钮", isOn: $sub)
                        CardDivider687()
                        PlainToggleRow687(title: "音轨按钮", isOn: $audio)
                        CardDivider687()
                        PlainToggleRow687(title: "倍速按钮", isOn: $speed)
                    }
                    Caption687("控制播放器右上角显示哪些按钮。")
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


/// Thumbnail-style card for picking the metadata source; white frame = selected.
struct SourceCard: View {
    let name: String
    let detail: String
    let color: Color
    let accent: Color
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading) {
                HStack(alignment: .top) {
                    Text(name).font(.system(size: 24, weight: .bold)).foregroundStyle(accent)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 20))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.black, .white)
                    }
                }
                Spacer(minLength: 16)
                Text(detail).font(.system(size: 14)).foregroundStyle(.white.opacity(0.9))   // 758 品牌深色卡上白字保留
                    .multilineTextAlignment(.leading).lineLimit(2)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(color))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(.primary, lineWidth: selected ? 3 : 0))   // 758 白底上选中框改深色
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: selected)
    }
}


// MARK: - 空间占用

struct StorageCard: View {
    struct Part: Identifiable { let id: String; let color: Color; var bytes: Int64 }
    @State private var parts: [Part] = []

    private var total: Int64 { parts.reduce(0) { $0 + $1.bytes } }
    private func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("空间占用").font(.system(size: 17)).foregroundStyle(.primary.opacity(0.6))
                Spacer()
                Text(parts.isEmpty ? "计算中…" : fmt(total)).font(.system(size: 17, weight: .semibold)).foregroundStyle(.primary).monospacedDigit()
            }
            GeometryReader { g in
                HStack(spacing: 3) {
                    let shown = parts.filter { $0.bytes > 0 }
                    let avail = g.size.width - CGFloat(max(0, shown.count - 1)) * 3
                    ForEach(shown) { p in
                        Rectangle().fill(p.color)
                            .frame(width: max(4, avail * CGFloat(Double(p.bytes) / Double(max(total, 1)))))
                    }
                    if shown.isEmpty { Rectangle().fill(Color.secondary.opacity(0.3)) }
                }
                .clipShape(Capsule())
            }
            .frame(height: 12)
            HStack(spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { i, p in
                    if i > 0 { Spacer(minLength: 6) }
                    HStack(spacing: 4) {
                        Circle().fill(p.color).frame(width: 8, height: 8)
                        Text(p.id).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.85)).lineLimit(1).fixedSize()
                    }
                }
            }
            .minimumScaleFactor(0.7)
        }
        .padding(18)
        .contentShape(Rectangle())
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(white: 0.96)))   // 758 白底简洁：空间卡浅灰底
        .padding(.horizontal, 16)
        .task { await measure() }
    }

    private func measure() async {
        let r = await Task.detached(priority: .utility) { () -> [Part] in
            let fm = FileManager.default
            func size(_ u: URL) -> Int64 {
                var t: Int64 = 0
                guard let e = fm.enumerator(at: u, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]) else { return 0 }
                for case let f as URL in e {
                    let v = try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
                    if v?.isRegularFile == true { t += Int64(v?.totalFileAllocatedSize ?? 0) }
                }
                return t
            }
            let home = URL(fileURLWithPath: NSHomeDirectory())
            let sup = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            let all = size(home)
            let video = size(fm.temporaryDirectory)
            let images = size(caches)
            let downloads = size(sup.appendingPathComponent("Downloads"))
            let ai = size(sup.appendingPathComponent("Models")) + size(sup.appendingPathComponent("Fonts")) + size(sup.appendingPathComponent("Reading/tts"))
            let lib = ["library.json", "tmdb-cache.json", "scan"].reduce(Int64(0)) { $0 + size(sup.appendingPathComponent($1)) }
                + ((try? fm.attributesOfItem(atPath: sup.appendingPathComponent("library.json").path)[.size] as? Int64) ?? 0) * 0
            let other = max(0, all - video - images - downloads - ai - lib)
            return [Part(id: "视频", color: Color(red: 0.42, green: 0.40, blue: 0.95), bytes: video), Part(id: "图片", color: Color(red: 0.96, green: 0.60, blue: 0.26), bytes: images),
                    Part(id: "资源库", color: Color(red: 0.25, green: 0.52, blue: 0.98), bytes: lib), Part(id: "下载", color: Color(red: 0.30, green: 0.80, blue: 0.40), bytes: downloads),
                    Part(id: "AI 模型", color: Color(red: 0.35, green: 0.78, blue: 0.98), bytes: ai), Part(id: "其他", color: Color(white: 0.75), bytes: other)]   // 758 白底图例灰
        }.value
        parts = r
    }
}

/// 存储与缓存: one row per kind of data the app really keeps (only features we have).
/// Long-press (or tap) a row → 「要清理 X 吗？」. When a new feature adds its own cache, add its row here.
struct StorageDetailView: View {
    struct Row: Identifiable { let id: String; let dirs: [URL]; var bytes: Int64 = 0; var count = 0 }
    @State private var rows: [Row] = []
    @State private var ask: Row?
    @State private var askAll = false

    static func kinds() -> [Row] {
        let fm = FileManager.default
        let sup = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let tmp = fm.temporaryDirectory
        return [
            Row(id: "文档目录", dirs: [fm.urls(for: .documentDirectory, in: .userDomainMask)[0]]),
            Row(id: "海报缓存", dirs: [PosterCache.dir]),
            Row(id: "图片缓存", dirs: [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]]),
            Row(id: "MV 缩略图", dirs: [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("mvthumbs")]),
            Row(id: "视频缓存", dirs: [tmp]),
            Row(id: "字幕缓存", dirs: [tmp.appendingPathComponent("subs")]),
            Row(id: "数据请求缓存", dirs: [sup.appendingPathComponent("tmdb-cache.json"), sup.appendingPathComponent("scan"), sup.appendingPathComponent("zh-names.json"), AudioProbe.file]),
            Row(id: "离线下载", dirs: [sup.appendingPathComponent("Downloads")]),
            // 1.23.188 有声书单独的本机缓存（音乐的在音乐页「本机缓存」里清）
            Row(id: "有声书本机缓存", dirs: [AudiobookStore.offlineDir]),
            Row(id: "刮削日志", dirs: [sup.appendingPathComponent("logs")]),
            Row(id: "AI 字幕模型", dirs: [sup.appendingPathComponent("Models")]),
            // 1.23.185 阅读单独的缓存
            Row(id: "阅读封面", dirs: [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-covers")]),
            Row(id: "阅读文件缓存", dirs: [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-files")]),
            Row(id: "阅读翻译缓存", dirs: [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-translate")]),
            // 1.23.193 漫画 Bangumi 封面图（信息本身在 Application Support/Reading/meta.json，不算缓存）
            // 1.23.198 阅读的全部缓存一次清（文件、封面、在线封面、翻译、上色）；平时按 3 GB / 300 MB 上限自动清最久没用的
            Row(id: "清除阅读缓存", dirs: [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-files"), fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-covers"), fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-bgm"), fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-translate"), fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-colorize")]),
            Row(id: "阅读在线封面", dirs: [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-bgm")]),
            // 1.23.197 漫画 AI 上色后的页面
            Row(id: "漫画上色缓存", dirs: [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-colorize")]),
            // 1.23.256 墨与纸漫画：本机 ColorUNet-Manga / Real-ESRGAN 模型（不算缓存，「清理全部缓存」不删）和处理结果 JPEG
            Row(id: "漫画 AI 模型", dirs: [MYZModels.dir]),
            Row(id: "漫画 AI 处理缓存", dirs: [MYZAICache.dir, MYZAICache.legacyDir]),
            // 1.23.265 墨与纸漫画刮削结果（Bangumi / MangaUpdates / AniList / MangaDex 按源缓存 + 封面 JPEG）；清掉后会重新联网补全
            Row(id: "漫画元数据缓存", dirs: [MYZScraper.dir]),
            // 1.23.187 电子书朗读 Kokoro 离线人声（不算缓存，「清理全部缓存」不删）
            Row(id: "朗读人声模型", dirs: [sup.appendingPathComponent("Reading/tts")]),
            // 1.23.213 听书背景音乐、导入的阅读字体（不算缓存）
            // 1.23.219 阅读元数据在线请求缓存（AniList / Open Library / Google Books）
            Row(id: "阅读元数据缓存", dirs: [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-net")]),
            Row(id: "歌手与专辑简介", dirs: [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("music-bio")]),
            // 1.23.252 补 音乐封面 / 歌手照（网络图缩好的 512px 和 1200px JPEG）+ 背景模糊小图
            Row(id: "音乐封面缓存", dirs: [ArtworkManager.dir, fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("music-blur")]),
            Row(id: "听书背景音乐", dirs: [sup.appendingPathComponent("Reading/listen-bgm")]),
            Row(id: "阅读导入字体", dirs: [sup.appendingPathComponent("Reading/fonts")]),
            // 1.23.247 环境音按需下载的声音（不算缓存，「清理全部缓存」不删）
            Row(id: "环境音下载", dirs: [JingDownloads.dir]),
        ]
    }
    private static let cacheKinds: Set<String> = ["海报缓存", "图片缓存", "MV 缩略图", "视频缓存", "字幕缓存", "数据请求缓存", "阅读封面", "阅读文件缓存", "阅读翻译缓存", "阅读在线封面", "漫画上色缓存", "漫画 AI 处理缓存", "漫画元数据缓存", "阅读元数据缓存", "歌手与专辑简介", "音乐封面缓存"]
    /// 图片缓存（整个 Caches）里不算、不清这些自己有一行的目录
    private static let ownRows: Set<String> = ["reading-covers", "reading-files", "reading-translate", "reading-bgm", "reading-colorize", "music-artwork", "music-blur", "myz-models", "myz-ai", "myz-scrape", "colorized"]
    private func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    // 703 按 696 子页骨架（背景随主页 videoHomeBackdrop685），真实测量/单项清理/清理全部全保留
    var body: some View {
        SubpageScaffold696(title: "存储与缓存") {
            Card684 {
                if rows.isEmpty {
                    PlainRow687(title: "正在测量…") { ProgressView().tint(.green) }
                } else {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { idx, r in
                        if idx > 0 { CardDivider687() }
                        PlainRow687(title: r.id) {
                            Text(fmt(r.bytes))
                                .font(.system(size: 17).monospacedDigit())
                                .foregroundStyle(.primary.opacity(0.6))
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { ask = r }
                        .onLongPressGesture { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); ask = r }
                    }
                }
            }
            .padding(.top, 8)
            Caption687("长按或点按某一项可单独清理。")

            Card684 {
                Button(role: .destructive) { askAll = true } label: {
                    Text("清理全部缓存")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 16)
            Caption687("清理海报、图片、音乐封面、视频、字幕、阅读和数据请求缓存（清掉海报后首页会重新下载）；文档、下载和 AI 模型不受影响。")
        }
        .task { await measure() }
        .alert("要清理 \(ask?.id ?? "") 吗？", isPresented: Binding(get: { ask != nil }, set: { if !$0 { ask = nil } })) {
            Button("取消", role: .cancel) { ask = nil }
            Button("清理", role: .destructive) { if let r = ask { clear([r]) }; ask = nil }
        } message: {
            if ask?.id == "文档目录" { Text("会删除导入到本机文档目录的文件。") }
            else if ask?.id == "离线下载" { Text("已下载的视频会被删除。") }
            else if ask?.id == "有声书本机缓存" { Text("缓存到本机的有声书章节会被删除，以后播放改为在线读取。") }
            else if ask?.id == "漫画 AI 模型" { Text("删除漫画上色和画质增强模型（约 80 MB），下次在阅读器打开对应开关时重新下载。") }
            else if ask?.id == "朗读人声模型" { Text("删除 Kokoro 人声模型（含下载了一半的包），电子书朗读改用系统语音；以后可在朗读设置里重新下载（约 348 MB）。") }
        }
        .alert("要清理全部缓存吗？", isPresented: $askAll) {
            Button("取消", role: .cancel) {}
            Button("清理", role: .destructive) { clear(rows.filter { Self.cacheKinds.contains($0.id) }) }
        }
    }

    private func clear(_ list: [Row]) {
        let fm = FileManager.default
        for r in list {
            if r.id == "图片缓存" { URLCache.shared.removeAllCachedResponses() }
            if r.id == "海报缓存" { PosterCache.clearDisk(); PosterCache.shared.clearMemory(); ScrapeFailures.shared.reset(); continue }
            if r.id == "阅读封面" { ReadingCovers.clearMemory() }
            if r.id == "音乐封面缓存" { ArtworkManager.clearMemory() }
            if r.id == "阅读在线封面" { BgmImages.clearMemory() }
            if r.id == "清除阅读缓存" { ReadingCovers.clearMemory(); BgmImages.clearMemory(); ReadingCache.clearAll(); continue }
            if r.id == "朗读人声模型" { ReadingKokoro.shared.deleteModel(); continue }
            if r.id == "漫画 AI 模型" { for m in MYZModel.allCases { MYZModels.shared.delete(m) }; continue }
            if r.id == "漫画 AI 处理缓存" { MYZAICache.clear(); continue }
            if r.id == "漫画元数据缓存" { MYZScraper.shared.clearAll(); continue }
            for d in r.dirs {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: d.path, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    // 图片缓存 = Caches minus the poster folder, which has its own row
                    for u in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent != PosterCache.dir.lastPathComponent && !(r.id == "图片缓存" && Self.ownRows.contains(u.lastPathComponent)) { try? fm.removeItem(at: u) }
                } else { try? fm.removeItem(at: d) }
            }
        }
        if list.contains(where: { $0.id == "有声书本机缓存" }) { MusicOffline.shared.reindex() }
        Task { await measure() }
    }

    private func measure() async {
        rows = await Task.detached(priority: .utility) { () -> [Row] in
            let fm = FileManager.default
            func size(_ u: URL) -> (Int64, Int) {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { return (0, 0) }
                if !isDir.boolValue {
                    let v = try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
                    return (Int64(v?.totalFileAllocatedSize ?? 0), 1)
                }
                var t: Int64 = 0, n = 0
                guard let e = fm.enumerator(at: u, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]) else { return (0, 0) }
                for case let f as URL in e {
                    let v = try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
                    if v?.isRegularFile == true { t += Int64(v?.totalFileAllocatedSize ?? 0); n += 1 }
                }
                return (t, n)
            }
            var out = StorageDetailView.kinds()
            let subs = size(fm.temporaryDirectory.appendingPathComponent("subs")).0
            let posters = size(PosterCache.dir)
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            let readCovers = size(caches.appendingPathComponent("reading-covers")), readFiles = size(caches.appendingPathComponent("reading-files"))
            let readBgm = size(caches.appendingPathComponent("reading-bgm")), readTr = size(caches.appendingPathComponent("reading-translate")), readCol = size(caches.appendingPathComponent("reading-colorize"))
            let musicArt = size(caches.appendingPathComponent("music-artwork")), musicBlur = size(caches.appendingPathComponent("music-blur"))
            let myzModels = size(caches.appendingPathComponent("myz-models")), myzAI = size(caches.appendingPathComponent("myz-ai")), myzOld = size(caches.appendingPathComponent("colorized")), myzScrape = size(caches.appendingPathComponent("myz-scrape"))
            for i in out.indices {
                for d in out[i].dirs { let (b, n) = size(d); out[i].bytes += b; out[i].count += n }
                if out[i].id == "视频缓存" { out[i].bytes = max(0, out[i].bytes - subs) }
                if out[i].id == "图片缓存" {
                    let own: [(Int64, Int)] = [posters, readCovers, readFiles, readBgm, readTr, readCol, musicArt, musicBlur, myzModels, myzAI, myzOld, myzScrape]
                    let ownBytes: Int64 = own.reduce(Int64(0)) { $0 + $1.0 }
                    let ownCount: Int = own.reduce(0) { $0 + $1.1 }
                    out[i].bytes = max(0, out[i].bytes - ownBytes)
                    out[i].count = max(0, out[i].count - ownCount)
                }
            }
            return out
        }.value
    }
}


// MARK: - 699 多设备同步（按用户 SwiftUI，骨架 SubpageScaffold696 背景随主页，真实功能全保留）

struct SyncSettingsView: View {
    @ObservedObject private var sync = LibrarySync.shared
    @ObservedObject private var sources = SourceStore.shared
    @State private var busy = false
    @State private var resolved = false

    private var primaryLabel699: String {
        if sync.primaryChoice.isEmpty {
            return "自动（\(sync.primary?.name ?? "无可写网盘")）"
        }
        return sync.writableSources.first { SyncDrive.identity($0) == sync.primaryChoice }?.name
            ?? "自动（\(sync.primary?.name ?? "无可写网盘")）"
    }

    var body: some View {
        SubpageScaffold696(title: "多设备同步") {
            Card684 {
                PlainToggleRow687(title: "在网盘里保存片库快照", isOn: $sync.enabled)
            }
            .padding(.top, 8)
            Caption687("刮削结果存在网盘根目录的 .harkplayer 里，另一台设备登录同一账号时直接读取，不用再全盘扫描。")

            Card684 {
                NavigationLink { SupportedDrivesView699() } label: {
                    PlainRow687(title: "支持的网盘与写入间隔") { chevron699 }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 12)

            Group {
                SectionHeader684("播放记录")
                Card684 {
                    PlainRow687(title: "主盘") {
                        Menu {
                            Picker("主盘", selection: $sync.primaryChoice) {
                                Text("自动（\(sync.primary?.name ?? "无可写网盘")）").tag("")
                                ForEach(sync.writableSources) { s in
                                    if let id = SyncDrive.identity(s) { Text(s.name).tag(id) }
                                }
                            }
                        } label: { MenuValue684(primaryLabel699) }
                    }
                    CardDivider687()
                    Button {
                        busy = true
                        Task { await sync.syncNow(); busy = false }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("立即同步")
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(.green)
                                Text(busy ? "正在同步…" : (sync.status.isEmpty ? "还没有同步记录" : sync.status))
                                    .font(.system(size: 13))
                                    .foregroundStyle(.primary.opacity(0.45))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            Spacer()
                            if busy { ProgressView().tint(.green) }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
                Caption687("播放进度、收藏、待看和已看只存在主盘里的一个小文件，按更新时间取新。")
            }
            .disabled(!sync.enabled)
            .opacity(sync.enabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.2), value: sync.enabled)
        }
        .id(resolved)
        .task { await CloudSync.resolve(); resolved = true }
    }

    private var chevron699: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.primary.opacity(0.35))
    }
}

// MARK: - 699 支持的网盘（二级页，间隔与 LibrarySync.writeGap 真实口径一致）
struct SupportedDrivesView699: View {
    private let rows699: [(String, String)] = [
        ("115 网盘", "≥ 10 分钟"),
        ("阿里云盘", "≥ 5 分钟"), ("百度网盘", "≥ 5 分钟"), ("123 云盘", "≥ 5 分钟"),
        ("OneDrive", "≥ 5 分钟"), ("Dropbox", "≥ 5 分钟"), ("Box", "≥ 5 分钟"),
        ("pCloud", "≥ 5 分钟"), ("Yandex", "≥ 5 分钟"),
        ("CloudDrive2", "≥ 3 分钟"), ("WebDAV", "≥ 3 分钟"), ("SMB", "≥ 3 分钟"),
    ]

    var body: some View {
        SubpageScaffold696(title: "支持的网盘") {
            SectionHeader684("可写入快照 · 写入间隔")
            Card684 {
                ForEach(Array(rows699.enumerated()), id: \.offset) { i, r in
                    if i > 0 { CardDivider687() }
                    PlainRow687(title: r.0) {
                        Text(r.1).foregroundStyle(.primary.opacity(0.5))
                    }
                }
            }
            Caption687("夸克、光鸭、Emby、Jellyfin 和分享链接只存本机。阿里云盘需要重新扫码登录一次，才能获得写入权限。")
        }
    }
}
