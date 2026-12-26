import Foundation
import SwiftUI
import AVFoundation
import Speech
import ReplayKit
import Translation
import NaturalLanguage

// MARK: - Apple Translation bridge (system translation, on-device language packs)

/// Hosts one TranslationSession for the player screen.
/// 888 隔离：实时字幕与整份字幕共用同一个宿主会话，但每个任务自带 source/target，
/// 进会话前先拿串行锁（实时句优先、久等者提权防饿死），配置不同就换会话再跑，
/// 不再靠共享的 bridge.source 串扰；超时/取消只放弃该任务，队列继续往下走。
@MainActor
final class TranslationBridge: ObservableObject {
    @Published var config: TranslationSession.Configuration?
    private var sink: AsyncStream<Job>.Continuation?
    private var serveToken = 0

    struct Job { let run: (TranslationSession) async -> Void }

    var targetId: String { AppSettings.shared.translateTarget }
    private(set) var lastError: String?

    // 888 串行锁：同一时刻只有一个任务能改配置/用会话
    private final class Waiter888 {
        let id: Int
        let priority: Int
        let since = Date()
        var cont: CheckedContinuation<Bool, Never>?
        init(id: Int, priority: Int) { self.id = id; self.priority = priority }
    }
    private var lockHeld888 = false
    private var waiters888: [Waiter888] = []
    private var cancelledWaiters888: Set<Int> = []
    private var nextWaiterId888 = 0

