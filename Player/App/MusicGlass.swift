import SwiftUI

// MARK: - 1.23.275 音乐「液态玻璃 2.0」公用外观（只给音乐通道用）
// - 卡片 / 胶囊 / 圆钮：iOS 26 用透明清玻璃 Glass.clear（1.23.322 用户：不要毛玻璃雾面，极光透过卡片清晰可见）
// - 选中态 / 主操作：白色染色玻璃 + 柔和白光（1.23.464 音乐白色全删，改白灰）
// - 密集列表行用 MusicGlassLite：同走透明清玻璃，tint 极淡，选中态白 tint
// - 玻璃一律做 background，内容在玻璃之上，不盖字
// - 进度细线 MusicHairline：1.5pt（播放页进度条 / 音量条不用它，保持原样）

extension View {
    /// 781 音乐白底语义（whitePage758 去 preferredColorScheme 版）：纯白底 + 浅色环境 +
    /// isWhitePage758 标记（共用件/菜单/选择条据此翻深字浅卡）+ 深 tint + 字号锁定。
    /// 通道分页里不用 preferredColorScheme，免得滑到电台/播客/有声书时整窗外观被带偏。
    func musicWhite781() -> some View {
        scrollContentBackground(.hidden)
            .background { Color.white.ignoresSafeArea() }
            .environment(\.colorScheme, .light)
            .environment(\.isWhitePage758, true)
            .tint(.black)   // 808 显式黑，同 whitePage758（primary 工具栏解析成白）
            .dynamicTypeSize(.large)   // 字号锁定不跟系统文字大小变
    }

