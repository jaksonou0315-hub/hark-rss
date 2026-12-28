import SwiftUI

// MARK: - 底部弹窗统一系统 sheet（1.23.623，用户 SwiftUI 代码）
// 所有底部弹窗改用系统 sheet + presentationDetents 三模式，
// 不再自绘暗幕/卡框/拖动手势（584-619 自绘口径退役）：
// fit   菜单：高度 = 内容高度（量高后定档，长菜单封顶可上拉 large）
// fixed 会加载结果的：固定 62%，可上拉到全屏，内容变化不改弹窗高
// large 大弹窗：直接全屏高
// 共通：dragIndicator visible、圆角 28、contentInteraction .scrolls
// （内容滚动优先，滚到顶继续下拖才收弹窗，系统交接）。
// 各页保留原主题色：电子书 paperBG623，音乐/有声书/电台/漫画原色
// 经 background 参数传入；不传则系统默认底。
// 系统 sheet 贴屏底呈现，底栏被弹窗盖住（不再有底栏遮最后一项问题，
// 内容底距保留即可）。

extension Color {
    static let paperBG623   = Color(red: 0xF4/255, green: 0xEB/255, blue: 0xDD/255) // #F4EBDD
    static let paperCard623 = Color(red: 0xE9/255, green: 0xDC/255, blue: 0xC8/255) // #E9DCC8
    static let ink623       = Color(red: 0x30/255, green: 0x28/255, blue: 0x20/255) // #302820
    static let caramel623   = Color(red: 0x98/255, green: 0x61/255, blue: 0x3B/255) // #98613B
}

enum SheetSize623: Equatable {
    case fit        // 菜单：高度 = 内容高度
    case fixed      // 会加载结果的：固定 62%，可上拉到全屏
    case large      // 大弹窗：直接全屏高
    case height667(CGFloat)   // 667 有声书播放页弹窗定高（睡眠380/三点330）
}

private struct SheetHeightKey623: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 已在 .sheet 里的内容套三模式档位（存量系统 sheet 迁移用）：
/// detents + dragIndicator + 圆角 28 + contentInteraction .scrolls，
/// background 非 nil 才设 presentationBackground（原有自定义背景保留）。
struct SheetSizeModifier623<Background: View>: ViewModifier {
    let size: SheetSize623
    let background: (() -> Background)?
    var cornerRadius623: CGFloat = 28
    /// fit 量到的内容高；nil = 还没量到。原初值写死 360：短菜单先以 360
    /// 弹出再缩、长菜单先 360 再长，落定跳一下。改未量到时只给极小占位档，
    /// 首帧布局量到内容高即换成内容档，展开动画里一并到位（见 detents623）。
    @State private var fitHeight623: CGFloat?

    func body(content: Content) -> some View {
        Group {
            if size == .fit {
                // fit 量内容理想高定档；内容超高时 ScrollView 内滚 + 可上拉 large
                ScrollView(showsIndicators: false) {
                    content
                        .fixedSize(horizontal: false, vertical: true)
                        .background(GeometryReader { g in
                            Color.clear.preference(key: SheetHeightKey623.self, value: g.size.height)
                        })
                }
                .onPreferenceChange(SheetHeightKey623.self) { h in
                    if h > 0, fitHeight623.map({ abs(h - $0) > 0.5 }) ?? true { fitHeight623 = h }
                }
                // 935 关掉清量高：同一宿主换一份菜单重开时不沿用上一份的
                // 高度先弹错高再跳，首帧重新量（占位档逻辑不变）
                .onDisappear { fitHeight623 = nil }
            } else {
                content
                    .frame(maxHeight: .infinity, alignment: .top)   // 内容变化不改变弹窗高度
            }
        }
        // 935 fit 量高兜底：偏好值迟迟不来（内容首帧高度为 0 等）时
        // 0.6 秒后给 360 档，不卡在 10pt 占位档打不开/看不见
        .task {
            guard size == .fit, fitHeight623 == nil else { return }
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled, fitHeight623 == nil { fitHeight623 = 360 }
        }
        .presentationDetents(detents623)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(cornerRadius623)
        .presentationContentInteraction(.scrolls)
        .modifier(SheetBackground623(background: background))
    }

