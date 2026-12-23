import SwiftUI
import PhotosUI

// MARK: - 1.23.28 音乐长按：专辑 / 单曲 编辑标签、刮削、换封面
// 长按菜单里不能直接弹 sheet（菜单关掉时 sheet 跟着没了），所以统一放到 MusicEditCenter，由 MusicEditHost 弹出。

@MainActor
final class MusicEditCenter: ObservableObject {
    static let shared = MusicEditCenter()
    enum Sheet: Identifiable {
        case album(MusicAlbum), track(MusicTrack), scrape(MusicTrack), onlineCover(MusicAlbum), scrapeAlbum(MusicAlbum)
        var id: String {
            switch self {
            case .album(let a): return "a:" + a.id
            case .track(let t): return "t:" + t.id
            case .scrape(let t): return "s:" + t.id
            case .onlineCover(let a): return "c:" + a.id
            case .scrapeAlbum(let a): return "sa:" + a.id
            }
        }
    }
    @Published var sheet: Sheet?
    @Published var photoFor: String?
    @Published var pickPhoto = false
    /// 785 打开时所在页是否音乐白页（宿主在根部/播放层，入口页环境传不进来，
    /// 调用方按钮处捕获；白页进编辑/刮削弹窗白底深字，深页进原海军蓝）
    @Published private(set) var white785 = false

    func show(_ s: Sheet, white785: Bool = false) {
        self.white785 = white785
        // 等长按菜单收起再弹
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.sheet = s }
    }
    func pickCover(_ albumKey: String) {
        photoFor = albumKey
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.pickPhoto = true }
    }
}

/// 1.23.148 弹窗宿主栈：根视图、播放页、播放页里的专辑弹窗……每层都挂了宿主，以前它们同时弹，
/// 根视图一弹就把播放页顶掉（播放页里点「刮削元数据」→ 播放页关掉、跳专辑页、弹窗再弹一次）。
/// 现在只有最上层（最后出现、还没消失的）那个宿主负责弹。
@MainActor
final class HostStack: ObservableObject {
    @Published private(set) var ids: [UUID] = []
    func push(_ id: UUID) { ids.removeAll { $0 == id }; ids.append(id) }
    func pop(_ id: UUID) { ids.removeAll { $0 == id } }
    func isTop(_ id: UUID) -> Bool { ids.last == id }
    static let edit = HostStack()
    static let delete = HostStack()
}

struct MusicEditHost: ViewModifier {
    @ObservedObject private var c = MusicEditCenter.shared
    @ObservedObject private var stack = HostStack.edit
    @State private var me = UUID()
    @State private var item: PhotosPickerItem?
    func body(content: Content) -> some View {
        content
            .onAppear { stack.push(me) }
            .onDisappear { stack.pop(me) }
            .sheet(item: Binding(get: { stack.isTop(me) ? c.sheet : nil }, set: { if $0 == nil { c.sheet = nil } })) { s in
                // 785 把入口捕获的白页标记+浅/深环境注入弹窗（musicSheetPage785 据此翻色）；
                // 在线找封面不在本批范围，恒深色原样，不随白页翻
                switch s {
                case .album(let a): MusicAlbumEditSheet(album: a).sheetSize623(.large, corner787: 38)
                        .environment(\.isWhitePage758, c.white785)
                        .environment(\.colorScheme, c.white785 ? .light : .dark)
                case .track(let t): MusicTrackEditSheet(track: t).sheetSize623(.large, corner787: 38)
                        .environment(\.isWhitePage758, c.white785)
                        .environment(\.colorScheme, c.white785 ? .light : .dark)
                case .scrape(let t): MusicScrapeSheet(track: t).sheetSize623(.fixed, corner787: 38)
                        .environment(\.isWhitePage758, c.white785)
                        .environment(\.colorScheme, c.white785 ? .light : .dark)
                case .onlineCover(let a): CoverPickerView(albumKey: a.id, album: a.title, artist: a.artist).sheetSize623(.fixed, corner787: 38)
                        .environment(\.isWhitePage758, false)
                        .environment(\.colorScheme, .dark)
                case .scrapeAlbum(let a): MusicAlbumScrapeSheet(album: a).sheetSize623(.large, corner787: 38)
                        .environment(\.isWhitePage758, c.white785)
                        .environment(\.colorScheme, c.white785 ? .light : .dark)
                }
            }
            .photosPicker(isPresented: Binding(get: { stack.isTop(me) && c.pickPhoto }, set: { c.pickPhoto = $0 }), selection: $item, matching: .images)
            .onChange(of: item) { _, it in
                guard let it, let key = c.photoFor else { return }
                Task {
                    if let d = try? await it.loadTransferable(type: Data.self) {
                        _ = MusicStore.shared.setAlbumCover(key, data: d, manual: true)
                        MusicPlayer.shared.refreshInfo(MusicStore.allTracks.filter { $0.albumKey == key })
                    }
                    item = nil
                    c.photoFor = nil
                }
            }
    }
}

