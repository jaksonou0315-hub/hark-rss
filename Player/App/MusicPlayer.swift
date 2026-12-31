import Foundation
import AVFoundation
import AVKit
import MediaPlayer
import MediaToolbox
import Network
import UIKit
import VLCKitSPM

// MARK: - 音乐播放
// 系统播放器（AVPlayer）优先：mp3 / AAC / ALAC / FLAC / WAV / AIFF 和杜比 E-AC3（含全景声 JOC，系统会保留空间音频）。
// 系统打不开的（APE、DSD、WMA、OGG/Opus、TrueHD、DTS、网盘无扩展名的地址打不开时）自动换 VLC 解码。
// 后台播放、锁屏 / 控制中心 / 耳机线控都走 MPNowPlayingInfoCenter + MPRemoteCommandCenter。

@MainActor
final class MusicPlayer: ObservableObject {
    static let shared = MusicPlayer()

    enum Mode: Int, CaseIterable {
        case order, repeatAll, repeatOne, shuffle
        var icon: String {
            switch self {
            case .order: return "arrow.right"
            case .repeatAll: return "repeat"
            case .repeatOne: return "repeat.1"
            case .shuffle: return "shuffle"
            }
        }
        var title: String {
            switch self {
            case .order: return "顺序播放"
            case .repeatAll: return "列表循环"
            case .repeatOne: return "单曲循环"
            case .shuffle: return "随机播放"
            }
        }
    }

    @Published private(set) var queue: [MusicTrack] = [] { didSet { MusicPresence.shared.sync(current != nil) } }
    @Published private(set) var index = 0 { didSet { MusicPresence.shared.sync(current != nil) } }
    /// 实际音质，例如「FLAC · 24-bit · 96 kHz」；只来自真实编码（文件头 / 引擎），读不到就空，
    /// 界面据 qualityPending 显示「读取中 / 格式未知」占位，绝不拿扩展名充当格式
    @Published private(set) var quality = ""
    /// 音质还在读（true 显示「读取中」；读完仍为空 = 格式未知）
    @Published private(set) var qualityPending = true
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    /// 933 电台断流重连中（第几次，0 = 没在重连）：重连期间不许亮 LIVE，
    /// 界面据此显「重连中」；真连上（引擎 ready/起播）才清零
    @Published private(set) var radioReconnect933 = 0
    /// 973 中途缓冲（起播后引擎等数据）：界面据此显「缓冲中」，看门狗缓冲时不误杀
    @Published private(set) var buffering973 = false
    /// 973 PiP 里被系统/用户暂停：playing 已同步为 false，界面/看门狗据此区分「PiP 暂停」
    @Published private(set) var pipPaused973 = false
    /// 973 MV 兜底/无画面等明说（换引擎、后台只出声、无可显示画面），界面可显，toast 同步一份
    @Published private(set) var mvNote973: String?
    /// 973 上下首边界反馈（最后一首/单曲重播等），界面可显，toast 同步一份
    @Published private(set) var boundary973: String?
    /// 748 流动背景律动：系统解码（AVQueuePlayer）经 MTAudioProcessingTap 喂真实 PCM；
    /// MPV/VLC 兜底没有 PCM 出口，analyzer 不 live、背景只流动不律动，不造假数据。
    let fluidAnalyzer748 = FluidAudioAnalyzer()
    /// 748 播放页是否可见（采样开关 = 可见 && App 前台，省电）
    private var fluidPageVisible748 = false
    func setFluidPageVisible748(_ visible: Bool) {
        fluidPageVisible748 = visible
        SpectrumStore.isSamplingEnabled = visible && UIApplication.shared.applicationState == .active
    }
    /// 1.23.28 锁定：播放进度每 0.1–0.5 秒变一次，不能放在 MusicPlayer 的 @Published 里——
    /// 否则所有观察 MusicPlayer 的页面每秒重绘好几次，长按菜单会自己上下乱跳。
    /// 进度放在 MusicClock，只有显示时间的小视图（MusicClockView）观察它。
    var elapsed: Double {
        get { MusicClock.shared.elapsed }
        set { if MusicClock.shared.elapsed != newValue { MusicClock.shared.elapsed = newValue } }
    }
    @Published private(set) var duration: Double = 0
    @Published private(set) var engine = ""          // 系统解码 / MPV 解码 / VLC 解码；换曲先清空，不陈旧
    @Published var error: String? {
        didSet {
            // 939 列表入口播放失败也明说（原只有播放页显错误，列表像假钮）
            if let e = error, e != oldValue, let c = current, PodcastStore.isPodcast(c) {
                PodToast.shared.show(e)
            }
        }
    }
    @Published var mode: Mode = Mode(rawValue: UserDefaults.standard.integer(forKey: "music.mode")) ?? .order {
        didSet { if musicMode == nil { UserDefaults.standard.set(mode.rawValue, forKey: "music.mode") } }
    }

    var current: MusicTrack? { queue.indices.contains(index) ? queue[index] : nil }

    @Published private(set) var lyrics: [LyricLine] = [] {
        // 登记行时间给 MusicClock：歌词页只在换行时重算，不跟 0.25s 进度整页重绘
        didSet { MusicClock.shared.setLyricTimes(lyrics.compactMap(\.time), hasLyrics: !lyrics.isEmpty) }
    }
    /// 有声书 / 播客的语速（音乐始终 1 倍）
    @Published private(set) var bookRate: Float = {
        let v = UserDefaults.standard.float(forKey: "music.bookRate"); return v > 0 ? v : 1
    }()
    /// 睡眠定时：到点暂停；chapterEnd = 本章 / 这首放完就停
    @Published private(set) var sleepAt: Date?
    /// 939 播客独立倍速（不与有声书串）
    @Published private(set) var podRate939: Float = {
        let v = UserDefaults.standard.float(forKey: "podcast.rate939"); return v > 0 ? v : 1
    }()
    /// 939 睡眠定时归属（播客设的不停有声书，反之亦然）
    private(set) var sleepOwner939: String?
    private(set) var sleepChoice939: Int?
    /// 939 睡眠真剩余（暂停冻结）
    var sleepRemaining939: TimeInterval? {
        if let pending = sleepPending851 { return pending }
        guard let d = sleepAt else { return nil }
        if let p = pausedAt { return max(0, d.timeIntervalSince(p)) }
        return max(0, d.timeIntervalSinceNow)
    }
    @Published private(set) var sleepChapterEnd = false
    /// 1.23.555 睡眠「播完 N 集停止」还剩几集（含正在放的这集）
    @Published private(set) var sleepChaptersLeft = 1
    @Published private(set) var lyricsLoading = false
    private var lyricsFor: String?

    private var av: AVQueuePlayer?
    private var avItem: AVPlayerItem?
    /// 无缝播放：下一首提前排进 AVQueuePlayer
    private var preload: (index: Int, item: AVPlayerItem, asset: AVURLAsset, media: PlayableMedia)?
    private var preloadObs: NSKeyValueObservation?
    private var preloadTask: Task<Void, Never>?
    private var vlc: VLCMediaPlayer?
    private var vlcStarted = false
    /// 系统解不了的格式走 MPV（纯音频实例，播完不销毁，下次接着用）
    private var mpv: MPVCore?
    private var mpvActive = false
    private var mpvStarted = false
    /// 已经 append 进 MPV 播放列表的下一首
    private var mpvNext: Int?
    private var mpvHeaders: [String: String] = [:]
    /// 1.23.126 音质补读：每首歌的播放地址（读 FLAC STREAMINFO 用）
    private var qMedia: [String: PlayableMedia] = [:]
    private var qTask: Task<Void, Never>?
    private var mpvGraceUntil = Date.distantPast
    // 914 MV 视频表面：容器唯一，海报位/全屏搬家；AV 用 playerLayer，MPV 用独立视频核
    // （音乐纯音频核 vo=null 不能出画），VLC 用 drawable。AV 优先→MPV→VLC 兜底链。
    let mvContainer914: MVContainer914 = {
        let c = MVContainer914()
        c.backgroundColor = .black
        c.clipsToBounds = true
        return c
    }()
    private var mvAVLayer914: AVPlayerLayer?
    private var mvMPVView914: MPVView?
    private var mvMPV914: MPVCore?
    private var mvMPVActive914 = false
    private var mvTriedVLC914 = false
    private var mvPiP914: AVPictureInPictureController?
    /// 973 全屏表面所有权：全屏槽 claim 期间内嵌槽（海报位/歌词小窗）update 不许抢容器。
    /// 用户视频：点全屏竖屏先有画，强制横屏触发底层播放页重渲染，海报槽把容器抢回
    /// 海报位，全屏只剩黑底+竖排控件。claim 由全屏槽 update 置位、dismantle/onDismiss 清除。
    var mvFullscreenClaim973 = false
    // 973 MV 全修状态：PiP 委托/暂停同步、引擎就绪门槛、画面验证、后台 vo、兜底链防环
    private var pipDelegate973: PiPDelegate973?
    private var pipActive973 = false
    private var pipWasActive973 = false   // 切歌前 PiP 开着：新曲 AV 就绪后重启动
    private var avTimeControlObs973: NSKeyValueObservation?
    private var engineReady973 = false    // 新引擎真就绪才消费 reseek/pendingSeek，seek 不被吞
    private var triedVLC973 = false       // 兜底链防环：VLC 已试过不再回头
    private var mvPictureOK973 = false
    private var mvNoPictureNoted973 = false
    private var mvVoSuspended973 = false  // MPV MV 后台 vo=null 只出声，回前台恢复 gpu-next
    private var vlcDrawableDetached973 = false  // VLC MV 后台摘 drawable 只出声，回前台挂回
    private var bufferingSince973: Date?
    private var bufferingElapsed973: Double = -1   // 缓冲计时只在进度真推进时重置，缓冲闪烁不续命
    // 1022 引擎缓冲标志会卡住不回落（VLC state 停在 buffering、MPV paused-for-cache 滞留、
    // AV waiting 却在出声走进度），原先只认标志、看门狗又只在进度不动时触发，
    // 于是 MV 已在播「正在缓冲…」胶囊一直挂着。真播放（进度在推进）即不算缓冲。
    private var advanceSample1022: (Date, Double)?
    private var advancing1022 = false
    private var stillSince1022: Date?   // 进度非推进起始：持续>2秒才置缓冲，seek/切章/引擎闪烁不误报
    private func resetAdvance1022() { advanceSample1022 = nil; advancing1022 = false; stillSince1022 = nil }
    /// 缓冲闸：playing且非loading、进度非推进持续>2秒，引擎缓冲标志才生效
    private var bufferingGate1022: Bool {
        playing && !loading && !pipPaused973 && !advancing1022
            && (stillSince1022.map { Date().timeIntervalSince($0) > 2 } ?? false)
    }
    private func advanceTick1022() {
        guard playing, !loading, !pipPaused973 else { resetAdvance1022(); return }
        let now = Date()
        guard let sample = advanceSample1022, elapsed >= sample.1 - 1 else {
            advanceSample1022 = (now, elapsed); advancing1022 = false; stillSince1022 = nil; return   // 首采样/回拖/切歌重建基线
        }
        let interval = now.timeIntervalSince(sample.0)
        if interval >= 0.9 {
            // 蠕动不算推进：须达期望推进（间隔×倍速）的55%且>0.45秒，
            // 原>0.35的慢速爬行会误清缓冲、胶囊闪没
            let expected = interval * Double(max(effRate, 0.5))
            advancing1022 = elapsed - sample.1 > max(0.45, expected * 0.55)
            if advancing1022 { stillSince1022 = nil }
            else if stillSince1022 == nil { stillSince1022 = sample.0 }
            advanceSample1022 = (now, elapsed)
        }
    }
    private var mvNoPictureSince973: Date?         // 无画面判定按时长不按 tick 数（淡入淡出时 tick 间隔不同）
    private var shuffleNext973: Int?      // shuffle 预排与真正切歌用同一个下一首

