import Foundation
import AVFoundation
import CryptoKit
import CoreText
import UIKit
import WebKit

// MARK: - 1.23.213 电子书听书：Edge 在线人声、背景音乐、笔记划线、导入字体（阅读独立通道）

// MARK: Edge TTS

enum EdgeVoices {
    struct V { let id: String; let name: String; let desc: String }
    static let all: [V] = [
        V(id: "zh-CN-XiaoxiaoNeural", name: "晓晓 Xiaoxiao", desc: "中文女声 · 温暖"),
        V(id: "zh-CN-XiaoyiNeural", name: "晓伊 Xiaoyi", desc: "中文女声 · 活泼"),
        V(id: "zh-CN-YunxiNeural", name: "云希 Yunxi", desc: "中文男声 · 阳光"),
        V(id: "zh-CN-YunjianNeural", name: "云健 Yunjian", desc: "中文男声 · 激昂"),
        V(id: "zh-CN-YunxiaNeural", name: "云夏 Yunxia", desc: "中文男声 · 少年"),
        V(id: "zh-CN-YunyangNeural", name: "云扬 Yunyang", desc: "中文男声 · 播音"),
        V(id: "zh-CN-liaoning-XiaobeiNeural", name: "晓北 Xiaobei", desc: "东北话女声"),
        V(id: "zh-CN-shaanxi-XiaoniNeural", name: "晓妮 Xiaoni", desc: "陕西话女声"),
        V(id: "zh-HK-HiuMaanNeural", name: "曉曼 HiuMaan", desc: "粤语女声"),
        V(id: "zh-HK-WanLungNeural", name: "雲龍 WanLung", desc: "粤语男声"),
        V(id: "zh-TW-HsiaoChenNeural", name: "曉臻 HsiaoChen", desc: "台湾女声"),
        V(id: "zh-TW-YunJheNeural", name: "雲哲 YunJhe", desc: "台湾男声"),
        V(id: "en-US-AriaNeural", name: "Aria", desc: "英文女声"),
        V(id: "en-US-GuyNeural", name: "Guy", desc: "英文男声"),
        V(id: "ja-JP-NanamiNeural", name: "七海 Nanami", desc: "日文女声"),
    ]
    static var current: String {
        if let o = ReadVoicePref.override, o.hasPrefix("e:") { let v = String(o.dropFirst(2)); if all.contains(where: { $0.id == v }) { return v } }
        let v = UserDefaults.standard.string(forKey: "reading.edgeVoice") ?? ""
        return all.contains { $0.id == v } ? v : all[0].id
    }
    static func info(_ id: String) -> V { all.first { $0.id == id } ?? all[0] }
}

// MARK: 1.23.241 Edge 接口新版 Sec-MS-GEC（v2：CS64 + 改过的 SHA-256；照 edge-tts 7.x 的 drm.py 移植，旧 v1 已被微软拒绝）

enum EdgeGEC {
    static let kInit: [UInt32] = [0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A, 0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19]
    static let kState: [UInt32] = [0xFD9FBEA2, 0x91243CE7, 0xBE499094, 0xCD2E1E0A, 0x6C006F49, 0x04BD35AB, 0xFEB0A7E4, 0x03EFFBD2]
    static let kSched: [UInt32] = [0xEB24BF9E, 0x1558691F, 0xA0C09EE2, 0x0CFA32BA, 0xA622EE8C, 0xD1DD9491, 0xC0DD25A0, 0xF9E70AB6, 0xF0C31573, 0x7058CE4E, 0x7188E606, 0x00E5AB33, 0xD258B060, 0x72766564]
    static let k: [UInt32] = [0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5, 0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174, 0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA, 0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967, 0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85, 0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070, 0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3, 0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2]
    static let kBlock: [UInt32] = [0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5, 0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0xC9DC06A7, 0xC19BF174, 0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA, 0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967, 0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85, 0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070, 0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3, 0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2]
    static let csCoef: [UInt32] = [0xE82E91B1, 0x44DE24C6, 0x3BEB65BC, 0xC89C5933, 0x8D1EC211, 0x314EF5D5, 0xE92491B1, 0xF0A5B9D5, 0x06064CF3, 0xDA79FA60, 0xBED20560, 0x89F9C9F8, 0x35FA38C6, 0xCB49E3C6]
    static let csOff: [UInt32] = [0xB32700D0, 0x88DFF51D, 0x29514038, 0xB328CBDF, 0xD405B4D5, 0x26E55F3C, 0x607801C6, 0x82B2C1FB, 0xFA51A3DA, 0x207CC464, 0x3C3C74F3, 0xD2D14B61, 0xBB04A2C1, 0xC5626167]
    static let sigma0Adj: UInt32 = 0x059C0B80, sigma1Adj: UInt32 = 0x000B92C0, shaAdj: UInt32 = 0xC9DC06A7
    static let csFactor: UInt32 = 0x82893933, csAdj0: UInt32 = 0xF2F90B1A, csAdj1: UInt32 = 0x0B1A0000

