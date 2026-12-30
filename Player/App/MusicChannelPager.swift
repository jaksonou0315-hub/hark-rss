import SwiftUI

// MARK: - 1.23.273 音乐页通道分段控件（用户批准「做」）
// 顶部胶囊（音乐 / 有声书 / 电台 / 播客 …）= Animated Segmented Control：
// - 选中底块只有一个（matchedGeometryEffect），从上一个滑到下一个，不会突然出现
// - 弹簧 interactiveSpring(response 0.38, damping 0.86)；移动时底块横向略拉长（≤1.08），停下带一点回弹
// - 下面内容每个通道一页（横向分页 ScrollView），点胶囊 / 左右滑同一个弹簧；拖动中底块跟着手指偏一点
// - 每次选中变化 UISelectionFeedbackGenerator.selectionChanged()

enum MusicChannel {
    /// 胶囊底块和页面共用的弹簧
    static let spring: Animation = .interactiveSpring(response: 0.38, dampingFraction: 0.86, blendDuration: 0.25)
    // 970 pulse/settle 拉长动画已删，常量一并清（死代码）
    /// 底块移动时最大横向拉长
    static let maxStretch: CGFloat = 1.08
}

/// 横向分页的实时位置（页序号，可带小数）。只给胶囊底块和有声书背景看，音乐页本身不订阅，拖动时不会整页重算
@MainActor
final class MusicChannelDrift: ObservableObject {
    static let shared = MusicChannelDrift()
    /// 当前滚动位置（第几页，小数 = 拖动中）
    @Published private(set) var position: CGFloat = 0
    /// 相对选中页的偏移，-1…1（拖向前一页为负）
    @Published private(set) var frac: CGFloat = 0
    /// 一页的宽度
    @Published private(set) var width: CGFloat = 0
    private var selected: Int = 0

    private init() {}

    func update(position p: CGFloat, width w: CGFloat, selected s: Int) {
        selected = s
        // 970 位置量化到 1pt 步：原 0.0005 页阈值每帧发布，胶囊行+四层背景
        // 全跟着重绘；1pt 步背景偏移仍逐点跟手，发布次数大减
        let qp: CGFloat = w > 0 ? (p * w).rounded() / w : p
        if qp != position { position = qp }
        if w > 0, abs(w - width) > 0.5 { width = w }
        refreshFrac()
    }

    /// 选中页变了（滑停 / 点胶囊）：按现在的位置重算偏移
    func reselect(_ s: Int) {
        selected = s
        refreshFrac()
    }

    /// 页面出现时对齐（上次离开时的位置可能是别的页）
    func reset(index i: Int) {
        selected = i
        position = CGFloat(i)
        if width <= 0 { width = Device.windowSize.width }
        frac = 0
    }

    private func refreshFrac() {
        let raw: CGFloat = position - CGFloat(selected)
        let f: CGFloat = min(max(raw, -1), 1)
        let v: CGFloat = abs(f) < 0.002 ? 0 : f
        if v != frac { frac = v }
    }
}

/// 音乐首页封面轮播（自己用拖动手势）横拖时，暂停外层左右翻页，避免一起动
@MainActor
final class MusicPagerGate: ObservableObject {
    static let shared = MusicPagerGate()
    @Published private(set) var holding = false
    private init() {}
    func set(_ on: Bool) { if holding != on { holding = on } }
}

/// 点胶囊后程序滚动的那 0.7 秒里，scrollPosition 报出的中间页不改选中
final class MusicPageGuard {
    private var target: String?
    private var until: Date = .distantPast

    func begin(_ key: String) {
        target = key
        until = Date().addingTimeInterval(0.7)
    }

    func clear() { target = nil }

    /// true = 这次页变化是程序滚动途经的页，忽略
    func blocks(_ id: String) -> Bool {
        guard let t = target, Date() < until else { target = nil; return false }
        if id == t { target = nil; return false }
        return true
    }
}

/// 横向分页容器：一个通道一页（LazyHStack，只建看得到和相邻的页），页内各自竖向 ScrollView。
/// 用分页 ScrollView 而不是 TabView(.page)：页内横向轮播（ScrollView）手势优先，导航 / 安全区照常。
struct MusicChannelPager<Page: View>: View {
    let keys: [String]
    let current: String
    @Binding var pageID: String?
    /// 970 用户手指接手横滑（程序滚动途中抓回）：通知外层撤程序滚动守卫，
    /// 否则守卫 0.7 秒内把用户滑回的页吞掉，选中与实际页脱同步
    var onUserDrag970: () -> Void = {}
    let page: (String) -> Page
    @ObservedObject private var gate = MusicPagerGate.shared

    init(keys: [String], current: String, pageID: Binding<String?>, onUserDrag970: @escaping () -> Void = {},
         @ViewBuilder page: @escaping (String) -> Page) {
        self.keys = keys
        self.current = current
        self._pageID = pageID
        self.onUserDrag970 = onUserDrag970
        self.page = page
    }

    private var currentIndex: Int { keys.firstIndex(of: current) ?? 0 }

    var body: some View {
        ScrollViewReader { proxy in
            pager
                .onChange(of: gate.holding) { _, _ in snap(proxy) }
                .onChange(of: keys) { _, _ in proxy.scrollTo(current, anchor: .leading) }
        }
    }

    private var pager: some View {
        let idx: Int = currentIndex
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(keys, id: \.self) { k in
                    pageCell(k)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { onUserDrag970() }   // 970
        }
        .scrollPosition(id: $pageID)
        .scrollDisabled(gate.holding)
        .onScrollGeometryChange(for: CGSize.self) { g in
            CGSize(width: g.contentOffset.x + g.contentInsets.leading, height: g.containerSize.width)
        } action: { _, v in
            let w: CGFloat = max(v.height, 1)
            MusicChannelDrift.shared.update(position: v.width / w, width: v.height, selected: idx)
        }
        .onChange(of: idx) { _, i in
            MusicChannelDrift.shared.reselect(i)   // 970 不再叠动画，drift 跟滚动同帧
        }
        .onAppear { MusicChannelDrift.shared.reset(index: idx) }
    }

    private func pageCell(_ k: String) -> some View {
        page(k)
            .containerRelativeFrame(.horizontal)
            .frame(maxHeight: .infinity)
            .id(k)
    }

    /// 轮播接管手势前外层可能已经挪了几 pt：弹回当前页
    private func snap(_ proxy: ScrollViewProxy) {
        let k: String = current
        withAnimation(MusicChannel.spring) { proxy.scrollTo(k, anchor: .leading) }
    }
}

/// 有声书页背景（AudiobookHomeBackdrop，1.23.272 批准的那张）：整屏铺，按分页位置平移 → 只在有声书页后面，跟着页面滑
struct MusicChannelBookBackdrop: View {
    var index: Int?
    @ObservedObject private var drift = MusicChannelDrift.shared

    var body: some View {
        if let index, drift.width > 0 {
            let d: CGFloat = CGFloat(index) - drift.position
            if abs(d) < 1 {
                AudiobookHomeBackdrop()
                    .offset(x: d * drift.width)
            }
        }
    }
}
