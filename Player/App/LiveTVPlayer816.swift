import SwiftUI
import AVFoundation
import Combine
import MediaPlayer
import AVKit
import UserNotifications

// 816 IPTV 播放页（设计图口径）：16:9 直播画面 + 频道/节目信息 +
// 上下频道 + 收藏/节目单/线路。真播走系统 AVPlayer（HLS/MP4 等），
// RTSP/UDP 等系统不支持的流明说，不做假钮。独立播放状态，不碰
// 影视 PlayerController / 音乐 MusicPlayer，只经 PlaybackFocus 让位。

struct LivePlayer816: View {
    let channelID: String
    let listIDs: [String]
    @ObservedObject private var store = IPTVStore.shared   // 839 播放页走 IPTVStore 门面（数据同 LiveTVStore816）
    @ObservedObject private var probe839 = StreamProbe.shared
    @State private var fullScreen839 = false
    @State private var reminders839: Set<String> = []
    @State private var reminderNote851: String? = nil   // 851 提醒失败原因提示
    @AppStorage("av.pip") private var pipEnabled851 = true   // 851 直播 PiP 跟随画中画设置
    @StateObject private var engine = LiveEngine816()
    @State private var currentID: String = ""
    @State private var lineIndex = 0
    @State private var snapshot818: LiveChannel816? = nil   // 818 播放中频道被刷新/删除时保留快照，不成孤儿
    @State private var resumeOnReturn818 = false            // 818 切 tab 离开时在播，回来自动重播
    @State private var tick818 = Date()                     // 818 节目进度每分钟推进
    @Environment(\.dismiss) private var dismiss

    private var channel: LiveChannel816? {
        store.channel(currentID.isEmpty ? channelID : currentID) ?? snapshot818
    }
    private var isFailed818: Bool { if case .failed = engine.state { return true }; return false }
    private var channelGone818: Bool {
        !currentID.isEmpty && store.channel(currentID) == nil && snapshot818 != nil
    }
    private var list: [LiveChannel816] { listIDs.compactMap { store.channel($0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                videoArea
                if let c = channel { info(c) }
                controls
                if let c = channel { programArea(c) }
                Color.clear.frame(height: 90)
            }
            .padding(.horizontal, 20).padding(.top, 14)
            .frame(maxWidth: 900).frame(maxWidth: .infinity)
        }
        .background(LiveBG816().ignoresSafeArea())
        .foregroundStyle(.white)
        .navigationTitle(channel?.name ?? "直播")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)   // 839 播放页隐藏底栏
        .fullScreenCover(isPresented: $fullScreen839) {
            FullScreenLive839(engine: engine, title: channel?.name ?? "直播") { fullScreen839 = false }
        }
        .dynamicTypeSize(.large)
        .alert("开播提醒", isPresented: Binding(
            get: { reminderNote851 != nil },
            set: { if !$0 { reminderNote851 = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(reminderNote851 ?? "")
        }
        .onAppear {
            engine.onStep818 = { step($0) }
            engine.onResumeRequest818 = { playCurrent() }
            engine.onLineChange818 = { lineIndex = $0 }
            if currentID.isEmpty {
                currentID = channelID; snapshot818 = store.channel(channelID); playCurrent()
            } else if resumeOnReturn818 {
                resumeOnReturn818 = false
                playCurrent()   // 818 切 tab 回来重播当前频道，播放键不再假死
            }
        }
        .onDisappear {
            if engine.isPiPActive839 { return }   // 839 PiP 中离页不停止
            resumeOnReturn818 = engine.isPlaying || engine.state == .loading
            engine.stop()
        }
        .task { reminders839 = await LiveReminder839.pendingIDs() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)   // 839 节目进度 30 秒推进
                tick818 = Date()
            }
        }
        .onChange(of: store.channels) { _, _ in
            // 818 刷新后 id 变了：按订阅+tvg+名找回同一频道；订阅被删则保留快照继续播
            guard !currentID.isEmpty, store.channel(currentID) == nil, let snap = snapshot818 else { return }
            if let hit = store.channels.first(where: {
                $0.subID == snap.subID && $0.tvgID == snap.tvgID && $0.name == snap.name
            }) {
                currentID = hit.id; snapshot818 = hit
            }
        }
    }

