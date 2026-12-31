import Foundation

/// 1.23.139 音质徽章：格式名一律来自真实编码，不用扩展名充当。
/// 各格式只读文件头（远程 HTTP Range），M4A 的 moov 在文件尾时按 atom 偏移再取一段。结果按歌缓存到 audio-quality.json。
struct AudioInfo: Codable, Equatable {
    var codec: String
    var bits = 0          // 只对无损有意义
    var sr = 0            // Hz
    var ch = 0
    var dur: Double = 0   // 秒，0 = 不知道
    var total: Int64 = 0  // 文件总长，0 = 不知道
    var kbps = 0          // 文件头给的码率（CBR MP3 等），size÷dur 优先
}

enum AudioProbe {
    static let exts: Set<String> = ["flac", "m4a", "m4b", "mp4", "m4r", "alac", "wav", "aif", "aiff", "aifc", "ape", "dsf", "dff", "mp3", "aac"]
    static func handles(_ ext: String) -> Bool { exts.contains(ext.lowercased()) }
    static let lossless: Set<String> = ["FLAC", "ALAC", "WAV", "AIFF", "APE", "WavPack", "TAK", "PCM", "WMA 无损", "TrueHD"]

    // MARK: cache (Application Support/audio-quality.json，存储与缓存 → 数据请求缓存)
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("audio-quality.json")
    @MainActor static var cache: [String: AudioInfo] = {
        guard let d = try? Data(contentsOf: file), let v = try? JSONDecoder().decode([String: AudioInfo].self, from: d) else { return [:] }
        return v
    }()
    @MainActor private static var writeTask: Task<Void, Never>?
    /// A15 上限 8000 条（超了随机丢掉一部分旧的）；编码和写盘放后台、合并 2 秒内的多次写
    @MainActor static func store(_ id: String, _ i: AudioInfo) {
        cache[id] = i
        if cache.count > 8000 { for k in cache.keys.prefix(cache.count - 6000) where k != id { cache[k] = nil } }
        writeTask?.cancel()
        let snap = cache, url = file
        writeTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if Task.isCancelled { return }
            guard let d = try? JSONEncoder().encode(snap) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: url, options: .atomic)
        }
    }

    static func probe(_ m: PlayableMedia, ext: String) async -> AudioInfo? {
        switch ext.lowercased() {
        case "flac":
            guard let f = await MusicTagReader.flacInfo(m) else { return nil }
            return AudioInfo(codec: "FLAC", bits: f.bits, sr: f.sr, ch: f.ch, dur: f.samples > 0 && f.sr > 0 ? Double(f.samples) / Double(f.sr) : 0, total: f.total)
        case "m4a", "m4b", "mp4", "m4r", "alac": return await mp4(m)
        case "wav": return await wav(m)
        case "aif", "aiff", "aifc": return await aiff(m)
        case "ape": return await ape(m)
        case "dsf": return await dsf(m)
        case "dff": return await dff(m)
        case "mp3": return await mp3(m)
        case "aac": return await adts(m)
        default: return nil
        }
    }

    // MARK: bytes helpers
    private static func be(_ d: [UInt8], _ i: Int, _ n: Int) -> Int {
        guard i >= 0, i + n <= d.count else { return 0 }
        var v = 0; for k in 0..<n { v = (v << 8) | Int(d[i + k]) }; return v
    }
    private static func le(_ d: [UInt8], _ i: Int, _ n: Int) -> Int {
        guard i >= 0, i + n <= d.count else { return 0 }
        var v = 0; for k in (0..<n).reversed() { v = (v << 8) | Int(d[i + k]) }; return v
    }
    private static func tag(_ d: [UInt8], _ i: Int) -> String {
        guard i >= 0, i + 4 <= d.count else { return "" }
        return String(bytes: d[i..<i + 4], encoding: .isoLatin1) ?? ""
    }

    // MARK: MP4 / M4A：moov → trak(soun) → mdhd + stsd
    static func mp4(_ m: PlayableMedia) async -> AudioInfo? {
        guard let (d, total) = await MusicTagReader.head(m, from: 0, count: 262_144), d.count >= 16 else { return nil }
        var pos = 0
        var moov: [UInt8]?
        // 顶层 atom：在头部里找 moov；没有就按 atom 长度跳到它（moov 在文件尾）
        var off = 0
        var buf = d
        for _ in 0..<32 {
            guard pos + 8 <= buf.count else {
                guard total == 0 || Int64(off + pos) < total, let (b, _) = await MusicTagReader.head(m, from: off + pos, count: 16) , b.count >= 16 else { break }
                buf = b; off += pos; pos = 0; continue
            }
            var size = be(buf, pos, 4); let t = tag(buf, pos + 4); var hdr = 8
            if size == 1 { size = be(buf, pos + 8, 8); hdr = 16 } else if size == 0 { size = Int(total) - off - pos }
            guard size >= hdr else { break }
            if t == "moov" {
                guard size <= 16_000_000 else { break }
                if pos + size <= buf.count { moov = Array(buf[pos..<pos + size]) }
                else if let (b, _) = await MusicTagReader.head(m, from: off + pos, count: size), b.count >= size { moov = b }
                break
            }
            pos += size
        }
        guard let mv = moov else { return nil }
        var info: AudioInfo?
        walk(mv, from: 8, to: mv.count, info: &info, timescale: 0, mdur: 0)
        info?.total = total
        return info
    }

    private static func walk(_ d: [UInt8], from: Int, to: Int, info: inout AudioInfo?, timescale: Int, mdur: Int) {
        var p = from, ts = timescale, du = mdur
        while p + 8 <= to, info == nil || info?.dur == 0 {
            var size = be(d, p, 4); let t = tag(d, p + 4); var h = 8
            if size == 1 { size = be(d, p + 8, 8); h = 16 }
            guard size >= h, p + size <= to else { break }
            switch t {
            case "trak", "mdia", "minf", "stbl":
                var sub: AudioInfo?
                walk(d, from: p + h, to: p + size, info: &sub, timescale: ts, mdur: du)
                if let s = sub, info == nil { info = s }
            case "mdhd":
                guard p + h + 28 <= to else { break }                 // A15 越界检查（截断 / 损坏的文件头）
                let v = d[p + h]
                if v == 1 { ts = be(d, p + h + 20, 4); du = be(d, p + h + 24, 8) } else { ts = be(d, p + h + 12, 4); du = be(d, p + h + 16, 4) }
            case "stsd":
                if let e = sampleEntry(d, at: p + h + 8, end: p + size) { info = e }
            default: break
            }
            p += size
        }
        if var i = info, i.dur == 0, ts > 0, du > 0 { i.dur = Double(du) / Double(ts); info = i }
    }

    private static func sampleEntry(_ d: [UInt8], at e: Int, end: Int) -> AudioInfo? {
        let size = be(d, e, 4), t = tag(d, e + 4)
        guard size >= 36, e + size <= end else { return nil }
        let ch = be(d, e + 24, 2), ss = be(d, e + 26, 2), sr = be(d, e + 32, 2)
        let ver = be(d, e + 16, 2)
        let kids = e + 36 + (ver == 1 ? 16 : ver == 2 ? 36 : 0)
        func child(_ name: String) -> Int? {
            var p = kids
            while p + 8 <= e + size { let s = be(d, p, 4); if tag(d, p + 4) == name { return p }; guard s >= 8 else { return nil }; p += s }
            return nil
        }
        switch t {
        case "alac":
            if let c = child("alac") {
                let b = c + 12
                return AudioInfo(codec: "ALAC", bits: Int(d[b + 5]), sr: be(d, b + 20, 4), ch: Int(d[b + 9]))
            }
            return AudioInfo(codec: "ALAC", bits: ss, sr: sr, ch: ch)
        case "mp4a":
            var codec = "AAC"
            if let c = child("esds") {
                let s = be(d, c, 4)
                var i = c + 12
                while i < c + s - 1 {
                    if d[i] == 0x04, i + 6 < d.count {          // DecoderConfigDescriptor
                        var j = i + 1; while j < d.count, d[j] & 0x80 != 0 { j += 1 }; j += 1
                        if d[j] == 0x6B || d[j] == 0x69 { codec = "MP3" }
                    }
                    if d[i] == 0x05, i + 2 < d.count {          // DecSpecificInfo → AOT
                        var j = i + 1; while j < d.count, d[j] & 0x80 != 0 { j += 1 }; j += 1
                        if j < d.count { let aot = Int(d[j] >> 3); if aot == 5 { codec = "HE-AAC" } else if aot == 29 { codec = "HE-AAC v2" } }
                        break
                    }
                    i += 1
                }
            }
            return AudioInfo(codec: codec, sr: sr, ch: ch)
        case "ac-3": return AudioInfo(codec: "杜比 AC-3", sr: sr, ch: ch)
        case "ec-3": return AudioInfo(codec: "杜比 E-AC-3", sr: sr, ch: ch)
        case "ac-4": return AudioInfo(codec: "杜比 AC-4", sr: sr, ch: ch)
        case "fLaC": return AudioInfo(codec: "FLAC", bits: ss, sr: sr, ch: ch)
        case "Opus": return AudioInfo(codec: "Opus", sr: 48000, ch: ch)
        case ".mp3": return AudioInfo(codec: "MP3", sr: sr, ch: ch)
        case "lpcm", "sowt", "twos", "in24", "in32", "fl32": return AudioInfo(codec: "PCM", bits: ss, sr: sr, ch: ch)
        default: return nil
        }
    }

    // MARK: WAV：fmt + data
    static func wav(_ m: PlayableMedia) async -> AudioInfo? {
        guard let (d, total) = await MusicTagReader.head(m, from: 0, count: 65536), tag(d, 0) == "RIFF", tag(d, 8) == "WAVE" else { return nil }
        var p = 12, info: AudioInfo?, rate = 0
        while p + 8 <= d.count {
            let id = tag(d, p), s = le(d, p + 4, 4)
            if id == "fmt " {
                let fmt = le(d, p + 8, 2), ch = le(d, p + 10, 2), sr = le(d, p + 12, 4); rate = le(d, p + 16, 4)
                let bits = le(d, p + 22, 2)
                var sub = fmt
                if fmt == 0xFFFE { sub = le(d, p + 32, 2) }
                let codec = sub == 0x55 ? "MP3" : sub == 0x2000 ? "杜比 AC-3" : "WAV"
                info = AudioInfo(codec: codec, bits: codec == "WAV" ? bits : 0, sr: sr, ch: ch, total: total)
            } else if id == "data", var i = info {
                if rate > 0 { i.dur = Double(s) / Double(rate) }
                return i
            }
            p += 8 + s + (s & 1)
        }
        return info
    }

    // MARK: AIFF：COMM
    static func aiff(_ m: PlayableMedia) async -> AudioInfo? {
        guard let (d, total) = await MusicTagReader.head(m, from: 0, count: 65536), tag(d, 0) == "FORM" else { return nil }
        var p = 12
        while p + 8 <= d.count {
            let id = tag(d, p), s = be(d, p + 4, 4)
            if id == "COMM" {
                let ch = be(d, p + 8, 2), frames = be(d, p + 10, 4), bits = be(d, p + 14, 2)
                // 80-bit 扩展精度采样率
                let exp = (be(d, p + 16, 2) & 0x7FFF) - 16383
                var mu: UInt64 = 0; for k in 0..<8 where p + 18 + k < d.count { mu = (mu << 8) | UInt64(d[p + 18 + k]) }
                let mant = Double(mu) / 9_223_372_036_854_775_808.0
                let sr = Int((mant * pow(2, Double(exp))).rounded())
                var codec = "AIFF"
                if tag(d, 8) == "AIFC", s >= 22 { let c = tag(d, p + 26); if !["NONE", "sowt", "twos", "fl32", "fl64", "in24", "in32"].contains(c) { codec = c.trimmingCharacters(in: .whitespaces).uppercased() } }
                return AudioInfo(codec: codec, bits: codec == "AIFF" ? bits : 0, sr: sr, ch: ch, dur: sr > 0 ? Double(frames) / Double(sr) : 0, total: total)
            }
            p += 8 + s + (s & 1)
        }
        return nil
    }

    // MARK: APE（Monkey's Audio）
    static func ape(_ m: PlayableMedia) async -> AudioInfo? {
        guard let (d0, total) = await MusicTagReader.head(m, from: 0, count: 65536) else { return nil }
        var d = d0, b = 0
        if tag(d, 0).hasPrefix("ID3") { b = MusicTagReader.syncsafe(d, 6) + 10; if b + 80 > d.count, let (e, _) = await MusicTagReader.head(m, from: b, count: 4096) { d = e; b = 0 } }
        guard tag(d, b) == "MAC " else { return nil }
        let ver = le(d, b + 4, 2)
        var bits = 16, ch = 0, sr = 0, frames = 0, final = 0, bpf = 0
        if ver >= 3980 {
            let h = b + le(d, b + 8, 4)
            bpf = le(d, h + 4, 4); final = le(d, h + 8, 4); frames = le(d, h + 12, 4)
            bits = le(d, h + 16, 2); ch = le(d, h + 18, 2); sr = le(d, h + 20, 4)
        } else {
            let comp = le(d, b + 6, 2), flags = le(d, b + 8, 2)
            ch = le(d, b + 10, 2); sr = le(d, b + 12, 4); frames = le(d, b + 24, 4); final = le(d, b + 28, 4)
            bits = flags & 0x1 != 0 ? 8 : flags & 0x8 != 0 ? 24 : 16
            bpf = ver >= 3950 ? 73728 * 4 : (ver >= 3900 || (ver >= 3800 && comp == 4000)) ? 73728 : 9216
        }
        guard sr > 0 else { return nil }
        let samples = frames > 0 ? (frames - 1) * bpf + final : 0
        return AudioInfo(codec: "APE", bits: bits, sr: sr, ch: ch, dur: Double(samples) / Double(sr), total: total)
    }

    // MARK: DSD
    static func dsf(_ m: PlayableMedia) async -> AudioInfo? {
        guard let (d, total) = await MusicTagReader.head(m, from: 0, count: 128), tag(d, 0) == "DSD ", tag(d, 28) == "fmt " else { return nil }
        let ch = le(d, 52, 4), sr = le(d, 56, 4), n = le(d, 64, 8)
        guard sr > 0 else { return nil }
        return AudioInfo(codec: dsdName(sr), sr: sr, ch: ch, dur: Double(n) / Double(sr), total: total)
    }
    static func dff(_ m: PlayableMedia) async -> AudioInfo? {
        guard let (d, total) = await MusicTagReader.head(m, from: 0, count: 65536), tag(d, 0) == "FRM8", tag(d, 12) == "DSD " else { return nil }
        var sr = 0, ch = 0, dst = false
        func scan(_ a: Int, _ e: Int) -> Int? {
            var q = a
            while q + 12 <= min(e, d.count) {
                let id = tag(d, q), s = be(d, q + 4, 8)
                switch id {
                case "PROP": if let r = scan(q + 16, q + 12 + s) { return r }
                case "FS  ": sr = be(d, q + 12, 4)
                case "CHNL": ch = be(d, q + 12, 2)
                case "CMPR": dst = tag(d, q + 12) == "DST "
                case "DSD ": return s
                default: break
                }
                q += 12 + s + (s & 1)
            }
            return nil
        }
        let bytes = scan(16, d.count)
        guard sr > 0 else { return nil }
        var i = AudioInfo(codec: dst ? "DST" : dsdName(sr), sr: sr, ch: ch, total: total)
        if let n = bytes, ch > 0, !dst { i.dur = Double(n) * 8 / Double(ch) / Double(sr) }
        return i
    }
    static func dsdName(_ sr: Int) -> String {
        let r = Int((Double(sr) / 44100).rounded())
        return r >= 64 ? "DSD\(r)" : "DSD"
    }

    // MARK: MP3：第一帧帧头 + Xing / VBRI
    static func mp3(_ m: PlayableMedia) async -> AudioInfo? {
        guard let (d0, total) = await MusicTagReader.head(m, from: 0, count: 32768) else { return nil }
        var d = d0, base = 0, skip = 0
        if tag(d, 0).hasPrefix("ID3") {
            skip = MusicTagReader.syncsafe(d, 6) + 10 + ((d[5] & 0x10) != 0 ? 10 : 0)
            if skip + 4096 > d.count { guard let (e, _) = await MusicTagReader.head(m, from: skip, count: 16384) else { return nil }; d = e; base = 0 } else { base = skip }
        }
        let rates: [[Int]] = [[44100, 48000, 32000], [22050, 24000, 16000], [11025, 12000, 8000]]
        let br1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        let br2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
        var i = base
        while i + 4 <= d.count {
            if d[i] == 0xFF, d[i + 1] & 0xE0 == 0xE0 {
                let v = Int(d[i + 1] >> 3) & 3, layer = Int(d[i + 1] >> 1) & 3
                let bi = Int(d[i + 2] >> 4), si = Int(d[i + 2] >> 2) & 3, mode = Int(d[i + 3] >> 6)
                if v != 1, layer == 1, bi != 0, bi != 15, si != 3 {
                    let vi = v == 3 ? 0 : v == 2 ? 1 : 2
                    let sr = rates[vi][si], ch = mode == 3 ? 1 : 2
                    var info = AudioInfo(codec: "MP3", sr: sr, ch: ch, total: total, kbps: vi == 0 ? br1[bi] : br2[bi])
                    let spf = vi == 0 ? 1152 : 576
                    let side = vi == 0 ? (ch == 1 ? 17 : 32) : (ch == 1 ? 9 : 17)
                    let x = i + 4 + side
                    if tag(d, x) == "Xing" || tag(d, x) == "Info" {
                        let fl = be(d, x + 4, 4)
                        if fl & 1 != 0 { let n = be(d, x + 8, 4); if n > 0 { info.dur = Double(n * spf) / Double(sr) } }
                        if fl & 2 != 0, info.dur > 0 { let bytes = be(d, x + (fl & 1 != 0 ? 12 : 8), 4); info.kbps = Int(Double(bytes) * 8 / info.dur / 1000) }
                    } else if tag(d, i + 36) == "VBRI" {
                        let bytes = be(d, i + 46, 4), n = be(d, i + 50, 4)
                        if n > 0 { info.dur = Double(n * spf) / Double(sr); info.kbps = Int(Double(bytes) * 8 / info.dur / 1000) }
                    } else if total > 0, info.kbps > 0 {
                        info.dur = Double(total - Int64(skip)) * 8 / Double(info.kbps * 1000)   // CBR
                    }
                    return info
                }
            }
            i += 1
        }
        return nil
    }

    // MARK: ADTS AAC
    static func adts(_ m: PlayableMedia) async -> AudioInfo? {
        guard let (d, total) = await MusicTagReader.head(m, from: 0, count: 8192) else { return nil }
        let rates = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
        var i = 0
        while i + 7 <= d.count {
            if d[i] == 0xFF, d[i + 1] & 0xF6 == 0xF0 {
                let si = Int(d[i + 2] >> 2) & 0xF
                let ch = (Int(d[i + 2] & 1) << 2) | Int(d[i + 3] >> 6)
                if si < rates.count { return AudioInfo(codec: "AAC", sr: rates[si], ch: ch, total: total) }
            }
            i += 1
        }
        return nil
    }

    // MARK: VLC fourcc → 名称
    static func vlcName(_ fourcc: UInt32) -> String? {
        let s = String(bytes: [UInt8(fourcc & 0xFF), UInt8((fourcc >> 8) & 0xFF), UInt8((fourcc >> 16) & 0xFF), UInt8(fourcc >> 24)], encoding: .isoLatin1) ?? ""
        let map = ["opus": "Opus", "vorb": "Vorbis", "wvpk": "WavPack", "tak ": "TAK", "wma1": "WMA", "wma2": "WMA", "wmap": "WMA Pro",
                   "wmal": "WMA 无损", "mpga": "MP3", "mp3 ": "MP3", "mp4a": "AAC", "alac": "ALAC", "flac": "FLAC", "a52 ": "杜比 AC-3",
                   "eac3": "杜比 E-AC-3", "dts ": "DTS", "APE ": "APE", "ape ": "APE", "mlp ": "TrueHD", "trhd": "TrueHD", "spx ": "Speex",
                   "s16l": "PCM", "s24l": "PCM", "s32l": "PCM", "f32l": "PCM", "araw": "PCM", "dsd ": "DSD", "atrc": "ATRAC"]
        return map[s]
    }
}
