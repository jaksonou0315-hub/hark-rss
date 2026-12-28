import Foundation
import SwiftUI
import SherpaOnnxC

// MARK: - 阅读：Kokoro 离线人声 1.23.187
// 引擎 sherpa-onnx（Apache-2.0，CI 构建时下载 SherpaOnnxC.xcframework，动态库内含 onnxruntime）。
// 模型 kokoro-multi-lang-v1_1（fp32，103 种音色，中英混读）不进 IPA：在电子书「朗读」面板里下载，
// 放在 Application Support/Reading/tts（阅读自己的目录，不进 iCloud 备份），tar.bz2 在本机用系统 libbz2 + 自己的 tar 解包。
// 只解出需要的文件（不要 espeak-ng-data / dict / lexicon-gb-en）。

enum KokoroVoices {
    /// sid → 名字（https://k2-fsa.github.io/sherpa/onnx/tts/all/Chinese-English/kokoro-multi-lang-v1_1.html）
    static let names: [String] = ["af_maple", "af_sol", "bf_vale", "zf_001", "zf_002", "zf_003", "zf_004", "zf_005", "zf_006", "zf_007", "zf_008", "zf_017", "zf_018", "zf_019", "zf_021", "zf_022", "zf_023", "zf_024", "zf_026", "zf_027", "zf_028", "zf_032", "zf_036", "zf_038", "zf_039", "zf_040", "zf_042", "zf_043", "zf_044", "zf_046", "zf_047", "zf_048", "zf_049", "zf_051", "zf_059", "zf_060", "zf_067", "zf_070", "zf_071", "zf_072", "zf_073", "zf_074", "zf_075", "zf_076", "zf_077", "zf_078", "zf_079", "zf_083", "zf_084", "zf_085", "zf_086", "zf_087", "zf_088", "zf_090", "zf_092", "zf_093", "zf_094", "zf_099", "zm_009", "zm_010", "zm_011", "zm_012", "zm_013", "zm_014", "zm_015", "zm_016", "zm_020", "zm_025", "zm_029", "zm_030", "zm_031", "zm_033", "zm_034", "zm_035", "zm_037", "zm_041", "zm_045", "zm_050", "zm_052", "zm_053", "zm_054", "zm_055", "zm_056", "zm_057", "zm_058", "zm_061", "zm_062", "zm_063", "zm_064", "zm_065", "zm_066", "zm_068", "zm_069", "zm_080", "zm_081", "zm_082", "zm_089", "zm_091", "zm_095", "zm_096", "zm_097", "zm_098", "zm_100"]
    static let defaultVoice = 3   // zf_001

    /// 0 中文女声 / 1 中文男声 / 2 英文
    static func group(_ sid: Int) -> Int {
        guard names.indices.contains(sid) else { return 0 }
        let n = names[sid]
        if n.hasPrefix("zf_") { return 0 }
        if n.hasPrefix("zm_") { return 1 }
        return 2
    }
    static func ids(group g: Int) -> [Int] { names.indices.filter { group($0) == g } }
    static func isEnglish(_ sid: Int) -> Bool { group(sid) == 2 }

    static func title(_ sid: Int) -> String {
        guard names.indices.contains(sid) else { return "音色 \(sid)" }
        let n = names[sid]
        let num = n.split(separator: "_").last.map(String.init) ?? n
        if n.hasPrefix("zf_") { return "中文女声 \(num)" }
        if n.hasPrefix("zm_") { return "中文男声 \(num)" }
        let nice = num.prefix(1).uppercased() + num.dropFirst()
        if n.hasPrefix("af_") { return "\(nice) · 美式英语女声" }
        if n.hasPrefix("bf_") { return "\(nice) · 英式英语女声" }
        return n
    }
    static func code(_ sid: Int) -> String { names.indices.contains(sid) ? names[sid] : "sid \(sid)" }
}

enum KokoroError: LocalizedError {
    case http(Int), disk, incomplete
    var errorDescription: String? {
        switch self {
        case .http(let c): return "服务器返回 \(c)"
        case .disk: return "写入失败（存储空间可能不够）"
        case .incomplete: return "下载不完整"
        }
    }
}

