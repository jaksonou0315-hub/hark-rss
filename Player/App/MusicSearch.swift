import SwiftUI

// MARK: - 音乐页里点右下角搜索：只搜音乐库（歌曲、专辑、歌手、有声书 / 播客 / 环境音）

struct MusicSearchView: View {
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var q = ""
    @State private var songs: [MusicTrack] = []
    @State private var albums: [MusicAlbum] = []
    @State private var artists: [MusicArtist] = []
    @State private var books: [(kind: MusicKind, album: MusicAlbum)] = []
    @State private var task: Task<Void, Never>?

    private func run() {
        task?.cancel()
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { songs = []; albums = []; artists = []; books = []; return }
        task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            let m: (String) -> Bool = { store.matches($0, t) }
            let s = store.musicTracks.filter { m($0.title) || m($0.artist) || m($0.album) }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            if Task.isCancelled { return }
            let a = store.albums.filter { m($0.title) || m($0.artist) }
            let ar = store.artists.filter { m($0.name) }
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
    @ViewBuilder private var idle: some View {
        let hot = hotArtists()
        let recent = recentAlbums()
        VStack(alignment: .leading, spacing: 26) {
            if !hot.isEmpty {
                Text("热门歌手").font(.title3.bold()).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(hot) { a in
                            NavigationLink(value: MusicRoute.artist(a.name)) {
                                VStack(spacing: 10) {
                                    MusicCover(cover: a.albums.first { $0.cover != nil }?.cover, size: 150, corner: 75)
                                    Text(a.name).font(.subheadline.weight(.medium)).lineLimit(1).frame(width: 150)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 20)
                }
            }
            if !recent.isEmpty {
                Text("最近添加专辑").font(.title3.bold()).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(recent) { a in
                            NavigationLink(value: MusicRoute.album(a.id)) {
                                VStack(alignment: .leading, spacing: 4) {
                                    MusicCover(cover: a.cover, size: 150, corner: 12, gen: (a.title, a.artist))
                                    Text(a.title.isEmpty ? "未知专辑" : a.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                    Text(a.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }.frame(width: 150, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 20)
                }
            }
        }
        .padding(.vertical, 12)
    }

    var body: some View {
        NavigationStack {
            List { Group {
                if q.trimmingCharacters(in: .whitespaces).isEmpty {
                    idle.listRowSeparator(.hidden).listRowInsets(EdgeInsets())
                } else if songs.isEmpty && albums.isEmpty && artists.isEmpty && books.isEmpty {
                    Text("音乐库里没有找到「\(q)」").font(.footnote).foregroundStyle(.secondary)
                }
                if !artists.isEmpty {
                    Section("歌手") {
                        ForEach(artists) { a in
                            NavigationLink(value: MusicRoute.artist(a.name)) {
                                HStack(spacing: 12) {
                                    MusicCover(cover: a.albums.first { $0.cover != nil }?.cover, size: 44, corner: 22)
                                    VStack(alignment: .leading) {
                                        Text(a.name).lineLimit(1)
                                        Text("\(a.albums.count) 张专辑").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                if !albums.isEmpty {
                    Section("专辑") {
                        ForEach(albums) { a in
                            NavigationLink(value: MusicRoute.album(a.id)) {
                                HStack(spacing: 12) {
                                    MusicCover(cover: a.cover, size: 44, corner: 6, gen: (a.title, a.artist))
                                    VStack(alignment: .leading) {
                                        Text(a.title.isEmpty ? "未知专辑" : a.title).lineLimit(1)
                                        Text(a.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                }
                if !songs.isEmpty {
                    Section(songs.count >= 300 ? "歌曲（前 300 首）" : "歌曲") {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { i, t in
                            TrackRow(track: t, showCover: true) { player.play(songs, start: i) }
                        }
                    }
                }
                if !books.isEmpty {
                    Section("有声书 · 播客 · 环境音") {
                        ForEach(books, id: \.album.id) { b in
                            NavigationLink(value: MusicRoute.book(b.album.id)) {
                                HStack(spacing: 12) {
                                    MusicCover(cover: b.album.cover, size: 44, corner: 6)
                                    VStack(alignment: .leading) {
                                        Text(b.album.title.isEmpty ? "未命名" : b.album.title).lineLimit(1)
                                        Text(b.kind.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }.glassRows() }.glassPage(music: true)
            .listStyle(.plain)
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("搜索")
            .searchable(text: $q, prompt: "歌名、歌手、专辑")
            .onChange(of: q) { _, _ in run() }
            .navigationDestination(for: MusicRoute.self) { MusicRouteView(route: $0) }
        }
    }
}
