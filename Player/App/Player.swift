import Foundation
import UniformTypeIdentifiers
import SwiftUI
import UIKit
import AVFoundation
import VLCKitSPM
import Combine

@MainActor
final class PlaybackRouter: ObservableObject {
    static let shared = PlaybackRouter()
    @Published var request: PlayRequest?
    /// Show the player without the slide-up; its onAppear snaps to landscape while animations are off,
    /// so playback starts straight in full screen.
    func play(_ r: PlayRequest) {
        guard request == nil else { request = r; return }
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        if phone { UIView.setAnimationsEnabled(false) }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { request = r }
        if phone { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { UIView.setAnimationsEnabled(true) } }
    }
}

struct TrackInfo: Identifiable, Hashable { var id: Int32; var name: String }

@MainActor
final class PlayerController: NSObject, ObservableObject {
    let engine: MediaEngine
    private var styleSub: AnyCancellable?
    @Published var badges: [String] = []
    @Published var mediaBadges: [String] = []   // stays; shown top-centre with the controls
    /// Top-left 「4K HDR10 · HEVC 10bit · 19 Mbps | 沉浸声 · DD+ 5.1」 pill shown once at start.
    struct InfoPill: Equatable { var video: String; var videoSub: String; var audio: String; var audioSub: String }
    @Published var infoPill: InfoPill?
    /// 1.23.105 右上角 VideoQualityBadge：分辨率 / 动态范围 / 编码，播放期间一直保留
    struct VideoQuality: Equatable { var res: String; var range: String; var codec: String; var rate: String = "" }
    @Published var videoQuality: VideoQuality?
    let pipBox = SamplePiP()
    @Published var pipActive = false
    @Published var pipFrozen875 = false   // 875 H18 小窗静帧明说
    private var didBadge = false
    let request: PlayRequest
    var videoView: UIView { engine.view }

    @Published var title: String
    @Published var isPlaying = false
    @Published var buffering = true
    @Published var position: Float = 0
    @Published var timeMs: Int32 = 0
    @Published var lengthMs: Int32 = 0
    @Published var subtitleTracks: [TrackInfo] = []
    @Published var audioTracks: [TrackInfo] = []
    @Published var currentSub: Int32 = -1
    @Published var currentAudio: Int32 = -1
    @Published var rate: Float = 1
    @Published var subDelayMs = 0
    @Published var errorText: String?
    @Published var toast: String?
    @Published var ended = false
    var sleepStopAtEnd840 = false   // 840 更多面板「播完本集」定时：片尾停住不自动下一集
    @Published var loadedSubs: [(name: String, url: URL)] = []
    @Published var translating = false
    /// 888 整份翻译可取消/防竞态：任务句柄+代次，关页或取消后旧任务不许再加载/回存
    private var translateTask888: Task<Void, Never>?
    private var translateGen888 = 0
    private var playerClosed888 = false
    /// 副字幕: "off" | "e:<track id>" (mpv secondary-sid) | "f:<loadedSubs index>" (our own overlay)
    @Published var secondaryKey = "off"
    @Published var secondaryLine = ""
    private var secondaryCues: [SubCue] = []
    /// 888 副字幕解析竞态：每次切换递增，旧解析回来对不上代次就丢弃（关掉后不再复活）
    private var secondaryGen888 = 0
    var engineSecondary: Bool { engine is MPVEngine }
    /// 888 副字幕字号跟随字幕样式设置（原固定 17）：样式 100% = 17pt，夹在 10...34
    var secondaryFontSize888: CGFloat { max(10, min(34, 17 * SubtitleStyle.shared.scale / 100)) }

