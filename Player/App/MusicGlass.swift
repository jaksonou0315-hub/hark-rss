import SwiftUI

// MARK: - 1.23.275 音乐「液态玻璃 2.0」公用外观（只给音乐通道用）
// - 卡片 / 胶囊 / 圆钮：iOS 26 用 Liquid Glass（glassEffect），更早系统退回 ultraThinMaterial + 细高光描边
// - 选中态 / 主操作：粉色染色玻璃 + 柔和粉色外发光
// - 密集列表行（几百上千行）用 MusicGlassLite：不做实时模糊，只有半透明白底 + 高光描边，滚动不掉帧
// - 进度细线 MusicHairline：1.5pt（播放页进度条 / 音量条不用它，保持原样）

enum MusicGlassTone {
    /// 音乐通道主粉（选中 / 主操作染色）
    static let pink: Color = Color(red: 1.0, green: 0.38, blue: 0.64)
    /// 高光描边：左上亮白 → 中段几乎透明 → 右下一点粉
    static var rim: LinearGradient { LinearGradient(
        colors: [Color.white.opacity(0.42), Color.white.opacity(0.07), Color(red: 1.0, green: 0.5, blue: 0.75).opacity(0.30)],
        startPoint: .topLeading, endPoint: .bottomTrailing) }
    /// 选中态描边更亮一点
    static var rimOn: LinearGradient { LinearGradient(
        colors: [Color.white.opacity(0.60), Color(red: 1.0, green: 0.55, blue: 0.78).opacity(0.35), Color(red: 1.0, green: 0.4, blue: 0.7).opacity(0.55)],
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
            .shadow(color: glowColor, radius: glow ? 12 : 0)
    }

    private var glowColor: Color {
        guard glow else { return Color.clear }
        return (tint ?? MusicGlassTone.pink).opacity(0.38)
    }

    /// 1.23.309 无 tint 时默认深蓝紫染色（旧版无色 clear 玻璃在亮背景上发白、
    /// 文字对比差）；有 tint 用 tint。玻璃只做 background，内容在玻璃之上不被折射。
    private var glassTint: Color {
        tint ?? Color(red: 0.10, green: 0.12, blue: 0.42).opacity(clear ? 0.38 : 0.32)
    }

    @ViewBuilder private var base: some View {
        if #available(iOS 26.0, *) {
            if clear {
                Color.clear.glassEffect(Glass.clear.tint(glassTint).interactive(interactive), in: shape)
            } else {
                Color.clear.glassEffect(Glass.regular.tint(glassTint).interactive(interactive), in: shape)
            }
        } else {
            ZStack {
                shape.fill(.ultraThinMaterial).opacity(0.72)
                shape.fill(fallbackFill)
            }
        }
    }

    private var fallbackFill: Color {
        if let tint { return tint.opacity(0.42) }
        return Color.white.opacity(0.05)
    }
}

/// 1.23.297 全部 Liquid Glass 2.0：原轻玻璃（半透明白底模拟）改走真 glassEffect（clear 通透），
/// 行卡 / 相框 / 小格子同屏多张也统一真折射；选中态粉色 tint。旧系统由 MusicGlassSurface 退 Material。
struct MusicGlassLite<S: Shape>: View {
    var shape: S
    var on: Bool = false
    var body: some View {
        // 1.23.309 行卡/小格改 regular 深蓝紫 tint（clear 太透、亮背景下文字发虚）
        MusicGlassSurface(shape: shape, tint: on ? MusicGlassTone.pink.opacity(0.45) : nil, clear: false, glow: on)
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
            MusicGlassSurface(shape: Capsule(), tint: on ? tint.opacity(0.78) : nil, glow: on, interactive: true)
        }
    }

    /// 玻璃圆钮；on = 粉色染色 + 发光
    func musicGlassCircle(_ on: Bool = false, tint: Color = MusicGlassTone.pink) -> some View {
        background {
            MusicGlassSurface(shape: Circle(), tint: on ? tint.opacity(0.62) : nil, glow: on, interactive: true)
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