    /// 973 明说一句（状态 + toast），不静默换引擎/黑屏。状态 4 秒后自清，
    /// MV 槽/全屏胶囊据此显示（全屏时 toast 在 cover 底下看不见，靠胶囊）
    private func note973(_ msg: String) {
        mvNote973 = msg
        MusicToast851.shared.show(msg)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if self?.mvNote973 == msg { self?.mvNote973 = nil }
        }
    }
    /// 973 边界反馈同口径：状态 + toast，4 秒自清（全屏遥控切歌也看得见）
    private func boundaryNote973(_ msg: String) {
        boundary973 = msg
        MusicToast851.shared.show(msg)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if self?.boundary973 == msg { self?.boundary973 = nil }
        }
    }
    /// 当前实际在用的 MPV 核（MV 视频核或音乐纯音频核）
    private var mpvCore914: MPVCore? { mvMPVActive914 ? mvMPV914 : mpv }
    var currentIsMV914: Bool { current?.isMV914 == true }

    /// 973 MV 进后台：MPV 切 vo=null 只出声（gpu-next 后台会卡死），VLC 摘 drawable 只出声
    private func mvEnterBackground973() {
        guard currentIsMV914 else { return }
        if mvMPVActive914, mpvActive, let c = mvMPV914, !mvVoSuspended973 {
            mvVoSuspended973 = true
            c.set("vo", "null")
        }
        if let v = vlc, v.drawable != nil {
            vlcDrawableDetached973 = true
            v.drawable = nil
        }
    }

    /// 973 MV 回前台：恢复 MPV gpu-next 画面 / VLC drawable，音频全程不断
    private func mvEnterForeground973() {
        if mvVoSuspended973 {
            mvVoSuspended973 = false
            if currentIsMV914, mvMPVActive914, let c = mvMPV914, let v = mvMPVView914 {
                c.set("vo", "null")
                c.setWid879(v.metalLayer)
                c.set("vo", "gpu-next")
                c.refitVideo()
            }
        }
        if vlcDrawableDetached973 {
            vlcDrawableDetached973 = false
            if currentIsMV914, let v = vlc { v.drawable = mvContainer914 }
        }
    }

    /// 914 把当前引擎的画面挂到 MV 容器（非 MV 时摘干净，不留上一支画面）
    private func updateMVSurface914() {
        mvContainer914.onLayout914 = { [weak self] in
            guard let self else { return }
            self.mvAVLayer914?.frame = self.mvContainer914.bounds
            self.mvMPVView914?.frame = self.mvContainer914.bounds
        }
        guard currentIsMV914 else {
            mvAVLayer914?.player = nil
            mvAVLayer914?.removeFromSuperlayer()
            mvMPVView914?.removeFromSuperview()   // 非 MV 不留上一支的黑底表面
            stopPiP973()   // 973 切到非 MV：PiP 正经停掉，不留孤儿控制器
            return
        }
        if let av {
            // 切 AV 先摘 MPV 黑底子视图：它在容器子视图层，留在里面会盖住
            // 下面的 AVPlayerLayer（上一支走 MPV、这一支走 AV 时整面黑）
            mvMPVView914?.removeFromSuperview()
            if mvAVLayer914 == nil {
                let l = AVPlayerLayer()
                l.videoGravity = .resizeAspect
                l.backgroundColor = UIColor.black.cgColor
                mvAVLayer914 = l
            }
            // 不只「不在容器里才加」：已在容器里但被别的表面压在下面时也要抬到最上
            if mvContainer914.layer.sublayers?.last !== mvAVLayer914 {
                mvAVLayer914?.removeFromSuperlayer()
                mvContainer914.layer.addSublayer(mvAVLayer914!)
            }
            mvAVLayer914?.player = av
            mvAVLayer914?.frame = mvContainer914.bounds
            setupMVPiP914()
        }
    }

    /// 914 AV 路径画中画：播放页开着时进后台自动 PiP（canStartAutomaticallyFromInline）。
    /// MPV/VLC 路径无系统 PiP 表面：进后台只出声、画面停，回前台画面继续（诚实口径）。
    private func setupMVPiP914() {
        guard let l = mvAVLayer914,
              AVPictureInPictureController.isPictureInPictureSupported() else { return }
        if mvPiP914 == nil {
            let c = AVPictureInPictureController(playerLayer: l)
            c?.canStartPictureInPictureAutomaticallyFromInline = true
            mvPiP914 = c
        }
        // 973 PiP 委托：willStart/didStop 同步 pipActive，暂停靠 timeControlStatus 观察同步 playing
        if pipDelegate973 == nil {
            let d = PiPDelegate973()
            d.onActive973 = { active in
                let me = MusicPlayer.shared
                me.pipActive973 = active
                if !active {
                    me.pipPaused973 = false
                    // 973 关小窗时系统暂停可能晚于 didStop 到达：这里再同步一次，
                    // playing 不假 true（回全屏恢复时状态是 playing，不误停）；
                    // 反向同理：PiP 里恢复播放后关小窗，playing 不假 false
                    if me.playing, me.av?.timeControlStatus == .paused {
                        me.playing = false
                        me.pausedAt = Date()
                        me.updateNowPlaying()
                    } else if !me.playing, me.av?.timeControlStatus == .playing {
                        me.playing = true
                        me.pausedAt = nil
                        me.startTimer()
                        me.updateNowPlaying()
                    }
                }
            }
            pipDelegate973 = d
        }
        mvPiP914?.delegate = pipDelegate973
    }

    /// 973 正经停 PiP（切非 MV / 换 MPV·VLC 无 PiP 表面 / 停引擎）：先 stop 再放控制器
    private func stopPiP973(note: String? = nil) {
        if let c = mvPiP914 {
            if c.isPictureInPictureActive {
                c.stopPictureInPicture()
                if let note { note973(note) }
            }
            mvPiP914 = nil
        }
        pipActive973 = false
        pipPaused973 = false
        pipWasActive973 = false
    }

    /// 973 后台切歌后 PiP 被系统停掉：新曲 AV 就绪且切歌前 PiP 开着，就重启动小窗
    private func maybeRestartPiP973() {
        guard pipWasActive973, currentIsMV914, av != nil else { return }
        // 回到前台就不用再开小窗（用户已在 App 里）；后台才重启动
        guard UIApplication.shared.applicationState != .active else { pipWasActive973 = false; return }
        setupMVPiP914()
        // isPictureInPicturePossible 刚切歌时可能还没就绪：不清标志，tick 里重试，
        // 不然小窗切一支就永久没了
        guard let c = mvPiP914, !c.isPictureInPictureActive, c.isPictureInPicturePossible else { return }
        pipWasActive973 = false
        c.startPictureInPicture()
    }

    /// 973 AV timeControlStatus 同步：PiP 里点暂停/系统暂停后 playing 不再假 true，
    /// 12 秒看门狗不会报假中断；PiP 里点播放同样同步回来并重启 tick。
    /// 只在 PiP 活跃时接管（前台暂停走 pause() 本身，加载等待走 buffering973）。
    private func observeTimeControl973(_ player: AVQueuePlayer) {
        avTimeControlObs973?.invalidate()
        avTimeControlObs973 = player.observe(\.timeControlStatus, options: [.new]) { p, _ in
            let st = p.timeControlStatus
            let pid973 = ObjectIdentifier(p)
            Task { @MainActor in
                let me = MusicPlayer.shared
                guard let cur = me.av, ObjectIdentifier(cur) == pid973,
                      me.pipActive973 || me.mvPiP914?.isPictureInPictureActive == true else { return }
                if st == .paused, me.playing {
                    me.playing = false
                    me.pipPaused973 = true
                    me.pausedAt = Date()
                    me.buffering973 = false
                    me.updateNowPlaying()
                } else if st == .playing, !me.playing {
                    // PiP 里点播放恢复：不管之前是 PiP 暂停还是锁屏/应用内暂停，
                    // 真在播就同步 playing+tick（原只认 pipPaused，锁屏暂停后
                    // 小窗恢复界面还假暂停、看门狗/进度全停）。waiting 不翻，
                    // 等真播起来再同步，缓冲不假装在播。
                    me.playing = true
                    me.pipPaused973 = false
                    me.pausedAt = nil
                    me.startTimer()
                    me.updateNowPlaying()
                }
            }
        }
    }
    /// MPV / VLC 起播瞬间音质常还没就绪：tick 里有限次重试，超了就诚实显示格式未知
    private var qualityTries = 0
    private var statusObs: NSKeyValueObservation?
    private var endObs: NSObjectProtocol?
    private var timer: Timer?
    private var token = UUID()
    private var commandsReady = false
    private var history: [Int] = []          // shuffle: where 上一首 goes back to
    /// CUE 分轨：这一轨在整轨文件里的起点 / 终点（普通文件为 0 / nil）
    private var failObs: [NSObjectProtocol] = []
    /// A11 电台当前歌名（ICY StreamTitle / HLS ID3）
    @Published private(set) var radioNowTitle: String?
    private let radioMeta = RadioMetaReader()
    private var cueOffset: Double = 0
    private var cueEndAt: Double?
    /// MPV / VLC 的淡入淡出用音量模拟，记上次设的值，没变就不设
    private var softVolume: Double = -1

    /// Formats the system player can't open: straight to VLC.
    private static let vlcOnly: Set<String> = ["ape", "dsf", "dff", "wma", "ogg", "oga", "opus", "wv", "tak", "mka", "dts", "thd", "mlp"]

    private init() {
        // 1.23.199 来电等中断改由 PlaybackFocus 统一处理（记下中断前是否在放，只恢复当时在放的播放者）
        // A10 进后台：先存当前进度并立即写盘（后台任务保护），不靠 1 秒防抖
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                var bg = UIBackgroundTaskIdentifier.invalid
                bg = UIApplication.shared.beginBackgroundTask(withName: "music-resume") { UIApplication.shared.endBackgroundTask(bg); bg = .invalid }
                let me = MusicPlayer.shared
                if me.pendingSeek == nil { me.saveResume() }
                MusicResume.shared.flushNow()
                MusicResume.podcasts.flushNow()
                if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
            }
        }
        // 拔耳机 / 断开蓝牙：暂停（系统音乐 App 的做法）
        // 748 进后台关 FFT 采样，回前台且播放页可见才恢复（省电，照 analyzer 注释）
        SpectrumStore.isSamplingEnabled = false
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            SpectrumStore.isSamplingEnabled = false
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                SpectrumStore.isSamplingEnabled = MusicPlayer.shared.fluidPageVisible748
            }
        }
        // 973 MV 后台：MPV gpu-next 后台 GPU 被 iOS 停会卡死（影视 879 已证），
        // 锁定口径 MPV/VLC 后台只出声——MPV 切 vo=null、VLC 摘 drawable，音频不断；
        // 回前台恢复画面表面。AV 路径系统 PiP/后台音频自理，不动。
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MusicPlayer.shared.mvEnterBackground973() }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MusicPlayer.shared.mvEnterForeground973() }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { n in
            guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated { if MusicPlayer.shared.playing { MusicPlayer.shared.pause() } }
        }
    }

    // MARK: queue

    func play(_ tracks: [MusicTrack], start: Int = 0, shuffled: Bool = false) {
        guard !tracks.isEmpty else { return }
        // 1.23.368：换书 / 换队列前先存当前这章的位置（以前直接换队列，旧书位置靠 5 秒定时保存，可能丢）
        if pendingSeek == nil { saveResume() }
        applyKind(MusicStore.shared.kind(of: tracks[max(0, min(start, tracks.count - 1))]))
        if shuffled { mode = .shuffle }
        queue = tracks
        history = []
        index = shuffled ? Int.random(in: 0..<tracks.count) : max(0, min(start, tracks.count - 1))
        load()
    }

    /// 播放前的音乐模式：放有声书 / 环境音时临时换掉，回到音乐时还原
    private var musicMode: Mode?
    /// 有声书 / 播客按顺序播，环境音单曲循环
    private func applyKind(_ k: MusicKind) {
        switch k {
        case .music:
            if let m = musicMode { musicMode = nil; mode = m }
        case .ambient:
            if musicMode == nil { musicMode = mode }
            mode = .repeatOne
        case .audiobook, .podcast:
            if musicMode == nil { musicMode = mode }
            mode = .order
        }
    }

    /// 有声书 / 播客：加载好之后跳到上次听到的位置
    private var pendingSeek: Double?
    private var pendingSeekId973: String?   // 973 pendingSeek 属于哪首，换曲不串、重试/未起播 seek 不丢
    /// 851 刚标为已听的这集：停播后不许续播保存把它写回未听完（load 重听时解除）
    private var doneGuard851: String?
    /// 851 书签跨章跳转：等章节加载就绪（时长读到）再 seek，不靠固定延时猜
    private var exactSeek851: (id: String, sec: Double, deadline: Date)?
    private var lastResumeSave = Date.distantPast
    private func saveResume() {
        guard let tr = current, tr.id != doneGuard851, !loading, elapsed > 0, MusicStore.shared.kind(of: tr).spoken else { return }
        lastResumeSave = Date()
        MusicResume.shared.save(tr, pos: elapsed, dur: duration, quiet: true)
    }
    private func resumeTick() {
        // 851 书签跳转等就绪：当前章对上且时长读到才 seek；换章放弃，超时明确提示
        if let ex = exactSeek851 {
            if current?.id != ex.id {
                exactSeek851 = nil
            } else if !loading, engineReady973, duration > 0 {
                exactSeek851 = nil
                pendingSeek = nil   // 书签位置优先于续播位置，别被随后的续播 seek 盖掉
                seek(min(ex.sec, max(0, duration - 1)))
            } else if Date() > ex.deadline {
                exactSeek851 = nil
                MusicToast851.shared.show("这一章还没加载好，没能跳到书签位置")
            }
        }
        // A3 重新取地址 / 换引擎之后跳回原来的位置（所有类型都适用）
        // 973 消费门槛加引擎真就绪：新引擎没 ready 时 seek 会被吞、从头播
        if let at = reseekAt, !loading, engineReady973, duration > 0 {
            reseekAt = nil
            if at > 1, at < duration - 2 { seek(at) }
        }
        // 973 加载中拖的进度（pendingSeek）音乐/MV 也要应用，原来只有 spoken 应用、拖了白拖
        if let ps = pendingSeek, !loading, engineReady973, duration > 0 {
            pendingSeek = nil; pendingSeekId973 = nil
            let spoken973 = current.map { MusicStore.shared.kind(of: $0).spoken } ?? false
            if ps > 0, ps < duration - (spoken973 ? 5 : 1.5) { seek(ps) }
            if spoken973 { return }
        }
        guard let tr = current, MusicStore.shared.kind(of: tr).spoken, !loading else { return }
        if playing, Date().timeIntervalSince(lastResumeSave) > 5 { saveResume() }
    }

    /// 851 标为已听（播放中）：先立已听守卫再停播，最后写已听标记。
    /// 原来只 markDone 不停播，播放中每 5 秒 saveResume 把位置写回去覆盖已听。
    func markCurrentDone851() {
        guard let t = current else { return }
        doneGuard851 = t.id
        exactSeek851 = nil
        if playing { pause() }   // pause 里的 saveResume 被守卫挡住
        MusicResume.shared.markDone([t])
    }

    /// 851 书签跨章跳转入口：调用方先 jump/play 到目标章，再调这里等就绪 seek
    func seekWhenReady851(trackId: String, sec: Double) {
        guard current?.id == trackId else {
            MusicToast851.shared.show("没能跳到书签位置")
            return
        }
        if !loading, engineReady973, duration > 0 {
            pendingSeek = nil
            seek(min(sec, max(0, duration - 1)))
        } else {
            exactSeek851 = (trackId, sec, Date().addingTimeInterval(20))
        }
    }

    /// 1.23.188：只有音乐 / 环境音记进音乐的「最近播放」和播放次数；有声书、播客、电台各自记自己的进度
    private func notePlayed(_ t: MusicTrack) {
        guard !RadioStore.isRadio(t), !PodcastStore.isPodcast(t) else { return }
        let k = MusicStore.shared.kind(of: t)
        guard k == .music || k == .ambient else { return }
        MusicUserData.shared.played(t.id)
    }

    /// 文件源里直接点音频文件：这个文件夹的音频当队列。
    func playFiles(source s: MediaSource, files: [RemoteFile], start: RemoteFile) {
        let lib = Dictionary(MusicStore.allTracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let lrcs = MusicStore.lyricFiles(files)
        let tracks = files.filter(\.isAudio).map { f -> MusicTrack in
            if let t = lib[s.id.uuidString + ":" + f.id] { return t }
            var t = MusicStore.parse(f, names: [], rootName: "")
            t.id = s.id.uuidString + ":" + f.id
            t.sourceId = s.id
            t.album = ""
            if t.artist == "未知歌手" { t.artist = s.name }
            t.lyrics = MusicStore.lyric(for: f, in: lrcs)
            return t
        }
        play(tracks, start: tracks.firstIndex { $0.file.id == start.id } ?? 0)
    }

    /// 插到当前这首后面
    func playNext(_ t: MusicTrack) {
        // 933 只选当前曲不再假钮/重复插：明说正在放这首
        if current?.id == t.id { MusicToast851.shared.show("正在播放这首"); return }
        guard !queue.isEmpty else { play([t]); MusicToast851.shared.show("已开始播放「\(t.title)」"); return }
        if let i = queue.firstIndex(where: { $0.id == t.id }), i != index {
            queue.remove(at: i)
            if i < index { index -= 1 }
        }
        queue.insert(t, at: index + 1)
        dropPreload()
        MusicToast851.shared.show("下一首播放「\(t.title)」")   // 933 队列动作有反馈
    }

    /// 1.23.547 整列插到当前这首后面（常听歌曲页菜单）：保持列表顺序，
    /// 队列里已有的同曲先移走（正在放的这首不动、不重复插），预加载作废重排；
    /// 没有正在播放（队列空）时等同播放整列第一首并建队列。
    func playNext(_ tracks: [MusicTrack]) {
        guard !tracks.isEmpty else { MusicToast851.shared.show("没有可加入队列的内容"); return }
        guard let curID = current?.id else { play(tracks); MusicToast851.shared.show("已开始播放"); return }
        var seen = Set<String>()
        let add = tracks.filter { $0.id != curID && seen.insert($0.id).inserted }
        // 933 整列只剩当前曲：原来静默返回像假钮，明说
        guard !add.isEmpty else { MusicToast851.shared.show("选的正是正在播放的这首"); return }
        let ids = Set(add.map(\.id))
        queue = queue.filter { $0.id == curID || !ids.contains($0.id) }
        index = queue.firstIndex { $0.id == curID } ?? 0
        queue.insert(contentsOf: add, at: index + 1)
        dropPreload()
        MusicToast851.shared.show(add.count == 1 ? "下一首播放「\(add[0].title)」" : "已排到下一首（\(add.count) 首）")
    }

    /// 1.23.547 整列追加到队尾（常听歌曲页菜单）：保持列表顺序，
    /// 队列里已有的同曲先移走再追加（正在放的这首不动）；队列空时等同播放整列。
    func addToQueue(_ tracks: [MusicTrack]) {
        guard !tracks.isEmpty else { MusicToast851.shared.show("没有可加入队列的内容"); return }
        guard let curID = current?.id else { play(tracks); MusicToast851.shared.show("已开始播放"); return }
        var seen = Set<String>()
        let add = tracks.filter { $0.id != curID && seen.insert($0.id).inserted }
        guard !add.isEmpty else { MusicToast851.shared.show("选的正是正在播放的这首"); return }
        let ids = Set(add.map(\.id))
        queue = queue.filter { $0.id == curID || !ids.contains($0.id) }
        index = queue.firstIndex { $0.id == curID } ?? 0
        queue.append(contentsOf: add)
        dropPreload()
        MusicToast851.shared.show(add.count == 1 ? "已加入队列「\(add[0].title)」" : "已加入队列 \(add.count) 首")
    }

    /// 曲库里的信息改了（刮削）：队列里的同一首跟着换
    func refreshInfo(_ ts: [MusicTrack]) {
        let m = Dictionary(ts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var q = queue, changed = false
        for i in q.indices { if let n = m[q[i].id], n != q[i] { q[i] = n; changed = true } }
        guard changed else { return }
        queue = q
        updateNowPlaying()
    }

    /// 源文件要删了：从队列里拿掉。正在放的那首先切到后面还在的歌，没有就停下。
    func drop(_ ids: Set<String>) {
        guard queue.contains(where: { ids.contains($0.id) }) else { return }
        let cur = current
        let curGone = cur.map { ids.contains($0.id) } ?? false
        var nextKeep: String?
        if curGone { nextKeep = queue[(index + 1)...].first { !ids.contains($0.id) }?.id ?? queue.first { !ids.contains($0.id) }?.id }
        let kept = queue.filter { !ids.contains($0.id) }
        history = []
        guard curGone else {
            queue = kept
            index = kept.firstIndex { $0.id == cur?.id } ?? 0
            dropPreload()
            return
        }
        let wasPlaying973 = playing
        stopEngines()
        playing = false
        elapsed = 0
        queue = kept
        if kept.isEmpty {
            index = 0
            duration = 0
            quality = ""; qualityPending = false; engine = ""
            stopPiP973()   // 973 队列删空：PiP 不留孤儿小窗（stopEngines 的保 PiP 只对切歌）
            updateMVSurface914()
            updateNowPlaying()
            return
        }
        index = nextKeep.flatMap { id in kept.firstIndex { $0.id == id } } ?? 0
        load()
        // 973 暂停中删掉正在放的：下一首只加载不自动播（原 load 恒 playing=true，
        // 暂停删歌自己响起来）
        if !wasPlaying973 { pause() }
    }

    /// 队列变了：已经排进去的下一首作废，重新排
    private func dropPreload() {
        shuffleNext973 = nil   // 973 队列编辑/换模式后预选下标已失效，重新预选不指错歌
        preloadTask?.cancel(); preloadTask = nil
        preloadObs?.invalidate(); preloadObs = nil
        if let pl = preload { av?.remove(pl.item); preload = nil }
        if mpvNext != nil { mpvCore914?.command(["playlist-clear"]); mpvNext = nil }
        if avItem?.status == .readyToPlay { schedulePreload() }
    }

    // 678 播客队列编辑（只动当前之后的接下来部分，当前集不动）
    func moveUpcoming678(from: IndexSet, to: Int) {
        let base: Int = index + 1
        guard base < queue.count else { return }
        var rest: [MusicTrack] = Array(queue[base...])
        rest.move(fromOffsets: from, toOffset: to)
        queue = Array(queue[...index]) + rest
        dropPreload()
    }

    func removeUpcoming678(at offsets: IndexSet) {
        let base: Int = index + 1
        guard base < queue.count else { return }
        var rest: [MusicTrack] = Array(queue[base...])
        rest.remove(atOffsets: offsets)
        queue = Array(queue[...index]) + rest
        dropPreload()
    }

    func clearUpcoming678() {
        guard index + 1 < queue.count else { return }
        queue = Array(queue[...index])
        dropPreload()
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        if pendingSeek == nil { saveResume() }
        history.append(index)
        index = i
        load()
    }

    func next(auto: Bool = false) {
        guard !queue.isEmpty else { return }
        // A11 电台断流 / 结束：退避重连同一个台，不跳台
        if auto, isLive, !sleepChapterEnd { reconnectRadio(); return }
        // 941 「本章结束」只管设定它的类别：切到别类后曲终不误停，定时作废
        if auto, sleepChapterEnd, let owner = sleepOwner939, owner != sleepCategory941(current) {
            sleepChapterEnd = false; sleepChaptersLeft = 1; sleepOwner939 = nil; sleepChoice939 = nil
        }
        // A9 睡眠「本章结束」：先停，指到下一章但不加载（继续播放时才 load，不会先响一下）
        if auto && sleepChapterEnd && sleepChaptersLeft > 1 {
            // 1.23.555 播完 2 集：这集结束只扣一集，照常进下一集
            sleepChaptersLeft -= 1
        } else if auto && sleepChapterEnd {
            sleepChapterEnd = false; sleepAt = nil; sleepChaptersLeft = 1
            sleepOwner939 = nil; sleepChoice939 = nil
            if let tr = current, MusicStore.shared.kind(of: tr).spoken { MusicResume.shared.save(tr, pos: duration, dur: duration) }
            stopEngines()
            playing = false
            if mode != .repeatOne, index + 1 < queue.count { history.append(index); index += 1; elapsed = 0; duration = queue[index].duration ?? 0 }
            updateNowPlaying()
            return
        }
        if pendingSeek == nil { saveResume() }
        if auto && mode == .repeatOne { load(); return }
        // 973 单支手动下一首（单曲循环）：重播并明说，不像假钮
        if !auto, queue.count == 1, mode == .repeatOne {
            boundaryNote973("单曲重播")
            load(); return
        }
        if mode == .shuffle, queue.count > 1 {
            history.append(index)
            // 973 与预排用同一个下一首（upcomingIndex 已预选的），不再各抽各的
            if let n = upcomingIndex() { index = n } else {
                var n = index
                while n == index { n = Int.random(in: 0..<queue.count) }
                index = n
            }
            shuffleNext973 = nil
        } else if index + 1 < queue.count {
            history.append(index)
            index += 1
        } else if mode == .repeatAll || !auto || mode == .shuffle {
            history.append(index)
            index = 0
        } else {
            // 顺序播放到最后一首：停在结尾；973 边界明说，不静默。
            // 没真切歌不记 history（原先记了，之后切随机上一首会跳回自己）
            boundaryNote973("已经是最后一首")
            pause(); seek(0)
            return
        }
        load()
    }

    func previous() {
        guard !queue.isEmpty else { return }
        // 973 只有一支：上一首 = 回到开头并明说
        if queue.count == 1, !isLive {
            boundaryNote973("只有这一首，已回到开头")
            seek(0); return
        }
        if elapsed > 3, !isLive { seek(0); return }          // A11 直播没有「回到开头」
        if pendingSeek == nil { saveResume() }
        if mode == .shuffle, let h = history.popLast() { index = h }
        else { index = index > 0 ? index - 1 : queue.count - 1 }
        load()
    }

    /// 现在实际用的速度
    private var effRate: Float {
        guard let c = current else { return 1 }
        if PodcastStore.isPodcast(c) { return podRate939 }
        return MusicStore.shared.kind(of: c).spoken ? bookRate : 1
    }
    func setPodRate939(_ r: Float) {
        podRate939 = r
        UserDefaults.standard.set(r, forKey: "podcast.rate939")
        applyRate()
        updateNowPlaying()
    }

    func setBookRate(_ r: Float) {
        if let c = current, PodcastStore.isPodcast(c) { setPodRate939(r); return }
        bookRate = r
        UserDefaults.standard.set(r, forKey: "music.bookRate")
        applyRate()
        updateNowPlaying()
    }

    private func applyRate() {
        let r = effRate
        if let av {
            av.defaultRate = r
            if playing { av.rate = r }
        }
        if mpvActive { mpvCore914?.set("speed", String(format: "%.2f", r)) }
        if let vlc { vlc.rate = r }
    }

    /// 851 暂停状态下设的睡眠时长（秒）：恢复播放时才起算，不在暂停里过期
    private var sleepPending851: TimeInterval?

    /// 941 睡眠归属真实类别：radio/music/podcast/book（环境音归 music）。
    /// 939 只分 podcast/book，电台/音乐里设的定时记成 book，
    /// 切到有声书会被误停、切回电台/音乐又永不触发。
    private func sleepCategory941(_ t: MusicTrack?) -> String? {
        guard let t else { return nil }
        if RadioStore.isRadio(t) { return "radio" }
        if PodcastStore.isPodcast(t) { return "podcast" }
        switch MusicStore.shared.kind(of: t) {
        case .audiobook: return "book"
        case .podcast: return "podcast"
        case .music, .ambient: return "music"
        }
    }

    /// minutes = nil 关闭；chapterEnd = 本章放完停
    func setSleep(minutes: Int?, chapterEnd: Bool = false, chapters: Int = 1) {
        let closing941 = minutes == nil && !chapterEnd
        sleepOwner939 = closing941 ? nil : sleepCategory941(current)
        sleepChapterEnd = chapterEnd
        sleepChaptersLeft = max(1, chapters)
        sleepChoice939 = closing941 ? nil : minutes
        if let m = minutes, m > 0 {
            sleepAt = Date().addingTimeInterval(Double(m) * 60)
            // 851 暂停时设定：记下时长，resume 时重置到期时间从恢复播放起算
            sleepPending851 = playing ? nil : Double(m) * 60
        } else {
            sleepAt = nil
            sleepPending851 = nil
        }
        if chapterEnd {
            // 已排好的下一首撤掉，放完这一首走 next(auto:) 停下
            dropPreload()
        }
    }

    private func sleepTick() {
        // 851 只在播放中触发且只触发一次（先清再停）；暂停期间到期不算数，
        // resume 时按暂停时长顺延（见 resume），不会一按播放立刻被暂停
        guard playing, let d = sleepAt, Date() >= d else { return }
        // 941 睡眠只停设定它的那类（radio/music/podcast/book 不串）；
        // 到期时正放别的类别：定时作废清掉，不停别类、也不留着
        // 等切回原类别时立刻误停
        if let owner = sleepOwner939, owner != sleepCategory941(current) {
            sleepAt = nil
            sleepPending851 = nil
            sleepOwner939 = nil
            sleepChoice939 = nil
            return
        }
        sleepAt = nil
        sleepPending851 = nil
        sleepOwner939 = nil
        sleepChoice939 = nil
        pause()
    }

    /// 有声书：每本书设置的跳过片尾
    private func outroTick() {
        // 939 跳过片尾只管有声书，播客不串
        guard let tr = current, playing, !loading, duration > 30,
              MusicStore.shared.kind(of: tr).spoken, !PodcastStore.isPodcast(tr) else { return }
        let out = BookPrefs.shared.outro(for: tr.albumKey)   // 1.23.555 没单独设用首页默认
        guard out > 0, duration > out + 10, elapsed >= duration - out else { return }
        MusicResume.shared.save(tr, pos: duration, dur: duration)
        pendingSeek = -1; pendingSeekId973 = nil   // 不再保存这首的位置
        next(auto: true)
    }

    func cycleMode() {
        let all = Mode.allCases
        mode = all[(all.firstIndex(of: mode)! + 1) % all.count]
        dropPreload()
    }

    // MARK: transport

    func toggle() { playing ? pause() : resume() }

    /// 933 播放失败后重试当前这首/这集/这个台（错误行「重试」钮）：清错误重新加载，
    /// 电台重连计数归零；播客/有声书续播位置由 load 里的 pendingSeek 接回
    func retryCurrent933() {
        guard current != nil else { return }
        error = nil
        reloadOnce941 = nil   // 941 用户手动重试 = 新意图，同集同位可再自动重连一次
        radioRetries = 0; radioReconnect933 = 0
        radioRetryTask?.cancel(); radioRetryTask = nil
        playing = true
        load(reload: true)
    }

    func pause() {
        pipPaused973 = false   // 973 应用内暂停不是 PiP 暂停
        if pendingSeek == nil { saveResume() }
        pausedAt = Date()
        av?.pause()
        if vlc?.isPlaying == true { vlc?.pause() }
        if mpvActive { mpvCore914?.setFlag("pause", true) }
        playing = false
        loading = false   // 939 加载中暂停不再永久转圈
        radioRetryTask?.cancel(); radioRetryTask = nil; radioReconnect933 = 0   // 933 暂停即停重连，不再显重连中
        buffering973 = false; bufferingSince973 = nil   // 973 暂停不是缓冲
        // A20 暂停时停掉刷新计时器（省电）；973 但 MPV/VLC 暂停态引擎错误靠 tick 才看得见，
        // 这两个引擎暂停时保留 tick，错误及时明说（AV 错误走 status 观察，不靠 tick）
        if !mpvActive, vlc == nil { timer?.invalidate(); timer = nil }
        updateNowPlaying()
    }

    func resume() {
        guard let cur851 = current else { return }
        pipPaused973 = false   // 973 应用内点播放，清 PiP 暂停标志
        // 941 电台 resume 统一仅 Wi-Fi 检查（源头拦，不再靠监督事后暂停）：
        // 不设 error，免得监督当引擎失败退避重连；说明走 hostError + toast
        if isLive, RadioSupervisor938.wifiBlocked938 {
            RadioSupervisor938.shared.noteWifiBlocked941()
            return
        }
        // 933 出错后按播放 = 重新加载（原 resume 对失败的 AV item 再 play 只会原地不动）
        if error != nil { retryCurrent933(); return }
        // 851 睡眠定时按播放时长算：暂停期间不走表。
        // 暂停时设定的从恢复播放起算；播放中设定后手动暂停的，按暂停时长顺延到期。
        if let pending = sleepPending851 {
            sleepAt = Date().addingTimeInterval(pending)
            sleepPending851 = nil
        } else if let d = sleepAt, let p = pausedAt {
            sleepAt = d.addingTimeInterval(Date().timeIntervalSince(p))
        }
        // 851 已标已听的这集再按播放 = 重听：清已听守卫、位置清零从头放，
        // 不然续播保存被守卫挡着、位置还停在标已听处
        if cur851.id == doneGuard851 {
            if MusicStore.shared.kind(of: cur851).spoken {
                doneGuard851 = nil
                MusicResume.shared.touch(cur851)
                if av != nil || vlc != nil || mpvActive { seek(0) }
            }
        }
        if av == nil && vlc == nil && !mpvActive { load(); return }
        // A11 直播暂停后继续：重新连到最新位置（不放暂停时缓冲的旧内容）
        if isLive, pausedAt != nil { pausedAt = nil; playing = true; load(reload: true); return }
        // A3 暂停很久（签名链接多半已过期）：重新取地址再接着放
        if let p = pausedAt, Date().timeIntervalSince(p) > 1200, elapsed > 1 {
            pausedAt = nil
            reloadOnce941 = nil   // 941 用户手动恢复播放 = 新意图，同位可再重连一次
            let pos = elapsed
            playing = true
            if reloadAt(pos) { return }
        }
        pausedAt = nil
        activateSession()
        av?.defaultRate = effRate
        av?.play()
        vlc?.play()
        if vlc != nil { vlc?.rate = effRate }
        if mpvActive { mpvCore914?.setFlag("pause", false) }
        startTimer()
        playing = true
        updateNowPlaying()
    }

    func setRadioTitle(_ t: String) {
        guard isLive, radioNowTitle != t else { return }
        radioNowTitle = t
        updateNowPlaying()
    }
    /// A11 当前是电台直播
    var isLive: Bool { current.map { RadioStore.isRadio($0) } ?? false }
    private var radioRetries = 0
    private var radioRetryTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private func reconnectRadio() {
        guard let tr = current else { return }
        // 941 仅 Wi-Fi 时不进退避重连（不假显重连中），回 Wi-Fi 后用户按播放/监督重试
        if RadioSupervisor938.wifiBlocked938 {
            radioRetryTask?.cancel(); radioRetryTask = nil; radioReconnect933 = 0
            loading = false; playing = false
            RadioSupervisor938.shared.noteWifiBlocked941()
            updateNowPlaying()
            return
        }
        radioRetryTask?.cancel()
        radioRetries += 1
        radioReconnect933 = radioRetries   // 933 界面显重连中，不亮 LIVE
        error = nil
        guard radioRetries <= 8 else { radioRetries = 0; radioReconnect933 = 0; loading = false; playing = false; error = "电台连不上，稍后再试（已重连 8 次）"; updateNowPlaying(); return }
        let delay = min(30.0, pow(2.0, Double(radioRetries - 1)))
        if pathMonitor == nil {                    // A11 网络恢复时立刻重连，不等退避
            let m = NWPathMonitor()
            m.pathUpdateHandler = { p in
                guard p.status == .satisfied else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    let me = MusicPlayer.shared
                    guard me.radioRetryTask != nil, me.isLive, me.playing else { return }
                    me.radioRetryTask?.cancel(); me.radioRetryTask = nil
                    me.load(reload: true)
                } }
            }
            m.start(queue: .global(qos: .utility))
            pathMonitor = m
        }
        loading = true
        let id = tr.id
        radioRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled, self.current?.id == id, self.playing else { return }
            self.radioRetryTask = nil
            self.load(reload: true)
        }
    }

    /// seek 宽限期：松手后引擎有一小段时间还报旧位置，这段时间的 tick 不许把进度拉回去（防回跳）
    private var seekTarget: Double?
    private var seekGraceUntil = Date.distantPast
    private var seekTrackId: String?

    private func clearSeekGrace() { seekTarget = nil; seekTrackId = nil; seekGraceUntil = .distantPast }

    /// 引擎 tick 报位置统一走这里：宽限期内离目标还远的旧位置直接丢弃，
    /// 报到目标附近（或宽限过期）才接受并结束宽限
    private func reportElapsed(_ v: Double) {
        if let target = seekTarget, seekTrackId == current?.id, Date() < seekGraceUntil {
            guard abs(v - target) <= 1.25 else { return }
            clearSeekGrace()
        }
        elapsed = v
    }

    func seek(_ sec: Double) {
        guard !isLive else { return }                    // A11 直播不能拖动
        // clamp：最多拖到结尾前 1.5 秒，拖到最右不触发播完切歌（时长未知时只夹下限）
        let s = duration > 0 ? min(max(0, sec), max(0, duration - 1.5)) : max(0, sec)
        let pos = s + cueOffset          // CUE 分轨：换算成整轨文件里的位置
        resetAdvance1022()   // seek后进度基线重建，缓冲闸重新计时不误报
        seekTarget = s
        seekTrackId = current?.id
        seekGraceUntil = Date().addingTimeInterval(1.5)
        if let av {
            av.seek(to: CMTime(seconds: pos, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { done in
                guard done else { return }
                Task { @MainActor in
                    // 系统 seek 完成即结束宽限（后面的 tick 报的就是新位置）；不捕获 self，照 attach 先例走 shared
                    let me = MusicPlayer.shared
                    if me.seekTarget == s { me.clearSeekGrace() }
                }
            }
        }
        if let vlc { vlc.time = VLCTime(int: Int32(pos * 1000)) }
        if mpvActive { mpvCore914?.command(["seek", String(format: "%.2f", pos), "absolute+exact"]) }
        elapsed = s
        // 939 拖动立刻落进度（拖回开头也更新）；加载中拖动覆盖续播点不被拉回
        // 973 加载中/引擎未就绪/出错态拖动是最新意图：盖掉换引擎的 reseekAt，
        // 就绪（或重试加载）后按拖的位置走（原只认 loading，暂停加载中拖动、
        // 出错后拖动再重试位置都丢）
        if loading || !engineReady973 { pendingSeek = s; pendingSeekId973 = current?.id; reseekAt = nil }
        if let tr = current, MusicStore.shared.kind(of: tr).spoken {
            MusicResume.shared.save(tr, pos: s, dur: duration, force939: true)
        }
        updateNowPlaying()
    }

    /// 939 取消订阅正在播的节目：停声、清队列里该节目、界面不幽灵
    func stopPodcast939(showId: UUID) {
        let mine = queue.filter { PodcastStore.isPodcast($0) && $0.folderId == showId }
        guard !mine.isEmpty else { return }
        if let c = current, PodcastStore.isPodcast(c), c.folderId == showId {
            saveResume()
            stopEngines()
            playing = false
            loading = false
            error = nil
            queue.removeAll { PodcastStore.isPodcast($0) && $0.folderId == showId }
            index = min(index, max(0, queue.count - 1))
            elapsed = 0
            duration = current?.duration ?? 0
            timer?.invalidate(); timer = nil
            updateNowPlaying()
        } else {
            let curId = current?.id
            queue.removeAll { PodcastStore.isPodcast($0) && $0.folderId == showId }
            if let curId, let i = queue.firstIndex(where: { $0.id == curId }) { index = i }
        }
    }

    /// The video player is taking over.
    func stopForVideo() { if playing { pause() } }
    /// 1.23.199 别的播放者（视频 / 朗读）claim 了焦点
    func yieldFocus() { if playing { pause() } }
    /// 有声书 / 播客：锁屏显示 ±15 秒
    var spokenSkip: Double? {
        guard let t = current, MusicStore.shared.kind(of: t).spoken, !RadioStore.isRadio(t) else { return nil }
        return 15
    }

    // MARK: engines

    private func activateSession() {
        let sess = AVAudioSession.sharedInstance()
        try? sess.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try? sess.setActive(true)
        setupCommands()
        PlaybackFocus.shared.claim(.music)
        PlaybackFocus.shared.configureCommands()
    }

    private func stopEngines() {
        statusObs?.invalidate(); statusObs = nil
        avTimeControlObs973?.invalidate(); avTimeControlObs973 = nil
        engineReady973 = false   // 973 旧引擎就绪态不带给新引擎，reseek 等新引擎真就绪
        buffering973 = false; bufferingSince973 = nil
        if let e = endObs { NotificationCenter.default.removeObserver(e); endObs = nil }
        failObs.forEach { NotificationCenter.default.removeObserver($0) }; failObs = []
        preloadTask?.cancel(); preloadTask = nil
        preloadObs?.invalidate(); preloadObs = nil
        preload = nil
        av?.pause(); av?.removeAllItems(); av = nil; avItem = nil
        if let v = vlc { v.drawable = nil; v.stop(); vlc = nil }
        vlcStarted = false
        if mpvActive { mpvCore914?.command(["stop"]) }
        mpvActive = false; mpvStarted = false; mpvNext = nil
        mvMPVActive914 = false
        // 973 PiP 开着切歌：下一首还是 MV 就保住控制器+图层（新 AV 就绪后重启动小窗），
        // 下一首不是 MV 才正经 stop，不再置 nil 留孤儿导致 PiP 无声断掉
        let keepPiP973 = currentIsMV914 && (pipActive973 || mvPiP914?.isPictureInPictureActive == true)
        if keepPiP973 {
            pipWasActive973 = true
            mvAVLayer914?.player = nil
        } else {
            mvAVLayer914?.player = nil
            stopPiP973()
        }
        // 停引擎就把 MV 表面全摘干净，下个引擎起播时只挂自己的：
        // MPV 黑底子视图 / AV 黑底图层残留都会盖住下一个引擎的画面
        if !keepPiP973 { mvAVLayer914?.removeFromSuperlayer() }
        mvMPVView914?.removeFromSuperview()
    }

    /// 973 兜底链统一入口：AV→MPV、MPV→VLC（带当前位置 reseek、置 loading、明说）。
    /// 已是 VLC / 无媒体地址返回 false，调用方再明说失败。防环靠 triedVLC973。
    @discardableResult
    private func engineFallback973(_ why: String) -> Bool {
        guard let tr = current, let m = qMedia[tr.id], !RadioStore.isRadio(tr) else { return false }
        let pos = elapsed
        if av != nil {
            stopEngines()
            if pos > 1 { reseekAt = pos }
            loading = playing
            note973(why + "，已换 MPV 解码")
            startMPV(m)
            return true
        }
        if mpvActive, !triedVLC973 {
            mvTriedVLC914 = true
            stopEngines()
            if pos > 1 { reseekAt = pos }
            loading = playing
            note973(why + "，已换 VLC 解码")
            startVLC(m)
            return true
        }
        return false
    }

    /// A3 网盘链接过期 / 播放中断：重新要播放地址（不走预加载缓存）后跳回的位置
    private var reseekAt: Double?
    /// 941 断流重连只重试一次（同一集同一位置）：记上次重连的集+位置，
    /// 同集 ±2 秒内再断不再重连、明说失败；播过新位置再断可再重试一次。
    /// 939 是计数 <2 且 stall 标志一动就清，同一位置能反复重连打转，
    /// 且成功播过后计数不回落、后面的断流又没得重试。
    private var reloadOnce941: (id: String, pos: Double)?
    private var pausedAt: Date?
    /// A3 播放中途出错：重新取地址，从出错处接着放（941 同集同位只一次）
    private func reloadAt(_ pos: Double) -> Bool {
        // 973 暂停中引擎出错不走重连（load 恒起播会自己响）；暂停态走兜底链换引擎保暂停
        guard playing, let tr = current, !RadioStore.isRadio(tr), MusicOffline.shared.localURL(tr) == nil else { return false }
        if let prev = reloadOnce941, prev.id == tr.id, abs(prev.pos - pos) <= 2 { return false }
        reloadOnce941 = (tr.id, pos)
        load(reload: true)
        pendingSeek = nil; pendingSeekId973 = nil
        reseekAt = pos
        return true
    }

    private func load(reload: Bool = false) {
        // 851 重新加载 = 新的播放意图：已听守卫解除（touch 会清已听位置）；
        // 书签就绪 seek 只保留给目标章本身
        if !reload { doneGuard851 = nil }
        if let ex = exactSeek851, ex.id != current?.id { exactSeek851 = nil }
        // 851 暂停时设的睡眠、没走 resume 直接换曲起播：同样从现在起算；
        // 播放中设定后长暂停再换曲：到期已过则按暂停时长顺延，不一放就停
        if let pending = sleepPending851 {
            sleepAt = Date().addingTimeInterval(pending)
            sleepPending851 = nil
        } else if let d = sleepAt, d <= Date(), let p = pausedAt {
            sleepAt = d.addingTimeInterval(Date().timeIntervalSince(p))
            pausedAt = nil
        }
        mvTriedVLC914 = false
        // 973 新曲重置：兜底防环/画面验证/缓冲/shuffle 预选/明说
        triedVLC973 = false
        mvPictureOK973 = false; mvNoPictureNoted973 = false; mvNoPictureSince973 = nil
        buffering973 = false; bufferingSince973 = nil; bufferingElapsed973 = -1
        resetAdvance1022()   // 切章/重载基线重建，上一章推进态不串
        pipPaused973 = false
        shuffleNext973 = nil
        mvNote973 = nil   // boundary973 靠 4 秒超时自清（单曲重播先报边界再 load，清了就看不见）
        if !reload { reloadOnce941 = nil; reseekAt = nil; radioRetries = 0; radioReconnect933 = 0; radioRetryTask?.cancel(); radioRetryTask = nil; radioNowTitle = nil }
        fluidAnalyzer748.reset()   // 748 切歌清律动，上一首尾音不串新歌
        stopEngines()
        let t = UUID()
        token = t
        error = nil
        clearSeekGrace()
        elapsed = 0
        quality = ""
        qualityPending = true
        engine = ""          // 新引擎起播时再写，加载期间不显示上一首的解码方式
        duration = current?.duration ?? 0
        // 973 用户拖的位置（同首）跨重试/起播保留，盖过续播点；换曲的旧位置不串
        let keepPending973 = pendingSeekId973 == current?.id ? pendingSeek : nil
        pendingSeek = nil; pendingSeekId973 = nil
        cueOffset = current?.cueStart ?? 0
        cueEndAt = current?.cueEnd
        softVolume = -1
        if let tr = current, RadioStore.isRadio(tr) { loadRadio(tr, token: t); return }
        if let tr = current, PodcastStore.isPodcast(tr) { loadPodcast(tr); return }
        guard let tr = current, let s = SourceStore.shared.source(tr.sourceId) else {
            playing = false; loading = false; error = "文件源已删除"
            stopPiP973()   // 973 源没了 PiP 不留孤儿小窗
            updateNowPlaying()
            return
        }
        if MusicStore.shared.kind(of: tr).spoken {
            pendingSeek = MusicResume.shared.position(tr.id)
            // 从头开始的章节：跳过片头
            let intro = BookPrefs.shared.intro(for: tr.albumKey)   // 1.23.555 没单独设用首页默认
            if pendingSeek == nil, intro > 0 { pendingSeek = intro }
            pendingSeekId973 = tr.id
            // 1.23.368：开始放就记最近收听，首页继续收听立刻换成这本（不等 5 秒定时保存）
            if !reload { MusicResume.shared.touch(tr) }
        }
        if let keepPending973 { pendingSeek = keepPending973; pendingSeekId973 = tr.id }
        loading = true
        playing = true
        activateSession()
        updateNowPlaying()
        startTimer()
        if !reload { notePlayed(tr) }
        if lyricsFor != tr.id { lyrics = []; lyricsFor = nil }
        let p = SourceStore.shared.provider(for: s)
        Task { @MainActor in
            do {
                let media = try await Self.media(for: tr, provider: p)
                guard t == self.token else { return }
                if Self.vlcOnly.contains(tr.file.ext) { self.startMPV(media) } else { self.startAV(media, track: tr) }
            } catch {
                guard t == self.token else { return }
                self.loading = false
                self.playing = false
                self.error = "无法播放：\(error.localizedDescription)"
            }
        }
    }

    /// 电台：直接放直播地址（系统放不了的自动换 MPV），不记播放次数、不找歌词
    private func loadRadio(_ tr: MusicTrack, token t: UUID) {
        RadioSupervisor938.shared.start938()   // 941 首次起播即启动断流监督，不只播放页
        // 941 仅 Wi-Fi 源头统一拦：起播/切台/重试/自动重连都经这里，不出声不转圈
        if RadioSupervisor938.wifiBlocked938 {
            playing = false; loading = false; error = nil
            radioRetryTask?.cancel(); radioRetryTask = nil; radioReconnect933 = 0
            RadioSupervisor938.shared.noteWifiBlocked941()
            updateNowPlaying()
            return
        }
        guard let u = URL(string: tr.file.path) else { playing = false; error = "电台地址无效"; return }
        loading = true
        playing = true
        lyrics = []; lyricsFor = tr.id
        activateSession()
        updateNowPlaying()
        startTimer()
        let media = PlayableMedia(url: u, title: tr.title, resumeKey: "")
        cueOffset = 0; cueEndAt = nil
        if Self.vlcOnly.contains(tr.file.ext) { startMPV(media) } else { startAV(media, track: tr) }
    }

    /// 1.23.36 播客单集：直接放 RSS 里的音频地址，接着上次听到的位置
    private func loadPodcast(_ tr: MusicTrack) {
        // 939 已下载走本机文件（track 已把 path 换成本机路径）；队列里旧轨也现查下载
        var path939 = tr.file.path
        if !path939.hasPrefix("/"), let epId = tr.id.split(separator: ":", maxSplits: 2).last.map(String.init),
           let local = PodcastDownloads939.shared.localURL939(showId: tr.folderId, episodeId: epId) {
            path939 = local.path
        }
        let u: URL?
        if path939.hasPrefix("/") { u = URL(fileURLWithPath: path939) } else { u = PodcastStore.url(path939) }
        guard let u else { playing = false; loading = false; error = "单集地址无效"; return }
        pendingSeek = MusicResume.shared.position(tr.id)
        MusicResume.shared.touch(tr)
        loading = true
        playing = true
        lyrics = []; lyricsFor = tr.id
        activateSession()
        updateNowPlaying()
        startTimer()
        let media = PlayableMedia(url: u, title: tr.title, resumeKey: "")
        cueOffset = 0; cueEndAt = nil
        if Self.vlcOnly.contains(tr.file.ext) { startMPV(media) } else { startAV(media, track: tr) }
    }

    /// 缓存到本机的优先，否则向网盘要播放地址。
    private static func media(for t: MusicTrack, provider p: SourceProvider) async throws -> PlayableMedia {
        if let u = MusicOffline.shared.localURL(t) { return PlayableMedia(url: u, title: t.title, resumeKey: "") }
        return try await p.playable(t.file)
    }

    private static func asset(_ m: PlayableMedia) -> AVURLAsset {
        var opts: [String: Any] = [:]
        if !m.headers.isEmpty { opts["AVURLAssetHTTPHeaderFieldsKey"] = m.headers }
        return AVURLAsset(url: m.url, options: opts)
    }

    private func startAV(_ m: PlayableMedia, track: MusicTrack) {
        engine = "系统解码"
        engineReady973 = false
        if playing { loading = true }   // 973 换引擎兜底也显加载，就绪才清
        if let tr = current { qMedia = [tr.id: m] }
        let asset = Self.asset(m)
        let item = AVPlayerItem(asset: asset)
        if let e = cueEndAt { item.forwardPlaybackEndTime = CMTime(seconds: e, preferredTimescale: 600) }
        let player = AVQueuePlayer(items: [item])
        player.automaticallyWaitsToMinimizeStalling = true
        player.defaultRate = effRate
        // CUE 分轨到终点先停住：下一轨是同一文件的接着放（不重新加载），否则正常切
        player.actionAtItemEnd = track.isCue ? .pause : .advance
        av = player
        if RadioStore.isRadio(track) {
            radioMeta.attach(item)     // A11 读 ICY / HLS 里的当前歌名
            item.preferredPeakBitRate = RadioStore.shared.prefs.peakBitRate     // 1.23.276 电台设置「音质」（HLS 才生效）
        }
        applyMix(item, asset: asset, track: track, fadeIn: true)
        updateMVSurface914()   // 914 MV：AV 画面挂海报位容器
        observeTimeControl973(player)   // 973 PiP 暂停/播放同步 playing
        attach(item, asset: asset, media: m, track: track)
        startTimer()   // 973 暂停删歌后 load 的 timer 被 pause 停掉，引擎起播补上 tick
        if track.isMV914 { watchPicture973(item, asset: asset, media: m) }   // 973 有声无画转 MPV
        if cueOffset > 0 {
            let off = cueOffset
            player.seek(to: CMTime(seconds: off, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
        }
        if playing { player.play() }
    }

    /// Observers for the item now playing (first one, or a preloaded one the queue moved on to).
    private func attach(_ item: AVPlayerItem, asset: AVURLAsset, media m: PlayableMedia, track: MusicTrack) {
        avItem = item
        updateMVSurface914()   // 914 预加载无缝切到 MV/切走 MV 时表面跟上
        qMedia[track.id] = m
        statusObs?.invalidate()
        if let e = endObs { NotificationCenter.default.removeObserver(e); endObs = nil }
        let t = token
        statusObs = Self.observeStatus(item) { st, secs in
            Task { @MainActor in
                let me = MusicPlayer.shared
                guard t == me.token, me.avItem === item else { return }
                if st == .failed {
                    // A3 已经放了一段才失败：多半是链接过期，先重新取地址；否则系统打不开 → MPV（带上当前位置）
                    let pos = me.elapsed
                    if pos > 3, me.reloadAt(pos) { return }
                    me.stopEngines()
                    if pos > 1 { me.reseekAt = pos }
                    me.note973("系统解码失败，已换 MPV 解码")   // 973 明说不静默（toast+胶囊）
                    me.startMPV(m)
                } else if st == .readyToPlay {
                    me.engineReady973 = true   // 973 就绪才消费 reseek/pendingSeek
                    me.loading = false
                    me.maybeRestartPiP973()   // 973 后台切歌 PiP 重启动
                    me.radioReconnect933 = 0; me.radioRetries = 0   // 933 真连上才清重连态
                    if secs.isFinite, secs > 0 { me.duration = (me.cueEndAt ?? secs) - me.cueOffset }
                    me.updateNowPlaying()
                    me.schedulePreload()
                    me.readQuality(asset, ext: track.file.ext)
                }
            }
        }
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in
            MainActor.assumeIsolated {
                let me = MusicPlayer.shared
                if t == me.token, me.avItem === item { me.itemEnded() }
            }
        }
        // A3 中途断流（链接过期 / 网络断开）：重新取地址接着放，不当成放完
        failObs.forEach { NotificationCenter.default.removeObserver($0) }
        failObs = [NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { _ in
            MainActor.assumeIsolated {
                let me = MusicPlayer.shared
                guard t == me.token, me.avItem === item else { return }
                if me.isLive { me.reconnectRadio(); return }   // A11
                // 973 中途断流走兜底链：先重取地址，再换 MPV，都不行才明说
                if !me.reloadAt(me.elapsed), !me.engineFallback973("播放中断") {
                    me.loading = false; me.playing = false; me.error = "播放中断：网络出错"; me.updateNowPlaying()
                }
            }
        }]
        readTags(asset, track: track, token: t)
        loadLyrics(track, asset: track.isCue ? nil : asset)   // 整轨文件的内嵌歌词不属于某一轨
    }

    /// 973 MV 有声无画兜底（借影视 watchPicture）：AV 有视频轨但画面一直不可绘
    /// （如 VP9 mp4 黑屏有声）→ 超时换 MPV 并明说。只在前台且表面在窗内判，
    /// 后台只出声/PiP 不误判；暂停/缓冲的秒数不计数。
    private func watchPicture973(_ item: AVPlayerItem, asset: AVURLAsset, media m: PlayableMedia) {
        let t = token
        Task { @MainActor [weak self] in
            var counted973 = 0
            for _ in 0..<3600 {   // 表面没进窗/后台时不计数；窗口给足 1 小时（原 2 分钟，关播放页久了回来看黑屏不再兜底）
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, t == self.token, self.avItem === item, self.currentIsMV914 else { return }
                if item.presentationSize.width > 0, self.mvAVLayer914?.isReadyForDisplay == true {
                    self.mvPictureOK973 = true
                    return
                }
                guard self.playing, !self.loading, !self.buffering973, !self.pipPaused973,
                      UIApplication.shared.applicationState == .active,
                      self.mvContainer914.window != nil, self.elapsed > 0.5 else { continue }
                counted973 += 1
                guard counted973 >= 6 else { continue }
                let hasVideo973 = ((try? await asset.loadTracks(withMediaType: .video)) ?? []).isEmpty == false
                guard t == self.token, self.avItem === item,
                      !(item.presentationSize.width > 0 && self.mvAVLayer914?.isReadyForDisplay == true) else { return }
                if hasVideo973 {
                    self.engineFallback973("系统解码没有画面")
                } else if !self.mvNoPictureNoted973 {
                    // 973 文件本身没视频轨（纯音频冒充 MV）：明说只出声，不黑屏装播放（同 VLC 末端口径）
                    self.mvNoPictureNoted973 = true
                    self.note973("这个文件没有可显示的画面，只出声")
                }
                return
            }
        }
    }

    private func itemEnded() {
        if sleepChapterEnd { next(auto: true); return }   // A9
        if continueCue() { return }
        if mode != .repeatOne, let pl = preload, let av, av.items().contains(pl.item), queue.indices.contains(pl.index) {
            // AVQueuePlayer 已经接着放下一首：只换界面和锁屏信息
            preloadObs?.invalidate(); preloadObs = nil
            preload = nil
            if MusicStore.shared.kind(of: queue[index]).spoken { MusicResume.shared.save(queue[index], pos: duration, dur: duration) }
            history.append(index)
            index = pl.index
            resetAdvance1022()   // 无缝切章同load：基线重建
            fluidAnalyzer748.reset()   // 748 无缝切到预加载下一首同样清律动
            cueOffset = 0; cueEndAt = nil
            clearSeekGrace()
            elapsed = 0
            quality = ""
            qualityPending = true
            duration = queue[index].duration ?? 0
            notePlayed(queue[index])
            lyrics = []; lyricsFor = nil
            attach(pl.item, asset: pl.asset, media: pl.media, track: queue[index])
            updateNowPlaying()
            if pl.item.status == .readyToPlay { schedulePreload() }
        } else {
            next(auto: true)
        }
    }

    /// CUE：下一轨就是同一个整轨文件紧接着的一段 → 不重新加载，延长终点接着放
    private func continueCue() -> Bool {
        guard let cur = current, cur.isCue, let end = cur.cueEnd, mode == .order || mode == .repeatAll,
              index + 1 < queue.count, let av, let item = avItem else { return false }
        let nx = queue[index + 1]
        guard nx.isCue, nx.file.id == cur.file.id, nx.sourceId == cur.sourceId, let ns = nx.cueStart, abs(ns - end) < 0.5 else { return false }
        history.append(index)
        index += 1
        resetAdvance1022()   // CUE切轨同切章：基线重建
        fluidAnalyzer748.reset()   // 748 CUE 切轨清律动
        cueOffset = ns
        cueEndAt = nx.cueEnd
        item.forwardPlaybackEndTime = nx.cueEnd.map { CMTime(seconds: $0, preferredTimescale: 600) } ?? .invalid
        if let a = item.asset as? AVURLAsset { applyMix(item, asset: a, track: nx, fadeIn: false) }
        clearSeekGrace()
        elapsed = 0
        quality = ""
        qualityPending = true
        if let a = item.asset as? AVURLAsset { readQuality(a, ext: nx.file.ext) }
        duration = nx.duration ?? max(0, item.duration.seconds.isFinite ? item.duration.seconds - ns : 0)
        notePlayed(nx)
        lyrics = []; lyricsFor = nil
        loadLyrics(nx, asset: nil)
        if playing { av.play() }
        updateNowPlaying()
        return true
    }

    private func upcomingIndex() -> Int? {
        if mode == .repeatOne || queue.isEmpty || (sleepChapterEnd && sleepChaptersLeft <= 1) { return nil }
        if mode == .shuffle {
            guard queue.count > 1 else { return nil }
            // 973 预选并记住：预排的和真正切过去的是同一首
            if let s = shuffleNext973, queue.indices.contains(s), s != index { return s }
            var n = index
            while n == index { n = Int.random(in: 0..<queue.count) }
            shuffleNext973 = n
            return n
        }
        if index + 1 < queue.count { return index + 1 }
        return mode == .repeatAll ? 0 : nil
    }

    private func schedulePreload() {
        guard preload == nil, preloadTask == nil, av != nil, let ni = upcomingIndex() else { return }
        let tr = queue[ni]
        // CUE 分轨要跳起点，不提前排
        guard !tr.isCue, current?.isCue != true else { return }
        // 973 AV 预加载排除 MV：无缝切进/切出 MV 表面与 PiP 跟不上，到时候正常 load
        guard !tr.isMV914, current?.isMV914 != true else { return }
        // A8 有声书 / 播客下一章要跳片头、接续进度：不预加载，到时候按普通方式加载
        guard !MusicStore.shared.kind(of: tr).spoken, !PodcastStore.isPodcast(tr) else { return }
        guard !Self.vlcOnly.contains(tr.file.ext), let s = SourceStore.shared.source(tr.sourceId) else { return }
        let p = SourceStore.shared.provider(for: s)
        let t = token
        let cur = avItem
        preloadTask = Task { @MainActor in
            defer { if t == self.token { self.preloadTask = nil } }
            guard let m = try? await Self.media(for: tr, provider: p), t == self.token, self.avItem === cur, let av = self.av else { return }
            let asset = Self.asset(m)
            let item = AVPlayerItem(asset: asset)
            guard av.canInsert(item, after: cur) else { return }
            self.applyMix(item, asset: asset, track: tr, fadeIn: true)
            av.insert(item, after: cur)
            self.preload = (ni, item, asset, m)
            // 排好的下一首打不开：拿掉，到时候按普通方式切（VLC 兜底）
            self.preloadObs = Self.observeStatus(item) { st, _ in
                guard st == .failed else { return }
                Task { @MainActor in
                    let me = MusicPlayer.shared
                    guard me.preload?.item === item else { return }
                    me.av?.remove(item)
                    me.preload = nil
                }
            }
        }
    }

    // MARK: quality

    private func readQuality(_ asset: AVURLAsset, ext: String) {
        let id = avItem
        Task { @MainActor in
            guard let tr = try? await asset.loadTracks(withMediaType: .audio).first,
                  let fd = (try? await tr.load(.formatDescriptions))?.first,
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee,
                  self.avItem === id else {
                // 读不到格式描述：结束「读取中」，界面落诚实占位（换曲后的旧任务不碰新曲状态）
                if self.avItem === id, self.quality.isEmpty { self.qualityPending = false }
                return
            }
            // A17 输出采样率跟着源走（44.1k 的歌不被重采样到 48k；设备不支持时系统自己取最近的）
            if asbd.mSampleRate >= 8000, abs(AVAudioSession.sharedInstance().sampleRate - asbd.mSampleRate) > 1 {
                try? AVAudioSession.sharedInstance().setPreferredSampleRate(asbd.mSampleRate)
            }
            let q = Self.qualityParts(sub: CMFormatDescriptionGetMediaSubType(fd), asbd: asbd, ext: ext)
            let br = Int((try? await tr.load(.estimatedDataRate)) ?? 0) / 1000
            self.setQuality(codec: q.codec, bits: q.bits, sr: q.sr, ch: q.ch, kbps: br)
        }
    }

    /// 1.23.139 音质一行：格式名一律来自真实编码（文件头 / 引擎），绝不拿扩展名充当；读不到就显示诚实占位（读取中 / 格式未知）。
    /// 文件头能读的格式（FLAC/M4A/WAV/AIFF/APE/DSD/MP3/AAC）以 AudioProbe 为准，按歌缓存；其它（OGG/Opus/WV/TAK/WMA…）用引擎报告。
    /// 码率 = 文件大小×8÷时长（CUE 分轨除外）。
    /// isFinal = 引擎已经正式报告（MPV/VLC 起播时先调一次空 codec 只为触发文件头探测，那次不算数，
    /// 读不到也先保持「读取中」，等引擎报告或重试用完再落「格式未知」）
    private func setQuality(codec: String, bits: Int, sr: Double, ch: Int, kbps: Int, isFinal: Bool = true) {
        guard let tr = current else { return }
        let id = tr.id
        let probed = AudioProbe.handles(tr.file.ext)
        if probed, let f = AudioProbe.cache[id], !(f.codec == "FLAC" && f.ch == 0) {   // 1035 旧缓存 FLAC 声道写死 0，落下去重探补声道
            quality = Self.probeLine(f, tr: tr, ch: ch, dur: duration, kbps: kbps)
            qualityPending = false
            return
        }
        if !codec.isEmpty {
            quality = Self.qualityLine(codec: codec, bits: bits, sr: sr, ch: ch, kbps: Self.sizeKbps(tr, dur: duration) ?? kbps)
            qualityPending = false
        } else if isFinal {
            qualityPending = false
        }
        guard probed, let m = qMedia[id] else { return }
        if codec.isEmpty { qualityPending = true }   // 文件头探测还在路上，先显示读取中
        qTask?.cancel()
        qTask = Task { @MainActor in
            let f = await AudioProbe.probe(m, ext: tr.file.ext)
            guard !Task.isCancelled else { return }
            if let f { AudioProbe.store(id, f) }
            guard self.current?.id == id else { return }
            if let f {
                self.quality = Self.probeLine(f, tr: tr, ch: ch, dur: self.duration, kbps: kbps)
                self.qualityPending = false
            } else if self.quality.isEmpty, isFinal {
                self.qualityPending = false   // 探测也读不到：诚实占位，不再一直「读取中」
            }
        }
    }

    static func sizeKbps(_ tr: MusicTrack, dur: Double, total: Int64 = 0) -> Int? {
        guard !tr.isCue else { return nil }
        let size = tr.file.size > 0 ? Int64(tr.file.size) : total
        let d = dur > 0 ? dur : (tr.duration ?? 0)
        guard size > 0, d > 0 else { return nil }
        return Int(Double(size) * 8 / d / 1000)
    }

    static func probeLine(_ f: AudioInfo, tr: MusicTrack, ch: Int, dur: Double, kbps: Int) -> String {
        let k = sizeKbps(tr, dur: f.dur > 0 ? f.dur : dur, total: f.total) ?? (f.kbps > 0 ? f.kbps : kbps)
        let bits = AudioProbe.lossless.contains(f.codec) ? f.bits : 0
        let channels = ch > 0 ? ch : f.ch   // 1035 引擎报的声道优先，文件头只在引擎没报时兜底
        return qualityLine(codec: f.codec, bits: bits, sr: Double(f.sr), ch: channels, kbps: k)
    }

    static func qualityLine(codec: String, bits: Int, sr: Double, ch: Int, kbps: Int) -> String {
        guard !codec.isEmpty else { return "" }
        var p = [codec]
        let dsd = codec.hasPrefix("DSD") || codec == "DST"
        if bits > 0, !dsd { p.append("\(bits)-bit") }
        if sr >= 1_000_000 { p.append(String(format: "%.4g MHz", sr / 1_000_000)) }
        else if sr > 0 {
            let k = sr / 1000
            p.append(k == k.rounded() ? "\(Int(k)) kHz" : String(format: "%.1f kHz", k))
        }
        if kbps > 0 {
            let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: "en_US")
            p.append((f.string(from: NSNumber(value: kbps)) ?? "\(kbps)") + " kbps")
        }
        if ch > 2 { p.append(ch == 6 ? "5.1" : ch == 8 ? "7.1" : "\(ch) 声道") }
        return p.joined(separator: " · ")
    }

    static func qualityParts(sub: FourCharCode, asbd: AudioStreamBasicDescription, ext: String) -> (codec: String, bits: Int, sr: Double, ch: Int) {
        let names: [FourCharCode: String] = [
            kAudioFormatFLAC: "FLAC", kAudioFormatAppleLossless: "ALAC", kAudioFormatMPEG4AAC: "AAC",
            kAudioFormatMPEG4AAC_HE: "HE-AAC", kAudioFormatMPEGLayer3: "MP3", kAudioFormatLinearPCM: "PCM",
            kAudioFormatAC3: "AC-3", kAudioFormatEnhancedAC3: "E-AC-3（杜比数字+）", kAudioFormatOpus: "Opus",
        ]
        let codec = names[sub] ?? ""   // 1.23.139 认不出的编码不拿扩展名充当
        var bits = Int(asbd.mBitsPerChannel)
        if bits == 0, sub == kAudioFormatFLAC || sub == kAudioFormatAppleLossless {
            // 无损压缩把位深放在 flags 里：1=16 2=20 3=24 4=32
            bits = [1: 16, 2: 20, 3: 24, 4: 32][Int(asbd.mFormatFlags)] ?? 0
        }
        // 有损格式的 mBitsPerChannel 没意义
        if !["FLAC", "ALAC", "PCM"].contains(codec) { bits = 0 }
        let codec2 = codec == "PCM" && ["wav", "aif", "aiff"].contains(ext.lowercased()) ? (ext.lowercased() == "wav" ? "WAV" : "AIFF") : codec
        return (codec2, bits, asbd.mSampleRate, Int(asbd.mChannelsPerFrame))

    }

    // MARK: lyrics

    /// 同名 .lrc / .ttml（855，TTML 在 Lyrics.parse 里转增强 LRC）→ Emby / Jellyfin 服务器歌词 → 文件内嵌歌词；读到的存本地。
    private func loadLyrics(_ tr: MusicTrack, asset: AVURLAsset?) {
        guard lyricsFor != tr.id, !RadioStore.isRadio(tr), !PodcastStore.isPodcast(tr) else { return }
        lyricsFor = tr.id
        lyricsLoading = false   // 973 缓存命中/TTML 冷却等早退路径不留上一首的转圈标志
        lyricsNote = nil
        // 857：同名 .ttml 是用户新放进来的，旧歌词缓存（多为之前缓存的 LRC）不能挡住它；
        // 缓存本身已是 TTML 时照常用缓存。抓取失败时回退旧缓存（见下方 guard）。
        let staleCache857 = Lyrics.cached(tr.id)
        if let c = staleCache857, tr.lyrics?.ext != "ttml" || c.prefix(2000).contains("<tt") {
            lyrics = Lyrics.parse(c); return
        }
        // C路857 回退完整：绕缓存抓 TTML 期间先显旧缓存不闪空；且同一 TTML 文件
        // 抓取/解析失败后 24 小时内不再每播重抓（文件 id 变了才重试）。
        if let c = staleCache857 { lyrics = Lyrics.parse(c) } else { lyrics = [] }
        if let f = tr.lyrics, f.ext == "ttml",
           let failAt = UserDefaults.standard.object(forKey: "lyrics.ttmlFail857.\(tr.id)") as? Date,
           UserDefaults.standard.string(forKey: "lyrics.ttmlFailFile857.\(tr.id)") == f.id,
           Date().timeIntervalSince(failAt) < 86_400 {
            return
        }
        lyricsLoading = true
        let id = tr.id
        Task { @MainActor in
            defer { if self.lyricsFor == id { self.lyricsLoading = false } }
            var text: String?
            if let s = SourceStore.shared.source(tr.sourceId) {
                let p = SourceStore.shared.provider(for: s)
                if let f = tr.lyrics, let d = try? await p.fetchData(f) { text = Lyrics.decode(d) }
                if text == nil, let e = p as? EmbyProvider { text = await e.audioLyrics(tr.file) }
            }
            if text == nil, let asset {
                if let l = try? await asset.load(.lyrics), !l.trimmed.isEmpty { text = l }
                else if let md = try? await asset.load(.metadata) {
                    for key in [AVMetadataIdentifier.id3MetadataUnsynchronizedLyric, .iTunesMetadataLyrics] {
                        if let i = AVMetadataItem.metadataItems(from: md, filteredByIdentifier: key).first,
                           let v = try? await i.load(.stringValue), !v.trimmed.isEmpty { text = v; break }
                    }
                }
            }
            // 1.23.147 网盘上的 FLAC 等走 MPV/VLC 时没有 AVAsset：直接读文件头里的内嵌歌词
            if text == nil, !tr.isCue, let s = SourceStore.shared.source(tr.sourceId) {
                let p = SourceStore.shared.provider(for: s)
                if let ly = await MusicTagReader.read(p, tr.file)?.lyrics, !ly.trimmed.isEmpty { text = ly }
            }
            // 在线歌词只在用户点「在线搜索歌词」时查
            // C路857 校验后才替换：抓到的文本须真解析出歌词行（损坏 TTML 会被
            // Lyrics.parse 当纯文本 XML 标签行），解析为空不覆盖旧缓存、不闪空。
            let parsed857 = text.flatMap { $0.trimmed.isEmpty ? nil : Lyrics.parse($0) }
            guard let text, let parsed857, !parsed857.isEmpty,
                  !Self.isBrokenTTML857(text) else {
                if tr.lyrics?.ext == "ttml" {
                    UserDefaults.standard.set(Date(), forKey: "lyrics.ttmlFail857.\(id)")
                    UserDefaults.standard.set(tr.lyrics?.id, forKey: "lyrics.ttmlFailFile857.\(id)")
                }
                if let c = staleCache857, self.lyricsFor == id { self.lyrics = Lyrics.parse(c) }
                return
            }
            Lyrics.store(id, text)
            UserDefaults.standard.removeObject(forKey: "lyrics.ttmlFail857.\(id)")
            UserDefaults.standard.removeObject(forKey: "lyrics.ttmlFailFile857.\(id)")
            if self.lyricsFor == id { self.lyrics = parsed857 }
        }
    }

    /// C路857 像 TTML 却转不出增强 LRC = 损坏/空 TTML，不能当歌词存
    static func isBrokenTTML857(_ text: String) -> Bool {
        let head = text.prefix(2048)
        guard head.contains("<tt"), head.contains("ttml") || text.contains("itunes:key") else { return false }
        return TTMLLyrics855.toEnhancedLRC(text) == nil
    }

    /// 用户点了才在线找歌词（自定义接口 → LRCLIB），找到就替换现在的
    func searchLyricsOnline() {
        // 851 封面态点「搜索歌词」要有可见反馈：搜索中/结果都 toast（调用方同时切歌词页）
        guard let tr = current, !RadioStore.isRadio(tr), !PodcastStore.isPodcast(tr) else {
            MusicToast851.shared.show("当前内容没有歌词可搜")
            return
        }
        guard !lyricsLoading else {
            MusicToast851.shared.show("正在搜索歌词…")
            return
        }
        let id = tr.id
        lyricsLoading = true
        lyricsNote = nil
        MusicToast851.shared.show("正在搜索歌词…")
        Task { @MainActor in
            let text = await MusicOnline.lyrics(tr)
            // 973 搜索中切歌：清掉自己留下的标志，不永久转圈（新曲的加载标志不碰）
            guard self.current?.id == id else {
                if self.lyricsFor == id { self.lyricsLoading = false }
                return
            }
            self.lyricsLoading = false
            guard let text, !text.trimmed.isEmpty, !Self.isBrokenTTML857(text),
                  !Lyrics.parse(text).isEmpty else {
                self.lyricsNote = "没有在线找到这首的歌词"
                MusicToast851.shared.show("没有在线找到这首的歌词")
                return
            }
            Lyrics.store(id, text)
            Self.saveLyricsToDrive(tr, text)
            self.lyricsFor = id
            self.lyrics = Lyrics.parse(text)
            MusicToast851.shared.show("已找到歌词")
        }
    }
    @Published var lyricsNote: String?
    /// 1.23.230 在线歌词存回网盘：歌曲旁边还没有同名 .lrc / .ttml（855）才写
    static func saveLyricsToDrive(_ tr: MusicTrack, _ text: String) {
        guard tr.lyrics == nil, !tr.isCue, let s = SourceStore.shared.source(tr.sourceId) else { return }
        DriveSave.lyrics(s, song: tr.file, text: text)
    }
    /// 刮削页选中的歌词：存缓存，正在放这首就立刻换上
    func setLyrics(_ trackId: String, _ text: String) {
        // C路857 刮削选中的损坏 TTML 不毁已有缓存
        guard !Self.isBrokenTTML857(text), !Lyrics.parse(text).isEmpty else { return }
        Lyrics.store(trackId, text)
        if let tr = (current?.id == trackId ? current : nil) ?? MusicStore.shared.tracks.first(where: { $0.id == trackId }) {
            Self.saveLyricsToDrive(tr, text)
        }
        guard current?.id == trackId else { return }
        lyricsFor = trackId
        lyricsLoading = false   // 973 刮削选词落定，清转圈标志
        lyricsNote = nil
        lyrics = Lyrics.parse(text)
    }

    /// 当前该亮的那一行（二分；歌词页只在换行时重算，见 MusicClock 隔离）
    func lyricIndex(at t: Double) -> Int? {
        guard lyrics.first?.time != nil else { return nil }
        var lo = 0, hi = lyrics.count - 1, best: Int?
        while lo <= hi {
            let m = (lo + hi) / 2
            if let lt = lyrics[m].time, lt <= t + 0.2 { best = lyrics[m].id; lo = m + 1 } else { hi = m - 1 }
        }
        return best
    }

    // MARK: ReplayGain / 淡入淡出

    /// 系统解码：音量信息和淡入淡出都写进 AVAudioMix（按整轨文件的时间轴；系统播放器只能衰减，不能放大）
    /// 748 同一个 audioMix 里挂 MTAudioProcessingTap，把解码 PCM 喂 FluidAudioAnalyzer 做背景律动
    /// （只读不改样本；采样开关关时 process 直接返回）。杜比 ec-3/ac-3 不装 tap，保空间音频/全景声，
    /// 那类歌背景只流动不律动。MPV/VLC 路径没有 PCM 出口，同样只流动。
    private func applyMix(_ item: AVPlayerItem, asset: AVURLAsset, track: MusicTrack, fadeIn: Bool) {
        let g = Float(min(1, MusicAudioPrefs.gain(track)))
        let f = MusicAudioPrefs.fade
        let start = track.cueStart ?? 0
        let end = track.cueEnd
        let analyzer = fluidAnalyzer748
        Task { @MainActor in
            guard let at = try? await asset.loadTracks(withMediaType: .audio).first else { return }
            var stop = end
            if stop == nil, let d = try? await asset.load(.duration), d.seconds.isFinite, d.seconds > 0 { stop = d.seconds }
            let p = AVMutableAudioMixInputParameters(track: at)
            let subtype = (try? await at.load(.formatDescriptions))?.first.map { CMFormatDescriptionGetMediaSubType($0) }
            if subtype != kAudioFormatEnhancedAC3, subtype != kAudioFormatAC3,
               let tap = FluidTap748.make(analyzer: analyzer) {
                p.audioTapProcessor = tap
            }
            func t(_ s: Double) -> CMTime { CMTime(seconds: max(0, s), preferredTimescale: 600) }
            if f > 0 {
                if fadeIn {
                    p.setVolumeRamp(fromStartVolume: 0, toEndVolume: g, timeRange: CMTimeRange(start: t(start), duration: t(f)))
                } else {
                    p.setVolume(g, at: t(start))
                }
                if let stop, stop - start > f * 2 {
                    p.setVolumeRamp(fromStartVolume: g, toEndVolume: 0, timeRange: CMTimeRange(start: t(stop - f), duration: t(f)))
                }
            } else {
                p.setVolume(g, at: .zero)
            }
            let mix = AVMutableAudioMix()
            mix.inputParameters = [p]
            item.audioMix = mix
        }
    }

    /// MPV / VLC 的淡入淡出：按这一轨的进度算音量系数（0...1）
    private func fadeFactor() -> Double {
        let f = MusicAudioPrefs.fade
        guard f > 0, current.map({ !RadioStore.isRadio($0) }) ?? false else { return 1 }
        var k = min(1, max(0, elapsed / f))
        if duration > f * 2 { k = min(k, max(0, (duration - elapsed) / f)) }
        return k
    }

    // MARK: MPV（纯音频）

    private static func mpvPath(_ m: PlayableMedia) -> String { m.url.isFileURL ? m.url.path : m.url.absoluteString }

    private static func applyHeaders(_ c: MPVCore, _ h: [String: String]) {
        c.set("user-agent", h.first { $0.key.caseInsensitiveCompare("User-Agent") == .orderedSame }?.value ?? "libmpv")
        c.command(["change-list", "http-header-fields", "clr", ""])
        for (k, v) in h where k.caseInsensitiveCompare("User-Agent") != .orderedSame {
            c.command(["change-list", "http-header-fields", "append", "\(k): \(v)"])
        }
    }

    private func startMPV(_ m: PlayableMedia) {
        // 914 MV 走独立视频核（gpu-next 出画到海报位容器），纯音频核不动
        if currentIsMV914 {
            if mvMPV914 == nil, !MPVGuard.crashed {
                let v = MPVView()
                v.backgroundColor = .black
                v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                let c = MPVCore(layer: v.metalLayer)
                if c.handle != nil {
                    mvMPV914 = c; mvMPVView914 = v
                    v.onResize = { [weak c] in c?.refitVideo() }
                }
            }
            // 切 MPV 先摘 AV 黑底图层（player 已空、黑底还在会盖 MPV 画面）
            mvAVLayer914?.player = nil
            mvAVLayer914?.removeFromSuperlayer()
            // 973 MPV 无系统 PiP 表面：PiP 正经停并明说，后台只出声（锁定口径）
            stopPiP973(note: "这个格式不支持画中画，后台只出声")
            if let v = mvMPVView914 {
                if v.superview !== mvContainer914 {
                    v.removeFromSuperview()
                    v.frame = mvContainer914.bounds
                    mvContainer914.addSubview(v)
                } else {
                    mvContainer914.bringSubviewToFront(v)   // 已在容器里也要压到最上
                }
            }
            mvMPVActive914 = mvMPV914 != nil
            guard let c = mvMPV914 else {
                mvMPVActive914 = false
                note973("MPV 起不来，已换 VLC 解码")   // 973 明说不静默（toast+胶囊）
                startVLC(m); return
            }
            // 973 后台切到 MPV MV（新核 gpu-next）：立刻切 vo=null 只出声，回前台恢复；
            // 前台起播但核还停在后台的 vo=null（中间切过 AV）：恢复 gpu-next 出画
            if UIApplication.shared.applicationState != .active {
                mvVoSuspended973 = true
                c.set("vo", "null")
            } else if mvVoSuspended973 || c.currentVO879 == "null" {
                mvVoSuspended973 = false
                c.set("vo", "null")
                if let v = mvMPVView914 { c.setWid879(v.metalLayer) }
                c.set("vo", "gpu-next")
            }
            startMPVWith914(c, m)
            return
        }
        mvMPVActive914 = false
        if mpv == nil, !MPVGuard.crashed {
            let c = MPVCore(audioOnly: true)
            if c.handle != nil { mpv = c }
        }
        guard let c = mpv else { note973("MPV 起不来，已换 VLC 解码"); startVLC(m); return }   // MPV 起不来才用 VLC
        startMPVWith914(c, m)
    }

    private func startMPVWith914(_ c: MPVCore, _ m: PlayableMedia) {
        engine = "MPV 解码"
        engineReady973 = false
        if playing { loading = true }   // 973 兜底换引擎显加载，loaded 才清、才消费 reseek
        quality = ""
        qualityPending = true
        qualityTries = 0
        if let tr = current { qMedia = [tr.id: m]
            setQuality(codec: "", bits: 0, sr: 0, ch: 0, kbps: 0, isFinal: false) }   // 1.23.136 不等 MPV 起播就先读文件头
        mpvActive = true
        mpvStarted = false
        mpvNext = nil
        mpvGraceUntil = .distantPast
        c.resetState()
        Self.applyHeaders(c, m.headers)
        mpvHeaders = m.headers
        // CUE 分轨：只放这一段；ReplayGain 由 MPV 自己读标签
        c.set("start", cueOffset > 0 ? String(format: "%.3f", cueOffset) : "none")
        c.set("end", cueEndAt.map { String(format: "%.3f", $0) } ?? "none")
        c.set("replaygain", MusicAudioPrefs.rgMode.mpv)
        c.set("volume", "100")
        c.set("speed", String(format: "%.2f", effRate))
        softVolume = -1
        c.setFlag("pause", !playing)
        c.command(["loadfile", Self.mpvPath(m), "replace"])
        startTimer()
        if let tr = current { loadLyrics(tr, asset: nil) }
    }

    /// 下一首提前排进 MPV 播放列表（同一套请求头才能排，否则到时候正常切）
    private func scheduleMPVPreload() {
        guard mpvActive, mpvNext == nil, preloadTask == nil, let ni = upcomingIndex() else { return }
        guard current?.isMV914 != true, queue[ni].isMV914 != true else { return }   // 914 MV 不预排（视频/音频核不同）
        let tr = queue[ni]
        guard !tr.isCue, current?.isCue != true else { return }   // start / end 是全局选项，分轨不排
        guard let s = SourceStore.shared.source(tr.sourceId) else { return }
        let p = SourceStore.shared.provider(for: s)
        let t = token
        preloadTask = Task { @MainActor in
            defer { if t == self.token { self.preloadTask = nil } }
            guard let m = try? await Self.media(for: tr, provider: p), t == self.token, self.mpvActive,
                  self.mpvNext == nil, let c = self.mpvCore914 else { return }
            guard m.headers == self.mpvHeaders else { return }
            c.command(["loadfile", Self.mpvPath(m), "append"])
            self.mpvNext = ni
            self.qMedia[tr.id] = m
        }
    }

    private func readMPVQuality(_ c: MPVCore) {
        var codec = ""   // 1.23.139 不拿扩展名充当格式名
        if let cn = c.string("audio-codec-name"), !cn.isEmpty {
            let map = ["dsd_lsbf": "DSD", "dsd_msbf": "DSD", "dsd_lsbf_planar": "DSD", "dsd_msbf_planar": "DSD",
                       "wmav1": "WMA", "wmav2": "WMA", "wmapro": "WMA Pro", "wmalossless": "WMA 无损", "truehd": "TrueHD",
                       "eac3": "杜比 E-AC-3", "ac3": "杜比 AC-3", "vorbis": "Vorbis", "opus": "Opus", "wavpack": "WavPack",
                       "tak": "TAK", "ape": "APE", "mp3": "MP3", "mp3float": "MP3", "aac": "AAC", "alac": "ALAC", "flac": "FLAC", "dts": "DTS"]
            codec = map[cn] ?? (cn.hasPrefix("pcm_") ? "PCM" : cn.uppercased())
        }
        let sr = Double(c.int("audio-params/samplerate") ?? 0)
        let ch = Int(c.int("audio-params/channel-count") ?? 0)
        // 位深：只有无损才显示；s16 → 16，其余（s32 / float，24-bit FLAC 常被解成 s32）交给 STREAMINFO
        var bits = 0
        let lossless = AudioProbe.lossless.contains(codec)
        if lossless, let f = c.string("audio-params/format"), f.hasPrefix("s16") { bits = 16 }
        if codec.uppercased() == "FLAC" { bits = 0 }   // FLAC 以文件头为准
        let br = Int(c.int("audio-bitrate") ?? 0) / 1000
        setQuality(codec: codec, bits: bits, sr: sr, ch: ch, kbps: br, isFinal: !codec.isEmpty)
    }

    /// 1.23.139 OGG/Opus/WV/TAK/WMA 等走 VLC 时用 VLC 报告的编码、采样率、位深
    private func readVLCQuality(_ v: VLCMediaPlayer) {
        let infos = (v.media?.tracksInformation as? [[String: Any]]) ?? []
        guard let t = infos.first(where: { ($0[VLCMediaTracksInformationType] as? String) == VLCMediaTracksInformationTypeAudio }),
              let c = (t[VLCMediaTracksInformationCodec] as? NSNumber)?.uint32Value, let name = AudioProbe.vlcName(c) else { return }
        let sr = (t[VLCMediaTracksInformationAudioRate] as? NSNumber)?.doubleValue ?? 0
        let ch = (t[VLCMediaTracksInformationAudioChannelsNumber] as? NSNumber)?.intValue ?? 0
        setQuality(codec: name, bits: 0, sr: sr, ch: ch, kbps: 0)
    }

    private func tickMPV(_ c: MPVCore) {
        // 播放列表已经走到排好的下一首：只换界面
        if let nx = mpvNext, let pos = c.int("playlist-pos"), pos >= 1, queue.indices.contains(nx) {
            mpvNext = nil
            c.command(["playlist-remove", "0"])
            if queue.indices.contains(index), MusicStore.shared.kind(of: queue[index]).spoken { MusicResume.shared.save(queue[index], pos: duration, dur: duration) }
            mpvGraceUntil = Date().addingTimeInterval(2)
            history.append(index)
            index = nx
            resetAdvance1022()   // 无缝切章同load：基线重建
            cueOffset = 0; cueEndAt = nil
            softVolume = -1
            clearSeekGrace()
            elapsed = 0
            quality = ""
            qualityPending = true
            qualityTries = 0
            duration = queue[index].duration ?? 0
            notePlayed(queue[index])
            lyrics = []; lyricsFor = nil
            loadLyrics(queue[index], asset: nil)
            readMPVQuality(c)
            updateNowPlaying()
            return
        }
        if c.loaded && !mpvStarted {
            mpvStarted = true
            engineReady973 = true   // 973 MPV 真 loaded 才消费 reseek，seek 不被吞
            loading = false
            radioReconnect933 = 0; radioRetries = 0
            readMPVQuality(c)
            updateNowPlaying()
        } else if mpvStarted, quality.isEmpty, qualityPending {
            // 起播瞬间 audio-codec-name 可能还没就绪：有限次重试，超了落格式未知
            qualityTries += 1
            if qualityTries > 20 { qualityPending = false } else { readMPVQuality(c) }
        }
        // 973 中途缓冲显状态（paused-for-cache / seeking 卡住），看门狗据此不误杀
        let buf973 = bufferingGate1022
            && (c.flag("paused-for-cache") || (c.flag("seeking") && c.flag("core-idle")))
        if buffering973 != buf973 { buffering973 = buf973 }
        // 973 MPV MV 画面验证：播着且不缓冲却一直没有 video-params 尺寸 = 有声无画，转 VLC
        if currentIsMV914, mpvStarted, playing, !loading, !buf973, !mvPictureOK973,
           UIApplication.shared.applicationState == .active, !mvVoSuspended973 {
            if (c.int("video-params/w") ?? 0) > 0 {
                mvPictureOK973 = true; mvNoPictureSince973 = nil
            } else if elapsed > 0.5 {
                // 973 按时长判 6 秒（原按 tick 数，淡入淡出开时 tick 0.1 秒只等 2.4 秒就误换引擎）
                if mvNoPictureSince973 == nil { mvNoPictureSince973 = Date() }
                if let since973 = mvNoPictureSince973, Date().timeIntervalSince(since973) > 6 {
                    mvNoPictureSince973 = nil
                    if engineFallback973("MPV 没有画面") { return }
                }
            }
        }
        if let e = c.double("time-pos"), e.isFinite, e >= 0 { reportElapsed(max(0, e - cueOffset)) }
        if let d0 = c.double("duration"), d0.isFinite, d0 > 0 {
            let d = (cueEndAt ?? d0) - cueOffset
            if abs(d - duration) > 0.5 { duration = d; updateNowPlaying() }
        }
        let fv = 100 * fadeFactor()
        if abs(fv - softVolume) >= 1 { softVolume = fv; c.set("volume", String(format: "%.0f", fv)) }
        if let err = c.error {
            if mpvNext != nil {
                // 排好的下一首打不开（上一首已播完）：按普通方式切过去，出错会在那时显示
                mpvNext = nil; mpvStarted = false; mpvActive = false
                next(auto: true)
            } else if !triedVLC973, let tr = current, qMedia[tr.id] != nil, !RadioStore.isRadio(tr),
                      !(PodcastStore.isPodcast(tr) && elapsed > 3) {
                // 914/973 兜底链：MPV 打不开/中途失败 → VLC（带当前位置，音乐与 MV 同链）
                if engineFallback973("MPV 播放失败") { return }
                loading = false; playing = false; mpvActive = false; mpvStarted = false
                error = err
            } else if let tr = current, PodcastStore.isPodcast(tr), elapsed > 3, reloadAt(elapsed) {
                // 941 播客 MPV 中途断流：同集同位重连一次（reloadAt 把关），再错才明说
            } else if engineFallback973("MPV 播放失败") {
                // 973 重连用完/本地文件：再走 VLC 兜底，链走完才明说
                return
            } else {
                loading = false; playing = false; mpvActive = false; mpvStarted = false
                radioReconnect933 = 0
                // 933 电台/播客失败明说对象，不拿引擎原话糊弄
                error = isLive ? "电台连不上：\(err)" : (current.map { PodcastStore.isPodcast($0) } == true ? "这一集播放失败：\(err)" : err)
            }
            return
        }
        if c.ended, mpvNext == nil, Date() > mpvGraceUntil, mpvStarted {
            mpvStarted = false
            mpvActive = false
            next(auto: true)
            return
        }
        if mpvStarted, mode != .repeatOne { scheduleMPVPreload() }
    }

    private func startVLC(_ m: PlayableMedia) {
        engine = "VLC 解码"
        triedVLC973 = true   // 973 兜底链到 VLC 为止，不回环
        engineReady973 = false
        if playing { loading = true }   // 973 兜底换引擎显加载，起播才清、才消费 reseek
        qualityPending = true
        qualityTries = 0
        if let tr = current { quality = ""; qMedia = [tr.id: m]
            setQuality(codec: "", bits: 0, sr: 0, ch: 0, kbps: 0, isFinal: false) }   // 1.23.136 VLC 也读 STREAMINFO
        let v = VLCMediaPlayer()
        let media = VLCMedia(url: m.url)
        for o in m.vlcOptions { media.addOption(o) }
        if currentIsMV914 {
            // MPV 失败转 VLC 时不经 stopEngines：先摘 MPV 黑底 / AV 黑底，
            // 不然残留表面盖住 VLC 画面（同切 AV 的黑屏问题）
            mvMPVView914?.removeFromSuperview()
            mvAVLayer914?.player = nil
            mvAVLayer914?.removeFromSuperlayer()
            // 973 VLC 无系统 PiP 表面：PiP 正经停并明说，后台只出声（锁定口径）
            stopPiP973(note: "这个格式不支持画中画，后台只出声")
            // 973 后台切到 VLC MV：先不挂 drawable 只出声，回前台挂回画面
            if UIApplication.shared.applicationState == .active {
                vlcDrawableDetached973 = false
                v.drawable = mvContainer914
            } else {
                vlcDrawableDetached973 = true
            }
        } else { media.addOption(":no-video") }   // 914 MV 出画到海报位
        if cueOffset > 0 { media.addOption(":start-time=\(cueOffset)") }
        if let e = cueEndAt { media.addOption(":stop-time=\(e)") }
        media.addOption(":audio-replay-gain-mode=\(MusicAudioPrefs.rgMode.vlc)")
        v.media = media
        vlc = v
        vlcStarted = false
        startTimer()   // 973 同 startAV：暂停态换 VLC 也要有 tick 报错误/就绪
        if playing { v.play(); v.rate = effRate }
        if let tr = current { loadLyrics(tr, asset: nil) }
    }

    /// Title / artist / album / artwork from the file itself (formats AVFoundation can read).
    private func readTags(_ asset: AVURLAsset, track: MusicTrack, token t: UUID) {
        guard !track.tagged else { return }
        Task { @MainActor in
            guard let md = try? await asset.load(.commonMetadata) else { return }
            func str(_ id: AVMetadataIdentifier) async -> String? {
                guard let i = AVMetadataItem.metadataItems(from: md, filteredByIdentifier: id).first else { return nil }
                return try? await i.load(.stringValue)
            }
            let title = await str(.commonIdentifierTitle)
            let artist = await str(.commonIdentifierArtist)
            let album = await str(.commonIdentifierAlbumName)
            var art: Data?
            if let i = AVMetadataItem.metadataItems(from: md, filteredByIdentifier: .commonIdentifierArtwork).first {
                art = try? await i.load(.dataValue)
            }
            let dur = (try? await asset.load(.duration))?.seconds
            MusicStore.shared.applyTags(track.id, title: title, artist: artist, album: album, duration: dur.flatMap { $0.isFinite ? $0 : nil }, artwork: art)
            if t == self.token, let u = MusicStore.track(track.id), self.queue.indices.contains(self.index),
               self.queue[self.index].id == u.id {
                self.queue[self.index] = u
                self.updateNowPlaying()
            }
        }
    }

    /// Built outside the main actor: KVO may fire on any thread.
    nonisolated private static func observeStatus(_ item: AVPlayerItem, _ cb: @escaping @Sendable (AVPlayerItem.Status, Double) -> Void) -> NSKeyValueObservation {
        item.observe(\.status, options: [.new]) { it, _ in cb(it.status, it.duration.seconds) }
    }

    private func startTimer() {
        guard timer == nil else { return }
        // 开了淡入淡出时 MPV / VLC 靠定时调音量，刷新快一点
        // 1.23.301 0.5→0.25：进度 thumb/时间更新更密，配合滑杆 linear 插值连续推进
        timer = Timer.scheduledTimer(withTimeInterval: MusicAudioPrefs.fade > 0 ? 0.1 : 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { MusicPlayer.shared.tick() }
        }
    }

    /// 上次刷新 elapsed 的时刻，逐字歌词据此插值
    private(set) var elapsedAt = Date()
    /// 逐字歌词用的当前时间（两次刷新之间按真实时间推算）
    func liveTime(_ now: Date) -> Double {
        guard playing, !loading else { return elapsed }
        return elapsed + min(0.6, max(0, now.timeIntervalSince(elapsedAt)))
    }

    /// 939 起播后断流检测：播放中进度 12 秒不动（非暂停/非直播）先重连一次，
    /// 再不动明说失败，不冻结装播放。941 重连次数由 reloadAt 按同集同位
    /// 只一次把关（939 的 stallRetried 一动就清，同位能反复重连）。
    private var stallElapsed939: Double = -1
    private var stallSince939: Date?
    private func stallTick939() {
        // 973 PiP 暂停不是中断：看门狗不触发、不报假重连
        guard playing, !loading, !isLive, !pipPaused973, current != nil, error == nil else {
            stallSince939 = nil; stallElapsed939 = elapsed
            if !buffering973 { bufferingSince973 = nil; bufferingElapsed973 = -1 }
            return
        }
        // 973 中途缓冲：显状态等数据，12 秒看门狗不误杀；缓冲满 30 秒仍不动才走兜底链。
        // 计时只在进度真推进时重置：缓冲标志闪烁（waiting 来回跳）不再续命，
        // 原先闪一下就清零、进度不动也能无限缓冲不报错。
        if abs(elapsed - bufferingElapsed973) > 0.4 {
            bufferingElapsed973 = elapsed
            bufferingSince973 = buffering973 ? Date() : nil
        }
        if buffering973 {
            stallSince939 = nil; stallElapsed939 = elapsed
            if bufferingSince973 == nil { bufferingSince973 = Date(); return }
            guard let bs = bufferingSince973, Date().timeIntervalSince(bs) > 30 else { return }
            bufferingSince973 = nil; bufferingElapsed973 = -1
            if reloadAt(elapsed) { return }
            if engineFallback973("缓冲太久") { return }
            loading = false; playing = false; buffering973 = false
            error = "缓冲太久，检查网络后重试"
            updateNowPlaying()
            return
        }
        if abs(elapsed - stallElapsed939) > 0.4 {
            stallElapsed939 = elapsed
            stallSince939 = nil
            return
        }
        if stallSince939 == nil { stallSince939 = Date(); return }
        guard let since = stallSince939, Date().timeIntervalSince(since) > 12 else { return }
        stallSince939 = nil
        if reloadAt(elapsed) { return }
        // 973 中途断流走兜底链（AV→MPV→VLC），链走完才明说失败
        if engineFallback973("播放中断") { return }
        loading = false
        playing = false
        error = current.map { PodcastStore.isPodcast($0) } == true
            ? "这一集播放中断，检查网络后重试" : "播放中断，检查网络后重试"
        updateNowPlaying()
    }

    /// 933/973 加载看门狗分级：引擎一直 loading 不 ready 也不报错（断流挂起）时
    /// 不再干等 45 秒——20 秒先走兜底链（AV→MPV→VLC，播客先重取地址一次），
    /// 电台 25 秒重连，链走完仍挂起才明说加载超时。换引擎后重新计时。
    private var loadWatch933: Date?
    private func tick() {
        elapsedAt = Date()
        advanceTick1022()   // 1022 先判真播放，再让各引擎缓冲标志过闸
        if loading && playing && !pipPaused973 {
            if let since = loadWatch933 {
                let limit973: Double = isLive ? 25 : 20
                if Date().timeIntervalSince(since) > limit973 {
                    loadWatch933 = nil
                    if isLive { reconnectRadio() }
                    // 941 播客加载挂起先同集同位重连一次（reloadAt 把关只一次）；
                    // 位置取续播位（loading 时 elapsed 是 0，拿它重连会从头播）
                    else if let c = current, PodcastStore.isPodcast(c), reloadAt(pendingSeek ?? elapsed) {
                        // 已重连，看门狗重新计时
                    } else if engineFallback973("加载太久") {
                        // 973 已换下一引擎，看门狗重新计时
                    } else {
                        loading = false; playing = false
                        error = current.map { PodcastStore.isPodcast($0) } == true
                            ? "这一集加载超时，检查网络后重试" : "加载超时，检查网络后重试"
                        updateNowPlaying()
                    }
                    return
                }
            } else { loadWatch933 = Date() }
        } else { loadWatch933 = nil }
        if radioRetries > 0, isLive, playing, !loading, elapsed > 20 { radioRetries = 0; radioReconnect933 = 0 }   // A11 连上稳定后清零退避
        if pipWasActive973 { maybeRestartPiP973() }   // 973 PiP 重启动没就绪时 tick 重试
        defer { resumeTick(); sleepTick(); outroTick(); stallTick939() }
        if let av, let item = av.currentItem {
            // 973 中途缓冲显状态：等数据（waiting）且不是 PiP 暂停/初次加载
            let buf973 = bufferingGate1022
                && av.timeControlStatus == .waitingToPlayAtSpecifiedRate
            if buffering973 != buf973 { buffering973 = buf973 }
            let e = item.currentTime().seconds
            if e.isFinite { reportElapsed(max(0, e - cueOffset)) }
            let d0 = item.duration.seconds
            if d0.isFinite, d0 > 0 {
                let d = (cueEndAt ?? d0) - cueOffset
                if abs(d - duration) > 0.5 { duration = d; updateNowPlaying() }
            }
        } else if mpvActive, let c = mpvCore914 {
            tickMPV(c)
        } else if let v = vlc {
            let ms = Double(v.time.intValue)
            let len = Double(v.media?.length.intValue ?? 0)
            // 973 VLC 中途缓冲显状态，看门狗缓冲时不误杀
            let vbuf973 = bufferingGate1022 && v.state == .buffering
            if buffering973 != vbuf973 { buffering973 = vbuf973 }
            if v.isPlaying {
                if !vlcStarted { engineReady973 = true; readVLCQuality(v) }   // 973 起播才消费 reseek
                else if quality.isEmpty, qualityPending {
                    qualityTries += 1
                    if qualityTries > 20 { qualityPending = false } else { readVLCQuality(v) }
                }
                vlcStarted = true
                if loading { loading = false; radioReconnect933 = 0; radioRetries = 0; updateNowPlaying() }
            }
            if ms > 0 { reportElapsed(max(0, ms / 1000 - cueOffset)) }
            if len > 0 {
                let d = (cueEndAt ?? len / 1000) - cueOffset
                if abs(d - duration) > 0.5 { duration = d; updateNowPlaying() }
            }
            let fv = 100 * fadeFactor()
            if abs(fv - softVolume) >= 1, let au = v.audio as VLCAudio? { softVolume = fv; au.volume = Int32(fv) }
            // 973 VLC MV 画面验证：已是兜底链末端，无画面只明说「只出声」不杀音频
            if currentIsMV914, vlcStarted, playing, !loading, !vbuf973, !mvNoPictureNoted973, !mvPictureOK973,
               UIApplication.shared.applicationState == .active, !vlcDrawableDetached973 {
                if v.videoSize.width > 0 {
                    mvPictureOK973 = true; mvNoPictureSince973 = nil
                } else if elapsed > 0.5 {
                    if mvNoPictureSince973 == nil { mvNoPictureSince973 = Date() }
                    if let since973 = mvNoPictureSince973, Date().timeIntervalSince(since973) > 6 {
                        mvNoPictureNoted973 = true
                        mvNoPictureSince973 = nil
                        note973("这个文件没有可显示的画面，只出声")
                    }
                }
            }
            switch v.state {
            case .ended:
                if vlcStarted { vlcStarted = false; next(auto: true) }
            case .stopped:
                let endMs = cueEndAt.map { $0 * 1000 } ?? len
                if vlcStarted, endMs > 0, endMs - ms < 3000 { vlcStarted = false; next(auto: true) }
            case .error:
                // 941 播客 VLC 中途断流：同集同位重连一次（reloadAt 把关），再错才明说
                // 973 暂停态引擎错误也及时明说（原只在 playing 时报，暂停后错误被吞）
                if playing, let tr = current, PodcastStore.isPodcast(tr), elapsed > 3, reloadAt(elapsed) {
                    // 已重连
                } else if error == nil { loading = false; playing = false; radioReconnect933 = 0
                    error = isLive ? "电台连不上，稍后再试" : (current.map { PodcastStore.isPodcast($0) } == true ? "这一集播放失败，检查网络后重试" : "这个文件 VLC 也解不了")
                    updateNowPlaying() }
            default: break
            }
        } else if !playing {
            timer?.invalidate(); timer = nil
        }
    }

    // MARK: lock screen / control center

    private func setupCommands() {
        guard !commandsReady else { return }
        commandsReady = true
        let c = MPRemoteCommandCenter.shared()
        // 1.23.199 只有自己是当前播放者时才响应；视频 / 朗读在放时返回 noActionableNowPlayingItem
        func add(_ cmd: MPRemoteCommand, _ act: @escaping @MainActor (MusicPlayer, MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
            cmd.addTarget { e in
                MainActor.assumeIsolated {
                    let me = MusicPlayer.shared
                    guard PlaybackFocus.shared.owner == .music, me.current != nil else { return .noActionableNowPlayingItem }
                    return act(me, e)
                }
            }
        }
        add(c.playCommand) { m, _ in m.resume(); return .success }
        add(c.pauseCommand) { m, _ in m.pause(); return .success }
        add(c.togglePlayPauseCommand) { m, _ in m.toggle(); return .success }
        add(c.nextTrackCommand) { m, _ in m.next(); return .success }
        add(c.previousTrackCommand) { m, _ in m.previous(); return .success }
        add(c.changePlaybackPositionCommand) { m, e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            m.seek(e.positionTime); return .success
        }
        // A18 有声书 / 播客：锁屏 / CarPlay 改倍速
        c.changePlaybackRateCommand.supportedPlaybackRates = [0.75, 1.0, 1.25, 1.5, 2.0]
        add(c.changePlaybackRateCommand) { m, e in
            guard m.spokenSkip != nil, let e = e as? MPChangePlaybackRateCommandEvent else { return .noActionableNowPlayingItem }
            m.setBookRate(e.playbackRate); return .success
        }
        // A18 有声书 / 播客：锁屏 ±15 秒
        add(c.skipForwardCommand) { m, e in
            guard m.spokenSkip != nil else { return .noActionableNowPlayingItem }
            m.seek(m.elapsed + ((e as? MPSkipIntervalCommandEvent)?.interval ?? 15)); return .success
        }
        add(c.skipBackwardCommand) { m, e in
            guard m.spokenSkip != nil else { return .noActionableNowPlayingItem }
            m.seek(max(0, m.elapsed - ((e as? MPSkipIntervalCommandEvent)?.interval ?? 15))); return .success
        }
    }

    private func updateNowPlaying() {
        // A2 只有自己是（或没人是）当前播放者时才写锁屏，不覆盖视频 / 朗读
        guard PlaybackFocus.shared.allows(.music) else { return }
        let center = MPNowPlayingInfoCenter.default()
        guard let t = current else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped   // 724 无当前项明确 stopped，不留旧状态
            return
        }
        // 724 播客：标题=单集、艺人/专辑=节目名、封面单集图退节目图、时长退单集时长
        let pod724 = PodcastStore.shared.episode(for: t)
        let cover724: String? = t.cover ?? pod724?.episode.image ?? pod724?.show.artwork
        let dur724: Double = duration > 0 ? duration : (pod724?.episode.duration ?? t.duration ?? 0)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: pod724?.episode.title ?? t.title,
            MPMediaItemPropertyArtist: pod724?.show.title ?? t.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: playing && !loading ? Double(effRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(effRate),
            MPNowPlayingInfoPropertyMediaType: (t.isMV914 ? MPNowPlayingInfoMediaType.video : MPNowPlayingInfoMediaType.audio).rawValue,
        ]
        if pod724 != nil { info[MPMediaItemPropertyGenre] = "Podcast" }
        if RadioStore.isRadio(t) {                         // A11
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = nil
            if let n = radioNowTitle, !n.isEmpty { info[MPMediaItemPropertyTitle] = n; info[MPMediaItemPropertyArtist] = t.title }
        }
        let album724: String = pod724?.show.title ?? (t.isMV914 ? "" : t.album)   // 973 MV 锁屏不显假专辑「MV」
        if !album724.isEmpty { info[MPMediaItemPropertyAlbumTitle] = album724 }
        if dur724 > 0 { info[MPMediaItemPropertyPlaybackDuration] = dur724 }
        if let img = MusicCoverCache.image(cover724) {
            info[MPMediaItemPropertyArtwork] = MusicCoverCache.artwork(img)
        } else if let c = cover724, c.hasPrefix("http"), let u = URL(string: c) {
            let id = t.id
            Task { @MainActor in
                if await MusicCoverCache.load(u) != nil, self.current?.id == id { self.updateNowPlaying() }
            }
        }
        center.nowPlayingInfo = info
        // 724 根因修复：此前从未设 playbackState，投放/锁屏系统面板把当前项当「未在播放」
        // （无封面无进度）；playing/paused 明确上报，暂停也保留标题封面进度。
        center.playbackState = playing && !loading ? .playing : .paused
    }
}

/// 973 MV PiP 委托：只报 PiP 活跃/停止，暂停同步走 AV timeControlStatus 观察。
/// MusicPlayer 不是 NSObject，委托单独成类防重名带 973。
final class PiPDelegate973: NSObject, AVPictureInPictureControllerDelegate {
    var onActive973: (@MainActor (Bool) -> Void)?
    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onActive973?(true) } }
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onActive973?(false) } }
    }
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onActive973?(false) } }
    }
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }
}