    private var videoArea: some View {
        ZStack {
            Color.black
            if engine.player != nil {
                LiveSurface816(engine: engine)
            } else if let c = channel {
                LivePoster816(channel: c, big: true)
            }
            if engine.state == .loading {
                ProgressView().tint(.white).scaleEffect(1.4)
            }
            if case .failed(let msg) = engine.state {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 34)).foregroundStyle(.orange)
                    Text(msg).font(.system(size: 14))
                        .multilineTextAlignment(.center).padding(.horizontal, 24)
                    Button("重试") { playCurrent() }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 22).frame(height: 42)
                        .background(Color.white, in: Capsule())
                }
            }
            VStack {
                HStack {
                    Text("● LIVE").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(Color.red, in: Capsule())
                    if let c = channel { lineMenu839(c) }
                    Spacer()
                }
                Spacer()
            }
            .padding(14)
            VStack {
                Spacer()
                HStack(spacing: 8) {
                    Spacer()
                    // 851 失败态/无 player/设置关画中画时隐藏 PiP，不再点按静默无反应
                    if AVPictureInPictureController.isPictureInPictureSupported(),
                       pipEnabled851, engine.player != nil, !isFailed818 {
                        videoIcon839("pip.enter") { engine.startPiP839() }
                    }
                    LiveAirPlay839().frame(width: 32, height: 32)
                        .background(Circle().fill(.black.opacity(0.45)))
                    videoIcon839("arrow.up.left.and.arrow.down.right") { fullScreen839 = true }
                }
            }
            .padding(10)
        }
        .onTapGesture(count: 2) { fullScreen839 = true }
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in   // 839 上下滑换台
            if v.translation.height < -40 { step(1) }
            if v.translation.height > 40 { step(-1) }
        })
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
    }

    // 839 线路菜单：延迟点+毫秒、重新测速（单线路也显示延迟）
    private func lineMenu839(_ c: LiveChannel816) -> some View {
        let urls = c.urls.compactMap { URL(string: $0) }
        return Menu {
            ForEach(c.urls.indices, id: \.self) { i in
                Button { lineIndex = i; playCurrent() } label: {
                    Label("线路 \(i + 1) · \(URL(string: c.urls[i]).flatMap { probe839.health($0)?.label } ?? "未测")",
                          systemImage: i == lineIndex ? "checkmark" : "antenna.radiowaves.left.and.right")
                }
            }
            Button { probe839.retestAll(urls) } label: {
                Label("重新测速", systemImage: "arrow.clockwise")
            }
        } label: {
            let h = c.urls.indices.contains(lineIndex)
                ? URL(string: c.urls[lineIndex]).flatMap { probe839.health($0) } : nil
            HStack(spacing: 5) {
                Circle().fill(h?.color ?? .gray).frame(width: 6, height: 6)
                Text("线路 \(lineIndex + 1) · \(h?.label ?? "···")")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                if c.urls.count > 1 { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
            }
            .foregroundStyle(.white)
            .padding(.leading, 8).padding(.trailing, 10).frame(height: 22)
            .background(Capsule().fill(.black.opacity(0.45)))
            .contentShape(Capsule())
        }
    }
    private func videoIcon839(_ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: name).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white).frame(width: 32, height: 32)
                .background(Circle().fill(.black.opacity(0.45)))
        }.buttonStyle(.plain)
    }

    private func info(_ c: LiveChannel816) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                LivePoster816(channel: c, big: false)
                    .frame(width: 58, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(c.name).font(.system(size: 28, weight: .bold)).lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if channelGone818 {
                Text("该频道已从订阅中移除，当前播放不受影响，切频道后无法再回来")
                    .font(.system(size: 12.5)).foregroundStyle(.orange)
            }
            let nn = store.nowNext(for: c, at: tick818)
            if let now = nn.now {
                Text("\(now.title) · \(LiveFmt816.time(now.start))–\(LiveFmt816.time(now.stop))")
                    .font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.25))
                        Capsule().fill(Color.red)
                            .frame(width: g.size.width * min(1, max(0,
                                tick818.timeIntervalSince(now.start) /
                                max(1, now.stop.timeIntervalSince(now.start)))))
                    }
                }.frame(height: 5).padding(.top, 4)
                HStack {
                    Text("已播 \(LiveFmt816.minutes839(tick818.timeIntervalSince(now.start)))")
                    Spacer()
                    Text("还剩 \(LiveFmt816.minutes839(now.stop.timeIntervalSince(tick818)))")
                }
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
            } else {
                Text(c.group).font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    private var controls: some View {
        HStack(alignment: .top) {
            ctl839("backward.fill", "上一台") { step(-1) }
            Spacer()
            Button { if engine.player == nil || isFailed818 { playCurrent() } else { engine.toggle() } } label: {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 28, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 72, height: 72)
                    .background(Color.white, in: Circle())
            }.buttonStyle(.plain).offset(y: -8)
            .accessibilityLabel(engine.isPlaying ? "暂停" : "播放")
            Spacer()
            ctl839("forward.fill", "下一台") { step(1) }
            Spacer()
            if let c = channel {
                ctl839(store.favorites.contains(c.id) ? "heart.fill" : "heart", "收藏") {
                    store.toggleFavorite(c)
                }
            }
        }
    }
    private func ctl839(_ icon: String, _ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 56, height: 56)
                    .background(Circle().fill(.white.opacity(0.08)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
                Text(title).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
            }.frame(width: 72)
        }.buttonStyle(.plain).accessibilityLabel(title)
    }

    @ViewBuilder private func programArea(_ c: LiveChannel816) -> some View {
        let upcoming = store.programs(for: c, day: tick818)
            .filter { $0.start > tick818 }.prefix(5)
        VStack(alignment: .leading, spacing: 0) {
            Text("接下来").font(.system(size: 18, weight: .bold)).padding(.bottom, 6)
            ForEach(Array(upcoming), id: \.stableID818) { p in programRow839(c, p) }
            if upcoming.isEmpty {
                Text("这个频道没有节目单数据").font(.system(size: 13.5))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white.opacity(0.07)))
    }
    private func programRow839(_ c: LiveChannel816, _ p: LiveProgram816) -> some View {
        let rid = LiveReminder839.id(c.id, p)
        return HStack(spacing: 0) {
            Text(LiveFmt816.time(p.start)).font(.system(size: 15).monospacedDigit())
                .foregroundStyle(.white.opacity(0.6)).frame(width: 58, alignment: .leading)
            Text(p.title).font(.system(size: 15)).lineLimit(1)
            Spacer(minLength: 8)
            Text(LiveFmt816.minutes839(p.stop.timeIntervalSince(p.start)))
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
            Button {
                Task {
                    if reminders839.contains(rid) {
                        LiveReminder839.cancel(rid); reminders839.remove(rid)
                    } else if let why = await LiveReminder839.schedule851(rid, channel: c.name, item: p) {
                        reminderNote851 = why   // 851 失败明说（权限/已过期/系统），不静默
                    } else {
                        reminders839.insert(rid)
                    }
                }
            } label: {
                Image(systemName: reminders839.contains(rid) ? "bell.fill" : "bell")
                    .font(.system(size: 14))
                    .foregroundStyle(reminders839.contains(rid)
                        ? Color(red: 1, green: 0.70, blue: 0.36) : .white.opacity(0.5))
                    .frame(width: 36, height: 36)
            }.buttonStyle(.plain).accessibilityLabel("开播提醒")
        }
        .frame(height: 46)
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.06)).frame(height: 0.5) }
    }

    private func step(_ d: Int) {
        // 818 hero/收藏等不在传入分组时回退全频道列表，上下频道不再假死
        var l = list
        if !l.contains(where: { $0.id == currentID }) { l = store.visibleChannels830 }   // 830 上下频道只在启用源里切
        guard !l.isEmpty else { return }
        let i = l.firstIndex(where: { $0.id == currentID }) ?? (d > 0 ? -1 : 0)
        let n = (i + d + l.count) % l.count
        currentID = l[n].id
        snapshot818 = l[n]
        // 839 换台先挑已测最快线路，没测过从线路 1 起
        lineIndex = StreamProbe.shared.bestIndex839(l[n].urls.compactMap { URL(string: $0) }) ?? 0
        playCurrent()
    }
    private func playCurrent() {
        guard let c = channel else { return }
        snapshot818 = c
        c.urls.compactMap { URL(string: $0) }.forEach { probe839.request($0) }   // 839 全线路测速
        if store.channel(c.id) != nil { store.markRecent(c) }
        engine.play(c, line: lineIndex, programTitle818: store.nowNext(for: c, at: tick818).now?.title)
    }
}

