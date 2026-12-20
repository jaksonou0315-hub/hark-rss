import SwiftUI
import Combine
import UIKit

// MARK: - 1.23.291 统一收藏系统：歌曲 / 专辑 / 歌手
//
// 歌曲收藏的单一数据源仍是 MusicUserData.favorites（music-user.json + 多设备同步，
// 已有收藏不丢、顺序 newest first 不变）；FavoriteManager 订阅它镜像成 Set，
// toggleTrack 转发过去。专辑 / 歌手收藏是新数据，用 Set 保存 ID 防重复，
// 另存一份有序数组（最新在前）到 favorites.json，toggle 合并写盘（150ms 内多次只写一次），重启不消失。
// 曲库变化后做一次 reconcile：专辑/歌手改名、合并造成的旧 ID 先 remap 到新 ID，
// 仍找不到的孤儿（曲库已加载且非空、没在扫描时）prune 掉；计数用 resolve 后的数量，
// 孤儿不虚报。歌曲收藏是同步数据（别的设备可能有这台没加的盘），不 prune，只按 resolve 计数。

@MainActor
final class FavoriteManager: ObservableObject {
    static let shared = FavoriteManager()

    @Published private(set) var favoriteTrackIDs: Set<String> = []
    @Published private(set) var favoriteAlbumIDs: Set<String> = []
    @Published private(set) var favoriteArtistIDs: Set<String> = []
    /// 展示顺序（最新收藏在前），与上面的 Set 同步维护
    @Published private(set) var favoriteAlbumOrder: [String] = []
    @Published private(set) var favoriteArtistOrder: [String] = []

    /// resolve 后的计数（孤儿不算）；曲库还没加载完时先按原始数显示，不闪 0
    @Published private(set) var resolvedTrackCount: Int = 0
    @Published private(set) var resolvedAlbumCount: Int = 0
    @Published private(set) var resolvedArtistCount: Int = 0
    private var libraryReady = false
    private var knownTrackIDs: Set<String> = []

    private var cancellable: AnyCancellable?
    private var storeCancellable: AnyCancellable?
    private var saveTask: Task<Void, Never>?
    private var reconcileTask: Task<Void, Never>?
    private var reconcileRetries = 0
    private static var file: URL { MusicStore.dir.appendingPathComponent("favorites.json") }
    private struct Saved: Codable { var albumIDs: [String]; var artistIDs: [String] }

