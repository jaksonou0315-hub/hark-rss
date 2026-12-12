import Foundation
import Network

/// 1.23.225 连不上的源暂停：同一主机连续失败 2 次 → 本次启动内暂停 10 分钟；网络变化（开关 VPN、换 Wi-Fi）立刻全部恢复。
actor NetHealth {
    static let shared = NetHealth()
    private var fails: [String: Int] = [:]
    private var until: [String: Date] = [:]
    private var monitor: NWPathMonitor?
    private var lastPath = ""
    func ok(_ host: String) -> Bool {
        start()
        if let u = until[host], u > Date() { return false }
        return true
    }
    func report(_ host: String, success: Bool) {
        if success { fails[host] = 0; until[host] = nil; return }
        let n = (fails[host] ?? 0) + 1
        fails[host] = n
        if n >= 2 { until[host] = Date().addingTimeInterval(600) }
    }
    func reset(_ sig: String) {
        guard sig != lastPath else { return }
        lastPath = sig; fails = [:]; until = [:]
    }
    private func start() {
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { p in
            let sig = "\(p.status)|\(p.availableInterfaces.map { "\($0.name)" }.joined(separator: ","))"
            Task { await NetHealth.shared.reset(sig) }
        }
        m.start(queue: DispatchQueue(label: "nethealth"))
        monitor = m
    }
}

/// 1.23.225 音乐元数据更多来源（都不用登录）：网易云、QQ 音乐、Deezer、Bugs、Melon、Genie、Naver VIBE、
/// YouTube Music、SoundCloud、JioSaavn、Beatport（流派 / BPM / 调性）。封面取各家最大尺寸。
enum MetaSrc {
    typealias Hit = MusicSongHit
    static func u(_ b: String, _ q: [(String, String)]) -> URL? { LyricSrc.url(b, q) }
    static func j(_ url: URL?, timeout: Double = 10, referer: String? = nil) async -> Any? {
        guard let url else { return nil }
        return await LyricSrc.json(url, timeout: timeout, referer: referer)
    }
    static func s(_ x: Any?) -> String { (x as? String) ?? (x as? NSNumber)?.stringValue ?? "" }
    static func clockSec(_ s: String) -> Double? {
        let p = s.split(separator: ":").compactMap { Double($0) }
        return p.count == 2 ? p[0] * 60 + p[1] : p.count == 3 ? p[0] * 3600 + p[1] * 60 + p[2] : nil
    }
    /// 递归找出所有含某个键的字典
    static func dicts(_ o: Any?, having k: String, into out: inout [[String: Any]]) {
        if let d = o as? [String: Any] {
            if d[k] != nil { out.append(d) }
            for v in d.values { dicts(v, having: k, into: &out) }
        } else if let a = o as? [Any] { for v in a { dicts(v, having: k, into: &out) } }
    }
    static func hit(_ src: String, _ id: String, _ title: String, _ artist: String, _ album: String, art: String?, dur: Double?, year: Int? = nil, track: Int? = nil) -> Hit {
        Hit(id: src + "-" + id, title: title, artist: artist, album: album, albumArtist: artist, year: year, track: track, disc: nil,
            art: art.flatMap { $0.isEmpty ? nil : URL(string: $0.hasPrefix("//") ? "https:" + $0 : $0) }, duration: dur, source: src)
    }

