import SwiftUI
import Combine
import UIKit

// MARK: - 1.23.291 统一收藏系统：歌曲 / 专辑 / 歌手
//
// 歌曲收藏的单一数据源仍是 MusicUserData.favorites（music-user.json + 多设备同步，
// 已有收藏不丢、顺序 newest first 不变）；FavoriteManager 订阅它镜像成 Set，
// toggleTrack 转发过去。专辑 / 歌手收藏是新数据，用 Set 保存 ID 防重复，
// 另存一份有序数组（最新在前）到 favorites.json，toggle 即原子落盘，重启不消失。

@MainActor
final class FavoriteManager: ObservableObject {
    static let shared = FavoriteManager()

    @Published private(set) var favoriteTrackIDs: Set<String> = []
    @Published private(set) var favoriteAlbumIDs: Set<String> = []
    @Published private(set) var favoriteArtistIDs: Set<String> = []
    /// 展示顺序（最新收藏在前），与上面的 Set 同步维护
    @Published private(set) var favoriteAlbumOrder: [String] = []
    @Published private(set) var favoriteArtistOrder: [String] = []

    private var cancellable: AnyCancellable?
    private static var file: URL { MusicStore.dir.appendingPathComponent("favorites.json") }
    private struct Saved: Codable { var albumIDs: [String]; var artistIDs: [String] }

    private init() {
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            favoriteAlbumOrder = Self.dedup(s.albumIDs)
            favoriteArtistOrder = Self.dedup(s.artistIDs)
            favoriteAlbumIDs = Set(favoriteAlbumOrder)
            favoriteArtistIDs = Set(favoriteArtistOrder)
        }
        // 歌曲收藏镜像：MusicUserData 是真相（含同步导入 / remap / forget），这里只跟随
        favoriteTrackIDs = Set(MusicUserData.shared.favorites)
        cancellable = MusicUserData.shared.$favorites
            .sink { [weak self] ids in MainActor.assumeIsolated { self?.favoriteTrackIDs = Set(ids) } }
    }

    private static func dedup(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func save() {
        let s = Saved(albumIDs: favoriteAlbumOrder, artistIDs: favoriteArtistOrder)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.file, options: .atomic) }
    }

    // MARK: 歌曲（转发 MusicUserData，持久化 + 同步照旧）

    func toggleTrack(_ id: String) { MusicUserData.shared.toggleFavorite(id) }
    func isTrackFavorite(_ id: String) -> Bool { favoriteTrackIDs.contains(id) }

    // MARK: 专辑 / 歌手（Set + 本地 JSON）

    func toggleAlbum(_ id: String) {
        toggle(id, in: &favoriteAlbumIDs, order: &favoriteAlbumOrder)
        save()
    }
    func toggleArtist(_ id: String) {
        toggle(id, in: &favoriteArtistIDs, order: &favoriteArtistOrder)
        save()
    }
    func isAlbumFavorite(_ id: String) -> Bool { favoriteAlbumIDs.contains(id) }
    func isArtistFavorite(_ id: String) -> Bool { favoriteArtistIDs.contains(id) }

    private func toggle(_ id: String, in collection: inout Set<String>, order: inout [String]) {
        if collection.contains(id) {
            collection.remove(id)
            order.removeAll { $0 == id }
        } else {
            collection.insert(id)
            order.insert(id, at: 0)
        }
    }

    var totalCount: Int { favoriteTrackIDs.count + favoriteAlbumIDs.count + favoriteArtistIDs.count }
}

// MARK: - 收藏按钮（spring 弹跳 + 轻触觉 + 按下放大）

struct FavoriteButton: View {
    let isFavorite: Bool
    var size: CGFloat = 22
    /// 播放页 / 专辑页 / 歌手页那种玻璃圆钮底
    var glass = false
    var frameSize: CGFloat = 44
    let action: () -> Void

    @State private var pressed = false

    var body: some View {
        Button {
            pressed = true
            withAnimation(.spring(response: 0.32, dampingFraction: 0.48)) {
                action()
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                pressed = false
            }
        } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: size))
                .foregroundStyle(isFavorite ? Color.pink : Color.white)
                .scaleEffect(pressed ? 1.35 : 1)
                .frame(width: frameSize, height: frameSize)
                .contentShape(Circle())
                .background {
                    if glass {
                        MusicGlassSurface(shape: Circle(),
                                          tint: isFavorite ? MusicGlassTone.pink.opacity(0.45) : nil,
                                          glow: isFavorite, interactive: true)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")
    }
}

// MARK: - 我的收藏（My Favorites 三分类：歌曲 Songs / 专辑 Albums / 歌手 Artists）

