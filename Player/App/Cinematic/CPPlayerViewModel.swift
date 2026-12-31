import Foundation
import SwiftUI
import UIKit   // 1017 M5 UIAccessibility.isVoiceOverRunning
import Combine

// MARK: - 1.23.255 Phase3 PlayerViewModel → 适配层
// 界面状态（控制层显隐、面板、自动隐藏、弹幕面板滑块…）照 Phase3；播放数据全部读自 CPPlaybackBackend（Hark 内核）。
// 原 Phase3 的 AVPlayer、示例剧集、示例弹幕、SRT 解析都去掉了：外挂字幕由内核自己渲染（VLC / MPV；系统内核会带字幕切到 MPV）。

@MainActor
final class CPPlayerViewModel: ObservableObject {
    let backend: CPPlaybackBackend
    let danmaku = DanmakuStore()
    private var sub: AnyCancellable?
    private var hideTask: Task<Void, Never>?

    @Published var controlsVisible = true
    @Published var activePanel: CPPlayerPanel?
    /// 917 ATV 玻璃菜单 / 选集标签开着时不自动隐藏控制层
    @Published var atvMenu917: ATVMenu917?
    @Published var showEpisodes917 = false
    /// 851 弹幕显示风格持久化（dm.mode851），渲染层 DanmakuLook.current 真读：
    /// 经典=上半屏+字号×0.85+同屏≤30，影院=按设置全量
    var danmakuMode: String {
        get { UserDefaults.standard.string(forKey: "dm.mode851") ?? "影院模式" }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "dm.mode851") }
    }
    @Published var locked = false
    @Published var levelHUD: String?
    /// 0 适应 / 1 填充 / 2 拉伸（Hark av.fill 为默认值）
    @Published var fillMode = UserDefaults.standard.integer(forKey: "av.fill")
    @Published var screenSize: CGSize = .zero
    /// 横屏 / 竖屏（Hark 旋转按钮；竖版视频自动竖屏）
    @Published var landscape = true
    /// Hark 自有设置页（字幕样式 / AI 翻译设置）用系统 sheet 打开，挂在播放页上（面板关掉也不会丢）
    @Published var sheet: CPSheet?
    @Published var showDanmakuSearch = false
    /// 840 播放页状态（跳过片头片尾1016右上菜单/比例1014画面设置/定时1012右上菜单；更多面板1016整删）
    @Published var moreState840 = VideoMoreState()
    private var sleepTask840: Task<Void, Never>?
    private var sleepDeadline1017: UInt64?   // 1017 M8 分钟档截止（mach uptime ns），旁白报剩余
    private var suppressSleepAnnounce840 = false   // 到点自动关定时不报「已取消」
    private var refreshingMore840 = false   // 打开面板读真实状态不回写（在线标记不误转手动）

    /// 电影名 / 剧名（媒体库条目），没有就用播放标题
    let movieTitle: String
    let isSeries: Bool
    /// 917 选集标签「简介」：当前集简介优先，其次条目简介，无数据为空不编造
    let overview917: String

    init(backend: CPPlaybackBackend) {
        self.backend = backend
        let r = backend.request
        if let iid = r.itemId, let item = LibraryStore.shared.item(iid) {
            movieTitle = item.title
            isSeries = item.isTV
            let epSynopsis = backend.episodes.first(where: \.isCurrent)?.synopsis899 ?? ""
            overview917 = epSynopsis.isEmpty ? (item.overview ?? "") : epSynopsis
        } else {
            movieTitle = backend.displayTitle
            isSeries = backend.episodes.count > 1
            overview917 = backend.episodes.first(where: \.isCurrent)?.synopsis899 ?? ""
        }
        // 851 画面比例回读上次选择（av.aspect851）：强制比例（16:9/4:3）照单恢复；
        // 原始/填充以设置键 av.fill 为准（用户在设置里改了默认画面要生效），选中态与实际一致
        // 1016 跳过钮 active 态要真实：进页先按设置三开关读自动跳过（原打开面板才读）
        moreState840.autoSkip = PlayerPrefs.skipIntro || PlayerPrefs.skipCredits || PlayerPrefs.skipPreview
        if let raw = UserDefaults.standard.string(forKey: "av.aspect851"),
           let a = VideoAspect(rawValue: raw), a.forcedRatio840 != nil {
            moreState840.aspect = a
        } else if fillMode == 1 {
            moreState840.aspect = .fill
        }
        sub = backend.changes.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    // MARK: 播放数据（真实）
    var controller: PlayerController? { backend.controller }
    var isPlaying: Bool { backend.isPlaying }
    var isLoading: Bool { backend.isBuffering }
    var currentTime: Double { backend.currentSeconds }
    var duration: Double { backend.durationSeconds }
    var playbackRate: Float { backend.rate }
    var ended: Bool { backend.ended }
    var hasError: Bool { backend.errorText != nil }
    var episodes: [CPEpisode] { backend.episodes }
    var currentEpisode: CPEpisode? { episodes.first(where: \.isCurrent) }
    var selectedEpisodeID: String { currentEpisode?.id ?? "" }
    var currentTimeText: String { Self.timeString(currentTime) }
    var durationText: String { Self.timeString(duration) }
    var subtitleTrackOptions: [CPMediaTrackOption] { backend.subtitleTracks }
    var audioTrackOptions: [CPMediaTrackOption] { backend.audioTracks }
    var selectedSubtitleTrackID: Int? { backend.currentSubtitleID }
    var selectedAudioTrackID: Int? { backend.currentAudioID }

    /// Phase3 的 statusMessage = Hark 内核的 toast（错误优先）
    var statusMessage: String? {
        get { backend.errorText ?? backend.toast }
        set { backend.toast = newValue }
    }

    var resolutionLabel: String {
        guard let q = backend.videoQuality, !q.res.isEmpty else { return "" }
        return q.res == "4K" ? "4K" : q.res.replacingOccurrences(of: "p", with: "P")
    }
    /// 顶栏 HDR 位：真实动态范围（SDR 时不显示）
    var rangeLabel: String? {
        guard let r = backend.videoQuality?.range, !r.isEmpty, r != "SDR" else { return nil }
        return r == "杜比视界" ? "DOLBY VISION" : r
    }
    /// 顶栏 Dolby 位：真实杜比 / DTS 音频标识
    var audioBadgeLabel: String? {
        backend.mediaBadges.first { $0 != "杜比视界" && $0 != "HDR" && $0 != "HDR10" && $0 != "HLG" }
    }
    /// 1017 M8 画面非默认：比例≠原始（填充/16:9/4:3）或填充≠适应（铺满/拉伸），
    /// 顶栏画面设置钮据此白底 active（原无状态指示）
    var pictureNonDefault1017: Bool {
        moreState840.aspect != .original || fillMode != 0
    }
    /// 1017 M8 定时钮旁白：档位 + 剩余（分钟档按截止 uptime 现算，
    /// 播放中 backend 变化持续刷新本标签；暂停时下次交互刷新）
    var sleepTimerLabel1017: String {
        switch moreState840.sleepTimer {
        case .off:
            return "定时关闭"
        case .endOfEpisode:
            return "定时关闭，播完本集暂停"
        case .minutes(let mins):
            guard let deadline = sleepDeadline1017 else { return "定时关闭，\(mins) 分钟" }
            let now = DispatchTime.now().uptimeNanoseconds
            let remainSec = deadline > now ? Int((deadline - now + 999_999_999) / 1_000_000_000) : 0
            if remainSec >= 60 {
                return "定时关闭，\(mins) 分钟，还剩约 \((remainSec + 59) / 60) 分钟"
            }
            return "定时关闭，\(mins) 分钟，还剩 \(remainSec) 秒"
        }
    }

    // MARK: 弹幕（Hark Danmaku.swift：dandanplay 兼容服务器）
    var danmakuEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "dm.on") as? Bool ?? true }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "dm.on") }
    }
    var danmakuOpacity: Double {
        get { UserDefaults.standard.object(forKey: "dm.opacity") as? Double ?? 1 }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "dm.opacity") }
    }
    /// Phase3 字号（pt）↔ Hark dm.size 倍数（基准 22 pt）
    var danmakuFontSize: Double {
        get { (UserDefaults.standard.object(forKey: "dm.size") as? Double ?? 1) * 22 }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue / 22, forKey: "dm.size") }
    }
    var danmakuSpeed: Double {
        get { UserDefaults.standard.object(forKey: "dm.speed") as? Double ?? 1 }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "dm.speed") }
    }
    /// 901 时间偏移（秒，±30）：正=弹幕提前出现，渲染层 DanmakuLook.offset901 真读
    var danmakuOffset901: Double {
        get { UserDefaults.standard.object(forKey: "dm.offset901") as? Double ?? 0 }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "dm.offset901") }
    }
    /// 弹幕渲染层只在评论变化时读一次外观设置；外观一变就重建它
    var danmakuLookKey: String {
        // 851 带模式与屏蔽词：切风格/改屏蔽词重建渲染层立即生效
        String(format: "%.2f-%.0f-%.1f-%.1f", danmakuOpacity, danmakuFontSize, danmakuSpeed, danmakuOffset901)
            + "-" + danmakuMode + "-" + DanmakuPrefs.blockedWords851.joined(separator: ",")
    }
    /// 顺序播放 = Hark「自动播放下一集」
    var isSequentialPlayback: Bool {
        get { PlayerPrefs.autoNext }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "play.autoNext") }
    }

    // MARK: 控制
    func togglePlayback() {
        backend.togglePlayback()
        if backend.isPlaying {
            scheduleAutoHide()
        } else {
            controlsVisible = true
            hideTask?.cancel()
        }
    }

    func seek(to value: Double) {
        backend.seek(toSeconds: value)
        scheduleAutoHide()
    }

    func skip(_ seconds: Double) {
        backend.skip(seconds: seconds)
        scheduleAutoHide()
    }

    func setRate(_ rate: Float) {
        backend.setRate(min(max(rate, 0.5), 2.0))
    }

    func loadEpisode(_ episode: CPEpisode) {
        activePanel = nil
        atvMenu917 = nil
        showEpisodes917 = false
        guard !episode.isCurrent else { return }
        backend.playEpisode(episode.id)
    }

    func selectSubtitleTrack(_ id: Int?) {
        backend.selectSubtitle(id)
    }

    func selectAudioTrack(_ id: Int) {
        backend.selectAudio(id)
    }

    func setFill(_ mode: Int) {
        fillMode = mode
        // 851 填充回写设置 av.fill（设置›音画›默认画面同一键），下次进播放页沿用
        UserDefaults.standard.set(mode, forKey: "av.fill")
        // 840 捏合/画面设置改填充时同步画面比例选中态（拉伸不对应比例档，保留强制比例）
        if mode == 0 { moreState840.aspect = .original }
        else if mode == 1 { moreState840.aspect = .fill }
        if mode == 0 || mode == 1 {
            UserDefaults.standard.set(moreState840.aspect.rawValue, forKey: "av.aspect851")
        }
        backend.applyFill(mode, screen: screenSize)
    }

    /// 840 画面呈现统一入口：原始=适应 / 填充=填充 / 16:9·4:3=强制比例容器+拉伸
    /// （容器尺寸由播放页按 forcedRatio840 算，内核只负责拉伸铺满容器）
    func applyDisplay840(screen: CGSize) {
        if moreState840.aspect.forcedRatio840 != nil {
            backend.applyFill(2, screen: screen)
        } else {
            backend.applyFill(fillMode, screen: screen)   // 原始/填充/拉伸走现有 fillMode
        }
    }

    // MARK: 840 跳过/比例/定时真接（1016 更多面板整删，入口迁右上）

    /// 打开跳过菜单时把真实状态读进状态（手动标记优先，在线识别次之；不造假值）
    func refreshMoreState840() {
        var s = moreState840
        s.autoSkip = PlayerPrefs.skipIntro || PlayerPrefs.skipCredits || PlayerPrefs.skipPreview
        // 851 画面比例以持久化 aspect 为准：强制比例/填充不被 fillMode 覆盖，
        // 只有原始/适应时才按 fillMode 同步（选中态与实际画面一致）
        if s.aspect.forcedRatio840 == nil && s.aspect != .fill {
            if fillMode == 0 { s.aspect = .original }
            else if fillMode == 1 { s.aspect = .fill }
        }
        // fillMode == 2 是强制比例的拉伸，保留 s.aspect 的 16:9 / 4:3
        if let c = controller {
            let m = ManualSegments.get(c.segKey)
            s.introEnd = m.introEnd.map { Double($0) / 1000 }
                ?? c.segments.intro?.end.map { Double($0) / 1000 }
            if let fromEnd = m.creditsStart, c.lengthMs > fromEnd {
                s.outroStart = Double(c.lengthMs - fromEnd) / 1000
            } else {
                s.outroStart = c.segments.credits.map { Double($0.start) / 1000 }
            }
        } else {
            s.introEnd = nil
            s.outroStart = nil
        }
        if s != moreState840 { refreshingMore840 = true; moreState840 = s }
    }

    /// 状态变化落到真实功能（播放页 onChange 调用；只处理变化的字段）
    func applyMoreState840(old: VideoMoreState, new: VideoMoreState) {
        if refreshingMore840 { refreshingMore840 = false; return }
        if old.autoSkip != new.autoSkip {
            // C路840：菜单单开关是三开关的 OR，关时先把三开关原样备份、开时按备份恢复，
            // 不再三键同写一个值丢掉设置里的单项选择（无备份才三开）。
            let d = UserDefaults.standard
            let keys840 = ["play.skipIntro", "play.skipCredits", "play.skipPreview"]
            if new.autoSkip {
                let saved840 = d.array(forKey: "play.skipTrioBackup840") as? [Bool]
                for (i, k) in keys840.enumerated() { d.set(saved840?[safe: i] ?? true, forKey: k) }
            } else {
                d.set([PlayerPrefs.skipIntro, PlayerPrefs.skipCredits, PlayerPrefs.skipPreview],
                      forKey: "play.skipTrioBackup840")
                for k in keys840 { d.set(false, forKey: k) }
            }
            statusMessage = new.autoSkip ? "自动跳过片头片尾已开启" : "自动跳过片头片尾已关闭"
        }
        if old.introEnd != new.introEnd || old.outroStart != new.outroStart {
            applyMarks840(old: old, new: new)
        }
        if old.aspect != new.aspect {
            switch new.aspect {
            case .original: fillMode = 0
            case .fill: fillMode = 1
            case .r169, .r43: fillMode = 2
            }
            // 851 比例回写：aspect 持久化 av.aspect851；原始/填充同步 av.fill 设置键
            // （16:9/4:3 强制比例不写 av.fill=2，避免下次进播放页变成拉伸默认）
            UserDefaults.standard.set(new.aspect.rawValue, forKey: "av.aspect851")
            if new.aspect == .original || new.aspect == .fill {
                UserDefaults.standard.set(fillMode, forKey: "av.fill")
            }
            applyDisplay840(screen: screenSize)
            statusMessage = "画面比例：\(new.aspect.rawValue)"
        }
        if old.sleepTimer != new.sleepTimer {
            armSleepTimer840(new.sleepTimer, announceOff840: old.sleepTimer != .off && !suppressSleepAnnounce840)
            suppressSleepAnnounce840 = false
        }
    }

    private func applyMarks840(old: VideoMoreState, new: VideoMoreState) {
        guard let c = controller else {
            statusMessage = "当前内核不支持片头片尾标记"
            refreshMoreState840()
            return
        }
        if old.introEnd != new.introEnd {
            // C路840 标记校验：须为正、片长已知时在片内、且早于片尾标记；不合法不落盘并回滚菜单
            if let v = new.introEnd {
                let dur840 = Double(c.lengthMs) / 1000
                guard v > 0.5, dur840 <= 0 || v < dur840 - 1,
                      new.outroStart.map({ v < $0 }) ?? true else {
                    statusMessage = "片头标记不合法（须在片头且早于片尾），未保存"
                    refreshMoreState840(); return
                }
            }
            ManualSegments.setIntroEnd(c.segKey, new.introEnd.map { Int32(min($0, 86_400) * 1000) })
            statusMessage = new.introEnd == nil ? "已清除片头标记（恢复自动识别）" : "已把当前位置设为片头结束"
        }
        if old.outroStart != new.outroStart {
            if let v = new.outroStart {
                guard c.lengthMs > 0 else {
                    statusMessage = "还没读到片长，稍后再标片尾"
                    refreshMoreState840()
                    return
                }
                // C路840：片尾须晚于片头标记、距片尾至少留 1 秒、且不在开头
                let dur840 = Double(c.lengthMs) / 1000
                guard v > 1, v < dur840 - 1,
                      new.introEnd.map({ v > $0 }) ?? true else {
                    statusMessage = "片尾标记不合法（须晚于片头且在片尾前），未保存"
                    refreshMoreState840(); return
                }
                ManualSegments.setCreditsFromEnd(c.segKey, max(0, c.lengthMs - Int32(min(v, 86_400) * 1000)))
                statusMessage = "已把当前位置设为片尾开始"
            } else {
                ManualSegments.setCreditsFromEnd(c.segKey, nil)
                statusMessage = "已清除片尾标记（恢复自动识别）"
            }
        }
        c.reloadSegments()
    }

    /// 840 定时关闭：分钟档到点暂停；播完本集档在片尾停住不自动下一集
    private func armSleepTimer840(_ timer: VideoSleepTimer840, announceOff840: Bool = true) {
        sleepTask840?.cancel()
        sleepTask840 = nil
        sleepDeadline1017 = nil   // 1017 关/播完本集档无分钟剩余，分钟档下方重设
        backend.sleepStopAtEnd840 = timer == .endOfEpisode
        switch timer {
        case .off:
            if announceOff840 { statusMessage = "定时关闭已取消" }
        case .endOfEpisode:
            statusMessage = "定时关闭：播完本集暂停"
        case .minutes(let m):
            statusMessage = "定时关闭：\(m) 分钟后暂停"
            // C路840 单调时钟：以 mach uptime 为截止（改系统时间/时区不影响，
            // 设备休眠不计入），分段醒来按剩余时长重算，不靠墙钟一次性睡满。
            let deadline840 = DispatchTime.now().uptimeNanoseconds + UInt64(m) * 60_000_000_000
            sleepDeadline1017 = deadline840   // 1017 M8 旁白剩余同源截止
            sleepTask840 = Task { [weak self] in
                while !Task.isCancelled {
                    let now840 = DispatchTime.now().uptimeNanoseconds
                    if now840 >= deadline840 { break }
                    let remain840 = min(deadline840 - now840, 30_000_000_000)
                    try? await Task.sleep(nanoseconds: remain840)
                }
                guard let self, !Task.isCancelled else { return }
                self.backend.pausePlayback840()
                self.suppressSleepAnnounce840 = true
                self.moreState840.sleepTimer = .off
                self.statusMessage = "定时关闭：已暂停"
                self.controlsVisible = true
            }
        }
    }

    /// 840 播完本集到点复位（不报「已取消」）
    func finishSleepAtEnd840() {
        sleepDeadline1017 = nil
        suppressSleepAnnounce840 = true
        moreState840.sleepTimer = .off
        controlsVisible = true
    }

    /// 840 离页取消定时（播完本集标记随内核一起走，不跨集）
    func cancelSleep840() {
        sleepTask840?.cancel()
        sleepTask840 = nil
        sleepDeadline1017 = nil
        backend.sleepStopAtEnd840 = false
    }

    /// 840 截图真接（VLC/MPV/AV 原生都走内核取帧存相册）
    func saveScreenshot840() {
        statusMessage = "正在截图…"   // 933 后台保存有忙碌提示，结果回来再报成败
        backend.saveSnapshot840 { [weak self] ok in
            self?.statusMessage = ok ? "截图已保存到相册" : "截图失败"
        }
    }

    /// 851 画中画不可用原因（nil=可用）：顶栏据此变暗给原因，不再常驻假钮、
    /// 设置关画中画后点按也不再静默（setupPiP 没 attach 时 pipBox.toggle 是空转）
    var pipUnavailableReason851: String? {
        guard let c = controller else { return "当前播放内核未接入画中画" }
        if c.engine is AVEngine { return "画中画只支持 VLC / MPV 内核，原生内核暂不支持" }
        if !(UserDefaults.standard.object(forKey: "av.pip") as? Bool ?? true) {
            return "画中画已在「设置 › 音画」中关闭"
        }
        if !SamplePiP.supported { return "这台设备不支持画中画" }
        return nil
    }
    var pipAvailable851: Bool { pipUnavailableReason851 == nil }

    /// 851 AirPlay 视频投放只在原生内核（AVPlayer）成立；MPV/VLC 的 RoutePicker
    /// 只能投音频，顶栏据此隐藏视频 AirPlay 钮，不裸放装样子
    var airPlayVideoAvailable851: Bool {
        guard let c = controller else { return true }   // 无 controller 时按可投（1017 CPNativeBackend 已删，实际恒有 controller）
        return c.engine is AVEngine
    }

    /// 840 画中画（785 口径：只 VLC/MPV，原生内核明说不做假钮）
    func togglePiP840() {
        if let why = pipUnavailableReason851 {
            statusMessage = why
            return
        }
        if controller?.pipBox.toggle() != true {
            statusMessage = "画中画未就绪（可能已在「设置 › 音画」中关闭），重新进入播放页后再试"
        }
    }

    func rotate() {
        landscape.toggle()
        applyOrientation()
        scheduleAutoHide()
    }

    /// 785 跟随设备旋转（ctl.followRotation，默认关保以前的锁定行为，设置里打开才跟随）：开 = 横竖都跟随设备（进播放页/点旋转/竖版视频时才强制方向，
    /// 之后转手机就跟着转）；关 = 锁在当前横/竖轴（左右横屏之间仍可翻），竖屏只能用旋转或竖版视频进入。
    /// force=false（切回 App）时跟随开着不强制，免得把用户已转好的方向拽回去；关着照旧强制回锁定方向。
    func applyOrientation(force: Bool = true) {
        // 974 影视进全屏强制横屏锁定（同直播/MV）：landscape 态 mask 恒
        // .landscape，不再因跟随旋转设置放行竖屏；手动转屏钮/竖版视频
        // 跟随把 landscape 置 false 后才走竖屏分支（用户主动/设置）。
        if landscape {
            if force { OrientationLock.enterFullscreen974() }
            else { OrientationLock.set(.landscape) }   // 切回 App 只锁轴不拽方向
            return
        }
        let follow = UserDefaults.standard.object(forKey: "ctl.followRotation") as? Bool ?? false   // 785 默认关保现状
        let mask: UIInterfaceOrientationMask = follow ? .allButUpsideDown : .portrait
        let forced: UIInterfaceOrientationMask? = (follow && !force) ? nil : .portrait
        OrientationLock.set(mask, force: forced)
    }

    func togglePanel(_ panel: CPPlayerPanel) {
        activePanel = activePanel == panel ? nil : panel
        controlsVisible = true
        hideTask?.cancel()
    }

    func showControls() {
        controlsVisible = true
        scheduleAutoHide()
    }

    /// 904 进度条拖动中：取消自动隐藏，控制层不被收走、松手 seek 不丢
    private(set) var scrubbing904 = false
    func setScrubbing904(_ v: Bool) {
        scrubbing904 = v
        if v { hideTask?.cancel(); controlsVisible = true } else { scheduleAutoHide() }
    }

    func scheduleAutoHide() {
        hideTask?.cancel()
        // 1017 M5 VoiceOver 开启不自动隐藏：旁白用户靠焦点找钮，控件被收走
        // 焦点丢失/解锁钮消失（锁定态解锁钮另在播放页常驻保留，见 CPPlayerScreen）
        guard !UIAccessibility.isVoiceOverRunning else { return }
        guard isPlaying || locked, activePanel == nil, atvMenu917 == nil, !showEpisodes917, !scrubbing904 else { return }
        let after = UserDefaults.standard.object(forKey: "ctl.hide") as? Double ?? 4
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, after)))
            // 1017 M5 排程后才开 VoiceOver 同样不藏（触发时复查）
            guard let self, !Task.isCancelled, !UIAccessibility.isVoiceOverRunning, self.isPlaying || self.locked, self.activePanel == nil, self.atvMenu917 == nil, !self.showEpisodes917, !self.scrubbing904 else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                self.controlsVisible = false
            }
        }
    }

    func closePanel() {
        activePanel = nil
        scheduleAutoHide()
    }

    /// 「适应屏幕」时画面上下（或左右）的黑边，弹幕放在画面上而不是黑边上
    var videoInset: CGSize {
        let d = backend.videoDims
        let W = screenSize.width, H = screenSize.height
        guard fillMode == 0, d.width > 0, d.height > 0, W > 0, H > 0 else { return .zero }
        let va = d.width / d.height, sa = W / H
        if va > sa { return CGSize(width: 0, height: max(0, (H - W / va) / 2)) }
        return CGSize(width: max(0, (W - H * va) / 2), height: 0)
    }


    // MARK: 917 ATV 桥接（选集数据 899 / 进度现读 904 / AI 四模式 905）

    var seasons917: [ATVSeason917] {
        var order: [Int] = []
        var map: [Int: [CPEpisode]] = [:]
        for e in episodes {
            if map[e.seasonNumber899] == nil { order.append(e.seasonNumber899) }
            map[e.seasonNumber899, default: []].append(e)
        }
        return order.sorted().map { ATVSeason917(number: $0, episodes: map[$0] ?? []) }
    }

    var nextEpisode917: CPEpisode? {
        guard let cur = currentEpisode,
              let i = episodes.firstIndex(where: { $0.id == cur.id }),
              episodes.indices.contains(i + 1) else { return nil }
        return episodes[i + 1]
    }

    func episodeProgress917(_ e: CPEpisode) -> Double {
        if e.isCurrent, duration > 0 { return min(1, max(0, currentTime / duration)) }
        if let k = e.resumeKey904 {
            let ms = Resume.get(k), total = Resume.total(k)
            if total > 0 { return min(1, max(0, Double(ms) / Double(total))) }
        }
        return e.watchedProgress
    }

    func episodeDuration917(_ e: CPEpisode) -> Double? {
        if e.isCurrent, duration > 0 { return duration }
        if let k = e.resumeKey904 {
            let total = Resume.total(k)
            if total > 0 { return Double(total) / 1000 }
        }
        return e.duration899
    }

    /// 917 片尾下一集卡触发：片尾段开始（真实 segments），无片尾信息时剩 20 秒
    var showNextCard917: Bool {
        // 顺序播放（自动下一集）关着不弹片尾卡、不倒计时自动切集
        guard isSequentialPlayback, backend.hasNext, nextEpisode917 != nil, duration > 0, isPlaying,
              activePanel == nil, atvMenu917 == nil, !showEpisodes917, !locked,
              moreState840.sleepTimer != .endOfEpisode else { return false }
        if let credits = controller?.segments.credits {
            return currentTime >= Double(credits.start) / 1000 && currentTime < duration - 1
        }
        let remain = duration - currentTime
        return remain <= 20 && remain > 1
    }

    /// 905 AI 四模式选中态由真实 running/开关推导，开启失败回落「关闭」不假打勾
    var aiMode917: String {
        guard let c = controller, c.captioner.running else { return "关闭" }
        if !AppSettings.shared.aiTranslate { return "实时识别" }
        return AppSettings.shared.aiShowOriginal ? "中英双语" : "翻译成中文"
    }

    func stopAICaptions917() {
        guard let c = controller, c.captioner.running || c.captioner.starting888 else { return }
        c.captioner.stop()
    }

    func setAIMode917(_ mode: String) {
        guard let c = controller else { return }
        // 933 开启中再点模式原会走 toggle 把开启取消：开启完成前只明说，点「关闭」才取消
        if c.captioner.starting888, mode != "关闭" {
            statusMessage = "AI 字幕正在开启…"
            return
        }
        let settings = AppSettings.shared
        switch mode {
        case "关闭":
            stopAICaptions917()
        case "实时识别":
            settings.aiTranslate = false
            selectSubtitleTrack(nil)
            if !c.captioner.running { Task { await c.toggleAICaptions() } }
        case "翻译成中文":
            settings.aiTranslate = true
            settings.aiShowOriginal = false
            settings.translateTarget = "zh-Hans"
            selectSubtitleTrack(nil)
            if !c.captioner.running { Task { await c.toggleAICaptions() } }
        case "中英双语":
            settings.aiTranslate = true
            settings.aiShowOriginal = true
            selectSubtitleTrack(nil)
            if !c.captioner.running { Task { await c.toggleAICaptions() } }
        default:
            break
        }
    }

    static func timeString(_ value: Double) -> String {
        let total = max(0, Int(value.isFinite ? value : 0))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }
}
