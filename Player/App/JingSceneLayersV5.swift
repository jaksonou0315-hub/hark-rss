import SwiftUI

// MARK: - v5 新增 70 个声音的背景动画
// 按画面分成二十来个「家族」，同一家族里的声音用各自的颜色和参数区分。
// 入口：JingSceneLayer.draw 的 default 分支调用 drawV5。

extension JingSceneLayer {
    private static let tints: [String: Color] = Dictionary(uniqueKeysWithValues: JingSound.all.map { ($0.id, $0.tint) })
    private static func tint(_ id: String) -> Color { tints[id] ?? .white }

    static func drawV5(_ id: String, in c: inout GraphicsContext, size s: CGSize, t: Double, k: Double) {
        let col = tint(id)
        switch id {
        // 雨
        case "heavy-rain":  rain(&c, s, t, count: Int(170 * k), speed: 1400, len: 30, alpha: 0.38, slant: 0.14)
        case "car-rain":    rain(&c, s, t, count: Int(60 * k), speed: 900, len: 16, alpha: 0.3); glassDrops(&c, s, t, k, col)
        case "leaf-rain":   rain(&c, s, t, count: Int(60 * k), speed: 850, len: 16, alpha: 0.3); leaves(&c, s, t, k * 0.6)
        case "umbrella":    rain(&c, s, t, count: Int(70 * k), speed: 900, len: 18, alpha: 0.32); umbrella(&c, s, t, k, col)
        case "window-rain": glassDrops(&c, s, t, k, col); windowFrame(&c, s, col)
        case "wipers":      rain(&c, s, t, count: Int(50 * k), speed: 900, len: 14, alpha: 0.28); wiper(&c, s, t, k, col)
        // 风
        case "breeze":      gusts(&c, s, t, k, col, speed: 120, n: 5)
        case "gale":        gusts(&c, s, t, k, col, speed: 420, n: 10); leaves(&c, s, t * 2.2, k * 0.5)
        // 水
        case "droplets":    ripples(&c, s, t, k, col, period: 2.4, n: 6, y0: 0.55)
        case "waterfall":   waterfall(&c, s, t, k, col)
        case "frog":        ripples(&c, s, t, k, col, period: 3.2, n: 4, y0: 0.75); fireflies(&c, s, t, k * 0.5)
        case "underwater", "submarine", "whale":
                            underwater(&c, s, t, k, col)
                            if id == "whale" { whale(&c, s, t, k, col) }
                            if id == "submarine" { sonar(&c, s, t, k, col) }
        case "bubbles", "kettle":
                            bubbles(&c, s, t, k, col, fromBottom: id == "bubbles")
                            if id == "kettle" { steam(&c, s, t, k) }
        // 地面
        case "snow":        snow(&c, s, t, k); footprints(&c, s, t, k, Color(jhex: 0xDCE6F0))
        case "gravel":      footprints(&c, s, t, k, col)
        case "leaves":      leaves(&c, s, t * 0.6, k); footprints(&c, s, t, k, col)
        case "jungle":      jungle(&c, s, t, k, col); fireflies(&c, s, t, k * 0.4)
        // 夜晚 / 月亮
        case "owl":         moonNight(&c, s, t, k, col); owlEyes(&c, s, t, k)
        case "wolf":        moonNight(&c, s, t, k, col); mountains(&c, s, col)
        case "village":     stars(&c, s, t, k); houses(&c, s, t, k, col)
        // 白天 / 田园
        case "sheep", "cows", "chickens", "dog", "horse":
                            pastoral(&c, s, t, k, col)
                            if id == "horse" { dust(&c, s, t, k, col) }
        case "crows":       crowsFlock(&c, s, t, k)
        case "woodpecker":  woodpecker(&c, s, t, k, col)
        case "beehive":     bees(&c, s, t, k, col)
        // 室内光斑
        case "library", "office", "restaurant", "bar", "supermarket", "lab", "crowd":
                            bokeh(&c, s, t, k, color: col)
                            if id == "library" { pages(&c, s, t, k, col) }
        case "laundry", "dryer", "washer":
                            drum(&c, s, t, k, col, speed: id == "dryer" ? 2.4 : 1.4)
        case "temple", "church":
                            lightRays(&c, s, t, k, col); bowl(&c, s, t * 0.8, k * 0.6)
        case "carousel":    carousel(&c, s, t, k, col)
        case "construction": dust(&c, s, t, k, col); blinkLight(&c, s, t, k, Color(jhex: 0xE8A040))
        // 交通 / 城市
        case "airport", "subway", "train-pass":
                            trainLights(&c, s, t * (id == "train-pass" ? 2 : 1), k)
        case "airplane":    clouds(&c, s, t, k)
        case "rowing", "sailboat":
                            waves(&c, s, t, k); boat(&c, s, t, k, col, sail: id == "sailboat")
        case "street", "highway", "road", "traffic":
                            skyline(&c, s, t, k, col); carLights(&c, s, t, k, dense: id == "traffic" || id == "highway")
        case "fireworks":   fireworks(&c, s, t, k)
        // 物品
        case "clock":       pendulum(&c, s, t, k, col)
        case "chimes":      chimes(&c, s, t, k, col)
        case "keyboard", "typewriter":
                            keys(&c, s, t, k, col, rate: id == "keyboard" ? 9 : 5)
        case "paper":       pages(&c, s, t, k, col)
        case "vinyl":       vinyl(&c, s, t, k, col)
        case "radio":       radioWave(&c, s, t, k, col)
        case "projector":   projector(&c, s, t, k, col)
        case "morse":       morse(&c, s, t, k, col)
        // 双耳节拍：频率越高，波纹越快
        case "delta":       pulse(&c, s, t, k, col, hz: 0.25)
        case "theta":       pulse(&c, s, t, k, col, hz: 0.45)
        case "alpha":       pulse(&c, s, t, k, col, hz: 0.7)
        case "beta":        pulse(&c, s, t, k, col, hz: 1.1)
        case "gamma":       pulse(&c, s, t, k, col, hz: 1.6)
        default:            bokeh(&c, s, t, k, color: col)
        }
    }

