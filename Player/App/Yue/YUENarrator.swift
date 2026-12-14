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

// MARK: - 页面 6：听书播放页

struct YUEListenView: View {
    @ObservedObject var narrator: YUENarrator
    let book: YUEBook
    let chapterTitle: String
    @Environment(\.colorScheme) private var scheme
    /// 当前句卡片字号（2026-12-13）：15–28，步长 1
    @AppStorage("listenFontSize") private var listenFontSize: Double = 20
    @State private var showVoices = false

    private var accent: Color { Color.bookAccent(book, dark: scheme == .dark) }
    private static let listenFontRange: ClosedRange<Double> = 15...28

    // 仿 Apple 图书有声书播放页：封面色渐变背景 + 大封面 + 当前句卡片 + 大号播放控件 + 底部胶囊菜单
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: book.coverHex).opacity(scheme == .dark ? 0.55 : 0.35),
                                    Color(.systemBackground)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 22) {
                    Capsule().fill(.secondary.opacity(0.4)).frame(width: 36, height: 5).padding(.top, 8)

                    YUECover(book: book).frame(width: 170, height: 246)
                        .scaleEffect(narrator.isPlaying ? 1 : 0.9)           // 暂停时封面微缩，同 Apple 播放页
                        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: narrator.isPlaying)
                        .padding(.top, 6)

                    VStack(spacing: 4) {
                        Text(book.title).font(.system(.title3, design: .serif).weight(.bold))
                        Text(chapterTitle).font(.subheadline).foregroundStyle(.secondary)
                    }

                    // 当前朗读的句子
                    Text(narrator.current.replacingOccurrences(of: "\u{2029}", with: ""))
                        .font(.system(size: listenFontSize, design: .serif)).lineSpacing(6)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.6)                              // 长句+大字号时整体缩小，不撑高卡片
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(16)
                        .frame(height: 128)                                    // 卡片固定高度（缩小到一屏放得下菜单）：调字号时下面不跳动
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contentTransition(.opacity)
                        .animation(.easeOut, value: narrator.index)
                        .animation(.easeOut(duration: 0.2), value: listenFontSize)

                    // 进度
                    VStack(spacing: 6) {
                        ProgressView(value: narrator.progress).tint(accent)
                        HStack {
                            Text("第 \(narrator.index + 1) 句")
                            Spacer()
                            if narrator.isLoading { ProgressView().controlSize(.mini) }
                            Spacer()
                            Text("共 \(narrator.sentences.count) 句")
                        }
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }

                    // 播放控件
                    HStack(spacing: 18) {
                        control("backward.end.fill", 20) { narrator.skip(-1) }
                        control("gobackward", 26) { narrator.skipParagraph(false) }
                        Button { narrator.toggle() } label: {
                            Image(systemName: narrator.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 30, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 76, height: 76)
                                .background(Circle().fill(accent))
                                .shadow(color: accent.opacity(0.4), radius: 12, y: 6)
                        }
                        .contentTransition(.symbolEffect(.replace))
                        control("goforward", 26) { narrator.skipParagraph(true) }
                        control("forward.end.fill", 20) { narrator.skip(1) }
                    }

                    if let err = narrator.lastError {
                        Label("\(err)，本句已改用系统语音", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
                    }

                    // 底部胶囊菜单：语速 / 字号 / 定时 / 声音
                    HStack(spacing: 10) {
                        pill(String(format: "%gx", narrator.rate), "speedometer") {
                            Picker("语速", selection: $narrator.rate) {
                                ForEach(YUENarrator.rates, id: \.self) { Text(String(format: "%gx", $0)).tag($0) }
                            }
                        }
                        fontSizePill
                        pill(narrator.sleepRemaining > 0 ? sleepText : "定时", "alarm") {
                            Picker("定时关闭", selection: $narrator.sleep) {
                                ForEach(YUENarrator.SleepTimer.allCases) { Text($0.rawValue).tag($0) }
                            }
                        }
                        voicePill
                    }

                    if narrator.engine == .kokoro {
                        HStack {
                            Image(systemName: "server.rack").foregroundStyle(.secondary)
                            TextField("Kokoro 服务器 http://IP:8880", text: $narrator.kokoroServer)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .keyboardType(.URL)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 30)
            }
        }
        .tint(accent)
        .sheet(isPresented: $showVoices) {
            YUEVoicePickerView(narrator: narrator, accent: accent)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    /// 字号胶囊「⁻A⁺」：中间大 A，左上角小「−」、右上角小「+」；点左半边减小、右半边增大，到边界变灰
    private var fontSizePill: some View {
        let canDown = listenFontSize > Self.listenFontRange.lowerBound
        let canUp = listenFontSize < Self.listenFontRange.upperBound
        return ZStack {
            HStack(spacing: 0) {
                fontStep(enabled: canDown, label: "减小字号") {
                    listenFontSize = max(Self.listenFontRange.lowerBound, listenFontSize - 1)
                }
                fontStep(enabled: canUp, label: "增大字号") {
                    listenFontSize = min(Self.listenFontRange.upperBound, listenFontSize + 1)
                }
            }
            HStack(alignment: .top, spacing: 1) {
                Text("−").font(.system(size: 12, weight: .bold)).opacity(canDown ? 1 : 0.3)
                    .offset(y: -2)
                Text("A").font(.system(size: 22, weight: .semibold, design: .serif))
                Text("+").font(.system(size: 12, weight: .bold)).opacity(canUp ? 1 : 0.3)
                    .offset(y: -2)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .foregroundStyle(.primary)
        .accessibilityElement(children: .contain)
        .accessibilityValue("字号 \(Int(listenFontSize))")
    }

    private func fontStep(enabled: Bool, label: String, _ change: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { change() }
        } label: {
            Color.clear.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// 「音色」按钮：与其他胶囊同一排布，图标用通用的「说话人+声波」让人一眼看出是朗读声音；
    /// 文字为当前音色短名，系统默认时显示「音色」
    private var voicePill: some View {
        let v = YUEVoiceCatalog.current(narrator)
        return Button { showVoices = true } label: {
            Image(systemName: "person.wave.2").font(.system(size: 17))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(YUEPressScaleStyle())
        .foregroundStyle(.primary)
        .accessibilityLabel("音色：\(v.name)")
    }

    private var sleepText: String {
        let r = Int(narrator.sleepRemaining)
        return "\(r / 60):\(String(format: "%02d", r % 60))"
    }

    private func control(_ icon: String, _ size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: size, weight: .semibold)).frame(width: 48, height: 48) }
            .foregroundStyle(.primary)
    }

    /// 胶囊菜单按钮：图标 + 当前值，点开是选择菜单
    private func pill<C: View>(_ title: String, _ icon: String, @ViewBuilder _ content: () -> C) -> some View {
        Menu { content() } label: {
            Image(systemName: icon).font(.system(size: 17))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(YUEPressScaleStyle())
        .foregroundStyle(.primary)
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
                Image(systemName: narrator.isPlaying ? "pause.fill" : "play.fill").frame(width: 40, height: 40)
            }
            Button(action: open) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("听书中 · \(chapterTitle)").font(.caption.weight(.semibold))
                    Text(String(format: "%gx", narrator.rate)).font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { narrator.stop() } label: { Image(systemName: "xmark").frame(width: 40, height: 40) }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .padding(.horizontal, 24)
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
