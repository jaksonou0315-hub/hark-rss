import SwiftUI
import UniformTypeIdentifiers

// MARK: - 音乐主页（1.22.99）：封面轮播、继续听、收藏、听歌排行、常听艺术家、最近添加专辑

/// 顶部分类：选中的显示图标 + 名字，其他只显示图标（和视频首页一样）
struct MusicKindChips: View {
    var kinds: [MusicKind]
    @Binding var kind: MusicKind
    /// 「电台」不是文件夹类型，单独一个标签
    @Binding var radio: Bool
    /// 1.23.36 在线播客，排在电台后面
    @Binding var podcast: Bool
    /// 1.23.282 报告胶囊一行的自然宽度（导航栏里按可用宽度整体缩放用；外观 / 动效 / 点击不变）
    var onRowWidth: ((CGFloat) -> Void)? = nil
    /// 用户拖动排好的顺序（"music,radio,audiobook…"），存本机
    @AppStorage("musicChipOrder") private var orderRaw = ""
    @State private var dragging: String?
    /// 1.23.245 环境音：单独通道，点标签打开「静」页面
    @State private var showJing = false
    /// 1.23.273 选中底块只有一个，用 matchedGeometryEffect 在胶囊之间滑动
    @Namespace private var sliderNS
    /// 1.23.273 切换瞬间底块横向拉长，随后弹回 1
    @State private var stretch: CGFloat = 1
    /// 1.23.273 横向分页拖动进度（底块跟手偏一点）
    @ObservedObject private var drift = MusicChannelDrift.shared

    /// 现有的标签按用户的顺序排；没排过的接在后面（默认：第一个类型、电台、其余类型）。音乐页的分页顺序也用它
    static func orderedKeys(_ kinds: [MusicKind], _ orderRaw: String) -> [String] {
        var present: [String] = kinds.map(\.rawValue)
        if !present.contains("ambient") { present.append("ambient") }
        present.insert("radio", at: min(1, present.count))
        present.insert("podcast", at: min(2, present.count))
        let saved: [String] = orderRaw.split(separator: ",").map(String.init)
        return saved.filter { present.contains($0) } + present.filter { !saved.contains($0) }
    }

    private var keys: [String] { Self.orderedKeys(kinds, orderRaw) }

    /// 选中的 key（和音乐页分页 key 一样）
    private var selectedKey: String {
        if radio { return "radio" }
        if podcast { return "podcast" }
        if kind != .ambient && kinds.contains(kind) { return kind.rawValue }
        return MusicKind.music.rawValue
    }

    var body: some View {
        let ks: [String] = keys
        let sel: String = selectedKey
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                chipRow(ks)
                    .padding(.vertical, 2)
                    .animation(MusicChannel.spring, value: sel)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                        onRowWidth?(w)
                    }
            }
            .onChange(of: sel) { _, new in
                pulse()
                withAnimation(MusicChannel.spring) { proxy.scrollTo(new) }
            }
        }
        .fullScreenCover(isPresented: $showJing) { JingAmbientRoot() }
    }

    private func chipRow(_ ks: [String]) -> some View {
        HStack(spacing: 10) {
            ForEach(ks, id: \.self) { key in
                chipFor(key)
                    .opacity(dragging == key ? 0.5 : 1)
                    // 长按拖动换位置
                    .onDrag {
                        dragging = key
                        return NSItemProvider(object: key as NSString)
                    }
                    .onDrop(of: [.text], delegate: ChipDrop(key: key, keys: ks, dragging: $dragging) { orderRaw = $0.joined(separator: ",") })
                    .id(key)
            }
        }
    }

    @ViewBuilder private func chipFor(_ key: String) -> some View {
        if key == "radio" {
            chip("电台", "dot.radiowaves.left.and.right", on: radio) { podcast = false; radio = true }
        } else if key == "podcast" {
            chip("播客", MusicKind.podcast.icon, on: podcast) { radio = false; podcast = true }
        } else if key == "ambient" {
            chip(MusicKind.ambient.title, MusicKind.ambient.icon, on: false) { showJing = true }
        } else if let k = MusicKind(rawValue: key) {
            chip(k.title, k.icon, on: !radio && !podcast && kind == k) { radio = false; podcast = false; kind = k }
        }
    }

    private func chip(_ title: String, _ icon: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button { withAnimation(MusicChannel.spring) { act() } } label: {
            chipLabel(title, icon, on: on)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func chipLabel(_ title: String, _ icon: String, on: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.body.weight(.semibold))
            if on { Text(title).font(.subheadline.weight(.semibold)).lineLimit(1) }
        }
        .padding(.horizontal, on ? 16 : 14).frame(height: 44)
        .foregroundStyle(on ? Color.white : Color.primary)
        .background { chipBackground(on) }
    }

    /// 选中：唯一的滑块（matchedGeometryEffect 跟着选中项走）；没选中：灰底
    @ViewBuilder private func chipBackground(_ on: Bool) -> some View {
        if on {
            Capsule().fill(Color.pink.opacity(0.9))
                .matchedGeometryEffect(id: "musicChannelSlider", in: sliderNS)
                .scaleEffect(x: sliderScale, y: 1)
                .offset(x: drift.frac * 16)
        } else {
            Capsule().fill(Color.primary.opacity(0.08))
        }
    }

    private var sliderScale: CGFloat {
        let dragged: CGFloat = 1 + min(abs(drift.frac), 1) * (MusicChannel.maxStretch - 1)
        return max(stretch, dragged)
    }

    /// 切换时底块先拉长一点，再带回弹落回原比例
    private func pulse() {
        withAnimation(.easeOut(duration: 0.12)) { stretch = MusicChannel.maxStretch }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            withAnimation(MusicChannel.settle) { stretch = 1 }
        }
    }
}