// MARK: model files

@MainActor
final class ReadingKokoro: ObservableObject {
    static let shared = ReadingKokoro()

    enum Phase: Equatable { case none, downloading, paused, extracting, ready, failed(String) }

    @Published private(set) var phase: Phase = .none
    @Published private(set) var received: Int64 = 0
    @Published private(set) var total: Int64 = ReadingKokoro.expectedSize
    @Published private(set) var extractProgress: Double = 0
    @Published private(set) var diskBytes: Int64 = 0

    nonisolated static let url = URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-multi-lang-v1_1.tar.bz2")!
    nonisolated static let expectedSize: Int64 = 364_855_331
    nonisolated static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Reading", isDirectory: true).appendingPathComponent("tts", isDirectory: true)
    }
    nonisolated static var modelDir: URL { root.appendingPathComponent("kokoro-multi-lang-v1_1", isDirectory: true) }
    nonisolated static var archive: URL { root.appendingPathComponent("kokoro-multi-lang-v1_1.tar.bz2.part") }
    nonisolated static var tmpDir: URL { root.appendingPathComponent("extracting", isDirectory: true) }
    nonisolated static var marker: URL { modelDir.appendingPathComponent(".ready") }

    var isReady: Bool { phase == .ready }
    var hasPartial: Bool { FileManager.default.fileExists(atPath: Self.archive.path) }

    private var downloader: KokoroDownloader?
    private var userPaused = false

    private init() { refresh() }

    func refresh() {
        guard phase != .downloading, phase != .extracting else { return }
        let fm = FileManager.default
        if fm.fileExists(atPath: Self.marker.path) {
            phase = .ready
        } else if fm.fileExists(atPath: Self.archive.path) {
            received = Self.fileSize(Self.archive)
            phase = .paused
        } else {
            received = 0
            phase = .none
        }
        measure()
    }

    func measure() {
        Task.detached(priority: .utility) {
            let b = Self.dirSize(Self.root)
            await MainActor.run { ReadingKokoro.shared.diskBytes = b }
        }
    }

    nonisolated static func fileSize(_ u: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: u.path)[.size]) as? NSNumber)?.int64Value ?? 0
    }
    nonisolated static func dirSize(_ u: URL) -> Int64 {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: u, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]) else { return 0 }
        var t: Int64 = 0
        for case let f as URL in e {
            let v = try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if v?.isRegularFile == true { t += Int64(v?.totalFileAllocatedSize ?? 0) }
        }
        return t
    }

    private func prepareRoot() {
        let fm = FileManager.default
        var r = Self.root
        try? fm.createDirectory(at: r, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? r.setResourceValues(v)
    }

    func startDownload() {
        guard phase != .downloading, phase != .extracting else { return }
        prepareRoot()
        let have = Self.fileSize(Self.archive)
        if have >= Self.expectedSize { extract(); return }
        let need = (Self.expectedSize - have) + 420_000_000
        if let free = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free < need {
            phase = .failed("存储空间不足：还需要约 \(ByteCountFormatter.string(fromByteCount: need, countStyle: .file))")
            return
        }
        userPaused = false
        received = have
        let d = KokoroDownloader(file: Self.archive)
        d.onProgress = { r, t in
            Task { @MainActor in
                let me = ReadingKokoro.shared
                me.received = r
                if t > 0 { me.total = t }
            }
        }
        d.onDone = { err, t in
            Task { @MainActor in ReadingKokoro.shared.downloadDone(err, total: t) }
        }
        downloader = d
        phase = .downloading
        d.start()
    }

    func pauseDownload() {
        guard phase == .downloading else { return }
        userPaused = true
        downloader?.cancel()
    }

    private func downloadDone(_ err: Error?, total t: Int64) {
        downloader = nil
        received = Self.fileSize(Self.archive)
        if t > 0 { total = t }
        if userPaused { userPaused = false; phase = .paused; return }
        if let err {
            let ns = err as NSError
            let msg = ns.domain == NSURLErrorDomain ? (ns.localizedDescription) : err.localizedDescription
            phase = .failed("下载中断：\(msg)。点「重试」会从断点继续。")
            return
        }
        guard received >= total else { phase = .failed("下载不完整，点「重试」会从断点继续。"); return }
        extract()
    }

    private func extract() {
        phase = .extracting
        extractProgress = 0
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            try? fm.removeItem(at: ReadingKokoro.tmpDir)
            try? fm.createDirectory(at: ReadingKokoro.tmpDir, withIntermediateDirectories: true)
            var last = 0.0
            let err = KokoroUntar.run(src: ReadingKokoro.archive, dest: ReadingKokoro.tmpDir) { p in
                guard p - last >= 0.01 || p >= 1 else { return }
                last = p
                Task { @MainActor in ReadingKokoro.shared.extractProgress = p }
            }
            var final: String? = err
            if final == nil {
                let m = ReadingKokoro.tmpDir.appendingPathComponent("model.onnx")
                if ReadingKokoro.fileSize(m) < 300_000_000 { final = "模型文件不完整" }
            }
            if final == nil {
                try? fm.removeItem(at: ReadingKokoro.modelDir)
                do {
                    try fm.moveItem(at: ReadingKokoro.tmpDir, to: ReadingKokoro.modelDir)
                    fm.createFile(atPath: ReadingKokoro.marker.path, contents: Data("kokoro-multi-lang-v1_1 fp32".utf8))
                    try? fm.removeItem(at: ReadingKokoro.archive)
                } catch { final = "保存模型失败：\(error.localizedDescription)" }
            } else {
                try? fm.removeItem(at: ReadingKokoro.tmpDir)
                try? fm.removeItem(at: ReadingKokoro.archive)   // 坏包：下次重新下
            }
            let msg = final
            await MainActor.run {
                let me = ReadingKokoro.shared
                if let msg {
                    me.received = 0
                    me.phase = .failed("解压失败：\(msg)。请重新下载。")
                } else {
                    me.phase = .ready
                    // 下好就切到 Kokoro（1.23.198 内存小于 6 GB 的设备默认仍用系统语音，Kokoro 常驻约 800 MB）
                    if ProcessInfo.processInfo.physicalMemory >= 6 * 1024 * 1024 * 1024 { UserDefaults.standard.set(1, forKey: "reading.ttsEngine") }
                }
                me.measure()
            }
        }
    }

    /// 删除模型（和下了一半的包）
    func deleteModel() {
        if phase == .extracting { return }
        userPaused = true
        downloader?.cancel()
        downloader = nil
        if ReadingSpeech.shared.usingKokoro { ReadingSpeech.shared.stop() }
        KokoroEngine.shared.release()
        try? FileManager.default.removeItem(at: Self.root)
        if UserDefaults.standard.integer(forKey: "reading.ttsEngine") == 1 { UserDefaults.standard.set(0, forKey: "reading.ttsEngine") }
        received = 0
        phase = .none
        userPaused = false
        diskBytes = 0
    }
}

