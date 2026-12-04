import SwiftUI

// MARK: - 手动刮削音乐元数据（播放页 … ›「刮削元数据」）
// 只在用户点了才查，不自动刮削；平时以文件自带的标签为准。数据来自 iTunes Search（先中国区后美区）。
// 选中后写入 metaManual，之后读标签只更新时长，不再改回去。

struct MusicSongHit: Identifiable, Hashable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var albumArtist: String
    var year: Int?
    var track: Int?
    var disc: Int?
    var art: URL?
}

enum MusicScrape {
    static func search(_ term: String) async -> [MusicSongHit] {
        let term = term.trimmed
        guard !term.isEmpty else { return [] }
        var out: [MusicSongHit] = []
        for country in ["cn", "us"] {
            var c = URLComponents(string: "https://itunes.apple.com/search")!
            c.queryItems = [.init(name: "term", value: term), .init(name: "entity", value: "song"),
                            .init(name: "limit", value: "25"), .init(name: "country", value: country)]
            guard let u = c.url else { continue }
            var r = URLRequest(url: u, timeoutInterval: 12)
            r.setValue("HarkPlayer/1.0 (https://github.com/jaksonou0315-hub/HarkPlayer)", forHTTPHeaderField: "User-Agent")
            guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let rs = o["results"] as? [[String: Any]] else { continue }
            for x in rs {
                guard let title = x["trackName"] as? String else { continue }
                let id = country + ":" + String(x["trackId"] as? Int ?? out.count)
                let artist = x["artistName"] as? String ?? ""
                let art = (x["artworkUrl100"] as? String).flatMap { URL(string: $0.replacingOccurrences(of: "100x100bb", with: "600x600bb")) }
                let year = (x["releaseDate"] as? String).flatMap { Int($0.prefix(4)) }
                out.append(MusicSongHit(id: id, title: title, artist: artist, album: x["collectionName"] as? String ?? "",
                                        albumArtist: x["collectionArtistName"] as? String ?? artist, year: year,
                                        track: x["trackNumber"] as? Int, disc: x["discNumber"] as? Int, art: art))
            }
            if !out.isEmpty { break }
        }
        return out
    }
}

extension MusicStore {
    /// 写入刮削结果。wholeAlbum：同文件夹同专辑的其他歌一起改专辑名、专辑艺人、年份和封面。
    func applyScrape(_ id: String, _ h: MusicSongHit, wholeAlbum: Bool) async -> Bool {
        var coverName: String?
        if let u = h.art, let (d, _) = try? await URLSession.shared.data(from: u) {
            let jpg = await Task.detached(priority: .userInitiated) { MusicStore.shrinkArt(d) }.value
            if let jpg {
                let name = Hash.md5("scrape:" + h.id + ":" + h.album) + ".jpg"
                if (try? jpg.write(to: Self.coverDir.appendingPathComponent(name))) != nil { coverName = name }
            }
        }
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return false }
        var all = tracks
        let old = all[i]
        func fillAlbum(_ t: inout MusicTrack) {
            if !h.album.isEmpty { t.album = h.album }
            if !h.albumArtist.isEmpty { t.albumArtist = h.albumArtist }
            if let y = h.year { t.year = y }
            if let c = coverName { t.cover = c; t.coverManual = true }
            t.tagged = true
            t.metaManual = true
        }
        all[i].title = h.title
        if !h.artist.isEmpty { all[i].artist = h.artist }
        if let n = h.track, n > 0 { all[i].track = n }
        if let n = h.disc, n > 0 { all[i].disc = n }
        fillAlbum(&all[i])
        var touched = [all[i]]
        if wholeAlbum {
            for j in all.indices where j != i && all[j].folderId == old.folderId && all[j].albumKey == old.albumKey {
                fillAlbum(&all[j])
                touched.append(all[j])
            }
        }
        tracks = all
        save()
        MusicPlayer.shared.refreshInfo(touched)
        return true
    }
}

struct MusicScrapeSheet: View {
    var track: MusicTrack
    @Environment(\.dismiss) private var dismiss
    @State private var term = ""
    @State private var hits: [MusicSongHit] = []
    @State private var loading = false
    @State private var searched = false
    @State private var wholeAlbum = true
    @State private var applying = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("歌名 歌手", text: $term).submitLabel(.search).onSubmit { search() }
                        Button("搜索") { search() }.disabled(term.trimmed.isEmpty || loading)
                    }
                    Toggle("同专辑的其他歌一起改专辑、年份和封面", isOn: $wholeAlbum)
                } header: {
                    Text("现在：\(track.title) · \(track.artist)" + (track.album.isEmpty ? "" : " · \(track.album)"))
                } footer: {
                    Text("只在你点了才查。数据来自 Apple Music（iTunes Search），先中国区后美区。选中一条会覆盖歌名、歌手、专辑、年份、曲序和封面，以后重新读标签也不会改回去。")
                }
                Section {
                    if loading {
                        HStack { Spacer(); ProgressView(); Spacer() }
                    } else if searched && hits.isEmpty {
                        Text("没有找到，换个关键词试试").foregroundStyle(.secondary)
                    }
                    ForEach(hits) { h in
                        Button { apply(h) } label: { row(h) }.buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("刮削元数据")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .disabled(applying)
            .overlay { if applying { ProgressView("正在写入").padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
            .alert("写入失败，这首歌已不在音乐库里", isPresented: $failed) { Button("好", role: .cancel) {} }
            .task {
                guard term.isEmpty else { return }
                term = [track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " ")
                search()
            }
        }
    }

    private func row(_ h: MusicSongHit) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: h.art.flatMap { URL(string: $0.absoluteString.replacingOccurrences(of: "600x600bb", with: "100x100bb")) }) { img in
                img.resizable().scaledToFill()
            } placeholder: { Color(white: 0.2) }
            .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(h.title).lineLimit(1)
                Text([h.artist, h.album].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text([h.year.map { "\($0) 年" }, h.track.map { "第 \($0) 首" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }

    private func search() {
        let q = term
        loading = true
        Task {
            let r = await MusicScrape.search(q)
            hits = r
            loading = false
            searched = true
        }
    }

    private func apply(_ h: MusicSongHit) {
        applying = true
        Task {
            let ok = await MusicStore.shared.applyScrape(track.id, h, wholeAlbum: wholeAlbum)
            applying = false
            if ok { dismiss() } else { failed = true }
        }
    }
}

/// 播放页「前往艺术家 / 专辑」用的 sheet 项
struct MusicGoto: Identifiable {
    let id = UUID()
    var route: MusicRoute
}
