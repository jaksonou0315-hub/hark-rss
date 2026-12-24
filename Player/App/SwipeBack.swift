import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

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
    /// 818 根搜索拖动中：根层据此藏真实底栏/迷你条，只留快照里的底栏，
    /// 不再真实 chrome 压快照 chrome 双影（收藏/全局底部搜索框随底栏一起藏）
    @Published var dragging818 = false
    /// 818 只在非搜索 tab 抓快照（RootHandlers 按 tab 维护）；搜索页内触摸结束
    /// 防抖抓取靠此闸门挡住，绝不把搜索页本身抓成下层
    var captureEnabled818 = true
    private var lastCapture818 = Date.distantPast
    private var pending818: DispatchWorkItem?
    private var retryCount820 = 0   // 820 守卫挡下后的防抖重试计数（上限防长开弹窗时空转）
    private weak var touchWindow818: UIWindow?
    private var touchObserver818: TouchObserver818?

    /// 在非搜索 tab 抓整窗快照作搜索右滑下层；有弹窗/键盘时不抓
    /// （键盘入镜会成下层鬼影）。818 降采样：长边封顶 1400px（原整窗
    /// @3x 约 15MB，现约 4MB），下层有暗幕、略糊不可见；0.5s 节流，
    /// 周期/触摸防抖/切 tab 多路触发不叠抓。
    func capture813() { capture820(retry: false) }

    /// 820 节流/守卫挡下不再直接丢弃：防抖重试（节流等满间隔、弹窗/键盘/overlay
    /// 等其收起），上限 10 次约 7 秒，之后靠根层周期抓取兜底。搜索 tab 内
    /// （captureEnabled818=false）不重试，绝不把搜索页抓成下层。
    private func capture820(retry: Bool) {
        guard captureEnabled818 else { return }
        if !retry { retryCount820 = 0 }
        let since = Date().timeIntervalSince(lastCapture818)
        if dragging818 || since <= 0.5 {
            scheduleRetry820(delay: dragging818 ? 0.7 : max(0.05, 0.55 - since))
            return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let win = scenes.flatMap(\.windows).first(where: \.isKeyWindow),
              win.rootViewController?.presentedViewController == nil else {
            scheduleRetry820(delay: 0.7); return
        }
        // 820 overlay 展开检测：迷你播放器展开/电台播客全屏页/自绘底部菜单（MenuGate）
        // 开着时不抓，展开态入镜会成搜索下层鬼影；等收起后重试抓干净的上一 tab
        if MusicExpand.shared.isOpen || MusicExpand.shared.radioOpen
            || MusicExpand.shared.podcastOpen || MenuGate.isOpen {
            scheduleRetry820(delay: 0.7); return
        }
        if let fr = TapBlank801View.firstResponder801(), fr is UITextField || fr is UITextView {
            scheduleRetry820(delay: 0.7); return
        }
        installTouchObserver818(on: win)
        retryCount820 = 0
        lastCapture818 = Date()
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(2, 1400 / max(win.bounds.width, win.bounds.height))
        format.opaque = true
        let r = UIGraphicsImageRenderer(bounds: win.bounds, format: format)
        under813 = r.image { _ in win.drawHierarchy(in: win.bounds, afterScreenUpdates: false) }
    }

    /// 818 触摸结束（滚动停稳/推详情/点换歌）后防抖刷新快照：
    /// 原只启动/切 tab 后 0.8s 抓一次，同 tab 内滚动/推页/换歌后下层是旧图。
    func scheduleCapture818(delay: Double = 0.7) {
        pending818?.cancel()
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.capture813() } }
        pending818 = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func scheduleRetry820(delay: Double) {
        guard retryCount820 < 10 else { return }
        retryCount820 += 1
        pending818?.cancel()
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.capture820(retry: true) } }
        pending818 = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// 被动触摸观察器：永不 begin 的 recognizer，只听 touchesEnded，
    /// 不与滚动/pop/按钮抢识别（cancelsTouchesInView=false）
    private func installTouchObserver818(on win: UIWindow) {
        guard touchWindow818 !== win else { return }
        if let touchObserver818 { touchObserver818.view?.removeGestureRecognizer(touchObserver818) }
        let g = TouchObserver818(target: nil, action: nil)
        g.cancelsTouchesInView = false
        g.delegate = g
        g.onEnd818 = { [weak self] in Task { @MainActor in self?.scheduleCapture818() } }
        win.addGestureRecognizer(g)
        touchObserver818 = g
        touchWindow818 = win
    }
}

