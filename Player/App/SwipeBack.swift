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

/// 813 右滑返回根治：原实现跟随位移阻尼 0.55 且封顶 140pt、松手先 dragX=0
/// 再切 tab，TabView 切换自带交叉淡入/缩放，上一页又不在下层（tab 兄弟页
/// 不叠放）→ 左侧黑条 + 整页缩小淡出与主页重影约 1 秒（用户视频）。
/// 新口径（非音乐）：整页 1:1 跟手、不透明、左缘投影；根搜索 tab 下层垫
/// 进入搜索前上一 tab 的整窗快照（静态对齐底栏/状态栏/迷你条，只加暗幕
/// 随进度变淡，不视差移动防底栏双影）；松手过阈值先滑出整屏再切 tab，
/// 切 tab 关动画，快照与目的地同图故切换不可见；不过阈值回弹。
/// cover 页下层是呈现页本身（presentationBackground clear 露出），同跟手。
/// 音乐搜索按用户要求暂时不管，走 legacy 原行为隔离。
@MainActor
final class SwipeBack813Store: ObservableObject {
    static let shared = SwipeBack813Store()
    @Published var under813: UIImage?
    /// 在非搜索 tab 停稳后抓整窗快照作搜索右滑下层；有弹窗/播放页时不抓
    func capture813() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let win = scenes.flatMap(\.windows).first(where: \.isKeyWindow),
              win.rootViewController?.presentedViewController == nil else { return }
        let r = UIGraphicsImageRenderer(bounds: win.bounds)
        under813 = r.image { _ in win.drawHierarchy(in: win.bounds, afterScreenUpdates: false) }
    }
}

enum SwipeBack813Style { case legacyMusic, root, cover, trigger }

struct SearchSwipeBack518: ViewModifier {
    var action: () -> Void
    var style: SwipeBack813Style = .trigger
    /// cover 频道根页才可滑出（深栈交给系统 pop）；nil = 恒可
    var enabled813: (() -> Bool)? = nil
    @State private var dragX: CGFloat = 0
    @State private var width813: CGFloat = 440
    @State private var active813 = false
    @State private var resigned813 = false
    @ObservedObject private var store813 = SwipeBack813Store.shared

    @ViewBuilder func body(content: Content) -> some View {
        if style == .cover {
            core813(content).presentationBackground(.clear)
        } else {
            core813(content)
        }
    }

    private func core813(_ content: Content) -> some View {
        content
            .background { underLayer813 }
            .shadow(color: dragX > 0 ? .black.opacity(0.25) : .clear, radius: 12, x: -4, y: 0)
            .offset(x: dragX)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { width813 = g.size.width }
                    .onChange(of: g.size.width) { _, w in width813 = w }
            })
            .onDisappear { dragX = 0; active813 = false }   // 592 位移不残留
            .simultaneousGesture(
                DragGesture(minimumDistance: 14, coordinateSpace: .global)
                    .onChanged { v in
                        guard v.startLocation.x <= 36,
                              v.translation.width > 0,
                              abs(v.translation.width) > abs(v.translation.height) * 1.4
                        else { return }
                        if !active813 {
                            if let enabled813, !enabled813() { return }
                            active813 = true
                        }
                        if !resigned813, v.translation.width > 8 {
                            resigned813 = true   // 键盘弹出时滑返回先收键盘
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        }
                        switch style {
                        case .legacyMusic: dragX = min(v.translation.width * 0.55, 140)
                        case .root, .cover: dragX = min(max(v.translation.width, 0), width813)
                        case .trigger: break
                        }
                    }
                    .onEnded { v in
                        defer { active813 = false; resigned813 = false }
                        let horiz = v.startLocation.x <= 36
                            && abs(v.translation.width) > abs(v.translation.height) * 1.4
                        switch style {
                        case .legacyMusic, .trigger:
                            let hit = horiz && (v.translation.width > 86 || v.predictedEndTranslation.width > 150)
                                && (enabled813?() ?? true)
                            if hit {
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                dragX = 0
                                action()
                            } else if dragX != 0 {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { dragX = 0 }
                            }
                        case .root, .cover:
                            let hit = horiz && active813
                                && (v.translation.width > width813 * 0.32
                                    || v.predictedEndTranslation.width > width813 * 0.55)
                            if hit {
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                withAnimation(.easeOut(duration: 0.22)) { dragX = width813 + 40 }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.23) { action() }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                                    var t = Transaction(); t.disablesAnimations = true
                                    withTransaction(t) { dragX = 0 }
                                }
                            } else if dragX != 0 {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { dragX = 0 }
                            }
                        }
                    }
            )
    }

    /// 根搜索下层：上一 tab 快照固定在屏幕坐标（背景随 content offset，
    /// 故按全局原点反向补偿），暗幕随进度 0.22→0
    @ViewBuilder private var underLayer813: some View {
        if style == .root, dragX > 0, let img = store813.under813 {
            GeometryReader { g in
                let f = g.frame(in: .global)
                let sw = UIScreen.main.bounds.width, sh = UIScreen.main.bounds.height
                ZStack(alignment: .topLeading) {
                    Image(uiImage: img).resizable().frame(width: sw, height: sh)
                    Color.black.opacity(0.22 * max(0, 1 - dragX / max(width813, 1)))
                        .frame(width: sw, height: sh)
                }
                .offset(x: -f.minX, y: -f.minY)
            }
        }
    }
}

