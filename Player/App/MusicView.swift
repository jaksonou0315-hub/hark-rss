import SwiftUI

// MARK: - 音乐页（媒体库右上角 ♪ 进入）

struct MusicCover: View {
    var cover: String?
    var size: CGFloat? = nil
    var corner: CGFloat = 8
    @State private var remote: UIImage?

    var body: some View {
        ZStack {
            if let img = MusicCoverCache.image(cover) ?? remote {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [Color(white: 0.22), Color(white: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: (size ?? 120) * 0.3)).foregroundStyle(.white.opacity(0.35))
            }
        }
        .frame(width: size, height: size)
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: corner))
        .task(id: cover) {
            remote = nil
            if let c = cover, c.hasPrefix("http"), let u = URL(string: c) { remote = await MusicCoverCache.load(u) }
        }
    }
}

struct MusicHomeView: View {
    @State private var onlineLyrics = MusicOnline.lyricsOn
    @State private var onlineCovers = MusicOnline.coversOn
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var tab = 0
    @State private var q = ""
    @State private var kind: MusicKind = .music
    @State private var showAPI = false

    private let cols = [GridItem(.adaptive(minimum: Device.isPad ? 170 : 150), spacing: 16)]

    var body: some View {
        Group {
            if !store.loaded {
                ProgressView("正在读取音乐库").frame(maxWidth: .infinity).padding(.top, 80)
            } else if store.tracks.isEmpty && store.folders.isEmpty {
                ContentUnavailableView {
                    Label("音乐库是空的", systemImage: "music.note.list")
                } description: {
                    Text("在「文件源」里长按存放音乐的文件夹，选「添加到音乐库」，再选目录里的内容（音乐、有声书、播客、环境音）。所有网盘、WebDAV、SMB、Emby 和 Jellyfin 都可以。")
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        let kinds = store.kindsPresent
                        if kinds.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(kinds) { k in
                                        Button { kind = k } label: {
                                            Label(k.title, systemImage: k.icon).font(.subheadline.weight(.medium))
                                                .padding(.horizontal, 12).padding(.vertical, 7)
                                                .background(kind == k ? Color.pink.opacity(0.85) : Color(white: 0.16), in: Capsule())
                                                .foregroundStyle(.white)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        if kind == .music || !kinds.contains(kind) {
                        Picker("", selection: $tab) {
                            Text("专辑").tag(0); Text("歌手").tag(1); Text("歌曲").tag(2); Text("歌单").tag(4); Text("文件夹").tag(3)
                        }
                        .pickerStyle(.segmented)
                        if let s = store.scanning {
                            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在扫描 \(s)").font(.footnote).lineLimit(1) }
                        } else if let r = store.lastResult {
                            Text(r).font(.footnote).foregroundStyle(.secondary).onTapGesture { store.lastResult = nil }
                        }
                        switch tab {
                        case 0: albumGrid(filtered(store.albums))
                        case 1: artistList
                        case 2: songList
                        case 4: MusicPlaylistsSection()
                        default: folderList
                        }
                        } else {
                            if let s = store.scanning {
                                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在扫描 \(s)").font(.footnote).lineLimit(1) }
                            }
                            bookGrid(filtered(store.books(kind)), kind: kind)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, player.current == nil ? 30 : 100)
                }
            }
        }
        .navigationTitle("音乐")
        .toolbar(.visible, for: .navigationBar)
        .searchable(text: $q, prompt: "歌名、歌手、专辑")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { Task { await store.rescanAll() } } label: { Label("重新扫描全部音乐文件夹", systemImage: "arrow.clockwise") }
                        .disabled(store.scanning != nil || store.folders.isEmpty)
                    if !store.musicTracks.isEmpty {
                        Button { player.play(store.musicTracks, shuffled: true) } label: { Label("随机播放全部音乐", systemImage: "shuffle") }
                    }
                    Toggle(isOn: Binding(get: { onlineLyrics }, set: { onlineLyrics = $0; MusicOnline.lyricsOn = $0 })) {
                        Label("在线找歌词（LRCLIB）", systemImage: "text.quote")
                    }
                    Toggle(isOn: Binding(get: { onlineCovers }, set: { onlineCovers = $0; MusicOnline.coversOn = $0 })) {
                        Label("自动找专辑封面（iTunes）", systemImage: "photo")
                    }
                    Button { showAPI = true } label: { Label("自定义歌词 / 封面接口", systemImage: "link") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .sheet(isPresented: $showAPI) { MusicAPISettingsView() }
        .navigationDestination(for: MusicRoute.self) { r in
            switch r {
            case .album(let id): MusicAlbumView(albumId: id)
            case .artist(let n): MusicArtistView(name: n)
            case .book(let id): MusicBookView(albumId: id)
            default: MusicListView(route: r)
            }
        }
    }

    private func match(_ s: String) -> Bool { store.matches(s, q) }
    private func filtered(_ a: [MusicAlbum]) -> [MusicAlbum] { q.isEmpty ? a : a.filter { match($0.title) || match($0.artist) } }

    @ViewBuilder private func albumGrid(_ albums: [MusicAlbum]) -> some View {
        LazyVGrid(columns: cols, spacing: 18) {
            ForEach(albums) { a in
                NavigationLink(value: MusicRoute.album(a.id)) {
                    VStack(alignment: .leading, spacing: 4) {
                        MusicCover(cover: a.cover)
                        Text(a.title.isEmpty ? "未知专辑" : a.title).font(.subheadline.weight(.medium)).lineLimit(1)
                        Text(a.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var artistList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(store.artists.filter { match($0.name) }) { a in
                NavigationLink(value: MusicRoute.artist(a.name)) {
                    HStack(spacing: 12) {
                        MusicCover(cover: a.albums.first { $0.cover != nil }?.cover, size: 52, corner: 26)
                        VStack(alignment: .leading) {
                            Text(a.name).lineLimit(1)
                            Text("\(a.albums.count) 张专辑").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 6).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 64)
            }
        }
    }

    /// 有声书 / 播客 / 环境音：每个子文件夹一本
    @ViewBuilder private func bookGrid(_ books: [MusicAlbum], kind k: MusicKind) -> some View {
        if books.isEmpty {
            Text(store.scanning == nil ? "这个类型的文件夹里还没扫到音频。" : "扫描中…").font(.footnote).foregroundStyle(.secondary).padding(.top, 20)
        }
        LazyVGrid(columns: cols, spacing: 18) {
            ForEach(books) { a in
                NavigationLink(value: MusicRoute.book(a.id)) {
                    VStack(alignment: .leading, spacing: 4) {
                        MusicCover(cover: a.cover)
                        Text(a.title.isEmpty ? "未命名" : a.title).font(.subheadline.weight(.medium)).lineLimit(1)
                        Text(k.spoken ? BookProgress.text(a) : "\(a.tracks.count) 个").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var songList: some View {
        let list = store.musicTracks.filter { match($0.title) || match($0.artist) || match($0.album) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(list.prefix(3000).enumerated()), id: \.element.id) { i, t in
                TrackRow(track: t, showCover: true) { player.play(list, start: i) }
                Divider().padding(.leading, 64)
            }
        }
    }

    private var folderList: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(store.folders) { f in
                HStack {
                    Image(systemName: f.k == .music ? "folder.fill" : f.k.icon).foregroundStyle(.orange).frame(width: 24)
                    VStack(alignment: .leading) {
                        Text(f.title).lineLimit(1)
                        Text("\(store.tracks.filter { $0.folderId == f.id }.count) 首" + (f.scannedAt.map { " · 扫描于 " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu {
                        Button { Task { await store.scan(f) } } label: { Label("重新扫描", systemImage: "arrow.clockwise") }
                        MusicKindPicker(folder: f)
                        Button(role: .destructive) { store.removeFolder(f) } label: { Label("从音乐库移除", systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36) }
                }
                .padding(12)
                .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 12))
            }
            OfflineCacheRow()
            Text("在「文件源」里长按文件夹 ›「添加到音乐库」可以继续添加。重新扫描 115 时每个文件夹间隔约 1 秒。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

enum MusicRoute: Hashable {
    case album(String)
    case artist(String)
    case favorites, recent, offline
    case playlist(UUID)
    /// 有声书 / 播客 / 环境音的一本
    case book(String)
}

struct TrackRow: View {
    var track: MusicTrack
    var showCover = false
    var number: Int? = nil
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var offline = MusicOffline.shared

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if showCover {
                    MusicCover(cover: track.cover, size: 48, corner: 6)
                } else {
                    Text(number.map(String.init) ?? "").font(.subheadline).monospacedDigit().foregroundStyle(.secondary).frame(width: 28)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).lineLimit(1)
                        .foregroundStyle(player.current?.id == track.id ? Color.pink : .primary)
                    Text(showCover ? "\(track.artist) · \(track.album)" : track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if offline.downloading.contains(track.id) {
                    ProgressView().controlSize(.mini)
                } else if offline.cachedIds.contains(track.id) {
                    Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundStyle(.secondary)
                }
                if player.current?.id == track.id {
                    Image(systemName: player.playing ? "speaker.wave.2.fill" : "speaker.fill").font(.caption).foregroundStyle(.pink)
                } else if let d = track.duration {
                    Text(MusicTime.text(d)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { TrackMenu(tracks: [track]) }
    }
}

/// 长按歌曲 / 专辑：下一首播放、收藏、加入歌单、缓存
struct TrackMenu: View {
    var tracks: [MusicTrack]
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var offline = MusicOffline.shared

    var body: some View {
        if tracks.count == 1, let t = tracks.first {
            Button { MusicPlayer.shared.playNext(t) } label: { Label("下一首播放", systemImage: "text.insert") }
            Button { user.toggleFavorite(t.id) } label: {
                user.isFavorite(t.id) ? Label("取消收藏", systemImage: "heart.slash") : Label("收藏", systemImage: "heart")
            }
        }
        Menu {
            Button { user.newPlaylist("新歌单 \(user.playlists.count + 1)", tracks: tracks.map(\.id)) } label: { Label("新建歌单并加入", systemImage: "plus") }
            ForEach(user.playlists) { p in
                Button(p.name) { user.add(tracks.map(\.id), to: p.id) }
            }
        } label: { Label("加入歌单", systemImage: "text.badge.plus") }
        if tracks.allSatisfy({ offline.isCached($0) }) {
            Button(role: .destructive) { tracks.forEach { offline.remove($0) } } label: { Label("删除本机缓存", systemImage: "trash") }
        } else {
            Button { offline.download(tracks) } label: { Label(tracks.count == 1 ? "缓存到本机" : "全部缓存到本机", systemImage: "arrow.down.circle") }
        }
    }
}

struct OfflineCacheRow: View {
    @ObservedObject private var offline = MusicOffline.shared
    @State private var confirm = false

    var body: some View {
        HStack {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
            VStack(alignment: .leading) {
                Text("本机缓存")
                Text("\(offline.cachedIds.count) 首 · " + ByteCountFormatter.string(fromByteCount: offline.totalBytes, countStyle: .file)
                     + (offline.downloading.isEmpty ? "" : " · 正在缓存 \(offline.downloading.count) 首"))
                    .font(.caption).foregroundStyle(.secondary)
                if let e = offline.lastError { Text(e).font(.caption).foregroundStyle(.red).lineLimit(2) }
            }
            Spacer()
            Button("清空") { confirm = true }.disabled(offline.cachedIds.isEmpty)
        }
        .padding(12)
        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 12))
        .confirmationDialog("删除全部缓存的歌曲？", isPresented: $confirm, titleVisibility: .visible) {
            Button("全部删除", role: .destructive) { offline.removeAll() }
        }
    }
}

struct MusicPlaylistsSection: View {
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var offline = MusicOffline.shared
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(.favorites, "我的收藏", "heart.fill", .pink, user.favorites.count)
            row(.recent, "最近播放", "clock.fill", .orange, user.recent.count)
            row(.offline, "已缓存到本机", "arrow.down.circle.fill", .green, offline.cachedIds.count)
            HStack {
                Text("歌单").font(.headline)
                Spacer()
                Button { name = ""; naming = true } label: { Label("新建", systemImage: "plus") }
            }
            .padding(.top, 18).padding(.bottom, 6)
            if user.playlists.isEmpty {
                Text("长按歌曲或专辑 ›「加入歌单」，或点「新建」。").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(user.playlists) { p in
                row(.playlist(p.id), p.name, "music.note.list", .purple, p.tracks.count)
            }
            Text("收藏、最近播放和歌单跟着「多设备同步」存到主盘；Emby / Jellyfin 的歌只存在本机。")
                .font(.footnote).foregroundStyle(.secondary).padding(.top, 12)
        }
        .alert("新建歌单", isPresented: $naming) {
            TextField("歌单名", text: $name)
            Button("取消", role: .cancel) {}
            Button("创建") { user.newPlaylist(name) }
        }
    }

    private func row(_ r: MusicRoute, _ title: String, _ icon: String, _ color: Color, _ n: Int) -> some View {
        NavigationLink(value: r) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(color).frame(width: 44, height: 44)
                    .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 8))
                Text(title).lineLimit(1)
                Spacer()
                Text("\(n)").foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 收藏 / 最近播放 / 已缓存 / 某个歌单
struct MusicListView: View {
    var route: MusicRoute
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var offline = MusicOffline.shared
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var renaming = false
    @State private var name = ""
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    private var playlist: MusicPlaylist? {
        if case .playlist(let id) = route { return user.playlists.first { $0.id == id } }
        return nil
    }
    private var title: String {
        switch route {
        case .favorites: return "我的收藏"
        case .recent: return "最近播放"
        case .offline: return "已缓存到本机"
        default: return playlist?.name ?? "歌单"
        }
    }
    private var tracks: [MusicTrack] {
        switch route {
        case .favorites: return user.resolve(user.favorites)
        case .recent: return user.resolve(user.recent)
        case .offline: return store.tracks.filter { offline.cachedIds.contains($0.id) }
        default: return user.resolve(playlist?.tracks ?? [])
        }
    }

    var body: some View {
        let list = tracks
        let del: ((IndexSet) -> Void)? = deletable ? { delete($0, list) } : nil
        let pid = playlist?.id
        let mov: ((IndexSet, Int) -> Void)? = (pid != nil && list.count == (playlist?.tracks.count ?? -1)) ? { from, to in
            if let pid { user.move(from: from, to: to, in: pid) }
        } : nil
        List {
            Section {
                HStack(spacing: 12) {
                    Button { player.play(list) } label: { Label("播放", systemImage: "play.fill").frame(maxWidth: .infinity) }
                    Button { player.play(list, shuffled: true) } label: { Label("随机", systemImage: "shuffle").frame(maxWidth: .infinity) }
                }
                .buttonStyle(.bordered).controlSize(.large).disabled(list.isEmpty)
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                    TrackRow(track: t, showCover: true) { player.play(list, start: i) }
                }
                .onDelete(perform: del)
                .onMove(perform: mov)
            } footer: {
                if let p = playlist, p.tracks.count > list.count {
                    Text("有 \(p.tracks.count - list.count) 首在这台设备没添加的文件源里。")
                }
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if !list.isEmpty && route != .offline {
                        Button { offline.download(list) } label: { Label("全部缓存到本机", systemImage: "arrow.down.circle") }
                    }
                    if route == .recent {
                        Button(role: .destructive) { user.clearRecent() } label: { Label("清空最近播放", systemImage: "trash") }
                    }
                    if let p = playlist {
                        Button { name = p.name; renaming = true } label: { Label("重命名", systemImage: "pencil") }
                        Button(role: .destructive) { confirmDelete = true } label: { Label("删除歌单", systemImage: "trash") }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
            if playlist != nil { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
        }
        .alert("重命名歌单", isPresented: $renaming) {
            TextField("歌单名", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") { if let p = playlist { user.rename(p.id, name) } }
        }
        .confirmationDialog("删除这个歌单？歌曲文件不受影响。", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { if let p = playlist { user.deletePlaylist(p.id); dismiss() } }
        }
    }

    private var deletable: Bool {
        switch route {
        case .favorites, .offline: return true
        case .playlist: return true
        default: return false
        }
    }

    private func delete(_ offsets: IndexSet, _ list: [MusicTrack]) {
        let picked = offsets.map { list[$0] }
        switch route {
        case .favorites: picked.forEach { user.toggleFavorite($0.id) }
        case .offline: picked.forEach { offline.remove($0) }
        case .playlist(let id):
            guard let p = user.playlists.first(where: { $0.id == id }) else { return }
            let idx = IndexSet(picked.compactMap { t in p.tracks.firstIndex(of: t.id) })
            user.remove(at: idx, from: id)
        default: break
        }
    }
}

enum MusicTime {
    static func text(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "0:00" }
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

struct MusicAlbumView: View {
    var albumId: String
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var pickCover = false

    var body: some View {
        ScrollView {
            if let a = store.album(albumId) {
                VStack(spacing: 14) {
                    MusicCover(cover: a.cover, size: Device.isPad ? 300 : 240, corner: 12).shadow(radius: 12)
                    VStack(spacing: 4) {
                        Text(a.title.isEmpty ? "未知专辑" : a.title).font(.title3.bold()).multilineTextAlignment(.center)
                        NavigationLink(value: MusicRoute.artist(a.artist)) { Text(a.artist).foregroundStyle(.pink) }
                        Text("\(a.tracks.count) 首").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        Button { player.play(a.tracks) } label: { Label("播放", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        Button { player.play(a.tracks, shuffled: true) } label: { Label("随机", systemImage: "shuffle").frame(maxWidth: .infinity) }
                    }
                    .buttonStyle(.bordered).controlSize(.large)
                    let multiDisc = Set(a.tracks.map { $0.disc ?? 1 }).count > 1
                    LazyVStack(spacing: 0) {
                        ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
                            if multiDisc, i == 0 || (a.tracks[i - 1].disc ?? 1) != (t.disc ?? 1) {
                                Text("碟 \(t.disc ?? 1)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, i == 0 ? 4 : 18).padding(.bottom, 6)
                            }
                            TrackRow(track: t, number: t.track ?? (i + 1)) { player.play(a.tracks, start: i) }
                            Divider().padding(.leading, 40)
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, 90)
            } else {
                ContentUnavailableView("专辑不存在", systemImage: "music.note")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let a = store.album(albumId) {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        TrackMenu(tracks: a.tracks)
                        Button { pickCover = true } label: { Label("在线找封面", systemImage: "photo.on.rectangle") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
        }
        .sheet(isPresented: $pickCover) {
            if let a = store.album(albumId) { CoverPickerView(albumKey: a.id, album: a.title, artist: a.artist) }
        }
        .task(id: albumId) {
            // 没封面就自动找一次（名字对得上才用）
            guard MusicOnline.coversOn || MusicOnline.hasCustomCover, let a = store.album(albumId), a.cover == nil, !a.title.isEmpty,
                  !store.coverTried.contains(a.id) else { return }
            store.coverTried.insert(a.id)
            if MusicOnline.hasCustomCover, let d = await MusicOnline.customCover(album: a.title, artist: a.artist),
               store.setAlbumCover(a.id, data: d, manual: false) { return }
            guard MusicOnline.coversOn else { return }
            if let u = await MusicOnline.autoCover(album: a.title, artist: a.artist) {
                _ = await store.setAlbumCover(a.id, from: u, manual: false)
            }
        }
    }
}

struct MusicArtistView: View {
    var name: String
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    private let cols = [GridItem(.adaptive(minimum: Device.isPad ? 170 : 150), spacing: 16)]

    var body: some View {
        let albums = store.artists.first { $0.name == name }?.albums ?? []
        // 本机播放次数最多的 5 首（没听过就不显示）
        let top = Array(albums.flatMap(\.tracks).filter { (user.plays[$0.id] ?? 0) > 0 }
            .sorted { (user.plays[$0.id] ?? 0) > (user.plays[$1.id] ?? 0) }.prefix(5))
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button { player.play(albums.flatMap(\.tracks), shuffled: true) } label: {
                    Label("随机播放这位歌手", systemImage: "shuffle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)
                if !top.isEmpty {
                    Text("常听").font(.headline)
                    LazyVStack(spacing: 0) {
                        ForEach(Array(top.enumerated()), id: \.element.id) { i, t in
                            TrackRow(track: t, showCover: true) { player.play(top, start: i) }
                            Divider().padding(.leading, 64)
                        }
                    }
                    Text("专辑").font(.headline)
                }
                LazyVGrid(columns: cols, spacing: 18) {
                    ForEach(albums) { a in
                        NavigationLink(value: MusicRoute.album(a.id)) {
                            VStack(alignment: .leading, spacing: 4) {
                                MusicCover(cover: a.cover)
                                Text(a.title.isEmpty ? "未知专辑" : a.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text("\(a.tracks.count) 首").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
            .padding(.bottom, 90)
        }
        .navigationTitle(name)
    }
}

struct MiniPlayerBar: View {
    /// 放在系统标签栏附件里：背景由系统画
    var embedded = false
    var open: () -> Void
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        if let t = player.current {
            HStack(spacing: 12) {
                MusicCover(cover: t.cover, size: embedded ? 32 : 44, corner: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text(player.error ?? t.artist).font(.caption).foregroundStyle(player.error == nil ? Color.secondary : Color.red).lineLimit(1)
                }
                Spacer()
                if player.loading { ProgressView().controlSize(.small) }
                Button { player.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.title3).frame(width: 40, height: 40) }
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.title3).frame(width: 40, height: 40) }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, embedded ? 2 : 8)
            .overlay(alignment: .bottom) {
                GeometryReader { g in
                    Capsule().fill(Color.pink.opacity(0.8))
                        .frame(width: g.size.width * min(1, player.elapsed / max(player.duration, 1)), height: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, embedded ? 14 : 18)
            }
            .modifier(MiniBarBackground(embedded: embedded))
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .gesture(DragGesture(minimumDistance: 30).onEnded { v in
                guard abs(v.translation.width) > abs(v.translation.height) else { return }
                if v.translation.width < 0 { player.next() } else { player.previous() }
            })
        }
    }
}

private struct MiniBarBackground: ViewModifier {
    var embedded: Bool
    @ViewBuilder
    func body(content: Content) -> some View {
        if embedded { content } else { content.glass(in: RoundedRectangle(cornerRadius: 18)) }
    }
}

struct NowPlayingView: View {
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var showQueue = false
    @State private var showLyrics = false
    @ObservedObject private var user = MusicUserData.shared

    var body: some View {
        VStack(spacing: 22) {
            Capsule().fill(.secondary).frame(width: 40, height: 5).padding(.top, 8)
            if let t = player.current {
                if showLyrics {
                    LyricsPane().frame(maxHeight: .infinity)
                } else {
                    Spacer(minLength: 0)
                    MusicCover(cover: t.cover, size: min(Device.windowSize.width - 64, 380), corner: 14).shadow(radius: 20)
                        .onTapGesture { showLyrics = true }
                }
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t.title).font(.title3.bold()).lineLimit(2)
                        Text([t.artist, t.album].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary).lineLimit(1)
                        if let e = player.error { Text(e).font(.footnote).foregroundStyle(.red) }
                    }
                    Spacer()
                    Button { user.toggleFavorite(t.id) } label: {
                        Image(systemName: user.isFavorite(t.id) ? "heart.fill" : "heart").font(.title2)
                            .foregroundStyle(user.isFavorite(t.id) ? Color.pink : Color.white)
                    }
                    Menu { TrackMenu(tracks: [t]) } label: { Image(systemName: "ellipsis.circle").font(.title2).foregroundStyle(.white) }
                }
                .padding(.horizontal, 28)
                VStack(spacing: 4) {
                    Slider(value: Binding(get: { scrub ?? player.elapsed }, set: { scrub = $0 }),
                           in: 0...max(player.duration, 1)) { editing in
                        if !editing, let s = scrub { player.seek(s); scrub = nil }
                    }
                    HStack {
                        Text(MusicTime.text(scrub ?? player.elapsed))
                        Spacer()
                        Text([player.quality, player.engine].filter { !$0.isEmpty }.joined(separator: " · "))
                            .foregroundStyle(.tertiary).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer()
                        Text(MusicTime.text(player.duration))
                    }
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                .padding(.horizontal, 28)
                HStack(spacing: 36) {
                    Button { player.cycleMode() } label: { Image(systemName: player.mode.icon).font(.title3) }
                        .accessibilityLabel(player.mode.title)
                    Button { player.previous() } label: { Image(systemName: "backward.fill").font(.title) }
                    Button { player.toggle() } label: {
                        Image(systemName: player.playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 64))
                    }
                    Button { player.next() } label: { Image(systemName: "forward.fill").font(.title) }
                    Button { showQueue = true } label: { Image(systemName: "list.bullet").font(.title3) }
                }
                .foregroundStyle(.white)
                HStack(spacing: 28) {
                    Text(player.mode.title)
                    Button { withAnimation { showLyrics.toggle() } } label: {
                        Label("歌词", systemImage: showLyrics ? "quote.bubble.fill" : "quote.bubble")
                    }
                    .foregroundStyle(showLyrics ? Color.pink : Color.secondary)
                }
                .font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                Spacer()
                Text("没有在播放").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.bottom, 20)
        .presentationDragIndicator(.hidden)
        .sheet(isPresented: $showQueue) {
            NavigationStack {
                List {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { i, t in
                        TrackRow(track: t, showCover: true) { player.jump(to: i) }
                    }
                }
                .navigationTitle("播放队列")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showQueue = false } } }
            }
            .presentationDetents([.medium, .large])
        }
    }
}


/// 歌词：当前句高亮并居中，点一句跳到那里
struct LyricsPane: View {
    @ObservedObject private var player = MusicPlayer.shared
    /// 手动滑动后 3 秒内不自动跟随
    @State private var touchedAt: Date = .distantPast

    var body: some View {
        let cur = player.lyricIndex(at: player.elapsed)
        Group {
            if player.lyrics.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    if player.lyricsLoading { ProgressView() }
                    Text(player.lyricsLoading ? "正在找歌词" : "没有歌词").foregroundStyle(.secondary)
                    if !player.lyricsLoading {
                        Text("放一个和歌曲同名的 .lrc 文件在同一个文件夹，或用带内嵌歌词的文件。" + (MusicOnline.lyricsOn ? "" : "也可以在音乐页右上角打开「在线找歌词」。")).font(.caption).foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center).padding(.horizontal, 40)
                    }
                    Spacer()
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(player.lyrics) { l in
                                VStack(alignment: .leading, spacing: 4) {
                                    if l.id == cur, let w = l.words {
                                        KaraokeLine(words: w).font(.title3.weight(.bold))
                                    } else {
                                        Text(l.text)
                                            .font(.title3.weight(l.id == cur ? .bold : .semibold))
                                    }
                                    if let tr = l.translation {
                                        Text(tr).font(.subheadline.weight(.medium))
                                    }
                                }
                                    .foregroundStyle(l.id == cur ? Color.white : Color.white.opacity(cur == nil && l.time == nil ? 0.85 : 0.4))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .onTapGesture { if let t = l.time { player.seek(t) } }
                                    .id(l.id)
                            }
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 120)
                    }
                    .scrollIndicators(.hidden)
                    .mask(LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .top, endPoint: .bottom))
                    .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in touchedAt = Date() })
                    .onChange(of: cur) { _, v in
                        guard let v, Date().timeIntervalSince(touchedAt) > 3 else { return }
                        withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(v, anchor: .center) }
                    }
                    .onAppear { if let cur { proxy.scrollTo(cur, anchor: .center) } }
                }
            }
        }
    }
}

/// 逐字歌词：唱到的字亮起来
struct KaraokeLine: View {
    var words: [LyricWord]
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
            let t = MusicPlayer.shared.liveTime(ctx.date)
            words.reduce(Text("")) { acc, w in
                acc + Text(w.text).foregroundColor(w.time <= t ? .white : .white.opacity(0.45))
            }
        }
    }
}

/// 手动选封面：iTunes 搜索结果
struct CoverPickerView: View {
    var albumKey: String
    var album: String
    var artist: String
    @Environment(\.dismiss) private var dismiss
    @State private var hits: [MusicOnline.CoverHit] = []
    @State private var loading = true
    @State private var saving: URL?
    @State private var failed = false
    /// 自定义封面接口的结果
    @State private var custom: Data?
    private let cols = [GridItem(.adaptive(minimum: 140), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if loading {
                    ProgressView().padding(.top, 80)
                } else if hits.isEmpty && custom == nil {
                    ContentUnavailableView("没找到封面", systemImage: "photo", description: Text("自定义接口和 iTunes 上都没有找到「\(album)」。"))
                } else {
                    LazyVGrid(columns: cols, spacing: 16) {
                        if let d = custom, let img = UIImage(data: d) {
                            Button {
                                if MusicStore.shared.setAlbumCover(albumKey, data: d, manual: true) { dismiss() } else { failed = true }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Image(uiImage: img).resizable().scaledToFill()
                                        .frame(minWidth: 0, maxWidth: .infinity).aspectRatio(1, contentMode: .fit).clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    Text("自定义接口").font(.caption.weight(.medium)).lineLimit(1)
                                    Text(album).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(saving != nil)
                        }
                        ForEach(hits) { h in
                            Button {
                                saving = h.url
                                Task {
                                    let ok = await MusicStore.shared.setAlbumCover(albumKey, from: h.url, manual: true)
                                    saving = nil
                                    if ok { dismiss() } else { failed = true }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    AsyncImage(url: h.url) { img in img.resizable().scaledToFill() } placeholder: { Color(white: 0.15) }
                                        .aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay { if saving == h.url { ProgressView() } }
                                    Text(h.album).font(.caption.weight(.medium)).lineLimit(2)
                                    Text(h.artist).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(saving != nil)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("选择封面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .alert("封面下载失败", isPresented: $failed) { Button("好", role: .cancel) {} }
            .task {
                if MusicOnline.hasCustomCover { custom = await MusicOnline.customCover(album: album, artist: artist) }
                hits = await MusicOnline.coverCandidates(album: album, artist: artist)
                loading = false
            }
        }
    }
}