/// 拖到别的标签上时就地换位置
private struct ChipDrop: DropDelegate {
    let key: String
    let keys: [String]
    @Binding var dragging: String?
    let save: ([String]) -> Void

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != key, let from = keys.firstIndex(of: d), let to = keys.firstIndex(of: key) else { return }
        var k = keys
        k.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        withAnimation(.snappy) { save(k) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}

private struct HomeHeader<Dest: Hashable>: View {
    var title: String
    var route: Dest?
    var body: some View {
        // 1.23.279 参考图：22pt 粗标题 + 右边灰色「查看全部 ›」
        HStack(alignment: .center) {
            Text(title).font(.system(size: 22, weight: .bold)).lineLimit(1)
            Spacer()
            if let route {
                NavigationLink(value: route) { MusicLGSeeAll() }
                    .buttonStyle(.plain)
            }
        }
        .padding(.top, 24).padding(.bottom, 10)   // 1.23.287 参考图：分区标题上下留白
    }
}

/// 1.23.65：主页按钮颜色跟轮播当前封面取色；太暗 / 太灰时提亮，保证在深色背景上看得清
struct MusicAccent {
    var fill: Color
    var onFill: Color
    static let pink = MusicAccent(fill: .pink, onFill: .white)
    static func from(_ c: UIColor?) -> MusicAccent {
        guard let c else { return .pink }
        var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard c.getHue(&h, saturation: &sat, brightness: &b, alpha: &a) else { return .pink }
        let ui: UIColor
        if sat < 0.12 {
            ui = UIColor(white: max(b, 0.8), alpha: 1)
        } else {
            ui = UIColor(hue: h, saturation: min(max(sat, 0.45), 0.85), brightness: max(b, 0.74), alpha: 1)
        }
        var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &bl, alpha: &a)
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * bl
        return MusicAccent(fill: Color(ui), onFill: lum > 0.6 ? .black : .white)
    }
}

enum RecentAlbumSort: String, CaseIterable, Identifiable {
    case added = "最近添加", name = "名称", artist = "歌手", year = "年份"
    var id: String { rawValue }
    static let key = "music.recentSort"
    @MainActor func apply(_ list: [MusicAlbum]) -> [MusicAlbum] {
        switch self {
        case .added: return list
        case .name: return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist: return list.sorted {
            let c = $0.artist.localizedStandardCompare($1.artist)
            return c != .orderedSame ? c == .orderedAscending : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .year: return list.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        }
    }
}

/// 音乐主页的内容（在 MusicHomeView 里「主页」标签下）
/// 1.23.279 按参考图 01 / 02 / 03 重做：Cover Flow 主区（照用户 v10 代码）→ 随机播放 / 全部播放 → 继续听（两列卡）→
/// 我的收藏（我喜欢的大卡 + 六格）→ 听歌排行榜（领奖台 + 行卡）→ 常听艺术家（大圆头像）→ 最近添加专辑（玻璃相框）→ 地区
struct MusicHomeSections: View {
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @State private var flowId: String?
    /// Cover Flow 主区量到的宽度（决定封面大小 / 间距）
    @State private var heroWidth: CGFloat = 0
    /// 1.23.275 iPad：内容宽 + 宽度类别（宽屏时排行 / 最近添加并排、收藏入口一行）
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize
    private var wide: Bool { MusicLayout.wide(mWidth, hSize) }
    @AppStorage(RecentAlbumSort.key) private var recentSort: RecentAlbumSort = .added
    /// 收藏卡片里的 专辑 / 歌手 / 歌单 / 文件夹：切到音乐页对应的标签
    var openTab: ((Int) -> Void)? = nil
    /// 1.23.286 标题行右边 ⋯：音乐通道导航栏右上那个菜单的同一组选项（MusicHomeView 传进来，不新增功能）
    var moreMenu: AnyView? = nil
    /// 主页「我的收藏」六格（1.23.65 用户指定顺序），没有内容的也显示，点进去是空状态
    private var entries: [(Int, String, String, String)] {
        [(1, "歌手", "music.mic", "\(MusicLG.count(store.artists.count)) 位"),
         (2, "歌曲", "music.note", "\(MusicLG.count(store.musicTracks.count)) 首"),
         (0, "专辑", "opticaldisc.fill", "\(MusicLG.count(store.albums.count)) 张"),
         (6, "MV", "play.tv", "\(MusicLG.count(store.mvs.count)) 个"),
         (4, "歌单", "music.note.list", "\(user.playlists.count) 个"),
         (3, "文件夹", "folder.fill", "\(MusicStore.allFolders.count) 个")]
    }
    /// 内容区宽度（量到的；还没量到用窗口宽 − 两边 16）
    private var contentW: CGFloat { mWidth > 0 ? mWidth : max(0, Device.windowSize.width - 32) }

