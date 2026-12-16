import SwiftUI

// MARK: - 1.23.278 电台主题「蓝湖 + 液态玻璃」
// - 调色：雾霾蓝 / 薰衣草紫 / 日落粉 / 冰川白 / 深海蓝
// - 背景：首页和推入页 = 静态晨雾蓝湖（模糊已烘进图里，运行时不做实时模糊，也不动画）
//         播放页 = 四张壁纸 A 蓝海 / B 紫极光 / C 粉日落 / D 绿森林，按台的颜色选；
//         只有播放页壁纸是动的（用户 2026-12-17 特许）：很慢的漂移 + 流光，换台交叉淡入；「减弱动态效果」时完全静止
// - 玻璃：磨砂卡片（iOS 26 glassEffect / 旧系统 ultraThinMaterial + 白色高光描边）、玻璃圆钮、渐变胶囊按钮（天蓝 → 薰衣草）
// 图片都是资源目录里的 JPEG，Image(name) 交给系统解码缓存，body 里不取色、不解码

enum RadioPalette {
    /// 蓝湖页面上卡片的染色：一点深海蓝，白字在浅色天空上也看得清
    static let cardTint: Color = Color(red: 0.11, green: 0.22, blue: 0.37).opacity(0.20)
    /// 雾霾蓝
    static let haze: Color = Color(red: 0.56, green: 0.66, blue: 0.79)
    /// 薰衣草紫
    static let lavender: Color = Color(red: 0.72, green: 0.61, blue: 0.94)
    /// 日落粉
    static let sunset: Color = Color(red: 0.96, green: 0.60, blue: 0.55)
    /// 冰川白
    static let glacier: Color = Color(red: 0.93, green: 0.95, blue: 0.97)
    /// 深海蓝
    static let deepSea: Color = Color(red: 0.11, green: 0.22, blue: 0.37)
    /// 天蓝（渐变按钮起点）
    static let sky: Color = Color(red: 0.42, green: 0.80, blue: 0.98)
    /// 失败提示（日落粉偏红）
    static let warn: Color = Color(red: 1.0, green: 0.52, blue: 0.52)
    /// 「可以播放」
    static let ok: Color = Color(red: 0.50, green: 0.90, blue: 0.62)

    /// 导入电台的颜色选项（存进台的 color，#RRGGBB）：雾霾蓝 / 薰衣草紫 / 日落粉 / 冰川白 / 深海蓝 / 森林绿
    static let pickerHex: [String] = ["#8FA9C9", "#B79CF0", "#F59A8C", "#EEF2F7", "#1F3E63", "#7FCFA6"]

    static var buttonGradient: LinearGradient {
        LinearGradient(colors: [sky, lavender], startPoint: .leading, endPoint: .trailing)
    }

    /// 玻璃高光描边：左上亮白 → 中段几乎透明 → 右下一点薰衣草
    static var rim: LinearGradient {
        LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.10), lavender.opacity(0.30)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - 壁纸

enum RadioWallpaper: String, CaseIterable, Hashable {
    case sea, aurora, sunset, forest

    var asset: String {
        switch self {
        case .sea: return "RadioBgSea"
        case .aurora: return "RadioBgAurora"
        case .sunset: return "RadioBgSunset"
        case .forest: return "RadioBgForest"
        }
    }

    /// 壁纸的主色（光晕 / 涟漪用）
    var glow: Color {
        switch self {
        case .sea: return RadioPalette.haze
        case .aurora: return RadioPalette.lavender
        case .sunset: return RadioPalette.sunset
        case .forest: return Color(red: 0.55, green: 0.82, blue: 0.62)
        }
    }

    /// 没有台时的默认壁纸 = 紫极光
    static let fallback: RadioWallpaper = .aurora

    /// 按台的颜色选壁纸：蓝 → 蓝海，紫 → 极光，红橙黄粉 → 日落，绿 → 森林；很淡的白 → 极光，很暗的深蓝 / 灰 → 蓝海
    static func of(_ s: RadioStation?) -> RadioWallpaper {
        guard let s else { return fallback }
        if let c = s.color, let v = RadioArt.rgb(c) { return of(r: v.0, g: v.1, b: v.2) }
        return of(hue: RadioLogo.hue(s.name), sat: 0.55, bright: 0.72)
    }

    static func of(r: Double, g: Double, b: Double) -> RadioWallpaper {
        let mx: Double = max(r, max(g, b))
        let mn: Double = min(r, min(g, b))
        let d: Double = mx - mn
        let sat: Double = mx > 0 ? d / mx : 0
        var h: Double = 0
        if d > 0.0001 {
            if mx == r {
                h = (g - b) / d
            } else if mx == g {
                h = (b - r) / d + 2
            } else {
                h = (r - g) / d + 4
            }
            h = h / 6
            if h < 0 { h += 1 }
        }
        return of(hue: h, sat: sat, bright: mx)
    }