struct MyFavoritesView: View {
    @ObservedObject private var fav = FavoriteManager.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("My Favorites").font(.system(size: 26, weight: .heavy))   // 1.23.303 页标题约屏宽 6.6%
                    Text("我的收藏 · 共 \(fav.totalCount) 项")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                }
                HStack(spacing: 12) {
                    card(route: .favoriteTracks, icon: "music.note", title: "歌曲", en: "Songs",
                         count: "\(fav.favoriteTrackIDs.count) 首")
                    card(route: .favoriteAlbums, icon: "opticaldisc", title: "专辑", en: "Albums",
                         count: "\(fav.favoriteAlbumIDs.count) 张")
                    card(route: .favoriteArtists, icon: "mic.fill", title: "歌手", en: "Artists",
                         count: "\(fav.favoriteArtistIDs.count) 位")
                }
                let recent = Array(user.resolve(user.favorites).prefix(8))
                if !recent.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Text("最近收藏的歌曲").font(.system(size: 18.5, weight: .bold))
                        Spacer()
                        NavigationLink(value: MusicRoute.favoriteTracks) { MusicLGSeeAll() }
                            .buttonStyle(.plain)
                    }
                    .padding(.top, 6)
                    VStack(spacing: 8) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { i, t in
                            MusicLGTrackCard(track: t, heart: true) {
                                player.play(user.resolve(user.favorites), start: i)
                            }
                        }
                    }
                } else if fav.totalCount == 0 {
                    VStack(spacing: 10) {
                        Image(systemName: "heart").font(.system(size: 40))
                            .foregroundStyle(.white.opacity(0.35))
                        Text("还没有收藏").font(.system(size: 17, weight: .semibold))
                        Text("在播放页、专辑页、歌手页点爱心，歌曲、专辑、歌手都会收进这里。")
                            .font(.system(size: 15)).foregroundStyle(.white.opacity(0.55))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 120)
        }
        .glassPage(music: true)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
    }

    private func card(route: MusicRoute, icon: String, title: String, en: String, count: String) -> some View {
        NavigationLink(value: route) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 24, weight: .medium))
                    .foregroundStyle(MusicGlassTone.pink)
                    .frame(height: 30)
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.white)
                Text(en).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                Text(count).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75)).monospacedDigit()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .musicGlass(22, tint: MusicGlassTone.pink.opacity(0.10))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 收藏专辑（网格，点进专辑页）

struct FavoriteAlbumsView: View {
    @ObservedObject private var fav = FavoriteManager.shared
    @ObservedObject private var store = MusicStore.shared

    private var albums: [MusicAlbum] { fav.favoriteAlbumOrder.compactMap { store.album($0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header("收藏专辑", "\(albums.count) 张")
                if albums.isEmpty {
                    empty("还没有收藏专辑", "在专辑页点爱心，整张专辑会收进这里。")
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 12, alignment: .top)],
                              alignment: .leading, spacing: 14) {
                        ForEach(albums) { a in tile(a) }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 120)
        }
        .glassPage(music: true)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
    }

    private func tile(_ a: MusicAlbum) -> some View {
        ZStack(alignment: .topTrailing) {
            NavigationLink(value: MusicRoute.album(a.id)) {
                VStack(alignment: .leading, spacing: 3) {
                    MusicCover(cover: a.cover, corner: 12, gen: (a.title, a.artist))
                        .musicCoverRim(12)
                        .padding(.bottom, 3)
                    Text(a.title.isEmpty ? "未知专辑" : a.title)
                        .font(.system(size: 15, weight: .medium)).lineLimit(1)
                    Text(ArtistAlias.display(a.artist))
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    Text("\(a.tracks.count) 首").font(.system(size: 12)).foregroundStyle(.white.opacity(0.4))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            FavoriteButton(isFavorite: true, size: 15, glass: true, frameSize: 32) {
                fav.toggleAlbum(a.id)
            }
            .padding(5)
        }
        .lockedContextMenu {
            Button(role: .destructive) { fav.toggleAlbum(a.id) } label: {
                Label("取消收藏专辑", systemImage: "heart.slash")
            }
            MusicAlbumMenu(album: a)
        }
    }
}

// MARK: - 收藏歌手（列表，点进歌手页）

struct FavoriteArtistsView: View {
    @ObservedObject private var fav = FavoriteManager.shared
    @ObservedObject private var store = MusicStore.shared

    private var artists: [MusicArtist] {
        let byID = Dictionary(store.artists.map { (MusicEntity.artistID($0.name), $0) },
                              uniquingKeysWith: { a, _ in a })
        return fav.favoriteArtistOrder.compactMap { byID[$0] }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header("收藏歌手", "\(artists.count) 位")
                if artists.isEmpty {
                    empty("还没有收藏歌手", "在歌手页点爱心，喜欢的歌手会收进这里。")
                } else {
                    VStack(spacing: 8) {
                        ForEach(artists) { a in row(a) }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 120)
        }
        .glassPage(music: true)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
    }

    private func row(_ a: MusicArtist) -> some View {
        let tracks = a.albums.flatMap(\.tracks)
        let covers = a.albums.compactMap(\.cover)
        return HStack(spacing: 12) {
            NavigationLink(value: MusicRoute.artist(MusicEntity.artistID(a.name))) {
                HStack(spacing: 12) {
                    MusicHomeArtistAvatar(name: a.name, candidates: covers, side: 54)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ArtistAlias.display(a.name))
                            .font(.system(size: 17, weight: .medium)).lineLimit(1)
                        Text("\(a.albums.count) 张专辑 · \(tracks.count) 首")
                            .font(.system(size: 13)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            FavoriteButton(isFavorite: true, size: 18) { fav.toggleArtist(MusicEntity.artistID(a.name)) }
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 6)
        .musicLGRowCard(false)
    }
}

// MARK: 收藏子页共用头 / 空状态

@MainActor
private func header(_ title: String, _ sub: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 24, weight: .heavy))
        Text(sub).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).monospacedDigit()
    }
}

@MainActor
private func empty(_ title: String, _ hint: String) -> some View {
    VStack(spacing: 10) {
        Image(systemName: "heart").font(.system(size: 40)).foregroundStyle(.white.opacity(0.35))
        Text(title).font(.system(size: 17, weight: .semibold))
        Text(hint).font(.system(size: 15)).foregroundStyle(.white.opacity(0.55))
            .multilineTextAlignment(.center)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 48)
}
