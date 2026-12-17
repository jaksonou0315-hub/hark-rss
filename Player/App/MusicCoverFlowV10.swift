import SwiftUI

// 1.23.275 Cover Flow v10（用户 CinematicMusicApp_v10，替换 1.23.208 的旧轮播；只用在音乐主页）
// - 1.23.286 几何按参考图 01 调参（见 MusicFlowGeometry）：方形卡、中间一张带厚玻璃边、两侧 ±58° 斜放（透视 0.3）、两侧缩到 0.72、倒影 = 宽 × 0.42
// - 拖动实时跟手（d 用小数位置算，手指往右 → 卡片往右；v10 原版 dragInfluence 符号反了，这里改正）；
//   松手用 predictedEndTranslation，阈值 max(34, 宽*0.16)，一次甩 1–2 张，spring(0.48, 0.82)；左滑 = 下一张
// - 只画选中 ±4 张（拖动中按实时位置取 ±5 的窗口），大曲库不卡；封面走 MusicCover（缓存 / 后台解码，body 里不解码）
// - 横拖时 MusicPagerGate 暂停外层通道翻页（1.23.273 的门照旧）

enum MusicFlowGeometry {
    // 1.23.286 按参考图 01 调参（公式结构仍是 v10：随小数位置 d 连续变化，拖动跟手）：
    // 两侧转角到 ±58° 后不再加大（经典 Cover Flow，侧面封面不会转成一条线）；第一张离中心 0.245 宽，之后每张 0.135 宽
    static func clamped(_ d: CGFloat) -> CGFloat { min(max(d, -1), 1) }
    static func scale(_ d: CGFloat) -> CGFloat {
        let a: CGFloat = abs(d)
        if a <= 1 { return 1 - a * 0.28 }
        return max(0.6, 0.72 - (a - 1) * 0.04)
    }
    static func rotation(_ d: CGFloat) -> Double { Double(clamped(d)) * -58 }
    static func offset(_ d: CGFloat, _ first: CGFloat, _ step: CGFloat) -> CGFloat {
        let a: CGFloat = abs(d)
        let r: CGFloat = a <= 1 ? a * first : first + (a - 1) * step
        return d < 0 ? -r : r
    }
    static func zIndex(_ d: CGFloat) -> Double { 100 - Double(abs(d)) }
    // 1.23.287 参考图 03：两侧封面更亮、露出更多，不发灰
    static func opacity(_ d: CGFloat) -> Double { max(0.55, 1 - Double(abs(d)) * 0.08) }
    /// 玻璃边只在中间那张显示，拖动时随位置淡入淡出
    static func rim(_ d: CGFloat) -> Double { Double(max(0, 1 - abs(d) * 1.4)) }

    /// (卡片外框边长, 第一张间距, 之后每张间距)。参考图：中间卡（含玻璃边）≈ 宽 × 0.345；iPad / 宽容器 240–320
    static func metrics(width w: CGFloat) -> (card: CGFloat, first: CGFloat, step: CGFloat) {
        if w >= 640 {
            let c: CGFloat = min(max(w * 0.26, 240), 320)
            return (c, c * 0.72, c * 0.40)
        }
        let ww: CGFloat = w > 0 ? w : 390
        let c: CGFloat = max(112, ww * 0.345)
        // 1.23.287 参考图 03：第一张离中心更远（0.255 宽），两侧封面露出更多；之后每张 0.13 宽
        return (c, ww * 0.255, ww * 0.13)
    }

    /// 透视（参考图两侧封面上下边几乎平行，比 v10 的 0.62 弱）
    static let perspective: CGFloat = 0.3

    /// 倒影高度（卡片边长的比例）
    static let reflection: CGFloat = 0.42
}

struct MusicCoverFlow: View {
    var albums: [MusicAlbum]
    @Binding var current: String?
    /// 外面量好的可用宽度（主页传进来；0 = 用窗口宽）
    var width: CGFloat = 0

    @State private var pos: Int = 0
    @State private var dragX: CGFloat = 0
    @State private var horizontal = false
    /// 1.23.273 手指按着轮播：横拖时暂停音乐页外层左右翻页
    @GestureState private var touching = false

    private var boxWidth: CGFloat { width > 0 ? width : Device.windowSize.width }