// MARK: downloader（Range 断点续传，每次都从 GitHub 地址重新跳转，签名不会过期）

final class KokoroDownloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let file: URL
    var onProgress: ((Int64, Int64) -> Void)?
    var onDone: ((Error?, Int64) -> Void)?
    private var session: URLSession!
    private var task: URLSessionDataTask?
    private var handle: FileHandle?
    private var got: Int64 = 0
    private var total: Int64 = 0
    private var failure: Error?
    private var lastTick = Date.distantPast

    init(file: URL) {
        self.file = file
        super.init()
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .utility
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 6 * 3600
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: q)
    }

    func start() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: nil) }
        let offset = ReadingKokoro.fileSize(file)
        var req = URLRequest(url: ReadingKokoro.url)
        if offset > 0 { req.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        got = offset
        total = ReadingKokoro.expectedSize
        let t = session.dataTask(with: req)
        task = t
        t.resume()
    }

    func cancel() { task?.cancel() }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let h = response as? HTTPURLResponse else { completionHandler(.cancel); return }
        let offset = ReadingKokoro.fileSize(file)
        switch h.statusCode {
        case 206:
            got = offset
            if let cr = h.value(forHTTPHeaderField: "Content-Range"), let slash = cr.lastIndex(of: "/"), let t = Int64(cr[cr.index(after: slash)...]) {
                total = t
            } else if response.expectedContentLength > 0 {
                total = offset + response.expectedContentLength
            }
        case 200:
            got = 0
            if response.expectedContentLength > 0 { total = response.expectedContentLength }
        case 416:
            // 已经下全了
            got = offset
            total = offset
            completionHandler(.cancel)
            return
        default:
            failure = KokoroError.http(h.statusCode)
            completionHandler(.cancel)
            return
        }
        do {
            let fh = try FileHandle(forWritingTo: file)
            if h.statusCode == 200 { try fh.truncate(atOffset: 0) }
            try fh.seekToEnd()
            handle = fh
        } catch {
            failure = KokoroError.disk
            completionHandler(.cancel)
            return
        }
        onProgress?(got, total)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let fh = handle else { return }
        do { try fh.write(contentsOf: data) } catch {
            failure = KokoroError.disk
            dataTask.cancel()
            return
        }
        got += Int64(data.count)
        let now = Date()
        if now.timeIntervalSince(lastTick) > 0.25 {
            lastTick = now
            onProgress?(got, total)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.synchronize()
        try? handle?.close()
        handle = nil
        onProgress?(got, total)
        var e: Error? = failure ?? error
        // 416 走 cancel：文件已经是全的就当成功
        if let ns = e as NSError?, ns.code == NSURLErrorCancelled, failure == nil, got >= total, total > 0 { e = nil }
        onDone?(e, total)
        session.finishTasksAndInvalidate()
    }
}

