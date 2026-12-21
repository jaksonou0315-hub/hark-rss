import SwiftUI
import UIKit
import Combine
import ImageIO

// 1.23.252 补 ArtworkManager（只给音乐频道：音乐 / 有声书 / 播客封面、歌手照；影视海报 PosterCache、阅读封面不碰）
//
// 每张封面（或歌手照）三份素材，都按「封面字符串」（本地封面文件名或网络地址）做键：
//   - thumb：长边 512px，格子 / 列表 / 迷你条用
//   - hero ：长边 1200px（iPad 1600px），专辑页 / 歌手页顶部大图、播放页大封面用
//   - blur ：长边 200px 模糊小图（MusicBlur，沿用原来的 Caches/music-blur），背景用；主色 AlbumPaletteStore
// 读取顺序：内存（NSCache，有总量上限，收到内存警告清空、退到后台缩小）→ 磁盘（Caches/music-artwork/thumb|hero，JPEG）
//   → 源（本地封面文件 / 网络下载，网络只用内存型 URLCache，图片落盘只存我们自己缩好的 JPEG）。
// 解码一律用 ImageIO 缩略图（CGImageSourceCreateThumbnailAtIndex + MaxPixelSize + ShouldCacheImmediately），在后台线程解好，
// 主线程和 SwiftUI body 里只做 NSCache 查表，不解图、不算颜色。
// 同一键同时只有一个任务（actor 里的 in-flight 表合并并发请求）；网络图一次下载同时产出 thumb + hero 两份。
// 本地封面本来就是 ≤600px 的 JPEG（读标签 / 刮削时已缩好），不再另存磁盘副本；磁盘缓存只给网络图（Emby / Jellyfin / 歌手照 / 在线封面）。

enum ArtworkTier: String, Sendable {
    case thumb, hero
    case flow   // 658 Cover Flow 专用档（见 flowPixel）

    /// 目标长边像素（不是硬上限：源图更小就按源图）
    var maxPixel: Int {
        switch self {
        case .thumb: return ArtworkManager.thumbPixel
        case .hero: return ArtworkManager.heroPixel
        case .flow: return ArtworkManager.flowPixel
        }
    }
}