extension View {
    /// 推入/弹层搜索页：右滑执行传入的返回动作（dismiss），系统 pop 页只认阈值
    func searchSwipeBack518(_ action: @escaping () -> Void) -> some View {
        modifier(SearchSwipeBack518(action: action))
    }
    /// 813 cover 搜索/频道根页：整页跟手滑出后 dismiss，下层露呈现页
    func searchSwipeBackCover813(enabled: (() -> Bool)? = nil, _ action: @escaping () -> Void) -> some View {
        modifier(SearchSwipeBack518(action: action, style: .cover, enabled813: enabled))
    }
    /// 根搜索标签页：右滑回上一根标签（RootView 监听），813 整页跟手
    func searchSwipeBackRoot518() -> some View {
        modifier(SearchSwipeBack518(action: {
            NotificationCenter.default.post(name: .harkSearchSwipeBack518, object: nil)
        }, style: .root))
    }
    /// 813 音乐搜索暂时不管：保持原阻尼跟随行为隔离
    func searchSwipeBackRootLegacy813() -> some View {
        modifier(SearchSwipeBack518(action: {
            NotificationCenter.default.post(name: .harkSearchSwipeBack518, object: nil)
        }, style: .legacyMusic))
    }
}

// MARK: - 1.23.801 所有搜索页点空白收键盘
//
// 用户：再点搜索框弹键盘后可能误触，点空白处键盘消失。
// 做法：window 级 UITapGestureRecognizer（cancelsTouchesInView=false，与所有
// 手势同时识别），只做 resignFirstResponder，绝不吞点击——点结果行/按钮
// 照常触发（顺带收键盘），拖动/长按/左缘右滑不是 tap 不触发。
// 误触防护：触摸落在搜索框/文本框/控件上不收（点搜索框本身不误收）；
// 本页被保活隐藏（opacity 0 祖先）或不在窗口时不响应，不串到别的页。

extension View {
    /// 搜索页根部挂一处：键盘弹出时点空白处收键盘
    func tapBlankDismissKeyboard801() -> some View {
        background(TapBlank801Representable())
    }
}

private struct TapBlank801Representable: UIViewRepresentable {
    func makeUIView(context: Context) -> TapBlank801View { TapBlank801View() }
    func updateUIView(_ uiView: TapBlank801View, context: Context) {}
}

private final class TapBlank801View: UIView, UIGestureRecognizerDelegate {
    private var tap: UITapGestureRecognizer?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let tap { tap.view?.removeGestureRecognizer(tap); self.tap = nil }
        guard let window else { return }
        let g = UITapGestureRecognizer(target: self, action: #selector(handleTap801))
        g.cancelsTouchesInView = false
        g.delegate = self
        window.addGestureRecognizer(g)
        tap = g
    }

    deinit {
        if let tap { tap.view?.removeGestureRecognizer(tap) }
    }

    @objc private func handleTap801() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// 本页是否真在前台可见：保活隐藏页（祖先 alpha≈0 / isHidden）不响应
    private var visible801: Bool {
        var v: UIView? = self
        while let cur = v {
            if cur.isHidden || cur.alpha < 0.05 { return false }
            v = cur.superview
        }
        return window != nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard visible801, let fr = Self.firstResponder801() as? UIView else { return false }
        // 点在搜索框/文本框/控件上不收：点搜索框本身不误触收起
        var v = touch.view
        while let cur = v {
            if cur is UITextField || cur is UITextView || cur is UISearchBar || cur is UIControl { return false }
            v = cur.superview
        }
        // 搜索框容器内边距区（触摸视图不是文本框本身）同样不收
        if let win = fr.window {
            let frame = fr.convert(fr.bounds, to: win).insetBy(dx: -14, dy: -10)
            if frame.contains(touch.location(in: win)) { return false }
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true   // 与行点按/按钮/滚动同时识别，只收键盘不抢点击
    }

    private static weak var found801: UIResponder?
    private static func firstResponder801() -> UIResponder? {
        found801 = nil
        UIApplication.shared.sendAction(#selector(UIResponder.kbTap801Capture), to: nil, from: nil, for: nil)
        return found801
    }
    fileprivate static func capture801(_ r: UIResponder) { found801 = r }
}

extension UIResponder {
    @objc fileprivate func kbTap801Capture() { TapBlank801View.capture801(self) }
}