    private func acquire888(priority: Int) async -> Bool {
        if Task.isCancelled { return false }
        if !lockHeld888, waiters888.isEmpty {
            lockHeld888 = true
            return true
        }
        nextWaiterId888 += 1
        let id = nextWaiterId888
        let waiter = Waiter888(id: id, priority: priority)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                if cancelledWaiters888.remove(id) != nil {
                    c.resume(returning: false)
                } else if Task.isCancelled {
                    c.resume(returning: false)
                } else {
                    waiter.cont = c
                    waiters888.append(waiter)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancelWaiter888(id) }
        }
    }

    private func cancelWaiter888(_ id: Int) {
        if let i = waiters888.firstIndex(where: { $0.id == id }) {
            let w = waiters888.remove(at: i)
            w.cont?.resume(returning: false)
            w.cont = nil
        } else {
            cancelledWaiters888.insert(id)
        }
    }

    private func release888() {
        guard !waiters888.isEmpty else { lockHeld888 = false; return }
        // 实时句（priority 1）优先；等超过 20 秒的整份批次提权，避免被实时句饿死
        var best = 0
        var bestScore = Int.min
        for (i, w) in waiters888.enumerated() {
            let score = w.priority * 10 + (Date().timeIntervalSince(w.since) > 20 ? 25 : 0) - i
            if score > bestScore { bestScore = score; best = i }
        }
        let w = waiters888.remove(at: best)
        // 锁直接转交，不释放
        w.cont?.resume(returning: true)
        w.cont = nil
    }

    private func ensureConfig888(source: Locale.Language?, target: Locale.Language) {
        if config?.target != target || config?.source != source || config == nil {
            sink?.finish(); sink = nil
            config = TranslationSession.Configuration(source: source, target: target)
        } else if sink == nil {
            config?.invalidate()
        }
    }

    /// Called from the view's translationTask closure.
    func serve(_ session: TranslationSession) async {
        let (stream, cont) = AsyncStream<Job>.makeStream()
        serveToken += 1
        let token = serveToken
        sink = cont
        for await job in stream { await job.run(session) }
        if serveToken == token { sink = nil }
    }

    /// 888 单任务执行：结果与错误一起返回，不再靠共享 lastError 猜（实时/整份会互相覆盖）。
    /// 超时或调用方取消时立即返回并释放锁；底层会话调用若不响应取消会被放弃，
    /// serve 循环不等它，下一任务照常进（同会话并发由系统会话内部排队，未真机验证）。
    func perform888<T>(source: Locale.Language?, target: Locale.Language,
                       priority: Int, timeout: TimeInterval, timeoutMessage: String,
                       work: @escaping (TranslationSession) async -> (T?, String?)) async -> (T?, String?) {
        guard await acquire888(priority: priority) else { return (nil, "翻译已取消") }
        defer { release888() }
        if Task.isCancelled { return (nil, "翻译已取消") }
        ensureConfig888(source: source, target: target)
        var waited = 0
        while sink == nil, waited < 200 {
            if Task.isCancelled { return (nil, "翻译已取消") }
            try? await Task.sleep(nanoseconds: 50_000_000)
            waited += 1
        }
        guard let sink else {
            lastError = "系统翻译没有启动：请确认播放页还在前台，或到「设置 › App › 翻译」确认已下载对应语言"
            return (nil, lastError)
        }
        let once = ResumeOnce<(T?, String?)>()
        let job = Job { s in
            // 还没轮到就已超时/取消的任务直接跳过，不占会话
            if once.isResumed888 { return }
            Task { once.resume(await work(s)) }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                once.resume((nil, timeoutMessage))
            }
            _ = await once.wait888()
        }
        if case .terminated = sink.yield(job) {
            once.resume((nil, "系统翻译会话已结束，请重试"))
        }
        let result = await withTaskCancellationHandler {
            await once.wait888()
        } onCancel: {
            once.resume((nil, "翻译已取消"))
        }
        lastError = result.1
        return result
    }

    /// 888 实时单句：源语言明确给会话（识别语言），15 秒超时不堵整份翻译队列
    func translateResult888(_ text: String, source: Locale.Language?, target: Locale.Language) async -> (String?, String?) {
        let t = text.trimmed
        guard !t.isEmpty else { return (nil, "没有可翻译的原文") }
        return await perform888(source: source, target: target, priority: 1, timeout: 15,
                                timeoutMessage: "实时翻译超时：请到「设置 › App › 翻译」确认已下载对应语言") { s -> (String?, String?) in
            do {
                let r = try await s.translate(t)
                let out = r.targetText.trimmed
                return out.isEmpty ? (nil, "系统翻译没有返回译文") : (out, nil)
            } catch {
                return (nil, "系统翻译失败：" + error.localizedDescription)
            }
        }
    }

    func translate(_ text: String) async -> String? {
        await translateResult888(text, source: nil,
                                 target: Locale.Language(identifier: targetId)).0
    }

    /// 888 整份批次：部分响应（缺句/重号/空译文）一律判失败，不再拿原文补齐冒充译文
    func translateBatchResult888(_ texts: [String], source: Locale.Language?,
                                 target: Locale.Language) async -> ([String]?, String?) {
        await perform888(source: source, target: target, priority: 0, timeout: 120,
                         timeoutMessage: "系统翻译超时：请到「设置 › App › 翻译」确认已下载对应语言") { s -> ([String]?, String?) in
            let reqs = texts.enumerated().map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
            do { try await s.prepareTranslation() } catch {
                return (nil, "系统翻译语言包未就绪：" + error.localizedDescription + "（请到「设置 › App › 翻译」下载对应语言后重试）")
            }
            let rs: [TranslationSession.Response]
            do { rs = try await s.translations(from: reqs) } catch {
                return (nil, "系统翻译失败：" + error.localizedDescription)
            }
            var out = [String?](repeating: nil, count: texts.count)
            for r in rs {
                guard let i = Int(r.clientIdentifier ?? ""), i >= 0, i < out.count, out[i] == nil else {
                    return (nil, "系统翻译返回的句序对不上（共 \(texts.count) 句），已中止，未保存不完整译文")
                }
                let v = r.targetText.trimmed
                if v.isEmpty, !texts[i].trimmed.isEmpty {
                    return (nil, "系统翻译有句子没有译文（第 \(i + 1)/\(texts.count) 句），已中止，未保存不完整译文")
                }
                out[i] = r.targetText
            }
            let missing = out.enumerated().filter { $0.element == nil }.map { $0.offset + 1 }
            guard missing.isEmpty else {
                return (nil, "系统翻译只返回了 \(texts.count - missing.count)/\(texts.count) 句（缺第 \(missing.prefix(5).map(String.init).joined(separator: "、")) 句），已中止，未保存不完整译文")
            }
            return (out.map { $0 ?? "" }, nil)
        }
    }

    func translateBatch(_ texts: [String]) async -> [String]? {
        await translateBatchResult888(texts, source: nil,
                                      target: Locale.Language(identifier: targetId)).0
    }
}

