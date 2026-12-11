import Foundation
import AVFoundation
import UIKit
import MediaPlayer

// MARK: - 阅读：朗读（AVSpeechSynthesizer）1.23.185 · Kokoro 离线人声 1.23.187
// 只在朗读进行时接管锁屏 / 控制中心按钮，停止后把自己加的 target 全部移除、清掉锁屏信息，不动音乐 / 视频自己的。
// 引擎：UserDefaults reading.ttsEngine（0 系统语音 / 1 Kokoro 人声）；Kokoro 模型没下好时自动用系统语音。
// Kokoro：按句切分，后台低优先级队列合成，预先合成后面 1–2 句，AVAudioEngine + AVAudioPlayerNode 播放；
// 停止朗读 / 关闭阅读器时释放模型。

@MainActor
final class ReadingSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = ReadingSpeech()

    @Published private(set) var active = false
    @Published private(set) var paused = false
    /// 正在用 Kokoro 人声朗读
    @Published private(set) var usingKokoro = false
    /// Kokoro 正在加载模型 / 合成第一句
    @Published private(set) var preparing = false
    /// 试听中
    @Published private(set) var previewing = false
    /// 最近一次提示（例如 Kokoro 加载失败改用系统语音）
    @Published var notice: String?

    private let synth = AVSpeechSynthesizer()
    private var pendingIds: Set<ObjectIdentifier> = []
    private var tokens: [(MPRemoteCommand, Any)] = []
    private var nowTitle = ""
    private var nowBook = ""
    /// 一章读完（阅读器接着读下一章）
    var onChapterEnd: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrev: (() -> Void)?

    // Kokoro 播放
    private var kEngine: AVAudioEngine?
    private var kNode: AVAudioPlayerNode?
    private var kRate: Double = 0
    private var kSentences: [String] = []
    private var kNext = 0
    private var kQueued = 0
    private var kBusy = false
    private var kGen = 0
    private var cfgObserver: NSObjectProtocol?

    // 试听
    private let previewSynth = AVSpeechSynthesizer()
    private var pEngine: AVAudioEngine?
    private var pNode: AVAudioPlayerNode?
    private var pGen = 0
    private var pausedForPreview = false

    private var idleRelease: Task<Void, Never>?

    private override init() {
        super.init()
        synth.delegate = self
        // 1.23.198 内存警告：没在出声就释放 Kokoro 模型（约 800 MB，下次朗读时再加载）
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                let s = ReadingSpeech.shared
                if !s.active || s.paused { KokoroEngine.shared.release() }
            }
        }
    }

    // MARK: settings

    static var engineChoice: Int { UserDefaults.standard.integer(forKey: "reading.ttsEngine") }
    static var speed: Double {
        let v = UserDefaults.standard.double(forKey: "reading.ttsSpeed")
        return v > 0 ? min(2, max(0.5, v)) : 1
    }
    static var voice: Int {
        let v = UserDefaults.standard.object(forKey: "reading.kokoroVoice") as? Int ?? KokoroVoices.defaultVoice
        return KokoroVoices.names.indices.contains(v) ? v : KokoroVoices.defaultVoice
    }
    /// 选了 Kokoro 且模型已下载
    var kokoroWanted: Bool { Self.engineChoice == 1 && ReadingKokoro.shared.isReady }
    private static var systemRate: Float {
        let r = AVSpeechUtteranceDefaultSpeechRate * Float(speed)
        return min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, r))
    }

    // MARK: control

    /// 读一段文字（一般是一章，从当前位置开始）
    func speak(_ text: String, title: String, book: String) {
        stopPreview()
        stopOutput()
        if !active { begin() }
        nowTitle = title; nowBook = book
        paused = false
        if kokoroWanted {
            kokoroSpeak(text)
        } else {
            if kEngine != nil || usingKokoro { tearDownKokoro() }
            systemSpeak(text)
        }
        updateNowPlaying()
    }

    private func systemSpeak(_ text: String) {
        usingKokoro = false
        preparing = false
        let chunks = Self.chunks(text)
        let rate = Self.systemRate
        let voice = AVSpeechSynthesisVoice(language: "zh-CN")
        for c in chunks {
            let u = AVSpeechUtterance(string: c)
            u.voice = voice
            u.rate = rate
            u.postUtteranceDelay = 0.05
            pendingIds.insert(ObjectIdentifier(u))
            synth.speak(u)
        }
        if chunks.isEmpty {
            ReadAfter.run(0.05) { ReadingSpeech.shared.onChapterEnd?() }
        }
    }

    func pause() {
        guard active else { return }
        if usingKokoro { kNode?.pause() } else { synth.pauseSpeaking(at: .word) }
        paused = true
        updateNowPlaying()
        // 1.23.198 暂停超过 5 分钟：释放 Kokoro 模型（继续朗读时自动重新加载）
        idleRelease?.cancel()
        if usingKokoro {
            idleRelease = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000_000)
                guard let self, !Task.isCancelled, self.paused else { return }
                KokoroEngine.shared.release()
            }
        }
    }
    func resume() {
        guard active else { return }
        idleRelease?.cancel(); idleRelease = nil
        stopPreview()
        try? AVAudioSession.sharedInstance().setActive(true)
        if usingKokoro {
            if let e = kEngine, !e.isRunning { try? e.start() }
            kNode?.play()
        } else {
            synth.continueSpeaking()
        }
        paused = false
        updateNowPlaying()
    }
    func toggle() { pausedForPreview = false; paused ? resume() : pause() }

    func stop() {
        stopPreview()
        guard active else { KokoroEngine.shared.release(); return }
        onChapterEnd = nil; onNext = nil; onPrev = nil
        stopOutput()
        tearDownKokoro()
        end()
    }

    /// 停掉正在读的内容（不结束朗读会话）
    private func stopOutput() {
        pendingIds = []
        synth.stopSpeaking(at: .immediate)
        kGen += 1
        kSentences = []
        kNext = 0; kQueued = 0; kBusy = false
        kNode?.stop()
    }

    private func tearDownKokoro() {
        kGen += 1
        kNode?.stop()
        kEngine?.stop()
        if let n = kNode, let e = kEngine { e.detach(n) }
        kNode = nil; kEngine = nil; kRate = 0
        if let o = cfgObserver { NotificationCenter.default.removeObserver(o); cfgObserver = nil }
        usingKokoro = false
        preparing = false
        KokoroEngine.shared.release()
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
            MPMediaItemPropertyArtist: usingKokoro ? "朗读 · Kokoro 人声" : "朗读",
            MPMediaItemPropertyAlbumTitle: nowBook,
            MPNowPlayingInfoPropertyPlaybackRate: paused ? 0.0 : 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
    }

    private func finished(_ id: ObjectIdentifier) {
        guard pendingIds.remove(id) != nil else { return }
        if pendingIds.isEmpty, active, !usingKokoro { onChapterEnd?() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in ReadingSpeech.shared.finished(id) }
    }

    // MARK: Kokoro playback

    private func kokoroSpeak(_ text: String) {
        usingKokoro = true
        kGen += 1
        kSentences = KokoroText.sentences(text)
        kNext = 0; kQueued = 0; kBusy = false
        if kSentences.isEmpty {
            preparing = false
            ReadAfter.run(0.05) { ReadingSpeech.shared.onChapterEnd?() }
            return
        }
        preparing = true
        kPump()
    }

    /// 保持「正在播 + 预先合成 1–2 句」
    private func kPump() {
        guard active, usingKokoro else { return }
        if kBusy { return }
        if kNext >= kSentences.count {
            if kQueued == 0 {
                preparing = false
                onChapterEnd?()
            }
            return
        }
        guard kQueued < 3 else { return }
        let i = kNext
        kNext += 1
        kBusy = true
        let gen = kGen
        let text = kSentences[i]
        KokoroEngine.shared.synth(text, sid: Self.voice, speed: Float(Self.speed)) { samples, sr in
            Task { @MainActor in
                let me = ReadingSpeech.shared
                guard me.kGen == gen else { return }
                me.kBusy = false
                guard let samples else {
                    // 模型加载失败：剩下的改用系统语音
                    me.notice = "Kokoro 人声加载失败，已改用系统语音"
                    let rest = me.kSentences[i...].joined(separator: "\n")
                    me.tearDownKokoro()
                    me.systemSpeak(rest)
                    me.updateNowPlaying()
                    return
                }
                if !samples.isEmpty { me.schedule(samples, sr: sr, gen: gen) }
                me.kPump()
            }
        }
    }

    private func ensureKokoroAudio(_ sr: Double) -> AVAudioFormat? {
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1) else { return nil }
        if kEngine == nil {
            let e = AVAudioEngine()
            let n = AVAudioPlayerNode()
            e.attach(n)
            e.connect(n, to: e.mainMixerNode, format: fmt)
            e.prepare()
            kEngine = e; kNode = n; kRate = sr
            cfgObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: .main) { _ in
                MainActor.assumeIsolated {
                    let me = ReadingSpeech.shared
                    guard me.active, me.usingKokoro, let e = me.kEngine, !e.isRunning else { return }
                    try? e.start()
                    if !me.paused { me.kNode?.play() }
                }
            }
        } else if kRate != sr, let e = kEngine, let n = kNode {
            n.stop()
            e.disconnectNodeOutput(n)
            e.connect(n, to: e.mainMixerNode, format: fmt)
            kRate = sr
        }
        if let e = kEngine, !e.isRunning {
            try? AVAudioSession.sharedInstance().setActive(true)
            do { try e.start() } catch { return nil }
        }
        return fmt
    }

    private func schedule(_ samples: [Float], sr: Int, gen: Int) {
        guard let fmt = ensureKokoroAudio(Double(sr)), let node = kNode,
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)),
              let ch = buf.floatChannelData else { return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            ch[0].update(from: src.baseAddress!, count: samples.count)
        }
        kQueued += 1
        preparing = false
        node.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { _ in
            Task { @MainActor in
                let me = ReadingSpeech.shared
                guard me.kGen == gen else { return }
                me.kQueued = max(0, me.kQueued - 1)
                me.kPump()
            }
        }
        if !paused && !node.isPlaying { node.play() }
    }

    // MARK: 试听

    func preview() {
        stopPreview()
        if active && !paused { pause(); pausedForPreview = true }
        if !active {
            MusicPlayer.shared.stopForVideo()
            let s = AVAudioSession.sharedInstance()
            try? s.setCategory(.playback, mode: .spokenAudio, options: [])
            try? s.setActive(true)
        }
        previewing = true
        if kokoroWanted {
            let sid = Self.voice
            let text = KokoroVoices.isEnglish(sid)
                ? "Hello, this is Kokoro, an offline neural voice for reading your books."
                : "你好，这是 Kokoro 离线人声。窗外下着小雨，正适合安静地读一本书。"
            pGen += 1
            let gen = pGen
            KokoroEngine.shared.synth(text, sid: sid, speed: Float(Self.speed)) { samples, sr in
                Task { @MainActor in
                    let me = ReadingSpeech.shared
                    guard me.pGen == gen else { return }
                    guard let samples, !samples.isEmpty else {
                        me.previewing = false
                        if samples == nil { me.notice = "Kokoro 人声加载失败" }
                        return
                    }
                    me.playPreview(samples, sr: Double(sr), gen: gen)
                }
            }
        } else {
            let u = AVSpeechUtterance(string: "你好，这是系统语音朗读。窗外下着小雨，正适合安静地读一本书。")
            u.voice = AVSpeechSynthesisVoice(language: "zh-CN")
            u.rate = Self.systemRate
            previewSynth.speak(u)
            ReadAfter.run(6) { ReadingSpeech.shared.previewing = false }
        }
    }

    private func playPreview(_ samples: [Float], sr: Double, gen: Int) {
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)),
              let ch = buf.floatChannelData else { previewing = false; return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { ch[0].update(from: $0.baseAddress!, count: samples.count) }
        let e = AVAudioEngine()
        let n = AVAudioPlayerNode()
        e.attach(n)
        e.connect(n, to: e.mainMixerNode, format: fmt)
        do { try e.start() } catch { previewing = false; return }
        pEngine = e; pNode = n
        n.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { _ in
            Task { @MainActor in
                let me = ReadingSpeech.shared
                guard me.pGen == gen else { return }
                me.stopPreview()
            }
        }
        n.play()
    }

    func stopPreview() {
        pGen += 1
        if previewSynth.isSpeaking { previewSynth.stopSpeaking(at: .immediate) }
        pNode?.stop()
        pEngine?.stop()
        pNode = nil; pEngine = nil
        previewing = false
    }

    /// 朗读设置面板关掉时：没在朗读就把模型和音频会话都放掉
    func settingsClosed() {
        stopPreview()
        if active && paused && pausedForPreview { resume() }
        pausedForPreview = false
        if !active {
            KokoroEngine.shared.release()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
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
