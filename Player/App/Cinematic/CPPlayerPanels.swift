import SwiftUI
import UIKit

// MARK: - 1.23.255 Phase3 面板（PlayerPanelView / EpisodeCarousel / EpisodeCard / 面板组件）
// 面板外观与组件（panelHeader / selectableRow / valueSlider / optionChips / infoRow / panelStyle）照 Phase3；
// 内容接 Hark 真实数据。Hark 有、Phase3 没有的功能用同一套行 / 按钮组件放进对应面板或「更多」。

// MARK: - 1.23.261 固定尺寸（所有面板只用这里的常量）

enum CPLayout {
    /// 播放页 ZStack 的坐标空间名（菜单锚点用）
    static let space = "cpScreen"

    /// 面板统一内边距 / 标题 / 副标题
    static let padding: CGFloat = 16
    static let titleSize: CGFloat = 17
    static let subtitleSize: CGFloat = 13
    static let headerSpacing: CGFloat = 12
    /// 菜单行与面板列表行的固定行高
    static let rowHeight: CGFloat = 56

    /// (a) 底部升起抽屉
    static let drawerRatioLandscape: CGFloat = 0.45
    static let drawerRatioPortrait: CGFloat = 0.50
    static let drawerSideInset: CGFloat = 16
    static let drawerCorner: CGFloat = 22

    /// (b) 锚定紧凑菜单
    static let menuWidth: CGFloat = 280
    static let speedMenuWidth: CGFloat = 150
    static let menuMaxHeight: CGFloat = 300
    static let menuMinHeight: CGFloat = 120
    static let menuCorner: CGFloat = 18
    static let menuGap: CGFloat = 8
    static let menuEdge: CGFloat = 12

    /// 选集缩略卡（16:9）
    static let episodeCardWidth: CGFloat = 140
    static let episodeCardHeight: CGFloat = 79
    static let episodeCardCorner: CGFloat = 8
    static let episodeCardSpacing: CGFloat = 12
    static let seasonTabHeight: CGFloat = 24
    /// 选集抽屉上方那条进度条与抽屉的间距
    static let timelineGap: CGFloat = 10

    static let speedOptions: [Float] = [2.0, 1.75, 1.5, 1.25, 1.0, 0.75, 0.5]

    static func drawerHeight(_ size: CGSize) -> CGFloat {
        (size.width > size.height ? drawerRatioLandscape : drawerRatioPortrait) * size.height
    }

    /// 播放页整页 ignoresSafeArea，抽屉 / 菜单自己避开灵动岛与 Home 条
    @MainActor static var safeInsets: UIEdgeInsets {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return (windows.first(where: \.isKeyWindow) ?? windows.first)?.safeAreaInsets ?? .zero
    }
}

/// 触发按钮在播放页里的位置，菜单从这里弹出
struct CPAnchorKey: PreferenceKey {
    static let defaultValue: [CPPlayerPanel: CGRect] = [:]
    static func reduce(value: inout [CPPlayerPanel: CGRect], nextValue: () -> [CPPlayerPanel: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    func cpMenuAnchor(_ panel: CPPlayerPanel) -> some View {
        background(GeometryReader { g in
            Color.clear.preference(key: CPAnchorKey.self, value: [panel: g.frame(in: .named(CPLayout.space))])
        })
    }
}

// MARK: Phase3 面板组件（尺寸改用 CPLayout）


/// 1.23.261 所有面板（抽屉 / 菜单）共用骨架：标题行固定在上，内容可滚动，可选固定底栏；内边距 16。
/// 外层容器（CPPlayerScreen）负责固定尺寸、毛玻璃底、圆角与出现方式。
/// 815 侧边面板内嵌旧面板内容时去掉自带标题行（容器已有标题/关闭），trailing 保留
private struct CPPanelBare815Key: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var cpPanelBare815: Bool {
        get { self[CPPanelBare815Key.self] }
        set { self[CPPanelBare815Key.self] = newValue }
    }
}

struct CPPanelPage<Content: View, Trailing: View, Footer: View>: View {
    let title: String
    let subtitle: String
    let onClose: () -> Void
    var spacing: CGFloat = 12
    @Environment(\.cpPanelBare815) private var bare815
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: CPLayout.headerSpacing) {
            if bare815 {
                HStack(spacing: 10) {
                    Spacer(minLength: 8)
                    trailing()
                }
            } else {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: CPLayout.titleSize, weight: .semibold)).lineLimit(1)
                    Text(subtitle).font(.system(size: CPLayout.subtitleSize)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                }
                Spacer(minLength: 8)
                trailing()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭面板")
                .hit44(5)
            }
            }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: spacing) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            footer()
        }
        .padding(bare815 ? 0 : CPLayout.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
    }
}