/// continuation 只恢复一次（正常结果/超时/取消谁先到算谁）；888 支持先恢复后等待、多等待者
final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T?
    private var hasValue = false
    private var storedCont: CheckedContinuation<T, Never>?
    private var waiters: [CheckedContinuation<T, Never>] = []

    var cont: CheckedContinuation<T, Never>? {
        get { lock.lock(); defer { lock.unlock() }; return storedCont }
        set {
            lock.lock()
            if hasValue, let v = value {
                lock.unlock()
                newValue?.resume(returning: v)
            } else {
                storedCont = newValue
                lock.unlock()
            }
        }
    }

    var isResumed888: Bool { lock.lock(); defer { lock.unlock() }; return hasValue }

    @discardableResult func resume(_ v: T) -> Bool {
        lock.lock()
        guard !hasValue else { lock.unlock(); return false }
        hasValue = true
        value = v
        let c = storedCont; storedCont = nil
        let ws = waiters; waiters = []
        lock.unlock()
        c?.resume(returning: v)
        for w in ws { w.resume(returning: v) }
        return true
    }

    func wait888() async -> T {
        lock.lock()
        if hasValue, let v = value { lock.unlock(); return v }
        lock.unlock()
        return await withCheckedContinuation { c in
            lock.lock()
            if hasValue, let v = value {
                lock.unlock()
                c.resume(returning: v)
            } else {
                waiters.append(c)
                lock.unlock()
            }
        }
    }
}

struct TranslationHost: ViewModifier {
    @ObservedObject var bridge: TranslationBridge
    func body(content: Content) -> some View {
        content.translationTask(bridge.config) { session in
            await bridge.serve(session)
        }
    }
}

// MARK: - Subtitle file translation (srt / vtt / ass → translated srt)

enum SubtitleTranslator {
    struct Cue { var start: String; var end: String; var text: String }