    @inline(__always) static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
    @inline(__always) static func rol16(_ x: UInt32) -> UInt32 { (x << 16) | (x >> 16) }
    @inline(__always) static func s0(_ v: UInt32) -> UInt32 { rotr(v, 7) ^ rotr(v, 18) ^ (v >> 3) }
    @inline(__always) static func s1(_ v: UInt32) -> UInt32 { rotr(v, 17) ^ rotr(v, 19) ^ (v >> 10) }

    static func rounds(_ st: [UInt32], _ w: [UInt32], _ first: Int = 0) -> [UInt32] {
        let kk = first == 14 ? kBlock : k
        var a = st[0], b = st[1], c = st[2], d = st[3], e = st[4], f = st[5], g = st[6], h = st[7]
        for i in first..<64 {
            let S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
            let ch = g ^ (e & (f ^ g))
            let t1 = h &+ S1 &+ ch &+ kk[i] &+ w[i]
            let S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
            let mj = (a & b) | (c & (a | b))
            let t2 = S0 &+ mj
            h = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
        }
        return [a, b, c, d, e, f, g, h]
    }
    static func expand(_ w: inout [UInt32], _ first: Int = 16) {
        for i in first..<64 { w.append(s1(w[i - 2]) &+ w[i - 7] &+ s0(w[i - 15]) &+ w[i - 16]) }
    }
    static func be(_ b: [UInt8]) -> UInt32 { b.reduce(0) { ($0 << 8) | UInt32($1) } }
    static func init7(_ d: [UInt8]) -> [UInt32] {
        var w = [UInt32](repeating: 0, count: 14) + [be(Array(d[0..<3])), be(Array(d[3..<7]))]
        for i in 16..<30 {
            var v = kSched[i - 16]
            if i - 2 >= 14 { v = v &+ (i == 16 ? (s1(w[i - 2]) ^ sigma1Adj) : s1(w[i - 2])) }
            if i - 7 >= 14 { v = v &+ w[i - 7] }
            if i - 15 >= 14 { v = v &+ (i == 29 ? (s0(w[i - 15]) ^ sigma0Adj) : s0(w[i - 15])) }
            w.append(v)
        }
        w.append(s1(w[28]) &+ w[23] &+ s0(w[15]) &+ w[14] &+ shaAdj &- k[14])
        expand(&w, 31)
        let wk = rounds(kState, w, 14)
        return (0..<8).map { kInit[$0] &+ wk[$0] }
    }
    static func digest(_ d: [UInt8]) -> [UInt8] {
        let L = 57 + d.count
        var p = Array(d[7...]) + [0x80]
        let z = ((55 - L) % 64 + 64) % 64
        p += [UInt8](repeating: 0, count: z)
        let bits = UInt64(L * 8)
        for s in stride(from: 56, through: 0, by: -8) { p.append(UInt8((bits >> UInt64(s)) & 0xFF)) }
        var st = init7(Array(d[0..<7]))
        var o = 0
        while o < p.count {
            var w = (0..<16).map { be(Array(p[(o + $0 * 4)..<(o + $0 * 4 + 4)])) }
            expand(&w)
            let wk = rounds(st, w)
            st = (0..<8).map { st[$0] &+ wk[$0] }
            o += 64
        }
        var out: [UInt8] = []
        for v in st { out += [UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
        return out
    }
    static func le(_ b: ArraySlice<UInt8>) -> UInt32 { b.reversed().reduce(0) { ($0 << 8) | UInt32($1) } }
    static func cs64(_ d: [UInt8], _ dg: [UInt8]) -> (UInt32, UInt32) {
        let ka = le(dg[0..<4]) | 1, kb = le(dg[4..<8]) | 1
        let fac = [ka &* csFactor, kb &* csFactor]
        var terms = csCoef.enumerated().map { $0.element &* fac[$0.offset % 2] }
        var offs = csOff
        var b: [UInt8] = [0] + d
        while b.count % 4 != 0 { b.append(0) }
        var ws = stride(from: 0, to: b.count, by: 4).map { le(b[$0..<($0 + 4)]) }
        if ws.count % 2 == 1 { ws.append(0) }
        for (i, wd) in ws.enumerated() {
            var t = wd &* (i % 2 == 0 ? ka : kb)
            var o = rol16(wd) &* (i % 2 == 0 ? 0xEF0569FB : 0xC31713DB)
            if i == 0 { t = t &+ (csAdj0 &* fac[0]); o = o &+ csAdj1 }
            terms.append(t); offs.append(o)
        }
        var sacc: UInt32 = 0, slast: UInt32 = 0, st: UInt32 = 0, acc: UInt32 = 0
        var i = 0
        while i < terms.count {
            let x = terms[i], y = terms[i + 1]
            var t = rol16(offs[i] &+ x)
            var q = t &* 0x76F50F34
            sacc = sacc &+ ((rol16(q) &* 0xC3EFEA97) &+ q)
            t = rol16(offs[i + 1] &+ y)
            q = t &* 0x1881CE3C
            slast = (rol16(q) &* 0x35BD1EC9) &+ q
            sacc = sacc &+ slast
            st = (st &* ka) &+ x
            st = rol16(st) &* 0xCF98B111
            st = rol16(st) &* 0x87085B9F
            st = rol16(st) &* 0x12CEB96D
            st = rol16(st) &* 0x257E1D83
            acc = acc &+ st
            t = (st &* kb) &+ y
            t = rol16(t) &* 0xA27416F5
            t = rol16(t) &* 0xD38396FF
            st = rol16(rol16(t) &* 0x7C932B89) &* 0xBFA49F69
            acc = acc &+ st
            i += 2
        }
        return (slast ^ st, sacc ^ acc)
    }
    static func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined() }
    /// 「<16 hex>-<64 hex>」
    static func token(_ unix: Double, _ client: String) -> String {
        var t = unix + 11_644_473_600
        t -= t.truncatingRemainder(dividingBy: 300)
        let ticks = UInt64(t) * 10_000_000
        let data = Array("\(ticks)\(client)".utf8)
        let dg = digest(data)
        let (a, b) = cs64(data, dg)
        var cs: [UInt8] = []
        for v in [a, b] { cs += [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)] }
        return hex(cs) + "-" + hex(dg)
    }
}

