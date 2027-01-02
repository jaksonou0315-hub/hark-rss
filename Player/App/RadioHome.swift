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
    @ObservedObject private var presence = MusicPresence.shared   // 1.23.408 ⋯ 按钮在导航栏右上，开关走这里
    @State private var showPlayer = false
    @State private var showImport = false
    @State private var showSort = false
    @State private var askClearRecents938 = false   // 938 最近清除先确认
    @State private var cat = "全部"
    @State private var width1083: CGFloat = 0   // 1083 iPad横屏两栏（用户1081包，宽≥900；手机/竖屏不变）
    @State private var rightW1083: CGFloat = 0
    private var wide1083: Bool { width1083 >= 900 }

    /// 分类胶囊筛过的台（全部 = 全部）
    private var filtered: [RadioStation] {
        cat == "全部" ? radio.stations : radio.stations.filter { RadioCategory.of($0) == cat }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {   // 1.23.521 电台首页收一屏
            header   // 460 全 UI 收一档（393 屏宽基准）
            if radio.stations.isEmpty {
                emptyState
            } else if wide1083 {
                wideBody1083
            } else {
                RadioNowCard(openPlayer: { showPlayer = true })
                    .frame(maxWidth: 640, alignment: .leading)
                    .frame(maxWidth: .infinity)   // 978 640 块居中（原左贴）
                categoryRow
                hotSection
                recentSection671
                actionRow
            }
        }
        .padding(.bottom, 20)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width1083) > 1 { width1083 = w }
        }
        .frame(maxWidth: 1100)   // 978 iPad 内容封顶居中（背景在分页层全宽；手机宽<1100 不变）
        .frame(maxWidth: .infinity)
        .radioToastHost()
        .fullScreenCover(isPresented: $showImport) { RadioImportSheet(onOpen: openFromImport) }
        .sheet(isPresented: $showSort) { RadioSortSheet() }
        .fullScreenCover(isPresented: $showPlayer) { RadioPlayerView() }
        .alert("清除最近收听？", isPresented: $askClearRecents938) {
            Button("清除", role: .destructive) {
                radio.clearRecents671()
                RadioToast.shared.show("已清除最近收听")
            }
            Button("取消", role: .cancel) {}
        } message: { Text("只清收听记录，电台和收藏不受影响。") }
        .onAppear { RadioListenClock.shared.start(); radio.fetchMissingLogos() }   // 1.23.395 进电台页后台补台标
        .onDisappear { presence.radioMenuOpen = false }
        // 938 分类变空回全部（移动分类 / 刷新换组台数不变也算，按真实台判空）
        .onChange(of: radio.stations) { _, _ in
            if cat != "全部" && !radio.stations.contains(where: { RadioCategory.of($0) == cat }) {
                cat = "全部"
            }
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
                    RadioChip(title: "全部", selected: cat == "全部") { cat = "全部" }
                    ForEach(cats, id: \.self) { c in
                        RadioChip(title: c, selected: cat == c) { cat = c }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: 热门电台（一行两个宽卡，照定版图；宽屏一行三个）

    private var hotSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            // 803 分区标题统一（20 bold/trailing14白0.45；容器16边距补4总20，
            // 首页一屏布局顶6底8，查看全部跳转不变）
            RadioSectionHeader(title: "热门电台", horizontalPadding: 4,
                               topPadding: 6, bottomPadding: 8) {
                // 938 选了分类查看全部保留分类（原进去回全部）
                NavigationLink(value: MusicRoute.radio(.moreCat938(cat))) {
                    HStack(spacing: 4) {
                        Text("查看全部")
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.45))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hit44(6)
            }
            hotGrid
        }
    }

    /// 671 热门横滑：台标 112 + LIVE + 台名 14 + 分类 12（去格式字），左对齐
    @ViewBuilder private var hotGrid: some View {
        let items: [RadioStation] = Array(filtered.prefix(12))
        if items.isEmpty {
            // 938 分类空明说并给回全部（分类变空会自动回全部，这里兜瞬时态）
            HStack(spacing: 10) {
                Text("这个分类还没有电台")
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
                Button("查看全部电台") { cat = "全部" }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(RadioStyle.gold)
                    .buttonStyle(.plain)
                    .hit44(6)
            }
            .padding(.vertical, 8)
        } else {
            let pid: UUID? = playingId
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(items) { s in
                        RadioHotCard(station: s, width: 112, playing: pid == s.id)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: 671 最近收听（2 条，没听过整块隐藏，可清除）

    @ViewBuilder private var recentSection671: some View {
        let items: [RadioStation] = Array(radio.recentStations.prefix(2))
        if !items.isEmpty {
            // 803 分区标题+结果行统一（无大卡片，行间分割线；容器16边距补4总20）
            VStack(alignment: .leading, spacing: 0) {
                RadioSectionHeader(title: "最近收听", horizontalPadding: 4,
                                   topPadding: 6, bottomPadding: 4) {
                    Button("清除") { askClearRecents938 = true }   // 938 先确认
                        .font(.system(size: 14)).foregroundStyle(.white.opacity(0.45))
                        .buttonStyle(.plain)
                        .hit44(6)
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { pair in
                    if pair.offset > 0 { RadioRowDivider(leading: 88, trailing: 4) }
                    RadioStationRow(name: pair.element.name,
                                    // 938 失败显错误字，其余显分类 · 时间
                                    detail: RadioPlayback938.statusText(for: pair.element.id)
                                        ?? recentSub671(pair.element),
                                    isPlaying: playingId == pair.element.id,
                                    paused: !player.playing,
                                    horizontalPadding: 4,
                                    logo: { RadioLogo(station: pair.element, size: 50, corner671: 12) },
                                    onPlay: { RadioToast.shared.showIf(RadioPlay.tap(pair.element)) })
                    .lockedContextMenu { RadioStationMenu938(station: pair.element) }
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)   // 978 640 块居中（原左贴）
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


    // MARK: 1083 iPad横屏两栏（左420竖版正在播放大卡+音量+添加/收藏；右分类·热门5列×2行·最近2条并排）

    private var wideBody1083: some View {
        HStack(alignment: .top, spacing: 32) {
            VStack(spacing: 14) {
                RadioNowCard(openPlayer: { showPlayer = true }, tall: true)
                RadioVolumeRow1083()
                actionRowWide1083
            }
            .frame(width: 420)
            VStack(alignment: .leading, spacing: 10) {
                categoryRow
                hotSectionWide1083
                recentWide1083
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                if abs(w - rightW1083) > 1 { rightW1083 = w }
            }
        }
        .padding(.top, 8)
    }

    private var actionRowWide1083: some View {
        let h: CGFloat = RadioHomeMetrics.actionHeight
        return HStack(spacing: 10) {
            RadioAddCapsule(height: h) { showImport = true }
            RadioFavCircle(size: h)
        }
    }

    /// 热门电台：5列×2行最多10个；标题/查看全部同手机
    private var hotSectionWide1083: some View {
        VStack(alignment: .leading, spacing: 4) {
            RadioSectionHeader(title: "热门电台", horizontalPadding: 0,
                               topPadding: 8, bottomPadding: 8) {
                NavigationLink(value: MusicRoute.radio(.moreCat938(cat))) {
                    HStack(spacing: 4) {
                        Text("查看全部")
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.45))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hit44(6)
            }
            let items: [RadioStation] = Array(filtered.prefix(10))
            if items.isEmpty {
                HStack(spacing: 10) {
                    Text("这个分类还没有电台")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
                    Button("查看全部电台") { cat = "全部" }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(RadioStyle.gold)
                        .buttonStyle(.plain).hit44(6)
                }
                .padding(.vertical, 8)
            } else {
                let gap: CGFloat = 16
                let tile: CGFloat = max(96, ((rightW1083 - gap * 4) / 5).rounded(.down))
                let pid: UUID? = playingId
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(tile), spacing: gap, alignment: .top), count: 5),
                          alignment: .leading, spacing: 18) {
                    ForEach(items) { s in
                        RadioHotCard(station: s, width: tile, playing: pid == s.id)
                    }
                }
            }
        }
    }

    /// 最近收听：两条并排（没听过整块隐藏）
    @ViewBuilder private var recentWide1083: some View {
        let items: [RadioStation] = Array(radio.recentStations.prefix(2))
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                RadioSectionHeader(title: "最近收听", horizontalPadding: 0,
                                   topPadding: 10, bottomPadding: 4) {
                    Button("清除") { askClearRecents938 = true }
                        .font(.system(size: 14)).foregroundStyle(.white.opacity(0.45))
                        .buttonStyle(.plain).hit44(6)
                }
                HStack(alignment: .top, spacing: 24) {
                    ForEach(items) { s in
                        RadioStationRow(name: s.name,
                                        detail: RadioPlayback938.statusText(for: s.id) ?? recentSub671(s),
                                        isPlaying: playingId == s.id,
                                        paused: !player.playing,
                                        horizontalPadding: 0,
                                        logo: { RadioLogo(station: s, size: 50, corner671: 12) },
                                        onPlay: { RadioToast.shared.showIf(RadioPlay.tap(s)) })
                        .lockedContextMenu { RadioStationMenu938(station: s) }
                        .frame(maxWidth: .infinity)
                    }
                    if items.count == 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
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
        .frame(maxWidth: .infinity)   // 978 640 块居中（原左贴）
    }
}

// 803 旧 RadioSectionHeader 删除，统一 RadioStyle.swift 组件

// MARK: - 正在播放大卡（收音机）

struct RadioNowCard: View {
    let openPlayer: () -> Void
    var tall: Bool = false   // 1083 iPad横屏左栏竖版大卡（默认false手机不变）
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
            if tall { tallCard1083(s) } else { card(s) }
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
                    // 938 没放这个台显待播放不谎报已暂停；失败 / 重连 / 连接中如实显
                    Text(RadioPlayback938.shortStatus(for: s.id) ?? "待播放")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(player.error != nil && live
                                         ? Color(red: 1, green: 0.54, blue: 0.50)
                                         : RadioStyle.gold)
                    Button(action: openPlayer) {
                        Text(s.name)
                            .font(.system(size: 19, weight: .heavy))
                            .foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    Text(live && player.error != nil
                         ? "\(player.error ?? "") · 点播放重试"
                         : RadioCategory.of(s))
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
    private func playButton(_ s: RadioStation, size: CGFloat = 52) -> some View {
        let on: Bool = live && player.playing
        let busy: Bool = live && player.loading
        return Button {
            RadioToast.shared.showIf(RadioPlay.tap(s))   // 941 统一入口：同台继续也查仅 Wi-Fi、首次起播启动监督
        } label: {
            ZStack {
                Circle().fill(RadioStyle.gold)
                if busy {
                    ProgressView().tint(RadioStyle.goldInk)
                } else {
                    Image(systemName: on ? "pause.fill" : "play.fill")
                        .font(.system(size: size * 0.38))
                        .foregroundStyle(RadioStyle.goldInk)
                        .offset(x: on ? 0 : 2)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "暂停" : (live && player.error != nil ? "重试播放" : "播放"))
    }


    /// 1083 竖版大卡：台标200居中、状态、台名24、分类、收藏·播放56·分享
    private func tallCard1083(_ s: RadioStation) -> some View {
        VStack(spacing: 0) {
            Button(action: openPlayer) { RadioLogo(station: s, size: 200, corner671: 24) }
                .buttonStyle(.plain)
                .accessibilityLabel("打开播放器")
                .padding(.top, 28)
            Text(RadioPlayback938.shortStatus(for: s.id) ?? "待播放")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(player.error != nil && live
                                 ? Color(red: 1, green: 0.54, blue: 0.50) : RadioStyle.gold)
                .padding(.top, 18)
            Button(action: openPlayer) {
                Text(s.name).font(.system(size: 24, weight: .heavy)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            Text(live && player.error != nil ? "\(player.error ?? "") · 点播放重试" : RadioCategory.of(s))
                .font(.system(size: 14)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                .padding(.top, 4)
            HStack {
                favButton(s)
                Spacer()
                playButton(s, size: 56)
                Spacer()
                shareButton(s)
            }
            .font(.system(size: 20))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 22)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(Color(red: 0.08, green: 0.05, blue: 0.04).opacity(0.55)))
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
                .foregroundStyle(fav ? RadioStyle.gold : .white.opacity(0.85))
                .symbolEffect(.bounce, value: fav)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hit44(5)
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
    }

    @ViewBuilder private func shareButton(_ s: RadioStation) -> some View {
        if let u = s.shareURL851 {
            ShareLink(item: u, subject: Text(s.name), message: Text(s.name)) {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hit44(5)
            .accessibilityLabel("分享")
        } else {
            Button { RadioToast.shared.show("这个电台的链接无效，无法分享") } label: {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
                    .opacity(0.5)
            }
            .buttonStyle(.plain)
            .hit44(5)
            .accessibilityLabel("分享（链接无效）")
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
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        // 803 热门横滑图块统一 RadioStationTile（圆角20/名13 medium/detail13 secondary/
        // spacing7，LIVE 角标与长按菜单保留）
        Button {
            RadioToast.shared.showIf(RadioPlay.tap(station))
        } label: {
            RadioStationTile(name: station.name,
                             // 938 失败显错误字，重连 / 连接中如实显
                             detail: RadioPlayback938.statusText(for: station.id) ?? RadioCategory.of(station),
                             playing: playing) { side in
                RadioLogo(station: station, size: side, corner671: 20)
                    .overlay(alignment: .topLeading) {
                        Text("LIVE")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 6)
                                .fill(Color(red: 0.9, green: 0.28, blue: 0.3)))
                            .padding(8)
                    }
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lockedContextMenu { RadioStationMenu938(station: station) }
        .accessibilityLabel(playing && player.playing ? "暂停 \(station.name)" : "播放 \(station.name)")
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
            .smokeGlass(Capsule())   // 803 烟灰玻璃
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
                .smokeGlass(Circle())   // 803 烟灰玻璃
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hit44(2)
        .accessibilityLabel("我的收藏")
    }
}

/// 1083 左栏音量条（卡片外，两端喇叭）
struct RadioVolumeRow1083: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill").font(.system(size: 13))
            SystemVolumeSlider(tint: .white).frame(height: 26)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 13))
        }
        .foregroundStyle(.white.opacity(0.75))
        .padding(.horizontal, 4)
    }
}
