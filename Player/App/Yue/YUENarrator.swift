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
    @Published private(set) var isPlaying = false { didSet { updateNowPlaying(); ReadingBGM.shared.sync() } }   // 851 BGM 随听书同起同停
    @Published var isActive = false { didSet { updateNowPlaying(); ReadingBGM.shared.sync() } }   // 迷你播放条是否显示；851 停止时 BGM 一并停
    @Published var rate: Float = 1.0 { didSet { UserDefaults.standard.set(rate, forKey: "ttsRate"); restartCurrent() } }
    @Published var voiceID: String = UserDefaults.standard.string(forKey: "ttsVoice") ?? "" {
        didSet {
            UserDefaults.standard.set(voiceID, forKey: "ttsVoice")
            if !suppressRestart795 { restartCurrent() }   // 795 迁移改 voiceID 不打断正在播的句（云端/本地都不重播）
        }
    }
    private var suppressRestart795 = false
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
        // 851 改完地址（停输入 0.8 秒防逐字重播）当前句用新地址重播；暂停态只清缓存、恢复时用新地址
        didSet {
            UserDefaults.standard.set(kokoroServer, forKey: "kokoroServer"); cache.removeAll()
            kokoroRestart851?.cancel()
            kokoroRestart851 = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { return }
                self?.restartCurrent()
            }
        }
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
    private var kokoroRestart851: Task<Void, Never>?   // 851 Kokoro 地址改完防抖重播
    private var emptyStreak937 = 0                    // 937 连续空章计数，防全书空章无限跳

    static let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    /// 792 筛选后的系统中文人声（借 EchoRead curatedVoices：去机械音、同名留最高档、自然声在前）
    var voices: [YUESystemVoice792] { YUESystemVoices792.curated792() }

    /// 792 旧选择迁移：voiceID 为空（原系统默认）或指向已被过滤/不存在的声音时，
    /// 自动迁到同名最高档，没有同名就迁到最佳普通话自然声；不无声、不崩
    func migrateSystemVoice792() {
        let list = voices
        guard let best = list.first(where: { $0.accent == "普通话" }) ?? list.first else { return }
        if voiceID.isEmpty || !list.contains(where: { $0.voice.identifier == voiceID }) {
            let target = YUESystemVoices792.migrationTarget795(oldIdentifier: voiceID, in: list) ?? best
            suppressRestart795 = true
            voiceID = target.voice.identifier   // didSet 只落盘、不 restart 当前句（795）
            suppressRestart795 = false
        }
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
        migrateSystemVoice792()   // 792 婷婷/美佳等旧选择自动迁到自然声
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
        begin937()
    }

    /// 851 从指定句开始（阅读器按当前页/段/滚动比例算句号传入，不再靠片段搜索误命中重复句）
    func start(text: String, fromSentenceIndex851 idx: Int) {
        sentences = Self.split(text)
        index = max(0, min(idx, max(sentences.count - 1, 0)))
        begin937()
    }

    private func begin937() {
        claimFocus()                         // Hark 影音
        isActive = true
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        // 937 H6 空章明说：不再静默无声/假装在读；有下一章就跳过去读，连空 50 章停下明说
        guard !sentences.isEmpty else {
            emptyStreak937 += 1
            if emptyStreak937 <= 50, let next = onChapterEnd?() {
                lastError = "这一章没有可朗读的文字，已跳到下一章"
                start(text: next)
            } else {
                emptyStreak937 = 0
                isPlaying = false
                lastError = "这一章没有可朗读的文字（可能是图片章或内容为空）"
                stop()
                lastError = "这一章没有可朗读的文字（可能是图片章或内容为空）"
            }
            return
        }
        emptyStreak937 = 0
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
            guard let self, gen == self.generation, self.isActive, self.isPlaying else { return }   // 851 句间暂停不偷跑下一句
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
        u.voice = YUESystemVoices792.resolve792(selectedID: voiceID)   // 792 默认/被过滤时用最佳自然声，不再落机械音
        u.postUtteranceDelay = current.hasSuffix("\u{2029}") ? 0.35 : 0.08
        synth.speak(u)
        isPlaying = true
    }

    private func restartCurrent() {
        guard isActive else { return }
        // 851 暂停态改语速/声音/跳句/引擎/地址：只丢弃旧音频、记下新设置，绝不自动出声；
        // 恢复播放时 toggle 走 speakCurrent 用新设置从当前句读
        let wasPlaying851 = isPlaying
        stopAudio()
        if wasPlaying851 { speakCurrent() } else { isPlaying = false }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in if self.isPlaying { self.advance() } }   // 851 暂停/停止后旧句收尾不推进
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
        // 937 超长句切分：没有句号的长段（>120 字）按逗号/顿号/冒号再切，硬上限 160 字，
        // 云端合成不超时、系统语音不一口气读太久；段首标记只留第一片
        var capped937: [String] = []
        for sentence in out {
            let paraMark = sentence.hasPrefix("\u{2029}")
            let body = paraMark ? String(sentence.dropFirst()) : sentence
            guard body.count > 120 else { capped937.append(sentence); continue }
            var piece = "", firstPiece = true
            func flush937() {
                let t = piece.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { capped937.append((paraMark && firstPiece ? "\u{2029}" : "") + t); firstPiece = false }
                piece = ""
            }
            for ch in body {
                piece.append(ch)
                if piece.count >= 80, "，、：:,；;".contains(ch) { flush937() }
                else if piece.count >= 160 { flush937() }
            }
            flush937()
        }
        return capped937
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
    private let peach = Color(red: 0.62, green: 0.41, blue: 0.31)   // 810 peach加深，白图标2.13→4.6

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
                            control("chevron.backward.2", sideD, sideD * 0.42) { narrator.skipParagraph(false) }   // 851 实跳段落，图标不再写 15 秒
                            Button { narrator.toggle() } label: {
                                Image(systemName: narrator.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: mainD * 0.38, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: mainD, height: mainD)
                                    .background(Circle().fill(LinearGradient(colors: [peach, peach],   // 810 去0.85浅端
                                                                              startPoint: .topLeading, endPoint: .bottomTrailing)))
                                    .glass(in: Circle(), tint: peach.opacity(0.35), interactive: true)
                                    .shadow(color: peach.opacity(0.45), radius: 12, y: 6)
                            }
                            .buttonStyle(YUEPressScaleStyle())
                            .contentTransition(.symbolEffect(.replace))
                            .accessibilityLabel(narrator.isPlaying ? "暂停" : "播放")
                            control("chevron.forward.2", sideD, sideD * 0.42) { narrator.skipParagraph(true) }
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
                                    TextField("Kokoro 服务器 http://IP:8880", text: $narrator.kokoroServer).tint(.textSelection833)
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
        .accessibilityHint(enabled ? "" : "字号已到可调范围的尽头")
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
                            : icon == "chevron.backward.2" ? "上一段"
                            : icon == "chevron.forward.2" ? "下一段"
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