/// Covers: local files (Covers dir) and Emby / Jellyfin URLs, kept in memory once loaded.
enum MusicCoverCache {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(_ cover: String?) -> UIImage? {
        guard let c = cover, !c.isEmpty else { return nil }
        if let i = cache.object(forKey: c as NSString) { return i }
        guard !c.hasPrefix("http") else { return nil }
        // 1.23.279 电台没台标：锁屏用同一张柔和渐变台标图
        if RadioArtImage.isKey(c) {
            guard let r = RadioArtImage.render(c, pixel: 400) else { return nil }
            cache.setObject(r, forKey: c as NSString)
            return r
        }
        if bad.contains(c) { return nil }
        guard let i = UIImage(contentsOfFile: MusicStore.coverURL(c).path) else { return nil }
        // 1.23.65：标签里读坏的封面（解出来是雪花噪点）当作没有封面
        if looksLikeNoise(i) { bad.insert(c); return nil }
        cache.setObject(i, forKey: c as NSString)
        return i
    }
    nonisolated(unsafe) private static var bad: Set<String> = []

    /// 1.23.252 补 只查内存（不读文件），专辑页大图先用格子已经拿到的那一份
    static func memory(_ cover: String?) -> UIImage? {
        guard let c = cover, !c.isEmpty else { return nil }
        return cache.object(forKey: c as NSString)
    }