    private init() {
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            favoriteAlbumOrder = Self.dedup(s.albumIDs)
            favoriteArtistOrder = Self.dedup(s.artistIDs)
            favoriteAlbumIDs = Set(favoriteAlbumOrder)
            favoriteArtistIDs = Set(favoriteArtistOrder)
        }
        resolvedAlbumCount = favoriteAlbumOrder.count
        resolvedArtistCount = favoriteArtistOrder.count
        // 歌曲收藏镜像：MusicUserData 是真相（含同步导入 / remap / forget），这里只跟随
        favoriteTrackIDs = Set(MusicUserData.shared.favorites)
        resolvedTrackCount = favoriteTrackIDs.count
        cancellable = MusicUserData.shared.$favorites
            .sink { [weak self] ids in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.favoriteTrackIDs = Set(ids)   // 重复 ID 在镜像层去重
                    self.refreshTrackCount()
                }
            }
        // 曲库变化（扫描/改标签/合并歌手）后防抖 reconcile 孤儿；启动时也跑一次
        storeCancellable = MusicStore.shared.$tracks
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.scheduleReconcile() } }
        scheduleReconcile()
    }

    private func refreshTrackCount() {
        resolvedTrackCount = libraryReady
            ? favoriteTrackIDs.intersection(knownTrackIDs).count
            : favoriteTrackIDs.count
    }

    private func scheduleReconcile() {
        guard !favoriteAlbumOrder.isEmpty || !favoriteArtistOrder.isEmpty || !favoriteTrackIDs.isEmpty else { return }
        reconcileTask?.cancel()
        reconcileTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.reconcile()
        }
    }

    /// 专辑/歌手收藏孤儿 remap + prune，并刷新 resolve 计数。
    /// 只在曲库加载完、非空、没在扫描时 prune，避免把暂时没挂上的盘的收藏误删。
    private func reconcile() {
        let store = MusicStore.shared
        guard store.loaded, !store.musicTracks.isEmpty, store.scanning == nil else {
            // 还没加载完 / 扫描中：稍后再试（有上限，空库不无限轮询；曲库再变化会重新触发）
            if reconcileRetries < 15 { reconcileRetries += 1; scheduleReconcile() }
            return
        }
        reconcileRetries = 0
        knownTrackIDs = Set(MusicStore.allTracks.map(\.id))
        libraryReady = true
        refreshTrackCount()

        // 专辑 remap：旧 key（legacy 歌手+专辑名 / 归并前 groupAuto / 曲目 albumKey）→ 现专辑 id，
        // 多张专辑都认领同一个旧 key 时不映射（宁可留孤儿也不指错专辑）
        let albums = store.albums
        var claim: [String: String] = [:]
        var ambiguous = Set<String>()
        func claimKey(_ k: String, _ id: String) {
            guard !k.isEmpty, k != id else { return }
            if let old = claim[k], old != id { ambiguous.insert(k) } else { claim[k] = id }
        }
        for a in albums {
            claimKey((a.artist + "\u{1}" + a.title).lowercased(), a.id)
            claimKey((ArtistAlias.canon(a.artist) + "\u{1}" + a.title).lowercased(), a.id)
            for t in a.tracks {
                claimKey(t.legacyAlbumKey, a.id)
                claimKey(t.albumKey, a.id)
                if let g = t.groupAuto { claimKey(g, a.id) }
            }
        }
        for k in ambiguous { claim[k] = nil }
        // 有效专辑不只音乐类：环境音/播客等其他类型的专辑页也能收藏，别误 prune
        var albumIDs = Set(albums.map(\.id))
        for k in MusicKind.allCases where k != .music {
            albumIDs.formUnion(store.books(k).map(\.id))
        }
        let newAlbumOrder = Self.dedup(favoriteAlbumOrder.compactMap { id in
            albumIDs.contains(id) ? id : claim[id]
        })

        // 歌手 remap：同名不同人加了「（说明）」后缀、或显示名变化时，旧 ID 指到现歌手
        var artistClaim: [String: String] = [:]
        var artistIDs = Set<String>()
        for a in store.artists {
            let cur = MusicEntity.artistID(a.name)
            artistIDs.insert(cur)
            var names = [a.name, ArtistAlias.display(a.name)]
            if let r = a.name.range(of: "（", options: .backwards), a.name.hasSuffix("）") {
                names.append(String(a.name[..<r.lowerBound]))
            }
            names += Array(ArtistAlias.shared.names(of: a.name))
            for n in names {
                let old = MusicEntity.artistID(n)
                if old != cur, artistClaim[old] == nil { artistClaim[old] = cur }
            }
        }
        // 合唱名/未知歌手不在歌手列表里，但歌手页能收藏，也算有效
        for a in albums { artistIDs.insert(MusicEntity.artistID(a.artist)) }
        for t in store.musicTracks { artistIDs.insert(MusicEntity.artistID(t.albumArtistName)) }
        let newArtistOrder = Self.dedup(favoriteArtistOrder.compactMap { id in
            artistIDs.contains(id) ? id : artistClaim[id]
        })

        if newAlbumOrder != favoriteAlbumOrder || newArtistOrder != favoriteArtistOrder {
            favoriteAlbumOrder = newAlbumOrder
            favoriteArtistOrder = newArtistOrder
            favoriteAlbumIDs = Set(newAlbumOrder)
            favoriteArtistIDs = Set(newArtistOrder)
            save()
        }
        resolvedAlbumCount = favoriteAlbumOrder.count
        resolvedArtistCount = favoriteArtistOrder.count
    }

    private static func dedup(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// 合并写盘：150ms 内的多次 toggle 只写一次（批量 toggle 也只写一次）
    private func save() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self else { return }
            let s = Saved(albumIDs: self.favoriteAlbumOrder, artistIDs: self.favoriteArtistOrder)
            if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.file, options: .atomic) }
        }
    }

    // MARK: 歌曲（转发 MusicUserData，持久化 + 同步照旧）

    func toggleTrack(_ id: String) { MusicUserData.shared.toggleFavorite(id) }
    /// 批量取消歌曲收藏（列表左滑多选删除用）：只对真收藏的逐个 toggle，避免把没收藏的反手加上
    func removeTracks(_ ids: [String]) {
        for id in Self.dedup(ids) where favoriteTrackIDs.contains(id) {
            MusicUserData.shared.toggleFavorite(id)
        }
    }
    func isTrackFavorite(_ id: String) -> Bool { favoriteTrackIDs.contains(id) }

    // MARK: 专辑 / 歌手（Set + 本地 JSON）

    func toggleAlbum(_ id: String) {
        toggle(id, in: &favoriteAlbumIDs, order: &favoriteAlbumOrder)
        resolvedAlbumCount = favoriteAlbumOrder.count
        save()
    }
    func toggleArtist(_ id: String) {
        toggle(id, in: &favoriteArtistIDs, order: &favoriteArtistOrder)
        resolvedArtistCount = favoriteArtistOrder.count
        save()
    }
    /// 批量 toggle：全部改完只合并写一次盘
    func toggleAlbums(_ ids: [String]) {
        for id in Self.dedup(ids) { toggle(id, in: &favoriteAlbumIDs, order: &favoriteAlbumOrder) }
        resolvedAlbumCount = favoriteAlbumOrder.count
        save()
    }
    func toggleArtists(_ ids: [String]) {
        for id in Self.dedup(ids) { toggle(id, in: &favoriteArtistIDs, order: &favoriteArtistOrder) }
        resolvedArtistCount = favoriteArtistOrder.count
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

    /// 总数用 resolve 后的数量，孤儿收藏不虚报
    var totalCount: Int { resolvedTrackCount + resolvedAlbumCount + resolvedArtistCount }
}