@MainActor
final class LiveEngine816: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    enum State816: Equatable { case idle, loading, playing, paused, failed(String) }
    @Published var state: State816 = .idle
    @Published var player: AVPlayer?
    @Published private(set) var isPiPActive839 = false
    let layer839 = AVPlayerLayer()          // 839 引擎持有画面层，PiP 与页面共用同一层
    private var pip839: AVPictureInPictureController?
    var isPlaying: Bool { state == .playing }
    /// 820 失败态（PlaybackFocus 失败释放后遥控放行判定）
    var isFailed820: Bool { if case .failed = state { return true }; return false }
    /// 820 统一失败出口：置失败态 + 停卡死计时 + 释放 PlaybackFocus 并清 NowPlaying，
    /// 不再占着锁屏/遥控让别的播放者被挡；重播走 playCurrent 重新 claim
    private func fail820(_ msg: String) {
        cancelStall818()
        state = .failed(msg)
        PlaybackFocus.shared.releaseLive(self)
    }
    /// 818 锁屏上下频道 / 播放键无 player 时回调页面（切频道、重播当前频道）
    var onStep818: ((Int) -> Void)?
    var onResumeRequest818: (() -> Void)?
    var onLineChange818: ((Int) -> Void)?
    private var statusSub: AnyCancellable?
    private var timeSub: AnyCancellable?
    private var bufferSub: AnyCancellable?
    private var keepUpSub: AnyCancellable?
    private var channel818: LiveChannel816?
    private var line818 = 0
    private var programTitle818: String?
    private var triedLines818: Set<Int> = []
    private var stallTask818: Task<Void, Never>?
    private var artworkCache818: [String: MPMediaItemArtwork] = [:]

    func play(_ c: LiveChannel816, line: Int, programTitle818: String? = nil) {
        triedLines818 = []
        self.programTitle818 = programTitle818
        start818(c, line: line)
    }

    private func start818(_ c: LiveChannel816, line: Int) {
        stop(keepState: true)
        channel818 = c
        let idx = min(max(0, line), max(0, c.urls.count - 1))
        line818 = idx
        triedLines818.insert(idx)
        guard c.urls.indices.contains(idx), let url = URL(string: c.urls[idx]) else {
            fail820("这个频道没有可用的播放地址"); return
        }
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else {
            // 818 本线不支持就试下一条备线，全不支持才明说
            if !tryNextLine818() {
                fail820("系统内核不支持 \(scheme.uppercased()) 直播流，只支持 HLS / HTTP 流")
            }
            return
        }
        PlaybackFocus.shared.claimLive(self)   // 818 独立 live owner：暂停音乐/视频/朗读，遥控归直播
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true
        p.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible   // 818 锁屏/后台继续出声
        player = p
        layer839.player = p
        layer839.videoGravity = .resizeAspect
        state = .loading
        statusSub = item.publisher(for: \.status).sink { [weak self] (s: AVPlayerItem.Status) in
            Task { @MainActor in
                guard let self, self.player === p else { return }
                switch s {
                case .readyToPlay:
                    if self.state == .loading { self.state = .playing; self.updateNowPlaying818() }
                case .failed:
                    // 818 主线失败自动切备线，备线都试完才报错
                    if !self.tryNextLine818() {
                        self.fail820("播放失败：\(item.error?.localizedDescription ?? "流不可用或格式不受支持")")
                    }
                default: break
                }
            }
        }
        timeSub = p.publisher(for: \.timeControlStatus).sink { [weak self] (s: AVPlayer.TimeControlStatus) in
            Task { @MainActor in
                guard let self, self.player === p else { return }
                if s == .playing { self.state = .playing; self.cancelStall818(); self.updateNowPlaying818() }
                else if s == .waitingToPlayAtSpecifiedRate, self.state == .playing || self.state == .loading {
                    self.state = .loading   // 818 缓冲中显示转圈
                    self.armStall818()
                } else if s == .paused, self.state == .playing || self.state == .loading {
                    self.state = .paused; self.updateNowPlaying818()
                }
            }
        }
        bufferSub = item.publisher(for: \.isPlaybackBufferEmpty).sink { [weak self] (empty: Bool) in
            Task { @MainActor in
                guard let self, self.player === p, empty,
                      self.state == .playing || self.state == .loading else { return }
                self.state = .loading
                self.armStall818()
            }
        }
        keepUpSub = item.publisher(for: \.isPlaybackLikelyToKeepUp).sink { [weak self] (ok: Bool) in
            Task { @MainActor in
                guard let self, self.player === p, ok, self.state == .loading,
                      p.timeControlStatus != .paused else { return }
                self.state = .playing; self.cancelStall818(); self.updateNowPlaying818()
            }
        }
        armStall818()
        updateNowPlaying818()
        p.play()
    }

    /// 818 卡住 15 秒自动切下一条未试备线；无备线则报错可重试，不无限转圈
    private func armStall818() {
        stallTask818?.cancel()
        stallTask818 = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)   // 839 卡 6 秒自动换线路
            guard let self, !Task.isCancelled, self.state == .loading else { return }
            if !self.tryNextLine818() {
                self.fail820("直播流长时间无数据，点重试或换一条线路")
            }
        }
    }
    private func cancelStall818() { stallTask818?.cancel(); stallTask818 = nil }
    @discardableResult
    private func tryNextLine818() -> Bool {
        guard let c = channel818 else { return false }
        // 839 备线挑已测最快的，没测过按顺序
        let urls = c.urls.compactMap { URL(string: $0) }
        guard let next = StreamProbe.shared.bestIndex839(urls, excluding: triedLines818)
            ?? c.urls.indices.first(where: { !triedLines818.contains($0) }) else { return false }
        onLineChange818?(next)
        start818(c, line: next)
        return true
    }

    func toggle() {
        // 820 失败 item 的 player 还在但已死：toggle 只会假死，走重播当前频道（同页内播放键口径）
        if isFailed820 { onResumeRequest818?(); return }
        guard let p = player else { onResumeRequest818?(); return }   // 818 无 player 时重播，不假死
        if p.timeControlStatus == .playing || p.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            p.pause(); state = .paused; cancelStall818(); updateNowPlaying818()
        } else {
            PlaybackFocus.shared.claimLive(self)
            try? AVAudioSession.sharedInstance().setActive(true)
            p.play(); state = .loading; armStall818(); updateNowPlaying818()
        }
    }
    /// 818 被别的播放者 claim / 中断 / 锁屏暂停时让位（保留 player，可恢复）
    func pauseForFocus818() {
        guard let p = player, state == .playing || state == .loading else { return }
        p.pause(); state = .paused; cancelStall818(); updateNowPlaying818()
    }
    func resumeFromFocus818() {
        guard PlaybackFocus.shared.owner == .live else { return }
        if player == nil || isFailed820 { onResumeRequest818?() } else if state == .paused { toggle() }
    }
    func remotePlay818() {
        // 820 锁屏播放键对失败 item 重播当前频道，不 toggle 死 item
        if player == nil || isFailed820 { onResumeRequest818?() }
        else if state == .paused { toggle() }
    }
    func remoteToggle818() { toggle() }

    /// 818 锁屏/控制中心信息：频道名 + 当前节目 + LIVE 标记 + logo 封面
    private func updateNowPlaying818() {
        guard PlaybackFocus.shared.owner == .live, let c = channel818 else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: programTitle818 ?? c.name,
            MPMediaItemPropertyArtist: c.name,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: state == .playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if let art = artworkCache818[c.logo] { info[MPMediaItemPropertyArtwork] = art }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = state == .playing ? .playing : .paused
        loadArtwork818(c)
    }
    private func loadArtwork818(_ c: LiveChannel816) {
        guard artworkCache818[c.logo] == nil, let url = LiveFmt816.logoURL818(c.logo) else { return }
        Task { @MainActor [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let img = UIImage(data: data), let self else { return }
            let art = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            self.artworkCache818[c.logo] = art
            if self.channel818?.id == c.id { self.updateNowPlaying818() }
        }
    }

    // 839 画中画：后台模式 audio 已在 Info.plist，PiP 控制器绑引擎画面层
    func startPiP839() {
        // 851 失败态/设置关画中画不启动（入口已隐藏，此处兜底防静默假开）
        guard AVPictureInPictureController.isPictureInPictureSupported(), player != nil,
              !isFailed820,
              UserDefaults.standard.object(forKey: "av.pip") as? Bool ?? true else { return }
        if pip839 == nil {
            pip839 = AVPictureInPictureController(playerLayer: layer839)
            pip839?.delegate = self
            pip839?.canStartPictureInPictureAutomaticallyFromInline = true
        }
        pip839?.startPictureInPicture()
    }
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) {
        Task { @MainActor in self.isPiPActive839 = true }
    }
    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        Task { @MainActor in self.isPiPActive839 = false }
    }

    func stop(keepState: Bool = false) {
        cancelStall818()
        statusSub?.cancel(); timeSub?.cancel(); bufferSub?.cancel(); keepUpSub?.cancel()
        player?.pause()
        player = nil
        if !keepState { layer839.player = nil }
        if !keepState {
            state = .idle
            channel818 = nil
            PlaybackFocus.shared.releaseLive(self)
            PlaybackFocus.shared.clearLive820(self)   // 820 离页清失败态保留的遥控引用
        }
    }
}