    /// 取图中间 32×32 原始像素（不缩放）看相邻像素的平均亮度差：照片 / 插画一般 < 20，随机噪点 > 70
    static func looksLikeNoise(_ img: UIImage) -> Bool {
        guard let cg = img.cgImage else { return false }
        let n = 32
        guard cg.width >= n * 2, cg.height >= n * 2,
              let crop = cg.cropping(to: CGRect(x: (cg.width - n) / 2, y: (cg.height - n) / 2, width: n, height: n)) else { return false }
        var px = [UInt8](repeating: 0, count: n * n)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return false }
        var sum = 0, cnt = 0
        for y in 0..<n {
            for x in 0..<n {
                let v = Int(px[y * n + x])
                if x > 0 { sum += abs(v - Int(px[y * n + x - 1])); cnt += 1 }
                if y > 0 { sum += abs(v - Int(px[(y - 1) * n + x])); cnt += 1 }
            }
        }
        return cnt > 0 && sum / cnt > 60
    }

    /// Built outside the main actor: the lock screen asks for the image on a background queue.
    static func artwork(_ img: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: img.size) { _ in img }
    }

    static func load(_ u: URL) async -> UIImage? {
        if let i = cache.object(forKey: u.absoluteString as NSString) { return i }
        guard let (d, _) = try? await URLSession.shared.data(from: u), let i = UIImage(data: d) else { return nil }
        cache.setObject(i, forKey: u.absoluteString as NSString)
        return i
    }
}

