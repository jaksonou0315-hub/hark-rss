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
        let v = UserDefaults.standard.string(forKey: "reading.edgeVoice") ?? ""
        return all.contains { $0.id == v } ? v : all[0].id
    }
    static func info(_ id: String) -> V { all.first { $0.id == id } ?? all[0] }
}

/// 微软 Edge「大声朗读」在线接口（需联网；微软改接口时可能暂时失效）
final class EdgeTTS: NSObject, @unchecked Sendable {
    static let shared = EdgeTTS()
    private static let token = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    private static let ver = "1-143.0.3650.75"
    private lazy var session = URLSession(configuration: .ephemeral)

    private static func gec() -> String {
        var t = Date().timeIntervalSince1970 + 11_644_473_600
        t -= t.truncatingRemainder(dividingBy: 300)
        let ticks = UInt64(t) * 10_000_000
        return SHA256.hash(data: Data("\(ticks)\(token)".utf8)).map { String(format: "%02X", $0) }.joined()
    }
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

    func importFile(_ src: URL) {
        let ok = src.startAccessingSecurityScopedResource()
        defer { if ok { src.stopAccessingSecurityScopedResource() } }
        if let old = file { try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(old)) }
        let dst = Self.dir.appendingPathComponent(src.lastPathComponent)
        try? FileManager.default.removeItem(at: dst)
        guard (try? FileManager.default.copyItem(at: src, to: dst)) != nil else { return }
        file = dst.lastPathComponent
        on = true
    }
    func removeFile() {
        if let f = file { try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(f)) }
        file = nil
    }

    /// 朗读在出声且开了背景音乐：播；否则暂停
    func sync() {
        let s = ReadingSpeech.shared
        let want = on && file != nil && s.active && !s.paused
        if want {
            if player == nil, let f = file {
                player = try? AVAudioPlayer(contentsOf: Self.dir.appendingPathComponent(f))
                player?.numberOfLoops = -1
            }
            player?.volume = Float(volume)
            if player?.isPlaying == false { player?.play() }
        } else {
            player?.pause()
            if !s.active { player = nil }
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
    /// 导入一个字体文件，返回它在字体列表里的序号（4 起）
    static func importFont(_ src: URL) -> Int? {
        let ok = src.startAccessingSecurityScopedResource()
        defer { if ok { src.stopAccessingSecurityScopedResource() } }
        let name = String(UUID().uuidString.prefix(8)) + "." + src.pathExtension.lowercased()
        let dst = dir.appendingPathComponent(name)
        guard (try? FileManager.default.copyItem(at: src, to: dst)) != nil else { return nil }
        var family = src.deletingPathExtension().lastPathComponent
        if let ds = CTFontManagerCreateFontDescriptorsFromURL(dst as CFURL) as? [CTFontDescriptor], let d = ds.first,
           let n = CTFontDescriptorCopyLocalizedAttribute(d, kCTFontFamilyNameAttribute, nil) as? String, !n.isEmpty { family = n }
        var l = list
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
