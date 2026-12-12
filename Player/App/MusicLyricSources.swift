import Foundation
import Compression

/// 1.23.224 在线歌词多来源：网易云（lrc / yrc 逐字 / tlyric 翻译）、QQ 音乐（lrc + 翻译，1.23.228 起 QRC 逐字）、酷狗（KRC 逐字解密 + 翻译）、
/// Bugs（韩文，逐行）、Genius（纯文字兜底）。只在用户点「在线搜索歌词」或刮削页手动搜索时查。
/// 自动挑选：歌名（去括号后缀、繁简归一）+ 歌手（含别名）一致、时长差 ≤ 3 秒，对不上就下一家；一家失败静默跳过。
/// 逐字统一转成增强 LRC：[mm:ss.xx]<mm:ss.xx>字<mm:ss.xx>字…；翻译写成同一时间戳的第二行（Lyrics.parse 已支持）。
enum LyricSrc {
    struct Cand {
        var source: String
        var key: String          // 各家自己的 id
        var title: String
        var artists: [String]
        var duration: Double?    // 秒
        var extra: String = ""
    }
    struct Got { var text: String; var word: Bool }

    // MARK: 网络（UA / 限速同 1.23.219）
    static func data(_ u: URL, timeout: Double = 12, referer: String? = nil, headers: [String: String] = [:]) async -> Data? {
        let host = u.host ?? ""
        guard await NetHealth.shared.ok(host) else { return nil }   // 1.23.225 连不上的暂停 10 分钟，网络变化恢复
        await MusicBioGate.shared.wait(host: host, gap: 0.5)
        var r = URLRequest(url: u, timeoutInterval: timeout)
        r.setValue(MusicBio.ua, forHTTPHeaderField: "User-Agent")
        if let referer { r.setValue(referer, forHTTPHeaderField: "Referer") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        for attempt in 0..<2 {
            guard let (d, resp) = try? await URLSession.shared.data(for: r), let h = resp as? HTTPURLResponse else {
                await NetHealth.shared.report(host, success: false); return nil
            }
            await NetHealth.shared.report(host, success: true)
            if h.statusCode == 429 || h.statusCode >= 500 { if attempt == 0 { try? await Task.sleep(nanoseconds: 1_500_000_000); continue }; return nil }
            return h.statusCode == 200 ? d : nil
        }
        return nil
    }
    static func json(_ u: URL, timeout: Double = 12, referer: String? = nil) async -> Any? {
        guard let d = await data(u, timeout: timeout, referer: referer) else { return nil }
        if let o = try? JSONSerialization.jsonObject(with: d) { return o }
        // QQ 有时包成 callback(...)
        let s = String(decoding: d, as: UTF8.self)
        guard let a = s.firstIndex(of: "("), let b = s.lastIndex(of: ")"), a < b else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(s[s.index(after: a)..<b].utf8))
    }
    static func url(_ base: String, _ q: [(String, String)]) -> URL? {
        var c = URLComponents(string: base)
        c?.queryItems = q.map { URLQueryItem(name: $0.0, value: $0.1) }
        return c?.url
    }

