import SwiftUI
import AVFoundation

// MARK: - 1.23.71 专辑动态封面（用户 2026-12-08「都加吧 优先读取文件夹的 cover.mp4」）
// 优先：专辑文件夹里的 cover.mp4 / folder.mov（扫描时存进 Covers 目录；
// 594 起也认 tall_animated_artwork / animated_artwork 含扩展名变体，见 Music.swift）
// 其次：Apple Music 的动态封面（editorialVideo，非官方接口，拿不到就安静地用静态图）
// 594：在线视频下载落盘 Covers 缓存，命中先用本地文件，下载失败回退在线流，流再失败只剩静态图
// 596：歌手页动态海报同理（本地歌手文件夹动态文件优先，其次 Apple 歌手 editorialVideo）

@MainActor
final class MotionCoverStore {
    static let shared = MotionCoverStore()
    private let key = "music.motionCover.am"           // 专辑 → Apple Music 视频地址（"" = 查过没有）
    private let artistKey596 = "music.motionCover.artist596"   // 歌手 → Apple Music 动态海报地址（"" = 查过没有）
    private var cache: [String: String]
    private var artistCache596: [String: String]
    private var token: String?
    private var inflight: [String: Task<URL?, Never>] = [:]
    private var downloads594: [String: Task<URL, Never>] = [:]   // 594 在线视频落盘去重（Covers 文件名 → 下载任务）

    init() {
        cache = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        artistCache596 = (UserDefaults.standard.dictionary(forKey: artistKey596) as? [String: String]) ?? [:]
    }

    private var onlineOn594: Bool {
        UserDefaults.standard.object(forKey: "music.motionCover.online") as? Bool ?? true
    }