/// 微软 Edge「大声朗读」在线接口（需联网；微软改接口时可能暂时失效）
final class EdgeTTS: NSObject, @unchecked Sendable {
    static let shared = EdgeTTS()
    private static let token = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    private static let ver = "2-143.0.3650.75"   // 1.23.241 v1 已失效
    private lazy var session = URLSession(configuration: .ephemeral)

    private static func gec() -> String { EdgeGEC.token(Date().timeIntervalSince1970, token) }
    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
    }

    /// 合成一句：返回单声道 Float 采样和采样率；失败返回 nil
    func synth(_ text: String, voice: String, speed: Double) async -> ([Float], Int)? {
        guard let mp3 = await fetch(text, voice: voice, speed: speed), !mp3.isEmpty else { return nil }
        return Self.decode(mp3)
    }

    private func fetch(_ text: String, voice: String, speed: Double) async -> Data? {
        let cid = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let s = "wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1?TrustedClientToken=\(Self.token)&Sec-MS-GEC=\(Self.gec())&Sec-MS-GEC-Version=\(Self.ver)&ConnectionId=\(cid)"
        guard let url = URL(string: s) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold", forHTTPHeaderField: "Origin")
        req.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0", forHTTPHeaderField: "User-Agent")
        req.setValue("no-cache", forHTTPHeaderField: "Pragma")
        req.setValue("muid=\((0..<16).map { _ in String(format: "%02X", UInt8.random(in: 0...255)) }.joined());", forHTTPHeaderField: "Cookie")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let ws = session.webSocketTask(with: req)
        ws.resume()
        defer { ws.cancel(with: .normalClosure, reason: nil) }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX"); df.timeZone = TimeZone(identifier: "UTC")
        df.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT+0000 (Coordinated Universal Time)'"
        let ts = df.string(from: Date())
        let cfg = "X-Timestamp:\(ts)\r\nContent-Type:application/json; charset=utf-8\r\nPath:speech.config\r\n\r\n{\"context\":{\"synthesis\":{\"audio\":{\"metadataoptions\":{\"sentenceBoundaryEnabled\":\"false\",\"wordBoundaryEnabled\":\"false\"},\"outputFormat\":\"audio-24khz-48kbitrate-mono-mp3\"}}}}\r\n"
        let pct = Int(((speed - 1) * 100).rounded())
        let rate = (pct >= 0 ? "+" : "") + "\(pct)%"
        let ssml = "X-RequestId:\(cid)\r\nContent-Type:application/ssml+xml\r\nX-Timestamp:\(ts)Z\r\nPath:ssml\r\n\r\n<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='en-US'><voice name='\(voice)'><prosody pitch='+0Hz' rate='\(rate)' volume='+0%'>\(Self.esc(text))</prosody></voice></speak>"
        do {
            try await ws.send(.string(cfg))
            try await ws.send(.string(ssml))
            var audio = Data()
            let deadline = Date().addingTimeInterval(25)
            while Date() < deadline {
                let m = try await ws.receive()
                switch m {
                case .string(let t):
                    if t.contains("Path:turn.end") { return audio }
                case .data(let d):
                    guard d.count >= 2 else { continue }
                    let hl = Int(d[d.startIndex]) << 8 | Int(d[d.startIndex + 1])
                    guard d.count >= 2 + hl else { continue }
                    let head = String(decoding: d[(d.startIndex + 2)..<(d.startIndex + 2 + hl)], as: UTF8.self)
                    if head.contains("Path:audio") { audio.append(d[(d.startIndex + 2 + hl)...]) }
                @unknown default: break
                }
            }
            return audio.isEmpty ? nil : audio
        } catch {
            return nil
        }
    }

    private static func decode(_ mp3: Data) -> ([Float], Int)? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("edge-\(UUID().uuidString).mp3")
        defer { try? FileManager.default.removeItem(at: u) }
        guard (try? mp3.write(to: u)) != nil, let f = try? AVAudioFile(forReading: u) else { return nil }
        let fmt = f.processingFormat
        guard f.length > 0, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(f.length)) else { return nil }
        guard (try? f.read(into: buf)) != nil, let ch = buf.floatChannelData else { return nil }
        let n = Int(buf.frameLength)
        return (Array(UnsafeBufferPointer(start: ch[0], count: n)), Int(fmt.sampleRate))
    }
}