    static func parse(_ raw: String, ext: String) -> [Cue] {
        let s = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if ext == "ass" || ext == "ssa" { return parseASS(s) }
        var cues: [Cue] = []
        for block in s.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let ti = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[ti].components(separatedBy: "-->")
            guard parts.count == 2 else { continue }
            let fix: (String) -> String = { t in
                var x = t.trimmed.components(separatedBy: " ").first ?? ""
                x = x.replacingOccurrences(of: ".", with: ",")
                if x.filter({ $0 == ":" }).count == 1 { x = "00:" + x }
                return x
            }
            let text = lines[(ti + 1)...].joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            if !text.trimmed.isEmpty { cues.append(Cue(start: fix(parts[0]), end: fix(parts[1]), text: text)) }
        }
        return cues
    }

    private static func parseASS(_ s: String) -> [Cue] {
        var fields: [String] = []
        var cues: [Cue] = []
        for line in s.components(separatedBy: "\n") {
            let l = line.trimmed
            if l.hasPrefix("Format:"), fields.isEmpty || l.lowercased().contains("text") {
                fields = l.dropFirst(7).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            } else if l.hasPrefix("Dialogue:"), !fields.isEmpty {
                let body = String(l.dropFirst(9))
                let parts = body.split(separator: ",", maxSplits: fields.count - 1, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == fields.count, let si = fields.firstIndex(of: "start"), let ei = fields.firstIndex(of: "end"),
                      let ti = fields.firstIndex(of: "text") else { continue }
                let text = parts[ti].replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\h", with: " ")
                if text.trimmed.isEmpty { continue }
                cues.append(Cue(start: assTime(parts[si]), end: assTime(parts[ei]), text: text))
            }
        }
        return cues.sorted { $0.start < $1.start }
    }

    private static func assTime(_ t: String) -> String {
        // h:mm:ss.cc → hh:mm:ss,mmm
        let p = t.trimmed.split(separator: ":")
        guard p.count == 3 else { return "00:00:00,000" }
        let sec = p[2].split(separator: ".")
        let h = Int(p[0]) ?? 0, m = Int(p[1]) ?? 0, s = Int(sec.first ?? "0") ?? 0
        let cs = sec.count > 1 ? (Int(sec[1]) ?? 0) * (sec[1].count == 2 ? 10 : 1) : 0
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, cs)
    }

    static func translateFile(_ url: URL, bridge: TranslationBridge, bilingual: Bool) async throws -> URL {
        let data = try Data(contentsOf: url)
        guard let raw = SubtitleService.decode(data) else { throw AppError.message("无法读取字幕文件") }
        let cues = parse(raw, ext: url.pathExtension.lowercased())
        guard !cues.isEmpty else { throw AppError.message("字幕里没有可翻译的文本（图形字幕不支持翻译）") }
        // 888 目标语言在开工时定格，中途改设置不串到这份；源语言只随本任务传，不写共享状态
        let targetId = await MainActor.run { bridge.targetId }
        let target = Locale.Language(identifier: targetId)
        // 888 抽样全片（原只看前 80 句，片头字幕组信息会误判源语言）
        let step = max(1, cues.count / 80)
        let sample = stride(from: 0, to: cues.count, by: step).prefix(80).map { cues[$0].text }.joined(separator: " ")
        let rec = NLLanguageRecognizer(); rec.processString(sample)
        let src: Locale.Language? = rec.dominantLanguage.flatMap { $0 == .undetermined ? nil : Locale.Language(identifier: $0.rawValue) }
        if let src, src.languageCode == target.languageCode,
           src.maximalIdentifier == target.maximalIdentifier || src == target {
            throw AppError.message("这份字幕已经是目标语言，不用翻译")
        }
        var translated: [String] = []
        let chunk = 200
        var i = 0
        while i < cues.count {
            if Task.isCancelled { throw CancellationError() }
            let part = cues[i..<min(i + chunk, cues.count)].map { $0.text.replacingOccurrences(of: "\n", with: " ") }
            let (t, err) = await bridge.translateBatchResult888(part, source: src, target: target)
            if Task.isCancelled { throw CancellationError() }
            guard let t, t.count == part.count else {
                throw AppError.message((err ?? "系统翻译不可用：请在「设置 › App › 翻译」下载对应语言，或检查目标语言设置")
                    + "（第 \(i + 1)–\(i + part.count) 句，未保存不完整译文）")
            }
            translated += t
            i += chunk
        }
        guard translated.count == cues.count else {
            throw AppError.message("系统翻译句数对不上（\(translated.count)/\(cues.count)），未保存不完整译文")
        }
        if Task.isCancelled { throw CancellationError() }
        var out = ""
        for (n, c) in cues.enumerated() {
            out += "\(n + 1)\n\(c.start) --> \(c.end)\n\(translated[n])\n"
            if bilingual { out += c.text.replacingOccurrences(of: "\n", with: " ") + "\n" }
            out += "\n"
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("subs", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent("translated-\(UUID().uuidString.prefix(8)).srt")
        try out.data(using: .utf8)!.write(to: dst)
        return dst
    }
}

// MARK: - AI live subtitles: app audio (ReplayKit in-app capture) → speech recognition → optional translation

/// Thread-safe audio pipe from ReplayKit's capture queue into the current recognition request.
/// 888 采集/转换出错不再吞：记下错误与最后喂音时间，LiveCaptioner 的 watchdog 明说并关掉假开启。
final class SpeechAudioPipe: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var converter: AVAudioConverter?
    private var inFormat: AVAudioFormat?
    let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var lastLevel: Float = 0
    private var lastFeedAt: Date?
    private var feedError: String?

    func setRequest(_ r: SFSpeechAudioBufferRecognitionRequest?) { lock.lock(); request = r; lock.unlock() }

    func reset888() {
        lock.lock()
        lastLevel = 0; lastFeedAt = nil; feedError = nil
        lock.unlock()
    }

    func recordCaptureError888(_ error: Error) {
        lock.lock(); feedError = "录制采集出错：" + error.localizedDescription; lock.unlock()
    }

    func snapshot888() -> (lastFeed: Date?, level: Float, error: String?) {
        lock.lock(); defer { lock.unlock() }
        return (lastFeedAt, lastLevel, feedError)
    }

    private func recordError888(_ message: String) {
        lock.lock(); if feedError == nil { feedError = message }; lock.unlock()
    }

    func feed(_ sb: CMSampleBuffer) {
        guard let fd = CMSampleBufferGetFormatDescription(sb),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fd) else {
            recordError888("采集到的音频格式读不出来"); return
        }
        var asbd = asbdPtr.pointee
        guard let fmt = AVAudioFormat(streamDescription: &asbd) else {
            recordError888("采集到的音频格式不支持"); return
        }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sb))
        guard frames > 0, let inBuf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames) else { return }
        inBuf.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, at: 0, frameCount: Int32(frames), into: inBuf.mutableAudioBufferList) == noErr else {
            recordError888("采集到的音频数据拷贝失败"); return
        }

        lock.lock(); defer { lock.unlock() }
        guard let request else { return }
        if converter == nil || inFormat != fmt {
            converter = AVAudioConverter(from: fmt, to: outFormat)
            inFormat = fmt
        }
        guard let converter else { feedError = "音频格式转换器建不起来"; return }
        let cap = AVAudioFrameCount(Double(frames) * outFormat.sampleRate / max(fmt.sampleRate, 1)) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }
        var given = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return inBuf
        }
        if let err {
            feedError = "音频格式转换失败：" + err.localizedDescription
            return
        }
        if out.frameLength > 0 {
            if let ch = out.floatChannelData?[0] {
                var peak: Float = 0
                for i in 0..<Int(out.frameLength) { peak = max(peak, abs(ch[i])) }
                lastLevel = peak
            }
            lastFeedAt = Date()
            feedError = nil
            request.append(out)
        }
    }
}

