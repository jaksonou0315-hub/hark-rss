import SwiftUI
import UIKit

/// Keeps the edge swipe-back gesture working on pages that hide the
/// navigation bar or its back button (detail pages, collections).
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer == interactivePopGestureRecognizer else { return true }
        return viewControllers.count > 1
    }

    // 1.23.540 右滑重影根治：系统 interactive pop 不再与滚动/自定义手势同时识别。
    // 原来返回 true，左缘拖动时 pop 转场与 ScrollView/自定义 DragGesture 一起动，
    // 当前页与上一页双层半透明叠加、文字重影。同一页面只保留一种返回机制。
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                  shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        false
    }
}

// MARK: - 1.23.518 所有搜索界面右滑返回（取消上方返回键，靠手势）

extension Notification.Name {
    /// 根搜索标签（音乐/电台/播客/有声书/视频/收藏文件）右滑：回上一根标签
    static let harkSearchSwipeBack518 = Notification.Name("hark.searchSwipeBack518")
}

/// 左缘右滑返回：只认屏幕左缘 36pt 内起手、横向占优的拖动，页面跟随手指右移，
/// 松手过阈值（86pt 或预测落点 150pt）触发返回，否则弹回。simultaneousGesture 不抢
/// 纵向列表滚动；起手不在左缘的横向轨道/翻页完全不受影响；键盘弹出时同样可滑。
struct SearchSwipeBack518: ViewModifier {
    var action: () -> Void
    /// 1.23.540 只有无系统返回的根搜索标签才跟随位移；推入/弹层页只认阈值触发，
    /// 位移交给系统 pop，避免自定义 offset 与系统转场双层叠加
    var follow = false
    @State private var dragX: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: dragX)
            .onDisappear { dragX = 0 }   // 592 手势被打断/切页时位移不残留，下次进来不偏
            .simultaneousGesture(
                DragGesture(minimumDistance: 14, coordinateSpace: .global)
                    .onChanged { v in
                        guard v.startLocation.x <= 36,
                              v.translation.width > 0,
                              abs(v.translation.width) > abs(v.translation.height) * 1.4
                        else { return }
                        if follow { dragX = min(v.translation.width * 0.55, 140) }
                    }
                    .onEnded { v in
                        let hit = v.startLocation.x <= 36
                            && abs(v.translation.width) > abs(v.translation.height) * 1.4
                            && (v.translation.width > 86 || v.predictedEndTranslation.width > 150)
                        if hit {
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            dragX = 0
                            action()
                        } else if dragX != 0 {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { dragX = 0 }
                        }
                    }
            )
    }
}

extension View {
    /// 推入/弹层搜索页：右滑执行传入的返回动作（dismiss）
    func searchSwipeBack518(_ action: @escaping () -> Void) -> some View {
        modifier(SearchSwipeBack518(action: action))
    }
    /// 根搜索标签页：右滑回上一根标签（RootView 监听）
    func searchSwipeBackRoot518() -> some View {
        modifier(SearchSwipeBack518(action: {
            NotificationCenter.default.post(name: .harkSearchSwipeBack518, object: nil)
        }, follow: true))
    }
}
