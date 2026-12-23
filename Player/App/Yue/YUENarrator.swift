import SwiftUI
import AVFoundation
import MediaPlayer

// 人声阅读（听书）：系统 / Edge 神经语音 / Kokoro 逐句朗读，回调当前句，用于高亮和自动翻页
@MainActor
final class YUENarrator: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    enum SleepTimer: String, CaseIterable, Identifiable {
        case off = "关", m15 = "15 分", m30 = "30 分", chapterEnd = "本章结束"
        var id: String { rawValue }
        var seconds: TimeInterval? { self == .m15 ? 900 : self == .m30 ? 1800 : nil }
    }

    /// 循环播放（2026-12-13）：不开启 / 本章重复 / 全书读完回到第一章
    enum LoopMode: String, CaseIterable, Identifiable {
        case off = "不开启", chapter = "本章", book = "全书"
        var id: String { rawValue }
    }

    @Published private(set) var sentences: [String] = []
    @Published private(set) var index = 0 { didSet { updateNowPlaying() } }
    @Published private(set) var isPlaying = false { didSet { updateNowPlaying() } }
    @Published var isActive = false { didSet { updateNowPlaying() } }   // 迷你播放条是否显示
    @Published var rate: Float = 1.0 { didSet { UserDefaults.standard.set(rate, forKey: "ttsRate"); restartCurrent() } }
    @Published var voiceID: String = UserDefaults.standard.string(forKey: "ttsVoice") ?? "" {
        didSet { UserDefaults.standard.set(voiceID, forKey: "ttsVoice"); restartCurrent() }
    }
    @Published var engine: YUETTSEngine = YUETTSEngine(rawValue: UserDefaults.standard.string(forKey: "ttsEngine") ?? "") ?? .system {
        didSet {
            UserDefaults.standard.set(engine.rawValue, forKey: "ttsEngine")
            if !engine.voices.contains(where: { $0.id == cloudVoice }) { cloudVoice = engine.defaultVoice }
            lastError = nil; restartCurrent()
        }
    }
    /// Edge / Kokoro 当前音色 id
    @Published var cloudVoice: String = UserDefaults.standard.string(forKey: "ttsCloudVoice") ?? "" {
        didSet { UserDefaults.standard.set(cloudVoice, forKey: "ttsCloudVoice"); cache.removeAll(); restartCurrent() }
    }
    @Published var kokoroServer: String = UserDefaults.standard.string(forKey: "kokoroServer") ?? "http://192.168.1.10:8880" {
        didSet { UserDefaults.standard.set(kokoroServer, forKey: "kokoroServer"); cache.removeAll() }
    }
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?          // 云端失败时显示，并自动用系统语音读这一句
    @Published var sleep: SleepTimer = .off { didSet { armSleep() } }
    @Published private(set) var sleepRemaining: TimeInterval = 0
    @Published var loop: LoopMode = LoopMode(rawValue: UserDefaults.standard.string(forKey: "ttsLoop") ?? "") ?? .off {
        didSet { UserDefaults.standard.set(loop.rawValue, forKey: "ttsLoop") }
    }

    /// 锁屏 / 控制中心显示的书名与章名
    var nowPlaying: (book: String, chapter: String) = ("", "") { didSet { updateNowPlaying() } }

    /// 一章读完时调用；返回下一章文本，nil 表示全书结束
    var onChapterEnd: (() -> String?)?
    /// 循环「全书」且最后一章读完时调用：阅读器跳回第一章并返回其文本
    var onBookRestart: (() -> String?)?

    private let synth = AVSpeechSynthesizer()
    private var sleepTask: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var cache: [String: Data] = [:]              // key: 引擎|音色|语速|句子
    private var generation = 0                            // 切句/停止时递增，丢弃过期的网络结果
    private var fetchTask: Task<Void, Never>?

    static let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var voices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("zh") }
            .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
    }
    var current: String { sentences.indices.contains(index) ? sentences[index] : "" }
    var progress: Double { sentences.isEmpty ? 0 : Double(index) / Double(sentences.count) }

    /// Hark 影音 1.23.254：接入全局 PlaybackFocus（和音乐、视频、朗读互斥，锁屏遥控只交给当前播放者）。
    /// 阅读器各自有一个 Narrator，这里记住正在出声的那个
    static weak var current: YUENarrator?
    private static var resumeAfterInterruption = false
    private var ownsFocus: Bool { YUENarrator.current === self && PlaybackFocus.shared.owner == .speech }
    private func claimFocus() {
        YUENarrator.current = self
        ReadingSpeech.shared.yieldFocus()
        PlaybackFocus.shared.claim(.speech)
    }
    /// 别的播放者开始出声：暂停听书（不关迷你条）
    static func yieldFocus() { if let n = current, n.isPlaying { n.toggle() } }
    static func interruption(began: Bool) {
        if began { resumeAfterInterruption = current?.isPlaying == true; yieldFocus() }
        else if resumeAfterInterruption, let n = current, !n.isPlaying, n.isActive { resumeAfterInterruption = false; n.toggle() }
    }

    override init() {
        super.init()
        synth.delegate = self
        let r = UserDefaults.standard.float(forKey: "ttsRate"); if r > 0 { rate = r }
        if !engine.voices.contains(where: { $0.id == cloudVoice }) { cloudVoice = engine.defaultVoice }
        setupRemoteCommands()
    }

    // MARK: 锁屏 / 控制中心

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        // Hark 影音：不是当前播放者时返回 noActionableNowPlayingItem，交给音乐 / 视频自己的 target
        func add(_ cmd: MPRemoteCommand, _ act: @escaping @MainActor (YUENarrator) -> Void) {
            cmd.addTarget { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.ownsFocus, self.isActive else { return .noActionableNowPlayingItem }
                    act(self)
                    return .success
                }
            }
        }
        add(c.playCommand) { if !$0.isPlaying { $0.toggle() } }
        add(c.pauseCommand) { if $0.isPlaying { $0.toggle() } }
        add(c.togglePlayPauseCommand) { $0.toggle() }
        add(c.nextTrackCommand) { $0.skip(1) }
        add(c.previousTrackCommand) { $0.skip(-1) }
        add(c.skipBackwardCommand) { $0.skipParagraph(false) }
    }

    private func updateNowPlaying() {
        // Hark 影音：只在自己是当前播放者时改锁屏信息，不清掉音乐 / 视频的
        guard ownsFocus else { return }
        guard isActive else { PlaybackFocus.shared.release(.speech); return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: nowPlaying.chapter.isEmpty ? "听书" : nowPlaying.chapter,
            MPMediaItemPropertyArtist: current.replacingOccurrences(of: "\u{2029}", with: ""),
            MPMediaItemPropertyAlbumTitle: nowPlaying.book,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPMediaItemPropertyPlaybackDuration: Double(max(sentences.count, 1)),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(index),
        ]
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private var cloud: YUECloudTTS? {
        switch engine {
        case .system: return nil
        case .edge: return YUEEdgeTTS()
        case .kokoro: return YUEKokoroTTS(server: kokoroServer)
        }
    }

    // MARK: 控制

    /// 从某一句开始朗读一章
    func start(text: String, from sentence: String? = nil) {
        sentences = Self.split(text)
        index = sentence.flatMap { s in sentences.firstIndex { $0.contains(s) || s.contains($0) } } ?? 0
        claimFocus()                         // Hark 影音
        isActive = true
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        speakCurrent()
    }

    func toggle() {
        if !isPlaying { claimFocus() }       // Hark 影音：继续播放时重新占有
        if let p = player {
            if p.isPlaying { p.pause(); isPlaying = false } else { p.play(); isPlaying = true }
            return
        }
        if engine != .system && isLoading { stopAudio(); isPlaying = false; return }
        if synth.isPaused { synth.continueSpeaking(); isPlaying = true }
        else if synth.isSpeaking { synth.pauseSpeaking(at: .word); isPlaying = false }
        else { speakCurrent() }
    }

    func skip(_ delta: Int) {
        guard !sentences.isEmpty else { return }
        index = max(0, min(sentences.count - 1, index + delta)); restartCurrent()
    }

    /// 上一段 / 下一段：跳到相邻段落的第一句
    func skipParagraph(_ forward: Bool) {
        guard !sentences.isEmpty else { return }
        var i = index
        repeat { i += forward ? 1 : -1 } while i > 0 && i < sentences.count && !sentences[i].hasPrefix("\u{2029}")
        index = max(0, min(sentences.count - 1, i)); restartCurrent()
    }

    func stop() {
        stopAudio()                          // 取消不会触发 didFinish
        isPlaying = false; isActive = false; sleep = .off
    }

    // MARK: 内部

    private func speakCurrent() {
        guard sentences.indices.contains(index) else { return }
        if engine == .system { speakSystem() } else { speakCloud() }
    }

    private func clean(_ i: Int) -> String { sentences[i].replacingOccurrences(of: "\u{2029}", with: "") }
    private func key(_ i: Int) -> String { "\(engine.rawValue)|\(cloudVoice)|\(rate)|\(clean(i))" }

    /// 云端：取当前句音频（有缓存直接播），同时预取下一句，减少句间停顿
    private func speakCloud() {
        guard let tts = cloud else { return }
        generation += 1
        let gen = generation, i = index, text = clean(i), k = key(i)
        let voice = cloudVoice, r = rate
        isPlaying = true
        if let d = cache[k] { play(d, gen: gen); prefetch(after: i, tts: tts); return }
        isLoading = true
        fetchTask = Task { [weak self] in
            do {
                let d = try await tts.synthesize(text, voice: voice, rate: r)
                guard let self, gen == self.generation else { return }
                self.cache[k] = d; self.isLoading = false; self.lastError = nil
                self.play(d, gen: gen); self.prefetch(after: i, tts: tts)
            } catch {
                guard let self, gen == self.generation, !Task.isCancelled else { return }
                self.isLoading = false
                self.lastError = error.localizedDescription
                self.speakSystem()                     // 网络失败：这一句用系统语音兜底
            }
        }
    }

    private func prefetch(after i: Int, tts: YUECloudTTS) {
        let n = i + 1
        guard sentences.indices.contains(n), cache[key(n)] == nil else { return }
        let text = clean(n), k = key(n), voice = cloudVoice, r = rate
        Task { [weak self] in
            if let d = try? await tts.synthesize(text, voice: voice, rate: r) { self?.cache[k] = d }
        }
        if cache.count > 40 { cache.removeAll() }      // 简单限量
    }

    private func play(_ data: Data, gen: Int) {
        guard gen == generation, let p = try? AVAudioPlayer(data: data) else { advanceAfterPause(); return }
        p.delegate = self
        player = p
        p.play()
        isPlaying = true
    }

    private func advanceAfterPause() {
        let pause = current.hasSuffix("\u{2029}") ? 0.35 : 0.08
        let gen = generation
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(pause))
            guard let self, gen == self.generation, self.isActive else { return }
            self.advance()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(p)
        Task { @MainActor in
            guard let cur = self.player, ObjectIdentifier(cur) == id else { return }
            self.player = nil
            self.advanceAfterPause()
        }
    }

    private func stopAudio() {
        generation += 1
        fetchTask?.cancel(); fetchTask = nil
        player?.stop(); player = nil
        isLoading = false
        synth.stopSpeaking(at: .immediate)
    }

    private func speakSystem() {
        let u = AVSpeechUtterance(string: current.replacingOccurrences(of: "\u{2029}", with: ""))
        u.rate = AVSpeechUtteranceDefaultSpeechRate * rate
        u.voice = AVSpeechSynthesisVoice(identifier: voiceID) ?? AVSpeechSynthesisVoice(language: "zh-CN")
        u.postUtteranceDelay = current.hasSuffix("\u{2029}") ? 0.35 : 0.08
        synth.speak(u)
        isPlaying = true
    }

    private func restartCurrent() {
        guard isActive else { return }
        stopAudio()
        speakCurrent()
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in self.advance() }
    }

    private func advance() {
        if index + 1 < sentences.count { index += 1; speakCurrent(); return }
        // 本章读完
        if sleep == .chapterEnd { stop(); return }
        if loop == .chapter { index = 0; speakCurrent(); return }          // 本章循环：从第一句重读
        if let next = onChapterEnd?() { start(text: next); return }
        if loop == .book, let first = onBookRestart?() { start(text: first); return }
        stop()
    }

    private func armSleep() {
        sleepTask?.cancel(); sleepRemaining = sleep.seconds ?? 0
        guard let total = sleep.seconds else { return }
        let end = Date().addingTimeInterval(total)
        sleepTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.sleepRemaining = max(0, end.timeIntervalSinceNow)
                if self.sleepRemaining <= 0 { self.stop(); return }
            }
        }
    }

    /// 按 。！？；…… 和换行切句；段首句带 \u{2029} 标记，便于按段跳转
    static func split(_ text: String) -> [String] {
        var out: [String] = []
        for para in text.components(separatedBy: "\n") {
            let p = para.trimmingCharacters(in: .whitespaces)
            guard !p.isEmpty else { continue }
            var buf = "", first = true
            for ch in p {
                buf.append(ch)
                if "。！？；!?".contains(ch) || buf.hasSuffix("……") {
                    out.append((first ? "\u{2029}" : "") + buf); buf = ""; first = false
                } else if "”」』\"".contains(ch), let last = out.last, buf.count == 1 {
                    out[out.count - 1] = last + buf; buf = ""          // 句号后紧跟的引号并回上一句
                }
            }
            if !buf.trimmingCharacters(in: .whitespaces).isEmpty { out.append((first ? "\u{2029}" : "") + buf) }
        }
        return out
    }
}