    var body: some View {
        let m = MusicFlowGeometry.metrics(width: boxWidth)
        // 1.23.286 高度 = 卡片 + 倒影（参考图 01：倒影铺在卡片下面，页码点 / 专辑名压在倒影上）
        let h: CGFloat = m.card * (1 + MusicFlowGeometry.reflection)
        ZStack(alignment: .top) {
            cards(m)
        }
        .frame(maxWidth: .infinity)
        .frame(height: h, alignment: .top)
        .clipped()
        .contentShape(Rectangle())
        .gesture(dragGesture(cover: m.card))
        .onChange(of: touching) { _, t in if !t { endTouch() } }
        .onDisappear { MusicPagerGate.shared.set(false) }
        .onAppear { syncFromCurrent(animated: false) }
        .onChange(of: current) { _, _ in syncFromCurrent(animated: true) }
        .onChange(of: albums.map(\.id)) { _, _ in syncFromCurrent(animated: false) }
    }

    // MARK: 卡片

    private func liveCenter(_ cover: CGFloat) -> CGFloat {
        // 手指往右（dragX > 0）→ 中心位置往前一张的方向走 → 卡片跟着往右
        // 1.23.279 v10：拖动影响 = 位移 / (coverWidth × 0.72)
        CGFloat(pos) - dragX / max(cover * 0.72, 1)
    }

    private func window(_ center: CGFloat) -> [Int] {
        guard !albums.isEmpty else { return [] }
        let c = Int(center.rounded())
        let lo = max(0, c - 5)
        let hi = min(albums.count - 1, c + 5)
        guard lo <= hi else { return [] }
        return Array(lo...hi)
    }

    @ViewBuilder private func cards(_ m: (card: CGFloat, first: CGFloat, step: CGFloat)) -> some View {
        let center = liveCenter(m.card)
        ForEach(window(center), id: \.self) { i in
            let d: CGFloat = CGFloat(i) - center
            if abs(d) <= 4.5 {
                card(i, cover: m.card, rim: MusicFlowGeometry.rim(d))
                    .scaleEffect(MusicFlowGeometry.scale(d), anchor: .top)
                    .rotation3DEffect(.degrees(MusicFlowGeometry.rotation(d)), axis: (x: 0, y: 1, z: 0), perspective: MusicFlowGeometry.perspective)
                    // 1.23.287 参考图 03：两侧封面上沿只比中间低一点（原来低太多）
                    .offset(x: MusicFlowGeometry.offset(d, m.first, m.step), y: m.card * (1 - MusicFlowGeometry.scale(d)) * 0.32)
                    .opacity(MusicFlowGeometry.opacity(d))
                    .zIndex(MusicFlowGeometry.zIndex(d))
            }
        }
    }

    @ViewBuilder private func card(_ i: Int, cover: CGFloat, rim: Double) -> some View {
        let a: MusicAlbum = albums[i]
        if i == pos {
            NavigationLink(value: MusicZoom.route(a.id, "flow")) { MusicFlowCard(album: a, width: cover, zoom: true, rim: rim) }
                .buttonStyle(.plain)
                .lockedContextMenu { MusicAlbumMenu(album: a) }
                .accessibilityLabel("\(a.title)，\(a.artist)")
                .accessibilityAddTraits(.isSelected)
        } else {
            Button { go(to: i) } label: { MusicFlowCard(album: a, width: cover, zoom: false, rim: rim) }
                .buttonStyle(.plain)
                .accessibilityLabel("\(a.title)，\(a.artist)")
        }
    }

    // MARK: 手势

    private func dragGesture(cover: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { v in onDrag(v) }
            .onEnded { v in onRelease(v, cover: cover) }
    }


    private func onDrag(_ v: DragGesture.Value) {
        if !horizontal {
            guard abs(v.translation.width) > abs(v.translation.height) else { return }
            horizontal = true
            MusicPagerGate.shared.set(true)
        }
        // 首尾两端加阻尼，拖不出边界太多
        let t: CGFloat = v.translation.width
        let atStart = pos == 0 && t > 0
        let atEnd = pos == albums.count - 1 && t < 0
        dragX = (atStart || atEnd) ? t * 0.35 : t
    }

    private func onRelease(_ v: DragGesture.Value, cover: CGFloat) {
        MusicPagerGate.shared.set(false)
        guard horizontal else { return }
        horizontal = false
        let threshold: CGFloat = max(34, cover * 0.16)
        let predicted: CGFloat = v.predictedEndTranslation.width
        let moved: CGFloat = v.translation.width
        let movement: CGFloat = abs(predicted) > abs(moved) * 1.25 ? predicted : moved
        let steps: Int = max(1, min(2, Int(abs(movement) / threshold)))     // 1.23.279 v10：至少翻一张，最多两张
        let dir: Int = movement < 0 ? 1 : -1          // 左滑 = 下一张
        go(to: pos + dir * steps)
    }