    // MARK: 匹配
    static func normTitle(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"\s*[\(（\[【].*?[\)）\]】]\s*"#, with: "", options: .regularExpression)
        if let r = t.range(of: " - ") { t = String(t[..<r.lowerBound]) }
        return normName(t.isEmpty ? s : t)
    }
    static func normName(_ s: String) -> String {
        (s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s).lowercased()
            .folding(options: [.widthInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }
    /// 一首歌的歌手写法（含别名）
    @MainActor static func artistWant(_ artist: String) -> Set<String> {
        var s = Set<String>()
        for p in MusicStore.artistNames(artist) {
            s.insert(normName(p))
            let c = ArtistAlias.canon(p)
            s.insert(normName(c)); s.insert(normName(ArtistAlias.display(c)))
            for a in ArtistAlias.shared.names(of: c) { s.insert(normName(a)) }
        }
        return s.filter { !$0.isEmpty }
    }
    static func matches(_ c: Cand, title: String, want: Set<String>, duration: Double?) -> Bool {
        guard normTitle(c.title) == normTitle(title) || normName(c.title) == normName(title) else { return false }
        var ns = Set<String>()
        for a in c.artists { ns.insert(normName(a)); for p in split(a) { ns.insert(normName(p)) } }
        guard !ns.isDisjoint(with: want) else { return false }
        if let d = duration, d > 0, let cd = c.duration, cd > 0, abs(cd - d) > 3 { return false }
        return true
    }
    static func split(_ s: String) -> [String] {
        var cur = [s.lowercased()]
        for sep in [" & ", "&", "、", ",", "，", "/", " x ", " feat. ", " feat ", " ft. ", "+", "(", ")", "（", "）"] { cur = cur.flatMap { $0.components(separatedBy: sep) } }
        return cur.map(\.trimmed).filter { !$0.isEmpty }
    }
    static func hasCJK(_ s: String) -> Bool { s.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) } }
    static func hasHangul(_ s: String) -> Bool { s.unicodeScalars.contains { (0xAC00...0xD7AF).contains($0.value) || (0x1100...0x11FF).contains($0.value) } }

    // MARK: 时间
    static func ts(_ sec: Double) -> String {
        let s = max(0, sec)
        let m = Int(s / 60), r = s - Double(m * 60)
        return String(format: "%02d:%05.2f", m, r)
    }