// MARK: tar.bz2 解包（系统 libbz2 流式解压 + 最小 tar 读取：ustar / GNU 长文件名 / pax）

enum KokoroUntar {
    static let keep: Set<String> = ["model.onnx", "voices.bin", "tokens.txt", "lexicon-us-en.txt", "lexicon-zh.txt",
                                    "phone-zh.fst", "date-zh.fst", "number-zh.fst", "LICENSE", "README.md"]
    static let required: [String] = ["model.onnx", "voices.bin", "tokens.txt", "lexicon-us-en.txt", "lexicon-zh.txt"]

    /// 返回错误说明；nil = 成功
    static func run(src: URL, dest: URL, progress: (Double) -> Void) -> String? {
        guard let inH = try? FileHandle(forReadingFrom: src) else { return "打不开下载的文件" }
        defer { try? inH.close() }
        let totalIn = max(1, ReadingKokoro.fileSize(src))
        var consumed: Int64 = 0

        let inCap = 1 << 20, outCap = 4 << 20
        let inBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: inCap)
        let outBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: outCap)
        defer { inBuf.deallocate(); outBuf.deallocate() }

        var strm = bz_stream()
        guard BZ2_bzDecompressInit(&strm, 0, 0) == BZ_OK else { return "bzip2 初始化失败" }
        var bzOpen = true
        defer { if bzOpen { BZ2_bzDecompressEnd(&strm) } }

        let tar = TarSink(dest: dest, keep: keep)
        var eofIn = false
        var streamsDone = 0
        var produceNothing = 0

        while !tar.done {
            if strm.avail_in == 0 && !eofIn {
                let d: Data? = autoreleasepool { try? inH.read(upToCount: inCap) }
                if let d, !d.isEmpty {
                    d.copyBytes(to: inBuf, count: d.count)
                    strm.next_in = UnsafeMutableRawPointer(inBuf).assumingMemoryBound(to: CChar.self)
                    strm.avail_in = UInt32(d.count)
                    consumed += Int64(d.count)
                    progress(min(0.999, Double(consumed) / Double(totalIn)))
                } else {
                    eofIn = true
                }
            }
            strm.next_out = UnsafeMutableRawPointer(outBuf).assumingMemoryBound(to: CChar.self)
            strm.avail_out = UInt32(outCap)
            let rc = BZ2_bzDecompress(&strm)
            let produced = outCap - Int(strm.avail_out)
            if produced > 0 {
                produceNothing = 0
                if let e = tar.feed(outBuf, produced) { return e }
            }
            if rc == BZ_STREAM_END {
                streamsDone += 1
                if strm.avail_in == 0 && eofIn { break }
                // 可能是多段拼接的 bz2：接着下一段
                let leftPtr = strm.next_in
                let leftN = strm.avail_in
                BZ2_bzDecompressEnd(&strm)
                strm = bz_stream()
                guard BZ2_bzDecompressInit(&strm, 0, 0) == BZ_OK else { bzOpen = false; return "bzip2 初始化失败" }
                strm.next_in = leftPtr
                strm.avail_in = leftN
                continue
            }
            if rc != BZ_OK {
                if streamsDone > 0 && rc == -5 { break }   // BZ_DATA_ERROR_MAGIC：结尾的填充
                return "数据损坏（bz2 \(rc)）"
            }
            if eofIn && strm.avail_in == 0 && produced == 0 {
                produceNothing += 1
                if produceNothing > 2 { return "文件不完整" }
            }
        }
        progress(1)
        return tar.finish(required: required)
    }
}

