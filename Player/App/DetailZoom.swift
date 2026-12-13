import SwiftUI
import Observation

// 1.23.252 影视详情页 Cinematic Transition：海报 ↔ 详情页 共享元素缩放（iOS 18 原生 zoom 转场）
// - 每个导航栈根部放一个 Namespace（环境值 detailZoomNS），海报格子用 matchedTransitionSource 登记自己，
//   详情页用 navigationTransition(.zoom) 从那张海报放大进来；返回 / 侧滑返回自动反向缩回原位置，可中途打断、可连点。
// - 同一部作品可能同时出现在几排里（大海报、电影、类型…），所以转场 id = 「哪一排|作品 id」，
//   通过 DetailRoute 压栈带过去，缩回时回到点的那一张，而不是别的排里的同一部。
// - 没有 Namespace 的地方（其它栈 / 旧入口 path.append(item)）照常普通推入。

/// 带转场来源的详情页路由（只放两个字符串，压栈很轻）
struct DetailRoute: Hashable {
    let itemId: String
    let src: String
    init(_ it: LibraryItem, _ scope: String) { itemId = it.id; src = scope + "|" + it.id }
}

private struct DetailZoomNSKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }

extension EnvironmentValues {
    var detailZoomNS: Namespace.ID? {
        get { self[DetailZoomNSKey.self] }
        set { self[DetailZoomNSKey.self] = newValue }
    }
}

/// 海报图本身登记为缩放来源（带圆角裁切，放大 / 缩回时圆角跟着走）
private struct DetailZoomSource: ViewModifier {
    @Environment(\.detailZoomNS) private var ns
    let id: String?
    let radius: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if let ns, let id {
            content.matchedTransitionSource(id: id, in: ns) { c in
                c.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
        } else {
            content
        }
    }
}

/// 详情页：从对应海报 zoom 进来
private struct DetailZoomDestination: ViewModifier {
    @Environment(\.detailZoomNS) private var ns
    let id: String
    @ViewBuilder func body(content: Content) -> some View {
        if let ns {
            content.navigationTransition(.zoom(sourceID: id, in: ns))
        } else {
            content
        }
    }
}

extension View {
    func detailZoomSource(_ id: String?, cornerRadius: CGFloat = 12) -> some View {
        modifier(DetailZoomSource(id: id, radius: cornerRadius))
    }
    func detailZoomDestination(_ id: String) -> some View {
        modifier(DetailZoomDestination(id: id))
    }
    /// 放在导航栈根部内容上：登记 DetailRoute 的目标页（和原来的 LibraryItem 目标并存）
    func detailRouteDestination() -> some View {
        navigationDestination(for: DetailRoute.self) { r in
            DetailView(itemId: r.itemId).detailZoomDestination(r.src)
        }
    }
}

// MARK: - 详情页：渐次出现

extension View {
    /// 一次性淡入 + 轻微上移；错开很短（最多 6 档 × 12ms），整组 < 0.35 秒，不会一个个等
    func staggerIn(_ shown: Bool, _ i: Int, _ reduceMotion: Bool = false) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 12)
            .animation(.easeOut(duration: 0.26).delay(Double(min(max(i, 0), 6)) * 0.012), value: shown)
    }
}

// MARK: - 详情页：顶部大图随滚动收缩

/// 滚动位置单独放一个小对象：详情页本身不读它，所以滚动时只有大图这一层重算，整页不重排
@MainActor @Observable
final class DetailHeroScroll {
    var y: CGFloat = 0
}

/// depth 1 = 背景大图（视差下移 + 轻微缩小 + 变淡；下拉时从底部放大填满），depth 0 = 前景标题 / 播放按钮（更快淡出）
/// 只用 scaleEffect / offset / opacity（GPU 变换），不改布局
struct DetailHeroLayer<Content: View>: View {
    let scroll: DetailHeroScroll
    let height: CGFloat
    let depth: Int
    let content: Content

    init(scroll: DetailHeroScroll, height: CGFloat, depth: Int, @ViewBuilder content: () -> Content) {
        self.scroll = scroll; self.height = height; self.depth = depth; self.content = content()
    }

    var body: some View {
        let h = max(height, 1)
        let y = scroll.y
        let up = min(max(y, 0), h)
        let p = up / h
        let pull = min(max(-y, 0), h)
        if depth == 1 {
            content
                // 1.23.253 上滑不再缩小（缩小会露出两侧空白、海报离开顶部），只做视差和渐隐；下拉仍放大
                .scaleEffect(pull > 0 ? 1 + pull / h : 1, anchor: .bottom)
                .offset(y: up * 0.3)
                .opacity(1 - Double(p) * 0.8)
        } else {
            content
                .offset(y: up * 0.12)
                .opacity(max(0, 1 - Double(p) * 1.3))
        }
    }
}

// MARK: - 详情页：模糊背景（静态，独立图层）

enum DetailBackdropCache {
    nonisolated(unsafe) private static let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>(); c.countLimit = 60; return c
    }()
    nonisolated static func get(_ u: URL) -> UIImage? { cache.object(forKey: u as NSURL) }
    nonisolated static func set(_ u: URL, _ img: UIImage) { cache.setObject(img, forKey: u as NSURL) }
}

/// 背景图（backdrop / 海报）缩到 180 宽做一次高斯模糊并按地址缓存，全屏铺满 + 暗色渐变遮罩；不做任何循环动画
struct DetailBlurBackdrop: View {
    let url: URL?
    /// 背景图还没好时先用海报的模糊小图（PosterTone 已有缓存，进来同步可用），不出现空白
    let fallback: UIImage?
    @State private var img: UIImage?
    @State private var imgURL: URL?

    var body: some View {
        let ready: UIImage? = {
            guard let url else { return nil }
            if imgURL == url, let img { return img }
            return DetailBackdropCache.get(url)
        }()
        ZStack {
            HomeStyle.bg
            if let fallback {
                Color.clear.overlay { Image(uiImage: fallback).resizable().scaledToFill() }.clipped()
            }
            if let ready {
                Color.clear.overlay { Image(uiImage: ready).resizable().scaledToFill() }.clipped()
                    .transition(.opacity)
            }
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0),
                                   .init(color: .black.opacity(0.55), location: 0.45),
                                   .init(color: .black.opacity(0.82), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task(id: url) {
            guard let u = url else { return }
            if let c = DetailBackdropCache.get(u) { img = c; imgURL = u; return }
            var src = PosterCache.shared.cached(u)
            if src == nil { src = await PosterCache.shared.loadLocal(u) }
            if src == nil { src = await PosterCache.shared.load(u) }
            guard let src, !Task.isCancelled else { return }
            let out = await Task.detached(priority: .userInitiated) { HeroSync.blur(src) }.value
            guard let out, !Task.isCancelled else { return }
            DetailBackdropCache.set(u, out)
            withAnimation(.easeOut(duration: 0.3)) { img = out; imgURL = u }
        }
    }
}