actor ArtworkManager {
    static let shared = ArtworkManager()

    static let thumbPixel = 512
    static let heroPixel = Device.isPad ? 1600 : 1200
    /// 658 Cover Flow 卡面约 231pt（440 屏 62% 宽减 inset），@3x 约 693px，
    /// 768px 足够清晰；原走 hero 1200px 一张约 5.8MB，48MB 缓存只装约 8 张，
    /// 预热 20 张前面的被挤掉滑回重解码。flow 档一张约 2.4MB。
    static let flowPixel = 768
    /// 磁盘缓存上限（只算 music-artwork；超了按最早写入的先删到 75%）
    static let diskLimit: Int64 = 400 << 20

    // MARK: 内存（NSCache 线程安全；任何线程同步查，只查表不解码）

    nonisolated(unsafe) static let thumbs: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>(); c.countLimit = 500; c.totalCostLimit = 80 << 20; return c
    }()
    /// 大图：1200² × 4 ≈ 5.8 MB 一张，48 MB 约 8 张（当前页 + 前后几页 + 播放页 + 预取的下一首 / 相邻专辑）
    nonisolated(unsafe) static let heroes: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>(); c.countLimit = 16; c.totalCostLimit = 48 << 20; return c
    }()

    /// 658 flow 缓存与预热对齐：中心 ±5 共 11 张，768²x4 约 2.4MB 一张，28MB 装得下
    nonisolated(unsafe) static let flows: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>(); c.countLimit = 11; c.totalCostLimit = 28 << 20; return c
    }()

    private static func cache(_ t: ArtworkTier) -> NSCache<NSString, UIImage> {
        switch t {
        case .thumb: return thumbs
        case .hero: return heroes
        case .flow: return flows
        }
    }
    private static func cost(_ i: UIImage) -> Int {
        guard let cg = i.cgImage else { return Int(i.size.width * i.size.height * i.scale * i.scale * 4) }
        return cg.bytesPerRow * cg.height
    }

    /// 只查内存（body / init 里可以调）
    static func cached(_ cover: String?, _ tier: ArtworkTier) -> UIImage? {
        guard let c = cover, !c.isEmpty else { return nil }
        return cache(tier).object(forKey: c as NSString)
    }

    static func remember(_ img: UIImage, _ cover: String, _ tier: ArtworkTier) {
        cache(tier).setObject(img, forKey: cover as NSString, cost: cost(img))
    }

    /// 存储与缓存页清理时
    static func clearMemory() {
        thumbs.removeAllObjects()
        heroes.removeAllObjects()
        flows.removeAllObjects()
        AlbumLook.clearBlurMemory()
    }

    // MARK: 内存压力

    nonisolated(unsafe) private static let observers: [NSObjectProtocol] = {
        let nc = NotificationCenter.default
        return [
            nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
                ArtworkManager.thumbs.removeAllObjects()
                ArtworkManager.heroes.removeAllObjects()
                ArtworkManager.flows.removeAllObjects()
                AlbumLook.clearBlurMemory()
            },
            // 退到后台：大图全丢、缩略图降到 16 MB（回前台从磁盘 / 本地文件很快补回）
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                ArtworkManager.heroes.removeAllObjects()
                ArtworkManager.flows.removeAllObjects()
                ArtworkManager.thumbs.totalCostLimit = 16 << 20
            },
            nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
                ArtworkManager.thumbs.totalCostLimit = 80 << 20
            },
        ]
    }()

    private init() {
        _ = Self.observers
    }

    // MARK: 合并并发请求

    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private var downloads: [String: Task<Data?, Never>] = [:]
    private var looks: [String: Task<AlbumLook.Look?, Never>] = [:]
    private var trimmed = false

    /// 拿一份素材：内存 → 磁盘 → 源。同一 tier + 键同时只跑一个后台任务，调用方取消不影响共享任务（结果照样进缓存）
    func image(_ cover: String, _ tier: ArtworkTier) async -> UIImage? {
        guard !cover.isEmpty else { return nil }
        if let i = Self.cached(cover, tier) { return i }
        let k = tier.rawValue + "|" + cover
        if let t = inflight[k] { return await t.value }
        if !trimmed { trimmed = true; Task.detached(priority: .background) { ArtworkManager.trimDisk() } }
        let t = Task.detached(priority: tier == .hero ? .userInitiated : .utility) { () -> UIImage? in   // 658 flow 预热 utility 降级
            await ArtworkManager.produce(cover, tier)
        }
        inflight[k] = t
        let r = await t.value
        inflight[k] = nil
        return r
    }

    /// 网络下载：同一地址同时只下一次（thumb / hero / 背景同时要也只下一份）
    func download(_ u: URL) async -> Data? {
        let k = u.absoluteString
        if let t = downloads[k] { return await t.value }
        let t = Task.detached(priority: .utility) { () -> Data? in
            var r = URLRequest(url: u, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
            r.setValue("image/*", forHTTPHeaderField: "Accept")
            guard let (d, resp) = try? await ArtworkManager.session.data(for: r),
                  (resp as? HTTPURLResponse).map({ $0.statusCode < 400 }) ?? true, !d.isEmpty else { return nil }
            return d
        }
        downloads[k] = t
        let r = await t.value
        downloads[k] = nil
        return r
    }

    /// 背景素材（模糊小图 + 主色）：内存 → 磁盘 → 用 thumb 后台生成；同一键同时只生成一次（点格子预取和页面共用）
    func look(_ key: String) async -> AlbumLook.Look? {
        guard !key.isEmpty else { return nil }
        if let t = looks[key] { return await t.value }
        let t = Task.detached(priority: .userInitiated) { () -> AlbumLook.Look? in
            await ArtworkManager.buildLook(key)
        }
        looks[key] = t
        let r = await t.value
        looks[key] = nil
        return r
    }

    // MARK: 生成（都在后台线程，不在 actor 上排队）

    /// 网络图专用 session：只用内存型 URLCache（16 MB，不落盘；图片落盘只存我们缩好的 JPEG）
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 0, directory: nil)
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.httpMaximumConnectionsPerHost = 4
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    private static func produce(_ cover: String, _ tier: ArtworkTier) async -> UIImage? {
        // 1.23.279 电台没台标：画柔和渐变台标图（不读文件、不落盘）
        if RadioArtImage.isKey(cover) {
            guard let img = RadioArtImage.render(cover, pixel: tier == .thumb ? 256 : (tier == .flow ? flowPixel : 600)) else { return nil }
            remember(img, cover, tier)
            return img
        }
        if cover.hasPrefix("http") {
            // 磁盘：先找要的这一份；要 thumb 而只有 hero 在盘上，从 hero 缩
            if let d = try? Data(contentsOf: diskFile(cover, tier)), let img = downsample(d, tier.maxPixel) {
                remember(img, cover, tier)
                return img
            }
            if tier == .thumb, let d = try? Data(contentsOf: diskFile(cover, .hero)), let img = downsample(d, tier.maxPixel) {
                remember(img, cover, tier)
                save(img, cover, .thumb)
                return img
            }
            // 658 flow：盘上有 hero 直接缩 768，不另存 flow 磁盘副本
            if tier == .flow, let d = try? Data(contentsOf: diskFile(cover, .hero)), let img = downsample(d, tier.maxPixel) {
                remember(img, cover, tier)
                return img
            }
            guard let u = URL(string: cover), let data = await shared.download(u) else { return nil }
            guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            // 一次下载出两份；658 flow 请求只出 flow+thumb，不顺带解 1200 hero
            if tier == .flow {
                let flow = downsample(src, flowPixel)
                let thumb = downsample(src, thumbPixel)
                if let flow { remember(flow, cover, .flow) }
                if let thumb { remember(thumb, cover, .thumb); save(thumb, cover, .thumb) }
                return flow ?? thumb
            }
            let thumb = downsample(src, thumbPixel)
            let hero = downsample(src, heroPixel)
            if let thumb { remember(thumb, cover, .thumb); save(thumb, cover, .thumb) }
            if let hero { remember(hero, cover, .hero); save(hero, cover, .hero) }
            return tier == .thumb ? (thumb ?? hero) : (hero ?? thumb)
        }
        // 本地封面文件（音乐库 / 有声书库 Covers 目录）
        if isBad(cover) { return nil }
        let url = MusicStore.coverURL(cover)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let img = downsample(src, tier.maxPixel) else { return nil }
        // 1.23.65 读坏的标签封面（雪花噪点）当作没有封面（沿用 MusicCoverCache 的判断，后台做）
        if MusicCoverCache.looksLikeNoise(img) { markBad(cover); return nil }
        remember(img, cover, tier)
        return img
    }

    private static func buildLook(_ key: String) async -> AlbumLook.Look? {
        await AlbumPaletteStore.ready()
        var cb = AlbumLook.cachedBlur(key)
        let cp = await AlbumPaletteStore.cached(key)
        if cb == nil, let d = MusicBlur.disk(key) { cb = d; AlbumLook.setBlur(d, key) }
        if let cb, cp != nil { return AlbumLook.Look(key: key, img: cb, pal: cp) }
        // 模糊图缩到 200px、主色 24×24，用 thumb（≤512px）就够，不解大图
        guard let src = await shared.image(key, .thumb), let cg = src.cgImage else {
            return cb.map { AlbumLook.Look(key: key, img: $0, pal: cp) }
        }
        let pal = cp == nil ? AlbumLook.dominant(cg) : nil
        let blur = cb == nil ? MusicBlur.make(src) : nil
        if let pal { await AlbumPaletteStore.put(pal, key) }
        if let blur { AlbumLook.setBlur(blur, key); MusicBlur.save(blur, key) }
        let img = blur ?? cb
        let p = pal ?? cp
        if img == nil && p == nil { return nil }
        return AlbumLook.Look(key: key, img: img, pal: p)
    }

    // MARK: ImageIO

    static func downsample(_ d: Data, _ maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return downsample(src, maxPixel)
    }

    /// 直接解到目标尺寸（不解整张原图），ShouldCacheImmediately 让解码在这里（后台）完成，显示时不再解
    static func downsample(_ src: CGImageSource, _ maxPixel: Int) -> UIImage? {
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: 磁盘（Caches/music-artwork/thumb|hero/<md5>.jpg）

    static let dir: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("music-artwork", isDirectory: true)

    static func diskFile(_ cover: String, _ tier: ArtworkTier) -> URL {
        dir.appendingPathComponent(tier.rawValue, isDirectory: true).appendingPathComponent(Hash.md5(cover) + ".jpg")
    }

    private static func save(_ img: UIImage, _ cover: String, _ tier: ArtworkTier) {
        let f = diskFile(cover, tier)
        guard let d = img.jpegData(compressionQuality: tier == .thumb ? 0.82 : 0.86) else { return }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: f, options: .atomic)
    }

    /// 每次启动第一次用到时检查一次：超过上限按写入时间从旧到新删到 75%
    private static func trimDisk() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: keys) else { return }
        var files: [(URL, Int64, Date)] = []
        var total: Int64 = 0
        for case let u as URL in e {
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            let s = Int64(v.totalFileAllocatedSize ?? 0)
            total += s
            files.append((u, s, v.contentModificationDate ?? .distantPast))
        }
        guard total > diskLimit else { return }
        for f in files.sorted(by: { $0.2 < $1.2 }) {
            try? fm.removeItem(at: f.0)
            total -= f.1
            if total < diskLimit * 3 / 4 { break }
        }
    }

    // MARK: 坏封面（噪点）记一下，不反复解

    nonisolated(unsafe) private static var bad = Set<String>()
    private static let badLock = NSLock()
    private static func isBad(_ c: String) -> Bool { badLock.lock(); defer { badLock.unlock() }; return bad.contains(c) }
    private static func markBad(_ c: String) { badLock.lock(); bad.insert(c); badLock.unlock() }
}

