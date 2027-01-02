import SwiftUI

// 979 只换 iPad 底栏（用户 RootTabs 代码数值，手机不动）：
// iPad（regular）隐藏系统标签栏（顶部浮动那条），底部中间手绘玻璃胶囊
// 高 56、四文字标签 16 semibold 横 padding 20、选中白 22% 胶囊底
// matchedGeometry 滑移、未选 opacity 0.7，右侧独立搜索圆 56、间距 12、
// 底距 16。手机完全保持现行系统 TabView 壳 + 870 下滑收回 + 迷你条。
// 846 吞点按前科对策：玻璃只作背景（interactive: false，容器玻璃不吃
// 点按），每颗按钮 contentShape(Capsule/Circle) 完整命中区，按钮在玻璃
// 之上；逐 tab 点按只改现有 selection 状态，不建第二套导航。

/// 979 藏 iPad 胶囊计数器，分两类登记（983 自查修确定性丢底栏）：
/// 壳登记（846 频道壳在场）只让根层胶囊让位、防双栏，壳自己的胶囊照显；
/// 详情登记（详情/播放/整理等现行无底栏页）才藏全部胶囊。
/// 原单一计数：阅读频道电子书/漫画两壳保活同挂、切一次计数=2，
/// 壳胶囊条件 count<=1 两边全藏、根层也被藏，底栏整条消失。
/// 分开后两壳同挂只压根层，当前态壳胶囊常显；详情在任一保活树里
/// 仍藏全部（详情态切换胶囊本就藏、切不到对面，不误伤）。
final class PadBarHide979: ObservableObject {
    static let shared = PadBarHide979()
    @Published private(set) var shellCount979 = 0
    @Published private(set) var detailCount979 = 0
    private var shellHolders979: Set<UUID> = []
    private var detailHolders979: Set<UUID> = []
    /// 根层胶囊是否让位（壳在场或详情页）
    var rootHidden979: Bool { shellCount979 > 0 || detailCount979 > 0 }
    /// 壳内胶囊是否藏（只有详情页藏，壳自己不藏自己）
    var detailHidden979: Bool { detailCount979 > 0 }
    /// 迷你条落点口径：根胶囊不在时落回底部
    var hidden: Bool { rootHidden979 }
    func acquire979(_ id: UUID, shell: Bool) {
        if shell { shellHolders979.insert(id); shellCount979 = shellHolders979.count }
        else { detailHolders979.insert(id); detailCount979 = detailHolders979.count }
    }
    func release979(_ id: UUID) {
        shellHolders979.remove(id); shellCount979 = shellHolders979.count
        detailHolders979.remove(id); detailCount979 = detailHolders979.count
    }
}

/// 979 页面侧登记：active 时登记。闸门 = iPad 设备 + regular 宽度
/// （983 修：只看 regular 时手机横屏也是 regular，手机会误走 iPad
/// 胶囊、「手机不动」不成立）；手机任何方向不登记、不改现有行为；
/// iPad 分屏切到 regular 时 onChange 补登记。
struct HidesPadBar979: ViewModifier {
    var active: Bool = true
    var shell979: Bool = false
    @Environment(\.horizontalSizeClass) private var hSize979
    @State private var id979 = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { sync979() }
            .onDisappear { PadBarHide979.shared.release979(id979) }
            .onChange(of: active) { _, _ in sync979() }
            .onChange(of: hSize979) { _, _ in sync979() }
    }

    private func sync979() {
        if active, Device.isPad, hSize979 == .regular {
            PadBarHide979.shared.acquire979(id979, shell: shell979)
        } else {
            PadBarHide979.shared.release979(id979)
        }
    }
}

extension View {
    /// 979 iPad 藏底部胶囊：详情/播放等页默认详情登记（藏全部）；
    /// 846 频道壳传 shell: true 只让根层让位、壳胶囊照显
    func hidesPadBar979(_ active: Bool = true, shell: Bool = false) -> some View {
        modifier(HidesPadBar979(active: active, shell979: shell))
    }

