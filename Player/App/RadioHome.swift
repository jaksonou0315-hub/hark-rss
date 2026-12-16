import SwiftUI

// MARK: - 1.23.276 电台通道首页（音乐页顶部「电台」那一页）
// NOW PLAYING 大卡 + 我的收藏 + 我的电台；右上 ⋯ 菜单（导入电台 / 排序 / 电台订阅 / 设置）。
// 手机：我的电台横向滑动；iPad 宽屏（regular 且实测宽 ≥ 600）：自适应多列格子，大卡限宽。
// 1.23.278 换「蓝湖」主题：静态晨雾蓝湖背景（不动画）+ 多层磨砂玻璃卡片；布局 / 功能 / 文字不变。
// 1.23.281「梦幻蓝紫玻璃」：NOW PLAYING 大卡改通透蓝紫薄玻璃，封面改圆形玻璃泡，三个按钮改玻璃水泡；⋯ 改冰川白玻璃。
// 1.23.283 v18：大框压矮约 20%（玻璃泡 / 按钮同比缩小）；我的电台小块横滑（按实测宽度约露 3.5 块）；
// 下面「＋ 添加电台」胶囊（约 50pt）+ 同高玻璃爱心圆（进我的收藏页）；主页「我的收藏」整块删掉；区块间距收紧。

struct MusicRadioSection: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var width: CGFloat = 0
    @State private var menuOpen = false
    @State private var showPlayer = false
    @State private var showImport = false
    @State private var showSort = false
    @State private var renaming: RadioStation?
    @State private var newName = ""

    private var wide: Bool { hSize == .regular && width >= 600 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if radio.stations.isEmpty {
                emptyState
            } else {
                RadioNowCard(openPlayer: { showPlayer = true })
                    .frame(maxWidth: 640, alignment: .leading)
                mineSection
                actionRow
            }
        }
        // 1.23.279 最后一行滚得出迷你条 + 标签栏
        .padding(.bottom, 96)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
        // 1.23.279 蓝湖背景改成整屏铺在通道后面（MusicView 的 RadioChannelBackdrop，含顶部胶囊 / 导航栏），这里不再跟着内容滚
        .overlay(alignment: .topTrailing) { menuLayer }
        .radioToastHost()
        .fullScreenCover(isPresented: $showImport) { RadioImportSheet(onOpen: openFromImport) }
        .sheet(isPresented: $showSort) { RadioSortSheet() }
        .fullScreenCover(isPresented: $showPlayer) { RadioPlayerView() }
        .alert("重命名", isPresented: renameBinding) {
            TextField("台名", text: $newName)
            Button("好") { if let r = renaming { radio.rename(r.id, newName) }; renaming = nil }
            Button("取消", role: .cancel) { renaming = nil }
        }
        .onAppear { RadioListenClock.shared.start() }
        .onDisappear { menuOpen = false }
    }

    /// 导入页「打开这个电台」：先收起导入页，再打开播放页
    private func openFromImport(_ s: RadioStation) {
        showImport = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            showPlayer = true
        }
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var playingId: UUID? { radio.station(for: player.current)?.id }

    // MARK: 顶部

    private var header: some View {
        HStack(alignment: .center) {
            Text("NOW PLAYING")
                .font(.system(size: 20, weight: .heavy))
                .foregroundStyle(.white)
                .shadow(color: RadioPalette.inkShadow, radius: 6, y: 1)
            Spacer()
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { menuOpen.toggle() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .radioGlassCircle(tint: RadioPalette.iceTint)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多操作")
        }
    }

    // MARK: ⋯ 菜单（自己画的玻璃菜单；推页的两项是 NavigationLink，不靠代码跳转）

    @ViewBuilder private var menuLayer: some View {
        if menuOpen {
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.001)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { closeMenu() }
                RadioMenuPanel(onImport: { closeMenu(); showImport = true },
                               onSort: { closeMenu(); showSort = true },
                               onLink: { closeMenu() })
                    .padding(.top, 52)
                    .transition(.scale(scale: 0.85, anchor: .topTrailing).combined(with: .opacity))
            }
        }
    }

    private func closeMenu() {
        withAnimation(.easeOut(duration: 0.2)) { menuOpen = false }
    }

    // MARK: 空

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("还没有电台").font(.headline)
            Text("可以手动添加直播地址（m3u8 / mp3 / aac 等），批量粘贴，或添加 M3U 订阅链接，台名、台标和分组会一起读进来。")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button { showImport = true } label: {
                    Label("导入电台", systemImage: "square.and.arrow.down").fontWeight(.semibold)
                        .padding(.horizontal, 18).frame(minHeight: 44)
                        .background { Capsule().fill(RadioPalette.buttonGradient) }
                }
                NavigationLink(value: MusicRoute.radio(.subs)) {
                    Label("电台订阅", systemImage: "dot.radiowaves.up.forward").fontWeight(.semibold)
                        .padding(.horizontal, 18).frame(minHeight: 44)
                        .radioGlassCapsule(tint: RadioPalette.cardTint)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: 我的电台

    private var mineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            RadioSectionHeader(title: "我的电台", link: "整理 · \(radio.stations.count)", route: .organize, chevron: true)
            if wide { mineGrid } else { row(radio.stations, more: true) }
        }
    }

    /// 1.23.283 小块边长：按实测宽度让屏上约露 3.5 块（3 个间距 + 3.5 块），手机不写死
    private var rowSide: CGFloat {
        let w: CGFloat = width > 0 ? width : 360
        let gaps: CGFloat = RadioLayout.gap * 3
        let side: CGFloat = (w - gaps) / 3.5
        return min(max(side, 80), 140)
    }

    // MARK: 1.23.283 添加电台 + 收藏

    private var actionRow: some View {
        let h: CGFloat = RadioHomeMetrics.actionHeight
        return HStack(spacing: 12) {
            RadioAddCapsule(height: h) { showImport = true }
            RadioFavCircle(size: h)
        }
        .frame(maxWidth: 640, alignment: .leading)
    }

    private func row(_ list: [RadioStation], more: Bool) -> some View {
        let side: CGFloat = rowSide
        let pid: UUID? = playingId
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: RadioLayout.gap) {
                ForEach(list) { s in
                    RadioTile(station: s, side: side, playing: pid == s.id, onRename: { newName = s.name; renaming = s })
                }
                if more { RadioMoreTile(side: side) }
            }
        }
        .scrollClipDisabled()
    }

    private var mineGrid: some View {
        let layout: (Int, CGFloat) = RadioLayout.grid(width, regular: true)
        let pid: UUID? = playingId
        return LazyVGrid(columns: RadioLayout.columns(layout.0), alignment: .leading, spacing: 18) {
            ForEach(radio.stations) { s in
                RadioTile(station: s, side: layout.1, playing: pid == s.id, onRename: { newName = s.name; renaming = s })
            }
            RadioMoreTile(side: layout.1)
        }
    }
}

