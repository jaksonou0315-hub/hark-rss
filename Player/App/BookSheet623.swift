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
            } else {
                content
                    .frame(maxHeight: .infinity, alignment: .top)   // 内容变化不改变弹窗高度
            }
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

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            sheetBody623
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

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .sheet(isPresented: Binding(
                get: { presented623 },
                set: { v in
                    if !v {
                        presented623 = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onClose() }
                    }
                })) {
                content()
                    .modifier(SheetSizeModifier623(size: size, background: background, cornerRadius623: cornerRadius623))
            }
            .onAppear { presented623 = true; MenuGate.opened() }
            .onDisappear { MenuGate.closed() }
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
