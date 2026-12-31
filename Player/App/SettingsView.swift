import SwiftUI
import UniformTypeIdentifiers

// MARK: - 783 设置主页（按用户 SettingsView 代码，真实数据/入口全保留）
struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var library: LibraryStore
    @State private var tmdbStatus: String?
    @State private var testing = false
    enum Page: Hashable, Identifiable { case play, av, control, ai; var id: Self { self } }
    enum Dest: Hashable, Identifiable {
        case storage, library, metadata, collections, danmaku, sync, downloads, diagnostics
        var id: Self { self }
    }
    @State private var page: Page?
    @State private var dest: Dest?
    @ObservedObject private var fsync890 = FSyncBridge890.shared.engine   // 890 多设备同步行 iCloud 状态小字
    @ObservedObject private var downloads933 = DownloadStore.shared   // 933 下载管理行排队/下载中提示
    @AppStorage(MetaSource.key) private var metaSource = "tmdb"
    @AppStorage("scan.low115") private var low115 = true

    private var fileCount: Int { library.items.reduce(0) { $0 + $1.files.count } }
    private var apiKeyTail: String? {
        let k = settings.tmdbKey.trimmingCharacters(in: .whitespaces)
        return k.isEmpty ? nil : String(k.suffix(4))
    }
    private var version: String {
        "版本 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0") · VLCKit 3.6 (FFmpeg)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("设置")
                        .font(.system(size: SettingsMetrics.largeTitleSize, weight: .bold))
                        .padding(.horizontal, 20)
                        .padding(.top, 8)

                    Button { dest = .storage } label: { StorageCard() }
                        .buttonStyle(.plain)
                    experienceTiles
                    sourceCards

                    SettingsSection(title: "TMDB",
                                    footer: "在 themoviedb.org › 设置 › API 免费申请，Key 只保存在本机钥匙串。") {
                        SettingsPickerRow(icon: ("character.bubble.fill", .pink), title: "资料语言",
                                          selection: $settings.tmdbLanguage,
                                          options: [("zh-CN", "简体中文"), ("zh-TW", "繁體中文"), ("en-US", "English"), ("ja-JP", "日本語")])
                        HStack(spacing: 12) {
                            SettingsIcon(symbol: "key.fill", color: .yellow)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("API Key").font(.system(size: SettingsMetrics.titleSize))
                                Text(apiKeyTail.map { "已保存 · ••••\($0)" } ?? "未设置")
                                    .font(.system(size: SettingsMetrics.subtitleSize)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            SecureField("Key 或 Token", text: $settings.tmdbKey).tint(.textSelection833)
                                .font(.system(size: SettingsMetrics.valueSize))
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 130)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        .padding(.horizontal, SettingsMetrics.hPadding)
                        .frame(minHeight: SettingsMetrics.rowHeightWithSubtitle)
                        SettingsNavRow(icon: ("arrow.left.arrow.right", .teal), title: "测试连接",
                                       value: testing ? "测试中…" : nil) {
                            guard !testing else { return }   // 933 测试中连点不叠请求
                            Task {
                                testing = true
                                do { try await TMDB.test(); tmdbStatus = "✅ Key 可用" } catch { tmdbStatus = "❌ \(error.localizedDescription)" }
                                testing = false
                            }
                        }
                        if let tmdbStatus {
                            Text(tmdbStatus)
                                .font(.system(size: SettingsMetrics.footerSize)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, SettingsMetrics.hPadding).padding(.vertical, 10)
                        }
                    }

                    SettingsSection(title: "资料") {
                        SettingsNavRow(icon: ("square.stack.3d.up.fill", .green), title: "资源库",
                                       subtitle: "\(library.items.count.formatted()) 部影片 · \(library.folders.count) 个文件夹") { dest = .library }
                        SettingsNavRow(icon: ("photo.fill", .orange), title: "元数据和封面") { dest = .metadata }
                        SettingsNavRow(icon: ("rectangle.on.rectangle", .purple), title: "系列与版本") { dest = .collections }
                        SettingsNavRow(icon: ("text.bubble.fill", .cyan), title: "弹幕") { dest = .danmaku }
                        SettingsNavRow(icon: ("arrow.triangle.2.circlepath", .blue), title: "多设备同步",
                                       subtitle: fsync890.errorMessage.map { "同步出错：\($0)" }
                                           ?? (fsync890.isSyncing ? "同步中…" : nil),
                                       value: fsync890.isSyncing ? "同步中" : (fsync890.errorMessage != nil ? "出错" : (fsync890.isConnected ? "iCloud" : nil))) { dest = .sync }
                    }

                    SettingsSection(title: "媒体库 · \(library.items.count.formatted()) 部影片 · \(fileCount.formatted()) 个文件") {
                        SettingsRowLayout(icon: ("clock.fill", .blue), title: "自动扫描", subtitle: "不含 115") {
                            AutoScanPicker()
                        }
                        SettingsToggleRow(icon: ("checkmark.shield.fill", .teal), title: "115 低频扫描",
                                          subtitle: "降低风控", isOn: $low115)
                        SettingsNavRow(icon: ("arrow.down", .indigo), title: "下载管理",
                                       subtitle: downloads933.lastError ?? downloads933.lastNotice933,
                                       value: downloads933.progress.isEmpty ? nil
                                           : (downloads933.queuedCount933 > 0
                                              ? "下载中 \(downloads933.activeCount933) · 排队 \(downloads933.queuedCount933)"
                                              : "下载中 \(downloads933.activeCount933)")) { dest = .downloads }
                        SettingsNavRow(icon: ("stethoscope", .red), title: "扫描诊断") { dest = .diagnostics }
                        SettingsNavRow(icon: ("arrow.uturn.backward", .gray), title: "恢复已移除",
                                       subtitle: library.scanning ? "正在扫描，恢复后扫完自动接着扫" : nil,
                                       value: library.removedCount > 0 ? "\(library.removedCount)" : nil) {
                            library.restoreRemoved()
                            Task { await library.scan(force: false) }
                        }
                        SettingsDestructiveRow(title: library.scanning ? "完整重新扫描（扫描中…）" : "完整重新扫描…",
                                               subtitle: library.scanning
                                                   ? (library.live.line ?? "正在扫描，扫完才能再扫")
                                                   : library.lastResult,
                                               disabled: library.scanning,
                                               confirmTitle: "完整重新扫描？",
                                               confirmMessage: "会重新列出全部来源并核对影片，片库大时需要一些时间。") {
                            Task { await library.scan(force: true, manual: true) }
                        }
                        .padding(.leading, 42)
                    }

                    SettingsSection(title: "关于 Hark 影音", dividerInset: 16) {
                        SettingsRowLayout(title: version) { EmptyView() }
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.bottom, SettingsMetrics.bottomInset)
                .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 iPad 设置主页封顶800居中（842 不超屏宽），手机不变
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .whitePage758()
            .dynamicTypeSize(.large)   // 822 字号锁定：主页原漏挂，系统大字号下整页字巨大（子页壳 SettingsPage 原已有）
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $page) { p in
                switch p {
                case .play: PlaybackSettingsPage()
                case .av: SubtitleSettingsPage()
                case .control: ControlSettingsPage()
                case .ai: AISettingsPage()
                }
            }
            .navigationDestination(item: $dest) { d in
                switch d {
                case .storage: StorageDetailView()
                case .library: LibraryManageView()
                case .metadata: MetadataSettingsView()
                case .collections: SeriesVersionSettingsView()
                case .danmaku: DanmakuSettingsView()
                case .sync: SyncSettingsView()
                case .downloads: DownloadsView()
                case .diagnostics: ScanDiagnosticsView()
                }
            }
        }
    }

    private var experienceTiles: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("播放体验")
                .font(.system(size: SettingsMetrics.headerSize, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, SettingsMetrics.hPadding + 16)
            HStack(spacing: 9) {
                tile("播放", "play.fill", .purple, .play)
                tile("音画", "photo.fill", .orange, .av)
                tile("操控", "hand.point.up.fill", .indigo, .control)
                tile("AI 字幕", "captions.bubble.fill", .cyan, .ai)
            }
            .padding(.horizontal, SettingsMetrics.hPadding)
        }
    }

    private func tile(_ title: String, _ symbol: String, _ color: Color, _ p: Page) -> some View {
        Button { page = p } label: {
            VStack(spacing: 7) {
                SettingsIcon(symbol: symbol, color: color)
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 78)   // 842 播放体验格缩小
            .background(SettingsMetrics.cardFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var sourceCards: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("刮削源")
                .font(.system(size: SettingsMetrics.headerSize, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, SettingsMetrics.hPadding + 16)
            HStack(spacing: 10) {
                sourceCard(isDouban: false, badge: "TMDB",
                           badgeFg: Color(red: 0.004, green: 0.824, blue: 0.467),
                           badgeBg: Color(red: 0.05, green: 0.145, blue: 0.247), detail: "海报 · 评分 · 简介")
                sourceCard(isDouban: true, badge: "豆瓣", badgeFg: .white,
                           badgeBg: Color(red: 0.15, green: 0.50, blue: 0.20), detail: "TMDB 海报\n豆瓣评分与简介")   // 810 豆瓣绿加深
            }
            .padding(.horizontal, SettingsMetrics.hPadding)
            if library.doubanRunning {
                Text("正在补全豆瓣资料，还剩约 \(library.doubanLeft933) 部…")
                    .font(.system(size: SettingsMetrics.footerSize))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, SettingsMetrics.hPadding + 16)
            }
            Text("选豆瓣时，海报、分类和剧集仍来自 TMDB，评分和简介换成豆瓣的，找不到时沿用 TMDB。后台会逐部查豆瓣资料，豆瓣类型含「同性」的会归到 BL。")
                .font(.system(size: SettingsMetrics.footerSize))
                .foregroundStyle(.secondary)
                .padding(.horizontal, SettingsMetrics.hPadding + 16)
        }
    }

    private func sourceCard(isDouban: Bool, badge: String, badgeFg: Color, badgeBg: Color, detail: String) -> some View {
        let on = isDouban ? metaSource == "douban" : metaSource != "douban"
        return Button {
            if isDouban, on, library.doubanRunning { return }   // 933 补全中连点不叠任务，状态看下方提示
            withAnimation(.snappy) { metaSource = isDouban ? "douban" : "tmdb" }
            if isDouban { Task { await library.enrichDouban() } }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(badge)
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(badgeFg)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(badgeBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Spacer()
                    if on {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.primary)
                    } else {
                        Circle().strokeBorder(Color(.systemGray3), lineWidth: 1.5)
                            .frame(width: 22, height: 22)
                    }
                }
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(13)
            .frame(height: 92)
            .background(on ? Color(.systemBackground) : SettingsMetrics.cardFill,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(on ? Color.primary : .clear, lineWidth: 1.5)
            )
            .shadow(color: .black.opacity(on ? 0.06 : 0), radius: 7, y: 4)
        }
        .buttonStyle(.plain)
    }
}