// MARK: 背景音乐（自己选的音频文件，循环播放，跟朗读同起同停）

@MainActor
final class ReadingBGM: ObservableObject {
    static let shared = ReadingBGM()
    static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Reading/listen-bgm", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    @Published var file: String? = UserDefaults.standard.string(forKey: "reading.bgmFile") {
        didSet { UserDefaults.standard.set(file, forKey: "reading.bgmFile"); player = nil; sync() }
    }
    @Published var on: Bool = UserDefaults.standard.bool(forKey: "reading.bgmOn") {
        didSet { UserDefaults.standard.set(on, forKey: "reading.bgmOn"); sync() }
    }
    @Published var volume: Double = (UserDefaults.standard.object(forKey: "reading.bgmVolume") as? Double) ?? 0.3 {
        didSet { UserDefaults.standard.set(volume, forKey: "reading.bgmVolume"); player?.volume = Float(volume) }
    }
    private var player: AVAudioPlayer?
    /// 881 导入结果（失败带文件名+原因；成功明说已生效），供声音页显示
    @Published var importError881: String?
    @Published var importMessage881: String?
    @Published var importing881 = false

    /// 881 后台复制：先拷临时文件并验证可播放、成功才替换旧 BGM；
    /// 失败旧文件与开关原样保留，不再先删旧的再拷、失败两头空。
    func importFile(_ src: URL) {
        guard !importing881 else {
            importError881 = "正在导入背景音乐，请稍候"
            return
        }
        importing881 = true
        importError881 = nil
        let name = src.lastPathComponent
        let dir = Self.dir
        Task {
            let result: Result<String, Error> = await Task.detached(priority: .userInitiated) {
                let ok = src.startAccessingSecurityScopedResource()
                defer { if ok { src.stopAccessingSecurityScopedResource() } }
                let fm = FileManager.default
                let ext = src.pathExtension.isEmpty ? "audio" : src.pathExtension.lowercased()
                let tmp = dir.appendingPathComponent(".tmp881-" + UUID().uuidString + "." + ext)
                defer { try? fm.removeItem(at: tmp) }
                do { try fm.copyItem(at: src, to: tmp) } catch {
                    return .failure(NSError(domain: "ReadingBGM", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "\(name)：复制失败（\(error.localizedDescription)）"]))
                }
                guard let probe = try? AVAudioPlayer(contentsOf: tmp), probe.duration > 0 else {
                    return .failure(NSError(domain: "ReadingBGM", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: "\(name)：不是可播放的音频文件"]))
                }
                let dst = dir.appendingPathComponent(name)
                do {
                    if fm.fileExists(atPath: dst.path) {
                        _ = try fm.replaceItemAt(dst, withItemAt: tmp)
                    } else {
                        try fm.moveItem(at: tmp, to: dst)
                    }
                } catch {
                    return .failure(NSError(domain: "ReadingBGM", code: 3, userInfo: [
                        NSLocalizedDescriptionKey: "\(name)：保存失败（\(error.localizedDescription)）"]))
                }
                return .success(name)
            }.value
            importing881 = false
            switch result {
            case .success(let importedName):
                if let old = file, old != importedName {
                    try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(old))
                }
                file = importedName
                on = true
                importMessage881 = "已导入背景音乐：\(importedName)（已开启）"
            case .failure(let e):
                importError881 = e.localizedDescription
                importMessage881 = nil
            }
        }
    }
    func removeFile() {
        if let f = file { try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(f)) }
        file = nil
        importError881 = nil
        importMessage881 = nil
    }

    /// 朗读在出声且开了背景音乐：播；否则暂停
    /// 851：现行听书走 YUENarrator（旧 ReadingSpeech 已无人调用），两边都认，
    /// 导入的 BGM 随听书播放/暂停/停止同步，不再是假开关
    func sync() {
        let s = ReadingSpeech.shared
        let narrating851 = YUENarrator.current.map { $0.isActive && $0.isPlaying } ?? false
        let want = on && file != nil && ((s.active && !s.paused) || narrating851)
        if want {
            if player == nil, let f = file {
                player = try? AVAudioPlayer(contentsOf: Self.dir.appendingPathComponent(f))
                player?.numberOfLoops = -1
            }
            player?.volume = Float(volume)
            if player?.isPlaying == false { player?.play() }
        } else {
            player?.pause()
            if !s.active && YUENarrator.current?.isActive != true { player = nil }
        }
    }
}

