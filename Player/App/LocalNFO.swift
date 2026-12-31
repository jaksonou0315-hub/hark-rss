import Foundation

/// Local NFO + artwork (Kodi/Emby/Jellyfin style, made with tinyMediaManager etc.) for titles TMDB and 豆瓣 don't have.
/// The scan tags each video with the nfo / poster / fanart sitting in its folder or the show folder above;
/// when online matching finds nothing, the item is filled from those files and shown like any matched title.
enum LocalArt {
    private static let posterNames = ["poster", "folder", "cover"]
    private static let backdropNames = ["fanart", "backdrop", "landscape", "background"]
    private static let logoNames = ["clearlogo", "logo"]     // 1.23.168 剧名 logo
    private static let imageExts = FileKinds.image   // 881 影视封面补 heic/heif 等，与音乐/阅读统一集合

    static func isImage(_ f: RemoteFile) -> Bool { !f.isDir && imageExts.contains((f.name.lowercased() as NSString).pathExtension) }
    static func videoBases(_ listing: [RemoteFile]) -> Set<String> {
        Set(listing.filter(\.isVideo).map { ($0.name.lowercased() as NSString).deletingPathExtension })
    }
    /// Base name an episode thumbnail may carry for video base `vb`: <name>-thumb, <name>, <name>-fanart / -landscape.
    static func thumbBases(_ vb: String) -> [String] { [vb + "-thumb", vb, vb + "-landscape", vb + "-fanart", vb + "-poster"] }

    static func isLocalMeta(_ f: RemoteFile, videoBases: Set<String> = []) -> Bool {
        guard !f.isDir else { return false }
        let n = f.name.lowercased(), ext = (n as NSString).pathExtension, base = (n as NSString).deletingPathExtension
        if ext == "nfo" { return true }
        guard imageExts.contains(ext) else { return false }
        if posterNames.contains(base) || backdropNames.contains(base) || logoNames.contains(base) { return true }
        // per-episode thumbs (S01E01-thumb.jpg / S01E01.jpg) next to their video
        for suf in ["-thumb", "-landscape", "-fanart", "-poster", ""] where base.hasSuffix(suf) {
            if videoBases.contains(String(base.dropLast(suf.count))) { return true }
        }
        return false
    }

    /// 1.23.63：同一文件夹里的视频共用这些结果，只算一次（以前每个视频都把整个文件夹过滤一遍并重新 JSON 编码，大文件夹是平方级，扫描时 CPU 100%、发烫）。
    struct Prep {
        var nfoByRank: [Int: String] = [:]          // 0 tvshow / 1 movie（取最浅一层）
        var poster: String?, backdrop: String?, logo: String?
        var epNfo: [String: String] = [:]           // 本文件夹 <视频名>.nfo
        var imgs: [String: String] = [:]            // 本文件夹图片：小写去扩展名 → 编码
        var hasDirs = false
    }
    private static func enc(_ f: RemoteFile) -> String? { (try? JSONEncoder().encode(f)).flatMap { String(data: $0, encoding: .utf8) } }
    private static func base(_ f: RemoteFile) -> String { (f.name.lowercased() as NSString).deletingPathExtension }
    private static func ext(_ f: RemoteFile) -> String { (f.name.lowercased() as NSString).pathExtension }

    /// dirs[0] = the video's own folder, then its parent, grandparent (Season 01 → show folder).
    static func prepare(dirs: [[RemoteFile]]) -> Prep {
        var p = Prep(); p.hasDirs = !dirs.isEmpty
        var poster: RemoteFile?, backdrop: RemoteFile?, logo: RemoteFile?
        var nfo: [Int: RemoteFile] = [:]
        for (lvl, kids) in dirs.enumerated() {
            let metas = kids.filter { isLocalMeta($0) }
            for m in metas where ext(m) == "nfo" {
                let b = base(m)
                let rank = b == "tvshow" ? 0 : b == "movie" ? 1 : 9
                if rank < 9, nfo[rank] == nil { nfo[rank] = m }
            }
            if poster == nil { poster = posterNames.lazy.compactMap { n in metas.first { base($0) == n && ext($0) != "nfo" } }.first }
            if logo == nil { logo = logoNames.lazy.compactMap { n in metas.first { base($0) == n && ext($0) != "nfo" } }.first }
            if backdrop == nil { backdrop = backdropNames.lazy.compactMap { n in metas.first { base($0) == n && ext($0) != "nfo" } }.first }
            if lvl == 0 {
                for f in kids where !f.isDir {
                    let e = ext(f), b = base(f)
                    if e == "nfo", p.epNfo[b] == nil { p.epNfo[b] = enc(f) }
                    else if imageExts.contains(e), p.imgs[b] == nil { p.imgs[b] = enc(f) }
                }
            }
        }
        for (r, f) in nfo { p.nfoByRank[r] = enc(f) }
        p.poster = poster.flatMap(enc); p.backdrop = backdrop.flatMap(enc); p.logo = logo.flatMap(enc)
        return p
    }

