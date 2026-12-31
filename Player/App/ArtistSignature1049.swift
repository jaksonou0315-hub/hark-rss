import SwiftUI
import UIKit

// MARK: - 1049 歌手签名名字（只换名字，背景/hero/按钮/分区一律不动）
// 数据链：现有 MBID（ArtistAlias.mbids，主名小写键）→ Wikidata
// haswbstatement:P434=<mbid> 找 QID → claims P109 signature image 文件名
// → Commons Special:FilePath?width=1200 下载 → 后台处理成 alpha mask
// → Caches/artist-signature1049/<mbid>.png。严格按 MBID，不按名字猜同名歌手；
// 无 MBID / 无 P109 / 处理不合格一律回退现有 34 heavy 粗体名，绝不显白方块。

/// 歌手页大名字：有真签名显签名图（template 渲染随墨色翻），没有显 fallback 原粗体名。
struct ArtistSignatureName1049<Fallback: View>: View {
    let name: String
    let ink: Color
    let dark: Bool
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    @ViewBuilder var fallback: () -> Fallback

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    private let mbid: String?

    init(name: String, ink: Color, dark: Bool, maxWidth: CGFloat, maxHeight: CGFloat,
         @ViewBuilder fallback: @escaping () -> Fallback) {
        self.name = name
        self.ink = ink
        self.dark = dark
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.fallback = fallback
        let canon = ArtistAlias.canon(name)
        let id = ArtistAlias.shared.mbids[canon.lowercased()]
        self.mbid = id
        // 内存缓存命中第一帧就是签名，不闪粗体名；磁盘/网络在 task 里补
        _image = State(initialValue: id.flatMap { ArtistSignatureStore1049.cachedImage($0) })
    }

    var body: some View {
        ZStack {
            fallback()
                .opacity(image == nil ? 1 : 0)
                .accessibilityHidden(image != nil)
            if let image {
                signatureImage(image)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: image != nil)
        .allowsHitTesting(false)
        .task(id: mbid ?? "") {
            guard let mbid else { image = nil; return }
            if let hit = ArtistSignatureStore1049.cachedImage(mbid) { image = hit; return }
            image = nil   // 换歌手/未缓存：先粗体名，签名到了淡入替换
            let loaded = await ArtistSignatureStore1049.shared.load(mbid)
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }

    private func signatureImage(_ img: UIImage) -> some View {
        let aspect = max(img.size.width, 1) / max(img.size.height, 1)
        let w = min(maxWidth, maxHeight * aspect)
        let h = w / aspect
        return Image(uiImage: img)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: w, height: h)
            .foregroundStyle(ink)
            .shadow(color: (dark ? Color.black : Color.white).opacity(0.45), radius: 10, y: 2)
            .accessibilityLabel(ArtistAlias.display(name))
    }
}

// MARK: - 取数 / 缓存

@MainActor
final class ArtistSignatureStore1049 {
    static let shared = ArtistSignatureStore1049()
    private init() {}

    private static let negKey = "artistSignature1049.neg"   // mbid → 查无时刻（30 天）
    private nonisolated static let memory = NSCache<NSString, UIImage>()   // NSCache 线程安全，缓存命中同步查
    private var inflight: [String: Task<FetchResult1049, Never>] = [:]
    private var rejectedThisLaunch: Set<String> = []   // 图片不合格：本轮启动不再重试（不写长期负缓存）

    nonisolated static func cachedImage(_ mbid: String) -> UIImage? {
        memory.object(forKey: mbid as NSString)
    }

    func load(_ mbid: String) async -> UIImage? {
        if let hit = Self.cachedImage(mbid) { return hit }
        if rejectedThisLaunch.contains(mbid) || negFresh(mbid) { return nil }
        let task: Task<FetchResult1049, Never>
        if let running = inflight[mbid] {
            task = running
        } else {
            task = Task.detached(priority: .utility) { await Self.fetch(mbid) }
            inflight[mbid] = task
        }
        let result = await task.value
        inflight[mbid] = nil
        switch result {
        case .found(let img):
            Self.memory.setObject(img, forKey: mbid as NSString)
            return img
        case .missing:
            markNeg(mbid)
            return nil
        case .rejected:
            rejectedThisLaunch.insert(mbid)
            return nil
        case .failed:
            return nil   // 网络失败不记负缓存，下次进页重试
        }
    }

    private func negFresh(_ mbid: String) -> Bool {
        let d = (UserDefaults.standard.dictionary(forKey: Self.negKey) as? [String: Double]) ?? [:]
        guard let at = d[mbid] else { return false }
        return Date().timeIntervalSince1970 - at < 30 * 86400
    }

    private func markNeg(_ mbid: String) {
        var d = (UserDefaults.standard.dictionary(forKey: Self.negKey) as? [String: Double]) ?? [:]
        d[mbid] = Date().timeIntervalSince1970
        UserDefaults.standard.set(d, forKey: Self.negKey)
    }

