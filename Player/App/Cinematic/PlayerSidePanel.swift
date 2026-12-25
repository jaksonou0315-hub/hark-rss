import SwiftUI
import UIKit

// MARK: - 815 播放器侧边面板（用户 PlayerSidePanel.swift 数值原样）
// 横屏右侧浮动宽 340、竖屏底部 sheet；字幕与音频 / 弹幕 / AI 助手 / 选集四面板共用容器。
// 内容接 Hark 真实数据：字幕/音轨轨道、同步延迟、样式编辑器、弹幕设置、AI 助手、选集网格。
// 818：删未使用的 PlayerPanel 死代码（真实面板枚举是 CPPlayerPanel）；面板内状态（页签/季/分页）
// 改 Binding 上提到 CPPlayerScreen，横竖旋转重建容器不重置。

// MARK: - 容器：横屏右侧浮动，竖屏底部
struct PlayerSidePanel<Content: View>: View {
    let title: String
    var trailingNote: String? = nil
    /// 横屏 340；竖屏 sheet 传 nil 撑满 sheet 宽（数值口径不变，只是不再窄一截）
    var width: CGFloat? = 340
    /// 内容自带滚动（弹幕 / AI 旧面板）时关掉容器 ScrollView，避免双层滚动
    var scrollsContent = true
    var onClose: () -> Void
    /// 818 横屏浮动面板键盘高度：播放页 ignoresSafeArea，键盘不会自动顶起面板，手动补底内边距
    @State private var keyboardHeight818: CGFloat = 0
    @ViewBuilder var content: () -> Content

    /// 818 底内边距 16（与横/顶一致，AI 输入框不再贴底）；横屏再加键盘避让，
    /// 竖屏 sheet 系统自己避让键盘，不重复加。外层 padding 10 已占屏底 10，键盘高扣掉它。
    private var bottomPadding818: CGFloat {
        guard width != nil else { return 16 }
        return 16 + max(0, keyboardHeight818 - 10)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.system(size: 18, weight: .bold))
                if let trailingNote {
                    Text(trailingNote).font(.system(size: 13)).foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.12), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭面板")
            }
            if scrollsContent {
                ScrollView { content() }.scrollIndicators(.hidden)
            } else {
                content()
            }
        }
        .foregroundStyle(.white)
        .padding([.horizontal, .top], 16)
        .padding(.bottom, bottomPadding818)
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(white: 0.09).opacity(0.78), in: .rect(cornerRadius: 26, style: .continuous))
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.10), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(.large)   // 字号锁定
        .padding(10)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard width != nil,
                  let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            // 只认贴屏底的键盘（iPad 浮动键盘不顶面板）；frame 为屏幕坐标，与 key window 高比
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            let screenH = (windows.first(where: \.isKeyWindow) ?? windows.first)?.bounds.height ?? frame.maxY
            let h = frame.maxY >= screenH - 1 ? frame.height : 0
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
            withAnimation(.easeOut(duration: duration)) { keyboardHeight818 = h }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { note in
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
            withAnimation(.easeOut(duration: duration)) { keyboardHeight818 = 0 }
        }
    }
}

// MARK: - 分段切换
// 818 段数 ≤4 照用户数值等分；>4（250 集分页 / 10 季）改横滑，每段最小宽 56 不挤压截断，选中段自动滚入
struct PanelSegment<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var selection: T
    @Namespace private var ns

    private func segment(_ v: T, _ t: String, fill: Bool) -> some View {
        Text(t)
            .font(.system(size: 13, weight: v == selection ? .semibold : .regular))
            .foregroundStyle(.white.opacity(v == selection ? 1 : 0.7))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, fill ? 0 : 12)
            .frame(maxWidth: fill ? .infinity : nil)
            .frame(minWidth: fill ? nil : 56)
            .frame(height: 30)
            .background { if v == selection {
                RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.18))
                    .matchedGeometryEffect(id: "seg", in: ns) } }
            .contentShape(.rect)
            .onTapGesture { withAnimation(.snappy(duration: 0.25)) { selection = v } }
    }

    var body: some View {
        Group {
            if items.count <= 4 {
                HStack(spacing: 0) {
                    ForEach(items, id: \.0) { v, t in segment(v, t, fill: true) }
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(items, id: \.0) { v, t in segment(v, t, fill: false).id(v) }
                        }
                    }
                    .onAppear { proxy.scrollTo(selection, anchor: .center) }
                    .onChange(of: selection) { _, v in
                        withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(v, anchor: .center) }
                    }
                }
            }
        }
        .padding(2)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 10))
    }
}