    static func netease(_ q: String, _ n: Int) async -> [Hit] {
        guard let o = await j(u("https://music.163.com/api/cloudsearch/pc", [("s", q), ("type", "1"), ("limit", "\(n)"), ("offset", "0")]), referer: "https://music.163.com/") as? [String: Any],
              let songs = (o["result"] as? [String: Any])?["songs"] as? [[String: Any]] else { return [] }
        return songs.map { x in
            let ar = ((x["ar"] as? [[String: Any]]) ?? []).map { s($0["name"]) }.joined(separator: " / ")
            let al = x["al"] as? [String: Any]
            let y = (x["publishTime"] as? Double).flatMap { $0 > 0 ? Calendar.current.component(.year, from: Date(timeIntervalSince1970: $0 / 1000)) : nil }
            return hit("网易云音乐", s(x["id"]), s(x["name"]), ar, s(al?["name"]), art: s(al?["picUrl"]), dur: (x["dt"] as? Double).map { $0 / 1000 }, year: y, track: x["no"] as? Int)
        }
    }
    static func qq(_ q: String, _ n: Int) async -> [Hit] {
        guard let o = await j(u("https://c.y.qq.com/soso/fcgi-bin/client_search_cp", [("w", q), ("format", "json"), ("p", "1"), ("n", "\(n)"), ("cr", "1")]), referer: "https://y.qq.com/") as? [String: Any],
              let list = ((o["data"] as? [String: Any])?["song"] as? [String: Any])?["list"] as? [[String: Any]] else { return [] }
        return list.map { x in
            let ar = ((x["singer"] as? [[String: Any]]) ?? []).map { s($0["name"]) }.joined(separator: " / ")
            let mid = s(x["albummid"])
            return hit("QQ 音乐", s(x["songmid"]), LyricSrc.htmlUnescape(s(x["songname"])), ar, LyricSrc.htmlUnescape(s(x["albumname"])),
                       art: mid.isEmpty ? nil : "https://y.gtimg.cn/music/photo_new/T002R800x800M000\(mid).jpg", dur: x["interval"] as? Double)
        }
    }
    static func deezer(_ q: String, _ n: Int) async -> [Hit] {
        guard let o = await j(u("https://api.deezer.com/search", [("q", q), ("limit", "\(n)")])) as? [String: Any], let d = o["data"] as? [[String: Any]] else { return [] }
        return d.map { x in
            let al = x["album"] as? [String: Any]
            return hit("Deezer", s(x["id"]), s(x["title"]), s((x["artist"] as? [String: Any])?["name"]), s(al?["title"]), art: s(al?["cover_xl"]), dur: x["duration"] as? Double)
        }
    }
    static func bugs(_ q: String, _ n: Int) async -> [Hit] {
        guard let o = await j(u("https://m.bugs.co.kr/api/getSearchList", [("type", "track"), ("query", q), ("row", "\(n)"), ("page", "1")])) else { return [] }
        var ds: [[String: Any]] = []; dicts(o, having: "track_id", into: &ds)
        return ds.prefix(n).map { x in
            let aid = Int(s(x["album_id"])) ?? 0
            let ar = ((x["artists"] as? [[String: Any]])?.map { s($0["artist_nm"]) }.joined(separator: " / ")).flatMap { $0.isEmpty ? nil : $0 } ?? s(x["artist_nm"])
            return hit("Bugs", s(x["track_id"]), s(x["track_title"]), ar, s(x["album_title"]),
                       art: aid > 0 ? "https://image.bugsm.co.kr/album/images/original/\(aid / 100)/\(aid).jpg" : nil, dur: clockSec(s(x["len"])))
        }
    }
    static func melon(_ q: String, _ n: Int) async -> [Hit] {
        guard let o = await j(u("https://www.melon.com/search/keyword/index.json", [("jscallback", ""), ("query", q)]), referer: "https://www.melon.com/") as? [String: Any],
              let list = o["SONGCONTENTS"] as? [[String: Any]] else { return [] }
        return list.prefix(n).map { x in
            var img = s(x["ALBUMIMG"])
            if let r = img.range(of: ".jpg") { img = String(img[..<r.upperBound]).replacingOccurrences(of: #"_\d+\.jpg$"#, with: "_1000.jpg", options: .regularExpression) }
            return hit("Melon", s(x["SONGID"]), s(x["SONGNAME"]), s(x["ARTISTNAME"]), s(x["ALBUMNAME"]), art: img, dur: nil)
        }
    }
    static func genie(_ q: String, _ n: Int) async -> [Hit] {
        guard let o = await j(u("https://app.genie.co.kr/search/category/songs.json", [("query", q), ("pg", "1"), ("pgsize", "\(n)")])) else { return [] }
        var ds: [[String: Any]] = []; dicts(o, having: "SONG_NAME", into: &ds)
        return ds.prefix(n).map { x in
            func d(_ k: String) -> String { (s(x[k]).removingPercentEncoding ?? s(x[k])).replacingOccurrences(of: "+", with: " ") }
            var img = d("ALBUM_IMG_PATH"); if !img.isEmpty, !img.hasPrefix("http") { img = "https:" + img }
            img = img.replacingOccurrences(of: #"_\d+x\d+\.JPG"#, with: "_600x600.JPG", options: [.regularExpression, .caseInsensitive])
            return hit("Genie", d("SONG_ID"), d("SONG_NAME"), d("ARTIST_NAME"), d("ALBUM_NAME"), art: img, dur: clockSec(d("DURATION")))
        }
    }
    static func vibe(_ q: String, _ n: Int) async -> [Hit] {
        guard let o = await j(u("https://apis.naver.com/vibeWeb/musicapiweb/v4/search/track", [("query", q), ("start", "1"), ("display", "\(n)"), ("sort", "RELEVANCE")])) else { return [] }
        var ds: [[String: Any]] = []; dicts(o, having: "trackTitle", into: &ds)
        return ds.prefix(n).map { x in
            let ar = ((x["artists"] as? [[String: Any]]) ?? []).map { s($0["artistName"]) }.joined(separator: " / ")
            let al = x["album"] as? [String: Any]
            let img = s(al?["imageUrl"]).components(separatedBy: "?").first ?? ""
            return hit("VIBE", s(x["trackId"]), s(x["trackTitle"]), ar, s(al?["albumTitle"]), art: img, dur: clockSec(s(x["playTime"])))
        }
    }
    static func ytmusic(_ q: String, _ n: Int) async -> [Hit] {
        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/search?prettyPrint=false"), await NetHealth.shared.ok("music.youtube.com") else { return [] }
        var r = URLRequest(url: url, timeoutInterval: 8)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        let body: [String: Any] = ["context": ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20241211.01.00", "hl": "zh-CN"]],
                                   "query": q, "params": "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"]
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let res = try? await URLSession.shared.data(for: r)
        await NetHealth.shared.report("music.youtube.com", success: res != nil)
        guard let (d, _) = res, let o = try? JSONSerialization.jsonObject(with: d) else { return [] }
        var ds: [[String: Any]] = []; dicts(o, having: "flexColumns", into: &ds)
        return ds.prefix(n).compactMap { x in
            let cols = (x["flexColumns"] as? [[String: Any]]) ?? []
            func runs(_ i: Int) -> [String] {
                guard i < cols.count else { return [] }
                var rs: [[String: Any]] = []; dicts(cols[i], having: "runs", into: &rs)
                return ((rs.first?["runs"] as? [[String: Any]]) ?? []).map { s($0["text"]) }
            }
            let t = runs(0).joined(), meta = runs(1).filter { $0 != " • " && $0 != " & " && $0 != ", " }
            guard !t.isEmpty, meta.count >= 2 else { return nil }
            var th: [[String: Any]] = []; dicts(x["thumbnail"], having: "url", into: &th)
            let img = s(th.last?["url"]).replacingOccurrences(of: #"=w\d+-h\d+"#, with: "=w1200-h1200", options: .regularExpression)
            let dur = clockSec(meta.last ?? "")
            let album = meta.count >= 3 ? meta[meta.count - 2] : ""
            return hit("YouTube Music", "\(t)-\(meta[0])", t, meta[0], album, art: img, dur: dur)
        }
    }
    private static var scClient: String?
    static func soundcloud(_ q: String, _ n: Int) async -> [Hit] {
        if scClient == nil {
            guard let home = await LyricSrc.data(URL(string: "https://soundcloud.com")!, timeout: 8) else { return [] }
            let html = String(decoding: home, as: UTF8.self)
            let re = try! NSRegularExpression(pattern: #"https://a-v2\.sndcdn\.com/assets/[^"]+\.js"#)
            let srcs = re.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { Range($0.range, in: html).map { String(html[$0]) } }
            for js in srcs.reversed().prefix(4) {
                guard let u = URL(string: js), let d = await LyricSrc.data(u, timeout: 8) else { continue }
                let t = String(decoding: d, as: UTF8.self)
                if let r = t.range(of: #"client_id:"[A-Za-z0-9]{32}""#, options: .regularExpression) { scClient = String(t[r].dropFirst(11).dropLast()); break }
            }
        }
        guard let cid = scClient, let o = await j(u("https://api-v2.soundcloud.com/search/tracks", [("q", q), ("client_id", cid), ("limit", "\(n)")]), timeout: 8) as? [String: Any],
              let list = o["collection"] as? [[String: Any]] else { return [] }
        return list.map { x in
            let pm = x["publisher_metadata"] as? [String: Any]
            let ar = s(pm?["artist"]).isEmpty ? s((x["user"] as? [String: Any])?["username"]) : s(pm?["artist"])
            var h = hit("SoundCloud", s(x["id"]), s(x["title"]), ar, s(pm?["album_title"]),
                        art: s(x["artwork_url"]).replacingOccurrences(of: "-large.", with: "-t500x500."), dur: (x["duration"] as? Double).map { $0 / 1000 })
            if !s(x["genre"]).isEmpty { h.genre = s(x["genre"]) }
            return h
        }
    }
    static func jiosaavn(_ q: String, _ n: Int) async -> [Hit] {
        guard let o = await j(u("https://www.jiosaavn.com/api.php", [("__call", "search.getResults"), ("_format", "json"), ("_marker", "0"), ("api_version", "4"), ("ctx", "web6dot0"), ("q", q), ("n", "\(n)"), ("p", "1")]), timeout: 8) as? [String: Any],
              let rs = o["results"] as? [[String: Any]] else { return [] }
        return rs.map { x in
            let mi = x["more_info"] as? [String: Any]
            let ar = (((mi?["artistMap"] as? [String: Any])?["primary_artists"] as? [[String: Any]]) ?? []).map { s($0["name"]) }.joined(separator: " / ")
            return hit("JioSaavn", s(x["id"]), LyricSrc.htmlUnescape(s(x["title"])), LyricSrc.htmlUnescape(ar), LyricSrc.htmlUnescape(s(mi?["album"])),
                       art: s(x["image"]).replacingOccurrences(of: "150x150", with: "500x500"), dur: Double(s(mi?["duration"])), year: Int(s(x["year"])))
        }
    }
    static func beatport(_ q: String, _ n: Int) async -> [Hit] {
        guard let url = u("https://www.beatport.com/search/tracks", [("q", q)]), let d = await LyricSrc.data(url, timeout: 8) else { return [] }
        let html = String(decoding: d, as: UTF8.self)
        guard let a = html.range(of: "<script id=\"__NEXT_DATA__\" type=\"application/json\">"), let b = html.range(of: "</script>", range: a.upperBound..<html.endIndex),
              let o = try? JSONSerialization.jsonObject(with: Data(html[a.upperBound..<b.lowerBound].utf8)) else { return [] }
        var ds: [[String: Any]] = []; dicts(o, having: "track_name", into: &ds)
        return ds.prefix(n).map { x in
            let ar = ((x["artists"] as? [[String: Any]]) ?? []).map { s($0["artist_name"]) }.joined(separator: " / ")
            let rel = x["release"] as? [String: Any]
            let mix = s(x["mix_name"])
            let title = s(x["track_name"]) + (mix.isEmpty || mix == "Original Mix" ? "" : " (\(mix))")
            var h = hit("Beatport", s(x["track_id"]), title, ar, s(rel?["release_name"]),
                        art: s(rel?["release_image_uri"]), dur: (x["length"] as? Double).map { $0 / 1000 })
            let g = ((x["genre"] as? [[String: Any]])?.first).map { s($0["genre_name"]) } ?? s((x["genre"] as? [String: Any])?["genre_name"])
            if !g.isEmpty { h.genre = g }
            if let bpm = x["bpm"] as? Double { h.bpm = Int(bpm) }
            if !s(x["key_name"]).isEmpty { h.key = s(x["key_name"]) }
            h.source = (["Beatport", h.bpm.map { "\($0) BPM" }, h.key] as [String?]).compactMap { $0 }.joined(separator: " · ")
            return h
        }
    }

    typealias Fn = (String, Int) async -> [Hit]
    /// 按歌曲文字排的固定顺序；fallback 是最后兜底
    static func order(_ text: String, title: String, artist: String) -> (main: [Fn], fallback: [Fn]) {
        let mb: Fn = { _, n in await MusicScrape.within(8) { await MusicScrape.musicBrainz(title: title, artist: artist, album: "", limit: n) } ?? [] }
        let fb: [Fn] = [ytmusic, soundcloud, jiosaavn, beatport]
        if LyricSrc.hasHangul(text) {
            return ([bugs, melon, genie, vibe, { await MusicScrape.itunes($0, limit: $1) }, netease, mb], fb)
        }
        if text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) {
            return ([netease, qq, { await MusicScrape.itunes($0, limit: $1) }, deezer, mb], fb)
        }
        return ([{ await MusicScrape.itunes($0, limit: $1) }, deezer, mb, netease], fb)
    }
}
