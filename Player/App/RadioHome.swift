import SwiftUI

// MARK: - 电台通道首页（音乐页顶部「电台」那一页）
// 1.23.393 照定版图：暖棕琥珀背景分早 / 中 / 晚（RadioDaypart）、问候语、正在播放大卡
// （方封面 / 台名 / 直播中 LIVE / 大圆播放键 / FM 刻度盘 / 收藏·上一台·下一台·分享·音量）、
// 分类胶囊筛「热门电台」、热门电台一行两个宽卡（图上 LIVE + 播放圆、台名、FM·分类、标签胶囊）、
// 右上「查看全部」进全部电台页（主页「整理」取消）；下面添加电台胶囊 + 爱心收藏圆。
// 功能不变：⋯ 菜单（导入 / 排序 / 订阅 / 设置）1.23.408 移到导航栏右上（原右上设置齿轮取消，只电台主页），
// 长按菜单、重命名；顶部通道胶囊 / 底部标签栏不动。

struct MusicRadioSection: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var width: CGFloat = 0
    @ObservedObject private var presence = MusicPresence.shared   // 1.23.408 ⋯ 按钮在导航栏右上，开关走这里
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
        VStack(alignment: .leading, spacing: 10) {   // 1.23.521 电台首页收一屏
            header   // 460 全 UI 收一档（393 屏宽基准）
            if radio.stations.isEmpty {
                emptyState
            } else {
                RadioNowCard(openPlayer: { showPlayer = true })
                    .frame(maxWidth: 640, alignment: .leading)
                categoryRow
                hotSection
                actionRow
            }
        }
        .padding(.bottom, 20)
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
        .onAppear { RadioListenClock.shared.start(); radio.fetchMissingLogos() }   // 1.23.395 进电台页后台补台标
        .onDisappear { presence.radioMenuOpen = false }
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

    // MARK: 顶部问候语（⋯ 在导航栏右上）

    private var greeting: String {
        let h: Int = Calendar.current.component(.hour, from: Date())
        if h < 5 { return "夜深了" }
        if h < 11 { return "早上好" }
        if h < 14 { return "中午好" }
        if h < 18 { return "下午好" }
        return "晚上好"
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(greeting)
                    .font(.system(size: 21, weight: .heavy))
                    .foregroundStyle(RadioVintage.cream)
                    .shadow(color: Color.black.opacity(0.35), radius: 6, y: 1)
                Text("正在收听好声音 · 为你精选 · 实时广播")
                    .font(.system(size: 12))
                    .foregroundStyle(RadioVintage.cream.opacity(0.72))
            }
            Spacer()   // 1.23.408 ⋯ 移到导航栏右上，问候语旁不再放
        }
    }

    // MARK: ⋯ 菜单（自己画的玻璃菜单；推页的两项是 NavigationLink，不靠代码跳转）

    @ViewBuilder private var menuLayer: some View {
        if presence.radioMenuOpen {
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.001)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { closeMenu() }
                RadioMenuPanel(onImport: { closeMenu(); showImport = true },
                               onSort: { closeMenu(); showSort = true },
                               onLink: { closeMenu() })
                    .padding(.top, 4)   // 1.23.408 按钮上移导航栏，面板贴主页顶部右下展开
                    .transition(.scale(scale: 0.85, anchor: .topTrailing).combined(with: .opacity))
            }
        }
    }

    private func closeMenu() {
        withAnimation(.easeOut(duration: 0.2)) { presence.radioMenuOpen = false }
    }

    // MARK: 空

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 34))
                .foregroundStyle(RadioVintage.amberLight)
            Text("还没有电台").font(.system(size: 15, weight: .semibold)).foregroundStyle(RadioVintage.cream)
            Text("可以手动添加直播地址（m3u8 / mp3 / aac 等），批量粘贴，或添加 M3U 订阅链接，台名、台标和分组会一起读进来。")
                .font(.footnote).foregroundStyle(RadioVintage.cream.opacity(0.72)).multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button { showImport = true } label: {
                    Label("导入电台", systemImage: "square.and.arrow.down").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(RadioVintage.ink)
                        .padding(.horizontal, 16).frame(minHeight: 40)
                        .background { Capsule().fill(RadioVintage.amberGradient) }
                }
                .hit44(2)
                NavigationLink(value: MusicRoute.radio(.subs)) {
                    Label("电台订阅", systemImage: "dot.radiowaves.up.forward").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(RadioVintage.cream)
                        .padding(.horizontal, 16).frame(minHeight: 40)
                        .radioGlassCapsule(tint: RadioVintage.glassTint)
                }
                .hit44(2)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    // MARK: 分类胶囊

    @ViewBuilder private var categoryRow: some View {
        let cats: [String] = RadioCategory.ordered(radio.stations)
        if !cats.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    RadioChip(title: "全部", on: cat == "全部", compact: true) { cat = "全部" }
                    ForEach(cats, id: \.self) { c in
                        RadioChip(title: c, on: cat == c, compact: true) { cat = c }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: 热门电台（一行两个宽卡，照定版图；宽屏一行三个）

    private var hotSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            RadioSectionHeader(title: "热门电台", link: "查看全部", route: .more, chevron: true)
            hotGrid
        }
    }

    private var hotGrid: some View {
        // 1.23.442 iPad 横屏热门卡不再三列巨卡：按实测宽多列（卡宽约 250），手机两列 / 竖屏三列原样
        let cols: Int = wide ? max(3, Int((width + 12) / 222)) : 3   // 1.23.451 热门卡缩小统一：手机三列
        let items: [RadioStation] = Array(filtered.prefix(cols))   // 1.23.521 热门只一行，余下查看全部
        let pid: UUID? = playingId
        let gap: CGFloat = 10
        let cardW: CGFloat = width > 0 ? (width - gap * CGFloat(cols - 1)) / CGFloat(cols) : 170
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap, alignment: .top), count: cols),
                         alignment: .leading, spacing: gap) {
            ForEach(items) { s in
                RadioHotCard(station: s, width: cardW, playing: pid == s.id,
                             onRename: { newName = s.name; renaming = s })
            }
        }
    }

    // MARK: 添加电台 + 收藏

    private var actionRow: some View {
        let h: CGFloat = RadioHomeMetrics.actionHeight
        return HStack(spacing: 10) {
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
            Text(title).font(.system(size: 15.5, weight: .bold)).foregroundStyle(RadioVintage.cream)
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
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hit44(6)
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
        .padding(.vertical, 6)
        .frame(width: 236)
        .radioGlass(24, tint: RadioVintage.brown.opacity(0.55))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
    }
}