// MARK: - 字幕与音频
struct SubtitleAudioPanel<Extras: View, StyleContent: View>: View {
    enum Tab { case subtitle, audio, style }
    let subtitles: [(id: String, name: String, source: String)]
    let audios: [(id: String, name: String, source: String)]
    @Binding var selectedSubtitle: String?      // nil = 关闭
    @Binding var selectedAudio: String
    @Binding var delay: Double                  // -5...5 秒（存量超界时滑杆范围临时扩到存量，见 delayRange818）
    var delayEnabled = true
    /// 851 延迟禁用原因（原生内核空实现），显示在滑杆下方
    var delayNote851: String? = nil
    var width: CGFloat? = 340
    /// 818 页签状态上提 CPPlayerScreen，旋转重建不重置
    @Binding var tab: Tab
    /// 818 操控设置 btnSub/btnAudio 真生效：关掉的页签不显示（样式随字幕）；两个都关时兜底全显
    var showSubtitleTab = true
    var showAudioTab = true
    /// 818 存量延迟超 ±5（旧版 chips 无上限攒的）：滑杆范围扩到含存量，首拖不跳回 ±5，文本照实显示
    @State private var delayRange818: ClosedRange<Double> = -5...5
    var onSearchOnline: () -> Void
    var onClose: () -> Void
    /// 原字幕面板多出的功能（副字幕 / AI 翻译 / 导入等），挂在字幕页签下方不丢
    @ViewBuilder var extras: () -> Extras
    /// 样式页签接真实字幕样式编辑器
    @ViewBuilder var styleContent: () -> StyleContent

    private var visibleTabs818: [(Tab, String)] {
        let sub = showSubtitleTab || !showAudioTab
        let aud = showAudioTab || !showSubtitleTab
        var items: [(Tab, String)] = []
        if sub { items.append((.subtitle, "字幕")) }
        if aud { items.append((.audio, "音频")) }
        if sub { items.append((.style, "样式")) }
        return items
    }
    private var effectiveTab818: Tab {
        visibleTabs818.contains { $0.0 == tab } ? tab : (visibleTabs818.first?.0 ?? .subtitle)
    }

    private var panelTitle818: String {
        let sub = showSubtitleTab || !showAudioTab
        let aud = showAudioTab || !showSubtitleTab
        if sub && aud { return "字幕与音频" }
        return sub ? "字幕" : "音频"
    }

    var body: some View {
        PlayerSidePanel(title: panelTitle818, width: width, onClose: onClose) {
            VStack(alignment: .leading, spacing: 12) {
                PanelSegment(items: visibleTabs818,
                             selection: Binding(get: { effectiveTab818 }, set: { tab = $0 }))
                switch effectiveTab818 {
                case .subtitle:
                    group {
                        optionRow("关闭", nil, selectedSubtitle == nil) { selectedSubtitle = nil }
                        ForEach(subtitles, id: \.id) { s in
                            optionRow(s.name, s.source, selectedSubtitle == s.id) { selectedSubtitle = s.id }
                        }
                        Button(action: onSearchOnline) {
                            HStack { Text("在线搜索字幕…"); Spacer(); Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(.white.opacity(0.4)) }
                                .font(.system(size: 15)).padding(.horizontal, 14).frame(height: 42).contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                    Text("同步").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).padding(.leading, 4)
                    HStack(spacing: 10) {
                        Button("−") { delay = max(delayRange818.lowerBound, delay - 0.1) }
                        Slider(value: $delay, in: delayRange818, step: 0.1).tint(.white)
                        Button("+") { delay = min(delayRange818.upperBound, delay + 0.1) }
                        Text(String(format: "%.1fs", delay)).font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.6)).frame(width: 40, alignment: .trailing)
                    }
                    .padding(.horizontal, 14).frame(height: 42)
                    .background(.white.opacity(0.06), in: .rect(cornerRadius: 14))
                    .disabled(!delayEnabled)
                    .opacity(delayEnabled ? 1 : 0.4)
                    if let delayNote851 {
                        Text(delayNote851).font(.system(size: 11)).foregroundStyle(.white.opacity(0.42))
                            .padding(.leading, 4)
                    }
                    extras()
                case .audio:
                    group {
                        if audios.isEmpty {
                            Text("没有可选音轨").font(.system(size: 15)).foregroundStyle(.white.opacity(0.45))
                                .padding(.horizontal, 14).frame(height: 42)
                        }
                        ForEach(audios, id: \.id) { a in
                            optionRow(a.name, a.source, selectedAudio == a.id) { selectedAudio = a.id }
                        }
                    }
                case .style:
                    styleContent()
                }
            }
            .padding(.bottom, 16)
            .onAppear {
                // 818 存量超 ±5 时把滑杆范围扩到存量（向上取整到 0.5），首拖从真实值走不跳回
                if delay > 5 { delayRange818 = -5...(delay * 2).rounded(.up) / 2 }
                else if delay < -5 { delayRange818 = (delay * 2).rounded(.down) / 2...5 }
            }
        }
    }

    private func group<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) { c() }
            .background(.white.opacity(0.06), in: .rect(cornerRadius: 14))
    }

    private func optionRow(_ name: String, _ source: String?, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(name).font(.system(size: 15)).lineLimit(1)
                if let source, !source.isEmpty { Text(source).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45)) }
                Spacer()
                if on { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)) }
            }
            .padding(.horizontal, 14).frame(height: 42).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 选集