    var body: some View {
        let all = store.musicTracks
        let flow = flowAlbums()
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                titleRow
                if !flow.isEmpty {
                    flowHero(flow)
                        .padding(.top, 14)
                }
                playButtons(all)
                    .padding(.top, 10)
            }
            .background { aurora }
            continueSection
            favoritesSection
            if wide {
                // iPad 宽屏：听歌排行 | 最近添加专辑 并排（窄 / 分屏回到单栏原顺序）
                HStack(alignment: .top, spacing: 24) {
                    MusicChartSection().frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 0) { recentAlbumsSection }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                artistsSection
            } else {
                MusicChartSection()
                artistsSection
                recentAlbumsSection
            }
            MusicRegionRow()      // 1.23.69 用户：地区放到最最最下面
        }
    }

    // MARK: 1.23.286 标题行（参考图 01：左大标题「音乐」，右 搜索 / ⋯ 两颗圆形玻璃钮）

    private var titleRow: some View {
        let k: CGFloat = MusicLG.k(contentW)
        return HStack(alignment: .center, spacing: 10) {
            Text("音乐").font(.system(size: 32 * k, weight: .heavy)).lineLimit(1)
            Spacer(minLength: 8)
            // 搜索：打开右下角那个「只搜音乐」的搜索页（和点标签栏搜索一样）
            Button { NotificationCenter.default.post(name: .musicOpenSearch, object: nil) } label: {
                MusicLGCircle(icon: "magnifyingglass", size: 40).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索音乐")
            if let moreMenu {
                LockedMenu { moreMenu } label: {
                    MusicLGCircle(icon: "ellipsis", size: 40).frame(width: 44, height: 44)
                }
                .accessibilityLabel("更多")
            }
        }
        .foregroundStyle(Color.white)
        .padding(.top, 2)
    }

    /// 顶部深紫蓝极光：铺满标题行 + 封面流 + 两颗按钮后面，左右到屏幕边；上下两头渐隐（滚动区顶部不出硬边），融进页面
    private var aurora: some View {
        MusicHomeAurora()
            .padding(.horizontal, -16)
            .padding(.top, -8)
            .padding(.bottom, -40)
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0),
                                       .init(color: .black, location: 0.12),
                                       .init(color: .black, location: 0.72),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
    }

    // MARK: Cover Flow 主区（1.23.286 参考图 01：方形卡 + 玻璃边 + 倒影 + 页码点 + 专辑名 / 歌手）

    private func flowHero(_ flow: [MusicAlbum]) -> some View {
        MusicFlowHero(albums: flow, current: $flowId, width: heroWidth)
            .padding(.horizontal, -16)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                if abs(w - heroWidth) > 0.5 { heroWidth = w }
            }
    }

    /// 轮播：每次打开随机 20 张（同一次运行内顺序不变）
    private func flowAlbums() -> [MusicAlbum] {
        Array(LaunchShuffle.shuffled(store.albums.sorted { $0.id < $1.id }, salt: 2).prefix(20))
    }

    // MARK: 随机播放 / 全部播放（参考图 01：两颗无色玻璃胶囊，居中）

    private func playButtons(_ all: [MusicTrack]) -> some View {
        HStack(spacing: 16) {
            Button { player.play(all, shuffled: true) } label: { pill("随机播放", "shuffle") }
            Button { player.play(all) } label: { pill("全部播放", "play.fill") }
        }
        .buttonStyle(.plain)
        .disabled(all.isEmpty)
        .frame(maxWidth: 560)
        .padding(.horizontal, wide ? 20 : max(12, floor(contentW * 0.1)))
        .frame(maxWidth: .infinity)
    }

    private func pill(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 8) {   // 1.23.287 参考图 03：图标 + 文字居中，16pt
            Image(systemName: icon).font(.system(size: 16, weight: .semibold))
            Text(title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
        }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity).frame(height: 48)
            .contentShape(Capsule())
            .musicGlassCapsule()
    }

    // MARK: 继续听（参考图 01：两列玻璃卡，封面 / 歌名 / 歌手 / 细进度 / 时间 / 播放圆钮）

    @ViewBuilder private var continueSection: some View {
        let cols: Int = wide ? 3 : 2
        let list = Array(user.resolve(user.recent).filter { store.kind(of: $0) == .music }.prefix(cols * 2))
        if !list.isEmpty {
            HomeHeader(title: "继续听", route: MusicRoute.recent)
            // 1.23.286 参考图 01：固定 2 × 2（iPad 宽屏 3 × 2），更多的在「查看全部」
            let gap: CGFloat = 10
            let cardW: CGFloat = max(140, floor((contentW - gap * CGFloat(cols - 1)) / CGFloat(cols)))
            let grid: [GridItem] = Array(repeating: GridItem(.fixed(cardW), spacing: gap), count: cols)
            LazyVGrid(columns: grid, alignment: .leading, spacing: gap) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                    continueCard(t, list: list, index: i, width: cardW)
                }
            }
        }
    }

    private func continueCard(_ t: MusicTrack, list: [MusicTrack], index i: Int, width: CGFloat) -> some View {
        let now: Bool = player.current?.id == t.id
        return Button { player.play(list, start: i) } label: {
            HStack(spacing: 9) {
                // 1.23.287 参考图 03：封面约 46、卡高约 66（不再按内容宽缩放，手机上与图一致）
                MusicCover(cover: t.cover, size: 46, corner: 10).musicCoverRim(10)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(now ? MusicGlassTone.pink : Color.white)
                    Text(t.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    continueProgress(t, now: now)
                }
                Spacer(minLength: 0)
                MusicLGCircle(icon: now && player.playing ? "speaker.wave.2.fill" : "play.fill", size: 30)
            }
            .padding(.leading, 9).padding(.trailing, 8)
            .frame(width: width, height: 66)
            .contentShape(Rectangle())
            .musicGlass(18)
        }
        .buttonStyle(.plain)
        .lockedContextMenu { TrackMenu(tracks: [t]) }
    }

    /// 正在放的这首：细进度线 + 「已播 / 总长」；其他：只有总长（音乐不记每首的进度，不画假进度）
    @ViewBuilder private func continueProgress(_ t: MusicTrack, now: Bool) -> some View {
        if now {
            MusicClockView { e in
                VStack(alignment: .trailing, spacing: 3) {
                    MusicHairline(frac: e / max(player.duration, 1))
                    Text("\(MusicTime.text(e)) / \(MusicTime.text(player.duration))")
                        .font(.system(size: 10)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                }
            }
            .padding(.top, 2)
        } else if let d = t.duration {
            // 1.23.287 参考图 03 每张卡都有粉色细线：没在放的只画一小段粉色起头 + 灰色底线 + 总长
            // （音乐不记每首进度，粉段固定为最短一截，不代表真实进度，不画假进度）
            VStack(alignment: .trailing, spacing: 3) {
                MusicHairline(frac: 0)
                Text(MusicTime.text(d)).font(.system(size: 10)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
            }
            .padding(.top, 2)
        }
    }

    // MARK: 我的收藏（参考图 01：左 我喜欢的 大玻璃卡 + 右 3×2 玻璃格；iPad 宽屏一行七格）

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HomeHeader(title: "我的收藏", route: MusicRoute.favorites)
            if wide {
                HStack(spacing: 12) {
                    if let openTab {
                        ForEach(entries, id: \.0) { e in entryTile(e, open: openTab, height: 100) }
                    }
                    likedTile(height: 100, compact: true)
                }
            } else {
                // 1.23.286 参考图 01：左大卡约占三分之一，右边 3 × 2 横向偏宽的玻璃格
                let gap: CGFloat = 8
                let likedW: CGFloat = floor(contentW * 0.33)
                let tileW: CGFloat = (contentW - likedW - 10 - gap * 2) / 3
                // 1.23.287 参考图 03：右格横向偏宽、高约 52，左大卡 = 两行 + 间距（约 112）
                let tileH: CGFloat = max(50, min(56, floor(tileW * 0.72)))
                HStack(alignment: .top, spacing: 10) {
                    likedTile(height: tileH * 2 + gap, compact: false)
                        .frame(width: likedW)
                    if let openTab {
                        VStack(spacing: gap) {
                            HStack(spacing: gap) { ForEach(entries.prefix(3), id: \.0) { entryTile($0, open: openTab, height: tileH) } }
                            HStack(spacing: gap) { ForEach(entries.suffix(3), id: \.0) { entryTile($0, open: openTab, height: tileH) } }
                        }
                    }
                }
            }
        }
    }

    private func entryTile(_ e: (Int, String, String, String), open: @escaping (Int) -> Void, height: CGFloat) -> some View {
        Button { open(e.0) } label: {
            VStack(spacing: 1) {
                Image(systemName: e.2).font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.white)
                    .frame(height: 23)
                Text(e.1).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(e.3).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity).frame(height: max(height, 50))   // 1.23.287 参考图 03 格高
            .contentShape(Rectangle())
            .musicGlass(18)
        }
        .buttonStyle(.plain)
    }

    /// 我喜欢的：粉色玻璃心 + 名字 / 首数，右下播放圆钮（播放全部收藏）
    private func likedTile(height: CGFloat, compact: Bool) -> some View {
        let favs: [MusicTrack] = user.resolve(user.favorites)
        return ZStack(alignment: .bottomTrailing) {
            NavigationLink(value: MusicRoute.favorites) {
                VStack(spacing: compact ? 2 : 4) {
                    // 1.23.287 参考图 03：粉色玻璃心约 42pt（原来 50 太大，挤掉文字留白）
                    MusicLGHeart(size: compact ? 30 : 42)
                    Text("我喜欢的").font(.system(size: compact ? 13 : 15, weight: .semibold)).lineLimit(1)
                    Text("\(MusicLG.count(user.favorites.count)) 首").font(.system(size: compact ? 11 : 13))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity).frame(height: height)
                .contentShape(Rectangle())
                .background {
                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous),
                                      tint: MusicGlassTone.pink.opacity(0.16), clear: true)
                }
            }
            .buttonStyle(.plain)
            if !compact {
                Button { player.play(favs) } label: { MusicLGCircle(icon: "play.fill", size: 30).frame(width: 38, height: 38) }
                    .buttonStyle(.plain)
                    .disabled(favs.isEmpty)
                    .padding(4)
                    .accessibilityLabel("播放我喜欢的")
            }
        }
    }

    // MARK: 常听艺术家（参考图 02 / 03：大圆头像 + 玻璃环）

    @ViewBuilder private var artistsSection: some View {
        let top = topArtists()
        if !top.isEmpty {
            // 1.23.286 参考图 03：右边「查看全部 ›」= 切到歌手页（和我的收藏 › 歌手 同一个入口）
            HStack(alignment: .center) {
                Text("常听艺术家").font(.system(size: 22, weight: .bold)).lineLimit(1)
                Spacer()
                if let openTab {
                    Button { withAnimation { openTab(1) } } label: { MusicLGSeeAll() }
                        .buttonStyle(.plain)
                }
            }
            .padding(.top, 24).padding(.bottom, 10)
            // 1.23.287 参考图 02：大圆头像直径约 104，露第 4 个的边
            let side: CGFloat = min(118, max(88, contentW * 0.29))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {   // 1.23.287 参考图 02 头像间距
                    ForEach(top, id: \.name) { a in
                        NavigationLink(value: MusicZoom.artistRoute(a.name, "home")) {
                            VStack(spacing: 6) {
                                MusicCover(cover: a.cover, size: side, corner: side / 2)
                                    .musicArtistZoomSource(a.name, row: "home")     // 1.23.252 补 头像 → 歌手页 zoom
                                    .padding(5)
                                    .background { MusicGlassSurface(shape: Circle(), clear: true) }
                                    // 1.23.287 参考图 02：玻璃环外一圈粉紫→青的微光描边
                                    .overlay {
                                        Circle().stroke(LinearGradient(colors: [Color(red: 1, green: 0.55, blue: 0.85).opacity(0.55),
                                                                                Color.white.opacity(0.18),
                                                                                Color(red: 0.45, green: 0.85, blue: 0.95).opacity(0.5)],
                                                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
                                    }
                                    .shadow(color: MusicGlassTone.pink.opacity(0.28), radius: 12)
                                Text(ArtistAlias.display(a.name)).font(.system(size: 15, weight: .medium)).lineLimit(1)
                                Text("\(a.plays) 次").font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                            }
                            .frame(width: side + 10)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            .padding(.horizontal, -16)
        }
    }

    private struct ArtistStat { var name: String; var cover: String?; var plays: Int }
    private func topArtists() -> [ArtistStat] {
        store.artists.compactMap { a -> ArtistStat? in
            let n = a.albums.reduce(0) { s, al in s + al.tracks.reduce(0) { $0 + (user.plays[$1.id] ?? 0) } }
            return n > 0 ? ArtistStat(name: a.name, cover: a.albums.first { $0.cover != nil }?.cover, plays: n) : nil
        }
        .sorted { $0.plays > $1.plays }
        .prefix(15).map { $0 }
    }

    // MARK: 最近添加专辑（参考图 03：标题旁「排序」胶囊、右边查看全部；封面装在玻璃相框里）

    @ViewBuilder private var recentAlbumsSection: some View {
        let list = recentSort.apply(Array(store.recentAlbums().prefix(15)))
        if !list.isEmpty {
            HStack(alignment: .center, spacing: 10) {
                Text("最近添加专辑").font(.system(size: 22, weight: .bold)).lineLimit(1)
                LockedMenu {
                    // 1.23.287 参考图 02 标题行没有播放圆钮：原「播放这些专辑」挪进排序菜单，功能不丢
                    Button { player.play(list.flatMap(\.tracks)) } label: { Label("播放这些专辑", systemImage: "play.fill") }
                    Picker("排序", selection: $recentSort) { ForEach(RecentAlbumSort.allCases) { Text($0.rawValue).tag($0) } }
                } label: {
                    Text(recentSort == .added ? "排序" : recentSort.rawValue)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.white)
                        .padding(.horizontal, 12).frame(height: 30).musicGlassCapsule()
                        .frame(height: 44).contentShape(Rectangle())
                }
                Spacer(minLength: 4)
                NavigationLink(value: MusicRoute.recentAlbums) { MusicLGSeeAll() }
                    .buttonStyle(.plain)
            }
            .padding(.top, 24).padding(.bottom, 10)
            if wide {
                recentGrid(list)
            } else {
                // 1.23.287 参考图 02：玻璃相框外宽约 112（封面 102 + 边），露第 4 张的边
                let side: CGFloat = min(150, max(96, floor(contentW * 0.283)))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(list) { a in
                            NavigationLink(value: MusicZoom.route(a.id, "recent")) { recentTile(a, side: side) }
                                .buttonStyle(.plain)
                                .lockedContextMenu { MusicAlbumMenu(album: a) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                }
                .padding(.horizontal, -16)
            }
        }
    }

    /// iPad 宽屏：自适应网格（右半栏里一行 3–5 张，1:1 封面）
    private func recentGrid(_ list: [MusicAlbum]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 14, alignment: .top)], alignment: .leading, spacing: 16) {
            ForEach(list) { a in
                NavigationLink(value: MusicZoom.route(a.id, "recent")) { recentTile(a, side: nil) }
                    .buttonStyle(.plain)
                    .lockedContextMenu { MusicAlbumMenu(album: a) }
            }
        }
    }

    private func recentTile(_ a: MusicAlbum, side: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            MusicCover(cover: a.cover, size: side, corner: 12, gen: (a.title, a.artist))
                .musicZoomSource(a.id, row: "recent", corner: 12)     // 1.23.252 封面 → 专辑页 zoom
                .musicCoverRim(12)
                .musicLGFrame(12, inset: 5)
                .padding(.bottom, 4)
            Text(a.title.isEmpty ? "未知专辑" : a.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
            Text(a.artist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            Text("\(a.tracks.count) 首").font(.system(size: 13)).foregroundStyle(.white.opacity(0.4))
        }
        .frame(width: side.map { $0 + 10 }, alignment: .leading)
    }
}

/// 粉色「玻璃心」（我喜欢的；SF 心形 + 渐变 + 高光，不用图片）
struct MusicLGHeart: View {
    var size: CGFloat
    var body: some View {
        ZStack {
            Image(systemName: "heart.fill")
                .font(.system(size: size))
                .foregroundStyle(LinearGradient(colors: [Color(red: 1, green: 0.55, blue: 0.75), Color(red: 0.86, green: 0.18, blue: 0.5)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: MusicGlassTone.pink.opacity(0.6), radius: size * 0.25)
            Image(systemName: "heart.fill")
                .font(.system(size: size * 0.42))
                .foregroundStyle(Color.white.opacity(0.35))
                .blur(radius: size * 0.05)
                .offset(x: -size * 0.18, y: -size * 0.14)
        }
        .frame(width: size * 1.2, height: size * 1.1)
        .accessibilityHidden(true)
    }
}

// MARK: - 听歌排行

enum ChartPeriod: String, CaseIterable, Identifiable {
    case week = "本周", month = "本月", year = "今年", all = "全部"
    var id: String { rawValue }
    /// (开始, 上一段的开始)；全部 = nil
    var window: (Date, Date)? {
        let cal = Calendar.current, now = Date()
        switch self {
        case .week:
            let s = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? now
            return (s, cal.date(byAdding: .day, value: -7, to: s) ?? s)
        case .month:
            let s = cal.dateInterval(of: .month, for: now)?.start ?? now
            return (s, cal.date(byAdding: .month, value: -1, to: s) ?? s)
        case .year:
            let s = cal.dateInterval(of: .year, for: now)?.start ?? now
            return (s, cal.date(byAdding: .year, value: -1, to: s) ?? s)
        case .all: return nil
        }
    }
}

enum ChartKind: String, CaseIterable, Identifiable {
    case songs = "歌曲", artists = "艺术家", albums = "专辑"
    var id: String { rawValue }
}

struct ChartEntry: Identifiable {
    var id: String
    var title: String
    var sub: String
    var cover: String?
    var count: Int
    var seconds: Double
    var isNew: Bool
    var route: MusicRoute?
    var tracks: [MusicTrack]
}

/// 1.23.279 听歌排行：主页一节（参考图 01 / 02）和「查看全部」整页（参考图 04）共用。
/// 歌曲 / 艺术家 / 专辑 胶囊 + 本周 / 本月 / 今年 / 全部 玻璃分段 → 玻璃领奖台（前三）→ 每行一张玻璃卡
struct MusicChartSection: View {
    /// 整页（听歌排行页）：大标题、前 20 名全部列出、没有展开键
    var full = false
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var period: ChartPeriod = .week
    @State private var kind: ChartKind = .songs
    @State private var expanded = false
    @Environment(\.musicWidth) private var mWidth

    private var w: CGFloat { mWidth > 0 ? mWidth : max(0, Device.windowSize.width - 32) }

    var body: some View {
        let list = entries()
        VStack(alignment: .leading, spacing: 0) {
            title
            filters
            if list.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 30)).foregroundStyle(.tertiary)
                    Text("\(period.rawValue)还没有播放记录").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    Text("听过的歌会按次数排在这里").font(.caption).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 28)
                .musicGlass(22).padding(.top, 14)
            } else {
                podium(Array(list.prefix(3)))
                    .padding(.top, 20)
                rows(list)
                Text("根据本机的播放记录统计。").font(.caption).foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity).padding(.top, 10)
            }
        }
    }

    @ViewBuilder private var title: some View {
        if full {
            HStack(spacing: 10) {
                Text("听歌排行").font(.system(size: MusicLG.titleSize(w), weight: .heavy))
                Image(systemName: "crown.fill").font(.system(size: 26)).foregroundStyle(.yellow)
                    .shadow(color: .yellow.opacity(0.5), radius: 6)
            }
            .padding(.top, 4)
        } else {
            HStack(alignment: .center, spacing: 6) {
                Text("听歌排行榜").font(.system(size: 22, weight: .bold)).lineLimit(1)
                Image(systemName: "crown.fill").font(.system(size: 18)).foregroundStyle(.yellow)   // 1.23.287 参考图 01 金皇冠
                    .shadow(color: .yellow.opacity(0.45), radius: 5)
                Spacer(minLength: 8)
                NavigationLink(value: MusicRoute.chart) { MusicLGSeeAll() }.buttonStyle(.plain)
            }
            .padding(.top, 24)
        }
    }

    /// 窄屏：胶囊一行、分段一行；宽一些放在同一行（左胶囊，右分段）
    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                kindChips
                Spacer(minLength: 8)
                periodBar
            }
            VStack(alignment: .leading, spacing: 10) {
                kindChips
                periodBar
            }
        }
        .padding(.top, 12)
    }

    private var kindChips: some View {
        HStack(spacing: 8) {
            ForEach(ChartKind.allCases) { k in
                let on: Bool = kind == k
                Button { kind = k; expanded = false } label: {
                    Text(k.rawValue).font(.system(size: 14, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.black : Color.white.opacity(0.75))
                        .padding(.horizontal, 16).frame(height: 34)   // 1.23.287 参考图 01 胶囊高
                        .background {
                            if on { Capsule().fill(Color.white.opacity(0.92)) } else { MusicGlassSurface(shape: Capsule()) }
                        }
                        .frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .fixedSize()
    }

    /// 本周 | 本月 | 今年 | 全部（原来的时段菜单改成一条玻璃分段，同样四项）
    private var periodBar: some View {
        HStack(spacing: 0) {
            ForEach(Array(ChartPeriod.allCases.enumerated()), id: \.element.id) { i, p in
                let on: Bool = period == p
                if i > 0 { Rectangle().fill(Color.white.opacity(on || period == ChartPeriod.allCases[i - 1] ? 0 : 0.15)).frame(width: 0.5, height: 14) }
                Button { period = p; expanded = false } label: {
                    // 1.23.287 参考图 01：选中的时段是白底黑字胶囊（原来是粉色玻璃，白字）
                    Text(p.rawValue).font(.system(size: 14, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.black : Color.white.opacity(0.7))
                        .padding(.horizontal, 14).frame(height: 30)
                        .background { if on { Capsule().fill(Color.white.opacity(0.92)) } }
                        .frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        .frame(height: 36)
        .background { MusicGlassSurface(shape: Capsule()) }
        .frame(height: 44)
        .fixedSize()
    }

    @ViewBuilder private func rows(_ list: [ChartEntry]) -> some View {
        if list.count > 3 {
            let shown: Int = full || expanded ? 17 : 3
            let rest = Array(list.dropFirst(3).prefix(shown))
            VStack(spacing: 10) {   // 1.23.287 参考图 01 行卡间距
                ForEach(Array(rest.enumerated()), id: \.element.id) { i, e in
                    row(e, rank: i + 4)
                }
            }
            .padding(.top, 12)
            if !full && list.count > 6 {
                Button { withAnimation { expanded.toggle() } } label: {
                    Text(expanded ? "收起" : "展开前 \(min(20, list.count)) 名")
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(Color.white)
                        .padding(.horizontal, 22).frame(height: 36).musicGlassCapsule()
                        .frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
            }
        }
    }

    private func badge() -> some View {
        // 1.23.287 参考图 01：「新上榜」是灰色小胶囊 + 白字（原来粉色）
        Text("新上榜").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.white.opacity(0.85))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background { Capsule().fill(Color.white.opacity(0.16)) }
    }

    private func row(_ e: ChartEntry, rank: Int) -> some View {
        let round: Bool = kind == .artists
        return HStack(spacing: 12) {
            tap(e) {
                // 1.23.287 参考图 01：行卡高约 56，名次 / 封面 42 / 歌名 16 / 歌手 13 / 次数 14
                HStack(spacing: 11) {
                    Text("\(rank)").font(.system(size: 17, weight: .medium)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85)).frame(width: 24)
                    MusicCover(cover: e.cover, size: 42, corner: round ? 21 : 8, gen: (e.title, e.sub))
                        .musicCoverRim(round ? 21 : 8)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(e.title).font(.system(size: 16, weight: .medium)).lineLimit(1)
                            if e.isNew { badge() }
                        }
                        if !e.sub.isEmpty { Text(e.sub).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55)).lineLimit(1) }
                    }
                    Spacer(minLength: 4)
                    Text("\(e.count) 次").font(.system(size: 14)).monospacedDigit().foregroundStyle(.white.opacity(0.55))
                }
                .contentShape(Rectangle())
            }
            if kind == .songs && !full {
                Button { player.play(e.tracks) } label: { MusicLGCircle(icon: "play.fill", size: 30).frame(width: 40, height: 44) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .musicLGRowCard(false, r: 16)
    }

    /// 歌曲：点了就放；艺术家 / 专辑：进对应页面
    @ViewBuilder private func tap<V: View>(_ e: ChartEntry, @ViewBuilder _ content: () -> V) -> some View {
        if kind != .songs, let r = e.route {
            NavigationLink(value: r) { content() }.buttonStyle(.plain)
        } else {
            Button { player.play(e.tracks) } label: { content() }.buttonStyle(.plain)
        }
    }

    // MARK: 玻璃领奖台（2 1 3；第一名大一号、皇冠，二 / 三名角标；不画假底座文字以外的东西）

    private func podium(_ top: [ChartEntry]) -> some View {
        let order: [Int] = [1, 0, 2].filter { $0 < top.count }
        let k: CGFloat = MusicLG.k(min(w, 520))
        return HStack(alignment: .bottom, spacing: 8 * k) {
            ForEach(order, id: \.self) { i in
                podiumColumn(top[i], rank: i + 1, k: k)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 2)   // 1.23.287 参考图 01：台面几乎铺满内容宽
        .padding(.bottom, 2)
        .background(alignment: .bottom) { podiumStage(k) }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
    }

    // 1.23.287 参考图 01 领奖台：封面缩小（1 号约 82、2/3 号约 67，手机宽），微微后仰，
    // 1 号头顶金皇冠压住封面上沿，2/3 号外上角斜放小号牌（在封面后面露出上半截），
    // 歌名 / 歌手贴在台面前沿，台面下方金 / 银 / 铜名次圆章；台上不显示次数 / 新上榜
    private func podiumColumn(_ e: ChartEntry, rank: Int, k: CGFloat) -> some View {
        let first: Bool = rank == 1
        let side: CGFloat = (first ? 88 : 72) * k
        let round: Bool = kind == .artists
        let corner: CGFloat = round ? side / 2 : (first ? 12 : 10)
        return VStack(spacing: 3) {
            if first {
                ZStack {
                    Image(systemName: "crown.fill").font(.system(size: 30 * k)).foregroundStyle(
                        LinearGradient(colors: [Color(red: 1, green: 0.85, blue: 0.35), Color(red: 0.95, green: 0.62, blue: 0.1)],
                                       startPoint: .top, endPoint: .bottom))
                        .shadow(color: .yellow.opacity(0.6), radius: 8)
                    Text("1").font(.system(size: 12 * k, weight: .heavy)).foregroundStyle(Color.black.opacity(0.75)).offset(y: 3)
                }
                .frame(height: 24 * k)
                .offset(y: 7 * k)
                .zIndex(1)
            }
            tap(e) {
                ZStack(alignment: rank == 2 ? .topLeading : .topTrailing) {
                    if !first { rankTag(rank, k: k) }
                    MusicCover(cover: e.cover, size: side, corner: corner, gen: (e.title, e.sub))
                        .musicCoverRim(corner)
                        .shadow(color: (first ? MusicGlassTone.pink : Color.black).opacity(0.4), radius: first ? 14 : 8, y: 4)
                }
                // 封面微微后仰（上边往后倒），和参考图一样有一点 3D 台面感
                .rotation3DEffect(.degrees(-7), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.45)
            }
            Text(e.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).padding(.top, 5)
            if !e.sub.isEmpty { Text(e.sub).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1) }
            medal(rank, k: k).padding(.top, 6).padding(.bottom, 10 * k)
        }
    }

    /// 二 / 三名封面外上角的斜放小号牌（深色玻璃 + 银 / 铜描边，露出封面上方一截）
    private func rankTag(_ rank: Int, k: CGFloat) -> some View {
        let c: Color = rank == 2 ? Color(white: 0.85) : Color(red: 0.92, green: 0.62, blue: 0.45)
        return Text("\(rank)").font(.system(size: 13 * k, weight: .heavy)).foregroundStyle(Color.white)
            .frame(width: 23 * k, height: 20 * k)
            .background {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(red: 0.16, green: 0.15, blue: 0.24).opacity(0.9))
                    .overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(c.opacity(0.65), lineWidth: 0.8) }
            }
            .rotationEffect(.degrees(rank == 2 ? -8 : 8))
            .offset(x: rank == 2 ? -5 * k : 5 * k, y: -11 * k)
    }

    /// 台面前沿的名次圆章：1 号金色 + 两侧月桂，2 号银、3 号铜
    private func medal(_ rank: Int, k: CGFloat) -> some View {
        let c: Color = rank == 1 ? Color(red: 1, green: 0.78, blue: 0.25)
            : (rank == 2 ? Color(white: 0.88) : Color(red: 0.92, green: 0.62, blue: 0.45))
        return ZStack {
            if rank == 1 {
                HStack(spacing: 20 * k) {
                    Image(systemName: "laurel.leading")
                    Image(systemName: "laurel.trailing")
                }
                .font(.system(size: 15 * k, weight: .semibold))
                .foregroundStyle(c)
                .shadow(color: c.opacity(0.5), radius: 4)
            }
            Text("\(rank)").font(.system(size: 15 * k, weight: .bold)).foregroundStyle(c)
                .frame(width: 30 * k, height: 30 * k)
                .background {
                    Circle().fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.04)],
                                                 startPoint: .top, endPoint: .bottom))
                }
                .overlay { Circle().stroke(c.opacity(rank == 1 ? 0.95 : 0.65), lineWidth: rank == 1 ? 1.4 : 1) }
                .shadow(color: c.opacity(rank == 1 ? 0.45 : 0.2), radius: 5)
        }
        .frame(height: 30 * k)
    }

    /// 玻璃台面（1.23.287 参考图 01）：一整块椭圆台（胶囊形通透玻璃 + 顶部椭圆台面高光），
    /// 中间第一名那段是加高一截的玻璃块；歌名 / 歌手 / 名次章都压在台面前沿上
    private func podiumStage(_ k: CGFloat) -> some View {
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                // 台身：大圆角通透玻璃
                MusicGlassSurface(shape: Capsule(), tint: Color(red: 0.55, green: 0.45, blue: 0.95).opacity(0.10), clear: true)
                    .frame(height: 100 * k)
                // 台面：顶部椭圆高光面（封面像站在台面上）
                Ellipse()
                    .fill(LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.03)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay { Ellipse().stroke(Color.white.opacity(0.28), lineWidth: 0.8) }
                    .frame(height: 36 * k)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 80 * k)   // 椭圆中心压在台身顶边上
                // 中间粉紫光带
                LinearGradient(colors: [MusicGlassTone.pink.opacity(0.0), MusicGlassTone.pink.opacity(0.20), MusicGlassTone.pink.opacity(0.0)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 100 * k)
                    .clipShape(Capsule())
                // 第一名加高块
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16 * k, style: .continuous),
                                  tint: MusicGlassTone.pink.opacity(0.13), clear: true)
                    .frame(width: g.size.width * 0.36, height: 116 * k)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
        }
        .frame(height: 116 * k)
        .allowsHitTesting(false)
    }

    private func entries() -> [ChartEntry] {
        let lib = Dictionary(store.musicTracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var cur: [String: Int] = [:], prev: [String: Int] = [:]
        if let (start, prevStart) = period.window {
            for m in user.playLog {
                if m.at >= start { cur[m.id, default: 0] += 1 } else if m.at >= prevStart { prev[m.id, default: 0] += 1 }
            }
        } else {
            cur = user.plays
        }
        let showNew = period != .all
        switch kind {
        case .songs:
            let prevTop = Set(prev.sorted { $0.value > $1.value }.prefix(20).map(\.key))
            return cur.compactMap { id, n -> ChartEntry? in
                guard let t = lib[id] else { return nil }
                return ChartEntry(id: id, title: t.title, sub: t.artist, cover: t.cover, count: n, seconds: Double(n) * (t.duration ?? 0),
                                  isNew: showNew && !prevTop.contains(id), route: nil, tracks: [t])
            }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.title < $1.title }
            .prefix(20).map { e in
                // 1.23.65：歌曲用专辑封面（单曲自带的图坏了会显示成雪花噪点）
                var e = e
                if let t = e.tracks.first, let c = store.album(t.albumKey)?.cover { e.cover = c }
                return e
            }
        case .artists, .albums:
            func group(_ t: MusicTrack) -> String { kind == .artists ? t.albumArtistName : t.albumKey }
            var counts: [String: (Int, Double, [MusicTrack])] = [:]
            for (id, n) in cur { if let t = lib[id] { let k = group(t); var v = counts[k] ?? (0, 0, []); v.0 += n; v.1 += Double(n) * (t.duration ?? 0); v.2.append(t); counts[k] = v } }
            var pc: [String: Int] = [:]
            for (id, n) in prev { if let t = lib[id] { pc[group(t), default: 0] += n } }
            let prevTop = Set(pc.sorted { $0.value > $1.value }.prefix(20).map(\.key))
            return counts.map { k, v -> ChartEntry in
                let t = v.2[0]
                return ChartEntry(id: k, title: kind == .artists ? t.albumArtistName : (t.album.isEmpty ? "未知专辑" : t.album),
                                  sub: kind == .artists ? "" : t.albumArtistName,
                                  cover: v.2.first { $0.cover != nil }?.cover, count: v.0, seconds: v.1,
                                  isNew: showNew && !prevTop.contains(k),
                                  route: kind == .artists ? .artist(MusicEntity.artistID(t.albumArtistName)) : .album(k), tracks: v.2)
            }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.title < $1.title }
            .prefix(20).map { $0 }
        }
    }
}

