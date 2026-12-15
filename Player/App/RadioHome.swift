import SwiftUI

// MARK: - 1.23.276 电台通道首页（音乐页顶部「电台」那一页）
// NOW PLAYING 大卡 + 我的收藏 + 我的电台；右上 ⋯ 菜单（导入电台 / 排序 / 电台订阅 / 设置）。
// 手机：我的电台横向滑动；iPad 宽屏（regular 且实测宽 ≥ 600）：自适应多列格子，大卡限宽。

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
        VStack(alignment: .leading, spacing: 22) {
            header
            if radio.stations.isEmpty {
                emptyState
            } else {
                RadioNowCard(openPlayer: { showPlayer = true })
                    .frame(maxWidth: 640, alignment: .leading)
                favSection
                mineSection
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
        .background(alignment: .top) { RadioHomeGlow(color: RadioAccent.color) }
        .overlay(alignment: .topTrailing) { menuLayer }
        .radioToastHost()
        .sheet(isPresented: $showImport) { RadioImportSheet() }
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

    private var renameBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var playingId: UUID? { radio.station(for: player.current)?.id }

    // MARK: 顶部

    private var header: some View {
        HStack(alignment: .center) {
            Text("NOW PLAYING")
                .font(.system(size: 22, weight: .heavy))
                .foregroundStyle(.white)
            Spacer()
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { menuOpen.toggle() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .musicGlassCircle()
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
                        .musicGlassCapsule(true)
                }
                NavigationLink(value: MusicRoute.radio(.subs)) {
                    Label("电台订阅", systemImage: "dot.radiowaves.up.forward").fontWeight(.semibold)
                        .padding(.horizontal, 18).frame(minHeight: 44)
                        .musicGlassCapsule()
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: 我的收藏

    private var favSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            RadioSectionHeader(title: "我的收藏", link: "更多 ›", route: .favorites)
            favContent
        }
    }

    @ViewBuilder private var favContent: some View {
        let favs: [RadioStation] = radio.favStations
        if favs.isEmpty {
            Text("在播放页点 ♡ 收藏电台，它会出现在这里。")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.5))
                .padding(.vertical, 12)
        } else {
            row(favs, more: false)
        }
    }

    // MARK: 我的电台

    private var mineSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            RadioSectionHeader(title: "我的电台", link: "整理 · \(radio.stations.count)", route: .organize)
            if wide { mineGrid } else { row(radio.stations, more: true) }
        }
    }

    private var rowSide: CGFloat {
        let w: CGFloat = width > 0 ? width : 360
        return min(max((w - RadioLayout.gap * 2) / 2.75, 100), 150)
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
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title2.weight(.heavy)).foregroundStyle(.white)
            Spacer()
            NavigationLink(value: MusicRoute.radio(route)) {
                Text(link)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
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
        .musicGlass(28)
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

/// 首页背后的柔光（台的颜色，跟着内容滚）
struct RadioHomeGlow: View {
    var color: Color
    var body: some View {
        ZStack(alignment: .topLeading) {
            Circle()
                .fill(RadialGradient(colors: [color.opacity(0.38), .clear], center: .center, startRadius: 0, endRadius: 260))
                .frame(width: 520, height: 520)
                .offset(x: -200, y: -220)
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.32, green: 0.45, blue: 0.26).opacity(0.25), .clear], center: .center, startRadius: 0, endRadius: 240))
                .frame(width: 480, height: 480)
                .offset(x: 180, y: 260)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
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

    private var coverSide: CGFloat {
        let w: CGFloat = width > 0 ? width : 340
        return min(max(w * 0.36, 96), 156)
    }

    private func card(_ s: RadioStation) -> some View {
        HStack(alignment: .center, spacing: 16) {
            Button(action: openPlayer) { RadioLogo(station: s, size: coverSide) }
                .buttonStyle(.plain)
                .accessibilityLabel("打开播放器")
            info(s)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .musicGlass(30)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
    }

    private func info(_ s: RadioStation) -> some View {
        let idx: Int = (radio.stations.firstIndex(where: { $0.id == s.id }) ?? 0) + 1
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("电台").font(.caption.weight(.bold))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Color.black.opacity(0.45), in: Capsule())
                if live { RadioLivePill(small: true) }
                Spacer(minLength: 4)
                Text("\(idx) / \(radio.stations.count)").font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.55))
            }
            Button(action: openPlayer) {
                Text(s.name).font(.title2.weight(.bold)).foregroundStyle(.white)
                    .lineLimit(2).multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            RadioLevel(color: RadioArt.color(s), on: live && player.playing, bars: 5, height: 6)
            Text(subtitle(s)).font(.subheadline).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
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
        HStack(spacing: 6) {
            iconButton("chevron.left", label: "上一台") { RadioToast.shared.showIf(RadioPlay.step(-1, from: s)) }
            playButton(s)
            iconButton("chevron.right", label: "下一台") { RadioToast.shared.showIf(RadioPlay.step(1, from: s)) }
        }
        .padding(.top, 2)
    }

    private func playButton(_ s: RadioStation) -> some View {
        let on: Bool = live && player.playing
        let busy: Bool = live && player.loading
        return Button {
            if live { player.toggle() } else { RadioToast.shared.showIf(RadioPlay.play(s)) }
        } label: {
            ZStack {
                Circle().fill(Color(red: 0.95, green: 0.33, blue: 0.36))
                if busy {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: on ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .offset(x: on ? 0 : 2)
                }
            }
            .frame(width: 58, height: 58)
            .shadow(color: Color(red: 0.95, green: 0.33, blue: 0.36).opacity(0.45), radius: 12)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "暂停" : "播放")
    }

    private func iconButton(_ icon: String, label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.title2.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct RadioLivePill: View {
    var small = false
    var body: some View {
        HStack(spacing: small ? 4 : 7) {
            Circle().fill(Color.white.opacity(0.85)).frame(width: small ? 5 : 7, height: small ? 5 : 7)
            Text("LIVE").font(small ? .caption2.weight(.heavy) : .subheadline.weight(.heavy)).kerning(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, small ? 8 : 14)
        .padding(.vertical, small ? 3 : 6)
        .background(Color(red: 0.86, green: 0.05, blue: 0.12), in: Capsule())
    }
}
