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

    /// 现有的标签按用户的顺序排；没排过的接在后面（默认：第一个类型、电台、其余类型）
    private var keys: [String] {
        var present = kinds.map(\.rawValue)
        present.insert("radio", at: min(1, present.count))
        present.insert("podcast", at: min(2, present.count))
        let saved = orderRaw.split(separator: ",").map(String.init)
        return saved.filter { present.contains($0) } + present.filter { !saved.contains($0) }
    }

    var body: some View {
        let ks = keys
        ScrollView(.horizontal, showsIndicators: false) {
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
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder private func chipFor(_ key: String) -> some View {
        if key == "radio" {
            chip("电台", "dot.radiowaves.left.and.right", on: radio) { podcast = false; radio = true }
        } else if key == "podcast" {
            chip("播客", MusicKind.podcast.icon, on: podcast) { radio = false; podcast = true }
        } else if let k = MusicKind(rawValue: key) {
            chip(k.title, k.icon, on: !radio && !podcast && kind == k) { radio = false; podcast = false; kind = k }
        }
    }

    private func chip(_ title: String, _ icon: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { act() } } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.body.weight(.semibold))
                if on { Text(title).font(.subheadline.weight(.semibold)) }
            }
            .padding(.horizontal, on ? 16 : 14).frame(height: 44)
            .foregroundStyle(on ? Color.white : Color.primary)
            .background(on ? Color.pink.opacity(0.9) : Color.primary.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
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
        background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: r, style: .continuous))
    }
}

/// 音乐主页的内容（在 MusicHomeView 里「主页」标签下）
struct MusicHomeSections: View {
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @State private var flowId: String?
    /// 收藏卡片里的 专辑 / 歌手 / 歌单 / 文件夹：切到音乐页对应的标签
    var openTab: ((Int) -> Void)? = nil
    /// 主页「收藏」卡片里的入口（有 MV 才显示 MV）
    private var entryTiles: [(Int, String, String, String)] {
        var out: [(Int, String, String, String)] = [(0, "专辑", "square.stack.fill", "\(store.albums.count) 张"),
                                                    (1, "歌手", "music.mic", "\(store.artists.count) 位"),
                                                    (2, "歌曲", "music.note", "\(store.musicTracks.count) 首"),
                                                    (4, "歌单", "music.note.list", "\(user.playlists.count) 个")]
        if !store.mvs.isEmpty { out.append((6, "MV", "music.note.tv", "\(store.mvs.count) 个")) }
        out.append((3, "文件夹", "folder.fill", "\(store.folders.count) 个"))
        return out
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
            HStack(spacing: 14) {
                Button { player.play(all, shuffled: true) } label: {
                    Label("随机播放", systemImage: "shuffle").font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 54).background(Color.pink.opacity(0.9), in: Capsule())
                }
                Button { player.play(all) } label: {
                    Label("全部播放", systemImage: "play.fill").font(.headline).foregroundStyle(Color.pink)
                        .frame(maxWidth: .infinity).frame(height: 54).background(Color.primary.opacity(0.08), in: Capsule())
                }
            }
            .buttonStyle(.plain)
            .disabled(all.isEmpty)
            .padding(.top, 18)

