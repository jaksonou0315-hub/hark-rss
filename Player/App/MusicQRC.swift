import Foundation

/// 1.23.228 QQ 音乐逐字歌词（QRC）单独通道。
/// lyric_download.fcg 拿十六进制密文 → QQ 自己改过的 3DES（非标准 DES，照 WXRIW/QQMusicDecoder MIT 实现移植）→ zlib 解压
/// → XML 里 LyricContent 的 [行起ms,行长ms]字(字起ms,字长ms)… → 增强 LRC。
/// 任何一步失败都返回 nil，调用方退回 QQ 普通逐行歌词；不影响网易云、酷狗等其他来源。
enum QQQRC {
    // MARK: 取歌词
    static func fetch(songID: String) async -> String? {
        guard !songID.isEmpty,
              let u = LyricSrc.url("https://c.y.qq.com/qqmusic/fcgi-bin/lyric_download.fcg",
                                   [("version", "15"), ("miniversion", "82"), ("lrctype", "4"), ("musicid", songID)]),
              let d = await LyricSrc.data(u, referer: "https://y.qq.com/") else { return nil }
        let x = String(decoding: d, as: UTF8.self)
        guard let r = x.range(of: #"<content[^>]*><!\[CDATA\[([0-9A-Fa-f]+)\]\]>"#, options: .regularExpression) else { return nil }
        let seg = String(x[r])
        guard let a = seg.range(of: "CDATA["), let b = seg.range(of: "]]>") else { return nil }
        let hex = String(seg[a.upperBound..<b.lowerBound])
        guard let xml = decrypt(hex: hex), let body = lyricContent(xml) else { return nil }
        return toLrc(body)
    }

    static func lyricContent(_ xml: String) -> String? {
        guard let r = xml.range(of: "LyricContent=\"") else { return xml.contains("[") ? xml : nil }
        let rest = xml[r.upperBound...]
        guard let e = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<e])
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// [起,长]字(起,长)字(起,长)… 时间都是绝对毫秒
    static func toLrc(_ s: String) -> String? {
        let lineRe = try! NSRegularExpression(pattern: #"^\[(\d+),(\d+)\](.*)$"#)
        let wRe = try! NSRegularExpression(pattern: #"(.*?)\((\d+),(\d+)\)"#)
        var out: [String] = [], words = 0
        for l in s.components(separatedBy: .newlines) {
            let t = l.trimmingCharacters(in: .whitespaces)
            guard let m = lineRe.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { continue }
            let ns = t as NSString
            let st = (Double(ns.substring(with: m.range(at: 1))) ?? 0) / 1000
            let body = ns.substring(with: m.range(at: 3)) as NSString
            var line = "[\(LyricSrc.ts(st))]", end = st, any = false
            for w in wRe.matches(in: body as String, range: NSRange(location: 0, length: body.length)) {
                let ws = (Double(body.substring(with: w.range(at: 2))) ?? 0) / 1000
                let wd = (Double(body.substring(with: w.range(at: 3))) ?? 0) / 1000
                line += "<\(LyricSrc.ts(ws))>" + body.substring(with: w.range(at: 1))
                end = ws + wd; words += 1; any = true
            }
            out.append(any ? line + "<\(LyricSrc.ts(end))>" : line)
        }
        return words > 0 ? out.joined(separator: "\n") : nil
    }

    // MARK: 解密
    static func decrypt(hex: String) -> String? {
        let h = Array(hex.utf8)
        guard h.count >= 16, h.count % 16 == 0 else { return nil }
        func nib(_ c: UInt8) -> UInt8? {
            switch c { case 48...57: return c - 48; case 65...70: return c - 55; case 97...102: return c - 87; default: return nil }
        }
        var b = [UInt8](); b.reserveCapacity(h.count / 2)
        var i = 0
        while i < h.count { guard let x = nib(h[i]), let y = nib(h[i + 1]) else { return nil }; b.append(x << 4 | y); i += 2 }
        var out = [UInt8](); out.reserveCapacity(b.count)
        var j = 0
        while j < b.count {
            var blk = Array(b[j..<j + 8])
            for s in schedule { blk = crypt(blk, s) }
            out += blk; j += 8
        }
        guard out.count > 2, let d = LyricSrc.inflate(Array(out.dropFirst(2))) else { return nil }   // 去掉 zlib 头
        var s = String(decoding: d, as: UTF8.self)
        if s.hasPrefix("\u{FEFF}") { s.removeFirst() }
        return s
    }

    private static let key = Array("!@#)(*$%123ZXC!@!@#)(NHL".utf8)
    private static let schedule: [[[UInt8]]] = [
        keySchedule(Array(key[16..<24]), decrypt: true),
        keySchedule(Array(key[8..<16]), decrypt: false),
        keySchedule(Array(key[0..<8]), decrypt: true),
    ]

    // QQ 的 S 盒有几处和标准 DES 不同（照抄，不能改）
    private static let sbox: [[UInt8]] = [
        [14,4,13,1,2,15,11,8,3,10,6,12,5,9,0,7,0,15,7,4,14,2,13,1,10,6,12,11,9,5,3,8,4,1,14,8,13,6,2,11,15,12,9,7,3,10,5,0,15,12,8,2,4,9,1,7,5,11,3,14,10,0,6,13],
        [15,1,8,14,6,11,3,4,9,7,2,13,12,0,5,10,3,13,4,7,15,2,8,15,12,0,1,10,6,9,11,5,0,14,7,11,10,4,13,1,5,8,12,6,9,3,2,15,13,8,10,1,3,15,4,2,11,6,7,12,0,5,14,9],
        [10,0,9,14,6,3,15,5,1,13,12,7,11,4,2,8,13,7,0,9,3,4,6,10,2,8,5,14,12,11,15,1,13,6,4,9,8,15,3,0,11,1,2,12,5,10,14,7,1,10,13,0,6,9,8,7,4,15,14,3,11,5,2,12],
        [7,13,14,3,0,6,9,10,1,2,8,5,11,12,4,15,13,8,11,5,6,15,0,3,4,7,2,12,1,10,14,9,10,6,9,0,12,11,7,13,15,1,3,14,5,2,8,4,3,15,0,6,10,10,13,8,9,4,5,11,12,7,2,14],
        [2,12,4,1,7,10,11,6,8,5,3,15,13,0,14,9,14,11,2,12,4,7,13,1,5,0,15,10,3,9,8,6,4,2,1,11,10,13,7,8,15,9,12,5,6,3,0,14,11,8,12,7,1,14,2,13,6,15,0,9,10,4,5,3],
        [12,1,10,15,9,2,6,8,0,13,3,4,14,7,5,11,10,15,4,2,7,12,9,5,6,1,13,14,0,11,3,8,9,14,15,5,2,8,12,3,7,0,4,10,1,13,11,6,4,3,2,12,9,5,15,10,11,14,1,7,6,0,8,13],
        [4,11,2,14,15,0,8,13,3,12,9,7,5,10,6,1,13,0,11,7,4,9,1,10,14,3,5,12,2,15,8,6,1,4,11,13,12,3,7,14,10,15,6,8,0,5,9,2,6,11,13,8,1,4,10,7,9,5,0,15,14,2,3,12],
        [13,2,8,4,6,15,11,1,10,9,3,14,5,0,12,7,1,15,13,8,10,3,7,4,12,5,6,11,0,14,9,2,7,11,4,1,9,12,14,2,0,6,10,13,15,3,5,8,2,1,14,7,4,10,8,13,15,12,9,0,3,5,6,11],
    ]
    private static let shifts: [UInt32] = [1,1,2,2,2,2,2,2,1,2,2,2,2,2,2,1]
    private static let permC = [56,48,40,32,24,16,8,0,57,49,41,33,25,17,9,1,58,50,42,34,26,18,10,2,59,51,43,35]
    private static let permD = [62,54,46,38,30,22,14,6,61,53,45,37,29,21,13,5,60,52,44,36,28,20,12,4,27,19,11,3]
    private static let compress = [13,16,10,23,0,4,2,27,14,5,20,9,22,18,11,3,25,7,15,6,26,19,12,1,
                                   40,51,30,36,46,54,29,39,50,44,32,47,43,48,38,55,33,52,45,41,49,35,28,31]
    private static let ip0 = [57,49,41,33,25,17,9,1,59,51,43,35,27,19,11,3,61,53,45,37,29,21,13,5,63,55,47,39,31,23,15,7]
    private static let perm = [15,6,19,20,28,11,27,16,0,14,22,25,4,17,30,9,1,7,23,13,31,26,2,8,18,12,29,5,21,10,3,24]

    @inline(__always) private static func bitnum(_ a: [UInt8], _ b: Int, _ c: Int) -> UInt32 {
        (UInt32((a[b / 32 * 4 + 3 - (b % 32) / 8] >> UInt8(7 - b % 8)) & 1)) << UInt32(c)
    }
    @inline(__always) private static func intr(_ a: UInt32, _ b: Int, _ c: Int) -> UInt8 {
        UInt8(truncatingIfNeeded: ((a >> UInt32(31 - b)) & 1) << UInt32(c))
    }
    @inline(__always) private static func intl(_ a: UInt32, _ b: Int, _ c: Int) -> UInt32 {
        ((a << UInt32(b)) & 0x8000_0000) >> UInt32(c)
    }
    @inline(__always) private static func sbit(_ a: UInt8) -> Int {
        Int((a & 0x20) | ((a & 0x1f) >> 1) | ((a & 0x01) << 4))
    }

    private static func keySchedule(_ k: [UInt8], decrypt: Bool) -> [[UInt8]] {
        var s = [[UInt8]](repeating: [UInt8](repeating: 0, count: 6), count: 16)
        var c: UInt32 = 0, d: UInt32 = 0
        for i in 0..<28 { c |= bitnum(k, permC[i], 31 - i); d |= bitnum(k, permD[i], 31 - i) }
        for i in 0..<16 {
            let sh = shifts[i]
            c = ((c << sh) | (c >> (28 - sh))) & 0xffff_fff0
            d = ((d << sh) | (d >> (28 - sh))) & 0xffff_fff0
            let g = decrypt ? 15 - i : i
            for j in 0..<24 { s[g][j / 8] |= intr(c, compress[j], 7 - j % 8) }
            for j in 24..<48 { s[g][j / 8] |= intr(d, compress[j] - 27, 7 - j % 8) }
        }
        return s
    }

    private static func f(_ st: UInt32, _ k: [UInt8]) -> UInt32 {
        var t1: UInt32 = intl(st, 31, 0) | ((st & 0xf000_0000) >> 1) | intl(st, 4, 5)
        t1 |= intl(st, 3, 6) | ((st & 0x0f00_0000) >> 3) | intl(st, 8, 11)
        t1 |= intl(st, 7, 12) | ((st & 0x00f0_0000) >> 5) | intl(st, 12, 17)
        t1 |= intl(st, 11, 18) | ((st & 0x000f_0000) >> 7) | intl(st, 16, 23)
        var t2: UInt32 = intl(st, 15, 0) | ((st & 0x0000_f000) << 15) | intl(st, 20, 5)
        t2 |= intl(st, 19, 6) | ((st & 0x0000_0f00) << 13) | intl(st, 24, 11)
        t2 |= intl(st, 23, 12) | ((st & 0x0000_00f0) << 11) | intl(st, 28, 17)
        t2 |= intl(st, 27, 18) | ((st & 0x0000_000f) << 9) | intl(st, 0, 23)
        var l: [UInt8] = [UInt8(truncatingIfNeeded: t1 >> 24), UInt8(truncatingIfNeeded: t1 >> 16), UInt8(truncatingIfNeeded: t1 >> 8),
                          UInt8(truncatingIfNeeded: t2 >> 24), UInt8(truncatingIfNeeded: t2 >> 16), UInt8(truncatingIfNeeded: t2 >> 8)]
        for i in 0..<6 { l[i] ^= k[i] }
        let v: [UInt8] = [l[0] >> 2, ((l[0] & 3) << 4) | (l[1] >> 4), ((l[1] & 15) << 2) | (l[2] >> 6), l[2] & 63,
                          l[3] >> 2, ((l[3] & 3) << 4) | (l[4] >> 4), ((l[4] & 15) << 2) | (l[5] >> 6), l[5] & 63]
        var s: UInt32 = 0
        for i in 0..<8 { s |= UInt32(sbox[i][sbit(v[i])]) << UInt32(28 - 4 * i) }
        var r: UInt32 = 0
        for i in 0..<32 { r |= intl(s, perm[i], i) }
        return r
    }

    private static func crypt(_ inp: [UInt8], _ k: [[UInt8]]) -> [UInt8] {
        var s0: UInt32 = 0, s1: UInt32 = 0
        for i in 0..<32 { s0 |= bitnum(inp, ip0[i], 31 - i); s1 |= bitnum(inp, ip0[i] - 1, 31 - i) }
        for i in 0..<15 { let t = s1; s1 = f(s1, k[i]) ^ s0; s0 = t }
        s0 = f(s1, k[15]) ^ s0
        var o = [UInt8](repeating: 0, count: 8)
        let idx = [3, 2, 1, 0, 7, 6, 5, 4]
        for n in 0..<8 {
            let b = 7 - n
            o[idx[n]] = intr(s1, b, 7) | intr(s0, b, 6) | intr(s1, b + 8, 5) | intr(s0, b + 8, 4)
                      | intr(s1, b + 16, 3) | intr(s0, b + 16, 2) | intr(s1, b + 24, 1) | intr(s0, b + 24, 0)
        }
        return o
    }
}