struct RadioSectionHeader: View {
    let title: String
    let link: String
    let route: RadioPage
    /// 1.23.283 链接后面加一个小 ›
    var chevron: Bool = false
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title2.weight(.heavy)).foregroundStyle(.white)
                .shadow(color: RadioPalette.inkShadow, radius: 6, y: 1)
            Spacer()
            NavigationLink(value: MusicRoute.radio(route)) {
                HStack(spacing: 4) {
                    Text(link)
                    if chevron {
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.78))
                .shadow(color: RadioPalette.inkShadow, radius: 4, y: 1)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// ⋯ 菜单面板
struct RadioMenuPanel: View {
    let onImport: () -> Void
    let onSort: () -> Void
    let onLink: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onImport) { RadioMenuRow(title: "导入电台", icon: "square.and.arrow.down") }
            Button(action: onSort) { RadioMenuRow(title: "排序", icon: "arrow.up.arrow.down") }
            NavigationLink(value: MusicRoute.radio(.subs)) { RadioMenuRow(title: "电台订阅", icon: "dot.radiowaves.up.forward") }
                .simultaneousGesture(TapGesture().onEnded { onLink() })
            Divider().overlay(Color.white.opacity(0.2)).padding(.horizontal, 16).padding(.vertical, 4)
            NavigationLink(value: MusicRoute.radio(.settings)) { RadioMenuRow(title: "设置", icon: "gearshape") }
                .simultaneousGesture(TapGesture().onEnded { onLink() })
        }
        .buttonStyle(.plain)
        .padding(.vertical, 8)
        .frame(width: 260)
        .radioGlass(28, tint: RadioPalette.night.opacity(0.45))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
    }
}

