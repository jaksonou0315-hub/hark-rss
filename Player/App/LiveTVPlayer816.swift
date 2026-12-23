import SwiftUI
import AVFoundation
import Combine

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
    @Environment(\.dismiss) private var dismiss

    private var channel: LiveChannel816? { store.channel(currentID.isEmpty ? channelID : currentID) }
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
            if currentID.isEmpty { currentID = channelID; playCurrent() }
        }
        .onDisappear { engine.stop() }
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
                            Text("线路 \(lineIndex + 1)").font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14).frame(height: 34)
                        }
                        .glass(in: Capsule(), interactive: true)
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
            let nn = store.nowNext(for: c)
            if let now = nn.now {
                Text("\(now.title) · \(LiveFmt816.time(now.start))–\(LiveFmt816.time(now.stop))")
                    .font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.25))
                        Capsule().fill(Color.red)
                            .frame(width: g.size.width * min(1, max(0,
                                Date().timeIntervalSince(now.start) /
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
            Button { engine.toggle() } label: {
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
        let nn = store.nowNext(for: c)
        VStack(alignment: .leading, spacing: 12) {
            Text("接下来").font(.system(size: 19, weight: .bold))
            if let next = nn.next {
                programRow(next, live: false)
            }
            let today = store.programs(for: c, day: Date())
                .filter { $0.start > Date() }
                .dropFirst(nn.next == nil ? 0 : 1).prefix(4)
            ForEach(Array(today), id: \.self) { p in programRow(p, live: false) }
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
        let l = list
        guard !l.isEmpty, let i = l.firstIndex(where: { $0.id == currentID }) else { return }
        let n = (i + d + l.count) % l.count
        currentID = l[n].id
        lineIndex = 0
        playCurrent()
    }
    private func playCurrent() {
        guard let c = channel else { return }
        store.markRecent(c)
        engine.play(c, line: lineIndex)
    }
}

@MainActor
final class LiveEngine816: ObservableObject {
    enum State816: Equatable { case idle, loading, playing, paused, failed(String) }
    @Published var state: State816 = .idle
    @Published var player: AVPlayer?
    var isPlaying: Bool { state == .playing }
    private var statusSub: AnyCancellable?
    private var timeSub: AnyCancellable?

    func play(_ c: LiveChannel816, line: Int) {
        stop(keepState: true)
        let idx = min(max(0, line), max(0, c.urls.count - 1))
        guard c.urls.indices.contains(idx), let url = URL(string: c.urls[idx]) else {
            state = .failed("这个频道没有可用的播放地址"); return
        }
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else {
            state = .failed("系统内核不支持 \(scheme.uppercased()) 直播流，只支持 HLS / HTTP 流")
            return
        }
        PlaybackFocus.shared.claim(.video)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true
        player = p
        state = .loading
        statusSub = item.publisher(for: \.status).sink { [weak self] (s: AVPlayerItem.Status) in
            Task { @MainActor in
                guard let self, self.player === p else { return }
                switch s {
                case .readyToPlay:
                    if self.state == .loading { self.state = .playing }
                case .failed:
                    self.state = .failed("播放失败：\(item.error?.localizedDescription ?? "流不可用或格式不受支持")")
                default: break
                }
            }
        }
        timeSub = p.publisher(for: \.timeControlStatus).sink { [weak self] (s: AVPlayer.TimeControlStatus) in
            Task { @MainActor in
                guard let self, self.player === p else { return }
                if s == .playing { self.state = .playing }
                else if s == .paused, self.state == .playing { self.state = .paused }
            }
        }
        p.play()
    }
    func toggle() {
        guard let p = player else { return }
        if p.timeControlStatus == .playing { p.pause(); state = .paused }
        else { PlaybackFocus.shared.claim(.video); p.play(); state = .playing }
    }
    func stop(keepState: Bool = false) {
        statusSub?.cancel(); timeSub?.cancel()
        player?.pause()
        player = nil
        if !keepState {
            state = .idle
            PlaybackFocus.shared.release(.video)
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
