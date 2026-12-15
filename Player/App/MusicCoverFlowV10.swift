import SwiftUI

// 1.23.275 Cover Flow v10（用户 CinematicMusicApp_v10，替换 1.23.208 的旧轮播；只用在音乐主页）
// - 几何完全按 v10：scale = max(0.70, 1-|d|*0.115)、rotationY = d * -31°、perspective 0.62、offset = d * spacing、
//   opacity = max(0.48, 1-|d|*0.19)、zIndex = 100-|d|；卡片圆角 13、白 17% 描边、阴影、倒影高 = 宽 × 0.34
// - 拖动实时跟手（d 用小数位置算，手指往右 → 卡片往右；v10 原版 dragInfluence 符号反了，这里改正）；
//   松手用 predictedEndTranslation，阈值 max(34, 宽*0.16)，一次甩 1–2 张，spring(0.48, 0.82)；左滑 = 下一张
// - 只画选中 ±4 张（拖动中按实时位置取 ±5 的窗口），大曲库不卡；封面走 MusicCover（缓存 / 后台解码，body 里不解码）
// - 横拖时 MusicPagerGate 暂停外层通道翻页（1.23.273 的门照旧）

enum MusicFlowGeometry {
    static func scale(_ d: CGFloat) -> CGFloat { max(0.70, 1 - abs(d) * 0.115) }
    static func rotation(_ d: CGFloat) -> Double { Double(d) * -31 }
    static func offset(_ d: CGFloat, _ spacing: CGFloat) -> CGFloat { d * spacing }
    static func zIndex(_ d: CGFloat) -> Double { 100 - Double(abs(d)) }
    static func opacity(_ d: CGFloat) -> Double { max(0.48, 1 - Double(abs(d)) * 0.19) }

