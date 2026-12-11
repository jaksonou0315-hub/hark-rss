import Foundation
import AVFoundation
import MediaPlayer

// MARK: - 阅读：朗读（AVSpeechSynthesizer）1.23.185
// 只在朗读进行时接管锁屏 / 控制中心按钮，停止后把自己加的 target 全部移除、清掉锁屏信息，不动音乐 / 视频自己的。

@MainActor
final class ReadingSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = ReadingSpeech()

    @Published private(set) var active = false
    @Published private(set) var paused = false

    private let synth = AVSpeechSynthesizer()
    private var pendingIds: Set<ObjectIdentifier> = []
    private var tokens: [(MPRemoteCommand, Any)] = []
    private var nowTitle = ""
    private var nowBook = ""
    /// 一章读完（阅读器接着读下一章）
    var onChapterEnd: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrev: (() -> Void)?

    private override init() {
        super.init()
        synth.delegate = self
    }

    /// 读一段文字（一般是一章，从当前位置开始）
    func speak(_ text: String, title: String, book: String) {
        let chunks = Self.chunks(text)
        synth.stopSpeaking(at: .immediate)
        pendingIds = []
        if !active { begin() }
        nowTitle = title; nowBook = book
        paused = false
        let rate = UserDefaults.standard.object(forKey: "reading.ttsRate") as? Float ?? AVSpeechUtteranceDefaultSpeechRate
        let voice = AVSpeechSynthesisVoice(language: "zh-CN")
        for c in chunks {
            let u = AVSpeechUtterance(string: c)
            u.voice = voice
            u.rate = rate
            u.postUtteranceDelay = 0.05
            pendingIds.insert(ObjectIdentifier(u))
            synth.speak(u)
        }
        updateNowPlaying()
        if chunks.isEmpty {
            ReadAfter.run(0.05) { ReadingSpeech.shared.onChapterEnd?() }
        }
    }

    func pause() {
        guard active else { return }
        synth.pauseSpeaking(at: .word)
        paused = true
        updateNowPlaying()
    }
    func resume() {
        guard active else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        synth.continueSpeaking()
        paused = false
        updateNowPlaying()
    }
    func toggle() { paused ? resume() : pause() }

    func stop() {
        guard active else { return }
        onChapterEnd = nil; onNext = nil; onPrev = nil
        pendingIds = []
        synth.stopSpeaking(at: .immediate)
        end()
    }

    private func begin() {
        active = true
        MusicPlayer.shared.stopForVideo()     // 音乐在放就先暂停（同看视频时的做法）
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .spokenAudio, options: [])
        try? s.setActive(true)
        let c = MPRemoteCommandCenter.shared()
        func add(_ cmd: MPRemoteCommand, _ act: @escaping @MainActor () -> Void) {
            let t = cmd.addTarget { _ in
                MainActor.assumeIsolated {
                    act()
                    ReadingSpeech.shared.guardOthers()
                }
                return .success
            }
            tokens.append((cmd, t))
        }
        add(c.playCommand) { ReadingSpeech.shared.resume() }
        add(c.pauseCommand) { ReadingSpeech.shared.pause() }
        add(c.togglePlayPauseCommand) { ReadingSpeech.shared.toggle() }
        add(c.nextTrackCommand) { ReadingSpeech.shared.onNext?() }
        add(c.previousTrackCommand) { ReadingSpeech.shared.onPrev?() }
    }

    /// 音乐播放器自己的锁屏 target 也会收到同一下按键：朗读期间不让音乐跟着恢复，并把锁屏信息改回朗读
    private func guardOthers() {
        ReadAfter.run(0.2) {
            let me = ReadingSpeech.shared
            guard me.active else { return }
            if MusicPlayer.shared.playing { MusicPlayer.shared.pause() }
            me.updateNowPlaying()
        }
    }

    private func end() {
        for (cmd, t) in tokens { cmd.removeTarget(t) }
        tokens = []
        active = false
        paused = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func updateNowPlaying() {
        guard active else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: nowTitle,
            MPMediaItemPropertyArtist: "朗读",
            MPMediaItemPropertyAlbumTitle: nowBook,
            MPNowPlayingInfoPropertyPlaybackRate: paused ? 0.0 : 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
    }

    private func finished(_ id: ObjectIdentifier) {
        guard pendingIds.remove(id) != nil else { return }
        if pendingIds.isEmpty, active { onChapterEnd?() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in ReadingSpeech.shared.finished(id) }
    }

    /// 按段落切成不超过约 400 字的块
    static func chunks(_ text: String) -> [String] {
        var out: [String] = []
        var cur = ""
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { continue }
            if cur.count + t.count > 400, !cur.isEmpty { out.append(cur); cur = "" }
            cur += (cur.isEmpty ? "" : "\n") + t
            if cur.count > 400 { out.append(cur); cur = "" }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}