    /// 有本地 cover.mp4 就用本地的，否则查 Apple Music
    func url(for album: MusicAlbum) async -> URL? {
        if let m = album.tracks.lazy.compactMap(\.motionCover).first {
            let u = MusicStore.coverURL(m)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        guard onlineOn594 else { return nil }
        let k = (album.artist + "|" + album.title).lowercased()
        // 594 已知在线地址：先命中 Covers 本地缓存，没有就下载落盘，失败回退在线流
        if let v = cache[k] {
            guard !v.isEmpty, let remote = URL(string: v) else { return nil }
            return await cachedLocal594(key: k, remote: remote)
        }
        if let t = inflight[k] { return await t.value }
        let t = Task<URL?, Never> { [weak self] in
            let found = await Self.lookup(artist: album.artist, title: album.title, token: { await self?.getToken() })
            await MainActor.run {
                // 网络失败（nil 且没确认「没有」）不记，下次再查
                if let found { self?.save(k, found.url?.absoluteString ?? "") }
                self?.inflight[k] = nil
            }
            guard let remote = found?.url else { return nil }
            return await self?.cachedLocal594(key: k, remote: remote)
        }
        inflight[k] = t
        return await t.value
    }

    /// 596 歌手页动态海报：本地歌手文件夹动态文件（扫描存进 Covers）优先，
    /// 其次 Apple Music 歌手 editorialVideo（竖版优先）；都没有返回 nil，页面用静态大图
    func artistURL596(name: String, albums: [MusicAlbum]) async -> URL? {
        if let m = albums.flatMap(\.tracks).lazy.compactMap(\.artistMotionCover).first {
            let u = MusicStore.coverURL(m)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        guard onlineOn594 else { return nil }
        let k = name.lowercased()
        if let v = artistCache596[k] {
            guard !v.isEmpty, let remote = URL(string: v) else { return nil }
            return await cachedLocal594(key: "artist|" + k, remote: remote)
        }
        let ik = "artist|" + k
        if let t = inflight[ik] { return await t.value }
        let t = Task<URL?, Never> { [weak self] in
            let found = await Self.lookupArtist596(name: name, token: { await self?.getToken() })
            await MainActor.run {
                if let found { self?.saveArtist596(k, found.url?.absoluteString ?? "") }
                self?.inflight[ik] = nil
            }
            guard let remote = found?.url else { return nil }
            return await self?.cachedLocal594(key: ik, remote: remote)
        }
        inflight[ik] = t
        return await t.value
    }

    private func saveArtist596(_ k: String, _ v: String) {
        artistCache596[k] = v
        UserDefaults.standard.set(artistCache596, forKey: artistKey596)
    }

    /// 594 在线动态视频落盘 Covers：命中本地文件直接用；没命中下载 mp4/mov/m4v 变体存好再用；
    /// 下载/落盘失败回退在线流地址（流再播不了，MotionCoverView 不淡入，底下静态图还在）。
    /// m3u8 等流媒体清单不落盘，直接流。
    private func cachedLocal594(key: String, remote: URL) async -> URL {
        let ext = remote.pathExtension.lowercased()
        guard ["mp4", "mov", "m4v"].contains(ext) else { return remote }
        let name = "motion594-" + Hash.md5(key + "|" + remote.absoluteString) + "." + ext
        let local = MusicStore.coverDir.appendingPathComponent(name)
        if Self.fileOK594(local) { return local }
        if let t = downloads594[name] { return await t.value }
        let t = Task<URL, Never> { await Self.download594(remote, to: local) }
        downloads594[name] = t
        let u = await t.value
        downloads594[name] = nil
        return u
    }

    nonisolated private static func fileOK594(_ u: URL) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.intValue ?? 0
        return size > 1000
    }

    nonisolated private static func download594(_ remote: URL, to local: URL) async -> URL {
        var req = URLRequest(url: remote)
        req.timeoutInterval = 30
        guard let (tmp, resp) = try? await URLSession.shared.download(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200, fileOK594(tmp) else { return remote }
        try? FileManager.default.createDirectory(at: MusicStore.coverDir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: local)
        do {
            try FileManager.default.moveItem(at: tmp, to: local)
            return local
        } catch { return remote }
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
            return Found(url: editorialVideoURL596(a, tall: false))
        }
        return Found(url: nil)
    }

    /// 596 Apple Music 歌手动态海报：先用别名系统已存的 artistId，没有就 iTunes 按名精确匹配；
    /// 再查 catalog artists 的 editorialVideo，竖版（tall）优先。nil = 网络出错，不记缓存
    nonisolated private static func lookupArtist596(name: String, token: () async -> String?) async -> Found? {
        let norm: (String) -> String = { $0.lowercased().filter { $0.isLetter || $0.isNumber } }
        if let stored = (UserDefaults.standard.dictionary(forKey: "music.artistAppleId") as? [String: String])?[name.lowercased()],
           !stored.isEmpty {
            return await artistVideo596(id: stored, token: token)
        }
        var id: String?
        do {
            var answered = false
            for cc in ["cn", "us"] where id == nil {
                var c = URLComponents(string: "https://itunes.apple.com/search")!
                c.queryItems = [.init(name: "term", value: name), .init(name: "entity", value: "musicArtist"),
                                .init(name: "attribute", value: "artistTerm"), .init(name: "limit", value: "10"),
                                .init(name: "country", value: cc)]
                guard let u = c.url, let (d, resp) = try? await URLSession.shared.data(from: u),
                      (resp as? HTTPURLResponse)?.statusCode == 200,
                      let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let rs = j["results"] as? [[String: Any]] else { continue }
                answered = true
                let want = norm(name)
                if let hit = rs.first(where: { norm($0["artistName"] as? String ?? "") == want && !want.isEmpty }),
                   let aid = hit["artistId"] as? Int {
                    id = String(aid)
                }
            }
            guard let id else { return answered ? Found(url: nil) : nil }
            return await artistVideo596(id: id, token: token)
        }
    }

    nonisolated private static func artistVideo596(id: String, token: () async -> String?) async -> Found? {
        guard let tk = await token() else { return nil }
        for sf in ["cn", "us"] {
            var r = URLRequest(url: URL(string: "https://amp-api.music.apple.com/v1/catalog/\(sf)/artists/\(id)?extend=editorialVideo")!)
            r.setValue("Bearer " + tk, forHTTPHeaderField: "Authorization")
            r.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
            guard let (d, resp) = try? await URLSession.shared.data(for: r) else { return nil }
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let a = (j["data"] as? [[String: Any]])?.first?["attributes"] as? [String: Any] else { continue }
            return Found(url: editorialVideoURL596(a, tall: true))
        }
        return Found(url: nil)
    }

    /// editorialVideo 里挑视频地址：专辑方版优先、歌手竖版优先，mp4 变体优先（594 落盘缓存）；
    /// 已知键名都没有时扫全部子项，按 tall/square 关键词排序兜底
    nonisolated private static func editorialVideoURL596(_ attrs: [String: Any], tall: Bool) -> URL? {
        guard let ev = attrs["editorialVideo"] as? [String: Any] else { return nil }
        let preferred = tall
            ? ["motionTallVideo3x4", "motionDetailTall", "motionArtistTall",
               "motionSquareVideo1x1", "motionDetailSquare", "motionArtistSquare"]
            : ["motionDetailSquare", "motionSquareVideo1x1", "motionArtistSquare",
               "motionDetailTall", "motionTallVideo3x4", "motionArtistTall"]
        var candidates: [(key: String, url: URL)] = []
        for k in preferred {
            if let v = (ev[k] as? [String: Any])?["video"] as? String, let u = URL(string: v) {
                candidates.append((k, u))
            }
        }
        if candidates.isEmpty {
            for (k, v) in ev {
                if let s = (v as? [String: Any])?["video"] as? String, let u = URL(string: s) {
                    candidates.append((k, u))
                }
            }
            func score(_ k: String) -> Int {
                let l = k.lowercased()
                if tall { return l.contains("tall") ? 0 : l.contains("square") ? 1 : 2 }
                return l.contains("square") ? 0 : l.contains("tall") ? 1 : 2
            }
            candidates.sort { score($0.key) < score($1.key) }
        }
        return candidates.first { $0.url.pathExtension.lowercased() == "mp4" }?.url ?? candidates.first?.url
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

/// 596 歌手页大图上面叠一层动态海报（本地歌手文件夹优先，其次 Apple 歌手 editorialVideo；
/// 静音循环、加载好才淡入、失败只剩静态大图；不挡文字不吃点击）
struct ArtistMotionOverlay596: View {
    var name: String
    var albums: [MusicAlbum]
    @State private var url: URL?
    var body: some View {
        // 本地动态文件变化（重扫后补上）也要重新取，故 task id 带上本地文件名
        let local = albums.flatMap(\.tracks).lazy.compactMap(\.artistMotionCover).first ?? ""
        ZStack {
            if let url { MotionCoverView(url: url).id(url).transition(.opacity) }
        }
        .allowsHitTesting(false)
        .task(id: name + "|" + local) {
            url = nil
            let u = await MotionCoverStore.shared.artistURL596(name: name, albums: albums)
            withAnimation(.easeInOut(duration: 0.4)) { url = u }
        }
    }
}
