import Foundation
import AVFoundation
import MediaPlayer

/// 1.23.199 全局「当前播放者」：视频 / 音乐（含有声书、播客、电台）/ 朗读三者同时只有一个占有
/// 音频会话、锁屏遥控和 Now Playing。谁开始播放谁 claim，别的自动暂停；遥控只交给当前播放者；
/// 结束时 release，延迟一下再 setActive(false, .notifyOthersOnDeactivation) 把声音还给别的 App。
@MainActor
final class PlaybackFocus {
    enum Owner { case none, music, video, speech, live }   // 818 直播独立 owner，与音乐/视频/朗读互斥
    static let shared = PlaybackFocus()
    private(set) var owner: Owner = .none
    /// 当前占有的视频实例（换集时旧播放器的 stop 可能晚于新播放器 start，按实例判断）
    private var videoToken: ObjectIdentifier?
    private weak var video: PlayerController?
    private weak var live: LiveEngine816?   // 818 当前直播引擎（遥控/中断/让位都走它）
    private var releaseWork: DispatchWorkItem?
    /// 中断（来电、闹钟）开始时谁在放；结束后只恢复它
    private var interrupted: Owner = .none

    private init() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let resume = (n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map {
                AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } ?? false
            MainActor.assumeIsolated { PlaybackFocus.shared.interruption(began: type == .began, shouldResume: resume) }
        }
        setupVideoCommands()
    }

    func allows(_ o: Owner) -> Bool { owner == o || owner == .none }

    /// o 开始出声：让出其它播放者
    func claim(_ o: Owner) {
        releaseWork?.cancel(); releaseWork = nil
        interrupted = .none   // 820 新播放者（含直播/视频）claim 即作废旧中断恢复，同 owner 重 claim 也清
        guard o != owner else { return }
        owner = o
        if o != .video {
            if video?.isPlaying == true { video?.toggle() }   // 818 别的播放者 claim 时视频真暂停（原只清引用会双播）
            videoToken = nil; video = nil
        }
        if o != .live { live?.pauseForFocus818() }   // 818 音乐/视频/朗读 claim 时直播暂停，不再双播
        if o != .music { MusicPlayer.shared.yieldFocus() }
        if o != .speech { ReadingSpeech.shared.yieldFocus(); YUENarrator.yieldFocus() }   // 1.23.254 阅的听书也让出
        configureCommands()
    }

    func claimVideo(_ instance: AnyObject, controller: PlayerController?) {
        claim(.video)
        videoToken = ObjectIdentifier(instance)
        video = controller
        configureCommands()
    }

    /// 818 直播 claim：登记引擎实例，遥控/中断/让位按实例走
    func claimLive(_ engine: LiveEngine816) {
        live = engine
        claim(.live)
        live = engine   // claim(.live) 不清 live，保险再登记一次
        configureCommands()
    }
    func releaseLive(_ engine: LiveEngine816) {
        guard owner == .live, live === engine else { return }
        // 820 失败态释放焦点+清 NowPlaying（release 内清），但保留引擎引用：
        // 锁屏播放键仍可达失败引擎走重播当前频道，不 toggle 假死；离页 stop 时 clearLive820 清引用
        if !engine.isFailed820 { live = nil }
        release(.live)
    }
    /// 820 直播页离页/停播：无论当前 owner 是谁都清引擎引用，失败态遥控不再指向已离页引擎
    func clearLive820(_ engine: LiveEngine816) {
        if live === engine { live = nil }
    }

    func release(_ o: Owner) {
        guard owner == o else { return }
        owner = .none
        videoToken = nil; video = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped   // 724 释放焦点同步 stopped
        configureCommands()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.owner == .none else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        releaseWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
    }

    func releaseVideo(_ instance: AnyObject) {
        guard owner == .video, videoToken == nil || videoToken == ObjectIdentifier(instance) else { return }
        release(.video)
    }

    private func interruption(began: Bool, shouldResume: Bool) {
        if began {
            switch owner {
            case .music: interrupted = MusicPlayer.shared.playing ? .music : .none; MusicPlayer.shared.pause()
            case .speech: interrupted = (ReadingSpeech.shared.active && !ReadingSpeech.shared.paused) || YUENarrator.current?.isPlaying == true ? .speech : .none
                ReadingSpeech.shared.pause(); YUENarrator.interruption(began: true)
            case .video: interrupted = (video?.isPlaying ?? false) ? .video : .none; if video?.isPlaying == true { video?.toggle() }
            case .live: interrupted = (live?.isPlaying ?? false) ? .live : .none; live?.pauseForFocus818()   // 818 直播中断暂停
            case .none: interrupted = .none
            }
            return
        }
        let was = interrupted
        interrupted = .none
        guard shouldResume, was != .none, was == owner else { return }
        switch was {
        case .music: MusicPlayer.shared.resume()
        case .speech: if ReadingSpeech.shared.active { ReadingSpeech.shared.resume() }; YUENarrator.interruption(began: false)
        case .video: if video?.isPlaying == false { video?.toggle() }
        case .live: live?.resumeFromFocus818()   // 818 中断结束且 shouldResume 才恢复直播
        case .none: break
        }
    }

    // MARK: 视频遥控（音乐、朗读各自的 target 在不是当前播放者时返回 noActionableNowPlayingItem）

    private func setupVideoCommands() {
        let c = MPRemoteCommandCenter.shared()
        func add(_ cmd: MPRemoteCommand, _ act: @escaping @MainActor (PlayerController, MPRemoteCommandEvent) -> Void) {
            cmd.addTarget { e in
                MainActor.assumeIsolated {
                    let f = PlaybackFocus.shared
                    guard f.owner == .video, let v = f.video else { return .noActionableNowPlayingItem }
                    act(v, e)
                    return .success
                }
            }
        }
        add(c.playCommand) { v, _ in if !v.isPlaying { v.toggle() } }
        add(c.pauseCommand) { v, _ in if v.isPlaying { v.toggle() } }
        add(c.togglePlayPauseCommand) { v, _ in v.toggle() }
        add(c.skipForwardCommand) { v, e in v.skip(Int32((e as? MPSkipIntervalCommandEvent)?.interval ?? 10)) }
        add(c.skipBackwardCommand) { v, e in v.skip(-Int32((e as? MPSkipIntervalCommandEvent)?.interval ?? 10)) }
        add(c.changePlaybackPositionCommand) { v, e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent, v.lengthMs > 0 else { return }
            v.seek(Float(e.positionTime * 1000 / Double(v.lengthMs)))
        }
        // 818 直播锁屏遥控：播放/暂停/上下频道（音乐/朗读 target 已按 owner 守卫，不串）
        func addLive(_ cmd: MPRemoteCommand, _ act: @escaping @MainActor (LiveEngine816) -> Void) {
            cmd.addTarget { _ in
                MainActor.assumeIsolated {
                    let f = PlaybackFocus.shared
                    // 820 失败态已释放焦点（owner none、NowPlaying 已清）：播放/切换键仍放行到失败引擎重播，
                    // 但别的播放者已 claim（owner 非 live/none）时不抢遥控
                    guard let l = f.live, f.owner == .live || (f.owner == .none && l.isFailed820)
                    else { return .noActionableNowPlayingItem }
                    act(l)
                    return .success
                }
            }
        }
        addLive(c.playCommand) { $0.remotePlay818() }
        addLive(c.pauseCommand) { $0.pauseForFocus818() }
        addLive(c.togglePlayPauseCommand) { $0.remoteToggle818() }
        addLive(c.nextTrackCommand) { $0.onStep818?(1) }
        addLive(c.previousTrackCommand) { $0.onStep818?(-1) }
    }

    /// 锁屏按钮随当前播放者变：视频、有声书 / 播客显示 ±秒数，其余显示上一首 / 下一首
    func configureCommands() {
        let c = MPRemoteCommandCenter.shared()
        let skip: Double?
        switch owner {
        case .video: skip = video == nil ? nil : 10
        case .music: skip = MusicPlayer.shared.spokenSkip
        default: skip = nil   // 818 直播无快进快退，锁屏上下首切频道
        }
        c.skipForwardCommand.isEnabled = skip != nil
        c.skipBackwardCommand.isEnabled = skip != nil
        if let s = skip {
            c.skipForwardCommand.preferredIntervals = [NSNumber(value: s)]
            c.skipBackwardCommand.preferredIntervals = [NSNumber(value: s)]
        }
        c.changePlaybackRateCommand.isEnabled = owner == .music && skip != nil
        c.nextTrackCommand.isEnabled = owner != .video
        c.previousTrackCommand.isEnabled = owner != .video
    }

    func videoNowPlaying(_ v: PlayerController) {
        guard owner == .video, video === v else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: v.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(v.timeMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: v.isPlaying ? Double(v.rate) : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if v.lengthMs > 0 { info[MPMediaItemPropertyPlaybackDuration] = Double(v.lengthMs) / 1000 }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
