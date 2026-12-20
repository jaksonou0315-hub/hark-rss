import SwiftUI

/// 唯一背景视图。建议放在页面最底层，内容层保持透明或半透明。
public struct CinematicArtworkBackground: View {
    @ObservedObject private var engine: CinematicArtworkBackgroundEngine

    /// 586 音乐主页：主色淡淡铺一层（压暗减弱），其余页面默认不变
    public var light586 = false
    public init(engine: CinematicArtworkBackgroundEngine, light586: Bool = false) {
        self.engine = engine
        self.light586 = light586
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                // 591 干净交叉淡化：当前层按 id 换层淡入淡出，快速连滑打断时
                // 旧层从当前透明度继续淡出（原 previous/current 双层 opacity
                // 逻辑连滑时会把半透明旧图强制拉回不透明，背景残留跳变）。
                if let current = engine.current {
                    artworkLayer(current, size: proxy.size)
                        .id(current.id)
                        .transition(.opacity)
                }
                // 1.23.502 Preview 预览色层：拖动只叠目标专辑主辅色渐变，
                // 背景图片不切换；Commit 后清除淡出。
                if let preview = engine.previewColors {
                    ZStack {
                        LinearGradient(colors: [preview.primary.opacity(0.38 * previewDim590(preview.primary)),
                                                preview.secondary.opacity(0.25 * previewDim590(preview.primary)),
                                                .clear],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        RadialGradient(colors: [preview.primary.opacity(0.20 * previewDim590(preview.primary)), .clear],
                                       center: .center, startRadius: 12,
                                       endRadius: proxy.size.width * 0.82)
                            .blendMode(.screen)
                    }
                    .id(preview.id)   // 591 预览色按专辑换层交叉淡化，不再原地跳色
                    .transition(.opacity)
                }
                // 590 亮色封面自适应压暗：主色越亮深罩越重，保白字/次要文字/顶栏胶囊对比；暗封面 scrim=0 不变
                Rectangle().fill(.black.opacity(scrim590))
                LinearGradient(colors: [.black.opacity(0.12 + scrim590 * 0.6), .clear, .black.opacity(light586 ? 0.55 : 0.72)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [.white.opacity(0.10 * (1 - scrim590)), .clear], center: .init(x: 0.5, y: 0.34), startRadius: 8, endRadius: min(proxy.size.width, proxy.size.height) * 0.72)
                Rectangle().fill(.black.opacity(light586 ? 0.05 : 0.12)).blendMode(.multiply)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .animation(.easeInOut(duration: engine.transitionDuration), value: engine.current?.id)
            .animation(.easeInOut(duration: 0.45), value: engine.previewColors?.id)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    /// 590 由 frame.darkness 反推封面平均亮度（darkness=clamp(0.72-lum*0.45)），
    /// 亮度超阈值才加深罩：主页阈值低压得重，其余页（歌手/专辑/播放）轻压同类问题。
    private var scrim590: Double {
        guard let f = engine.current else { return 0 }
        let lum = min(1, max(0, (0.72 - f.darkness) / 0.45))
        if light586 { return min(0.42, max(0, (lum - 0.32) * 0.62)) }
        return min(0.26, max(0, (lum - 0.45) * 0.45))
    }

    /// 590 拖动预览亮主色同样降不透明度
    private func previewDim590(_ c: Color) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        let lum = Double(0.299 * r + 0.587 * g + 0.114 * b)
        return min(1, max(0.45, 1 - max(0, lum - 0.4) * 0.9))
    }

    private func artworkLayer(_ frame: ArtworkBackgroundFrame, size: CGSize) -> some View {
        ZStack {
            Image(uiImage: frame.image)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
            LinearGradient(
                // 590 亮主色降不透明度、压暗系数恢复全量，避免金黄/亮色铺满发白
                colors: [frame.primary.opacity((light586 ? 0.34 : 0.30) * (1 - scrim590 * 0.8)), frame.secondary.opacity((light586 ? 0.20 : 0.18) * (1 - scrim590 * 0.8)), .black.opacity(frame.darkness * (light586 ? min(1, 0.7 + scrim590) : 1))],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(colors: [frame.primary.opacity(0.20), .clear], center: .center, startRadius: 12, endRadius: size.width * 0.82)
        }
    }
}
