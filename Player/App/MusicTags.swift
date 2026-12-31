import Foundation
import AVFoundation

// MARK: - 扫描时读取文件自带的标签（ID3v2 / FLAC / 系统能读的 M4A 等）
// 只取文件开头一小段（Range 请求），封面大时再补读，最多 8 MB。

struct FileTags {
    var title: String?
    var artist: String?
    var album: String?
    var albumArtist: String?
    var track: Int?
    var disc: Int?
    var year: Int?
    var duration: Double?
    var art: Data?
    /// ReplayGain：dB 和峰值（线性）
    var rgTrack: Double?
    var rgAlbum: Double?
    var rgTrackPeak: Double?
    var rgAlbumPeak: Double?
    /// 1.23.33：合辑标记、MusicBrainz 专辑 ID
    var compilation: Bool?
    var mbAlbumId: String?
    /// 1.23.222 MusicBrainz 歌手 ID、专辑歌手 ID、ARTISTS 多值
    var mbArtistId: String?
    var mbAlbumArtistId: String?
    var artists: [String]?
    /// 1.23.62：流派（GENRE / TCON / ©gen）
    var genre: String?
    /// 1.23.147：内嵌歌词（USLT / ©lyr / LYRICS）
    var lyrics: String?
    /// 1.23.33：老标签按哪种编码还原的（gb / big5），以及还原前的原始字节（同文件夹统一编码时重试用）
    var legacyEnc: String?
    var legacyRaw: [String: Data] = [:]
    var isEmpty: Bool { title == nil && artist == nil && album == nil && art == nil && track == nil && rgTrack == nil && rgAlbum == nil }
    /// 986 真读到了东西（含只有时长/年份/流派/歌词/专辑艺人）：不再算失败
    var hasAny986: Bool { !isEmpty || albumArtist != nil || disc != nil || year != nil || duration != nil || genre != nil || lyrics != nil }
}

/// 986 标签读取结果分类：失败只留真取不到的；没内嵌标签/格式不支持/本地文件没了
/// 是终局（按文件名显示、标已读），不再进失败名单无限重试同一批。
enum TagOutcome986 {
    case tags(FileTags)
    case terminal986(String)   // 原因：文件里没有内嵌标签 / 格式不支持内嵌标签 / 文件已不存在
    case failed986(String)     // 原因：云盘或文件源取不到
}

enum MusicTagReader {
    static let headBytes = 256 * 1024
    static let maxBytes = 8 * 1024 * 1024

    /// 扫描用：封面在后台先缩成 600px，主线程只写小文件。wantArt = false（文件夹里已有封面图）时不取内嵌封面。
    static func readSmallArt(_ p: SourceProvider, _ f: RemoteFile, wantArt: Bool = true) async -> FileTags? {
        guard let m = try? await p.playable(f) else { return nil }
        var tags = await read(m, ext: f.ext, size: f.size, wantArt: wantArt)
        if !wantArt { tags?.art = nil }
        if let a = tags?.art { tags?.art = autoreleasepool { MusicStore.shrinkArt(a) } }
        return tags
    }

    /// 986 带原因的读取（tagPass 用）：区分取不到 / 没标签 / 不支持 / 文件没了
    static let noTagExt986: Set<String> = ["tak", "ec3", "eac3", "ac3", "mka", "dts", "thd", "mlp"]
    static func readOutcome986(_ p: SourceProvider, _ f: RemoteFile, wantArt: Bool = true) async -> TagOutcome986 {
        if noTagExt986.contains(f.ext) { return .terminal986("格式不支持内嵌标签") }
        guard let m = try? await p.playable(f) else {
            return .failed986("云盘或文件源取不到文件")
        }
        if m.url.isFileURL, !FileManager.default.fileExists(atPath: m.url.path) {
            return .terminal986("文件已不存在")
        }
        var tags = await read(m, ext: f.ext, size: f.size, wantArt: wantArt)
        if !wantArt { tags?.art = nil }
        if let a = tags?.art { tags?.art = autoreleasepool { MusicStore.shrinkArt(a) } }
        if let tags, tags.hasAny986 { return .tags(tags) }
        if tags != nil { return .terminal986("文件里没有内嵌标签") }
        return .failed986("读不到文件内容（云盘或网络失败）")
    }

    static func read(_ p: SourceProvider, _ f: RemoteFile) async -> FileTags? {
        guard let m = try? await p.playable(f) else { return nil }
        return await read(m, ext: f.ext, size: f.size)
    }