// MARK: - 预取（主线程侧的小入口，只发起后台任务）

@MainActor
enum ArtworkPrefetch {
    /// 已发起、还没进缓存的（视图 init 会反复调用，避免每次都起一个 Task）
    private static var pending = Set<String>()

    /// 预取一张大图（不等结果）
    static func hero(_ cover: String?) {
        guard let c = cover, !c.isEmpty, ArtworkManager.cached(c, .hero) == nil, pending.insert("h|" + c).inserted else { return }
        Task.detached(priority: .utility) {
            _ = await ArtworkManager.shared.image(c, .hero)
            await MainActor.run { _ = ArtworkPrefetch.pending.remove("h|" + c) }
        }
    }

    /// 相邻专辑 / 下一首：大图 + 背景素材依次取；调用方的 Task 取消（页面离开）就停，已开始的那一张照样进缓存
    static func run(_ covers: [String]) async {
        for c in covers where !c.isEmpty {
            if Task.isCancelled { return }
            if ArtworkManager.cached(c, .hero) == nil { _ = await ArtworkManager.shared.image(c, .hero) }
            if Task.isCancelled { return }
            if AlbumLook.cachedLook(c)?.pal == nil { _ = await ArtworkManager.shared.look(c) }
        }
    }
}

/// 每一排里出现过的专辑（按第一次出现的顺序；横排从左往右、网格按行，近似排里的顺序），用来找「相邻专辑」预取
@MainActor
enum MusicRowMemory {
    private static var rows: [String: [String]] = [:]
    private static var order: [String] = []

