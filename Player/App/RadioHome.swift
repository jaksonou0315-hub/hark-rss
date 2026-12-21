import SwiftUI

// MARK: - 电台通道首页（音乐页顶部「电台」那一页）
// 1.23.393 照定版图：暖棕琥珀背景分早 / 中 / 晚（RadioDaypart）、问候语、正在播放大卡
// （方封面 / 台名 / 直播中 LIVE / 大圆播放键 / FM 刻度盘 / 收藏·上一台·下一台·分享·音量）、
// 分类胶囊筛「热门电台」、热门电台一行两个宽卡（图上 LIVE + 播放圆、台名、FM·分类、标签胶囊）、
// 右上「查看全部」进全部电台页（主页「整理」取消）；下面添加电台胶囊 + 爱心收藏圆。
// 功能不变：⋯ 菜单（导入 / 排序 / 订阅 / 设置）1.23.408 移到导航栏右上，1.23.556 改底部弹窗（RadioSheet556，挂 MusicView 全屏层），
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
                recentSection671
                actionRow
            }
        }
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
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
                Text(greeting)   // 671 问候按时段 24 heavy
                    .font(.system(size: 24, weight: .heavy))
                    .foregroundStyle(RadioVintage.cream)
                    .shadow(color: Color.black.opacity(0.35), radius: 6, y: 1)
                Text("实时广播 · 为你精选")
                    .font(.system(size: 13))
                    .foregroundStyle(RadioVintage.cream.opacity(0.72))
            }
            Spacer()   // 1.23.408 ⋯ 移到导航栏右上，问候语旁不再放
        }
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

    /// 671 热门横滑：台标 112 + LIVE + 台名 14 + 分类 12（去格式字），左对齐
    private var hotGrid: some View {
        let items: [RadioStation] = Array(filtered.prefix(12))
        let pid: UUID? = playingId
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(items) { s in
                    RadioHotCard(station: s, width: 112, playing: pid == s.id,
                                 onRename: { newName = s.name; renaming = s })
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: 671 最近收听（2 条，没听过整块隐藏，可清除）

    @ViewBuilder private var recentSection671: some View {
        let items: [RadioStation] = Array(radio.recentStations.prefix(2))
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("最近收听").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                    Spacer()
                    Button("清除") { radio.clearRecents671() }
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                        .hit44(6)
                }
                VStack(spacing: 0) {
                    ForEach(items) { s in
                        Button { RadioToast.shared.showIf(RadioPlay.tap(s)) } label: {
                            HStack(spacing: 12) {
                                RadioLogo(station: s, size: 46, corner671: 11)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.name).font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.white).lineLimit(1)
                                    Text(recentSub671(s))
                                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "play.fill").font(.system(size: 14))
                                    .foregroundStyle(.white)
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .lockedContextMenu { RadioStationMenu(station: s) }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(red: 0.08, green: 0.05, blue: 0.04).opacity(0.55)))
            }
            .frame(maxWidth: 640, alignment: .leading)
        }
    }

    private func recentSub671(_ s: RadioStation) -> String {
        let cat: String = RadioCategory.of(s)
        guard let d = radio.recentDate671(s.id) else { return cat }
        return cat + " · " + Self.ago671(d)
    }

    static func ago671(_ d: Date) -> String {
        let cal: Calendar = Calendar.current
        if cal.isDateInToday(d) { return "今天" }
        if cal.isDateInYesterday(d) { return "昨天" }
        let days: Int = cal.dateComponents([.day], from: cal.startOfDay(for: d),
                                           to: cal.startOfDay(for: Date())).day ?? 0
        return days < 30 ? "\(days) 天前" : d.formatted(.dateTime.month().day())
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
            Text(title).font(.system(size: 18, weight: .bold)).foregroundStyle(RadioVintage.cream)
                .shadow(color: Color.black.opacity(0.35), radius: 6, y: 1)
            Spacer()
            NavigationLink(value: MusicRoute.radio(route)) {
                HStack(spacing: 4) {
                    Text(link)
                    if chevron {
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.7))
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hit44(6)
        }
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

    /// 671 待播放/正在播放卡：平底深卡、去刻度盘、去快退快进、去格式字
    private func card(_ s: RadioStation) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                Button(action: openPlayer) { RadioLogo(station: s, size: 84, corner671: 14) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("打开播放器")
                VStack(alignment: .leading, spacing: 3) {
                    Text(live ? "正在播放" : "待播放")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(red: 0.95, green: 0.69, blue: 0.30))
                    Button(action: openPlayer) {
                        Text(s.name)
                            .font(.system(size: 19, weight: .heavy))
                            .foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    Text(RadioCategory.of(s))
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                Spacer(minLength: 8)
                playButton(s)
            }
            controls(s)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(Color(red: 0.08, green: 0.05, blue: 0.04).opacity(0.55)))
    }

    /// 琥珀实心圆播放键 52
    private func playButton(_ s: RadioStation) -> some View {
        let on: Bool = live && player.playing
        let busy: Bool = live && player.loading
        return Button {
            if live { player.toggle() } else { RadioToast.shared.showIf(RadioPlay.play(s)) }
        } label: {
            ZStack {
                Circle().fill(Color(red: 0.95, green: 0.69, blue: 0.30))
                if busy {
                    ProgressView().tint(Color(red: 0.16, green: 0.10, blue: 0.03))
                } else {
                    Image(systemName: on ? "pause.fill" : "play.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color(red: 0.16, green: 0.10, blue: 0.03))
                        .offset(x: on ? 0 : 2)
                }
            }
            .frame(width: 52, height: 52)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "暂停" : "播放")
    }

    /// 收藏 · 分享 · 音量
    private func controls(_ s: RadioStation) -> some View {
        HStack(spacing: 18) {
            favButton(s)
            shareButton(s)
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill").font(.system(size: 13))
                SystemVolumeSlider(tint: .white)
                    .frame(height: 26)
            }
        }
        .font(.system(size: 18))
        .foregroundStyle(.white.opacity(0.85))
    }

    private func favButton(_ s: RadioStation) -> some View {
        let fav: Bool = radio.isFav(s.id)
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { radio.toggleFav(s.id) }
            RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(s.name)")
        } label: {
            Image(systemName: fav ? "heart.fill" : "heart")
                .foregroundStyle(fav ? Color(red: 0.95, green: 0.69, blue: 0.30) : .white.opacity(0.85))
                .symbolEffect(.bounce, value: fav)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hit44(5)
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
    }

    @ViewBuilder private func shareButton(_ s: RadioStation) -> some View {
        if let u = URL(string: s.url) {
            ShareLink(item: u, subject: Text(s.name), message: Text(s.name)) {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hit44(5)
            .accessibilityLabel("分享")
        }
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

    var body: some View {
        Button {
            RadioToast.shared.showIf(RadioPlay.tap(station))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                RadioLogo(station: station, size: width, corner671: 16)
                    .overlay(alignment: .topLeading) {
                        Text("LIVE")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 6)
                                .fill(Color(red: 0.9, green: 0.28, blue: 0.3)))
                            .padding(8)
                    }
                    .overlay {
                        if playing {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color(red: 0.95, green: 0.69, blue: 0.30), lineWidth: 2)
                        }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(station.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(playing ? "正在播放" : RadioCategory.of(station))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                .shadow(color: Color.black.opacity(0.8), radius: 3, y: 1)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lockedContextMenu { RadioStationMenu(station: station, onRename: onRename) }
    }
}

// MARK: - 添加电台胶囊 + 收藏圆（暖棕玻璃）

enum RadioHomeMetrics {
    static let actionHeight: CGFloat = 48   // 671 添加胶囊/收藏圆 48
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
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(Capsule().fill(Color(red: 0.08, green: 0.05, blue: 0.04).opacity(0.55)))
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
            Image(systemName: "heart")
                .font(.system(size: 18))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(Color(red: 0.08, green: 0.05, blue: 0.04).opacity(0.55)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hit44(2)
        .accessibilityLabel("我的收藏")
    }
}
