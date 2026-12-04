import SwiftUI
import AVKit
import MediaPlayer

// MARK: - 专辑页 / 歌手页 / 播放页（1.22.98 重做）

/// 封面主色：专辑页、歌手页、播放页的背景
@MainActor
enum CoverTint {
    private static var cache: [String: UIColor] = [:]

    static func color(_ cover: String?) async -> UIColor? {
        guard let c = cover, !c.isEmpty else { return nil }
        if let v = cache[c] { return v }
        var img = MusicCoverCache.image(c)
        if img == nil, c.hasPrefix("http"), let u = URL(string: c) { img = await MusicCoverCache.load(u) }
        guard let cg = img?.cgImage else { return nil }
        let col = await Task.detached(priority: .utility) { CoverTint.average(cg) }.value
        if let col { cache[c] = col }
        return col
    }

    nonisolated static func average(_ cg: CGImage) -> UIColor? {
        let n = 8
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        var r = 0, g = 0, b = 0
        for i in stride(from: 0, to: px.count, by: 4) { r += Int(px[i]); g += Int(px[i + 1]); b += Int(px[i + 2]) }
        let c = Double(n * n) * 255
        return UIColor(red: Double(r) / c, green: Double(g) / c, blue: Double(b) / c, alpha: 1)
    }

    private static func hsb(_ c: UIColor?) -> (h: CGFloat, s: CGFloat, b: CGFloat) {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard let c, c.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return (0, 0, 0.3) }
        return (h, s, b)
    }

    /// 深色背景（专辑页、歌手页）
    static func dark(_ c: UIColor?) -> Color {
        guard c != nil else { return Color(white: 0.1) }
        let v = hsb(c)
        return Color(hue: v.h, saturation: min(v.s, 0.55), brightness: 0.26)
    }

    /// 播放页：亮封面用浅色背景、深色字
    static func isLight(_ c: UIColor?) -> Bool { c != nil && hsb(c).b > 0.58 }

    static func player(_ c: UIColor?) -> [Color] {
        guard c != nil else { return [Color(white: 0.16), Color(white: 0.07)] }
        let v = hsb(c)
        if isLight(c) {
            return [Color(hue: v.h, saturation: min(v.s, 0.3) * 0.7, brightness: 0.93),
                    Color(hue: v.h, saturation: min(v.s, 0.3), brightness: 0.84)]
        }
        return [Color(hue: v.h, saturation: min(v.s, 0.6), brightness: 0.34),
                Color(hue: v.h, saturation: min(v.s, 0.6), brightness: 0.14)]
    }
}

/// 铺满的封面（专辑页、歌手页顶部大图）
struct MusicCoverFill: View {
    var cover: String?
    @State private var remote: UIImage?

    var body: some View {
        ZStack {
            if let img = MusicCoverCache.image(cover) ?? remote {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [Color(white: 0.25), Color(white: 0.1)], startPoint: .top, endPoint: .bottom)
                Image(systemName: "music.note").font(.system(size: 70)).foregroundStyle(.white.opacity(0.3))
            }
        }
        .task(id: cover) {
            remote = nil
            if let c = cover, c.hasPrefix("http"), let u = URL(string: c) { remote = await MusicCoverCache.load(u) }
        }
    }
}

enum MusicMeta {
    static func minutes(_ s: Double) -> String? {
        guard s >= 60 else { return nil }
        let m = Int(s / 60)
        return m >= 60 ? "\(m / 60) 小时 \(m % 60) 分钟" : "\(m) 分钟"
    }
    @MainActor static func sourceName(_ t: MusicTrack) -> String { SourceStore.shared.source(t.sourceId)?.name ?? "" }
}

/// 卡片里的一行：封面、序号和歌名、歌手 · 时长 · 来源、「…」菜单
struct MusicCardRow: View {
    var track: MusicTrack
    var number: Int?
    var showAlbum = false
    var select: MusicSelect? = nil
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var offline = MusicOffline.shared

