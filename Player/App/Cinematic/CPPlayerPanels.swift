import SwiftUI
import UIKit

// MARK: - 1.23.255 Phase3 面板（PlayerPanelView / EpisodeCarousel / EpisodeCard / 面板组件）
// 面板外观与组件（panelHeader / selectableRow / valueSlider / optionChips / infoRow / panelStyle）照 Phase3；
// 内容接 Hark 真实数据。Hark 有、Phase3 没有的功能用同一套行 / 按钮组件放进对应面板或「更多」。

// MARK: Phase3 面板组件

@MainActor
func cpPanelHeader(_ title: String, subtitle: String, onClose: @escaping () -> Void) -> some View {
    HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
        }
        Spacer()
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 28, height: 28)
                .background(.white.opacity(0.08), in: Circle())
        }
    }
    .padding(.bottom, 6)
}

@MainActor
func cpSelectableRow(icon: String, title: String, detail: String, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .frame(width: 25)
                .foregroundStyle(.white.opacity(0.85))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                Text(detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.46)).lineLimit(1)
            }
            Spacer()
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.3))
            }
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
}

@MainActor
func cpValueSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, valueText: String) -> some View {
    VStack(spacing: 3) {
        HStack {
            Text(title).font(.system(size: 12, weight: .medium))
            Spacer()
            Text(valueText).font(.system(size: 11, design: .rounded).monospacedDigit()).foregroundStyle(.white.opacity(0.55))
        }
        Slider(value: value, in: range).tint(.white)
    }
}

@MainActor
func cpOptionChips(_ options: [String], selection: Binding<String>) -> some View {
    HStack(spacing: 7) {
        ForEach(options, id: \.self) { option in
            Button { selection.wrappedValue = option } label: {
                Text(option)
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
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
    .font(.system(size: 12))
}

@MainActor
func cpSectionLabel(_ text: String) -> some View {
    Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
}

@MainActor
func cpNote(_ text: String) -> some View {
    Text(text)
        .font(.system(size: 10))
        .foregroundStyle(.white.opacity(0.42))
        .fixedSize(horizontal: false, vertical: true)
}

struct CPPanelMaterialModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(18)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.13), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 26, y: 12)
    }
}

extension View {
    func cpPanelStyle() -> some View { modifier(CPPanelMaterialModifier()) }
}

// MARK: - PlayerPanelView

struct CPPanelView: View {
    @ObservedObject var vm: CPPlayerViewModel
    let panel: CPPlayerPanel

    @State private var selectedAspect = "自动"

    var body: some View {
        Group {
            switch panel {
            case .episodes:
                CPEpisodeCarousel(vm: vm)
            case .source:
                sourcePanel
            case .subtitles:
                CPSubtitleSearchCenter(vm: vm, onClose: { vm.closePanel() })
            case .audio:
                audioPanel
            case .danmaku:
                CPDanmakuSearchCenter(vm: vm, store: vm.danmaku, onClose: { vm.closePanel() })
            case .display:
                displayPanel
            case .ai:
                CPAIWatchAssistant(vm: vm, onClose: { vm.closePanel() })
            case .more:
                morePanel
            case .subtitleSettings:
                if let c = vm.controller {
                    CPSubtitleSettingsPanel(vm: vm, c: c, captioner: c.captioner)
                } else {
                    unavailablePanel("字幕", "当前内核（\(vm.backend.engineName)）只支持片源内封字幕，请在字幕搜索中心选择")
                }
            case .danmakuSettings:
                CPDanmakuSettingsPanel(vm: vm, store: vm.danmaku)
            }
        }
    }