    // MARK: 雨 / 玻璃

    /// 玻璃上的水珠慢慢往下淌
    static func glassDrops(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        var p = Path()
        for i in 0..<Int(26 * k) {
            let v = 12 + 40 * r(i, 1)
            let x = r(i, 2) * s.width + sin(t * 0.3 + Double(i)) * 3
            let y = (r(i, 3) * s.height + t * v).truncatingRemainder(dividingBy: s.height)
            let rr = 2 + 4 * r(i, 4)
            p.addEllipse(in: CGRect(x: x - rr, y: y - rr * 1.2, width: rr * 2, height: rr * 2.4))
            p.move(to: CGPoint(x: x, y: y - rr)); p.addLine(to: CGPoint(x: x, y: y - rr - 30 * r(i, 5)))
        }
        c.stroke(p, with: .color(col.opacity(0.35)), lineWidth: 0.8)
    }

    static func windowFrame(_ c: inout GraphicsContext, _ s: CGSize, _ col: Color) {
        var p = Path()
        p.addRoundedRect(in: CGRect(x: 18, y: 60, width: s.width - 36, height: s.height * 0.72), cornerSize: CGSize(width: 10, height: 10))
        p.move(to: CGPoint(x: s.width / 2, y: 60)); p.addLine(to: CGPoint(x: s.width / 2, y: 60 + s.height * 0.72))
        p.move(to: CGPoint(x: 18, y: 60 + s.height * 0.36)); p.addLine(to: CGPoint(x: s.width - 18, y: 60 + s.height * 0.36))
        c.stroke(p, with: .color(col.opacity(0.18)), lineWidth: 2)
    }

    static func umbrella(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let cx = s.width / 2 + sin(t * 0.5) * 6, top = s.height * 0.55, w = s.width * 0.34
        var canopy = Path()
        canopy.move(to: CGPoint(x: cx - w, y: top + 30))
        canopy.addQuadCurve(to: CGPoint(x: cx + w, y: top + 30), control: CGPoint(x: cx, y: top - 50))
        for j in 0..<4 {
            let x0 = cx + w - Double(j) * w / 2
            canopy.addQuadCurve(to: CGPoint(x: x0 - w / 2, y: top + 30), control: CGPoint(x: x0 - w / 4, y: top + 20))
        }
        c.fill(canopy, with: .color(col.opacity(0.22)))
        var handle = Path()
        handle.move(to: CGPoint(x: cx, y: top - 10)); handle.addLine(to: CGPoint(x: cx, y: top + 120))
        handle.addQuadCurve(to: CGPoint(x: cx - 16, y: top + 120), control: CGPoint(x: cx - 8, y: top + 132))
        c.stroke(handle, with: .color(col.opacity(0.4)), lineWidth: 2)
    }