    private var subtitle: String {
        var parts: [String] = [track.artist]
        if showAlbum { parts.append(track.album) }
        if let d = track.duration { parts.append(MusicTime.text(d)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        let now = player.current?.id == track.id
        let sel = select?.on == true
        HStack(spacing: 12) {
            Button { if sel { select?.toggle() } else { action() } } label: {
                HStack(spacing: 12) {
                    if sel { MusicCheck(on: select?.picked == true) }
                    MusicCover(cover: track.cover, size: 50, corner: 8)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            if let number { Text("\(number)").monospacedDigit().foregroundStyle(.secondary) }
                            Text(track.title).lineLimit(1).foregroundStyle(now ? Color.pink : .primary)
                            if now {
                                Image(systemName: player.playing ? "speaker.wave.2.fill" : "speaker.fill").font(.caption2).foregroundStyle(.pink)
                            }
                        }
                        .font(.body)
                        HStack(spacing: 4) {
                            Text(subtitle).lineLimit(1)
                            let src = MusicMeta.sourceName(track)
                            if !src.isEmpty {
                                Text("·")
                                Image(systemName: offline.cachedIds.contains(track.id) ? "arrow.down.circle.fill" : "cloud.fill").font(.caption2)
                                Text(src).lineLimit(1)
                            }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if offline.downloading.contains(track.id) { ProgressView().controlSize(.mini) }
            if !sel {
                Menu { TrackMenu(tracks: [track], onSelect: select?.begin) } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(.secondary).frame(width: 34, height: 40)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .contextMenu { if !sel { TrackMenu(tracks: [track], onSelect: select?.begin) } }
    }
}

private struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.06)))
    }
}

private struct RoundIcon: View {
    var system: String
    var on = false
    var body: some View {
        Image(systemName: system).font(.title3.weight(.semibold))
            .foregroundStyle(on ? Color.pink : Color.white)
            .frame(width: 58, height: 58)
            .background(Color.white.opacity(0.14), in: Circle())
    }
}

// MARK: - 专辑页

struct MusicAlbumView: View {
    var albumId: String
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var job = MusicScrapeJob.shared
    @State private var pickCover = false
    @State private var tint: UIColor?
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @ObservedObject private var del = MusicDeleteCenter.shared
    private var aid: String { job.moved[albumId] ?? albumId }
    private func sel(_ t: MusicTrack) -> MusicSelect {
        MusicSelect(on: selecting, picked: picked.contains(t.id),
                    toggle: { if picked.contains(t.id) { picked.remove(t.id) } else { picked.insert(t.id) } },
                    begin: { picked = [t.id]; selecting = true })
    }

