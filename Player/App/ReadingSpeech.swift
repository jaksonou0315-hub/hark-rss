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

    @Published private(set) var active = false { didSet { ReadingBGM.shared.sync() } }
    @Published private(set) var paused = false { didSet { ReadingBGM.shared.sync() } }
    /// 1.23.213 正在读的这一句（阅读页高亮跟读）
    @Published private(set) var sentence: String?
    /// 1.23.213 定时关闭
    @Published private(set) var sleepEnd: Date?
    @Published private(set) var sleepChapter = false
    private var sleepTask: Task<Void, Never>?
    /// 循环本章：从头再读
    var onRepeat: (() -> Void)?
    /// 正在用 Kokoro 人声朗读
    @Published private(set) var usingKokoro = false
    /// Kokoro 正在加载模型 / 合成第一句
    @Published private(set) var preparing = false
    /// 试听中
    @Published private(set) var previewing = false
    /// 最近一次提示（例如 Kokoro 加载失败改用系统语音）
    @Published var notice: String?

    private let synth = AVSpeechSynthesizer()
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
    private var kPlayQ: [Int] = []
    private var kCur = 0
    private var kCache: [Int: ([Float], Int)] = [:]
    // 系统语音按句排队
    private var sSentences: [String] = []
    private var sNext = 0
    private var sCur = 0
    private var sIds: [ObjectIdentifier: Int] = [:]

    // 试听
    private let previewSynth = AVSpeechSynthesizer()
    private var pEngine: AVAudioEngine?
    private var pNode: AVAudioPlayerNode?
    private var pGen = 0
    private var pausedForPreview = false

    private var idleRelease: Task<Void, Never>?
    private var emptyStreak937 = 0   // 937 连续空章计数，防无限跳章
    private var emptySynthStreak937 = 0   // 937 Kokoro/Edge 连续空合成计数

    /// 937 Edge 合成带 20 秒超时（原 EdgeTTS 无超时会无限等）
    private struct EdgeResult937: Sendable { var samples: [Float]; var sr: Int }
    nonisolated private static func edgeSynth937(_ text: String, voice: String, speed: Double) async -> (samples: [Float], sr: Int)? {
        let r = try? await yueWithTimeout937(20, "Edge 人声连接超时") { () async throws -> EdgeResult937? in
            guard let v = await EdgeTTS.shared.synth(text, voice: voice, speed: speed) else { return nil }
            return EdgeResult937(samples: v.0, sr: v.1)
        }
        guard let v = r ?? nil else { return nil }
        return (v.samples, v.sr)
    }

    private override init() {
        super.init()
        synth.delegate = self
        // 1.23.236 设置里换音色 / 引擎：正在朗读就立刻换声音
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                let s = ReadingSpeech.shared
                guard s.active, Self.voiceSignature != s.voiceSig else { return }
                s.voiceSig = Self.voiceSignature
                s.voiceChanged()
            }
        }
        // 1.23.198 内存警告：没在出声就释放 Kokoro 模型（约 800 MB，下次朗读时再加载）
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                let s = ReadingSpeech.shared
                if !s.active || s.paused { KokoroEngine.shared.release() }
            }
        }
    }

    // MARK: settings

    static var engineChoice: Int {
        if let o = ReadVoicePref.override { return o.hasPrefix("e:") ? 2 : (o.hasPrefix("k:") ? 1 : 0) }
        return UserDefaults.standard.integer(forKey: "reading.ttsEngine")
    }
    static var speed: Double {
        let v = UserDefaults.standard.double(forKey: "reading.ttsSpeed")
        return v > 0 ? min(2, max(0.5, v)) : 1
    }
    static var voice: Int {
        if let o = ReadVoicePref.override, o.hasPrefix("k:"), let v = Int(o.dropFirst(2)), KokoroVoices.names.indices.contains(v) { return v }
        let v = UserDefaults.standard.object(forKey: "reading.kokoroVoice") as? Int ?? KokoroVoices.defaultVoice
        return KokoroVoices.names.indices.contains(v) ? v : KokoroVoices.defaultVoice
    }
    /// 选了 Kokoro 且模型已下载
    var kokoroWanted: Bool { (Self.engineChoice == 1 && ReadingKokoro.shared.isReady) || Self.engineChoice == 2 }
    /// 1.23.213 循环：0 不开启 / 1 本句 / 2 本章
    static var loopMode: Int { UserDefaults.standard.integer(forKey: "reading.loop") }
    private static var systemRate: Float {
        let r = AVSpeechUtteranceDefaultSpeechRate * Float(speed)
        return min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, r))
    }

    // MARK: control

    /// 读一段文字（一般是一章，从当前位置开始）
    func speak(_ text: String, title: String, book: String) {
        voiceDirty = false
        voiceSig = Self.voiceSignature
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
        sSentences = KokoroText.sentences(text)
        sNext = 0; sCur = 0; sIds = [:]
        if sSentences.isEmpty {
            // 937 H6 空章明说并跳下一章；连空 50 章停下，不无限跳
            emptyStreak937 += 1
            if emptyStreak937 > 50 { emptyStreak937 = 0; notice = "这一章没有可朗读的文字，已停止朗读"; stop(); return }
            notice = "这一章没有可朗读的文字，已跳到下一章"
            ReadAfter.run(0.05) { ReadingSpeech.shared.chapterDone() }
            return
        }
        emptyStreak937 = 0
        sPump()
    }

    /// 系统语音：保持排队 1–2 句（循环本句时只排 1 句）
    private func sPump() {
        guard active, !usingKokoro else { return }
        let loop = Self.loopMode == 1
        let voice = AVSpeechSynthesisVoice(language: "zh-CN")
        while sIds.count < (loop ? 1 : 2) {
            let i: Int
            if loop && sNext > 0 {
                i = min(sCur, sSentences.count - 1)
            } else {
                guard sNext < sSentences.count else { break }
                i = sNext; sNext += 1
            }
            let u = AVSpeechUtterance(string: sSentences[i])
            u.voice = voice
            u.rate = Self.systemRate
            u.postUtteranceDelay = 0.02
            sIds[ObjectIdentifier(u)] = i
            synth.speak(u)
            if loop { break }
        }
        if sIds.isEmpty && sNext >= sSentences.count { chapterDone() }
    }

    /// 一章读完：定时「本章完」→ 停；循环本章 → 从头；否则下一章
    func chapterDone() {
        if sleepChapter { notice = "定时关闭：本章读完了"; stop(); return }
        if Self.loopMode == 2, let r = onRepeat { r(); return }
        onChapterEnd?()
    }

    /// 上一句 / 下一句
    func skip(_ d: Int) {
        guard active else { return }
        if usingKokoro {
            guard !kSentences.isEmpty else { return }
            let n = max(0, min(kSentences.count - 1, kCur + d))
            kGen += 1
            kNode?.stop()
            kPlayQ = []; kQueued = 0; kBusy = false
            kNext = n; kCur = n
            preparing = true
            kPump()
        } else {
            guard !sSentences.isEmpty else { return }
            let n = max(0, min(sSentences.count - 1, sCur + d))
            sIds = [:]
            synth.stopSpeaking(at: .immediate)
            sNext = n; sCur = n
            sPump()
        }
    }

    /// 1.23.242 ±15 秒：按约每秒 4.5 字 × 倍速换算成句数（至少一句）
    func skipSeconds(_ sec: Double) {
        guard active else { return }
        let list = usingKokoro ? kSentences : sSentences
        let cur = usingKokoro ? kCur : sCur
        guard !list.isEmpty else { return }
        let want = abs(sec) * 4.5 * Self.speed
        var n = 0, acc = 0.0
        var i = cur
        while acc < want {
            i += sec < 0 ? -1 : 1
            guard i >= 0, i < list.count else { break }
            acc += Double(list[i].count); n += 1
        }
        skip(sec < 0 ? -max(1, n) : max(1, n))
    }

    /// 定时关闭：0 关闭，-1 本章读完，其余为分钟
    func setSleep(_ m: Int) {
        sleepTask?.cancel(); sleepTask = nil
        sleepChapter = m < 0
        sleepEnd = m > 0 ? Date().addingTimeInterval(Double(m) * 60) : nil
        guard m > 0 else { return }
        sleepTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(m) * 60_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.sleepEnd = nil
            if self.active { self.notice = "定时关闭：已停止朗读"; self.stop() }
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
        PlaybackFocus.shared.claim(.speech)
        if usingKokoro {
            if let e = kEngine, !e.isRunning { try? e.start() }
            kNode?.play()
        } else {
            synth.continueSpeaking()
        }
        paused = false
        updateNowPlaying()
        if voiceDirty { voiceChanged() }
    }
    /// 1.23.236 朗读中换了音色 / 引擎：丢掉已合成的句子，从当前这句用新声音重读（暂停中则等继续时再换）
    private var voiceDirty = false
    private var voiceSig = ""
    private static var voiceSignature: String {
        let d = UserDefaults.standard
        _ = d
        return "\(engineChoice)|\(EdgeVoices.current)|\(voice)|\(ReadingKokoro.shared.isReady)"
    }
    func voiceChanged() {
        guard active else { return }
        if paused { voiceDirty = true; return }
        voiceDirty = false
        let rest: [String]
        if usingKokoro {
            rest = kSentences.isEmpty ? [] : Array(kSentences[min(kCur, kSentences.count - 1)...])
        } else {
            rest = sSentences.isEmpty ? [] : Array(sSentences[min(sCur, sSentences.count - 1)...])
        }
        guard !rest.isEmpty else { return }
        speak(rest.joined(separator: "\n"), title: nowTitle, book: nowBook)
    }
    func toggle() { pausedForPreview = false; paused ? resume() : pause() }
    /// 1.23.199 别的播放者 claim 了焦点：朗读暂停（不结束，回来可继续）
    func yieldFocus() { if active && !paused { pause() } }

    func stop() {
        stopPreview()
        guard active else { KokoroEngine.shared.release(); return }
        onChapterEnd = nil; onNext = nil; onPrev = nil; onRepeat = nil
        stopOutput()
        tearDownKokoro()
        end()
    }

    /// 停掉正在读的内容（不结束朗读会话）
    private func stopOutput() {
        sIds = [:]; sSentences = []; sNext = 0; sCur = 0
        synth.stopSpeaking(at: .immediate)
        kGen += 1
        kSentences = []; kPlayQ = []; kCache = [:]; kCur = 0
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
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .spokenAudio, options: [])
        try? s.setActive(true)
        PlaybackFocus.shared.claim(.speech)   // 1.23.199 全局当前播放者：音乐 / 视频让出
        let c = MPRemoteCommandCenter.shared()
        func add(_ cmd: MPRemoteCommand, _ act: @escaping @MainActor () -> Void) {
            let t = cmd.addTarget { _ in
                MainActor.assumeIsolated {
                    guard PlaybackFocus.shared.owner == .speech else { return .noActionableNowPlayingItem }
                    act()
                    return .success
                }
            }
            tokens.append((cmd, t))
        }
        add(c.playCommand) { ReadingSpeech.shared.resume() }
        add(c.pauseCommand) { ReadingSpeech.shared.pause() }
        add(c.togglePlayPauseCommand) { ReadingSpeech.shared.toggle() }
        add(c.nextTrackCommand) { ReadingSpeech.shared.onNext?() }
        add(c.previousTrackCommand) { ReadingSpeech.shared.onPrev?() }
    }

    private func end() {
        for (cmd, t) in tokens { cmd.removeTarget(t) }
        tokens = []
        active = false
        paused = false
        sentence = nil
        setSleep(0)
        PlaybackFocus.shared.release(.speech)
    }

    private func updateNowPlaying() {
        guard active, PlaybackFocus.shared.owner == .speech else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: nowTitle,
            MPMediaItemPropertyArtist: usingKokoro ? (Self.engineChoice == 2 ? "朗读 · Edge 人声" : "朗读 · Kokoro 人声") : "朗读",
            MPMediaItemPropertyAlbumTitle: nowBook,
            MPNowPlayingInfoPropertyPlaybackRate: paused ? 0.0 : 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
    }

    private func finished(_ id: ObjectIdentifier) {
        guard sIds.removeValue(forKey: id) != nil, active, !usingKokoro else { return }
        sPump()
    }
    private func started(_ id: ObjectIdentifier) {
        guard let i = sIds[id], sSentences.indices.contains(i) else { return }
        sCur = i
        sentence = sSentences[i]
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in ReadingSpeech.shared.started(id) }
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
            emptyStreak937 += 1   // 937 H6 空章明说
            if emptyStreak937 > 50 { emptyStreak937 = 0; notice = "这一章没有可朗读的文字，已停止朗读"; stop(); return }
            notice = "这一章没有可朗读的文字，已跳到下一章"
            ReadAfter.run(0.05) { ReadingSpeech.shared.chapterDone() }
            return
        }
        emptyStreak937 = 0
        preparing = true
        kPump()
    }

    /// 保持「正在播 + 预先合成 1–2 句」（Kokoro 本地 / Edge 在线；循环本句时只排 1 句）
    private func kPump() {
        guard active, usingKokoro else { return }
        if kBusy { return }
        let loop = Self.loopMode == 1 && kNext > 0
        if !loop && kNext >= kSentences.count {
            if kQueued == 0 {
                preparing = false
                chapterDone()
            }
            return
        }
        guard kQueued < (Self.loopMode == 1 ? 1 : 3) else { return }
        let i = loop ? min(kCur, kSentences.count - 1) : kNext
        if !loop { kNext += 1 }
        let gen = kGen
        if let c = kCache[i] { schedule(c.0, sr: c.1, gen: gen, idx: i); return }
        kBusy = true
        let text = kSentences[i]
        let finish: ([Float]?, Int) -> Void = { samples, sr in
            Task { @MainActor in ReadingSpeech.shared.kDone(i, gen, samples, sr) }
        }
        if Self.engineChoice == 2 {
            let v = EdgeVoices.current, sp = Self.speed
            Task.detached(priority: .userInitiated) {
                let r = await Self.edgeSynth937(text, voice: v, speed: sp)   // 937 20 秒超时
                finish(r?.samples, r?.sr ?? 0)
            }
        } else {
            KokoroEngine.shared.synth(text, sid: Self.voice, speed: Float(Self.speed)) { samples, sr in finish(samples, sr) }
        }
    }

    private func kDone(_ i: Int, _ gen: Int, _ samples: [Float]?, _ sr: Int) {
        guard kGen == gen else { return }
        kBusy = false
        guard let samples else {
            // 模型加载失败 / 连不上 Edge：剩下的改用系统语音
            notice = Self.engineChoice == 2 ? "Edge 人声连接失败，已改用系统语音" : "Kokoro 人声加载失败，已改用系统语音"
            let rest = kSentences[min(i, kSentences.count)...].joined(separator: "\n")
            tearDownKokoro()
            systemSpeak(rest)
            updateNowPlaying()
            return
        }
        if !samples.isEmpty {
            emptySynthStreak937 = 0
            kCache[i] = (samples, sr)
            let keep = kCur - 1
            kCache = kCache.filter { $0.key >= keep }
            schedule(samples, sr: sr, gen: gen, idx: i)
        } else {
            // 937 合成出空音频不再静默跳句：连空 3 句明说并改系统语音读剩下的
            emptySynthStreak937 += 1
            if emptySynthStreak937 >= 3 {
                emptySynthStreak937 = 0
                notice = Self.engineChoice == 2 ? "Edge 人声连续没有合成出声音，已改用系统语音"
                                                : "Kokoro 人声连续没有合成出声音，已改用系统语音"
                let rest = kSentences[min(i, kSentences.count)...].joined(separator: "\n")
                tearDownKokoro()
                systemSpeak(rest)
                updateNowPlaying()
                return
            }
        }
        kPump()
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

    private func schedule(_ samples: [Float], sr: Int, gen: Int, idx: Int) {
        guard let fmt = ensureKokoroAudio(Double(sr)), let node = kNode,
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)),
              let ch = buf.floatChannelData else { return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            ch[0].update(from: src.baseAddress!, count: samples.count)
        }
        kQueued += 1
        preparing = false
        if kPlayQ.isEmpty { announce(idx) }
        kPlayQ.append(idx)
        node.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { _ in
            Task { @MainActor in
                let me = ReadingSpeech.shared
                guard me.kGen == gen else { return }
                me.kQueued = max(0, me.kQueued - 1)
                if !me.kPlayQ.isEmpty { me.kPlayQ.removeFirst() }
                if let n = me.kPlayQ.first { me.announce(n) }
                me.kPump()
            }
        }
        if !paused && !node.isPlaying { node.play() }
    }

    private func announce(_ i: Int) {
        guard kSentences.indices.contains(i) else { return }
        kCur = i
        sentence = kSentences[i]
    }

    // MARK: 试听

    func preview() {
        stopPreview()
        if active && !paused { pause(); pausedForPreview = true }
        if !active {
            MusicPlayer.shared.yieldFocus()
            let s = AVAudioSession.sharedInstance()
            try? s.setCategory(.playback, mode: .spokenAudio, options: [])
            try? s.setActive(true)
        }
        previewing = true
        if Self.engineChoice == 2 {
            pGen += 1
            let gen = pGen
            let v = EdgeVoices.current, sp = Self.speed
            let text = v.hasPrefix("en") ? "Hello, this is the Microsoft Edge online voice." : (v.hasPrefix("ja") ? "こんにちは、エッジのオンライン音声です。" : "你好，这是 Edge 在线人声。窗外下着小雨，正适合安静地读一本书。")
            Task.detached(priority: .userInitiated) {
                let r = await Self.edgeSynth937(text, voice: v, speed: sp)   // 937 试听也带超时
                await MainActor.run {
                    let me = ReadingSpeech.shared
                    guard me.pGen == gen else { return }
                    guard let r, !r.samples.isEmpty else { me.previewing = false; me.notice = "Edge 人声连接失败或超时（需要联网）"; return }
                    me.playPreview(r.samples, sr: Double(r.sr), gen: gen)
                }
            }
        } else if kokoroWanted {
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
                        me.notice = samples == nil ? "Kokoro 人声加载失败" : "Kokoro 没有合成出声音"   // 937 空合成也明说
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
            // 937 试听状态按文字长度估时长收尾，不再固定 6 秒提前/迟迟不收
            let est937 = max(4, Double(u.speechString.count) / 4.5 / Self.speed + 1)
            let gen937 = pGen
            ReadAfter.run(est937) { if ReadingSpeech.shared.pGen == gen937 { ReadingSpeech.shared.previewing = false } }
        }
    }

    /// 1.23.242 声音详情试听：指定声音（s / k:sid / e:id）读指定文字
    func previewWith(_ vid: String, text: String) {
        stopPreview()
        if active && !paused { pause(); pausedForPreview = true }
        if !active {
            MusicPlayer.shared.yieldFocus()
            let s = AVAudioSession.sharedInstance()
            try? s.setCategory(.playback, mode: .spokenAudio, options: [])
            try? s.setActive(true)
        }
        previewing = true
        pGen += 1
        let gen = pGen, sp = Self.speed
        if vid.hasPrefix("e:") {
            let v = String(vid.dropFirst(2))
            Task.detached(priority: .userInitiated) {
                let r = await Self.edgeSynth937(text, voice: v, speed: sp)   // 937 试听也带超时
                await MainActor.run {
                    let me = ReadingSpeech.shared
                    guard me.pGen == gen else { return }
                    guard let r, !r.samples.isEmpty else { me.previewing = false; me.notice = "Edge 人声连接失败或超时（需要联网）"; return }
                    me.playPreview(r.samples, sr: Double(r.sr), gen: gen)
                }
            }
        } else if vid.hasPrefix("k:"), let sid = Int(vid.dropFirst(2)) {
            guard ReadingKokoro.shared.isReady else { previewing = false; notice = "Kokoro 人声模型还没下载"; return }
            KokoroEngine.shared.synth(text, sid: sid, speed: Float(sp)) { samples, sr in
                Task { @MainActor in
                    let me = ReadingSpeech.shared
                    guard me.pGen == gen else { return }
                    guard let samples, !samples.isEmpty else { me.previewing = false; me.notice = samples == nil ? "Kokoro 人声加载失败" : "Kokoro 没有合成出声音"; return }   // 937
                    me.playPreview(samples, sr: Double(sr), gen: gen)
                }
            }
        } else {
            let u = AVSpeechUtterance(string: text)
            u.voice = AVSpeechSynthesisVoice(language: "zh-CN")
            u.rate = Self.systemRate
            previewSynth.speak(u)
            ReadAfter.run(max(4, Double(text.count) / 4.5 / sp + 1)) { if ReadingSpeech.shared.pGen == gen { ReadingSpeech.shared.previewing = false } }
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

    /// 按段落切成不超过约 400 字的块；937 单行超长（无换行长段）先按句切，不再整块塞给合成
    static func chunks(_ text: String) -> [String] {
        var out: [String] = []
        var cur = ""
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { continue }
            let pieces937 = t.count > 400 ? KokoroText.sentences(t) : [t]
            for piece in pieces937 {
                if cur.count + piece.count > 400, !cur.isEmpty { out.append(cur); cur = "" }
                cur += (cur.isEmpty ? "" : "\n") + piece
                if cur.count > 400 { out.append(cur); cur = "" }
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}
