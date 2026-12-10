import SwiftUI
import AVFoundation

// MARK: - 1.23.71 专辑动态封面（用户 2026-12-08「都加吧 优先读取文件夹的 cover.mp4」）
// 优先：专辑文件夹里的 cover.mp4 / folder.mov（扫描时存进 Covers 目录）
// 其次：Apple Music 的动态封面（editorialVideo，非官方接口，拿不到就安静地用静态图）

@MainActor
final class MotionCoverStore {
    static let shared = MotionCoverStore()
    private let key = "music.motionCover.am"           // 专辑 → Apple Music 视频地址（"" = 查过没有）
    private var cache: [String: String]
    private var token: String?
    private var inflight: [String: Task<URL?, Never>] = [:]

    init() { cache = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:] }

    /// 有本地 cover.mp4 就用本地的，否则查 Apple Music
    func url(for album: MusicAlbum) async -> URL? {
        if let m = album.tracks.lazy.compactMap(\.motionCover).first {
            let u = MusicStore.coverDir.appendingPathComponent(m)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        guard UserDefaults.standard.object(forKey: "music.motionCover.online") as? Bool ?? true else { return nil }
        let k = (album.artist + "|" + album.title).lowercased()
        if let v = cache[k] { return v.isEmpty ? nil : URL(string: v) }
        if let t = inflight[k] { return await t.value }
        let t = Task<URL?, Never> { [weak self] in
            let found = await Self.lookup(artist: album.artist, title: album.title, token: { await self?.getToken() })
            await MainActor.run {
                // 网络失败（nil 且没确认「没有」）不记，下次再查
                if let found { self?.save(k, found.url?.absoluteString ?? "") }
                self?.inflight[k] = nil
            }
            return found?.url
        }
        inflight[k] = t
        return await t.value
    }

    private func save(_ k: String, _ v: String) {
        cache[k] = v
        UserDefaults.standard.set(cache, forKey: key)
    }

    private func getToken() async -> String? {
        if let token { return token }
        guard let html = await Self.text("https://music.apple.com/us/browse"),
              let js = Self.match(html, #"/assets/index[^"']*\.js"#),
              let src = await Self.text("https://music.apple.com" + js),
              let t = Self.match(src, #"eyJh[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+"#)
        else { return nil }
        token = t
        return t
    }

    private struct Found { var url: URL? }

    /// nil = 网络出错；Found(url: nil) = 确认这张专辑没有动态封面
    nonisolated private static func lookup(artist: String, title: String, token: () async -> String?) async -> Found? {
        let norm: (String) -> String = { $0.lowercased().filter { $0.isLetter || $0.isNumber } }
        let term = (artist == "未知歌手" ? title : artist + " " + title)
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "term", value: term), .init(name: "entity", value: "album"), .init(name: "limit", value: "10"), .init(name: "country", value: "cn")]
        guard let u = c.url, let (d, _) = try? await URLSession.shared.data(from: u),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let rs = j["results"] as? [[String: Any]] else { return nil }
        let want = norm(title)
        guard !want.isEmpty, let hit = rs.first(where: { r in
            let n = norm(r["collectionName"] as? String ?? "")
            return n == want || n.hasPrefix(want) || want.hasPrefix(n) && n.count >= 2
        }), let id = hit["collectionId"] as? Int else { return Found(url: nil) }
        guard let tk = await token() else { return nil }
        for sf in ["cn", "us"] {
            var r = URLRequest(url: URL(string: "https://amp-api.music.apple.com/v1/catalog/\(sf)/albums/\(id)?extend=editorialVideo")!)
            r.setValue("Bearer " + tk, forHTTPHeaderField: "Authorization")
            r.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
            guard let (d, resp) = try? await URLSession.shared.data(for: r) else { return nil }
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let a = (j["data"] as? [[String: Any]])?.first?["attributes"] as? [String: Any] else { continue }
            let ev = a["editorialVideo"] as? [String: Any] ?? [:]
            for k in ["motionDetailSquare", "motionSquareVideo1x1", "motionDetailTall", "motionTallVideo3x4"] {
                if let v = (ev[k] as? [String: Any])?["video"] as? String, let vu = URL(string: v) { return Found(url: vu) }
            }
            return Found(url: nil)
        }
        return Found(url: nil)
    }

    nonisolated private static func match(_ s: String, _ pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range, in: s) else { return nil }
        return String(s[r])
    }

    nonisolated private static func text(_ s: String) async -> String? {
        guard let u = URL(string: s), let (d, _) = try? await URLSession.shared.data(from: u) else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

/// 静音循环播放，铺满；加载好才淡入，失败就什么都不显示（下面的静态封面还在）
struct MotionCoverView: UIViewRepresentable {
    var url: URL
    func makeUIView(context: Context) -> LoopView { LoopView(url: url) }
    func updateUIView(_ v: LoopView, context: Context) { if v.url != url { v.load(url) } }
    static func dismantleUIView(_ v: LoopView, coordinator: ()) { v.stop() }

    final class LoopView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        private var pl: AVPlayerLayer { layer as! AVPlayerLayer }
        private let player = AVPlayer()
        private var obs: [NSObjectProtocol] = []
        private var status: NSKeyValueObservation?
        private(set) var url: URL?

        init(url: URL) {
            super.init(frame: .zero)
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            player.automaticallyWaitsToMinimizeStalling = true
            pl.player = player
            pl.videoGravity = .resizeAspectFill
            alpha = 0
            isUserInteractionEnabled = false
            obs.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.player.play() })
            load(url)
        }
        required init?(coder: NSCoder) { fatalError() }

        func load(_ u: URL) {
            url = u
            alpha = 0
            let item = AVPlayerItem(url: u)
            item.preferredForwardBufferDuration = 4
            status = item.observe(\.status) { [weak self] it, _ in
                DispatchQueue.main.async {
                    guard let self, it.status == .readyToPlay else { return }
                    UIView.animate(withDuration: 0.5) { self.alpha = 1 }
                }
            }
            obs.append(NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                self?.player.seek(to: .zero); self?.player.play()
            })
            player.replaceCurrentItem(with: item)
            player.play()
        }

        func stop() {
            player.pause()
            player.replaceCurrentItem(with: nil)
            obs.forEach(NotificationCenter.default.removeObserver)
            obs = []
            status = nil
        }
    }
}

/// 专辑页大封面上面叠一层动态封面
struct AlbumMotionOverlay: View {
    var album: MusicAlbum
    @State private var url: URL?
    var body: some View {
        ZStack {
            if let url { MotionCoverView(url: url).id(url) }
        }
        .allowsHitTesting(false)
        .task(id: album.id) { url = await MotionCoverStore.shared.url(for: album) }
    }
}

/// 1.23.152 播放页封面上叠动态封面（按当前歌曲所在专辑找，同专辑页的规则）
struct TrackMotionOverlay: View {
    var track: MusicTrack
    @State private var url: URL?
    var body: some View {
        ZStack {
            if let url { MotionCoverView(url: url).id(url).transition(.opacity) }
        }
        .allowsHitTesting(false)
        .task(id: track.albumKey) {
            url = nil
            guard let a = MusicStore.shared.album(track.albumKey) else { return }
            let u = await MotionCoverStore.shared.url(for: a)
            withAnimation(.easeInOut(duration: 0.4)) { url = u }
        }
    }
}
