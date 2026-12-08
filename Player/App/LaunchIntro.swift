import SwiftUI

/// 1.23.74 启动动画：几个小点从屏幕外跳进中间，转圈收拢成图标，片库首页准备好后放大淡出。
/// 只在冷启动显示一次；最多等 6 秒，不会挡住主页。
struct LaunchIntro: View {
    @ObservedObject var library: LibraryStore
    var done: () -> Void
    @State private var start = Date()
    @State private var leaving = false

    private let n = 6
    private let colors: [Color] = [
        Color(red: 0.98, green: 0.58, blue: 0.10), Color(red: 0.20, green: 0.33, blue: 0.58),
        Color(red: 0.95, green: 0.95, blue: 0.97), Color(red: 0.98, green: 0.58, blue: 0.10),
        Color(red: 0.20, green: 0.33, blue: 0.58), Color(red: 0.95, green: 0.95, blue: 0.97)]
    private let tIn = 0.9, tSpin = 1.0, tMerge = 0.45
    private var iconAt: Double { tIn + tSpin }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let c = CGPoint(x: w / 2, y: h / 2)
            TimelineView(.animation) { tl in
                let t = tl.date.timeIntervalSince(start)
                ZStack {
                    Color("LaunchBG").ignoresSafeArea()
                    ForEach(0..<n, id: \.self) { i in
                        let p = dot(i, t, w, h, c)
                        Circle().fill(colors[i])
                            .frame(width: 22, height: 22)
                            .shadow(color: colors[i].opacity(0.8), radius: 10)
                            .position(p.0)
                            .opacity(p.1)
                    }
                    if t >= iconAt {
                        let u = min(1, (t - iconAt) / tMerge)
                        Image("LaunchLogo").resizable().frame(width: 120, height: 120)
                            .scaleEffect(backOut(u))
                            .opacity(min(1, u * 1.5))
                            .shadow(color: Color.orange.opacity(0.35 * u), radius: 24)
                            .position(c)
                    }
                }
                .onChange(of: t >= iconAt + tMerge + 0.25) { ready in if ready { tryLeave() } }
            }
        }
        .ignoresSafeArea()
        .scaleEffect(leaving ? 2.2 : 1)
        .opacity(leaving ? 0 : 1)
        .onChange(of: library.loaded) { _ in tryLeave() }
        .onChange(of: library.preview) { _ in tryLeave() }
        .task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            leave()
        }
    }

    private func tryLeave() {
        guard Date().timeIntervalSince(start) >= iconAt + tMerge + 0.25 else { return }
        guard library.loaded || library.preview else { return }
        leave()
    }
    private func leave() {
        guard !leaving else { return }
        withAnimation(.easeIn(duration: 0.5)) { leaving = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { done() }
    }

    private func ease(_ x: Double) -> Double { let t = max(0, min(1, x)); return t * t * (3 - 2 * t) }
    private func backOut(_ x: Double) -> Double { let t = max(0, min(1, x)), k = 1.7; return 1 + (k + 1) * pow(t - 1, 3) + k * pow(t - 1, 2) }

    /// 返回小点位置和透明度
    private func dot(_ i: Int, _ t: Double, _ w: CGFloat, _ h: CGFloat, _ c: CGPoint) -> (CGPoint, Double) {
        let r0 = 70.0
        let starts: [CGPoint] = [CGPoint(x: -40, y: h * 0.18), CGPoint(x: w + 40, y: h * 0.26), CGPoint(x: -40, y: h * 0.78),
                                 CGPoint(x: w + 40, y: h * 0.86), CGPoint(x: w * 0.3, y: -40), CGPoint(x: w * 0.7, y: h + 40)]
        let base = 2 * Double.pi * Double(i) / Double(n)
        if t < tIn {
            let u = (t - Double(i) * 0.06) / (tIn - 0.3)
            let p = ease(u)
            let tx = c.x + r0 * cos(base), ty = c.y + r0 * sin(base)
            let s = starts[i]
            let hop = abs(sin(Double.pi * 3 * max(0, min(1, u)))) * 50 * (1 - p)
            return (CGPoint(x: s.x + (tx - s.x) * p, y: s.y + (ty - s.y) * p - hop), 1)
        }
        let u = (t - tIn) / (tSpin + tMerge)
        let rad = r0 * (1 - ease(u)), rot = 2 * Double.pi * 1.6 * ease(u)
        let a = t < iconAt ? 1 : 1 - ease((t - iconAt) / tMerge)
        return (CGPoint(x: c.x + rad * cos(base + rot), y: c.y + rad * sin(base + rot)), a)
    }
}
