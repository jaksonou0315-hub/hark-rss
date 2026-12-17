import SwiftUI

// MARK: - 电台通道首页（音乐页顶部「电台」那一页）
// 1.23.374 恢复 372 收音机设计：暖棕琥珀背景（RadioChannelBackdrop 整屏铺）、问候语、正在播放大卡
// （方封面 / 台名 / 直播中 LIVE / 大圆播放键 / FM 刻度盘 / 收藏·上一台·下一台·分享·音量）、
// 分类胶囊筛「我的电台」、只显示一排（手机 3 台 + 更多格，宽屏 5 台 + 更多格）、
// 下面添加电台胶囊 + 爱心收藏圆（照用户图底部一排）。
// 功能不变：⋯ 菜单（导入 / 排序 / 订阅 / 设置）、长按菜单、重命名；顶部通道胶囊 / 底部标签栏不动。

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
    @State private var cat = "全部"

    private var wide: Bool { hSize == .regular && width >= 600 }

    /// 分类胶囊筛过的台（全部 = 全部）
    private var filtered: [RadioStation] {
        cat == "全部" ? radio.stations : radio.stations.filter { RadioCategory.of($0) == cat }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if radio.stations.isEmpty {
                emptyState
            } else {
                RadioNowCard(openPlayer: { showPlayer = true })
                    .frame(maxWidth: 640, alignment: .leading)
                categoryRow
                mineSection
                actionRow
            }
        }
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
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
        .onChange(of: radio.stations.count) { _, _ in
            if cat != "全部" && !RadioCategory.ordered(radio.stations).contains(cat) { cat = "全部" }
        }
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

    // MARK: 顶部问候语 + ⋯

    private var greeting: String {
        let h: Int = Calendar.current.component(.hour, from: Date())
        if h < 6 { return "夜深了" }
        if h < 12 { return "早上好" }
        if h < 18 { return "下午好" }
        return "晚上好"
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(greeting)
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(RadioVintage.cream)
                    .shadow(color: Color.black.opacity(0.35), radius: 6, y: 1)
                Text("正在收听好声音")
                    .font(.subheadline)
                    .foregroundStyle(RadioVintage.cream.opacity(0.72))
            }
            Spacer()
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { menuOpen.toggle() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(RadioVintage.cream)
                    .frame(width: 44, height: 44)
                    .radioGlassCircle(tint: RadioVintage.glassTint)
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
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 40))
                .foregroundStyle(RadioVintage.amberLight)
            Text("还没有电台").font(.headline).foregroundStyle(RadioVintage.cream)
            Text("可以手动添加直播地址（m3u8 / mp3 / aac 等），批量粘贴，或添加 M3U 订阅链接，台名、台标和分组会一起读进来。")
                .font(.footnote).foregroundStyle(RadioVintage.cream.opacity(0.72)).multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button { showImport = true } label: {
                    Label("导入电台", systemImage: "square.and.arrow.down").fontWeight(.semibold)
                        .foregroundStyle(RadioVintage.ink)
                        .padding(.horizontal, 18).frame(minHeight: 44)
                        .background { Capsule().fill(RadioVintage.amberGradient) }
                }
                NavigationLink(value: MusicRoute.radio(.subs)) {
                    Label("电台订阅", systemImage: "dot.radiowaves.up.forward").fontWeight(.semibold)
                        .foregroundStyle(RadioVintage.cream)
                        .padding(.horizontal, 18).frame(minHeight: 44)
                        .radioGlassCapsule(tint: RadioVintage.glassTint)
                }
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: 分类胶囊

    @ViewBuilder private var categoryRow: some View {
        let cats: [String] = RadioCategory.ordered(radio.stations)
        if !cats.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    RadioChip(title: "全部", on: cat == "全部") { cat = "全部" }
                    ForEach(cats, id: \.self) { c in
                        RadioChip(title: c, on: cat == c) { cat = c }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: 我的电台（只显示一排：手机 3 台 + 更多格，宽屏 5 台 + 更多格）

    private var mineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            RadioSectionHeader(title: "我的电台", link: "整理 · \(radio.stations.count)", route: .organize, chevron: true)
            mineRow
        }
    }

    private var mineRow: some View {
        let cols: Int = wide ? 6 : 4
        let items: [RadioStation] = Array(filtered.prefix(cols - 1))
        let pid: UUID? = playingId
        let gap: CGFloat = 10
        let side: CGFloat = width > 0 ? (width - gap * CGFloat(cols - 1)) / CGFloat(cols) : 80
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap, alignment: .top), count: cols),
                         alignment: .leading, spacing: gap) {
            ForEach(items) { s in
                RadioHomeTile(station: s, side: side, playing: pid == s.id,
                              onRename: { newName = s.name; renaming = s })
            }
            RadioHomeMoreTile(side: side)
        }
    }

    // MARK: 添加电台 + 收藏

    private var actionRow: some View {
        let h: CGFloat = RadioHomeMetrics.actionHeight
        return HStack(spacing: 12) {
            RadioAddCapsule(height: h) { showImport = true }
            RadioFavCircle(size: h)
        }
        .frame(maxWidth: 640, alignment: .leading)
    }
}