// MARK: - 792 系统人声筛选（借 EchoRead curatedVoices，只中文）
// 795 修订（与 EchoRead 口径核对：EchoRead 同样无条件滤婷婷/美佳、siri_ 一律算自然、
// han/yue 子串匹配、zh-CN/TW/HK 前缀判口音——以下偏离均为本批有意修正）：
// ① compact Siri（雨舒/李牧 siri_…_compact）不算自然，下载引导只认 premium/enhanced；
// ② 同名去重 tier 内再按 quality 分档，compact 藏不住 premium；
// ③ 婷婷/美佳只滤机械 compact，enhanced/premium 版保留（台湾档不整档空）；
// ④ 口音按 BCP47 解析（zh-Hans→普通话、zh-Hant-TW→台湾国语、yue/zh-HK→粤语）；
// ⑤ 名字匹配锚定 identifier 分段，han/yue 不误伤含子串的其它声音；
// ⑥ curated 列表缓存，声音集（identifier/语言/quality 指纹）变化才重算。
// 排序普通话自然/增强在前，其次台湾国语、粤语；悦/丽莲/翰优先。Edge/Kokoro 不走这里。
struct YUESystemVoice792 {
    let voice: AVSpeechSynthesisVoice
    let displayName: String        // 普通话 · 悦（自然女声）
    let shortName: String          // 悦（头像首字）
    let qualityTag: String         // 自然 / 增强 / 标准
    let gender: String             // 女声 / 男声 / 未知
    let accent: String             // 普通话 / 台湾国语 / 粤语
    let canonicalKey792: String
    let isPremiumOrEnhanced795: Bool   // 795 下载引导只认这一档（compact Siri 不算）
    var isHighQuality792: Bool { qualityTag != "标准" }
}