// MARK: - 页面 6：听书播放页（1.23.416 照定版图：奶油暖底、封面 2:3 盖玻璃、朗读文字玻璃卡、声音图标人在说话）
// 444 缩小防超屏：全部尺寸按 GeometryReader 实测宽缩放，内容宽 = min(屏宽 - 32, 560) 居中，
// 控制行 / 四胶囊总宽严格等于内容宽（旧版控制行 56×4+92+16×4 再加横 padding 22×2 = 424 > 393 屏宽被撑出屏）。

struct YUEListenView: View {
    @ObservedObject var narrator: YUENarrator
    let book: YUEBook
    let chapterTitle: String
    @AppStorage("listenFontSize") private var listenFontSize: Double = 20
    @State private var showVoices = false

    private static let listenFontRange: ClosedRange<Double> = 15...28
    private let ink = Color(red: 0.32, green: 0.19, blue: 0.10)
    private let subInk = Color(red: 0.55, green: 0.38, blue: 0.24)
    private let peach = Color(red: 0.94, green: 0.62, blue: 0.47)

    private func clean(_ t: String) -> String { t.replacingOccurrences(of: "\u{2029}", with: "") }
    private var nextSentences: [String] {
        let rest = narrator.sentences.dropFirst(narrator.index + 1).prefix(2)
        return rest.map { clean($0) }.filter { !$0.isEmpty }
    }