    var body: some View {
        let bg = CoverTint.dark(tint)
        let w = Device.windowSize.width
        ScrollView {
            if let a = store.album(aid) {
                VStack(spacing: 0) {
                    MusicCoverFill(cover: a.cover)
                        .frame(width: w, height: min(w, 520))
                        .clipped()
                        .overlay(LinearGradient(stops: [.init(color: bg.opacity(0), location: 0.45), .init(color: bg, location: 1)],
                                                startPoint: .top, endPoint: .bottom))
                    VStack(spacing: 6) {
                        Text(a.title.isEmpty ? "未知专辑" : a.title).font(.title2.bold()).multilineTextAlignment(.center)
                        NavigationLink(value: MusicRoute.artist(a.artist)) {
                            HStack(spacing: 4) { Text(a.artist); Image(systemName: "chevron.right").font(.caption.bold()) }
                                .font(.body.weight(.medium)).foregroundStyle(.white.opacity(0.85))
                        }
                        .buttonStyle(.plain)
                        Text(([a.year.map { String($0) }] + ["\(a.tracks.count) 首歌曲", MusicMeta.minutes(a.duration)]).compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.white.opacity(0.6))
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, -36)
                    let allFav = !a.tracks.isEmpty && a.tracks.allSatisfy { user.isFavorite($0.id) }
                    HStack(spacing: 16) {
                        Button { player.play(a.tracks, shuffled: true) } label: { RoundIcon(system: "shuffle") }
                        Button { player.play(a.tracks) } label: {
                            Label("播放", systemImage: "play.fill").font(.title3.bold()).foregroundStyle(.black)
                                .frame(maxWidth: .infinity).frame(height: 58)
                                .background(Color.white, in: Capsule())
                        }
                        Button {
                            // 专辑收藏 = 整张专辑的歌都收藏
                            for t in a.tracks where user.isFavorite(t.id) == allFav { user.toggleFavorite(t.id) }
                        } label: { RoundIcon(system: allFav ? "heart.fill" : "heart", on: allFav) }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20).padding(.top, 20)
                    let multiDisc = Set(a.tracks.map { $0.disc ?? 1 }).count > 1
                    VStack(spacing: 0) {
                        ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
                            if multiDisc, i == 0 || (a.tracks[i - 1].disc ?? 1) != (t.disc ?? 1) {
                                Text("碟 \(t.disc ?? 1)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                            }
                            MusicCardRow(track: t, number: t.track ?? (i + 1), select: sel(t)) { player.play(a.tracks, start: i) }
                            if i < a.tracks.count - 1 { Divider().overlay(Color.white.opacity(0.08)).padding(.leading, 76) }
                        }
                    }
                    .padding(.vertical, 6)
                    .modifier(CardBackground())
                    .padding(.horizontal, 16).padding(.top, 24)
                }
                .padding(.bottom, 120)
            } else {
                ContentUnavailableView("专辑不存在", systemImage: "music.note").padding(.top, 120)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(bg.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if let a = store.album(aid) {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        TrackMenu(tracks: a.tracks)
                        Button { picked = []; selecting = true } label: { Label("多选删除源文件…", systemImage: "checkmark.circle") }
                        Button { pickCover = true } label: { Label("在线找封面", systemImage: "photo.on.rectangle") }
                        if BookPrefs.shared.asMusic.contains(a.id) {
                            Button { BookPrefs.shared.update(a.id) { $0.asMusic = false } } label: { Label("改回有声书", systemImage: "book") }
                        }
                        if job.albumId == a.id {
                            Button(role: .destructive) { job.cancel() } label: { Label("停止刮削", systemImage: "stop.circle") }
                        } else {
                            Button { job.run(a) } label: { Label("刮削整张专辑（在线匹配）", systemImage: "wand.and.stars") }
                                .disabled(job.albumId != nil)
                        }
                    } label: { Image(systemName: "ellipsis") }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting, let a = store.album(aid) {
                MusicSelectBar(count: picked.count, busy: del.busy,
                               disabledReason: store.scanning != nil ? "正在扫描或读取标签，完成后才能删除" : nil,
                               onCancel: { selecting = false; picked = [] },
                               onAll: { picked = Set(a.tracks.map(\.id)) },
                               onDelete: { MusicDeleteCenter.shared.request(a.tracks.filter { picked.contains($0.id) }) { selecting = false; picked = [] } })
            }
        }
        .overlay(alignment: .bottom) {
            if job.albumId != nil, job.albumId == aid || job.albumId == albumId {
                Text(job.progress).font(.footnote).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.black.opacity(0.75), in: Capsule()).padding(.bottom, 90)
            }
        }
        .alert("整张专辑刮削", isPresented: Binding(get: { job.result != nil }, set: { if !$0 { job.result = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(job.result ?? "") }
        .sheet(isPresented: $pickCover) {
            if let a = store.album(aid) { CoverPickerView(albumKey: a.id, album: a.title, artist: a.artist) }
        }
        .task(id: store.album(aid)?.cover) { tint = await CoverTint.color(store.album(aid)?.cover) }
    }
}

// MARK: - 歌手页

enum MusicArtistData {
    /// 新专辑在前（没年份的放后面）
    @MainActor static func albums(_ name: String) -> [MusicAlbum] {
        (MusicStore.shared.artists.first { $0.name == name }?.albums ?? []).sorted {
            switch ($0.year, $1.year) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
    }
    /// 本机播放次数多的在前；都没听过就按专辑顺序
    @MainActor static func songs(_ albums: [MusicAlbum]) -> (list: [MusicTrack], played: Bool) {
        let all = albums.flatMap(\.tracks)
        let plays = MusicUserData.shared.plays
        let played = all.filter { (plays[$0.id] ?? 0) > 0 }.sorted { (plays[$0.id] ?? 0) > (plays[$1.id] ?? 0) }
        if played.isEmpty { return (all, false) }
        let rest = all.filter { (plays[$0.id] ?? 0) == 0 }
        return (played + rest, true)
    }
}

struct MusicArtistView: View {
    var name: String
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @State private var tint: UIColor?
    /// 多选：歌曲存歌曲 id，专辑存 "album:" + 专辑 id
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @ObservedObject private var del = MusicDeleteCenter.shared
    private func flip(_ k: String) { if picked.contains(k) { picked.remove(k) } else { picked.insert(k) } }
    private func sel(_ t: MusicTrack) -> MusicSelect {
        MusicSelect(on: selecting, picked: picked.contains(t.id), toggle: { flip(t.id) }, begin: { picked = [t.id]; selecting = true })
    }
    private func pickedTracks(_ albums: [MusicAlbum]) -> [MusicTrack] {
        var seen = Set<String>()
        var out: [MusicTrack] = []
        for a in albums {
            let whole = picked.contains("album:" + a.id)
            for t in a.tracks where (whole || picked.contains(t.id)) && seen.insert(t.id).inserted { out.append(t) }
        }
        return out
    }

    var body: some View {
        let albums = MusicArtistData.albums(name)
        let all = albums.flatMap(\.tracks)
        let songs = MusicArtistData.songs(albums)
        let top = Array(songs.list.prefix(6))
        let latest = albums.first
        let bg = CoverTint.dark(tint)
        let w = Device.windowSize.width
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MusicCoverFill(cover: latest?.cover)
                    .frame(width: w, height: min(w * 0.95, 520))
                    .clipped()
                    .overlay(LinearGradient(stops: [.init(color: bg.opacity(0), location: 0.4), .init(color: bg, location: 1)],
                                            startPoint: .top, endPoint: .bottom))
                    .overlay(alignment: .bottom) {
                        Text(name).font(.system(size: 40, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.6)
                            .multilineTextAlignment(.center).padding(.horizontal, 24).padding(.bottom, 8)
                    }
                HStack(spacing: 12) {
                    Button { player.play(all) } label: {
                        Label("播放", systemImage: "play.fill").font(.headline).foregroundStyle(.black)
                            .frame(maxWidth: .infinity).frame(height: 54).background(Color.white, in: Capsule())
                    }
                    Button { player.play(all, shuffled: true) } label: {
                        Label("随机播放", systemImage: "shuffle").font(.headline).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 54).background(Color.white.opacity(0.14), in: Capsule())
                    }
                }
                .buttonStyle(.plain)
                .disabled(all.isEmpty)
                .padding(.horizontal, 16).padding(.top, 16)

                if let a = latest {
                    NavigationLink(value: MusicRoute.album(a.id)) {
                        HStack(spacing: 16) {
                            MusicCover(cover: a.cover, size: 116, corner: 14)
                            VStack(alignment: .leading, spacing: 4) {
                                if let y = a.year { Text(String(y)).font(.subheadline).foregroundStyle(.secondary) }
                                Text(a.title.isEmpty ? "未知专辑" : a.title).font(.headline).lineLimit(2)
                                Text("\(a.tracks.count) 首歌曲").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .modifier(CardBackground())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16).padding(.top, 22)
                }

                if !top.isEmpty {
                    header(songs.played ? "常听歌曲" : "歌曲", MusicRoute.artistSongs(name))
                    VStack(spacing: 0) {
                        ForEach(Array(top.enumerated()), id: \.element.id) { i, t in
                            MusicCardRow(track: t, number: i + 1, showAlbum: true, select: sel(t)) { player.play(songs.list, start: i) }
                            if i < top.count - 1 { Divider().overlay(Color.white.opacity(0.08)).padding(.leading, 76) }
                        }
                    }
                    .padding(.vertical, 6)
                    .modifier(CardBackground())
                    .padding(.horizontal, 16)
                }

                if !albums.isEmpty {
                    header("专辑", MusicRoute.artistAlbums(name))
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(albums) { a in
                                let tile = VStack(alignment: .leading, spacing: 4) {
                                    MusicCover(cover: a.cover, size: 168, corner: 14)
                                        .overlay(alignment: .topTrailing) {
                                            if selecting { MusicCheck(on: picked.contains("album:" + a.id)).padding(6).background(Circle().fill(.black.opacity(0.35)).padding(4)) }
                                        }
                                    Text(a.title.isEmpty ? "未知专辑" : a.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                    Text(a.year.map { String($0) } ?? "\(a.tracks.count) 首").font(.caption).foregroundStyle(.secondary)
                                }
                                .frame(width: 168)
                                if selecting {
                                    Button { flip("album:" + a.id) } label: { tile }.buttonStyle(.plain)
                                } else {
                                    NavigationLink(value: MusicRoute.album(a.id)) { tile }
                                        .buttonStyle(.plain)
                                        .contextMenu { TrackMenu(tracks: a.tracks, onSelect: { picked = ["album:" + a.id]; selecting = true }) }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .padding(.bottom, 120)
        }
        .ignoresSafeArea(edges: .top)
        .background(bg.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if !all.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        TrackMenu(tracks: all)
                        Button { picked = []; selecting = true } label: { Label("多选删除源文件…", systemImage: "checkmark.circle") }
                    } label: { Image(systemName: "ellipsis") }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                MusicSelectBar(count: pickedTracks(albums).count, busy: del.busy,
                               disabledReason: store.scanning != nil ? "正在扫描或读取标签，完成后才能删除" : nil,
                               onCancel: { selecting = false; picked = [] },
                               onAll: { picked = Set(albums.map { "album:" + $0.id }) },
                               onDelete: { MusicDeleteCenter.shared.request(pickedTracks(albums)) { selecting = false; picked = [] } })
            }
        }
        .task(id: latest?.cover) { tint = await CoverTint.color(latest?.cover) }
    }

    private func header(_ title: String, _ route: MusicRoute) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title2.bold())
            Spacer()
            NavigationLink(value: route) { Text("查看全部").font(.body.weight(.medium)).foregroundStyle(.white.opacity(0.85)) }
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 20).padding(.top, 30).padding(.bottom, 12)
    }
}

/// 歌手页 › 查看全部歌曲
struct MusicArtistSongsView: View {
    var name: String
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @ObservedObject private var del = MusicDeleteCenter.shared

    var body: some View {
        let songs = MusicArtistData.songs(MusicArtistData.albums(name))
        List {
            Section {
                HStack(spacing: 12) {
                    Button { player.play(songs.list) } label: { Label("播放", systemImage: "play.fill").frame(maxWidth: .infinity) }
                    Button { player.play(songs.list, shuffled: true) } label: { Label("随机", systemImage: "shuffle").frame(maxWidth: .infinity) }
                }
                .buttonStyle(.bordered).controlSize(.large).disabled(songs.list.isEmpty)
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(Array(songs.list.enumerated()), id: \.element.id) { i, t in
                    TrackRow(track: t, showCover: true,
                             select: MusicSelect(on: selecting, picked: picked.contains(t.id),
                                                 toggle: { if picked.contains(t.id) { picked.remove(t.id) } else { picked.insert(t.id) } },
                                                 begin: { picked = [t.id]; selecting = true })) { player.play(songs.list, start: i) }
                }
            } header: {
                if songs.played { Text("按播放次数") }
            }
        }
        .navigationTitle(name)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    TrackMenu(tracks: songs.list)
                    Button { picked = []; selecting = true } label: { Label("多选删除源文件…", systemImage: "checkmark.circle") }
                } label: { Image(systemName: "ellipsis") }
                .disabled(songs.list.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                MusicSelectBar(count: picked.count, busy: del.busy,
                               disabledReason: store.scanning != nil ? "正在扫描或读取标签，完成后才能删除" : nil,
                               onCancel: { selecting = false; picked = [] },
                               onAll: { picked = Set(songs.list.map(\.id)) },
                               onDelete: { MusicDeleteCenter.shared.request(songs.list.filter { picked.contains($0.id) }) { selecting = false; picked = [] } })
            }
        }
    }
}

/// 歌手页 › 查看全部专辑
struct MusicArtistAlbumsView: View {
    var name: String
    @ObservedObject private var store = MusicStore.shared
    private let cols = [GridItem(.adaptive(minimum: Device.isPad ? 170 : 150), spacing: 16)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: cols, spacing: 18) {
                ForEach(MusicArtistData.albums(name)) { a in
                    NavigationLink(value: MusicRoute.album(a.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            MusicCover(cover: a.cover)
                            Text(a.title.isEmpty ? "未知专辑" : a.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            Text([a.year.map { String($0) }, "\(a.tracks.count) 首"].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .padding(.bottom, 90)
        }
        .navigationTitle("\(name) 的专辑")
    }
}

// MARK: - 播放页

/// 系统音量（拖动直接改手机音量）
struct SystemVolumeSlider: UIViewRepresentable {
    var tint: UIColor
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.tintColor = tint
        return v
    }
    func updateUIView(_ v: MPVolumeView, context: Context) { v.tintColor = tint }
}

/// AirPlay / 蓝牙输出选择
struct RoutePickerButton: UIViewRepresentable {
    var tint: UIColor
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = tint
        v.activeTintColor = .systemPink
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) { v.tintColor = tint }
}

struct NowPlayingView: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var tint: UIColor?
    @State private var goto: MusicGoto?
    @State private var scrape: MusicTrack?

    var body: some View {
        let light = CoverTint.isLight(tint)
        let fg: Color = light ? .black : .white
        let fgUI: UIColor = light ? .black : .white
        VStack(spacing: 0) {
            Capsule().fill(Color.primary.opacity(0.25)).frame(width: 40, height: 5).padding(.top, 8)
            if let t = player.current {
                if showLyrics {
                    LyricsPane().frame(maxHeight: .infinity)
                } else {
                    Spacer(minLength: 12)
                    MusicCover(cover: t.cover, size: min(Device.windowSize.width - 56, 400), corner: 12)
                        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                        .onTapGesture { withAnimation { showLyrics = true } }
                    Spacer(minLength: 12)
                }
                // 歌名、收藏、菜单
                HStack(alignment: .center, spacing: 14) {
                    Text(t.title).font(.title2.bold()).lineLimit(1)
                    Spacer(minLength: 8)
                    Button { user.toggleFavorite(t.id) } label: {
                        Image(systemName: user.isFavorite(t.id) ? "heart.fill" : "heart").font(.title2)
                            .foregroundStyle(user.isFavorite(t.id) ? Color.pink : fg)
                    }
                    Menu {
                        TrackMenu(tracks: [t])
                        Divider()
                        if MusicStore.shared.kind(of: t) == .music {
                            if !t.albumArtistName.isEmpty {
                                Button { goto = MusicGoto(route: .artist(t.albumArtistName)) } label: { Label("前往艺术家", systemImage: "music.mic") }
                            }
                            Button { goto = MusicGoto(route: .album(t.albumKey)) } label: { Label("前往专辑", systemImage: "square.stack") }
                        } else {
                            Button { goto = MusicGoto(route: .book(t.albumKey)) } label: { Label("前往专辑", systemImage: "square.stack") }
                        }
                        Button { scrape = t } label: { Label("刮削元数据", systemImage: "wand.and.stars") }
                        Button { player.searchLyricsOnline() } label: { Label("在线搜索歌词", systemImage: "text.magnifyingglass") }
                    } label: {
                        Image(systemName: "ellipsis").font(.title2.weight(.semibold)).foregroundStyle(fg).frame(width: 36, height: 36)
                    }
                }
                .padding(.horizontal, 28)
                Text([t.artist, t.album].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.title3).foregroundStyle(.secondary).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28).padding(.top, 6)
                if let e = player.error {
                    Text(e).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28)
                }
                scrubber.padding(.horizontal, 28).padding(.top, 22)
                HStack {
                    Text(MusicTime.text(scrub ?? player.elapsed))
                    Spacer()
                    if !player.quality.isEmpty {
                        Text(player.quality).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.35)))
                    }
                    Spacer()
                    Text("-" + MusicTime.text(max(0, player.duration - (scrub ?? player.elapsed))))
                }
                .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                .padding(.horizontal, 28).padding(.top, 10)
                // 播放控制
                HStack {
                    Button { player.cycleMode() } label: { Image(systemName: player.mode.icon).font(.title3).frame(width: 44, height: 44) }
                        .accessibilityLabel(player.mode.title)
                    Spacer()
                    Button { player.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 34)) }
                    Spacer()
                    Button { player.toggle() } label: {
                        ZStack {
                            Circle().fill(fg).frame(width: 80, height: 80)
                            if player.loading {
                                ProgressView().tint(light ? .white : .black)
                            } else {
                                Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 32))
                                    .foregroundStyle(light ? Color.white : Color.black)
                                    .offset(x: player.playing ? 0 : 2)
                            }
                        }
                    }
                    Spacer()
                    Button { player.next() } label: { Image(systemName: "forward.fill").font(.system(size: 34)) }
                    Spacer()
                    Text(player.mode.title).font(.caption2).foregroundStyle(.secondary).frame(width: 44).lineLimit(2).minimumScaleFactor(0.7)
                }
                .foregroundStyle(fg)
                .padding(.horizontal, 28).padding(.top, 18)
                // 音量
                HStack(spacing: 12) {
                    Image(systemName: "speaker.fill").font(.caption)
                    SystemVolumeSlider(tint: fgUI).frame(height: 34)
                    Image(systemName: "speaker.wave.3.fill").font(.caption)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 28).padding(.top, 14)
                // 歌词、输出设备、队列
                HStack {
                    Button { withAnimation { showLyrics.toggle() } } label: {
                        Image(systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble").font(.title2)
                            .foregroundStyle(showLyrics ? Color.pink : Color.secondary)
                    }
                    Spacer()
                    RoutePickerButton(tint: fgUI.withAlphaComponent(0.6)).frame(width: 44, height: 44)
                    Spacer()
                    Button { showQueue = true } label: { Image(systemName: "list.bullet").font(.title2).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 48).padding(.top, 14)
                HStack(spacing: 6) {
                    Image(systemName: "cloud.fill")
                    Text([MusicMeta.sourceName(t), player.engine].filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
                }
                .font(.footnote).foregroundStyle(.secondary)
                .padding(.top, 10)
            } else {
                Spacer()
                Text("没有在播放").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.bottom, 16)
        .environment(\.colorScheme, light ? .light : .dark)
        .presentationDragIndicator(.hidden)
        .presentationBackground {
            LinearGradient(colors: CoverTint.player(tint), startPoint: .top, endPoint: .bottom)
        }
        .task(id: player.current?.cover) { tint = await CoverTint.color(player.current?.cover) }
        .sheet(item: $goto) { g in
            NavigationStack {
                MusicRouteView(route: g.route)
                    .navigationDestination(for: MusicRoute.self) { MusicRouteView(route: $0) }
                    .toolbar { ToolbarItem(placement: .topBarLeading) { Button { goto = nil } label: { Image(systemName: "chevron.down") } } }
            }
            .modifier(MusicDeleteHost())
        }
        .sheet(item: $scrape) { MusicScrapeSheet(track: $0) }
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
            .modifier(MusicDeleteHost())
            .presentationDetents([.medium, .large])
        }
    }

    /// 粗进度条：按住拖动，松手跳转
    private var scrubber: some View {
        GeometryReader { g in
            let dur = max(player.duration, 1)
            let frac = min(1, max(0, (scrub ?? player.elapsed) / dur))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.18))
                Capsule().fill(Color.primary.opacity(0.8)).frame(width: max(8, g.size.width * frac))
            }
            .frame(height: scrub == nil ? 8 : 12)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in scrub = min(1, max(0, v.location.x / max(g.size.width, 1))) * dur }
                .onEnded { _ in
                    if let s = scrub { player.seek(s) }
                    scrub = nil
                })
            .animation(.easeOut(duration: 0.15), value: scrub == nil)
        }
        .frame(height: 24)
    }
}
