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
    private var mvCancellable914: AnyCancellable?
    private var saveTask: Task<Void, Never>?
    private var reconcileTask: Task<Void, Never>?
    private var reconcileRetries = 0
    private static var file: URL { MusicStore.dir.appendingPathComponent("favorites.json") }
    private struct Saved: Codable { var albumIDs: [String]; var artistIDs: [String] }

    /// 941 favorites.json 损坏且备份失败：暂停写盘，绝不空表覆盖原件
    private var writeBlocked941 = false
    /// 941 存档曾损坏（持久标记，同步 collect 缺席 carry 不墓碑，见 MusicUserData.damaged941）
    private(set) var damaged941 = UserDefaults.standard.bool(forKey: "music.favorites.damaged941")

    private init() {
        if FileManager.default.fileExists(atPath: Self.file.path) {
            if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
                favoriteAlbumOrder = Self.dedup(s.albumIDs)
                favoriteArtistOrder = Self.dedup(s.artistIDs)
            } else {
                // 941 损坏：备份原件 + 逐字段抢救 + 明说（原静默清零、
                // 下一次 toggle 把空表写回，专辑歌手收藏全丢）
                damaged941 = true
                UserDefaults.standard.set(true, forKey: "music.favorites.damaged941")
                let backup = MusicStore.dir.appendingPathComponent("favorites-corrupt-\(PodcastStore.stamp939()).json")
                do { try FileManager.default.copyItem(at: Self.file, to: backup) }
                catch { writeBlocked941 = true }
                if let d = try? Data(contentsOf: Self.file),
                   let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                    favoriteAlbumOrder = Self.dedup((obj["albumIDs"] as? [Any])?.compactMap { $0 as? String } ?? [])
                    favoriteArtistOrder = Self.dedup((obj["artistIDs"] as? [Any])?.compactMap { $0 as? String } ?? [])
                }
                let notice941 = writeBlocked941
                    ? "专辑歌手收藏存档损坏且备份失败，已暂停写入；抢救回专辑 \(favoriteAlbumOrder.count) 张、歌手 \(favoriteArtistOrder.count) 位"
                    : "专辑歌手收藏存档损坏，已备份原文件；抢救回专辑 \(favoriteAlbumOrder.count) 张、歌手 \(favoriteArtistOrder.count) 位"
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    MusicToast851.shared.show(notice941, seconds: 6)
                }
            }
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
        // 914 MV 单独发布：MV 后加载/新扫到也要刷新收藏计数（以前只听 tracks，
        // 收藏的 MV 计数一直不算、列表也读不出）
        mvCancellable914 = MusicStore.shared.$mvs.merge(with: MusicStore.books.$mvs)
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
        // 914 只有 MV 没有歌的库也算就绪，不然收藏 MV 的计数永远停在原始数口径
        guard store.loaded, !(store.musicTracks.isEmpty && store.mvs.isEmpty), store.scanning == nil else {
            // 还没加载完 / 扫描中：稍后再试（有上限，空库不无限轮询；曲库再变化会重新触发）
            if reconcileRetries < 15 { reconcileRetries += 1; scheduleReconcile() }
            return
        }
        reconcileRetries = 0
        knownTrackIDs = Set(MusicStore.allTracksWithMVs914.map(\.id))   // 914 收藏计数含 MV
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
    private var blockedToastAt941 = Date.distantPast
    private func save() {
        if writeBlocked941 {
            if Date().timeIntervalSince(blockedToastAt941) > 60 {
                blockedToastAt941 = Date()
                MusicToast851.shared.show("专辑歌手收藏存档损坏未备份，改动暂未保存", seconds: 4)
            }
            return
        }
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

    /// 874 iCloud 文件夹同步合并结果写入（专辑/歌手收藏有序表）
    func applySync874(albums: [String], artists: [String]) {
        let a = Self.dedup(albums), r = Self.dedup(artists)
        guard a != favoriteAlbumOrder || r != favoriteArtistOrder else { return }
        favoriteAlbumOrder = a
        favoriteArtistOrder = r
        favoriteAlbumIDs = Set(a)
        favoriteArtistIDs = Set(r)
        resolvedAlbumCount = a.count
        resolvedArtistCount = r.count
        save()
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
    var pinkHeart633 = false   // 633 仅收藏歌手页 .heart 粉 #ff6b8b（用户确认，其他音乐页不带粉）
    var frameSize: CGFloat = 44
    let action: () -> Void

    @State private var pressed = false
    @Environment(\.colorScheme) private var scheme781   // 781 白底页未收藏心翻深色，深色页（歌手/专辑/播放）不变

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
                .foregroundStyle(isFavorite ? (pinkHeart633 ? Color(red: 1, green: 107/255, blue: 139/255) : Color.black) : (scheme781 == .dark ? Color.white : Color.black.opacity(0.75)))   // 1.23.464 黑心；633 粉心保留；781 白底未收藏深色心
                .scaleEffect(pressed ? 1.35 : 1)
                .frame(width: frameSize, height: frameSize)
                .contentShape(Circle())
                .background {
                    if glass {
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
                                   MusicLibKey.tracks(store.tracks), MusicLibKey.tracks(bookStore.tracks),
                                   // 914 MV 指纹：MV 后加载/新扫到时收藏列表要刷新
                                   MusicLibKey.tracks(store.mvs), MusicLibKey.tracks(bookStore.mvs)])
        return resolveCache.get(key) { MusicLibKey.resolve(user.favorites) }
    }

    var body: some View {
        // 635 分类标题移到顶部中间：顶栏 principal「我的收藏」17/700 + 共 N 项 12 白60%
        // 居中（本页无右上三点，标题依然居中），左上大标题块删掉 → 随机/播放全部高 44
        // → 三分类卡（左对齐图标 20/名 15/数 12、内边距 12、圆角 16、间距 8，
        // 630 分类块平淡底白8%圆角20、有内容块粉底、最近列表平淡底、红心粉）→ 最近收藏的歌曲
        // 分区题 20 + 查看全部 → 列表容器行（封面 44、歌名 15、歌手 12、白心 18）。
        let all = resolvedTracks
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 14) {   // 889 顶部播放对+三分类卡成组，iPad 限宽居中；手机间距仍 14 原样
                MusicWhitePlayPair781(disabled: all.isEmpty,   // 781 白底播放对（597 共用件白字白底不可见，本地版同尺寸）
                                    onPlay: { player.play(all) },
                                    onShuffle: { player.play(all, shuffled: true) })
                HStack(spacing: 8) {
                    card(route: .favoriteTracks, icon: "music.note", title: "歌曲",
                         count: "\(MusicLG.count(fav.resolvedTrackCount)) 首",
                         hasItems: fav.resolvedTrackCount > 0)
                    card(route: .favoriteAlbums, icon: "opticaldisc", title: "专辑",
                         count: "\(MusicLG.count(fav.resolvedAlbumCount)) 张",
                         hasItems: fav.resolvedAlbumCount > 0)
                    card(route: .favoriteArtists, icon: "mic", title: "歌手",
                         count: "\(MusicLG.count(fav.resolvedArtistCount)) 位",
                         hasItems: fav.resolvedArtistCount > 0)
                }
                }
                .musicReadable(720)   // 889 iPad 三分类卡/播放钮不再拉满 968；手机 compact 原样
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
                            .foregroundStyle(Color.black.opacity(0.5))   // 781 白底深字
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 26).padding(.bottom, 12)
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { i, t in
                            MusicSubTrackRow597(track: t, subtitle: t.artist,
                                                trailing: .heart, pinkHeart630: true) {
                                player.play(all, start: i)
                            }
                            if i < recent.count - 1 { MusicSubDivider597(opacity: 0.08) }
                        }
                    }
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(SourceInk759.card))   // 781 白底浅灰卡（原 630 白8%）
                } else if fav.totalCount == 0 {
                    VStack(spacing: 10) {
                        Image(systemName: "heart").font(.system(size: 34))
                            .foregroundStyle(.black.opacity(0.35))   // 781 白底深字
                        Text("还没有收藏").font(.system(size: 15, weight: .semibold))
                        Text("在播放页、专辑页、歌手页点爱心，歌曲、专辑、歌手都会收进这里。")
                            .font(.system(size: 12)).foregroundStyle(.black.opacity(0.55))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)   // 635 内容起点紧接顶栏下方 16（HTML safe-area+64+16）
            .padding(.bottom, 120)
        }
        .whitePage758()   // 781 我的收藏白底+light+字号锁定（原统一深底）
        .whiteTopBar922()   // 922 顶部白衬底，滚动内容不压标题/状态栏
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
        .toolbar {
            // 635 标题居中顶栏中间；无右上三点，左右 44 位对称标题不偏
            ToolbarItem(placement: .principal) {
                MusicWhiteNavTitle781(title: "我的收藏",   // 781 635 共用标题写死白字，白底换本地深字版
                                 sub: "共 \(MusicLG.count(fav.totalCount)) 项")
            }
        }
    }

    private func card(route: MusicRoute, icon: String, title: String,
                      count: String, hasItems: Bool) -> some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: 3) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color.black.opacity(0.85))   // 781 白底深字
                    .padding(.bottom, 3)
                Text(title).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.primary).lineLimit(1)   // 781 白底深字
                Text(count).font(.system(size: 12))
                    .foregroundStyle(Color.black.opacity(0.55)).monospacedDigit().lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .background {
                // 630 .fav-cat 平淡底白8%圆角20无玻璃；有内容块粉底（仅收藏页）
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(hasItems ? Color(red: 1, green: 107 / 255, blue: 139 / 255).opacity(0.16)   // 781 粉底例外保留
                                   : SourceInk759.card)   // 781 空分类浅灰卡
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
    @Environment(\.musicWidth) private var mWidth889
    @Environment(\.horizontalSizeClass) private var hSize889

    /// 889 收藏专辑列数：手机恒两列原样（387）；iPad regular 按限宽后宽度自适应多列
    /// （每张 ≥160，968 内容宽 5 列约 184、834 竖屏 4 列约 191），不再恒两列巨图
    private var cols889: [GridItem] {
        let w = MusicLayout.readable(mWidth889, hSize889)
        if hSize889 == .regular && (mWidth889 == 0 || w >= 560) {
            return [GridItem(.adaptive(minimum: 160), spacing: 12, alignment: .top)]
        }
        return [GridItem(.flexible(), spacing: 10, alignment: .top),
                GridItem(.flexible(), spacing: 10, alignment: .top)]
    }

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
                    // 1.23.387 手机一行两个（393 屏宽列宽约 174.5）；889 iPad 自适应多列（cols889）
                    LazyVGrid(columns: cols889,
                              alignment: .leading, spacing: 12) {
                        ForEach(albums) { a in tile(a) }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 120)
        }
        .whitePage758()   // 781 收藏专辑白底+light+字号锁定（原封面深底撤）
        .whiteTopBar922()   // 922 顶部白衬底，滚动内容不压标题/状态栏
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
    }

    private func tile(_ a: MusicAlbum) -> some View {
        ZStack(alignment: .topTrailing) {
            NavigationLink(value: MusicRoute.album(a.id)) {
                // 632 按用户 CSS：去封面外两层玻璃框，封面方形圆角14、影 0/8/20 黑35%；
                // 标题左对齐14/600上距9单行省略，歌手·曲数合一行12白55%上距2
                VStack(alignment: .leading, spacing: 0) {
                    MusicCover(cover: a.cover, corner: 14, gen: (a.title, a.artist))
                        .frame(maxWidth: .infinity)
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 8)   // 781 白底影收浅
                    AlbumTitle886(rawTitle: a.title, size: 14, weight: .semibold, tint: Color.primary)   // 886
                        .padding(.top, 9)
                    Text("\(ArtistAlias.display(a.artist)) · \(a.tracks.count) 首")
                        .font(.system(size: 12)).foregroundStyle(Color.black.opacity(0.55))
                        .lineLimit(1).truncationMode(.tail).monospacedDigit()
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // 632 红心角标：右上8、30圆、黑45%底、粉心 #ff6b8b（仅收藏页带粉）
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.48)) {
                    fav.toggleAlbum(a.id)
                }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Image(systemName: "heart.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Color(red: 1, green: 0x6B / 255, blue: 0x8B / 255))
                    .frame(width: 30, height: 30)
                    .background(Color.black.opacity(0.45), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消收藏")
            .hit44(7)
            .padding(8)
        }
        .albumLongPress807(a, unfavorite807: true)   // 807 长按底部弹窗（取消收藏专辑保留在管理组）
    }
}