    var body: some View {
        ZStack {
            EbookCreamBackground()
            GeometryReader { geo in
                // 内容宽：屏宽留左右各 16，iPad 封顶 560 居中
                let contentW = min(max(geo.size.width - 32, 240), 560)
                let coverW = min(contentW * 0.34, 132, geo.size.height * 0.19)   // 封面约内容宽 34%，封顶 132，矮屏按高收，2:3
                let coverH = coverW * 1.5
                let effFont = listenFontSize   // 514 字号只作用于固定高文字框内部，不再封顶、不撑布局
                let mainD = min(contentW * 0.175, 68)            // 主播放键约内容宽 17.5%，封顶 68
                let sideD = min((contentW - mainD - 40) / 4, 56)   // 四侧键均分剩余（间距 10×4），iPad 封顶 56
                let ctrlSpacing = (contentW - mainD - sideD * 4) / 4   // 手机 = 10；iPad 多余宽分到间距，总宽仍严格 = 内容宽
                let pillW = (contentW - 30) / 4                 // 四胶囊均分内容宽，间距 10×3
                // 514 所有控件固定：各区块定高，文字卡高度由屏高减固定区得出（与字号/句长无关），
                // 放大字号只让框内文字滚动，标题/进度/控制/胶囊位置纹丝不动。外层不再滚动。
                let titleH: CGFloat = 97
                let extraH: CGFloat = narrator.engine == .kokoro ? 40 : 18   // 错误提示/Kokoro 固定槽位，出现消失不挤控件
                let fixedH = 11 + (coverH + 13) + titleH + 46 + mainD + extraH + 46 + 70 + 16
                let textCardH = min(max(geo.size.height - fixedH, 120), 210)
                VStack(spacing: 10) {
                        Capsule().fill(ink.opacity(0.25)).frame(width: 36, height: 5).padding(.top, 6)

                        // 封面 2:3，略大玻璃框在封面之下（真 Glass.clear via .glass，不折射糊图）
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.35))
                                .frame(width: coverW + 10, height: coverH + 13)
                                .glass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            YUECover(book: book).frame(width: coverW, height: coverH)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .shadow(color: .black.opacity(0.25), radius: 10, x: 3, y: 7)
                        }
                        .scaleEffect(narrator.isPlaying ? 1 : 0.96)
                        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: narrator.isPlaying)

