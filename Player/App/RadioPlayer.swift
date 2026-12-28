import SwiftUI
import Combine

// MARK: - 电台播放页宿主（860 按用户 RadioNowPlayingView 完整版整换 852，功能真接）
// 调台范围 = 收藏列表（无收藏用当前台单台、表盘旋钮照显不可拖；当前台不在
// 收藏时置于列表首位，保证页面显示正在放的台、旋钮可转进收藏）。频率
// RadioFreq 从台名解析，读不出 nil 表盘按列表位置落点不造假（878）。
// 播放走 RadioPlay/MusicPlayer 原链路，
// 收藏 RadioStore，睡眠 RadioSleepSheet，⋯ 底部弹窗 RadioPlayerSheet556，
// 分享系统面板（shareURL851 校验），已收听 RadioListenClock 真实累计。
// 旧 852 元素按新版删除：电平柱、音量细轨（含系统音量写入/同步）、
// 选台列表钮与列表页、线路耗时测速、节目/详情行。字号锁定在新页内挂。
// 938 全修（只动本文件+RadioNowPlayingView，不动 MusicPlayer 引擎）：
// 常驻监督 RadioSupervisor938——连上后断流 stall 监听重连、MPV/VLC 失败
// 退避重连、加载看门狗按次重置（每台/每次重连重新计时）、仅 Wi-Fi 时
// resume/重连/锁屏切台拦截、暂停不触发重连不写假播放、已收听扣除
// 加载/缓冲、睡眠剩余暂停冻结。收藏后调台序稳定旋钮不跳位；预览远台
// 台标按需载；睡眠 sheet 呈现防竞态。引擎缺口见监督注释（AV stall 通知、
// 引擎内看门狗、锁屏命令源头拦截需改 MusicPlayer，未动）。

// MARK: - 938 电台播放监督（常驻：播放页开过一次后，关页/锁屏也继续守）

/// 守当前电台一条链：断流 stall、引擎失败、加载挂死都退避重连（上限 6 次，
/// 稳定出声 20 秒清零）；仅 Wi-Fi 开启时 resume/自动重连/锁屏切台一律拦。
/// 引擎缺口（本文件补不了、未动 MusicPlayer）：①AVPlayerItemPlaybackStalled
/// 通知引擎没监听，这里靠 elapsed 冻结 15 秒判定（缓冲 6 秒先显「缓冲中」）；
/// ②引擎 45 秒加载看门狗不按次重置（loading 连续跨尝试不归零、退避期也
/// 计时），这里的看门狗按台/重连次数/尝试次数重新计时并先于引擎触发，
/// 但 retryCurrent933 会清引擎重连计数，引擎退避节奏被重置。
/// 941：监督在 App 启动即启动、首次起播 loadRadio 也兜底启动（不再只等
/// 播放页打开）；仅 Wi-Fi 在 MusicPlayer 源头统一拦（resume/loadRadio/
/// retryCurrent933/next/previous/reconnectRadio），这里的事后拦截只作兜底。
@MainActor
final class RadioSupervisor938: ObservableObject {
    static let shared = RadioSupervisor938()

    @Published private(set) var stalled938 = false       // 断流缓冲中（LIVE 不亮）
    @Published private(set) var hostError938: String?    // 监督终局错误/仅 Wi-Fi 拦截说明
    @Published private(set) var attempts938 = 0          // 本轮已自动重连次数
    @Published private(set) var pendingRetry938 = false  // 失败退避等待重连中

    /// 已收听修正：加载/缓冲/重连期间 RadioListenClock 也在计，这里累计扣除
    private(set) var notListened938: TimeInterval = 0
    /// 睡眠剩余冻结时刻：暂停时定格，剩余 = sleepAt - freeze（不走表）
    private(set) var sleepFreeze938: Date?