    // MARK: 888 toast 队列（起播几条依次显示，不再互盖；同 tag 的进度类原地替换）
    private var toastQueue888: [(text: String, tag: String?)] = []
    private var toastTag888: String?
    private var toastGen888 = 0
    func showToast888(_ text: String, tag: String? = nil) {
        if let tag, toast != nil, toastTag888 == tag {
            toast = text
            scheduleToastAdvance888()
            return
        }
        if toast == nil {
            toast = text; toastTag888 = tag
            scheduleToastAdvance888()
        } else if let tag, let i = toastQueue888.firstIndex(where: { $0.tag == tag }) {
            toastQueue888[i] = (text, tag)
        } else if toast != text, toastQueue888.last?.text != text, toastQueue888.count < 5 {
            toastQueue888.append((text, tag))
        }
    }
    private func scheduleToastAdvance888() {
        toastGen888 += 1
        let g = toastGen888
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            guard let self, self.toastGen888 == g else { return }
            if self.toastQueue888.isEmpty {
                self.toast = nil; self.toastTag888 = nil
            } else {
                let n = self.toastQueue888.removeFirst()
                self.toast = n.text; self.toastTag888 = n.tag
                self.scheduleToastAdvance888()
            }
        }
    }

    /// 888 外挂字幕文件 → 引擎轨道 id（回执确认后才记；面板/副字幕同轨判断/断流恢复都靠它）
    private var confirmedExternal888: [URL: Int32] = [:]
    /// 888 用户手动选过字幕轨：自动选轨/自动在线/待加载外挂都不许再覆盖
    private var manualSubPick888 = false
    private var manualSubPickAt888 = Date.distantPast
    private var selectGen888 = 0
    private var audioSelectGen888 = 0

    /// 轨道名是否像这个外挂文件（mpv 外挂轨名多为文件主名，VLC 多为文件名）
    private func trackMatchesFile888(_ t: TrackInfo, name: String, url: URL) -> Bool {
        let tn = t.name.lowercased()
        let stems = [name, url.lastPathComponent].map { ($0 as NSString).deletingPathExtension.lowercased() }
        return stems.contains { !$0.isEmpty && (tn == $0 || tn.contains($0)) }
    }
    /// 当前主字幕是不是这个外挂文件
    private func isMainExternal888(name: String, url: URL) -> Bool {
        guard currentSub >= 0 else { return false }
        if confirmedExternal888[url] == currentSub { return true }
        guard let cur = subtitleTracks.first(where: { $0.id == currentSub }) else { return false }
        return trackMatchesFile888(cur, name: name, url: url)
    }

    func setSecondary(_ key: String) {
        secondaryGen888 += 1
        let gen = secondaryGen888
        secondaryCues = []; secondaryLine = ""
        if engineSecondary { _ = engine.selectSecondarySub(-1) }
        if key == "off" { secondaryKey = "off"; return }
        if key.hasPrefix("e:"), let id = Int32(key.dropFirst(2)) {
            // 888 主副同轨防：同一条轨道不能既是主又是副
            if id == currentSub {
                secondaryKey = "off"
                showToast888("副字幕未开启：不能和主字幕选同一条轨道")
                return
            }
            guard engineSecondary else {
                secondaryKey = "off"
                showToast888("副字幕未开启：当前内核不支持内封副字幕，可选外挂文件作副字幕")
                return
            }
            // 888 图形轨明说：轨道名带 PGS/VobSub 等图形字幕标记的，文本副字幕显示不了
            let tname = (subtitleTracks.first { $0.id == id }?.name ?? "").lowercased()
            if ["pgs", "hdmv", "vobsub", "dvdsub", "dvd_sub", "图形"].contains(where: { tname.contains($0) }) {
                secondaryKey = "off"
                showToast888("副字幕未开启：这条是图形字幕，副字幕只支持文本字幕")
                return
            }
            guard engine.selectSecondarySub(id) else {
                secondaryKey = "off"
                showToast888("副字幕未开启：内核拒绝了这条轨道")
                return
            }
            secondaryKey = key
            return
        }
        if key.hasPrefix("f:"), let i = Int(key.dropFirst(2)), i < loadedSubs.count {
            let sub = loadedSubs[i]
            if isMainExternal888(name: sub.name, url: sub.url) {
                secondaryKey = "off"
                showToast888("副字幕未开启：不能和主字幕选同一个外挂文件")
                return
            }
            // 888 图形/坏文件明说，不假装已开启
            if SubtitleValidator888.graphicExts.contains(sub.url.pathExtension.lowercased())
                || (sub.url.pathExtension.lowercased() == "sub"
                    && (try? Data(contentsOf: sub.url)).map { SubtitleValidator888.isGraphic(ext: "sub", data: $0) } == true) {
                secondaryKey = "off"
                showToast888("副字幕未开启：「\(sub.name)」是图形字幕，副字幕只支持文本字幕")
                return
            }
            if let reason = SubtitleValidator888.validate(url: sub.url, name: sub.name) {
                secondaryKey = "off"
                showToast888("副字幕未开启：「\(sub.name)」\(reason)")
                return
            }
            secondaryKey = key
            let u = sub.url, nm = sub.name
            Task.detached {
                let cues = SubCueParser.parse(url: u)
                await MainActor.run {
                    // 888 竞态：解析期间用户关掉/换了副字幕，旧结果不许复活
                    guard self.secondaryGen888 == gen, self.secondaryKey == key else { return }
                    if cues.isEmpty {
                        self.secondaryKey = "off"; self.secondaryCues = []; self.secondaryLine = ""
                        self.showToast888("副字幕已关闭：「\(nm)」解析不出文本字幕（可能是图形字幕）")
                    } else {
                        self.secondaryCues = cues
                    }
                }
            }
            return
        }
        secondaryKey = "off"
        showToast888("副字幕未开启：这条字幕已经不在列表里了")
    }
    func loadLocalSub(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        // 888 先查大小再读：误选视频文件不整份读进内存
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= 20_000_000 else { showToast888("字幕未加载：文件太大（\(size / 1_000_000)MB），不像字幕文件"); return }
        guard let d = try? Data(contentsOf: url) else { showToast888("字幕未加载：无法读取文件"); return }
        // 888 按原文件名验真（saveTemp 会把未知扩展名改成 .srt，不能让它掩盖坏文件）
        if let reason = SubtitleValidator888.validate(data: d, name: url.lastPathComponent) {
            showToast888("字幕未加载：「\(url.lastPathComponent)」\(reason)")
            return
        }
        guard let f = try? SubtitleService.saveTemp(d, name: url.lastPathComponent) else {
            showToast888("字幕未加载：保存字幕副本失败"); return
        }
        addSubFile(f, name: url.lastPathComponent)
    }
    /// 1.23.50：导入的字幕（手机文件 / 网盘）。系统播放器加载不了外挂字幕：带着字幕切到 MPV，从当前位置接着放
    /// 888 carry 绑定目标视频（来源+文件）并带过期时间：切内核失败/中途退出后，
    /// 残留不再串到无关视频；不匹配或过期的在下个视频起播时直接丢弃。
    struct CarrySub888 {
        let name: String; let url: URL
        let sourceID: UUID; let fileID: String
        let expires: Date
        let onConfirmed: (() -> Void)?
    }
    static var carrySubs888: [CarrySub888] = []
    func addSubFile(_ f: URL, name: String) {
        _ = attachExternalSub851(f, name: name, successToast: "已加载字幕：\(name)")
    }

    /// 888 引擎回执：addSubtitle 无返回值，靠轨道列表验真——新轨道出现（或同名轨道被选中）
    /// 才算加载成功；约 2.8 秒还没出现就是引擎拒绝，明确报失败，不再假成功。
    /// select 只在回执确认后执行，且用户在此期间手动选过轨就不抢。
    private func addSubtitleWithReceipt888(name: String, url: URL, select: Bool,
                                           completion: @escaping (Bool) -> Void) {
        let before = engine.subtitleTracks
        let beforeIDs = Set(before.map(\.id))
        let startedAt = Date()
        engine.addSubtitle(url, select: false)
        var tries = 0
        func poll() {
            DispatchQueue.main.asyncAfter(deadline: .now() + (tries == 0 ? 0.35 : 0.6)) { [weak self] in
                guard let self else { completion(false); return }
                tries += 1
                let tracks = self.engine.subtitleTracks.filter { $0.id >= 0 }
                let fresh = tracks.filter { !beforeIDs.contains($0.id) }
                let matched = fresh.first { self.trackMatchesFile888($0, name: name, url: url) }
                    ?? (fresh.count == 1 ? fresh[0] : nil)
                    ?? tracks.first { self.trackMatchesFile888($0, name: name, url: url) && !before.contains($0) }
                if let m = matched {
                    self.confirmedExternal888[url] = m.id
                    self.subtitleTracks = self.engine.subtitleTracks
                    if select, self.manualSubPickAt888 <= startedAt {
                        self.engine.selectSub(m.id)
                        self.currentSub = self.engine.currentSub
                    }
                    completion(true)
                    return
                }
                if tries < 5 { poll() } else { completion(false) }
            }
        }
        poll()
    }

    /// 851 外挂字幕统一入口（导入/在线/系统翻译/AI 翻译共用）：AV 原生内核没有
    /// 外挂字幕 API（addSubtitle 空实现），必须带着字幕切 MPV 再加载；115 HLS
    /// 切不了（转码流只能原生播）或无切集回调时明确报错，绝不 toast 假成功。
    /// 888 返回 true = 已受理（验真通过、已切 MPV 或已喂引擎等回执），
    /// 真正成功才报 successToast 并回调 onConfirmed（回存网盘等副作用挂这里）；
    /// false = 验真/切换阶段就明确失败。
    @discardableResult
    func attachExternalSub851(_ f: URL, name: String, successToast: String,
                              onConfirmed: (() -> Void)? = nil) -> Bool {
        // 888 第一关验真：扩展名/内容/可解析，坏文件不喂引擎、不回存
        if let reason = SubtitleValidator888.validate(url: f, name: name) {
            showToast888("字幕未加载：「\(name)」\(reason)")
            return false
        }
        if engine is AVEngine {
            if request.hls115 {
                showToast888("115 HLS 转码用原生内核播放，不支持外挂字幕，字幕未加载")
                return false
            }
            guard let next = onNext else {
                showToast888("原生内核不支持外挂字幕，且当前无法切换到 MPV，字幕未加载")
                return false
            }
            Self.carrySubs888.append(CarrySub888(name: name, url: f,
                                                 sourceID: request.source.id, fileID: request.file.id,
                                                 expires: Date().addingTimeInterval(120),
                                                 onConfirmed: onConfirmed))
            showToast888("系统播放器不支持外挂字幕，正在切换到 MPV…")
            var r = request
            r.forceMPV = true
            if timeMs > 0, let k = playable?.resumeKey { Resume.set(k, max(timeMs, 10_001), total: lengthMs) }
            stop()
            next(r)
            return true
        }
        // 已加载过的同一文件：直接切过去，不重复喂引擎
        if loadedSubs.contains(where: { $0.url == f }), let tid = confirmedExternal888[f] {
            didPickTrack = true
            engine.selectSub(tid)
            currentSub = engine.currentSub
            showToast888(successToast)
            onConfirmed?()
            return true
        }
        showToast888("正在加载字幕：\(name)…", tag: "subLoad888")
        addSubtitleWithReceipt888(name: name, url: f, select: true) { [weak self] ok in
            guard let self else { return }
            if ok {
                if !self.loadedSubs.contains(where: { $0.url == f }) { self.loadedSubs.append((name, f)) }
                self.showToast888(successToast)
                onConfirmed?()
            } else {
                self.showToast888("字幕未加载：内核没有接受「\(name)」（轨道未出现），换个字幕试试")
            }
        }
        return true
    }
    let bridge = TranslationBridge()
    let captioner = LiveCaptioner()

    private var timer: Timer?
    private var playable: PlayableMedia?
    /// 888 待加载外挂字幕（起播同名字幕 / AV 切 MPV 带过来的导入字幕）
    struct PendingSub888 {
        let name: String; let url: URL; var select: Bool
        let onConfirmed: (() -> Void)?
    }
    private var pendingSubs: [PendingSub888] = []
    /// 888 字幕延迟统一范围 ±10 秒、按视频持久化（旧：面板 ±5 / 按钮无上限 / 不存）
    static let subDelayLimit888 = 10_000
    private var delayKey888: String { "subDelay888.\(request.source.id.uuidString):\(request.file.id)" }
    /// 888 断流重开前的字幕状态快照（engine.open 会清掉外挂轨/副字幕/延迟，重开后照此恢复）
    private var reopenRestore888: (selectedURL: URL?, selectedName: String?, wasOff: Bool,
                                   secondaryKey: String, secondaryName: String?, secondaryURL: URL?)?
    private var didResume = false
    private var didPickTrack = false
    private var didAutoOnline = false
    private var startedAt = Date()

    // intro / credits
    @Published var segments = SkipSegments()
    @Published var activeSkip: (label: String, to: Int32?)? = nil   // shown as 「跳过片头」 pill; to nil = end
    private var skipped = Set<String>()
    private var segFetched = false
    private(set) lazy var nextRequest: PlayRequest? = Self.findNext(request)
    var onNext: ((PlayRequest) -> Void)?

    /// Series / film key used for manual intro / credits marks.
    var segKey: String {
        if let i = request.itemId { return i }
        return (request.file.path as NSString).deletingLastPathComponent
    }

    init(_ r: PlayRequest) {
        request = r
        // 888 读回本视频上次的字幕延迟（夹在统一范围内）
        subDelayMs = max(-Self.subDelayLimit888, min(Self.subDelayLimit888,
            UserDefaults.standard.integer(forKey: "subDelay888.\(r.source.id.uuidString):\(r.file.id)")))
        title = r.title ?? (r.file.name as NSString).deletingPathExtension
        let localCopy = DownloadStore.shared.localURL(r.source.id.uuidString + ":" + r.file.id) != nil
        // one player UI for every engine: AVPlayer (mp4/mov, remuxed mkv, 115 HLS) sits behind the same controls as MPV/VLC
        let mode = EngineChooser.mode(r)
        if mode != .other { engine = AVEngine(remux: mode == .remux, hls: r.hls115) }
        else { engine = r.forceMPV || EngineChooser.useMPV(r, local: localCopy) ? MPVEngine() : VLCEngine() }
        super.init()
        // 起播并行: resolve the play link (drive API / 302 / local copy) while the player view is still being built,
        // instead of waiting for the view's .task to start it
        let provider = SourceStore.shared.provider(for: r.source)
        let file = r.file
        if r.hls115, let p115 = provider as? Pan115Provider { prepared = Task { try await p115.hls(file) } }
        else { prepared = Task { try await DownloadStore.shared.playable(provider, file) } }
        captioner.bridge = bridge
        styleSub = SubtitleStyle.shared.objectWillChange
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.applySubtitleStyleLive() }
    }

    func applySubtitleStyleLive() { engine.applySubtitleStyle() }
    private var prepared: Task<PlayableMedia, Error>?

    func start() async {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        PlaybackFocus.shared.claimVideo(self, controller: self)   // 1.23.199 V2 视频单独占有遥控和 Now Playing
        if bgObs == nil {
            bgObs = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.saveResumeNow() }
            }
        }
        let provider = SourceStore.shared.provider(for: request.source)
        do {
            let p: PlayableMedia
            if let t = prepared { p = try await t.value } else { p = try await DownloadStore.shared.playable(provider, request.file) }
            prepared = nil
            playable = p
            engine.open(p)
            if subDelayMs != 0, !(engine is AVEngine) { engine.setSubDelay(ms: subDelayMs) }   // 888 持久化延迟起播即生效
            let dr = Float(PlayerPrefs.defaultRate)
            if abs(dr - 1) > 0.01 { engine.setRate(dr); rate = dr }
            startedAt = Date()
            startTimer()
            if let n = Self.handoverNote { Self.handoverNote = nil; MPVLog.write("handover: " + n) }   // silent: log only, no toast (用户要求)
            // sidecar subtitles: server-provided URLs + files next to the video (downloaded and re-encoded to UTF-8)
            // 888 每份下载先验真（HTTP 状态码 / 内容 / 可解析）：403 网页、压缩包、空 body 不再当字幕
            var subs: [PendingSub888] = []
            var failed: [(name: String, reason: String)] = []
            for u in p.subtitleFiles {
                let nm = u.lastPathComponent.isEmpty ? "subtitle.srt" : u.lastPathComponent
                do {
                    let (d, resp) = try await HTTP.data(URLRequest(url: u))
                    guard (200...299).contains(resp.statusCode) else {
                        failed.append((nm, "服务器返回 HTTP \(resp.statusCode)")); continue
                    }
                    if let reason = SubtitleValidator888.validate(data: d, name: nm) {
                        failed.append((nm, reason)); continue
                    }
                    let f = try SubtitleService.saveTemp(d, name: nm)
                    subs.append(PendingSub888(name: nm, url: f, select: false, onConfirmed: nil))
                    loadedSubs.append((nm, f))
                } catch {
                    failed.append((nm, error.localizedDescription))
                }
            }
            if AppSettings.shared.autoSidecar {
                let side = request.extraSubtitles + SubtitleService.sidecars(for: request.file, in: request.siblings)
                var seen = Set<String>()
                for s in side where seen.insert(s.id).inserted {
                    do {
                        let d = try await provider.fetchData(s)
                        if let reason = SubtitleValidator888.validate(data: d, name: s.name) {
                            failed.append((s.name, reason)); continue
                        }
                        let f = try SubtitleService.saveTemp(d, name: s.name)
                        subs.append(PendingSub888(name: s.name, url: f, select: false, onConfirmed: nil))
                        loadedSubs.append((s.name, f))
                    } catch {
                        failed.append((s.name, error.localizedDescription))
                    }
                }
            }
            // 1.23.50：下载失败要说出来，不再静默；888 带具体原因，走 toast 队列不盖续播提示
            if let first = failed.first {
                showToast888(failed.count == 1
                    ? "外挂字幕未加载：「\(first.name)」\(first.reason)"
                    : "\(failed.count) 个外挂字幕未加载（「\(first.name)」\(first.reason) 等）")
            }
            // 1.23.50：从系统播放器切过来时带上导入的字幕
            // 888 只认绑定本视频且未过期的 carry；其余是残留，直接丢弃不串到无关视频。
            // 刚导入的那条 select=true（旧逻辑选第 0 条同名字幕，导入的反而没选上）。
            let carries = Self.carrySubs888.filter {
                $0.sourceID == request.source.id && $0.fileID == request.file.id && $0.expires > Date()
            }
            Self.carrySubs888 = []
            for (i, c) in carries.enumerated() {
                if let reason = SubtitleValidator888.validate(url: c.url, name: c.name) {
                    showToast888("字幕未加载：「\(c.name)」\(reason)")
                    continue
                }
                subs.append(PendingSub888(name: c.name, url: c.url,
                                          select: i == carries.count - 1, onConfirmed: c.onConfirmed))
                if !loadedSubs.contains(where: { $0.url == c.url }) { loadedSubs.append((c.name, c.url)) }
            }
            if carries.isEmpty, !subs.isEmpty { subs[0].select = true }
            pendingSubs = subs
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// 115: the original file would not open → play 115's own HLS transcode in AVPlayer instead of a black screen.
    private var failedOver = false
    /// why the previous engine gave up, shown once by the engine that took over
    static var handoverNote: String?
    private func fail(_ msg: String) {
        guard errorText == nil, !failedOver else { return }
        if request.source.kind == .pan115, !request.hls115, let f = onNext {
            failedOver = true
            Pan115Provider.lastDirectError = msg
            var r = request; r.hls115 = true
            stop()
            f(r)
            return
        }
        errorText = msg
        buffering = false
    }

    private var lastResumeSave = Date.distantPast
    private var bgObs: NSObjectProtocol?
    /// V19 暂停、拖动、进后台各存一次
    func saveResumeNow() {
        lastResumeSave = Date()
        guard let k = playable?.resumeKey, timeMs > 10_000, !ended, didResume || !AppSettings.shared.resumePlayback else { return }
        Resume.set(k, timeMs, total: lengthMs)
    }
    private var reopenTries = 0
    private var reopening = false
    private var pendingReseek: Int32?
    private func reopenAfterBreak() {
        reopening = true
        reopenTries += 1
        let at = timeMs
        buffering = true
        // 888 快照字幕状态：engine.open 后外挂轨/副字幕/延迟全清，重开能播后照快照恢复；
        // 旧轨道列表立刻清掉，面板不再显示与实际不一致的残留轨。
        let secURL: URL? = secondaryKey.hasPrefix("f:")
            ? Int(secondaryKey.dropFirst(2)).flatMap { $0 < loadedSubs.count ? loadedSubs[$0].url : nil } : nil
        reopenRestore888 = (
            selectedURL: loadedSubs.first { confirmedExternal888[$0.url] == currentSub && currentSub >= 0 }?.url,
            selectedName: subtitleTracks.first { $0.id == currentSub }?.name,
            wasOff: currentSub < 0,
            secondaryKey: secondaryKey,
            secondaryName: secondaryKey.hasPrefix("e:")
                ? Int32(secondaryKey.dropFirst(2)).flatMap { id in subtitleTracks.first { $0.id == id }?.name } : nil,
            secondaryURL: secURL)
        confirmedExternal888 = [:]
        subtitleTracks = []; audioTracks = []; currentSub = -1; currentAudio = -1
        if let k = playable?.resumeKey { Resume.set(k, at, total: lengthMs) }
        let provider = SourceStore.shared.provider(for: request.source)
        let file = request.file
        Task { @MainActor [weak self] in
            let p = try? await DownloadStore.shared.playable(provider, file)
            guard let self, self.timer != nil else { return }
            self.reopening = false
            guard let p else { self.fail("网络中断，重新获取播放地址失败"); return }
            self.playable = p
            self.startedAt = Date()
            self.pendingReseek = at
            self.engine.open(p)
            if self.subDelayMs != 0, !(self.engine is AVEngine) { self.engine.setSubDelay(ms: self.subDelayMs) }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        let st = engine.state
        let playing = engine.isPlaying
        if isPlaying != playing { isPlaying = playing; PlaybackFocus.shared.videoNowPlaying(self) }
        else if playing, Int(engine.timeMs) % 10_000 < 450 { PlaybackFocus.shared.videoNowPlaying(self) }
        let buf = (st == .opening || st == .buffering) && !playing
        if buf != buffering { buffering = buf }
        let nt = engine.timeMs
        if nt != timeMs { timeMs = nt }
        if !secondaryCues.isEmpty { let l = SubCueParser.line(secondaryCues, at: nt - Int32(subDelayMs)); if l != secondaryLine { secondaryLine = l } }
        let nl = engine.lengthMs
        if nl != lengthMs, nl > 0 || !reopening { lengthMs = nl }
        if reopening { return }
        // V1 断流后重开：等新连接能播了再跳回断开处
        if let at = pendingReseek, playing, engine.lengthMs > 0 {
            pendingReseek = nil
            engine.seek(ms: at)
            showToast888("网络中断，已从 \(Self.fmt(at)) 处继续")
            restoreSubsAfterReopen888()   // 888 断流重开恢复外挂字幕/选中轨/副字幕
        }
        if lengthMs > 0 { let p = engine.position; if p != position { position = p } }
        let limit: TimeInterval = request.source.kind == .pan115 ? 20 : 45
        let timedOut = st == .opening && !playing && Date().timeIntervalSince(startedAt) > limit
        // AVPlayer could not open / draw it: hand the file to MPV/VLC (and remember, like the old native view did)
        if let av = engine as? AVEngine, !av.hls, !failedOver, errorText == nil, av.needsFallback || st == .error || timedOut, let f = onNext {
            failedOver = true
            EngineChooser.markBad(request.file.id, av.remux ? .remux : .native)
            Self.handoverNote = "苹果内核打不开（" + (av.errorText ?? (timedOut ? "超时" : "未知")) + "），已换 MPV/VLC"
            stop()
            f(request)
            return
        }
        // V1 提前 EOF（VLC/MPV 断流、签名链接过期 403/410）不算播完：重新取链接，从断开处继续
        if !(engine is AVEngine), reopenTries < 3, errorText == nil, timeMs > 10_000,
           (st == .error || (st == .ended && lengthMs > 0 && timeMs < lengthMs - 5000)) {
            reopenAfterBreak()
            return
        }
        if st == .error, errorText == nil {
            fail((engine as? MPVEngine)?.errorText ?? (engine as? AVEngine)?.errorText ?? "无法播放此文件（网络错误或格式不受支持）")
        }
        // never sit on a silent black screen: nothing loaded after 20 s counts as a failure
        if timedOut, errorText == nil {
            let net = (engine as? MPVEngine)?.lastNetError
            fail("\(Int(limit)) 秒内没能打开视频" + (net.map { "（\($0)）" } ?? "（服务器没有回应）"))
        }
        if st == .ended, !ended {
            ended = true
            if let k = playable?.resumeKey { Resume.clear(k) }
            if sleepStopAtEnd840 {
                sleepStopAtEnd840 = false
                engine.pause(); isPlaying = false
                showToast888("定时关闭：已播完本集")
            } else if PlayerPrefs.autoNext, let n = nextRequest, let f = onNext { f(n); return }
        }
        guard playing else { return }
        if !segFetched, lengthMs > 0 { segFetched = true; Task { await loadSegments() } }
        checkSkips()
        if engine is MPVEngine, timeMs > 3000 { MPVGuard.clear() }

        if !pendingSubs.isEmpty, engine is AVEngine {
            // 851 同名外挂字幕在原生内核上显示不了：明说，不静默吞掉（字幕面板里
            // 点翻译/导入会走 attachExternalSub851 切 MPV；115 HLS 则明确不支持）
            let n = pendingSubs.count
            pendingSubs = []
            showToast888(request.hls115
                ? "找到 \(n) 个外挂字幕，但 115 HLS 原生内核不支持外挂字幕"
                : "找到 \(n) 个外挂字幕，原生内核显示不了；在字幕面板导入/翻译可切换 MPV 加载")
        }
        if !pendingSubs.isEmpty, !(engine is AVEngine) {
            let subs = pendingSubs
            pendingSubs = []
            didPickTrack = true
            loadPendingSubs888(subs)   // 888 逐条等引擎回执，确认几条报几条
        }
        if !didResume, AppSettings.shared.resumePlayback, let k = playable?.resumeKey {
            didResume = true
            let ms = Resume.get(k)
            if ms > 10_000, lengthMs == 0 || ms < lengthMs - 15_000 {
                engine.seek(ms: ms)
                showToast888("已从 \(Self.fmt(ms)) 继续播放")
            }
        } else if timeMs > 0, Date().timeIntervalSince(lastResumeSave) >= 5 {
            saveResumeNow()                                   // V19 按时间间隔存（以前按 timeMs 取模，倍速 / 卡顿会漏存）
        }
        refreshTracks()
        if !didBadge, Date().timeIntervalSince(startedAt) > 1.0 { didBadge = true; computeBadges() }
        if !didPickTrack, !manualSubPick888, Date().timeIntervalSince(startedAt) > 1.5 {
            didPickTrack = true
            if let t = subtitleTracks.first(where: { $0.id >= 0 && SubtitleService.trackMatchesPreferred($0.name) }) {
                selectSub(t.id, manual: false)
            } else if AppSettings.shared.autoOnlineSubtitle, SubtitleService.hasOnlineProvider, !didAutoOnline,
                      !subtitleTracks.contains(where: { $0.id >= 0 }) {
                didAutoOnline = true
                Task { await autoOnline() }
            }
        }
    }

    // MARK: next episode

    static func findNext(_ r: PlayRequest) -> PlayRequest? {
        if let iid = r.itemId, let fid = r.fileId,
           let item = LibraryStore.shared.item(iid), item.isTV {
            let curSeason = item.files.first(where: { $0.id == r.fileId })?.season ?? 1
            let curKey = item.files.first(where: { $0.id == r.fileId })?.versionKey
            let pool = item.files.filter { $0.episode != nil && ($0.season ?? 1) == curSeason }
            let same = pool.filter { $0.versionKey == curKey }
            let eps = (item.versions(season: curSeason).isEmpty || same.isEmpty ? pool : same)
                .sorted { ($0.season ?? 0, $0.episode ?? 0, $0.file.name) < ($1.season ?? 0, $1.episode ?? 0, $1.file.name) }
            var next: LibraryFile? = nil
            if let i = eps.firstIndex(where: { $0.id == fid }) {
                next = eps[(i + 1)...].first(where: { $0.episode != eps[i].episode })
            }
            // last episode of the season → first episode of the next season that exists
            if next == nil, eps.contains(where: { $0.id == fid }) {
                let later = item.files.filter { $0.episode != nil && ($0.season ?? 1) > curSeason }
                    .sorted { ($0.season ?? 0, $0.episode ?? 0, $0.file.name) < ($1.season ?? 0, $1.episode ?? 0, $1.file.name) }
                next = later.first(where: { $0.versionKey == curKey }) ?? later.first
            }
            if let f = next, let src = SourceStore.shared.source(f.sourceId) {
                return PlayRequest(source: src, file: f.file, siblings: [], title: "\(item.title) 第\(f.episode ?? 0)集",
                                   extraSubtitles: f.subtitles, itemId: iid, fileId: f.id)
            }
            if eps.contains(where: { $0.id == fid }) { return nil }
            // episode numbers missing for this file: fall back to name order within the show
            let byName = item.files.sorted { $0.file.name.localizedStandardCompare($1.file.name) == .orderedAscending }
            if let i = byName.firstIndex(where: { $0.id == fid }), i + 1 < byName.count,
               let src = SourceStore.shared.source(byName[i + 1].sourceId) {
                let f = byName[i + 1]
                return PlayRequest(source: src, file: f.file, siblings: [], title: item.title,
                                   extraSubtitles: f.subtitles, itemId: iid, fileId: f.id)
            }
            return nil
        }
        let vids = r.siblings.filter { $0.isVideo }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard let i = vids.firstIndex(where: { $0.id == r.file.id }), i + 1 < vids.count else { return nil }
        return PlayRequest(source: r.source, file: vids[i + 1], siblings: r.siblings)
    }

    struct EpisodeEntry: Identifiable { let id: String; let title: String; let subtitle: String; let still: URL?; var backdrop: URL? = nil; var poster: URL? = nil; let current: Bool; let request: PlayRequest; var season899: Int = 1; var synopsis899: String = ""; var episode904: Int? = nil }

    /// Every episode of this show (library) or every video in the folder, for the playlist strip.
    lazy var episodes: [EpisodeEntry] = {
        let r = request
        if let iid = r.itemId, let item = LibraryStore.shared.item(iid), item.isTV {
            var seen = Set<String>()
            // 904 全季入列按季选版本：versionKey 是文件夹，按季分文件夹（Season 1/Season 2）
            // 时旧「同版本过滤」只剩当前季。每季独立：该季有多版本（集号重叠）取选定版，
            // 无版本之分取该季全部；播放中的文件不在选定版时靠去重优先保住当前集。
            let pool = item.files.filter { $0.episode != nil }
            var mine: [LibraryFile] = []
            for s in Set(pool.map(\.season)) {
                if item.versions(season: s).isEmpty {
                    mine += pool.filter { $0.season == s }
                } else if let picked = item.pickedVersion(season: s) {
                    mine += picked
                }
            }
            if let cur = pool.first(where: { $0.id == r.fileId }), !mine.contains(where: { $0.id == cur.id }) {
                mine.append(cur)
            }
            let eps = (mine.filter { $0.id == r.fileId } + mine.filter { $0.id != r.fileId })
                .filter { seen.insert("\($0.season ?? 1)-\($0.episode ?? 0)").inserted }
                .sorted { ($0.season ?? 0, $0.episode ?? 0, $0.file.name) < ($1.season ?? 0, $1.episode ?? 0, $1.file.name) }
            return eps.compactMap { f in
                guard let src = SourceStore.shared.source(f.sourceId) else { return nil }
                let req = PlayRequest(source: src, file: f.file, siblings: [], title: "\(item.title) 第\(f.episode ?? 0)集",
                                      extraSubtitles: f.subtitles, itemId: iid, fileId: f.id)
                return EpisodeEntry(id: f.id, title: f.episodeTitle ?? "第 \(f.episode ?? 0) 集", subtitle: "第\(f.season ?? 1)季,第\(f.episode ?? 0)集",
                                    still: f.still, backdrop: item.backdrop, poster: item.poster, current: f.id == r.fileId, request: req,
                                    season899: f.season ?? 1, synopsis899: f.episodeOverview ?? "", episode904: f.episode)
            }
        }
        let vids = r.siblings.filter { $0.isVideo }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let list = vids.isEmpty ? [r.file] : vids
        return list.enumerated().map { i, f in
            EpisodeEntry(id: f.id, title: "第 \(i + 1) 集", subtitle: f.name, still: nil, current: f.id == r.file.id,
                         request: PlayRequest(source: r.source, file: f, siblings: r.siblings), episode904: i + 1)
        }
    }()
    var prevRequest: PlayRequest? {
        guard let i = episodes.firstIndex(where: { $0.current }), i > 0 else { return nil }
        return episodes[i - 1].request
    }
    func playPrev() { if let p = prevRequest, let f = onNext { f(p) } }

    func playNext() {
        guard let n = nextRequest, let f = onNext else { showToast888("没有下一集了"); return }
        if let k = playable?.resumeKey { Resume.clear(k) }
        f(n)
    }

    // MARK: intro / credits

    private func loadSegments() async {
        var seg = SkipSegments()
        if PlayerPrefs.onlineSegments, let iid = request.itemId,
           let item = LibraryStore.shared.item(iid), let tid = item.tmdbId {
            let lf = item.files.first { $0.id == request.fileId }
            if let r = await IntroDB.fetch(tmdbId: tid, tv: item.isTV, season: lf?.season, episode: lf?.episode, durationMs: lengthMs) { seg = r }
        }
        let m = ManualSegments.get(segKey)
        if let e = m.introEnd { seg.intro = .init(start: 0, end: e); seg.recap = nil }
        if let c = m.creditsStart, lengthMs > c { seg.credits = .init(start: lengthMs - c, end: nil) }
        segments = seg
    }

    func reloadSegments() { Task { await loadSegments() } }

    private func checkSkips() {
        let t = timeMs
        func inside(_ s: SkipSegments.Seg?) -> Bool {
            guard let s else { return false }
            return t >= s.start && t < (s.end ?? lengthMs) - 500
        }
        var pill: (String, Int32?)? = nil
        let list: [(String, String, SkipSegments.Seg?, Bool)] = [
            ("intro", "跳过片头", segments.intro, PlayerPrefs.skipIntro),
            ("recap", "跳过回顾", segments.recap, PlayerPrefs.skipIntro),
            ("credits", "跳过片尾", segments.credits, PlayerPrefs.skipCredits),
            ("preview", "跳过预告", segments.preview, PlayerPrefs.skipPreview),
        ]
        for (k, label, s, auto) in list where inside(s) {
            if auto && !skipped.contains(k) {
                skipped.insert(k)
                doSkip(k, to: s?.end)
                return
            }
            pill = (label, s?.end)
        }
        let cur = activeSkip.map { "\($0.label)\($0.to ?? -1)" }
        let new = pill.map { "\($0.0)\($0.1 ?? -1)" }
        if cur != new { activeSkip = pill.map { (label: $0.0, to: $0.1) } }
    }

    /// to nil = runs to the end: go to next episode when there is one, otherwise jump to the last seconds.
    func doSkip(_ kind: String, to: Int32?) {
        activeSkip = nil
        // 851 定时「播完本集」优先于自动跳片尾/预告切集：停在本集片尾，
        // 到真正播完走 tick 的 sleepStopAtEnd840 分支暂停，不被抢先切走
        if sleepStopAtEnd840, (kind == "credits" || kind == "preview"),
           to == nil || (to ?? 0) >= lengthMs - 3000 {
            showToast888("定时关闭已设播完本集，不自动跳到下一集")
            return
        }
        if let to, to < lengthMs - 3000 {
            engine.seek(ms: to)
            showToast888(kind == "credits" ? "已跳过片尾（保留彩蛋）" : kind == "preview" ? "已跳过预告" : kind == "recap" ? "已跳过回顾" : "已跳过片头")
        } else if (kind == "credits" || kind == "preview"), PlayerPrefs.autoNext, nextRequest != nil {
            playNext()
        } else {
            engine.seek(ms: max(0, lengthMs - 1500))
        }
    }

    func skipActive() { if let a = activeSkip { doSkip(a.label == "跳过片尾" ? "credits" : "intro", to: a.to) } }

    private func computeBadges() {
        var b: [String] = []
        let name = request.file.name
        let dv = engine.reportsDolbyVision || DolbyBadges.nameHintsDV(name)
        if dv { b.append("杜比视界") }
        let audio = engine.audioBadge
        if var a = audio {
            if DolbyBadges.nameHintsAtmos(name), a != "DTS" { a = "杜比全景声" }
            b.append(a)
        }
        badges = b
        mediaBadges = b
        infoPill = makeInfoPill(dv: dv, audioBadge: audio)
        if b.contains("杜比视界") && engine is VLCEngine {
            showToast888(EngineChooser.nativeExts.contains(request.file.ext)
                ? "杜比视界：请在设置里打开「苹果原生内核」以正确显示色彩"
                : "VLC 内核显示杜比视界色彩不准，可在设置里把「MKV 播放内核」改为 MPV")
        }
        Task { try? await Task.sleep(nanoseconds: 5_000_000_000); badges = [] }
    }

    private func makeInfoPill(dv: Bool, audioBadge: String?) -> InfoPill? {
        let name = request.file.name
        let n = name.lowercased()
        let probed = request.fileId.flatMap { MediaInfoStore.shared.infos[$0] }
        // video
        var res = ""
        if let r = probed?.resolution, !r.isEmpty {
            res = r.contains("4K") ? "4K" : r.contains("1080") ? "1080p" : r.contains("720") ? "720p" : ""
        }
        if res.isEmpty { res = n.contains("2160p") || n.contains("4k") || n.contains("uhd") ? "4K" : n.contains("1080") ? "1080p" : n.contains("720p") ? "720p" : "" }
        var range = dv ? "杜比视界" : ""
        if range.isEmpty, let c = probed?.colorRange, c != "SDR", !c.isEmpty { range = c }
        if range.isEmpty { range = n.contains("hdr10+") || n.contains("hdr10plus") ? "HDR10+" : n.contains("hlg") ? "HLG" : n.contains("hdr") ? "HDR10" : "" }
        var codec = ""
        if let c = probed?.codec, !c.isEmpty { codec = c == "H.265" ? "HEVC" : c }
        if codec.isEmpty { codec = ["x265", "h265", "h.265", "hevc"].contains(where: { n.contains($0) }) ? "HEVC" : ["x264", "h264", "h.264", "avc"].contains(where: { n.contains($0) }) ? "H.264" : n.contains("av1") ? "AV1" : "" }
        let tenBit = n.contains("10bit") || n.contains("10-bit") || !range.isEmpty
        var bits: [String] = []
        if !codec.isEmpty { bits.append(tenBit ? "\(codec) 10bit" : codec) }
        var rate = ""
        if request.file.size > 0, lengthMs > 10_000 {
            let mbps = Double(request.file.size) * 8 / (Double(lengthMs) / 1000) / 1_000_000
            if mbps >= 0.5 { rate = mbps >= 10 ? "\(Int(mbps.rounded())) Mbps" : String(format: "%.1f Mbps", mbps); bits.append(rate) }
        }
        let video = [res, range].filter { !$0.isEmpty }.joined(separator: " ")
        if !(res.isEmpty && range.isEmpty && codec.isEmpty) { videoQuality = VideoQuality(res: res, range: range.isEmpty ? "SDR" : range, codec: codec.isEmpty ? "" : (tenBit ? "\(codec) 10bit" : codec), rate: rate) }
        // audio
        let an = (audioTracks.first { $0.id == currentAudio }?.name ?? "").lowercased() + " " + n
        var ac = ""
        if an.contains("truehd") { ac = "TrueHD" }
        else if an.contains("eac3") || an.contains("e-ac-3") || an.contains("ddp") || an.contains("dd+") || (audioBadge ?? "").contains("Plus") { ac = "DD+" }
        else if an.contains("dts-hd") || an.contains("dtshd") { ac = "DTS-HD" }
        else if an.contains("dts") { ac = "DTS" }
        else if an.contains("ac3") || an.contains("ac-3") || (audioBadge ?? "").contains("Dolby Digital") { ac = "DD" }
        else if an.contains("flac") { ac = "FLAC" }
        else if an.contains("aac") { ac = "AAC" }
        else if an.contains("opus") { ac = "Opus" }
        var ch = ""
        if an.contains("7.1") { ch = "7.1" } else if an.contains("5.1") || an.contains("6ch") || an.contains("6 ch") { ch = "5.1" }
        else if an.contains("2.0") || an.contains("stereo") { ch = "2.0" }
        let atmos = DolbyBadges.nameHintsAtmos(name) || an.contains("atmos")
        let audio = atmos ? "杜比全景声" : (ch == "5.1" || ch == "7.1") ? "沉浸声" : ch == "2.0" ? "立体声" : ac.isEmpty ? "" : "音频"
        let audioSub = [ac, ch].filter { !$0.isEmpty }.joined(separator: " ")
        if video.isEmpty && audio.isEmpty { return nil }
        return InfoPill(video: video.isEmpty ? "视频" : video, videoSub: bits.joined(separator: "  "), audio: audio, audioSub: audioSub)
    }

    /// 888 逐条加载待加载外挂字幕并等回执：成功才计入「已加载」，失败的从列表移除并明说。
    private func loadPendingSubs888(_ entries: [PendingSub888], index: Int = 0,
                                    okCount: Int = 0, failed: [String] = [],
                                    forceSelect888: Bool = false, announce888: Bool = true,
                                    done: (() -> Void)? = nil) {
        // 888 起播待加载期间用户已手动选轨：外挂只加载不抢选（断流恢复 forceSelect 照快照）
        let entries = (index == 0 && manualSubPick888 && !forceSelect888)
            ? entries.map { var e = $0; e.select = false; return e } : entries
        guard index < entries.count else {
            refreshTracks()
            if okCount > 0, announce888 {
                showToast888(failed.isEmpty
                    ? "已加载 \(okCount) 个外挂字幕"
                    : "已加载 \(okCount) 个外挂字幕，\(failed.count) 个被内核拒绝（\(failed[0]) 等）")
            } else if let first = failed.first {
                showToast888("外挂字幕未加载：内核没有接受「\(first)」")
            }
            done?()
            return
        }
        let e = entries[index]
        addSubtitleWithReceipt888(name: e.name, url: e.url, select: e.select) { [weak self] ok in
            guard let self else { done?(); return }
            if ok {
                e.onConfirmed?()
                self.loadPendingSubs888(entries, index: index + 1, okCount: okCount + 1, failed: failed,
                                        forceSelect888: forceSelect888, announce888: announce888, done: done)
            } else {
                self.loadedSubs.removeAll { $0.url == e.url }
                self.loadPendingSubs888(entries, index: index + 1, okCount: okCount, failed: failed + [e.name],
                                        forceSelect888: forceSelect888, announce888: announce888, done: done)
            }
        }
    }

    /// 888 断流重开后恢复：外挂字幕逐条重加（回执确认）、选中轨/关闭状态/副字幕照快照还原，
    /// 恢复不了的明说；面板列表以 refreshTracks 的引擎实际轨道为准。
    private func restoreSubsAfterReopen888() {
        guard let snap = reopenRestore888 else { return }
        reopenRestore888 = nil
        let entries = loadedSubs.map {
            PendingSub888(name: $0.name, url: $0.url, select: $0.url == snap.selectedURL, onConfirmed: nil)
        }
        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            self.refreshTracks()
            // 内封轨选中恢复（外挂已由 select 恢复）；用户关过字幕就保持关闭
            if snap.selectedURL == nil {
                if snap.wasOff, self.manualSubPick888 {
                    self.engine.selectSub(-1)
                } else if let nm = snap.selectedName,
                          let t = self.subtitleTracks.first(where: { $0.id >= 0 && $0.name == nm }) {
                    self.engine.selectSub(t.id)
                }
                self.currentSub = self.engine.currentSub
            }
            // 副字幕恢复：内封按轨名找新 id，外挂按文件重定位下标
            if snap.secondaryKey.hasPrefix("e:") {
                if let nm = snap.secondaryName,
                   let t = self.subtitleTracks.first(where: { $0.id >= 0 && $0.name == nm && $0.id != self.currentSub }) {
                    self.setSecondary("e:\(t.id)")
                } else {
                    self.setSecondary("off")
                    self.showToast888("副字幕未能恢复：重开后找不到原来的副字幕轨道")
                }
            } else if let u = snap.secondaryURL {
                if let i = self.loadedSubs.firstIndex(where: { $0.url == u }) {
                    self.setSecondary("f:\(i)")
                } else {
                    self.setSecondary("off")
                    self.showToast888("副字幕未能恢复：原来的外挂字幕文件已不在列表里")
                }
            }
            self.refreshTracks()
        }
        if entries.isEmpty { finish() }
        else { loadPendingSubs888(entries, forceSelect888: true, announce888: false, done: finish) }
    }

    private var mediaInfoSaved = false
    private func refreshTracks() {
        // 1.23.39：播放时把真实的媒体信息写回缓存（详情页 › 媒体信息），每个文件一次
        if !mediaInfoSaved, let fid = request.fileId, let m = engine.mediaInfo() {
            mediaInfoSaved = true
            MediaInfoStore.shared.record(fid, m)
        }
        let subs = engine.subtitleTracks
        if subs != subtitleTracks { subtitleTracks = subs }
        let auds = engine.audioTracks
        if auds != audioTracks { audioTracks = auds }
        let cs = engine.currentSub, ca = engine.currentAudio
        if cs != currentSub { currentSub = cs }
        if ca != currentAudio { currentAudio = ca }
    }

    var searchQuery: String {
        let p = NameParser.parse(request.file.name)
        if let e = p.episode { return "\(p.title) S\(String(format: "%02d", p.season ?? 1))E\(String(format: "%02d", e))" }
        return p.title
    }

    /// 888 在线结果与当前视频的集数/年份核对：nil = 对得上；否则是给用户看的提醒。
    /// conflict 前缀 = 明确错集（自动加载跳过）；ambiguous 前缀 = 标题没标注集数（自动加载不回存网盘）。
    func onlineWarning888(_ s: OnlineSubtitle) -> String? {
        let req = NameParser.parse(request.file.name)
        let res = NameParser.parse(s.title)
        if let ep = req.episode {
            if let rep = res.episode {
                if rep != ep || (res.season != nil && req.season != nil && res.season != req.season) {
                    return "conflict:集数与当前视频对不上（字幕标的是第 \(rep) 集），确认后再加载"
                }
                return nil
            }
            return "ambiguous:标题未标注集数，确认是本集再加载"
        }
        if let y = req.year, let ry = res.year, y != ry {
            return "conflict:年份与当前视频对不上（字幕标的是 \(ry) 年），确认后再加载"
        }
        return nil
    }

    /// 888 搜索返回空时探活区分「服务失败」和「真没结果」：SubtitleService.search
    /// 把失败和空结果都压成 []（接口需求见回报），这里对已配置的服务各发一次同款
    /// 搜索请求只看状态码——任一服务 200 = 服务正常、确实没结果；全失败才报失败原因。
    func probeOnline888(_ q: String) async -> String? {
        var failures: [String] = []
        var configured = false
        let token = AppSettings.shared.assrtToken.trimmed
        if !token.isEmpty, let u = URL(string: "https://api.assrt.net/v1/sub/search?token=\(token)&q=\(q.urlQueryEncoded)&cnt=1&pos=0") {
            configured = true
            do {
                let (_, resp) = try await HTTP.data(HTTP.request(u))
                if resp.statusCode == 200 { return nil }
                failures.append(resp.statusCode == 401 || resp.statusCode == 403
                    ? "射手网 Token 无效（HTTP \(resp.statusCode)）" : "射手网 HTTP \(resp.statusCode)")
            } catch { failures.append("射手网连不上（\(error.localizedDescription)）") }
        }
        let key = AppSettings.shared.openSubtitlesKey.trimmed
        if !key.isEmpty, let u = URL(string: "https://api.opensubtitles.com/api/v1/subtitles?query=\(q.urlQueryEncoded)&languages=zh-cn") {
            configured = true
            do {
                let (_, resp) = try await HTTP.data(HTTP.request(u, headers: ["Api-Key": key, "User-Agent": "HarkPlayer v1.0"]))
                if resp.statusCode == 200 { return nil }
                failures.append(resp.statusCode == 401 || resp.statusCode == 403
                    ? "OpenSubtitles API Key 无效（HTTP \(resp.statusCode)）" : "OpenSubtitles HTTP \(resp.statusCode)")
            } catch { failures.append("OpenSubtitles 连不上（\(error.localizedDescription)）") }
        }
        if !configured { return "还没填写在线字幕服务的 Token / API Key" }
        return failures.joined(separator: "；")
    }

    private func autoOnline() async {
        let results = await SubtitleService.search(searchQuery)
        // 888 搜索期间用户手动选了轨：自动结果不许覆盖
        guard !manualSubPick888 else { return }
        if results.isEmpty {
            if let failure = await probeOnline888(searchQuery) {
                showToast888("自动搜索字幕失败：\(failure)")
            } else {
                showToast888("自动搜索字幕：没有找到匹配的字幕")
            }
            return
        }
        // 888 不再无条件取第一条：明确错集的跳过；标题没集数的可加载但提醒且不回存网盘
        let usable = results.filter { !(onlineWarning888($0)?.hasPrefix("conflict:") ?? false) }
        guard let first = usable.first else {
            showToast888("自动搜索到的字幕集数都对不上，未自动加载，可在字幕面板手动选")
            return
        }
        let ambiguous = onlineWarning888(first)?.hasPrefix("ambiguous:") ?? false
        await loadOnline(first, saveToDrive888: !ambiguous,
                         successSuffix888: ambiguous ? "（自动匹配，标题未标注集数，可能错集）" : "（自动匹配）",
                         auto888: true)
    }

    func loadOnline(_ s: OnlineSubtitle, saveToDrive888: Bool = true, successSuffix888: String = "",
                    auto888: Bool = false) async {
        do {
            let f = try await SubtitleService.fetch(s)
            if auto888, manualSubPick888 { return }   // 888 下载期间手动选了轨，自动结果不覆盖
            // 888 下载回来的先验真：403 网页/压缩包/空文件不加载、更不回存成 .online.srt 坏文件；
            // 回存挂在引擎回执确认之后（attach 的 onConfirmed），确认前不写网盘。
            if let reason = SubtitleValidator888.validate(url: f, name: s.title) {
                showToast888("在线字幕未加载：「\(s.title)」\(reason)")
                return
            }
            let req = request
            _ = attachExternalSub851(f, name: s.title,
                                     successToast: "已加载字幕：\(s.title)\(successSuffix888)") {
                if saveToDrive888 { DriveSave.subtitle(req.source, video: req.file, local: f, tag: "online") }
            }
        } catch {
            showToast888("在线字幕下载失败：\(error.localizedDescription)")
        }
    }

    // MARK: controls
    /// 840 定时关闭到点暂停（不切播放状态开关语义，直接暂停+存进度）
    func pausePlayback840() {
        if engine.isPlaying { engine.pause(); saveResumeNow() }
        isPlaying = false
    }
    func toggle() {
        if engine.isPlaying { engine.pause(); saveResumeNow() } else {
            if ended { engine.seek(ms: 0); ended = false }
            engine.play()
        }
        isPlaying.toggle()
    }
    func skip(_ s: Int32) { engine.jump(seconds: s); lastResumeSave = Date.distantPast }
    func seek(_ p: Float) { engine.seek(position: p); position = p; lastResumeSave = Date.distantPast }   // V19 拖动后下个刷新立即存
    /// 888 选字幕轨：不再乐观打勾——currentSub 以引擎实际值为准，被拒约 1.4 秒后明说。
    /// manual=false 是自动选轨，不打手动标记；手动选过后自动逻辑不再覆盖。
    func selectSub(_ id: Int32, manual: Bool = true) {
        if manual {
            manualSubPick888 = true
            manualSubPickAt888 = Date()
            didPickTrack = true
        }
        // 888 主副同轨防：主字幕切到副字幕那条时，副字幕自动关并明说
        if id >= 0, secondaryKey == "e:\(id)" {
            setSecondary("off")
            showToast888("已关闭副字幕：与主字幕选了同一条轨道")
        } else if id >= 0, secondaryKey.hasPrefix("f:"),
                  let i = Int(secondaryKey.dropFirst(2)), i < loadedSubs.count,
                  confirmedExternal888[loadedSubs[i].url] == id {
            setSecondary("off")
            showToast888("已关闭副字幕：与主字幕选了同一个外挂文件")
        }
        engine.selectSub(id)
        currentSub = engine.currentSub
        subtitleTracks = engine.subtitleTracks
        selectGen888 += 1
        let gen = selectGen888
        func verify(_ step: Int) {
            let delays = [0.25, 0.7, 1.4]
            guard step < delays.count else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + delays[step]) { [weak self] in
                guard let self, self.selectGen888 == gen else { return }
                self.subtitleTracks = self.engine.subtitleTracks
                self.currentSub = self.engine.currentSub
                let ok = id < 0 ? self.engine.currentSub < 0 : self.engine.currentSub == id
                if ok { return }
                if step == delays.count - 1 {
                    let cur = self.subtitleTracks.first { $0.id == self.engine.currentSub }?.name
                    self.showToast888("字幕轨道切换被内核拒绝，当前仍是：\(cur ?? "关闭")")
                } else {
                    verify(step + 1)
                }
            }
        }
        verify(0)
    }
    /// 888 选音轨同理：不乐观打勾，被拒明说
    func selectAudio(_ id: Int32) {
        engine.selectAudio(id)
        currentAudio = engine.currentAudio
        audioTracks = engine.audioTracks
        audioSelectGen888 += 1
        let gen = audioSelectGen888
        func verify(_ step: Int) {
            let delays = [0.25, 0.7, 1.4]
            guard step < delays.count else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + delays[step]) { [weak self] in
                guard let self, self.audioSelectGen888 == gen else { return }
                self.audioTracks = self.engine.audioTracks
                self.currentAudio = self.engine.currentAudio
                if self.engine.currentAudio == id { return }
                if step == delays.count - 1 {
                    let cur = self.audioTracks.first { $0.id == self.engine.currentAudio }?.name
                    self.showToast888("音轨切换被内核拒绝，当前仍是：\(cur ?? "无")")
                } else {
                    verify(step + 1)
                }
            }
        }
        verify(0)
    }
    func setRate(_ r: Float) { engine.setRate(r); rate = r }
    /// 851 字幕延迟是否真能生效：AV 原生内核 setSubDelay 是空实现，
    /// 只有副字幕文件叠加层（secondaryCues）吃 subDelayMs 时才算有效
    var subDelaySupported851: Bool { !(engine is AVEngine) || secondaryKey.hasPrefix("f:") }

    /// 888 延迟作用对象说明：AV 原生 + 外挂副字幕时移的只是副字幕叠加层，主字幕不动，必须明说
    var subDelayNote888: String? {
        if engine is AVEngine, secondaryKey.hasPrefix("f:") {
            return "当前移的是副字幕；原生内核的主字幕（内封）不动"
        }
        if !subDelaySupported851 {
            return request.hls115
                ? "115 HLS 原生内核不支持字幕延迟"
                : "原生内核不支持字幕延迟，导入外挂字幕切换 MPV 后可调"
        }
        return nil
    }

    /// 888 统一入口：夹在 ±10 秒、按视频持久化、非 AV 时下发引擎
    private func applySubDelay888() {
        subDelayMs = max(-Self.subDelayLimit888, min(Self.subDelayLimit888, subDelayMs))
        UserDefaults.standard.set(subDelayMs, forKey: delayKey888)
        if !(engine is AVEngine) { engine.setSubDelay(ms: subDelayMs) }
    }

    func shiftSubDelay(_ ms: Int) {
        guard subDelaySupported851 else {
            if let note = subDelayNote888 { showToast888(note) }
            return
        }
        subDelayMs += ms
        applySubDelay888()
        let secs = String(format: "%.1f", Double(subDelayMs) / 1000)
        showToast888(engine is AVEngine
            ? "副字幕延迟 \(secs) 秒（主字幕不动）"
            : "字幕延迟 \(secs) 秒", tag: "delay888")
    }

    /// 851 侧面板延迟滑杆入口：不支持时数值不动（滑杆回弹）并明说，不假动
    func setSubDelay851(seconds: Double) {
        guard subDelaySupported851 else {
            if let note = subDelayNote888 { showToast888(note, tag: "delay888") }
            return
        }
        subDelayMs = Int((seconds * 1000).rounded())
        applySubDelay888()
    }

    func toggleAICaptions() async {
        if captioner.running || captioner.starting888 { captioner.stop(); showToast888("AI 字幕已关闭") }
        else {
            await captioner.start()
            if let st = captioner.status { showToast888(st) }
        }
    }

    /// 888 取消整份翻译：代次作废+任务取消，旧任务回来也不加载、不回存
    func cancelTranslation888(userInitiated: Bool = true) {
        guard translating || translateTask888 != nil else { return }
        translateGen888 += 1
        translateTask888?.cancel()
        translateTask888 = nil
        translating = false
        if userInitiated { showToast888("翻译已取消，未保存译文", tag: "translate888") }
    }

    func translateSub(_ url: URL, name: String) async {
        guard !translating else { showToast888("已有翻译在进行，先取消再试", tag: "translate888"); return }
        playerClosed888 = false
        translateGen888 += 1
        let gen = translateGen888
        translating = true
        showToast888("正在用系统翻译翻译字幕…", tag: "translate888")
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let f = try await SubtitleTranslator.translateFile(url, bridge: self.bridge, bilingual: AppSettings.shared.bilingualSubs)
                // 888 关页/取消后不加载不回存；检查放在 attach 前（attach 切 MPV 会调 stop，不误伤回存）
                guard gen == self.translateGen888, !self.playerClosed888, !Task.isCancelled else { return }
                // 851 AV 内核切 MPV 再加载；888 回执确认加载后才算切换成功
                _ = self.attachExternalSub851(f, name: "翻译 · " + name, successToast: "已切换到翻译字幕") { [weak self] in
                    self?.didPickTrack = true
                }
            } catch is CancellationError {
                if gen == self.translateGen888, !self.playerClosed888 { self.showToast888("翻译已取消，未保存译文", tag: "translate888") }
            } catch {
                if gen == self.translateGen888, !self.playerClosed888 { self.showToast888(error.localizedDescription, tag: "translate888") }
            }
        }
        translateTask888 = task
        await task.value
        if gen == translateGen888 { translating = false; translateTask888 = nil }
    }

    func aiTranslateSub(_ url: URL, name: String) async {
        guard !translating else { showToast888("已有翻译在进行，先取消再试", tag: "translate888"); return }
        playerClosed888 = false
        translateGen888 += 1
        let gen = translateGen888
        translating = true
        showToast888("AI 翻译中…", tag: "translate888")
        let bilingual = AppSettings.shared.bilingualSubs
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let f = try await AITranslator.translateFile(url, bilingual: bilingual) { [weak self] d, t in
                    guard let self, gen == self.translateGen888, !self.playerClosed888 else { return }
                    if t > 1, d < t { self.showToast888("AI 翻译中 \(d * 100 / t)%", tag: "translate888") }
                }
                guard gen == self.translateGen888, !self.playerClosed888, !Task.isCancelled else { return }
                // 851 AV 内核切 MPV 再加载；888 回执确认加载后才回存，切不了/没加载上不回存
                let src888 = self.request.source
                let file888 = self.request.file
                _ = self.attachExternalSub851(f, name: "AI 译 · " + name, successToast: "已切换到 AI 翻译字幕") { [weak self] in
                    DriveSave.subtitle(src888, video: file888, local: f, tag: bilingual ? "ai.bilingual" : "ai")
                    self?.didPickTrack = true
                }
            } catch is CancellationError {
                if gen == self.translateGen888, !self.playerClosed888 { self.showToast888("翻译已取消，未保存译文", tag: "translate888") }
            } catch {
                if gen == self.translateGen888, !self.playerClosed888 { self.showToast888(error.localizedDescription, tag: "translate888") }
            }
        }
        translateTask888 = task
        await task.value
        if gen == translateGen888 { translating = false; translateTask888 = nil }
    }

    @MainActor func setupPiP() {
        guard !(engine is AVEngine), SamplePiP.supported, UserDefaults.standard.object(forKey: "av.pip") as? Bool ?? true else { return }
        let p = pipBox
        p.isPlaying = { [weak self] in self?.isPlaying ?? false }
        p.setPlaying = { [weak self] on in guard let self else { return }; if on != self.isPlaying { self.toggle() } }
        p.skipBy = { [weak self] s in self?.skip(Int32(s)) }
        p.duration = { [weak self] in Double(self?.lengthMs ?? 0) / 1000 }
        p.current = { [weak self] in Double(self?.timeMs ?? 0) / 1000 }
        p.onState = { [weak self] on in
            self?.pipActive = on
            if !on {   // 879 出 PiP 切回 gpu-next 全屏 VO
                self?.pipFrozen875 = false
                self?.pipBox.externalFeed879 = false
                (self?.engine as? MPVEngine)?.restoreMainVO879()
            }
        }
        // 879 进 PiP：MPV 切 vo_avfoundation 直喂小窗 layer（后台真出帧）；0.8 秒后校验
        // current-vo，没切成（旧 mpv 不认运行时 wid/vo）就回退 gpu-next+旧喂帧静帧明说
        p.onWillStart879 = { [weak self] in
            guard let self, let mpv = self.engine as? MPVEngine else { return }
            self.pipBox.layer.flushAndRemoveImage()
            mpv.switchToPiPVO879(layer: self.pipBox.layer)
            self.pipBox.externalFeed879 = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, self.pipActive, !mpv.voIsAvfoundation879 else { return }
                MPVLog.write("879 pip vo switch failed, revert")
                self.pipBox.externalFeed879 = false
                mpv.restoreMainVO879()
            }
        }
        p.onFrozen875 = { [weak self] f in self?.pipFrozen875 = f }
        // MPV draws through Metal, which iOS stops in the background: copying the view gives a frozen picture.
        // Ask the engine for the decoded frame instead (mpv screenshot-raw), off the main thread.
        // 875 H17 直接捕获 engine：后台队列经 controller（主 actor）取 engine 是竞态
        let eng875 = engine
        p.frameSource = { eng875.pipFrame() }
        p.videoSize = { eng875.videoDims }   // 873 小窗比例按视频真实宽高
        p.attach(to: videoView, auto: UserDefaults.standard.object(forKey: "av.pipAuto") as? Bool ?? true)
    }
    func stop() {
        secondaryGen888 += 1   // 888 在途副字幕解析作废，不在关页后复活
        pipBox.externalFeed879 = false
        (engine as? MPVEngine)?.restoreMainVO879()   // 879 关播放页先切回主 VO 再停引擎
        pipBox.detach()
        playerClosed888 = true
        cancelTranslation888(userInitiated: false)
        captioner.stop()
        if let k = playable?.resumeKey, timeMs > 10_000, !ended { Resume.set(k, timeMs, total: lengthMs) }
        timer?.invalidate()
        timer = nil
        engine.stop()
        if let o = bgObs { NotificationCenter.default.removeObserver(o); bgObs = nil }
        PlaybackFocus.shared.releaseVideo(self)
    }

    static func fmt(_ ms: Int32) -> String {
        let t = Int(ms / 1000)
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

/// Hosts the engine view and re-fits it (and VLC's own render subviews) on every size change, e.g. rotation.
final class VideoHost: UIView {
    let inner: UIView
    init(_ v: UIView) {
        inner = v
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        addSubview(v)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        inner.frame = bounds
        for sv in inner.subviews {
            sv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            sv.frame = inner.bounds
        }
        inner.setNeedsLayout()
        inner.layoutIfNeeded()
    }
}

struct VideoSurface: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> VideoHost { VideoHost(view) }
    func updateUIView(_ uiView: VideoHost, context: Context) { uiView.setNeedsLayout() }
}