extension MusicStore {
    /// 音乐单曲「编辑标签」：歌名 / 歌手 / 专辑 / 专辑艺人 / 年份 / 曲序 / 碟号 / 流派，之后读标签、重新扫描都不覆盖
    func editMusicTrack(_ id: String, title: String, artist: String, album: String, track: Int?,
                        albumArtist: String? = nil, year: Int? = nil, disc: Int? = nil, genre: String? = nil) {
        if let o = MusicStore.store(ofTrack: id), o !== self {
            o.editMusicTrack(id, title: title, artist: artist, album: album, track: track, albumArtist: albumArtist, year: year, disc: disc, genre: genre); return
        }
        guard let j = tracks.firstIndex(where: { $0.id == id }) else { return }
        var t = tracks[j]
        t.title = title
        if !artist.isEmpty { t.artist = artist }
        if !album.isEmpty { t.album = album }
        t.track = track
        if let albumArtist { t.albumArtist = albumArtist.isEmpty ? nil : albumArtist }
        if let year { t.year = year > 0 ? year : nil }
        if let disc { t.disc = disc > 0 ? disc : nil }
        if let genre { t.genre = genre.isEmpty ? nil : genre }
        t.metaManual = true
        let old = t.albumKey
        t.clearGroup()
        tracks[j] = t
        applyGrouping(before: [id: old])
        save()
        MusicPlayer.shared.refreshInfo(tracks.filter { $0.id == id })
    }
}

/// 专辑长按菜单（顺序见 TrackMenu）
struct MusicAlbumMenu: View {
    var album: MusicAlbum
    var onSelect: (() -> Void)? = nil
    var body: some View { TrackMenu(tracks: album.tracks, onSelect: onSelect, album: album) }
}

/// 专辑编辑标签：专辑名 / 专辑艺人 / 年份
struct MusicAlbumEditSheet: View {
    var album: MusicAlbum
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var year = ""

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    TextField("专辑名", text: $title)
                    TextField("专辑艺人", text: $artist)
                    TextField("年份", text: $year).keyboardType(.numberPad)
                } header: { Text("\(album.tracks.count) 首") } footer: { Text("只改 App 里的信息，不改网盘上的文件。改过之后重新扫描、读标签都不会覆盖。") }
            }.glassRows() }.musicSheetPage785()   // 785 白页进白底/深页进原海军蓝（原 glassPage 写死深底漏网）
            .navigationTitle("编辑专辑标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        MusicStore.shared.editBook(album.id, title: title.trimmed.isEmpty ? album.title : title.trimmed,
                                                   author: artist.trimmed.isEmpty ? album.artist : artist.trimmed,
                                                   narrator: "", year: Int(year.trimmed))
                        dismiss()
                    }
                }
            }
            .onAppear {
                title = album.title
                artist = album.artist == "未知歌手" ? "" : album.artist
                year = album.year.map(String.init) ?? ""
            }
        }
    }
}

/// 单曲编辑标签（1.23.64 补全：专辑艺人、年份、碟号、流派，并显示文件格式信息）
struct MusicTrackEditSheet: View {
    var track: MusicTrack
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isWhitePage758) private var white785   // 785 转刮削弹窗保持同一浅/深
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var albumArtist = ""
    @State private var year = ""
    @State private var number = ""
    @State private var disc = ""
    @State private var genre = ""

    private func row(_ label: String, _ text: Binding<String>, num: Bool = false) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary).frame(width: 72, alignment: .leading)
            TextField(label, text: text).keyboardType(num ? .numberPad : .default)
        }
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    row("歌名", $title)
                    row("歌手", $artist)
                    row("专辑", $album)
                    row("专辑艺人", $albumArtist)
                } header: { Text(track.file.name) }
                Section {
                    row("年份", $year, num: true)
                    row("曲序", $number, num: true)
                    row("碟号", $disc, num: true)
                    row("流派", $genre)
                } footer: { Text("只改 App 里的信息，不改网盘上的文件。改过之后重新扫描、读标签都不会覆盖。") }
                Section {
                    Button { MusicEditCenter.shared.show(.scrape(track), white785: white785); dismiss() } label: { Label("刮削元数据", systemImage: "wand.and.stars") }
                }
            }.glassRows() }.musicSheetPage785()   // 785 白页进白底/深页进原海军蓝（原 glassPage 写死深底漏网）
            .navigationTitle("编辑标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        MusicStore.shared.editMusicTrack(track.id, title: title.trimmed.isEmpty ? track.title : title.trimmed,
                                                         artist: artist.trimmed, album: album.trimmed, track: Int(number.trimmed),
                                                         albumArtist: albumArtist.trimmed, year: Int(year.trimmed) ?? 0,
                                                         disc: Int(disc.trimmed) ?? 0, genre: genre.trimmed)
                        dismiss()
                    }
                }
            }
            .onAppear {
                let t = MusicStore.track(track.id) ?? track
                title = t.title
                artist = t.artist == "未知歌手" ? "" : t.artist
                album = t.album
                albumArtist = t.albumArtist ?? ""
                year = t.year.map(String.init) ?? ""
                number = t.track.map(String.init) ?? ""
                disc = t.disc.map(String.init) ?? ""
                genre = t.genre ?? ""
            }
        }
    }
}
