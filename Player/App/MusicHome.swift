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
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title2.bold())
            Spacer()
            if let route {
                NavigationLink(value: route) {
                    HStack(spacing: 4) { Text("查看全部"); Image(systemName: "chevron.right").font(.caption.weight(.semibold)) }
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 26).padding(.bottom, 10)
    }
}

private extension View {
    func homeCard(_ r: CGFloat = 20) -> some View {
        glassCard(r)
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
struct MusicHomeSections: View {
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @State private var flowId: String?
    @State private var tint: UIColor?
    @AppStorage(RecentAlbumSort.key) private var recentSort: RecentAlbumSort = .added
    /// 收藏卡片里的 专辑 / 歌手 / 歌单 / 文件夹：切到音乐页对应的标签
    var openTab: ((Int) -> Void)? = nil
    private var accent: MusicAccent { MusicAccent.from(tint) }
    /// 主页「收藏」卡片：两行入口（1.23.65 用户指定顺序），没有内容的也显示，点进去是空状态
    private var entryRows: [[(Int, String, String, String)]] {
        [[(1, "歌手", "music.mic", "\(store.artists.count) 位"),
          (2, "歌曲", "music.note", "\(store.musicTracks.count) 首"),
          (0, "专辑", "square.stack.fill", "\(store.albums.count) 张")],
         [(6, "MV", "music.note.tv", "\(store.mvs.count) 个"),
          (4, "歌单", "music.note.list", "\(user.playlists.count) 个"),
          (3, "文件夹", "folder.fill", "\(MusicStore.allFolders.count) 个")]]
    }

    var body: some View {
        let all = store.musicTracks
        let flow = flowAlbums()
        VStack(alignment: .leading, spacing: 0) {
            if !flow.isEmpty {
                MusicCoverFlow(albums: flow, current: $flowId).padding(.horizontal, -16)
                let cur = flow.first { $0.id == flowId } ?? flow[0]
                VStack(spacing: 4) {
                    Text(cur.title.isEmpty ? "未知专辑" : cur.title).font(.headline).lineLimit(1)
                    Text(cur.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
                .animation(nil, value: flowId)
            }
            // 1.23.65：胶囊小一号，颜色跟当前封面
            HStack(spacing: 12) {
                Button { player.play(all, shuffled: true) } label: {
                    Label("随机播放", systemImage: "shuffle").font(.subheadline.weight(.semibold)).foregroundStyle(accent.onFill)
                        .frame(maxWidth: .infinity).frame(height: 42).background(accent.fill, in: Capsule())
                }
                Button { player.play(all) } label: {
                    Label("全部播放", systemImage: "play.fill").font(.subheadline.weight(.semibold)).foregroundStyle(accent.fill)
                        .frame(maxWidth: .infinity).frame(height: 42).background(accent.fill.opacity(0.18), in: Capsule())
                }
            }
            .buttonStyle(.plain)
            .disabled(all.isEmpty)
            .padding(.top, 14)
            .animation(.easeInOut(duration: 0.3), value: tint)
            .task(id: (flow.first { $0.id == flowId } ?? flow.first)?.cover) {
                tint = await CoverTint.color((flow.first { $0.id == flowId } ?? flow.first)?.cover)
            }

            continueSection
            favoritesSection
            MusicChartSection()
            artistsSection
            recentAlbumsSection
            MusicRegionRow()      // 1.23.69 用户：地区放到最最最下面
        }
    }

    /// 轮播：常听的专辑在前，其余按最近添加
    private func flowAlbums() -> [MusicAlbum] {
        // 1.23.134：每次打开随机 20 张（同一次运行内顺序不变）
        Array(LaunchShuffle.shuffled(store.albums.sorted { $0.id < $1.id }, salt: 2).prefix(20))
    }

    // MARK: 继续听

    @ViewBuilder private var continueSection: some View {
        let list = Array(user.resolve(user.recent).filter { store.kind(of: $0) == .music }.prefix(12))
        if !list.isEmpty {
            HomeHeader(title: "继续听", route: MusicRoute.recent)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: [GridItem(.fixed(60), spacing: 10), GridItem(.fixed(60), spacing: 10)], spacing: 10) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                        Button { player.play(list, start: i) } label: {
                            HStack(spacing: 10) {
                                MusicCover(cover: t.cover, size: 44, corner: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) {
                                        Text("\(i + 1)").foregroundStyle(.secondary).monospacedDigit()
                                        Text(t.title).fontWeight(.semibold).lineLimit(1)
                                            .foregroundStyle(player.current?.id == t.id ? accent.fill : .primary)
                                    }
                                    .font(.subheadline)
                                    Text(t.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "play.circle.fill").font(.title3).foregroundStyle(accent.fill)
                            }
                            .padding(.horizontal, 8)
                            .frame(width: min(Device.windowSize.width * 0.70, 320), height: 60)
                            .homeCard(14)
                        }
                        .buttonStyle(.plain)
                        .lockedContextMenu { TrackMenu(tracks: [t]) }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
        }
    }

    // MARK: 收藏

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HomeHeader(title: "收藏", route: MusicRoute.favorites)
            HStack(alignment: .top, spacing: 14) {
                NavigationLink(value: MusicRoute.favorites) {
                    tile(title: "我喜欢的", sub: "\(user.favorites.count) 首") {
                        ZStack {
                            LinearGradient(colors: [Color.pink, Color.purple.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            Image(systemName: "heart.fill").font(.system(size: 34)).foregroundStyle(.white)
                        }
                        .frame(width: 92, height: 92)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
                .buttonStyle(.plain)
                if let openTab {
                    VStack(spacing: 8) {
                        ForEach(0..<entryRows.count, id: \.self) { r in
                            HStack(spacing: 8) {
                                ForEach(entryRows[r], id: \.0) { e in
                                    Button { openTab(e.0) } label: {
                                        VStack(spacing: 3) {
                                            Image(systemName: e.2).font(.system(size: 17)).foregroundStyle(accent.fill)
                                            Text(e.1).font(.caption.weight(.semibold)).lineLimit(1)
                                            Text(e.3).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity).frame(height: 62)
                                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .padding(14)
            .homeCard(24)
        }
    }

    private func tile<V: View>(title: String, sub: String, @ViewBuilder art: () -> V) -> some View {
        VStack(spacing: 6) {
            art()
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(sub).font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: 100)
    }

    // MARK: 常听艺术家

    @ViewBuilder private var artistsSection: some View {
        let top = topArtists()
        if !top.isEmpty {
            HomeHeader(title: "常听艺术家", route: Optional<MusicRoute>.none)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(top, id: \.name) { a in
                        NavigationLink(value: MusicZoom.artistRoute(a.name, "home")) {
                            VStack(spacing: 6) {
                                MusicCover(cover: a.cover, size: 96, corner: 48)
                                    .musicArtistZoomSource(a.name, row: "home")     // 1.23.252 补 头像 → 歌手页 zoom
                                Text(ArtistAlias.display(a.name)).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text("\(a.plays) 次").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(width: 100)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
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

    // MARK: 最近添加专辑

    @ViewBuilder private var recentAlbumsSection: some View {
        let list = recentSort.apply(Array(store.recentAlbums().prefix(15)))
        if !list.isEmpty {
            // 1.23.65：标题旁排序 + 整列播放，卡片下显示曲数
            HStack(alignment: .center, spacing: 10) {
                Text("最近添加专辑").font(.title2.bold()).lineLimit(1)
                LockedMenu {
                    Picker("排序", selection: $recentSort) { ForEach(RecentAlbumSort.allCases) { Text($0.rawValue).tag($0) } }
                } label: {
                    HStack(spacing: 3) { Text(recentSort.rawValue); Image(systemName: "chevron.up.chevron.down").font(.caption2) }
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 10).frame(height: 28).background(Color.primary.opacity(0.07), in: Capsule())
                }
                Spacer(minLength: 4)
                Button { player.play(list.flatMap(\.tracks)) } label: {
                    Image(systemName: "play.fill").font(.caption.weight(.bold)).foregroundStyle(accent.onFill)
                        .frame(width: 30, height: 30).background(accent.fill, in: Circle())
                }
                .buttonStyle(.plain)
                NavigationLink(value: MusicRoute.recentAlbums) {
                    Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 26).padding(.bottom, 10)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(list) { a in
                        NavigationLink(value: MusicZoom.route(a.id, "recent")) {
                            VStack(alignment: .leading, spacing: 3) {
                                MusicCover(cover: a.cover, size: 150, corner: 14, gen: (a.title, a.artist))
                                    .musicZoomSource(a.id, row: "recent", corner: 14)     // 1.23.252 封面 → 专辑页 zoom
                                Text(a.title.isEmpty ? "未知专辑" : a.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text(a.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Text("\(a.tracks.count) 首").font(.caption2).foregroundStyle(.tertiary)
                            }
                            .frame(width: 150)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
        }
    }
}

/// 1.23.208 Cover Flow（Stand-alone，用户要求）：不再借 ScrollView，自己按「当前位置」排版 + 拖动手势 + 弹簧吸附，
/// 停下一定是整数位置 → 中间那张永远正对。中间平放，两边转 60° 紧紧叠在一起，下面带倒影；点两边的转到中间，点中间的进专辑。
struct MusicCoverFlow: View {
    var albums: [MusicAlbum]
    @Binding var current: String?
    @State private var pos: CGFloat = 0        // 停下时的整数位置
    @State private var drag: CGFloat = 0       // 拖动中的偏移（单位：张）
    /// 1.23.273 手指按着轮播：横拖时暂停音乐页外层左右翻页
    @GestureState private var touching = false

    var body: some View {
        let side: CGFloat = Device.isPad ? 300 : 220
        let refl = side * 0.32
        let unit = side * 0.45                     // 手指移动多少 pt 算一张
        let p = pos + drag
        GeometryReader { geo in
            let cx = geo.size.width / 2
            ZStack {
                ForEach(Array(albums.enumerated()), id: \.element.id) { i, a in
                    let d = CGFloat(i) - p
                    if abs(d) < 7 {
                        let s: CGFloat = d < 0 ? -1 : 1
                        let a1 = min(abs(d), 1)
                        let x = abs(d) <= 1 ? d * side * 0.62 : s * (side * 0.62 + (abs(d) - 1) * side * 0.2)
                        item(a, idx: i, side: side, refl: refl)
                            .rotation3DEffect(.degrees(Double(-s * a1 * 60)), axis: (x: 0, y: 1, z: 0), anchor: .center, perspective: 0.45)
                            .scaleEffect(1 - a1 * 0.12)
                            .opacity(1 - max(0, abs(d) - 3) * 0.3)
                            .position(x: cx + x, y: (side + refl) / 2 + 8)
                            .zIndex(-Double(abs(d)))
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 12)
                    .updating($touching) { _, state, _ in state = true }
                    .onChanged { v in
                        guard abs(v.translation.width) > abs(v.translation.height) || drag != 0 else { return }
                        MusicPagerGate.shared.set(true)
                        drag = -v.translation.width / unit
                    }
                    .onEnded { v in
                        MusicPagerGate.shared.set(false)
                        guard drag != 0 else { return }
                        let t = (pos - v.predictedEndTranslation.width / unit).rounded()
                        go(to: Int(t), animated: true)
                    }
            )
        }
        .frame(height: side + refl + 24)
        .onChange(of: touching) { _, t in if !t { MusicPagerGate.shared.set(false) } }
        .onDisappear { MusicPagerGate.shared.set(false) }
        .onAppear {
            if current == nil { current = albums.first?.id }
            pos = CGFloat(albums.firstIndex { $0.id == current } ?? 0)
        }
        .onChange(of: current) { _, id in
            if drag == 0, let i = albums.firstIndex(where: { $0.id == id }), CGFloat(i) != pos {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { pos = CGFloat(i) }
            }
        }
    }

    private func go(to i: Int, animated: Bool) {
        guard !albums.isEmpty else { return }
        let k = min(max(0, i), albums.count - 1)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { pos = CGFloat(k); drag = 0 }
        current = albums[k].id
    }

    @ViewBuilder private func item(_ a: MusicAlbum, idx: Int, side: CGFloat, refl: CGFloat) -> some View {
        let art = VStack(spacing: 2) {
            MusicCover(cover: a.cover, size: side, corner: 6, gen: (a.title, a.artist))
                .musicZoomSource(a.id, row: "flow", corner: 6)     // 1.23.252 只有封面本身（不含倒影）是 zoom 来源
            // 倒影
            MusicCover(cover: a.cover, size: side, corner: 6, gen: (a.title, a.artist))
                .scaleEffect(x: 1, y: -1)
                .frame(width: side, height: refl, alignment: .top)
                .clipped()
                .mask(LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                .allowsHitTesting(false)
        }
        if a.id == current {
            NavigationLink(value: MusicZoom.route(a.id, "flow")) { art }
                .buttonStyle(.plain)
                .lockedContextMenu { MusicAlbumMenu(album: a) }
        } else {
            Button { go(to: idx, animated: true) } label: { art }
                .buttonStyle(.plain)
        }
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

struct MusicChartSection: View {
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var period: ChartPeriod = .week
    @State private var kind: ChartKind = .songs
    @State private var expanded = false

    var body: some View {
        let list = entries()
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text("听歌排行").font(.title2.bold())
                Spacer()
                LockedMenu {
                    Picker("", selection: $period) { ForEach(ChartPeriod.allCases) { Text($0.rawValue).tag($0) } }
                } label: {
                    HStack(spacing: 4) { Text(period.rawValue); Image(systemName: "chevron.up.chevron.down").font(.caption) }
                        .font(.subheadline).foregroundStyle(.secondary)
                        .padding(.horizontal, 14).frame(height: 36).background(Color.primary.opacity(0.07), in: Capsule())
                }
            }
            .padding(.top, 26)
            HStack(spacing: 10) {
                ForEach(ChartKind.allCases) { k in
                    Button { kind = k; expanded = false } label: {
                        Text(k.rawValue).font(.subheadline.weight(kind == k ? .semibold : .regular))
                            .foregroundStyle(kind == k ? Color.primary : Color.secondary)
                            .padding(.horizontal, 16).frame(height: 38)
                            .background(Color.primary.opacity(kind == k ? 0.14 : 0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 14)
            if list.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 30)).foregroundStyle(.tertiary)
                    Text("\(period.rawValue)还没有播放记录").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    Text("听过的歌会按次数排在这里").font(.caption).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 28)
                .homeCard(22).padding(.top, 14)
            } else {
                podium(Array(list.prefix(3))).padding(.top, 20)
                if list.count > 3 {
                    let rest = Array(list.dropFirst(3).prefix(expanded ? 17 : 2))
                    let top = Double(list[0].count)
                    VStack(spacing: 0) {
                        ForEach(Array(rest.enumerated()), id: \.element.id) { i, e in
                            row(e, rank: i + 4, maxCount: top)
                            Divider().padding(.leading, 16)
                        }
                        if list.count > 5 {
                            Button { withAnimation { expanded.toggle() } } label: {
                                Label(expanded ? "收起" : "展开前 \(min(20, list.count)) 名", systemImage: expanded ? "chevron.up" : "chevron.down")
                                    .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity).frame(height: 48)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .homeCard(22)
                    .padding(.top, 12)
                }
                Text("根据本机的播放记录统计。").font(.caption).foregroundStyle(.tertiary).padding(.top, 8)
            }
        }
    }

    private func podium(_ top: [ChartEntry]) -> some View {
        // 2 1 3 的顺序
        let order = [1, 0, 2].filter { $0 < top.count }
        return HStack(alignment: .bottom, spacing: 10) {
            ForEach(order, id: \.self) { i in
                let e = top[i]
                let size: CGFloat = i == 0 ? 118 : 92
                VStack(spacing: 4) {
                    if i == 0 { Image(systemName: "crown.fill").foregroundStyle(.yellow) }
                    tap(e) { MusicCover(cover: e.cover, size: size, corner: kind == .artists ? size / 2 : 16, gen: (e.title, e.sub)) }
                    Text(e.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if !e.sub.isEmpty { Text(e.sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    HStack(spacing: 4) {
                        if e.isNew { badge }
                        Text("\(e.count) 次").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("\(i + 1)").font(.system(size: i == 0 ? 34 : 26, weight: .heavy))
                        .frame(maxWidth: .infinity).frame(height: i == 0 ? 72 : i == 1 ? 52 : 40)
                        .background(LinearGradient(colors: [Color.pink.opacity(0.28), Color.pink.opacity(0.08)], startPoint: .top, endPoint: .bottom),
                                    in: UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14))
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var badge: some View {
        Text("新上榜").font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.primary.opacity(0.1), in: Capsule())
    }

    private func row(_ e: ChartEntry, rank: Int, maxCount: Double) -> some View {
        tap(e) {
            HStack(spacing: 12) {
                VStack(spacing: 3) {
                    Text("\(rank)").font(.headline).foregroundStyle(.secondary)
                    if e.isNew { badge }
                }
                .frame(width: 48)
                MusicCover(cover: e.cover, size: 52, corner: kind == .artists ? 26 : 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(e.title).fontWeight(.semibold).lineLimit(1)
                    if !e.sub.isEmpty { Text(e.sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    GeometryReader { g in
                        Capsule().fill(Color.pink.opacity(0.7)).frame(width: max(6, g.size.width * Double(e.count) / max(maxCount, 1)), height: 4)
                    }
                    .frame(height: 4)
                }
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(e.count) 次").font(.subheadline.weight(.semibold))
                    if let m = MusicMeta.minutes(e.seconds) { Text(m).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
    }

    /// 歌曲：点了就放；艺术家 / 专辑：进对应页面
    @ViewBuilder private func tap<V: View>(_ e: ChartEntry, @ViewBuilder _ content: () -> V) -> some View {
        if kind != .songs, let r = e.route {
            NavigationLink(value: r) { content() }.buttonStyle(.plain)
        } else {
            Button { player.play(e.tracks) } label: { content() }.buttonStyle(.plain)
        }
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

/// 最近添加专辑 › 查看全部
struct MusicRecentAlbumsView: View {
    @ObservedObject private var store = MusicStore.shared
    @AppStorage(RecentAlbumSort.key) private var sort: RecentAlbumSort = .added
    private let cols = Device.isPad ? [GridItem(.adaptive(minimum: 150), spacing: 16)] : Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: cols, spacing: 18) {
                ForEach(sort.apply(store.recentAlbums())) { a in
                    NavigationLink(value: MusicZoom.route(a.id, "recentAll")) {
                        VStack(alignment: .leading, spacing: 4) {
                            MusicCover(cover: a.cover, gen: (a.title, a.artist))
                                .musicZoomSource(a.id, row: "recentAll", corner: 8)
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
