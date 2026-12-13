import SwiftUI
import Observation
import CoreImage
import CoreImage.CIFilterBuiltins

// 1.23.252 Dynamic Background Sync Carousel：大海报左右滑，背景同步换成当前作品的模糊图
// 背景是独立图层（HomeView / BrandPageView 的 ZStack 里，在滚动内容下面），不影响海报和文字。
// pos 由每张海报的实时位置算出（拖动中连续变化），淡入淡出按 pos 的小数部分走，所以和海报始终同步。

@MainActor @Observable
final class HeroSync {
    /// 每张海报对应的背景图地址（和海报同一张图）
    var urls: [URL?] = []
    /// 当前位置：2.3 = 从第 3 张往第 4 张滑了 30%
    var pos: CGFloat = 0
    /// 预先模糊好的小图（按地址）；没好之前继续显示上一张，不出现空白
    var blurred: [URL: UIImage] = [:]
    @ObservationIgnored private var working = Set<URL>()

    func set(_ new: [URL?]) {
        if new != urls { urls = new; if pos > CGFloat(max(0, new.count - 1)) { pos = 0 } }
        for u in new.compactMap({ $0 }) { prepare(u) }
    }

    private func prepare(_ u: URL) {
        guard blurred[u] == nil, !working.contains(u) else { return }
        working.insert(u)
        Task {
            var img = PosterCache.shared.cached(u)
            if img == nil { img = await PosterCache.shared.loadLocal(u) }
            if img == nil { img = await PosterCache.shared.load(u) }
            guard let src = img else { working.remove(u); return }
            let out = await Task.detached(priority: .utility) { HeroSync.blur(src) }.value
            working.remove(u)
            if let out { blurred[u] = out; DetailBackdropCache.set(u, out) }   // 详情页背景同地址直接复用
        }
    }

    /// 缩到 180 宽再做高斯模糊：放大铺满时很柔和，滑动时只是叠两张小图，不卡
    nonisolated static func blur(_ img: UIImage) -> UIImage? {
        guard let cg = img.cgImage else { return nil }
        let scale = 180 / CGFloat(max(cg.width, 1))
        let ci = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let f = CIFilter.gaussianBlur()
        f.inputImage = ci.clampedToExtent()
        f.radius = 9
        guard let o = f.outputImage?.cropped(to: ci.extent) else { return nil }
        let ctx = CIContext(options: [.useSoftwareRenderer: false])
        guard let r = ctx.createCGImage(o, from: ci.extent) else { return nil }
        return UIImage(cgImage: r)
    }
}

/// 独立背景层：模糊图交叉淡入淡出 + 暗色渐变遮罩
struct HeroBlurBackdrop: View {
    let sync: HeroSync

    var body: some View {
        let n = sync.urls.count
        let p = min(max(sync.pos, 0), CGFloat(max(n - 1, 0)))
        let lo = Int(p.rounded(.down))
        let f = p - CGFloat(lo)
        ZStack {
            HomeStyle.bg
            ForEach(Array(sync.urls.enumerated()), id: \.offset) { i, u in
                let o: Double = i == lo ? 1 : (i == lo + 1 ? Double(f) : 0)
                if let u, let img = sync.blurred[u] {
                    // 1.23.253 修：scaledToFill 的图会把 ZStack 撑得比屏幕还大，整页内容被推到左上、两边被裁。
                    // 用 Color.clear 定尺寸、图片放 overlay，背景层永远等于屏幕大小，不参与排版
                    Color.clear
                        .overlay { Image(uiImage: img).resizable().scaledToFill() }
                        .clipped()
                        .opacity(o)
                }
            }
            LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0),
                                   .init(color: .black.opacity(0.45), location: 0.45),
                                   .init(color: .black.opacity(0.78), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .drawingGroup()
    }
}