final class TarSink {
    let dest: URL
    let keep: Set<String>
    private(set) var done = false
    private var hdr = [UInt8](repeating: 0, count: 512)
    private var hdrFill = 0
    private var remaining: Int64 = 0
    private var pad = 0
    private var out: FileHandle?
    private var outName = ""
    private var outSize: Int64 = 0
    private var collect: [UInt8]?
    private var collectKind: UInt8 = 0
    private var longName: String?
    private var paxPath: String?
    private var paxSize: Int64?
    private var zeroBlocks = 0
    private var written: [String: Int64] = [:]

    init(dest: URL, keep: Set<String>) { self.dest = dest; self.keep = keep }

    func feed(_ p: UnsafePointer<UInt8>, _ n: Int) -> String? {
        var i = 0
        while i < n && !done {
            if remaining > 0 {
                let k = Int(min(Int64(n - i), remaining))
                if let fh = out {
                    do { try fh.write(contentsOf: Data(bytes: p + i, count: k)) } catch { return "写入失败（存储空间可能不够）" }
                } else if collect != nil {
                    collect!.append(contentsOf: UnsafeBufferPointer(start: p + i, count: k))
                }
                remaining -= Int64(k)
                i += k
                if remaining == 0 { if let e = endEntry() { return e } }
                continue
            }
            if pad > 0 {
                let k = min(n - i, pad)
                pad -= k
                i += k
                continue
            }
            let k = min(n - i, 512 - hdrFill)
            for j in 0..<k { hdr[hdrFill + j] = p[i + j] }
            hdrFill += k
            i += k
            if hdrFill == 512 {
                hdrFill = 0
                if let e = header() { return e }
            }
        }
        return nil
    }

    private func cstr(_ a: Int, _ b: Int) -> String {
        var end = a
        while end < b && hdr[end] != 0 { end += 1 }
        return String(decoding: hdr[a..<end], as: UTF8.self)
    }

    private func number(_ a: Int, _ b: Int) -> Int64 {
        if hdr[a] & 0x80 != 0 {
            var v: Int64 = Int64(hdr[a] & 0x7f)
            for j in (a + 1)..<b { v = (v << 8) | Int64(hdr[j]) }
            return v
        }
        var v: Int64 = 0
        for j in a..<b {
            let c = hdr[j]
            if c >= 48 && c <= 55 { v = v * 8 + Int64(c - 48) }
            else if c == 0 || c == 32 { if v > 0 { break } }
        }
        return v
    }

