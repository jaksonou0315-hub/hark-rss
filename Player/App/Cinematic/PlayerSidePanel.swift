import SwiftUI

// MARK: - 815 播放器侧边面板（用户 PlayerSidePanel.swift 数值原样）
// 横屏右侧浮动宽 340、竖屏底部 sheet；字幕与音频 / 弹幕 / AI 助手 / 选集四面板共用容器。
// 内容接 Hark 真实数据：字幕/音轨轨道、同步延迟、样式编辑器、弹幕设置、AI 助手、选集网格。

// MARK: - 面板类型
enum PlayerPanel: String, Identifiable {
    case subtitleAudio = "字幕与音频", danmaku = "弹幕", ai = "AI 助手", episodes = "选集"
    var id: String { rawValue }
}

// MARK: - 容器：横屏右侧浮动，竖屏底部
struct PlayerSidePanel<Content: View>: View {
    let title: String
    var trailingNote: String? = nil
    /// 横屏 340；竖屏 sheet 传 nil 撑满 sheet 宽（数值口径不变，只是不再窄一截）
    var width: CGFloat? = 340
    /// 内容自带滚动（弹幕 / AI 旧面板）时关掉容器 ScrollView，避免双层滚动
    var scrollsContent = true
    var onClose: () -> Void
    @ViewBuilder var content: () -> Content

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
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(white: 0.09).opacity(0.78), in: .rect(cornerRadius: 26, style: .continuous))
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.10), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(.large)   // 字号锁定
        .padding(10)
    }
}

// MARK: - 分段切换
struct PanelSegment<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var selection: T
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { v, t in
                Text(t)
                    .font(.system(size: 13, weight: v == selection ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(v == selection ? 1 : 0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .background { if v == selection {
                        RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.18))
                            .matchedGeometryEffect(id: "seg", in: ns) } }
                    .contentShape(.rect)
                    .onTapGesture { withAnimation(.snappy(duration: 0.25)) { selection = v } }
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
    @Binding var delay: Double                  // -5...5 秒
    var delayEnabled = true
    var width: CGFloat? = 340
    var onSearchOnline: () -> Void
    var onClose: () -> Void
    /// 原字幕面板多出的功能（副字幕 / AI 翻译 / 导入等），挂在字幕页签下方不丢
    @ViewBuilder var extras: () -> Extras
    /// 样式页签接真实字幕样式编辑器
    @ViewBuilder var styleContent: () -> StyleContent
    @State private var tab: Tab

    init(subtitles: [(id: String, name: String, source: String)],
         audios: [(id: String, name: String, source: String)],
         selectedSubtitle: Binding<String?>,
         selectedAudio: Binding<String>,
         delay: Binding<Double>,
         delayEnabled: Bool = true,
         width: CGFloat? = 340,
         initialTab: Tab = .subtitle,
         onSearchOnline: @escaping () -> Void,
         onClose: @escaping () -> Void,
         @ViewBuilder extras: @escaping () -> Extras,
         @ViewBuilder styleContent: @escaping () -> StyleContent) {
        self.subtitles = subtitles
        self.audios = audios
        self._selectedSubtitle = selectedSubtitle
        self._selectedAudio = selectedAudio
        self._delay = delay
        self.delayEnabled = delayEnabled
        self.width = width
        self.onSearchOnline = onSearchOnline
        self.onClose = onClose
        self.extras = extras
        self.styleContent = styleContent
        self._tab = State(initialValue: initialTab)
    }

    var body: some View {
        PlayerSidePanel(title: "字幕与音频", width: width, onClose: onClose) {
            VStack(alignment: .leading, spacing: 12) {
                PanelSegment(items: [(.subtitle, "字幕"), (.audio, "音频"), (.style, "样式")], selection: $tab)
                switch tab {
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
                        Button("−") { delay = max(-5, delay - 0.1) }
                        Slider(value: $delay, in: -5...5, step: 0.1).tint(.white)
                        Button("+") { delay = min(5, delay + 0.1) }
                        Text(String(format: "%.1fs", delay)).font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.6)).frame(width: 40, alignment: .trailing)
                    }
                    .padding(.horizontal, 14).frame(height: 42)
                    .background(.white.opacity(0.06), in: .rect(cornerRadius: 14))
                    .disabled(!delayEnabled)
                    .opacity(delayEnabled ? 1 : 0.4)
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
    @State private var page = 0
    private let perPage = 25
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)

    private var currentIndex: Int { items.firstIndex(where: { $0.id == currentID }) ?? 0 }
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
        .onAppear { page = currentIndex / perPage }
        .onChange(of: items.count) { _, _ in page = min(page, max(0, pages - 1)) }
    }
}

// MARK: - 接真实数据（vm 包装）

/// 字幕与音频侧面板：轨道 / 同步 / 样式全接现有内核与设置，原面板多出功能挂 extras 不丢
struct CPSubtitleAudioSidePanel: View {
    @ObservedObject var vm: CPPlayerViewModel
    var width: CGFloat? = 340
    var initialTab: SubtitleAudioPanel<AnyView, AnyView>.Tab = .subtitle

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
                set: { v in
                    guard let c = vm.controller else { return }
                    c.subDelayMs = Int((v * 1000).rounded())
                    c.engine.setSubDelay(ms: c.subDelayMs)
                }
            ),
            delayEnabled: vm.controller != nil,
            width: width,
            initialTab: initialTab,
            onSearchOnline: { vm.togglePanel(.subtitles) },
            onClose: { vm.closePanel() },
            extras: {
                AnyView(Group {
                    if let c = vm.controller {
                        CPSubtitleSettingsPanel(vm: vm, c: c, captioner: c.captioner, extrasOnly815: true)
                    } else {
                        Text("当前内核（\(vm.backend.engineName)）只支持片源内封字幕，在线搜索可加载外挂字幕。")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.42))
                    }
                })
            },
            styleContent: {
                AnyView(SubtitleStyleEditor())
            }
        )
    }
}

/// 选集侧面板：季分段 / 顺序播放 / 进度条保留原功能，网格换用户数字格
struct CPEpisodeSidePanel: View {
    @ObservedObject var vm: CPPlayerViewModel
    var width: CGFloat? = 340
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
                                     selection: Binding(get: { currentSeason ?? "" }, set: { season = $0 }))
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
            }
        )
        .id(currentSeason ?? "")
    }
}