@MainActor
enum YUESystemVoices792 {
    private static let knownNames792: [(key: String, name: String, gender: String)] = [
        ("yue", "悦", "女声"), ("lilian", "丽莲", "女声"), ("han", "翰", "男声"),
        ("linfei", "林菲", "女声"), ("yu-shu", "雨舒", "女声"), ("yushu", "雨舒", "女声"),
        ("li-mu", "李牧", "男声"), ("limu", "李牧", "男声"), ("shufen", "淑芬", "女声"),
        ("lili", "莉莉", "女声"), ("sinji", "善怡", "女声"),
        ("tingting", "婷婷", "女声"), ("meijia", "美佳", "女声"),   // 795 增强/优质版保留，排最后
    ]

    /// 795 identifier 分段（按非字母数字切），名字/档位都锚定整段匹配
    static func tokens795(_ identifier: String) -> [String] {
        identifier.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// 795 锚定匹配：整段相等，或相邻两段拼合相等（yu-shu→yushu、li-mu→limu）；han 不命中 shanghai 类子串
    static func matches795(_ tokens: [String], key: String) -> Bool {
        let k = key.replacingOccurrences(of: "-", with: "")
        if tokens.contains(k) { return true }
        guard tokens.count > 1 else { return false }
        for i in 0..<(tokens.count - 1) where tokens[i] + tokens[i + 1] == k { return true }
        return false
    }

    /// 795 BCP47 口音：zh-Hans/zh-CN→普通话，zh-TW/zh-Hant-TW→台湾国语，yue-*/zh-HK→粤语；非中文 nil
    static func accent795(language: String) -> String? {
        let parts = language.lowercased().split(separator: "-").map(String.init)
        guard let primary = parts.first, primary == "zh" || primary == "yue" else { return nil }
        if primary == "yue" { return "粤语" }
        if parts.contains("hk") || parts.contains("mo") { return "粤语" }
        if parts.contains("tw") || parts.contains("hant") { return "台湾国语" }
        return "普通话"
    }

    /// 795 档位判定：compact（含 super-compact）永远不是自然，哪怕是 Siri 声
    private struct Quality795 {
        let premium: Bool, enhanced: Bool, compact: Bool, superCompact: Bool, neural: Bool
        var tier: Int { (neural || premium) ? 0 : (enhanced ? 1 : (superCompact ? 3 : 2)) }
        var tag: String { (neural || premium) ? "自然" : (enhanced ? "增强" : "标准") }
        var high: Bool { neural || premium || enhanced }
        var premiumOrEnhanced: Bool { (premium || enhanced) && !compact }
    }

    private static func quality795(identifier: String, quality: AVSpeechSynthesisVoiceQuality) -> Quality795 {
        let tokens = tokens795(identifier)
        let compact = tokens.contains("compact")
        let superCompact = compact && tokens.contains("super")
        let premium = !compact && (quality == .premium || tokens.contains("premium"))
        let enhanced = !compact && (quality == .enhanced || tokens.contains("enhanced"))
        // Siri 声非 compact 才算自然（下载的 premium/enhanced Siri）；compact Siri 是预装标准档
        let neural = !compact && (tokens.contains("neural") || tokens.contains("siri"))
        return Quality795(premium: premium, enhanced: enhanced, compact: compact,
                          superCompact: superCompact, neural: neural)
    }

    static func isMechanical792(identifier: String,
                                quality: AVSpeechSynthesisVoiceQuality = .default) -> Bool {
        let tokens = tokens795(identifier)
        if tokens.contains("eloquence") || identifier.lowercased().contains("speech.synthesis.voice.") {
            return true
        }
        // 795 婷婷/美佳只滤机械 compact；enhanced/premium 版保留
        if matches795(tokens, key: "tingting") || matches795(tokens, key: "meijia") {
            return !quality795(identifier: identifier, quality: quality).premiumOrEnhanced
        }
        return false
    }

    static func canonicalKey792(identifier: String) -> String {
        let tokens = tokens795(identifier)
        for k in knownNames792 where matches795(tokens, key: k.key) {
            return k.key.replacingOccurrences(of: "-", with: "")
        }
        // 795 未知声：剥掉厂商/档位/语言段，剩下的名字段作同名键（compact/premium 同名可互迁，不再是死代码）
        let drop: Set<String> = ["com", "apple", "voice", "voices", "tts", "ttsbundle", "speech",
                                 "synthesis", "premium", "enhanced", "compact", "super", "siri",
                                 "natural", "neural", "gryphon", "eloquence",
                                 "zh", "yue", "cn", "tw", "hk", "mo", "sg", "hans", "hant"]
        let core = tokens.filter { !drop.contains($0) }.joined()
        return core.isEmpty ? identifier.lowercased() : core
    }

    /// 795 同名迁移目标：名单内原样；否则同 canonicalKey 最高档（名单已按档位排序，
    /// 优先与旧声同口音）；再不行按旧声名字对 shortName。找不到返回 nil（调用方决定兜底/删除）
    static func migrationTarget795(oldIdentifier: String, in list: [YUESystemVoice792]) -> YUESystemVoice792? {
        if let exact = list.first(where: { $0.voice.identifier == oldIdentifier }) { return exact }
        guard !oldIdentifier.isEmpty else { return nil }
        let key = canonicalKey792(identifier: oldIdentifier)
        let sameName = list.filter { $0.canonicalKey792 == key }
        if !sameName.isEmpty {
            if let old = AVSpeechSynthesisVoice(identifier: oldIdentifier),
               let accent = accent795(language: old.language),
               let sameAccent = sameName.first(where: { $0.accent == accent }) {
                return sameAccent
            }
            return sameName.first
        }
        if let old = AVSpeechSynthesisVoice(identifier: oldIdentifier) {
            let clean = old.name.replacingOccurrences(of: " (Premium)", with: "")
                .replacingOccurrences(of: " (Enhanced)", with: "")
                .trimmingCharacters(in: .whitespaces)
            if !clean.isEmpty, let byName = list.first(where: { $0.shortName == clean }) { return byName }
        }
        return nil
    }

    private static var cache795: (fingerprint: UInt64, list: [YUESystemVoice792])?

    static func curated792() -> [YUESystemVoice792] {
        let all = AVSpeechSynthesisVoice.speechVoices()
        // 795 缓存：声音集指纹不变直接回缓存，不再每次渲染重算筛选；下载新声后指纹变、自动失效
        var fingerprint: UInt64 = 1_469_598_103_934_665_603
        for v in all {
            for b in v.identifier.utf8 { fingerprint = (fingerprint ^ UInt64(b)) &* 1_099_511_628_211 }
            for b in v.language.utf8 { fingerprint = (fingerprint ^ UInt64(b)) &* 1_099_511_628_211 }
            fingerprint = (fingerprint ^ UInt64(v.quality.rawValue)) &* 1_099_511_628_211
        }
        if let cache795, cache795.fingerprint == fingerprint { return cache795.list }

        struct Candidate792 {
            let item: YUESystemVoice792
            let tier: Int   // 0 neural/premium，1 enhanced，2 compact/标准，3 super-compact
            let qualityRaw: Int   // 795 tier 内再按 AVSpeechSynthesisVoiceQuality 分档
            let rank: Int   // 普通话自然0/增强1/标准2，台湾3/4，粤语5/6
            let priority: Int
        }
        var candidates: [Candidate792] = []
        for voice in all {
            guard let accent = accent795(language: voice.language) else { continue }
            if isMechanical792(identifier: voice.identifier, quality: voice.quality) { continue }
            let tokens = tokens795(voice.identifier)
            let q = quality795(identifier: voice.identifier, quality: voice.quality)
            let rank: Int
            switch accent {
            case "普通话": rank = (q.neural || q.premium) ? 0 : (q.enhanced ? 1 : 2)
            case "台湾国语": rank = q.high ? 3 : 4
            default: rank = q.high ? 5 : 6
            }
            let known = knownNames792.first { matches795(tokens, key: $0.key) }
            let clean = voice.name.replacingOccurrences(of: " (Premium)", with: "")
                .replacingOccurrences(of: " (Enhanced)", with: "")
                .trimmingCharacters(in: .whitespaces)
            let short = known?.name ?? (clean.isEmpty || clean.hasPrefix("声音") ? "声" : clean)
            let gender = known?.gender ?? (voice.gender == .female ? "女声" : (voice.gender == .male ? "男声" : "未知"))
            let siri = (known != nil && ["linfei", "yu-shu", "yushu", "li-mu", "limu"].contains(known!.key)) ? "Siri " : ""
            let display = "\(accent) · \(short)（\(siri)\(q.tag)\(gender == "未知" ? "" : gender)）"
            let item = YUESystemVoice792(voice: voice, displayName: display, shortName: short,
                                         qualityTag: q.tag, gender: gender, accent: accent,
                                         canonicalKey792: canonicalKey792(identifier: voice.identifier),
                                         isPremiumOrEnhanced795: q.premiumOrEnhanced)
            let priority = known.flatMap { k in knownNames792.firstIndex { $0.key == k.key } } ?? 99
            candidates.append(Candidate792(item: item, tier: q.tier, qualityRaw: voice.quality.rawValue,
                                           rank: rank, priority: priority))
        }
        // 795 去重排序：tier → quality 高档优先 → rank → 优先名 → identifier（compact 不再靠字母序藏 premium）
        candidates.sort {
            if $0.tier != $1.tier { return $0.tier < $1.tier }
            if $0.qualityRaw != $1.qualityRaw { return $0.qualityRaw > $1.qualityRaw }
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            return $0.item.voice.identifier < $1.item.voice.identifier
        }
        var seen = Set<String>()
        let deduped = candidates.filter { seen.insert("\($0.item.accent)|\($0.item.canonicalKey792)").inserted }
        // 795 展示排序：rank → tier（同 rank 内高档在前）→ 优先名（悦/丽莲/翰）→ 显示名
        let list = deduped.sorted {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            if $0.tier != $1.tier { return $0.tier < $1.tier }
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            return $0.item.displayName < $1.item.displayName
        }.map(\.item)
        cache795 = (fingerprint, list)
        return list
    }

    /// 本机有没有普通话 premium/enhanced 人声（没有就出下载引导卡；795 compact Siri 不算）
    static func hasNaturalMandarin792() -> Bool {
        curated792().contains { $0.accent == "普通话" && $0.isPremiumOrEnhanced795 }
    }

    /// 朗读时解析声音：选中的还在筛选名单外但本身不是机械音就先用它（迁移会把它换到同名最高档）；
    /// 为空/被过滤/不存在时用最佳普通话自然声；名单全空才退回系统语言默认，避免无声
    static func resolve792(selectedID: String) -> AVSpeechSynthesisVoice? {
        if !selectedID.isEmpty, let v = AVSpeechSynthesisVoice(identifier: selectedID),
           accent795(language: v.language) != nil,
           !isMechanical792(identifier: selectedID, quality: v.quality) {
            return v
        }
        let list = curated792()
        if let best = list.first(where: { $0.accent == "普通话" }) ?? list.first {
            return best.voice
        }
        return AVSpeechSynthesisVoice(language: "zh-CN")
    }
}