    private func header() -> String? {
        if hdr.allSatisfy({ $0 == 0 }) {
            zeroBlocks += 1
            if zeroBlocks >= 2 { done = true }
            return nil
        }
        zeroBlocks = 0
        // 校验和
        var sum: Int64 = 0, ssum: Int64 = 0
        for j in 0..<512 {
            let b = (j >= 148 && j < 156) ? UInt8(32) : hdr[j]
            sum += Int64(b); ssum += Int64(Int8(bitPattern: b))
        }
        let stored = number(148, 156)
        if stored != sum && stored != ssum { return "tar 头校验失败" }

        let type = hdr[156]
        var size = number(124, 136)
        var name = cstr(0, 100)
        if cstr(257, 262) == "ustar" {
            let prefix = cstr(345, 500)
            if !prefix.isEmpty { name = prefix + "/" + name }
        }
        let meta = type == 76 || type == 75 || type == 120 || type == 103   // L K x g
        if !meta {
            if let ln = longName { name = ln }
            if let pp = paxPath { name = pp }
            if let ps = paxSize { size = ps }
            longName = nil; paxPath = nil; paxSize = nil
        }
        pad = Int((512 - size % 512) % 512)
        remaining = size
        out = nil
        collect = nil
        switch type {
        case 76, 120:   // GNU 长文件名 / pax 扩展头
            collect = []
            collectKind = type
        case 48, 0, 55:  // 普通文件
            let comps = name.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
            if comps.count == 2, keep.contains(comps[1]) {
                let u = dest.appendingPathComponent(comps[1])
                FileManager.default.createFile(atPath: u.path, contents: nil)
                guard let fh = try? FileHandle(forWritingTo: u) else { return "无法创建文件" }
                out = fh
                outName = comps[1]
                outSize = size
            }
        default:
            break   // 目录、链接、全局 pax 等：跳过数据
        }
        if remaining == 0 { return endEntry() }
        return nil
    }

    private func endEntry() -> String? {
        if let fh = out {
            try? fh.close()
            out = nil
            written[outName] = outSize
        }
        if let c = collect {
            collect = nil
            if collectKind == 76 {
                longName = String(decoding: c, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
            } else {
                // "长度 key=value\n" 记录
                let s = String(decoding: c, as: UTF8.self)
                for rec in s.split(separator: "\n") {
                    guard let sp = rec.firstIndex(of: " ") else { continue }
                    let kv = rec[rec.index(after: sp)...]
                    guard let eq = kv.firstIndex(of: "=") else { continue }
                    let k = kv[..<eq], v = String(kv[kv.index(after: eq)...])
                    if k == "path" { paxPath = v }
                    if k == "size", let n = Int64(v) { paxSize = n }
                }
            }
        }
        return nil
    }

    func finish(required: [String]) -> String? {
        if out != nil { try? out?.close(); return "文件不完整" }
        for r in required where written[r] == nil { return "缺少 \(r)" }
        return nil
    }
}

// MARK: engine（sherpa-onnx C API，后台低优先级串行队列，懒加载，用完释放）

final class KokoroEngine: @unchecked Sendable {
    static let shared = KokoroEngine()
    private let queue = DispatchQueue(label: "hark.reading.kokoro", qos: .utility)
    private var tts: OpaquePointer?

    private func load() -> Bool {
        if tts != nil { return true }
        let d = ReadingKokoro.modelDir.path
        guard FileManager.default.fileExists(atPath: d + "/model.onnx") else { return false }
        func make(_ withFst: Bool) -> OpaquePointer? {
            var keep: [UnsafeMutablePointer<CChar>] = []
            func s(_ x: String) -> UnsafePointer<CChar> { let p = strdup(x)!; keep.append(p); return UnsafePointer(p) }
            defer { keep.forEach { free($0) } }
            var c = SherpaOnnxOfflineTtsConfig()
            c.model.kokoro.model = s(d + "/model.onnx")
            c.model.kokoro.voices = s(d + "/voices.bin")
            c.model.kokoro.tokens = s(d + "/tokens.txt")
            c.model.kokoro.lexicon = s(d + "/lexicon-us-en.txt," + d + "/lexicon-zh.txt")
            c.model.kokoro.length_scale = 1.0
            c.model.num_threads = 2
            c.model.debug = 0
            c.model.provider = s("cpu")
            c.max_num_sentences = 1
            c.silence_scale = 0.2
            if withFst {
                let fsts = ["phone-zh.fst", "date-zh.fst", "number-zh.fst"].map { d + "/" + $0 }
                    .filter { FileManager.default.fileExists(atPath: $0) }
                if !fsts.isEmpty { c.rule_fsts = s(fsts.joined(separator: ",")) }
            }
            return SherpaOnnxCreateOfflineTts(&c)
        }
        tts = make(true) ?? make(false)
        return tts != nil
    }