struct SectionHeader684: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: SettingsMetrics.headerSize, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, SettingsMetrics.hPadding + 16)
            .padding(.bottom, 8)
    }
}

struct Card684<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(SettingsMetrics.cardFill, in: RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
            .padding(.horizontal, SettingsMetrics.hPadding)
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
        SettingsRowLayout(icon: (icon, tint), title: title, subtitle: subtitle) { trailing }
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
        .font(.system(size: SettingsMetrics.valueSize))
        .foregroundStyle(.secondary)
    }
}

struct Divider684: View {
    var body: some View {
        Rectangle().fill(.black.opacity(0.12)).frame(height: 0.5)
            .padding(.leading, 58)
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

// MARK: - 播放设置页（784 SettingsKit 外壳/分组，真实开关/内核/日志全保留）
struct PlaybackSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @State private var mpvCrashed = MPVGuard.crashed
    @AppStorage("play.autoNext") private var autoNext = true
    @AppStorage("boot.video") private var bootVideo = true
    @AppStorage("play.skipIntro") private var skipIntro = false
    @AppStorage("play.onlineSegments") private var onlineSegs = true
    @AppStorage("play.skipCredits") private var skipCredits = false
    @AppStorage("play.skipPreview") private var skipPreview = false

    var body: some View {
        SettingsPage(title: "播放") {
            SettingsSection(title: "播放习惯", footer: "播放时右上角「片头片尾」按钮可把当前位置标为片头结束或片尾开始，整部剧通用。没开自动跳过时，到片头会显示「跳过片头」按钮。", dividerInset: 16) {
                PlainToggleRow687(title: "自动播放下一集", subtitle: "剧集结束后继续下一集", isOn: $autoNext)
                PlainToggleRow687(title: "记忆播放进度", subtitle: "下次从离开的位置继续", isOn: $settings.resumePlayback)
                PlainToggleRow687(title: "自动跳过片头和回顾", subtitle: "按在线匹配或手动标记的时间跳过，手动修正优先", isOn: $skipIntro)
                PlainToggleRow687(title: "在线匹配片头片尾", subtitle: "使用 TheIntroDB，需要影片已刮削到 TMDB", isOn: $onlineSegs)
                PlainToggleRow687(title: "自动跳过片尾", subtitle: "按片尾区间跳过，保留已识别的彩蛋", isOn: $skipCredits)
                PlainToggleRow687(title: "自动跳过预告", subtitle: "仅在匹配到可靠时间时自动跳过", isOn: $skipPreview)
                PlainToggleRow687(title: "开机动画", subtitle: "冷启动海报墙落位动画，轻点可跳过", isOn: $bootVideo)
            }

            SettingsSection(title: "播放内核", dividerInset: 16) {
                PlainToggleRow687(title: "MP4/MOV 用苹果原生内核", isOn: $settings.nativeEngine)
                PlainToggleRow687(title: "MKV 重封装给原生内核",
                                  subtitle: "实验：杜比视界 / 全景声走苹果原生，内封字幕暂不显示；失败自动换 VLC/MPV",
                                  isOn: $settings.nativeRemux)
                    .disabled(!settings.nativeEngine)
                    .opacity(settings.nativeEngine ? 1 : 0.45)
                PlainRow687(title: "MKV 等格式播放内核") {
                    Menu {
                        ForEach(EngineKind.allCases, id: \.self) { v in
                            Button(v.label) { settings.mkvEngine = v }
                        }
                    } label: { MenuValue684(settings.mkvEngine.label) }
                }
                if FileManager.default.fileExists(atPath: MPVLog.file.path) {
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
        }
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
                Text(title).font(.system(size: SettingsMetrics.titleSize)).foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: SettingsMetrics.subtitleSize))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .frame(minHeight: subtitle == nil ? SettingsMetrics.rowHeight : SettingsMetrics.rowHeightWithSubtitle)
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
            .font(.system(size: SettingsMetrics.footerSize))
            .foregroundStyle(.secondary)
            .padding(.horizontal, SettingsMetrics.hPadding + 16)
            .padding(.top, 8)
    }
}

// MARK: - 音画设置页（784 SettingsKit 外壳/分组，真实功能全保留）
struct SubtitleSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var style = SubtitleStyle.shared
    @AppStorage("av.fill") private var fill = 0
    @AppStorage("av.serverQuality") private var quality = 0
    @AppStorage("av.followVideo") private var followVideo = true
    @AppStorage("av.pip") private var pip = true
    @AppStorage("av.pipAuto") private var pipAuto = true
    @State private var showResetConfirm692 = false
    @State private var importing692 = false
    @State private var importBusy881 = false        // 881 后台多选导入中
    @State private var importHasFailure881 = false  // 881 反馈文案里含失败才标红
    @State private var importError692: String?