                        VStack(spacing: 5) {
                            Text(book.title)
                                .font(.system(size: min(19, contentW * 0.054), weight: .semibold, design: .serif))
                                .foregroundStyle(ink).multilineTextAlignment(.center)
                                .lineLimit(2).minimumScaleFactor(0.75)
                                .frame(height: 44, alignment: .center)
                            Text(book.author.isEmpty ? " " : book.author)
                                .font(.system(size: 13)).foregroundStyle(subInk)
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .frame(height: 16)
                            Group {
                                if chapterTitle.isEmpty {
                                    Color.clear
                                } else {
                                    Label(chapterTitle, systemImage: "book.fill")
                                        .font(.system(size: 13, weight: .medium)).foregroundStyle(ink)
                                        .lineLimit(1).minimumScaleFactor(0.8)
                                        .padding(.horizontal, 11).frame(maxWidth: contentW).frame(height: 27)
                                        .glass(in: Capsule())
                                }
                            }
                            .frame(height: 27)
                        }
                        .frame(width: contentW, height: titleH)

                        // 朗读文字玻璃卡：正在朗读 + 当前句高亮 + 后两句
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(narrator.isPlaying ? "正在朗读" : "已暂停", systemImage: "waveform")
                                    .font(.system(size: 13, weight: .medium)).foregroundStyle(subInk)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                Spacer()
                                Text("\(min(narrator.index + 1, max(narrator.sentences.count, 1))) / \(narrator.sentences.count)")
                                    .font(.system(size: 13).monospacedDigit()).foregroundStyle(subInk)
                                    .lineLimit(1)
                            }
                            ScrollView(.vertical, showsIndicators: false) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(clean(narrator.current))
                                        .font(.system(size: effFont, design: .serif)).foregroundStyle(ink)
                                        .lineSpacing(3)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 8).padding(.vertical, 4)
                                        .background(peach.opacity(0.38), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    ForEach(Array(nextSentences.enumerated()), id: \.offset) { _, t in
                                        Text(t).font(.system(size: max(effFont - 2, 12), design: .serif))
                                            .foregroundStyle(ink.opacity(0.85)).lineSpacing(3)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                            .frame(maxHeight: .infinity)
                        }
                        .padding(12)
                        .frame(width: contentW, height: textCardH)
                        .glass(in: RoundedRectangle(cornerRadius: 19, style: .continuous))

                        // 进度句数（可拖动跳句），宽严格 = 内容宽
                        VStack(spacing: 6) {
                            GeometryReader { g in
                                let frac = narrator.sentences.isEmpty ? 0 : Double(narrator.index) / Double(max(narrator.sentences.count - 1, 1))
                                ZStack(alignment: .leading) {
                                    Capsule().fill(ink.opacity(0.15)).frame(height: 4)
                                    Capsule().fill(peach).frame(width: max(g.size.width * frac, 4), height: 4)
                                    Circle().fill(.white).frame(width: 15, height: 15)
                                        .overlay(Circle().stroke(peach, lineWidth: 2))
                                        .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                                        .offset(x: max(min(g.size.width * frac - 7.5, g.size.width - 15), 0))
                                }
                                .frame(height: 20)
                                .contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                                    guard narrator.sentences.count > 1, g.size.width > 0 else { return }
                                    let target = Int((Double(v.location.x / g.size.width) * Double(narrator.sentences.count - 1)).rounded())
                                    narrator.skip(max(0, min(narrator.sentences.count - 1, target)) - narrator.index)
                                })
                            }
                            .frame(height: 20)
                            HStack {
                                Text("第 \(narrator.index + 1) 句").lineLimit(1)
                                Spacer()
                                if narrator.isLoading { ProgressView().controlSize(.mini) }
                                Spacer()
                                Text("共 \(narrator.sentences.count) 句").lineLimit(1)
                            }
                            .font(.system(size: 11).monospacedDigit()).foregroundStyle(subInk)
                            .frame(height: 14)
                        }
                        .frame(width: contentW, height: 46)

                        // 播放控制玻璃圆钮：总宽严格 = 内容宽，图标按钮径缩放
                        HStack(spacing: ctrlSpacing) {
                            control("backward.end.fill", sideD, sideD * 0.36) { narrator.skip(-1) }
                            control("gobackward.15", sideD, sideD * 0.42) { narrator.skipParagraph(false) }
                            Button { narrator.toggle() } label: {
                                Image(systemName: narrator.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: mainD * 0.38, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: mainD, height: mainD)
                                    .background(Circle().fill(LinearGradient(colors: [peach.opacity(0.85), peach],
                                                                              startPoint: .topLeading, endPoint: .bottomTrailing)))
                                    .glass(in: Circle(), tint: peach.opacity(0.35), interactive: true)
                                    .shadow(color: peach.opacity(0.45), radius: 12, y: 6)
                            }
                            .buttonStyle(YUEPressScaleStyle())
                            .contentTransition(.symbolEffect(.replace))
                            .accessibilityLabel(narrator.isPlaying ? "暂停" : "播放")
                            control("goforward.15", sideD, sideD * 0.42) { narrator.skipParagraph(true) }
                            control("forward.end.fill", sideD, sideD * 0.36) { narrator.skip(1) }
                        }
                        .frame(width: contentW, height: mainD)

                        // 语速 / 字号 / 定时 / 声音（声音图标：人在说话），四胶囊均分内容宽
                        HStack(spacing: 10) {
                            pill("语速 " + String(format: "%gx", narrator.rate), "speedometer", pillW) {
                                Picker("语速", selection: $narrator.rate) {
                                    ForEach(YUENarrator.rates, id: \.self) { Text(String(format: "%gx", $0)).tag($0) }
                                }
                            }
                            fontSizePill(pillW)
                            pill(narrator.sleepRemaining > 0 ? sleepText : "定时", "alarm", pillW) {
                                Picker("定时关闭", selection: $narrator.sleep) {
                                    ForEach(YUENarrator.SleepTimer.allCases) { Text($0.rawValue).tag($0) }
                                }
                            }
                            voicePill(pillW)
                        }
                        .frame(width: contentW, height: 46)

                        // 固定槽位：Kokoro 服务器框 / 错误提示 / 空，三者同高切换不挤控件
                        Group {
                            if narrator.engine == .kokoro {
                                HStack(spacing: 8) {
                                    Image(systemName: "server.rack").foregroundStyle(subInk)
                                    TextField("Kokoro 服务器 http://IP:8880", text: $narrator.kokoroServer)
                                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                                        .keyboardType(.URL)
                                }
                                .font(.system(size: 13)).foregroundStyle(ink)
                                .padding(.horizontal, 14).frame(width: contentW, height: 40)
                                .glass(in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                            } else if let err = narrator.lastError {
                                Label("\(err)，本句已改用系统语音", systemImage: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11)).foregroundStyle(.orange)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                                    .frame(width: contentW, height: extraH)
                            } else {
                                Color.clear.frame(width: contentW, height: extraH)
                            }
                        }
                        .frame(width: contentW, height: extraH)
                }
                .frame(width: contentW, height: geo.size.height - 16, alignment: .top)
                .frame(maxWidth: .infinity)
            }
        }
        .environment(\.colorScheme, .light)
        .sheet(isPresented: $showVoices) {
            YUEVoicePickerView(narrator: narrator, accent: peach)
                .dynamicTypeSize(.large)
                .sheetSize623(.fixed)   // 623 固定62%可上拉large
                .presentationDragIndicator(.visible)
        }
    }

    private func fontSizePill(_ width: CGFloat) -> some View {
        let canDown = listenFontSize > Self.listenFontRange.lowerBound
        let canUp = listenFontSize < Self.listenFontRange.upperBound
        return ZStack {
            HStack(spacing: 0) {
                fontStep(width / 2, enabled: canDown, label: "减小字号") {
                    listenFontSize = max(Self.listenFontRange.lowerBound, listenFontSize - 1)
                }
                fontStep(width / 2, enabled: canUp, label: "增大字号") {
                    listenFontSize = min(Self.listenFontRange.upperBound, listenFontSize + 1)
                }
            }
            VStack(spacing: 1) {
                HStack(alignment: .top, spacing: 1) {
                    Text("−").font(.system(size: 10, weight: .bold)).opacity(canDown ? 1 : 0.3).offset(y: -2)
                    Text("A").font(.system(size: 15, weight: .semibold, design: .serif))
                    Text("+").font(.system(size: 10, weight: .bold)).opacity(canUp ? 1 : 0.3).offset(y: -2)
                }
                Text("字号").font(.system(size: 11))
            }
            .foregroundStyle(ink)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .frame(width: width, height: 46)
        .glass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityValue("字号 \(Int(listenFontSize))")
    }

    private func fontStep(_ width: CGFloat, enabled: Bool, label: String, _ change: @escaping () -> Void) -> some View {
        Button {
            change()   // 514 不带布局动画：字号变化只重排文字框内部，控件不上下动
        } label: {
            Color.clear.frame(width: width, height: 46).contentShape(Rectangle())
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// 声音：图标人在说话（person.wave.2），点开声音广场
    private func voicePill(_ width: CGFloat) -> some View {
        let v = YUEVoiceCatalog.current(narrator)
        return Button { showVoices = true } label: {
            VStack(spacing: 2) {
                Image(systemName: "person.wave.2").font(.system(size: 15))
                Text("声音").font(.system(size: 11)).lineLimit(1)
            }
            .foregroundStyle(ink)
            .frame(width: width, height: 46)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(YUEPressScaleStyle())
        .glass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        .accessibilityLabel("声音：\(v.name)")
    }

    private var sleepText: String {
        let r = Int(narrator.sleepRemaining)
        return "\(r / 60):\(String(format: "%02d", r % 60))"
    }

    private func control(_ icon: String, _ diameter: CGFloat, _ iconSize: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(ink).frame(width: diameter, height: diameter)
                .contentShape(Circle())
        }
        .buttonStyle(YUEPressScaleStyle())
        .glass(in: Circle(), interactive: true)
        .accessibilityLabel(icon == "backward.end.fill" ? "上一句"
                            : icon == "gobackward.15" ? "上一段"
                            : icon == "goforward.15" ? "下一段"
                            : icon == "forward.end.fill" ? "下一句"
                            : IconA11y443.label(icon))
    }

    private func pill<C: View>(_ title: String, _ icon: String, _ width: CGFloat, @ViewBuilder _ content: () -> C) -> some View {
        Menu { content() } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 15))
                Text(title).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(ink)
            .frame(width: width, height: 46)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(YUEPressScaleStyle())
        .glass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        .accessibilityLabel(title)
    }
}

