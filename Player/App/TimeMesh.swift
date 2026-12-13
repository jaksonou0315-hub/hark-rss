import SwiftUI

/// 1.23.135 全 App 公用背景：动态 Mesh 渐变，按本地时间分四个时段（清晨 / 白天 / 傍晚 / 深夜），切换时慢慢过渡。
/// 省电：约 12 fps；App 不在前台、全屏播放视频、开「减弱动态效果」时静止。上面压 30% 深色遮罩保证文字可读。
enum TimeMeshPalette {
    static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
    static let morning: [UInt32] = [0x2E2347, 0xE9825A, 0xF2B872, 0x6A4C93]
    static let day: [UInt32]     = [0x16244F, 0x2F6FE0, 0x6D3FD6, 0x1BB5D0]
    static let evening: [UInt32] = [0x3A1436, 0xC2185B, 0x7B1FA2, 0xFF6F43]
    static let night: [UInt32]   = [0x07070F, 0x1C1240, 0x3A0F44, 0x0E2C3C]
    static func palette(hour: Int) -> [UInt32] {
        switch hour { case 6..<10: morning; case 10..<16: day; case 16..<20: evening; default: night }
    }
    static func current(_ d: Date = Date()) -> [Color] {
        palette(hour: Calendar.current.component(.hour, from: d)).map(hex)
    }
}

final class TimeMeshPause: ObservableObject {
    static let shared = TimeMeshPause()
    /// 视频播放器全屏时设为 true
    @Published var videoFullscreen = false
    /// 1.23.163 季菜单打开期间暂停背景动画（保险，菜单本身已与重绘隔离）；40 秒保底自动恢复
    @Published var menuOpen = false
    private var gen = 0
    func menu(_ open: Bool) {
        guard menuOpen != open else { return }
        menuOpen = open; gen &+= 1
        if open { let g = gen; DispatchQueue.main.asyncAfter(deadline: .now() + 40) { if self.gen == g { self.menuOpen = false } } }
    }
}

struct TimeMeshBackground: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduce
    @ObservedObject private var pause = TimeMeshPause.shared
    @State private var colors = TimeMeshPalette.current()
    private let clock = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var paused: Bool { reduce || phase != .active || pause.videoFullscreen }

    /// 1.23.252 用户：去掉动态背景（影视/音乐/阅读/设置全部）→ 固定深色底，不再跑动画和随时间换色
    var body: some View {
        HomeStyle.bg.ignoresSafeArea().allowsHitTesting(false)
    }

    var oldBody: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: paused || pause.menuOpen)) { tl in
            mesh(t: paused ? 0 : tl.date.timeIntervalSinceReferenceDate)
        }
        .overlay(Color.black.opacity(0.28))
        .overlay(AmbientLight())
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onReceive(clock) { _ in
            let c = TimeMeshPalette.current()
            if c != colors { withAnimation(.easeInOut(duration: 8)) { colors = c } }
        }
        .onChange(of: phase) { _, p in if p == .active { withAnimation(.easeInOut(duration: 2)) { colors = TimeMeshPalette.current() } } }
    }

    /// 1.23.145 更柔：4×4 网格、更慢的漂移（约 60–90 秒一圈）、再整体轻微模糊，消除色块边界
    private func mesh(t: Double) -> some View {
        let c = colors
        func s(_ k: Double, _ a: Double) -> Float { Float(sin(t * k + a) * 0.09) }
        let a: Float = 1.0 / 3, b: Float = 2.0 / 3
        let pts: [SIMD2<Float>] = [
            [0, 0], [a + s(0.07, 0), 0], [b + s(0.06, 1), 0], [1, 0],
            [0, a + s(0.05, 2)], [a + s(0.08, 3), a + s(0.06, 4)], [b + s(0.07, 5), a + s(0.09, 6)], [1, a + s(0.06, 7)],
            [0, b + s(0.07, 8)], [a + s(0.06, 9), b + s(0.08, 10)], [b + s(0.09, 11), b + s(0.05, 12)], [1, b + s(0.08, 13)],
            [0, 1], [a + s(0.05, 14), 1], [b + s(0.07, 15), 1], [1, 1]
        ]
        return MeshGradient(width: 4, height: 4, points: pts,
                            colors: [c[0], c[1], c[3], c[0],
                                     c[3], c[2], c[1], c[3],
                                     c[1], c[3], c[2], c[1],
                                     c[0], c[3], c[1], c[0]],
                            smoothsColors: true)
            .blur(radius: 24, opaque: true)
            .scaleEffect(1.1)
    }
}

/// 1.23.145 统一环境光：所有页面同一个光源（左上方、偏蓝青的柔光），切页面时光影一致
struct AmbientLight: View {
    static let glow = Color(red: 0.45, green: 0.85, blue: 0.95)
    var body: some View {
        ZStack {
            RadialGradient(colors: [Self.glow.opacity(0.16), .clear], center: UnitPoint(x: 0.18, y: -0.05), startRadius: 0, endRadius: 620)
            LinearGradient(colors: [.white.opacity(0.05), .clear, .black.opacity(0.18)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea().allowsHitTesting(false)
    }
}