    /// 先用 TagLib（只喂文件头 / 尾部 / moov 的字节）读，读不到再用原来的 Swift 解析和系统读取兜底
    static func read(_ m: PlayableMedia, ext: String, size: Int64 = 0, wantArt: Bool = true) async -> FileTags? {
        if let buf = await TagBytes.gather(m, ext: ext, size: Int(size), wantArt: wantArt),
           let t = taglib(buf, ext: ext, wantArt: wantArt), !t.isEmpty {
            return t
        }
        return await readLegacy(m, ext: ext)
    }

    /// TagLib 读出来的时长只在这些格式上可信（其余要整首文件才算得准）
    static let trustedDuration: Set<String> = ["flac", "m4a", "m4b", "mp4", "alac", "aac", "ape", "wv", "dsf", "dff", "tta"]

    static func taglib(_ buf: [UInt8], ext: String, wantArt: Bool) -> FileTags? {
        let props = trustedDuration.contains(ext)
        guard let r = autoreleasepool(invoking: { HKTagLib.read(Data(buf), ext: ext, wantArt: wantArt, readProperties: props) }) else { return nil }
        var t = FileTags()
        t.title = legacy(r.title, "title", &t)
        t.artist = legacy(r.artist, "artist", &t)
        t.album = legacy(r.album, "album", &t)
        t.albumArtist = legacy(r.albumArtist, "albumArtist", &t)
        if r.compilation { t.compilation = true }
        if let m = r.mbAlbumId?.trimmingCharacters(in: .whitespaces), !m.isEmpty { t.mbAlbumId = m.lowercased() }
        if let m = r.mbArtistId?.trimmingCharacters(in: .whitespaces), !m.isEmpty { t.mbArtistId = m.lowercased() }
        if let m = r.mbAlbumArtistId?.trimmingCharacters(in: .whitespaces), !m.isEmpty { t.mbAlbumArtistId = m.lowercased() }
        if let a = r.artists, a.count > 1 { t.artists = a }
        if let gn = r.genre?.trimmingCharacters(in: .whitespaces), !gn.isEmpty { t.genre = gn }
        if let ly = r.lyrics, !ly.trimmed.isEmpty { t.lyrics = ly }
        t.track = r.track > 0 ? r.track : nil
        t.disc = r.disc > 0 ? r.disc : nil
        t.year = (1900...2100).contains(r.year) ? r.year : nil
        if props, r.duration > 0 { t.duration = r.duration }
        t.art = r.art
        if r.hasTrackGain { t.rgTrack = r.trackGain }
        if r.hasAlbumGain { t.rgAlbum = r.albumGain }
        if r.trackPeak > 0 { t.rgTrackPeak = r.trackPeak }
        if r.albumPeak > 0 { t.rgAlbumPeak = r.albumPeak }
        return t
    }

    /// 同 fixLegacy，另外记下用了哪种编码和原始字节
    static func legacy(_ s: String?, _ field: String, _ t: inout FileTags) -> String? {
        guard let s, !s.isEmpty else { return s }
        let scalars = s.unicodeScalars
        guard scalars.allSatisfy({ $0.value <= 0xFF }), scalars.contains(where: { $0.value >= 0x80 }) else { return s }
        let d = Data(scalars.map { UInt8($0.value) })
        if let u = String(data: d, encoding: .utf8), hasHan(u) { return u }
        t.legacyRaw[field] = d
        if let g = String(data: d, encoding: gb18030), hasHan(g) { t.legacyEnc = t.legacyEnc ?? "gb"; return g }
        if let b = String(data: d, encoding: big5), hasHan(b) { t.legacyEnc = t.legacyEnc ?? "big5"; return b }
        return s
    }

