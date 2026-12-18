import SwiftUI
import Observation
import CoreImage
import CoreImage.CIFilterBuiltins

// 1.23.252 Dynamic Background Sync Carousel：大海报左右滑，背景曾同步换成当前作品的模糊图。
// 1.23.447 背景极光/封面色全清：统一中性深海军蓝渐变，不再随海报换色、不再预模糊；
// HeroSync 的 urls / pos / set 接口保留兼容（轮播仍在写），海报本体照常显示。

@MainActor @Observable
final class HeroSync {
    /// 每张海报对应的背景图地址（和海报同一张图）
    var urls: [URL?] = []
    /// 当前位置：2.3 = 从第 3 张往第 4 张滑了 30%
    var pos: CGFloat = 0
    /// 旧版预模糊小图缓存（1.23.447 起不再填充，保留属性兼容）
    var blurred: [URL: UIImage] = [:]

    func set(_ new: [URL?]) {
        if new != urls { urls = new; if pos > CGFloat(max(0, new.count - 1)) { pos = 0 } }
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

/// 独立背景层：1.23.447 统一中性深海军蓝渐变（sync 参数保留兼容，不再读模糊图）
struct HeroBlurBackdrop: View {
    let sync: HeroSync

    var body: some View {
        NeutralNavyBackdrop()
    }
}