    // MARK: 后台取数（nonisolated，不堵主线程）

    private enum FetchResult1049 {
        case found(UIImage)
        case missing    // 确实查无 QID / P109
        case rejected   // 图下载到了但不合格（尺寸/覆盖率/解码）
        case failed     // 网络/服务失败
    }

    private nonisolated static func cacheDir() -> URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("artist-signature1049", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private nonisolated static func fetch(_ mbid: String) async -> FetchResult1049 {
        // MBID 只接受 UUID 形状，防路径注入
        guard mbid.count == 36,
              mbid.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { return .rejected }
        let file = cacheDir().appendingPathComponent(mbid + ".png")
        if let data = try? Data(contentsOf: file), let img = UIImage(data: data),
           img.size.width >= 24, img.size.height >= 8 {
            return .found(img)
        }
        try? FileManager.default.removeItem(at: file)   // 坏缓存清掉重取

        // 1) MBID → Wikidata QID
        guard let u1 = apiURL(["action": "query", "list": "search",
                               "srsearch": "haswbstatement:P434=\(mbid)", "format": "json"]) else { return .failed }
        let g1 = await getJSON(u1)
        guard let o1 = g1.obj else { return g1.failed ? .failed : .missing }
        guard let qid = ((o1["query"] as? [String: Any])?["search"] as? [[String: Any]])?.first?["title"] as? String,
              !qid.isEmpty else { return .missing }

        // 2) QID claims → P109 signature image 文件名
        guard let u2 = apiURL(["action": "wbgetentities", "ids": qid,
                               "props": "claims", "format": "json"]) else { return .failed }
        let g2 = await getJSON(u2)
        guard let o2 = g2.obj else { return g2.failed ? .failed : .missing }
        let claims = ((o2["entities"] as? [String: Any])?[qid] as? [String: Any])?["claims"] as? [String: Any]
        guard let filename = signatureFilename(claims?["P109"]) else { return .missing }

        // 3) Commons 原图（SVG 给 PNG 缩略图）
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        guard let enc = filename.addingPercentEncoding(withAllowedCharacters: allowed),
              let u3 = URL(string: "https://commons.wikimedia.org/wiki/Special:FilePath/\(enc)?width=1200") else {
            return .rejected
        }
        // 1053 M6：Commons 404/410 = P109 文件已被删/改名，属查无，记 30 天负缓存，
        // 不再每次进歌手页重打 Wikidata+Commons；其余失败（网络/429/5xx）仍 .failed 下次重试。
        let g3 = await getData(u3)
        guard let data = g3.data else { return g3.notFound1053 ? .missing : .failed }
        guard data.count <= 12 * 1024 * 1024, let mask = makeMask(data) else { return .rejected }
        if let png = mask.pngData() { try? png.write(to: file, options: .atomic) }
        return .found(mask)
    }

    private nonisolated static func signatureFilename(_ raw: Any?) -> String? {
        guard let list = raw as? [[String: Any]] else { return nil }
        for claim in list {
            if (claim["rank"] as? String) == "deprecated" { continue }
            let snak = claim["mainsnak"] as? [String: Any]
            guard (snak?["snaktype"] as? String) == "value" else { continue }
            let value = (snak?["datavalue"] as? [String: Any])?["value"] as? String
            if let value, !value.isEmpty { return value }
        }
        return nil
    }

    private nonisolated static func apiURL(_ q: [String: String]) -> URL? {
        var c = URLComponents(string: "https://www.wikidata.org/w/api.php")
        c?.queryItems = q.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c?.url
    }

    /// obj nil 且 failed=false = 服务正常但无此条；failed=true = 网络/服务失败
    private nonisolated static func getJSON(_ url: URL) async -> (obj: [String: Any]?, failed: Bool) {
        let g = await getData(url)
        guard let data = g.data else { return (nil, !g.notFound1053) }   // 1053 404 算查无，不算失败
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (obj, obj == nil)
    }

    /// 1053 notFound1053 单独标 404/410（文件确实不存在，可记负缓存），
    /// 与网络错误/429/5xx（下次重试）分开；旧版一律 nil→.failed 永不负缓存。
    private nonisolated static func getData(_ url: URL) async -> (data: Data?, notFound1053: Bool) {
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue(MusicBio.ua, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return (nil, false) }
        if http.statusCode == 404 || http.statusCode == 410 { return (nil, true) }
        guard http.statusCode == 200 else { return (nil, false) }
        return (data, false)
    }

    // MARK: 图片 → alpha mask（后台像素处理）

    private nonisolated static func smoothstep(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// 有透明通道用 alpha；不透明白底扫描用亮度反相；黑底白字用亮度正相。
    /// 覆盖率异常（整块/几乎空白）拒绝，绝不把白方块/照片当签名显出来。
    private nonisolated static func makeMask(_ data: Data) -> UIImage? {
        guard let src = UIImage(data: data), let cg = src.cgImage else { return nil }
        let sw = cg.width, sh = cg.height
        guard sw >= 32, sh >= 16, sw <= 6000, sh <= 3000, sw * sh <= 12_000_000 else { return nil }
        let aspect0 = Double(sw) / Double(sh)
        guard aspect0 >= 0.35, aspect0 <= 14 else { return nil }

        // 长边压到 1600 再算像素，够 356pt 显示且不吃内存
        let scale = min(1.0, 1600.0 / Double(max(sw, sh)))
        let w = max(1, Int((Double(sw) * scale).rounded()))
        let h = max(1, Int((Double(sh) * scale).rounded()))
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: space, bitmapInfo: info),
              let raw = ctx.data else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = raw.assumingMemoryBound(to: UInt8.self)
        let rowBytes = ctx.bytesPerRow   // 系统可能行对齐填充，索引按真实行距

        // 先统计透明/白底/黑底占比，决定 mask 口径
        var transparent = 0, opaque = 0, whiteOpaque = 0, darkOpaque = 0
        for y in 0..<h { for x in 0..<w {
            let i = y * rowBytes + x * 4
            let a = Double(px[i + 3])
            if a < 250 { transparent += 1 }
            if a > 200 {
                opaque += 1
                let lum = luminance(px, i, alpha: a)
                if lum > 235 { whiteOpaque += 1 }
                if lum < 25 { darkOpaque += 1 }
            }
        } }
        let total = Double(w * h)
        let transparentFrac = Double(transparent) / total
        let whiteFrac = opaque > 0 ? Double(whiteOpaque) / Double(opaque) : 0
        let darkFrac = opaque > 0 ? Double(darkOpaque) / Double(opaque) : 0
        enum Mode { case alpha, inverse, direct }
        let mode: Mode
        if transparentFrac > 0.02 {
            // 透明边 + 白底内芯（白方块带透明边）走亮度反相；纯透明底签名走 alpha
            mode = (whiteFrac > 0.35 && transparentFrac < 0.55) ? .inverse : .alpha
        } else if whiteFrac > 0.35 {
            mode = .inverse
        } else if darkFrac > 0.55 {
            mode = .direct
        } else {
            return nil   // 彩色底/照片类，不当签名
        }

        var mask = [UInt8](repeating: 0, count: w * h)
        var strong = 0
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w {
                let i = y * rowBytes + x * 4
                let a = Double(px[i + 3]) / 255
                let m: Double
                switch mode {
                case .alpha:
                    m = smoothstep((a - 0.03) / 0.94)
                case .inverse:
                    let lum = luminance(px, i, alpha: Double(px[i + 3]))
                    m = a * smoothstep((235 - lum) / 145)
                case .direct:
                    let lum = luminance(px, i, alpha: Double(px[i + 3]))
                    m = a * smoothstep((lum - 35) / 155)
                }
                let v = UInt8((min(max(m, 0), 1) * 255).rounded())
                mask[y * w + x] = v
                if v > 127 { strong += 1 }
                if v > 12 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        let coverage = Double(strong) / total
        guard coverage >= 0.001, coverage <= 0.45, maxX >= minX, maxY >= minY else { return nil }
        let bw = maxX - minX + 1, bh = maxY - minY + 1
        guard bw >= 24, bh >= 8 else { return nil }
        // 笔画在包围盒里占比过高 = 实心块，不是签名
        guard Double(strong) / Double(bw * bh) <= 0.65 else { return nil }

        // 裁透明边（留 1% 呼吸边），输出白字 alpha mask
        let padX = max(2, bw / 100), padY = max(2, bh / 100)
        let x0 = max(0, minX - padX), y0 = max(0, minY - padY)
        let x1 = min(w - 1, maxX + padX), y1 = min(h - 1, maxY + padY)
        let ow = x1 - x0 + 1, oh = y1 - y0 + 1
        guard let octx = CGContext(data: nil, width: ow, height: oh, bitsPerComponent: 8,
                                   bytesPerRow: ow * 4, space: space, bitmapInfo: info),
              let oraw = octx.data else { return nil }
        let out = oraw.assumingMemoryBound(to: UInt8.self)
        let outRowBytes = octx.bytesPerRow
        for y in 0..<oh {
            for x in 0..<ow {
                let v = mask[(y0 + y) * w + (x0 + x)]
                let i = y * outRowBytes + x * 4
                out[i] = v; out[i + 1] = v; out[i + 2] = v; out[i + 3] = v   // premultiplied 白
            }
        }
        guard let ocg = octx.makeImage() else { return nil }
        return UIImage(cgImage: ocg)
    }

    /// 预乘像素还原亮度（0–255）
    private nonisolated static func luminance(_ px: UnsafePointer<UInt8>, _ i: Int, alpha: Double) -> Double {
        guard alpha > 0 else { return 0 }
        let r = Double(px[i]) * 255 / alpha
        let g = Double(px[i + 1]) * 255 / alpha
        let b = Double(px[i + 2]) * 255 / alpha
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}
