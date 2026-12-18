import SwiftUI

// MARK: - 1.23.278 电台主题「蓝湖 + 液态玻璃」
// - 调色：雾霾蓝 / 薰衣草紫 / 日落粉 / 冰川白 / 深海蓝
// - 背景：首页和推入页 = 静态晨雾蓝湖（模糊已烘进图里，运行时不做实时模糊，也不动画）
//         播放页 = 四张壁纸 A 蓝海 / B 紫极光 / C 粉日落 / D 绿森林，按台的颜色选；
//         只有播放页壁纸是动的（用户 2026-12-17 特许）：很慢的漂移 + 流光，换台交叉淡入；「减弱动态效果」时完全静止
// - 玻璃：磨砂卡片（iOS 26 glassEffect / 旧系统 ultraThinMaterial + 白色高光描边）、玻璃圆钮、渐变胶囊按钮（天蓝 → 薰衣草）
// 图片都是资源目录里的 JPEG，Image(name) 交给系统解码缓存，body 里不取色、不解码
// 1.23.374 恢复 372 收音机设计（主页/添加暖棕琥珀、播放奶油），结果页（失败/重复）保持原蓝湖+373 透明清玻璃；更多电台照新图（蓝湖+玻璃行卡，列表/网格可切）。
// 1.23.281「梦幻蓝紫玻璃」：首页 / 推入页背景换黄昏蓝紫湖（RadioBgDusk，长春花蓝 → 薰衣草天、粉橙日落倒影、湖面往下沉到蓝紫深海蓝），
//   四张播放页壁纸换成同一调子的新图（动效不变）；玻璃统一蓝紫冷调磨砂 + 白色细亮边 + 顶部高光；
//   台标改「圆角玻璃块 + 梦幻风景小图」（RadioScene1…8 按台名哈希选，有真台标用真台标）；NOW PLAYING 封面改圆形玻璃泡、三个按钮改玻璃水泡

enum RadioPalette {
    /// 玻璃卡片的染色：1.23.281 改成蓝紫冷调（长春花蓝），通透薄玻璃，白字靠柔和阴影
    static let cardTint: Color = Color(red: 0.52, green: 0.56, blue: 0.95).opacity(0.16)
    /// 长春花蓝（天顶）
    static let periwinkle: Color = Color(red: 0.48, green: 0.55, blue: 0.93)
    /// 夜蓝紫（背景底色 / 压暗用，代替纯黑，不发灰）
    static let night: Color = Color(red: 0.12, green: 0.13, blue: 0.36)
    /// 冰川白 / 雾霾蓝玻璃按钮的染色（代替原来的粉色强调）
    static let iceTint: Color = Color(red: 0.78, green: 0.86, blue: 1.0).opacity(0.22)
    /// 字的柔和阴影色
    static let inkShadow: Color = Color(red: 0.10, green: 0.10, blue: 0.32).opacity(0.45)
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
        LinearGradient(colors: [Color.white.opacity(0.78), Color.white.opacity(0.22), lavender.opacity(0.40)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 1.23.281 玻璃顶部高光（上沿一层白光，往下淡掉）
    static var sheen: LinearGradient {
        LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.04), Color.white.opacity(0)],
                       startPoint: .top, endPoint: .center)
    }
}

// MARK: - 壁纸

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

