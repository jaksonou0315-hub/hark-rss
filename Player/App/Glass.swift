import SwiftUI
import ImageIO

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
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}

struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

struct AuroraBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.05, blue: 0.12), Color(red: 0.10, green: 0.04, blue: 0.16), Color(red: 0.02, green: 0.09, blue: 0.14)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Color.pink.opacity(0.28)).frame(width: 340).blur(radius: 110).offset(x: -130, y: -300)
            Circle().fill(Color.cyan.opacity(0.22)).frame(width: 320).blur(radius: 110).offset(x: 150, y: 280)
            Circle().fill(Color.indigo.opacity(0.3)).frame(width: 260).blur(radius: 90).offset(x: 120, y: -60)
        }
        .ignoresSafeArea()
    }
}

/// 设置 › 海报墙 › 海报保存质量. Only posters / episode stills follow it; hero backdrops stay 1400 px.
enum PosterQuality: String, CaseIterable, Identifiable {
    case small, standard, high, original
    var id: String { rawValue }
    static var current: PosterQuality { PosterQuality(rawValue: UserDefaults.standard.string(forKey: "posterQuality") ?? "") ?? .standard }
    var label: String {
        switch self { case .small: "省空间"; case .standard: "标准"; case .high: "高清"; case .original: "原图" }
    }
    var detail: String {
        switch self {
        case .small: "300 像素 · 每张约 20 KB"
        case .standard: "400 像素 · 每张约 40 KB"
        case .high: "600 像素 · 每张约 80 KB"
        case .original: "TMDB 780 像素原文件 · 每张约 150 KB"
        }
    }
    /// TMDB size segment to download for a poster
    var tmdbSize: String {
        switch self { case .small: "w342"; case .standard: "w500"; case .high: "w780"; case .original: "w780" }
    }
    /// longest edge kept on disk (nil = keep the downloaded bytes untouched)
    var diskPixel: Int? {
        switch self { case .small: 300; case .standard: 400; case .high: 600; case .original: nil }
    }
    var jpegQuality: CGFloat {
        switch self { case .small: 0.72; case .standard: 0.82; case .high: 0.9; case .original: 0.9 }
    }
    /// decoded size kept in memory / drawn (originals are still decoded small so the wall doesn't eat RAM)
    var displayPixel: Int { min(diskPixel ?? 600, 600) }
}

/// Poster loader: memory cache → own disk cache (Caches/posters, small pre-sized JPEGs that survive relaunch)
/// → network (shared in-flight loads, retries). Disk hits show on the first frame after launch like Infuse/VidHub.
@MainActor
final class PosterCache {
    static let shared = PosterCache()
    private let mem: NSCache<NSURL, UIImage> = { let c = NSCache<NSURL, UIImage>(); c.totalCostLimit = 160 << 20; return c }()
    private var inflight: [URL: Task<UIImage?, Never>] = [:]
    func clearMemory() { mem.removeAllObjects() }
    nonisolated static let dir: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("posters", isDirectory: true)
    nonisolated static func clearDisk() {
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: u) }
    }
    /// Own session so on-screen posters don't queue behind background precache / TMDB API calls on URLSession.shared.
    nonisolated static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = nil                      // we keep our own pre-sized copies; no need to store full-size bodies twice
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
    nonisolated static func maxPixel(_ u: URL) -> Int { isBackdrop(u) ? 1400 : PosterQuality.current.displayPixel }
    /// TMDB poster URLs are stored as w500; download the size the chosen quality needs (cache key stays the stored URL).
    nonisolated static func networkURL(_ u: URL) -> URL {
        let s = u.absoluteString
        guard s.hasPrefix("https://image.tmdb.org/t/p/w500/") else { return u }
        return URL(string: s.replacingOccurrences(of: "/t/p/w500/", with: "/t/p/\(PosterQuality.current.tmdbSize)/")) ?? u
    }
    nonisolated static func file(_ u: URL) -> URL {
        // FNV-1a 64 of the URL string: stable across launches (Hasher is seeded per process)
        var h: UInt64 = 0xcbf29ce484222325
        for b in u.absoluteString.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return dir.appendingPathComponent(String(h, radix: 16) + ".jpg")
    }
    /// Decode straight to display size (ImageIO thumbnail) instead of full decode + preparingForDisplay.
    nonisolated static func downsample(_ d: Data, maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return UIImage(data: d) }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return UIImage(data: d) }
        return UIImage(cgImage: cg)
    }
    nonisolated static func readDisk(_ u: URL) -> UIImage? {
        guard let d = try? Data(contentsOf: file(u)) else { return nil }
        return downsample(d, maxPixel: maxPixel(u))
    }
    nonisolated static func onDisk(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: file(u).path) }
    /// Network fetch → pre-sized image, written to disk. Never touches the memory cache (safe for background precache).
    nonisolated static func fetch(_ u: URL, attempts: Int = 3, background: Bool = false) async -> UIImage? {
        for attempt in 0..<attempts {
            var r = URLRequest(url: networkURL(u), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            r.setValue("image/*", forHTTPHeaderField: "Accept")
            r.networkServiceType = background ? .background : .responsiveData
            if let (d, resp) = try? await (background ? bgSession : session).data(for: r),
               (resp as? HTTPURLResponse).map({ $0.statusCode < 400 }) ?? true,
               let img = downsample(d, maxPixel: maxPixel(u)) {
                let q = PosterQuality.current
                let out: Data?
                if isBackdrop(u) { out = img.jpegData(compressionQuality: 0.85) }
                else if let px = q.diskPixel { out = (px == maxPixel(u) ? img : downsample(d, maxPixel: px))?.jpegData(compressionQuality: q.jpegQuality) }
                else { out = d }
                if let out {
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try? out.write(to: file(u), options: .atomic)
                }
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
    /// Memory or disk only, no network. Fast enough to show without a placeholder flash.
    func loadLocal(_ u: URL) async -> UIImage? {
        if let i = cached(u) { return i }
        guard let img = await Task.detached(priority: .userInitiated, operation: { PosterCache.readDisk(u) }).value else { return nil }
        remember(img, u)
        return img
    }
    func load(_ u: URL) async -> UIImage? {
        if let i = cached(u) { return i }
        if let t = inflight[u] { return await t.value }
        let t = Task.detached(priority: .userInitiated) { () -> UIImage? in
            if let i = PosterCache.readDisk(u) { return i }
            return await PosterCache.fetch(u)
        }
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
            if let c = PosterCache.shared.cached(url) { image = c; return }
            // saved copy on disk: show at once, no fade
            if let d = await PosterCache.shared.loadLocal(url) { image = d; return }
            image = nil
            // a failed load (busy network while matching) retries while the tile stays on screen
            for (n, wait) in ([0, 3, 8, 20, 45] as [UInt64]).enumerated() {
                if wait > 0 { try? await Task.sleep(nanoseconds: wait * 1_000_000_000) }
                if Task.isCancelled { return }
                if let i = await PosterCache.shared.load(url) { withAnimation(.easeOut(duration: 0.2)) { image = i }; return }
                // first try failed: show the fallback meanwhile; a later success still replaces it
                if n == 0, let fallback, image == nil, let f = await PosterCache.shared.load(fallback) {
                    withAnimation(.easeOut(duration: 0.2)) { image = f }
                    return
                }
            }
        }
    }
}
