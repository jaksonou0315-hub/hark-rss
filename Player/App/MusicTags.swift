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
    var isEmpty: Bool { title == nil && artist == nil && album == nil && art == nil && track == nil }
}

enum MusicTagReader {
    static let headBytes = 256 * 1024
    static let maxBytes = 8 * 1024 * 1024

    /// 扫描用：封面在后台先缩成 600px，主线程只写小文件
    static func readSmallArt(_ p: SourceProvider, _ f: RemoteFile) async -> FileTags? {
        var tags = await read(p, f)
        if let a = tags?.art { tags?.art = autoreleasepool { MusicStore.shrinkArt(a) } }
        return tags
    }

    static func read(_ p: SourceProvider, _ f: RemoteFile) async -> FileTags? {
        guard let m = try? await p.playable(f) else { return nil }
        return await read(m, ext: f.ext)
    }

    static func read(_ m: PlayableMedia, ext: String) async -> FileTags? {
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
        return r
    }

    // MARK: bytes

    /// nil = 读不到；服务器不支持 Range 时只接受从 0 开始的读取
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
        guard code == 206 || (code == 200 && from == 0) else { return nil }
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
            case "ALBUM": t.album = t.album ?? v
            case "ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST": t.albumArtist = t.albumArtist ?? v
            case "TRACKNUMBER": t.track = t.track ?? firstInt(v)
            case "DISCNUMBER": t.disc = t.disc ?? firstInt(v)
            case "DATE", "YEAR", "ORIGINALDATE": t.year = t.year ?? year(v)
            default: break
            }
        }
        if !artists.isEmpty { t.artist = artists.joined(separator: " / ") }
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