    /// 922 白底二级页顶部衬底：全局导航栏透明（669）+ 滚动边缘模糊关，
    /// 滚动卡片会透到状态栏/标题/返回钮下压字。白渐隐盖住状态栏+导航栏区，
    /// 导航栏下 20pt 渐隐到透明；衬在工具栏之下（标题/返回钮清晰），不吃点击。
    func whiteTopBar922() -> some View {
        overlay(alignment: .top) {
            let top = MusicLG.safeTop
            // 926 渐隐尾巴原伸到导航栏下 20pt 常开，静止时洗掉内容顶部（标题/首行封面）；
            // 收进导航栏内：只盖状态栏+导航栏区，栏下内容不洗
            let total = top + 44
            LinearGradient(stops: [
                .init(color: .white, location: 0),
                .init(color: .white.opacity(0.97), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: total)
            .allowsHitTesting(false)
            .ignoresSafeArea(edges: .top)
        }
    }

    /// 785 编辑标签/刮削/歌手合并等 Form/List 弹窗按入口上下文翻色：
    /// 白页进（isWhitePage758 标记，宿主捕获注入）走白底深字；
    /// 934 深页进不再走海军蓝旧玻璃，统一播放菜单 glass787 口径
    /// （系统玻璃 sheet 底、分组卡白 7.5%、行高 48、主字 16、边距 16）。
    /// 两分支都把 colorScheme/标记/tint 强制钉死，不继承入口页的
    /// 浅/深环境串色。字号锁定。
    func musicSheetPage785() -> some View {
        modifier(MusicSheetPage785())
    }
}

private struct MusicSheetPage785: ViewModifier {
    @Environment(\.isWhitePage758) private var white785
    @ViewBuilder
    func body(content: Content) -> some View {
        if white785 {
            content.whitePage758()   // 纯白+浅色+标记+深 tint+字号锁定
                // 787 不设 presentationBackground（musicSheetGlass），内容白底不变
                .font(.system(size: 16))   // 934 主字同播放菜单 16
                .environment(\.defaultMinListRowHeight, 48)   // 934 行高同播放菜单 48
                .listSectionSpacing(18)
        } else {
            // 934 去海军蓝底/旧 GlassPane 行：不设背景，露系统玻璃 sheet 底
            // （同播放菜单 musicSheetGlass），行底由 glassRows 走白 7.5% 分组卡
            content
                .scrollContentBackground(.hidden)
                .environment(\.colorScheme, .dark)
                .environment(\.isWhitePage758, false)
                .environment(\.isSheetGlass787, true)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .preferredColorScheme(.dark)   // 934 系统玻璃 sheet 底钉深色同 musicSheetGlass
                .tint(.white)
                .font(.system(size: 16))
                .environment(\.defaultMinListRowHeight, 48)
                .listSectionSpacing(18)
                .dynamicTypeSize(.large)   // 字号锁定不跟系统文字大小变
        }
    }
}

enum MusicGlassTone {
    /// 1.23.464 音乐白色全删：重点色改纯白（随机/收藏/正在播放/进度/胶囊全白灰），
    /// 次按钮透明深海军蓝玻璃，文字白+浅灰。辉光软/热两档。
    static let accent: Color = Color.white   // 纯白重点色，不再有粉
    static let deepPurple: Color = Color(red: 0.106, green: 0.118, blue: 0.200) // 1.23.383 中性深海军蓝
    static let graphite: Color = Color(red: 0.20, green: 0.20, blue: 0.22)   // 1.23.464 中性石墨灰（原暗梅紫已删）
    static let navy: Color = Color(red: 0.090, green: 0.098, blue: 0.216)       // #171937 午夜海军蓝
    /// 默认玻璃 tint：深紫+电光蓝各半混合（与主页 MusicHomePalette.glassTint 同值）
    static let glassTint: Color = Color(red: 0.145, green: 0.153, blue: 0.173) // 1.23.449 石墨玻璃
    /// 1.23.464 主按钮白灰渐变（与主页 MusicHomePalette.primaryGradient 同值）：随机播放专用，白字改黑字
    static var primaryGradient: LinearGradient {
        LinearGradient(colors: [Color.white, Color(red: 0.78, green: 0.78, blue: 0.80)], startPoint: .leading, endPoint: .trailing)
    }
    static let glowSoftOpacity: Double = 0.22
    static let glowSoftRadius: CGFloat = 8
    static let glowHotOpacity: Double = 0.38
    static let glowHotRadius: CGFloat = 12
    /// 高光描边：左上亮白 → 中段几乎透明 → 右下一点白
    static var rim: LinearGradient { LinearGradient(
        colors: [Color.white.opacity(0.55), Color.white.opacity(0.10), Color.white.opacity(0.24), Color.white.opacity(0.34)],
        startPoint: .topLeading, endPoint: .bottomTrailing) }
    /// 选中态描边更亮一点
    static var rimOn: LinearGradient { LinearGradient(
        colors: [Color.white.opacity(0.65), Color.white.opacity(0.30), Color.white.opacity(0.48)],
        startPoint: .topLeading, endPoint: .bottomTrailing) }
}

/// 真玻璃底（放在 .background 里用）
struct MusicGlassSurface<S: Shape>: View {
    var shape: S
    /// nil = 无色玻璃；有值 = 染色玻璃（选中 / 主操作）
    var tint: Color? = nil
    /// 兼容参数（465 全部 Glass.clear 透明清玻璃，按钮/胶囊靠 interactive 区分）
    var clear: Bool = false
    var glow: Bool = false
    /// 1.23.297 按钮 / 胶囊 / 圆钮用 interactive（按压有真玻璃形变）；大卡片不用，省性能
    var interactive: Bool = false
    /// 顶栏那种贴边玻璃不要描边
    var rim: Bool = true
    @Environment(\.isWhitePage758) private var white781   // 781 白底页玻璃翻淡灰 tint/灰边，深色页不变

    var body: some View {
        // 1.23.344 无辉光时不挂 shadow 修饰（radius 0 也多一层合成，长列表/多卡片累积）
        if glow {
            rimmed.shadow(color: glowColor, radius: MusicGlassTone.glowHotRadius)
        } else {
            rimmed
        }
    }

    private var rimmed: some View {
        base
            .overlay { if rim { shape.stroke(white781 ? Self.rim781 : (tint == nil ? MusicGlassTone.rim : MusicGlassTone.rimOn), lineWidth: 0.8) } }
    }

    /// 781 白底玻璃细边：黑 10%→4%→8%（同 GlassPane 白底口径）
    private static var rim781: LinearGradient {
        LinearGradient(colors: [.black.opacity(0.10), .black.opacity(0.04), .black.opacity(0.08)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var glowColor: Color {
        guard glow else { return Color.clear }
        // 781 白底白辉光看不见，改淡黑影保层次
        return white781 ? Color.black.opacity(0.14)
            : (tint ?? Color.white).opacity(MusicGlassTone.glowHotOpacity)
    }

    /// 1.23.322 透明清玻璃：默认 tint 极淡（0.14），极光透过卡片清晰可见、不雾面；
    /// 文字靠深蓝紫底+白字对比。玻璃只做 background，内容在玻璃之上不被折射。
    private var glassTint: Color {
        tint ?? (white781 ? Color.black.opacity(0.04) : MusicGlassTone.glassTint.opacity(0.14))   // 781 白底默认淡灰玻璃
    }

    @ViewBuilder private var base: some View {
        if #available(iOS 26.0, *) {
            // 1.23.322 起全部透明清玻璃（不要毛玻璃雾面），465 复核无例外
            Color.clear.glassEffect(Glass.clear.tint(glassTint).interactive(interactive), in: shape)
        } else {
            // 旧系统回退与真玻璃同 tint：material 压低 + 深紫电光蓝填充，不发白
            ZStack {
                shape.fill(.ultraThinMaterial).opacity(0.22)
                shape.fill(fallbackFill)
            }
        }
    }

    private var fallbackFill: Color {
        if let tint { return tint.opacity(0.30) }
        return white781 ? Color.black.opacity(0.04) : MusicGlassTone.glassTint.opacity(0.16)   // 781
    }
}

/// 1.23.297 全部 Liquid Glass 2.0：原轻玻璃（半透明白底模拟）改走真 glassEffect（clear 通透），
/// 行卡 / 相框 / 小格子同屏多张也统一真折射；选中态白色 tint。旧系统由 MusicGlassSurface 退 Material。
struct MusicGlassLite<S: Shape>: View {
    var shape: S
    var on: Bool = false
    @Environment(\.isWhitePage758) private var white781   // 781 白底选中态改黑染色（原白 tint 在白底看不见）
    var body: some View {
        // 1.23.322 行卡/小格透明清玻璃（用户：不要毛玻璃）
        MusicGlassSurface(shape: shape,
                          tint: on ? (white781 ? Color.black.opacity(0.85) : Color.white.opacity(0.28)) : nil,
                          clear: true, glow: on)
    }
}

/// 1.23.466 排行榜平面领奖台：只做平面台阶（上圆角、下边齐平），
/// 真 Liquid Glass 2.0 透明清玻璃在数字之下，玻璃 tint 按各自封面主色取色；
/// 无圆柱、无透视、无侧面、无阴影，不做 3D。无封面/取不到色退中性白灰玻璃。
struct MusicFlatPodiumStep466: View {
    var rank: Int
    var height: CGFloat
    var scale: CGFloat = 1
    var cover: String? = nil
    var flat644 = false   // 644 主页领奖台去玻璃：1 金渐变、2/3 绿渐变
    var medal648 = false  // 648 排行整页固定金银铜渐变，不跟封面取色
    @State private var palette: AlbumPalette?
    @State private var lookKey = ""

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 14 * scale,
                                           bottomLeadingRadius: 0,
                                           bottomTrailingRadius: 0,
                                           topTrailingRadius: 14 * scale,
                                           style: .continuous)
        let key = cover ?? ""
        let pal: AlbumPalette? = key.isEmpty ? nil
            : ((lookKey == key ? palette : nil) ?? AlbumPaletteStore.cached(key))
        // 封面主色提亮一档做玻璃 tint（平面台要看得出各自封面的颜色），
        // 数字按主色亮度翻黑/白保对比
        let tint: Color = pal.map { $0.main.mix(with: Color.white, by: 0.18)
            .opacity(rank == 1 ? 0.58 : 0.46) }
            ?? Color.white.opacity(rank == 1 ? 0.20 : 0.13)
        let lum: Double = pal.map { 0.2126 * $0.r + 0.7152 * $0.g + 0.0722 * $0.b } ?? 0
        Text("\(rank)")
            .font(.system(size: 30 * scale, weight: .black)) // 682 台内数字30 black
            .monospacedDigit()
            .foregroundStyle(flat644 || medal648 ? Color.white.opacity(rank == 1 ? 0.94 : 0.85)
                             : (lum > 0.62 ? Color.black.opacity(0.78)
                                : Color.white.opacity(rank == 1 ? 0.94 : 0.78)))
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background {
                if medal648 {
                    shape.fill(LinearGradient(
                        colors: rank == 1
                            ? [Color(red: 0xD9 / 255, green: 0xB5 / 255, blue: 0x6E / 255),
                               Color(red: 0xB4 / 255, green: 0x8C / 255, blue: 0x45 / 255)]
                            : (rank == 2
                               ? [Color(red: 0xB9 / 255, green: 0xBE / 255, blue: 0xC6 / 255),
                                  Color(red: 0x8F / 255, green: 0x95 / 255, blue: 0x9E / 255)]
                               : [Color(red: 0xC5 / 255, green: 0x8F / 255, blue: 0x62 / 255),
                                  Color(red: 0x9C / 255, green: 0x6A / 255, blue: 0x43 / 255)]),
                        startPoint: .top, endPoint: .bottom))
                } else if flat644 {
                    // 682 主页金/绿实色（排行页 medal648 金银铜不变）
                    shape.fill(rank == 1
                        ? Color(red: 0.72, green: 0.60, blue: 0.37)
                        : Color(red: 0.44, green: 0.56, blue: 0.32))
                } else {
                    MusicGlassSurface(shape: shape, tint: tint, clear: true)
                }
            }
            .accessibilityHidden(true)
            .task(id: key) { if !flat644 && !medal648 { await loadPalette(key) } }
            .animation(.easeInOut(duration: 0.45), value: lookKey)
    }

    /// 封面取色：缓存优先，没有就后台算主色进 AlbumPaletteStore（同播放页口径）
    private func loadPalette(_ k: String) async {
        guard !k.isEmpty, lookKey != k else { return }
        var p: AlbumPalette? = AlbumPaletteStore.cached(k)
        if p == nil {
            await AlbumPaletteStore.ready()
            p = AlbumPaletteStore.cached(k)
        }
        if p == nil, let img = await ArtworkManager.shared.image(k, .thumb), let cg = img.cgImage {
            p = await Task.detached(priority: .utility) { () -> AlbumPalette? in
                AlbumLook.dominant(cg)
            }.value
            if let p { AlbumPaletteStore.put(p, k) }
        }
        if Task.isCancelled { return }
        palette = p
        lookKey = k
    }
}

extension View {
    /// 玻璃卡片（圆角矩形，通透）
    func musicGlass(_ r: CGFloat = 20, tint: Color? = nil) -> some View {
        background { MusicGlassSurface(shape: RoundedRectangle(cornerRadius: r, style: .continuous), tint: tint, clear: true) }
    }

    /// 玻璃胶囊；on = 白色染色 + 发光（字用黑）；781 白底页 on 改黑底（字用白，调用方按标记分支）
    func musicGlassCapsule(_ on: Bool = false, tint: Color = Color.white) -> some View {
        modifier(MusicGlassCapsule781(on: on, tint: tint))
    }

    /// 玻璃圆钮；on = 白色染色 + 发光（图标用黑）；781 白底页 on 改黑底（图标用白）
    func musicGlassCircle(_ on: Bool = false, tint: Color = Color.white) -> some View {
        modifier(MusicGlassCircle781(on: on, tint: tint))
    }

    /// 轻玻璃（圆角矩形）
    func musicGlassLite(_ r: CGFloat = 14, on: Bool = false) -> some View {
        background { MusicGlassLite(shape: RoundedRectangle(cornerRadius: r, style: .continuous), on: on) }
    }

    /// 封面玻璃边：细高光描边（不改尺寸 / 比例，不影响 zoom 来源）
    /// 638 专辑页 .album-cell img border/outline none：enabled=false 时不画白细边，其余调用点默认不变
    func musicCoverRim(_ r: CGFloat, enabled: Bool = true) -> some View {
        overlay {
            if enabled {
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .stroke(MusicGlassTone.rim, lineWidth: 0.9)
                    .allowsHitTesting(false)
            }
        }
    }

    /// 圆形头像玻璃边
    func musicAvatarRim() -> some View {
        overlay {
            Circle().stroke(MusicGlassTone.rim, lineWidth: 1.2).allowsHitTesting(false)
        }
    }
}

private struct MusicGlassCapsule781: ViewModifier {
    var on: Bool
    var tint: Color
    @Environment(\.isWhitePage758) private var white781
    func body(content: Content) -> some View {
        content.background {
            MusicGlassSurface(shape: Capsule(),
                              tint: on ? (white781 ? Color.black.opacity(0.88) : tint.opacity(0.62)) : nil,
                              glow: on, interactive: true)
        }
    }
}

private struct MusicGlassCircle781: ViewModifier {
    var on: Bool
    var tint: Color
    @Environment(\.isWhitePage758) private var white781
    func body(content: Content) -> some View {
        content.background {
            MusicGlassSurface(shape: Circle(),
                              tint: on ? (white781 ? Color.black.opacity(0.88) : tint.opacity(0.50)) : nil,
                              glow: on, interactive: true)
        }
    }
}

/// 1.5pt 细进度线（播放页以外）
struct MusicHairline: View {
    var frac: Double
    var color: Color = MusicGlassTone.accent
    var track: Bool = true
    var trackOpacity644: Double = 0.12   // 644 继续听 .bar 底白15%
    @Environment(\.isWhitePage758) private var white781   // 781 白底进度线翻黑（原白填充/白底轨看不见）

    var body: some View {
        GeometryReader { g in
            let f: Double = min(max(frac, 0), 1)
            let w: CGFloat = max(3, g.size.width * CGFloat(f))
            ZStack(alignment: .leading) {
                if track { Capsule().fill((white781 ? Color.black : Color.white).opacity(trackOpacity644)) }
                Capsule().fill(white781 ? Color.black.opacity(0.85) : color).frame(width: w)
            }
        }
        .frame(height: 1.5)
    }
}