struct LiveSurface816: UIViewRepresentable {
    @ObservedObject var engine: LiveEngine816
    func makeUIView(context: Context) -> LayerHost839 {
        let v = LayerHost839(); v.hosted = engine.layer839; return v
    }
    func updateUIView(_ v: LayerHost839, context: Context) {
        // 839 全屏关闭后画面层被全屏页带走，强制挂回内嵌页（同层赋值不触发 didSet）
        if engine.layer839.superlayer !== v.layer { v.hosted = nil }
        v.hosted = engine.layer839
    }
    final class LayerHost839: UIView {
        var hosted: CALayer? {
            didSet {
                guard hosted !== oldValue else { return }
                oldValue?.removeFromSuperlayer()
                if let hosted { layer.addSublayer(hosted) }
                setNeedsLayout()
            }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            hosted?.frame = bounds
            CATransaction.commit()
        }
    }
}

// 839 AirPlay 投放钮（系统 RoutePicker，优先视频设备）
struct LiveAirPlay839: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = .systemBlue
        v.prioritizesVideoDevices = true
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

// 839 全屏：同一引擎画面层，点按显隐控件
struct FullScreenLive839: View {
    @ObservedObject var engine: LiveEngine816
    let title: String
    var onClose: () -> Void
    @State private var showUI839 = true
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LiveSurface816(engine: engine).ignoresSafeArea()
            if showUI839 {
                VStack {
                    HStack {
                        Button(action: onClose) {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(width: 44, height: 44)
                        }
                        Text(title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                        Spacer()
                        LiveAirPlay839().frame(width: 44, height: 44)
                    }
                    Spacer()
                    Button { engine.toggle() } label: {
                        Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 34, weight: .bold))
                    }
                    Spacer()
                }
                .foregroundStyle(.white).padding()
                .background(Color.black.opacity(0.3).ignoresSafeArea())
                .transition(.opacity)
            }
        }
        .onTapGesture { withAnimation { showUI839.toggle() } }
        .statusBarHidden(!showUI839)
        .persistentSystemOverlays(.hidden)
        .dynamicTypeSize(.large)
        // 851 直播全屏请求横屏（现有 OrientationLock 机制），退出恢复竖屏；iPad 跟随系统不强制
        .onAppear {
            if UIDevice.current.userInterfaceIdiom != .pad {
                OrientationLock.set(.landscape, force: .landscapeRight)
            }
        }
        .onDisappear {
            if UIDevice.current.userInterfaceIdiom != .pad {
                OrientationLock.set(.portrait, force: .portrait)
            }
        }
    }
}