    static func wiper(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let pivot = CGPoint(x: s.width * 0.3, y: s.height * 0.85)
        let a = -Double.pi / 2 + sin(t * 2.2) * 1.1
        let len = s.width * 0.6
        var p = Path()
        p.move(to: pivot)
        p.addLine(to: CGPoint(x: pivot.x + cos(a) * len, y: pivot.y + sin(a) * len))
        c.stroke(p, with: .color(col.opacity(0.5)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
    }

    // MARK: 风

    static func gusts(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color, speed: Double, n: Int) {
        var p = Path()
        for i in 0..<Int(Double(n) * k + 1) {
            let x = (r(i, 1) * s.width + t * speed * (0.7 + 0.6 * r(i, 2))).truncatingRemainder(dividingBy: s.width + 240) - 160
            let y = s.height * (0.1 + 0.8 * r(i, 3))
            let l = 80 + 100 * r(i, 4)
            p.move(to: CGPoint(x: x, y: y))
            p.addCurve(to: CGPoint(x: x + l, y: y - 6), control1: CGPoint(x: x + l * 0.3, y: y - 14), control2: CGPoint(x: x + l * 0.6, y: y + 12))
            p.addArc(center: CGPoint(x: x + l, y: y - 14), radius: 8, startAngle: .degrees(90), endAngle: .degrees(-120), clockwise: true)
        }
        c.stroke(p, with: .color(col.opacity(0.18)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
    }

    // MARK: 水

    static func ripples(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color, period: Double, n: Int, y0: Double) {
        for i in 0..<n {
            let cycle = Int(t / period + r(i, 1))
            let a = (t / period + r(i, 1)).truncatingRemainder(dividingBy: 1)
            let x = r(i * 31 + cycle, 2) * s.width
            let y = s.height * (y0 + 0.35 * r(i * 31 + cycle, 3) * (1 - y0))
            let rr = 4 + a * 60
            c.stroke(Path(ellipseIn: CGRect(x: x - rr, y: y - rr * 0.3, width: rr * 2, height: rr * 0.6)),
                     with: .color(col.opacity(0.4 * (1 - a) * k)), lineWidth: 1)
        }
    }

    static func waterfall(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let x0 = s.width * 0.3, w = s.width * 0.4
        c.fill(Path(CGRect(x: x0, y: 0, width: w, height: s.height)), with: .linearGradient(
            Gradient(colors: [col.opacity(0.05), col.opacity(0.18)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: s.height)))
        var p = Path()
        for i in 0..<Int(40 * k) {
            let x = x0 + r(i, 1) * w
            let y = (r(i, 2) * s.height + t * (300 + 200 * r(i, 3))).truncatingRemainder(dividingBy: s.height + 80) - 40
            p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x, y: y + 30 + 30 * r(i, 4)))
        }
        c.stroke(p, with: .color(.white.opacity(0.22)), lineWidth: 1)
        // 底部水雾
        c.fill(Path(ellipseIn: CGRect(x: x0 - 40, y: s.height * 0.82, width: w + 80, height: s.height * 0.2)),
               with: .radialGradient(Gradient(colors: [.white.opacity(0.12 * k), .clear]),
                                     center: CGPoint(x: x0 + w / 2, y: s.height * 0.92), startRadius: 0, endRadius: w))
    }

    static func underwater(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        c.fill(Path(CGRect(origin: .zero, size: s)), with: .linearGradient(
            Gradient(colors: [col.opacity(0.18), Color(jhex: 0x05121A).opacity(0.3)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: s.height)))
        // 水面焦散光
        var g = c; g.blendMode = .plusLighter
        for i in 0..<6 {
            let x = s.width * r(i, 1) + sin(t * 0.4 + Double(i)) * 30
            var ray = Path()
            ray.move(to: CGPoint(x: x - 10, y: 0)); ray.addLine(to: CGPoint(x: x + 10, y: 0))
            ray.addLine(to: CGPoint(x: x + 40, y: s.height * 0.6)); ray.addLine(to: CGPoint(x: x - 20, y: s.height * 0.6))
            g.fill(ray, with: .color(.white.opacity(0.03 + 0.02 * sin(t + Double(i)))))
        }
        bubbles(&c, s, t, k * 0.6, .white, fromBottom: true)
    }

    static func whale(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let x = (t * 14).truncatingRemainder(dividingBy: s.width + 300) - 150
        let y = s.height * 0.5 + sin(t * 0.3) * 20
        var p = Path()
        p.move(to: CGPoint(x: x - 110, y: y))
        p.addQuadCurve(to: CGPoint(x: x + 90, y: y), control: CGPoint(x: x - 10, y: y - 60))
        p.addQuadCurve(to: CGPoint(x: x - 110, y: y), control: CGPoint(x: x - 10, y: y + 30))
        p.move(to: CGPoint(x: x - 110, y: y)); p.addLine(to: CGPoint(x: x - 140, y: y - 20 + sin(t) * 8))
        p.addLine(to: CGPoint(x: x - 135, y: y + 14 + sin(t) * 8)); p.closeSubpath()
        c.fill(p, with: .color(Color(jhex: 0x0A1C2A).opacity(0.6)))
        c.stroke(p, with: .color(col.opacity(0.3)), lineWidth: 1)
    }

    static func sonar(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let a = (t / 4).truncatingRemainder(dividingBy: 1)
        let center = CGPoint(x: s.width / 2, y: s.height * 0.5), rr = a * s.width * 0.8
        c.stroke(Path(ellipseIn: CGRect(x: center.x - rr, y: center.y - rr, width: rr * 2, height: rr * 2)),
                 with: .color(Color(jhex: 0x8AE0C0).opacity(0.3 * (1 - a))), lineWidth: 1.5)
    }

    static func bubbles(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color, fromBottom: Bool) {
        var p = Path()
        let h = s.height + 40
        for i in 0..<Int(30 * k) {
            let v = 30 + 60 * r(i, 1)
            let y = h - (r(i, 2) * h + t * v).truncatingRemainder(dividingBy: h)
            let x = (fromBottom ? r(i, 3) * s.width : s.width / 2 + (r(i, 3) - 0.5) * 120) + sin(t * 2 + Double(i)) * 5
            if !fromBottom && y < s.height * 0.4 { continue }
            let rr = 2 + 5 * r(i, 4)
            p.addEllipse(in: CGRect(x: x - rr, y: y - rr, width: rr * 2, height: rr * 2))
        }
        c.stroke(p, with: .color(col.opacity(0.4)), lineWidth: 1)
    }

    // MARK: 地面

    static func snow(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        var p = Path()
        let h = s.height + 20
        for i in 0..<Int(60 * k) {
            let y = (r(i, 1) * h + t * (20 + 30 * r(i, 2))).truncatingRemainder(dividingBy: h) - 10
            let x = r(i, 3) * s.width + sin(t * 0.8 + Double(i)) * 14
            let rr = 1 + 2.4 * r(i, 4)
            p.addEllipse(in: CGRect(x: x - rr, y: y - rr, width: rr * 2, height: rr * 2))
        }
        c.fill(p, with: .color(.white.opacity(0.55)))
    }

    /// 一步一个脚印，从左往右出现、慢慢淡掉（约 0.6 秒一步）
    static func footprints(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let step = 0.6, n = 10
        let now = Int(t / step)
        for j in 0..<n {
            let idx = now - j
            let age = (t / step - Double(idx)) / Double(n)
            let x = Double(idx % 14) / 14 * s.width + 12
            let y = s.height * 0.84 + (idx % 2 == 0 ? -10 : 10)
            c.fill(Path(ellipseIn: CGRect(x: x - 5, y: y - 9, width: 10, height: 18)), with: .color(col.opacity(0.4 * (1 - age))))
        }
    }

    static func jungle(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        for i in 0..<7 {
            let left = i % 2 == 0
            let base = CGPoint(x: left ? -10 : s.width + 10, y: s.height * (0.2 + 0.12 * Double(i)))
            var g = c
            g.translateBy(x: base.x, y: base.y)
            g.rotate(by: .radians((left ? 0.3 : Double.pi - 0.3) + sin(t * 0.6 + Double(i)) * 0.06))
            var leaf = Path()
            let l = s.width * (0.35 + 0.15 * r(i, 1))
            leaf.move(to: .zero)
            leaf.addQuadCurve(to: CGPoint(x: l, y: 0), control: CGPoint(x: l * 0.5, y: -l * 0.28))
            leaf.addQuadCurve(to: .zero, control: CGPoint(x: l * 0.5, y: l * 0.28))
            g.fill(leaf, with: .color(col.opacity(0.18)))
        }
    }

    // MARK: 夜晚

    static func moonNight(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        stars(&c, s, t, k)
        let m = CGPoint(x: s.width * 0.72, y: s.height * 0.18)
        c.fill(Path(ellipseIn: CGRect(x: m.x - 90, y: m.y - 90, width: 180, height: 180)),
               with: .radialGradient(Gradient(colors: [col.opacity(0.25), .clear]), center: m, startRadius: 20, endRadius: 90))
        c.fill(Path(ellipseIn: CGRect(x: m.x - 26, y: m.y - 26, width: 52, height: 52)), with: .color(Color(jhex: 0xF2EAD0).opacity(0.75)))
    }

    static func stars(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        for i in 0..<40 {
            let a = 0.15 + 0.35 * (0.5 + 0.5 * sin(t * (0.5 + r(i, 3)) + Double(i)))
            let x = r(i, 1) * s.width, y = r(i, 2) * s.height * 0.5
            c.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.6, height: 1.6)), with: .color(.white.opacity(a)))
        }
    }

    static func owlEyes(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        let blink = (t.truncatingRemainder(dividingBy: 5)) < 0.18
        let e = CGPoint(x: s.width * 0.3, y: s.height * 0.62)
        for dx in [-12.0, 12.0] {
            let h = blink ? 1.0 : 9.0
            c.fill(Path(ellipseIn: CGRect(x: e.x + dx - 5, y: e.y - h / 2, width: 10, height: h)), with: .color(Color(jhex: 0xF2D060).opacity(0.7)))
        }
        // 树枝
        var b = Path(); b.move(to: CGPoint(x: 0, y: e.y + 24)); b.addLine(to: CGPoint(x: s.width * 0.55, y: e.y + 30))
        c.stroke(b, with: .color(Color(jhex: 0x3A3020).opacity(0.8)), lineWidth: 5)
    }

    static func mountains(_ c: inout GraphicsContext, _ s: CGSize, _ col: Color) {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: s.height))
        let peaks: [(Double, Double)] = [(0, 0.78), (0.18, 0.62), (0.34, 0.74), (0.55, 0.56), (0.75, 0.72), (0.9, 0.64), (1, 0.7)]
        for (x, y) in peaks { p.addLine(to: CGPoint(x: x * s.width, y: y * s.height)) }
        p.addLine(to: CGPoint(x: s.width, y: s.height)); p.closeSubpath()
        c.fill(p, with: .color(Color(jhex: 0x12141C).opacity(0.9)))
        c.stroke(p, with: .color(col.opacity(0.2)), lineWidth: 1)
    }

    static func houses(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let base = s.height * 0.86
        for i in 0..<6 {
            let w = 40 + 30 * r(i, 1), h = 30 + 30 * r(i, 2)
            let x = Double(i) / 6 * s.width + 6
            var p = Path()
            p.addRect(CGRect(x: x, y: base - h, width: w, height: h))
            p.move(to: CGPoint(x: x - 4, y: base - h)); p.addLine(to: CGPoint(x: x + w / 2, y: base - h - 20)); p.addLine(to: CGPoint(x: x + w + 4, y: base - h))
            c.fill(p, with: .color(Color(jhex: 0x15171E)))
            let on = sin(t * 0.1 + Double(i) * 2) > -0.6
            if on {
                c.fill(Path(CGRect(x: x + w * 0.35, y: base - h * 0.65, width: 10, height: 10)), with: .color(col.opacity(0.55)))
            }
        }
    }

    // MARK: 白天

    static func pastoral(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let sun = CGPoint(x: s.width * 0.2, y: s.height * 0.2)
        c.fill(Path(ellipseIn: CGRect(x: sun.x - 100, y: sun.y - 100, width: 200, height: 200)),
               with: .radialGradient(Gradient(colors: [Color(jhex: 0xF2D08A).opacity(0.22), .clear]), center: sun, startRadius: 10, endRadius: 100))
        for (i, y0) in [0.7, 0.78, 0.86].enumerated() {
            var p = Path()
            p.move(to: CGPoint(x: 0, y: s.height))
            for step in 0...20 {
                let x = Double(step) / 20 * s.width
                p.addLine(to: CGPoint(x: x, y: s.height * y0 + sin(x / s.width * 3 + Double(i) * 2) * 18))
            }
            p.addLine(to: CGPoint(x: s.width, y: s.height)); p.closeSubpath()
            c.fill(p, with: .color(Color(jhex: 0x6E9A5A).opacity(0.08 + 0.05 * Double(i))))
        }
        // 草尖随风轻摆
        var g = Path()
        for i in 0..<Int(40 * k) {
            let x = r(i, 1) * s.width, y = s.height * (0.88 + 0.1 * r(i, 2))
            g.move(to: CGPoint(x: x, y: y)); g.addLine(to: CGPoint(x: x + sin(t * 1.5 + x * 0.05) * 4, y: y - 10 - 8 * r(i, 3)))
        }
        c.stroke(g, with: .color(col.opacity(0.35)), lineWidth: 1)
    }

    static func dust(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        for i in 0..<Int(30 * k) {
            let x = (r(i, 1) * s.width + t * (20 + 40 * r(i, 2))).truncatingRemainder(dividingBy: s.width)
            let y = s.height * (0.7 + 0.25 * r(i, 3)) - sin(t + Double(i)) * 10
            let rr = 2 + 6 * r(i, 4)
            c.fill(Path(ellipseIn: CGRect(x: x - rr, y: y - rr, width: rr * 2, height: rr * 2)), with: .color(col.opacity(0.12)))
        }
    }

    static func crowsFlock(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        var p = Path()
        for i in 0..<Int(8 * k + 2) {
            let v = 24 + 20 * r(i, 1)
            let x = (r(i, 2) * (s.width + 80) + t * v).truncatingRemainder(dividingBy: s.width + 80) - 40
            let y = s.height * (0.15 + 0.25 * r(i, 3)) + sin(t + Double(i)) * 10
            let w = 9 + 4 * r(i, 4), flap = sin(t * 6 + Double(i) * 2) * w * 0.5
            p.move(to: CGPoint(x: x - w, y: y - flap)); p.addLine(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x + w, y: y - flap))
        }
        c.stroke(p, with: .color(Color(jhex: 0x05060A).opacity(0.85)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        c.stroke(p, with: .color(.white.opacity(0.15)), lineWidth: 0.6)
    }

    static func woodpecker(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let x = s.width * 0.7
        c.fill(Path(CGRect(x: x, y: 0, width: 36, height: s.height)), with: .color(Color(jhex: 0x3A2A20).opacity(0.7)))
        // 一阵 6 下，每 3 秒一阵：木屑飞出
        let phase = t.truncatingRemainder(dividingBy: 3)
        if phase < 0.9 {
            let hit = phase.truncatingRemainder(dividingBy: 0.15) / 0.15
            for i in 0..<5 {
                let a = Double.pi + (r(i, Int(t / 0.15)) - 0.5) * 1.6
                let d = hit * 30
                c.fill(Path(CGRect(x: x + cos(a) * d - 1, y: s.height * 0.4 + sin(a) * d - 1, width: 3, height: 3)),
                       with: .color(col.opacity(0.6 * (1 - hit))))
            }
        }
    }

    static func bees(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        for i in 0..<Int(16 * k + 3) {
            let sp = 0.6 + r(i, 1)
            let x = s.width * 0.5 + sin(t * sp + Double(i)) * s.width * 0.3 * r(i, 2) + sin(t * 17 + Double(i)) * 1.5
            let y = s.height * 0.45 + sin(t * sp * 2 + Double(i)) * s.height * 0.15 * r(i, 3)
            c.fill(Path(ellipseIn: CGRect(x: x - 2.5, y: y - 2, width: 5, height: 4)), with: .color(col.opacity(0.75)))
        }
        // 蜂巢六边形
        var hex = Path()
        for j in 0..<6 {
            let a = Double(j) / 6 * 2 * .pi
            let p = CGPoint(x: s.width * 0.5 + cos(a) * 26, y: s.height * 0.82 + sin(a) * 26)
            j == 0 ? hex.move(to: p) : hex.addLine(to: p)
        }
        hex.closeSubpath()
        c.stroke(hex, with: .color(col.opacity(0.35)), lineWidth: 1.5)
    }

    // MARK: 室内

    static func pages(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let cx = s.width / 2, cy = s.height * 0.78, w = 70.0
        c.stroke(Path(CGRect(x: cx - w, y: cy - 40, width: w * 2, height: 80)), with: .color(col.opacity(0.25)), lineWidth: 1)
        let a = (t / 4).truncatingRemainder(dividingBy: 1)   // 4 秒翻一页
        let x = cx + w * cos(a * .pi)
        var p = Path()
        p.move(to: CGPoint(x: cx, y: cy - 40)); p.addQuadCurve(to: CGPoint(x: x, y: cy - 40 - 14 * sin(a * .pi)), control: CGPoint(x: (cx + x) / 2, y: cy - 52))
        p.addLine(to: CGPoint(x: x, y: cy + 40 - 14 * sin(a * .pi))); p.addLine(to: CGPoint(x: cx, y: cy + 40)); p.closeSubpath()
        c.fill(p, with: .color(col.opacity(0.12))); c.stroke(p, with: .color(col.opacity(0.35)), lineWidth: 1)
    }

    static func drum(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color, speed: Double) {
        let center = CGPoint(x: s.width / 2, y: s.height * 0.5), rr = s.width * 0.3
        c.stroke(Path(ellipseIn: CGRect(x: center.x - rr, y: center.y - rr, width: rr * 2, height: rr * 2)), with: .color(col.opacity(0.3)), lineWidth: 3)
        for i in 0..<Int(10 * k + 3) {
            let a = t * speed + Double(i) * 0.7
            let d = rr * (0.4 + 0.5 * r(i, 1))
            let p = CGPoint(x: center.x + cos(a) * d, y: center.y + sin(a) * d)
            c.fill(Path(ellipseIn: CGRect(x: p.x - 8, y: p.y - 5, width: 16, height: 10)), with: .color(col.opacity(0.18)))
        }
    }

    static func lightRays(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        var g = c; g.blendMode = .plusLighter
        for i in 0..<5 {
            let x = s.width * (0.1 + 0.2 * Double(i))
            var ray = Path()
            ray.move(to: CGPoint(x: x, y: 0)); ray.addLine(to: CGPoint(x: x + 30, y: 0))
            ray.addLine(to: CGPoint(x: x + 120, y: s.height)); ray.addLine(to: CGPoint(x: x + 50, y: s.height)); ray.closeSubpath()
            g.fill(ray, with: .color(col.opacity((0.04 + 0.03 * sin(t * 0.3 + Double(i))) * k)))
        }
        // 浮尘
        for i in 0..<20 {
            let x = r(i, 1) * s.width + sin(t * 0.2 + Double(i)) * 10
            let y = (r(i, 2) * s.height - t * 4).truncatingRemainder(dividingBy: s.height)
            c.fill(Path(ellipseIn: CGRect(x: x, y: y < 0 ? y + s.height : y, width: 2, height: 2)), with: .color(col.opacity(0.4)))
        }
    }

    static func carousel(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let center = CGPoint(x: s.width / 2, y: s.height * 0.42)
        for i in 0..<16 {
            let a = t * 0.5 + Double(i) / 16 * 2 * .pi
            let p = CGPoint(x: center.x + cos(a) * s.width * 0.36, y: center.y + sin(a) * 40)
            let front = sin(a) > 0
            let rr = front ? 4.0 : 2.5
            c.fill(Path(ellipseIn: CGRect(x: p.x - rr, y: p.y - rr, width: rr * 2, height: rr * 2)),
                   with: .color((i % 2 == 0 ? col : Color(jhex: 0xF2D08A)).opacity(front ? 0.8 : 0.35)))
        }
    }

    static func blinkLight(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let on = t.truncatingRemainder(dividingBy: 1.2) < 0.5
        let p = CGPoint(x: s.width * 0.8, y: s.height * 0.3)
        c.fill(Path(ellipseIn: CGRect(x: p.x - 40, y: p.y - 40, width: 80, height: 80)),
               with: .radialGradient(Gradient(colors: [col.opacity(on ? 0.35 : 0.05), .clear]), center: p, startRadius: 0, endRadius: 40))
    }

    // MARK: 交通 / 城市

    static func clouds(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        for i in 0..<8 {
            let v = 20 + 30 * r(i, 1)
            let x = s.width + 100 - (r(i, 2) * (s.width + 200) + t * v).truncatingRemainder(dividingBy: s.width + 200)
            let y = s.height * (0.5 + 0.4 * r(i, 3))
            for j in 0..<3 {
                let rr = 30 + 20 * r(i, j + 4)
                c.fill(Path(ellipseIn: CGRect(x: x + Double(j) * 30 - rr, y: y - rr * 0.6, width: rr * 2, height: rr * 1.2)), with: .color(.white.opacity(0.05)))
            }
        }
        // 舷窗
        c.stroke(Path(roundedRect: CGRect(x: s.width * 0.2, y: s.height * 0.18, width: s.width * 0.6, height: s.height * 0.4), cornerRadius: s.width * 0.3),
                 with: .color(.white.opacity(0.1)), lineWidth: 6)
    }

    static func boat(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color, sail: Bool) {
        let x = s.width * 0.5, y = s.height * 0.72 + sin(t * 0.9) * 6
        var g = c
        g.translateBy(x: x, y: y); g.rotate(by: .radians(sin(t * 0.9) * 0.06))
        var hull = Path()
        hull.move(to: CGPoint(x: -50, y: 0)); hull.addLine(to: CGPoint(x: 50, y: 0)); hull.addLine(to: CGPoint(x: 36, y: 16)); hull.addLine(to: CGPoint(x: -36, y: 16)); hull.closeSubpath()
        g.fill(hull, with: .color(Color(jhex: 0x1A1E26).opacity(0.9)))
        if sail {
            var p = Path(); p.move(to: CGPoint(x: 0, y: -4)); p.addLine(to: CGPoint(x: 0, y: -90)); p.addLine(to: CGPoint(x: 40, y: -10)); p.closeSubpath()
            g.fill(p, with: .color(col.opacity(0.3)))
        } else {
            var oar = Path()
            let a = sin(t * 1.6) * 0.5
            oar.move(to: CGPoint(x: -10, y: 2)); oar.addLine(to: CGPoint(x: -60 * cos(a), y: 20 + 20 * sin(a)))
            g.stroke(oar, with: .color(col.opacity(0.5)), lineWidth: 2)
        }
    }

    static func skyline(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let base = s.height * 0.78
        for i in 0..<9 {
            let w = s.width / 9, h = s.height * (0.15 + 0.25 * r(i, 1))
            let x = Double(i) * w
            c.fill(Path(CGRect(x: x + 2, y: base - h, width: w - 4, height: h)), with: .color(Color(jhex: 0x14161C)))
            for j in 0..<6 where r(i * 7 + j, 2) > 0.55 {
                let wy = base - h + 10 + Double(j) * 14
                if wy < base - 6 {
                    let a = 0.25 + 0.2 * sin(t * 0.05 + Double(i * 7 + j))
                    c.fill(Path(CGRect(x: x + w * 0.35, y: wy, width: 5, height: 6)), with: .color(Color(jhex: 0xF2D08A).opacity(a)))
                }
            }
        }
    }

    static func carLights(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, dense: Bool) {
        let n = Int((dense ? 18 : 8) * k + 2)
        for i in 0..<n {
            let right = i % 2 == 0
            let v = (dense ? 160 : 110) * (0.7 + 0.6 * r(i, 1))
            let raw = (r(i, 2) * (s.width + 100) + t * v).truncatingRemainder(dividingBy: s.width + 100) - 50
            let x = right ? raw : s.width - raw
            let y = s.height * (right ? 0.86 : 0.82)
            let color = right ? Color(jhex: 0xF0E0B0) : Color(jhex: 0xE05A4A)
            c.fill(Path(roundedRect: CGRect(x: x - 14, y: y - 2, width: 28, height: 4), cornerRadius: 2), with: .color(color.opacity(0.6)))
        }
    }

    static func fireworks(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double) {
        var g = c; g.blendMode = .plusLighter
        let colors = [0xE890B0, 0xF2D08A, 0x8AC0F0, 0x9BE0A8]
        for b in 0..<3 {
            let period = 3.0 + Double(b)
            let cycle = Int(t / period + Double(b) * 0.33)
            let a = (t / period + Double(b) * 0.33).truncatingRemainder(dividingBy: 1)
            let center = CGPoint(x: s.width * (0.2 + 0.6 * r(cycle, b)), y: s.height * (0.15 + 0.3 * r(cycle, b + 9)))
            let col = Color(jhex: UInt32(colors[(cycle + b) % colors.count]))
            for i in 0..<24 {
                let ang = Double(i) / 24 * 2 * .pi
                let d = a * 90
                let p = CGPoint(x: center.x + cos(ang) * d, y: center.y + sin(ang) * d + a * a * 30)
                g.fill(Path(ellipseIn: CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3)), with: .color(col.opacity((1 - a) * 0.8 * k)))
            }
        }
    }

    // MARK: 物品

    static func pendulum(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let pivot = CGPoint(x: s.width / 2, y: s.height * 0.3)
        let a = sin(t * .pi) * 0.35            // 一秒一摆，对上滴答
        let end = CGPoint(x: pivot.x + sin(a) * 180, y: pivot.y + cos(a) * 180)
        var p = Path(); p.move(to: pivot); p.addLine(to: end)
        c.stroke(p, with: .color(col.opacity(0.4)), lineWidth: 1.5)
        c.fill(Path(ellipseIn: CGRect(x: end.x - 18, y: end.y - 18, width: 36, height: 36)), with: .color(col.opacity(0.35)))
        c.stroke(Path(ellipseIn: CGRect(x: pivot.x - 60, y: pivot.y - 150, width: 120, height: 120)), with: .color(col.opacity(0.25)), lineWidth: 2)
    }

    static func chimes(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let top = s.height * 0.12
        var bar = Path(); bar.move(to: CGPoint(x: s.width * 0.25, y: top)); bar.addLine(to: CGPoint(x: s.width * 0.75, y: top))
        c.stroke(bar, with: .color(col.opacity(0.35)), lineWidth: 2)
        for i in 0..<6 {
            let x = s.width * (0.28 + 0.088 * Double(i))
            let len = 90 + 30 * Double(i % 3)
            let a = sin(t * 1.2 + Double(i)) * 0.12
            var p = Path()
            p.move(to: CGPoint(x: x, y: top)); p.addLine(to: CGPoint(x: x + sin(a) * 30, y: top + 30))
            c.stroke(p, with: .color(col.opacity(0.25)), lineWidth: 0.8)
            c.fill(Path(roundedRect: CGRect(x: x + sin(a) * 30 - 3, y: top + 30, width: 6, height: len), cornerRadius: 3), with: .color(col.opacity(0.35)))
        }
    }

    static func keys(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color, rate: Double) {
        let cols = 10, rows = 4, kw = (s.width - 48) / Double(cols)
        let lit = Int(t * rate)
        for rI in 0..<rows {
            for cI in 0..<cols {
                let i = rI * cols + cI
                let on = Int(r(lit, 1) * 40) == i || Int(r(lit - 1, 1) * 40) == i
                let rect = CGRect(x: 24 + Double(cI) * kw + 2, y: s.height * 0.62 + Double(rI) * (kw + 4), width: kw - 4, height: kw - 4)
                c.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(col.opacity(on ? 0.5 : 0.08)))
            }
        }
    }

    static func vinyl(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let center = CGPoint(x: s.width / 2, y: s.height * 0.42), rr = s.width * 0.34
        c.fill(Path(ellipseIn: CGRect(x: center.x - rr, y: center.y - rr, width: rr * 2, height: rr * 2)), with: .color(Color(jhex: 0x0A0A0C).opacity(0.85)))
        for j in 1..<8 {
            let q = rr * (0.4 + 0.08 * Double(j))
            c.stroke(Path(ellipseIn: CGRect(x: center.x - q, y: center.y - q, width: q * 2, height: q * 2)), with: .color(.white.opacity(0.05)), lineWidth: 0.6)
        }
        // 旋转高光（33 转 ≈ 1.8 秒一圈）
        var g = c; g.translateBy(x: center.x, y: center.y); g.rotate(by: .radians(t * 2 * .pi / 1.8))
        var hl = Path(); hl.move(to: .zero); hl.addArc(center: .zero, radius: rr, startAngle: .degrees(-10), endAngle: .degrees(10), clockwise: false); hl.closeSubpath()
        g.fill(hl, with: .color(.white.opacity(0.06)))
        c.fill(Path(ellipseIn: CGRect(x: center.x - 26, y: center.y - 26, width: 52, height: 52)), with: .color(col.opacity(0.6)))
    }

    static func radioWave(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        var p = Path()
        let y0 = s.height * 0.5
        for step in 0...80 {
            let x = Double(step) / 80 * s.width
            let noise = (r(step, Int(t * 12)) - 0.5) * 30 * (0.5 + 0.5 * sin(t * 0.7))
            let y = y0 + sin(x * 0.05 + t * 4) * 20 + noise
            step == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
        }
        c.stroke(p, with: .color(col.opacity(0.4)), lineWidth: 1.2)
        // 调频指针
        let nx = s.width * (0.5 + 0.4 * sin(t * 0.3))
        var needle = Path(); needle.move(to: CGPoint(x: nx, y: y0 + 60)); needle.addLine(to: CGPoint(x: nx, y: y0 + 90))
        c.stroke(needle, with: .color(Color(jhex: 0xE05A4A).opacity(0.7)), lineWidth: 2)
    }

    static func projector(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let flick = 0.85 + 0.15 * r(Int(t * 18), 3)
        var beam = Path()
        beam.move(to: CGPoint(x: s.width * 0.5 - 6, y: s.height * 0.85)); beam.addLine(to: CGPoint(x: s.width * 0.5 + 6, y: s.height * 0.85))
        beam.addLine(to: CGPoint(x: s.width * 0.9, y: s.height * 0.15)); beam.addLine(to: CGPoint(x: s.width * 0.1, y: s.height * 0.15)); beam.closeSubpath()
        c.fill(beam, with: .linearGradient(Gradient(colors: [col.opacity(0.18 * flick), col.opacity(0.03)]),
                                           startPoint: CGPoint(x: 0, y: s.height * 0.85), endPoint: CGPoint(x: 0, y: s.height * 0.15)))
        // 每 5 秒换一张幻灯片：亮框闪一下
        let a = t.truncatingRemainder(dividingBy: 5)
        c.stroke(Path(CGRect(x: s.width * 0.12, y: s.height * 0.06, width: s.width * 0.76, height: s.height * 0.2)),
                 with: .color(col.opacity(a < 0.3 ? 0.1 : 0.35 * flick)), lineWidth: 2)
    }

    static func morse(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color) {
        let y = s.height * 0.5
        var x = s.width - (t * 60).truncatingRemainder(dividingBy: 40)
        var i = Int(t * 60 / 40)
        while x > -40 {
            let dash = r(i, 1) > 0.5
            let w = dash ? 22.0 : 7.0
            c.fill(Path(roundedRect: CGRect(x: x - w, y: y - 3.5, width: w, height: 7), cornerRadius: 3.5), with: .color(col.opacity(0.5)))
            x -= 40; i -= 1
        }
        let on = r(Int(t * 6), 4) > 0.5
        c.fill(Path(ellipseIn: CGRect(x: s.width / 2 - 30, y: y + 50, width: 60, height: 60)),
               with: .radialGradient(Gradient(colors: [col.opacity(on ? 0.4 : 0.05), .clear]), center: CGPoint(x: s.width / 2, y: y + 80), startRadius: 0, endRadius: 30))
    }

    /// 双耳节拍：两组同心波从左右两侧扩散，在中间交汇
    static func pulse(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ col: Color, hz: Double) {
        for side in [0.25, 0.75] {
            let center = CGPoint(x: s.width * side, y: s.height * 0.45)
            for j in 0..<4 {
                let a = (t * hz + Double(j) / 4).truncatingRemainder(dividingBy: 1)
                let rr = 10 + a * s.width * 0.45
                c.stroke(Path(ellipseIn: CGRect(x: center.x - rr, y: center.y - rr, width: rr * 2, height: rr * 2)),
                         with: .color(col.opacity(0.28 * (1 - a) * k)), lineWidth: 1.2)
            }
        }
    }
}
