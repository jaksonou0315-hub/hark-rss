import SwiftUI

// MARK: - 音乐菜单统一底部弹窗（1.23.552，用户代码包 7 份 HTML 规格）
// 音乐部分全部菜单改底部弹出：音乐首页 / 歌手页 / 编辑歌手信息 /
// 常听歌曲页 / 专辑页 / 歌曲行 / 播放页，同一套弹窗规格——
// 暗幕 rgba(8,12,10,.42) 点外关闭；弹窗左右/底距 8、圆角 38、
// 内边距 0 14 16，抓手 38×5 白 45%（可下滑关闭）；
// 头图 50 圆角 10（歌手圆图）+ 标题 17 半粗 + 副题 13 白 60%；
// 快捷排高 64 圆角 16 间距 8 字 12；组题 13 白 55%（左距 6 下距 6）；
// 组卡圆角 16 白 10% 底、0.5 白 14% 边、组距 10；
// 行高 46 左距 16 字 16、图标占 24 宽右距 14、右值 14 白 60%、
// 箭头白 55%；分隔 0.5 白 13% 左距 54；说明小字 12 白 50%；
// 红字 #ff8a80 只给删除项、单独垫底。iPad 宽封顶 560 居中、
// 高封顶屏高-110 内容内部滚动。底换 Liquid Glass 2.0 Glass.clear +
// 各页主色派生 tint/底衬（HTML 渐变磨砂不照搬、不写死颜色）。

/// 1.23.599 自绘底部弹窗卡高统一口径（音乐/有声书/电台共用外壳、
/// 漫画三点、电子书联网查找、漫画联网匹配同走）：内容短于屏高/3 时
/// 卡高=内容高不留空玻璃；内容长时先弹屏高/3、上拖展开到内容高
/// （封顶屏高-110 且不超安全区，底边在底栏上方 8）；拖动中卡高
/// 永不超过内容高（上拖短菜单不撑出空玻璃）。natural<=0 未量到时
/// 先按屏高/3，量到即收。599 前展开有屏高 62% 下限，短菜单上拖
/// 必空出一截，且量高在 ScrollView 内会被视口高污染形成反馈。
enum SheetH599 {
    /// 1.23.610 弹窗贴底弹出：600 卡底距屏底恒定预留 112，全屏
    /// 播放页/专辑页无底栏也抬高 78~112，弹窗浮在中间不像底部
    /// 弹出（用户截图）。改按实际占位：GeometryReader 底边已在
    /// 底栏上方（安全区含底栏占高）时卡底只距其底边 8，贴底栏
    /// 上方；铺满屏底时只让 Home 安全区（封顶 34）+8 贴屏底。
    /// 内容底距 20 保留，最后一项不贴卡底。
    static func bottomPad610(geo: GeometryProxy) -> CGFloat {
        let screenH = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
        let gapBelow610 = screenH - geo.frame(in: .global).maxY
        if gapBelow610 > 44 { return 8 }
        return min(geo.safeAreaInsets.bottom, 34) + 8
    }
    /// 1.23.607 拖动单层跟手：旧实现拖动直接改卡高（frame height），
    /// 下拖时底边钉死、卡被压缩，ScrollView 视口缩小还会自动钉底
    /// 调整滚动偏移，内容与卡框双层错位、文字双影；上拖短菜单卡高
    /// 封顶内容高纹丝不动像卡死。改：下拖整卡 offset 平移（高不变、
    /// 视口不 resize、滚动偏移不动，背景/内容/阴影一层跟手）；
    /// 上拖长菜单底边钉死长高展开（同系统 detent），长到顶或短菜单
    /// 超出部分橡皮筋阻尼。松手吸附才动画改高/回位。
    static func layout607(natural: CGFloat, expanded: Bool, drag: CGFloat,
                          screenH: CGFloat, availH: CGFloat) -> (height: CGFloat, offsetY: CGFloat) {
        let maxH = max(min(screenH - 110, availH - 16), 240)
        let cap = natural > 0 ? min(natural, maxH) : min(screenH / 3, maxH)
        let base = expanded ? cap : min(cap, screenH / 3)
        if drag >= 0 { return (base, drag) }
        let grow = min(-drag, cap - base)
        let excess = -drag - grow
        return (base + grow, -min(excess * 0.25, 28))
    }
    /// 内容是否长于三分之一（才谈得上展开/收回两档）
    static func canExpand(natural: CGFloat, screenH: CGFloat) -> Bool {
        natural > screenH / 3 + 1
    }
}