    private func endTouch() {
        MusicPagerGate.shared.set(false)
        // 手势被系统取消（没走 onEnded）：弹回整数位置
        if horizontal || dragX != 0 {
            horizontal = false
            withAnimation(.spring(response: 0.48, dampingFraction: 0.82)) { dragX = 0 }
        }
    }

    private func go(to i: Int) {
        guard !albums.isEmpty else { return }
        let k = min(max(0, i), albums.count - 1)
        withAnimation(.spring(response: 0.48, dampingFraction: 0.82)) {
            pos = k
            dragX = 0
        }
        if current != albums[k].id { current = albums[k].id }
    }

    private func syncFromCurrent(animated: Bool) {
        guard !albums.isEmpty else { return }
        if current == nil || !albums.contains(where: { $0.id == current }) {
            current = albums.first?.id
        }
        let i = albums.firstIndex { $0.id == current } ?? 0
        guard i != pos, dragX == 0 else { return }
        if animated {
            withAnimation(.spring(response: 0.48, dampingFraction: 0.82)) { pos = i }
        } else {
            pos = i
        }
    }
}

/// 一张卡（1.23.286 参考图 01）：外框正方形；里面 1:1 封面（四周留一圈玻璃边，只有中间那张显示玻璃边）+ 下面的倒影（渐隐）。
/// 只有封面本身是 zoom 来源
private struct MusicFlowCard: View {
    let album: MusicAlbum
    let width: CGFloat
    let zoom: Bool
    /// 玻璃边可见度 0…1（中间 = 1，两侧 = 0）
    var rim: Double = 0

    private var inset: CGFloat { (width * 0.05).rounded() }   // 1.23.287 参考图 03 玻璃边稍厚一点
    private var outerR: CGFloat { width * 0.1 }
    private var innerR: CGFloat { max(6, width * 0.1 - inset) }

    var body: some View {
        VStack(spacing: 0) {
            face
            reflection
        }
        .frame(width: width, height: width * (1 + MusicFlowGeometry.reflection), alignment: .top)
        .contentShape(Rectangle())
    }

    private var face: some View {
        art
            .padding(inset)
            .frame(width: width, height: width)
            .background { glassRim.opacity(rim) }
            .shadow(color: .black.opacity(0.45), radius: 18, x: 0, y: 14)
    }

    @ViewBuilder private var art: some View {
        let side: CGFloat = width - inset * 2
        let shape = RoundedRectangle(cornerRadius: innerR, style: .continuous)
        let img = MusicCover(cover: album.cover, size: side, corner: innerR, gen: (album.title, album.artist))
            .clipShape(shape)
            .overlay { shape.stroke(Color.white.opacity(0.18), lineWidth: 0.8) }
        if zoom {
            img.musicZoomSource(album.id, row: "flow", corner: innerR)   // 1.23.252 zoom 来源 id 照旧（row "flow"）
        } else {
            img
        }
    }

    /// 厚玻璃边：磨砂 + 白色高光渐变 + 亮描边 + 一点紫粉外光（不用 glassEffect，3D 旋转下也稳定）
    private var glassRim: some View {
        let shape = RoundedRectangle(cornerRadius: outerR, style: .continuous)
        return ZStack {
            shape.fill(.ultraThinMaterial).opacity(0.55)
            // 1.23.287 参考图 03：玻璃边更亮、更通透
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.42), Color.white.opacity(0.10), Color(red: 0.75, green: 0.6, blue: 1).opacity(0.22)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.75), Color.white.opacity(0.18), Color(red: 1, green: 0.6, blue: 0.85).opacity(0.55)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.4)
        }
        .shadow(color: Color(red: 0.7, green: 0.45, blue: 1).opacity(0.35), radius: 14)
    }

    private var reflection: some View {
        MusicCover(cover: album.cover, size: width - inset * 2, corner: innerR, gen: (album.title, album.artist))
            .scaleEffect(x: 1, y: -1, anchor: .center)
            .frame(width: width - inset * 2, height: width * MusicFlowGeometry.reflection, alignment: .top)
            .clipped()
            .mask { MusicFlowCard.fade }
            .blur(radius: 0.8)   // 1.23.287 参考图 03 倒影更清晰、更亮
            .opacity(0.85)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private static var fade: LinearGradient {
        LinearGradient(
        stops: [.init(color: .white.opacity(0.65), location: 0),
                .init(color: .white.opacity(0.28), location: 0.45),
                .init(color: .clear, location: 1)],
        startPoint: .top, endPoint: .bottom)
    }
}

