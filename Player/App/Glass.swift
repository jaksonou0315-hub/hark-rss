import SwiftUI
import ImageIO
import Combine

extension View {
    /// Liquid Glass on iOS 26, frosted material on older systems.
    @ViewBuilder
    func glass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.18), lineWidth: 0.7))
                .background(shape.fill((tint ?? .clear).opacity(0.6)))
        }
    }

    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        }
    }

    @ViewBuilder
    func minimizingTabBar() -> some View {
        if #available(iOS 26.0, *) {
            // 1.23.150 iOS 27 SDK 起搜索标签默认并进标签栏；加 searchTabSelection 让搜索 / 添加回到右侧独立圆形按钮（同 1.23.142 及之前的样子）
            self.tabBarMinimizeBehavior(.onScrollDown).tabViewSearchActivation(.searchTabSelection)
        } else {
            self
        }
    }
}

/// 1.23.309 不再用 GlassEffectContainer 包内容卡片：真机证明容器会把玻璃合并层
/// 盖到卡片文字/图标之上折射（收藏六格、排行榜行、歌手常听行整片模糊看不清）。
/// 容器只适合玻璃本身就是元素（工具栏圆钮组）的场景；内容卡片各自 glassEffect
/// 做 background、内容在玻璃之上，才是正确层级。此处直通，保留调用点结构。
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    var body: some View { content }
}