/// 1.23.608 全仓自绘底部弹窗拖动统一口径（607 只修了抓手，四处
/// 各复制一份阈值逻辑且内容区拖动没交接）：①内容区上/下拉与抓手
/// 同走整卡拖动——未展开上拖先展开、滚到顶下拖整卡下移收回/关闭，
/// 不再只有 25pt 抓手能拖、内容区橡皮筋与卡框双层错位；②松手
/// 判定四处共用一份；③关闭滑出期间 closing 锁住暗幕/关闭钮/再拖，
/// 延迟关闭不会误关刚重开的弹窗；④重开重置展开/位移/量高/锁滚动，
/// 不残留上次状态。系统 sheet 走 presentationDetents 本就是此行为。
enum SheetEnd608 { case expand, collapse, close, stay }

extension SheetH599 {
    static func end608(dy: CGFloat, predicted: CGFloat, expanded: Bool, canExpand: Bool) -> SheetEnd608 {
        if (dy < -60 || predicted < -140) && canExpand && !expanded { return .expand }
        if expanded && canExpand && dy > 60 { return .collapse }
        if !(expanded && canExpand) && (dy > 80 || predicted > 160) { return .close }
        return .stay
    }
}

/// 自绘弹窗拖动手势：抓手区 contentMode=false 直接拖卡；内容区
/// contentMode=true 与 ScrollView simultaneous，方向/滚动位置对了
/// 才接管（下拖须已滚到顶、上拖须未展开且可展开），接管即锁滚动，
/// 整卡一层跟手；不对就放行给内容滚动/点按，不打架。
struct SheetDrag608: ViewModifier {
    @Binding var expanded: Bool
    @Binding var drag: CGFloat
    @Binding var dragging: Bool
    @Binding var closing: Bool
    var natural: CGFloat
    var screenH: CGFloat
    var contentMode = false
    var scrollAtTop = true
    var onClose: () -> Void
    @State private var engaged608 = false
    @State private var decided608 = false

    func body(content: Content) -> some View {
        if contentMode {
            content.simultaneousGesture(gesture608)
        } else {
            content.gesture(gesture608)
        }
    }

    private var gesture608: some Gesture {
        DragGesture(minimumDistance: contentMode ? 10 : 4)
            .onChanged { v in
                guard !closing else { return }
                let dy = v.translation.height
                if contentMode && !decided608 {
                    decided608 = true
                    let canGrow = SheetH599.canExpand(natural: natural, screenH: screenH)
                    engaged608 = abs(dy) > abs(v.translation.width)
                        && ((dy > 0 && scrollAtTop) || (dy < 0 && !expanded && canGrow))
                } else if !contentMode {
                    engaged608 = true
                }
                guard engaged608 else { return }
                dragging = true
                // 内容区接管阈值 10 先扣掉，卡不跳一截
                drag = contentMode ? dy - (dy > 0 ? min(dy, 10) : max(dy, -10)) : dy
            }
            .onEnded { v in
                decided608 = false
                guard engaged608, !closing else { engaged608 = false; return }
                engaged608 = false
                dragging = false
                let dy = v.translation.height
                let spring = Animation.spring(response: 0.32, dampingFraction: 0.86)
                switch SheetH599.end608(dy: dy, predicted: v.predictedEndTranslation.height,
                                         expanded: expanded,
                                         canExpand: SheetH599.canExpand(natural: natural, screenH: screenH)) {
                case .expand:
                    withAnimation(spring) { expanded = true; drag = 0 }
                case .collapse:
                    withAnimation(spring) { expanded = false; drag = 0 }
                case .close:
                    // 先整卡滑出再关；closing 锁住期间的暗幕/关闭钮/再拖，
                    // 延迟回调不会误关重开的弹窗
                    closing = true
                    withAnimation(.easeIn(duration: 0.22)) { drag = 900 }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { onClose() }
                case .stay:
                    withAnimation(spring) { drag = 0 }
                }
            }
    }
}

