import SwiftUI

// MARK: - 声音场景背景动画（v3）
// 每个正在播放的声音叠一层动画：下雨就下雨，篝火就烧火。
// 实现：TimelineView(.animation) + Canvas，粒子位置全部由「时间 + 粒子序号」算出来，不存状态，省电。
// 强度跟音量走：音量越大，雨越密、火越旺。暂停时动画放慢到 15% 并变暗。
// 系统开了「减弱动态效果」时只画静态的一帧。

struct JingScene: View {
    @EnvironmentObject var mixer: JingMixer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0...1，整体亮度（声音库页用低一点，播放页用满）
    var strength: Double = 1

    @AppStorage("jing.sceneAnim") private var enabled = true
    @State private var clock = JingSceneClock()

    var body: some View {
        if enabled { scene }
    }

    private var scene: some View {
        let layers = mixer.active.map { ($0.id, mixer.volume($0)) }
        return TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || layers.isEmpty)) { tl in
            let t = clock.time(at: tl.date, playing: mixer.isPlaying)
            Canvas { ctx, size in
                // 底色：1.23.447 统一中性深海军蓝渐变，不再按声音主色染色
                drawTint(&ctx, size)
                for (id, vol) in layers {
                    let k = (0.35 + 0.65 * vol) * strength
                    var c = ctx
                    c.opacity = (mixer.isPlaying ? 1 : 0.5) * strength
                    JingSceneLayer.draw(id, in: &c, size: size, t: t, k: k)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 1.2), value: layers.map { $0.0 })
    }

    /// 1.23.447 助眠场景底：中性深海军蓝（#171937 → 更深）满铺，
    /// 不再跟随声音 tint；strength 只影响粒子层，不影响底色（切声音不跳色）。
    private func drawTint(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let rect = CGRect(origin: .zero, size: size)
        ctx.fill(Path(rect), with: .linearGradient(
            Gradient(colors: [NeutralNavy447.top, NeutralNavy447.mid, NeutralNavy447.bottom]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
    }
}

/// 播放时 1 倍速，暂停时 0.15 倍速，切换不跳帧
final class JingSceneClock {
    private var last: Date?
    private var acc: Double = 0
    func time(at now: Date, playing: Bool) -> Double {
        if let last { acc += min(now.timeIntervalSince(last), 0.1) * (playing ? 1 : 0.15) }
        last = now
        return acc
    }
}

// MARK: - 各声音的画法

enum JingSceneLayer {
    static func draw(_ id: String, in c: inout GraphicsContext, size: CGSize, t: Double, k: Double) {
        switch id {
        case "rain":        rain(&c, size, t, count: Int(70 * k), speed: 900, len: 18, alpha: 0.35)
        case "thunder":     rain(&c, size, t, count: Int(140 * k), speed: 1300, len: 28, alpha: 0.4, slant: 0.18)
                            lightning(&c, size, t, k)
        case "waves":       waves(&c, size, t, k)
        case "stream":      stream(&c, size, t, k)
        case "fire":        fire(&c, size, t, k)
        case "wind":        leaves(&c, size, t, k)
        case "crickets":    fireflies(&c, size, t, k)
        case "birds":       birds(&c, size, t, k)
        case "cafe":        bokeh(&c, size, t, k, color: Color(jhex: 0xD8DEEA))
                            steam(&c, size, t, k)
        case "train":       trainLights(&c, size, t, k)
        case "white-noise": grain(&c, size, t, k, color: .white)
        case "pink-noise":  grain(&c, size, t, k, color: Color(jhex: 0xE8EAF2))
        case "brown-noise": grain(&c, size, t, k, color: Color(jhex: 0x8A93AD))
        case "fan":         fan(&c, size, t, k)
        case "tent":        tent(&c, size, t, k)
        case "seagulls":    seagulls(&c, size, t, k)
        case "cat":         cat(&c, size, t, k)
        case "bowl":        bowl(&c, size, t, k)
        default:            drawV5(id, in: &c, size: size, t: t, k: k)   // SceneLayersV5.swift
        }
    }

    /// 稳定的伪随机：同一个 seed 永远得到同一个 0...1
    static func r(_ seed: Int, _ salt: Int = 0) -> Double {
        var x = UInt64(truncatingIfNeeded: seed &* 73856093 ^ salt &* 19349663 &+ 0x9E3779B9)
        x ^= x >> 33; x &*= 0xff51afd7ed558ccd; x ^= x >> 33; x &*= 0xc4ceb9fe1a85ec53; x ^= x >> 33
        return Double(x % 10_000) / 10_000
    }

    // 雨：斜线雨丝从上往下落，落到底部溅一个小圈
    static func rain(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, count: Int,
                     speed: Double, len: Double, alpha: Double, slant: Double = 0.08) {
        var p = Path()
        var splash = Path()
        let h = s.height + 60
        for i in 0..<count {
            let v = speed * (0.7 + 0.6 * r(i, 1))
            let y = (r(i, 2) * h + t * v).truncatingRemainder(dividingBy: h) - 30
            let x = r(i, 3) * (s.width + 80) - 40 + y * slant
            let l = len * (0.6 + 0.8 * r(i, 4))
            p.move(to: CGPoint(x: x, y: y))
            p.addLine(to: CGPoint(x: x - l * slant, y: y - l))
            if y > s.height - 40 {
                let a = (y - (s.height - 40)) / 70
                splash.addEllipse(in: CGRect(x: x - 6 * a, y: s.height - 18 - 1.5 * a, width: 12 * a, height: 3 * a))
            }
        }
        c.stroke(p, with: .color(Color(jhex: 0xC9D2E6).opacity(alpha)), lineWidth: 1)
        c.stroke(splash, with: .color(Color(jhex: 0xC9D2E6).opacity(alpha * 0.6)), lineWidth: 0.8)
    }

    // 雷：每 6~11 秒闪一次，整屏发白 + 一道折线闪电
    static func lightning(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        let period = 8.5
        let n = Int(t / period)
        let phase = t - Double(n) * period - r(n, 9) * 2.5
        guard phase > 0, phase < 0.45 else { return }
        let flicker = phase < 0.08 ? 1 : (phase > 0.16 && phase < 0.24 ? 0.7 : 0.15)
        c.fill(Path(CGRect(origin: .zero, size: s)), with: .color(.white.opacity(0.18 * flicker * k)))
        var bolt = Path()
        var x = s.width * (0.2 + 0.6 * r(n, 10)); var y = 0.0
        bolt.move(to: CGPoint(x: x, y: y))
        var j = 0
        while y < s.height * 0.55 {
            y += 18 + 22 * r(n, 20 + j); x += (r(n, 40 + j) - 0.5) * 40; j += 1
            bolt.addLine(to: CGPoint(x: x, y: y))
        }
        c.stroke(bolt, with: .color(.white.opacity(0.85 * flicker)), lineWidth: 2)
        c.stroke(bolt, with: .color(Color(jhex: 0xDDE3F2).opacity(0.35 * flicker)), lineWidth: 8)
    }

    // 海浪：底部三层起伏的正弦波，前浅后深，带一点浪尖白边
    static func waves(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        let colors: [UInt32] = [0x2A3464, 0x39477E, 0x55639C] // 1.23.447 海浪三层改海军蓝明暗
        for layer in 0..<3 {
            let base = s.height * (0.70 + 0.07 * Double(layer))
            let amp = (10 + 8 * Double(layer)) * (0.6 + 0.6 * k)
            let swell = sin(t * 0.5 + Double(layer)) * 10
            var p = Path()
            p.move(to: CGPoint(x: 0, y: s.height))
            for xi in stride(from: 0.0, through: s.width, by: 6) {
                let y = base + swell + sin(xi / (80 + 30 * Double(layer)) + t * (0.8 + 0.3 * Double(layer))) * amp
                p.addLine(to: CGPoint(x: xi, y: y))
            }
            p.addLine(to: CGPoint(x: s.width, y: s.height)); p.closeSubpath()
            c.fill(p, with: .color(Color(jhex: colors[layer]).opacity(0.22 + 0.08 * Double(layer))))
        }
    }

    // 溪流：底部一条水带，细亮线顺流而过
    static func stream(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        let top = s.height * 0.78
        c.fill(Path(CGRect(x: 0, y: top, width: s.width, height: s.height - top)),
               with: .linearGradient(Gradient(colors: [Color(jhex: 0xAEB9D6).opacity(0.05), Color(jhex: 0xAEB9D6).opacity(0.22)]),
                                     startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: s.height)))
        var p = Path()
        for i in 0..<Int(40 * k) {
            let y = top + 10 + r(i, 1) * (s.height - top - 20)
            let v = 60 + 80 * r(i, 2)
            let x = (r(i, 3) * (s.width + 120) + t * v).truncatingRemainder(dividingBy: s.width + 120) - 60
            let l = 20 + 40 * r(i, 4)
            p.move(to: CGPoint(x: x, y: y + sin(t * 2 + Double(i)) * 2))
            p.addLine(to: CGPoint(x: x + l, y: y + sin(t * 2 + Double(i) + 0.5) * 2))
        }
        c.stroke(p, with: .color(.white.opacity(0.28)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
    }

    // 篝火：底部中性光晕 + 跳动的火舌 + 往上飘的火星（1.23.447 白/海军蓝灰阶）
    static func fire(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        let cx = s.width / 2, base = s.height - 30
        let glowR = s.width * (0.55 + 0.08 * sin(t * 7) * sin(t * 3.1)) * (0.7 + 0.4 * k)
        c.fill(Path(ellipseIn: CGRect(x: cx - glowR, y: base - glowR * 0.8, width: glowR * 2, height: glowR * 1.6)),
               with: .radialGradient(Gradient(colors: [Color(jhex: 0xC7CEE2).opacity(0.35), .clear]),
                                     center: CGPoint(x: cx, y: base), startRadius: 0, endRadius: glowR))
        // 火舌
        var flames = c
        flames.blendMode = .plusLighter
        for i in 0..<7 {
            let off = (Double(i) - 3) * 16
            let h = (70 + 40 * r(i, 1)) * (0.6 + 0.5 * k) * (0.8 + 0.25 * sin(t * (6 + Double(i)) + Double(i)))
            let w = 26 - abs(off) * 0.25
            let sway = sin(t * 3 + Double(i)) * 6
            var p = Path()
            p.move(to: CGPoint(x: cx + off - w / 2, y: base))
            p.addQuadCurve(to: CGPoint(x: cx + off + sway, y: base - h), control: CGPoint(x: cx + off - w * 0.6, y: base - h * 0.5))
            p.addQuadCurve(to: CGPoint(x: cx + off + w / 2, y: base), control: CGPoint(x: cx + off + w * 0.6 + sway, y: base - h * 0.45))
            flames.fill(p, with: .linearGradient(Gradient(colors: [Color(jhex: 0xFFFFFF).opacity(0.55), Color(jhex: 0x9AA6C4).opacity(0.0)]),
                                                 startPoint: CGPoint(x: 0, y: base), endPoint: CGPoint(x: 0, y: base - h)))
        }
        // 火星
        for i in 0..<Int(28 * k) {
            let life = 2.5 + 2 * r(i, 2)
            let a = (t / life + r(i, 3)).truncatingRemainder(dividingBy: 1)
            let x = cx + (r(i, 4) - 0.5) * 80 + sin(t * 2 + Double(i)) * 18 * a
            let y = base - 20 - a * s.height * 0.55
            let d = 2.5 * (1 - a) + 0.8
            flames.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)),
                        with: .color(Color(jhex: 0xE8ECF6).opacity(0.9 * (1 - a))))
        }
    }

    // 森林风：叶子横着飘，边飘边翻
    static func leaves(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        for i in 0..<Int(18 * k) {
            let v = 40 + 60 * r(i, 1)
            let x = (r(i, 2) * (s.width + 100) + t * v).truncatingRemainder(dividingBy: s.width + 100) - 50
            let y = r(i, 3) * s.height * 0.85 + sin(t * 1.3 + Double(i)) * 24
            let spin = t * (1 + r(i, 4) * 2) + Double(i)
            var leaf = c
            leaf.translateBy(x: x, y: y)
            leaf.rotate(by: .radians(spin))
            leaf.scaleBy(x: 1, y: max(0.2, abs(cos(spin * 0.7))))
            var p = Path()
            p.move(to: CGPoint(x: -7, y: 0))
            p.addQuadCurve(to: CGPoint(x: 7, y: 0), control: CGPoint(x: 0, y: -6))
            p.addQuadCurve(to: CGPoint(x: -7, y: 0), control: CGPoint(x: 0, y: 6))
            leaf.fill(p, with: .color(Color(jhex: 0xB9C2D9).opacity(0.45)))
        }
        // 风痕
        var gust = Path()
        for i in 0..<4 {
            let x = (r(i, 7) * s.width + t * 220).truncatingRemainder(dividingBy: s.width + 200) - 100
            let y = s.height * (0.2 + 0.18 * Double(i))
            gust.move(to: CGPoint(x: x, y: y))
            gust.addCurve(to: CGPoint(x: x + 120, y: y), control1: CGPoint(x: x + 40, y: y - 10), control2: CGPoint(x: x + 80, y: y + 10))
        }
        c.stroke(gust, with: .color(.white.opacity(0.08 * k)), lineWidth: 1)
    }

    // 夏夜虫鸣：萤火虫慢慢游走、一明一暗
    static func fireflies(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        var g = c
        g.blendMode = .plusLighter
        for i in 0..<Int(22 * k) {
            let x = (r(i, 1) + 0.08 * sin(t * 0.3 + Double(i))) * s.width
            let y = (0.25 + 0.7 * r(i, 2) + 0.06 * cos(t * 0.4 + Double(i) * 1.7)) * s.height
            let blink = max(0, sin(t * (0.8 + r(i, 3)) + Double(i) * 2))
            let rr = 10.0
            g.fill(Path(ellipseIn: CGRect(x: x - rr, y: y - rr, width: rr * 2, height: rr * 2)),
                   with: .radialGradient(Gradient(colors: [Color(jhex: 0xF2F4FA).opacity(0.7 * blink), .clear]),
                                         center: CGPoint(x: x, y: y), startRadius: 0, endRadius: rr))
        }
    }

    // 晨间鸟鸣：远处几只小鸟扇着翅膀飞过，上方一抹中性光
    static func birds(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        c.fill(Path(ellipseIn: CGRect(x: s.width * 0.55, y: -s.width * 0.3, width: s.width * 0.9, height: s.width * 0.8)),
               with: .radialGradient(Gradient(colors: [Color(jhex: 0xD8DEEA).opacity(0.18), .clear]),
                                     center: CGPoint(x: s.width, y: s.width * 0.05), startRadius: 0, endRadius: s.width * 0.5))
        var p = Path()
        for i in 0..<Int(6 * k + 1) {
            let v = 30 + 25 * r(i, 1)
            let x = (r(i, 2) * (s.width + 80) + t * v).truncatingRemainder(dividingBy: s.width + 80) - 40
            let y = s.height * (0.12 + 0.3 * r(i, 3)) + sin(t * 0.8 + Double(i)) * 8
            let w = 6 + 4 * r(i, 4)
            let flap = sin(t * 9 + Double(i) * 3) * w * 0.6
            p.move(to: CGPoint(x: x - w, y: y - flap))
            p.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x - w * 0.5, y: y - flap * 0.2 - 2))
            p.addQuadCurve(to: CGPoint(x: x + w, y: y - flap), control: CGPoint(x: x + w * 0.5, y: y - flap * 0.2 - 2))
        }
        c.stroke(p, with: .color(Color(jhex: 0xEDEDED).opacity(0.5)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
    }

    // 咖啡馆：中性虚焦光斑
    static func bokeh(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, color: Color) {
        for i in 0..<Int(14 * k) {
            let x = (r(i, 1) + 0.03 * sin(t * 0.2 + Double(i))) * s.width
            let y = (r(i, 2) * 0.6) * s.height
            let rr = 14 + 26 * r(i, 3)
            let a = 0.08 + 0.08 * (0.5 + 0.5 * sin(t * 0.6 + Double(i)))
            c.fill(Path(ellipseIn: CGRect(x: x - rr, y: y - rr, width: rr * 2, height: rr * 2)), with: .color(color.opacity(a)))
        }
    }

    // 咖啡馆：底部一缕热气
    static func steam(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        let cx = s.width * 0.5, base = s.height * 0.92
        for j in 0..<3 {
            var p = Path()
            let ox = (Double(j) - 1) * 14
            p.move(to: CGPoint(x: cx + ox, y: base))
            for step in 1...12 {
                let y = base - Double(step) * 10
                let x = cx + ox + sin(Double(step) * 0.6 - t * 2 + Double(j)) * (3 + Double(step))
                p.addLine(to: CGPoint(x: x, y: y))
            }
            c.stroke(p, with: .linearGradient(Gradient(colors: [.white.opacity(0.22 * k), .clear]),
                                              startPoint: CGPoint(x: 0, y: base), endPoint: CGPoint(x: 0, y: base - 120)),
                     style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
    }

    // 火车：车窗外的灯光一道道掠过，车身轻轻晃
    static func trainLights(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        let sway = sin(t * 5) * 1.5
        for i in 0..<Int(10 * k + 2) {
            let v = 380 + 300 * r(i, 1)
            let x = s.width + 100 - (r(i, 2) * (s.width + 300) + t * v).truncatingRemainder(dividingBy: s.width + 300)
            let y = s.height * (0.25 + 0.35 * r(i, 3)) + sway
            let l = 60 + 100 * r(i, 4)
            var p = Path()
            p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x + l, y: y))
            c.stroke(p, with: .linearGradient(Gradient(colors: [Color(jhex: 0xE2E7F2).opacity(0.5), .clear]),
                                              startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x + l, y: y)),
                     style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        // 窗框
        var frame = Path()
        frame.addRoundedRect(in: CGRect(x: 24, y: s.height * 0.18 + sway, width: s.width - 48, height: s.height * 0.5),
                             cornerSize: CGSize(width: 28, height: 28))
        c.stroke(frame, with: .color(.white.opacity(0.06)), lineWidth: 2)
    }

    // 噪音：细颗粒闪烁（白 / 浅灰 / 海军蓝灰）
    static func grain(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, color: Color) {
        let frame = Int(t * 12)
        var p = Path()
        for i in 0..<Int(160 * k) {
            let x = r(i, frame) * s.width, y = r(i, frame + 7777) * s.height
            p.addRect(CGRect(x: x, y: y, width: 1.4, height: 1.4))
        }
        c.fill(p, with: .color(color.opacity(0.25)))
    }

    // 风扇：屏幕中上方一个慢慢转的扇叶轮廓 + 往外扩散的气流圈
    static func fan(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        let center = CGPoint(x: s.width / 2, y: s.height * 0.32)
        var f = c
        f.translateBy(x: center.x, y: center.y)
        f.rotate(by: .radians(t * 2.2 * (0.5 + k)))
        for b in 0..<3 {
            var blade = f
            blade.rotate(by: .degrees(Double(b) * 120))
            var p = Path()
            p.move(to: .zero)
            p.addQuadCurve(to: CGPoint(x: 70, y: 10), control: CGPoint(x: 40, y: -30))
            p.addQuadCurve(to: .zero, control: CGPoint(x: 40, y: 22))
            blade.fill(p, with: .color(Color(jhex: 0xA9B0C4).opacity(0.12)))
        }
        for i in 0..<3 {
            let a = (t * 0.4 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            let rr = 80 + a * 160
            c.stroke(Path(ellipseIn: CGRect(x: center.x - rr, y: center.y - rr, width: rr * 2, height: rr * 2)),
                     with: .color(Color(jhex: 0xA9B0C4).opacity(0.10 * (1 - a) * k)), lineWidth: 1)
        }
    }

    // MARK: v4 新增

    // 雨打帐篷：底部一顶帐篷剪影，雨丝落在篷布上溅起小水花，篷里一盏灯
    static func tent(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        let base = s.height - 24, cx = s.width / 2, w = s.width * 0.62, h = s.height * 0.22
        let apex = CGPoint(x: cx, y: base - h)
        var body = Path()
        body.move(to: CGPoint(x: cx - w / 2, y: base)); body.addLine(to: apex)
        body.addLine(to: CGPoint(x: cx + w / 2, y: base)); body.closeSubpath()
        c.fill(body, with: .color(Color(jhex: 0x11142B).opacity(0.85)))
        c.stroke(body, with: .color(Color(jhex: 0x9AA6C4).opacity(0.35)), lineWidth: 1.2)
        // 门里的灯，轻轻呼吸
        let glow = 0.25 + 0.06 * sin(t * 1.3)
        var door = Path()
        door.move(to: CGPoint(x: cx - w * 0.12, y: base)); door.addLine(to: CGPoint(x: cx, y: base - h * 0.55))
        door.addLine(to: CGPoint(x: cx + w * 0.12, y: base)); door.closeSubpath()
        c.fill(door, with: .color(Color(jhex: 0xE8ECF6).opacity(glow)))
        // 雨
        rain(&c, s, t, count: Int(60 * k), speed: 850, len: 16, alpha: 0.3)
        // 篷布上的水花：落点在两条斜边上
        var dots = Path()
        for i in 0..<Int(22 * k) {
            let life = 0.35
            let a = (t / life + r(i, 5)).truncatingRemainder(dividingBy: 1)
            let side = r(i + Int(t / life), 6) < 0.5 ? -1.0 : 1.0
            let u = 0.15 + 0.8 * r(i + Int(t / life), 7)
            let x = cx + side * u * w / 2, y = apex.y + u * h
            let rr = 1 + 4 * a
            dots.addEllipse(in: CGRect(x: x - rr, y: y - rr * 0.4 - 2, width: rr * 2, height: rr * 0.8))
        }
        c.stroke(dots, with: .color(Color(jhex: 0xC9D2E6).opacity(0.35)), lineWidth: 0.8)
    }

    // 海鸥：一条海平线 + 几只较大的海鸥慢慢滑翔
    static func seagulls(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        let horizon = s.height * 0.62
        var line = Path(); line.move(to: CGPoint(x: 0, y: horizon)); line.addLine(to: CGPoint(x: s.width, y: horizon))
        c.stroke(line, with: .color(Color(jhex: 0xB9C2D9).opacity(0.15)), lineWidth: 1)
        var p = Path()
        for i in 0..<Int(4 * k + 1) {
            let v = 18 + 14 * r(i, 1)
            let x = (r(i, 2) * (s.width + 120) + t * v).truncatingRemainder(dividingBy: s.width + 120) - 60
            let y = s.height * (0.18 + 0.3 * r(i, 3)) + sin(t * 0.5 + Double(i)) * 14
            let w = 14 + 8 * r(i, 4)
            let flap = sin(t * 2.2 + Double(i)) * w * 0.25        // 慢慢扇，像在滑翔
            p.move(to: CGPoint(x: x - w, y: y - 4 - flap))
            p.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x - w * 0.45, y: y - w * 0.45 - flap))
            p.addQuadCurve(to: CGPoint(x: x + w, y: y - 4 - flap), control: CGPoint(x: x + w * 0.45, y: y - w * 0.45 - flap))
        }
        c.stroke(p, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
    }

    // 猫咪呼噜：底部一团中性光晕跟着呼吸节奏（约 4 秒一呼一吸）起伏，偶尔飘出小小的 z
    static func cat(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        let breath = 0.5 + 0.5 * sin(t * 2 * .pi / 4)
        let cx = s.width / 2, cy = s.height * 0.8
        let rr = s.width * (0.32 + 0.05 * breath)
        c.fill(Path(ellipseIn: CGRect(x: cx - rr, y: cy - rr * 0.6, width: rr * 2, height: rr * 1.2)),
               with: .radialGradient(Gradient(colors: [Color(jhex: 0xD8DEEA).opacity(0.18 + 0.1 * breath), .clear]),
                                     center: CGPoint(x: cx, y: cy), startRadius: 0, endRadius: rr))
        // 蜷着的猫背：一道弧线随呼吸鼓起
        var back = Path()
        let bw = s.width * 0.28
        back.move(to: CGPoint(x: cx - bw, y: cy + 10))
        back.addQuadCurve(to: CGPoint(x: cx + bw, y: cy + 10), control: CGPoint(x: cx, y: cy - 46 - 6 * breath))
        c.stroke(back, with: .color(Color(jhex: 0xD8DEEA).opacity(0.35)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        // 两只耳朵
        var ears = Path()
        let ex = cx + bw * 0.62, ey = cy - 6
        ears.move(to: CGPoint(x: ex - 10, y: ey)); ears.addLine(to: CGPoint(x: ex - 4, y: ey - 14)); ears.addLine(to: CGPoint(x: ex + 2, y: ey - 2))
        ears.move(to: CGPoint(x: ex + 4, y: ey + 2)); ears.addLine(to: CGPoint(x: ex + 12, y: ey - 10)); ears.addLine(to: CGPoint(x: ex + 16, y: ey + 4))
        c.stroke(ears, with: .color(Color(jhex: 0xD8DEEA).opacity(0.35)), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
        // z z z
        for i in 0..<3 {
            let a = (t / 6 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            let p = CGPoint(x: ex + 20 + a * 30, y: ey - 20 - a * 70)
            c.draw(Text("z").font(.system(size: 10 + 8 * a, weight: .light)).foregroundStyle(Color(jhex: 0xD8DEEA).opacity(0.5 * (1 - a) * k)), at: p)
        }
    }

    // 颂钵：中心一个钵，约 7 秒敲一次，声波圈一圈圈扩散（白/海军蓝灰阶）
    static func bowl(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        let center = CGPoint(x: s.width / 2, y: s.height * 0.42)
        var g = c
        g.blendMode = .plusLighter
        for i in 0..<5 {
            let a = (t / 7 + Double(i) / 5).truncatingRemainder(dividingBy: 1)
            let rr = 30 + a * s.width * 0.7
            g.stroke(Path(ellipseIn: CGRect(x: center.x - rr, y: center.y - rr, width: rr * 2, height: rr * 2)),
                     with: .color(Color(jhex: 0xD8DEEA).opacity(0.22 * (1 - a) * k)), lineWidth: 1.5 * (1 - a) + 0.5)
        }
        var cup = Path()
        cup.move(to: CGPoint(x: center.x - 34, y: center.y - 6))
        cup.addQuadCurve(to: CGPoint(x: center.x + 34, y: center.y - 6), control: CGPoint(x: center.x, y: center.y + 46))
        cup.closeSubpath()
        g.fill(cup, with: .color(Color(jhex: 0xD8DEEA).opacity(0.18)))
        g.stroke(cup, with: .color(Color(jhex: 0xD8DEEA).opacity(0.45)), lineWidth: 1.2)
    }
}

#Preview {
    let m = JingMixer()
    return JingScene().environmentObject(m)
        .background(Color(jhex: 0x171937))
        .onAppear { m.toggle(JingSound.all[0]); m.toggle(JingSound.all[4]) }
}
