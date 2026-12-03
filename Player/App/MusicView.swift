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
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var tab = 0
    @State private var q = ""
    @State private var showNow = false

    private let cols = [GridItem(.adaptive(minimum: Device.isPad ? 170 : 150), spacing: 16)]

    var body: some View {
        Group {
            if store.tracks.isEmpty && store.folders.isEmpty {
                ContentUnavailableView {
                    Label("音乐库是空的", systemImage: "music.note.list")
                } description: {
                    Text("在「文件源」里长按存放音乐的文件夹，选「添加到音乐库」。所有网盘、WebDAV、SMB、Emby 和 Jellyfin 都可以。")
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("", selection: $tab) {
                            Text("专辑").tag(0); Text("歌手").tag(1); Text("歌曲").tag(2); Text("文件夹").tag(3)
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
                        default: folderList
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
                    if !store.tracks.isEmpty {
                        Button { player.play(store.tracks, shuffled: true) } label: { Label("随机播放全部", systemImage: "shuffle") }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .safeAreaInset(edge: .bottom) { if player.current != nil { MiniPlayerBar { showNow = true }.padding(.horizontal, 12).padding(.bottom, 6) } }
        .sheet(isPresented: $showNow) { NowPlayingView() }
        .navigationDestination(for: MusicRoute.self) { r in
            switch r {
            case .album(let id): MusicAlbumView(albumId: id)
            case .artist(let n): MusicArtistView(name: n)
            }
        }
    }

    private func match(_ s: String) -> Bool { q.isEmpty || s.localizedCaseInsensitiveContains(q) }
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

    private var songList: some View {
        let list = store.tracks.filter { match($0.title) || match($0.artist) || match($0.album) }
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
                    Image(systemName: "folder.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading) {
                        Text(f.title).lineLimit(1)
                        Text("\(store.tracks.filter { $0.folderId == f.id }.count) 首" + (f.scannedAt.map { " · 扫描于 " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu {
                        Button { Task { await store.scan(f) } } label: { Label("重新扫描", systemImage: "arrow.clockwise") }
                        Button(role: .destructive) { store.removeFolder(f) } label: { Label("从音乐库移除", systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36) }
                }
                .padding(12)
                .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 12))
            }
            Text("在「文件源」里长按文件夹 ›「添加到音乐库」可以继续添加。重新扫描 115 时每个文件夹间隔约 1 秒。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

enum MusicRoute: Hashable {
    case album(String)
    case artist(String)
}

struct TrackRow: View {
    var track: MusicTrack
    var showCover = false
    var number: Int? = nil
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared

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
                    LazyVStack(spacing: 0) {
                        ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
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
    }
}

struct MusicArtistView: View {
    var name: String
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    private let cols = [GridItem(.adaptive(minimum: Device.isPad ? 170 : 150), spacing: 16)]

    var body: some View {
        let albums = store.artists.first { $0.name == name }?.albums ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button { player.play(albums.flatMap(\.tracks), shuffled: true) } label: {
                    Label("随机播放这位歌手", systemImage: "shuffle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)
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
    var open: () -> Void
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        if let t = player.current {
            HStack(spacing: 12) {
                MusicCover(cover: t.cover, size: 44, corner: 6)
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
            .padding(.horizontal, 10).padding(.vertical, 8)
            .glass(in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
        }
    }
}

struct NowPlayingView: View {
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var showQueue = false

    var body: some View {
        VStack(spacing: 22) {
            Capsule().fill(.secondary).frame(width: 40, height: 5).padding(.top, 8)
            if let t = player.current {
                Spacer(minLength: 0)
                MusicCover(cover: t.cover, size: min(Device.windowSize.width - 64, 380), corner: 14).shadow(radius: 20)
                VStack(spacing: 4) {
                    Text(t.title).font(.title3.bold()).lineLimit(2).multilineTextAlignment(.center)
                    Text([t.artist, t.album].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary).lineLimit(1)
                    if let e = player.error { Text(e).font(.footnote).foregroundStyle(.red) }
                }
                .padding(.horizontal, 24)
                VStack(spacing: 4) {
                    Slider(value: Binding(get: { scrub ?? player.elapsed }, set: { scrub = $0 }),
                           in: 0...max(player.duration, 1)) { editing in
                        if !editing, let s = scrub { player.seek(s); scrub = nil }
                    }
                    HStack {
                        Text(MusicTime.text(scrub ?? player.elapsed))
                        Spacer()
                        Text(player.engine).foregroundStyle(.tertiary)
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
                Text(player.mode.title).font(.caption).foregroundStyle(.secondary)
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
