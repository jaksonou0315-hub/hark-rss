import SwiftUI
import UIKit

// 1.23.490 所有页面底部菜单统一用影视模块的这个：影视的底部菜单是 RootView 的系统 TabView
// （媒体库/文件源/服务器/设置 + 右侧独立搜索圆钮，iOS 26 液态玻璃胶囊、选中态高亮胶囊、
// 下滑缩小 minimizingTabBar）。音乐/电台/播客/有声书都在媒体库 tab 内，本来就用这一套；
// 电子书/漫画是全屏 cover（电子书原先无底部菜单、漫画自带书架/我的系统 TabView），
// 系统 TabView 没法在 cover 里原样复用，故抽这个同款玻璃胶囊组件给它们套：
// 主胶囊（图标+文字、选中高亮）+ 右侧独立搜索圆钮，尺寸/样式照根菜单。
// 点根菜单项 = 发通知让 RootView 切 tab + 本页 dismiss 退出全屏；各频道自己的功能项保留在主胶囊里。

extension Notification.Name {
    /// 1.23.490 电子书/漫画全屏页点底部菜单根项：object = 根 tab 号（816 起：0媒体库 1直播 2来源 3设置 4搜索）
    static let harkSwitchRootTab490 = Notification.Name("hark.switchRootTab490")
}

struct HarkBottomMenuItem490: Identifiable {
    let id: String
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
}

/// 1.23.490 影视同款底部菜单：主玻璃胶囊 + 右侧搜索圆钮。dark = 深色页（白字），浅色页（电子书奶油/漫画纸面）深字。
struct HarkBottomMenu490: View {
    let items: [HarkBottomMenuItem490]
    var dark: Bool = false
    var onSearch: (() -> Void)? = nil
    /// 579 底部弹窗打开时隐藏底栏：弹窗 overlay 在子页内、底栏是根视图
    /// safeAreaInset，层级上底栏压在弹窗+暗幕之上。隐藏只淡出+停触摸，
    /// safeAreaInset 占高不变，内容不跳；关弹窗恢复。
    var hidden: Bool = false

    private var fg: Color { dark ? .white : Color(red: 0.16, green: 0.13, blue: 0.11) }
    private var fgDim: Color { fg.opacity(0.62) }

    var body: some View {
        menuRow
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
            .animation(.snappy(duration: 0.25), value: hidden)
    }

