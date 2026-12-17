import SwiftUI

// MARK: - 1.23.275 音乐「液态玻璃 2.0」公用外观（只给音乐通道用）
// - 卡片 / 胶囊 / 圆钮：iOS 26 用 Liquid Glass（glassEffect），更早系统退回 ultraThinMaterial + 细高光描边
// - 选中态 / 主操作：荧光粉染色玻璃 + 柔和粉色外发光（粉只做光晕/按钮/重点交互）
// - 密集列表行用 MusicGlassLite：同走真 glassEffect（regular 深紫+电光蓝 tint），选中态粉 tint
// - 玻璃一律做 background，内容在玻璃之上，不盖字
// - 进度细线 MusicHairline：1.5pt（播放页进度条 / 音量条不用它，保持原样）

enum MusicGlassTone {
    /// 1.23.316 色板 token（与 MusicHomePalette 同值）：荧光粉 #E15BB6 只用于光晕/按钮/重点交互（8%），
    /// 次按钮透明深紫玻璃 #32294E，文字白+雾紫白 #A19AC1。辉光软/热两档。
    static let pink: Color = Color(red: 0.882, green: 0.357, blue: 0.714)   // #E15BB6
    static let deepPurple: Color = Color(red: 0.196, green: 0.161, blue: 0.306) // #32294E
    static let twilight: Color = Color(red: 0.380, green: 0.227, blue: 0.416)   // #613A6A
    static let softPink: Color = Color(red: 0.894, green: 0.729, blue: 0.843)   // #E4BAD7
    static let mist: Color = Color(red: 0.631, green: 0.604, blue: 0.757)       // #A19AC1
    static let navy: Color = Color(red: 0.090, green: 0.098, blue: 0.216)       // #171937 午夜海军蓝
    static let bluePurple: Color = Color(red: 0.173, green: 0.235, blue: 0.455) // #2C3C74 蓝紫
    static let electricBlue: Color = Color(red: 0.243, green: 0.369, blue: 0.678) // #3E5EAD 电光蓝
    /// 默认玻璃 tint：深紫+电光蓝各半混合（与主页 MusicHomePalette.glassTint 同值）
    static let glassTint: Color = Color(red: 0.220, green: 0.265, blue: 0.492)
    static let glowSoftOpacity: Double = 0.22
    static let glowSoftRadius: CGFloat = 8
    static let glowHotOpacity: Double = 0.38
    static let glowHotRadius: CGFloat = 12
    /// 高光描边：左上亮白 → 中段几乎透明 → 右下一点粉
    static var rim: LinearGradient { LinearGradient(
        colors: [Color.white.opacity(0.34), Color.white.opacity(0.07), pink.opacity(0.22), electricBlue.opacity(0.22)],
        startPoint: .topLeading, endPoint: .bottomTrailing) }
    /// 选中态描边更亮一点
    static var rimOn: LinearGradient { LinearGradient(
        colors: [Color.white.opacity(0.60), softPink.opacity(0.30), pink.opacity(0.45)],
        startPoint: .topLeading, endPoint: .bottomTrailing) }
}

/// 真玻璃底（放在 .background 里用）
struct MusicGlassSurface<S: Shape>: View {
    var shape: S
    /// nil = 无色玻璃；有值 = 染色玻璃（选中 / 主操作）
    var tint: Color? = nil
    /// 大卡片用 clear（更通透，后面的背景透出来）；按钮 / 胶囊用 regular
    var clear: Bool = false
    var glow: Bool = false
    /// 1.23.297 按钮 / 胶囊 / 圆钮用 interactive（按压有真玻璃形变）；大卡片不用，省性能
    var interactive: Bool = false
    /// 顶栏那种贴边玻璃不要描边
    var rim: Bool = true

    var body: some View {
        base
            .overlay { if rim { shape.stroke(tint == nil ? MusicGlassTone.rim : MusicGlassTone.rimOn, lineWidth: 0.8) } }
            .shadow(color: glowColor, radius: glow ? MusicGlassTone.glowHotRadius : 0)
    }

    private var glowColor: Color {
        guard glow else { return Color.clear }
        return (tint ?? MusicGlassTone.pink).opacity(MusicGlassTone.glowHotOpacity)
    }