    static func hasHan(_ x: String) -> Bool { x.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) } }

    /// 1.23.33：同一文件夹里多数文件判定的编码（gb / big5），其余老标签按它重新还原
    static func redecode(_ t: inout FileTags, as enc: String) {
        guard t.legacyEnc != enc, !t.legacyRaw.isEmpty else { return }
        let e = enc == "gb" ? gb18030 : big5
        func dec(_ f: String) -> String? { t.legacyRaw[f].flatMap { String(data: $0, encoding: e) }.flatMap { hasHan($0) ? $0 : nil } }
        if let v = dec("title") { t.title = v }
        if let v = dec("artist") { t.artist = v }
        if let v = dec("album") { t.album = v }
        if let v = dec("albumArtist") { t.albumArtist = v }
        t.legacyEnc = enc
    }

    /// TagLib 把 GBK / Big5 的老标签当 Latin-1 读成乱码（每个字符都在 U+00FF 以内）；还原字节后按 GB18030、Big5 转，转出汉字才采用
    static func fixLegacy(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return s }
        let scalars = s.unicodeScalars
        guard scalars.allSatisfy({ $0.value <= 0xFF }), scalars.contains(where: { $0.value >= 0x80 }) else { return s }
        let d = Data(scalars.map { UInt8($0.value) })
        func hasHan(_ x: String) -> Bool { x.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) } }
        if let u = String(data: d, encoding: .utf8), hasHan(u) { return u }
        if let g = String(data: d, encoding: gb18030), hasHan(g) { return g }
        if let b = String(data: d, encoding: big5), hasHan(b) { return b }
        return s
    }

    /// 原来的读法（Swift 解析 ID3v2 / FLAC，m4a 等交给系统）
    static func readLegacy(_ m: PlayableMedia, ext: String) async -> FileTags? {
        guard var d = await fetch(m, from: 0, count: headBytes), d.count >= 10 else { return nil }
        var tags: FileTags?
        var flacAt = 0
        if d[0] == 0x49, d[1] == 0x44, d[2] == 0x33 {           // "ID3"
            let size = syncsafe(d, 6) + 10 + ((d[5] & 0x10) != 0 ? 10 : 0)
            if size > d.count, size <= maxBytes, let more = await fetch(m, from: d.count, count: size - d.count) { d += more }
            tags = id3(d)
            flacAt = size
        }
        // FLAC（有的前面还带一段 ID3）
        if flacAt > 0, flacAt + 4 > d.count, flacAt < maxBytes,
           let more = await fetch(m, from: d.count, count: flacAt + 4 - d.count + 64 * 1024) { d += more }
        if flacAt + 4 <= d.count, d[flacAt] == 0x66, d[flacAt + 1] == 0x4C, d[flacAt + 2] == 0x61, d[flacAt + 3] == 0x43 {
            let fl = await flac(m, &d, start: flacAt + 4)
            if let fl { tags = merge(fl, over: tags) }
        }
        if let t = tags, !t.isEmpty { return t }
        // MP4 / M4A / WAV / AIFF / CAF：交给系统读
        if ["m4a", "m4b", "mp4", "aac", "alac", "caf", "aif", "aiff", "wav"].contains(ext) { return await av(m) }
        return tags
    }

    private static func merge(_ a: FileTags, over b: FileTags?) -> FileTags {
        guard var r = b else { return a }
        r.title = a.title ?? r.title; r.artist = a.artist ?? r.artist; r.album = a.album ?? r.album
        r.albumArtist = a.albumArtist ?? r.albumArtist; r.track = a.track ?? r.track; r.disc = a.disc ?? r.disc
        r.year = a.year ?? r.year; r.duration = a.duration ?? r.duration; r.art = a.art ?? r.art
        r.genre = a.genre ?? r.genre
        return r
    }

    // MARK: bytes

    /// nil = 读不到；服务器不支持 Range 时只接受从 0 开始的读取
    /// 1.23.126 FLAC 文件头 STREAMINFO：位深、采样率（跳过开头的 ID3）
    static func flacStreamInfo(_ m: PlayableMedia) async -> (bits: Int, sr: Int)? {
        guard let f = await flacInfo(m) else { return nil }
        return (f.bits, f.sr)
    }

    /// 1.23.136 远程 FLAC：Range 只取前 64KB（服务器不认 Range 回 200 也只读前 64KB 就断开），
    /// 解析 STREAMINFO 位深 / 采样率 / 总采样数，文件总长取 Content-Range 或 Content-Length。
    struct FlacInfo: Codable { var bits: Int; var sr: Int; var ch: Int = 0; var samples: Int64; var total: Int64 }
    static func flacInfo(_ m: PlayableMedia) async -> FlacInfo? {
        guard let (d0, total) = await head(m, from: 0, count: 65536), d0.count >= 42 else { return nil }
        var d = d0, base = 0
        if TagBytes.ascii(d, 0, 3) == "ID3" {
            base = syncsafe(d, 6) + 10 + ((d[5] & 0x10) != 0 ? 10 : 0)
            if base + 42 > d.count {
                guard let (e, _) = await head(m, from: base, count: 4096) else { return nil }
                d = e; base = 0
            }
        }
        guard d.count >= base + 42, TagBytes.ascii(d, base, 4) == "fLaC", d[base + 4] & 0x7F == 0 else { return nil }
        let b = base + 8
        // 1035 STREAMINFO 字节 10..13：采样率 20bit | 声道数-1 3bit | 位深-1 5bit | 总样本数高 4bit
        let sr = (Int(d[b + 10]) << 12) | (Int(d[b + 11]) << 4) | (Int(d[b + 12]) >> 4)
        let ch = ((Int(d[b + 12]) >> 1) & 0x07) + 1
        let bits = (((Int(d[b + 12]) & 0x01) << 4) | (Int(d[b + 13]) >> 4)) + 1
        var samples = Int64(d[b + 13] & 0x0F)
        for i in 14...17 { samples = (samples << 8) | Int64(d[b + i]) }
        guard sr > 0, bits >= 4 else { return nil }
        return FlacInfo(bits: bits, sr: sr, ch: ch, samples: samples, total: total)
    }

    /// 读前 count 字节 + 文件总长（0 = 不知道）。206 / 200 都行，读够就断开，不下整首。
    static func head(_ m: PlayableMedia, from: Int, count: Int) async -> ([UInt8], Int64)? {
        if m.url.isFileURL {
            let size = ((try? FileManager.default.attributesOfItem(atPath: m.url.path)[.size]) as? NSNumber)?.int64Value ?? 0
            guard let b = await fetch(m, from: from, count: count) else { return nil }
            return (b, size)
        }
        var r = URLRequest(url: m.url)
        r.timeoutInterval = 20
        for (k, v) in m.headers { r.setValue(v, forHTTPHeaderField: k) }
        r.setValue("bytes=\(from)-\(from + count - 1)", forHTTPHeaderField: "Range")
        guard let (bytes, resp) = try? await HTTP.session.bytes(for: r), let h = resp as? HTTPURLResponse else { return nil }
        var total: Int64 = 0
        if h.statusCode == 206 {
            if let cr = h.value(forHTTPHeaderField: "Content-Range"), let t = cr.split(separator: "/").last { total = Int64(t) ?? 0 }
        } else if h.statusCode == 200, from == 0 {
            total = h.expectedContentLength > 0 ? h.expectedContentLength : 0
        } else { bytes.task.cancel(); return nil }
        var out: [UInt8] = []
        out.reserveCapacity(count)
        do { for try await x in bytes { out.append(x); if out.count >= count { break } } } catch { if out.isEmpty { return nil } }
        bytes.task.cancel()
        return (out, total)
    }

    static func fetch(_ m: PlayableMedia, from: Int, count: Int) async -> [UInt8]? {
        guard count > 0 else { return [] }
        if m.url.isFileURL {
            guard let h = try? FileHandle(forReadingFrom: m.url) else { return nil }
            defer { try? h.close() }
            try? h.seek(toOffset: UInt64(from))
            return (try? h.read(upToCount: count)).map { [UInt8]($0) }
        }
        var r = URLRequest(url: m.url)
        r.timeoutInterval = 30
        for (k, v) in m.headers { r.setValue(v, forHTTPHeaderField: k) }
        r.setValue("bytes=\(from)-\(from + count - 1)", forHTTPHeaderField: "Range")
        guard let (bytes, resp) = try? await HTTP.session.bytes(for: r) else { return nil }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        // 服务器不支持 Range（回 200 整首）就立即停，不下载整首
        guard code == 206 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(min(count, maxBytes))
        do {
            for try await b in bytes {
                out.append(b)
                if out.count >= count { break }
            }
        } catch { if out.isEmpty { return nil } }
        return out
    }

    static func syncsafe(_ d: [UInt8], _ i: Int) -> Int {
        guard i + 4 <= d.count else { return 0 }
        return Int(d[i] & 0x7f) << 21 | Int(d[i + 1] & 0x7f) << 14 | Int(d[i + 2] & 0x7f) << 7 | Int(d[i + 3] & 0x7f)
    }
    static func be32(_ d: [UInt8], _ i: Int) -> Int {
        guard i + 4 <= d.count else { return 0 }
        return Int(d[i]) << 24 | Int(d[i + 1]) << 16 | Int(d[i + 2]) << 8 | Int(d[i + 3])
    }
    static func be24(_ d: [UInt8], _ i: Int) -> Int {
        guard i + 3 <= d.count else { return 0 }
        return Int(d[i]) << 16 | Int(d[i + 1]) << 8 | Int(d[i + 2])
    }
    static func le32(_ d: [UInt8], _ i: Int) -> Int {
        guard i + 4 <= d.count else { return 0 }
        return Int(d[i]) | Int(d[i + 1]) << 8 | Int(d[i + 2]) << 16 | Int(d[i + 3]) << 24
    }

    // MARK: text

    static let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    static let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue)))

    /// 老文件常把 GBK 当 Latin-1 写进去
    static func legacy(_ b: [UInt8]) -> String? {
        let d = Data(b)
        if b.contains(where: { $0 >= 0x80 }) {
            if let s = String(data: d, encoding: .utf8) { return s }
            if let s = String(data: d, encoding: gb18030) { return s }
            if let s = String(data: d, encoding: big5) { return s }
        }
        return String(data: d, encoding: .isoLatin1)
    }

    static func decode(_ raw: [UInt8], _ enc: UInt8) -> String? {
        var b = raw
        let s: String?
        switch enc {
        case 1, 2:
            if b.count % 2 == 1 { b.removeLast() }
            if enc == 1, b.count >= 2, (b[0] == 0xFF && b[1] == 0xFE) || (b[0] == 0xFE && b[1] == 0xFF) {
                s = String(data: Data(b), encoding: .utf16)
            } else {
                s = String(data: Data(b), encoding: enc == 1 ? .utf16LittleEndian : .utf16BigEndian)
            }
        case 3: s = String(data: Data(b), encoding: .utf8) ?? legacy(b)
        default: s = legacy(b)
        }
        guard let s else { return nil }
        // v2.4 多个值用 \0 隔开
        let parts = s.components(separatedBy: "\u{0}").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\u{FEFF}", with: "") }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " / ")
    }

    static func firstInt(_ s: String?) -> Int? {
        guard let s else { return nil }
        let digits = s.prefix { $0.isNumber || $0 == " " }.filter(\.isNumber)
        return Int(digits)
    }
    static func year(_ s: String?) -> Int? {
        guard let s, let r = s.range(of: #"(19|20)\d{2}"#, options: .regularExpression), let y = Int(s[r]) else { return nil }
        return y
    }

    // MARK: ID3v2

    static func id3(_ d: [UInt8]) -> FileTags {
        var t = FileTags()
        guard d.count >= 10 else { return t }
        let ver = d[3], flags = d[5]
        let end = min(d.count, 10 + syncsafe(d, 6))
        var i = 10
        if flags & 0x40 != 0 {
            i += ver == 4 ? syncsafe(d, 10) : be32(d, 10) + 4
        }
        let idLen = ver == 2 ? 3 : 4, hdr = ver == 2 ? 6 : 10
        var pic: (type: UInt8, data: Data)?
        while i + hdr <= end, d[i] != 0 {
            let id = String(bytes: d[i..<(i + idLen)], encoding: .ascii) ?? ""
            var len = ver == 2 ? be24(d, i + 3) : ver == 4 ? syncsafe(d, i + 4) : be32(d, i + 4)
            // 有的 v2.4 写入器没按 syncsafe 写大小
            if ver == 4, i + hdr + len < end, i + hdr + len + 4 <= d.count, !looksLikeFrame(d, i + hdr + len) {
                let alt = be32(d, i + 4)
                if i + hdr + alt <= end, looksLikeFrame(d, i + hdr + alt) || i + hdr + alt == end { len = alt }
            }
            let s = i + hdr
            guard len > 0, s + len <= end else { break }
            let body = Array(d[s..<(s + len)])
            let text: () -> String? = { body.isEmpty ? nil : decode(Array(body.dropFirst()), body[0]) }
            switch id {
            case "TIT2", "TT2": t.title = text()
            case "TPE1", "TP1": t.artist = text()
            case "TALB", "TAL": t.album = text()
            case "TPE2", "TP2": t.albumArtist = text()
            case "TCON", "TCO": t.genre = text()
            case "TRCK", "TRK": t.track = firstInt(text())
            case "TPOS", "TPA": t.disc = firstInt(text())
            case "TYER", "TYE", "TDRC", "TDOR", "TOR":
                if t.year == nil { t.year = year(text()) }
            case "APIC", "PIC":
                if let p = apic(body, v2: ver == 2), pic == nil || (p.type == 3 && pic?.type != 3) { pic = p }
            default: break
            }
            i = s + len
        }
        t.art = pic?.data
        return t
    }

    private static func looksLikeFrame(_ d: [UInt8], _ i: Int) -> Bool {
        guard i + 4 <= d.count else { return false }
        if d[i] == 0 { return true }   // padding
        return d[i..<(i + 4)].allSatisfy { ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x30 && $0 <= 0x39) }
    }

    private static func apic(_ b: [UInt8], v2: Bool) -> (type: UInt8, data: Data)? {
        guard b.count > 6 else { return nil }
        let enc = b[0]
        var i = 1
        if v2 { i += 3 } else {
            while i < b.count, b[i] != 0 { i += 1 }
            i += 1
        }
        guard i < b.count else { return nil }
        let type = b[i]; i += 1
        // 描述文字，以 \0（UTF-16 是 \0\0）结尾
        if enc == 1 || enc == 2 {
            while i + 1 < b.count, !(b[i] == 0 && b[i + 1] == 0) { i += 2 }
            i += 2
        } else {
            while i < b.count, b[i] != 0 { i += 1 }
            i += 1
        }
        guard i < b.count else { return nil }
        return (type, Data(b[i...]))
    }

    // MARK: FLAC

    private static func flac(_ m: PlayableMedia, _ d: inout [UInt8], start: Int) async -> FileTags? {
        var t = FileTags()
        var i = start
        var pic: (type: Int, data: Data)?
        var any = false
        while i + 4 <= maxBytes {
            if i + 4 > d.count {
                guard let more = await fetch(m, from: d.count, count: i + 4 - d.count + 64 * 1024), !more.isEmpty else { break }
                d += more
                if i + 4 > d.count { break }
            }
            let last = d[i] & 0x80 != 0, type = d[i] & 0x7f, len = be24(d, i + 1)
            let s = i + 4
            if type == 0 || type == 4 || type == 6 {
                if s + len > d.count {
                    guard s + len <= maxBytes, let more = await fetch(m, from: d.count, count: s + len - d.count), !more.isEmpty else { break }
                    d += more
                    if s + len > d.count { break }
                }
                let b = Array(d[s..<(s + len)])
                any = true
                switch type {
                case 0 where b.count >= 18:
                    let sr = Int(b[10]) << 12 | Int(b[11]) << 4 | Int(b[12]) >> 4
                    let total = Int(b[13] & 0x0f) << 32 | Int(b[14]) << 24 | Int(b[15]) << 16 | Int(b[16]) << 8 | Int(b[17])
                    if sr > 0, total > 0 { t.duration = Double(total) / Double(sr) }
                case 4: vorbis(b, into: &t)
                case 6:
                    if let p = flacPicture(b), pic == nil || (p.type == 3 && pic?.type != 3) { pic = p }
                default: break
                }
            }
            if last { break }
            i = s + len
        }
        t.art = pic?.data
        return any ? t : nil
    }

    private static func vorbis(_ b: [UInt8], into t: inout FileTags) {
        var i = 4 + le32(b, 0)
        let n = le32(b, i); i += 4
        var artists: [String] = []
        var multi: [String] = []
        for _ in 0..<min(n, 2000) {
            let len = le32(b, i); i += 4
            guard len >= 0, i + len <= b.count else { break }
            let s = String(decoding: b[i..<(i + len)], as: UTF8.self)
            i += len
            guard let eq = s.firstIndex(of: "=") else { continue }
            let k = s[..<eq].uppercased(), v = String(s[s.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !v.isEmpty else { continue }
            switch k {
            case "TITLE": t.title = t.title ?? v
            case "ARTIST": artists.append(v)
            case "ARTISTS": multi.append(v)
            case "MUSICBRAINZ_ARTISTID": t.mbArtistId = t.mbArtistId ?? v.lowercased()
            case "MUSICBRAINZ_ALBUMARTISTID": t.mbAlbumArtistId = t.mbAlbumArtistId ?? v.lowercased()
            case "ALBUM": t.album = t.album ?? v
            case "ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST": t.albumArtist = t.albumArtist ?? v
            case "GENRE": t.genre = t.genre ?? v
            case "LYRICS", "UNSYNCEDLYRICS": t.lyrics = t.lyrics ?? v
            case "TRACKNUMBER": t.track = t.track ?? firstInt(v)
            case "DISCNUMBER": t.disc = t.disc ?? firstInt(v)
            case "DATE", "YEAR", "ORIGINALDATE": t.year = t.year ?? year(v)
            default: break
            }
        }
        if !artists.isEmpty { t.artist = artists.joined(separator: " / ") }
        if multi.count > 1 { t.artists = multi }
    }

    private static func flacPicture(_ b: [UInt8]) -> (type: Int, data: Data)? {
        let type = be32(b, 0)
        var i = 4
        i += 4 + be32(b, i)            // mime
        i += 4 + be32(b, i)            // description
        i += 16
        let len = be32(b, i); i += 4
        guard len > 0, i + len <= b.count else { return nil }
        return (type, Data(b[i..<(i + len)]))
    }

    // MARK: 系统读取

    private static func av(_ m: PlayableMedia) async -> FileTags? {
        let opts: [String: Any]? = m.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": m.headers]
        let asset = AVURLAsset(url: m.url, options: opts)
        guard let md = try? await asset.load(.commonMetadata) else { return nil }
        func str(_ id: AVMetadataIdentifier) async -> String? {
            guard let i = AVMetadataItem.metadataItems(from: md, filteredByIdentifier: id).first else { return nil }
            return (try? await i.load(.stringValue))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var t = FileTags()
        t.title = await str(.commonIdentifierTitle)
        t.artist = await str(.commonIdentifierArtist)
        t.album = await str(.commonIdentifierAlbumName)
        let made = await str(.commonIdentifierCreationDate)
        t.year = year(made)
        if let i = AVMetadataItem.metadataItems(from: md, filteredByIdentifier: .commonIdentifierArtwork).first {
            t.art = try? await i.load(.dataValue)
        }
        if let d = (try? await asset.load(.duration))?.seconds, d.isFinite, d > 0 { t.duration = d }
        return t.isEmpty ? nil : t
    }
}

// MARK: - 给 TagLib 的字节

/// 只用 HTTP Range 取标签所在的那几段字节，拼成 TagLib 能解析的小缓冲区；从不下载整首。
/// - MP3 / FLAC：文件头 256KB，按 ID3v2 头里的大小和 FLAC 元数据块按需往后补（上限 8MB；不要封面时 ID3 只取 1MB）
/// - M4A / MP4：顺着顶层 atom 找 moov（moov 在尾部就按偏移直接取尾部），拼成 ftyp + moov
/// - APE / WavPack / MPC / TTA / 没有 ID3v2 的 MP3：再取尾部 256KB（APEv2 / ID3v1 在文件尾）
/// - DSF：取文件头里元数据偏移处的 ID3v2，拼到 92 字节的文件头后面
enum TagBytes {
    static let head = 256 * 1024
    static let tail = 256 * 1024
    static let maxTag = 8 * 1024 * 1024
    static let maxMoov = 16 * 1024 * 1024

    static func gather(_ m: PlayableMedia, ext: String, size: Int, wantArt: Bool) async -> [UInt8]? {
        guard var d = await MusicTagReader.fetch(m, from: 0, count: head), d.count >= 12 else { return nil }
        let complete = d.count < head          // 整个文件都在里面了
        if !complete, d.count >= 8, ascii(d, 4, 4) == "ftyp" { return await mp4(m, d, size: size) }
        if !complete, ascii(d, 0, 4) == "DSD " { return await dsf(m, d) }
        var end = 0                            // 标签 / 元数据结束的位置
        var hasID3 = false
        if ascii(d, 0, 3) == "ID3" {
            hasID3 = true
            let full = MusicTagReader.syncsafe(d, 6) + 10 + ((d[5] & 0x10) != 0 ? 10 : 0)
            let want = min(full, wantArt ? maxTag : 1024 * 1024)
            if !complete, want > d.count, let more = await MusicTagReader.fetch(m, from: d.count, count: want - d.count) { d += more }
            end = full
        }
        // FLAC（前面可能还有一段 ID3）
        if ext == "flac", !complete, end + 4 > d.count, end < maxTag, let more = await MusicTagReader.fetch(m, from: d.count, count: end + 4 - d.count) { d += more }
        if end + 4 <= d.count, ascii(d, end, 4) == "fLaC" {
            return await flac(m, &d, start: end, wantArt: wantArt, complete: complete)
        }
        if complete { return d }
        var out = Array(d.prefix(max(min(end, d.count), 64 * 1024)))
        let tailTags: Set<String> = ["ape", "wv", "mpc", "tta"]
        if size > out.count + tail, tailTags.contains(ext) || (ext == "mp3" && !hasID3) {
            if let t = await MusicTagReader.fetch(m, from: size - tail, count: tail) { out += t }
        }
        return out
    }

    /// FLAC：逐个读元数据块头，缺多少补多少；不要封面时把 PICTURE 块整个去掉（不下载它）
    private static func flac(_ m: PlayableMedia, _ d: inout [UInt8], start: Int, wantArt: Bool, complete: Bool) async -> [UInt8]? {
        var out = Array(d[0..<start]) + Array("fLaC".utf8)
        var pos = start + 4
        var blocks = 0
        while blocks < 64 {
            if pos + 4 > d.count {
                guard !complete, let h = await MusicTagReader.fetch(m, from: d.count, count: pos + 4 - d.count + 16 * 1024) else { break }
                d += h
                if pos + 4 > d.count { break }
            }
            let hdr = d[pos], len = MusicTagReader.be24(d, pos + 1), last = hdr & 0x80 != 0, type = hdr & 0x7F
            let end = pos + 4 + len
            guard end <= maxTag else { break }
            if type == 6 && !wantArt {
                // 跳过封面块：之后的块从封面后面接着取
                if last { break }
                if end > d.count {
                    guard !complete, let more = await MusicTagReader.fetch(m, from: end, count: 16 * 1024) else { break }
                    d = Array(d.prefix(min(d.count, end))) + Array(repeating: 0, count: max(0, end - d.count)) + more
                }
                pos = end; blocks += 1; continue
            }
            if end > d.count {
                guard !complete, let more = await MusicTagReader.fetch(m, from: d.count, count: end - d.count) else { break }
                d += more
                if end > d.count { break }
            }
            out += d[pos..<end]
            blocks += 1
            pos = end
            if last { break }
        }
        guard out.count > start + 4 + 4 else { return nil }
        markLast(&out, from: start + 4)
        return out
    }

    /// 把最后一个块标成 last（中途截断或去掉封面块时）
    private static func markLast(_ out: inout [UInt8], from fl: Int) {
        // 从 fLaC 后面逐块走到最后一块
        var pos = fl, lastStart = -1
        while pos + 4 <= out.count {
            lastStart = pos
            out[pos] &= 0x7F
            pos += 4 + MusicTagReader.be24(out, pos + 1)
        }
        if lastStart >= 0 { out[lastStart] |= 0x80 }
    }
    /// MP4：顶层 atom 依次是 ftyp / (free) / mdat / moov ……；只取 ftyp 和 moov 两个 atom 拼起来
    private static func mp4(_ m: PlayableMedia, _ d: [UInt8], size: Int) async -> [UInt8]? {
        var ftyp: [UInt8] = []
        var pos = 0
        for _ in 0..<32 {
            var h: [UInt8]
            if pos + 16 <= d.count { h = Array(d[pos..<(pos + 16)]) }
            else {
                if size > 0, pos + 8 > size { return nil }
                guard let x = await MusicTagReader.fetch(m, from: pos, count: 16), x.count >= 8 else { return nil }
                h = x
            }
            var len = MusicTagReader.be32(h, 0)
            let type = ascii(h, 4, 4)
            if len == 1, h.count >= 16 { len = Int(MusicTagReader.be32(h, 8)) << 32 | MusicTagReader.be32(h, 12) }
            if len == 0 { len = size > 0 ? size - pos : 0 }
            guard len >= 8 else { return nil }
            if type == "ftyp" || type == "moov" {
                guard len <= maxMoov else { return nil }
                var atom: [UInt8]
                if pos + len <= d.count { atom = Array(d[pos..<(pos + len)]) }
                else {
                    var have = pos < d.count ? Array(d[pos...]) : []
                    guard let more = await MusicTagReader.fetch(m, from: pos + have.count, count: len - have.count) else { return nil }
                    have += more
                    atom = have
                }
                if type == "ftyp" { ftyp = atom } else { return ftyp + atom }
            }
            pos += len
            if size > 0, pos >= size { return nil }
        }
        return nil
    }

    /// DSF：头 28 字节 + fmt 52 字节 + data 块头 12 字节；元数据（ID3v2）在文件尾，偏移写在头里
    private static func dsf(_ m: PlayableMedia, _ d: [UInt8]) async -> [UInt8]? {
        guard d.count >= 92, ascii(d, 28, 4) == "fmt ", ascii(d, 80, 4) == "data" else { return nil }
        let meta = le64(d, 20)
        guard meta > 92 else { return nil }
        guard let h = await MusicTagReader.fetch(m, from: meta, count: 10), h.count == 10, ascii(h, 0, 3) == "ID3" else { return nil }
        let full = MusicTagReader.syncsafe(h, 6) + 10
        guard full <= maxTag, let tag = await MusicTagReader.fetch(m, from: meta, count: full) else { return nil }
        var out = Array(d[0..<92]) + tag
        putLE64(&out, 12, out.count)       // 文件总长
        putLE64(&out, 20, 92)              // 元数据偏移
        putLE64(&out, 84, 12)              // data 块只剩块头
        return out
    }

    static func ascii(_ b: [UInt8], _ i: Int, _ n: Int) -> String {
        guard i >= 0, i + n <= b.count else { return "" }
        return String(bytes: b[i..<(i + n)], encoding: .ascii) ?? ""
    }
    static func le64(_ b: [UInt8], _ i: Int) -> Int {
        guard i + 8 <= b.count else { return 0 }
        var v = 0
        for k in (0..<8).reversed() { v = v << 8 | Int(b[i + k]) }
        return v
    }
    static func putLE64(_ b: inout [UInt8], _ i: Int, _ v: Int) {
        for k in 0..<8 { b[i + k] = UInt8((v >> (8 * k)) & 0xFF) }
    }
}