struct AuroraBackground: View {
    private func glow(_ c: Color, _ a: Double, _ d: CGFloat) -> some View {
        RadialGradient(colors: [c.opacity(a), c.opacity(a * 0.45), c.opacity(0)], center: .center, startRadius: 0, endRadius: d * 0.95)
            .frame(width: d * 2, height: d * 2)
    }
    // 1.23.131 统一成媒体库的放大海报毛玻璃（VideoBackdrop），旧极光渐变不用了
    var body: some View { VideoBackdrop() }
    var oldBody: some View {
        // the glows sit in an overlay so their 500–700 pt frames never widen the page (a ZStack sized itself to them
        // and pushed 文件源's list off the left edge, 1.22.83)
        LinearGradient(colors: [Color(red: 0.05, green: 0.05, blue: 0.12), Color(red: 0.10, green: 0.04, blue: 0.16), Color(red: 0.02, green: 0.09, blue: 0.14)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                ZStack {
                    // soft glows as radial gradients instead of three 100-pt live blurs (heat / lag, 2026-11-30)
                    glow(.pink, 0.28, 340).offset(x: -130, y: -300)
                    glow(.cyan, 0.22, 320).offset(x: 150, y: 280)
                    glow(.indigo, 0.30, 260).offset(x: 120, y: -60)
                }
            }
            .clipped()
            .drawingGroup(opaque: true)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

/// Poster sizes (same defaults as OmniPlay: TMDB w500 file kept as downloaded, decoded to 640 px for display).
/// The old 设置 › 海报保存质量 picker is gone (1.22.30).
enum PosterSpec {
    /// cards and the detail poster are ≤ ~320 pt, so 640 px covers Retina
    static let displayPixel = 640
    static let backdropPixel = 1400
    /// one-time: drop posters saved under the old quality setting (300–600 px re-encodes) so they come back as w500 originals
    static func migrateFromQualitySetting() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "poster.w500original") else { return }
        d.set(true, forKey: "poster.w500original")
        d.removeObject(forKey: "posterQuality")
        guard !((try? FileManager.default.contentsOfDirectory(atPath: PosterCache.dir.path)) ?? []).isEmpty else { return }
        PosterCache.clearDisk()
        ScanLog.log(.info, "海报改为固定 w500 原图，旧质量设置下保存的海报已清除，后台重新下载")
    }
}

extension Notification.Name {
    /// object: the poster URL whose file just landed on disk. Only the card showing that URL reloads.
    static let posterReady = Notification.Name("hark.posterReady")
}

/// 1.23.69：每张海报一条自己的通道。以前全局广播，每下完一张，屏幕上所有格子都被叫醒比对一次。
@MainActor
enum PosterBus {
    private static var subs: [URL: PassthroughSubject<URL, Never>] = [:]
    static func channel(_ u: URL?) -> AnyPublisher<URL, Never> {
        guard let u else { return Empty().eraseToAnyPublisher() }
        if let s = subs[u] { return s.eraseToAnyPublisher() }
        let s = PassthroughSubject<URL, Never>(); subs[u] = s
        return s.eraseToAnyPublisher()
    }
    static func ready(_ u: URL) {
        guard let s = subs.removeValue(forKey: u) else { return }   // 没有格子在等这张就什么都不做
        s.send(u)
    }
}

/// Poster loader: memory cache → own disk cache (Caches/posters, w500 files that survive relaunch)
/// → network (shared in-flight loads, retries). Disk hits show on the first frame after launch like Infuse/VidHub.
@MainActor
final class PosterCache {
    static let shared = PosterCache()
    /// a 640 px poster is ~1 MB decoded; 300 of them keeps two or three screens of a wall without eating an iPhone's RAM
    private let mem: NSCache<NSURL, UIImage> = { let c = NSCache<NSURL, UIImage>(); c.countLimit = 300; c.totalCostLimit = 256 << 20; return c }()
    private var inflight: [URL: Task<UIImage?, Never>] = [:]
    /// disk decodes shared by every card asking for the same file; cancelled when no card is waiting any more
    private var decoding: [URL: (task: Task<UIImage?, Never>, waiters: Int)] = [:]
    private var prefetchGen = 0
    func clearMemory() { mem.removeAllObjects() }
    /// 1.23.75 退到后台：内存里的海报降到 40 MB，系统就不容易把我们杀掉（以前切出去再回来要重新启动）；回前台恢复，磁盘缓存还在，海报很快回来
    private init() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                PosterCache.shared.mem.totalCostLimit = 40 << 20
                URLCache.shared.memoryCapacity = 0
            }
        }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PosterCache.shared.mem.totalCostLimit = 256 << 20; URLCache.shared.memoryCapacity = 64 << 20 }
        }
        nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PosterCache.shared.mem.removeAllObjects() }
        }
    }
    nonisolated static let dir: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("posters", isDirectory: true)
    nonisolated static func clearDisk() {
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: u) }
    }
    /// Own session so on-screen posters don't queue behind background precache / TMDB API calls on URLSession.shared.
    nonisolated static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = nil                      // we keep our own copies; no need to store bodies twice
        c.httpMaximumConnectionsPerHost = 8
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()
    /// Background precache lane: few connections, low priority, so on-screen posters always go first.
    nonisolated static let bgSession: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = nil
        c.httpMaximumConnectionsPerHost = 2
        c.timeoutIntervalForRequest = 30
        c.networkServiceType = .background
        return URLSession(configuration: c)
    }()
    nonisolated static func isBackdrop(_ u: URL) -> Bool { u.absoluteString.contains("/w1280") || u.absoluteString.contains("/w780") }
    nonisolated static func maxPixel(_ u: URL) -> Int { isBackdrop(u) ? PosterSpec.backdropPixel : PosterSpec.displayPixel }
    nonisolated static func networkURL(_ u: URL) -> URL { viaProxy(u, Hosts.proxied) }
    /// V11 TMDB 图片直连失败就改走 https://wsrv.nl/?url=…，记住哪个能用（存 UserDefaults）
    final class Hosts: @unchecked Sendable {
        private static let lock = NSLock()
        private static var v = UserDefaults.standard.bool(forKey: "img.wsrv")
        static var proxied: Bool {
            get { lock.lock(); defer { lock.unlock() }; return v }
            set { lock.lock(); let ch = v != newValue; v = newValue; lock.unlock(); if ch { UserDefaults.standard.set(newValue, forKey: "img.wsrv") } }
        }
    }
    nonisolated static func proxyable(_ u: URL) -> Bool { (u.host ?? "").hasSuffix("tmdb.org") }
    nonisolated static func viaProxy(_ u: URL, _ on: Bool) -> URL {
        guard on, proxyable(u), let q = u.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let p = URL(string: "https://wsrv.nl/?url=" + q) else { return u }
        return p
    }
    nonisolated static func file(_ u: URL) -> URL {
        // FNV-1a 64 of the URL string: stable across launches (Hasher is seeded per process)
        var h: UInt64 = 0xcbf29ce484222325
        for b in u.absoluteString.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return dir.appendingPathComponent(String(h, radix: 16) + ".jpg")
    }
    /// Decode straight to display size (ImageIO thumbnail) instead of full decode + preparingForDisplay.
    nonisolated static func downsample(_ d: Data, maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
    /// Disk → display-size image. A file that no longer decodes is deleted so the next load downloads it again.
    /// V12 本地 NFO 图片另存一份在 Application Support（系统清 Caches 后从这里补回，不用重读网盘）
    nonisolated static let durableDir: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("nfo-images", isDirectory: true)
    nonisolated static func durable(_ u: URL) -> URL { durableDir.appendingPathComponent(file(u).lastPathComponent) }
    nonisolated static func readDisk(_ u: URL) -> UIImage? {
        let f = file(u)
        var data = try? Data(contentsOf: f)
        if data == nil, !(u.scheme ?? "").hasPrefix("http"), let b = try? Data(contentsOf: durable(u)) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? b.write(to: f, options: .atomic)
            data = b
        }
        guard let d = data else { return nil }
        if let img = downsample(d, maxPixel: maxPixel(u)) { return img }
        try? FileManager.default.removeItem(at: f)
        ScanLog.fail(.poster, "本地图片损坏，已删除等待重下：\(u.absoluteString)")
        return nil
    }
    nonisolated static func onDisk(_ u: URL) -> Bool {
        FileManager.default.fileExists(atPath: file(u).path) || (!(u.scheme ?? "").hasPrefix("http") && FileManager.default.fileExists(atPath: durable(u).path))
    }
    /// Network fetch → display-size image; the validated file goes to disk. Never touches the memory cache.
    nonisolated static func fetch(_ u: URL, attempts: Int = 3, background: Bool = false) async -> UIImage? {
        for attempt in 0..<attempts {
            if Task.isCancelled { return nil }
            // V11 奇数次重试换另一条路（直连 ↔ wsrv.nl），成功的那条记下来以后优先
            let useProxy = attempt % 2 == 0 ? Hosts.proxied : !Hosts.proxied
            var r = URLRequest(url: viaProxy(u, useProxy), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            r.setValue("image/*", forHTTPHeaderField: "Accept")
            r.networkServiceType = background ? .background : .responsiveData
            if let (d, resp) = try? await (background ? bgSession : session).data(for: r),
               (resp as? HTTPURLResponse).map({ $0.statusCode < 400 }) ?? true,
               let img = downsample(d, maxPixel: maxPixel(u)) {
                // posters / stills: keep the w500 (w300) bytes as downloaded; hero backdrops re-encoded at display size
                let out: Data? = isBackdrop(u) ? img.jpegData(compressionQuality: 0.85) : d
                if let out {
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try? out.write(to: file(u), options: .atomic)
                }
                if proxyable(u), useProxy != Hosts.proxied { Hosts.proxied = useProxy }
                ScrapeFailures.shared.clear(.image(u))
                Task { @MainActor in PosterBus.ready(u) }
                return img
            }
            if attempt == attempts - 1 { ScanLog.fail(.poster, "下载失败（\(attempts) 次）：\(networkURL(u).absoluteString)") }
            if attempt < attempts - 1 { try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 800_000_000) }
        }
        return nil
    }
    func cached(_ u: URL) -> UIImage? { mem.object(forKey: u as NSURL) }
    private func remember(_ img: UIImage, _ u: URL) {
        mem.setObject(img, forKey: u as NSURL, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4))
    }
    /// Memory or disk only, no network. Concurrent asks for one file share a single background decode;
    /// when every asking card has scrolled away (its task cancelled) the decode is cancelled too.
    func loadLocal(_ u: URL) async -> UIImage? {
        if let i = cached(u) { return i }
        let t: Task<UIImage?, Never>
        if let d = decoding[u] {
            t = d.task
            decoding[u] = (t, d.waiters + 1)
        } else {
            t = Task.detached(priority: .userInitiated) { Task.isCancelled ? nil : PosterCache.readDisk(u) }
            decoding[u] = (t, 1)
        }
        let img = await withTaskCancellationHandler {
            await t.value
        } onCancel: {
            Task { @MainActor in PosterCache.shared.dropWaiter(u, t, cancel: true) }
        }
        if !Task.isCancelled { dropWaiter(u, t, cancel: false) }
        if let img, cached(u) == nil { remember(img, u) }
        return img
    }
    private func dropWaiter(_ u: URL, _ t: Task<UIImage?, Never>, cancel: Bool) {
        guard let d = decoding[u], d.task == t else { return }
        if d.waiters <= 1 {
            decoding[u] = nil
            if cancel { t.cancel() }
        } else {
            decoding[u] = (t, d.waiters - 1)
        }
    }
    func load(_ u: URL) async -> UIImage? {
        if let i = await loadLocal(u) { return i }
        if Task.isCancelled { return nil }
        if let t = inflight[u] { return await t.value }
        let t = Task.detached(priority: .userInitiated) { await PosterCache.fetch(u) }
        inflight[u] = t
        let img = await t.value
        inflight[u] = nil
        if let img { remember(img, u) }
        return img
    }
    /// Launch: decode the first screens' posters from disk into memory before the shelves draw them.
    func warm(_ urls: [URL]) async {
        let list = urls.filter { cached($0) == nil }
        let imgs = await withTaskGroup(of: (URL, UIImage?).self) { g -> [(URL, UIImage?)] in
            var out: [(URL, UIImage?)] = [], it = list.makeIterator(), running = 0
            while running < 4, let u = it.next() { g.addTask { (u, PosterCache.readDisk(u)) }; running += 1 }
            while let r = await g.next() {
                out.append(r)
                if let u = it.next() { g.addTask { (u, PosterCache.readDisk(u)) } }
            }
            return out
        }
        for (u, i) in imgs { if let i { remember(i, u) } }
    }
    /// Next screen of a poster wall: read + decode up to 240 saved posters into memory on a low-priority lane
    /// (disk only, no network). A newer call (sort / search / scroll changed) makes the older one stop.
    func prefetch(_ urls: [URL]) {
        prefetchGen += 1
        let gen = prefetchGen
        var seen = Set<URL>()
        let list = urls.prefix(240).filter { seen.insert($0).inserted && cached($0) == nil }
        guard !list.isEmpty else { return }
        Task(priority: .utility) { @MainActor in
            var i = 0
            while i < list.count {
                guard gen == self.prefetchGen else { return }
                let chunk = list[i..<min(i + 2, list.count)].filter { self.cached($0) == nil && self.decoding[$0] == nil }
                i += 2
                guard !chunk.isEmpty else { continue }
                let got = await withTaskGroup(of: (URL, UIImage?).self) { g -> [(URL, UIImage?)] in
                    for u in chunk { g.addTask(priority: .utility) { (u, PosterCache.onDisk(u) ? PosterCache.readDisk(u) : nil) } }
                    var out: [(URL, UIImage?)] = []
                    for await r in g { out.append(r) }
                    return out
                }
                guard gen == self.prefetchGen else { return }
                for (u, img) in got { if let img, self.cached(u) == nil { self.remember(img, u) } }
            }
        }
    }
}