struct RadioMenuRow: View {
    let title: String
    let icon: String
    var body: some View {
        HStack {
            Text(title).font(.system(size: 15))
            Spacer()
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
        }
        .foregroundStyle(RadioVintage.cream)
        .padding(.horizontal, 18)
        .frame(minHeight: 46)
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
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 12) {
                Button(action: openPlayer) { RadioLogo(station: s, size: 78) }   // 1.23.521 logo 加大 66→78
                    .buttonStyle(.plain)
                    .accessibilityLabel("打开播放器")
                info(s)
                Spacer(minLength: 4)
                playButton(s)
            }
            RadioDialScale(freq: RadioFreq.value(s.name), scale: 0.82)   // 1.23.521 刻度收紧 38→31
            controls(s)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .radioGlass(24, tint: RadioVintage.glassTint)
        .shadow(color: Color.black.opacity(0.30), radius: 20, y: 8)
    }

    private func info(_ s: RadioStation) -> some View {
        VStack(alignment: .leading, spacing: 3) {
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
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(RadioVintage.cream)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .minimumScaleFactor(0.8)
            }
            .buttonStyle(.plain)
            Text(subtitle(s))
                .font(.system(size: 13))
                .foregroundStyle(RadioVintage.cream.opacity(0.78))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            RadioLevel(color: RadioVintage.amberLight, on: live && player.playing, bars: 5, height: 6)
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
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(RadioVintage.ink)
                        .offset(x: on ? 0 : 2)
                }
            }
            .frame(width: 48, height: 48)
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
                .frame(width: 72, height: 26)
        }
    }

    private func favButton(_ s: RadioStation) -> some View {
        let fav: Bool = radio.isFav(s.id)
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { radio.toggleFav(s.id) }
            RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(s.name)")
        } label: {
            Image(systemName: fav ? "heart.fill" : "heart")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(fav ? RadioVintage.amberLight : RadioVintage.cream)
                .symbolEffect(.bounce, value: fav)
                .frame(width: 34, height: 34)
                .radioGlassCircle(tint: RadioVintage.glassTint)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hit44(3)
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
    }

    @ViewBuilder private func shareButton(_ s: RadioStation) -> some View {
        if let u = URL(string: s.url) {
            ShareLink(item: u, subject: Text(s.name), message: Text(s.name)) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(RadioVintage.cream)
                    .frame(width: 34, height: 34)
                    .radioGlassCircle(tint: RadioVintage.glassTint)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .hit44(3)
            .accessibilityLabel("分享")
        }
    }

    private func iconButton(_ icon: String, label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(RadioVintage.cream)
                .frame(width: 34, height: 34)
                .radioGlassCircle(tint: RadioVintage.glassTint)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hit44(3)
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
        .padding(.horizontal, small ? 7 : 12)
        .padding(.vertical, small ? 3 : 5)
        .background(Color(red: 0.93, green: 0.20, blue: 0.24), in: Capsule())
        .fixedSize()
        .layoutPriority(2)
    }
}