    /// 封面宽 / 间距：iPhone ≈ 宽 × 0.6（最大 238）；iPad / 宽容器 300–340，间距更大、两边露更多张
    static func metrics(width w: CGFloat) -> (cover: CGFloat, spacing: CGFloat) {
        if w >= 640 {
            let c: CGFloat = min(max(w * 0.3, 300), 340)
            return (c, c * 0.68)
        }
        let c: CGFloat = min(max(w * 0.6, 150), 238)
        return (c, c * 0.597)        // v10：238 → 142
    }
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
        let h: CGFloat = m.cover * 1.34 + 28
        ZStack {
            cards(cover: m.cover, spacing: m.spacing)
        }
        .frame(maxWidth: .infinity)
        .frame(height: h)
        .contentShape(Rectangle())
        .gesture(dragGesture(cover: m.cover, spacing: m.spacing))
        .onChange(of: touching) { _, t in if !t { endTouch() } }
        .onDisappear { MusicPagerGate.shared.set(false) }
        .onAppear { syncFromCurrent(animated: false) }
        .onChange(of: current) { _, _ in syncFromCurrent(animated: true) }
        .onChange(of: albums.map(\.id)) { _, _ in syncFromCurrent(animated: false) }
    }

    // MARK: 卡片

    private func liveCenter(_ spacing: CGFloat) -> CGFloat {
        // 手指往右（dragX > 0）→ 中心位置往前一张的方向走 → 卡片跟着往右
        CGFloat(pos) - dragX / max(spacing, 1)
    }

    private func window(_ center: CGFloat) -> [Int] {
        guard !albums.isEmpty else { return [] }
        let c = Int(center.rounded())
        let lo = max(0, c - 5)
        let hi = min(albums.count - 1, c + 5)
        guard lo <= hi else { return [] }
        return Array(lo...hi)
    }

    @ViewBuilder private func cards(cover: CGFloat, spacing: CGFloat) -> some View {
        let center = liveCenter(spacing)
        ForEach(window(center), id: \.self) { i in
            let d: CGFloat = CGFloat(i) - center
            if abs(d) <= 4.5 {
                card(i, cover: cover)
                    .scaleEffect(MusicFlowGeometry.scale(d))
                    .rotation3DEffect(.degrees(MusicFlowGeometry.rotation(d)), axis: (x: 0, y: 1, z: 0), perspective: 0.62)
                    .offset(x: MusicFlowGeometry.offset(d, spacing))
                    .opacity(MusicFlowGeometry.opacity(d))
                    .zIndex(MusicFlowGeometry.zIndex(d))
            }
        }
    }

    @ViewBuilder private func card(_ i: Int, cover: CGFloat) -> some View {
        let a: MusicAlbum = albums[i]
        if i == pos {
            NavigationLink(value: MusicZoom.route(a.id, "flow")) { MusicFlowCard(album: a, width: cover, zoom: true) }
                .buttonStyle(.plain)
                .lockedContextMenu { MusicAlbumMenu(album: a) }
                .accessibilityLabel("\(a.title)，\(a.artist)")
                .accessibilityAddTraits(.isSelected)
        } else {
            Button { go(to: i) } label: { MusicFlowCard(album: a, width: cover, zoom: false) }
                .buttonStyle(.plain)
                .accessibilityLabel("\(a.title)，\(a.artist)")
        }
    }

    // MARK: 手势

    private func dragGesture(cover: CGFloat, spacing: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { v in onDrag(v) }
            .onEnded { v in onRelease(v, cover: cover, spacing: spacing) }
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

    private func onRelease(_ v: DragGesture.Value, cover: CGFloat, spacing: CGFloat) {
        MusicPagerGate.shared.set(false)
        guard horizontal else { return }
        horizontal = false
        let threshold: CGFloat = max(34, cover * 0.16)
        let predicted: CGFloat = v.predictedEndTranslation.width
        let moved: CGFloat = v.translation.width
        let movement: CGFloat = abs(predicted) > abs(moved) * 1.25 ? predicted : moved
        let steps: Int = min(2, Int(abs(movement) / threshold))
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

/// 一张卡：1:1 封面（圆角 13、白 17% 描边、阴影）+ 倒影（高 = 宽 × 0.34，渐隐）。只有封面本身是 zoom 来源
private struct MusicFlowCard: View {
    let album: MusicAlbum
    let width: CGFloat
    let zoom: Bool

    var body: some View {
        VStack(spacing: 0) {
            face
            reflection
        }
        .frame(width: width, height: width * 1.34, alignment: .top)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var face: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let art = MusicCover(cover: album.cover, size: width, corner: 13, gen: (album.title, album.artist))
            .clipShape(shape)
            .overlay { shape.stroke(Color.white.opacity(0.17), lineWidth: 0.8) }
            .shadow(color: .black.opacity(0.48), radius: 22, x: 0, y: 18)
        if zoom {
            art.musicZoomSource(album.id, row: "flow", corner: 13)   // 1.23.252 zoom 来源 id 照旧（row "flow"）
        } else {
            art
        }
    }

    private var reflection: some View {
        MusicCover(cover: album.cover, size: width, corner: 13, gen: (album.title, album.artist))
            .scaleEffect(x: 1, y: -1, anchor: .center)
            .frame(width: width, height: width * 0.34, alignment: .top)
            .clipped()
            .mask { MusicFlowCard.fade }
            .blur(radius: 1.2)
            .opacity(0.55)
            .offset(y: -1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private static var fade: LinearGradient {
        LinearGradient(
        stops: [.init(color: .white.opacity(0.32), location: 0),
                .init(color: .white.opacity(0.10), location: 0.42),
                .init(color: .clear, location: 1)],
        startPoint: .top, endPoint: .bottom)
    }
}

/// 附近几张的小圆点（专辑多时只显示当前前后 3 个）
struct MusicFlowDots: View {
    let count: Int
    let index: Int

    var body: some View {
        let lo: Int = max(0, min(index - 3, count - 7))
        let hi: Int = min(count - 1, lo + 6)
        HStack(spacing: 6) {
            if count > 1, lo <= hi {
                ForEach(lo...hi, id: \.self) { i in dot(i, lo: lo, hi: hi) }
            }
        }
        .frame(height: 8)
        .animation(.easeInOut(duration: 0.25), value: index)
        .accessibilityHidden(true)
    }

    /// 窗口两头还有更多时，最边上的点画小一号
    private func dot(_ i: Int, lo: Int, hi: Int) -> some View {
        let on: Bool = i == index
        let edge: Bool = (i == lo && lo > 0) || (i == hi && hi < count - 1)
        let w: CGFloat = on ? 16 : (edge ? 4 : 6)
        let h: CGFloat = edge && !on ? 4 : 6
        return Capsule()
            .fill(Color.primary.opacity(on ? 0.85 : 0.25))
            .frame(width: w, height: h)
    }
}

/// v10 AlbumAtmosphereBackground 的音乐主页版：当前封面（已缓存的 200px 模糊小图）铺满裁切 + 再模糊
/// + 主色径向光晕 + 一个很慢的漂移动画（用户批准的例外）；换封面 0.8 秒交叉淡入。
/// 取色 / 模糊图都走 AlbumLook（后台生成、内存 + 磁盘缓存），body 里不解码。
/// 减弱动态效果 / 低电量 / 发热 / 后台 / 电影级总开关关 → 不漂移（静止）
struct MusicFlowAtmosphere: View {
    let cover: String?

    @State private var look: AlbumLook.Look?
    @State private var drift = false
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @AppStorage(CinematicPrefs.master) private var cineOn = true

    private var canDrift: Bool {
        visible && cineOn && CinematicEnv.shared.calm(reduceMotion: reduceMotion, phase: phase)
    }

    var body: some View {
        ZStack {
            if let l = look {
                MusicFlowAtmosphereLayer(look: l, drift: drift)
                    .id(l.key)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.8), value: look?.key)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { visible = true; updateDrift() }
        .onDisappear { visible = false; updateDrift() }
        .onChange(of: canDrift) { _, _ in updateDrift() }
        .task(id: cover) { await load() }
    }

    private func updateDrift() {
        if canDrift {
            guard !drift else { return }
            withAnimation(.easeInOut(duration: 12).repeatForever(autoreverses: true)) { drift = true }
        } else if drift {
            withAnimation(.easeOut(duration: 0.6)) { drift = false }
        }
    }

    private func load() async {
        guard let c = cover, !c.isEmpty else { return }
        if let l = AlbumLook.cachedLook(c), l.pal != nil { look = l; return }
        let l = await AlbumLook.look(c)
        guard !Task.isCancelled, let l else { return }
        look = l
    }
}

private struct MusicFlowAtmosphereLayer: View {
    let look: AlbumLook.Look
    let drift: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack {
                blurred(geo.size)
                glow(geo.size)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
    }

    @ViewBuilder private func blurred(_ s: CGSize) -> some View {
        if let img = look.img {
            Color.clear
                .frame(width: s.width * 1.25, height: s.height * 1.1)
                .overlay { Image(uiImage: img).resizable().scaledToFill() }
                .clipped()
                .blur(radius: 28)
                .opacity(0.55)
                .scaleEffect(drift ? 1.10 : 1.02)
                .offset(x: drift ? 24 : -18, y: drift ? -18 : 16)
        }
    }

    private func glow(_ s: CGSize) -> some View {
        let c: Color = look.pal?.main ?? Color.gray
        let center = UnitPoint(x: drift ? 0.68 : 0.34, y: drift ? 0.32 : 0.55)
        return RadialGradient(colors: [c.opacity(0.62), c.opacity(0.18), .clear],
                              center: center, startRadius: 8, endRadius: max(s.width, 1) * 0.78)
            .blur(radius: 30)
    }
}
