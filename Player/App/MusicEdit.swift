import SwiftUI
import PhotosUI

// MARK: - 1.23.28 音乐长按：专辑 / 单曲 编辑标签、刮削、换封面
// 长按菜单里不能直接弹 sheet（菜单关掉时 sheet 跟着没了），所以统一放到 MusicEditCenter，由 MusicEditHost 弹出。

@MainActor
final class MusicEditCenter: ObservableObject {
    static let shared = MusicEditCenter()
    enum Sheet: Identifiable {
        case album(MusicAlbum), track(MusicTrack), scrape(MusicTrack), onlineCover(MusicAlbum)
        var id: String {
            switch self {
            case .album(let a): return "a:" + a.id
            case .track(let t): return "t:" + t.id
            case .scrape(let t): return "s:" + t.id
            case .onlineCover(let a): return "c:" + a.id
            }
        }
    }
    @Published var sheet: Sheet?
    @Published var photoFor: String?
    @Published var pickPhoto = false

    func show(_ s: Sheet) {
        // 等长按菜单收起再弹
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.sheet = s }
    }
    func pickCover(_ albumKey: String) {
        photoFor = albumKey
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.pickPhoto = true }
    }
}

struct MusicEditHost: ViewModifier {
    @ObservedObject private var c = MusicEditCenter.shared
    @State private var item: PhotosPickerItem?
    func body(content: Content) -> some View {
        content
            .sheet(item: $c.sheet) { s in
                switch s {
                case .album(let a): MusicAlbumEditSheet(album: a)
                case .track(let t): MusicTrackEditSheet(track: t)
                case .scrape(let t): MusicScrapeSheet(track: t)
                case .onlineCover(let a): CoverPickerView(albumKey: a.id, album: a.title, artist: a.artist)
                }
            }
            .photosPicker(isPresented: $c.pickPhoto, selection: $item, matching: .images)
            .onChange(of: item) { _, it in
                guard let it, let key = c.photoFor else { return }
                Task {
                    if let d = try? await it.loadTransferable(type: Data.self) {
                        _ = MusicStore.shared.setAlbumCover(key, data: d, manual: true)
                        MusicPlayer.shared.refreshInfo(MusicStore.shared.tracks.filter { $0.albumKey == key })
                    }
                    item = nil
                    c.photoFor = nil
                }
            }
    }
}

extension MusicStore {
    /// 音乐单曲「编辑标签」：歌名 / 歌手 / 专辑 / 曲序，之后读标签、重新扫描都不覆盖
    func editMusicTrack(_ id: String, title: String, artist: String, album: String, track: Int?) {
        guard let j = tracks.firstIndex(where: { $0.id == id }) else { return }
        var t = tracks[j]
        t.title = title
        if !artist.isEmpty { t.artist = artist }
        if !album.isEmpty { t.album = album }
        t.track = track
        t.metaManual = true
        let old = t.albumKey
        t.clearGroup()
        tracks[j] = t
        applyGrouping(before: [id: old])
        save()
        MusicPlayer.shared.refreshInfo([t])
    }
}

/// 专辑长按菜单
struct MusicAlbumMenu: View {
    var album: MusicAlbum
    var onSelect: (() -> Void)? = nil
    var body: some View {
        let ts = album.tracks
        Section {
            Button { MusicPlayer.shared.play(ts) } label: { Label("播放", systemImage: "play.fill") }
            Button { MusicPlayer.shared.play(ts, shuffled: true) } label: { Label("随机播放", systemImage: "shuffle") }
        }
        if !ts.contains(where: RadioStore.isRadio) {
            Section {
                Button { MusicEditCenter.shared.show(.album(album)) } label: { Label("编辑标签", systemImage: "pencil") }
                Button { MusicScrapeJob.shared.run(album) } label: { Label("刮削元数据（整张专辑）", systemImage: "wand.and.stars") }
                    .disabled(MusicScrapeJob.shared.albumId != nil)
                Button { MusicEditCenter.shared.pickCover(album.id) } label: { Label("更换封面（相册）", systemImage: "photo") }
                Button { MusicEditCenter.shared.show(.onlineCover(album)) } label: { Label("在线找封面", systemImage: "photo.on.rectangle") }
            }
        }
        TrackMenu(tracks: ts, onSelect: onSelect)
    }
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
            Form {
                Section {
                    TextField("专辑名", text: $title)
                    TextField("专辑艺人", text: $artist)
                    TextField("年份", text: $year).keyboardType(.numberPad)
                } header: { Text("\(album.tracks.count) 首") } footer: { Text("只改 App 里的信息，不改网盘上的文件。改过之后重新扫描、读标签都不会覆盖。") }
            }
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

/// 单曲编辑标签：歌名 / 歌手 / 专辑 / 曲序
struct MusicTrackEditSheet: View {
    var track: MusicTrack
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var number = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("歌名", text: $title)
                    TextField("歌手", text: $artist)
                    TextField("专辑", text: $album)
                    TextField("曲序", text: $number).keyboardType(.numberPad)
                } header: { Text(track.file.name) } footer: { Text("只改 App 里的信息，不改网盘上的文件。改过之后重新扫描、读标签都不会覆盖。") }
                Section {
                    Button { MusicEditCenter.shared.show(.scrape(track)); dismiss() } label: { Label("刮削元数据", systemImage: "wand.and.stars") }
                }
            }
            .navigationTitle("编辑标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        MusicStore.shared.editMusicTrack(track.id, title: title.trimmed.isEmpty ? track.title : title.trimmed,
                                                         artist: artist.trimmed, album: album.trimmed, track: Int(number.trimmed))
                        dismiss()
                    }
                }
            }
            .onAppear {
                title = track.title
                artist = track.artist == "未知歌手" ? "" : track.artist
                album = track.album
                number = track.track.map(String.init) ?? ""
            }
        }
    }
}