/// 873 PiP 小窗接管时主画面占位（引擎继续喂帧给小窗不能停，UI 不再双画面同播）；影视/影院两播放页共用
struct PipPlaceholder873: View {
    @ObservedObject var c: PlayerController
    var body: some View {
        if c.pipActive {
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 10) {
                    Image(systemName: "pip").font(.system(size: 34)).foregroundStyle(.white.opacity(0.7))
                    // 875 字号锁定固定值；静帧明说不假装小窗有画面
                    Text(c.pipFrozen875 ? "画中画播放中（小窗为静帧）" : "画中画播放中")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                    Text(c.pipFrozen875 ? "当前内核后台取不到画面，声音继续播放；点小窗可回到这里" : "点小窗可回到这里")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.center).padding(.horizontal, 32)
                }
            }.allowsHitTesting(false)
            .dynamicTypeSize(.large)   // 875 字号锁定
        }
    }
}

struct PlayerView: View {
    @StateObject private var c: PlayerController
    @ObservedObject private var subStyle888 = SubtitleStyle.shared   // 888 副字幕字号跟随样式设置
    @Environment(\.dismiss) private var dismiss
    @State private var showControls = true
    @StateObject private var dm = DanmakuStore()
    @AppStorage("dm.on") private var dmOn = true
    @State private var dmExpanded = false
    @State private var dmSearch = false
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubbing = false
    @State private var scrubValue: Float = 0
    @State private var showOnline = false
    @State private var landscape = false
    @State private var trackSheet: TrackSheetKind?
    @State private var showList = false
    @State private var swipeY: CGFloat = 0
    static var slideIn = false
    @AppStorage("ctl.fwd") private var fwdStep = 10
    @AppStorage("ctl.back") private var backStep = 10
    @AppStorage("ctl.hide") private var hideAfter = 4.0
    @AppStorage("ctl.dtCenter") private var dtCenter = "play"     // play | none
    @AppStorage("ctl.dtSides") private var dtSides = "seek"       // seek | play | none
    @AppStorage("ctl.swipeLevels") private var swipeLevels = true
    @AppStorage("ctl.pinch") private var pinchZoom = true
    @AppStorage("ctl.lockGestures") private var lockGestures = true
    @AppStorage("ctl.longPress") private var longPressOn = true
    @AppStorage("ctl.longRate") private var longRate = 2.0
    @AppStorage("ctl.longSlide") private var longSlide = true
    @AppStorage("ctl.longLock") private var longLockOn = true
    @AppStorage("ctl.longRestore") private var longRestore = "prev"  // prev | one
    @AppStorage("ctl.followRotation") private var followRotation = false   // 785 默认关保现状（见设置页）
    @AppStorage("ctl.rotateButton") private var rotateButton = true
    @AppStorage("ctl.nextButton") private var nextButton = true
    @State private var subPosStart: Double = 100
    @AppStorage("ctl.seekButtons") private var seekButtons = true
    @AppStorage("ctl.shotButton") private var shotButton = true
    @AppStorage("ctl.btnSub") private var btnSub = true
    @AppStorage("ctl.btnAudio") private var btnAudio = true
    @AppStorage("ctl.btnSpeed") private var btnSpeed = true
    @AppStorage("av.fill") private var fillMode = 0
    @AppStorage("av.pip") private var pipEnabled851 = true   // 851 旧播放页 PiP 跟随设置
    @AppStorage("av.followVideo") private var followVideo = true
    @State private var locked = false
    @State private var longActive = false
    @State private var longLocked = false
    @State private var rateBeforeLong: Float = 1
    @State private var longSpeed: Double = 2
    @State private var levelHUD: String?
    @State private var curFill = 0
    @State private var screenSize: CGSize = .zero
    @State private var didOrient = false
    static var switching = false
    let onNext: (PlayRequest) -> Void

