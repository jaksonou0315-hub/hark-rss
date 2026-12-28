import SwiftUI
import UIKit

// MARK: - 917 抽屉面板（只剩更多面板子页三件：播放信息 / 字幕搜索中心 / 画面设置）
// 900 控制层、908 字幕/弹幕旧侧面板、903 倍速面板、899 选集浮层已由 ATV 套
// （ATVPlayer917.swift）替代删除；此处只留底部抽屉容器常量、面板骨架行组件、
// 信息/画面两面板与设置 sheet。字幕搜索中心在 CPWorkspaces.swift。

enum CPLayout {
    /// 播放页 ZStack 的坐标空间名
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



    static func drawerHeight(_ size: CGSize) -> CGFloat {
        (size.width > size.height ? drawerRatioLandscape : drawerRatioPortrait) * size.height
    }

    /// 播放页整页 ignoresSafeArea，抽屉 / 菜单自己避开灵动岛与 Home 条
    @MainActor static var safeInsets: UIEdgeInsets {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return (windows.first(where: \.isKeyWindow) ?? windows.first)?.safeAreaInsets ?? .zero
    }
}


struct CPPanelPage<Content: View, Trailing: View, Footer: View>: View {
    let title: String
    let subtitle: String
    let onClose: () -> Void
    var spacing: CGFloat = 12
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: CPLayout.headerSpacing) {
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
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: spacing) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            footer()
        }
        .padding(CPLayout.padding)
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
    /// 820 搜索中心词上提播放页，旋转不丢
    @Binding var subtitleCenterQuery820: String
    @AppStorage("ctl.rotateButton") private var rotateButton851 = true   // 851 显示转屏按钮开关

    var body: some View {
        Group {
            switch panel {
            case .source:
                sourcePanel
            case .subtitles:
                CPSubtitleSearchCenter(vm: vm, onClose: { vm.closePanel() }, query: $subtitleCenterQuery820)
            case .display:
                displayPanel
            case .more:
                EmptyView()   // 840 更多走 VideoMorePanel（播放页 overlay）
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
                    // 942 复用设置页白底口径（758），不再海军蓝 Form
                    List { Group { SubtitleStyleEditor(positionEnabled851: vm.controller?.engine is MPVEngine) }.glassRows() }.whitePage758()
                        .navigationTitle("字幕样式")
                case .aiTranslateSettings:
                    // 942 复用设置页卡片版（694）白底，不再海军蓝 Form Section 版
                    ScrollView {
                        VStack(spacing: 24) { AITranslateSettings(card694: true) }
                            .padding(.top, 8).padding(.bottom, 32)
                    }
                    .whitePage758()
                    .scrollDismissesKeyboard(.interactively)
                    .navigationTitle("AI 翻译设置")
                }
            }
            .scrollContentBackground(.hidden)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
        }
        .preferredColorScheme(.light)   // 942 两页都白底（758），钉浅色防深字压深底
        .dynamicTypeSize(.large)   // 942 字号锁定
    }
}