// MARK: 笔记与划线

struct ReadNote: Codable, Identifiable, Hashable {
    var id = UUID()
    var bookId: String
    var chapter: Int
    var text: String
    var note: String
    var date = Date()
}

@MainActor
final class ReadNotes: ObservableObject {
    static let shared = ReadNotes()
    @Published private(set) var all: [ReadNote] = []
    private static var file: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Reading", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("notes.json")
    }
    private init() {
        if let d = try? Data(contentsOf: Self.file), let a = try? JSONDecoder().decode([ReadNote].self, from: d) { all = a }
    }
    func list(_ book: String) -> [ReadNote] { all.filter { $0.bookId == book }.sorted { ($0.chapter, $0.date) < ($1.chapter, $1.date) } }
    func add(_ n: ReadNote) { all.append(n); save() }
    func remove(_ id: UUID) { all.removeAll { $0.id == id }; save() }
    func forget(_ book: String) { all.removeAll { $0.bookId == book || $0.bookId.hasPrefix(book + "#") }; save() }
    private func save() {
        let a = all, u = Self.file
        Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(a) { try? d.write(to: u, options: .atomic) } }
    }
}

// MARK: 导入字体（WKWebView 在别的进程渲染，用 harkfont:// 提供字体文件）

enum ReadFonts {
    struct F: Codable, Hashable { var file: String; var name: String }
    static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Reading/fonts", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var list: [F] {
        get { (UserDefaults.standard.data(forKey: "reading.customFonts").flatMap { try? JSONDecoder().decode([F].self, from: $0) }) ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "reading.customFonts") }
    }
    /// 导入一个字体文件，返回它在字体列表里的序号（4 起）。
    /// 881 先拷临时文件校验（ttf/otf/ttc 识别不出不入库）、同族同大小已导入则
    /// 直接返回已有序号不重复添加；失败清临时文件返回 nil。
    /// 注：当前全仓无调用点（阅读字体实际走 YUEFontManager），保留接口。
    static func importFont(_ src: URL) -> Int? {
        let ext = src.pathExtension.lowercased()
        guard ["ttf", "otf", "ttc", "woff", "woff2"].contains(ext) else { return nil }
        let ok = src.startAccessingSecurityScopedResource()
        defer { if ok { src.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let tmp = dir.appendingPathComponent(".tmp881-" + UUID().uuidString + "." + ext)
        defer { try? fm.removeItem(at: tmp) }
        guard (try? fm.copyItem(at: src, to: tmp)) != nil else { return nil }
        var family = src.deletingPathExtension().lastPathComponent
        let descs = CTFontManagerCreateFontDescriptorsFromURL(tmp as CFURL) as? [CTFontDescriptor]
        if ["ttf", "otf", "ttc"].contains(ext), (descs ?? []).isEmpty { return nil }
        if let d = descs?.first,
           let n = CTFontDescriptorCopyLocalizedAttribute(d, kCTFontFamilyNameAttribute, nil) as? String, !n.isEmpty { family = n }
        let tmpSize = ((try? tmp.resourceValues(forKeys: [.fileSizeKey]))?.fileSize) ?? -1
        var l = list
        if let i = l.firstIndex(where: {
            $0.name == family
                && (((try? dir.appendingPathComponent($0.file).resourceValues(forKeys: [.fileSizeKey]))?.fileSize) ?? -2) == tmpSize
        }) {
            return ReadEbookStyle.fonts.count + i
        }
        let name = String(UUID().uuidString.prefix(8)) + "." + ext
        let dst = dir.appendingPathComponent(name)
        guard (try? fm.moveItem(at: tmp, to: dst)) != nil else { return nil }
        l.append(F(file: dst.lastPathComponent, name: family))
        list = l
        return ReadEbookStyle.fonts.count + l.count - 1
    }
    static func remove(_ f: F) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(f.file))
        list = list.filter { $0 != f }
    }
    static func mime(_ file: String) -> String {
        switch (file as NSString).pathExtension.lowercased() {
        case "otf": return "font/otf"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        default: return "font/ttf"
        }
    }
}