// MARK: - 收藏歌手（列表，点进歌手页）

struct FavoriteArtistsView: View {
    @ObservedObject private var fav = FavoriteManager.shared
    @ObservedObject private var store = MusicStore.shared
    @Environment(\.musicWidth) private var mWidth889
    @Environment(\.horizontalSizeClass) private var hSize889
    /// 889 iPad 宽屏收藏歌手两列（每行自带卡底）；手机/窄窗单列整块卡原样
    private var twoCol889: Bool {
        hSize889 == .regular && MusicLayout.readable(mWidth889, hSize889) >= 700
    }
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
                    // 633 .fav-artist-list 整块平淡底白8%圆角20，无玻璃亮边/描边/影
                    if twoCol889 {
                        // 889 iPad 两列：行不再拉满 968，每行一张同款浅灰卡
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top),
                                            GridItem(.flexible(), spacing: 12, alignment: .top)],
                                  alignment: .leading, spacing: 12) {
                            ForEach(artists) { a in row(a, card889: true) }
                        }
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(artists) { a in row(a) }
                        }
                        .background(SourceInk759.card,   // 781 白底浅灰卡（原白8%）
                                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 120)
        }
        .whitePage758()   // 781 收藏歌手白底+light+字号锁定（原封面深底撤）
        .whiteTopBar922()   // 922 顶部白衬底，滚动内容不压标题/状态栏
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
    }

    private func row(_ a: MusicArtist, card889: Bool = false) -> some View {
        let tracks = a.albums.flatMap(\.tracks)
        let covers = a.albums.compactMap(\.cover)
        return HStack(spacing: 12) {
            NavigationLink(value: MusicRoute.artist(MusicEntity.artistID(a.name))) {
                HStack(spacing: 12) {
                    MusicHomeArtistAvatar(name: a.name, candidates: covers, side: 48, noRing633: true)   // 633 去外圈环，只留48圆形照片
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ArtistAlias.display(a.name))
                            .font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("\(a.albums.count) 张专辑 · \(tracks.count) 首")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.black.opacity(0.55))   // 781 白底深字
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            FavoriteButton(isFavorite: true, size: 18, pinkHeart633: true) { fav.toggleArtist(MusicEntity.artistID(a.name)) }   // 633 粉心
        }
        // 633 .artist-row min-height64、padding 8/14、gap12（HStack spacing 已是12）
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(minHeight: 64)
        // 889 两列时每行自带卡底（单列时整块卡底在容器上，这里不加）
        .background(card889 ? SourceInk759.card : Color.clear,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

// MARK: 收藏子页共用头 / 空状态

@MainActor
private func header(_ title: String, _ sub: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 24, weight: .heavy))
        Text(sub).font(.system(size: 12))
            .foregroundStyle(Color.black.opacity(0.55)).monospacedDigit()   // 781 白底深字
    }
}