    init(request: PlayRequest, onNext: @escaping (PlayRequest) -> Void = { _ in }) {
        _c = StateObject(wrappedValue: PlayerController(request))
        self.onNext = onNext
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(view: c.videoView).ignoresSafeArea().offset(y: swipeY)
            PipPlaceholder873(c: c)   // 873 PiP 小窗接管时主画面留占位，不再双画面同播
            if swipeY < -20 {
                VStack { Spacer()
                    Label(c.nextRequest == nil ? "没有下一集了" : (swipeY < -120 ? "松手播放下一集" : "上滑播放下一集"), systemImage: "chevron.up")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10).glass(in: Capsule())
                        .padding(.bottom, 40)
                }.allowsHitTesting(false)
            }
            GeometryReader { g in
                gestures.onAppear { screenSize = g.size }.onChange(of: g.size) { _, v in
                    screenSize = v
                    // 791 旧播放器跟随旋转半接补齐（同 CPPlayerScreen 785）：转到竖/横后同步 landscape，
                    // 旋转钮文案/下一次方向才对；原只改了 setOrientation 的 mask 没同步状态
                    if followRotation, !Device.isPad, v.width > 0, v.height > 0 { landscape = v.width >= v.height }
                    c.engine.applyFill(curFill, screen: v)
                }
            }
            .ignoresSafeArea()
            if let h = levelHUD {
                Text(h).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10).glass(in: Capsule())
                    .allowsHitTesting(false)
            }
            if longActive {
                VStack {
                    HStack(spacing: 6) {
                        Image(systemName: longLocked ? "lock.fill" : "forward.fill")
                        Text("\(longSpeed, specifier: "%g")× 快进\(longLocked ? "（已锁定，点按恢复）" : "")")
                    }
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8).glass(in: Capsule())
                    .padding(.top, 24)
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            if c.buffering && c.errorText == nil {
                ProgressView().controlSize(.large).tint(.white)
                    .padding(22).glass(in: Circle())
            }
            if let e = c.errorText {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.yellow)
                    Text(e).multilineTextAlignment(.center).foregroundStyle(.white)
                    Button("关闭") { close() }.glassButton(prominent: true)
                }
                .padding(24).glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .padding(40)
            }
            LiveCaptionOverlay(captioner: c.captioner)
            if let pill = c.infoPill, trackSheet == nil, !locked, !showList {
                // sits exactly where the close X is: grows out of it, then folds back into the X
                VStack {
                    HStack { MediaInfoPill(info: pill, q: c.videoQuality, onDone: { withAnimation(.easeInOut(duration: 0.25)) { c.infoPill = nil } }); Spacer() }
                    Spacer()
                }
                .padding(.horizontal, 20).padding(.top, 10)
                .allowsHitTesting(false)
                .zIndex(5)
            }
            if locked {
                if showControls {
                    HStack {
                        Button { locked = false; scheduleHide() } label: { Image(systemName: "lock.fill").font(.title3).frame(width: 52, height: 52) }
                            .accessibilityLabel("解锁")
                            .glass(in: Circle(), interactive: true).foregroundStyle(.white)
                            .padding(.leading, 20)
                        Spacer()
                    }
                    .transition(.opacity)
                }
            } else if (showControls || trackSheet != nil) && !showList { controls.transition(.opacity) }
            if showList { playlistOverlay }
            if let sk = c.activeSkip, !locked, trackSheet == nil {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button { c.skipActive() } label: {
                            Label(sk.label, systemImage: "forward.end.fill").font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16).padding(.vertical, 10)
                        }
                        .glass(in: Capsule(), interactive: true).foregroundStyle(.white)
                    }
                    .padding(.trailing, 28).padding(.bottom, showControls ? 96 : 40)
                }
                .transition(.opacity)
            }
            if dmOn, !dm.comments.isEmpty {
                DanmakuLayerView(comments: dm.comments, timeMs: c.timeMs, playing: c.isPlaying, rate: c.rate)
                    .allowsHitTesting(false)
                    .padding(.top, videoInset.height).padding(.bottom, videoInset.height)
                    .ignoresSafeArea()
            }
            if !c.secondaryLine.isEmpty {
                VStack {
                    Text(c.secondaryLine).font(.system(size: max(10, min(34, 17 * subStyle888.scale / 100)), weight: .semibold)).foregroundStyle(.white)
                        .multilineTextAlignment(.center).shadow(color: .black.opacity(0.9), radius: 2)
                        .padding(.horizontal, 60).padding(.top, showControls ? 70 : 16)
                    Spacer()
                }
                .allowsHitTesting(false)
            }
            if let k = trackSheet { trackPanel(k) }
            if let t = c.toast {
                VStack {
                    Text(t).font(.footnote.weight(.medium)).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .glass(in: Capsule())
                        .padding(.top, 70)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .modifier(TranslationHost(bridge: c.bridge))
        .preferredColorScheme(.dark)
        .statusBarHidden(!showControls)
        .persistentSystemOverlays(.hidden)
        .task { c.onNext = { r in PlayerView.switching = true; onNext(r) }; await c.start(); c.setupPiP(); scheduleHide() }
        .task(id: dmOn) { dm.prepare904(c.request); if dmOn { await dm.load(c.request) } }
        .onAppear {
            if PlayerView.slideIn {
                PlayerView.slideIn = false
                swipeY = max(UIScreen.main.bounds.height, 400)
                withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { swipeY = 0 }
            }
            curFill = fillMode
            landscape = true
            if !PlayerView.switching { setOrientation(portrait: false) }   // 785 跟随旋转开着时进页横屏后可跟设备转
            // the old view's onDisappear can run after this onAppear (engine fallback / next episode):
            // clear the flag only later, or it forces portrait and a landscape film opens 竖屏
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { PlayerView.switching = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // 切回 App 后保持原来的方向，并重新铺一次画面；791 跟随旋转开着时不强制
            // （原半接：回 App 无条件 setOrientation 把已转好的竖屏拽回横屏，同 CP force:false 口径）
            setOrientation(portrait: !landscape, force: !followRotation)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { c.engine.applyFill(curFill, screen: screenSize) }
        }
        .onDisappear { c.stop(); if !PlayerView.switching { OrientationLock.set(.portrait, force: .portrait) } }
        .onChange(of: c.ended) { _, ended in if ended && !PlayerView.switching { close() } }
        .onChange(of: c.timeMs) { _, t in
            guard !didOrient, t > 300 else { return }
            didOrient = true
            c.engine.applyFill(curFill, screen: screenSize)
            let d = c.engine.videoDims
            if followVideo, d.height > d.width * 1.05, d.width > 0 { landscape = false; setOrientation(portrait: true) }
        }
        .sheet(isPresented: $showOnline) { OnlineSubtitleSheet(controller: c).sheetSize623(.fixed) } // 608 无档位短列表补三分之一可上拉
        .fullScreenCover(isPresented: $dmSearch) { DanmakuSearchView(store: dm) { dmOn = true } }
        .animation(.easeInOut(duration: 0.2), value: showControls)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: trackSheet)
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: showList)
        .animation(.spring, value: c.toast)
    }

    /// Side panel growing out of the bottom-right buttons (VidHub-style spring) so the video keeps playing in view; height follows the content.
    private func trackPanel(_ k: TrackSheetKind) -> some View {
        GeometryReader { g in
            let land = g.size.width > g.size.height
            // 1.23.57（用户要求）：音轨 / 字幕 / 设置 面板一律靠右、上下居中，变窄变小
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.001).contentShape(Rectangle())
                    .onTapGesture { closePanel() }
                Group {
                    if k == .more { morePanel }
                    else {
                        TrackSheet(c: c, kind: k, close: { closePanel() },
                                   openOnline: { closePanel(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showOnline = true } })
                    }
                }
                    .frame(width: land ? 240 : min(g.size.width - 32, 250),
                           height: min(g.size.height * 0.7, panelHeight(k)))
                    .glass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
                    .padding(.trailing, land ? 16 : 12)
                    // grows out of the tapped icon and folds back into it (VidHub-style)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.06, anchor: panelAnchor(k)).combined(with: .opacity),
                        removal: .scale(scale: 0.06, anchor: panelAnchor(k)).combined(with: .opacity.animation(.easeIn(duration: 0.18)))))
            }
        }
        .ignoresSafeArea(edges: .vertical)
    }

    /// Letterbox / pillarbox bars around the picture in 「适应屏幕」 mode, so overlays sit on the video, not on black.
    private var videoInset: CGSize {
        let d = c.engine.videoDims
        let W = screenSize.width, H = screenSize.height
        guard curFill == 0, d.width > 0, d.height > 0, W > 0, H > 0 else { return .zero }
        let va = d.width / d.height, sa = W / H
        if va > sa { return CGSize(width: 0, height: max(0, (H - W / va) / 2)) }
        return CGSize(width: max(0, (W - H * va) / 2), height: 0)
    }

    /// Where the button that opened a panel sits on the panel's frame, so the panel grows out of that icon.
    private func panelAnchor(_ k: TrackSheetKind) -> UnitPoint {
        _ = k; return UnitPoint(x: 1.05, y: 0.5)     // 1.23.57：从右边缘长出来
    }

    private func panelHeight(_ k: TrackSheetKind) -> CGFloat {
        switch k {
        case .more: return 200
        case .audio: return 44 + CGFloat(max(1, c.audioTracks.count)) * 38
        case .subtitle: return 400
        }
    }

    private func closePanel() {
        trackSheet = nil
        scheduleHide()
    }

    // Layout after the user's reference screenshots (2026-11-28):
    // top: ‹ title … PiP · settings | sides: rotate + fill (left), lock (right)
    // landscape bottom: time ─── time / 1.0x 选集 … −10 ⏯ +10 … audio subtitle
    // portrait: rotate/fill left, audio/lock/subtitle right on the picture; bottom: 1.0x −10 ⏯ +10 选集
    private var isLand: Bool { screenSize.width >= screenSize.height }

    private func flat(_ icon: String, size: CGFloat = 44, font: Font = .title2, label: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(font).frame(width: size, height: size).contentShape(Rectangle()) }
            .buttonStyle(.plain).shadow(color: .black.opacity(0.5), radius: 3)
            .accessibilityLabel(label ?? IconA11y443.label(icon))
            .hit44(max(0, (44 - size) / 2))
    }
    private var fillIcon: String { curFill == 0 ? "arrow.up.left.and.arrow.down.right" : curFill == 1 ? "arrow.down.right.and.arrow.up.left" : "arrow.left.and.right" }
    private func cycleFill() {
        curFill = (curFill + 1) % 3
        c.engine.applyFill(curFill, screen: screenSize)
        flash(["适应屏幕", "填充屏幕", "拉伸铺满"][curFill]); scheduleHide()
    }
    private var rotateBtn: some View {
        flat(landscape ? "iphone.gen3" : "iphone.gen3.landscape", label: "旋转屏幕") { landscape.toggle(); setOrientation(portrait: !landscape); scheduleHide() }
    }
    private var fillBtn: some View { flat(fillIcon, label: "画面填充") { cycleFill() } }
    private var lockBtn: some View { flat("lock.open", label: "锁定屏幕") { locked = true; showControls = true; scheduleHide() } }
    private var subBtn: some View {
        flat("captions.bubble") { trackSheet = .subtitle; hideTask?.cancel() }
            .opacity(trackSheet == .subtitle ? 0 : 1).scaleEffect(trackSheet == .subtitle ? 0.4 : 1)
    }
    private var audioBtn: some View {
        flat("waveform", label: "音轨") { trackSheet = .audio; hideTask?.cancel() }
            .opacity(trackSheet == .audio ? 0 : 1).scaleEffect(trackSheet == .audio ? 0.4 : 1)
    }
    @ViewBuilder private var listBtn: some View {
        if c.episodes.count > 1 {
            Button { showList = true; hideTask?.cancel() } label: { Text("选集").font(.title3.weight(.medium)).frame(minWidth: 44, minHeight: 44) }
                .buttonStyle(.plain).shadow(color: .black.opacity(0.5), radius: 3)
        }
    }
    private var playRow: some View {
        // 更多设置 toggles: 上一集/下一集 adds ⏮ ⏭ beside play, 快退/快进 adds −N / +N
        HStack(spacing: isLand ? 44 : (nextButton && seekButtons ? 18 : 32)) {
            if nextButton {
                flat("backward.end.fill", size: 44, font: .system(size: 24), label: "上一集") { c.playPrev(); scheduleHide() }
                    .disabled(c.prevRequest == nil).opacity(c.prevRequest == nil ? 0.35 : 1)
            }
            if seekButtons {
                flat(Self.seekIcon("gobackward", backStep), size: 52, font: .system(size: 30), label: "后退\(backStep)秒") { c.skip(Int32(-backStep)); scheduleHide() }
            }
            Button { c.toggle(); scheduleHide() } label: {
                Group {
                    if c.buffering && c.errorText == nil { ProgressView().controlSize(.large).tint(.white) }
                    else { Image(systemName: c.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 40)) }
                }
                .frame(width: 60, height: 56).contentShape(Rectangle())
            }
            .buttonStyle(.plain).shadow(color: .black.opacity(0.5), radius: 3)
            .accessibilityLabel(c.isPlaying ? "暂停" : "播放")
            if seekButtons {
                flat(Self.seekIcon("goforward", fwdStep), size: 52, font: .system(size: 30), label: "前进\(fwdStep)秒") { c.skip(Int32(fwdStep)); scheduleHide() }
            }
            if nextButton {
                flat("forward.end.fill", size: 44, font: .system(size: 24), label: "下一集") { c.playNext(); scheduleHide() }
                    .disabled(c.nextRequest == nil).opacity(c.nextRequest == nil ? 0.35 : 1)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: nextButton)
        .animation(.easeInOut(duration: 0.2), value: seekButtons)
    }
    private var progressRow: some View {
        HStack(spacing: 12) {
            Text(PlayerController.fmt(scrubbing ? Int32(Float(c.lengthMs) * scrubValue) : c.timeMs))
            ThinScrubber(value: scrubbing ? scrubValue : c.position,
                         onChanged: { v in scrubbing = true; scrubValue = v; hideTask?.cancel() },
                         onEnded: { v in scrubValue = v; c.seek(v); scrubbing = false; scheduleHide() })
            Text(PlayerController.fmt(c.lengthMs))
        }
        .font(.subheadline.monospacedDigit()).foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 2)
    }

    private var controls: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.45), .clear, .clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 0) {
                // top: back + title | picture in picture, settings
                HStack(spacing: 10) {
                    flat("xmark", size: 40, font: .title2.weight(.semibold), label: "关闭播放器") { close() }   // 用户要求：X，不要返回箭头
                    Text(c.title).font(.title3.weight(.semibold)).lineLimit(1)
                        .shadow(color: .black.opacity(0.5), radius: 3)
                    Spacer(minLength: 12)
                    // 1.23.165 去掉顶栏静止的画质徽章，只留开播时的动态徽章
                    flat(dmOn ? "text.bubble.fill" : "text.bubble", label: dmOn ? "关闭弹幕" : "开启弹幕") {
                        dmOn.toggle()
                        flash(dmOn ? (dm.status.isEmpty ? "弹幕已开启" : dm.status) : "弹幕已关闭"); scheduleHide()
                    }
                    // 851 PiP 只在真能用时显示（VLC/MPV+设置开+设备支持），原生内核/关设置不再常驻假钮
                    if !(c.engine is AVEngine), pipEnabled851, SamplePiP.supported {
                        flat("pip.enter", label: "画中画") {
                            if !c.pipBox.toggle() { flash("画中画未就绪，重新进入播放页后再试") }
                        }
                    }
                    flat("gearshape") { trackSheet = .more; hideTask?.cancel() }
                        .opacity(trackSheet == .more ? 0 : 1)
                }
                .opacity(c.infoPill == nil ? 1 : 0)   // the info pill stands in for it at start
                if isLand {
                    Spacer()
                    HStack {
                        VStack(spacing: 28) { if rotateButton && !Device.isPad { rotateBtn }; fillBtn }
                        Spacer()
                        lockBtn
                    }
                    Spacer()
                    progressRow
                    ZStack {
                        HStack(spacing: 24) { if btnSpeed { speedMenu }; listBtn; Spacer(); if btnAudio { audioBtn }; if btnSub { subBtn } }
                        playRow
                    }
                    .padding(.top, 6)
                } else {
                    // portrait: side buttons sit on the picture itself
                    Spacer(minLength: 0)
                    HStack(alignment: .center) {
                        VStack(spacing: 24) { if rotateButton && !Device.isPad { rotateBtn }; fillBtn }
                        Spacer()
                        VStack(spacing: 0) { if btnAudio { audioBtn }; Spacer(minLength: 16); lockBtn; Spacer(minLength: 16); if btnSub { subBtn } }
                    }
                    .frame(height: max(180, min(screenSize.height * 0.4, screenSize.height - 2 * videoInset.height - 120)))
                    Spacer(minLength: 0)
                    progressRow
                    HStack { if btnSpeed { speedMenu }; Spacer(); playRow; Spacer(); listBtn.frame(minWidth: 44) }
                        .padding(.top, 10)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
        }
    }

    private var transport: some View {
                    HStack(spacing: 22) {
                        if nextButton, c.prevRequest != nil {
                            roundButton("backward.end.fill", size: 48, label: "上一集") { c.playPrev() }
                        }
                        if seekButtons {
                            roundButton(Self.seekIcon("gobackward", backStep), size: 56, font: .title2, label: "后退\(backStep)秒") { c.skip(Int32(-backStep)); scheduleHide() }
                        }
                        Button { c.toggle(); scheduleHide() } label: {
                            Group {
                                if c.buffering && c.errorText == nil { ProgressView().controlSize(.large).tint(.white) }
                                else { Image(systemName: c.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 32)) }
                            }
                            .frame(width: 96, height: 66)
                        }
                        .glass(in: Capsule(), interactive: true)
                        .accessibilityLabel(c.isPlaying ? "暂停" : "播放")
                        if seekButtons {
                            roundButton(Self.seekIcon("goforward", fwdStep), size: 56, font: .title2, label: "前进\(fwdStep)秒") { c.skip(Int32(fwdStep)); scheduleHide() }
                        }
                        if nextButton, c.nextRequest != nil {
                            roundButton("forward.end.fill", size: 48, label: "下一集") { c.playNext() }
                        }
                    }
                    }

    private func roundButton(_ icon: String, size: CGFloat = 52, font: Font = .title3, label: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(font).frame(width: size, height: size) }
            .glass(in: Circle(), interactive: true)
            .accessibilityLabel(label ?? IconA11y443.label(icon))
            .hit44(max(0, (44 - size) / 2))
    }

    /// Episode strip (bottom-left list button): thumbnails with 第 N 集 / 第 S 季, 第 N 集.
    private var playlistOverlay: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.25).ignoresSafeArea().onTapGesture { showList = false; scheduleHide() }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 20) {
                        ForEach(c.episodes) { e in
                            Button {
                                showList = false
                                if !e.current { PlayerView.switching = true; onNext(e.request) }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .bottomLeading) {
                                        EpisodeThumb(still: e.still, backdrop: e.backdrop, poster: e.poster, title: e.still == nil && e.backdrop == nil && e.poster == nil ? e.title : "")
                                            .frame(width: 200, height: 112)
                                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        if e.current {
                                            Image(systemName: "waveform").font(.caption.weight(.bold)).padding(6)
                                                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 8)).padding(8)
                                        }
                                    }
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(e.current ? Color.green : .clear, lineWidth: 2.5))
                                    Text(e.title).font(.headline).lineLimit(1)
                                    Text(e.subtitle).font(.subheadline).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                                }
                                .frame(width: 200, alignment: .leading)
                                .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain).id(e.id)
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .frame(height: 190)
                .onAppear { if let cur = c.episodes.first(where: { $0.current }) { proxy.scrollTo(cur.id, anchor: .center) } }
            }
            .padding(.bottom, 20)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// 更多设置 panel (gear button).
    private var morePanel: some View {
        VStack(spacing: 0) {
            Text("更多设置").font(.system(size: 14, weight: .semibold)).padding(.vertical, 8)
            Divider().overlay(.white.opacity(0.15))
            ScrollView {
                VStack(spacing: 0) {
                    danmakuRows
                    LockedMenu {
                        Button { ManualSegments.setIntroEnd(c.segKey, c.timeMs); c.reloadSegments(); flash("已把当前位置设为片头结束") } label: { Label("当前位置设为片头结束", systemImage: "forward.frame") }
                        Button { ManualSegments.setCreditsFromEnd(c.segKey, max(0, c.lengthMs - c.timeMs)); c.reloadSegments(); flash("已把当前位置设为片尾开始") } label: { Label("当前位置设为片尾开始", systemImage: "backward.frame") }
                        Button(role: .destructive) { ManualSegments.clear(c.segKey); c.reloadSegments(); flash("已清除手动片头片尾") } label: { Label("清除手动片头片尾", systemImage: "xmark.circle") }
                    } label: { moreRow("forward.end", "跳过片头片尾") { Image(systemName: "chevron.down").foregroundStyle(.white.opacity(0.7)) } }
                    moreRow("backward.end", "上一集 / 下一集按钮") { Toggle("", isOn: $nextButton).labelsHidden().accessibilityLabel("上一集 / 下一集按钮") }
                    moreRow("arrow.clockwise", "快退 / 快进按钮") { Toggle("", isOn: $seekButtons).labelsHidden().accessibilityLabel("快退 / 快进按钮") }
                    if shotButton { Button { closePanel(); snapshot() } label: { moreRow("camera", "截图") { EmptyView() } } }   // 785
                }
            }
        }
        .foregroundStyle(.white).tint(.green)
    }
    /// 更多设置 › 弹幕: 关闭 / the matched episodes (✓ current) / 搜索…
    @ViewBuilder private var danmakuRows: some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { dmExpanded.toggle() } } label: {
            moreRow("text.bubble", dmOn ? (dm.current.map { "弹幕 · " + $0.server } ?? "弹幕") : "弹幕 · 关闭") {
                Image(systemName: dmExpanded ? "chevron.down" : "chevron.right").foregroundStyle(.white.opacity(0.7))
            }
        }
        .buttonStyle(.plain)
        if dmExpanded {
            VStack(alignment: .leading, spacing: 0) {
                dmChoice(!dmOn, "关闭") { dmOn = false }
                ForEach(dm.candidates) { cand in
                    dmChoice(dmOn && dm.current?.id == cand.id, cand.title + " — " + cand.server) {
                        dm.markManualPick904()
                        dmOn = true
                        Task { await dm.choose(cand) }
                    }
                }
                if dm.searching { HStack { ProgressView().tint(.white); Text("匹配中…").font(.caption) }.padding(.horizontal, 54).frame(minHeight: 36) }
                else if dm.candidates.isEmpty, !dm.status.isEmpty { Text(dm.status).font(.caption).foregroundStyle(.white.opacity(0.6)).padding(.horizontal, 54).padding(.vertical, 6) }
                Button { closePanel(); dmSearch = true } label: {
                    HStack(spacing: 12) { Image(systemName: "magnifyingglass"); Text("搜索…"); Spacer() }
                        .font(.subheadline).padding(.leading, 54).padding(.trailing, 16).frame(minHeight: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider().overlay(.white.opacity(0.15))
        }
    }
    private func dmChoice(_ on: Bool, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark").font(.caption.weight(.bold)).opacity(on ? 1 : 0).frame(width: 22).padding(.top, 2)
                Text(title).font(.subheadline).multilineTextAlignment(.leading).lineLimit(3)
                Spacer(minLength: 0)
            }
            .padding(.leading, 24).padding(.trailing, 16).padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    private func moreRow<T: View>(_ icon: String, _ title: String, @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).frame(width: 24)
            Text(title).multilineTextAlignment(.leading)
            Spacer()
            trailing()
        }
        .font(.system(size: 13)).padding(.horizontal, 12).frame(minHeight: 36).contentShape(Rectangle())
    }


    private var speedMenu: some View {
        LockedMenu {
            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { (r: Double) in
                Button { c.setRate(Float(r)) } label: {
                    if abs(Double(c.rate) - r) < 0.01 { Label("\(r, specifier: "%g")×", systemImage: "checkmark") } else { Text("\(r, specifier: "%g")×") }
                }
            }
        } label: {
            Text(String(format: Double(c.rate) == Double(c.rate).rounded() ? "%.1fx" : "%gx", Double(c.rate))).font(.title3.weight(.medium)).frame(minWidth: 44, minHeight: 44)
        }
    }

    private func toggleControls() { showControls.toggle(); if showControls { scheduleHide() } }

    // MARK: gestures

    private var gestures: some View {
        GestureLayer(
            onTap: {
                if longLocked { endLong(force: true); return }
                toggleControls()
            },
            onDoubleTap: { z in
                if locked && !lockGestures { toggleControls(); return }
                let act = z == .center ? (dtCenter == "play" ? "play" : "none") : dtSides
                switch act {
                case "play": c.toggle(); flash(c.isPlaying ? "播放" : "暂停")
                case "seek":
                    if z == .left { c.skip(Int32(-backStep)); flash("后退 \(backStep) 秒") }
                    else if z == .right { c.skip(Int32(fwdStep)); flash("快进 \(fwdStep) 秒") }
                    else { toggleControls() }
                default: toggleControls()
                }
            },
            onLongBegan: {
                guard longPressOn, !(locked && !lockGestures), c.isPlaying else { return }
                if longLocked { return }
                rateBeforeLong = c.rate
                longSpeed = longRate
                c.setRate(Float(longSpeed))
                longActive = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            },
            onLongMoved: { d in
                guard longActive, !longLocked else { return }
                if longLockOn, d.height < -70 { longLocked = true; UIImpactFeedbackGenerator(style: .medium).impactOccurred(); return }
                if longSlide {
                    let steps = (d.width / 40).rounded()
                    let v = min(4, max(1.25, longRate + Double(steps) * 0.25))
                    if v != longSpeed { longSpeed = v; c.setRate(Float(v)) }
                }
            },
            onLongEnded: { if !longLocked { endLong(force: false) } },
            onPan: { began, left, dy, ended in
                guard swipeLevels, !locked else { return }
                if ended { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { levelHUD = nil }; return }
                if began { return }
                if left {
                    SystemLevels.brightness += dy
                    levelHUD = "☀︎ 亮度 \(Int(SystemLevels.brightness * 100))%"
                } else {
                    SystemLevels.volume += Float(dy)
                    levelHUD = "音量 \(Int(SystemLevels.volume * 100))%"
                }
            },
            onSwipe: { dy, ended in
                guard !locked else { return }
                if !ended { swipeY = min(0, dy); return }
                if dy < -120, c.nextRequest != nil {
                    withAnimation(.easeIn(duration: 0.25)) { swipeY = -max(screenSize.height, 400) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { PlayerView.slideIn = true; c.playNext() }
                } else { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { swipeY = 0 } }
            },
            onTwoFingerPan: { began, dy, ended in
                guard !locked else { return }
                let st = SubtitleStyle.shared
                if began { subPosStart = st.position; return }
                let v = max(0, min(100, subPosStart + Double(dy) * 100))
                if !c.engine.setSubPosition(v) {
                    if ended { flash("当前内核不支持调整字幕位置") }
                    return
                }
                if ended { st.position = v; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { levelHUD = nil } }
                else { levelHUD = "字幕位置 " + (v >= 99.5 ? "底部" : v <= 0.5 ? "顶部" : "\(Int(v))%") }
            },
            onPinch: { scale, ended in
                guard pinchZoom, !locked, ended else { return }
                if scale > 1.12 { curFill = 1; flash("填充屏幕") }
                else if scale < 0.9 { curFill = 0; flash("适应屏幕") }
                else { return }
                c.engine.applyFill(curFill, screen: screenSize)
            })
    }

    private func endLong(force: Bool) {
        guard longActive else { return }
        longActive = false; longLocked = false
        c.setRate(longRestore == "one" ? 1 : rateBeforeLong)
    }

    private func snapshot() {
        c.engine.saveSnapshot { ok in flash(ok ? "截图已保存到相册" : "截图失败") }
    }

    static func seekIcon(_ base: String, _ s: Int) -> String {
        [5, 10, 15, 30, 45, 60].contains(s) ? "\(base).\(s)" : base
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(1, hideAfter) * 1_000_000_000))
            if !Task.isCancelled, c.isPlaying || locked, !scrubbing, trackSheet == nil, !showOnline, !showList { showControls = false }
        }
    }
    private func flash(_ s: String) { c.showToast888(s) }
    private func close() { c.stop(); OrientationLock.leavePlayer { dismiss() } }

    private func setOrientation(portrait: Bool, force: Bool = true) {
        // 785 跟随设备旋转开：横竖都跟随（这里只强制到目标方向，之后转手机跟着转）；
        // 关：锁在当前横/竖轴，竖屏只能用旋转按钮或竖版视频进入。
        // 791 force=false（切回 App 且跟随开）只放开 mask 不强制方向。
        let allowed: UIInterfaceOrientationMask = followRotation ? .allButUpsideDown : (portrait ? .portrait : .landscape)
        OrientationLock.set(allowed, force: force ? (portrait ? .portrait : .landscapeRight) : nil)
    }
}

