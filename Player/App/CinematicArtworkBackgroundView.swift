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
                if let previous = engine.previous {
                    artworkLayer(previous, size: proxy.size)
                        .opacity(engine.isTransitioning ? 1 : 0)
                }
                if let current = engine.current {
                    artworkLayer(current, size: proxy.size)
                        .opacity(engine.previous == nil ? 1 : (engine.isTransitioning ? 0 : 1))
                }
                // 1.23.502 Preview 预览色层：拖动只叠目标专辑主辅色渐变，
                // 背景图片不切换；Commit 后清除淡出。
                if let preview = engine.previewColors {
                    ZStack {
                        LinearGradient(colors: [preview.primary.opacity(0.38),
                                                preview.secondary.opacity(0.25),
                                                .clear],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        RadialGradient(colors: [preview.primary.opacity(0.20), .clear],
                                       center: .center, startRadius: 12,
                                       endRadius: proxy.size.width * 0.82)
                            .blendMode(.screen)
                    }
                    .transition(.opacity)
                }
                LinearGradient(colors: [.black.opacity(0.12), .clear, .black.opacity(light586 ? 0.55 : 0.72)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [.white.opacity(0.10), .clear], center: .init(x: 0.5, y: 0.34), startRadius: 8, endRadius: min(proxy.size.width, proxy.size.height) * 0.72)
                Rectangle().fill(.black.opacity(light586 ? 0.05 : 0.12)).blendMode(.multiply)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .animation(.easeInOut(duration: engine.transitionDuration), value: engine.isTransitioning)
            .animation(.easeInOut(duration: engine.transitionDuration), value: engine.current?.id)
            .animation(.easeInOut(duration: 0.35), value: engine.previewColors?.id)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func artworkLayer(_ frame: ArtworkBackgroundFrame, size: CGSize) -> some View {
        ZStack {
            Image(uiImage: frame.image)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
            LinearGradient(
                colors: [frame.primary.opacity(light586 ? 0.34 : 0.30), frame.secondary.opacity(light586 ? 0.20 : 0.18), .black.opacity(frame.darkness * (light586 ? 0.7 : 1))],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(colors: [frame.primary.opacity(0.20), .clear], center: .center, startRadius: 12, endRadius: size.width * 0.82)
        }
    }
}