// MARK: - 收藏按钮（spring 弹跳 + 轻触觉 + 按下放大）

struct FavoriteButton: View {
    let isFavorite: Bool
    var size: CGFloat = 22
    /// 播放页 / 专辑页 / 歌手页那种玻璃圆钮底
    var glass = false
    /// 长列表格子里的圆钮底改静态深紫面（收藏专辑网格），不逐个真玻璃
    var staticGlass = false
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
                .foregroundStyle(isFavorite ? Color.black : Color.white)   // 1.23.464 已收藏白玻璃底配黑心，未收藏白空心
                .scaleEffect(pressed ? 1.35 : 1)
                .frame(width: frameSize, height: frameSize)
                .contentShape(Circle())
                .background {
                    if staticGlass {
                        MusicRowStaticSurface(shape: Circle(),
                                              tint: isFavorite ? MusicGlassTone.accent.opacity(0.45) : nil,
                                              glow: isFavorite)
                    } else if glass {
                        MusicGlassSurface(shape: Circle(),
                                          tint: isFavorite ? MusicGlassTone.accent.opacity(0.45) : nil,
                                          glow: isFavorite, interactive: true)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")
        .hit44(max(0, (44 - frameSize) / 2))
    }
}

// MARK: - 我的收藏（My Favorites 三分类：歌曲 Songs / 专辑 Albums / 歌手 Artists）

struct MyFavoritesView: View {
    @ObservedObject private var fav = FavoriteManager.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var bookStore = MusicStore.books
    @State private var resolveCache = MusicDerivedCache<[MusicTrack]>()

    /// 收藏歌曲 resolve 一次并缓存（原来 body 里 resolve 两遍、每次全曲库建字典）
    private var resolvedTracks: [MusicTrack] {
        let key = MusicLibKey.mix([MusicLibKey.ids(user.favorites),
                                   MusicLibKey.tracks(store.tracks), MusicLibKey.tracks(bookStore.tracks)])
        return resolveCache.get(key) { MusicLibKey.resolve(user.favorites) }
    }