extension CPPanelPage where Trailing == EmptyView, Footer == EmptyView {
    init(title: String, subtitle: String, onClose: @escaping () -> Void, spacing: CGFloat = 12,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, subtitle: subtitle, onClose: onClose, spacing: spacing,
                  trailing: { EmptyView() }, content: content, footer: { EmptyView() })
    }
}

@MainActor
func cpSelectableRow(icon: String, title: String, detail: String, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .frame(width: 26)
                .foregroundStyle(.white.opacity(0.85))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                Text(detail).font(.system(size: CPLayout.subtitleSize)).foregroundStyle(.white.opacity(0.46)).lineLimit(1)
            }
            Spacer(minLength: 6)
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.3))
            }
        }
        .frame(height: CPLayout.rowHeight)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
}

@MainActor
func cpValueSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, valueText: String) -> some View {
    VStack(spacing: 3) {
        HStack {
            Text(title).font(.system(size: CPLayout.subtitleSize, weight: .medium))
            Spacer()
            Text(valueText).font(.system(size: CPLayout.subtitleSize, design: .rounded).monospacedDigit()).foregroundStyle(.white.opacity(0.55))
        }
        Slider(value: value, in: range).tint(.white)
    }
}

@MainActor
func cpOptionChips(_ options: [String], selection: Binding<String>) -> some View {
    HStack(spacing: 8) {
        ForEach(options, id: \.self) { option in
            Button { selection.wrappedValue = option } label: {
                Text(option)
                    .font(.system(size: CPLayout.subtitleSize, weight: .medium))
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(selection.wrappedValue == option ? Color.white.opacity(0.2) : Color.white.opacity(0.06), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(selection.wrappedValue == option ? 0.3 : 0.08), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }
}

@MainActor
func cpInfoRow(_ label: String, _ value: String) -> some View {
    HStack {
        Text(label).foregroundStyle(.white.opacity(0.5))
        Spacer()
        Text(value).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
    }
    .font(.system(size: CPLayout.subtitleSize))
    .frame(height: 24)
}

/// 抽屉里信息行：横屏自动并成 2–3 列，压低高度
@MainActor
func cpInfoGrid<C: View>(@ViewBuilder _ rows: () -> C) -> some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 28, alignment: .leading)], alignment: .leading, spacing: 6) {
        rows()
    }
}

