import SwiftUI

/// 背景暂停开关（API 兼容保留）：原全 App 海军蓝公用背景零引用已删，
/// 只剩详情季菜单/播放器全屏的暂停标记调用方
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