// MARK: - 阅读器底部的迷你播放条

struct YUEMiniPlayer: View {
    @ObservedObject var narrator: YUENarrator
    let chapterTitle: String
    var open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button { narrator.toggle() } label: {
                Image(systemName: narrator.isPlaying ? "pause.fill" : "play.fill").frame(width: 36, height: 36)
            }
            .accessibilityLabel(narrator.isPlaying ? "暂停" : "播放")
            .hit44(4)
            Button(action: open) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("听书中 · \(chapterTitle)").font(.caption.weight(.semibold))
                    Text(String(format: "%gx", narrator.rate)).font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { narrator.stop() } label: { Image(systemName: "xmark").frame(width: 36, height: 36) }
            .accessibilityLabel("停止听书")
            .hit44(4)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .glass(in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .padding(.horizontal, 20)
    }
}


// MARK: - 方形按钮按压缩放（2026-12-13）
/// 按下 0.94（100ms easeOut），松开回 1.0（180ms easeOut），以中心为原点。
/// isPressed 在手指移出、触摸取消、系统中断时都会回到 false，因此总能恢复原尺寸。
struct YUEPressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0, anchor: .center)
            .animation(configuration.isPressed ? .easeOut(duration: 0.10) : .easeOut(duration: 0.18),
                       value: configuration.isPressed)
    }
}