    /// 979 iPad 藏系统标签栏（顶部浮动条）：只在 iPad regular 生效，
    /// 手机（含横屏 regular）原样走系统底栏
    @ViewBuilder
    func hideSystemTabBar979(_ pad: Bool) -> some View {
        if pad, Device.isPad {
            toolbar(.hidden, for: .tabBar)
        } else {
            self
        }
    }
}

/// 1089 iPad 底栏下滑收回（同手机 870 样子，用户定版图二）：iPad 系统栏
/// 已藏、870 的 tabBarMinimizeBehavior 无栏可收，改手绘胶囊自己收——
/// 内容下滑收成选中圆 + 搜索圆，迷你条紧凑版落两圆中间同排；回滑/回顶/
/// 点选中圆展开。状态全局一份，根层与 846 壳共用（同一时刻只一处胶囊在场）。
final class PadBarMinimize1089: ObservableObject {
    static let shared = PadBarMinimize1089()
    @Published private(set) var minimized1089 = false
    func set1089(_ v: Bool) {
        guard v != minimized1089 else { return }
        withAnimation(.snappy(duration: 0.25)) { minimized1089 = v }
    }
}

/// 1089 滚动驱动收回：挂在根/壳容器上读子 ScrollView 偏移（同 MusicPages
/// 祖先挂 onScrollGeometryChange 口径）。只认纵向位移：横滑行 y 不变不触发；
/// 回顶（y<40）必展开。手机不挂（enabled=false 原样走系统 870）。
struct PadScrollMinimize1089: ViewModifier {
    let enabled: Bool
    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.onScrollGeometryChange(for: CGFloat.self) { g in
                (g.contentOffset.y + g.contentInsets.top).rounded()
            } action: { old, y in
                if y < 40 { PadBarMinimize1089.shared.set1089(false) }
                else if y - old > 8 { PadBarMinimize1089.shared.set1089(true) }
                else if old - y > 8 { PadBarMinimize1089.shared.set1089(false) }
            }
        } else {
            content
        }
    }
}

/// 979 iPad 底部玻璃胶囊：四文字标签 + 右侧独立搜索圆。
/// selection 桥接现有根 tab 状态（0媒体库 1直播 2来源 3设置 4搜索），
/// fg 随页面深浅翻（深页白字、浅页深字，同迷你条 785 口径）。
struct PadBottomBar979: View {
    var selection: Int
    var fg: Color = .white
    /// 1089 收回态中间给紧凑迷你条留的空位宽（根层有迷你条时传 420，
    /// 壳内/无迷你条传 0 两圆相邻居中）
    var miniGap1089: CGFloat = 0
    var onSelect: (Int) -> Void
    @Namespace private var ns979
    @ObservedObject private var minimize1089 = PadBarMinimize1089.shared

    private let titles979 = ["媒体库", "直播", "来源", "设置"]
    private let icons1089 = ["play.rectangle.fill", "antenna.radiowaves.left.and.right", "externaldrive.fill", "gearshape.fill"]

