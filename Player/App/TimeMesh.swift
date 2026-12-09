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
}

struct TimeMeshBackground: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduce
    @ObservedObject private var pause = TimeMeshPause.shared
    @State private var colors = TimeMeshPalette.current()
    private let clock = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var paused: Bool { reduce || phase != .active || pause.videoFullscreen }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: paused)) { tl in
            mesh(t: paused ? 0 : tl.date.timeIntervalSinceReferenceDate)
        }
        .overlay(Color.black.opacity(0.30))
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onReceive(clock) { _ in
            let c = TimeMeshPalette.current()
            if c != colors { withAnimation(.easeInOut(duration: 8)) { colors = c } }
        }
        .onChange(of: phase) { _, p in if p == .active { withAnimation(.easeInOut(duration: 2)) { colors = TimeMeshPalette.current() } } }
    }

    private func mesh(t: Double) -> some View {
        let c = colors
        func s(_ k: Double, _ a: Double) -> Float { Float(sin(t * k + a) * 0.12) }
        let pts: [SIMD2<Float>] = [
            [0, 0], [0.5 + s(0.11, 0), 0], [1, 0],
            [0, 0.5 + s(0.09, 1)], [0.5 + s(0.13, 2), 0.5 + s(0.10, 3)], [1, 0.5 + s(0.08, 4)],
            [0, 1], [0.5 + s(0.12, 5), 1], [1, 1]
        ]
        return MeshGradient(width: 3, height: 3, points: pts,
                            colors: [c[0], c[1], c[0],
                                     c[3], c[2], c[1],
                                     c[0], c[3], c[0]],
                            smoothsColors: true)
    }
}