    private var started938 = false
    private var intent938 = false            // 用户播放意图（暂停/睡眠到点 = false，不重连）
    private var lastStationId938: UUID?
    private var lastPlaying938 = false
    private var lastElapsed938: Double = 0
    private var lastProgressAt938: Date?
    private var progressSince938: Date?
    private var seenProgress938 = false      // 本次连接 elapsed 真推进过才判 stall
    private var loadingKey938 = ""
    private var loadingSince938: Date?
    private var retryAt938: Date?
    private var lastTick938 = Date()
    private var lastSleepAt938: Date?
    private var suppressUntil938 = Date.distantPast   // 自己发起的播放不误拦
    private var wifiToastAt938 = Date.distantPast
    private var bag938: AnyCancellable?
    private var obsStation938: UUID?
    private var obsPlaying938 = false

    private init() {}

    static var wifiBlocked938: Bool {
        RadioStore.shared.prefs.wifiOnly && !RadioNet.shared.onWiFi
    }
    static let wifiMessage938 = "已开启仅 Wi-Fi 播放，当前不是 Wi-Fi"

    func start938() {
        guard !started938 else { return }
        started938 = true
        let player = MusicPlayer.shared
        let cur: RadioStation? = RadioStore.shared.station(for: player.current)
        lastStationId938 = cur?.id
        lastPlaying938 = player.playing
        intent938 = cur != nil && player.playing
        lastElapsed938 = player.elapsed
        lastSleepAt938 = player.sleepAt
        if !player.playing, player.sleepAt != nil { sleepFreeze938 = Date() }
        lastTick938 = Date()
        obsStation938 = cur?.id
        obsPlaying938 = player.playing
        // 938 状态变化即时观察：锁屏切台/resume 不等 2 秒 tick 就拦截，
        // 暂停时刻也即时冻结睡眠剩余
        bag938 = player.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.observe938() }
        Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.tick938()
            }
        }
    }

    /// 手动起播/切台/重试：新一轮意图，重连计数与看门狗归零
    func noteManualPlay938() {
        intent938 = true
        attempts938 = 0
        pendingRetry938 = false
        retryAt938 = nil
        hostError938 = nil
        stalled938 = false
        seenProgress938 = false
        lastProgressAt938 = nil
        progressSince938 = nil
        loadingKey938 = ""
        loadingSince938 = nil
        suppressUntil938 = Date().addingTimeInterval(3)
    }

    /// 切到新台：已收听修正归零（同台 resume 不调用，不把加载时长加回去）
    func resetListened938() { notListened938 = 0 }

    /// 手动暂停：意图熄灭，取消待重连，暂停不写假播放/不触发重连
    func notePause938() {
        intent938 = false
        pendingRetry938 = false
        retryAt938 = nil
        stalled938 = false
        loadingKey938 = ""
        loadingSince938 = nil
    }

    private func observe938() {
        let player = MusicPlayer.shared
        let cur: RadioStation? = RadioStore.shared.station(for: player.current)
        let changed938: Bool = obsStation938 != nil && cur != nil && obsStation938 != cur?.id
        let resumed938: Bool = player.playing && !obsPlaying938
        if !player.playing, obsPlaying938, player.sleepAt != nil {
            sleepFreeze938 = Date()
        }
        if let cur, Self.wifiBlocked938, player.playing,
           Date() > suppressUntil938, changed938 || (resumed938 && !intent938) {
            interceptWifi938(player)
            lastStationId938 = cur.id
        }
        obsStation938 = cur?.id
        obsPlaying938 = player.playing
    }

    private func tick938() {
        let player = MusicPlayer.shared
        let now = Date()
        let dt: TimeInterval = min(max(now.timeIntervalSince(lastTick938), 0), 5)
        lastTick938 = now

        // 睡眠冻结维护：暂停期间设定睡眠，剩余从设定时刻起算不走表
        if player.sleepAt != lastSleepAt938 {
            if player.sleepAt != nil && !player.playing { sleepFreeze938 = now }
            if player.sleepAt == nil { sleepFreeze938 = nil }
            lastSleepAt938 = player.sleepAt
        }
        if player.playing { sleepFreeze938 = nil }

        guard let cur = RadioStore.shared.station(for: player.current) else {
            lastStationId938 = nil
            lastPlaying938 = player.playing
            if stalled938 { stalled938 = false }
            if pendingRetry938 { pendingRetry938 = false; retryAt938 = nil }
            return
        }

        let stationChanged938: Bool = lastStationId938 != nil && lastStationId938 != cur.id
        if stationChanged938 {
            attempts938 = 0
            pendingRetry938 = false
            retryAt938 = nil
            hostError938 = nil
            stalled938 = false
            seenProgress938 = false
            lastProgressAt938 = nil
            progressSince938 = nil
            loadingKey938 = ""
            loadingSince938 = nil
            notListened938 = 0
            intent938 = player.playing
        }

        // 仅 Wi-Fi 拦截：锁屏/耳机 resume 与切台（状态变化事后拦，见类注释③）
        let resumed938: Bool = player.playing && !lastPlaying938
        if Self.wifiBlocked938, player.playing, now > suppressUntil938,
           stationChanged938 || (resumed938 && !intent938) {
            interceptWifi938(player)
            lastStationId938 = cur.id
            lastPlaying938 = player.playing
            lastElapsed938 = player.elapsed
            return
        }
        if resumed938 { intent938 = true }

        // 暂停转变：无错误 = 用户/睡眠暂停，意图熄灭；带错误 = 引擎失败，保留意图重连
        if !player.playing, lastPlaying938 {
            if player.error == nil {
                intent938 = false
                pendingRetry938 = false
                retryAt938 = nil
                stalled938 = false
            }
            if player.sleepAt != nil { sleepFreeze938 = now }
        }

        // 已收听修正：加载/缓冲/重连不算收听（暂停时钟本就不计）
        if player.playing,
           player.loading || player.error != nil || player.radioReconnect933 > 0 || stalled938 {
            notListened938 += dt
        }

        // 出声进度心跳：elapsed 真推进才算连上
        let elapsed: Double = player.elapsed
        let delta: Double = elapsed - lastElapsed938
        lastElapsed938 = elapsed
        let progressing938: Bool = player.playing && !player.loading && player.error == nil
            && delta > 0.3 && delta < 10
        if progressing938 {
            seenProgress938 = true
            lastProgressAt938 = now
            if progressSince938 == nil { progressSince938 = now }
            if stalled938 { stalled938 = false }
            if hostError938 != nil { hostError938 = nil }   // 真出声了旧错误/拦截说明撤下
            // 稳定出声 20 秒：本轮重连计数清零（短暂出声又断不重置退避）
            if let since = progressSince938, now.timeIntervalSince(since) >= 20, attempts938 > 0 {
                attempts938 = 0
                hostError938 = nil
            }
        } else if player.playing, !player.loading, player.error == nil {
            if let lp = lastProgressAt938, now.timeIntervalSince(lp) > 4 {
                progressSince938 = nil
            }
            // 连上后断流 stall：冻结 6 秒显缓冲中，15 秒自动重连
            if intent938, seenProgress938, let lp = lastProgressAt938 {
                let frozen: TimeInterval = now.timeIntervalSince(lp)
                if frozen >= 6, !stalled938 { stalled938 = true }
                if frozen >= 15 {
                    reconnect938(player)
                    lastStationId938 = cur.id
                    lastPlaying938 = player.playing
                    return
                }
            }
        }

        // MPV/VLC 失败（引擎直接报错停播、不重连）：退避自动重连
        if let err = player.error, intent938, !player.playing {
            if err.contains("地址无效") {
                intent938 = false   // 地址本身无效，重连多少次都一样
            } else if retryAt938 == nil, !pendingRetry938 {
                if attempts938 >= 6 {
                    hostError938 = "电台连不上，稍后再试（已重连 \(attempts938) 次）"
                    intent938 = false
                } else {
                    pendingRetry938 = true
                    let delay: Double = min(30, pow(2, Double(attempts938 + 1)))
                    retryAt938 = now.addingTimeInterval(delay)
                }
            }
            if pendingRetry938, let at = retryAt938, now >= at {
                reconnect938(player)
                lastStationId938 = cur.id
                lastPlaying938 = player.playing
                return
            }
        }

        // 加载看门狗按次重置：台/引擎重连次数/监督尝试任一变化重新计时
        if player.playing, player.loading, intent938 {
            let key: String = "\(cur.id.uuidString)|\(player.radioReconnect933)|\(attempts938)"
            if key != loadingKey938 {
                loadingKey938 = key
                loadingSince938 = now
            }
            // 引擎退避重连中含等待期，给 40 秒；首连 35 秒（引擎 45 秒兜底在后）
            let limit: TimeInterval = player.radioReconnect933 > 0 ? 40 : 35
            if let since = loadingSince938, now.timeIntervalSince(since) >= limit {
                reconnect938(player)
                lastStationId938 = cur.id
                lastPlaying938 = player.playing
                return
            }
        } else {
            loadingKey938 = ""
            loadingSince938 = nil
        }

        lastStationId938 = cur.id
        lastPlaying938 = player.playing
    }

    private func reconnect938(_ player: MusicPlayer) {
        if Self.wifiBlocked938 {
            interceptWifi938(player)
            return
        }
        guard attempts938 < 6 else {
            hostError938 = "电台连不上，稍后再试（已重连 \(attempts938) 次）"
            intent938 = false
            pendingRetry938 = false
            retryAt938 = nil
            stalled938 = false
            if player.playing { player.pause() }   // 终局停转圈，错误行可点重试
            return
        }
        attempts938 += 1
        pendingRetry938 = false
        retryAt938 = nil
        stalled938 = false
        hostError938 = nil
        seenProgress938 = false
        lastProgressAt938 = nil
        progressSince938 = nil
        loadingKey938 = ""
        loadingSince938 = nil
        intent938 = true
        suppressUntil938 = Date().addingTimeInterval(3)
        player.retryCurrent933()
    }

    /// 941 MusicPlayer 源头拦截仅 Wi-Fi 时调用：熄意图防重连循环、错误行明说、toast 节流
    func noteWifiBlocked941() {
        start938()
        intent938 = false
        pendingRetry938 = false
        retryAt938 = nil
        stalled938 = false
        hostError938 = Self.wifiMessage938
        if Date().timeIntervalSince(wifiToastAt938) > 10 {
            wifiToastAt938 = Date()
            RadioToast.shared.show(Self.wifiMessage938)
        }
    }

    private func interceptWifi938(_ player: MusicPlayer) {
        intent938 = false
        pendingRetry938 = false
        retryAt938 = nil
        stalled938 = false
        hostError938 = Self.wifiMessage938
        if player.playing { player.pause() }
        if Date().timeIntervalSince(wifiToastAt938) > 10 {
            wifiToastAt938 = Date()
            RadioToast.shared.show(Self.wifiMessage938)
        }
    }
}