    static func tag(_ t: inout RemoteFile, prep p: Prep, metadata: [RemoteFile] = []) {
        let vb = base(t)
        // 原规则：tvshow(0) > movie(1) > 本文件夹同名 nfo(2)
        if let n = p.nfoByRank[0] ?? p.nfoByRank[1] ?? p.epNfo[vb] { t.meta["art.nfo"] = n }
        if p.hasDirs {
            if let en = p.epNfo[vb] { t.meta["art.epnfo"] = en }
            if let th = thumbBases(vb).lazy.compactMap({ p.imgs[$0] }).first
                ?? metadata.first(where: { imageExts.contains(ext($0)) && base($0) == vb }).flatMap(enc) { t.meta["art.thumb"] = th }
        }
        if let x = p.poster { t.meta["art.poster"] = x }
        if let x = p.backdrop { t.meta["art.backdrop"] = x }
        if let x = p.logo { t.meta["art.logo"] = x }
    }

    static func tag(_ t: inout RemoteFile, dirs: [[RemoteFile]], metadata: [RemoteFile] = []) {
        tag(&t, prep: prepare(dirs: dirs), metadata: metadata)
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
           let x = Optional(ReadTxt.detect(d)) {
            if let t = tag(x, "title"), !t.isEmpty { out.title = t }
            if let t = tag(x, "originaltitle"), !t.isEmpty { out.originalTitle = t }
            if let t = tag(x, "plot") ?? tag(x, "outline"), !t.isEmpty { out.overview = t }
            if let y = (tag(x, "year") ?? tag(x, "premiered") ?? tag(x, "aired")).flatMap({ Int($0.prefix(4)) }), y > 1800 { out.year = y }
            if let r = (tag(x, "rating") ?? tag(x, "value")).flatMap({ Double($0) }), r > 0 { out.rating = r }
            let gs = all(x, "genre")
            if !gs.isEmpty { out.genres = gs }
            if x.range(of: "<tvshow", options: .caseInsensitive) != nil { out.kind = "tv" }
            // 1.23.168 NFO 里的 tmdb id：用来拉 TMDB 剧名 logo
            if let re = try? NSRegularExpression(pattern: "<uniqueid[^>]*type=\"tmdb\"[^>]*>\\s*(\\d+)\\s*</uniqueid>", options: .caseInsensitive),
               let m = re.firstMatch(in: x, range: NSRange(x.startIndex..., in: x)), let r = Range(m.range(at: 1), in: x), let v = Int(x[r]), v > 0 { out.nfoTmdb = v }
            else if let v = tag(x, "tmdbid").flatMap({ Int($0) }), v > 0 { out.nfoTmdb = v }
        }
        // 1023 H1 key 带文件指纹：原只用条目 id 哈希，同名同年不同文件夹串图、
        // 换 poster.jpg 因 store 见磁盘已有不回源而永不更新。指纹含源 id + 文件
        // id/path + size + mtime/hash/etag（源能给多少用多少），任一变即新 URL 重取。
        let key = String(pseudoId(it.id).magnitude)
        let owner1023 = f.sourceId.uuidString
        if let pf = dec("art.poster"), let u = await store(p, pf, "https://local.hark/w500/\(key)-\(fingerprint1023(pf, owner1023))-p.jpg") { out.poster = u }
        if let bf = dec("art.backdrop"), let u = await store(p, bf, "https://local.hark/w1280/\(key)-\(fingerprint1023(bf, owner1023))-b.jpg") { out.backdrop = u }
        if let lf = dec("art.logo") {
            let e = (lf.name.lowercased() as NSString).pathExtension
            if let u = await store(p, lf, "https://local.hark/original/\(key)-\(fingerprint1023(lf, owner1023))-l.\(e.isEmpty ? "png" : e)") { out.logo = u }
        }
        guard out.poster != nil || dec("art.nfo") != nil else { return nil }
        out.tmdbId = pseudoId(it.id)
        await fillEpisodes(&out, p)
        for i in out.files.indices where out.files[i].episodeTitle == nil && out.files[i].episode != nil {
            out.files[i].episodeTitle = "第 \(out.files[i].episode!) 集"
        }
        return out
    }