@MainActor
func cpSectionLabel(_ text: String) -> some View {
    Text(text).font(.system(size: CPLayout.subtitleSize, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
}

@MainActor
func cpNote(_ text: String) -> some View {
    Text(text)
        .font(.system(size: 11))
        .foregroundStyle(.white.opacity(0.42))
        .fixedSize(horizontal: false, vertical: true)
}

// MARK: - PlayerPanelView

struct CPPanelView: View {
    @ObservedObject var vm: CPPlayerViewModel
    let panel: CPPlayerPanel
    /// 818 搜索词上提播放页，旋转/二级呈现返回不丢
    @Binding var subtitleSearch818: String
    @Binding var danmakuSearch818: String
    /// 820 搜索中心词/AI 草稿上提播放页，旋转不丢
    @Binding var danmakuCenterQuery820: String
    @Binding var subtitleCenterQuery820: String
    @Binding var aiDraft820: String

    @State private var selectedAspect = "自动"
    @AppStorage("ctl.shotButton") private var shotButton = true   // 785 操控设置「截图按钮」真接更多功能里的截图行

    var body: some View {
        Group {
            switch panel {
            case .episodes:
                CPEpisodeCarousel(vm: vm)
            case .source:
                sourcePanel
            case .subtitles:
                CPSubtitleSearchCenter(vm: vm, onClose: { vm.closePanel() }, query: $subtitleCenterQuery820)
            case .audio:
                audioPanel
            case .danmaku:
                CPDanmakuSearchCenter(vm: vm, store: vm.danmaku, onClose: { vm.closePanel() }, query: $danmakuCenterQuery820)
            case .display:
                displayPanel
            case .ai:
                CPAIWatchAssistant(vm: vm, onClose: { vm.closePanel() }, question: $aiDraft820)
            case .more:
                morePanel
            case .subtitleSettings:
                if let c = vm.controller {
                    CPSubtitleSettingsPanel(vm: vm, c: c, captioner: c.captioner, subtitleSearch: $subtitleSearch818)
                } else {
                    unavailablePanel("字幕", "当前内核（\(vm.backend.engineName)）只支持片源内封字幕，请在字幕搜索中心选择")
                }
            case .danmakuSettings:
                CPDanmakuSettingsPanel(vm: vm, store: vm.danmaku, danmakuSearch: $danmakuSearch818)
            case .speed:
                speedMenu
            }
        }
    }

    private func unavailablePanel(_ title: String, _ text: String) -> some View {
        CPPanelPage(title: title, subtitle: "未接入", onClose: { vm.closePanel() }) {
            cpNote(text)
            cpSelectableRow(icon: "magnifyingglass", title: "搜索字幕", detail: "字幕搜索中心", selected: false) {
                vm.togglePanel(.subtitles)
            }
            cpSelectableRow(icon: "waveform", title: "音轨选择", detail: "当前：\(vm.audioStatus)", selected: false) {
                vm.togglePanel(.audio)
            }
        }
    }

    /// 1.23.261 倍速：右侧窄竖列表（宽 150、行高 56）
    private var speedMenu: some View {
        CPPanelPage(title: "倍速", subtitle: String(format: "当前 %g×", Double(vm.playbackRate)), onClose: { vm.closePanel() }, spacing: 0) {
            ForEach(CPLayout.speedOptions, id: \.self) { rate in
                Button {
                    vm.setRate(rate)
                    vm.closePanel()
                } label: {
                    HStack(spacing: 8) {
                        Text(String(format: "%g×", Double(rate)))
                            .font(.system(size: 15, weight: abs(vm.playbackRate - rate) < 0.01 ? .semibold : .regular).monospacedDigit())
                        Spacer(minLength: 4)
                        if abs(vm.playbackRate - rate) < 0.01 {
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold))
                        }
                    }
                    .frame(height: CPLayout.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var sourcePanel: some View {
        CPPanelPage(title: "播放源信息", subtitle: "当前媒体流信息", onClose: { vm.closePanel() }) {
            cpInfoGrid {
                cpInfoRow("播放源", vm.sourceName)
                cpInfoRow("播放类型", vm.sourceType)
                cpInfoRow("播放内核", vm.backend.engineName)
                cpInfoRow("分辨率", vm.sourceResolution)
                cpInfoRow("视频编码", vm.sourceCodec)
                if let rate = vm.backend.videoQuality?.rate, !rate.isEmpty { cpInfoRow("码率", rate) }
                cpInfoRow("播放状态", vm.isLoading ? "加载中" : (vm.isPlaying ? "正在播放" : "已暂停"))
            }
            Divider().overlay(.white.opacity(0.1))
            cpSectionLabel("HDR / Dolby Vision / Dolby Atmos")
            cpInfoGrid {
                cpInfoRow("动态范围", vm.backend.videoQuality?.range ?? "未检测到")
                cpInfoRow("音频", vm.backend.audioSummary.isEmpty ? (vm.audioBadgeLabel ?? "未检测到") : vm.backend.audioSummary)
            }
            cpNote("此处只展示经媒体元数据（DolbyBadges / 媒体信息）检测到的能力，不虚报杜比认证或 HDR 输出状态。")
            Divider().overlay(.white.opacity(0.1))
            cpSelectableRow(icon: "ellipsis.circle", title: "更多功能", detail: "画中画、截图、片头片尾、锁定屏幕、弹幕设置", selected: false) {
                vm.togglePanel(.more)
            }
        }
    }

    private var audioPanel: some View {
        CPPanelPage(title: "音轨选择", subtitle: "当前选择：\(vm.audioStatus)", onClose: { vm.closePanel() }) {
            if !vm.audioTrackOptions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(vm.audioTrackOptions) { track in
                        cpSelectableRow(icon: "waveform", title: track.title, detail: track.language.isEmpty ? "音轨 \(track.id + 1)" : track.language,
                                        selected: vm.selectedAudioTrackID == track.id) {
                            vm.selectAudioTrack(track.id)
                        }
                    }
                }
            } else {
                Text(vm.isLoading ? "正在读取音轨…" : "没有可选音轨")
                    .font(.system(size: CPLayout.subtitleSize))
                    .foregroundStyle(.white.opacity(0.45))
            }
            Divider().overlay(.white.opacity(0.1))
            cpSectionLabel("杜比音频")
            cpInfoRow("当前片源", vm.backend.audioSummary.isEmpty ? (vm.audioBadgeLabel ?? "未检测到杜比 / DTS 音频") : vm.backend.audioSummary)
            cpNote("Dolby Digital / Dolby Digital Plus / Dolby Atmos 是否可用，取决于片源编码、播放内核、设备和输出链路。")
        }
    }

    private var fitSelection: Binding<String> {
        Binding(
            get: { ["适应", "填充", "拉伸"][max(0, min(2, vm.fillMode))] },
            set: { v in
                let mode = ["适应", "填充", "拉伸"].firstIndex(of: v) ?? 0
                vm.setFill(mode)
            }
        )
    }

    private var aspectSelection: Binding<String> {
        Binding(
            get: { selectedAspect },
            set: { v in
                selectedAspect = v
                if v != "自动" && v != "原始" {
                    vm.statusMessage = "强制 \(v) 画面比例尚未接入当前播放内核，可用「画面填充」调整。"
                }
            }
        )
    }

    private var displayPanel: some View {
        CPPanelPage(title: "画面设置", subtitle: "画面比例与填充方式", onClose: { vm.closePanel() }) {
            cpSectionLabel("画面比例")
            cpOptionChips(["自动", "16:9", "4:3", "原始"], selection: aspectSelection)
            cpSectionLabel("画面填充")
            cpOptionChips(["适应", "填充", "拉伸"], selection: fitSelection)
            if !Device.isPad {
                cpSelectableRow(icon: vm.landscape ? "iphone.gen3" : "iphone.gen3.landscape",
                                title: vm.landscape ? "切换为竖屏" : "切换为横屏",
                                detail: "旋转播放画面", selected: false) {
                    vm.rotate()
                }
            }
            Divider().overlay(.white.opacity(0.1))
            cpInfoGrid {
                cpInfoRow("HDR", vm.rangeLabel ?? "SDR / 未检测到")
                cpInfoRow("Dolby Vision", vm.backend.mediaBadges.contains("杜比视界") ? "片源为杜比视界" : "未检测到")
                cpInfoRow("空间音频", vm.audioBadgeLabel ?? "未检测到")
            }
            cpNote("注意：仅切换界面选项不代表视频已进入 HDR / Dolby 输出。")
        }
    }

    private var morePanel: some View {
        CPPanelPage(title: "更多功能", subtitle: "系统级播放能力", onClose: { vm.closePanel() }, spacing: 0) {
            cpSectionLabel("操作").padding(.top, 2)
            cpSelectableRow(icon: "airplayvideo", title: "AirPlay 投屏", detail: "点右上角投屏按钮选设备", selected: false) {
                vm.closePanel()
                vm.statusMessage = "点右上角投屏按钮选择 AirPlay 设备。"
            }
            cpSelectableRow(icon: "rectangle.portrait", title: "画面设置", detail: "画面比例、填充、旋转", selected: false) {
                vm.togglePanel(.display)
            }
            if let c = vm.controller {
                // 785 画中画只接了 VLC/MPV（SamplePiP）；原生内核没 attach，点了没反应，改成明说
                let pipOK = !(c.engine is AVEngine)
                cpSelectableRow(icon: "pip", title: "画中画",
                                detail: !pipOK ? "原生内核暂不支持，VLC / MPV 可用" : (SamplePiP.supported ? "小窗继续播放" : "这台设备不支持画中画"),
                                selected: c.pipActive) {
                    if !pipOK { vm.statusMessage = "画中画目前只支持 VLC / MPV 内核，原生内核暂不支持。" }
                    else if SamplePiP.supported { c.pipBox.toggle() } else { vm.statusMessage = "这台设备不支持画中画" }
                }
            } else {
                cpSelectableRow(icon: "pip", title: "画中画", detail: "当前内核未接入", selected: false) {
                    vm.statusMessage = "当前播放内核未接入画中画。"
                }
            }
            cpSelectableRow(icon: "info.circle", title: "播放信息", detail: "查看当前播放源信息", selected: false) {
                vm.togglePanel(.source)
            }
            cpSelectableRow(icon: "text.bubble", title: "弹幕设置", detail: vm.danmakuEnabled ? "已开启 · 透明度、字号、速度、弹幕源" : "已关闭", selected: false) {
                vm.togglePanel(.danmakuSettings)
            }
            cpSelectableRow(icon: "lock", title: "锁定屏幕", detail: "锁定后点按画面显示解锁按钮", selected: vm.locked) {
                vm.locked = true
                vm.closePanel()
            }
            Divider().overlay(.white.opacity(0.1)).padding(.vertical, 6)
            cpSectionLabel("选集")
            cpSelectableRow(icon: "backward.end", title: "上一集", detail: vm.backend.hasPrev ? "播放上一集" : "没有上一集", selected: false) {
                vm.activePanel = nil
                vm.backend.playPrev()
            }
            .disabled(!vm.backend.hasPrev).opacity(vm.backend.hasPrev ? 1 : 0.4)
            cpSelectableRow(icon: "forward.end", title: "下一集", detail: vm.backend.hasNext ? "播放下一集" : "没有下一集了", selected: false) {
                vm.activePanel = nil
                vm.backend.playNext()
            }
            .disabled(!vm.backend.hasNext).opacity(vm.backend.hasNext ? 1 : 0.4)
            if let c = vm.controller {
                Divider().overlay(.white.opacity(0.1)).padding(.vertical, 6)
                cpSectionLabel("跳过片头片尾")
                cpSelectableRow(icon: "forward.frame", title: "当前位置设为片头结束", detail: "以后自动或手动跳过片头", selected: false) {
                    ManualSegments.setIntroEnd(c.segKey, c.timeMs); c.reloadSegments(); vm.statusMessage = "已把当前位置设为片头结束"
                }
                cpSelectableRow(icon: "backward.frame", title: "当前位置设为片尾开始", detail: "以后自动或手动跳过片尾", selected: false) {
                    ManualSegments.setCreditsFromEnd(c.segKey, max(0, c.lengthMs - c.timeMs)); c.reloadSegments(); vm.statusMessage = "已把当前位置设为片尾开始"
                }
                cpSelectableRow(icon: "xmark.circle", title: "清除手动片头片尾", detail: "恢复在线 / 自动识别", selected: false) {
                    ManualSegments.clear(c.segKey); c.reloadSegments(); vm.statusMessage = "已清除手动片头片尾"
                }
                if shotButton {
                    Divider().overlay(.white.opacity(0.1)).padding(.vertical, 6)
                    cpSelectableRow(icon: "camera", title: "截图", detail: "保存当前画面到相册", selected: false) {
                        vm.closePanel()
                        c.engine.saveSnapshot { ok in vm.statusMessage = ok ? "截图已保存到相册" : "截图失败" }
                    }
                }
            }
        }
    }
}

// MARK: - 字幕面板（Phase3 subtitlesPanel 的行样式，装 Hark 全部字幕功能）

struct CPSubtitleSettingsPanel: View {
    @ObservedObject var vm: CPPlayerViewModel
    @ObservedObject var c: PlayerController
    @ObservedObject var captioner: LiveCaptioner
    /// 815 侧面板字幕页签下方只挂多出功能（副字幕 / AI 翻译 / 搜索导入），轨道与同步走用户新行式
    var extrasOnly815 = false
    /// 818 搜索词上提播放页（竖屏二级呈现先收面板/旋转重建不丢）
    @Binding var subtitleSearch: String

    private var aiOn: Bool { UserDefaults.standard.object(forKey: "ai.enabled") as? Bool ?? true }
    private var aiTranslateOn: Bool { UserDefaults.standard.object(forKey: "aitr.enabled") as? Bool ?? true }

    var body: some View {
        if extrasOnly815 {
            VStack(alignment: .leading, spacing: 0) {
                secondaryRows
                translateRows
                addSubtitleRows815
            }
            .foregroundStyle(.white)
            .onAppear { if subtitleSearch.isEmpty { subtitleSearch = c.searchQuery } }
        } else {
            fullPanel815
        }
    }

    private var fullPanel815: some View {
        CPPanelPage(title: "字幕", subtitle: "当前：\(vm.subtitleStatus)", onClose: { vm.closePanel() }, spacing: 0) {
            cpSectionLabel("音频").padding(.top, 2)
            cpSelectableRow(icon: "waveform", title: "音轨选择", detail: "当前：\(vm.audioStatus)", selected: false) {
                vm.togglePanel(.audio)
            }
            Divider().overlay(.white.opacity(0.1)).padding(.vertical, 6)
            cpSectionLabel("选择字幕")
            cpSelectableRow(icon: "captions.bubble", title: "关闭字幕", detail: "隐藏所有字幕", selected: vm.selectedSubtitleTrackID == nil) {
                vm.selectSubtitleTrack(nil)
            }
            if !vm.subtitleTrackOptions.isEmpty {
                Divider().overlay(.white.opacity(0.1)).padding(.vertical, 6)
                cpSectionLabel("片源字幕（内封 / 外挂）")
                ForEach(vm.subtitleTrackOptions) { track in
                    cpSelectableRow(icon: "captions.bubble", title: track.title, detail: track.language,
                                    selected: vm.selectedSubtitleTrackID == track.id) {
                        vm.selectSubtitleTrack(track.id)
                    }
                }
            }
            secondaryRows
            translateRows
            Divider().overlay(.white.opacity(0.1)).padding(.vertical, 6)
            cpSectionLabel("显示")
            HStack {
                Text("字幕延迟").font(.system(size: CPLayout.subtitleSize, weight: .medium))
                Spacer()
                Text(String(format: "%.1f 秒", Double(c.subDelayMs) / 1000))
                    .font(.system(size: CPLayout.subtitleSize, design: .rounded).monospacedDigit()).foregroundStyle(.white.opacity(0.55))
            }
            .padding(.vertical, 6)
            HStack(spacing: 7) {
                // 818 夹在 ±5 秒内，不再攒出滑杆范围外的存量（存量超界由侧面板滑杆扩范围承接）
                chip("提前 0.5 秒") { if c.subDelayMs > -5000 { c.shiftSubDelay(max(-500, -5000 - c.subDelayMs)) } }
                chip("延后 0.5 秒") { if c.subDelayMs < 5000 { c.shiftSubDelay(min(500, 5000 - c.subDelayMs)) } }
            }
            cpSelectableRow(icon: "textformat", title: "字幕样式", detail: "颜色、大小、粗细、描边、背景、位置、字体", selected: false) {
                vm.sheet = .subtitleStyle
            }
            addSubtitleRows815
        }
        .onAppear { if subtitleSearch.isEmpty { subtitleSearch = c.searchQuery } }
    }

    @ViewBuilder private var addSubtitleRows815: some View {
        Divider().overlay(.white.opacity(0.1)).padding(.vertical, 6)
        cpSectionLabel("添加字幕")
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
            TextField("搜索字幕语言或片源", text: $subtitleSearch).tint(.textSelection833)
                .tapBlankDismissKeyboard801()   // 801 点空白收键盘
                .font(.system(size: 13))
                .textInputAutocapitalization(.never)
                .onSubmit { openSearch() }
            Button("搜索") { openSearch() }
                .font(.system(size: 12, weight: .semibold))
        }
        .padding(12)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .padding(.vertical, 6)
        if c.request.source.kind != .local, !c.request.source.kind.isMediaServer {
            importButton("从网盘导入（视频所在文件夹）", icon: "externaldrive.badge.icloud") { CloudSubPicker.present(c) }
        }
        importButton(c.request.source.kind == .local ? "导入字幕（SRT / ASS / VTT …）" : "从本机文件导入（SRT / ASS / VTT …）", icon: "folder") {
            SubFilePicker.present { u in c.loadLocalSub(u) }
        }
    }

    private func openSearch() {
        CPSubtitleSearchCenter.pendingQuery = subtitleSearch
        vm.togglePanel(.subtitles)
    }

    /// 副字幕：显示在顶部，仅文本字幕（mpv 内封副字幕 / 外挂文件）
    @ViewBuilder private var secondaryRows: some View {
        let embedded = vm.subtitleTrackOptions.filter { $0.language == "内封" }
        if (c.engineSecondary && !embedded.isEmpty) || !c.loadedSubs.isEmpty {
            Divider().overlay(.white.opacity(0.1)).padding(.vertical, 6)
            cpSectionLabel("副字幕（显示在顶部 · 仅文本字幕）")
            cpSelectableRow(icon: "text.bubble", title: "关闭副字幕", detail: "只显示主字幕", selected: c.secondaryKey == "off") { c.setSecondary("off") }
            if c.engineSecondary {
                ForEach(embedded) { t in
                    cpSelectableRow(icon: "text.bubble", title: t.title, detail: "内封", selected: c.secondaryKey == "e:\(t.id)") { c.setSecondary("e:\(t.id)") }
                }
            }
            ForEach(Array(c.loadedSubs.enumerated()), id: \.offset) { i, s in
                cpSelectableRow(icon: "text.bubble", title: s.name, detail: "外挂", selected: c.secondaryKey == "f:\(i)") { c.setSecondary("f:\(i)") }
            }
        }
    }

    /// AI 实时字幕 / AI 翻译 / 系统翻译（Phase3 的「AI 实时翻译」「本地翻译」两项接到这里）
    @ViewBuilder private var translateRows: some View {
        Divider().overlay(.white.opacity(0.1)).padding(.vertical, 6)
        cpSectionLabel("AI 字幕与翻译")
        if aiOn {
            cpSelectableRow(icon: "waveform", title: "AI 实时字幕", detail: captioner.running ? "已开启 · 边播边识别语音" : "边播边识别语音", selected: captioner.running) {
                Task { await c.toggleAICaptions() }
            }
        }
        if c.loadedSubs.isEmpty {
            cpNote("这个视频还没有外挂字幕。先加载或搜索字幕，再回来翻译（内封字幕不支持翻译）。")
                .padding(.vertical, 6)
        } else {
            ForEach(Array(c.loadedSubs.enumerated()), id: \.offset) { _, s in
                if aiTranslateOn {
                    cpSelectableRow(icon: "sparkles", title: "AI 翻译 · \(s.name)", detail: c.translating ? "翻译中…" : AITranslateConfig.shared.provider.title, selected: false) {
                        Task { await c.aiTranslateSub(s.url, name: s.name) }
                    }
                    .disabled(c.translating)
                }
                cpSelectableRow(icon: "translate", title: "系统翻译 · \(s.name)", detail: c.translating ? "翻译中…" : "iPhone 本地翻译", selected: false) {
                    Task { await c.translateSub(s.url, name: s.name) }
                }
                .disabled(c.translating)
            }
        }
        if aiTranslateOn {
            cpSelectableRow(icon: "key", title: "AI 翻译设置", detail: AITranslateConfig.shared.provider.title, selected: false) {
                // 818 竖屏面板本身是 sheet：播放页拦截 vm.sheet，先收面板再呈现、关后恢复面板
                vm.sheet = .aiTranslateSettings
            }
        }
        cpNote("系统翻译使用 iPhone 本地翻译，需在「设置 › App › 翻译」下载对应语言。")
            .padding(.top, 4)
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(.white.opacity(0.06), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func importButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .padding(.vertical, 4)
    }
}

// MARK: - 弹幕设置面板（Phase3 danmakuPanel，接 Hark DanmakuStore）

struct CPDanmakuSettingsPanel: View {
    @ObservedObject var vm: CPPlayerViewModel
    @ObservedObject var store: DanmakuStore
    /// 818 弹幕搜索词上提播放页，旋转/二级呈现返回不丢
    @Binding var danmakuSearch: String
    @State private var filtered: [String] = []

    var body: some View {
        CPPanelPage(title: "弹幕设置", subtitle: "支持观看与筛选；不提供发送入口", onClose: { vm.closePanel() }, spacing: 12) {
            Toggle("显示弹幕", isOn: $vm.danmakuEnabled)
                .tint(.purple)
                .font(.system(size: 15, weight: .medium))
                .frame(height: CPLayout.rowHeight)
            VStack(alignment: .leading, spacing: 8) {
                Text("显示风格").font(.system(size: CPLayout.subtitleSize, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                Picker("弹幕模式", selection: $vm.danmakuMode) {
                    Text("影院模式").tag("影院模式")
                    Text("经典模式").tag("经典模式")
                }
                .pickerStyle(.segmented)
            }
            cpValueSlider("透明度", value: $vm.danmakuOpacity, range: 0.15...1, valueText: "\(Int(vm.danmakuOpacity * 100))%")
            cpValueSlider("字号", value: $vm.danmakuFontSize, range: 12...30, valueText: "\(Int(vm.danmakuFontSize)) pt")
            cpValueSlider("速度", value: $vm.danmakuSpeed, range: 0.5...2, valueText: String(format: "%.1fx", vm.danmakuSpeed))
            Divider().overlay(.white.opacity(0.1))
            cpSectionLabel("弹幕源")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(store.candidates) { cand in
                    cpSelectableRow(icon: "server.rack", title: cand.title, detail: cand.server, selected: store.current?.id == cand.id) {
                        vm.danmakuEnabled = true
                        Task { await store.choose(cand) }
                    }
                }
                if store.searching {
                    HStack(spacing: 8) { ProgressView().tint(.white); Text("匹配中…").font(.system(size: 12)) }
                        .padding(.vertical, 6)
                }
                cpSelectableRow(icon: "text.magnifyingglass", title: "弹幕搜索中心", detail: "搜索、定位和管理当前影片的弹幕", selected: false) {
                    vm.togglePanel(.danmaku)
                }
                cpSelectableRow(icon: "magnifyingglass", title: "搜索弹幕源…", detail: "按片名 / 集数手动匹配", selected: false) {
                    // 818 同 AI 翻译设置：播放页拦截，先收竖屏 sheet 面板再呈现 cover、关后恢复
                    vm.showDanmakuSearch = true
                }
            }
            if !store.status.isEmpty {
                cpNote(store.status)
            }
            Divider().overlay(.white.opacity(0.1))
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.55))
                TextField("搜索弹幕内容", text: $danmakuSearch).tint(.textSelection833)
                    .tapBlankDismissKeyboard801()   // 801 点空白收键盘
                    .font(.system(size: 13))
            }
            .padding(11)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
            cpSectionLabel("弹幕搜索结果")
            if filtered.isEmpty {
                Text(store.comments.isEmpty ? "当前没有已加载的弹幕" : "没有匹配的弹幕").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
            } else {
                ForEach(Array(filtered.enumerated()), id: \.offset) { _, item in
                    HStack {
                        Text(item).font(.system(size: 12))
                        Spacer()
                        Image(systemName: "heart").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(.vertical, 3)
                }
            }
            cpNote("弹幕来自 设置 › 弹幕 里的 dandanplay 兼容来源；自建社区弹幕尚未接入。")
        }
        .onAppear(perform: recompute)
        .onChange(of: danmakuSearch) { _, _ in recompute() }
        .onChange(of: store.comments.count) { _, _ in recompute() }
    }

    private func recompute() {
        let q = danmakuSearch.trimmingCharacters(in: .whitespaces)
        var out: [String] = []
        for c in store.comments where q.isEmpty || c.text.localizedCaseInsensitiveContains(q) {
            out.append(c.text)
            if out.count >= 8 { break }
        }
        filtered = out
    }
}

// MARK: - Hark 设置页（sheet）

struct CPSheetContent: View {
    let kind: CPSheet
    @ObservedObject var vm: CPPlayerViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch kind {
                case .subtitleStyle:
                    List { Group { SubtitleStyleEditor() }.glassRows() }.glassPage()
                        .navigationTitle("字幕样式")
                case .aiTranslateSettings:
                    Form { Group { AITranslateSettings() }.glassRows() }.glassPage()
                        .navigationTitle("AI 翻译设置")
                }
            }
            .scrollContentBackground(.hidden)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - 选集（Phase3 EpisodeCarousel / EpisodeCard）
// 1.23.261 照参考视频：季标签行（多季时）+ 右侧「→ 顺序播放」，下面一排 140×79 缩略卡，选中白描边，卡下两行「第 N 集 / 标题」。

struct CPEpisodeCarousel: View {
    @ObservedObject var vm: CPPlayerViewModel
    @State private var season: String?

    private var seasons: [String] {
        var seen = Set<String>()
        return vm.episodes.map(\.season).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private var currentSeason: String? { season ?? vm.currentEpisode?.season ?? seasons.first }

    private var shown: [CPEpisode] {
        guard seasons.count > 1, let s = currentSeason else { return vm.episodes }
        return vm.episodes.filter { $0.season == s }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 20) {
                if seasons.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 20) {
                            ForEach(seasons, id: \.self) { s in
                                Button { season = s } label: {
                                    HStack(spacing: 4) {
                                        if s == currentSeason { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
                                        Text(s).font(.system(size: CPLayout.subtitleSize, weight: s == currentSeason ? .semibold : .regular))
                                    }
                                    .foregroundStyle(.white.opacity(s == currentSeason ? 1 : 0.55))
                                    .frame(height: CPLayout.seasonTabHeight)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                        Text("选集").font(.system(size: CPLayout.subtitleSize, weight: .semibold))
                        Text("\(vm.currentEpisode?.displayNumber ?? "未选择") · 共 \(vm.episodes.count) 集")
                            .font(.system(size: CPLayout.subtitleSize))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .frame(height: CPLayout.seasonTabHeight)
                    Spacer(minLength: 8)
                }
                Button { vm.isSequentialPlayback.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold))
                        Text("顺序播放").font(.system(size: CPLayout.subtitleSize, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(vm.isSequentialPlayback ? 1 : 0.4))
                    .frame(height: CPLayout.seasonTabHeight)
                }
                .buttonStyle(.plain)
                Button { vm.closePanel() } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 28, height: CPLayout.seasonTabHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起选集")
                .hit44(8)
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: CPLayout.episodeCardSpacing) {
                        ForEach(shown) { episode in
                            CPEpisodeCard(
                                episode: episode,
                                selected: episode.id == vm.selectedEpisodeID
                            ) {
                                withAnimation(.snappy(duration: 0.3)) {
                                    proxy.scrollTo(episode.id, anchor: .center)
                                }
                                vm.loadEpisode(episode)
                            }
                            .id(episode.id)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onAppear {
                    proxy.scrollTo(vm.selectedEpisodeID, anchor: .center)
                }
            }
        }
        .padding(.top, 12)
        .padding(.horizontal, CPLayout.padding)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
    }
}

struct CPEpisodeCard: View {
    let episode: CPEpisode
    let selected: Bool
    let action: () -> Void

    private var hasArtwork: Bool { episode.thumbnailURL != nil || episode.backdropURL != nil || episode.posterURL != nil }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: CPLayout.episodeCardCorner)
                        .fill(
                            LinearGradient(
                                colors: [.init(white: 0.25), .init(white: 0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay {
                            if hasArtwork {
                                EpisodeThumb(still: episode.thumbnailURL, backdrop: episode.backdropURL, poster: episode.posterURL)
                            } else {
                                Image(systemName: "film")
                                    .font(.system(size: 24, weight: .light))
                                    .foregroundStyle(.white.opacity(0.22))
                            }
                        }
                        .frame(width: CPLayout.episodeCardWidth, height: CPLayout.episodeCardHeight)
                        .clipShape(RoundedRectangle(cornerRadius: CPLayout.episodeCardCorner))

                    if episode.isWatched {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .padding(6)
                    }

                    if episode.watchedProgress > 0 && !episode.isWatched {
                        GeometryReader { geo in
                            VStack {
                                Spacer()
                                Rectangle()
                                    .fill(.white.opacity(0.92))
                                    .frame(width: geo.size.width * episode.watchedProgress, height: 2)
                            }
                        }
                        .frame(width: CPLayout.episodeCardWidth, height: CPLayout.episodeCardHeight)
                        .clipShape(RoundedRectangle(cornerRadius: CPLayout.episodeCardCorner))
                    }
                }
                .frame(width: CPLayout.episodeCardWidth, height: CPLayout.episodeCardHeight)
                .overlay {
                    RoundedRectangle(cornerRadius: CPLayout.episodeCardCorner)
                        .stroke(selected ? Color.white : Color.white.opacity(0.12), lineWidth: selected ? 2 : 1)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(episode.displayNumber)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                    Text(episode.title)
                        .font(.system(size: CPLayout.subtitleSize, weight: selected ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(selected ? 1 : 0.7))
                }
                .lineLimit(1)
                .frame(width: CPLayout.episodeCardWidth, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }
}