    /// 无 tint 时默认深紫+电光蓝染色（无色 clear 玻璃在亮背景上发白、文字对比差）；
    /// 有 tint 用 tint。玻璃只做 background，内容在玻璃之上不被折射。
    private var glassTint: Color {
        tint ?? MusicGlassTone.glassTint.opacity(clear ? 0.42 : 0.38)
    }

    @ViewBuilder private var base: some View {
        if #available(iOS 26.0, *) {
            if clear {
                Color.clear.glassEffect(Glass.clear.tint(glassTint).interactive(interactive), in: shape)
            } else {
                Color.clear.glassEffect(Glass.regular.tint(glassTint).interactive(interactive), in: shape)
            }
        } else {
            // 旧系统回退与真玻璃同 tint：material 压低 + 深紫电光蓝填充，不发白
            ZStack {
                shape.fill(.ultraThinMaterial).opacity(0.55)
                shape.fill(fallbackFill)
            }
        }
    }

    private var fallbackFill: Color {
        if let tint { return tint.opacity(0.42) }
        return MusicGlassTone.glassTint.opacity(clear ? 0.48 : 0.42)
    }
}

/// 1.23.297 全部 Liquid Glass 2.0：原轻玻璃（半透明白底模拟）改走真 glassEffect（clear 通透），
/// 行卡 / 相框 / 小格子同屏多张也统一真折射；选中态粉色 tint。旧系统由 MusicGlassSurface 退 Material。
struct MusicGlassLite<S: Shape>: View {
    var shape: S
    var on: Bool = false
    var body: some View {
        // 1.23.309 行卡/小格改 regular 深蓝紫 tint（clear 太透、亮背景下文字发虚）
        MusicGlassSurface(shape: shape, tint: on ? MusicGlassTone.pink.opacity(0.38) : nil, clear: false, glow: on)
    }
}

extension View {
    /// 玻璃卡片（圆角矩形，通透）
    func musicGlass(_ r: CGFloat = 20, tint: Color? = nil) -> some View {
        background { MusicGlassSurface(shape: RoundedRectangle(cornerRadius: r, style: .continuous), tint: tint, clear: true) }
    }

    /// 玻璃胶囊；on = 粉色染色 + 发光
    func musicGlassCapsule(_ on: Bool = false, tint: Color = MusicGlassTone.pink) -> some View {
        background {
            MusicGlassSurface(shape: Capsule(), tint: on ? tint.opacity(0.62) : nil, glow: on, interactive: true)
        }
    }

    /// 玻璃圆钮；on = 粉色染色 + 发光
    func musicGlassCircle(_ on: Bool = false, tint: Color = MusicGlassTone.pink) -> some View {
        background {
            MusicGlassSurface(shape: Circle(), tint: on ? tint.opacity(0.50) : nil, glow: on, interactive: true)
        }
    }

    /// 轻玻璃（圆角矩形）
    func musicGlassLite(_ r: CGFloat = 14, on: Bool = false) -> some View {
        background { MusicGlassLite(shape: RoundedRectangle(cornerRadius: r, style: .continuous), on: on) }
    }

    /// 封面玻璃边：细高光描边（不改尺寸 / 比例，不影响 zoom 来源）
    func musicCoverRim(_ r: CGFloat) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .stroke(MusicGlassTone.rim, lineWidth: 0.9)
                .allowsHitTesting(false)
        }
    }

    /// 圆形头像玻璃边
    func musicAvatarRim() -> some View {
        overlay {
            Circle().stroke(MusicGlassTone.rim, lineWidth: 1.2).allowsHitTesting(false)
        }
    }
}

/// 1.5pt 细进度线（播放页以外）
struct MusicHairline: View {
    var frac: Double
    var color: Color = MusicGlassTone.pink
    var track: Bool = true

    var body: some View {
        GeometryReader { g in
            let f: Double = min(max(frac, 0), 1)
            let w: CGFloat = max(3, g.size.width * CGFloat(f))
            ZStack(alignment: .leading) {
                if track { Capsule().fill(Color.white.opacity(0.12)) }
                Capsule().fill(color).frame(width: w)
            }
        }
        .frame(height: 1.5)
    }
}

/// 播放 / 随机这类成对胶囊的标签（主 = 粉色染色玻璃，次 = 无色玻璃）
struct MusicGlassPill: View {
    var title: String
    var icon: String
    var primary: Bool
    var tint: Color = MusicGlassTone.pink
    var height: CGFloat = 44

    var body: some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .contentShape(Capsule())
            .musicGlassCapsule(primary, tint: tint)
    }
}