private final class TouchObserver818: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onEnd818: (() -> Void)?
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delegate = self
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        onEnd818?()
        state = .failed   // 永不 begin，不挡任何真实手势
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        onEnd818?()
        state = .failed
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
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
    /// 818 本次拖动已判非右滑（横滑 rail/竖滚起手）：锁存到松手，
    /// 中途转横向不再误触发返回（原每帧重判、rail 滚动整页跟手）
    @State private var rejected818 = false
    /// 818 滑出/回弹延时动作的取消 token：新拖动/页面消失即作废，
    /// 0.23s 延时期间导航不再被过期动作 yank
    @State private var slideToken818: UUID?
    @ObservedObject private var store813 = SwipeBack813Store.shared

    @ViewBuilder func body(content: Content) -> some View {
        if style == .cover {
            core813(content).presentationBackground(.clear)
        } else if style == .root {
            // 818 拖动时藏真实底栏（含 iOS 26 底部搜索框），只留快照底栏，
            // 消双影；滑出切 tab / 回弹落定后由 token 延时恢复，无闪。
            // 导航栏不藏（藏了内容顶 inset 跳变），标题静止待真机看。
            // 820 藏底栏 safe area 跳变评估：改 overlay 盖底栏区无法确认能盖住
            // iOS 26 系统浮动底栏（系统 chrome 层级在内容 overlay 之上与否未真机验），
            // 贸然改可能双影复发；本批保持藏底栏，跳变幅度待真机验后再定。
            core813(content)
                .toolbarVisibility(store813.dragging818 ? .hidden : .automatic, for: .tabBar)
        } else {
            core813(content)
        }
    }

    private func core813(_ content: Content) -> some View {
        content
            .background { underLayer813 }
            // 818 左缘投影改 28pt 渐变条（原整页 shadow radius 12 逐帧离屏渲染）；
            // 音乐 legacy 保持原 shadow 不动
            .overlay(alignment: .leading) {
                if dragX > 0, style != .legacyMusic {
                    LinearGradient(colors: [.clear, .black.opacity(0.22)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: 28)
                        .offset(x: -28)
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: style == .legacyMusic && dragX > 0 ? .black.opacity(0.25) : .clear, radius: 12, x: -4, y: 0)
            .offset(x: dragX)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { width813 = g.size.width }
                    .onChange(of: g.size.width) { _, w in width813 = w }
            })
            .onDisappear {   // 592 位移不残留；818 作废待滑出、恢复真实 chrome
                dragX = 0; active813 = false; rejected818 = false; slideToken818 = nil
                if style == .root { store813.dragging818 = false }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 14, coordinateSpace: .global)
                    .onChanged { v in
                        if style == .legacyMusic {
                            // 音乐 legacy 原判定逐字保留（用户「音乐暂时不管」）
                            guard v.startLocation.x <= 36,
                                  v.translation.width > 0,
                                  abs(v.translation.width) > abs(v.translation.height) * 1.4
                            else { return }
                            if !active813 {
                                if let enabled813, !enabled813() { return }
                                active813 = true
                            }
                            if !resigned813, v.translation.width > 8 {
                                resigned813 = true
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            }
                            dragX = min(v.translation.width * 0.55, 140)
                            return
                        }
                        // 818 收紧：左缘 36→24、横竖比 1.4→2.0，起手不合规
                        // 锁存拒绝到松手（横滑 rail/竖滚中途转横不再误退）
                        guard !rejected818 else { return }
                        if !active813 {
                            guard v.startLocation.x <= 24,
                                  v.translation.width > 0,
                                  abs(v.translation.width) > abs(v.translation.height) * 2.0
                            else { rejected818 = true; return }
                            if let enabled813, !enabled813() { rejected818 = true; return }
                            active813 = true
                            slideToken818 = nil   // 新拖动作废上一次待滑出/待恢复
                        }
                        if !resigned813, v.translation.width > 8 {
                            resigned813 = true   // 键盘弹出时滑返回先收键盘
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        }
                        switch style {
                        case .root, .cover: dragX = min(max(v.translation.width, 0), width813)
                        case .trigger, .legacyMusic: break
                        }
                        if style == .root {   // 只在翻转时发布，免逐帧重渲染根层
                            let d = dragX > 2
                            if store813.dragging818 != d { store813.dragging818 = d }
                        }
                    }
                    .onEnded { v in
                        defer { active813 = false; resigned813 = false; rejected818 = false }
                        switch style {
                        case .legacyMusic:
                            let horiz = v.startLocation.x <= 36
                                && abs(v.translation.width) > abs(v.translation.height) * 1.4
                            let hit = horiz && (v.translation.width > 86 || v.predictedEndTranslation.width > 150)
                                && (enabled813?() ?? true)
                            if hit {
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                dragX = 0
                                action()
                            } else if dragX != 0 {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { dragX = 0 }
                            }
                        case .trigger:
                            // 818 只认已锁存激活的拖动（起手判定同 onChanged）
                            let hit = active813
                                && (v.translation.width > 86 || v.predictedEndTranslation.width > 150)
                            if hit {
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                action()
                            }
                        case .root, .cover:
                            let hit = active813
                                && (v.translation.width > width813 * 0.32
                                    || v.predictedEndTranslation.width > width813 * 0.55)
                            if hit {
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                let token = UUID(); slideToken818 = token
                                withAnimation(.easeOut(duration: 0.22)) { dragX = width813 + 40 }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.23) {
                                    guard slideToken818 == token else { return }   // 已被新拖动/消失取消
                                    action()
                                    // 切 tab 后再恢复真实底栏/迷你条，与快照 chrome 同位无闪
                                    if style == .root { store813.dragging818 = false }
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                                    guard slideToken818 == token else { return }
                                    slideToken818 = nil
                                    var t = Transaction(); t.disablesAnimations = true
                                    withTransaction(t) { dragX = 0 }
                                }
                            } else if dragX != 0 {
                                let token = UUID(); slideToken818 = token
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { dragX = 0 }
                                // 回弹落定再恢复真实 chrome，避免与快照 chrome 短暂双影
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
                                    guard slideToken818 == token else { return }
                                    slideToken818 = nil
                                    if style == .root { store813.dragging818 = false }
                                }
                            } else if style == .root {
                                store813.dragging818 = false
                            }
                        }
                    }
            )
    }

    /// 根搜索下层：上一 tab 快照固定在屏幕坐标（背景随 content offset，
    /// 故按全局原点反向补偿），暗幕随进度 0.22→0
    @ViewBuilder private var underLayer813: some View {
        if style == .root, dragX > 0 {
            GeometryReader { g in
                let f = g.frame(in: .global)
                // 820 iPad 分屏/台前调度用 window bounds（快照即整窗图），不用 UIScreen 全屏尺寸
                let winSize = Device.windowSize
                let sw = winSize.width, sh = winSize.height
                ZStack(alignment: .topLeading) {
                    if let img = store813.under813 {
                        Image(uiImage: img).resizable().frame(width: sw, height: sh)
                    } else {
                        // 818 无快照（冷启动直进搜索等）垫深灰渐变，不露纯黑空洞；
                        // 正常路径切 tab 0.4s + 触摸防抖 + 周期刷新，快照恒新
                        LinearGradient(colors: [Color(white: 0.14), Color(white: 0.06)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(width: sw, height: sh)
                    }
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

    /// 本页是否真在前台可见（818 收紧，原口径比宣称宽）：保活隐藏页
    /// （祖先 alpha≈0 / isHidden）、非 key window、整页被移出屏幕
    /// （TabView 保活的非选 tab）、被弹窗盖住（本页不在 presented 链内）
    /// 都不响应，不串到别的页收键盘。
    private var visible801: Bool {
        guard let window, window.isKeyWindow else { return false }
        var v: UIView? = self
        while let cur = v {
            if cur.isHidden || cur.alpha < 0.05 { return false }
            v = cur.superview
        }
        let frame = convert(bounds, to: window)
        let inter = frame.intersection(window.bounds)
        guard !inter.isNull, inter.width * inter.height > frame.width * frame.height * 0.4 else { return false }
        if let presented = window.rootViewController?.presentedViewController,
           !isDescendant(of: presented.view) { return false }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard visible801, let fr = Self.firstResponder801() as? UIView else { return false }
        // 818 触摸须落在本页范围内（底栏/弹窗区点按不归本页收键盘）
        if let win = window, !convert(bounds, to: win).contains(touch.location(in: win)) { return false }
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
    fileprivate static func firstResponder801() -> UIResponder? {   // 818 快照键盘守卫复用
        found801 = nil
        UIApplication.shared.sendAction(#selector(UIResponder.kbTap801Capture), to: nil, from: nil, for: nil)
        return found801
    }
    fileprivate static func capture801(_ r: UIResponder) { found801 = r }
}

extension UIResponder {
    @objc fileprivate func kbTap801Capture() { TapBlank801View.capture801(self) }
}
