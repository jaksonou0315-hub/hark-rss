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
    static let menuMaxHeight: CGFloat = 300
    static let menuMinHeight: CGFloat = 120
    static let menuCorner: CGFloat = 18
    static let menuGap: CGFloat = 8
    static let menuEdge: CGFloat = 12

    // 904 旧选集抽屉卡片尺寸常量删（899 浮层自带 metrics）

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
    /// 820 搜索中心词上提播放页，旋转不丢（906 AI助手草稿随页删）
    @Binding var subtitleCenterQuery820: String
    @AppStorage("ctl.rotateButton") private var rotateButton851 = true   // 851 显示转屏按钮开关


    var body: some View {
        Group {
            switch panel {
            case .episodes:
                EmptyView()   // 899 选集走全屏浮层
            case .source:
                sourcePanel
            case .subtitles:
                CPSubtitleSearchCenter(vm: vm, onClose: { vm.closePanel() }, query: $subtitleCenterQuery820)
            case .audio:
                EmptyView()   // 905 音频栏在三栏浮层
            case .display:
                displayPanel
            case .more:
                EmptyView()   // 840 更多走 VideoMorePanel（播放页 overlay），不进锚定菜单
            case .subtitleSettings:
                EmptyView()   // 905 三栏浮层在播放页主层呈现
            case .danmakuSettings:
                EmptyView()   // 901 弹幕浮层在播放页主层呈现
            case .speed:
                EmptyView()   // 903 倍速浮层在播放页主层呈现
            }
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

    /// 840 画面比例真接（与更多面板同一状态）；851 删与原始重复且永不选中的「自动」，
    /// 填充选中态照实显示「填充」（旧 get 把 fill 映射成原始，与实际画面对不上）
    private var aspectSelection: Binding<String> {
        Binding(
            get: { vm.moreState840.aspect.rawValue },
            set: { v in
                vm.moreState840.aspect = VideoAspect(rawValue: v) ?? .original
            }
        )
    }

    // 907 编译修复：906 清理误删 sourcePanel 定义，恢复播放信息面板（真实源信息）
    private var sourcePanel: some View {
        CPPanelPage(title: "播放信息", subtitle: "来源与轨道信息", onClose: { vm.closePanel() }) {
            cpInfoGrid {
                cpInfoRow("来源", vm.sourceName)
                cpInfoRow("类型", vm.sourceType)
                cpInfoRow("分辨率", vm.sourceResolution)
                cpInfoRow("编码", vm.sourceCodec)
                cpInfoRow("字幕", vm.subtitleStatus)
                cpInfoRow("音频", vm.audioStatus)
            }
        }
    }

    private var displayPanel: some View {
        CPPanelPage(title: "画面设置", subtitle: "画面比例与填充方式", onClose: { vm.closePanel() }) {
            cpSectionLabel("画面比例")
            cpOptionChips(["原始", "填充", "16:9", "4:3"], selection: aspectSelection)
            cpSectionLabel("画面填充")
            cpOptionChips(["适应", "填充", "拉伸"], selection: fitSelection)
            // 851 操控设置「显示转屏按钮」关掉时不显示转屏行
            if !Device.isPad && rotateButton851 {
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
}

// 905 旧字幕面板 CPSubtitleSettingsPanel 删净（功能分挂三栏：副字幕/翻译文件/AI 语言/导入）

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
                    // 851 字幕位置只 MPV 有效：非 MPV 时编辑器内禁用并标注
                    List { Group { SubtitleStyleEditor(positionEnabled851: vm.controller?.engine is MPVEngine) }.glassRows() }.glassPage()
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