/// Episode thumbnail: 单集缩略图 → TMDB 横屏海报 (also when the still fails to load) → 竖版海报 on a blurred copy of itself.
struct EpisodeThumb: View {
    var still: URL?
    var backdrop: URL?
    var poster: URL?
    var title: String = ""
    var body: some View {
        if let main = still ?? backdrop {
            PosterImage(url: main, title: title, fallback: still != nil ? (backdrop ?? poster) : poster)
        } else if let poster {
            ZStack {
                PosterImage(url: poster, title: "").blur(radius: 16).opacity(0.75)
                PosterImage(url: poster, title: title).aspectRatio(2 / 3, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)).padding(.vertical, 6)
            }
            .clipped()
        } else {
            PosterImage(url: nil, title: title)
        }
    }
}

struct PosterImage: View {
    var url: URL?
    var title: String
    /// shown instead when `url` can't be loaded (e.g. an episode still that 404s → the show's backdrop)
    var fallback: URL? = nil
    @State private var image: UIImage?
    var body: some View {
        let img = image ?? url.flatMap { PosterCache.shared.cached($0) }
        Group {
            if let img {
                // fill the frame but never spill past it: Color sizes to the proposed frame, the image is an overlay
                Color.clear.overlay { Image(uiImage: img).resizable().scaledToFill().allowsHitTesting(false) }.clipped()
            } else {
                ZStack {
                    LinearGradient(colors: [.indigo.opacity(0.6), .purple.opacity(0.4)], startPoint: .top, endPoint: .bottom)
                    VStack(spacing: 6) {
                        Image(systemName: "film").font(.title2)
                        Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center).lineLimit(3).padding(.horizontal, 6)
                    }
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let c = PosterCache.shared.cached(url) { if image !== c { image = c }; return }
            // saved copy on disk: show at once, no fade
            if let d = await PosterCache.shared.loadLocal(url) { image = d; return }
            if Task.isCancelled { return }
            image = nil
            // 3 automatic failures in a row: stop asking the network for it (刮削失败账本); still show the fallback
            if ScrapeFailures.shared.blocked(.image(url)) {
                if let fallback, let f = await loadFallback(fallback) { image = f }
                return
            }
            // a failed load (busy network while matching) retries while the tile stays on screen
            for (n, wait) in ([0, 3, 8, 20, 45] as [UInt64]).enumerated() {
                if wait > 0 { try? await Task.sleep(nanoseconds: wait * 1_000_000_000) }
                if Task.isCancelled { return }
                if let i = await PosterCache.shared.load(url) {
                    MenuGate.after("poster." + url.absoluteString) { withAnimation(.easeOut(duration: 0.2)) { image = i } }
                    return
                }
                if Task.isCancelled { return }
                // first try failed: show the fallback meanwhile; a later success still replaces it
                if n == 0, let fallback, image == nil, let f = await loadFallback(fallback) {
                    withAnimation(.easeOut(duration: 0.2)) { image = f }
                    break
                }
            }
            if !Task.isCancelled { ScrapeFailures.shared.fail(.image(url)) }
        }
        // a background download finished for this very URL: reload just this card, not the whole wall
        .onReceive(PosterBus.channel(url)) { u0 in
            // 1.23.69：已经有图就不换（以前后台预缓存每下完一张都把格子重绘一次，长按菜单开着时就会被弹回顶部）
            let u = u0
            guard u == url, image == nil, PosterCache.shared.cached(u) == nil else { return }
            Task {
                guard let i = await PosterCache.shared.loadLocal(u) else { return }
                MenuGate.after("poster." + u.absoluteString) { if image == nil { withAnimation(.easeOut(duration: 0.2)) { image = i } } }
            }
        }
    }

    private func loadFallback(_ u: URL) async -> UIImage? {
        if ScrapeFailures.shared.blocked(.image(u)) { return await PosterCache.shared.loadLocal(u) }
        if let i = await PosterCache.shared.load(u) { return i }
        if !Task.isCancelled { ScrapeFailures.shared.fail(.image(u)) }
        return nil
    }
}

/// 1.23.108：去掉 iOS 26 顶部滚动边缘模糊，改成从海报/封面取色的渐变，保证返回键和标题看得清
struct PosterTopFade: ViewModifier {
    var cover: String?
    /// 1.23.113 MV 页：磨砂底，内容不再从状态栏后面透出
    var blur = false
    /// 1.23.272 有声书首页自己铺封面色背景，不要这层顶部压暗
    var hidden = false
    @State private var tint: UIColor?
    func body(content: Content) -> some View {
        content
            .modifier(HideTopEdge())
            .overlay(alignment: .top) {
                GeometryReader { g in
                    let c = Self.dark(tint)
                    if blur {
                        Rectangle().fill(.ultraThinMaterial)
                            .overlay(c.opacity(0.35))
                            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                                                 startPoint: .top, endPoint: .bottom))
                            .frame(height: g.safeAreaInsets.top + 60)
                            .ignoresSafeArea(edges: .top)
                    } else {
                    LinearGradient(colors: [c.opacity(0.92), c.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: g.safeAreaInsets.top + 64)
                        .ignoresSafeArea(edges: .top)
                        .animation(.easeInOut(duration: 0.6), value: tint)
                    }
                }
                .allowsHitTesting(false)
                .opacity(hidden ? 0 : 1)
            }
            .task(id: cover) { tint = await CoverTint.color(cover) }
    }
    /// 海报主色压暗，保证白字可读
    static func dark(_ c: UIColor?) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard let c, c.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return Color(white: 0.08) }
        return Color(hue: h, saturation: min(s, 0.7), brightness: min(b, 0.32))
    }
}