/// 首页 / 推入页的静态背景（名字沿用）：1.23.281 换黄昏蓝紫湖 RadioBgDusk（长春花蓝 → 薰衣草天、粉紫云、粉橙日落倒影，湖面往下成蓝紫深海蓝）；
/// 不动画。上沿 / 下沿用夜蓝紫轻压（不用黑，不发灰）。1.23.327 回退原样（用户：电台只改下半部分）
struct RadioLakeBackground: View {
    var body: some View {
        ZStack {
            RadioPalette.night
            RadioFillImage(name: "RadioBgDusk")
            LinearGradient(colors: [RadioPalette.night.opacity(0.18), Color.clear,
                                    RadioPalette.night.opacity(0.06), RadioPalette.night.opacity(0.46)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - 1.23.374 收音机暖棕 / 奶油（恢复 372 设计）

enum RadioVintage {
    /// 奶油页深棕字
    static let ink: Color = Color(red: 0.23, green: 0.13, blue: 0.07)
    static let inkSub: Color = Color(red: 0.23, green: 0.13, blue: 0.07).opacity(0.74)
    /// 暖棕页奶油字 / 选中胶囊底
    static let cream: Color = Color(red: 0.99, green: 0.95, blue: 0.87)
    static let amber: Color = Color(red: 0.96, green: 0.62, blue: 0.22)
    static let amberLight: Color = Color(red: 1.0, green: 0.79, blue: 0.43)
    static let brown: Color = Color(red: 0.36, green: 0.20, blue: 0.10)
    /// 暖棕页玻璃染色
    static let glassTint: Color = Color(red: 0.62, green: 0.36, blue: 0.16).opacity(0.30)
    /// 奶油页玻璃染色
    static let creamGlassTint: Color = Color.white.opacity(0.38)

    static var amberGradient: LinearGradient {
        LinearGradient(colors: [amberLight, amber], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// 1.23.393 电台背景分早 / 中 / 晚（照定版图暖棕收音机，色调随时间变）：
/// 早上 = 晨光暖棕偏亮带一点玫瑰；中午 = 明亮金棕；晚上 = 定版图深棕琥珀辉光
enum RadioDaypart {
    case morning, noon, evening

    static var current: RadioDaypart {
        let h: Int = Calendar.current.component(.hour, from: Date())
        if h >= 5 && h < 11 { return .morning }
        if h >= 11 && h < 17 { return .noon }
        return .evening
    }

    /// 背景三段渐变（上 / 中 / 下）
    var stops: [Color] {
        switch self {
        case .morning:
            return [Color(red: 0.38, green: 0.22, blue: 0.13),
                    Color(red: 0.52, green: 0.31, blue: 0.17),
                    Color(red: 0.28, green: 0.16, blue: 0.10)]
        case .noon:
            return [Color(red: 0.46, green: 0.29, blue: 0.14),
                    Color(red: 0.60, green: 0.39, blue: 0.18),
                    Color(red: 0.34, green: 0.20, blue: 0.11)]
        case .evening:
            return [Color(red: 0.20, green: 0.11, blue: 0.05),
                    Color(red: 0.35, green: 0.19, blue: 0.09),
                    Color(red: 0.15, green: 0.08, blue: 0.05)]
        }
    }

    /// 1.23.394 播放页奶油底三段渐变（上 / 中 / 下）：早上晨光奶油偏玫瑰、中午明亮金奶油、晚上定版图蜜桃奶油渐深
    var playerStops: [Color] {
        switch self {
        case .morning:
            return [Color(red: 0.99, green: 0.95, blue: 0.90),
                    Color(red: 0.98, green: 0.89, blue: 0.82),
                    Color(red: 0.94, green: 0.80, blue: 0.68)]
        case .noon:
            return [Color(red: 1.0, green: 0.97, blue: 0.90),
                    Color(red: 0.98, green: 0.91, blue: 0.76),
                    Color(red: 0.95, green: 0.82, blue: 0.60)]
        case .evening:
            return [Color(red: 0.98, green: 0.93, blue: 0.86),
                    Color(red: 0.96, green: 0.85, blue: 0.72),
                    Color(red: 0.90, green: 0.72, blue: 0.54)]
        }
    }

    /// 播放页下半暖棕收音机氛围强度（照定版图下半渐入暖棕）
    var playerWarmth: Double {
        switch self {
        case .morning: return 0.30
        case .noon: return 0.34
        case .evening: return 0.46
        }
    }

    /// 右上琥珀辉光强度
    var glow: Double {
        switch self {
        case .morning: return 0.34
        case .noon: return 0.30
        case .evening: return 0.42
        }
    }

    /// 左下柔光色（早上偏玫瑰晨光，中午偏金，晚上琥珀）
    var softGlow: Color {
        switch self {
        case .morning: return Color(red: 1.0, green: 0.62, blue: 0.48).opacity(0.22)
        case .noon: return Color(red: 1.0, green: 0.82, blue: 0.45).opacity(0.22)
        case .evening: return RadioVintage.amberLight.opacity(0.20)
        }
    }
}

/// 主页 / 添加电台页 / 电台收藏页 / 查看全部页：暖棕 + 琥珀辉光静态背景（扬声器同心弧，不动画），
/// 1.23.393 按早 / 中 / 晚换色调（RadioDaypart）
struct RadioVintageBackground: View {
    var body: some View {
        let part: RadioDaypart = RadioDaypart.current
        return GeometryReader { g in
            let w: CGFloat = g.size.width
            let h: CGFloat = g.size.height
            ZStack {
                LinearGradient(colors: part.stops, startPoint: .top, endPoint: .bottom)
                Ellipse()
                    .fill(RadialGradient(colors: [RadioVintage.amber.opacity(part.glow), Color.clear],
                                         center: .center, startRadius: 0, endRadius: w * 0.62))
                    .frame(width: w * 1.25, height: w * 1.25)
                    .position(x: w * 0.88, y: h * 0.06)
                    .blendMode(.screen)
                Ellipse()
                    .fill(RadialGradient(colors: [part.softGlow, Color.clear],
                                         center: .center, startRadius: 0, endRadius: w * 0.5))
                    .frame(width: w, height: w)
                    .position(x: w * 0.05, y: h * 0.92)
                    .blendMode(.screen)
                speakerArcs(cx: w * 1.02, cy: h * 0.02, maxR: w * 0.78)
                speakerArcs(cx: -w * 0.10, cy: h * 1.02, maxR: w * 0.62)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 扬声器同心弧：静态描边圆，越外越淡
    private func speakerArcs(cx: CGFloat, cy: CGFloat, maxR: CGFloat) -> some View {
        ZStack {
            ForEach(0..<7, id: \.self) { i in
                let r: CGFloat = maxR * CGFloat(i + 1) / 7
                Circle()
                    .stroke(RadioVintage.amberLight.opacity(0.16 - Double(i) * 0.018), lineWidth: 1.2)
                    .frame(width: r * 2, height: r * 2)
                    .position(x: cx, y: cy)
            }
        }
        .allowsHitTesting(false)
    }
}

/// 播放页：奶油暖光静态底（深棕字），1.23.394 分早 / 中 / 晚（RadioDaypart，与主页一致）；
/// 下半渐入暖棕收音机氛围（照定版图），不加问候语
struct RadioCreamBackground: View {
    var body: some View {
        let part: RadioDaypart = RadioDaypart.current
        return GeometryReader { g in
            let w: CGFloat = g.size.width
            let h: CGFloat = g.size.height
            ZStack {
                LinearGradient(colors: part.playerStops, startPoint: .top, endPoint: .bottom)
                LinearGradient(colors: [Color.clear, RadioVintage.brown.opacity(part.playerWarmth * 0.55),
                                        RadioVintage.brown.opacity(part.playerWarmth)],
                               startPoint: UnitPoint(x: 0.5, y: 0.52), endPoint: .bottom)
                Ellipse()
                    .fill(RadialGradient(colors: [RadioVintage.amberLight.opacity(part.glow), Color.clear],
                                         center: .center, startRadius: 0, endRadius: w * 0.6))
                    .frame(width: w * 1.2, height: w * 1.2)
                    .position(x: w * 0.85, y: h * 0.04)
                Ellipse()
                    .fill(RadialGradient(colors: [part.softGlow, Color.clear],
                                         center: .center, startRadius: 0, endRadius: w * 0.5))
                    .frame(width: w, height: w)
                    .position(x: w * 0.02, y: h * 0.96)
                ForEach(0..<6, id: \.self) { i in
                    let r: CGFloat = w * 0.72 * CGFloat(i + 1) / 6
                    Circle()
                        .stroke(RadioVintage.brown.opacity(0.07), lineWidth: 1.1)
                        .frame(width: r * 2, height: r * 2)
                        .position(x: w * 1.04, y: -h * 0.02)
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 频率：从台名读 FM 数（读不出 nil，刻度针停 98 不冒充）
enum RadioFreq {
    static func value(_ name: String) -> Double? {
        var token: String = ""
        var found: Double? = nil
        func flush() {
            let t: String = token.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            token = ""
            guard found == nil, !t.isEmpty, let v = Double(t), v >= 70, v <= 110 else { return }
            found = v
        }
        for c in name {
            if c.isNumber || c == "." {
                token.append(c)
            } else {
                flush()
            }
        }
        flush()
        return found
    }

    static func text(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }

    static func label(_ s: RadioStation) -> String? {
        value(s.name).map { "FM " + text($0) }
    }
}

/// FM 刻度盘：87.5–108 刻度 + 琥珀针（静态；onCream = 奶油页深棕刻度，showBubble = 针上频率气泡）
struct RadioDialScale: View {
    let freq: Double?
    var onCream: Bool = false
    var showBubble: Bool = false
    /// 447 播放页一屏缩放（主页小刻度默认 1 不变）
    var scale: CGFloat = 1

    private var value: Double { min(max(freq ?? 98, 87.5), 108) }
    private var tick: Color { onCream ? RadioVintage.ink.opacity(0.45) : RadioVintage.cream.opacity(0.55) }
    private var labelInk: Color { onCream ? RadioVintage.inkSub : RadioVintage.cream.opacity(0.75) }

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width
            ZStack(alignment: .topLeading) {
                ticks(w)
                needle(w)
            }
        }
        .frame(height: (showBubble ? 62 : 44) * scale)
        .accessibilityHidden(true)
    }

    private func x(_ f: Double, _ w: CGFloat) -> CGFloat {
        CGFloat((f - 87.5) / 20.5) * w
    }

    private func ticks(_ w: CGFloat) -> some View {
        let top: CGFloat = (showBubble ? 26 : 8) * scale
        return ZStack(alignment: .topLeading) {
            ForEach(88...108, id: \.self) { f in
                let major: Bool = f % 4 == 0
                Rectangle()
                    .fill(tick)
                    .frame(width: major ? 1.6 : 1, height: (major ? 13 : 7) * scale)
                    .offset(x: x(Double(f), w) - 0.5, y: top)
            }
            // 1.23.394 播放页照定版图刻度字 87.5 / 92.0 / 96.5 / 101.0 / 104.5 / 108.0；主页小刻度不变
            let labels: [Double] = showBubble ? [87.5, 92.0, 96.5, 101.0, 104.5, 108.0] : [88, 92, 96, 100, 104, 108]
            ForEach(labels, id: \.self) { f in
                Text(showBubble ? String(format: "%.1f", f) : String(Int(f)))
                    .font(.system(size: 10 * scale, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(labelInk)
                    .frame(width: 34 * scale)
                    .offset(x: min(max(x(f, w) - 17 * scale, -4 * scale), w - 30 * scale), y: top + 16 * scale)
            }
        }
    }

    private func needle(_ w: CGFloat) -> some View {
        let nx: CGFloat = x(value, w)
        let top: CGFloat = (showBubble ? 24 : 4) * scale
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(showBubble ? RadioVintage.ink : RadioVintage.amber)
                .frame(width: 2.4, height: (showBubble ? 34 : 20) * scale)
                .shadow(color: RadioVintage.amber.opacity(0.8), radius: 4)
                .offset(x: nx - 1.2, y: top)
            if showBubble {
                Text(RadioFreq.text(value))
                    .font(.system(size: 11 * scale, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(RadioVintage.ink)
                    .padding(.horizontal, 10 * scale)
                    .frame(height: 22 * scale)
                    .background {
                        Capsule().fill(Color.white.opacity(0.85))
                        RadioGlassSurface(shape: Capsule(), tint: RadioVintage.creamGlassTint, interactive: true)
                    }
                    .offset(x: min(max(nx - 22 * scale, 0), max(w - 48 * scale, 0)), y: 0)
            }
        }
    }
}

// MARK: - 玻璃

/// 1.23.373 透明清玻璃底（原设计不变，只加前面音乐页同款玻璃特效：
/// 真 Glass.clear 在内容之下 + 斜向反光带 + 高光渐变边 + 内圈细边，不盖字不折射内容）
struct RadioGlassSurface<S: Shape>: View {
    var shape: S
    /// 染色（带透明度传进来，原样用）
    var tint: Color? = nil
    /// 叠在卡片里的轻玻璃（长列表静态面保滚动帧率，反光/高光边同款）
    var lite: Bool = false
    /// 胶囊 / 圆钮按压真玻璃形变（同音乐页 interactive）
    var interactive: Bool = false

    var body: some View {
        base
            .overlay { shape.fill(RadioPalette.sheen).allowsHitTesting(false) }
            .overlay { reflection }
            .overlay { shape.stroke(RadioPalette.rim, lineWidth: 1.0).allowsHitTesting(false) }
            .overlay { shape.stroke(Color.white.opacity(0.18), lineWidth: 0.5).padding(1).allowsHitTesting(false) }
    }

    /// 斜向反光带：左上白光斜扫、screen 混合，裁进玻璃形状（同专辑玻璃盖反光）
    private var reflection: some View {
        LinearGradient(stops: [.init(color: Color.clear, location: 0.18),
                               .init(color: Color.white.opacity(0.16), location: 0.38),
                               .init(color: Color.white.opacity(0.04), location: 0.52),
                               .init(color: Color.clear, location: 0.72)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .clipShape(shape)
            .blendMode(.screen)
            .allowsHitTesting(false)
    }

    /// 1.23.281 默认染色 = 蓝紫冷调
    private var tintColor: Color { tint ?? RadioPalette.cardTint }

    @ViewBuilder private var base: some View {
        if lite {
            ZStack {
                shape.fill(Color(red: 0.80, green: 0.82, blue: 1.0).opacity(0.12))
                shape.fill(tintColor)
            }
        } else {
            glass
        }
    }

    @ViewBuilder private var glass: some View {
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(Glass.clear.tint(tintColor).interactive(interactive), in: shape)
        } else {
            ZStack {
                shape.fill(.ultraThinMaterial).opacity(0.55)
                shape.fill(tintColor)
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

    /// 玻璃胶囊（按压形变）
    func radioGlassCapsule(tint: Color? = nil) -> some View {
        background { RadioGlassSurface(shape: Capsule(), tint: tint, interactive: true) }
    }

    /// 透明玻璃圆钮（按压形变）
    func radioGlassCircle(tint: Color? = nil) -> some View {
        background { RadioGlassSurface(shape: Circle(), tint: tint, interactive: true) }
    }
}

/// 渐变胶囊主按钮（天蓝 → 薰衣草）
struct RadioGradientButton: View {
    let title: String
    var busy: Bool = false
    /// 1.23.374 琥珀渐变深字（只添加表单保存键；结果页不用）
    var amber: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if busy {
                    HStack(spacing: 10) {
                        ProgressView().tint(amber ? RadioVintage.ink : Color.white)
                        Text("正在连接…")
                    }
                } else {
                    Text(title)
                }
            }
            .font(.headline)
            .foregroundStyle(amber ? RadioVintage.ink : Color.white)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background { label }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private var label: some View {
        Capsule()
            .fill(amber ? RadioVintage.amberGradient : RadioPalette.buttonGradient)
            .overlay { Capsule().stroke(Color.white.opacity(0.45), lineWidth: 0.9) }
            .shadow(color: (amber ? RadioVintage.amber : RadioPalette.lavender).opacity(0.45), radius: 16, y: 4)
    }
}

/// 玻璃气泡（导入页顶部的大圆：＋ / ！ / 已存在）
struct RadioGlassBubble<Icon: View>: View {
    var size: CGFloat = 150
    /// 1.23.374 添加表单暖棕气泡；结果页 false = 原样子 + 透明清玻璃
    var warm: Bool = false
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        ZStack {
            // 1.23.373 气泡底走真透明清玻璃（在图标之下），径向高光保留
            RadioGlassSurface(shape: Circle(), tint: warm ? RadioVintage.glassTint : RadioPalette.lavender.opacity(0.16))
            Circle()
                .fill(RadialGradient(colors: warm
                                     ? [Color.white.opacity(0.30), RadioVintage.amberLight.opacity(0.22), RadioVintage.amber.opacity(0.24)]
                                     : [Color.white.opacity(0.30), RadioPalette.haze.opacity(0.18), RadioPalette.lavender.opacity(0.22)],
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

// MARK: - 1.23.279 台标柔和渐变（只用五个主题色：雾霾蓝 / 薰衣草紫 / 日落粉 / 冰川白 / 深海蓝）
// 按台原来的颜色（没有就按台名哈希的色相）固定映射到一种；浅色台标上的字：中间色调用白字 + 柔和阴影，冰川白用深海蓝字

enum RadioPastel: Int, CaseIterable, Sendable {
    case haze, lavender, sunset, glacier, deepSea

    /// 台 → 渐变
    static func of(_ s: RadioStation) -> RadioPastel {
        of(hex: s.color, name: s.name)
    }

    static func of(hex: String?, name: String) -> RadioPastel {
        if let hex, let v = RadioArt.rgb(hex) {
            return of(r: v.0, g: v.1, b: v.2)
        }
        return of(hue: RadioLogo.hue(name), sat: 0.55, bright: 0.72)
    }

    static func of(r: Double, g: Double, b: Double) -> RadioPastel {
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

    /// 红 / 粉 → 日落粉；黄 → 冰川白；绿 / 青 → 雾霾蓝；蓝 → 深海蓝；紫 → 薰衣草紫；很淡 → 冰川白；很暗的灰 → 深海蓝
    static func of(hue: Double, sat: Double, bright: Double) -> RadioPastel {
        if sat < 0.18 { return bright > 0.7 ? .glacier : .deepSea }
        if hue < 0.08 || hue >= 0.86 { return .sunset }
        if hue < 0.22 { return .glacier }
        if hue < 0.47 { return .haze }
        if hue < 0.66 { return .deepSea }
        return .lavender
    }

    /// 三段渐变（左上 → 右下），0…1 RGB
    var stops: [(Double, Double, Double)] {
        switch self {
        case .haze: return [(0.78, 0.86, 0.95), (0.62, 0.72, 0.86), (0.76, 0.70, 0.93)]
        case .lavender: return [(0.86, 0.80, 0.98), (0.72, 0.62, 0.94), (0.95, 0.74, 0.80)]
        case .sunset: return [(0.99, 0.80, 0.72), (0.95, 0.62, 0.58), (0.79, 0.66, 0.93)]
        case .glacier: return [(0.97, 0.98, 1.00), (0.90, 0.93, 0.97), (0.91, 0.87, 0.98)]
        case .deepSea: return [(0.67, 0.76, 0.88), (0.47, 0.58, 0.74), (0.36, 0.46, 0.63)]
        }
    }

    /// 冰川白太浅：字用深海蓝
    var lightTile: Bool { self == .glacier }

    var colors: [Color] {
        stops.map { (v: (Double, Double, Double)) -> Color in Color(red: v.0, green: v.1, blue: v.2) }
    }

    /// 中间色（光晕 / 选中描边用）
    var mid: Color { colors[1] }
}

/// 1.23.279 迷你条 / 锁屏用的台标图：封面字符串「radioart:<渐变序号>:<首字>」，ArtworkManager / MusicCoverCache 认这个前缀，
/// 后台用 UIGraphicsImageRenderer 画一张柔和渐变 + 首字的方图（和 RadioLogo 同一套颜色），不读文件
enum RadioArtImage {
    static let prefix: String = "radioart:"

    static func key(_ s: RadioStation) -> String {
        let p: RadioPastel = RadioPastel.of(s)
        return prefix + String(p.rawValue) + ":" + RadioArt.initial(s.name)
    }

    static func isKey(_ c: String) -> Bool { c.hasPrefix(prefix) }

    /// 任何线程可调
    static func render(_ key: String, pixel: Int) -> UIImage? {
        guard isKey(key) else { return nil }
        let body: String = String(key.dropFirst(prefix.count))
        let parts: [Substring] = body.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let n = Int(parts[0]), let pastel = RadioPastel(rawValue: n) else { return nil }
        let letter: String = String(parts[1])
        let side: CGFloat = CGFloat(max(pixel, 64))
        let fmt: UIGraphicsImageRendererFormat = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1
        fmt.opaque = true
        let renderer: UIGraphicsImageRenderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: fmt)
        return renderer.image { (ctx: UIGraphicsImageRendererContext) in
            drawGradient(ctx.cgContext, pastel: pastel, side: side)
            drawLetter(letter, pastel: pastel, side: side)
        }
    }

    private static func drawGradient(_ cg: CGContext, pastel: RadioPastel, side: CGFloat) {
        let cols: [CGColor] = pastel.stops.map { (v: (Double, Double, Double)) -> CGColor in
            UIColor(red: CGFloat(v.0), green: CGFloat(v.1), blue: CGFloat(v.2), alpha: 1).cgColor
        }
        let space: CGColorSpace = CGColorSpaceCreateDeviceRGB()
        let locs: [CGFloat] = [0, 0.55, 1]
        guard let g = CGGradient(colorsSpace: space, colors: cols as CFArray, locations: locs) else { return }
        cg.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: side, y: side), options: [])
    }

    private static func drawLetter(_ letter: String, pastel: RadioPastel, side: CGFloat) {
        let ink: UIColor = pastel.lightTile ? UIColor(red: 0.11, green: 0.22, blue: 0.37, alpha: 1) : UIColor.white
        let base: UIFont = UIFont.systemFont(ofSize: side * 0.44, weight: .heavy)
        let font: UIFont = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: side * 0.44) } ?? base
        let shadow: NSShadow = NSShadow()
        shadow.shadowColor = pastel.lightTile ? UIColor.clear : UIColor(red: 0.11, green: 0.22, blue: 0.37, alpha: 0.30)
        shadow.shadowBlurRadius = side * 0.04
        shadow.shadowOffset = CGSize(width: 0, height: side * 0.012)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink, .shadow: shadow]
        let text: NSString = letter as NSString
        let sz: CGSize = text.size(withAttributes: attrs)
        let origin: CGPoint = CGPoint(x: (side - sz.width) / 2, y: (side - sz.height) / 2)
        text.draw(at: origin, withAttributes: attrs)
    }
}

// MARK: - 1.23.279 电台通道整屏蓝湖（含顶部胶囊 / 导航栏后面，跟着分页左右滑；同有声书页的做法）

struct RadioChannelBackdrop: View {
    var index: Int?
    @ObservedObject private var drift = MusicChannelDrift.shared

    var body: some View {
        if let index, drift.width > 0 {
            let d: CGFloat = CGFloat(index) - drift.position
            if abs(d) < 1 {
                // 1.23.374 主页暖棕琥珀（推入页仍蓝湖，各页自己铺）
                RadioVintageBackground()
                    .offset(x: d * drift.width)
            }
        }
    }
}

/// 1.23.279 电台首页往上滚到胶囊下面时顶部柔和淡出（不再硬切）
struct RadioTopFade: ViewModifier {
    var on: Bool
    /// 渐隐高度（1.23.282 胶囊移到导航栏后紧贴导航栏下沿；电台页顶部留白同这个高度）
    static let height: CGFloat = 22

    @ViewBuilder func body(content: Content) -> some View {
        if on {
            content.mask { mask }
        } else {
            content
        }
    }

    private var mask: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [Color.black.opacity(0), Color.black], startPoint: .top, endPoint: .bottom)
                .frame(height: Self.height)
            Color.black
        }
        .ignoresSafeArea(edges: .bottom)
    }
}

// MARK: - 1.23.281 梦幻风景小图（台标 / 玻璃泡封面的底图）

/// 八张风景 / 星空 / 日落小图（RadioScene1…8，400px JPEG），按台名哈希固定选一张
enum RadioScene {
    static let count: Int = 8

    static func index(_ name: String) -> Int {
        var h: UInt32 = 2166136261
        for b in name.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Int(h % UInt32(count)) + 1
    }

    static func asset(_ name: String) -> String {
        "RadioScene" + String(index(name))
    }
}

/// 风景小图 + 下沿柔和压暗（左下白字看得清）
struct RadioSceneFill: View {
    let name: String
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let shade: LinearGradient = LinearGradient(
            colors: [Color.clear, RadioPalette.night.opacity(0.10), RadioPalette.night.opacity(0.48)],
            startPoint: .top, endPoint: .bottom)
        return ZStack {
            Image(RadioScene.asset(name))
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()
            Rectangle().fill(shade)
        }
        .frame(width: width, height: height)
    }
}