    var body: some View {
        // 597 按代码包 1_我的收藏：大标题 32 + 共 N 项 → 随机/播放全部高 44
        // → 三分类卡（左对齐图标 20/名 15/数 12、内边距 12、圆角 16、间距 8，
        // 歌曲卡白灰渐变高亮，包内粉渐变按无粉规则改白灰）→ 最近收藏的歌曲
        // 分区题 20 + 查看全部 → 列表容器行（封面 44、歌名 15、歌手 12、白心 18）。
        let all = resolvedTracks
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MusicSubHead597(title: "我的收藏",
                                sub: "共 \(MusicLG.count(fav.totalCount)) 项")
                    .padding(.bottom, 16)
                MusicSubPlayPair597(disabled: all.isEmpty,
                                    onPlay: { player.play(all) },
                                    onShuffle: { player.play(all, shuffled: true) })
                    .padding(.bottom, 14)
                HStack(spacing: 8) {
                    card(route: .favoriteTracks, icon: "music.note", title: "歌曲",
                         count: "\(MusicLG.count(fav.resolvedTrackCount)) 首", on: true)
                    card(route: .favoriteAlbums, icon: "opticaldisc", title: "专辑",
                         count: "\(MusicLG.count(fav.resolvedAlbumCount)) 张", on: false)
                    card(route: .favoriteArtists, icon: "mic", title: "歌手",
                         count: "\(MusicLG.count(fav.resolvedArtistCount)) 位", on: false)
                }
                let recent = Array(all.prefix(10))
                if !recent.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Text("最近收藏的歌曲").musicSubSection597()
                        Spacer()
                        NavigationLink(value: MusicRoute.favoriteTracks) {
                            HStack(spacing: 2) {
                                Text("查看全部").font(.system(size: 14))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(Color.white.opacity(0.5))
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 26).padding(.bottom, 12)
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { i, t in
                            MusicSubTrackRow597(track: t, subtitle: t.artist,
                                                trailing: .heart) {
                                player.play(all, start: i)
                            }
                            if i < recent.count - 1 { MusicSubDivider597() }
                        }
                    }
                    .musicSubList597()
                } else if fav.totalCount == 0 {
                    VStack(spacing: 10) {
                        Image(systemName: "heart").font(.system(size: 34))
                            .foregroundStyle(.white.opacity(0.35))
                        Text("还没有收藏").font(.system(size: 15, weight: .semibold))
                        Text("在播放页、专辑页、歌手页点爱心，歌曲、专辑、歌手都会收进这里。")
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 120)
        }
        .glassPage(unified: true)   // 1.23.348 与主页统一
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
    }