    private func unavailablePanel(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            cpPanelHeader(title, subtitle: "未接入", onClose: { vm.closePanel() })
            cpNote(text)
        }
        .cpPanelStyle()
    }

    private var sourcePanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            cpPanelHeader("播放源信息", subtitle: "当前媒体流信息", onClose: { vm.closePanel() })
            cpInfoRow("播放源", vm.sourceName)
            cpInfoRow("播放类型", vm.sourceType)
            cpInfoRow("播放内核", vm.backend.engineName)
            cpInfoRow("分辨率", vm.sourceResolution)
            cpInfoRow("视频编码", vm.sourceCodec)
            if let rate = vm.backend.videoQuality?.rate, !rate.isEmpty { cpInfoRow("码率", rate) }
            cpInfoRow("播放状态", vm.isLoading ? "加载中" : (vm.isPlaying ? "正在播放" : "已暂停"))
            Divider().overlay(.white.opacity(0.1))
            Text("HDR / Dolby Vision / Dolby Atmos")
                .font(.system(size: 13, weight: .semibold))
            cpInfoRow("动态范围", vm.backend.videoQuality?.range ?? "未检测到")
            cpInfoRow("音频", vm.backend.audioSummary.isEmpty ? (vm.audioBadgeLabel ?? "未检测到") : vm.backend.audioSummary)
            Text("此处只展示经媒体元数据（DolbyBadges / 媒体信息）检测到的能力，不虚报杜比认证或 HDR 输出状态。")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.48))
            Divider().overlay(.white.opacity(0.1))
            cpSelectableRow(icon: "ellipsis.circle", title: "更多功能", detail: "画中画、截图、片头片尾、锁定屏幕、弹幕设置", selected: false) {
                vm.togglePanel(.more)
            }
        }
        .cpPanelStyle()
    }

    private var audioPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            cpPanelHeader("音轨选择", subtitle: "选择当前片源提供的音频轨道", onClose: { vm.closePanel() })
            Text("当前选择：\(vm.audioStatus)")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))
            if !vm.audioTrackOptions.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(vm.audioTrackOptions) { track in
                            cpSelectableRow(icon: "waveform", title: track.title, detail: track.language.isEmpty ? "音轨 \(track.id + 1)" : track.language,
                                            selected: vm.selectedAudioTrackID == track.id) {
                                vm.selectAudioTrack(track.id)
                            }
                        }
                    }
                }
                .frame(maxHeight: 260)
            } else {
                Text(vm.isLoading ? "正在读取音轨…" : "没有可选音轨")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.45))
            }
            Divider().overlay(.white.opacity(0.1))
            Text("杜比音频").font(.system(size: 13, weight: .semibold))
            cpInfoRow("当前片源", vm.backend.audioSummary.isEmpty ? (vm.audioBadgeLabel ?? "未检测到杜比 / DTS 音频") : vm.backend.audioSummary)
            Text("Dolby Digital / Dolby Digital Plus / Dolby Atmos 是否可用，取决于片源编码、播放内核、设备和输出链路。")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))
        }
        .cpPanelStyle()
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
        VStack(alignment: .leading, spacing: 13) {
            cpPanelHeader("画面设置", subtitle: "画面比例与填充方式", onClose: { vm.closePanel() })
            Text("画面比例").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
            cpOptionChips(["自动", "16:9", "4:3", "原始"], selection: aspectSelection)
            Text("画面填充").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
            cpOptionChips(["适应", "填充", "拉伸"], selection: fitSelection)
            if !Device.isPad {
                cpSelectableRow(icon: vm.landscape ? "iphone.gen3" : "iphone.gen3.landscape",
                                title: vm.landscape ? "切换为竖屏" : "切换为横屏",
                                detail: "旋转播放画面", selected: false) {
                    vm.rotate()
                }
            }
            Divider().overlay(.white.opacity(0.1))
            cpInfoRow("HDR", vm.rangeLabel ?? "SDR / 未检测到")
            cpInfoRow("Dolby Vision", vm.backend.mediaBadges.contains("杜比视界") ? "片源为杜比视界" : "未检测到")
            cpInfoRow("空间音频", vm.audioBadgeLabel ?? "未检测到")
            Text("注意：仅切换界面选项不代表视频已进入 HDR / Dolby 输出。")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.42))
        }
        .cpPanelStyle()
    }

    private var morePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            cpPanelHeader("更多功能", subtitle: "系统级播放能力", onClose: { vm.closePanel() })
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    cpSelectableRow(icon: "airplayvideo", title: "AirPlay 投屏", detail: "调用系统 AirPlay 路由", selected: false) {
                        vm.statusMessage = "AirPlay 设备选择请使用 AVRoutePickerView 系统控件。"
                    }
                    if let c = vm.controller {
                        cpSelectableRow(icon: "pip", title: "画中画", detail: SamplePiP.supported ? "小窗继续播放" : "这台设备不支持画中画", selected: c.pipActive) {
                            if SamplePiP.supported { c.pipBox.toggle() } else { vm.statusMessage = "这台设备不支持画中画" }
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
                        Divider().overlay(.white.opacity(0.1)).padding(.vertical, 6)
                        cpSelectableRow(icon: "camera", title: "截图", detail: "保存当前画面到相册", selected: false) {
                            vm.closePanel()
                            c.engine.saveSnapshot { ok in vm.statusMessage = ok ? "截图已保存到相册" : "截图失败" }
                        }
                    }
                }
            }
        }
        .cpPanelStyle()
    }
}

// MARK: - 字幕面板（Phase3 subtitlesPanel 的行样式，装 Hark 全部字幕功能）

struct CPSubtitleSettingsPanel: View {
    @ObservedObject var vm: CPPlayerViewModel
    @ObservedObject var c: PlayerController
    @ObservedObject var captioner: LiveCaptioner
    @State private var subtitleSearch = ""