// MARK: - 播放页宿主

struct RadioPlayerView: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var supervisor938 = RadioSupervisor938.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showSleep = false
    @State private var menuStation860: RadioStation?   // ⋯ 弹窗作用台（可为预览台）
    @State private var share860: ShareItem860?
    @State private var tuneIndex860 = 0
    @State private var art860: [UUID: UIImage] = [:]
    @State private var tuningOrder938: [UUID] = []     // 938 本页调台序稳定，收藏不跳位
    @State private var previewId938: UUID?             // 938 预览台（按需载台标）
    @State private var failedArt938: Set<UUID> = []
    @State private var sleepTask938: Task<Void, Never>?

    /// 正在放的台；没放就显示首页电台 / 第一个
    private var station: RadioStation? { RadioAccent.station }

    /// 调台列表原始口径：收藏（按收藏先后）；无收藏 = 当前台单台；
    /// 当前台不在收藏时置首位
    private var derivedTuning938: [RadioStation] {
        let favs: [RadioStation] = radio.favs.compactMap { id in
            radio.stations.first { $0.id == id }
        }
        guard let s = station else { return favs }
        if favs.isEmpty { return [s] }
        if favs.contains(where: { $0.id == s.id }) { return favs }
        return [s] + favs
    }

    /// 938 本页内调台序固定：收藏/取消收藏不重排，旋钮与预览台不跳位；
    /// 新收藏（外部同步等）只追加到尾，删台才移除；重开页面按收藏序刷新
    private var tuning860: [RadioStation] {
        if tuningOrder938.isEmpty { return derivedTuning938 }
        return tuningOrder938.compactMap { id in radio.stations.first { $0.id == id } }
    }

    var body: some View {
        ZStack {
            if let s = station {
                page860(s)
                if let m = menuStation860 {
                    // 938 睡眠剩余每秒刷新真值（原打开弹窗定格）
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        RadioPlayerSheet556(station: m, fav: radio.isFav(m.id),
                                            sleepValue: sleepValue556(now: ctx.date),
                                            onSleep: { requestSleep938(fromMenu: true) },
                                            onFav: {
                                                let fav: Bool = radio.isFav(m.id)
                                                radio.toggleFav(m.id)
                                                RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(m.name)")
                                                menuStation860 = nil
                                            },
                                            onClose: { menuStation860 = nil })
                    }
                }
            } else {
                // 661 空状态出口：返回钮（fullScreenCover 无系统关闭是死路）
                VStack(spacing: 14) {
                    Image(systemName: "radio").font(.system(size: 40)).foregroundStyle(Color.white.opacity(0.65))
                    Text("还没有电台").foregroundStyle(Color.white.opacity(0.65))
                    Button("返回") { dismiss() }.glassButton(prominent: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.08, green: 0.05, blue: 0.03).ignoresSafeArea())
            }
        }
        .sheet(isPresented: $showSleep) { RadioSleepSheet() }
        .sheet(item: $share860) { item in
            ActivityShare860(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .radioToastHost()
        .scanCapsule933(bottom: 90)   // 933 播放页也看得见后台进度
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(.large)
        .onAppear {
            RadioListenClock.shared.start()
            supervisor938.start938()
            if tuningOrder938.isEmpty {
                tuningOrder938 = derivedTuning938.map(\.id)
            }
            syncIndex860()
        }
        .onDisappear {
            art860 = [:]   // 875 台标预载离页释放，不常驻全量
            sleepTask938?.cancel()
            sleepTask938 = nil
        }
        .task(id: station?.id) {
            ensureInOrder938(station?.id)
            syncIndex860()
        }
        .onChange(of: radio.favs) { _, favs in
            // 938 只追加新收藏到尾，不重排不移除，旋钮/预览不跳位
            if tuningOrder938.isEmpty {
                tuningOrder938 = derivedTuning938.map(\.id)
            } else {
                for id in favs where !tuningOrder938.contains(id) {
                    tuningOrder938.append(id)
                }
            }
        }
        .onChange(of: radio.stations.map(\.id)) { _, ids in
            tuningOrder938 = tuningOrder938.filter { ids.contains($0) }
            ensureInOrder938(station?.id)
            syncIndex860()
        }
        .task(id: "\(tuning860.map(\.id))|\(tuneIndex860)|\(previewId938?.uuidString ?? "-")") {
            await loadArt860()
        }
    }

    private func ensureInOrder938(_ id: UUID?) {
        guard let id, !tuningOrder938.isEmpty, !tuningOrder938.contains(id) else { return }
        tuningOrder938.append(id)
    }

    /// 938 睡眠 sheet 呈现防竞态：关菜单后延时呈现，期间开菜单/分享/离页
    /// 都取消；分享 sheet 在场不叠加（原 asyncAfter 无条件置 true 会撞车）
    private func requestSleep938(fromMenu: Bool) {
        sleepTask938?.cancel()
        sleepTask938 = nil
        guard share860 == nil, !showSleep else { return }
        _ = fromMenu
        if menuStation860 != nil {
            menuStation860 = nil
            sleepTask938 = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled, share860 == nil, menuStation860 == nil else { return }
                showSleep = true
            }
        } else {
            showSleep = true
        }
    }

    // MARK: 新播放页（真实数据喂入）

    private func page860(_ s: RadioStation) -> some View {
        let live: Bool = radio.station(for: player.current)?.id == s.id
        let list: [RadioStation] = tuning860
        let reconnectDisplay938: Int = live
            ? max(player.radioReconnect933,
                  (supervisor938.pendingRetry938 || player.loading) ? supervisor938.attempts938 : 0)
            : 0
        return RadioNowPlayingView(
            stations: list.map(playerStation860),
            currentIndex: $tuneIndex860,
            listLabel860: list.count <= 1 ? "电台" : "收藏",
            listenedText860: { now in
                // 938 已收听扣除加载/缓冲/重连，暂停本就不计
                let raw: TimeInterval = RadioListenClock.shared.elapsed(now)
                let fixed: TimeInterval = live ? raw - supervisor938.notListened938 : raw
                return RadioListenClock.text(max(fixed, 0))
            },
            isPlaying: Binding(
                get: { live && player.playing },
                set: { want in
                    if want {
                        // 938 仅 Wi-Fi：resume/重试/起播都拦
                        if RadioSupervisor938.wifiBlocked938 {
                            RadioToast.shared.show(RadioSupervisor938.wifiMessage938)
                            return
                        }
                        supervisor938.noteManualPlay938()
                        if live { player.resume() }
                        else {
                            supervisor938.resetListened938()
                            if let msg = RadioPlay.play(s) {
                                RadioToast.shared.show(msg)
                                if !player.playing { supervisor938.notePause938() }
                            }
                        }
                    } else {
                        supervisor938.notePause938()
                        if live && player.playing { player.pause() }
                    }
                }),
            // 938 加载中点暂停不卡转圈：暂停态不报 loading（引擎 loading 残留由宿主遮）
            isLoading860: live && player.loading && player.playing,
            errorText933: live ? (supervisor938.hostError938 ?? player.error) : nil,
            reconnect933: reconnectDisplay938,
            onRetry933: {
                if RadioSupervisor938.wifiBlocked938 {
                    RadioToast.shared.show(RadioSupervisor938.wifiMessage938)
                    return
                }
                supervisor938.noteManualPlay938()
                player.retryCurrent933()
            },
            isLiveStation938: live,
            isStalled938: live && supervisor938.stalled938,
            sleepEnd938: player.sleepAt,
            sleepFreeze938: player.playing ? nil : supervisor938.sleepFreeze938,
            sleepChapterEnd938: player.sleepChapterEnd,
            onPreview938: { ps in
                previewId938 = ps.flatMap { UUID(uuidString: $0.id) }
            },
            isFavorite860: { ps in
                guard let id = UUID(uuidString: ps.id) else { return false }
                return radio.isFav(id)
            },
            onToggleFavorite860: { ps in
                guard let st = station860(ps) else { return }
                let fav: Bool = radio.isFav(st.id)
                radio.toggleFav(st.id)
                RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(st.name)")
            },
            onTune: { ps in
                guard let st = station860(ps) else { return }
                if RadioSupervisor938.wifiBlocked938 {
                    RadioToast.shared.show(RadioSupervisor938.wifiMessage938)
                    syncIndex860()   // 切台被拦：旋钮/页面回当前台
                    return
                }
                supervisor938.noteManualPlay938()
                supervisor938.resetListened938()
                if let msg = RadioPlay.play(st) {
                    RadioToast.shared.show(msg)
                    syncIndex860()
                    if !player.playing { supervisor938.notePause938() }
                }
            },
            onSleepTimer: { requestSleep938(fromMenu: false) },
            onShare: { ps in
                sleepTask938?.cancel()   // 938 分享与睡眠 sheet 不撞车
                sleepTask938 = nil
                guard !showSleep, let st = station860(ps) else { return }
                if let u = st.shareURL851 {
                    share860 = ShareItem860(url: u)
                } else {
                    RadioToast.shared.show("这个台的地址无效，无法分享")
                }
            },
            onMore: { ps in
                sleepTask938?.cancel()
                sleepTask938 = nil
                guard !showSleep, share860 == nil, let st = station860(ps) else { return }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    menuStation860 = st
                }
            },
            onDismissDrag860: {
                sleepTask938?.cancel()
                sleepTask938 = nil
                dismiss()
            }
        )
    }

    private func playerStation860(_ s: RadioStation) -> RadioPlayerStation {
        RadioPlayerStation(
            id: s.id.uuidString,
            name: s.name,
            frequencyMHz: RadioFreq.value(s.name),
            region: s.group ?? RadioCategory.of(s),
            artwork: art860[s.id].map { Image(uiImage: $0) },
            accent860: RadioArt.color(s),
            initial860: RadioArt.initial(s.name),
            hasLogo938: !(s.logo ?? "").isEmpty,
            artFailed938: failedArt938.contains(s.id)
        )
    }

    private func station860(_ ps: RadioPlayerStation) -> RadioStation? {
        guard let id = UUID(uuidString: ps.id) else { return nil }
        return radio.stations.first { $0.id == id }
    }

    /// 当前台在调台列表中的位置（换台后同步旋钮与页面；收藏变化不调用，不跳位）
    private func syncIndex860() {
        guard let s = station,
              let i = tuning860.firstIndex(where: { $0.id == s.id }) else { return }
        if tuneIndex860 != i { tuneIndex860 = i }
    }

    /// 调台台标懒载 + 875 释放：当前/预览台 ±2（938 预览远台也按需载，
    /// 不再远台只显占位）；窗口外旧图剔除，载失败记下不永远「加载中」
    private func loadArt860() async {
        let list = tuning860
        guard !list.isEmpty else { art860 = [:]; return }
        let previewIndex938: Int? = previewId938.flatMap { pid in
            list.firstIndex { $0.id == pid }
        }
        let center: Int = min(max(previewIndex938 ?? tuneIndex860, 0), list.count - 1)
        let currentIdx938: Int = min(max(tuneIndex860, 0), list.count - 1)
        var keep938: Set<UUID> = []
        for i in list.indices where abs(i - center) <= 3 || i == currentIdx938 {
            keep938.insert(list[i].id)
        }
        art860 = art860.filter { keep938.contains($0.key) }
        for i in max(0, center - 2)...min(list.count - 1, center + 2) where list.indices.contains(i) {
            let s = list[i]
            guard art860[s.id] == nil, !failedArt938.contains(s.id),
                  let logo = s.logo, !logo.isEmpty else { continue }
            if let img = await ArtworkManager.shared.image(logo, .hero) {
                if !Task.isCancelled {
                    art860[s.id] = img
                    failedArt938.remove(s.id)
                }
            } else if !Task.isCancelled {
                failedArt938.insert(s.id)
            }
        }
    }

    /// 睡眠定时剩余真值（弹窗行右值；暂停冻结不走表；没开为空）
    private func sleepValue556(now: Date) -> String {
        if let end = player.sleepAt {
            let base: Date = player.playing ? now : (supervisor938.sleepFreeze938 ?? now)
            return "剩 " + RadioListenClock.text(max(end.timeIntervalSince(base), 0))
        }
        if player.sleepChapterEnd { return "播完停" }
        return ""
    }
}

private struct ShareItem860: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct ActivityShare860: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