private struct HideTopEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.scrollEdgeEffectHidden(true, for: [.top, .bottom]) } else { content }
    }
}

extension View {
    func posterTopFade(_ cover: String?, blur: Bool = false, hidden: Bool = false) -> some View { modifier(PosterTopFade(cover: cover, blur: blur, hidden: hidden)) }
    /// 1.23.116 大海报页去掉 iOS 26 顶部滚动边缘模糊
    func hideTopEdge() -> some View { modifier(HideTopEdge()) }
}

// MARK: - 1.23.122 全局毛玻璃（用户：所有界面都做成毛玻璃，以后新功能也一样）
// 新写的 Form / List 一律：Form { Group { … }.glassRows() }.glassPage()
extension View {
    /// 列表行：透明玻璃底（1.23.140 改成和「添加来源」一样的 Liquid Glass；行自己写了 listRowBackground 的以行为准）
    func glassRows() -> some View {
        modifier(GlassRowsMod())
    }
    /// 1.23.129 统一页面背景：所有 Form / List 页铺媒体库那套深色极光背景（AuroraBackground），去掉系统灰底。
    /// 以前铺的是音乐背景风格（随机海报 / 模糊封面），在文件源等页面变成灰色，和顶部接不上。
    /// 只有音乐播放页、专辑、歌手页继续跟封面色；影视详情页保留海报背景（它们不用这个）。
    /// 1.23.131 影视类页面（文件源、服务器、设置、搜索…）= 放大海报毛玻璃；音乐类页面传 music: true = 专辑封面毛玻璃
    func glassPage(music: Bool = false) -> some View {
        scrollContentBackground(.hidden)
            .background { if music { MusicBackdrop() } else { VideoBackdrop() } }
    }
    /// 1.23.129 公用页面背景（ScrollView / VStack 页面用）：新页面默认用它 + glassCard
    func appBackground() -> some View {
        background { AuroraBackground() }
    }
}