    private var aiOn: Bool { UserDefaults.standard.object(forKey: "ai.enabled") as? Bool ?? true }
    private var aiTranslateOn: Bool { UserDefaults.standard.object(forKey: "aitr.enabled") as? Bool ?? true }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            cpPanelHeader("字幕", subtitle: "选择字幕、翻译方式或导入本地字幕", onClose: { vm.closePanel() })
            Text("当前：\(vm.subtitleStatus)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.56))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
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
                        Text("字幕延迟").font(.system(size: 12, weight: .medium))
                        Spacer()
                        Text(String(format: "%.1f 秒", Double(c.subDelayMs) / 1000))
                            .font(.system(size: 11, design: .rounded).monospacedDigit()).foregroundStyle(.white.opacity(0.55))
                    }
                    .padding(.vertical, 6)
                    HStack(spacing: 7) {
                        chip("提前 0.5 秒") { c.shiftSubDelay(-500) }
                        chip("延后 0.5 秒") { c.shiftSubDelay(500) }
                    }
                    cpSelectableRow(icon: "textformat", title: "字幕样式", detail: "颜色、大小、粗细、描边、背景、位置、字体", selected: false) {
                        vm.sheet = .subtitleStyle
                    }
                    Divider().overlay(.white.opacity(0.1)).padding(.vertical, 6)
                    cpSectionLabel("添加字幕")
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                        TextField("搜索字幕语言或片源", text: $subtitleSearch)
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
            }
        }
        .cpPanelStyle()
        .onAppear { if subtitleSearch.isEmpty { subtitleSearch = c.searchQuery } }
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
    @State private var danmakuSearch = ""
    @State private var filtered: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            cpPanelHeader("弹幕设置", subtitle: "支持观看与筛选；不提供发送入口", onClose: { vm.closePanel() })
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    Toggle("显示弹幕", isOn: $vm.danmakuEnabled)
                        .tint(.purple)
                        .font(.system(size: 14, weight: .medium))
                    VStack(alignment: .leading, spacing: 8) {
                        Text("显示风格").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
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
                    Text("弹幕源").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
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
                        cpSelectableRow(icon: "magnifyingglass", title: "搜索弹幕源…", detail: "按片名 / 集数手动匹配", selected: false) {
                            vm.showDanmakuSearch = true
                        }
                    }
                    if !store.status.isEmpty {
                        cpNote(store.status)
                    }
                    Divider().overlay(.white.opacity(0.1))
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.55))
                        TextField("搜索弹幕内容", text: $danmakuSearch)
                            .font(.system(size: 13))
                    }
                    .padding(11)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
                    Text("弹幕搜索结果").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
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
            }
        }
        .cpPanelStyle()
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

struct CPEpisodeCarousel: View {
    @ObservedObject var vm: CPPlayerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("选集")
                        .font(.system(size: 17, weight: .semibold))
                    Text("\(vm.currentEpisode?.displayNumber ?? "未选择") · 共 \(vm.episodes.count) 集")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                Toggle("顺序播放", isOn: $vm.isSequentialPlayback)
                    .labelsHidden()
                    .tint(.purple)
                    .scaleEffect(0.82)
                Text("顺序播放")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.72))
                Button { vm.closePanel() } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.09), in: Circle())
                }
                .padding(.leading, 6)
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(vm.episodes) { episode in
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
                    .padding(.vertical, 3)
                }
                .onAppear {
                    proxy.scrollTo(vm.selectedEpisodeID, anchor: .center)
                }
            }
        }
        .cpPanelStyle()
    }
}

struct CPEpisodeCard: View {
    let episode: CPEpisode
    let selected: Bool
    let action: () -> Void

    private var hasArtwork: Bool { episode.thumbnailURL != nil || episode.backdropURL != nil || episode.posterURL != nil }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 12)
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
                                    .font(.system(size: 27, weight: .light))
                                    .foregroundStyle(.white.opacity(0.22))
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .frame(width: 148, height: 82)

                    if episode.isWatched {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15))
                            .padding(7)
                    } else {
                        Text(episode.displayNumber)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.55), in: Capsule())
                            .padding(7)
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
                        .frame(width: 148, height: 82)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(selected ? Color.purple : Color.white.opacity(0.12), lineWidth: selected ? 2 : 1)
                }

                Text(episode.title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(selected ? 1 : 0.7))
                    .lineLimit(1)
                    .frame(width: 148, alignment: .leading)
            }
            .padding(5)
            .background(selected ? Color.white.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 15))
        }
        .buttonStyle(.plain)
    }
}