@MainActor
final class LiveCaptioner: ObservableObject {
    @Published var running = false
    @Published var starting888 = false
    @Published var original = ""
    @Published var translated = ""
    @Published var status: String?
    /// 888 开着但没字幕/翻译失败时的明说（叠加层直接显示，不再假装正常）
    @Published var notice888: String?
    /// 888 本次识别是否真在本机（nil = 没在跑）；非本机文案不许称只在本机
    @Published var onDevice888: Bool?

    var bridge: TranslationBridge?
    private let pipe = SpeechAudioPipe()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var startToken888 = 0
    private var currentFull = ""
    private var lastChange = Date()
    private var requestStarted = Date()
    private var watchdog: Timer?
    private var clearTask: Task<Void, Never>?
    private var translateTask888: Task<Void, Never>?
    private var commitSeq888 = 0
    private var lastCommitted = ""
    private var lastCommitAt888 = Date.distantPast
    private var speechLocale888 = ""
    private var startedAt888 = Date()
    private var lastTextAt888 = Date()
    private var heardSound888 = false
    private var consecutiveErrors888 = 0
    private var noticeKind888 = ""

    /// 面板行副标题：真状态（含失败原因/非本机），不再只报「已开启」
    var detail888: String {
        if starting888 { return "正在开启…" }
        if running {
            if onDevice888 == true { return "已开启 · 本机识别" }
            if onDevice888 == false { return "已开启 · 非本机识别（可能用 Apple 服务器）" }
            return "已开启 · 边播边识别语音"
        }
        return status ?? "边播边识别语音"
    }