@MainActor
private func empty(_ title: String, _ hint: String) -> some View {
    VStack(spacing: 10) {
        Image(systemName: "heart").font(.system(size: 34)).foregroundStyle(.black.opacity(0.35))   // 781 白底深字
        Text(title).font(.system(size: 15, weight: .semibold))
        Text(hint).font(.system(size: 12)).foregroundStyle(.black.opacity(0.55))
            .multilineTextAlignment(.center)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 48)
}

// MARK: - 781 音乐白底共用件（597/635 共用件写死白字，文件不在本批范围，白底页用本地版）

/// 781 顶栏居中标题：同 MusicNavTitle635 尺寸（17/700 + 12 上距2），改深字
struct MusicWhiteNavTitle781: View {
    var title: String
    var sub: String?
    var body: some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 17, weight: .bold))
                .foregroundStyle(Color.primary).lineLimit(1).truncationMode(.tail)
            if let sub {
                Text(sub).font(.system(size: 12))
                    .foregroundStyle(Color.black.opacity(0.55))
                    .monospacedDigit().lineLimit(1)
            }
        }
        .multilineTextAlignment(.center)
        .frame(minWidth: 120)
        .accessibilityElement(children: .combine)
    }
}

/// 781 白底播放对：同 MusicSubPlayPair597 尺寸（高44 间距10 字15/600 图标17/15），
/// 随机黑实心白字、播放全部浅灰底黑字（原白胶囊/白16%在白底不可见）
struct MusicWhitePlayPair781: View {
    var disabled = false
    var onPlay: () -> Void
    var onShuffle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            pill("随机播放", "shuffle", iconSize: 17, dark: true, action: onShuffle)
            pill("播放全部", "play.fill", iconSize: 15, dark: false, action: onPlay)
        }
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }

    private func pill(_ title: String, _ icon: String, iconSize: CGFloat,
                      dark: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: iconSize, weight: .semibold))
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(dark ? Color.white : Color.primary)
            .frame(maxWidth: .infinity).frame(height: 44)
            .contentShape(Capsule())
            .background { Capsule().fill(dark ? Color.black : Color.black.opacity(0.06)) }
        }
        .buttonStyle(MusicHomeCardPressStyle())
    }
}
