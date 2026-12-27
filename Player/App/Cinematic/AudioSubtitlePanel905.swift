import SwiftUI

// MARK: - 905 三栏音频字幕面板（用户代码包，手机 + iPad）
// metrics 按包原值 phone15/pad17、行高 40/48、列距 40/56、padding 28/40，字号锁定。
// 横竖屏同一全屏浮层（同 899/901/903）；宽 ≥700 三栏，窄屏同字阶上下堆叠滚动。
// 背景：包为实色 #141414，沿 904 已批的半透（ultraThin+黑0.55）——调同步延迟要看见身后字幕，不盲调。
// 桥接真实音轨/字幕轨/AI 实时字幕/延迟/样式/引擎；888 修复保留（延迟 ±10 clamp、
// 不支持禁用明说、AI 失败不假打勾、翻译事务化）。旧侧面板多出功能分挂各栏不丢：
// 副字幕/网盘导入挂字幕栏，AI 翻译文件/系统翻译/AI 语言挂 AI 栏。

private struct SubsMetrics905 {
    let header: CGFloat, row: CGFloat, secondary: CGFloat
    let rowHeight: CGFloat, checkWidth: CGFloat, columnSpacing: CGFloat, padding: CGFloat

    static func make(_ size: UserInterfaceSizeClass?) -> SubsMetrics905 {
        size == .regular
        ? .init(header: 17, row: 17, secondary: 15, rowHeight: 48, checkWidth: 32, columnSpacing: 56, padding: 40)
        : .init(header: 15, row: 15, secondary: 13, rowHeight: 40, checkWidth: 28, columnSpacing: 40, padding: 28)
    }
}

private extension Color {
    static let dim905 = Color.white.opacity(0.55)
    static let line905 = Color.white.opacity(0.15)
}

/// AI 字幕四模式 ↔ 现有 LiveCaptioner + AppSettings 真映射：
/// 关闭=captioner 停；实时识别=跑+不翻译（只原文）；翻译成中文=跑+系统翻译到简体中文+不显原文；
/// 中英双语=跑+翻译到简体中文+同显原文。选中态由真实 running/开关推导，开启失败回落关闭不假打勾。
private enum AISubtitleMode905: String, CaseIterable, Identifiable {
    case off = "关闭", live = "实时识别", translate = "翻译成中文", bilingual = "中英双语"
    var id: String { rawValue }
}

struct AudioSubtitlePanel905: View {
    @ObservedObject var vm: CPPlayerViewModel
    /// 818 操控设置 btnSub/btnAudio 真生效：关掉的栏不显示；两个都关时兜底全显
    var showSubtitle905 = true
    var showAudio905 = true

    var body: some View {
        if let c = vm.controller {
            Observed905(vm: vm, c: c, captioner: c.captioner,
                        showSubtitle905: showSubtitle905, showAudio905: showAudio905)
        } else {
            // 原生内核无 PlayerController：音轨/字幕轨仍真（backend），AI/延迟/导入诚实禁用
            AudioSubtitlePanelInner905(vm: vm, c: nil, captioner: nil,
                                       showSubtitle905: showSubtitle905, showAudio905: showAudio905)
        }
    }
}

/// 观察控制器与 captioner：延迟/外挂列表/翻译中/AI 运行态变化即重绘，不靠 vm 顺带刷新
private struct Observed905: View {
    @ObservedObject var vm: CPPlayerViewModel
    @ObservedObject var c: PlayerController
    @ObservedObject var captioner: LiveCaptioner
    var showSubtitle905: Bool
    var showAudio905: Bool

    var body: some View {
        AudioSubtitlePanelInner905(vm: vm, c: c, captioner: captioner,
                                   showSubtitle905: showSubtitle905, showAudio905: showAudio905)
    }
}

private struct AudioSubtitlePanelInner905: View {
    @ObservedObject var vm: CPPlayerViewModel
    var c: PlayerController?
    var captioner: LiveCaptioner?
    var showSubtitle905: Bool
    var showAudio905: Bool

    @Environment(\.horizontalSizeClass) private var sizeClass
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var style905 = SubtitleStyle.shared

    private var showSub: Bool { showSubtitle905 || !showAudio905 }
    private var showAud: Bool { showAudio905 || !showSubtitle905 }
    private var aiOn: Bool { UserDefaults.standard.object(forKey: "ai.enabled") as? Bool ?? true }
    private var aiTranslateOn: Bool { UserDefaults.standard.object(forKey: "aitr.enabled") as? Bool ?? true }