/// 底部弹窗外壳：暗幕 + 底部滑入卡。
/// 1.23.584 先只弹出到屏幕三分之一，抓手往上拖展开到内容全高
/// （封顶屏高-110），展开态往下拖先收回三分之一、再拖关闭；
/// 内容比三分之一还矮时按内容高弹出（不留空玻璃）。内容可滚动。
struct MusicSheet552<Content: View>: View {
    var tint: Color
    var cream614: Bool = false   // 614 电子书三点菜单奶油实底（2.html），默认深色不变
    var onClose: () -> Void
    @ViewBuilder var content: () -> Content
    @State private var expanded584 = false
    @State private var contentH584: CGFloat = 0
    @State private var drag584: CGFloat = 0   // 正=往下拖，负=往上拖
    @State private var dragging592 = false    // 592 拖抓手时锁内容滚动
    @State private var closing608 = false     // 608 关闭滑出中锁暗幕/再拖
    @State private var scrollAtTop608 = true  // 608 内容区下拖交接判定

    var body: some View {
        GeometryReader { geo in
            let pad600 = SheetH599.bottomPad610(geo: geo)
            ZStack(alignment: .bottom) {
                // 592 暗幕单独淡入淡出，卡只滑入不叠 opacity（双动画文字发虚）
                // 621 cream 背后包 backdrop blur+sepia：共用外壳拿不到背后图层做真
                // backdrop-filter，仅 cream 用 ultraThinMaterial 背景模糊+棕 sepia 罩近似，
                // 其它弹窗暗幕口径不变
                Group {
                    if cream614 {
                        ZStack {
                            Rectangle().fill(.ultraThinMaterial)
                            Color(red: 96/255, green: 64/255, blue: 32/255).opacity(0.30)
                        }
                    } else {
                        Color(red: 8 / 255, green: 12 / 255, blue: 10 / 255).opacity(0.42)
                    }
                }
                .ignoresSafeArea()
                .transition(.opacity)
                .onTapGesture { if !closing608 { onClose() } }   // 608 滑出中不重复关
                // 610 卡底贴底/贴底栏上方（见 bottomPad610），availH 扣掉
                // 多出的底距，展开封顶不超顶、最后一项完整露在底栏上方
                card(screenH: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom,
                     availH: geo.size.height - max(0, pad600 - 8))
                    .frame(maxWidth: min(geo.size.width - 16, 560))
                    .padding(.horizontal, 8)
                    .padding(.bottom, pad600)
                    .transition(.move(edge: .bottom))   // 592 只滑不淡，文字不发虚
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .environment(\.colorScheme, cream614 ? .light : .dark)
        // 开着锁后台刷新（同 LockedMenu），弹窗背后列表不重排、弹窗不跳
        .onAppear { expanded584 = false; drag584 = 0; contentH584 = 0; dragging592 = false; closing608 = false; scrollAtTop608 = true; MenuGate.opened() }   // 608 重开不残留展开/位移/量高/锁滚动
        .onDisappear { MenuGate.closed() }
    }

    /// 当前卡高：未展开 = min(内容高, 屏高/3)，展开 = min(内容高, 屏高-110)；
    /// 拖动中跟手增减（往下拖变矮即下滑观感，往上拖变高）
    private func cardLayout607(screenH: CGFloat, availH: CGFloat) -> (height: CGFloat, offsetY: CGFloat) {
        // 607 下拖整卡平移、上拖长高/橡皮筋，见 SheetH599.layout607
        SheetH599.layout607(natural: contentH584, expanded: expanded584,
                            drag: drag584, screenH: screenH, availH: availH)
    }

    private func card(screenH: CGFloat, availH: CGFloat) -> some View {
        // 592 抓手移出 ScrollView：原先抓手在滚动区内，上拖时内容滚动与
        // 卡高增长双手势同时跑，文字被双重位移成模糊双影；拖抓手时锁滚动
        VStack(spacing: 0) {
            Capsule().fill(cream614 ? Color(red: 48/255, green: 40/255, blue: 32/255).opacity(0.18) : Color.white.opacity(0.45))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)
                .frame(height: cream614 ? 27 : 25)   // 621 cream 抓手区头部始于 27，其它弹窗仍 25
                .contentShape(Rectangle())
                .modifier(SheetDrag608(expanded: $expanded584, drag: $drag584,
                                       dragging: $dragging592, closing: $closing608,
                                       natural: contentH584, screenH: screenH,
                                       onClose: onClose))
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) { content() }
                    .padding(.horizontal, 14).padding(.bottom, 20)   // 600 内容底距 20，最后一项不贴卡底
                    // 599 fixedSize 纵向量理想高：原量高随 ScrollView 视口
                    // 长高而长高（内容短于视口时量到的是视口高），上拖越拖
                    // 量得越高、卡越撑，空玻璃收不回来
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                        // 内容高含抓手区（cream 621 为 27、其它 25），与量高口径一致
                        let grab621: CGFloat = cream614 ? 27 : 25
                        if abs(h + grab621 - contentH584) > 0.5 { contentH584 = h + grab621 }
                    }
            }
            .scrollDisabled(dragging592)
            // 608 内容区拖动交接：滚到顶下拖整卡下移、未展开上拖展开，
            // 与抓手同口径，不再内容橡皮筋与卡框双层错位
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top }
                action: { _, y in scrollAtTop608 = y <= 1 }
            .modifier(SheetDrag608(expanded: $expanded584, drag: $drag584,
                                   dragging: $dragging592, closing: $closing608,
                                   natural: contentH584, screenH: screenH,
                                   contentMode: true, scrollAtTop: scrollAtTop608,
                                   onClose: onClose))
        }
        .frame(height: cardLayout607(screenH: screenH, availH: availH).height, alignment: .top)
        .background {
            ZStack {
                // 611 弹窗底衬压暗：610 只修贴底，截图里另一半问题没动——
                // 底衬只有 tint 34% + clear 玻璃，浅色封面 tint 时整卡近
                // 透明，底下播放钮/标题透进来与菜单字叠成一团、白字发虚。
                // 加黑 52% 底 + tint 42% 保留封面色相，clear 玻璃仍在
                // 最上层（玻璃规则不变），透出只剩暗影不抢字。
                if cream614 {
                    // 621 包 .sheet 奶油 #F4EBDD 实底圆角 30+噪点平铺，平面底去清玻璃
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .fill(Color(red: 244/255, green: 235/255, blue: 221/255))
                    Image(uiImage: YUEPkg621.noiseTile621).resizable(resizingMode: .tile)
                        .opacity(0.5)
                        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 38, style: .continuous)
                        .fill(Color.black.opacity(0.52))
                    RoundedRectangle(cornerRadius: 38, style: .continuous)
                        .fill(tint.opacity(0.42))
                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 38, style: .continuous),
                                      tint: tint.opacity(0.30), clear: true)
                }
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: cream614 ? 30 : 38, style: .continuous)
                .stroke(cream614 ? Color.clear : Color.white.opacity(0.35), lineWidth: 0.5)
        }
        // 607 内容裁进圆角卡框：原先无 clip，改高/吸附时 ScrollView
        // 内容溢出圆角外与卡框错位成双层；offset 整卡一层平移
        .clipShape(RoundedRectangle(cornerRadius: cream614 ? 30 : 38, style: .continuous))
        .allowsHitTesting(!closing608)   // 615 下滑关闭滑出期间内容行钮失效，防误点/双推
        // 621 cream sheet 影 0 -10 40 rgba(40,25,10,.3)（blur40→radius20）；其它弹窗原影不变
        .shadow(color: cream614 ? Color(red: 40/255, green: 25/255, blue: 10/255).opacity(0.3)
                                : Color.black.opacity(0.3),
                radius: 20, y: cream614 ? -10 : -5)
        .offset(y: cardLayout607(screenH: screenH, availH: availH).offsetY)
        .foregroundStyle(cream614 ? Color(red: 48/255, green: 40/255, blue: 32/255) : Color.white)
    }
}