struct OnlineSubtitleSheet: View {
    @ObservedObject var controller: PlayerController
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [OnlineSubtitle] = []
    @State private var loading = false
    @State private var searched888 = false
    @State private var failure888: String?   // 888 搜索失败原因（与「没结果」分开显示）

    var body: some View {
        NavigationStack {
            List { Group {
                if !SubtitleService.hasOnlineProvider {
                    Text("请先在「设置 › 字幕」里填写射手网(assrt) Token 或 OpenSubtitles API Key。").foregroundStyle(.secondary)
                } else if loading {
                    HStack { ProgressView(); Text("正在搜索…").foregroundStyle(.secondary) }
                } else if let failure888 {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("搜索失败：\(failure888)").foregroundStyle(.orange)
                        Button("重试") { Task { await run() } }
                    }
                } else if searched888 && results.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("没有找到匹配的字幕，换个关键词试试。").foregroundStyle(.secondary)
                        Button("重试") { Task { await run() } }
                    }
                }
                ForEach(results) { r in
                    Button {
                        Task { await controller.loadOnline(r); dismiss() }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(r.title).lineLimit(2)
                            Text("\(r.provider) · \(r.language)").font(.caption).foregroundStyle(.secondary)
                            // 888 错集/未标注集数提醒（手动选仍可加载，决定权在用户）
                            if let w = controller.onlineWarning888(r) {
                                Text(String(w.drop(while: { $0 != ":" }).dropFirst()))
                                    .font(.caption)
                                    .foregroundStyle(w.hasPrefix("conflict:") ? .orange : .secondary)
                            }
                        }
                    }
                }
            }.glassRows() }.glassPage()
            .overlay { if loading { ProgressView() } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "片名")
            .tint(.textSelection833)   // 833 搜索框选区深蓝可见
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
            .onSubmit(of: .search) { Task { await run() } }
            .navigationTitle("在线字幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .task { if query.isEmpty { query = controller.searchQuery; await run() } }
        }
    }
    private func run() async {
        loading = true
        failure888 = nil
        results = await SubtitleService.search(query)
        searched888 = true
        // 888 空结果探活：服务失败与真没结果分开说
        if results.isEmpty, SubtitleService.hasOnlineProvider {
            failure888 = await controller.probeOnline888(query)
        }
        loading = false
    }
}