    private var detents623: Set<PresentationDetent> {
        switch size {
        case .fit:
            // 未量到内容高：极小占位档，首帧量到即换内容档（不再写死 360 先弹后跳）
            guard let h = fitHeight623 else { return [.height(10)] }
            // 长菜单（如专辑菜单约 700）封顶 720 并给 large 上拉档，
            // 避免 height 档超屏被系统钳制后最后一项够不着
            return h > 640 ? [.height(min(h, 720)), .large]
                           : [.height(h)]
        case .fixed: return [.fraction(0.62), .large]
        case .large: return [.large]
        case .height667(let h): return [.height(h)]
        }
    }
}

private struct SheetBackground623<Background: View>: ViewModifier {
    let background: (() -> Background)?
    func body(content: Content) -> some View {
        if let background {
            content.presentationBackground { background() }
        } else {
            content
        }
    }
}

/// 用户代码 BookSheetModifier 本体：.sheet + 三模式，默认电子书奶油底。
struct BookSheetModifier623<SheetContent: View, Background: View>: ViewModifier {
    @Binding var isPresented: Bool
    let size: SheetSize623
    let background: (() -> Background)?
    let sheetContent: () -> SheetContent
    var cornerRadius623: CGFloat = 28   // 667 height667 分支引用补齐（原缺此属性会编译失败），默认 28 布局不变
    /// 935 内部呈现态与调用方状态分开：关掉后 0.45 秒内调用方又置 true
    /// （关菜单立刻开另一份）时，系统 sheet 收起动画没走完、直接置 true
    /// 会被吞且状态卡 true 再也打不开。内部态延迟到收起走完再置 true；
    /// 延迟期间调用方改回 false 则取消（代次），不迟到弹出。
    @State private var presented935 = false
    @State private var reopenTask935: Task<Void, Never>?
    @State private var lastClose935 = Date.distantPast

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(
                get: { presented935 },
                set: { v in
                    if !v {
                        presented935 = false
                        lastClose935 = Date()
                        if isPresented { isPresented = false }
                    }
                })) {
                sheetBody623
            }
            .onAppear { sync935(isPresented) }
            .onChange(of: isPresented) { _, v in sync935(v) }
            .onDisappear { reopenTask935?.cancel(); reopenTask935 = nil }
    }

    private func sync935(_ want: Bool) {
        reopenTask935?.cancel(); reopenTask935 = nil
        if !want {
            if presented935 { presented935 = false; lastClose935 = Date() }
            return
        }
        guard !presented935 else { return }
        let wait935 = 0.45 - Date().timeIntervalSince(lastClose935)
        if wait935 <= 0 { presented935 = true; return }
        reopenTask935 = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(wait935 * 1_000_000_000))
            guard !Task.isCancelled, isPresented else { return }
            presented935 = true
        }
    }

    @ViewBuilder private var sheetBody623: some View {
        switch size {
        case .fit:
            sheetContent()
                .padding(.horizontal, 16)
                .padding(.top, 24)
                .modifier(SheetSizeModifier623(size: .fit, background: background, cornerRadius623: cornerRadius623))
        case .fixed, .large, .height667:
            sheetContent()
                .padding(.horizontal, 16)
                .padding(.top, 24)
                .modifier(SheetSizeModifier623(size: size, background: background, cornerRadius623: cornerRadius623))
        }
    }
}

extension View {
    /// 用户代码 bookSheet 用法（623 后缀防重名）：默认 .fit + paperBG。
    func bookSheet623<C: View>(isPresented: Binding<Bool>, size: SheetSize623 = .fit,
                               @ViewBuilder content: @escaping () -> C) -> some View {
        modifier(BookSheetModifier623(isPresented: isPresented, size: size,
                                      background: { Color.paperBG623 },
                                      sheetContent: content))
    }
    /// 自定义主题底（音乐 tint / 漫画实色 / 播客图等原色保留）。
    func bookSheet623<C: View, B: View>(isPresented: Binding<Bool>, size: SheetSize623 = .fit,
                                        @ViewBuilder background: @escaping () -> B,
                                        @ViewBuilder content: @escaping () -> C) -> some View {
        modifier(BookSheetModifier623(isPresented: isPresented, size: size,
                                      background: background, sheetContent: content))
    }
    /// 787 玻璃底 bookSheet：不设 presentationBackground、圆角 38（队列/新建歌单）。
    func bookSheetGlass787<C: View>(isPresented: Binding<Bool>, size: SheetSize623 = .fit,
                                    @ViewBuilder content: @escaping () -> C) -> some View {
        modifier(BookSheetModifier623(isPresented: isPresented, size: size,
                                      background: Optional<() -> Color>.none,
                                      sheetContent: content, cornerRadius623: 38))
    }
    /// 存量 .sheet 内容套三模式（不改呈现点，只换档位口径）。
    /// 787 corner787：音乐/有声书弹窗圆角 38（musicSheetGlass），其余默认 28 不变。
    func sheetSize623(_ size: SheetSize623, corner787: CGFloat = 28) -> some View {
        modifier(SheetSizeModifier623<Color>(size: size, background: nil, cornerRadius623: corner787))
    }
    func sheetSize623<B: View>(_ size: SheetSize623,
                               @ViewBuilder background: @escaping () -> B) -> some View {
        modifier(SheetSizeModifier623(size: size, background: background))
    }
}