final class ReadFontScheme: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let u = task.request.url else { return }
        let f = ReadFonts.dir.appendingPathComponent(u.lastPathComponent)
        guard let d = try? Data(contentsOf: f),
              let r = HTTPURLResponse(url: u, statusCode: 200, httpVersion: "HTTP/1.1",
                                      headerFields: ["Content-Type": ReadFonts.mime(f.lastPathComponent), "Access-Control-Allow-Origin": "*", "Content-Length": "\(d.count)"]) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        task.didReceive(r); task.didReceive(d); task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

// MARK: 选中文字的菜单（划线 / 笔记 / 从这里朗读）

final class ReadWKWebView: WKWebView {
    var onMenu: ((String) -> Void)?
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        let acts = [("划线", "hl", "highlighter"), ("笔记", "note", "square.and.pencil"), ("从这里朗读", "speak", "speaker.wave.2")].map { t, k, i in
            UIAction(title: t, image: UIImage(systemName: i)) { [weak self] _ in self?.onMenu?(k) }
        }
        builder.insertChild(UIMenu(title: "", options: .displayInline, children: acts), atStartOfMenu: .root)
    }
}

// MARK: 朗读高亮 / 划线的页面脚本

enum ReadHL {
    static let palette: [(String, String)] = [("#E85C78", "rgba(232,92,120,.22)"), ("#5A8CF0", "rgba(90,140,240,.22)"), ("#9670E6", "rgba(150,112,230,.22)"), ("#28A078", "rgba(40,160,120,.22)"), ("#F0963C", "rgba(240,150,60,.25)")]
    static let js = """
    window.harkUnwrap=function(cls){var o=document.querySelectorAll('span.'+cls);for(var k=0;k<o.length;k++){var e=o[k],p=e.parentNode;if(!p)continue;while(e.firstChild)p.insertBefore(e.firstChild,e);p.removeChild(e);p.normalize();}};
    window.harkWrapRange=function(r,cls,css){var root=r.commonAncestorContainer;if(root.nodeType==3)root=root.parentNode;var it=document.createTreeWalker(root,NodeFilter.SHOW_TEXT);var ns=[],n;while(n=it.nextNode()){if(r.intersectsNode(n))ns.push(n);}var first=null;var sc=r.startContainer,so=r.startOffset,ec=r.endContainer,eo=r.endOffset;for(var i=0;i<ns.length;i++){var t=ns[i];var s=(t===sc)?so:0;var e=(t===ec)?eo:t.length;if(e<=s)continue;if(e<t.length)t.splitText(e);var m=s>0?t.splitText(s):t;var sp=document.createElement('span');sp.className=cls;sp.setAttribute('style',css);m.parentNode.insertBefore(sp,m);sp.appendChild(m);if(!first)first=sp;}return first;};
    window.harkFind=function(t,from){var sel=window.getSelection();sel.removeAllRanges();if(from){try{sel.addRange(from.cloneRange());}catch(e){}}var ok=window.find(t,false,false,true,false,false,false);if(!ok){sel.removeAllRanges();return null;}var r=sel.getRangeAt(0).cloneRange();sel.removeAllRanges();return r;};
    window.harkHL=function(t,css,follow,paged){harkUnwrap('hark-hl');if(!t)return 0;var r=harkFind(t,window.harkPos);if(!r&&t.length>16)r=harkFind(t.substring(0,16),window.harkPos);if(!r)return 0;var end=r.cloneRange();end.collapse(false);var sp=harkWrapRange(r,'hark-hl',css);window.harkPos=end;if(!follow||!sp)return 1;var rc=sp.getBoundingClientRect();if(paged){var w=window.innerWidth;var x=rc.left+window.scrollX;var tg=Math.floor(x/w)*w;if(Math.abs(tg-window.scrollX)>2){window.scrollTo(tg,0);return 2;}}else if(rc.top<70||rc.bottom>window.innerHeight-150){window.scrollTo(0,Math.max(0,window.scrollY+rc.top-window.innerHeight*0.3));return 2;}return 1;};
    window.harkNotes=function(a){harkUnwrap('hark-note');for(var i=0;i<a.length;i++){var r=harkFind(a[i],null);if(r)harkWrapRange(r,'hark-note','background-color:rgba(255,206,70,.45) !important;');}};
    window.harkNoteSel=function(){var s=window.getSelection();if(!s||s.rangeCount==0)return '';var t=s.toString();var r=s.getRangeAt(0).cloneRange();s.removeAllRanges();harkWrapRange(r,'hark-note','background-color:rgba(255,206,70,.45) !important;');return t;};
    """
    static func css(color: Int, mode: Int) -> String {
        let p = palette[max(0, min(color, palette.count - 1))]
        switch mode {
        case 1: return "border-bottom:2px solid \(p.0) !important;"
        case 2: return "border-left:3px solid \(p.0) !important;padding-left:3px;"
        default: return "background-color:\(p.1) !important;border-radius:3px;"
        }
    }
}