/// 导入字幕: present the Files picker from the top view controller. A SwiftUI .fileImporter inside the track panel lost
/// its presenter when the panel closed, leaving a blank picker that could not be used or dismissed.
@MainActor
final class SubFilePicker: NSObject, UIDocumentPickerDelegate {
    private static var current: SubFilePicker?
    private let onPick: (URL) -> Void
    private init(_ f: @escaping (URL) -> Void) { onPick = f }

    static func present(_ f: @escaping (URL) -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let root = (scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first)?.rootViewController else { return }
        var top = root
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        let p = SubFilePicker(f)
        current = p
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        vc.delegate = p
        vc.allowsMultipleSelection = false
        vc.modalPresentationStyle = .formSheet
        vc.overrideUserInterfaceStyle = .dark
        top.present(vc, animated: true)
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let u = urls.first { onPick(u) }
        Self.current = nil
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { Self.current = nil }
}

enum TrackSheetKind: String, Identifiable { case subtitle, audio, more; var id: String { rawValue } }

struct TrackSheet: View {
    @ObservedObject var c: PlayerController
    let kind: TrackSheetKind
    let close: () -> Void
    let openOnline: () -> Void
    @State private var importing = false

    enum Page: Hashable { case embedded, external, secondary, ai, aiTr, sysTr, aiSettings, display }
    @State private var path: [Page] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 0) {
                    if kind == .subtitle { subtitleRoot } else { audioRoot }
                }
                .padding(.bottom, 10)
            }
            .scrollIndicators(.hidden)
            .foregroundStyle(.white)
            .toolbar(.hidden, for: .navigationBar)
            .containerBackground(.clear, for: .navigation)
            .navigationDestination(for: Page.self) { p in destination(p) }
        }
        .preferredColorScheme(.dark)
        .tint(.green)
    }

    // MARK: 字幕 (one list like VidHub: 选择字幕 › …, 操作)
    private var allTracks: [TrackInfo] { c.subtitleTracks.filter { $0.id >= 0 && $0.name != "关闭" && $0.name != "Disable" } }
    /// Tracks added from files (sidecar / 导入 / 在线 / AI 译) — matched by file name.
    private func isExternal(_ t: TrackInfo) -> Bool {
        if t.name.hasSuffix("外挂") { return true }          // mpv marks sub-add'ed tracks
        return c.loadedSubs.contains { s in
            let stem = (s.name as NSString).deletingPathExtension
            return t.name == s.name || (!stem.isEmpty && t.name.contains(stem)) || t.name.contains(s.url.deletingPathExtension().lastPathComponent)
        }
    }
    private var embedded: [TrackInfo] { allTracks.filter { !isExternal($0) } }
    private var external: [TrackInfo] { allTracks.filter(isExternal) }
    private var currentTrack: TrackInfo? { allTracks.first { $0.id == c.currentSub } }
    private var aiOn: Bool { UserDefaults.standard.object(forKey: "ai.enabled") as? Bool ?? true }

    /// 1.23.165 翻译页共用：列出外挂字幕，点一条就翻译；没有外挂字幕时给说明
    @ViewBuilder private func translateList(_ go: @escaping ((name: String, url: URL)) -> Void) -> some View {
        sectionTitle("选择要翻译的外挂字幕")
        if c.loadedSubs.isEmpty {
            Text("这个视频还没有外挂字幕。先在「字幕」里加载或搜索字幕，再回来翻译（内封字幕不支持翻译）。")
                .font(.footnote).foregroundStyle(.white.opacity(0.55))
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 6)
        } else {
            ForEach(Array(c.loadedSubs.enumerated()), id: \.offset) { _, s in
                navRow("captions.bubble", s.name, nil, chevron: false) { go(s) }
                    .disabled(c.translating)
            }
        }
    }

    @ViewBuilder private var subtitleRoot: some View {
        let cur = currentTrack
        sectionTitle("选择字幕")
        // 1.23.57（用户要求）：内封和外挂不再分两项（外挂常被认成内封），统称「字幕」，全部放在一个列表里
        navRow(cur != nil ? "checkmark" : "captions.bubble", "字幕",
               cur?.name ?? (allTracks.isEmpty ? "无" : "\(allTracks.count) 条")) { path.append(.embedded) }
        if (c.engineSecondary && !embedded.isEmpty) || !c.loadedSubs.isEmpty {
            navRow("text.bubble", "副字幕", c.secondaryKey == "off" ? "关闭" : secondaryName) { path.append(.secondary) }
        }
        if aiOn { navRow("waveform", "AI 实时字幕", c.captioner.starting888 ? "正在开启…" : c.captioner.running ? "开启" : "关闭") { path.append(.ai) } }
        // 1.23.165（用户要求）：AI 翻译和系统翻译拆成两项
        if UserDefaults.standard.object(forKey: "aitr.enabled") as? Bool ?? true {
            navRow("sparkles", "AI 翻译", c.translating ? "翻译中" : nil) { path.append(.aiTr) }
        }
        navRow("translate", "系统翻译", c.translating ? "翻译中" : nil) { path.append(.sysTr) }
        navRow("xmark.circle", "关闭字幕", nil, chevron: false) { c.selectSub(-1) }
        // 1.23.50 整理：选择字幕 → 添加字幕 → 显示设置
        divider
        sectionTitle("添加字幕")
        importRows
        divider
        sectionTitle("显示")
        navRow("gearshape", "显示设置", nil) { path.append(.display) }
    }
    /// 1.23.50：搜索 / 从网盘导入（直接打开这个视频的文件夹）/ 从手机文件导入
    @ViewBuilder private var importRows: some View {
        navRow("magnifyingglass", "搜索字幕", nil, chevron: false) { openOnline() }
        if c.request.source.kind != .local, !c.request.source.kind.isMediaServer {
            navRow("externaldrive.badge.icloud", "从网盘导入", nil, chevron: false) { CloudSubPicker.present(c) }
        }
        navRow("square.and.arrow.down", c.request.source.kind == .local ? "导入字幕" : "从手机文件导入", nil, chevron: false) { SubFilePicker.present { u in c.loadLocalSub(u) } }
    }
    private var secondaryName: String {
        let k = c.secondaryKey
        if k.hasPrefix("e:"), let id = Int32(k.dropFirst(2)) { return allTracks.first { $0.id == id }?.name ?? "已开启" }
        if k.hasPrefix("f:"), let i = Int(k.dropFirst(2)), i < c.loadedSubs.count { return c.loadedSubs[i].name }
        return "已开启"
    }

    @ViewBuilder private func destination(_ p: Page) -> some View {
        switch p {
        case .embedded:
            page("字幕") {
                line("关闭", nil, selected: c.currentSub < 0) { c.selectSub(-1) }
                ForEach(allTracks, id: \.id) { t in line(t.name, nil, selected: t.id == c.currentSub) { c.selectSub(t.id) } }
                if allTracks.isEmpty { empty("这个视频还没有字幕") }
                divider
                importRows
            }
        case .external:
            page("外挂字幕") {
                ForEach(external, id: \.id) { t in line(t.name, nil, selected: t.id == c.currentSub) { c.selectSub(t.id) } }
                if external.isEmpty { empty("还没有外挂字幕") }
                divider
                importRows
            }
        case .secondary:
            page("副字幕") {
                Text("显示在顶部 · 仅文本字幕 · 字号跟随字幕样式 · 不能与主字幕同一条").font(.footnote).foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 4)
                line("关闭", nil, selected: c.secondaryKey == "off") { c.setSecondary("off") }
                if c.engineSecondary {
                    ForEach(embedded, id: \.id) { t in line(t.name, "内封", selected: c.secondaryKey == "e:\(t.id)") { c.setSecondary("e:\(t.id)") } }
                }
                ForEach(Array(c.loadedSubs.enumerated()), id: \.offset) { i, s in
                    line(s.name, "外挂", selected: c.secondaryKey == "f:\(i)") { c.setSecondary("f:\(i)") }
                }
            }
        case .ai:
            page("AI 实时字幕") {
                line("AI 实时字幕", c.captioner.detail888, selected: c.captioner.running) { Task { await c.toggleAICaptions() } }
                AILanguageRows888(captioner: c.captioner)
                    .padding(.horizontal, 20)
            }
        case .aiTr:
            page("AI 翻译") {
                if c.translating {
                    line("取消翻译", "已完成的部分不会保存", selected: false) { c.cancelTranslation888() }
                }
                translateList { s in Task { await c.aiTranslateSub(s.url, name: s.name) } }
                divider
                navRow("key", "AI 翻译设置", AITranslateConfig.shared.provider.title) { path.append(.aiSettings) }
            }
        case .sysTr:
            page("系统翻译") {
                if c.translating {
                    line("取消翻译", "已完成的部分不会保存", selected: false) { c.cancelTranslation888() }
                }
                translateList { s in Task { await c.translateSub(s.url, name: s.name) } }
                Text("使用 iPhone 本地翻译，需在「设置 › App › 翻译」下载对应语言。")
                    .font(.footnote).foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 6)
            }
        case .aiSettings:
            VStack(spacing: 0) {
                pageHeader("AI 翻译设置")
                Form { Group { AITranslateSettings() }.glassRows() }.glassPage().scrollContentBackground(.hidden)
            }
            .pageChrome()
        case .display:
            VStack(spacing: 0) {
                pageHeader("显示设置")
                List { Group {
                    Section("字幕延迟（当前 \(String(format: "%.1f", Double(c.subDelayMs) / 1000)) 秒，范围 ±10 秒，按视频保存）") {
                        HStack {
                            Button("提前 0.5 秒") { c.shiftSubDelay(-500) }.buttonStyle(.bordered)
                                .disabled(c.subDelayMs <= -PlayerController.subDelayLimit888)
                            Spacer()
                            Button("延后 0.5 秒") { c.shiftSubDelay(500) }.buttonStyle(.bordered)
                                .disabled(c.subDelayMs >= PlayerController.subDelayLimit888)
                        }
                        // 888 AV+外挂副字幕时明说移的是副字幕；不支持时明说原因
                        if let note = c.subDelayNote888 {
                            Text(note).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    SubtitleStyleEditor(positionEnabled851: c.engine is MPVEngine)   // 851 位置只 MPV 有效
                }.glassRows() }.glassPage()
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 38)
            }
            .pageChrome()
        }
    }

    // MARK: 音频
    @ViewBuilder private var audioRoot: some View {
        sectionTitle("音轨")
        ForEach(c.audioTracks, id: \.id) { t in
            line(Self.audioTitle(t.name), Self.audioDetail(t.name), selected: t.id == c.currentAudio) { c.selectAudio(t.id) }
        }
        if c.audioTracks.isEmpty { empty("没有可选音轨") }
    }
    private static let codecs: [(String, String)] = [("truehd", "TrueHD"), ("e-ac-3", "EAC3"), ("eac3", "EAC3"), ("ac-3", "AC3"), ("ac3", "AC3"),
        ("dts-hd", "DTS-HD"), ("dts", "DTS"), ("flac", "FLAC"), ("opus", "Opus"), ("aac", "AAC"), ("mp3", "MP3"), ("pcm", "PCM")]
    private static func langCode(_ n: String) -> String? {
        let toks = n.lowercased().split(whereSeparator: { !$0.isLetter })
        let skip: Set<String> = ["aac", "dts", "mp3", "pcm", "eac", "ac3", "hdr", "kbps", "dub", "the", "and", "mix", "ddp", "dd", "ch"]
        for t in toks where t.count == 3 {
            let s = String(t)
            if skip.contains(s) { continue }
            if let name = Locale(identifier: "zh-Hans").localizedString(forLanguageCode: s), name.lowercased() != s { return name }
        }
        return nil
    }
    static func audioTitle(_ n: String) -> String {
        let t = n.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "音轨" : t
    }
    static func audioDetail(_ n: String) -> String? {
        let s = n.lowercased()
        var parts: [String] = []
        if let l = langCode(n), !n.contains(l) { parts.append(l) }
        if let c = codecs.first(where: { s.contains($0.0) })?.1, !n.contains(c) { parts.append(c) }
        if let ch = channelTag(n) { parts.append(ch) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    static func channelTag(_ n: String) -> String? {
        let s = n.lowercased()
        if s.contains("7.1") { return "7.1 声道" }
        if s.contains("5.1") || s.contains("6 ch") || s.contains("6ch") { return "5.1 声道" }
        if s.contains("atmos") { return "全景声" }
        if s.contains("stereo") || s.contains("立体声") || s.contains("2.0") { return "立体声" }
        if s.contains("mono") || s.contains("单声道") { return "单声道" }
        return nil
    }

    // MARK: rows
    private var divider: some View {
        Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.horizontal, 20).padding(.vertical, 6)
    }
    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
    }
    private func empty(_ t: String) -> some View {
        Text(t).font(.footnote).foregroundStyle(.white.opacity(0.45)).frame(maxWidth: .infinity).padding(.vertical, 16)
    }
    /// icon · title / grey subtitle · chevron
    private func navRow(_ icon: String, _ title: String, _ sub: String?, chevron: Bool = true, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 13, weight: .medium)).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    if let sub, !sub.isEmpty { Text(sub).font(.system(size: 10)).foregroundStyle(.white.opacity(0.45)).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if chevron { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6)) }
            }
            .padding(.horizontal, 12).frame(minHeight: 36).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    /// ✓ · title / grey detail
    private func line(_ name: String, _ detail: String?, selected: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            HStack(spacing: 14) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).opacity(selected ? 1 : 0).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 13, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                    if let detail, !detail.isEmpty { Text(detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.45)).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(minHeight: 36).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func pageHeader(_ t: String) -> some View {
        HStack(spacing: 6) {
            Button { if !path.isEmpty { path.removeLast() } } label: {
                Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold)).frame(width: 28, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain)
            .accessibilityLabel("返回").hit44(6)
            Text(t).font(.system(size: 14, weight: .semibold))
            Spacer()
        }
        .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 2)
    }
    /// Sub page: own header instead of the system bar (that bar drew a big glass/rainbow strip).
    private func page<V: View>(_ t: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(spacing: 0) {
            pageHeader(t)
            ScrollView { VStack(spacing: 0) { content() }.padding(.bottom, 10) }.scrollIndicators(.hidden)
        }
        .pageChrome()
    }
    private func row(_ name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name).foregroundStyle(.primary)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
    }
}