// 839 开播提醒：提前 2 分钟本地通知，铃铛开/关真接
enum LiveReminder839 {
    static func id(_ channelID: String, _ p: LiveProgram816) -> String {
        "iptv.\(channelID).\(Int(p.start.timeIntervalSince1970))"
    }
    /// 851 返回 nil=已设好，非 nil=失败原因（权限未开/节目已临近或过期/系统失败），不再静默
    static func schedule851(_ id: String, channel: String, item: LiveProgram816) async -> String? {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
            return "通知权限未开启，无法设置开播提醒。请到「设置 › 通知 › Hark 影音」允许通知后再试。"
        }
        let fire = item.start.addingTimeInterval(-120)
        guard fire > Date() else {
            return "这个节目已经临近开播或已过期（提醒需提前 2 分钟），无法再设置提醒。"
        }
        let c = UNMutableNotificationContent()
        c.title = "\(channel) 即将开播"
        c.body = "\(LiveFmt816.time(item.start)) \(item.title)"
        c.sound = .default
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let req = UNNotificationRequest(identifier: id, content: c,
            trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
        do {
            try await center.add(req)
            return nil
        } catch {
            return "提醒设置失败：\(error.localizedDescription)"
        }
    }
    static func cancel(_ id: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
    static func pendingIDs() async -> Set<String> {
        Set(await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier))
    }
}