/// 1.23.279 听歌排行 › 查看全部（参考图 04）：大标题 + 皇冠、胶囊 + 分段、领奖台、前 20 名行卡
struct MusicChartView: View {
    @ObservedObject private var player = MusicPlayer.shared
    var body: some View {
        ScrollView {
            MusicChartSection(full: true)
                .padding(.horizontal, 16)
                .padding(.bottom, player.current == nil ? 40 : 110)
        }
        .scrollIndicators(.hidden)
        .background(MusicBackdrop())
        .environment(\.colorScheme, .dark)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 最近添加专辑 › 查看全部
struct MusicRecentAlbumsView: View {
    @ObservedObject private var store = MusicStore.shared
    @AppStorage(RecentAlbumSort.key) private var sort: RecentAlbumSort = .added
    /// 1.23.275 iPad 适配：按实际内容宽 + 宽度类别排列数（手机仍一行三张；分屏变窄也回到三张）
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize
    private var cols: [GridItem] { MusicLayout.gridColumns(mWidth, hSize) }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: cols, spacing: 18) {
                ForEach(sort.apply(store.recentAlbums())) { a in
                    NavigationLink(value: MusicZoom.route(a.id, "recentAll")) {
                        VStack(alignment: .leading, spacing: 4) {
                            MusicCover(cover: a.cover, gen: (a.title, a.artist))
                                .musicZoomSource(a.id, row: "recentAll", corner: 8)
                                .musicCoverRim(8)
                            Text(a.title.isEmpty ? "未知专辑" : a.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            Text(a.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .padding(.bottom, 90)
        }
        .navigationTitle("最近添加专辑")
    }
}