struct RadioSectionHeader: View {
    let title: String
    let link: String
    let route: RadioPage
    var chevron: Bool = false
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 18.5, weight: .bold)).foregroundStyle(RadioVintage.cream)
                .shadow(color: Color.black.opacity(0.35), radius: 6, y: 1)
            Spacer()
            NavigationLink(value: MusicRoute.radio(route)) {
                HStack(spacing: 4) {
                    Text(link)
                    if chevron {
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(RadioVintage.cream.opacity(0.78))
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
        .radioGlass(28, tint: RadioVintage.brown.opacity(0.55))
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
        .foregroundStyle(RadioVintage.cream)
        .padding(.horizontal, 22)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

// MARK: - 正在播放大卡（收音机）

struct RadioNowCard: View {
    let openPlayer: () -> Void
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared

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

    private func card(_ s: RadioStation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                Button(action: openPlayer) { RadioLogo(station: s, size: 92) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("打开播放器")
                info(s)
                Spacer(minLength: 4)
                playButton(s)
            }
            RadioDialScale(freq: RadioFreq.value(s.name))
            controls(s)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .radioGlass(28, tint: RadioVintage.glassTint)
        .shadow(color: Color.black.opacity(0.30), radius: 20, y: 8)
    }

    private func info(_ s: RadioStation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if live {
                    Text("直播中")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(RadioVintage.amberLight)
                    RadioLivePill(small: true)
                } else {
                    Text("待播放")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(RadioVintage.cream.opacity(0.7))
                }
            }
            Button(action: openPlayer) {
                Text(s.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(RadioVintage.cream)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .minimumScaleFactor(0.8)
            }
            .buttonStyle(.plain)
            Text(subtitle(s))
                .font(.subheadline)
                .foregroundStyle(RadioVintage.cream.opacity(0.78))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            RadioLevel(color: RadioVintage.amberLight, on: live && player.playing, bars: 5, height: 8)
        }
    }

    private func subtitle(_ s: RadioStation) -> String {
        let head: String = RadioFreq.label(s) ?? RadioStore.formatLabel(s)
        return head + " · " + RadioCategory.of(s)
    }

    /// 大圆播放键（琥珀渐变）
    private func playButton(_ s: RadioStation) -> some View {
        let on: Bool = live && player.playing
        let busy: Bool = live && player.loading
        return Button {
            if live { player.toggle() } else { RadioToast.shared.showIf(RadioPlay.play(s)) }
        } label: {
            ZStack {
                Circle().fill(RadioVintage.amberGradient)
                Circle().stroke(Color.white.opacity(0.5), lineWidth: 1)
                if busy {
                    ProgressView().tint(RadioVintage.ink)
                } else {
                    Image(systemName: on ? "pause.fill" : "play.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(RadioVintage.ink)
                        .offset(x: on ? 0 : 2)
                }
            }
            .frame(width: 62, height: 62)
            .shadow(color: RadioVintage.amber.opacity(0.55), radius: 14, y: 4)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "暂停" : "播放")
    }

    /// 收藏 · 上一台 · 下一台 · 分享 · 音量
    private func controls(_ s: RadioStation) -> some View {
        HStack(spacing: 6) {
            favButton(s)
            iconButton("backward.fill", label: "上一台") { RadioToast.shared.showIf(RadioPlay.step(-1, from: s)) }
            iconButton("forward.fill", label: "下一台") { RadioToast.shared.showIf(RadioPlay.step(1, from: s)) }
            shareButton(s)
            Spacer(minLength: 8)
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(RadioVintage.cream.opacity(0.8))
            SystemVolumeSlider(tint: UIColor(RadioVintage.amberLight))
                .frame(width: 84, height: 30)
        }
    }

    private func favButton(_ s: RadioStation) -> some View {
        let fav: Bool = radio.isFav(s.id)
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { radio.toggleFav(s.id) }
            RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(s.name)")
        } label: {
            Image(systemName: fav ? "heart.fill" : "heart")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(fav ? RadioVintage.amberLight : RadioVintage.cream)
                .symbolEffect(.bounce, value: fav)
                .frame(width: 42, height: 42)
                .radioGlassCircle(tint: RadioVintage.glassTint)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
    }

    @ViewBuilder private func shareButton(_ s: RadioStation) -> some View {
        if let u = URL(string: s.url) {
            ShareLink(item: u, subject: Text(s.name), message: Text(s.name)) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(RadioVintage.cream)
                    .frame(width: 42, height: 42)
                    .radioGlassCircle(tint: RadioVintage.glassTint)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("分享")
        }
    }

    private func iconButton(_ icon: String, label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(RadioVintage.cream)
                .frame(width: 42, height: 42)
                .radioGlassCircle(tint: RadioVintage.glassTint)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct RadioLivePill: View {
    var small = false
    var body: some View {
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

// MARK: - 我的电台一排格 / 更多格

/// 一排小格：台标 + 台名两行 + 格式，暖棕玻璃。点 = 播放 / 暂停，长按菜单
struct RadioHomeTile: View {
    let station: RadioStation
    let side: CGFloat
    let playing: Bool
    var onRename: (() -> Void)? = nil
    @ObservedObject private var player = MusicPlayer.shared

    private var inner: CGFloat { max(side - 16, 40) }

    var body: some View {
        Button {
            RadioToast.shared.showIf(RadioPlay.tap(station))
        } label: {
            VStack(alignment: .center, spacing: 3) {
                RadioLogo(station: station, size: inner)
                    .overlay { ring }
                    .overlay(alignment: .bottomTrailing) { level }
                    .padding(.bottom, 5)
                Text(station.name)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(RadioVintage.cream)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
                    .frame(height: 30, alignment: .top)
                Text(RadioStore.formatLabel(station))
                    .font(.system(size: 10.5))
                    .foregroundStyle(RadioVintage.cream.opacity(0.72))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .center)
            .radioGlassLite(side * 0.16, tint: RadioVintage.glassTint)
            .contentShape(RoundedRectangle(cornerRadius: side * 0.16, style: .continuous))
        }
        .buttonStyle(.plain)
        .lockedContextMenu { RadioStationMenu(station: station, onRename: onRename) }
    }

    @ViewBuilder private var ring: some View {
        if playing {
            RoundedRectangle(cornerRadius: inner * 0.2, style: .continuous)
                .stroke(RadioVintage.amberLight, lineWidth: 2.5)
        }
    }

    @ViewBuilder private var level: some View {
        if playing {
            RadioLevel(color: RadioVintage.amberLight, on: player.playing, bars: 4, height: 12)
                .padding(7)
                .background(Color.black.opacity(0.45), in: Capsule())
                .padding(inner * 0.07)
        }
    }
}

/// 「更多电台」格（进更多电台页），与一排格同高
struct RadioHomeMoreTile: View {
    let side: CGFloat

    var body: some View {
        NavigationLink(value: MusicRoute.radio(.more)) {
            VStack(alignment: .center, spacing: 8) {
                ZStack {
                    Circle().fill(RadioVintage.amberGradient)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(RadioVintage.ink)
                }
                .frame(width: 40, height: 40)
                Text("更多电台")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(RadioVintage.cream)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: side + 54, alignment: .center)
            .radioGlassLite(side * 0.16, tint: RadioVintage.glassTint)
            .contentShape(RoundedRectangle(cornerRadius: side * 0.16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("更多电台")
    }
}

// MARK: - 添加电台胶囊 + 收藏圆（暖棕玻璃）

enum RadioHomeMetrics {
    static let actionHeight: CGFloat = 48
}

struct RadioAddCapsule: View {
    let height: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 15, weight: .semibold))
                Text("添加电台").font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(RadioVintage.cream)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .radioGlassCapsule(tint: RadioVintage.glassTint)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("添加电台")
    }
}

struct RadioFavCircle: View {
    let size: CGFloat

    var body: some View {
        NavigationLink(value: MusicRoute.radio(.favorites)) {
            Image(systemName: "heart.fill")
                .font(.system(size: size * 0.40, weight: .semibold))
                .foregroundStyle(RadioVintage.cream)
                .frame(width: size, height: size)
                .radioGlassCircle(tint: RadioVintage.glassTint)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("我的收藏")
    }
}