    func start() async {
        guard !running, !starting888 else { return }
        starting888 = true
        status = nil
        setNotice888(nil, kind: "")
        startToken888 += 1
        let token = startToken888
        let auth = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        guard token == startToken888 else { return }   // 等授权时被关掉，不许复活
        guard auth == .authorized else {
            starting888 = false
            status = auth == .restricted
                ? "这台设备限制了语音识别，AI 字幕开不了"
                : "请在「设置 › 隐私与安全性 › 语音识别」允许 Hark 影音"
            return
        }
        let lang = AppSettings.shared.aiSpeechLocale
        speechLocale888 = lang
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: lang)), r.isAvailable else {
            starting888 = false
            status = "这台 iPhone 不支持该语言的语音识别（换个影片原声语言试试）"
            return
        }
        recognizer = r
        onDevice888 = r.supportsOnDeviceRecognition
        pipe.reset888()
        newRequest()
        let rec = RPScreenRecorder.shared()
        rec.isMicrophoneEnabled = false
        let pipe = self.pipe
        do {
            try await rec.startCapture(handler: { sb, type, err in
                if let err { pipe.recordCaptureError888(err); return }
                guard type == .audioApp else { return }
                pipe.feed(sb)
            })
        } catch {
            guard token == startToken888 else { return }
            starting888 = false
            onDevice888 = nil
            status = r.supportsOnDeviceRecognition
                ? "需要允许「录制屏幕」才能识别影片声音（不会保存录制内容，本机识别）"
                : "需要允许「录制屏幕」才能识别影片声音（不会保存录制内容；该语言不支持本机识别，音频可能发送到 Apple 服务器）"
            stopRecognition()
            return
        }
        guard token == startToken888 else {
            // 开启途中被关：把刚起来的采集停掉，不置 running
            if rec.isRecording { rec.stopCapture { _ in } }
            stopRecognition()
            return
        }
        guard rec.isRecording else {
            starting888 = false
            onDevice888 = nil
            status = "屏幕录制没有真正启动，AI 字幕未开启"
            stopRecognition()
            return
        }
        running = true
        starting888 = false
        startedAt888 = Date()
        lastTextAt888 = Date()
        heardSound888 = false
        consecutiveErrors888 = 0
        status = r.supportsOnDeviceRecognition
            ? "AI 字幕已开启（本机识别）"
            : "AI 字幕已开启（该语言不支持本机识别，音频可能发送到 Apple 服务器）"
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkRotate() }
        }
    }

    func stop() {
        startToken888 += 1
        starting888 = false
        running = false
        watchdog?.invalidate(); watchdog = nil
        if RPScreenRecorder.shared().isRecording { RPScreenRecorder.shared().stopCapture { _ in } }
        stopRecognition()
        translateTask888?.cancel(); translateTask888 = nil
        clearTask?.cancel(); clearTask = nil
        commitSeq888 += 1
        original = ""; translated = ""
        currentFull = ""; lastCommitted = ""
        setNotice888(nil, kind: "")
        onDevice888 = nil
        status = nil
        pipe.reset888()
    }

    /// 888 出错就真关并把原因留在 status（面板副标题可见），不留假开启
    private func fail888(_ message: String) {
        stop()
        status = message
    }

    /// 888 面板里换原声语言后重启识别（语言在 start 时定格）
    func restart888() async {
        guard running || starting888 else { return }
        stop()
        await start()
    }

    private func stopRecognition() {
        pipe.setRequest(nil)
        request?.endAudio()
        task?.cancel()
        task = nil; request = nil
    }

    private func newRequest() {
        guard let recognizer else { return }
        generation += 1
        let gen = generation
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.addsPunctuation = true
        req.taskHint = .dictation
        let oldReq = request
        let oldTask = task
        request = req
        pipe.setRequest(req)
        oldReq?.endAudio()
        oldTask?.cancel()
        requestStarted = Date()
        lastChange = Date()
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            if let result {
                let text = result.bestTranscription.formattedString
                let final = result.isFinal
                Task { @MainActor in self?.handle(text: text, final: final, gen: gen) }
            } else if let error {
                Task { @MainActor in self?.handleError888(error, gen: gen) }
            }
        }
    }

    private func handleError888(_ error: Error, gen: Int) {
        guard gen == generation, running || starting888 else { return }
        let ns = error as NSError
        // 1110 没听见语音（静默段）/ 216 任务被取消：不是故障，静默段换新请求继续
        if ns.code == 1110 {
            if running { newRequest() }
            return
        }
        if ns.code == 216 { return }
        consecutiveErrors888 += 1
        if !running || consecutiveErrors888 >= 3 {
            fail888("AI 字幕识别出错：" + error.localizedDescription + "（已关闭）")
        } else {
            setNotice888("AI 字幕识别出错，正在重试：" + error.localizedDescription, kind: "retry")
            newRequest()
        }
    }

    private func setNotice888(_ text: String?, kind: String) {
        notice888 = text
        noticeKind888 = kind
    }

    private func handle(text: String, final: Bool, gen: Int) {
        guard gen == generation, running || starting888 else { return }
        if !text.trimmed.isEmpty {
            lastTextAt888 = Date()
            consecutiveErrors888 = 0
            if noticeKind888 == "watchdog" || noticeKind888 == "retry" { setNotice888(nil, kind: "") }
        }
        if text != currentFull {
            currentFull = text
            original = Self.tail(text)
            lastChange = Date()
            // 888 新原文一出现就撤掉上一句译文，不许旧译文配新原文
            if text.trimmed != lastCommitted { translated = "" }
        }
        clearTask?.cancel()
        if final { commit(text) }
    }

    /// Rotate the request on a pause (one subtitle line per utterance) or every 45 s.
    /// 888 同时做真状态巡检：采集出错/录制被系统停/识别器不可用 → 明说并关；
    /// 长时间没声音/没识别到语音 → 叠加层明说，不假装有字幕。
    private func checkRotate() {
        guard running else { return }
        let snap = pipe.snapshot888()
        if let e = snap.error {
            fail888("AI 字幕" + e + "（已关闭）")
            return
        }
        if !RPScreenRecorder.shared().isRecording {
            fail888("屏幕录制已停止，AI 字幕已关闭")
            return
        }
        if recognizer?.isAvailable == false {
            fail888("语音识别服务不可用了，AI 字幕已关闭")
            return
        }
        if snap.level > 0.01 { heardSound888 = true }
        let now = Date()
        if noticeKind888 != "translate" {
            if snap.lastFeed == nil, now.timeIntervalSince(startedAt888) > 8 {
                setNotice888("AI 字幕已开启，但还没有采集到影片声音（确认正在播放且有声音）", kind: "watchdog")
            } else if now.timeIntervalSince(lastTextAt888) > 15 {
                setNotice888(heardSound888
                    ? "AI 字幕已开启，但暂未识别到语音（检查影片原声语言是否选对）"
                    : "AI 字幕已开启，但未检测到声音（检查音量和音轨）", kind: "watchdog")
            } else if noticeKind888 == "watchdog" {
                setNotice888(nil, kind: "")
            }
        }
        let idle = now.timeIntervalSince(lastChange)
        let age = now.timeIntervalSince(requestStarted)
        if (!currentFull.isEmpty && idle > 0.9) || age > 45 {
            let pending = currentFull
            currentFull = ""
            newRequest()
            if !pending.isEmpty { commit(pending) }
        }
    }

    private func commit(_ text: String) {
        let t = text.trimmed
        guard !t.isEmpty else { return }
        let now = Date()
        // 888 同句重复：短时间内 final+轮换双发只算一次；隔久了/已清屏的同句照常重新显示+翻译，不卡住
        if t == lastCommitted, now.timeIntervalSince(lastCommitAt888) < 2.5, !original.isEmpty { return }
        lastCommitted = t
        lastCommitAt888 = now
        commitSeq888 += 1
        let seq = commitSeq888
        let shown = Self.tail(t)
        original = shown
        translated = ""
        if noticeKind888 == "translate" { setNotice888(nil, kind: "") }
        translateTask888?.cancel()
        translateTask888 = nil
        if AppSettings.shared.aiTranslate, let bridge {
            let source = Locale.Language(identifier: speechLocale888.isEmpty ? AppSettings.shared.aiSpeechLocale : speechLocale888)
            let target = Locale.Language(identifier: AppSettings.shared.translateTarget)
            // 同语言同文字（如英语→English、普通话→简体）不用翻；粤语→简体这类文字不同照翻
            let script888: (Locale.Language) -> String? = { lang in
                lang.maximalIdentifier.split(separator: "-").map(String.init).first { $0.count == 4 }
            }
            let sameLang888 = source.languageCode == target.languageCode
                && (script888(source) == nil || script888(target) == nil || script888(source) == script888(target))
            if !sameLang888 {
                translateTask888 = Task { [weak self] in
                    let (tr, err) = await bridge.translateResult888(t, source: source, target: target)
                    guard let self, seq == self.commitSeq888, self.running, !Task.isCancelled, self.original == shown else { return }
                    if let tr, !tr.trimmed.isEmpty {
                        self.translated = Self.tail(tr)
                    } else {
                        self.translated = ""
                        self.setNotice888("实时翻译失败：" + (err ?? "系统翻译没有返回译文") + "，只显示原文", kind: "translate")
                    }
                }
            }
        }
        clearTask?.cancel()
        clearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, !Task.isCancelled, seq == self.commitSeq888, self.original == shown else { return }
            self.original = ""; self.translated = ""
        }
    }

    static func tail(_ s: String, max: Int = 70) -> String {
        guard s.count > max else { return s }
        let cut = s.suffix(max)
        if let sp = cut.firstIndex(where: { $0 == " " || $0 == "，" || $0 == "," || $0 == "。" }) { return String(cut[cut.index(after: sp)...]) }
        return String(cut)
    }
}

