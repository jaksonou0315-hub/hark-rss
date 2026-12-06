import SwiftUI

// MARK: - 播放进度（1.23.28）
// 进度单独一个 ObservableObject。规则（锁定，不要改回去）：
// 1. 带长按菜单（contextMenu / Menu）的页面不能观察 MusicClock，也不能观察任何每秒都在变的东西。
// 2. 要显示进度、时间、当前歌词的地方，用 MusicClockView 包住那一小块，只让那一小块跟着重绘。
// 3. MusicResume 的定时保存（每 5 秒）用 quiet，不通知界面。

@MainActor
final class MusicClock: ObservableObject {
    static let shared = MusicClock()
    @Published var elapsed: Double = 0
}

/// 只让这一小块跟着播放进度重绘
struct MusicClockView<Content: View>: View {
    @ObservedObject private var clock = MusicClock.shared
    @ViewBuilder var content: (Double) -> Content
    var body: some View { content(clock.elapsed) }
}