    /// Per-episode <episodedetails> nfo (title, plot, season/episode) and the episode's own thumbnail.
    /// Also used after a TMDB match to fill stills TMDB doesn't have.
    static func fillEpisodes(_ out: inout LibraryItem, _ p: SourceProvider, onlyMissing: Bool = false) async {
        func dec(_ f: RemoteFile, _ k: String) -> RemoteFile? {
            f.meta[k].flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode(RemoteFile.self, from: $0) }
        }
        for i in out.files.indices {
            let lf = out.files[i]
            if !onlyMissing, let nf = dec(lf.file, "art.epnfo"), let d = try? await p.fetchData(nf),
               let x = Optional(ReadTxt.detect(d)),
               x.range(of: "<episodedetails", options: .caseInsensitive) != nil {
                if let t = tag(x, "title"), !t.isEmpty { out.files[i].episodeTitle = t }
                if let t = tag(x, "plot") ?? tag(x, "outline"), !t.isEmpty { out.files[i].episodeOverview = t }
                if let s = tag(x, "season").flatMap({ Int($0) }), s >= 0 { out.files[i].season = s }
                if let e = tag(x, "episode").flatMap({ Int($0) }), e > 0 { out.files[i].episode = e }
            }
            if onlyMissing, out.files[i].still != nil { continue }
            if let tf = dec(lf.file, "art.thumb") {
                let k = String(pseudoId(lf.id).magnitude)
                if let u = await store(p, tf, "https://local.hark/w500/\(k)-\(fingerprint1023(tf, lf.sourceId.uuidString))-e.jpg") { out.files[i].still = u }
            }
        }
    }

    /// tmdb id written in a local nfo (<uniqueid type="tmdb">, <tmdbid>), so the online match can skip searching.
    static func tmdbId(_ it: LibraryItem) async -> Int? {
        guard let f = it.files.first(where: { $0.file.meta["art.nfo"] != nil }),
              let nf = f.file.meta["art.nfo"].flatMap({ $0.data(using: .utf8) }).flatMap({ try? JSONDecoder().decode(RemoteFile.self, from: $0) }),
              let p = await MainActor.run(body: { SourceStore.shared.source(f.sourceId).map { SourceStore.shared.provider(for: $0) } }),
              let d = try? await p.fetchData(nf),
              let x = Optional(ReadTxt.detect(d)) else { return nil }
        if let re = try? NSRegularExpression(pattern: "<uniqueid[^>]*type=\"tmdb\"[^>]*>\\s*(\\d+)\\s*</uniqueid>", options: .caseInsensitive),
           let m = re.firstMatch(in: x, range: NSRange(x.startIndex..., in: x)), let r = Range(m.range(at: 1), in: x), let v = Int(x[r]), v > 0 { return v }
        return tag(x, "tmdbid").flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
    }

    static func provider(_ it: LibraryItem) async -> SourceProvider? {
        guard let f = it.files.first else { return nil }
        return await MainActor.run(body: { SourceStore.shared.source(f.sourceId).map { SourceStore.shared.provider(for: $0) } })
    }

    /// 1023 H1 文件指纹（FNV-1a 64 hex）：源 + 文件身份 + size + mtime/hash/etag。
    /// 源不给 mtime/hash 且换图同 size 时指纹不变，仍可能旧图（残留，见回报）；
    /// 给了任一的源（WebDAV etag/mtime、本地 mtime、云盘 hash 等）换图即新 key。
    private static func fingerprint1023(_ f: RemoteFile, _ owner: String) -> String {
        let parts = [owner, f.id, f.path, f.name, String(f.size),
                     f.meta["mtime"] ?? "", f.meta["hash"] ?? "", f.meta["etag"] ?? ""]
        var h: UInt64 = 0xcbf29ce484222325
        for b in parts.joined(separator: "\u{1}").utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    private static func store(_ p: SourceProvider, _ f: RemoteFile, _ s: String) async -> URL? {
        guard let u = URL(string: s) else { return nil }
        // 指纹已进 URL：磁盘有这一版才算命中；换图后新指纹不在盘上，必然回源重取。
        // onDisk 认 durable（1023 修），清 Caches 后命中 durable 不回源、不 DNS。
        if PosterCache.onDisk(u) { return u }
        guard let d = try? await p.fetchData(f), !d.isEmpty,
              d.count <= PosterCache.maxBytes1023(u),
              PosterCache.downsample(d, maxPixel: PosterCache.maxPixel(u)) != nil
        else { return nil }   // 1023 非图片/超体积不落盘，免得坏图进 durable 反复恢复
        let dest = PosterCache.file(u)
        try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        // V12 另存一份到 Application Support，系统清缓存后不丢
        try? FileManager.default.createDirectory(at: PosterCache.durableDir, withIntermediateDirectories: true)
        let durableOK1023 = (try? d.write(to: PosterCache.durable(u), options: .atomic)) != nil
        let cacheOK1023 = (try? d.write(to: dest, options: .atomic)) != nil
        // 任一份落盘即可用：只有 durable 时 readDisk 会补回 Caches（原只认 Caches 写成功）
        guard durableOK1023 || cacheOK1023 else { return nil }
        // 后台已在等这张的格子立即换图，不等重试环
        await MainActor.run { PosterBus.ready(u) }
        return u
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
