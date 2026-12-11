import Foundation

// MARK: - CUE 整轨分割
// 扫描时发现同目录的 .cue，就把它指向的整轨文件（FLAC / APE / WAV / WV 等）拆成虚拟分轨：
// 每一轨是同一个文件的一段（cueStart ..< cueEnd），播放时跳到起点、到终点切下一轨。
// .cue 常见 GBK 编码：先按 BOM / UTF-8 严格解码，失败再试 GB18030、Big5、Shift-JIS。

struct CueSheet {
    struct Track {
        var number: Int
        var title: String?
        var performer: String?
        var start: Double
        var file: String
    }
    var title: String?
    var performer: String?
    var year: Int?
    var disc: Int?
    var tracks: [Track] = []
    /// 按 FILE 分组，每轨的终点 = 同文件下一轨的起点（最后一轨到文件结尾）
    func ranges() -> [(track: Track, end: Double?)] {
        var out: [(Track, Double?)] = []
        for (i, t) in tracks.enumerated() {
            let next = tracks[(i + 1)...].first { $0.file == t.file }
            out.append((t, next.map(\.start)))
        }
        return out
    }
}

enum MusicCue {
    static func decode(_ d: Data) -> String? {
        // A14 无 BOM 时 GBK / Big5 按常用字打分（以前先试 GB18030，繁体 CUE 会被解成乱码）
        if !d.starts(with: [0xEF, 0xBB, 0xBF]), !d.starts(with: [0xFF, 0xFE]), !d.starts(with: [0xFE, 0xFF]), String(data: d, encoding: .utf8) == nil {
            let s = ReadTxt.detect(d); return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s
        }
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { return String(data: d.dropFirst(3), encoding: .utf8) }
        if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]) { return String(data: d, encoding: .utf16) }
        if let s = String(data: d, encoding: .utf8) { return s }
        for cf in [CFStringEncodings.GB_18030_2000, .big5_HKSCS_1999, .shiftJIS] {
            let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cf.rawValue)))
            if let s = String(data: d, encoding: enc), !s.contains("\u{FFFD}") { return s }
        }
        return String(data: d, encoding: .isoLatin1)
    }

    /// 去掉引号；没引号时取整行剩下的部分
    private static func value(_ rest: Substring) -> String {
        let r = rest.trimmingCharacters(in: .whitespaces)
        if r.hasPrefix("\""), let end = r.lastIndex(of: "\""), end > r.startIndex {
            return String(r[r.index(after: r.startIndex)..<end])
        }
        return r
    }

    /// mm:ss:ff（75 帧一秒）
    private static func time(_ s: String) -> Double? {
        let p = s.split(separator: ":").compactMap { Double($0) }
        guard p.count == 3 else { return nil }
        return p[0] * 60 + p[1] + p[2] / 75
    }

    static func parse(_ text: String) -> CueSheet? {
        var sheet = CueSheet()
        var file: String?
        var cur: CueSheet.Track?
        var curIsAudio = false
        func flush() {
            if let c = cur, curIsAudio, c.start >= 0 { sheet.tracks.append(c) }
            cur = nil
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let head = line.prefix { !$0.isWhitespace }.uppercased()
            let rest = line.dropFirst(head.count)
            switch head {
            case "FILE":
                flush()
                var r = rest.trimmingCharacters(in: .whitespaces)
                if r.hasPrefix("\"") { file = value(Substring(r)) }
                else {
                    // FILE name.wav WAVE：去掉最后的类型
                    if let sp = r.lastIndex(of: " ") { r = String(r[..<sp]) }
                    file = r
                }
            case "TRACK":
                flush()
                let parts = rest.split(separator: " ")
                curIsAudio = parts.count >= 2 && parts[1].uppercased() == "AUDIO"
                if let n = parts.first.flatMap({ Int($0) }), let f = file {
                    cur = CueSheet.Track(number: n, start: -1, file: f)
                }
            case "TITLE":
                if cur != nil { cur?.title = value(rest) } else { sheet.title = value(rest) }
            case "PERFORMER":
                if cur != nil { cur?.performer = value(rest) } else { sheet.performer = value(rest) }
            case "INDEX":
                let parts = rest.split(separator: " ")
                if parts.count >= 2, parts[0] == "01", let t = time(String(parts[1])) { cur?.start = t }
            case "REM":
                let parts = rest.split(separator: " ", maxSplits: 1)
                guard parts.count == 2 else { break }
                let key = parts[0].uppercased(), v = value(parts[1])
                if key == "DATE", let y = Int(v.prefix(4)), (1900...2100).contains(y) { sheet.year = y }
                if key == "DISCNUMBER", let n = Int(v.split(separator: "/").first ?? "") { sheet.disc = n }
            default: break
            }
        }
        flush()
        return sheet.tracks.isEmpty ? nil : sheet
    }

    /// CUE 里写的 FILE 名对应目录里的哪个音频文件：同名 → 同名不同扩展名（cue 写 .wav 实际是 .flac）→ cue 和音频同名
    static func match(_ name: String, cue: RemoteFile, audio: [RemoteFile]) -> RemoteFile? {
        let n = (name.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent.lowercased()   // A14 Windows 反斜杠路径
        if let f = audio.first(where: { $0.name.lowercased() == n }) { return f }
        let base = (n as NSString).deletingPathExtension
        if let f = audio.first(where: { $0.baseName.lowercased() == base }) { return f }
        let cb = cue.baseName.lowercased()
        if let f = audio.first(where: { $0.baseName.lowercased() == cb }) { return f }
        return audio.count == 1 ? audio[0] : nil
    }
}
