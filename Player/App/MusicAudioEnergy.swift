import Foundation

// MARK: - 极光背景音频能量（1.23.292，借鉴 CinematicMusicApp v5/v9/v11 的 audioEnergy）
//
// v11 的 DynamicAlbumBackground 预留了 audioEnergy 参数，v5/v9 用 vDSP FFT 输出低/中/高频能量。
// HarkPlayer 这边先把接口和调制做对：极光光晕按低/中/高三段能量轻微呼吸（透明度/半径小幅调制）。
//
// 为什么这一版没挂 MTAudioProcessingTap 读真实 PCM（安全红线：绝不能影响播放本身）：
// 1. tap 必须挂在 AVPlayerItem.audioMix 的 inputParameters 上，而现有 applyMix 在没有
//    ReplayGain 衰减 / 淡入淡出时直接把 audioMix 置 nil；为了 tap 就得给每一首歌都建 audioMix，
//    这会改变系统渲染路径，杜比 E-AC3 / 空间音频（多声道与立体声空间化）可能被降级或失效。
// 2. 预加载 item、CUE 续播（continueCue 重新 applyMix）、切歌、MPV/VLC 引擎都要分别处理 tap 的
//    挂载与释放；tap 回调在音频实时线程，缓冲格式（声道数/交织/Float32）随源变化，
//    处理错了就是无声或崩溃。当前环境无 Xcode、无真机，无法验证这些路径。
// 所以本版走保守路：播放状态驱动的模拟能量（多正弦叠加 + 轻脉冲，幅度克制、不闪烁），
// 同时留好 ingest 接口——将来真机验证 tap 安全后，FFT 处理器（参考 v9 AudioFFTProcessor
// 预分配缓冲）算出的低/中/高能量直接喂进来即可，背景侧不用再改。
// 真机验证 tap 需要：立体声 AAC/MP3、E-AC3 杜比、空间音频开/关、淡入淡出开/关、
// 预加载无缝切歌、CUE 续播、锁屏/后台各听一遍，确认音量、声道、空间感与无缝都不受影响。

/// 低 / 中 / 高三段能量（0...1）
struct MusicAudioBands {
    var low: Double = 0
    var mid: Double = 0
    var high: Double = 0
    var overall: Double { (low + mid + high) / 3 }
}

/// 能量汇聚点：将来 tap/FFT 从音频线程喂真实能量；没有真实能量时用播放状态模拟。
/// 线程安全（NSLock），读取方是极光 Canvas 的 15fps TimelineView，天然节流到约 15Hz。
final class MusicAudioEnergy: @unchecked Sendable {
    static let shared = MusicAudioEnergy()

    private let lock = NSLock()
    private var tapped = MusicAudioBands()
    private var lastIngest = Date.distantPast

    private init() {}

    /// 真实能量入口（预留给 MTAudioProcessingTap + FFT）：可在音频线程调用，
    /// 内部做 attack 快 / decay 慢的平滑，避免光晕抖动。值会被钳到 0...1。
    func ingest(low: Double, mid: Double, high: Double) {
        let now = Date()
        lock.lock()
        defer { lock.unlock() }
        let dt = min(max(now.timeIntervalSince(lastIngest), 0.001), 0.25)
        // 约 12Hz 等效平滑：上升跟得上节拍，下降拖一点尾巴
        func smooth(_ old: Double, _ new: Double) -> Double {
            let target = min(max(new, 0), 1)
            let rate = target > old ? 14.0 : 4.5
            let a = 1 - exp(-rate * dt)
            return old + (target - old) * a
        }
        tapped = MusicAudioBands(low: smooth(tapped.low, low),
                                 mid: smooth(tapped.mid, mid),
                                 high: smooth(tapped.high, high))
        lastIngest = now
    }

    /// 当前该用的能量：真实能量新鲜（0.6s 内有喂入）就用真实的；
    /// 否则播放中用模拟呼吸，暂停/减弱动态效果时归零。envelope 是播放开关的渐变包络（0...1）。
    func bands(at date: Date, playing: Bool, envelope: Double, reduceMotion: Bool) -> MusicAudioBands {
        if reduceMotion || envelope <= 0.001 { return MusicAudioBands() }
        lock.lock()
        let fresh = playing && date.timeIntervalSince(lastIngest) < 0.6
        let real = tapped
        lock.unlock()
        let b = fresh ? real : Self.simulated(at: date)
        let e = min(max(envelope, 0), 1)
        return MusicAudioBands(low: b.low * e, mid: b.mid * e, high: b.high * e)
    }

    /// 模拟能量：几条互质周期的正弦叠加 + 一点节拍脉冲，整体在 0.2...0.8 间缓慢起伏，
    /// 像呼吸而不是闪烁。各段相位错开，四道光晕不会同涨同落。
    private static func simulated(at date: Date) -> MusicAudioBands {
        let t = date.timeIntervalSinceReferenceDate
        func wave(_ a: Double, _ b: Double, _ phase: Double) -> Double {
            let v = 0.5 + 0.30 * sin(t * 2 * Double.pi / a + phase)
                + 0.20 * sin(t * 2 * Double.pi / b + phase * 1.7)
            return min(max(v, 0), 1)
        }
        // 低频带一点约 114 BPM 的轻脉冲，幅度小，只让主光晕微微一胀
        let pulse = pow(max(sin(t * 2 * Double.pi * 1.9), 0), 3) * 0.22
        return MusicAudioBands(
            low: min(wave(6.3, 2.9, 0) * 0.85 + pulse, 1),
            mid: wave(4.7, 3.7, 2.1),
            high: wave(3.9, 5.3, 4.2) * 0.8)
    }
}