    private var menuRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(items) { item in
                    Button(action: item.action) {
                        VStack(spacing: 2) {
                            Image(systemName: item.icon)
                                .font(.system(size: 19, weight: item.selected ? .semibold : .regular))
                            Text(item.title)
                                .font(.system(size: 10, weight: item.selected ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .foregroundStyle(item.selected ? fg : fgDim)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background {
                            if item.selected {
                                Capsule().fill(fg.opacity(dark ? 0.22 : 0.10))
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(item.selected ? .isSelected : [])
                }
            }
            .padding(4)
            .glass(in: Capsule(), interactive: false)   // 846 容器交互玻璃会吞内层按钮点按，玻璃只作背景

            if let onSearch {
                Button(action: onSearch) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(fg)
                        .frame(width: 60, height: 60)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glass(in: Circle(), interactive: true)
                .accessibilityLabel("搜索")
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
        .padding(.top, 4)
    }
}

/// 1.23.490 根菜单项动作：通知 RootView 切 tab（调用方随后 dismiss 退出全屏）
enum HarkRootMenu490 {
    static func switchTab(_ tab: Int) {
        NotificationCenter.default.post(name: .harkSwitchRootTab490, object: tab)
    }
}

// MARK: - 846 全页面底栏与影视一模一样（真系统 TabView 壳）

// 根因：漫画/电子书 iPad 用自绘仿制胶囊，整条胶囊套 interactive 玻璃，
// 内层四颗 Button 点按被容器玻璃吞掉，看起来点了没反应；电子书手机虽是
// 系统 TabView，但与漫画/iPad 三套实现不一致。846 统一：所有带底栏的
// 频道页（电子书/漫画/Jing）与影视 RootView 用同一套系统 TabView——
// 前四项媒体库/直播/来源/设置（图标/顺序/选中高亮/液态玻璃主胶囊完全
// 同款）+ 右侧独立搜索圆钮（role .search）。当前频道内容承载在媒体库项
// 下（阅读/Jing 均为媒体库父级，选中高亮在媒体库）；点直播/来源/设置
// 走 onSelectRoot 切根 tab 并退出全屏，点已选中的媒体库由
// TabReselect846 接住重 tap 同样退出回媒体库（系统对已选中项不调用
// selection setter，818 实证死钮），搜索走 onSearch（电子书/漫画保持
// 各自频道内搜索不串频道，Jing 回根搜索）。minimizingTabBar870 下滑收回
// + searchTabSelection 独立搜索圆 + noBars669 去色块，与 RootView 同口径。
struct HarkRootTabShell846<Content: View>: View {
    var hidden: Bool = false
    /// 928 iPad 底栏回底部（用户：第一排顶部菜单移到下面，和手机一样）：
    /// iPadOS 26 系统 TabView 默认浮到顶部，tabBarOnly 跳过顶部浮动呈现、
    /// 恢复底部 tab bar。929 起全部频道默认开（电子书/漫画/Jing 同口径），
    /// 手机 compact 不生效口径不变。
    var bottomBarOnPad928: Bool = true
    @Environment(\.horizontalSizeClass) private var hSize928
    var tint: Color
    var onSearch: () -> Void
    var onSelectRoot: (Int) -> Void
    @ViewBuilder var content: () -> Content
    @ObservedObject private var padHide979 = PadBarHide979.shared   // 979 壳内详情登记时壳胶囊也藏（983 与壳登记分开计）
    /// 983 iPad 闸门 = 设备 + regular（手机横屏 regular 不走 iPad 胶囊，手机口径不变）
    private var pad979: Bool { Device.isPad && hSize928 == .regular }
    @State private var selection846 = -1   // -1 当前频道（媒体库父级选中）；1/2/3/4 只拦截不真选中

    var body: some View {
        TabView(selection: Binding(
            get: { selection846 },
            set: { new in
                switch new {
                case -1: selection846 = -1
                case 4: onSearch()
                default: onSelectRoot(new)
                }
            })) {
            Tab("媒体库", systemImage: "play.rectangle.fill", value: -1) {
                content()
                    .background { TabReselect846 { onSelectRoot(0) } }
                    // 992 藏系统栏必须挂在 tab 内容里（同根层 hideSystemTabBar979 口径）：
                    // 原只挂 TabView 容器不生效，iPad 壳内系统栏浮到顶部成多余菜单
                    // （阅读页顶 媒体库/直播/来源/设置+搜索 与电子书/漫画胶囊重叠）。
                    // 不藏时 automatic 不压子页自己的藏栏（详情/选择模式）。
                    .toolbar(pad979 || hidden ? .hidden : .automatic, for: .tabBar)
            }
            Tab("直播", systemImage: "antenna.radiowaves.left.and.right", value: 1) { Color.clear.toolbar(pad979 || hidden ? .hidden : .automatic, for: .tabBar) }
            Tab("来源", systemImage: "externaldrive.fill", value: 2) { Color.clear.toolbar(pad979 || hidden ? .hidden : .automatic, for: .tabBar) }
            Tab("设置", systemImage: "gearshape", value: 3) { Color.clear.toolbar(pad979 || hidden ? .hidden : .automatic, for: .tabBar) }
            Tab("搜索", systemImage: "magnifyingglass", value: 4, role: .search) { Color.clear.toolbar(pad979 || hidden ? .hidden : .automatic, for: .tabBar) }
        }
        .modifier(BottomBarPad928(enabled: bottomBarOnPad928 && pad979))
        .modifier(MinimizingPhone979(pad: pad979))   // 979 870 只留手机
        .modifier(PadScrollMinimize1089(enabled: pad979))   // 1089 壳内胶囊下滑收回同根层（无迷你条，两圆相邻）
        .noBars669()           // 与影视 RootView 同：去顶底色块/滚动边缘模糊
        // 979 iPad 藏系统栏换同款底部胶囊（媒体库选中，点其余退出切根 tab，
        // 搜索走频道内 onSearch 不串频道）；手机 compact 原系统栏口径不变
        .toolbar(pad979 || hidden ? .hidden : .automatic, for: .tabBar)   // 992 容器侧保留双保险；不藏时 automatic 不压子页藏栏
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // 983 壳胶囊只被详情登记藏；两壳保活同挂（阅读切电子书/漫画）不再互藏丢底栏
            if pad979, !hidden, !padHide979.detailHidden979 {
                PadBottomBar979(selection: 0, fg: tint) { t in
                    if t == 4 { onSearch() } else { onSelectRoot(t) }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: hidden)
        .animation(.snappy(duration: 0.25), value: padHide979.detailHidden979)
        .hidesPadBar979(shell: true)   // 979 壳登记只让根层胶囊让位，壳胶囊照显（983 分计数）
        .tint(tint)
        .dynamicTypeSize(.large)   // 字号锁定
    }
}

/// 928 iPad 底栏回底部：真系统 TabView 壳只换呈现样式，不自绘仿制栏
/// （自绘胶囊点按被玻璃吞的 846 教训不回退），四项+搜索圆点按链路不变。
struct BottomBarPad928: ViewModifier {   // 929 根 TabView 共用同一修饰
    let enabled: Bool
    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.tabViewStyle(.tabBarOnly)
        } else {
            content
        }
    }
}

// MARK: - 846 媒体库重 tap 拦截（818 电子书版泛化到全部频道壳）

// 媒体库项 value=-1 且为选中项：点已选中项 TabView 不调用 selection
// setter，原点媒体库无反应（死钮）。选中口径不动保高亮，改在
// UITabBarController delegate 层接 didSelect（重 tap 已选中项 UIKit
// 照样回调）：代理转发 SwiftUI 原 delegate 全部方法，只在选中第一项
// （媒体库）时额外执行退出动作。代理只装在本壳自己的 TabView 上
// （从内容视图 responder 链向上找最近的 UITabBarController），拆除时
// 还原原 delegate。
private final class TabReselectProxy846: NSObject, UITabBarControllerDelegate {
    weak var original: UITabBarControllerDelegate?
    var onReselectFirst: () -> Void = {}

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        original?.tabBarController?(tabBarController, shouldSelect: viewController) ?? true
    }
    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        original?.tabBarController?(tabBarController, didSelect: viewController)
        if viewController === tabBarController.viewControllers?.first { onReselectFirst() }
    }
    func tabBarController(_ tabBarController: UITabBarController, willBeginCustomizing viewControllers: [UIViewController]) {
        original?.tabBarController?(tabBarController, willBeginCustomizing: viewControllers)
    }
    func tabBarController(_ tabBarController: UITabBarController, willEndCustomizing viewControllers: [UIViewController], changed: Bool) {
        original?.tabBarController?(tabBarController, willEndCustomizing: viewControllers, changed: changed)
    }
    func tabBarController(_ tabBarController: UITabBarController, didEndCustomizing viewControllers: [UIViewController], changed: Bool) {
        original?.tabBarController?(tabBarController, didEndCustomizing: viewControllers, changed: changed)
    }
    func tabBarControllerSupportedInterfaceOrientations(_ tabBarController: UITabBarController) -> UIInterfaceOrientationMask {
        original?.tabBarControllerSupportedInterfaceOrientations?(tabBarController) ?? .all
    }
    func tabBarControllerPreferredInterfaceOrientationForPresentation(_ tabBarController: UITabBarController) -> UIInterfaceOrientation {
        original?.tabBarControllerPreferredInterfaceOrientationForPresentation?(tabBarController) ?? .portrait
    }
    func tabBarController(_ tabBarController: UITabBarController,
                          animationControllerForTransitionFrom fromVC: UIViewController,
                          to toVC: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        original?.tabBarController?(tabBarController, animationControllerForTransitionFrom: fromVC, to: toVC)
    }
    func tabBarController(_ tabBarController: UITabBarController,
                          interactionControllerFor animationController: UIViewControllerAnimatedTransitioning) -> UIViewControllerInteractiveTransitioning? {
        original?.tabBarController?(tabBarController, interactionControllerFor: animationController)
    }
}

private struct TabReselect846: UIViewRepresentable {
    var onReselect: () -> Void

    final class Coordinator {
        let proxy = TabReselectProxy846()
        weak var installedOn: UITabBarController?
        var onReselect: () -> Void = {} {
            didSet { proxy.onReselectFirst = onReselect }
        }

        func install(from view: UIView) {
            var responder: UIResponder? = view
            while let current = responder {
                if let tabController = current as? UITabBarController {
                    if tabController.delegate === proxy { installedOn = tabController; return }
                    var original = tabController.delegate
                    if let stale = original as? TabReselectProxy846 { original = stale.original }
                    proxy.original = original
                    tabController.delegate = proxy
                    installedOn = tabController
                    return
                }
                responder = current.next
            }
        }

        func uninstall() {
            if let tabController = installedOn, tabController.delegate === proxy {
                tabController.delegate = proxy.original
            }
            installedOn = nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> TabReselectHost846 {
        let view = TabReselectHost846()
        view.coordinator = context.coordinator
        context.coordinator.onReselect = onReselect
        return view
    }

    func updateUIView(_ uiView: TabReselectHost846, context: Context) {
        uiView.coordinator = context.coordinator
        context.coordinator.onReselect = onReselect
        context.coordinator.install(from: uiView)   // SwiftUI 若重设 delegate，下次更新再装回
    }

    static func dismantleUIView(_ uiView: TabReselectHost846, coordinator: Coordinator) {
        coordinator.uninstall()
    }
}

private final class TabReselectHost846: UIView {
    weak var coordinator: TabReselect846.Coordinator?
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        coordinator?.install(from: self)
        // TabView 的 controller 可能晚一拍挂上 responder 链，下一 runloop 再试一次
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.coordinator?.install(from: self)
        }
    }
}