// MARK: - 音质设置：ReplayGain、淡入淡出（只存本机）

enum MusicAudioPrefs {
    enum RG: String, CaseIterable, Identifiable {
        case track, album, off
        var id: String { rawValue }
        var title: String {
            switch self {
            case .track: return "按曲目"
            case .album: return "按专辑"
            case .off: return "关闭"
            }
        }
        var mpv: String { self == .off ? "no" : rawValue }
        var vlc: String { self == .off ? "none" : rawValue }
    }

    static var rgMode: RG {
        get { RG(rawValue: UserDefaults.standard.string(forKey: "music.replayGain") ?? "") ?? .track }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "music.replayGain") }
    }
    /// 秒；0 = 关闭
    static var fade: Double {
        get { UserDefaults.standard.double(forKey: "music.fade") }
        set { UserDefaults.standard.set(newValue, forKey: "music.fade") }
    }

    /// 线性增益（标签里没有就是 1）；有峰值时不让它削波
    static func gain(_ t: MusicTrack) -> Double {
        let db: Double?, peak: Double?
        switch rgMode {
        case .off: return 1
        case .track: db = t.rgTrack ?? t.rgAlbum; peak = t.rgTrack != nil ? t.rgTrackPeak : t.rgAlbumPeak
        case .album: db = t.rgAlbum ?? t.rgTrack; peak = t.rgAlbum != nil ? t.rgAlbumPeak : t.rgTrackPeak
        }
        guard let db else { return 1 }
        var g = pow(10, db / 20)
        if let peak, peak > 0 { g = min(g, 1 / peak) }
        return g
    }
}