/// 1.23.140 全 App 统一「透明玻璃」：iOS 26 用 Liquid Glass（和添加来源页一样），更早系统退回 ultraThinMaterial + 细白边。
/// 以前的 ultraThinMaterial 在深色背景上发灰（用户 IMG_5150/5151），所有卡片 / 列表行都改用它。
struct GlassPane<S: Shape>: View {
    var shape: S
    var stroke = true
    // 1.23.145 玻璃更通透：低不透明度 + 背景模糊（material 只留 55%），让后面的渐变透出来；
    // 独立卡片加细白渐变边 + 柔和蓝青外发光（Form 分组行 stroke: false 不加，免得每行一条光边）。
    var body: some View {
        ZStack {
            if stroke {
                if #available(iOS 26.0, *) {
                    Color.clear.glassEffect(Glass.clear.tint(AmbientLight.glow.opacity(0.06)), in: shape)
                } else { flat }
            } else { flat }
        }
        .overlay {
            if stroke {
                shape.stroke(LinearGradient(colors: [.white.opacity(0.30), .white.opacity(0.06), AmbientLight.glow.opacity(0.18)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.7)
            }
        }
        .shadow(color: stroke ? AmbientLight.glow.opacity(0.16) : .clear, radius: 14)
    }
    @ViewBuilder private var flat: some View {
        shape.fill(.ultraThinMaterial).opacity(0.55)
        shape.fill(Color.white.opacity(0.04))
    }
}

/// 1.23.154 设置页（及其子页面）列表卡片改透明：SettingsView 注入 clearListRows
private struct ClearListRowsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var clearListRows: Bool { get { self[ClearListRowsKey.self] } set { self[ClearListRowsKey.self] = newValue } }
}
struct GlassRowsMod: ViewModifier {
    @Environment(\.clearListRows) private var clear
    func body(content: Content) -> some View {
        if clear { content.listRowBackground(Color.clear) }
        else { content.listRowBackground(GlassPane(shape: Rectangle(), stroke: false)) }
    }
}