    /// 翻译 LRC 合进原文：同一时间戳的译文写在原文后面
    static func mergeTranslation(_ text: String, _ trans: String?) -> String {
        guard let trans, !trans.trimmed.isEmpty else { return text }
        let re = try! NSRegularExpression(pattern: #"^\[(\d{1,3}):(\d{1,2})(?:[\.:](\d{1,3}))?\]"#)
        func key(_ l: String) -> Int? {
            guard let m = re.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) else { return nil }
            func g(_ i: Int) -> String { Range(m.range(at: i), in: l).map { String(l[$0]) } ?? "0" }
            let f = g(3); let frac = (Double(f) ?? 0) / pow(10, Double(f.count))
            return Int(((Double(g(1)) ?? 0) * 60 + (Double(g(2)) ?? 0) + frac) * 10)   // 0.1 秒
        }
        var tr: [Int: String] = [:]
        for l in trans.components(separatedBy: .newlines) {
            guard let k = key(l), let m = re.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) else { continue }
            let body = (l as NSString).substring(from: m.range.length).trimmed
            if !body.isEmpty, body != "//" { tr[k] = body }
        }
        guard !tr.isEmpty else { return text }
        var out: [String] = []
        for l in text.components(separatedBy: .newlines) {
            out.append(l)
            guard let k = key(l), let m = re.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) else { continue }
            let t = tr[k] ?? tr[k - 1] ?? tr[k + 1]
            let orig = (l as NSString).substring(from: m.range.length).replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression).trimmed
            if let t, t != orig { out.append((l as NSString).substring(to: m.range.length) + t) }
        }
        return out.joined(separator: "\n")
    }

    static func htmlUnescape(_ s: String) -> String {
        var t = s
        for (a, b) in ["&apos;": "'", "&#39;": "'", "&quot;": "\"", "&lt;": "<", "&gt;": ">", "&nbsp;": " ", "&#32;": " ", "&#10;": "\n", "&#13;": "", "&#40;": "(", "&#41;": ")", "&#45;": "-", "&#46;": ".", "&#58;": ":", "&amp;": "&"] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t
    }

    // MARK: 网易云
    static func neteaseSearch(_ q: String, n: Int = 10) async -> [Cand] {
        guard let u = url("https://music.163.com/api/search/get/web", [("s", q), ("type", "1"), ("limit", "\(n)"), ("offset", "0")]),
              let o = await json(u, referer: "https://music.163.com/") as? [String: Any],
              let songs = (o["result"] as? [String: Any])?["songs"] as? [[String: Any]] else { return [] }
        return songs.compactMap { s in
            guard let id = s["id"] else { return nil }
            let ar = ((s["artists"] as? [[String: Any]]) ?? (s["ar"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
            let ms = (s["duration"] as? Double) ?? (s["dt"] as? Double)
            return Cand(source: "网易云音乐", key: "\(id)", title: s["name"] as? String ?? "", artists: ar, duration: ms.map { $0 / 1000 })
        }
    }
    static func neteaseLyric(_ c: Cand) async -> Got? {
        guard let u = url("https://music.163.com/api/song/lyric", [("id", c.key), ("lv", "-1"), ("tv", "-1"), ("yv", "-1"), ("kv", "-1")]),
              let o = await json(u, referer: "https://music.163.com/") as? [String: Any] else { return nil }
        func g(_ k: String) -> String? { ((o[k] as? [String: Any])?["lyric"] as? String).flatMap { $0.trimmed.isEmpty ? nil : $0 } }
        let trans = g("tlyric")
        if let y = g("yrc"), let e = yrc(y) { return Got(text: mergeTranslation(e, trans), word: true) }
        guard let l = g("lrc") else { return nil }
        return Got(text: mergeTranslation(metaLines(l), trans), word: false)
    }
    /// 网易云 lrc 里的 {"t":..,"c":[{"tx":..}]} 元信息行 → 普通行（作词 / 作曲保留）
    static func metaLines(_ s: String) -> String {
        s.components(separatedBy: .newlines).compactMap { l -> String? in
            let t = l.trimmed
            guard t.hasPrefix("{"), let o = try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [String: Any] else { return l }
            let ms = (o["t"] as? Double) ?? 0
            let tx = ((o["c"] as? [[String: Any]]) ?? []).compactMap { $0["tx"] as? String }.joined().trimmed
            return tx.isEmpty ? nil : "[\(ts(ms / 1000))]" + tx
        }.joined(separator: "\n")
    }
    /// yrc：[起始ms,时长ms](字起ms,字长ms,0)字…
    static func yrc(_ s: String) -> String? {
        let lineRe = try! NSRegularExpression(pattern: #"^\[(\d+),(\d+)\](.*)$"#)
        let wRe = try! NSRegularExpression(pattern: #"\((\d+),(\d+),\d+\)([^(]*)"#)
        var out: [String] = [], words = 0
        for l in s.components(separatedBy: .newlines) {
            let t = l.trimmed
            if t.hasPrefix("{") { let m = metaLines(t); if !m.isEmpty { out.append(m) }; continue }
            guard let m = lineRe.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { continue }
            let ns = t as NSString
            let st = (Double(ns.substring(with: m.range(at: 1))) ?? 0) / 1000
            let body = ns.substring(with: m.range(at: 3)) as NSString
            var line = "[\(ts(st))]", end = st
            for w in wRe.matches(in: body as String, range: NSRange(location: 0, length: body.length)) {
                let ws = (Double(body.substring(with: w.range(at: 1))) ?? 0) / 1000
                let wd = (Double(body.substring(with: w.range(at: 2))) ?? 0) / 1000
                line += "<\(ts(ws))>" + body.substring(with: w.range(at: 3))
                end = ws + wd; words += 1
            }
            out.append(line + "<\(ts(end))>")
        }
        return words > 0 ? out.joined(separator: "\n") : nil
    }

    // MARK: QQ 音乐（lrc + 翻译；QRC 逐字见 MusicQRC.swift）
    static func qqSearch(_ q: String, n: Int = 10) async -> [Cand] {
        guard let u = url("https://c.y.qq.com/soso/fcgi-bin/client_search_cp", [("w", q), ("format", "json"), ("p", "1"), ("n", "\(n)"), ("cr", "1")]),
              let o = await json(u, referer: "https://y.qq.com/") as? [String: Any],
              let list = ((o["data"] as? [String: Any])?["song"] as? [String: Any])?["list"] as? [[String: Any]] else { return [] }
        return list.compactMap { s in
            guard let mid = s["songmid"] as? String else { return nil }
            let ar = ((s["singer"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
            let sid = (s["songid"] as? Int).map(String.init) ?? (s["songid"] as? String) ?? ""
            return Cand(source: "QQ 音乐", key: mid, title: htmlUnescape(s["songname"] as? String ?? ""), artists: ar, duration: s["interval"] as? Double, extra: sid)
        }
    }
    static func qqLyric(_ c: Cand) async -> Got? {
        guard let u = url("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg", [("songmid", c.key), ("format", "json"), ("nobase64", "1"), ("g_tk", "5381")]),
              let o = await json(u, referer: "https://y.qq.com/") as? [String: Any],
              let l = (o["lyric"] as? String).map(htmlUnescape), !l.trimmed.isEmpty, l.contains("[") else { return nil }
        let tr = (o["trans"] as? String).map(htmlUnescape)
        // 1.23.228 逐字走单独通道（MusicQRC.swift），失败就用上面的逐行
        if let w = await QQQRC.fetch(songID: c.extra) { return Got(text: mergeTranslation(w, tr), word: true) }
        return Got(text: mergeTranslation(l, tr), word: false)
    }

    // MARK: 酷狗（KRC：前 4 字节 krc1，后面按固定密钥异或，再 zlib 解压）
    static func kugouSearch(_ q: String, n: Int = 10) async -> [Cand] {
        guard let u = url("http://mobilecdn.kugou.com/api/v3/search/song", [("format", "json"), ("keyword", q), ("page", "1"), ("pagesize", "\(n)"), ("showtype", "1")]),
              let o = await json(u) as? [String: Any],
              let list = (o["data"] as? [String: Any])?["info"] as? [[String: Any]] else { return [] }
        return list.compactMap { s in
            guard let h = s["hash"] as? String else { return nil }
            let ar = (s["singername"] as? String ?? "").components(separatedBy: "、")
            return Cand(source: "酷狗音乐", key: h, title: s["songname"] as? String ?? "", artists: ar, duration: s["duration"] as? Double)
        }
    }
    static func kugouLyric(_ c: Cand) async -> Got? {
        let ms = Int((c.duration ?? 0) * 1000)
        guard let u = url("https://krcs.kugou.com/search", [("ver", "1"), ("man", "yes"), ("client", "mobi"), ("keyword", ""), ("duration", "\(ms)"), ("hash", c.key)]),
              let o = await json(u) as? [String: Any], let cs = o["candidates"] as? [[String: Any]], let f = cs.first,
              let id = f["id"], let ak = f["accesskey"] as? String,
              let u2 = url("https://lyrics.kugou.com/download", [("ver", "1"), ("client", "pc"), ("id", "\(id)"), ("accesskey", ak), ("fmt", "krc"), ("charset", "utf8")]),
              let o2 = await json(u2) as? [String: Any], let b64 = o2["content"] as? String,
              let raw = Data(base64Encoded: b64), let krc = krcDecode(raw) else { return nil }
        return krcToLrc(krc)
    }
    static func krcDecode(_ d: Data) -> String? {
        let key: [UInt8] = [64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105]
        let b = [UInt8](d)
        guard b.count > 6 else { return nil }
        var x = [UInt8](repeating: 0, count: b.count - 4)
        for i in 4..<b.count { x[i - 4] = b[i] ^ key[(i - 4) % 16] }
        guard x.count > 2, let out = inflate(Array(x.dropFirst(2))) else { return nil }   // 去掉 zlib 头
        return String(data: out, encoding: .utf8)
    }
    static func inflate(_ src: [UInt8]) -> Data? {
        var cap = max(src.count * 8, 64 * 1024)
        for _ in 0..<4 {
            var dst = [UInt8](repeating: 0, count: cap)
            let n = compression_decode_buffer(&dst, cap, src, src.count, nil, COMPRESSION_ZLIB)
            if n > 0 && n < cap { return Data(dst[0..<n]) }
            cap *= 4
        }
        return nil
    }
    /// KRC：[起ms,长ms]<相对ms,长ms,0>字…；[language:base64] 里 type 1 是逐行翻译
    static func krcToLrc(_ s: String) -> Got? {
        let lineRe = try! NSRegularExpression(pattern: #"^\[(\d+),(\d+)\](.*)$"#)
        let wRe = try! NSRegularExpression(pattern: #"<(-?\d+),(\d+),\d+>([^<]*)"#)
        var trans: [String] = []
        if let r = s.range(of: #"\[language:([^\]]*)\]"#, options: .regularExpression) {
            let b = String(s[r]).dropFirst(10).dropLast()
            if let d = Data(base64Encoded: String(b)), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let cs = o["content"] as? [[String: Any]], let t = cs.first(where: { ($0["type"] as? Int) == 1 }),
               let lc = t["lyricContent"] as? [[String]] {
                trans = lc.map { $0.joined() }
            }
        }
        var out: [String] = [], words = 0, idx = 0
        for l in s.components(separatedBy: .newlines) {
            let t = l.trimmed
            guard let m = lineRe.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { continue }
            let ns = t as NSString
            let st = (Double(ns.substring(with: m.range(at: 1))) ?? 0) / 1000
            let body = ns.substring(with: m.range(at: 3)) as NSString
            var line = "[\(ts(st))]", end = st
            for w in wRe.matches(in: body as String, range: NSRange(location: 0, length: body.length)) {
                let ws = st + (Double(body.substring(with: w.range(at: 1))) ?? 0) / 1000
                let wd = (Double(body.substring(with: w.range(at: 2))) ?? 0) / 1000
                line += "<\(ts(ws))>" + body.substring(with: w.range(at: 3))
                end = ws + wd; words += 1
            }
            out.append(line + "<\(ts(end))>")
            if idx < trans.count, !trans[idx].trimmed.isEmpty { out.append("[\(ts(st))]" + trans[idx].trimmed) }
            idx += 1
        }
        return words > 0 ? Got(text: out.joined(separator: "\n"), word: true) : nil
    }

    // MARK: Bugs（韩文，逐行同步）
    static func bugsSearch(_ q: String, n: Int = 10) async -> [Cand] {
        guard let u = url("https://m.bugs.co.kr/api/getSearchList", [("type", "track"), ("query", q), ("row", "\(n)"), ("page", "1")]),
              let o = await json(u, timeout: 10) as? [String: Any] else { return [] }
        let list = (o["list"] as? [[String: Any]]) ?? ((o["result"] as? [String: Any])?["list"] as? [[String: Any]]) ?? []
        return list.compactMap { s in
            guard let id = s["track_id"] ?? s["trackId"] else { return nil }
            var ar = ((s["artists"] as? [[String: Any]]) ?? []).compactMap { ($0["artist_nm"] ?? $0["artistNm"]) as? String }
            if let a = (s["artist_nm"] ?? s["artist_disp_nm"]) as? String { ar.append(a) }
            var dur: Double?
            if let len = s["len"] as? String { let p = len.split(separator: ":").compactMap { Double($0) }; if p.count == 2 { dur = p[0] * 60 + p[1] } }
            return Cand(source: "Bugs", key: "\(id)", title: (s["track_title"] ?? s["trackTitle"]) as? String ?? "", artists: ar, duration: dur)
        }
    }
    static func bugsLyric(_ c: Cand) async -> Got? {
        guard let u = URL(string: "https://music.bugs.co.kr/player/lyrics/T/\(c.key)"),
              let o = await json(u, timeout: 10) as? [String: Any], let s = o["lyrics"] as? String, !s.trimmed.isEmpty else { return nil }
        var out: [String] = []
        for part in s.components(separatedBy: CharacterSet(charactersIn: "＃#")) {
            let kv = part.split(separator: "|", maxSplits: 1).map(String.init)
            guard kv.count == 2, let t = Double(kv[0].trimmed) else { continue }
            out.append("[\(ts(t))]" + kv[1].trimmed)
        }
        return out.isEmpty ? nil : Got(text: out.joined(separator: "\n"), word: false)
    }

    // MARK: Melon（纯文字）、Naver VIBE（有同步歌词就用同步）— 1.23.225
    static func melonSearch(_ q: String, n: Int = 10) async -> [Cand] {
        await MetaSrc.melon(q, n).map { Cand(source: "Melon", key: String($0.id.dropFirst(6)), title: $0.title, artists: [$0.artist], duration: nil) }
    }
    static func melonLyric(_ c: Cand) async -> Got? {
        guard let u = url("https://www.melon.com/song/lyricInfo.json", [("songId", c.key)]),
              let o = await json(u, timeout: 10, referer: "https://www.melon.com/") as? [String: Any], let l = o["lyric"] as? String else { return nil }
        let t = htmlUnescape(l.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)).trimmed
        return t.isEmpty ? nil : Got(text: t, word: false)
    }
    static func vibeSearch(_ q: String, n: Int = 10) async -> [Cand] {
        await MetaSrc.vibe(q, n).map { Cand(source: "VIBE", key: String($0.id.dropFirst(5)), title: $0.title, artists: $0.artist.components(separatedBy: " / "), duration: $0.duration) }
    }
    static func vibeLyric(_ c: Cand) async -> Got? {
        guard let u = URL(string: "https://apis.naver.com/vibeWeb/musicapiweb/vibe/v4/lyric/\(c.key)"), let o = await json(u, timeout: 10) else { return nil }
        var ds: [[String: Any]] = []; MetaSrc.dicts(o, having: "syncLyric", into: &ds)
        if let sl = ds.first?["syncLyric"] as? [String: Any], let st = sl["startTimeIndex"] as? [Double], let cs = sl["contents"] as? [[String: Any]] {
            let texts = cs.first.flatMap { $0["text"] as? [String] } ?? []
            let lines = zip(st, texts).map { "[\(ts($0.0))]" + $0.1 }
            if !lines.isEmpty { return Got(text: lines.joined(separator: "\n"), word: false) }
        }
        var nl: [[String: Any]] = []; MetaSrc.dicts(o, having: "normalLyric", into: &nl)
        if let t = ((nl.first?["normalLyric"] as? [String: Any])?["text"] as? String)?.trimmed, !t.isEmpty { return Got(text: t, word: false) }
        return nil
    }

    // MARK: Genius（纯文字兜底，8 秒超时）
    static func geniusSearch(_ q: String, n: Int = 5) async -> [Cand] {
        guard let u = url("https://genius.com/api/search/multi", [("q", q), ("per_page", "\(n)")]),
              let o = await json(u, timeout: 8) as? [String: Any],
              let secs = (o["response"] as? [String: Any])?["sections"] as? [[String: Any]] else { return [] }
        let hits = secs.filter { ($0["type"] as? String) == "song" }.flatMap { ($0["hits"] as? [[String: Any]]) ?? [] }
        return hits.compactMap { h in
            guard let r = h["result"] as? [String: Any], let path = r["url"] as? String else { return nil }
            let ar = ((r["primary_artist"] as? [String: Any])?["name"] as? String).map { [$0] } ?? []
            return Cand(source: "Genius", key: path, title: r["title"] as? String ?? "", artists: ar, duration: nil)
        }.prefix(n).map { $0 }
    }
    static func geniusLyric(_ c: Cand) async -> Got? {
        guard let u = URL(string: c.key), let d = await data(u, timeout: 8) else { return nil }
        let html = String(decoding: d, as: UTF8.self)
        var parts: [String] = []
        var search = html.startIndex..<html.endIndex
        while let r = html.range(of: "data-lyrics-container=\"true\"", range: search), let open = html[r.upperBound...].firstIndex(of: ">") {
            // 数 div 深度找到这个容器的结尾
            var i = html.index(after: open), depth = 1
            var end = html.endIndex
            while i < html.endIndex {
                if html[i...].hasPrefix("<div") { depth += 1 }
                else if html[i...].hasPrefix("</div") { depth -= 1; if depth == 0 { end = i; break } }
                i = html.index(after: i)
            }
            var inner = String(html[html.index(after: open)..<end])
            // 容器里「翻译 / 贡献者」等不进歌词的块
            inner = inner.replacingOccurrences(of: #"<div[^>]*data-exclude-from-selection="true"[^>]*>.*?</div>"#, with: "", options: .regularExpression)
            inner = inner.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: .regularExpression)
            inner = inner.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            parts.append(htmlUnescape(inner))
            search = end..<html.endIndex
        }
        let junk = ["Embed", "You might also like", "Translations", "Contributors", "See .* Live", "Get tickets"]
        let lines = parts.joined(separator: "\n").components(separatedBy: .newlines).map(\.trimmed).filter { l in
            !junk.contains { l.range(of: "^\\d*\\s*" + $0, options: .regularExpression) != nil }
        }
        let t = lines.joined(separator: "\n").replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression).trimmed
        return t.isEmpty ? nil : Got(text: t, word: false)
    }

    // MARK: 自动（播放器「在线搜索歌词」）
    typealias Search = (String, Int) async -> [Cand]
    typealias Fetch = (Cand) async -> Got?
    static let netease: (Search, Fetch) = ({ await neteaseSearch($0, n: $1) }, { await neteaseLyric($0) })
    static let qq: (Search, Fetch) = ({ await qqSearch($0, n: $1) }, { await qqLyric($0) })
    static let kugou: (Search, Fetch) = ({ await kugouSearch($0, n: $1) }, { await kugouLyric($0) })
    static let bugs: (Search, Fetch) = ({ await bugsSearch($0, n: $1) }, { await bugsLyric($0) })
    static let genius: (Search, Fetch) = ({ await geniusSearch($0, n: $1) }, { await geniusLyric($0) })
    static let melon: (Search, Fetch) = ({ await melonSearch($0, n: $1) }, { await melonLyric($0) })
    static let vibe: (Search, Fetch) = ({ await vibeSearch($0, n: $1) }, { await vibeLyric($0) })
    static func timed(_ s: String) -> Bool { s.range(of: #"(?m)^\[\d{1,3}:\d{1,2}"#, options: .regularExpression) != nil }

    static func best(_ src: (Search, Fetch), title: String, artist: String, want: Set<String>, duration: Double?) async -> String? {
        let cs = await src.0(title + " " + artist, 10).filter { matches($0, title: title, want: want, duration: duration) }
        var plain: String?
        for c in cs.prefix(3) {
            guard let g = await src.1(c) else { continue }
            if g.word { return g.text }       // 同一来源有逐字优先逐字
            if plain == nil { plain = g.text }
        }
        return plain
    }

    static func auto(_ t: MusicTrack, lrclib: () async -> String?) async -> String? {
        let title = t.title, artist = t.artist
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        let want = await MainActor.run { artistWant(artist) }
        let korean = hasHangul(title + artist), cjk = hasCJK(title + artist)
        // 韩文：Bugs → Melon → VIBE；只有纯文字的先留着，排在后面有时间轴的之后
        var plainKo: String?
        if korean {
            for src in [bugs, melon, vibe] {
                guard let s = await best(src, title: title, artist: artist, want: want, duration: t.duration) else { continue }
                if timed(s) { return s }
                if plainKo == nil { plainKo = s }
            }
        }
        if !cjk, let s = await lrclib() { return s }
        for src in [netease, qq, kugou] {
            if let s = await best(src, title: title, artist: artist, want: want, duration: t.duration) { return s }
        }
        if cjk, let s = await lrclib() { return s }
        if let plainKo { return plainKo }
        return await best(genius, title: title, artist: artist, want: want, duration: nil)
    }

    // MARK: 刮削页手动搜索：各家前几条，标来源和是否逐字
    static func manual(_ term: String, per: Int = 3) async -> [MusicLyricHit] {
        guard !term.trimmed.isEmpty else { return [] }
        let srcs: [(Search, Fetch)] = [netease, qq, kugou, bugs, melon, vibe, genius]
        return await withTaskGroup(of: (Int, [MusicLyricHit]).self) { g in
            for (i, s) in srcs.enumerated() {
                g.addTask {
                    var out: [MusicLyricHit] = []
                    for c in await s.0(term, per + 2).prefix(per) {
                        guard let got = await s.1(c) else { continue }
                        let synced = got.text.contains("[0") || got.text.contains("[1")
                        out.append(MusicLyricHit(id: c.source + "-" + c.key, title: c.title, artist: c.artists.joined(separator: " / "), album: "",
                                                 duration: c.duration, text: got.text, synced: synced,
                                                 source: c.source + (got.word ? " · 逐字" : "")))
                    }
                    return (i, out)
                }
            }
            var all: [(Int, [MusicLyricHit])] = []
            for await r in g { all.append(r) }
            return all.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
    }
}