    static func saw(_ row: String, _ albumId: String) {
        if rows[row] == nil {
            order.append(row)
            if order.count > 30 { rows[order.removeFirst()] = nil }
        }
        var list = rows[row] ?? []
        guard !list.contains(albumId) else { return }
        list.append(albumId)
        if list.count > 300 { list.removeFirst(list.count - 300) }
        rows[row] = list
    }

    /// 后一张、前一张（先后一张：往后翻的更常见）
    static func neighbors(_ row: String?, _ albumId: String) -> [String] {
        guard let row, let list = rows[row], let i = list.firstIndex(of: albumId) else { return [] }
        var out: [String] = []
        if i + 1 < list.count { out.append(list[i + 1]) }
        if i > 0 { out.append(list[i - 1]) }
        return out
    }
}

/// 播放队列：当前这首的大图 + 下一首的缩略图 / 大图 / 背景素材，换歌时预取（只读 MusicPlayer 的公开状态，不改播放器）
@MainActor
final class MusicArtworkQueueWatch {
    static let shared = MusicArtworkQueueWatch()
    private var bag: AnyCancellable?
    private var task: Task<Void, Never>?
    private var last = ""

    func start() {
        guard bag == nil else { return }
        let p = MusicPlayer.shared
        bag = p.$index.combineLatest(p.$queue)
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] i, q in
                MainActor.assumeIsolated { self?.update(i, q) }
            }
    }

    private func update(_ i: Int, _ q: [MusicTrack]) {
        guard q.indices.contains(i) else { return }
        // 电台的「封面」是台标，不预取
        let cur = RadioStore.isRadio(q[i]) ? "" : (q[i].cover ?? "")
        var next = ""
        if MusicPlayer.shared.mode != .shuffle {
            let n = i + 1 < q.count ? i + 1 : (MusicPlayer.shared.mode == .repeatAll && q.count > 1 ? 0 : -1)
            if n >= 0, !RadioStore.isRadio(q[n]) { next = q[n].cover ?? "" }
        }
        let sig = cur + "\n" + next
        guard sig != last else { return }
        last = sig
        task?.cancel()
        let list = [cur, next].filter { !$0.isEmpty }
        task = Task(priority: .utility) {
            for c in list where !c.isEmpty {
                if Task.isCancelled { return }
                if ArtworkManager.cached(c, .thumb) == nil { _ = await ArtworkManager.shared.image(c, .thumb) }
            }
            await ArtworkPrefetch.run(list)
        }
    }
}
