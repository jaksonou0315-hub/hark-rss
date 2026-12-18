import SwiftUI

/// 1.23.447 全 App 公用背景：中性深海军蓝（#171937 → 更深海军蓝）+ 极淡白晕。
/// 原按时段换色的动态 Mesh 极光色板/动画已全删（旧 oldBody 死代码一并清），不再有任何极光色残留
final class TimeMeshPause: ObservableObject {
    static let shared = TimeMeshPause()
    /// 视频播放器全屏时设为 true（API 兼容保留，静态背景不读）
    @Published var videoFullscreen = false
    /// 季菜单打开期间暂停背景动画（API 兼容保留，静态背景不读）；40 秒保底自动恢复
    @Published var menuOpen = false
    private var gen = 0
    func menu(_ open: Bool) {
        guard menuOpen != open else { return }
        menuOpen = open; gen &+= 1
        if open { let g = gen; DispatchQueue.main.asyncAfter(deadline: .now() + 40) { if self.gen == g { self.menuOpen = false } } }
    }
}

struct TimeMeshBackground: View {
    var body: some View {
        MusicNavyBackdrop().ignoresSafeArea()
    }
}

/// 1.23.447 统一环境光：极淡白晕（原蓝青色 glow 已改白，GlassPane 等调用方自动中性）
struct AmbientLight: View {
    static let glow = Color.white
    var body: some View {
        ZStack {
            RadialGradient(colors: [Self.glow.opacity(0.08), .clear], center: UnitPoint(x: 0.18, y: -0.05), startRadius: 0, endRadius: 620)
            LinearGradient(colors: [.white.opacity(0.03), .clear, .black.opacity(0.18)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea().allowsHitTesting(false)
    }
}