            continueSection
            favoritesSection
            MusicRegionRow()
            MusicChartSection()
            artistsSection
            recentAlbumsSection
        }
    }

    /// 轮播：常听的专辑在前，其余按最近添加
    private func flowAlbums() -> [MusicAlbum] {
        let recent = store.recentAlbums()
        let score = recent.map { a in (a, a.tracks.reduce(0) { $0 + (user.plays[$1.id] ?? 0) }) }
        let played = score.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.map(\.0)
        var seen = Set(played.map(\.id))
        var out = Array(played.prefix(10))
        for a in recent where !seen.contains(a.id) && out.count < 20 { out.append(a); seen.insert(a.id) }
        return out
    }

    // MARK: 继续听

    @ViewBuilder private var continueSection: some View {
        let list = Array(user.resolve(user.recent).filter { store.kind(of: $0) == .music }.prefix(12))
        if !list.isEmpty {
            HomeHeader(title: "继续听", route: MusicRoute.recent)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: [GridItem(.fixed(76), spacing: 12), GridItem(.fixed(76), spacing: 12)], spacing: 12) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                        Button { player.play(list, start: i) } label: {
                            HStack(spacing: 12) {
                                MusicCover(cover: t.cover, size: 56, corner: 10)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text("\(i + 1)").foregroundStyle(.secondary).monospacedDigit()
                                        Text(t.title).fontWeight(.semibold).lineLimit(1)
                                            .foregroundStyle(player.current?.id == t.id ? Color.pink : .primary)
                                    }
                                    Text(t.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.pink)
                            }
                            .padding(.horizontal, 10)
                            .frame(width: min(Device.windowSize.width * 0.74, 340), height: 76)
                            .homeCard(18)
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
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 18) {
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
                        ForEach(entryTiles, id: \.0) { t in
                            Button { openTab(t.0) } label: {
                                tile(title: t.1, sub: t.3) {
                                    ZStack {
                                        Color.primary.opacity(0.1)
                                        Image(systemName: t.2).font(.system(size: 32)).foregroundStyle(Color.pink)
                                    }
                                    .frame(width: 92, height: 92)
                                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    ForEach(user.playlists) { p in
                        NavigationLink(value: MusicRoute.playlist(p.id)) {
                            tile(title: p.name, sub: "\(p.tracks.count) 首") {
                                MusicCover(cover: user.resolve(Array(p.tracks.prefix(8))).first { $0.cover != nil }?.cover, size: 92, corner: 18)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
            }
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
                        NavigationLink(value: MusicRoute.artist(a.name)) {
                            VStack(spacing: 6) {
                                MusicCover(cover: a.cover, size: 96, corner: 48)
                                Text(a.name).font(.subheadline.weight(.medium)).lineLimit(1)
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
        let list = Array(store.recentAlbums().prefix(15))
        if !list.isEmpty {
            HomeHeader(title: "最近添加专辑", route: MusicRoute.recentAlbums)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(list) { a in
                        NavigationLink(value: MusicRoute.album(a.id)) {
                            VStack(alignment: .leading, spacing: 4) {
                                MusicCover(cover: a.cover, size: 150, corner: 14, gen: (a.title, a.artist))
                                Text(a.title.isEmpty ? "未知专辑" : a.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text(a.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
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

/// Cover Flow：中间一张正对，两边的斜着叠在一起，下面带倒影；点两边的先转到中间，点中间的进专辑
struct MusicCoverFlow: View {
    var albums: [MusicAlbum]
    @Binding var current: String?

    var body: some View {
        let side: CGFloat = Device.isPad ? 300 : 220
        let w = Device.windowSize.width
        let refl = side * 0.32
        let curIdx = albums.firstIndex { $0.id == current } ?? 0
        ScrollView(.horizontal) {
            LazyHStack(spacing: -side * 0.55) {
                ForEach(Array(albums.enumerated()), id: \.element.id) { i, a in
                    item(a, side: side, refl: refl)
                        .visualEffect { c, proxy in
                            let mid = proxy.frame(in: .scrollView).midX
                            let width = proxy.bounds(of: .scrollView)?.width ?? 0
                            // 以相邻两张的间距为单位：0 = 正中间
                            let d = (mid - width / 2) / (side * 0.45)
                            let k = max(-1, min(1, d))
                            return c
                                .offset(x: k * side * 0.32)
                                .rotation3DEffect(.degrees(Double(-k) * 62), axis: (x: 0, y: 1, z: 0),
                                                  anchor: .center, perspective: 0.45)
                                .scaleEffect(1 - abs(k) * 0.12)
                        }
                        .zIndex(-Double(abs(i - curIdx)))
                        .id(a.id)
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, max(16, (w - side) / 2), for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $current)
        .scrollIndicators(.hidden)
        .frame(height: side + refl + 24)
        .onAppear { if current == nil { current = albums.first?.id } }
    }

    @ViewBuilder private func item(_ a: MusicAlbum, side: CGFloat, refl: CGFloat) -> some View {
        let art = VStack(spacing: 2) {
            MusicCover(cover: a.cover, size: side, corner: 6, gen: (a.title, a.artist))
            // 倒影
            MusicCover(cover: a.cover, size: side, corner: 6, gen: (a.title, a.artist))
                .scaleEffect(x: 1, y: -1)
                .frame(width: side, height: refl, alignment: .top)
                .clipped()
                .mask(LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                .allowsHitTesting(false)
        }
        if a.id == current {
            NavigationLink(value: MusicRoute.album(a.id)) { art }
                .buttonStyle(.plain)
                .lockedContextMenu { MusicAlbumMenu(album: a) }
        } else {
            Button { withAnimation(.easeInOut(duration: 0.35)) { current = a.id } } label: { art }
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
                Text("这段时间还没有播放记录。").font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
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
                    tap(e) { MusicCover(cover: e.cover, size: size, corner: kind == .artists ? size / 2 : 16) }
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
            .prefix(20).map { $0 }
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
                                  route: kind == .artists ? .artist(t.albumArtistName) : .album(k), tracks: v.2)
            }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.title < $1.title }
            .prefix(20).map { $0 }
        }
    }
}

/// 最近添加专辑 › 查看全部
struct MusicRecentAlbumsView: View {
    @ObservedObject private var store = MusicStore.shared
    private let cols = [GridItem(.adaptive(minimum: Device.isPad ? 170 : 150), spacing: 16)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: cols, spacing: 18) {
                ForEach(store.recentAlbums()) { a in
                    NavigationLink(value: MusicRoute.album(a.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            MusicCover(cover: a.cover, gen: (a.title, a.artist))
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