    static func of(hue: Double, sat: Double, bright: Double) -> RadioWallpaper {
        if sat < 0.18 { return bright > 0.7 ? .aurora : .sea }
        if hue < 0.17 || hue >= 0.90 { return .sunset }
        if hue < 0.47 { return .forest }
        if hue < 0.69 { return .sea }
        return .aurora
    }
}

/// 资源图按比例铺满（scaledToFill + clipped，不变形）
struct RadioFillImage: View {
    var name: String
    var body: some View {
        GeometryReader { g in
            Image(name)
                .resizable()
                .scaledToFill()
                .frame(width: g.size.width, height: g.size.height)
                .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 首页 / 推入页的静态蓝湖背景（模糊已烘进图里；上面一层淡雾霾蓝、下面沉到深海蓝，白字看得清）
struct RadioLakeBackground: View {
    var body: some View {
        ZStack {
            RadioPalette.deepSea
            RadioFillImage(name: "RadioBgLake")
            LinearGradient(colors: [RadioPalette.deepSea.opacity(0.28), RadioPalette.haze.opacity(0.10),
                                    RadioPalette.deepSea.opacity(0.30), RadioPalette.deepSea.opacity(0.62)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - 播放页动态壁纸（唯一会动的背景）

struct RadioLiveWallpaper: View {
    let wallpaper: RadioWallpaper
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.black
            ZStack {
                ForEach([wallpaper], id: \.self) { w in
                    RadioDriftLayer(wallpaper: w, still: reduceMotion)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: reduceMotion ? 0.35 : 1.1), value: wallpaper)
            RadioWallpaperShade()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 一张壁纸 + 慢漂移 + 流光（still = 静止）
struct RadioDriftLayer: View {
    let wallpaper: RadioWallpaper
    let still: Bool

    var body: some View {
        if still {
            layer(0)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: false)) { ctx in
                layer(ctx.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func layer(_ t: Double) -> some View {
        let drift: RadioDrift = RadioDrift(t: t, still: still)
        return GeometryReader { g in
            ZStack {
                Image(wallpaper.asset)
                    .resizable()
                    .scaledToFill()
                    .frame(width: g.size.width, height: g.size.height)
                    .scaleEffect(drift.scale)
                    .offset(x: drift.dx, y: drift.dy)
                if !still {
                    RadioLightSweep(phase: drift.sweep, size: g.size)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
    }
}

/// 漂移参数：约 36 秒一圈，振幅很小
struct RadioDrift {
    let scale: CGFloat
    let dx: CGFloat
    let dy: CGFloat
    /// 流光位置 0…1（约 14 秒扫一次，中间留空）
    let sweep: CGFloat

    init(t: Double, still: Bool) {
        if still {
            scale = 1.06; dx = 0; dy = 0; sweep = -1
            return
        }
        let k: Double = 2 * Double.pi
        let a: Double = sin(k * t / 36.0)
        let b: Double = sin(k * t / 40.0 + 1.3)
        let c: Double = cos(k * t / 33.0)
        scale = CGFloat(1.08 + 0.025 * a)
        dx = CGFloat(10.0 * b)
        dy = CGFloat(8.0 * c)
        let p: Double = (t / 14.0).truncatingRemainder(dividingBy: 1.0)
        sweep = CGFloat(p * 1.6 - 0.3)
    }
}

/// 斜向一条柔光慢慢扫过壁纸
struct RadioLightSweep: View {
    let phase: CGFloat
    let size: CGSize

    var body: some View {
        let w: CGFloat = max(size.width, 1) * 0.9
        let x: CGFloat = (phase - 0.5) * (size.width + w)
        let band: LinearGradient = LinearGradient(
            colors: [Color.white.opacity(0), Color.white.opacity(0.10), Color.white.opacity(0)],
            startPoint: .leading, endPoint: .trailing)
        return Rectangle()
            .fill(band)
            .frame(width: w, height: size.height * 1.6)
            .rotationEffect(.degrees(18))
            .offset(x: x)
            .blendMode(.plusLighter)
            .allowsHitTesting(false)
    }
}

/// 壁纸上的柔和暗渐变（上浅下深，控件和字有层次）
struct RadioWallpaperShade: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.black.opacity(0.30), Color.black.opacity(0.06), Color.black.opacity(0.22), Color.black.opacity(0.62)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.clear, Color.black.opacity(0.28)], center: .center, startRadius: 160, endRadius: 620)
        }
        .allowsHitTesting(false)
    }
}

/// 播放键后面的声波涟漪（只在播放时动；暂停 / 减弱动态效果时不画）
struct RadioRipple: View {
    let color: Color
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if on && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { ctx in
                Canvas { g, size in
                    RadioRipple.draw(g, size: size, t: ctx.date.timeIntervalSinceReferenceDate, color: color)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    static func draw(_ g: GraphicsContext, size: CGSize, t: Double, color: Color) {
        let center: CGPoint = CGPoint(x: size.width / 2, y: size.height / 2)
        let minR: CGFloat = min(size.width, size.height) * 0.30
        let maxR: CGFloat = min(size.width, size.height) * 0.50
        let period: Double = 2.6
        for i in 0..<3 {
            let p: Double = ((t / period) + Double(i) / 3.0).truncatingRemainder(dividingBy: 1.0)
            let r: CGFloat = minR + (maxR - minR) * CGFloat(p)
            let alpha: Double = (1 - p) * 0.45
            let rect: CGRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            g.stroke(Path(ellipseIn: rect), with: .color(color.opacity(alpha)), lineWidth: 1.4)
        }
    }
}

/// 没有台标时的播放页大封面：用这个台的壁纸做封面 + 首字母
struct RadioWallpaperCover: View {
    let wallpaper: RadioWallpaper
    let name: String
    let size: CGFloat

    var body: some View {
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
        return ZStack {
            Image(wallpaper.asset)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipped()
            Text(RadioArt.initial(name))
                .font(.system(size: size * 0.36, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.92))
                .shadow(color: Color.black.opacity(0.25), radius: size * 0.03, y: size * 0.01)
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.stroke(RadioPalette.rim, lineWidth: 1.2) }
    }
}

// MARK: - 玻璃

/// 磨砂玻璃底
struct RadioGlassSurface<S: Shape>: View {
    var shape: S
    /// 染色（带透明度传进来，原样用）
    var tint: Color? = nil
    /// 叠在卡片里的轻玻璃（不做实时模糊）
    var lite: Bool = false

    var body: some View {
        base
            .overlay { shape.stroke(RadioPalette.rim, lineWidth: 0.9) }
    }

    @ViewBuilder private var base: some View {
        if lite {
            ZStack {
                shape.fill(Color.white.opacity(0.10))
                if let tint { shape.fill(tint) }
            }
        } else {
            glass
        }
    }

    @ViewBuilder private var glass: some View {
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(Glass.clear.tint(tint ?? RadioPalette.glacier.opacity(0.10)), in: shape)
        } else {
            ZStack {
                shape.fill(.ultraThinMaterial).opacity(0.78)
                shape.fill(tint ?? RadioPalette.glacier.opacity(0.10))
            }
        }
    }
}

extension View {
    /// 磨砂玻璃卡片
    func radioGlass(_ r: CGFloat = 24, tint: Color? = nil) -> some View {
        background { RadioGlassSurface(shape: RoundedRectangle(cornerRadius: r, style: .continuous), tint: tint) }
    }

    /// 轻玻璃（卡片里的格子、长列表）
    func radioGlassLite(_ r: CGFloat = 18, tint: Color? = nil) -> some View {
        background { RadioGlassSurface(shape: RoundedRectangle(cornerRadius: r, style: .continuous), tint: tint, lite: true) }
    }

    /// 玻璃胶囊
    func radioGlassCapsule(tint: Color? = nil) -> some View {
        background { RadioGlassSurface(shape: Capsule(), tint: tint) }
    }

    /// 透明玻璃圆钮
    func radioGlassCircle(tint: Color? = nil) -> some View {
        background { RadioGlassSurface(shape: Circle(), tint: tint) }
    }
}

/// 渐变胶囊主按钮（天蓝 → 薰衣草）
struct RadioGradientButton: View {
    let title: String
    var busy: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if busy {
                    HStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text("正在连接…")
                    }
                } else {
                    Text(title)
                }
            }
            .font(.headline)
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background { label }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private var label: some View {
        Capsule()
            .fill(RadioPalette.buttonGradient)
            .overlay { Capsule().stroke(Color.white.opacity(0.45), lineWidth: 0.9) }
            .shadow(color: RadioPalette.lavender.opacity(0.45), radius: 16, y: 4)
    }
}

/// 玻璃气泡（导入页顶部的大圆：＋ / ！ / 已存在）
struct RadioGlassBubble<Icon: View>: View {
    var size: CGFloat = 150
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color.white.opacity(0.30), RadioPalette.haze.opacity(0.18), RadioPalette.lavender.opacity(0.22)],
                                     center: UnitPoint(x: 0.35, y: 0.3), startRadius: 4, endRadius: size * 0.6))
            Circle().stroke(RadioPalette.rim, lineWidth: 1.4)
            Ellipse()
                .fill(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.52, height: size * 0.26)
                .offset(x: -size * 0.08, y: -size * 0.27)
            icon()
        }
        .frame(width: size, height: size)
        .shadow(color: RadioPalette.deepSea.opacity(0.25), radius: 18, y: 8)
        .accessibilityHidden(true)
    }
}
