import SwiftUI

// MARK: - 音乐页里点右下角搜索：只搜音乐库（歌曲、专辑、歌手、有声书 / 播客 / 环境音）

struct MusicSearchView: View {
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var bookStore = MusicStore.books      // 1.23.188 搜有声书
    @ObservedObject private var player = MusicPlayer.shared
    @State private var q = ""
    @State private var songs: [MusicTrack] = []
    @State private var albums: [MusicAlbum] = []
    @State private var artists: [MusicArtist] = []
    @State private var books: [(kind: MusicKind, album: MusicAlbum)] = []
    @State private var mvs: [MusicTrack] = []
    @State private var task: Task<Void, Never>?
    @State private var idleCache = MusicDerivedCache<(hot: [MusicArtist], recent: [MusicAlbum], mvs: [MusicTrack])>()
    @Namespace private var zoomNS      // 1.23.252 专辑封面 ↔ 专辑页 zoom 转场
    @State private var navPath = NavigationPath()      // 1.23.252 补 播放页「前往」可以推入

    private func run() {
        task?.cancel()
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { songs = []; albums = []; artists = []; books = []; mvs = []; return }
        task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            let m: (String) -> Bool = { store.matches($0, t) }
            // 1.23.132 精确搜索（用户）：先认歌手（主名 / 别名 / 中文名都算），完全同名的排最前；
            // 结果依次为 歌手 → 热门歌曲（这位歌手的歌按播放次数）→ 专辑 → MV，其他人的同名歌放在后面
            let key = ArtistAlias.norm(t)
            // 歌手别名表只算一遍（原来排序比较器里反复算 names/display）
            let allArtists = store.artists
            let nameMap: [String: [String]] = Dictionary(allArtists.map {
                ($0.name, [$0.name, ArtistAlias.display($0.name)] + Array(ArtistAlias.shared.names(of: $0.name)))
            }, uniquingKeysWith: { a, _ in a })
            func names(_ a: MusicArtist) -> [String] { nameMap[a.name] ?? [a.name] }
            func isExact(_ a: MusicArtist) -> Bool { names(a).contains { ArtistAlias.norm($0) == key } }
            let ar = allArtists.filter { a in names(a).contains { m($0) } }
                .sorted { x, y in
                    let ex = isExact(x), ey = isExact(y)
                    return ex != ey ? ex : x.albums.count > y.albums.count
                }
            let exact = ar.filter(isExact)
            let main = exact.isEmpty ? Array(ar.prefix(1)) : exact
            let mainAlbums = main.flatMap(\.albums)
            let mainIds = Set(mainAlbums.flatMap { $0.tracks.map(\.id) })
            let hot = mainAlbums.flatMap(\.tracks).filter { !$0.file.isVideo }
                .sorted { (user.plays[$0.id] ?? 0) != (user.plays[$1.id] ?? 0) ? (user.plays[$0.id] ?? 0) > (user.plays[$1.id] ?? 0) : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            if Task.isCancelled { return }
            let other = store.musicTracks.filter { !mainIds.contains($0.id) && (m($0.title) || m($0.album) || m($0.artist)) }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            let s = hot + other
            let mainAlbumIds = Set(mainAlbums.map(\.id))
            let a = mainAlbums.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                + store.albums.filter { !mainAlbumIds.contains($0.id) && (m($0.title) || m($0.artist)) }
            // 973 MV 按歌名/歌手也能搜到：原只给主歌手的 MV，搜 MV 歌名无结果
            var mvSeen973 = Set<String>()
            mvs = Array((main.flatMap { store.mvs(artist: $0.name) }
                + store.mvs.filter { m($0.title) || m($0.artist) }
                    .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
                .filter { mvSeen973.insert($0.id).inserted }.prefix(30))
            var b: [(kind: MusicKind, album: MusicAlbum)] = []
            for k in MusicKind.allCases where k != .music {
                for x in store.books(k) where m(x.title) || m(x.artist) { b.append((k, x)) }
            }
            if Task.isCancelled { return }
            songs = Array(s.prefix(300)); albums = Array(a.prefix(60)); artists = Array(ar.prefix(60)); books = Array(b.prefix(60))
        }
    }

    @ObservedObject private var user = MusicUserData.shared
    private func plays(_ a: MusicArtist) -> Int {
        var n = 0
        for al in a.albums { for t in al.tracks { n += user.plays[t.id] ?? 0 } }
        return n
    }
    private func hotArtists() -> [MusicArtist] {
        let scored: [(MusicArtist, Int)] = store.artists.map { ($0, plays($0)) }
        let sorted = scored.sorted { (x: (MusicArtist, Int), y: (MusicArtist, Int)) -> Bool in
            x.1 != y.1 ? x.1 > y.1 : x.0.albums.count > y.0.albums.count
        }
        return sorted.prefix(15).map { $0.0 }
    }
    private func latest(_ a: MusicAlbum) -> Date { a.tracks.compactMap(\.added).max() ?? .distantPast }
    private func recentAlbums() -> [MusicAlbum] {
        let keyed: [(MusicAlbum, Date)] = store.albums.map { ($0, latest($0)) }
        return keyed.sorted { $0.1 > $1.1 }.prefix(15).map { $0.0 }
    }
    /// 1.23.86 空搜索页：热门歌手（播放次数，其次专辑数）+ 最近添加专辑，横向大图
    /// 1.23.149 空搜索页：热门歌手 → 最近添加 → MV，一屏内全部看得到（用户 IMG_5169：不可以下滑才看得到）。
    /// 可用高度 ≈ 屏高 − 状态栏/大标题/搜索框 − 迷你播放条/底栏，按基准尺寸算缩放 k（≤1），小屏自动缩小。
    private var idleScale: CGFloat {
        let h = Device.windowSize.height
        let avail = h - 372
        // 1.23.558 热门歌手海报放大（外径 58→104），热行增高约 46 计入预算，小屏 k 相应收小保一屏
        let need: CGFloat = 3 * 24 + 130 + 120 + 122 + 2 * 12 + 8
        return max(0.5, min(0.88, avail / need))
    }

    @ViewBuilder private var idle: some View {
        // 空搜索页三块原来每次 body 全曲库扫；按曲库+播放次数指纹缓存
        let idleData = idleCache.get(MusicLibKey.mix([MusicLibKey.tracks(store.musicTracks),
                                                      MusicLibKey.tracks(store.mvs),
                                                      user.plays.count, user.playLog.count])) {   // 935 key 去 plays 全表求和
            (hot: hotArtists(), recent: recentAlbums(),
             mvs: Array(store.mvs.sorted { ($0.added ?? .distantPast) > ($1.added ?? .distantPast) }.prefix(20)))   // 973 空搜索 MV 按最近添加，不按扫描顺序
        }
        let hot = idleData.hot
        let recent = idleData.recent
        let mvList = idleData.mvs
        let k = idleScale
        // 1.23.558 热门歌手海报外径 66k（440 屏约 58）放大到 104（440 屏一排露出约 3.5 个横滚），
        // 厚玻璃环在 MusicHomeArtistAvatar 内按外径 12% 同比例；小屏随 k 等比收小。最近添加/MV 尺寸不变
        let av = 104 * min(1, k / 0.88), al = 92 * k, mw = 146 * k
        VStack(alignment: .leading, spacing: 12 * k) {
            if !hot.isEmpty {
                VStack(alignment: .leading, spacing: 6 * k) {
                    Text("热门歌手").font(.system(size: 16.5, weight: .bold)).foregroundStyle(SourceInk759.primary).padding(.horizontal, 20)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14 * k) {
                            ForEach(hot) { a in
                                NavigationLink(value: MusicZoom.artistRoute(a.name, "searchHot")) {
                                    VStack(spacing: 4) {
                                        MusicHomeArtistAvatar(name: a.name, candidates: MusicHomeArtistAvatar.candidateCovers(for: a), side: av - 8)   // 1.23.306 多级兜底，不登记 zoom 防空圆
                                        Text(ArtistAlias.display(a.name)).font(.system(size: 12, weight: .medium)).foregroundStyle(SourceInk759.primary).lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.75).multilineTextAlignment(.center).frame(width: av + 8)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 20)
                    }
                }
            }
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 6 * k) {
                    Text("最近添加").font(.system(size: 16.5, weight: .bold)).foregroundStyle(SourceInk759.primary).padding(.horizontal, 20)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12 * k) {
                            ForEach(recent) { a in
                                NavigationLink(value: MusicZoom.route(a.id, "searchRecent")) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        MusicCover(cover: a.cover, size: al, corner: 10, gen: (a.title, a.artist))
                                            .musicZoomSource(a.id, row: "searchRecent", corner: 10)
                                            .musicCoverRim(10)
                                        AlbumTitle886(rawTitle: a.title, size: 12, weight: .medium, tint: SourceInk759.primary, badgeTint: SourceInk759.secondary, minScale: 0.75)   // 886
                                        Text(ArtistAlias.display(a.artist)).font(.system(size: 11)).foregroundStyle(SourceInk759.secondary).lineLimit(1).minimumScaleFactor(0.75)
                                    }.frame(width: al, alignment: .leading)
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 20)
                    }
                }
            }
            if !mvList.isEmpty {
                VStack(alignment: .leading, spacing: 6 * k) {
                    Text("MV").font(.system(size: 16.5, weight: .bold)).foregroundStyle(SourceInk759.primary).padding(.horizontal, 20)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12 * k) {
                            ForEach(mvList) { MusicMVTile(mv: $0, queue914: mvList).frame(width: mw) }
                        }.padding(.horizontal, 20)
                    }
                }
            }
        }
        .padding(.top, 2).padding(.bottom, 6)
    }

    // MARK: 1.23.279 参考图 05：白色玻璃搜索框 + 取消、全部 / 歌曲 / 专辑 / 歌手 / 歌单 胶囊、每条结果一张行卡（静态面）

    @State private var filter = "全部"
    @FocusState private var focused: Bool

    private var trimmed: String { q.trimmingCharacters(in: .whitespaces) }
    private var playlistHits: [MusicPlaylist] {
        let t = trimmed
        guard !t.isEmpty else { return [] }
        return user.playlists.filter { store.matches($0.name, t) }
    }
    private func shows(_ k: String) -> Bool { filter == "全部" || filter == k }

    var body: some View {
        NavigationStack(path: $navPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    searchField
                    if trimmed.isEmpty {
                        idle.padding(.horizontal, -16).padding(.top, 14)
                    } else {
                        chipRow781
                            .padding(.top, 12)
                        results
                    }
                }
                .padding(.horizontal, 16)
                // 889 搜索 iPad 限宽 820 居中（旧版不限宽，搜索框/行卡拉满整屏；
                // 横滑排的 -16 出血在限宽内照常；手机宽 <820 不变）
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 120)
            }
            .scrollDismissesKeyboard(.immediately)
            .scrollIndicators(.hidden)
            .whitePage758()   // 781 音乐搜索白底深字（纯白+浅色+isWhitePage758标记+字号锁定）
            .navigationTitle("搜索")
            .navigationBarBackButtonHidden(true)   // 518 搜索页无返回键，左缘右滑回上一页
            .onChange(of: q) { _, _ in run() }
            // 781 推入页自己标白底；先清标记，免得有声书详情（MusicBookView 深色）菜单被搜索页白标记带成白底
            .navigationDestination(for: MusicRoute.self) { MusicRouteView(route: $0).environment(\.isWhitePage758, false) }
            .modifier(MusicNavMark())
            .modifier(SearchSwipeGate935())   // 935 iPad 分屏窄窗不挂右滑返回（与分屏拖拽/另一窗手势打架），取消钮仍可退出
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        }
        .environment(\.detailZoomNS, zoomNS)
        .modifier(MusicStackRoot(id: "search", path: $navPath))      // 1.23.252 补 播放页「前往」推到这个栈
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).foregroundStyle(SourceInk759.secondary)
                TextField("歌名、歌手、专辑", text: $q).tint(.textSelection833)
                    .font(.system(size: 14))
                    .foregroundStyle(SourceInk759.primary)
                    .tint(SourceInk759.primary)   // 781 白底光标深色
                    .focused($focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !q.isEmpty {
                    Button { q = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(SourceInk759.tertiary)
                            .frame(width: 34, height: 40).contentShape(Rectangle()).hit44(2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除").hit44(4)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)   // 1.23.303 搜索框高约屏宽 11%
            .background {
                // 781 白底搜索框浅灰实底（原白玻璃在白底上看不见），聚焦略深一档，尺寸不变
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.black.opacity(focused ? 0.08 : 0.05))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(SourceInk759.cardLine, lineWidth: 0.5))
            }
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            // 818 取消恒显（800 口径取消=返回）：空词收键盘后不再随 focused 消失
            Button {
                // 800 同电台：取消退出搜索回上一页，不只清词收键盘
                q = ""; focused = false
                NotificationCenter.default.post(name: .harkSearchSwipeBack518, object: nil)
            } label: {
                Text("取消").font(.system(size: 14)).foregroundStyle(SourceInk759.primary).frame(height: 40).hit44(2)
            }
            .buttonStyle(.plain)
        }
        .animation(.easeInOut(duration: 0.2), value: focused)
        .padding(.top, 4)
    }

    @ViewBuilder private var results: some View {
        let none: Bool = songs.isEmpty && albums.isEmpty && artists.isEmpty && books.isEmpty && mvs.isEmpty && playlistHits.isEmpty
        if none {
            Text("音乐库里没有找到「\(q)」").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 24)
        }
        if shows("歌手") && !artists.isEmpty {
            resultHeader("歌手")
            VStack(spacing: 8) {
                ForEach(filter == "歌手" ? artists : Array(artists.prefix(5))) { a in artistCard(a) }
            }
        }
        if shows("歌曲") && !songs.isEmpty {
            resultHeader(artists.isEmpty ? (songs.count >= 300 ? "歌曲（前 300 首）" : "歌曲") : "热门歌曲")
            LazyVStack(spacing: 8) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, t in
                    trackCard781(t) { player.play(songs, start: i) }
                }
            }
        }
        if shows("专辑") && !albums.isEmpty {
            resultHeader("专辑")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(albums) { a in albumTile(a) }
                }
                .padding(.horizontal, 16).padding(.vertical, 4)
            }
            .padding(.horizontal, -16)
        }
        if filter == "全部" && !mvs.isEmpty {
            resultHeader("MV")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(mvs) { MusicMVTile(mv: $0, showArtist: false, queue914: mvs).frame(width: 212) }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
        }
        if shows("歌单") && !playlistHits.isEmpty {
            resultHeader("歌单")
            VStack(spacing: 8) {
                ForEach(playlistHits) { p in
                    NavigationLink(value: MusicRoute.playlist(p.id)) {
                        rowCard(icon: "music.note.list", title: p.name, sub: "\(p.tracks.count) 首")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if filter == "全部" && !books.isEmpty {
            resultHeader("有声书 · 播客 · 环境音")
            VStack(spacing: 8) {
                ForEach(books, id: \.album.id) { b in
                    NavigationLink(value: MusicRoute.book(b.album.id)) {
                        HStack(spacing: 12) {
                            MusicCover(cover: b.album.cover, size: MusicLG.rowCover, corner: 9).musicCoverRim(9)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(b.album.title.isEmpty ? "未命名" : b.album.title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(SourceInk759.primary).lineLimit(1).minimumScaleFactor(0.75)
                                Text(b.kind.title).font(.system(size: 12)).foregroundStyle(SourceInk759.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(SourceInk759.tertiary)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4).frame(minHeight: MusicLG.rowHeight)
                        .contentShape(Rectangle())
                        .card781(16)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func resultHeader(_ t: String) -> some View {
        Text(t).font(.system(size: 16.5, weight: .bold)).foregroundStyle(SourceInk759.primary).padding(.top, 18).padding(.bottom, 8)
    }

    private func artistCard(_ a: MusicArtist) -> some View {
        let n: Int = a.albums.reduce(0) { $0 + $1.tracks.count }
        return NavigationLink(value: MusicZoom.artistRoute(a.name, "search")) {
            HStack(spacing: 12) {
                MusicHomeArtistAvatar(name: a.name, candidates: MusicHomeArtistAvatar.candidateCovers(for: a), side: 44)   // 1.23.306 多级兜底不空圆，总直径约 52（屏宽 13%）
                VStack(alignment: .leading, spacing: 3) {
                    Text(ArtistAlias.display(a.name)).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(SourceInk759.primary).lineLimit(1).minimumScaleFactor(0.75)
                    Text("\(MusicLG.count(n)) 首").font(.system(size: 12)).foregroundStyle(SourceInk759.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 4).frame(minHeight: 50)
            .contentShape(Rectangle())
            .card781(18)   // 781 白底浅灰行卡
        }
        .buttonStyle(.plain)
    }

    private func rowCard(icon: String, title: String, sub: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(SourceInk759.primary)
                .frame(width: MusicLG.rowCover, height: MusicLG.rowCover)
                .background(Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))   // 781 白底浅灰图标格
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(SourceInk759.primary).lineLimit(1).minimumScaleFactor(0.75)
                Text(sub).font(.system(size: 12)).foregroundStyle(SourceInk759.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(SourceInk759.tertiary)
        }
        .padding(.horizontal, 8).padding(.vertical, 4).frame(minHeight: MusicLG.rowHeight)
        .contentShape(Rectangle())
        .card781(16)
    }

    private func albumTile(_ a: MusicAlbum) -> some View {
        NavigationLink(value: MusicZoom.route(a.id, "search")) {
            VStack(spacing: 2) {
                MusicCover(cover: a.cover, size: 78, corner: 11, gen: (a.title, a.artist))   // 1.23.305 专辑约屏宽 22%（4 列）
                    .musicZoomSource(a.id, row: "search", corner: 12)
                    .musicCoverRim(12)
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 3)   // 781 白底影收淡
                    .padding(.bottom, 4)
                AlbumTitle886(rawTitle: a.title, size: 12, weight: .medium, tint: SourceInk759.primary, badgeTint: SourceInk759.secondary, minScale: 0.75)   // 886
                Text(ArtistAlias.display(a.artist)).font(.system(size: 12)).foregroundStyle(SourceInk759.secondary).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(width: 84)
        }
        .buttonStyle(.plain)
        .albumLongPress807(a)   // 807 长按底部弹窗
    }

    // MARK: - 781 白底本页件（共享 MusicLGChipRow/MusicLGTrackCard 仍是深色页白字，
    // 本页等尺寸白底版：胶囊高28字12、行卡封面/行高/字号与原组件一致，只换色）

    private var chipRow781: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(["全部", "歌曲", "专辑", "歌手", "歌单"], id: \.self) { s in
                    Button { filter = s } label: {
                        Text(s).lineLimit(1).minimumScaleFactor(0.75)
                            .font(.system(size: 12, weight: filter == s ? .semibold : .regular))
                            .foregroundStyle(filter == s ? Color.white : Color.black.opacity(0.7))
                            .padding(.horizontal, 10)
                            .frame(minWidth: 46).frame(height: 28)
                            .background(Capsule().fill(filter == s ? Color.black : Color.black.opacity(0.06)))
                            .frame(height: 44).contentShape(Rectangle())   // 935 筛选胶囊命中补满 44（视觉胶囊 28 不变）
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(filter == s ? .isSelected : [])
                }
            }.padding(.horizontal, 16).padding(.vertical, 6)
        }
        .padding(.horizontal, -16)
    }

    private func trackCard781(_ t: MusicTrack, action: @escaping () -> Void) -> some View {
        let now = player.current?.id == t.id
        return HStack(spacing: 12) {
            Button(action: action) {
                HStack(spacing: 12) {
                    MusicCover(cover: t.cover, size: MusicLG.rowCover, corner: 9).musicCoverRim(9)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
                            .foregroundStyle(SourceInk759.primary)
                        Text(t.artist).font(.system(size: 11.5)).foregroundStyle(SourceInk759.secondary).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                    if now { MusicLGBars(playing: player.playing, color: SourceInk759.primary) }
                    if let d = t.duration {
                        Text(MusicTime.text(d)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(SourceInk759.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // 935 长按菜单只挂主区：长按播放钮不再触发行菜单
            .lockedContextMenu { TrackMenu(tracks: [t]) }
            Button(action: action) {
                Image(systemName: "play.fill")
                    .font(.system(size: MusicLG.rowPlay * 0.38, weight: .semibold))
                    .foregroundStyle(SourceInk759.primary)
                    .frame(width: MusicLG.rowPlay, height: MusicLG.rowPlay)
                    .background(Circle().fill(Color.black.opacity(0.06)))
                    .contentShape(Circle())
                    .frame(width: 36, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放").hit44(4)
        }
        .padding(.leading, 8).padding(.trailing, 6).padding(.vertical, 4)
        .frame(minHeight: MusicLG.rowHeight)
        .card781(16)
    }
}

/// 935 搜索右滑门控：iPad 分屏/台前小窗（窗宽 <700）不挂根右滑返回，
/// 免与分屏分隔条拖拽抢手势；手机与 iPad 全屏原行为不变
private struct SearchSwipeGate935: ViewModifier {
    func body(content: Content) -> some View {
        if Device.isPad && Device.windowSize.width < 700 {
            content
        } else {
            content.searchSwipeBackRootLegacy813()   // 813 音乐暂时不管，原行为隔离
        }
    }
}

private extension View {
    /// 781 白底浅灰行卡（与文件源 SourceCard759 同色 #F6F6F9 + 细边）
    func card781(_ r: CGFloat) -> some View {
        background(SourceInk759.card, in: RoundedRectangle(cornerRadius: r, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous)
                .strokeBorder(SourceInk759.cardLine, lineWidth: 0.5))
    }
}
