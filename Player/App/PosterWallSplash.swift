import SwiftUI
import ImageIO

/// 786 海报墙落位开屏（按用户 PosterWallSplash 代码）：先慢 → 快 → 慢，再放大落在首页大图上。
/// 入口 ZStack 首页在下先加载；hero = 首页轮播第一张（同 LaunchShuffle salt 1 口径），
/// 海报只读本地 PosterCache 磁盘缓存，不联网；没图/海报不足 8 张直接进首页。点按跳过。
struct PosterWallSplash: View {
    let posters: [Image]          // 至少 8 张
    let hero: Image               // 首页顶部大图那一张
    var heroHeight: CGFloat = 560 // 首页大图实际高度（入口按 HeroCarousel 公式算好传入）
    var heroTop: CGFloat = 0      // 大图顶边距屏幕顶部
    var onFinish: () -> Void

    // 节奏
    private let driftDistance: CGFloat = 1400    // 滑过的距离，越大中段越快
    private let driftDuration = 3.3
    private let driftCurve = Animation.timingCurve(0.6, 0, 0.3, 1, duration: 3.3) // 慢-快-慢
    private let landOverlap = 0.45               // 滑动结束前多久开始落位
    private let landDuration = 1.0
    private let fadeDuration = 0.4

    private let cols = 9, rows = 21              // 奇数，正中间是 hero
    private let tileW: CGFloat = 120
    private let gap: CGFloat = 10
    private let tilt: Double = -12

    @State private var shown = false
    @State private var drift: CGFloat = 1400
    @State private var landed = false
    @State private var gone = false
    @State private var finished = false

    var body: some View {
        GeometryReader { geo in
            let screenW = geo.size.width
            let tileH = tileW * heroHeight / screenW
            let landScale = screenW / tileW
            let startY = geo.size.height * 0.45
            let landY = heroTop + heroHeight / 2

            ZStack {
                Color(red: 0.05, green: 0.05, blue: 0.055)
                    .opacity(landed ? 0 : 1)

                wall(tileH: tileH)
                    .scaleEffect(landed ? landScale : 1)
                    .rotationEffect(.degrees(landed ? 0 : tilt))
                    .position(x: screenW / 2, y: (landed ? landY : startY) + drift)
            }
            .opacity(shown && !gone ? 1 : 0)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .allowsHitTesting(!gone)
        .dynamicTypeSize(.large)   // 字号锁定，不跟系统文字大小变
        .task { await run() }
    }

    private func wall(tileH: CGFloat) -> some View {
        VStack(spacing: gap) {
            ForEach(0..<rows, id: \.self) { r in
                HStack(spacing: gap) {
                    ForEach(0..<cols, id: \.self) { c in
                        let isHero = r == rows / 2 && c == cols / 2
                        tile(isHero ? hero : poster(r * cols + c), isHero: isHero)
                            .frame(width: tileW, height: tileH)
                            .opacity(isHero || !landed ? 1 : 0)
                    }
                }
            }
        }
        .fixedSize()
        .drawingGroup()   // 21×9 张合成一层，滑动更顺
    }

    private func tile(_ img: Image, isHero: Bool) -> some View {
        img
            .resizable()
            .scaledToFill()
            .frame(width: tileW)
            .clipShape(RoundedRectangle(cornerRadius: isHero && landed ? 0 : 12, style: .continuous))
    }

    private func poster(_ k: Int) -> Image {
        posters.isEmpty ? hero : posters[(k * 5) % posters.count]
    }

    private func run() async {
        withAnimation(.easeOut(duration: 0.3)) { shown = true }
        withAnimation(driftCurve) { drift = 0 }

        try? await Task.sleep(for: .seconds(driftDuration - landOverlap))
        guard !finished else { return }
        withAnimation(.spring(duration: landDuration, bounce: 0)) { landed = true }

        try? await Task.sleep(for: .seconds(landDuration - 0.1))
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        withAnimation(.easeOut(duration: fadeDuration)) { gone = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + fadeDuration) { onFinish() }
    }
}

/// 786 开屏取图：只读本地缓存。hero 与首页轮播第一张同口径
/// （HomeShelves.build：最近添加里有图的 LaunchShuffle salt 1 洗牌第一张，
/// 手机 poster、iPad backdrop，缺一补另一）；海报墙 16 张竖图随机挑 PosterCache 磁盘缓存。
enum SplashImages786 {
    /// 首页大图实际落位（HeroCarousel.heroH 同公式）：手机图高 = 屏宽×1.5、顶贴屏顶；
    /// iPad 图高 = max(360, min(宽×0.56, 高×0.62)) + safeTop，顶边上移 safeTop。
    @MainActor static func heroFrame786() -> (height: CGFloat, top: CGFloat) {
        let s = Device.windowSize
        if Device.isPad {
            let safeTop = (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets.top) ?? 0
            return (max(360, min(s.width * 0.56, s.height * 0.62)) + safeTop, -safeTop)
        }
        return (min(s.width, s.height) * 1.5, 0)
    }

    /// 791 hero 候选与首页轮播 slide 同口径同顺序：手机 posterHi（TMDB 缓存有才用）
    /// 优先、poster 兜底；iPad backdrop 优先。原只取 poster，落位后首页换 posterHi 跳图。
    @MainActor static func heroURLs791(items: [LibraryItem]) -> [URL] {
        let recent = items.sorted { $0.added > $1.added }
        let withArt = recent.filter { $0.poster != nil || $0.backdrop != nil }
        guard let first = LaunchShuffle.shuffled(withArt.isEmpty ? recent : withArt, salt: 1).first else { return [] }
        let hi = TMDB.detailsId(first).flatMap { TMDB.cachedDetails(id: $0, tv: first.isTV)?.posterHi }
        let ordered: [URL?] = Device.isPad ? [first.backdrop, hi, first.poster] : [hi, first.poster, first.backdrop]
        var out: [URL] = []
        for u in ordered { if let u, !out.contains(u) { out.append(u) } }
        return out
    }

    /// 后台读图：hero 候选逐个试本地缓存，都没有就返回 nil（入口直接进首页，不联网等图）
    nonisolated static func load791(heroURLs: [URL]) -> (hero: UIImage, posters: [UIImage])? {
        guard let hero = heroURLs.lazy.compactMap({ PosterCache.readDisk($0) }).first else { return nil }
        let posters = verticalPosters786(16)
        guard posters.count >= 8 else { return nil }
        return (hero, posters)
    }

    /// 海报磁盘缓存里随机挑竖图（宽 < 高 × 0.8），缩到 800 px 并预解码（原 BootVideo.libraryPosters 口径）
    nonisolated static func verticalPosters786(_ n: Int) -> [UIImage] {
        let files = ((try? FileManager.default.contentsOfDirectory(at: PosterCache.dir, includingPropertiesForKeys: nil)) ?? []).shuffled()
        var out: [UIImage] = []
        for u in files.prefix(n * 4) {
            guard out.count < n, let src = CGImageSourceCreateWithURL(u as CFURL, nil),
                  let pr = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = pr[kCGImagePropertyPixelWidth] as? Int, let h = pr[kCGImagePropertyPixelHeight] as? Int,
                  Double(w) < Double(h) * 0.8 else { continue }
            let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 800]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary) {
                let img = UIImage(cgImage: cg)
                out.append(img.preparingForDisplay() ?? img)
            }
        }
        return out
    }
}