/// A11 电台元数据：AVPlayerItemMetadataOutput 推送的 ICY StreamTitle / HLS timed metadata
final class RadioMetaReader: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    private var output: AVPlayerItemMetadataOutput?
    @MainActor func attach(_ item: AVPlayerItem) {
        let o = AVPlayerItemMetadataOutput(identifiers: nil)
        o.setDelegate(self, queue: .main)
        item.add(o)
        output = o
    }
    func metadataOutput(_ output: AVPlayerItemMetadataOutput, didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup], from track: AVPlayerItemTrack?) {
        let items = groups.flatMap(\.items)
        let title = items.first(where: { $0.identifier == .icyMetadataStreamTitle })?.stringValue
            ?? items.first(where: { $0.commonKey == .commonKeyTitle })?.stringValue
        guard let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return }
        MainActor.assumeIsolated { MusicPlayer.shared.setRadioTitle(t) }
    }
}

/// 748 MTAudioProcessingTap 桥：AVPlayer 系统解码的 PCM 只读拷贝喂 FluidAudioAnalyzer。
/// process 在音频线程跑：采样关（播放页不可见/后台）直接返回；非 Float32 格式不喂（不造数据）；
/// 复用一块预分配 buffer，ingest 同步读完才返回，单 tap 线程内安全。
private final class FluidTap748: @unchecked Sendable {
    let analyzer: FluidAudioAnalyzer
    var format: AVAudioFormat?
    var buffer: AVAudioPCMBuffer?

