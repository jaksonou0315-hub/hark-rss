import SwiftUI

// 798 书房页面统一框架（用户 StudyChrome.swift 原值接入）：
// StudyMetrics 44/16/8/76/110、ink #2A1F17、inkSoft、玻璃圆钮 44、
// GlassSegmented 200×44、StudyTopBar、StudyHeaderTitle、studyChrome()。
// 适配（数值不变）：部署目标 iOS 18，用户 glassEffect/GlassEffectContainer
// 为 iOS 26 API，按 789 先例走全应用 glass(in:interactive:)（iOS 26 真
// Glass.clear interactive，旧系统回退）；GlassEffectContainer 仅 iOS 26
// 包裹、旧系统直出。旧 ReaderTopButtons.swift 的 GlassCircleLabel/Button
// 合并到本文件去重，ReaderTop（ink/top791/side791）一并迁入，旧文件删除。
// 字号锁定 dynamicTypeSize(.large) 由 studyChrome() 统一挂。

// MARK: - 统一尺寸
enum StudyMetrics {
    static let buttonSize: CGFloat = 44
    static let sideMargin: CGFloat = 16
    static let topBarTop: CGFloat = 8
    /// 头图标题顶部让出：8 + 44 + 24
    static let titleInset: CGFloat = 76
    /// 内容底部让出底栏（底栏高 + 下边距 + 空隙）
    static let tabBarClearance: CGFloat = 110
}

private let ink = Color(red: 0.165, green: 0.122, blue: 0.09)   // #2A1F17
private let inkSoft = Color(red: 0.43, green: 0.36, blue: 0.30)

/// 789/791 顶钮口径保留：ink 与安全区顶+6/左右16 落点（未套框架的页仍用）
enum ReaderTop {
    static let ink = Color(red: 0.165, green: 0.122, blue: 0.09) // #2A1F17
    @MainActor static var top791: CGFloat {
        let safe = (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first?.keyWindow?.safeAreaInsets.top) ?? 0
        return safe + 6
    }
    static let side791: CGFloat = 16
}

// MARK: - 圆形透明玻璃按钮
struct GlassCircleLabel: View {
    let systemName: String
    var size994: CGFloat = StudyMetrics.buttonSize   // 994 iPad 竖屏顶钮可放大，默认 44 不变
    var icon994: CGFloat = 17
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: icon994, weight: .semibold))
            .foregroundStyle(ink)
            .shadow(color: .white.opacity(0.6), radius: 2)
            .frame(width: size994, height: size994)
            .contentShape(.circle)
            .glass(in: Circle(), interactive: true)
    }
}

struct GlassCircleButton: View {
    let systemName: String
    var size994: CGFloat = StudyMetrics.buttonSize
    var icon994: CGFloat = 17
    var action: () -> Void = {}
    var body: some View {
        Button(action: action) { GlassCircleLabel(systemName: systemName, size994: size994, icon994: icon994) }
            .buttonStyle(.plain)
    }
}

// MARK: - 顶部胶囊切换（电子书 / 漫画），高度与按钮一致
struct GlassSegmented<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var selection: T
    /// 798 切换前钩子（收键盘/预置根标记等宿主逻辑，默认无）
    var onSelect: ((T) -> Void)? = nil
    var width994: CGFloat = 200   // 994 iPad 竖屏胶囊放大，默认 200×44 字16 不变
    var height994: CGFloat = StudyMetrics.buttonSize
    var font994: CGFloat = 16
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { value, title in
                let on = value == selection
                Text(title)
                    .font(.system(size: font994, weight: .semibold))
                    .foregroundStyle(on ? .white : ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        if on {
                            Capsule().fill(ink)
                                .matchedGeometryEffect(id: "pill", in: ns)
                        }
                    }
                    .contentShape(.capsule)
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(on ? [.isSelected, .isButton] : [.isButton])
                    .onTapGesture {
                        guard selection != value else { return }
                        onSelect?(value)
                        withAnimation(.snappy(duration: 0.28)) { selection = value }
                    }
            }
        }
        .padding(4)
        .frame(width: width994, height: height994)
        .glass(in: Capsule(), interactive: true)
    }
}

// MARK: - 顶栏：返回 · 中间（可选） · 更多（可选）
struct StudyTopBar<Center: View, MenuContent: View>: View {
    var onBack: (() -> Void)?
    var showsMenu: Bool
    /// 798 菜单触发钮可替换：原底部菜单口径（623/787）接原触发钮，不改系统 Menu；
    /// 为 nil 时用框架 Menu { menu() } + ellipsis 玻璃钮（用户原写法）
    var menuButton: AnyView? = nil
    var buttonSize994: CGFloat = StudyMetrics.buttonSize
    var sideMargin994: CGFloat = StudyMetrics.sideMargin
    @ViewBuilder var center: () -> Center
    @ViewBuilder var menu: () -> MenuContent

