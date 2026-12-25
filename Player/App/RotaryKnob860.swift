import SwiftUI

// 860 RotaryKnob 兼容件（自实现）：用户 RadioNowPlayingView 完整版依赖的
// RotaryKnob.swift（SwiftUI Blocks，MIT）未随包发送，这里按其调用口径自实现
// RotaryKnobLogic / RotaryKnobTicks / RotaryKnobPointer，不留缺失引用。
// 旋钮行程常规 -135°..135°（0° = 正上方，顺时针为正）。

enum RotaryKnobLogic {
    /// 行程半角（度）
    static let sweep860: Double = 135

    /// 值 → 指针角度（度，-135..135）
    static func angle(for value: Double, in range: ClosedRange<Double>) -> Double {
        let span: Double = range.upperBound - range.lowerBound
        guard span > 0 else { return -sweep860 }
        let t: Double = min(max((value - range.lowerBound) / span, 0), 1)
        return -sweep860 + t * sweep860 * 2
    }

    /// 手指位置 → 角度（度，0 = 正上方，顺时针正）；太靠近圆心返回 nil 防抖
    static func angle(of point: CGPoint, in size: CGSize) -> Double? {
        let dx: Double = Double(point.x - size.width / 2)
        let dy: Double = Double(point.y - size.height / 2)
        guard hypot(dx, dy) > 10 else { return nil }
        return atan2(dx, -dy) * 180 / .pi
    }

    /// 在起始角上累加手指转过的角度（跨 ±180° 归一化，不跳变）
    static func turned(_ start: Double, from: Double, to: Double) -> Double {
        var delta: Double = to - from
        while delta > 180 { delta -= 360 }
        while delta < -180 { delta += 360 }
        return start + delta
    }

    /// 角度 → 值（夹在行程内）；step 非 nil 时吸附到步进
    static func value(atAngle angle: Double, in range: ClosedRange<Double>, step: Double?) -> Double {
        let clamped: Double = min(max(angle, -sweep860), sweep860)
        let t: Double = (clamped + sweep860) / (sweep860 * 2)
        var v: Double = range.lowerBound + t * (range.upperBound - range.lowerBound)
        if let step, step > 0 {
            v = (v / step).rounded() * step
        }
        return min(max(v, range.lowerBound), range.upperBound)
    }
}

/// 刻度线：默认沿 -135°..135° 行程弧分布；fullCircle860 = 整圈（黄铜面滚花用）
struct RotaryKnobTicks: Shape {
    var count: Int
    var length: CGFloat
    var fullCircle860: Bool = false

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let n: Int = max(count, 1)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let rOut: CGFloat = min(rect.width, rect.height) / 2
        let rIn: CGFloat = max(rOut - length, 0)
        for i in 0..<n {
            let deg: Double
            if fullCircle860 {
                deg = Double(i) / Double(n) * 360
            } else if n == 1 {
                deg = 0
            } else {
                deg = -RotaryKnobLogic.sweep860
                    + Double(i) / Double(n - 1) * RotaryKnobLogic.sweep860 * 2
            }
            let rad: Double = deg * .pi / 180
            let sx: CGFloat = CGFloat(sin(rad))
            let sy: CGFloat = CGFloat(-cos(rad))
            p.move(to: CGPoint(x: center.x + sx * rIn, y: center.y + sy * rIn))
            p.addLine(to: CGPoint(x: center.x + sx * rOut, y: center.y + sy * rOut))
        }
        return p
    }
}

/// 指针线：沿 angle 方向、贴外缘向内 length 长
struct RotaryKnobPointer: Shape {
    var angle: Double
    var length: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let rOut: CGFloat = min(rect.width, rect.height) / 2
        let rIn: CGFloat = max(rOut - length, 0)
        let rad: Double = angle * .pi / 180
        let sx: CGFloat = CGFloat(sin(rad))
        let sy: CGFloat = CGFloat(-cos(rad))
        p.move(to: CGPoint(x: center.x + sx * rIn, y: center.y + sy * rIn))
        p.addLine(to: CGPoint(x: center.x + sx * rOut, y: center.y + sy * rOut))
        return p
    }
}