    private func card(route: MusicRoute, icon: String, title: String,
                      count: String, on: Bool) -> some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: 3) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .padding(.bottom, 3)
                Text(title).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white).lineLimit(1)
                Text(count).font(.system(size: 12))
                    .foregroundStyle(MusicSub597.sub).monospacedDigit().lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .background {
                // 清玻璃垫底；歌曲卡再叠白灰渐变（包内粉渐变改白灰，无粉）
                ZStack {
                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                      tint: Color.white.opacity(0.07), clear: true, rim: false)
                    if on {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(LinearGradient(colors: [Color.white.opacity(0.22),
                                                          Color.white.opacity(0.02)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 收藏专辑（网格，点进专辑页）

struct FavoriteAlbumsView: View {
    @ObservedObject private var fav = FavoriteManager.shared
    @ObservedObject private var store = MusicStore.shared
    @State private var albumCache = MusicDerivedCache<[MusicAlbum]>()

    /// 原来每张都 store.album 线性扫全专辑；建一次字典并按收藏顺序+专辑指纹缓存
    private var albums: [MusicAlbum] {
        let key = MusicLibKey.mix([MusicLibKey.ids(fav.favoriteAlbumOrder), MusicLibKey.albums(store.albums)])
        return albumCache.get(key) {
            let byID = Dictionary(store.albums.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var seen = Set<String>()
            return fav.favoriteAlbumOrder.compactMap { id in
                guard seen.insert(id).inserted else { return nil }
                return byID[id]
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header("收藏专辑", "\(albums.count) 张")
                if albums.isEmpty {
                    empty("还没有收藏专辑", "在专辑页点爱心，整张专辑会收进这里。")
                } else {
                    // 1.23.387 一行两个：两列 flexible 按屏宽均分（边距 16×2 + 列距 12，
                    // 393 屏宽列宽约 174.5），玻璃叠层只占列宽不超出屏幕
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10, alignment: .top),
                                        GridItem(.flexible(), spacing: 10, alignment: .top)],
                              alignment: .leading, spacing: 12) {
                        ForEach(albums) { a in tile(a) }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 120)
        }
        // 1.23.390 背景按播放页那一套（放大封面中度模糊 blur15 + 晕开 blur36 + 深压），
        // 背景图片用收藏专辑的封面（首张）；无收藏 / 无封面时中性深底
        .background { MusicCoverBackdrop(cover: albums.first(where: { $0.cover?.isEmpty == false })?.cover,
                                         playerStyle: true) }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
    }

    private func tile(_ a: MusicAlbum) -> some View {
        ZStack(alignment: .topTrailing) {
            NavigationLink(value: MusicRoute.album(a.id)) {
                VStack(spacing: 3) {
                    // 1.23.389 照参考图比例：长方形玻璃 1.37:1、封面 1:1 宽 = 玻璃 66%、
                    // 盖的玻璃两边长出一点：宽 = 玻璃 74%（388 为 70%）、宽高比 1.042，
                    // 高 = 玻璃宽 71%；左右每边比封面多 4% 玻璃宽、上下多 2.5%，
                    // 封面完全在盖玻璃内，盖玻璃距底玻璃上下边各约 1% 玻璃宽不超出；
                    // 字体统一 13，次要文字数字浅灰
                    MusicAlbumGlassStack(baseRatio: 1.37, coverRatio: 0.66,
                                         topWidthRatio: 0.74, topAspect: 1.042, offsetRatio: 0) {
                        MusicCover(cover: a.cover, corner: 10, gen: (a.title, a.artist))
                            .musicCoverRim(10)
                    }
                    .shadow(color: .black.opacity(0.35), radius: 9, y: 5)
                    .padding(.bottom, 3)
                    Text(a.title.isEmpty ? "未知专辑" : a.title)
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.white)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(ArtistAlias.display(a.artist))
                        .font(.system(size: 12)).foregroundStyle(Color(red: 0.70, green: 0.70, blue: 0.70))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text("\(a.tracks.count) 首").font(.system(size: 12))
                        .foregroundStyle(Color(red: 0.70, green: 0.70, blue: 0.70)).monospacedDigit()
                }
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            FavoriteButton(isFavorite: true, size: 14, staticGlass: true, frameSize: 29) {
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
    // 595 取消国家/地区分类，平铺列表（收藏顺序）
    @State private var artistCache = MusicDerivedCache<[MusicArtist]>()

    /// store.artists 每次访问都分组排序；按收藏顺序+曲库指纹缓存
    private var artists: [MusicArtist] {
        let key = MusicLibKey.mix([MusicLibKey.ids(fav.favoriteArtistOrder), MusicLibKey.tracks(store.musicTracks)])
        return artistCache.get(key) {
            let byID = Dictionary(store.artists.map { (MusicEntity.artistID($0.name), $0) },
                                  uniquingKeysWith: { a, _ in a })
            var seen = Set<String>()
            return fav.favoriteArtistOrder.compactMap { id in
                guard seen.insert(id).inserted else { return nil }
                return byID[id]
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header("收藏歌手", "\(artists.count) 位")
                if artists.isEmpty {
                    empty("还没有收藏歌手", "在歌手页点爱心，喜欢的歌手会收进这里。")
                } else {
                    // 595 平铺：不再按国家/地区分组分节
                    LazyVStack(spacing: 8) {
                        ForEach(artists) { a in row(a) }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 120)
        }
        // 1.23.390 背景用播放页那一套（放大图轻中度模糊 + 晕开 + 深压），
        // 图换成收藏歌手的（首位收藏歌手人物照优先、封面兜底）；无收藏时中性深底
        .background {
            MusicCoverBackdrop(cover: artists.first.flatMap {
                MusicHomeArtistAvatar.candidateCovers(for: $0).first
            }, playerStyle: true)
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
    }

    private func row(_ a: MusicArtist) -> some View {
        let tracks = a.albums.flatMap(\.tracks)
        let covers = a.albums.compactMap(\.cover)
        return HStack(spacing: 12) {
            NavigationLink(value: MusicRoute.artist(MusicEntity.artistID(a.name))) {
                HStack(spacing: 12) {
                    MusicHomeArtistAvatar(name: a.name, candidates: covers, side: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ArtistAlias.display(a.name))
                            .font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("\(a.albums.count) 张专辑 · \(tracks.count) 首")
                            .font(.system(size: 12))
                            .foregroundStyle(Color(red: 0.70, green: 0.70, blue: 0.70))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            FavoriteButton(isFavorite: true, size: 18) { fav.toggleArtist(MusicEntity.artistID(a.name)) }
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 6)
        .musicRowStatic()
    }
}

// MARK: 收藏子页共用头 / 空状态

@MainActor
private func header(_ title: String, _ sub: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 24, weight: .heavy))
        Text(sub).font(.system(size: 12))
            .foregroundStyle(Color(red: 0.70, green: 0.70, blue: 0.70)).monospacedDigit()
    }
}

@MainActor
private func empty(_ title: String, _ hint: String) -> some View {
    VStack(spacing: 10) {
        Image(systemName: "heart").font(.system(size: 34)).foregroundStyle(.white.opacity(0.35))
        Text(title).font(.system(size: 15, weight: .semibold))
        Text(hint).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
            .multilineTextAlignment(.center)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 48)
}