/// 弹窗头：图（50）+ 标题 17 半粗 + 副题 13 白 60%；编辑歌手信息带返回钮
struct MusicSheetHead552<Leading: View>: View {
    var title: String
    var subtitle: String
    var onBack: (() -> Void)? = nil
    @ViewBuilder var leading: () -> Leading

    var body: some View {
        HStack(spacing: 12) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 34, height: 34)
                        .background { Circle().fill(Color.white.opacity(0.14)) }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
            }
            leading()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4).padding(.bottom, 14)
    }
}

/// 快捷钮：高 64 圆角 16，图标 + 12 字
struct MusicSheetQuick552: View {
    var title: String
    var icon: String
    var open = false
    var disabled = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 21))
                Text(title).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background {
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                  tint: Color.white.opacity(open ? 0.22 : 0.12), clear: true)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

/// 组题：13 白 55%
struct MusicSheetGroupTitle552: View {
    var text: String
    var body: some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.55))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6).padding(.bottom, 6)
    }
}

/// 组卡：圆角 16 白 10% 玻璃，组距 10（最后一组 0）
struct MusicSheetGroup552<Content: View>: View {
    var last = false
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) { content() }
            .background {
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                  tint: Color.white.opacity(0.10), clear: true)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.bottom, last ? 0 : 10)
    }
}