private extension View {
    /// Track-panel sub page: no system nav bar, transparent so the panel's glass shows through.
    func pageChrome() -> some View {
        self.foregroundStyle(.white)
            .toolbar(.hidden, for: .navigationBar)
            .navigationBarBackButtonHidden(true)
            .containerBackground(.clear, for: .navigation)
    }
}


/// Pops in as an icon, springs open to show the video / audio format, folds back and fades (VidHub-style).
struct MediaInfoPill: View {
    let info: PlayerController.InfoPill
    /// 1.23.165 视频部分改用正式 VideoQualityBadge 的内容（分辨率块 · SDR/HDR · 编码 · 码率），完整显示
    var q: PlayerController.VideoQuality? = nil
    var onDone: () -> Void = {}
    /// 0 hidden (X spot empty) · 2 open · 3 folded back into a round X
    @State private var stage = 0
    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Image(systemName: "play.circle.fill").font(.system(size: 22, weight: .semibold)).symbolRenderingMode(.hierarchical)
                    .opacity(stage == 3 ? 0 : 1)
                Image(systemName: "xmark").font(.title3).opacity(stage == 3 ? 1 : 0)
            }
            .frame(width: stage == 3 ? 52 : 30, height: 30)
            if stage == 2 {
                HStack(spacing: 12) {
                    if let q { VideoQualityBadge.Content(q: q) } else { block(info.video, info.videoSub) }
                    if !info.audio.isEmpty {
                        Rectangle().fill(.white.opacity(0.25)).frame(width: 0.6, height: 24)
                        block(info.audio, info.audioSub)
                    }
                }
                .fixedSize()
                .transition(.opacity.combined(with: .offset(x: -16)))
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, stage == 3 ? 0 : 11).padding(.trailing, stage == 2 ? 18 : (stage == 3 ? 0 : 11))
        .frame(height: 52)
        .glass(in: Capsule())
        .background(Color.black.opacity(0.3), in: Capsule())
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        .geometryGroup()          // 1.23.165 尺寸和内容一起插值，展开/收起不再一顿一顿
        .compositingGroup()
        .scaleEffect(stage == 0 ? 0.4 : 1, anchor: .leading)
        .opacity(stage == 0 ? 0 : 1)
        .task {
            // slow open out of the X spot, hold, slow fold back into the X（动画不变，改成无回弹弹簧更顺）
            try? await Task.sleep(nanoseconds: 250_000_000)
            withAnimation(.spring(duration: 1.0, bounce: 0)) { stage = 2 }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            withAnimation(.spring(duration: 1.0, bounce: 0)) { stage = 3 }
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            onDone()
        }
    }
    private func block(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(a).font(.system(size: 12, weight: .bold))
            if !b.isEmpty { Text(b).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.white.opacity(0.6)) }
        }
        .lineLimit(1)
    }
}