    private var aiMode905: AISubtitleMode905 {
        guard let captioner, captioner.running || captioner.starting888 else { return .off }
        if !settings.aiTranslate { return .live }
        return settings.aiShowOriginal ? .bilingual : .translate
    }

    var body: some View {
        let m = SubsMetrics905.make(sizeClass)
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.55)).ignoresSafeArea()

                Group {
                    if geo.size.width >= 700 {
                        HStack(alignment: .top, spacing: m.columnSpacing) {
                            if showAud { columnScroll905 { audioColumn905(m) } }
                            if showSub { columnScroll905 { subtitleColumn905(m) } }
                            if showSub { columnScroll905 { aiColumn905(m) } }
                        }
                    } else {
                        // 905 竖屏窄宽：包为横屏三栏，同字阶上下堆叠整页滚动
                        ScrollView(showsIndicators: false) {
                            VStack(alignment: .leading, spacing: m.columnSpacing * 0.6) {
                                if showAud { audioColumn905(m) }
                                if showSub { subtitleColumn905(m) }
                                if showSub { aiColumn905(m) }
                            }
                            .padding(.bottom, 16)
                        }
                    }
                }
                .padding(.horizontal, m.padding)
                .padding(.top, geo.size.width >= 700 ? m.padding : 56)   // 竖屏避右上关闭钮
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                Button { vm.closePanel() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: m.row + 7, weight: .light))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 44, height: 44)
                }
                .padding(.trailing, m.padding - 12)
                .padding(.top, m.padding - 14)
                .accessibilityLabel("关闭音频字幕面板")
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.large)   // 字号锁定
    }

    private func columnScroll905<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView(showsIndicators: false) { content().padding(.bottom, 16) }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 音频栏

    private func audioColumn905(_ m: SubsMetrics905) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            columnHeader905("音频", m)
            if vm.audioTrackOptions.isEmpty {
                Text(vm.isLoading ? "正在读取音轨…" : "没有可选音轨")
                    .font(.system(size: m.row)).foregroundStyle(Color.dim905)
                    .padding(.leading, m.checkWidth)
                    .frame(height: m.rowHeight, alignment: .leading)
            }
            ForEach(vm.audioTrackOptions) { t in
                checkRow905(t.title, selected: vm.selectedAudioTrackID == t.id, m) {
                    vm.selectAudioTrack(t.id)
                }
            }
            if let summary = dolbySummary905 {
                Divider().overlay(Color.line905).padding(.vertical, 12)
                Text(summary).font(.system(size: m.secondary)).foregroundStyle(Color.dim905)
                    .padding(.leading, m.checkWidth)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dolbySummary905: String? {
        let s = vm.backend.audioSummary.isEmpty ? (vm.audioBadgeLabel ?? "") : vm.backend.audioSummary
        return s.isEmpty ? nil : "当前片源：\(s)"
    }

    // MARK: 字幕栏

    private func subtitleColumn905(_ m: SubsMetrics905) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            columnHeader905("字幕", m)
            checkRow905("关闭", selected: vm.selectedSubtitleTrackID == nil && aiMode905 == .off, m) {
                vm.selectSubtitleTrack(nil)
            }
            ForEach(vm.subtitleTrackOptions) { t in
                checkRow905(t.title, selected: vm.selectedSubtitleTrackID == t.id, m) {
                    vm.selectSubtitleTrack(t.id)
                    stopAI905()   // 包逻辑：选字幕轨关 AI 字幕
                }
            }
            if vm.subtitleTrackOptions.isEmpty {
                Text(vm.isLoading ? "正在读取字幕轨…" : "无内封 / 外挂字幕轨")
                    .font(.system(size: m.row)).foregroundStyle(Color.dim905)
                    .padding(.leading, m.checkWidth)
                    .frame(height: m.rowHeight, alignment: .leading)
            }

            Divider().overlay(Color.line905).padding(.vertical, 12)

            actionRow905(icon: "magnifyingglass", title: "搜索字幕…", m) {
                vm.togglePanel(.subtitles)
            }
            actionRow905(icon: "folder", title: "导入字幕…", m) {
                if let c { SubFilePicker.present { u in c.loadLocalSub(u) } }
            }
            .disabled(c == nil)
            .opacity(c == nil ? 0.4 : 1)
            if let c, c.request.source.kind != .local, !c.request.source.kind.isMediaServer {
                actionRow905(icon: "externaldrive.badge.icloud", title: "从网盘导入…", m) {
                    CloudSubPicker.present(c)
                }
            }

            Divider().overlay(Color.line905).padding(.vertical, 12)

            // 同步（888：±10 秒 clamp+持久化走控制器；不支持禁用明说，不假动）
            HStack {
                Text("同步").font(.system(size: m.row)).foregroundStyle(Color.dim905)
                Spacer(minLength: 16)
                stepButton905("minus", m) { c?.shiftSubDelay(-500) }
                Text(String(format: "%+.1fs", Double(c?.subDelayMs ?? 0) / 1000))
                    .font(.system(size: m.row).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(minWidth: 52)
                stepButton905("plus", m) { c?.shiftSubDelay(500) }
            }
            .frame(height: m.rowHeight)
            .disabled(!(c?.subDelaySupported851 ?? false))
            .opacity((c?.subDelaySupported851 ?? false) ? 1 : 0.4)
            if let note = delayNote905 {
                Text(note).font(.system(size: m.secondary)).foregroundStyle(Color.dim905)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            }

            valueRow905(title: "字幕样式", value: styleName905, m) {
                vm.sheet = .subtitleStyle
            }

            secondaryRows905(m)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var delayNote905: String? {
        guard let c else { return "当前内核（\(vm.backend.engineName)）不支持字幕延迟。" }
        return c.subDelayNote888.map { $0 + "。" }
    }

    private var styleName905: String {
        style905.scale == 100 && style905.font.isEmpty ? "默认" : "\(Int(style905.scale))%"
    }

    /// 副字幕（旧面板功能保留）：显示在顶部，仅文本字幕
    @ViewBuilder private func secondaryRows905(_ m: SubsMetrics905) -> some View {
        if let c {
            let embedded = vm.subtitleTrackOptions.filter { $0.language == "内封" }
            if (c.engineSecondary && !embedded.isEmpty) || !c.loadedSubs.isEmpty {
                Divider().overlay(Color.line905).padding(.vertical, 12)
                columnHeader905("副字幕（顶部）", m)
                checkRow905("关闭副字幕", selected: c.secondaryKey == "off", m) { c.setSecondary("off") }
                if c.engineSecondary {
                    ForEach(embedded) { t in
                        checkRow905(t.title, selected: c.secondaryKey == "e:\(t.id)", m) { c.setSecondary("e:\(t.id)") }
                    }
                }
                ForEach(Array(c.loadedSubs.enumerated()), id: \.offset) { i, s in
                    checkRow905(s.name, selected: c.secondaryKey == "f:\(i)", m) { c.setSecondary("f:\(i)") }
                }
            }
        }
    }

    // MARK: AI 栏

    private func aiColumn905(_ m: SubsMetrics905) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            columnHeader905("AI 字幕", m)
            ForEach(AISubtitleMode905.allCases) { mode in
                checkRow905(mode.rawValue, selected: aiMode905 == mode, m) {
                    selectAIMode905(mode)
                }
            }
            .disabled(c == nil || !aiOn)
            .opacity(c == nil || !aiOn ? 0.4 : 1)

            if let captioner, captioner.running || captioner.starting888 || captioner.status != nil {
                Text(captioner.detail888)
                    .font(.system(size: m.secondary)).foregroundStyle(Color.dim905)
                    .padding(.leading, m.checkWidth)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            } else if c == nil {
                Text("当前内核（\(vm.backend.engineName)）不支持 AI 实时字幕。")
                    .font(.system(size: m.secondary)).foregroundStyle(Color.dim905)
                    .padding(.leading, m.checkWidth)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            } else if !aiOn {
                Text("AI 字幕已在「设置 › AI」关闭。")
                    .font(.system(size: m.secondary)).foregroundStyle(Color.dim905)
                    .padding(.leading, m.checkWidth)
                    .padding(.vertical, 4)
            }

            Divider().overlay(Color.line905).padding(.vertical, 12)

            valueRow905(title: "AI 引擎", value: AITranslateConfig.shared.provider.title, m) {
                vm.sheet = .aiTranslateSettings
            }

            translateFileRows905(m)

            if let captioner {
                Divider().overlay(Color.line905).padding(.vertical, 12)
                columnHeader905("AI 语言", m)
                AILanguageRows888(captioner: captioner)
                    .padding(.leading, m.checkWidth)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 44)   // 给关闭钮留位（同 901 右列）
    }

    /// AI 翻译整份外挂字幕 / 系统翻译（旧面板功能保留，888 事务化不假成功）
    @ViewBuilder private func translateFileRows905(_ m: SubsMetrics905) -> some View {
        if let c {
            Divider().overlay(Color.line905).padding(.vertical, 12)
            columnHeader905("翻译字幕文件", m)
            if c.loadedSubs.isEmpty {
                Text("还没有外挂字幕。先加载或搜索字幕，再回来翻译（内封字幕不支持翻译）。")
                    .font(.system(size: m.secondary)).foregroundStyle(Color.dim905)
                    .padding(.leading, m.checkWidth)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            } else {
                ForEach(Array(c.loadedSubs.enumerated()), id: \.offset) { _, s in
                    if aiTranslateOn {
                        actionRow905(icon: "sparkles",
                                     title: c.translating ? "翻译中…点按取消" : "AI 翻译 · \(s.name)", m) {
                            if c.translating { c.cancelTranslation888() }
                            else { Task { await c.aiTranslateSub(s.url, name: s.name) } }
                        }
                    }
                    actionRow905(icon: "translate",
                                 title: c.translating ? "翻译中…点按取消" : "系统翻译 · \(s.name)", m) {
                        if c.translating { c.cancelTranslation888() }
                        else { Task { await c.translateSub(s.url, name: s.name) } }
                    }
                }
            }
        }
    }

    private func selectAIMode905(_ mode: AISubtitleMode905) {
        guard let c, let captioner else { return }
        switch mode {
        case .off:
            stopAI905()
        case .live:
            settings.aiTranslate = false
            vm.selectSubtitleTrack(nil)   // 包逻辑：开 AI 关字幕轨
            startAI905(c, captioner)
        case .translate:
            settings.aiTranslate = true
            settings.aiShowOriginal = false
            settings.translateTarget = "zh-Hans"   // 标签承诺翻成中文，目标真设简体中文
            vm.selectSubtitleTrack(nil)
            startAI905(c, captioner)
        case .bilingual:
            settings.aiTranslate = true
            settings.aiShowOriginal = true
            settings.translateTarget = "zh-Hans"
            vm.selectSubtitleTrack(nil)
            startAI905(c, captioner)
        }
    }

    private func startAI905(_ c: PlayerController, _ captioner: LiveCaptioner) {
        guard !captioner.running, !captioner.starting888 else { return }
        Task { await c.toggleAICaptions() }
    }

    private func stopAI905() {
        guard let c, let captioner, captioner.running || captioner.starting888 else { return }
        Task { await c.toggleAICaptions() }
    }

    // MARK: Rows（包原值）

    private func columnHeader905(_ text: String, _ m: SubsMetrics905) -> some View {
        Text(text)
            .font(.system(size: m.header, weight: .semibold))
            .foregroundStyle(Color.dim905)
            .padding(.leading, m.checkWidth)
            .padding(.bottom, 10)
    }

    private func checkRow905(_ title: String, selected: Bool, _ m: SubsMetrics905,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: "checkmark")
                    .font(.system(size: m.row, weight: .semibold))
                    .foregroundStyle(.white)
                    .opacity(selected ? 1 : 0)
                    .frame(width: m.checkWidth, alignment: .leading)
                Text(title)
                    .font(.system(size: m.row, weight: selected ? .bold : .regular))
                    .foregroundStyle(selected ? Color.white : Color.dim905)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: m.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func actionRow905(icon: String, title: String, _ m: SubsMetrics905,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: m.row))
                    .frame(width: m.checkWidth, alignment: .leading)
                Text(title).font(.system(size: m.row)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.dim905)
            .frame(height: m.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func valueRow905(title: String, value: String, _ m: SubsMetrics905,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).foregroundStyle(Color.dim905)
                Spacer(minLength: 16)
                Text(value).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: m.secondary, weight: .semibold))
                    .foregroundStyle(Color.dim905)
            }
            .font(.system(size: m.row))
            .frame(height: m.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func stepButton905(_ icon: String, _ m: SubsMetrics905,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: m.secondary, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
    }
}