/// 自绘 overlay 弹窗迁移桥：调用方仍是 `if show { X }` 条件 overlay，
/// 本体出现即呈现系统 sheet，下滑/点外关闭回调 onClose 关调用方状态。
/// 行内按钮直接调 onClose 时父视图移除、sheet 随之消失（无下滑动画，
/// 与系统 sheet 内点行关弹窗同观感）；下滑关闭先播完动画再回调，
/// 不中途移除视图打断动画。开着锁 MenuGate 同旧自绘外壳。
struct SystemSheet623<Content: View, Background: View>: View {
    let size: SheetSize623
    let background: (() -> Background)?
    var cornerRadius623: CGFloat = 28
    var onClose: () -> Void
    @ViewBuilder var content: () -> Content
    @State private var presented623 = false
    /// 935 关闭回调代次：下滑关闭后 0.35 秒才回调 onClose 清调用方状态；
    /// 这期间视图重新出现（切 tab 回来 / 同宿主换新菜单复用本视图）时
    /// 取消旧回调并重新呈现，不让旧 onClose 把新菜单清掉、也不卡在
    /// presented=false 打不开。调用方换新菜单时另给 .id 换身份（见
    /// TrackMenu550Host），旧实例的 onClose 由调用方按 id 校验。
    @State private var closeTask935: Task<Void, Never>?
    @State private var closeGen935 = 0
    /// 935 MenuGate 配对：重复 onAppear（无 onDisappear 间隔）不重复计数，
    /// 免得计数只增不减、后台刷新被长期锁住；941 存持有者 token 精确关闭
    @State private var gateToken941: UUID?

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .sheet(isPresented: Binding(
                get: { presented623 },
                set: { v in
                    if !v {
                        presented623 = false
                        scheduleClose935()
                    }
                })) {
                content()
                    .modifier(SheetSizeModifier623(size: size, background: background, cornerRadius623: cornerRadius623))
            }
            .onAppear {
                // 935 重新出现 = 还要开着：取消待发的旧关闭回调
                closeGen935 += 1
                closeTask935?.cancel(); closeTask935 = nil
                if gateToken941 == nil { gateToken941 = MenuGate.opened(tracked: true) }
                presented623 = true
            }
            .onDisappear {
                if let t = gateToken941 { gateToken941 = nil; MenuGate.closed(t) }
                // 935 不在消失时补发 onClose：父状态已被行内动作清掉时
                // 补发会误清 0.35 秒内新开的菜单；父页被推走时系统收
                // sheet 会走绑定 false 排关闭回调，状态不会卡死。
            }
    }

    private func scheduleClose935() {
        closeGen935 += 1
        let gen = closeGen935
        closeTask935?.cancel()
        closeTask935 = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, gen == closeGen935 else { return }
            onClose()
        }
    }
}

extension SystemSheet623 where Background == Color {
    init(size: SheetSize623, background: Color, onClose: @escaping () -> Void,
         @ViewBuilder content: @escaping () -> Content) {
        self.size = size
        self.background = { background }
        self.onClose = onClose
        self.content = content
    }
    /// 787 玻璃底：不设 presentationBackground（系统液态玻璃）、圆角 38。
    init(size: SheetSize623, glass787: Bool, onClose: @escaping () -> Void,
         @ViewBuilder content: @escaping () -> Content) {
        self.size = size
        self.background = nil
        self.cornerRadius623 = 38
        self.onClose = onClose
        self.content = content
    }
}
