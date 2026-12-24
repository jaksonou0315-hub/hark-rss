import SwiftUI
import AVFoundation
import Combine
import MediaPlayer

// 816 IPTV 播放页（设计图口径）：16:9 直播画面 + 频道/节目信息 +
// 上下频道 + 收藏/节目单/线路。真播走系统 AVPlayer（HLS/MP4 等），
// RTSP/UDP 等系统不支持的流明说，不做假钮。独立播放状态，不碰
// 影视 PlayerController / 音乐 MusicPlayer，只经 PlaybackFocus 让位。

struct LivePlayer816: View {
    let channelID: String
    let listIDs: [String]
    @ObservedObject private var store = LiveTVStore816.shared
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
        .dynamicTypeSize(.large)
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
            resumeOnReturn818 = engine.isPlaying || engine.state == .loading
            engine.stop()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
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
            if let player = engine.player {
                LiveSurface816(player: player)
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
                    Spacer()
                    if let c = channel, c.urls.count > 1 {
                        Menu {
                            ForEach(c.urls.indices, id: \.self) { i in
                                Button {
                                    lineIndex = i; playCurrent()
                                } label: {
                                    Label("线路 \(i + 1)\(i == lineIndex ? " ✓" : "")",
                                          systemImage: "antenna.radiowaves.left.and.right")
                                }
                            }
                        } label: {
                            // 820 玻璃移 label 内（照 StudyChrome GlassCircleLabel 写法，数值不变）：
                            // 挂 Menu 本体时玻璃会盖到菜单呈现层/不随 label 命中区
                            Text("线路 \(lineIndex + 1)").font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14).frame(height: 34)
                                .contentShape(Capsule())
                                .glass(in: Capsule(), interactive: true)
                        }
                    }
                }
                Spacer()
            }
            .padding(14)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
    }

    private func info(_ c: LiveChannel816) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(c.name).font(.system(size: 26, weight: .bold)).lineLimit(1)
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
            } else {
                Text(c.group).font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            circleBtn("backward.end.fill", "上一频道") { step(-1) }
            Button { if engine.player == nil || isFailed818 { playCurrent() } else { engine.toggle() } } label: {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 26, weight: .semibold)).foregroundStyle(.black)
                    .frame(width: 68, height: 68)
                    .background(Color.white, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel(engine.isPlaying ? "暂停" : "播放")
            circleBtn("forward.end.fill", "下一频道") { step(1) }
            Spacer()
            if let c = channel {
                circleBtn(store.favorites.contains(c.id) ? "heart.fill" : "heart", "收藏") {
                    store.toggleFavorite(c)
                }
            }
        }
    }
    private func circleBtn(_ icon: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: 19, weight: .medium))
                .foregroundStyle(.white).frame(width: 52, height: 52).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(in: Circle(), interactive: true)
        .accessibilityLabel(label)
    }

    @ViewBuilder private func programArea(_ c: LiveChannel816) -> some View {
        let nn = store.nowNext(for: c, at: tick818)
        VStack(alignment: .leading, spacing: 12) {
            Text("接下来").font(.system(size: 19, weight: .bold))
            if let next = nn.next {
                programRow(next, live: false)
            }
            let today = store.programs(for: c, day: tick818)
                .filter { $0.start > tick818 }
                .dropFirst(nn.next == nil ? 0 : 1).prefix(4)
            ForEach(Array(today), id: \.stableID818) { p in programRow(p, live: false) }
            if nn.now == nil && nn.next == nil {
                Text("这个频道没有节目单数据").font(.system(size: 13.5))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(16)
        .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
    private func programRow(_ p: LiveProgram816, live: Bool) -> some View {
        HStack(spacing: 14) {
            Text(LiveFmt816.time(p.start)).font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.7)).frame(width: 52, alignment: .leading)
            Text(p.title).font(.system(size: 15)).lineLimit(1)
            Spacer()
            Text(LiveFmt816.time(p.stop)).font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.5))
        }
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
        lineIndex = 0
        playCurrent()
    }
    private func playCurrent() {
        guard let c = channel else { return }
        snapshot818 = c
        if store.channel(c.id) != nil { store.markRecent(c) }
        engine.play(c, line: lineIndex, programTitle818: store.nowNext(for: c, at: tick818).now?.title)
    }
}

@MainActor
final class LiveEngine816: ObservableObject {
    enum State816: Equatable { case idle, loading, playing, paused, failed(String) }
    @Published var state: State816 = .idle
    @Published var player: AVPlayer?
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
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self, !Task.isCancelled, self.state == .loading else { return }
            if !self.tryNextLine818() {
                self.fail820("直播流长时间无数据，点重试或换一条线路")
            }
        }
    }
    private func cancelStall818() { stallTask818?.cancel(); stallTask818 = nil }
    @discardableResult
    private func tryNextLine818() -> Bool {
        guard let c = channel818,
              let next = c.urls.indices.first(where: { !triedLines818.contains($0) }) else { return false }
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

    func stop(keepState: Bool = false) {
        cancelStall818()
        statusSub?.cancel(); timeSub?.cancel(); bufferSub?.cancel(); keepUpSub?.cancel()
        player?.pause()
        player = nil
        if !keepState {
            state = .idle
            channel818 = nil
            PlaybackFocus.shared.releaseLive(self)
            PlaybackFocus.shared.clearLive820(self)   // 820 离页清失败态保留的遥控引用
        }
    }
}

struct LiveSurface816: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> LiveSurfaceView816 {
        let v = LiveSurfaceView816()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        return v
    }
    func updateUIView(_ v: LiveSurfaceView816, context: Context) {
        if v.playerLayer.player !== player { v.playerLayer.player = player }
    }
}
final class LiveSurfaceView816: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