    init(analyzer: FluidAudioAnalyzer) { self.analyzer = analyzer }

    static func make(analyzer: FluidAudioAnalyzer) -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(FluidTap748(analyzer: analyzer)).toOpaque(),
            init: { _, clientInfo, tapStorageOut in tapStorageOut.pointee = clientInfo },
            finalize: { tap in
                Unmanaged<FluidTap748>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, processingFormat in
                let ctx = Unmanaged<FluidTap748>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                var asbd = processingFormat.pointee
                ctx.format = AVAudioFormat(streamDescription: &asbd)
                ctx.buffer = nil
            },
            unprepare: { _ in },
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, _ in
                numberFramesOut.pointee = numberFrames
                guard SpectrumStore.isSamplingEnabled, numberFrames > 0 else { return }
                let ctx = Unmanaged<FluidTap748>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                guard let format = ctx.format, format.commonFormat == .pcmFormatFloat32 else { return }
                if ctx.buffer == nil || ctx.buffer!.frameCapacity < AVAudioFrameCount(numberFrames)
                    || !ctx.buffer!.format.isEqual(format) {
                    ctx.buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(numberFrames))
                }
                guard let buffer = ctx.buffer else { return }
                let src = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                let dst = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
                guard src.count == dst.count else { return }
                for i in 0..<src.count {
                    guard let s = src[i].mData, let d = dst[i].mData else { return }
                    // dst 的 mDataByteSize 上一轮被改小过，按容量重算（Float32 × 本 buffer 声道数）
                    let capacityBytes = Int(buffer.frameCapacity) * 4 * Int(src[i].mNumberChannels)
                    let bytes = min(Int(src[i].mDataByteSize), capacityBytes)
                    memcpy(d, s, bytes)
                    dst[i].mDataByteSize = UInt32(bytes)
                    dst[i].mNumberChannels = src[i].mNumberChannels
                }
                buffer.frameLength = AVAudioFrameCount(numberFrames)
                ctx.analyzer.ingest(buffer)
            })
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                                kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        guard status == noErr else {
            Unmanaged<FluidTap748>.fromOpaque(callbacks.clientInfo!).release()
            return nil
        }
        return tap
    }
}