struct LiveCaptionOverlay: View {
    @ObservedObject var captioner: LiveCaptioner
    var controlsVisible: Bool = false   // 814 控件显示时字幕抬高避开底栏
    @ObservedObject private var style = SubtitleStyle.shared
    private func f(_ size: Double, _ w: Font.Weight) -> Font {
        let sz = size * style.scale / 100
        let wt: Font.Weight = [w, .semibold, .bold, .heavy][max(0, min(3, style.weight))]
        return style.font.isEmpty ? .system(size: sz, weight: wt) : .custom(style.font, size: sz).weight(wt)
    }
    var body: some View {
        VStack {
            Spacer()
            if captioner.running, !(captioner.original.isEmpty && captioner.translated.isEmpty && captioner.notice888 == nil) {
                VStack(spacing: 4) {
                    if AppSettings.shared.aiTranslate, !captioner.translated.isEmpty {
                        Text(captioner.translated).font(f(19, .semibold))
                    }
                    if !captioner.original.isEmpty,
                       AppSettings.shared.aiShowOriginal || !AppSettings.shared.aiTranslate || captioner.translated.isEmpty {
                        Text(captioner.original).font(f(AppSettings.shared.aiTranslate ? 14 : 19, .medium))
                            .opacity(AppSettings.shared.aiTranslate ? 0.85 : 1)
                    }
                    if let notice = captioner.notice888 {
                        Text(notice).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.orange)
                    }
                }
                .foregroundStyle(style.swiftUIColor)
                .shadow(color: .black.opacity(style.outline == 0 ? 0 : 1), radius: 2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.black.opacity(style.background ? style.backgroundOpacity : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 24)
                .padding(.bottom, controlsVisible ? 110 : 24)   // 814 用户值
            }
        }
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: controlsVisible)
        .animation(.easeOut(duration: 0.15), value: captioner.original)
    }
}