    /// 1002 菜单栏看不清（用户 iPad 影视截图：清玻璃胶囊压海报，
    /// 「来源」被海报颜色吞掉）：玻璃后垫实衬底——白字深页垫黑 58%、
    /// 深字浅页垫白 72%，任何海报/内容滚到栏下标签都读得清。
    /// 衬底在玻璃之后（background 在 glass 外层），玻璃边光保留；
    /// 尺寸/标签/选中口径 979 不变。本组件只在 iPad regular 出现，
    /// 共用处同批受益：根层四 tab+搜索、846 壳（阅读/Jing）。
    private var backing1002: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(fg).getRed(&r, green: &g, blue: &b, alpha: &a)
        // 1017 M9 衬底加深一档（黑58→66%/白72→80%），未选标签对比同步提高（见 item979 opacity）
        return (r + g + b) / 3 > 0.5 ? Color.black.opacity(0.66) : Color.white.opacity(0.80)
    }

    var body: some View {
        HStack(spacing: 12) {
            if minimize1089.minimized1089 {
                minimizedItem1089   // 1089 收回：只剩选中圆，点它展开不切 tab
                if miniGap1089 > 0 {
                    Color.clear.frame(width: miniGap1089, height: 56)   // 紧凑迷你条同排落位（MusicAccessory overlay）
                }
            } else {
                HStack(spacing: 2) {
                    ForEach(0..<4, id: \.self) { i in
                        item979(i)
                    }
                }
                .padding(4)
                .glass(in: Capsule(), interactive: false)   // 846 玻璃只作背景不吞点按
                .background(Capsule().fill(backing1002))   // 1002 实衬底垫玻璃后，压海报也看得清
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)   // 1002 与海报拉开层次
            }

            Button {
                PadBarMinimize1089.shared.set1089(false)   // 1089 进搜索先展开，回页是展开态
                withAnimation(.snappy(duration: 0.25)) { onSelect(4) }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(fg)
                    .frame(width: 56, height: 56)
                    .background {
                        if selection == 4 { Circle().fill(fg.opacity(0.22)) }
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glass(in: Circle(), interactive: false)
            .background(Circle().fill(backing1002))   // 1002 搜索圆同胶囊实衬底
            .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
            .accessibilityLabel("搜索")
            .accessibilityAddTraits(selection == 4 ? [.isSelected] : [])
        }
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .dynamicTypeSize(.large)   // 字号锁定 16 固定
    }

    /// 1089 收回态选中圆（图二）：56 圆、图标+小字、选中胶囊底色；
    /// 搜索选中时左圆显媒体库（搜索圆在右高亮，点左圆回媒体库）
    private var minimizedItem1089: some View {
        let i = selection < 4 ? selection : 0
        return Button {
            if selection < 4 {
                PadBarMinimize1089.shared.set1089(false)   // 点选中圆只展开，不重选/不退出壳
            } else {
                PadBarMinimize1089.shared.set1089(false)
                withAnimation(.snappy(duration: 0.25)) { onSelect(0) }
            }
        } label: {
            VStack(spacing: 1) {
                Image(systemName: icons1089[i]).font(.system(size: 17, weight: .semibold))
                Text(titles979[i]).font(.system(size: 9, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(fg)
            .frame(width: 56, height: 56)
            .background(Circle().fill(fg.opacity(0.22)))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(in: Circle(), interactive: false)
        .background(Circle().fill(backing1002))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        .accessibilityLabel("\(titles979[i])，点按展开底栏")
        .accessibilityAddTraits(selection < 4 ? [.isSelected] : [])
    }

    private func item979(_ i: Int) -> some View {
        let on = selection == i
        return Button {
            withAnimation(.snappy(duration: 0.25)) { onSelect(i) }
        } label: {
            Text(titles979[i])
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)   // 983 窄分屏 regular 时缩字不裁胶囊（正常宽 16 原样）
                .foregroundStyle(fg)
                .padding(.horizontal, 20)
                .frame(height: 48)
                .background {
                    if on {
                        Capsule().fill(fg.opacity(0.22))
                            .matchedGeometryEffect(id: "sel979", in: ns979)
                    }
                }
                .opacity(on ? 1 : 0.9)   // 1017 M9 未选 0.7→0.9，压海报也读得清（选中仍靠胶囊底区分）
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(titles979[i])
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

/// 979 870 下滑收回只留手机：iPad 系统栏已藏、胶囊常驻不收回
struct MinimizingPhone979: ViewModifier {
    let pad: Bool
    @ViewBuilder
    func body(content: Content) -> some View {
        if pad, Device.isPad {   // 983 手机横屏 regular 仍走 870 收回，不误判 iPad
            content
        } else {
            content.minimizingTabBar870()
        }
    }
}
