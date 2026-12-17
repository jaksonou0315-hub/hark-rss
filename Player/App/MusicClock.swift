import SwiftUI
import Combine

// MARK: - 播放进度（1.23.28）
// 进度单独一个 ObservableObject。规则（锁定，不要改回去）：
// 1. 带长按菜单（contextMenu / Menu）的页面不能观察 MusicClock，也不能观察任何每秒都在变的东西。
// 2. 要显示进度、时间、当前歌词的地方，用 MusicClockView 包住那一小块，只让那一小块跟着重绘。
// 3. MusicResume 的定时保存（每 5 秒）用 quiet，不通知界面。
//
// 歌词时钟隔离：elapsed 的高频变化只发布给 progress 子对象（MusicClockView 观察它，
// 进度条 / 时间照常 0.25s 更新）；MusicClock 本体只在「当前歌词行」变化时才发
// objectWillChange。直接观察 MusicClock.shared 的歌词页因此只在换行时重算一次，
// 不再每 0.25s 整页重算、重建行序字典、逐行重算 blur；逐字歌词走 liveTime 插值，不受影响。
// 没有歌词时（有声书文字稿 / 播客章节同样直接观察本体的高亮）退回旧行为：每次变化都发布，
// 保证那些页面照常跟随；无时间轴歌词则永不发布（当前行恒为 nil，本来就不用重算）。

/// 高频进度（0.25s 一跳）：只有 MusicClockView 观察。
/// 顶层类型（不嵌套在 @MainActor 的 MusicClock 里，避免隔离继承推断问题，318 保守改法）
final class MusicClockProgress: ObservableObject {
    @Published var elapsed: Double = 0
}

@MainActor
final class MusicClock: ObservableObject {
    static let shared = MusicClock()
    let progress = MusicClockProgress()

    var elapsed: Double {
        get { progress.elapsed }
        set {
            guard progress.elapsed != newValue else { return }
            progress.elapsed = newValue
            guard lyricMode else { objectWillChange.send(); return }
            let k = lineIndex(at: newValue)
            if k != lineKey {
                lineKey = k
                objectWillChange.send()
            }
        }
    }

    /// 当前曲目有歌词时为 true（此时本体只在换行时发布）
    private var lyricMode = false
    /// 同步歌词每行的时间（升序，和 lyricIndex 的假设一致）
    private var lineTimes: [Double] = []
    /// 当前行在 lineTimes 里的下标（-1 = 还没到第一行 / 无时间轴）
    private var lineKey = -1

    /// 歌词换了就登记（MusicPlayer.lyrics 的 didSet 调用）。
    /// hasLyrics = false 时退回每次发布；有歌词但无时间轴时 lineTimes 为空、永不发布。
    func setLyricTimes(_ times: [Double], hasLyrics: Bool) {
        let clean = times.filter { $0.isFinite }
        guard hasLyrics != lyricMode || clean != lineTimes else { return }
        lyricMode = hasLyrics
        lineTimes = clean
        lineKey = lineIndex(at: progress.elapsed)
        objectWillChange.send()
    }

    /// 最后一行时间 <= t + 0.2 的下标（二分，和 MusicPlayer.lyricIndex 同一判定）
    private func lineIndex(at t: Double) -> Int {
        var lo = 0, hi = lineTimes.count - 1, ans = -1
        while lo <= hi {
            let m = (lo + hi) / 2
            if lineTimes[m] <= t + 0.2 { ans = m; lo = m + 1 } else { hi = m - 1 }
        }
        return ans
    }
}

/// 只让这一小块跟着播放进度重绘
struct MusicClockView<Content: View>: View {
    @ObservedObject private var progress = MusicClock.shared.progress
    @ViewBuilder var content: (Double) -> Content
    var body: some View { content(progress.elapsed) }
}