/// 页码点（参考图 01：选中一条短白胶囊，其余小圆点；专辑多时只显示当前前后几个）
struct MusicFlowDots: View {
    let count: Int
    let index: Int

    var body: some View {
        let lo: Int = max(0, min(index - 2, count - 5))
        let hi: Int = min(count - 1, lo + 4)
        HStack(spacing: 5) {
            if count > 1, lo <= hi {
                ForEach(lo...hi, id: \.self) { i in dot(i, lo: lo, hi: hi) }
            }
        }
        .frame(height: 6)
        .animation(.easeInOut(duration: 0.25), value: index)
        .accessibilityHidden(true)
    }

    /// 窗口两头还有更多时，最边上的点画小一号
    private func dot(_ i: Int, lo: Int, hi: Int) -> some View {
        let on: Bool = i == index
        let edge: Bool = (i == lo && lo > 0) || (i == hi && hi < count - 1)
        let w: CGFloat = on ? 14 : (edge ? 3 : 4)
        let h: CGFloat = edge && !on ? 3 : 4
        return Capsule()
            .fill(Color.white.opacity(on ? 0.9 : 0.35))
            .frame(width: w, height: h)
    }
}

/// 1.23.286 音乐主页顶部的深紫蓝极光（参考图 01）：深底 + 几道模糊的紫 / 蓝 / 青光。静态渐变，不解码图片、不做动画
struct MusicHomeAurora: View {
    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width
            let h: CGFloat = g.size.height
            ZStack {
                LinearGradient(colors: [Color(red: 0.06, green: 0.06, blue: 0.16), Color(red: 0.05, green: 0.05, blue: 0.11).opacity(0.6)],
                               startPoint: .top, endPoint: .bottom)
                streak(Color(red: 0.42, green: 0.36, blue: 0.95), w * 0.55, h * 0.16, w * 0.9, h * 0.22, -18)
                streak(Color(red: 0.62, green: 0.30, blue: 0.85), w * 0.25, h * 0.42, w * 0.8, h * 0.18, 12)
                streak(Color(red: 0.12, green: 0.62, blue: 0.70), w * 0.92, h * 0.24, w * 0.55, h * 0.2, -35)
                streak(Color(red: 0.25, green: 0.35, blue: 0.85), w * 0.6, h * 0.62, w * 1.1, h * 0.2, 0)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func streak(_ c: Color, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ deg: Double) -> some View {
        Ellipse()
            .fill(c.opacity(0.42))
            .frame(width: w, height: h)
            .rotationEffect(.degrees(deg))
            .blur(radius: 46)
            .position(x: x, y: y)
    }
}

/// 1.23.286 主页 Cover Flow 主区（参考图 01）：3D 封面流 → 中间卡下面页码点 → 专辑名（大、居中）/ 歌手（小、灰）。
/// 页码点和文字压在倒影上（点不到，手势照旧给封面流）
struct MusicFlowHero: View {
    let albums: [MusicAlbum]
    @Binding var current: String?
    var width: CGFloat

    private var selectedIndex: Int { albums.firstIndex { $0.id == current } ?? 0 }
    /// 还没量到宽度时用窗口宽（和 MusicCoverFlow 一样）
    private var w: CGFloat { width > 0 ? width : Device.windowSize.width }

    var body: some View {
        let idx: Int = selectedIndex
        let card: CGFloat = MusicFlowGeometry.metrics(width: w).card
        ZStack(alignment: .top) {
            MusicCoverFlow(albums: albums, current: $current, width: w)
            VStack(spacing: 0) {
                Color.clear.frame(height: card + 7)   // 1.23.287 参考图 03 页码点贴在中间卡下面
                MusicFlowDots(count: albums.count, index: idx)
                if albums.indices.contains(idx) {
                    caption(albums[idx])
                        .padding(.top, 10)
                        .animation(.easeInOut(duration: 0.25), value: idx)
                }
            }
            .allowsHitTesting(false)
        }
        .foregroundStyle(Color.white)
    }

    private func caption(_ a: MusicAlbum) -> some View {
        let k: CGFloat = MusicLG.k(w)
        return VStack(spacing: 3) {
            Text(a.title.isEmpty ? "未知专辑" : a.title)
                .font(.system(size: 20 * k, weight: .semibold))   // 1.23.287 参考图 03 专辑名 / 歌手
                .lineLimit(1)
                .contentTransition(.opacity)
                .shadow(color: .black.opacity(0.5), radius: 6)
            Text(ArtistAlias.display(a.artist))
                .font(.system(size: 13 * k, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.6))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
    }
}