struct EpisodePanel<Header: View, Footer: View>: View {
    struct Item: Identifiable {
        let id: String
        let number: Int
        let title: String
        let watched: Bool
    }
    let items: [Item]
    let currentID: String
    var width: CGFloat? = 340
    var onSelect: (Item) -> Void
    var onClose: () -> Void
    /// 多季时的季分段 / 顺序播放等原功能
    @ViewBuilder var header: () -> Header
    /// 选集下方进度条等原功能
    @ViewBuilder var footer: () -> Footer
    /// 818 分页上提 CPPlayerScreen，旋转/二级呈现返回不重置；新开面板时由播放页定位到当前集页
    @Binding var page: Int
    private let perPage = 25
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)

    private var pageItems: [Item] {
        let start = page * perPage
        guard start < items.count else { return [] }
        return Array(items[start..<min(items.count, start + perPage)])
    }

    var body: some View {
        let pages = max(1, Int(ceil(Double(items.count) / Double(perPage))))
        PlayerSidePanel(title: "选集", trailingNote: "共 \(items.count) 集", width: width, onClose: onClose) {
            VStack(spacing: 12) {
                header()
                if pages > 1 {
                    PanelSegment(items: (0..<pages).map { p in
                        (p, "\(p * perPage + 1)–\(min(items.count, (p + 1) * perPage))")
                    }, selection: $page)
                }
                LazyVGrid(columns: cols, spacing: 8) {
                    ForEach(pageItems) { ep in
                        let on = ep.id == currentID
                        Button { onSelect(ep) } label: {
                            Text("\(ep.number)")
                                .font(.system(size: 15, weight: on ? .bold : .regular))
                                .foregroundStyle(on ? .black : .white)
                                .frame(maxWidth: .infinity).frame(height: 40)
                                .background(on ? .white : .white.opacity(0.08), in: .rect(cornerRadius: 10))
                                .overlay(alignment: .bottom) {
                                    if ep.watched && !on {
                                        Capsule().fill(.white.opacity(0.5)).frame(height: 2).padding(.horizontal, 8).padding(.bottom, 5)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("第 \(ep.number) 集 \(ep.title)")
                    }
                }
                footer()
            }
            .padding(.bottom, 16)
        }
        // 818 不再 onAppear 定位（旋转重建会冲掉用户翻到的页）；只夹分页不越界
        .onAppear { page = min(max(0, page), max(0, pages - 1)) }
        .onChange(of: items.count) { _, _ in page = min(max(0, page), max(0, pages - 1)) }
    }
}

// MARK: - 接真实数据（vm 包装）

/// 字幕与音频侧面板：轨道 / 同步 / 样式全接现有内核与设置，原面板多出功能挂 extras 不丢
struct CPSubtitleAudioSidePanel: View {
    @ObservedObject var vm: CPPlayerViewModel
    var width: CGFloat? = 340
    /// 818 页签/字幕搜索词上提播放页；btnSub/btnAudio 决定页签显隐
    @Binding var tab: SubtitleAudioPanel<AnyView, AnyView>.Tab
    @Binding var subtitleSearch: String
    var showSubtitleTab = true
    var showAudioTab = true

    var body: some View {
        SubtitleAudioPanel(
            subtitles: vm.subtitleTrackOptions.map { (id: String($0.id), name: $0.title, source: $0.language) },
            audios: vm.audioTrackOptions.map { (id: String($0.id), name: $0.title, source: $0.language) },
            selectedSubtitle: Binding(
                get: { vm.selectedSubtitleTrackID.map(String.init) },
                set: { vm.selectSubtitleTrack($0.flatMap(Int.init)) }
            ),
            selectedAudio: Binding(
                get: { vm.selectedAudioTrackID.map(String.init) ?? "" },
                set: { if let id = Int($0) { vm.selectAudioTrack(id) } }
            ),
            delay: Binding(
                get: { Double(vm.controller?.subDelayMs ?? 0) / 1000 },
                // 851 走控制器入口：AV 原生内核数值不动+明说，滑杆不假动
                set: { v in vm.controller?.setSubDelay851(seconds: v) }
            ),
            delayEnabled: vm.controller?.subDelaySupported851 ?? false,
            delayNote851: (vm.controller != nil && vm.controller?.subDelaySupported851 == false)
                ? (vm.controller?.request.hls115 == true
                    ? "115 HLS 原生内核不支持字幕延迟"
                    : "原生内核不支持字幕延迟，导入外挂字幕切换 MPV 后可调")
                : nil,
            width: width,
            tab: $tab,
            showSubtitleTab: showSubtitleTab,
            showAudioTab: showAudioTab,
            onSearchOnline: { vm.togglePanel(.subtitles) },
            onClose: { vm.closePanel() },
            extras: {
                AnyView(Group {
                    if let c = vm.controller {
                        CPSubtitleSettingsPanel(vm: vm, c: c, captioner: c.captioner, extrasOnly815: true,
                                                subtitleSearch: $subtitleSearch)
                    } else {
                        Text("当前内核（\(vm.backend.engineName)）只支持片源内封字幕，在线搜索可加载外挂字幕。")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.42))
                    }
                })
            },
            styleContent: {
                // 851 字幕位置只 MPV 有效，非 MPV 禁用标注
                AnyView(SubtitleStyleEditor(positionEnabled851: vm.controller?.engine is MPVEngine))
            }
        )
    }
}