/// 1.23.105 VideoQualityBadge：播放器右上角。分辨率实心块 + 动态范围彩色字 + 编码小字，清玻璃胶囊
struct VideoQualityBadge: View {
    let q: PlayerController.VideoQuality
    private var rangeColor: Color {
        switch q.range {
        case "杜比视界": return Color(red: 0.75, green: 0.55, blue: 1)
        case "", "SDR": return .white
        default: return Color(red: 1, green: 0.8, blue: 0.3)
        }
    }
    var body: some View {
        Content(q: q)
        .padding(.horizontal, 6).frame(height: 28)
        .glass(in: Capsule(), tint: .black.opacity(0.15))
        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
        .fixedSize()
        .allowsHitTesting(false)
    }

    /// 1.23.165 徽章内容（开播动态徽章里也用）
    struct Content: View {
      let q: PlayerController.VideoQuality
      private var rangeColor: Color {
        switch q.range {
        case "杜比视界": return Color(red: 0.75, green: 0.55, blue: 1)
        case "", "SDR": return .white
        default: return Color(red: 1, green: 0.8, blue: 0.3)
        }
      }
      var body: some View {
        HStack(spacing: 6) {
            if !q.res.isEmpty {
                Text(q.res == "4K" ? "4K" : q.res.replacingOccurrences(of: "p", with: "P"))
                    .font(.system(size: 11, weight: .heavy)).foregroundStyle(.black)
                    .padding(.horizontal, 6).frame(height: 18)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white))
            }
            if !q.range.isEmpty {
                Text(q.range == "杜比视界" ? "DOLBY VISION" : q.range)
                    .font(.system(size: 10, weight: .heavy)).foregroundStyle(rangeColor).lineLimit(1)
            }
            if !q.codec.isEmpty {
                Text(q.codec).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
            }
            // 1.23.126 末尾追加视频码率
            if !q.rate.isEmpty {
                Text("· " + q.rate).font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.8)).lineLimit(1)
            }
        }
        .fixedSize()
      }
    }
}
