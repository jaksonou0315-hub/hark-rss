import Foundation
import AVFoundation
import MediaPlayer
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

    @Published private(set) var queue: [MusicTrack] = []
    @Published private(set) var index = 0
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var engine = ""          // 系统解码 / VLC 解码
    @Published var error: String?
    @Published var mode: Mode = Mode(rawValue: UserDefaults.standard.integer(forKey: "music.mode")) ?? .order {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "music.mode") }
    }

    var current: MusicTrack? { queue.indices.contains(index) ? queue[index] : nil }

    private var av: AVPlayer?
    private var vlc: VLCMediaPlayer?
    private var vlcStarted = false
    private var statusObs: NSKeyValueObservation?
    private var endObs: NSObjectProtocol?
    private var timer: Timer?
    private var token = UUID()
    private var commandsReady = false
    private var history: [Int] = []          // shuffle: where 上一首 goes back to

    /// Formats the system player can't open: straight to VLC.
    private static let vlcOnly: Set<String> = ["ape", "dsf", "dff", "wma", "ogg", "oga", "opus", "wv", "tak", "mka", "dts", "thd", "mlp"]

    private init() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            MainActor.assumeIsolated {
                let me = MusicPlayer.shared
                if type == .began { me.pause() }
                else if let o = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                        AVAudioSession.InterruptionOptions(rawValue: o).contains(.shouldResume) { me.resume() }
            }
        }
        // 拔耳机 / 断开蓝牙：暂停（系统音乐 App 的做法）
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { n in
            guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated { MusicPlayer.shared.pause() }
        }
    }

    // MARK: queue

    func play(_ tracks: [MusicTrack], start: Int = 0, shuffled: Bool = false) {
        guard !tracks.isEmpty else { return }
        if shuffled { mode = .shuffle }
        queue = tracks
        history = []
        index = shuffled ? Int.random(in: 0..<tracks.count) : max(0, min(start, tracks.count - 1))
        load()
    }

    /// 文件源里直接点音频文件：这个文件夹的音频当队列。
    func playFiles(source s: MediaSource, files: [RemoteFile], start: RemoteFile) {
        let lib = Dictionary(MusicStore.shared.tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let tracks = files.filter(\.isAudio).map { f -> MusicTrack in
            if let t = lib[s.id.uuidString + ":" + f.id] { return t }
            var t = MusicStore.parse(f, names: [], rootName: "")
            t.id = s.id.uuidString + ":" + f.id
            t.sourceId = s.id
            t.album = ""
            if t.artist == "未知歌手" { t.artist = s.name }
            return t
        }
        play(tracks, start: tracks.firstIndex { $0.file.id == start.id } ?? 0)
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        history.append(index)
        index = i
        load()
    }

    func next(auto: Bool = false) {
        guard !queue.isEmpty else { return }
        if auto && mode == .repeatOne { load(); return }
        history.append(index)
        if mode == .shuffle, queue.count > 1 {
            var n = index
            while n == index { n = Int.random(in: 0..<queue.count) }
            index = n
        } else if index + 1 < queue.count {
            index += 1
        } else if mode == .repeatAll || !auto || mode == .shuffle {
            index = 0
        } else {
            // 顺序播放到最后一首：停在结尾
            pause(); seek(0)
            return
        }
        load()
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if elapsed > 3 { seek(0); return }
        if mode == .shuffle, let h = history.popLast() { index = h }
        else { index = index > 0 ? index - 1 : queue.count - 1 }
        load()
    }

    func cycleMode() {
        let all = Mode.allCases
        mode = all[(all.firstIndex(of: mode)! + 1) % all.count]
    }

    // MARK: transport

    func toggle() { playing ? pause() : resume() }

    func pause() {
        av?.pause()
        if vlc?.isPlaying == true { vlc?.pause() }
        playing = false
        updateNowPlaying()
    }

    func resume() {
        guard current != nil else { return }
        if av == nil && vlc == nil { load(); return }
        activateSession()
        av?.play()
        vlc?.play()
        playing = true
        updateNowPlaying()
    }

    func seek(_ sec: Double) {
        let s = max(0, sec)
        if let av { av.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
        if let vlc { vlc.time = VLCTime(int: Int32(s * 1000)) }
        elapsed = s
        updateNowPlaying()
    }

    /// The video player is taking over.
    func stopForVideo() { if playing { pause() } }

    // MARK: engines

    private func activateSession() {
        let sess = AVAudioSession.sharedInstance()
        try? sess.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try? sess.setActive(true)
        setupCommands()
    }

    private func stopEngines() {
        statusObs?.invalidate(); statusObs = nil
        if let e = endObs { NotificationCenter.default.removeObserver(e); endObs = nil }
        av?.pause(); av = nil
        if let v = vlc { v.stop(); vlc = nil }
        vlcStarted = false
    }

    private func load() {
        stopEngines()
        let t = UUID()
        token = t
        error = nil
        elapsed = 0
        duration = current?.duration ?? 0
        guard let tr = current, let s = SourceStore.shared.source(tr.sourceId) else { playing = false; error = "文件源已删除"; return }
        loading = true
        playing = true
        activateSession()
        updateNowPlaying()
        startTimer()
        let p = SourceStore.shared.provider(for: s)
        Task { @MainActor in
            do {
                let media = try await p.playable(tr.file)
                guard t == self.token else { return }
                if Self.vlcOnly.contains(tr.file.ext) { self.startVLC(media) } else { self.startAV(media, track: tr) }
            } catch {
                guard t == self.token else { return }
                self.loading = false
                self.playing = false
                self.error = "无法播放：\(error.localizedDescription)"
            }
        }
    }

    private func startAV(_ m: PlayableMedia, track: MusicTrack) {
        engine = "系统解码"
        var opts: [String: Any] = [:]
        if !m.headers.isEmpty { opts["AVURLAssetHTTPHeaderFieldsKey"] = m.headers }
        let asset = AVURLAsset(url: m.url, options: opts)
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = true
        av = player
        let t = token
        statusObs = Self.observeStatus(item) { st, secs in
            Task { @MainActor in
                let me = MusicPlayer.shared
                guard t == me.token else { return }
                if st == .failed {
                    // 系统打不开 → VLC
                    me.statusObs?.invalidate(); me.statusObs = nil
                    me.av?.pause(); me.av = nil
                    me.startVLC(m)
                } else if st == .readyToPlay {
                    me.loading = false
                    if secs.isFinite, secs > 0 { me.duration = secs }
                    me.updateNowPlaying()
                }
            }
        }
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in
            MainActor.assumeIsolated {
                let me = MusicPlayer.shared
                if t == me.token { me.next(auto: true) }
            }
        }
        if playing { player.play() }
        readTags(asset, track: track, token: t)
    }

    private func startVLC(_ m: PlayableMedia) {
        engine = "VLC 解码"
        let v = VLCMediaPlayer()
        let media = VLCMedia(url: m.url)
        for o in m.vlcOptions { media.addOption(o) }
        media.addOption(":no-video")
        v.media = media
        vlc = v
        vlcStarted = false
        if playing { v.play() }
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
            if t == self.token, let u = MusicStore.shared.tracks.first(where: { $0.id == track.id }), self.queue.indices.contains(self.index),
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
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { MusicPlayer.shared.tick() }
        }
    }

    private func tick() {
        if let av, let item = av.currentItem {
            let e = item.currentTime().seconds
            if e.isFinite { elapsed = e }
            let d = item.duration.seconds
            if d.isFinite, d > 0, abs(d - duration) > 0.5 { duration = d; updateNowPlaying() }
        } else if let v = vlc {
            let ms = Double(v.time.intValue)
            let len = Double(v.media?.length.intValue ?? 0)
            if v.isPlaying { vlcStarted = true; if loading { loading = false; updateNowPlaying() } }
            if ms > 0 { elapsed = ms / 1000 }
            if len > 0, abs(len / 1000 - duration) > 0.5 { duration = len / 1000; updateNowPlaying() }
            switch v.state {
            case .ended:
                if vlcStarted { vlcStarted = false; next(auto: true) }
            case .stopped:
                if vlcStarted, len > 0, len - ms < 3000 { vlcStarted = false; next(auto: true) }
            case .error:
                if playing { loading = false; playing = false; error = "这个文件 VLC 也解不了" }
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
        c.playCommand.addTarget { _ in MainActor.assumeIsolated { MusicPlayer.shared.resume() }; return .success }
        c.pauseCommand.addTarget { _ in MainActor.assumeIsolated { MusicPlayer.shared.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { _ in MainActor.assumeIsolated { MusicPlayer.shared.toggle() }; return .success }
        c.nextTrackCommand.addTarget { _ in MainActor.assumeIsolated { MusicPlayer.shared.next() }; return .success }
        c.previousTrackCommand.addTarget { _ in MainActor.assumeIsolated { MusicPlayer.shared.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            MainActor.assumeIsolated { MusicPlayer.shared.seek(t) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let t = current else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: playing && !loading ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if !t.album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = t.album }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let img = MusicCoverCache.image(t.cover) {
            info[MPMediaItemPropertyArtwork] = MusicCoverCache.artwork(img)
        } else if let c = t.cover, c.hasPrefix("http"), let u = URL(string: c) {
            let id = t.id
            Task { @MainActor in
                if await MusicCoverCache.load(u) != nil, self.current?.id == id { self.updateNowPlaying() }
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

/// Covers: local files (Covers dir) and Emby / Jellyfin URLs, kept in memory once loaded.
enum MusicCoverCache {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(_ cover: String?) -> UIImage? {
        guard let c = cover, !c.isEmpty else { return nil }
        if let i = cache.object(forKey: c as NSString) { return i }
        guard !c.hasPrefix("http") else { return nil }
        guard let i = UIImage(contentsOfFile: MusicStore.coverDir.appendingPathComponent(c).path) else { return nil }
        cache.setObject(i, forKey: c as NSString)
        return i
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