/// 组内分隔：0.5 白 13% 左距 54
struct MusicSheetSep552: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.13))
            .frame(height: 0.5)
            .padding(.leading, 54)
    }
}

/// 菜单行：高 46（带副说明 56），左距 16，图标占 24 右距 14
struct MusicSheetRow552: View {
    var title: String
    var icon: String
    var subtitle: String = ""
    var value: String = ""
    var red = false
    var chevron = false
    var open = false
    var disabled = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 19))
                    .frame(width: 24)
                    .padding(.trailing, 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16)).lineLimit(1).minimumScaleFactor(0.7)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.system(size: 11.5))
                            .foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if !value.isEmpty {
                    Text(value).font(.system(size: 14))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .padding(.leading, 6)
                }
            }
            .foregroundStyle(red ? Color(red: 1, green: 0.54, blue: 0.5) : Color.white)
            .padding(.horizontal, 16)
            .frame(height: subtitle.isEmpty ? 46 : 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

/// 展开子行：左缩进对齐主行文字，高 44 字 15
struct MusicSheetSubRow552: View {
    var title: String
    var icon: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .frame(width: 24)
                    .padding(.trailing, 14)
                Text(title).font(.system(size: 15)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
            }
            .foregroundStyle(Color.white.opacity(0.9))
            .padding(.leading, 54).padding(.trailing, 16)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 说明小字：12 白 50%（删除组下「共 N 首…」）
struct MusicSheetNote552: View {
    var text: String
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.5))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8).padding(.top, -4).padding(.bottom, 10)
    }
}
