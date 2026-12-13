import SwiftUI
import Observation

// 1.23.252 补 音乐歌手页 Cinematic Transition（第三阶段，沿用 DetailZoom / MusicAlbumZoom 的做法）
// - 圆形歌手头像用 matchedTransitionSource（clipShape(Circle())）登记，歌手页 navigationTransition(.zoom) 放大到顶部全宽大图，
//   返回 / 左边缘侧滑反向缩回原头像，可中途打断。路由 MusicRoute.artistZoom(歌手名, 「a|排|歌手名」)，见 MusicZoom.artistRoute。
// - 滚动位置写进 ArtistHeaderScroll（独立 @Observable 小对象），只有背景层 / 顶栏毛玻璃 / 顶栏小标题读它，整页 body 不读，滚动时不整页重算。
// - 大图视差用 visualEffect（只 offset / scaleEffect / opacity）：0.5x 上移并淡出，下拉最多放大 1.15x；
//   背景（模糊歌手图 + 深色遮罩）是静态独立图层，只随滚动 0.2x 平移；前景内容 1x。没有任何循环动画。

@MainActor @Observable
final class ArtistHeaderScroll {
    /// 归一化后的滚动距离（顶部 = 0，下拉为负）
    var y: CGFloat = 0
    /// 滚过约 300pt：顶栏变成毛玻璃，显示小头像 + 小名字
    var collapsed = false
    /// 大播放键已经滚到顶栏下面：顶栏出现小播放键
    var playGone = false

    func update(_ y: CGFloat, hero: CGFloat) {
        if self.y != y { self.y = y }
        let c = y > 280
        // 大播放键底部约在 hero + 34，顶栏底部约 100pt
        let p = y > max(hero - 60, 120)
        if c != collapsed || p != playGone {
            withAnimation(.easeInOut(duration: 0.2)) {
                collapsed = c
                playGone = p
            }
        }
    }
}

/// 顶部大图：上滑时 0.5x 视差（向下偏移一半滚动距离）+ 淡出；下拉时从底部放大，最多 1.15x，超出部分整体上移盖住顶部空隙
struct ArtistParallaxHero: ViewModifier {
    var height: CGFloat
    func body(content: Content) -> some View {
        content.visualEffect { c, proxy in
            let h = max(height, 1)
            let m = proxy.frame(in: .scrollView).minY
            let up = min(max(-m, 0), h)
            let pull = max(m, 0)
            let grow = min(pull, h * 0.15)
            return c
                .scaleEffect(1 + grow / h, anchor: .bottom)
                .offset(y: up * 0.5 - (pull - grow))
                .opacity(1 - Double(up / h))
        }
    }
}

/// 背景层：固定深色底 → 模糊歌手图（第一次拿到时淡入一次）+ 深色遮罩；只做 0.2x 平移
struct ArtistParallaxBackdrop: View {
    let scroll: ArtistHeaderScroll
    let blurred: UIImage?

    var body: some View {
        ZStack {
            HomeStyle.bg.ignoresSafeArea()
            ArtistBackdropImage(blurred: blurred)
                .padding(.top, -40)
                .padding(.bottom, -160)
                .offset(y: min(max(-scroll.y * 0.2, -160), 40))
                .ignoresSafeArea()
        }
        .allowsHitTesting(false)
    }
}

/// 背景图本身（不读滚动，平移时不重画）
private struct ArtistBackdropImage: View {
    let blurred: UIImage?
    var body: some View {
        ZStack {
            if let blurred {
                Color.clear.overlay { Image(uiImage: blurred).resizable().scaledToFill() }.clipped()
                    .transition(.opacity)
            }
            Color.black.opacity(blurred == nil ? 0 : 0.35)
            LinearGradient(stops: [.init(color: .black.opacity(0.15), location: 0),
                                   .init(color: .black.opacity(0.4), location: 0.5),
                                   .init(color: .black.opacity(0.7), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .drawingGroup()
    }
}

/// 顶栏毛玻璃（导航栏背景保持隐藏，这一层画在内容上面、导航栏按钮下面）
struct ArtistTopGlass: View {
    let scroll: ArtistHeaderScroll
    var body: some View {
        Color.clear
            .frame(height: 46)
            .frame(maxWidth: .infinity)
            .background(.regularMaterial, ignoresSafeAreaEdges: .top)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5) }
            .opacity(scroll.collapsed ? 1 : 0)
            .allowsHitTesting(false)
    }
}

/// 顶栏中间：32pt 圆头像 + 名字（收起后出现）、小播放键（大播放键滚出后出现）。始终占位，不让左右按钮移动
struct ArtistTitleChip: View {
    let scroll: ArtistHeaderScroll
    let name: String
    let cover: String?
    let tint: Color
    let canPlay: Bool
    let play: () -> Void

    var body: some View {
        let showPlay = scroll.playGone && canPlay
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                MusicCover(cover: cover, size: 32, corner: 16)
                Text(name).font(.headline).lineLimit(1)
            }
            .opacity(scroll.collapsed ? 1 : 0)
            Button(action: play) {
                Image(systemName: "play.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(Color.white, in: Circle())
            }
            .buttonStyle(.plain)
            .opacity(showPlay ? 1 : 0)
            .scaleEffect(showPlay ? 1 : 0.7)
            .allowsHitTesting(showPlay)
            .accessibilityHidden(!showPlay)
        }
        .frame(maxWidth: 260)
    }
}

/// 匹配到的名字写法（只展示，不能输入）
struct ArtistSpellingsBlock: View {
    let names: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("名字写法").font(.headline)
            Text(names.joined(separator: "  ·  "))
                .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
            Text("曲库里这些写法都归到这位歌手。").font(.caption).foregroundStyle(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.top, 30)
    }
}