// MARK: - 热门电台宽卡（照定版图：上图 LIVE + 播放圆，下台名 / FM·分类 / 标签胶囊）

struct RadioHotCard: View {
    let station: RadioStation
    let width: CGFloat
    let playing: Bool
    var onRename: (() -> Void)? = nil
    @ObservedObject private var player = MusicPlayer.shared

    private var imgH: CGFloat { width * 0.55 }   // 1.23.521 logo 图区加大（440 屏卡宽129：52→71）

    var body: some View {
        Button {
            RadioToast.shared.showIf(RadioPlay.tap(station))
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    RadioSceneFill(name: station.name, width: width, height: imgH)
                    liveBadge.padding(8)
                    playBadge
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(8)
                }
                .frame(width: width, height: imgH)
                .clipped()
                VStack(alignment: .leading, spacing: 3) {
                    Text(station.name)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(RadioVintage.cream)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(RadioVintage.cream.opacity(0.72))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(tag)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(RadioVintage.cream.opacity(0.85))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .radioGlassCapsule(tint: RadioVintage.glassTint)
                        .padding(.top, 2)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: width, alignment: .leading)
            .radioGlassLite(18, tint: RadioVintage.glassTint)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                if playing {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(RadioVintage.amberLight, lineWidth: 2)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .lockedContextMenu { RadioStationMenu(station: station, onRename: onRename) }
    }

    private var subtitle: String {
        let head: String = RadioFreq.label(station) ?? RadioStore.formatLabel(station)
        return head + " · " + RadioCategory.of(station)
    }

    private var tag: String {
        if playing { return "正在播放" }
        if let g = station.group?.trimmingCharacters(in: .whitespaces), !g.isEmpty { return g }
        return RadioCategory.of(station) + " · 直播"
    }

    private var liveBadge: some View {
        HStack(spacing: 5) {
            Circle().fill(Color(red: 0.93, green: 0.20, blue: 0.24)).frame(width: 7, height: 7)
            Text("LIVE").font(.system(size: 11, weight: .heavy)).kerning(0.6)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Color.black.opacity(0.42), in: Capsule())
    }

    private var playBadge: some View {
        let on: Bool = playing && player.playing
        return ZStack {
            if playing && player.loading {
                ProgressView().tint(.white)
            } else {
                Image(systemName: on ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: on ? 0 : 1.5)
            }
        }
        .frame(width: 34, height: 34)
        .radioGlassCircle(tint: RadioVintage.glassTint)
    }
}

// MARK: - 添加电台胶囊 + 收藏圆（暖棕玻璃）

enum RadioHomeMetrics {
    static let actionHeight: CGFloat = 36   // 460 视觉 44→40，hit44 补触控
}

struct RadioAddCapsule: View {
    let height: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 14, weight: .semibold))
                Text("添加电台").font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(RadioVintage.cream)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .radioGlassCapsule(tint: RadioVintage.glassTint)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hit44(2)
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
        .hit44(2)
        .accessibilityLabel("我的收藏")
    }
}