struct RadioMenuRow: View {
    let title: String
    let icon: String
    var body: some View {
        HStack {
            Text(title).font(.body)
            Spacer()
            Image(systemName: icon).font(.body.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// 1.23.278 首页背景：静态晨雾蓝湖（远山 + 薄雾，模糊烘在图里），顶部留白干净，下面沉到深海蓝；不动画
struct RadioHomeBackdrop: View {
    var body: some View {
        GeometryReader { g in
            let h: CGFloat = min(max(g.size.width * 2.17, 760), 1500)
            ZStack(alignment: .top) {
                RadioPalette.night
                VStack(spacing: 0) {
                    RadioFillImage(name: "RadioBgDusk")
                        .frame(height: min(h, g.size.height))
                    Spacer(minLength: 0)
                }
                LinearGradient(colors: [RadioPalette.night.opacity(0.18), Color.clear,
                                        RadioPalette.night.opacity(0.20), RadioPalette.night.opacity(0.70), RadioPalette.night],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - NOW PLAYING 大卡

struct RadioNowCard: View {
    let openPlayer: () -> Void
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var width: CGFloat = 0

    /// 正在放的台；没在放 = 首页电台 / 第一个
    private var station: RadioStation? {
        if let s = radio.station(for: player.current) { return s }
        if let h = radio.homeId, let s = radio.stations.first(where: { $0.id == h }) { return s }
        return radio.stations.first
    }

    private var live: Bool { radio.station(for: player.current) != nil }

    var body: some View {
        if let s = station {
            card(s)
        }
    }

    /// 1.23.283 大框压矮约 20%：玻璃泡 0.38 → 0.30 宽（上限 160 → 128）
    private var coverSide: CGFloat {
        let w: CGFloat = width > 0 ? width : 340
        return min(max(w * 0.30, 80), 128)
    }

    private func card(_ s: RadioStation) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Button(action: openPlayer) { RadioBubbleCover(station: s, size: coverSide) }
                .buttonStyle(.plain)
                .accessibilityLabel("打开播放器")
            info(s)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .radioGlass(30, tint: RadioPalette.cardTint)
        .background { RadioCardStack() }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
    }

    private func info(_ s: RadioStation) -> some View {
        let idx: Int = (radio.stations.firstIndex(where: { $0.id == s.id }) ?? 0) + 1
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("电台").font(.caption.weight(.bold))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background { Capsule().fill(RadioPalette.glacier.opacity(0.22)) }
                    .overlay { Capsule().stroke(Color.white.opacity(0.35), lineWidth: 0.6) }
                if live { RadioLivePill(small: true) }
                Spacer(minLength: 4)
                Text("\(idx) / \(radio.stations.count)").font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                    .shadow(color: RadioPalette.inkShadow, radius: 4, y: 1)
            }
            Button(action: openPlayer) {
                Text(s.name).font(.title3.weight(.bold)).foregroundStyle(.white)
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .shadow(color: RadioPalette.inkShadow, radius: 5, y: 1)
            }
            .buttonStyle(.plain)
            RadioLevel(color: RadioPalette.glacier.opacity(0.85), on: live && player.playing, bars: 5, height: 6)
            Text(subtitle(s)).font(.subheadline).foregroundStyle(.white.opacity(0.88)).lineLimit(1)
                .shadow(color: RadioPalette.inkShadow, radius: 4, y: 1)
            controls(s)
        }
        .foregroundStyle(.white)
    }

    private func subtitle(_ s: RadioStation) -> String {
        let fmt: String = RadioStore.formatLabel(s)
        guard let g = s.group, !g.isEmpty else { return fmt }
        return fmt + " · " + g
    }

    private func controls(_ s: RadioStation) -> some View {
        HStack(spacing: 4) {
            iconButton("backward.fill", label: "上一台") { RadioToast.shared.showIf(RadioPlay.step(-1, from: s)) }
            playButton(s)
            iconButton("forward.fill", label: "下一台") { RadioToast.shared.showIf(RadioPlay.step(1, from: s)) }
        }
        .padding(.top, 0)
    }

    private func playButton(_ s: RadioStation) -> some View {
        let on: Bool = live && player.playing
        let busy: Bool = live && player.loading
        return Button {
            if live { player.toggle() } else { RadioToast.shared.showIf(RadioPlay.play(s)) }
        } label: {
            ZStack {
                if busy {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: on ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .offset(x: on ? 0 : 2)
                }
            }
            .shadow(color: RadioPalette.inkShadow, radius: 3, y: 1)
            .frame(width: 48, height: 48)
            .radioBubbleButton(48)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "暂停" : "播放")
    }

    private func iconButton(_ icon: String, label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .shadow(color: RadioPalette.inkShadow, radius: 3, y: 1)
                .frame(width: 38, height: 38)
                .radioBubbleButton(38)
                .frame(width: 42, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct RadioLivePill: View {
    var small = false
    var body: some View {
        // 1.23.279 固定一行（窄卡里不再折成「LIV / E」）：小红胶囊 + 白点
        HStack(spacing: small ? 4 : 7) {
            Circle().fill(Color.white.opacity(0.9)).frame(width: small ? 5 : 7, height: small ? 5 : 7)
            Text("LIVE")
                .font(small ? .caption2.weight(.heavy) : .subheadline.weight(.heavy))
                .kerning(small ? 0.6 : 1)
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, small ? 8 : 14)
        .padding(.vertical, small ? 3 : 6)
        .background(Color(red: 0.93, green: 0.20, blue: 0.24), in: Capsule())
        .fixedSize()
        .layoutPriority(2)
    }
}

/// 1.23.278 大卡后面叠着的两层玻璃薄片（多层磨砂的层次感，轻玻璃，不做实时模糊；只露出大卡下沿的两条边）
struct RadioCardStack: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            plate(inset: 22, alpha: 0.06).offset(y: 16)
            plate(inset: 11, alpha: 0.09).offset(y: 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .mask { below }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func plate(inset: CGFloat, alpha: Double) -> some View {
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: 30, style: .continuous)
        return shape
            .fill(Color(red: 0.82, green: 0.84, blue: 1.0).opacity(alpha))
            .overlay { shape.stroke(RadioPalette.rim, lineWidth: 0.7) }
            .frame(height: 70)
            .padding(.horizontal, inset)
    }

    /// 只留大卡下沿往下的一条
    private var below: some View {
        GeometryReader { g in
            Rectangle()
                .frame(width: g.size.width + 40, height: 34)
                .offset(x: -20, y: g.size.height - 2)
        }
    }
}

// MARK: - 1.23.283 添加电台胶囊 + 收藏玻璃爱心圆（同高，静态）

enum RadioHomeMetrics {
    /// 「＋ 添加电台」胶囊和右边爱心圆的高度
    static let actionHeight: CGFloat = 50
}

/// 「＋ 添加电台」玻璃胶囊：点了打开导入电台页
struct RadioAddCapsule: View {
    let height: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            label
        }
        .buttonStyle(.plain)
        .accessibilityLabel("添加电台")
    }

    private var label: some View {
        let shape: Capsule = Capsule()
        return HStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .semibold))
            Text("添加电台")
                .font(.system(size: 17, weight: .semibold))
        }
        .foregroundStyle(Color.white)
        .shadow(color: RadioPalette.inkShadow, radius: 4, y: 1)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .radioGlassCapsule(tint: RadioPalette.iceTint)
        .contentShape(shape)
    }
}

/// 收藏：独立玻璃水泡圆（heart.fill），点了进「我的收藏」页
struct RadioFavCircle: View {
    let size: CGFloat

    var body: some View {
        NavigationLink(value: MusicRoute.radio(.favorites)) {
            icon
        }
        .buttonStyle(.plain)
        .accessibilityLabel("我的收藏")
    }

    private var icon: some View {
        let glyph: CGFloat = size * 0.40
        return Image(systemName: "heart.fill")
            .font(.system(size: glyph, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.92))
            .shadow(color: RadioPalette.inkShadow, radius: 3, y: 1)
            .frame(width: size, height: size)
            .radioBubbleButton(size)
            .contentShape(Circle())
    }
}