    var body: some View {
        studyGlassContainer798 {
            ZStack {
                HStack {
                    if let onBack {
                        GlassCircleButton(systemName: "chevron.left", size994: buttonSize994, icon994: buttonSize994 > 44 ? 19 : 17, action: onBack)
                            .accessibilityLabel("返回")   // 818 返回钮无障碍标签（原纯图标读不出）
                    }
                    Spacer()
                    if showsMenu {
                        if let menuButton {
                            menuButton
                        } else {
                            Menu { menu() } label: { GlassCircleLabel(systemName: "ellipsis", size994: buttonSize994, icon994: buttonSize994 > 44 ? 19 : 17) }
                                .accessibilityLabel("更多")   // 818 同返回钮补标签
                        }
                    }
                }
                center()
            }
        }
        .frame(height: buttonSize994)
        .padding(.horizontal, sideMargin994)
        .padding(.top, StudyMetrics.topBarTop)
    }
}

/// GlassEffectContainer 为 iOS 26 API：26 包裹、旧系统直出（数值不变）
/// 961 frontend 崩溃避让：泛型+builder+available 分支 AnyView 写死
private func studyGlassContainer798<Content: View>(@ViewBuilder content: () -> Content) -> AnyView {
    if #available(iOS 26.0, *) {
        return AnyView(GlassEffectContainer { content() })
    }
    return AnyView(content())
}

// MARK: - 头图标题（首页左对齐 / 子页居中）
struct StudyHeaderTitle: View {
    let title: String
    var subtitle: String? = nil
    var centered = false

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 6) {
            Text(title)
                .font(.system(size: centered ? 28 : 26, weight: .bold))
                .foregroundStyle(ink)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(inkSoft)
            }
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        .padding(.horizontal, 20)
        .padding(.top, StudyMetrics.titleInset)
    }
}

// MARK: - 页面一行接入
extension View {
    /// 书房背景页面统一框架：顶栏 + 底部让出底栏 + 隐藏系统导航栏
    /// 958 泛型默认闭包（= { EmptyView() }）改重载：核心版 center/menu 必传，
    /// 其余三版显式转发 EmptyView，不再靠默认闭包推断泛型（调用口径不变）。
    func studyChrome<C: View, M: View>(
        onBack: (() -> Void)? = nil,
        showsMenu: Bool = true,
        buttonSize994: CGFloat = StudyMetrics.buttonSize,
        sideMargin994: CGFloat = StudyMetrics.sideMargin,
        menuButton: AnyView? = nil,
        @ViewBuilder center: @escaping () -> C,
        @ViewBuilder menu: @escaping () -> M
    ) -> some View {
        self
            // 818 contentMargins 经环境渗入所有后代滚动容器：纵向主滚动吃 110
            // 让底栏，页内横滑容器须各自显式 .contentMargins(.bottom, 0, for:
            // .scrollContent) 覆盖（电子书主页两条横排已覆盖），否则横排多 110 空白
            .contentMargins(.bottom, StudyMetrics.tabBarClearance, for: .scrollContent)
            .overlay(alignment: .top) {
                StudyTopBar(onBack: onBack, showsMenu: showsMenu, menuButton: menuButton,
                            buttonSize994: buttonSize994, sideMargin994: sideMargin994,
                            center: center, menu: menu)
            }
            .toolbar(.hidden, for: .navigationBar)
            .dynamicTypeSize(.large)   // 字号锁定，不跟系统文字大小变
    }

    /// 958 重载：无 center 无 menu（现全部调用点走此版）
    func studyChrome(
        onBack: (() -> Void)? = nil,
        showsMenu: Bool = true,
        buttonSize994: CGFloat = StudyMetrics.buttonSize,
        sideMargin994: CGFloat = StudyMetrics.sideMargin,
        menuButton: AnyView? = nil
    ) -> some View {
        studyChrome(onBack: onBack, showsMenu: showsMenu,
                    buttonSize994: buttonSize994, sideMargin994: sideMargin994,
                    menuButton: menuButton,
                    center: { EmptyView() }, menu: { EmptyView() })
    }
    // 961 删 958 center-only/menu-only 两死泛型重载（全工程零调用，全部调用走无参版）

}