/// 选集侧面板：季分段 / 顺序播放 / 进度条保留原功能，网格换用户数字格
struct CPEpisodeSidePanel: View {
    @ObservedObject var vm: CPPlayerViewModel
    var width: CGFloat? = 340
    /// 818 季/分页上提播放页，旋转不重置
    @Binding var season: String?
    @Binding var page: Int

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
        EpisodePanel(
            items: shown.map { EpisodePanel<AnyView, AnyView>.Item(id: $0.id, number: $0.number, title: $0.title, watched: $0.isWatched) },
            currentID: vm.selectedEpisodeID,
            width: width,
            onSelect: { item in
                if let ep = shown.first(where: { $0.id == item.id }) { vm.loadEpisode(ep) }
            },
            onClose: { vm.closePanel() },
            header: {
                AnyView(VStack(alignment: .leading, spacing: 12) {
                    if seasons.count > 1 {
                        PanelSegment(items: seasons.map { ($0, $0) },
                                     selection: Binding(get: { currentSeason ?? "" }, set: { s in
                                         season = s
                                         // 818 换季分页定位到当前集所在页（不在该季则第 1 页），不再靠 .id 重建重置
                                         let eps = vm.episodes.filter { $0.season == s }
                                         let idx = eps.firstIndex(where: { $0.id == vm.selectedEpisodeID }) ?? 0
                                         page = idx / 25
                                     }))
                    }
                    Button { vm.isSequentialPlayback.toggle() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold))
                            Text("顺序播放").font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(vm.isSequentialPlayback ? 1 : 0.4))
                        .frame(height: 24)
                    }
                    .buttonStyle(.plain)
                })
            },
            footer: {
                AnyView(CPTimeline(vm: vm).foregroundStyle(.white).padding(.top, 4))
            },
            page: $page
        )
    }
}
