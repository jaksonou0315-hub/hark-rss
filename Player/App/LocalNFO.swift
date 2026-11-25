import Foundation

/// Local NFO + artwork (Kodi/Emby/Jellyfin style, made with tinyMediaManager etc.) for titles TMDB and 豆瓣 don't have.
/// The scan tags each video with the nfo / poster / fanart sitting in its folder or the show folder above;
/// when online matching finds nothing, the item is filled from those files and shown like any matched title.
enum LocalArt {
    private static let posterNames = ["poster", "folder", "cover"]
    private static let backdropNames = ["fanart", "backdrop", "landscape", "background"]
    private static let imageExts = ["jpg", "jpeg", "png", "webp"]

    static func isLocalMeta(_ f: RemoteFile) -> Bool {
        guard !f.isDir else { return false }
        let n = f.name.lowercased(), ext = (n as NSString).pathExtension, base = (n as NSString).deletingPathExtension
        if ext == "nfo" { return true }
        return imageExts.contains(ext) && (posterNames.contains(base) || backdropNames.contains(base))
    }

    /// dirs[0] = the video's own folder, then its parent, grandparent (Season 01 → show folder).
    static func tag(_ t: inout RemoteFile, dirs: [[RemoteFile]]) {
        func enc(_ f: RemoteFile) -> String? { (try? JSONEncoder().encode(f)).flatMap { String(data: $0, encoding: .utf8) } }
        func base(_ f: RemoteFile) -> String { (f.name.lowercased() as NSString).deletingPathExtension }
        let vb = base(t)
        var nfo: (Int, RemoteFile)?, poster: RemoteFile?, backdrop: RemoteFile?
        for (lvl, kids) in dirs.enumerated() {
            let metas = kids.filter(isLocalMeta)
            for m in metas where (m.name.lowercased() as NSString).pathExtension == "nfo" {
                let b = base(m)
                let rank = b == "tvshow" ? 0 : b == "movie" ? 1 : (lvl == 0 && b == vb) ? 2 : 9
                if rank < 9, rank < (nfo?.0 ?? 99) { nfo = (rank, m) }
            }
            if poster == nil { poster = posterNames.lazy.compactMap { n in metas.first { base($0) == n && !$0.name.lowercased().hasSuffix(".nfo") } }.first }
            if backdrop == nil { backdrop = backdropNames.lazy.compactMap { n in metas.first { base($0) == n && !$0.name.lowercased().hasSuffix(".nfo") } }.first }
        }
        if let n = nfo?.1 { t.meta["art.nfo"] = enc(n) }
        if let p = poster { t.meta["art.poster"] = enc(p) }
        if let b = backdrop { t.meta["art.backdrop"] = enc(b) }
    }
}

enum LocalNFO {
    /// Locally scraped items get a negative id so the library treats them as matched; TMDB calls skip ids ≤ 0.
    static func pseudoId(_ s: String) -> Int {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return -Int(h % 1_000_000_000 + 1)
    }

    static func load(_ it: LibraryItem) async -> LibraryItem? {
        guard let f = it.files.first(where: { $0.file.meta["art.nfo"] != nil })
                ?? it.files.first(where: { $0.file.meta["art.poster"] != nil }) else { return nil }
        func dec(_ k: String) -> RemoteFile? {
            f.file.meta[k].flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode(RemoteFile.self, from: $0) }
        }
        guard let p = await MainActor.run(body: { SourceStore.shared.source(f.sourceId).map { SourceStore.shared.provider(for: $0) } }) else { return nil }
        var out = it
        if let nf = dec("art.nfo"), let d = try? await p.fetchData(nf),
           let x = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .utf16) {
            if let t = tag(x, "title"), !t.isEmpty { out.title = t }
            if let t = tag(x, "originaltitle"), !t.isEmpty { out.originalTitle = t }
            if let t = tag(x, "plot") ?? tag(x, "outline"), !t.isEmpty { out.overview = t }
            if let y = (tag(x, "year") ?? tag(x, "premiered") ?? tag(x, "aired")).flatMap({ Int($0.prefix(4)) }), y > 1800 { out.year = y }
            if let r = (tag(x, "rating") ?? tag(x, "value")).flatMap({ Double($0) }), r > 0 { out.rating = r }
            let gs = all(x, "genre")
            if !gs.isEmpty { out.genres = gs }
            if x.range(of: "<tvshow", options: .caseInsensitive) != nil { out.kind = "tv" }
        }
        let key = String(pseudoId(it.id).magnitude)
        if let pf = dec("art.poster"), let u = await store(p, pf, "https://local.hark/w500/\(key)-p.jpg") { out.poster = u }
        if let bf = dec("art.backdrop"), let u = await store(p, bf, "https://local.hark/w1280/\(key)-b.jpg") { out.backdrop = u }
        guard out.poster != nil || dec("art.nfo") != nil else { return nil }
        out.tmdbId = pseudoId(it.id)
        // episodes keep their file names as titles
        for i in out.files.indices where out.files[i].episodeTitle == nil && out.files[i].episode != nil {
            out.files[i].episodeTitle = "第 \(out.files[i].episode!) 集"
        }
        return out
    }

    private static func store(_ p: SourceProvider, _ f: RemoteFile, _ s: String) async -> URL? {
        guard let u = URL(string: s) else { return nil }
        if PosterCache.onDisk(u) { return u }
        guard let d = try? await p.fetchData(f), !d.isEmpty else { return nil }
        let dest = PosterCache.file(u)
        try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? d.write(to: dest, options: .atomic)) != nil ? u : nil
    }

    private static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<![CDATA[", with: "").replacingOccurrences(of: "]]>", with: "")
        for (a, b) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'")] { t = t.replacingOccurrences(of: a, with: b) }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func matches(_ x: String, _ name: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: "<\(name)(?:\\s[^>]*)?>(.*?)</\(name)>", options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        return re.matches(in: x, range: NSRange(x.startIndex..., in: x)).compactMap { m in Range(m.range(at: 1), in: x).map { clean(String(x[$0])) } }
    }
    static func tag(_ x: String, _ name: String) -> String? { matches(x, name).first { !$0.isEmpty } }
    static func all(_ x: String, _ name: String) -> [String] { matches(x, name).filter { !$0.isEmpty } }
}