/// 888 AI 面板语言入口（播放器字幕面板共用）：原声语言/翻译目标/实时翻译开关，
/// 之前只能去设置页改，面板里选错语言只能干瞪眼。深色面板样式，字号锁定。
struct AILanguageRows888: View {
    @ObservedObject var captioner: LiveCaptioner
    @ObservedObject private var settings = AppSettings.shared

    private var speechName: String {
        AILanguages.speech.first { $0.0 == settings.aiSpeechLocale }?.1 ?? settings.aiSpeechLocale
    }
    private var targetName: String {
        AILanguages.targets.first { $0.0 == settings.translateTarget }?.1 ?? settings.translateTarget
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            menuRow888(title: "影片原声语言", value: speechName) {
                ForEach(AILanguages.speech, id: \.0) { l in
                    Button(l.1) {
                        settings.aiSpeechLocale = l.0
                        if captioner.running || captioner.starting888 {
                            Task { await captioner.restart888() }
                        }
                    }
                }
            }
            menuRow888(title: "翻译成", value: targetName) {
                ForEach(AILanguages.targets, id: \.0) { l in
                    Button(l.1) { settings.translateTarget = l.0 }
                }
            }
            toggleRow888(title: "用系统翻译翻成目标语言", isOn: $settings.aiTranslate)
            toggleRow888(title: "同时显示原文", isOn: $settings.aiShowOriginal)
                .disabled(!settings.aiTranslate)
                .opacity(settings.aiTranslate ? 1 : 0.4)
            Text("原声语言选错会识别不到字幕。某种语言若不支持本机识别，识别音频可能发送到 Apple 服务器；不会保存录制内容。")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.vertical, 6)
        }
    }

    private func menuRow888<Content: View>(title: String, value: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 15)).foregroundStyle(.white)
                Spacer(minLength: 12)
                Text(value).font(.system(size: 15)).foregroundStyle(.white.opacity(0.55))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toggleRow888(title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 15)).foregroundStyle(.white)
            Spacer(minLength: 12)
            Toggle("", isOn: isOn).labelsHidden()
        }
        .frame(minHeight: 44)
    }
}

enum AILanguages {
    static let speech: [(String, String)] = [("en-US", "英语"), ("ja-JP", "日语"), ("ko-KR", "韩语"), ("zh-CN", "普通话"),
                                             ("zh-HK", "粤语"), ("zh-TW", "台湾国语"), ("fr-FR", "法语"), ("de-DE", "德语"),
                                             ("es-ES", "西班牙语"), ("it-IT", "意大利语"), ("ru-RU", "俄语"), ("pt-BR", "葡萄牙语")]
    static let targets: [(String, String)] = [("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"), ("en", "English"), ("ja", "日本語"), ("ko", "한국어")]
}