    /// 合成一句。done 在合成队列上回调：samples == nil 表示模型加载失败
    func synth(_ text: String, sid: Int, speed: Float, done: @escaping ([Float]?, Int) -> Void) {
        queue.async {
            guard self.load(), let t = self.tts else { done(nil, 0); return }
            var g = SherpaOnnxGenerationConfig()
            g.sid = Int32(sid)
            g.speed = speed
            g.silence_scale = 0.2
            let a = text.withCString { SherpaOnnxOfflineTtsGenerateWithConfig(t, $0, &g, nil, nil) }
            guard let a else { done([], 24000); return }
            let n = Int(a.pointee.n)
            var arr: [Float] = []
            if n > 0, let p = a.pointee.samples { arr = Array(UnsafeBufferPointer(start: p, count: n)) }
            let sr = Int(a.pointee.sample_rate)
            SherpaOnnxDestroyOfflineTtsGeneratedAudio(a)
            done(arr, sr > 0 ? sr : 24000)
        }
    }

    /// 释放模型（约 800 MB 内存）
    func release() {
        queue.async {
            if let t = self.tts { SherpaOnnxDestroyOfflineTts(t); self.tts = nil }
        }
    }
}

// MARK: 分句

enum KokoroText {
    static func sentences(_ text: String) -> [String] {
        var raw: [String] = []
        var cur = ""
        let enders: Set<Character> = ["。", "！", "？", "!", "?", "；", ";", "…"]
        let soft: Set<Character> = ["，", ",", "、", "：", ":"]
        func flush() {
            let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
            cur = ""
            guard !t.isEmpty, t.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else {
                // 只剩引号之类的：挂到上一句后面
                if !t.isEmpty, !raw.isEmpty { raw[raw.count - 1] += t }
                return
            }
            raw.append(t)
        }
        for ch in text {
            if ch == "\n" || ch == "\r" { flush(); continue }
            cur.append(ch)
            let n = cur.count
            if enders.contains(ch) { flush() }
            else if ch == ".", n >= 24 { flush() }
            else if soft.contains(ch), n >= 70 { flush() }
            else if n >= 140 { flush() }
        }
        flush()
        // 很短的句子并到下一句（语气更连贯，也少一次合成）
        var out: [String] = []
        var carry = ""
        for s in raw {
            let joined = carry.isEmpty ? s : carry + " " + s
            if joined.count < 8 { carry = joined; continue }
            out.append(joined)
            carry = ""
        }
        if !carry.isEmpty { if out.isEmpty { out.append(carry) } else { out[out.count - 1] += " " + carry } }
        // 937 超长句硬上限：合并后仍 >160 字的按逗号/顿号再切，合成不超时
        var capped937: [String] = []
        for sentence in out {
            guard sentence.count > 160 else { capped937.append(sentence); continue }
            var piece = ""
            for ch in sentence {
                piece.append(ch)
                if piece.count >= 90, "，、：:,；;".contains(ch) {
                    capped937.append(piece.trimmingCharacters(in: .whitespaces)); piece = ""
                } else if piece.count >= 160 {
                    capped937.append(piece.trimmingCharacters(in: .whitespaces)); piece = ""
                }
            }
            let rest = piece.trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { capped937.append(rest) }
        }
        return capped937.filter { !$0.isEmpty }
    }
}
