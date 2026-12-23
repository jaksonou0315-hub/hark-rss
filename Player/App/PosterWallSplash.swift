import SwiftUI
import UIKit   // 818 UIAccessibility.isVoiceOverRunning
import ImageIO

/// 796 开屏盖着期间为 true：首页 hero 轮播暂停自动切换、停在第一张，
/// 落位图与下层 hero 同一张同位置，淡出不重影；开屏结束才开始轮播计时。
private struct SplashActive796Key: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var splashActive796: Bool {
        get { self[SplashActive796Key.self] }
        set { self[SplashActive796Key.self] = newValue }
    }
}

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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion818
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
                // 796 黑底恒不透明（原整层 opacity 跟 shown 淡入，头 0.3 秒首页透出来）；
                // 只海报墙淡入，落位后黑底才退、露出下层同位置 hero。
                Color(red: 0.05, green: 0.05, blue: 0.055)
                    .opacity(landed ? 0 : 1)

                wall(tileH: tileH)
                    .scaleEffect(landed ? landScale : 1)
                    .rotationEffect(.degrees(landed ? 0 : tilt))
                    .position(x: screenW / 2, y: (landed ? landY : startY) + drift)
                    .opacity(shown ? 1 : 0)
            }
            .opacity(gone ? 0 : 1)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        // 818 淡出期（gone 后 0.4s）仍吃点击：原 allowsHitTesting(!gone) 让
        // 点击穿到还看不见的首页；onFinish 移除本层前恒拦截，finish 自带防重入
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("跳过开屏动画")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { finish() }   // 818 VoiceOver 可跳过（原只有点按）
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
        // 818 去 drawingGroup：原把 21×9 海报墙光栅成一张约 1160×3980pt 的
        // 离屏图（@3x 内存上百 MB），且落位放大 landScale 时 hero tile 是
        // 放大光栅图发糊；去掉后每张图按当前变换直接绘制，hero 用原图
        // （posterHi 高清源）落位清晰，786 动画数值（距离/时长/曲线/倾角）不变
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
        // 818 减弱动态效果 / VoiceOver 开启时不播漂移落位动画，直接淡出进首页
        if reduceMotion818 || UIAccessibility.isVoiceOverRunning {
            finish()
            return
        }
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

    /// 796 hero 单独读：候选逐个试本地缓存，返回图与命中的 URL（入口把图种进
    /// PosterCache 内存，首页 hero 首帧同步命中、不出胶片占位）。都没有返回 nil。
    nonisolated static func heroImage796(heroURLs: [URL]) -> (image: UIImage, url: URL)? {
        for u in heroURLs {
            if Task.isCancelled { return nil }   // 818 取图取消生效：超时/跳过后不再逐个读盘
            if let img = PosterCache.readDisk(u) { return (img, u) }
        }
        return nil
    }

    /// 海报磁盘缓存里随机挑竖图（宽 < 高 × 0.8），缩到 480 px 并预解码。
    /// 796：原 800px×16 张串行解码是开屏迟到主因之一；墙上 tile 显示 120pt，
    /// 480px（@3x 360px 以上）足够，解码量约降到三分之一。不依赖片库，
    /// 入口与等片库并行跑。
    nonisolated static func verticalPosters786(_ n: Int) -> [UIImage] {
        let files = ((try? FileManager.default.contentsOfDirectory(at: PosterCache.dir, includingPropertiesForKeys: nil)) ?? []).shuffled()
        var out: [UIImage] = []
        for u in files.prefix(n * 3) {
            if Task.isCancelled { return [] }   // 818 取图取消生效：入口 cancel 后停解码，不再占满上限时间
            guard out.count < n, let src = CGImageSourceCreateWithURL(u as CFURL, nil),
                  let pr = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = pr[kCGImagePropertyPixelWidth] as? Int, let h = pr[kCGImagePropertyPixelHeight] as? Int,
                  Double(w) < Double(h) * 0.8 else { continue }
            let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 480]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary) {
                let img = UIImage(cgImage: cg)
                out.append(img.preparingForDisplay() ?? img)
            }
        }
        return out
    }
}