    private let swatches692: [Int] = [0xFFFFFF, 0xFFE14D, 0x8CFF9E, 0x7FD4FF, 0xD940F2, 0xFF8FC7]

    var body: some View {
        SettingsPage(title: "音画") {
            SettingsSection(title: "画面", dividerInset: 16) {
                PlainRow687(title: "默认画面", subtitle: "16:9 影片在手机上两端会留黑边；填充会裁掉上下") {
                    Menu {
                        ForEach([(0, "默认"), (1, "填充"), (2, "拉伸")], id: \.0) { v in
                            Button(v.1) { fill = v.0 }
                        }
                    } label: { MenuValue684(["默认", "填充", "拉伸"][max(0, min(2, fill))]) }
                }
                PlainToggleRow687(title: "跟随视频方向", subtitle: "竖屏视频竖着播放", isOn: $followVideo)
            }

            SettingsSection(title: "音频与串流", dividerInset: 16) {
                PlainToggleRow687(title: "杜比音轨兼容模式",
                                  subtitle: "TrueHD / E-AC3 多声道混成立体声，解决没声音",
                                  isOn: $settings.dolbyStereo)
                PlainRow687(title: "媒体服务器清晰度", subtitle: "Emby / Jellyfin。原画直接播放；其他清晰度由服务器转码") {
                    Menu {
                        ForEach([(0, "原画"), (20, "1080P 20M"), (10, "1080P 10M"), (4, "720P 4M"), (2, "480P 2M")], id: \.0) { v in
                            Button(v.1) { quality = v.0 }
                        }
                    } label: { MenuValue684(qualityLabel692) }
                }
            }

            SettingsSection(title: "画中画", footer: "画中画目前只支持 VLC / MPV 内核播放的视频（MKV 等）。苹果原生内核（MP4 / MOV / M4V）暂不支持。", dividerInset: 16) {   // 785 原说明与实现相反，改对
                PlainToggleRow687(title: "画中画", subtitle: "播放时可缩成小窗口", isOn: $pip)
                PlainToggleRow687(title: "回到桌面自动画中画", subtitle: "播放中上滑回到桌面，视频以小画面继续播放", isOn: $pipAuto)
                    .disabled(!pip)
                    .opacity(pip ? 1 : 0.4)
            }

            SettingsSection(title: "字幕", footer: "外挂字幕（.srt / .ass / .ssa / .vtt）会自动转为 UTF-8，GBK / Big5 编码也能正常显示。", dividerInset: 16) {
                PlainToggleRow687(title: "自动加载同名外挂字幕", isOn: $settings.autoSidecar)
                PlainRow687(title: "首选字幕语言") {
                    Menu {
                        ForEach([("zh", "中文"), ("en", "英文"), ("", "不自动选择")], id: \.0) { v in
                            Button(v.1) { settings.preferredSubLang = v.0 }
                        }
                    } label: { MenuValue684(langLabel692) }
                }
                PlainRow687(title: "内封文本字幕编码") {
                    Menu {
                        ForEach([("", "自动"), ("GB18030", "GB18030（简体）"), ("Big5", "Big5（繁体）"), ("UTF-8", "UTF-8")], id: \.0) { v in
                            Button(v.1) { settings.subtitleEncoding = v.0 }
                        }
                    } label: { MenuValue684(encodingLabel692) }
                }
                PlainToggleRow687(title: "没有字幕时自动在线搜索", isOn: $settings.autoOnlineSubtitle)
            }

            SettingsSection(title: "在线字幕", footer: "射手网：assrt.net 登录后在「用户面板」获取 Token；OpenSubtitles：opensubtitles.com › API Consumers 创建 Key。", dividerInset: 16) {
                KeyFieldRow692(title: "射手网", placeholder: "assrt.net API Token", text: $settings.assrtToken)
                KeyFieldRow692(title: "OpenSubtitles", placeholder: "API Key", text: $settings.openSubtitlesKey)
            }

            SectionHeader684("字幕样式")
            subtitlePreview692

            // 888 footer 与播放页样式编辑器共用同一份说明（ASS 缩放/图形字幕/塌缩/重建代价明说）
            SettingsSection(footer: SubtitleStyle.styleFooter888, dividerInset: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("字幕颜色").font(.system(size: SettingsMetrics.titleSize)).foregroundStyle(.primary)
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
                // 888 上限与播放页统一 300（旧设置页 200）
                SliderRow692(title: "字幕大小", value: $style.scale, range: SubtitleStyle.scaleRange888, step: 5) { "\(Int($0))%" }
                SegmentRow692(title: "粗细", options: SubtitleStyle.weightNames, selection: $style.weight)
                Text("播放内核粗细只有常规/粗两档（中粗=常规、特粗=粗）；四档只对 AI 字幕全生效")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.bottom, 8)
                SegmentRow692(title: "描边", options: SubtitleStyle.outlineNames, selection: $style.outline)
                PlainToggleRow687(title: "字幕背景", isOn: $style.background)
                if style.background {
                    SliderRow692(title: "背景不透明度", value: $style.backgroundOpacity, range: 0.1...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
                }
                // 888 设置页位置也标仅 MPV（旧版只播放页标，设置页像全内核有效）
                SliderRow692(title: "字幕位置（仅 MPV）", value: $style.position, range: 0...100, step: 1) {
                    $0 >= 99.5 ? "底部" : $0 <= 0.5 ? "顶部" : "\(Int($0))%"
                }
                PlainToggleRow687(title: "忽略字幕自带位置（仅 MPV）", isOn: $style.forcePosition)
                PlainRow687(title: "字体") {
                    Menu {
                        Button(SubtitleStyle.defaultFontLabel888) { style.font = "" }
                        ForEach(style.availableFonts, id: \.1) { f in
                            Button(f.0) { style.font = f.1 }
                        }
                    } label: { MenuValue684(fontLabel692) }
                }
                Button { importing692 = true } label: {
                    PlainRow687(title: "导入字体", subtitle: importBusy881 ? "导入中…" : ".ttf / .otf") {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary.opacity(0.35))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(importBusy881)
                if let importError692 {
                    // 881 多选逐个结果 + 当前生效字体；有失败标红，全成功用次级色
                    Text(importError692).font(.system(size: 13))
                        .foregroundStyle(importHasFailure881 ? .red : .secondary)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                }
                if let note = style.vlcNote888 {
                    // 888 VLC 重建状态/失败明说（播放中在设置里改样式也会触发重建）
                    Text(note).font(.system(size: 13)).foregroundStyle(.orange)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                }
            }

            SettingsSection(dividerInset: 16) {
                Button(role: .destructive) { showResetConfirm692 = true } label: {
                    Text("恢复默认样式")
                        .font(.system(size: SettingsMetrics.titleSize, weight: .medium))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.plain)
            }
        }
        .confirmationDialog("恢复默认字幕样式？", isPresented: $showResetConfirm692, titleVisibility: .visible) {
            Button("恢复默认", role: .destructive) { resetStyle692() }
            Button("取消", role: .cancel) {}
        }
        .fileImporter(isPresented: $importing692, allowedContentTypes: UTType.fontFiles, allowsMultipleSelection: true) { r in
            switch r {
            case .success(let urls):
                guard !urls.isEmpty, !importBusy881 else { return }
                importBusy881 = true
                importError692 = nil
                importHasFailure881 = false
                // 881 后台逐个导入，逐个结果明说，不再同步冻主线程/只留最后一个错误
                Task { @MainActor in
                    let out = await style.importFonts881(urls)
                    importError692 = out.message
                    importHasFailure881 = out.hasFailure
                    importBusy881 = false
                }
            case .failure(let e):
                // 881 用户取消静默（旧反馈保留）；真失败明说
                if !isSubtitleImportCancel881(e) {
                    importError692 = "导入失败：\(e.localizedDescription)"
                    importHasFailure881 = true
                }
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
        if style.font.isEmpty { return SubtitleStyle.defaultFontLabel888 }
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
        // 888 预览字号封顶（旧版 200% 起 36pt+ 塞 110pt 框被裁）、字体默认苹方与引擎一致
        let base = max(11.0, min(40.0, 16.0 * style.scale / 100))
        let f = style.previewFont888(size: base)
        let stroke = [0.0, 0.8, 1.5, 2.5][max(0, min(3, style.outline))]
        return ZStack(alignment: .init(horizontal: .center, vertical: .top)) {
            LinearGradient(colors: [Color(white: 0.28), .black], startPoint: .top, endPoint: .bottom)
            GeometryReader { g in
                Text("字幕预览 Subtitle Preview")
                    .font(f)
                    .foregroundStyle(style.swiftUIColor)
                    .shadow(color: .black, radius: stroke)
                    .shadow(color: .black, radius: stroke)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(style.background ? Color.black.opacity(style.backgroundOpacity) : .clear,
                                in: RoundedRectangle(cornerRadius: 4))
                    .frame(maxWidth: .infinity)
                    .position(x: g.size.width / 2,
                              y: max(20, min(g.size.height - 20, g.size.height * style.position / 100 - 12)))
            }
        }
        .frame(height: max(110.0, base * 3.0))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .animation(.easeOut(duration: 0.15), value: style.scale)
    }

    private func resetStyle692() {
        // 888 reset() 已含位置/忽略位置，与播放页恢复默认一致
        style.reset()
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
                Text(title).font(.system(size: SettingsMetrics.titleSize)).foregroundStyle(.primary)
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
            Text(title).font(.system(size: SettingsMetrics.titleSize)).foregroundStyle(.primary)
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
            Text(title).font(.system(size: SettingsMetrics.titleSize)).foregroundStyle(.primary)
                .frame(width: 120, alignment: .leading)
            SecureField("", text: $text, prompt: Text(placeholder).foregroundStyle(.primary.opacity(0.45))).tint(.textSelection833)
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

// MARK: - AI 字幕设置页（784 SettingsKit 外壳/分组，真实功能全保留）
struct AISettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @AppStorage("ai.enabled") private var aiOn = true
    @AppStorage("aitr.enabled") private var aiTrOn = true
    @State private var usage = AIUsage.rows

    var body: some View {
        SettingsPage(title: "AI 字幕") {
            SettingsSection(dividerInset: 16) { PlainToggleRow687(title: "启用 AI 字幕", isOn: $aiOn) }

            Group {
                SettingsSection(title: "语音转字幕 · Beta", footer: "识别音轨中的语音生成字幕，会占用额外内存。支持本机识别的语言在本机运行；不支持的语言音频可能发送到 Apple 服务器。播放时在字幕菜单里打开「AI 实时字幕」。", dividerInset: 16) {
                    PlainRow687(title: "影片原声语言") {
                        Menu {
                            ForEach(AILanguages.speech, id: \.0) { l in
                                Button(l.1) { settings.aiSpeechLocale = l.0 }
                            }
                        } label: { MenuValue684(speechName694) }
                    }
                    PlainToggleRow687(title: "用系统翻译翻成目标语言", isOn: $settings.aiTranslate)
                    PlainToggleRow687(title: "同时显示原文", isOn: $settings.aiShowOriginal)
                        .disabled(!settings.aiTranslate)
                        .opacity(settings.aiTranslate ? 1 : 0.4)
                }

                SettingsSection(title: "字幕翻译", dividerInset: 16) {
                    HStack {
                        Text("翻译方式").font(.system(size: SettingsMetrics.titleSize)).foregroundStyle(.primary)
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
                    SettingsSection(title: "系统翻译", footer: "使用 iPhone 自带的「翻译」，语言包下载后可离线使用。", dividerInset: 16) {
                        PlainRow687(title: "翻译成") {
                            Menu {
                                ForEach(AILanguages.targets, id: \.0) { l in
                                    Button(l.1) { settings.translateTarget = l.0 }
                                }
                            } label: { MenuValue684(targetName694) }
                        }
                        PlainToggleRow687(title: "保留原文（双语）", isOn: $settings.bilingualSubs)
                    }
                }

                SettingsSection(title: "翻译用量", footer: "记录这台设备用于字幕翻译的累计 token 用量，仅供参考。实际费用以服务商账单为准。", dividerInset: 16) {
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
                            PlainRow687(title: r.model,
                                        subtitle: "输入 \(r.input.formatted()) · 输出 \(r.output.formatted()) · \(r.calls) 次") {
                                Text("\((r.input + r.output).formatted()) tokens")
                                    .font(.system(size: SettingsMetrics.valueSize).monospacedDigit())
                                    .foregroundStyle(.primary.opacity(0.6))
                            }
                        }
                        Button(role: .destructive) { AIUsage.reset(); usage = [] } label: {
                            Text("清零").foregroundStyle(.red)
                                .frame(maxWidth: .infinity, minHeight: 52)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .disabled(!aiOn)
            .opacity(aiOn ? 1 : 0.4)
            .animation(.easeOut(duration: 0.2), value: aiOn)
            .animation(.easeInOut(duration: 0.25), value: aiTrOn)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { usage = AIUsage.rows }
    }

    private var speechName694: String {
        AILanguages.speech.first { $0.0 == settings.aiSpeechLocale }?.1 ?? settings.aiSpeechLocale
    }
    private var targetName694: String {
        AILanguages.targets.first { $0.0 == settings.translateTarget }?.1 ?? settings.translateTarget
    }
}

// MARK: - 操控设置页（784 SettingsKit 外壳/分组，真实功能全保留）
struct ControlSettingsPage: View {
    @AppStorage("ctl.followRotation") private var followRotation = false   // 785 默认关=保持以前实际的锁定横/竖轴；打开才跟随设备转
    @AppStorage("ctl.rotateButton") private var rotateButton = true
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
        SettingsPage(title: "操控") {
            // iPad 跟随系统旋转，这两项在 iPad 上不起作用，不显示
            if !Device.isPad {
                SettingsSection(title: "屏幕方向", dividerInset: 16) {
                    PlainToggleRow687(title: "跟随设备旋转", isOn: $followRotation)
                    PlainToggleRow687(title: "显示转屏按钮", subtitle: "只控制播放页右侧中间的转屏按钮；关掉后仍可在播放页「画面设置」里切换横竖屏", isOn: $rotateButton)   // 1017 M6 开关只管右中钮，画面设置转屏行兜底
                }
            }

            SettingsSection(title: "播放器按钮", dividerInset: 16) {
                NavigationLink { PlayerButtonsPage() } label: {
                    PlainRow687(title: "自定义按钮显示") { chevron693 }   // 1017 M7 原「自定义按钮顺序」名不副实（只能开关显隐、不能排序）
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                PlainToggleRow687(title: "快进与快退按钮", isOn: $seekButtons)
                PlainToggleRow687(title: "截图按钮", isOn: $shotButton)
                secondsRow693(title: "快进时长", value: $fwd, options: steps)
                secondsRow693(title: "快退时长", value: $back, options: steps)
                PlainRow687(title: "控制栏自动隐藏") {
                    Menu {
                        ForEach([2.0, 4.0, 6.0, 10.0], id: \.self) { v in
                            Button("\(Int(v)) 秒") { hideAfter = v }
                        }
                    } label: { MenuValue684("\(Int(hideAfter)) 秒") }
                }
            }

            SettingsSection(title: "手势操作", footer: "左半边上下滑调亮度，右半边调音量。双指张开填充屏幕，捏合恢复。", dividerInset: 16) {
                PlainRow687(title: "双击中间触发") {
                    Menu {
                        Button("播放 / 暂停") { dtCenter = "play" }
                        Button("无") { dtCenter = "none" }
                    } label: { MenuValue684(dtCenter == "play" ? "播放 / 暂停" : "无") }
                }
                PlainRow687(title: "双击两侧触发") {
                    Menu {
                        Button("快进 / 快退") { dtSides = "seek" }
                        Button("播放 / 暂停") { dtSides = "play" }
                        Button("无") { dtSides = "none" }
                    } label: { MenuValue684(dtSides == "seek" ? "快进 / 快退" : (dtSides == "play" ? "播放 / 暂停" : "无")) }
                }
                PlainToggleRow687(title: "全屏上下滑动调整音量和亮度", isOn: $swipeLevels)
                PlainToggleRow687(title: "双指缩放画面", isOn: $pinch)
                PlainToggleRow687(title: "锁定时允许长按和双击操作", isOn: $lockGestures)
            }

            SettingsSection(title: "倍速与快进", dividerInset: 16) {
                rateRow693(title: "默认播放速度", value: $defaultRate, options: [0.75, 1.0, 1.25, 1.5, 2.0])
                PlainToggleRow687(title: "长按快进", isOn: $longPress)
                Group {
                    rateRow693(title: "默认长按倍速", value: $longRate, options: [1.5, 2.0, 2.5, 3.0])
                    PlainToggleRow687(title: "快进时左右滑动调整速度", isOn: $longSlide)
                    PlainToggleRow687(title: "快进时向上滑动锁定", isOn: $longLock)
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
        }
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
    @AppStorage("ctl.btnSkipMarks") private var marks = true
    @AppStorage("ctl.btnSub") private var sub = true
    @AppStorage("ctl.btnAudio") private var audio = true
    @AppStorage("ctl.btnSpeed") private var speed = true
    var body: some View {
        SettingsPage(title: "播放器按钮") {
            SettingsSection(title: "播放器按钮", footer: "控制播放器中显示哪些按钮。", dividerInset: 16) {   // 1017 M7 footer 原「右上角」不准（字幕/音轨/倍速在右下）
                PlainToggleRow687(title: "跳过提示按钮", subtitle: "只控制片头/片尾出现时的「跳过」提示；不影响自动跳过，也不影响顶栏「跳过片头片尾」标记菜单", isOn: $marks)   // 1017 M7 原「片头片尾按钮」改名明说只管 pill
                PlainToggleRow687(title: "字幕按钮", isOn: $sub)
                PlainToggleRow687(title: "音轨按钮", isOn: $audio)
                PlainToggleRow687(title: "倍速按钮", isOn: $speed)
            }
        }
    }
}


/// Thumbnail-style card for picking the metadata source; white frame = selected.
// MARK: - 空间占用

struct StorageCard: View {
    struct Part: Identifiable { let id: String; let color: Color; var bytes: Int64 }
    // 850 空间占用结果缓存 5 分钟：原每次切到设置页都遍历整个沙盒算一遍
    private static var cache850: (at: Date, parts: [Part])?
    @State private var parts: [Part] = StorageCard.cache850?.parts ?? []

    private var total: Int64 { parts.reduce(0) { $0 + $1.bytes } }
    private func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("空间占用").font(.system(size: 14)).foregroundStyle(.secondary)
                Spacer()
                Text(parts.isEmpty ? "计算中…" : fmt(total)).font(.system(size: 20, weight: .bold)).foregroundStyle(.primary).monospacedDigit()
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
            .frame(height: 10)
            .background(Color(.systemGray5))
            // 842 根因：原六项一行 + fixedSize 不缩小，总宽超屏把整页 VStack 撑宽、卡片顶边；
            // 改三列两行网格，每项可截断，绝不撑宽。字号锁本身未失效（固定字号）。
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                GridItem(.flexible(), alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 6) {
                ForEach(parts) { p in
                    HStack(spacing: 5) {
                        Circle().fill(p.color).frame(width: 7, height: 7)
                        Text(p.id).font(.system(size: 11.5)).lineLimit(1)
                        Text(fmt(p.bytes)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                }
            }
        }
        .padding(18)
        .contentShape(Rectangle())
        .background(SettingsMetrics.cardFill, in: RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
        .padding(.horizontal, 16)
        .task { await measure() }
    }

    private func measure() async {
        if let c = Self.cache850, Date().timeIntervalSince(c.at) < 300 { parts = c.parts; return }
        let r = await Task.detached(priority: .utility) { () -> [Part] in
            let fm = FileManager.default
            func size(_ u: URL) -> Int64 {
                var t: Int64 = 0
                // 785 单个文件（library.json 等）enumerator 列不出自己，以前资源库少算这两个文件
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { return 0 }
                if !isDir.boolValue {
                    let v = try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
                    return Int64(v?.totalFileAllocatedSize ?? 0)
                }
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
            let other = max(0, all - video - images - downloads - ai - lib)
            return [Part(id: "视频", color: Color(red: 0.42, green: 0.40, blue: 0.95), bytes: video), Part(id: "图片", color: Color(red: 0.96, green: 0.60, blue: 0.26), bytes: images),
                    Part(id: "资源库", color: Color(red: 0.25, green: 0.52, blue: 0.98), bytes: lib), Part(id: "下载", color: Color(red: 0.30, green: 0.80, blue: 0.40), bytes: downloads),
                    Part(id: "AI 模型", color: Color(red: 0.35, green: 0.78, blue: 0.98), bytes: ai), Part(id: "其他", color: Color(white: 0.75), bytes: other)]   // 758 白底图例灰
        }.value
        Self.cache850 = (Date(), r)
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
    @State private var clearing933 = false   // 933 清理中禁用行/全部清理，防连点
    @State private var clearNote933: String?
    @ObservedObject private var kokoro933 = ReadingKokoro.shared   // 933 朗读模型下载入口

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
            Row(id: "清除阅读缓存（合计）", dirs: [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-files"), fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-covers"), fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-bgm"), fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-translate"), fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-colorize")]),   // 785 合计行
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
    // 785 补 mvthumbs / reading-net / music-bio：它们各有自己一行，以前漏了——
    // 图片缓存计数把它们重复算进去，清「图片缓存」还会顺手把这三家删掉
    private static let ownRows: Set<String> = ["reading-covers", "reading-files", "reading-translate", "reading-bgm", "reading-colorize", "music-artwork", "music-blur", "myz-models", "myz-ai", "myz-scrape", "colorized", "mvthumbs", "reading-net", "music-bio"]
    private func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    // 784 SettingsKit 外壳/分组，真实测量/单项清理/清理全部全保留
    var body: some View {
        SettingsPage(title: "存储与缓存") {
            SettingsSection(footer: "长按或点按某一项可单独清理。", dividerInset: 16) {
                if rows.isEmpty {
                    PlainRow687(title: "正在测量…") { ProgressView().tint(.green) }
                } else {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { idx, r in
                        PlainRow687(title: r.id, subtitle: r.id == "朗读人声模型" ? kokoroNote933 : nil) {
                            HStack(spacing: 10) {
                                if r.id == "朗读人声模型", !kokoro933.isReady {
                                    Button(kokoroButton933) { kokoro933.startDownload() }
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(.green)
                                        .disabled(kokoro933.phase == .downloading || kokoro933.phase == .extracting)
                                }
                                Text(fmt(r.bytes))
                                    .font(.system(size: SettingsMetrics.valueSize).monospacedDigit())
                                    .foregroundStyle(.primary.opacity(0.6))
                            }
                        }
                        .contentShape(Rectangle())
                        .opacity(clearing933 ? 0.5 : 1)
                        .onTapGesture { if !clearing933, !(r.id == "朗读人声模型" && !kokoro933.isReady && r.bytes == 0) { ask = r } }
                        .onLongPressGesture { if !clearing933 { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); ask = r } }
                    }
                    if let clearNote933 {
                        Text(clearNote933).font(.system(size: 13)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                }
            }

            SettingsSection(footer: "清理海报、图片、音乐封面、视频、字幕、阅读和数据请求缓存（清掉海报后首页会重新下载）；文档、下载和 AI 模型不受影响。", dividerInset: 16) {
                Button(role: .destructive) { askAll = true } label: {
                    Text(clearing933 ? "清理中…" : (rows.isEmpty ? "清理全部缓存（测量中…）" : "清理全部缓存"))
                        .font(.system(size: SettingsMetrics.titleSize, weight: .medium))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.plain)
                .disabled(clearing933 || rows.isEmpty)
                .opacity(clearing933 || rows.isEmpty ? 0.4 : 1)
            }
        }
        .task { kokoro933.refresh(); await measure() }
        .onChange(of: kokoro933.phase) { _, _ in Task { await measure() } }
        .alert("要清理 \(ask?.id ?? "") 吗？", isPresented: Binding(get: { ask != nil }, set: { if !$0 { ask = nil } })) {
            Button("取消", role: .cancel) { ask = nil }
            Button("清理", role: .destructive) { if let r = ask { clear([r]) }; ask = nil }
        } message: {
            if ask?.id == "文档目录" { Text("会删除导入到本机文档目录的文件。") }
            else if ask?.id == "离线下载" { Text("已下载的视频会被删除。") }
            else if ask?.id == "有声书本机缓存" { Text("缓存到本机的有声书章节会被删除，以后播放改为在线读取。") }
            else if ask?.id == "漫画 AI 模型" { Text("删除漫画上色和画质增强模型（约 80 MB），下次在阅读器打开对应开关时重新下载。") }
            else if ask?.id == "朗读人声模型" { Text("删除 Kokoro 人声模型（含下载了一半的包），电子书朗读改用系统语音；以后可回本页点「下载」重新下载（约 348 MB）。") }
        }
        .alert("要清理全部缓存吗？", isPresented: $askAll) {
            Button("取消", role: .cancel) {}
            Button("清理", role: .destructive) { clear(rows.filter { Self.cacheKinds.contains($0.id) }) }
        }
    }

    private var kokoroNote933: String? {
        switch kokoro933.phase {
        case .ready: return "已下载，电子书朗读可用"
        case .downloading:
            let pct = kokoro933.total > 0 ? Int(Double(kokoro933.received) / Double(kokoro933.total) * 100) : 0
            return "下载中 \(pct)%（\(fmt(kokoro933.received)) / \(fmt(kokoro933.total))）"
        case .extracting: return "解压中 \(Int(kokoro933.extractProgress * 100))%"
        case .paused: return "已暂停，已下 \(fmt(kokoro933.received))，点「继续下载」断点续传"
        case .failed(let m): return m
        case .none: return "未下载，点右侧「下载」获取离线人声（约 348 MB）"
        }
    }
    private var kokoroButton933: String {
        switch kokoro933.phase {
        case .downloading: return "下载中…"
        case .extracting: return "解压中…"
        case .paused: return "继续下载"
        case .failed: return "重试下载"
        default: return "下载"
        }
    }

    /// 933 清理：通用目录删除放后台，忙/失败明说（原主线程同步删+try? 吞错）
    private func clear(_ list: [Row]) {
        guard !clearing933 else { return }
        clearing933 = true
        clearNote933 = "正在清理…"
        Task {
            var failed933 = 0
            var generic933: [Row] = []
            for r in list {
                if r.id == "图片缓存" { URLCache.shared.removeAllCachedResponses() }
                if r.id == "海报缓存" { PosterCache.shared.clearMemory(); ScrapeFailures.shared.reset() }
                if r.id == "阅读封面" || r.id == "清除阅读缓存（合计）" { ReadingCovers.clearMemory() }
                if r.id == "音乐封面缓存" { ArtworkManager.clearMemory() }
                if r.id == "阅读在线封面" || r.id == "清除阅读缓存（合计）" { BgmImages.clearMemory() }
                switch r.id {
                case "朗读人声模型":
                    if kokoro933.phase == .extracting { failed933 += 1 } else { kokoro933.deleteModel() }
                case "漫画 AI 模型":
                    for m in MYZModel.allCases { MYZModels.shared.delete(m) }
                case "漫画 AI 处理缓存":
                    MYZAICache.clear()
                case "漫画元数据缓存":
                    MYZScraper.shared.clearAll()
                case "MV 缩略图":
                    MVThumbs.clear()
                default:
                    generic933.append(r)
                }
            }
            let ownRows933 = Self.ownRows
            let posterName933 = PosterCache.dir.lastPathComponent
            failed933 += await Task.detached(priority: .utility) { () -> Int in
                let fm = FileManager.default
                var failed = 0
                for r in generic933 {
                    for d in r.dirs {
                        var isDir: ObjCBool = false
                        guard fm.fileExists(atPath: d.path, isDirectory: &isDir) else { continue }
                        if isDir.boolValue {
                            for u in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []
                            where u.lastPathComponent != posterName933 && !(r.id == "图片缓存" && ownRows933.contains(u.lastPathComponent)) {
                                do { try fm.removeItem(at: u) } catch { failed += 1 }
                            }
                        } else {
                            do { try fm.removeItem(at: d) } catch { failed += 1 }
                        }
                    }
                }
                return failed
            }.value
            if list.contains(where: { $0.id == "有声书本机缓存" }) { MusicOffline.shared.reindex() }
            clearing933 = false
            clearNote933 = failed933 == 0 ? "清理完成" : "清理完成，\(failed933) 项没删掉（可能正在使用），稍后再试"
            await measure()
        }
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
            // 785 这三家各有自己一行，从图片缓存里减掉（以前漏减，重复计数）
            let mvThumbs = size(caches.appendingPathComponent("mvthumbs")), readNet = size(caches.appendingPathComponent("reading-net")), musicBio = size(caches.appendingPathComponent("music-bio"))
            for i in out.indices {
                for d in out[i].dirs { let (b, n) = size(d); out[i].bytes += b; out[i].count += n }
                if out[i].id == "视频缓存" { out[i].bytes = max(0, out[i].bytes - subs) }
                if out[i].id == "图片缓存" {
                    let own: [(Int64, Int)] = [posters, readCovers, readFiles, readBgm, readTr, readCol, musicArt, musicBlur, myzModels, myzAI, myzOld, myzScrape, mvThumbs, readNet, musicBio]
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


// MARK: - 多设备同步（890 FolderSync 引擎替换 874/875）

struct SyncSettingsView: View {
    var body: some View {
        SettingsPage(title: "多设备同步") {
            FSyncSettingsSection890()
        }
    }
}


// 786 rerun marker

// 791 rerun marker
