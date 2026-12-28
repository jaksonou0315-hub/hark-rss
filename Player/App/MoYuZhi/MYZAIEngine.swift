import SwiftUI
import UIKit
import CoreImage
import CryptoKit

// MARK: - 墨与纸 · 本机 AI（1.23.256）
// 两个 ONNX 模型，第一次打开对应开关时下载到 Caches/myz-models，不随包：
//   · ColorUNet-Manga-61M colorizer-fp16.onnx（MIT，PianoNic）— 漫画上色
//       输入 gray (1,1,H,W) float32 0…1 整页灰度、small (1,1,h,w) 同页拉伸到长边 768、两边都是 32 的倍数；输出 rgb (1,3,H,W) 0…1
//   · Real-ESRGAN x4plus anime 6B（BSD-3，xinntao；deepghs/imgutils-models 的 ONNX）— 画质增强
//       输入 image.1 (N,3,H,W) float32 RGB 0…1，输出 image (N,3,4H,4W)（可能略超 1，取值前夹到 0…1）
// 引擎：工程里已有的 ONNX Runtime 1.30.0 iOS 静态库（Frameworks/ort，C API，桥接头引入 onnxruntime_c_api.h / coreml_provider_factory.h）。
// 推理都在一条串行后台队列上（一次一页，避免两页同时占几百 MB），页面离开时 RunOptionsSetTerminate 中止。
// 结果按「页面 + 选项」存成 JPEG：Caches/myz-ai。

// MARK: 模型清单

enum MYZModel: String, CaseIterable, Identifiable, Sendable {
    case colorize, enhance
    var id: String { rawValue }

    var title: String {
        switch self {
        case .colorize: return "漫画上色"
        case .enhance:  return "画质增强"
        }
    }
    var file: String {
        switch self {
        case .colorize: return "colorizer-fp16.onnx"
        case .enhance:  return "RealESRGAN_x4plus_anime_6B.onnx"
        }
    }
    var url: URL {
        switch self {
        case .colorize: return URL(string: "https://huggingface.co/PianoNic/ColorUNet-Manga-61M/resolve/main/onnx/colorizer-fp16.onnx")!
        case .enhance:  return URL(string: "https://huggingface.co/deepghs/imgutils-models/resolve/main/real_esrgan/RealESRGAN_x4plus_anime_6B.onnx")!
        }
    }
    /// 2026-12-14 HEAD 实测（x-linked-size / x-linked-etag = SHA-256）
    var size: Int64 {
        switch self {
        case .colorize: return 66_146_262
        case .enhance:  return 17_906_556
        }
    }
    var sha256: String {
        switch self {
        case .colorize: return "6635a423146e10d3e253fd15c118b187c159a7916fa29b8c2c49ccc1c472a552"
        case .enhance:  return "2648cab4c4343541c1aa291c6754e9e8edbe7a813fffc2a677423dd12cb6b7f7"
        }
    }
    var license: String {
        switch self {
        case .colorize: return "MIT · PianoNic/ColorUNet-Manga"
        case .enhance:  return "BSD-3-Clause · xinntao/Real-ESRGAN"
        }
    }
}

enum MYZModelState: Equatable {
    case missing
    case downloading(Double)
    case verifying
    case ready
    case failed(String)
}

enum MYZAIError: LocalizedError {
    case download(String), model(String), run(String)
    var errorDescription: String? {
        switch self {
        case .download(let m): return "模型下载失败：\(m)"
        case .model(let m):    return "模型无法加载：\(m)"
        case .run(let m):      return m
        }
    }
}

// MARK: 模型下载 / 状态

@MainActor @Observable
final class MYZModels {
    static let shared = MYZModels()

    nonisolated static var dir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("myz-models", isDirectory: true)
    }
    nonisolated static func fileURL(_ m: MYZModel) -> URL { dir.appendingPathComponent(m.file) }
    /// 只看文件大小（校验和在下载完成时算过一次）
    nonisolated static func isInstalled(_ m: MYZModel) -> Bool {
        let v = try? fileURL(m).resourceValues(forKeys: [.fileSizeKey])
        return Int64(v?.fileSize ?? 0) == m.size
    }

    private(set) var states: [MYZModel: MYZModelState] = [:]
    @ObservationIgnored private var tasks: [MYZModel: Task<URL, Error>] = [:]
    @ObservationIgnored private var verified940: Set<MYZModel> = []   // 940 本次启动已校验 SHA 通过的模型
    @ObservationIgnored private var verifying940: Set<MYZModel> = []

    private init() { refresh() }

    func state(_ m: MYZModel) -> MYZModelState { states[m] ?? .missing }

    func refresh() {
        for m in MYZModel.allCases where tasks[m] == nil {
            if Self.isInstalled(m) {
                states[m] = .ready
                // 940 isInstalled 只看大小：同大小损坏文件会被当就绪、每次推理都失败且无自愈。
                // 本次启动对每个已装模型后台验一次 SHA，不对就删掉并明说，重新打开开关自动重下。
                if !verified940.contains(m), !verifying940.contains(m) { Task { await self.repairIfCorrupt940(m) } }
                continue
            }
            if case .failed? = states[m] { continue }      // 留着上次的错误文字
            states[m] = .missing
        }
    }

    /// 940 校验已装模型 SHA；损坏（同大小也算）就删文件+释放会话+状态明说，返回是否已删。
    /// 推理建会话失败时管线也会调这里（只在确证 SHA 不对时才删，SHA 对说明不是文件问题）。
    @discardableResult
    func repairIfCorrupt940(_ m: MYZModel) async -> Bool {
        // 已验过 SHA 没问题就不再反复哈希（推理失败是别的原因）；正在验的也不重复验
        guard Self.isInstalled(m), tasks[m] == nil, !verified940.contains(m), !verifying940.contains(m) else { return false }
        verifying940.insert(m)
        defer { verifying940.remove(m) }
        let url = Self.fileURL(m)
        let ok = await Task.detached(priority: .utility) { () -> Bool in
            guard let h = FileHandle(forReadingAtPath: url.path) else { return false }
            defer { try? h.close() }
            var sha = SHA256()
            while true {
                let chunk = autoreleasepool { h.readData(ofLength: 4 << 20) }
                if chunk.isEmpty { break }
                sha.update(data: chunk)
            }
            return sha.finalize().map { String(format: "%02x", $0) }.joined() == m.sha256
        }.value
        guard Self.isInstalled(m) else { return false }   // 校验期间被删/重下，别把旧结论写回去
        if ok { verified940.insert(m); return false }
        guard tasks[m] == nil else { return false }
        try? FileManager.default.removeItem(at: url)
        MYZAI.shared.releaseSessions()
        verified940.remove(m)
        states[m] = .failed("模型文件损坏，已删除；重新打开开关会自动重新下载")
        return true
    }

    /// 已下载直接返回；没有就下载（同一模型同时只下一次），失败抛错
    func ensure(_ m: MYZModel) async throws -> URL {
        if Self.isInstalled(m) { states[m] = .ready; return Self.fileURL(m) }
        if let t = tasks[m] { return try await t.value }
        states[m] = .downloading(0)
        let t = Task<URL, Error> { try await self.download(m) }
        tasks[m] = t
        do {
            let u = try await t.value
            tasks[m] = nil
            states[m] = .ready
            return u
        } catch {
            tasks[m] = nil
            states[m] = .failed(error.localizedDescription)
            throw error
        }
    }

    /// 设置页「下载」按钮：不等结果
    func start(_ m: MYZModel) { Task { _ = try? await ensure(m) } }

    func delete(_ m: MYZModel) {
        tasks[m]?.cancel()
        try? FileManager.default.removeItem(at: Self.fileURL(m))
        try? FileManager.default.removeItem(at: Self.fileURL(m).appendingPathExtension("part"))
        MYZAI.shared.releaseSessions()
        verified940.remove(m)
        states[m] = .missing
    }

    private final class TaskBox: @unchecked Sendable { var task: URLSessionDownloadTask? }

    private func download(_ m: MYZModel) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        let dest = Self.fileURL(m)
        let part = dest.appendingPathExtension("part")
        var req = URLRequest(url: m.url)
        req.timeoutInterval = 60
        let box = TaskBox()

        // 进度：按已收字节 / 已知大小算（HF 先 302 到 CDN，fractionCompleted 不一定可靠）
        let poll = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                if let t = box.task {
                    let p = min(0.99, Double(t.countOfBytesReceived) / Double(m.size))
                    self?.states[m] = .downloading(max(0, p))
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { poll.cancel() }

        let file: URL = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
                let task = URLSession.shared.downloadTask(with: req) { loc, resp, err in
                    if let err { cont.resume(throwing: MYZAIError.download(err.localizedDescription)); return }
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    guard let loc, code == 200 else { cont.resume(throwing: MYZAIError.download("HTTP \(code)")); return }
                    do {
                        try? FileManager.default.removeItem(at: part)
                        try FileManager.default.moveItem(at: loc, to: part)
                        cont.resume(returning: part)
                    } catch { cont.resume(throwing: MYZAIError.download(error.localizedDescription)) }
                }
                box.task = task
                task.resume()
            }
        } onCancel: { box.task?.cancel() }

        states[m] = .verifying
        let ok = await Task.detached(priority: .utility) { () -> Bool in
            let v = try? file.resourceValues(forKeys: [.fileSizeKey])
            guard Int64(v?.fileSize ?? 0) == m.size, let h = FileHandle(forReadingAtPath: file.path) else { return false }
            defer { try? h.close() }
            var sha = SHA256()
            while true {
                let chunk = autoreleasepool { h.readData(ofLength: 4 << 20) }
                if chunk.isEmpty { break }
                sha.update(data: chunk)
            }
            return sha.finalize().map { String(format: "%02x", $0) }.joined() == m.sha256
        }.value
        guard ok else { try? fm.removeItem(at: file); throw MYZAIError.download("文件校验不通过") }
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: file, to: dest)
        var u = dest
        var rv = URLResourceValues(); rv.isExcludedFromBackup = true
        try? u.setResourceValues(rv)
        return dest
    }
}

// MARK: - ONNX Runtime（C API 薄封装）

enum MYZOrt {
    static let api: UnsafePointer<OrtApi>? = {
        guard let base = OrtGetApiBase() else { return nil }
        return base.pointee.GetApi!(UInt32(ORT_API_VERSION))
    }()

    static let env: OpaquePointer? = {
        guard let a = api?.pointee else { return nil }
        var e: OpaquePointer?
        guard err(a.CreateEnv!(ORT_LOGGING_LEVEL_WARNING, "myz", &e)) == nil else { return nil }
        return e
    }()

    /// 返回错误文字并释放 status；成功（nil status）返回 nil
    static func err(_ st: OpaquePointer?) -> String? {
        guard let st else { return nil }
        guard let a = api?.pointee else { return "ONNX Runtime 不可用" }
        var msg = "ONNX Runtime 错误"
        if let m = a.GetErrorMessage!(st) { msg = String(cString: m) }
        a.ReleaseStatus!(st)
        NSLog("[myz-ai] ORT: %@", msg)
        return msg
    }
}

final class MYZOrtSession: @unchecked Sendable {
    let session: OpaquePointer
    let inputNames: [String]
    let outputNames: [String]
    let coreML: Bool

    struct Feed {
        let name: String
        let data: UnsafeMutableBufferPointer<Float>
        let shape: [Int64]
    }
    struct Output {
        let data: [Float]
        let shape: [Int64]
    }

    /// overrides：符号维度固定成具体值（让 CoreML 拿到静态形状）
    init(path: String, coreML wantCoreML: Bool, threads: Int, overrides: [(String, Int64)] = []) throws {
        guard let a = MYZOrt.api?.pointee, let env = MYZOrt.env else { throw MYZAIError.model("ONNX Runtime 不可用") }
        var opts: OpaquePointer?
        if let e = MYZOrt.err(a.CreateSessionOptions!(&opts)) { throw MYZAIError.model(e) }
        guard let o = opts else { throw MYZAIError.model("SessionOptions") }
        defer { a.ReleaseSessionOptions!(o) }
        _ = MYZOrt.err(a.SetIntraOpNumThreads!(o, Int32(threads)))
        _ = MYZOrt.err(a.SetSessionGraphOptimizationLevel!(o, ORT_ENABLE_ALL))
        for (name, v) in overrides {
            _ = name.withCString { MYZOrt.err(a.AddFreeDimensionOverrideByName!(o, $0, v)) }
        }
        var useCoreML = false
        if wantCoreML {
            // COREML_FLAG_CREATE_MLPROGRAM = 0x010（coreml_provider_factory.h）；失败就留在 CPU
            useCoreML = MYZOrt.err(OrtSessionOptionsAppendExecutionProvider_CoreML(o, UInt32(0x010))) == nil
        }
        var s: OpaquePointer?
        let e = path.withCString { MYZOrt.err(a.CreateSession!(env, $0, o, &s)) }
        guard e == nil, let sess = s else { throw MYZAIError.model(e ?? "CreateSession") }
        session = sess
        coreML = useCoreML

        var alloc: UnsafeMutablePointer<OrtAllocator>?
        _ = MYZOrt.err(a.GetAllocatorWithDefaultOptions!(&alloc))
        func names(input: Bool) -> [String] {
            guard let alloc else { return [] }
            var n = 0
            guard MYZOrt.err(input ? a.SessionGetInputCount!(sess, &n) : a.SessionGetOutputCount!(sess, &n)) == nil else { return [] }
            var out: [String] = []
            for i in 0..<n {
                var p: UnsafeMutablePointer<CChar>?
                let st = input ? a.SessionGetInputName!(sess, i, alloc, &p) : a.SessionGetOutputName!(sess, i, alloc, &p)
                if MYZOrt.err(st) == nil, let p {
                    out.append(String(cString: p))
                    _ = MYZOrt.err(a.AllocatorFree!(alloc, p))
                }
            }
            return out
        }
        inputNames = names(input: true)
        outputNames = names(input: false)
    }

    deinit { MYZOrt.api?.pointee.ReleaseSession!(session) }

    func run(_ feeds: [Feed], outputs: [String], cancel: MYZCancel) throws -> [Output] {
        guard let a = MYZOrt.api?.pointee else { throw MYZAIError.run("ONNX Runtime 不可用") }
        var mem: OpaquePointer?
        if let e = MYZOrt.err(a.CreateCpuMemoryInfo!(OrtArenaAllocator, OrtMemTypeDefault, &mem)) { throw MYZAIError.run(e) }
        guard let mi = mem else { throw MYZAIError.run("MemoryInfo") }
        defer { a.ReleaseMemoryInfo!(mi) }

        var values: [OpaquePointer?] = []
        defer { for v in values { if let v { a.ReleaseValue!(v) } } }
        for f in feeds {
            var shape = f.shape
            var v: OpaquePointer?
            let e = MYZOrt.err(a.CreateTensorWithDataAsOrtValue!(mi, UnsafeMutableRawPointer(f.data.baseAddress), f.data.count * MemoryLayout<Float>.stride,
                                                                 &shape, shape.count, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &v))
            guard e == nil, v != nil else { throw MYZAIError.run(e ?? "CreateTensor") }
            values.append(v)
        }

        var ro: OpaquePointer?
        _ = MYZOrt.err(a.CreateRunOptions!(&ro))
        cancel.attach(ro)
        defer { cancel.detach(); if let ro { a.ReleaseRunOptions!(ro) } }
        if cancel.isCancelled { throw CancellationError() }

        let inNames = feeds.map { strdup($0.name) }, outNames = outputs.map { strdup($0) }
        defer { (inNames + outNames).forEach { free($0) } }
        var inPtrs: [UnsafePointer<CChar>?] = inNames.map { UnsafePointer($0) }
        var outPtrs: [UnsafePointer<CChar>?] = outNames.map { UnsafePointer($0) }
        var outs = [OpaquePointer?](repeating: nil, count: outputs.count)
        let e: String? = inPtrs.withUnsafeMutableBufferPointer { ip in
            outPtrs.withUnsafeMutableBufferPointer { op in
                values.withUnsafeMutableBufferPointer { iv in
                    outs.withUnsafeMutableBufferPointer { ov in
                        MYZOrt.err(a.Run!(session, ro, ip.baseAddress, iv.baseAddress, feeds.count, op.baseAddress, outputs.count, ov.baseAddress))
                    }
                }
            }
        }
        defer { for v in outs { if let v { a.ReleaseValue!(v) } } }
        if cancel.isCancelled { throw CancellationError() }
        if let e { throw MYZAIError.run(e) }

        var result: [Output] = []
        for v in outs {
            guard let v else { throw MYZAIError.run("没有输出") }
            var info: OpaquePointer?
            guard MYZOrt.err(a.GetTensorTypeAndShape!(v, &info)) == nil, let inf = info else { throw MYZAIError.run("输出形状") }
            var dimN = 0
            _ = MYZOrt.err(a.GetDimensionsCount!(inf, &dimN))
            var dims = [Int64](repeating: 0, count: dimN)
            _ = dims.withUnsafeMutableBufferPointer { MYZOrt.err(a.GetDimensions!(inf, $0.baseAddress, dimN)) }
            a.ReleaseTensorTypeAndShapeInfo!(inf)
            let count = dims.reduce(1) { $0 * Int(max($1, 0)) }
            var raw: UnsafeMutableRawPointer?
            guard MYZOrt.err(a.GetTensorMutableData!(v, &raw)) == nil, let p = raw, count > 0 else { throw MYZAIError.run("输出数据") }
            let fp = p.assumingMemoryBound(to: Float.self)
            result.append(Output(data: Array(UnsafeBufferPointer(start: fp, count: count)), shape: dims))
        }
        return result
    }
}

/// 页面离开时取消：设标记，并对正在跑的 Run 调 RunOptionsSetTerminate
final class MYZCancel: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var ro: OpaquePointer?

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        if let ro, let a = MYZOrt.api?.pointee { _ = MYZOrt.err(a.RunOptionsSetTerminate!(ro)) }
    }
    func attach(_ r: OpaquePointer?) { lock.lock(); ro = r; let c = cancelled; lock.unlock(); if c { cancel() } }
    func detach() { lock.lock(); ro = nil; lock.unlock() }
}

// MARK: - 推理（串行后台队列）

final class MYZAI: @unchecked Sendable {
    static let shared = MYZAI()
    private let queue = DispatchQueue(label: "myz.ai", qos: .userInitiated)
    // 下面两个只在 queue 上读写
    private var colorSession: MYZOrtSession?
    private var esrSession: MYZOrtSession?

    static let colorLongSide = 768       // meta.json longSide
    static let colorMaxFull = 1600       // 上色整页输入长边上限（内存）
    static let esrTile = 256             // 固定 256×256 输入（CoreML 静态形状）
    static let esrPad = 16               // 每边重叠
    static let esrMaxInput = 1280        // 送进 ESRGAN 的长边上限（再大的原图先缩到这里，×4 后已足够）
    static let esrMaxOutput = 4096       // 结果长边上限

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { _ in
            MYZAI.shared.releaseSessions()
        }
    }

    func releaseSessions() { queue.async { self.colorSession = nil; self.esrSession = nil } }

    // 1.23.588 预上色：统计串行队列上排队/正在跑的推理，预上色等当前页跑完再开始，不抢当前页
    private let pendingLock588 = NSLock()
    private var pending588 = 0
    private func bumpPending588(_ d: Int) { pendingLock588.lock(); pending588 += d; pendingLock588.unlock() }
    /// 等推理队列空闲（当前页上色/增强跑完）；等待中被取消就返回，调用方自己查 Task.isCancelled
    func waitIdle588() async {
        while !Task.isCancelled {
            pendingLock588.lock(); let n = pending588; pendingLock588.unlock()
            if n <= 0 { return }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// 在串行队列上跑；页面离开（Task 取消）时中止。取消返回 nil
    func perform<T>(_ work: @escaping @Sendable (MYZCancel) throws -> T) async -> Result<T, Error>? {
        bumpPending588(1)
        defer { bumpPending588(-1) }
        let cancel = MYZCancel()
        let r: Result<T, Error> = await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Result<T, Error>, Never>) in
                queue.async {
                    if cancel.isCancelled { c.resume(returning: .failure(CancellationError())); return }
                    c.resume(returning: autoreleasepool { Result { try work(cancel) } })
                }
            }
        } onCancel: { cancel.cancel() }
        if cancel.isCancelled || Task.isCancelled { return nil }
        if case .failure(let e) = r, e is CancellationError { return nil }
        return r
    }

    // MARK: 上色

    func colorize(_ src: CGImage, model: URL, cancel: MYZCancel) throws -> CGImage {
        if colorSession == nil {
            colorSession = try MYZOrtSession(path: model.path, coreML: false,
                                             threads: max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)))
        }
        guard let sess = colorSession else { throw MYZAIError.model("上色模型") }
        let sw = src.width, sh = src.height
        guard sw > 8, sh > 8 else { throw MYZAIError.run("页面太小") }
        let fs = min(1, Double(Self.colorMaxFull) / Double(max(sw, sh)))
        let W = max(8, Int((Double(sw) * fs).rounded())), H = max(8, Int((Double(sh) * fs).rounded()))
        let ss = Double(Self.colorLongSide) / Double(max(W, H))
        func m32(_ v: Double) -> Int { max(32, Int((v / 32).rounded()) * 32) }
        let w = m32(Double(W) * ss), h = m32(Double(H) * ss)
        guard var gray = Self.grayPixels(src, w: W, h: H), var small = Self.grayPixels(src, w: w, h: h) else { throw MYZAIError.run("页面无法解码") }

        let inNames = sess.inputNames.count >= 2 ? sess.inputNames : ["gray", "small"]
        let gName = inNames.contains("gray") ? "gray" : inNames[0]
        let sName = inNames.contains("small") ? "small" : inNames[1]
        let oName = sess.outputNames.first ?? "rgb"
        let outs = try gray.withUnsafeMutableBufferPointer { g in
            try small.withUnsafeMutableBufferPointer { s in
                try sess.run([.init(name: gName, data: g, shape: [1, 1, Int64(H), Int64(W)]),
                              .init(name: sName, data: s, shape: [1, 1, Int64(h), Int64(w)])],
                             outputs: [oName], cancel: cancel)
            }
        }
        gray = []; small = []
        guard let o = outs.first, o.data.count >= 3 * W * H else { throw MYZAIError.run("上色输出不对") }
        let n = W * H
        var rgba = [UInt8](repeating: 255, count: n * 4)
        o.data.withUnsafeBufferPointer { p in
            rgba.withUnsafeMutableBufferPointer { d in
                for i in 0..<n {
                    d[i * 4]     = Self.u8(p[i])
                    d[i * 4 + 1] = Self.u8(p[n + i])
                    d[i * 4 + 2] = Self.u8(p[2 * n + i])
                }
            }
        }
        guard let cg = Self.makeImage(rgba, W, H) else { throw MYZAIError.run("上色输出不对") }
        return cg
    }

    /// 只上色不增强时：用原页（分辨率更高）的亮度 + 上色结果的颜色，线条保持原稿清晰度
    func lumaMerge(base: CGImage, color: CGImage) -> CGImage? {
        let W = base.width, H = base.height
        guard W > 0, H > 0, W * H <= 16_000_000 else { return nil }
        guard var c = Self.rgbaPixels(color, w: W, h: H), let g = Self.grayBytes(base, w: W, h: H) else { return nil }
        c.withUnsafeMutableBufferPointer { d in
            g.withUnsafeBufferPointer { gp in
                for i in 0..<(W * H) {
                    let r = Int(d[i * 4]), gr = Int(d[i * 4 + 1]), b = Int(d[i * 4 + 2])
                    let y = (299 * r + 587 * gr + 114 * b) / 1000
                    let dy = Int(gp[i]) - y
                    d[i * 4]     = UInt8(clamping: r + dy)
                    d[i * 4 + 1] = UInt8(clamping: gr + dy)
                    d[i * 4 + 2] = UInt8(clamping: b + dy)
                }
            }
        }
        return Self.makeImage(c, W, H)
    }

    // MARK: 画质增强（Real-ESRGAN ×4，分块）

    /// sourceLong：原图长边（结果长边 = min(2×原图, 4096)）
    func enhance(_ src: CGImage, model: URL, sourceLong: Int, cancel: MYZCancel) throws -> CGImage {
        let T = Self.esrTile, P = Self.esrPad, core = T - 2 * P
        if esrSession == nil {
            // 输入名 image.1、维度 image.1_dim_0/2/3（2026-12-14 用 onnx 查过）；名字不对时 override 不生效，CoreML 退回 CPU 也能跑
            let ov: [(String, Int64)] = [("image.1_dim_0", 1), ("image.1_dim_2", Int64(T)), ("image.1_dim_3", Int64(T))]
            do {
                esrSession = try MYZOrtSession(path: model.path, coreML: true, threads: 2, overrides: ov)
            } catch {
                esrSession = try MYZOrtSession(path: model.path, coreML: false,
                                               threads: max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)), overrides: ov)
            }
        }
        guard let sess = esrSession else { throw MYZAIError.model("增强模型") }
        let inName = sess.inputNames.first ?? "image.1"
        let outName = sess.outputNames.first ?? "image"

        // 送进模型的尺寸
        let sw = src.width, sh = src.height
        guard sw > 8, sh > 8 else { throw MYZAIError.run("页面太小") }
        let k = min(1, Double(Self.esrMaxInput) / Double(max(sw, sh)))
        let W = max(8, Int((Double(sw) * k).rounded())), H = max(8, Int((Double(sh) * k).rounded()))
        guard let px = Self.rgbaPixels(src, w: W, h: H) else { throw MYZAIError.run("页面无法解码") }

        // 结果尺寸
        let outLong = Double(min(max(2 * sourceLong, max(sw, sh)), Self.esrMaxOutput))
        let s = outLong / Double(4 * max(W, H))           // 4× 输出再缩放到结果
        let OW = max(1, Int((Double(4 * W) * s).rounded())), OH = max(1, Int((Double(4 * H) * s).rounded()))
        guard let ctx = CGContext(data: nil, width: OW, height: OH, bitsPerComponent: 8, bytesPerRow: OW * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw MYZAIError.run("内存不足") }
        ctx.interpolationQuality = .high
        func fx(_ v: Int) -> Int { min(OW, Int((Double(v * 4) * s).rounded())) }
        func fy(_ v: Int) -> Int { min(OH, Int((Double(v * 4) * s).rounded())) }

        let plane = T * T
        let inBuf = UnsafeMutableBufferPointer<Float>.allocate(capacity: 3 * plane)
        defer { inBuf.deallocate() }
        let O = 4 * T

        var ty = 0
        while ty < H {
            let ch = min(core, H - ty)
            var tx = 0
            while tx < W {
                if cancel.isCancelled { throw CancellationError() }
                let cw = min(core, W - tx)
                let x0 = tx - P, y0 = ty - P
                // 256×256 窗口，越界取边缘像素（保持固定形状）
                px.withUnsafeBufferPointer { p in
                    for yy in 0..<T {
                        let sy = min(max(y0 + yy, 0), H - 1)
                        for xx in 0..<T {
                            let sx = min(max(x0 + xx, 0), W - 1)
                            let si = (sy * W + sx) * 4, di = yy * T + xx
                            inBuf[di]             = Float(p[si]) / 255
                            inBuf[plane + di]     = Float(p[si + 1]) / 255
                            inBuf[2 * plane + di] = Float(p[si + 2]) / 255
                        }
                    }
                }
                let outs = try sess.run([.init(name: inName, data: inBuf, shape: [1, 3, Int64(T), Int64(T)])],
                                        outputs: [outName], cancel: cancel)
                guard let o = outs.first, o.data.count >= 3 * O * O else { throw MYZAIError.run("增强输出不对") }
                // 取中间有效区（去掉重叠）
                let vx = (tx - x0) * 4, vy = (ty - y0) * 4, vw = cw * 4, vh = ch * 4
                var tile = [UInt8](repeating: 255, count: vw * vh * 4)
                let op = O * O
                o.data.withUnsafeBufferPointer { q in
                    tile.withUnsafeMutableBufferPointer { d in
                        for yy in 0..<vh {
                            let row = (vy + yy) * O + vx
                            for xx in 0..<vw {
                                let si = row + xx, di = (yy * vw + xx) * 4
                                d[di]     = Self.u8(q[si])
                                d[di + 1] = Self.u8(q[op + si])
                                d[di + 2] = Self.u8(q[2 * op + si])
                            }
                        }
                    }
                }
                if let tc = Self.makeImage(tile, vw, vh) {
                    let dx0 = fx(tx), dx1 = fx(tx + cw), dy0 = fy(ty), dy1 = fy(ty + ch)
                    // CGContext 原点在左下
                    ctx.draw(tc, in: CGRect(x: dx0, y: OH - dy1, width: dx1 - dx0, height: dy1 - dy0))
                }
                tx += core
            }
            ty += core
        }
        guard let out = ctx.makeImage() else { throw MYZAIError.run("增强输出不对") }
        return out
    }

    // MARK: 像素工具

    @inline(__always) static func u8(_ v: Float) -> UInt8 { UInt8(max(0, min(255, v * 255 + 0.5))) }

    static func makeImage(_ rgba: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        guard let prov = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func grayBytes(_ cg: CGImage, w: Int, h: Int) -> [UInt8]? {
        var px = [UInt8](repeating: 255, count: w * h)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? px : nil
    }

    static func grayPixels(_ cg: CGImage, w: Int, h: Int) -> [Float]? {
        grayBytes(cg, w: w, h: h)?.map { Float($0) / 255 }
    }

    /// RGBX 8 位（白底，透明处当纸色）
    static func rgbaPixels(_ cg: CGImage, w: Int, h: Int) -> [UInt8]? {
        var px = [UInt8](repeating: 255, count: w * h * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? px : nil
    }
}

// MARK: - 结果缓存（JPEG，按页面 + 选项）

enum MYZAICache {
    static var dir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("myz-ai", isDirectory: true)
    }
    /// 1.23.255 及以前云端上色的结果目录（存储与缓存一并清理）
    static var legacyDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("colorized", isDirectory: true)
    }
    nonisolated(unsafe) private static let memory: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>(); c.countLimit = 8; c.totalCostLimit = 128 << 20; return c
    }()
    /// 940 磁盘缓存上限（原无上限，只涨不缩）；超了按修改时间删最旧的
    static let diskCap940: Int64 = 512 << 20
    static let diskCountCap940 = 400

    /// 940 内容版本：本机页/PDF 用文件大小+修改时间，文件被换掉（同路径同页码）旧上色结果自动作废；
    /// 网盘页 ref 里带章节键，内容换了键也换，不再 stat。
    private static func contentVersion940(_ page: PageItem) -> String {
        let url: URL?
        switch page.ref {
        case .image(let rel) where !rel.hasPrefix(MYZDrive.prefix):
            url = Store.dir(page.book).appendingPathComponent(rel)
        case .pdf:
            url = page.pdf.map { Store.dir(page.book).appendingPathComponent($0) }
        case .image:
            url = nil
        }
        guard let url, let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return "nov" }
        return "\(v.fileSize ?? 0)@\(Int(v.contentModificationDate?.timeIntervalSince1970 ?? 0))"
    }

    static func key(_ page: PageItem, _ o: PageOptions) -> String {
        // 1.23.262 v2：两个开关各自带上所用模型（sha 前 8 位），没开的写 off；管线版本变了旧结果自动作废
        // 940 v3：键含内容版本（见 contentVersion940）
        let col = o.colorize ? String(MYZModel.colorize.sha256.prefix(8)) : "off"
        let enh = o.enhance ? String(MYZModel.enhance.sha256.prefix(8)) : "off"
        let raw = "\(page.key)|cv=\(contentVersion940(page))|crop=\(o.autoCrop)|col=\(col)|enh=\(enh)|pipe=col>enh|v3"
        return SHA256.hash(data: Data(raw.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // 940 失败负缓存：上色/增强失败后一段时间内不再自动重跑（原每次翻回来都重跑一遍失败的推理/下载），
    // 用户点角标重试时 clearFailure940 清掉再跑；预上色也跳过负缓存页。
    nonisolated(unsafe) private static var failures940: [String: (at: Date, msg: String)] = [:]
    private static let failureLock940 = NSLock()
    static let failureTTL940: TimeInterval = 600
    static func noteFailure940(_ key: String, _ msg: String) {
        failureLock940.lock(); failures940[key] = (Date(), msg); failureLock940.unlock()
    }
    static func recentFailure940(_ key: String) -> String? {
        failureLock940.lock(); defer { failureLock940.unlock() }
        guard let f = failures940[key] else { return nil }
        if Date().timeIntervalSince(f.at) > failureTTL940 { failures940[key] = nil; return nil }
        return f.msg
    }
    static func clearFailure940(_ key: String) {
        failureLock940.lock(); failures940[key] = nil; failureLock940.unlock()
    }
    static func file(_ key: String) -> URL { dir.appendingPathComponent(key + ".jpg") }

    // 1.23.588 预上色：同一页只许一个任务在处理（当前页 / 预上色不重复跑同一页推理）
    nonisolated(unsafe) private static var claimed588: Set<String> = []
    private static let claimLock588 = NSLock()
    static func claim588(_ key: String) -> Bool {
        claimLock588.lock(); defer { claimLock588.unlock() }
        if claimed588.contains(key) { return false }
        claimed588.insert(key); return true
    }
    static func release588(_ key: String) {
        claimLock588.lock(); claimed588.remove(key); claimLock588.unlock()
    }
    static func isClaimed588(_ key: String) -> Bool {
        claimLock588.lock(); defer { claimLock588.unlock() }
        return claimed588.contains(key)
    }
    /// 缓存里已有结果（内存或磁盘），预上色跳过
    static func has588(_ key: String) -> Bool {
        memory.object(forKey: key as NSString) != nil || FileManager.default.fileExists(atPath: file(key).path)
    }

    private static func cost940(_ img: UIImage) -> Int {
        guard let cg = img.cgImage else { return 1 << 20 }
        return cg.width * cg.height * 4
    }

    static func read(_ key: String) async -> UIImage? {
        if let m = memory.object(forKey: key as NSString) { return m }
        let img = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let f = file(key)
            guard let d = try? Data(contentsOf: f) else { return nil }
            guard let i = UIImage(data: d) else {
                try? FileManager.default.removeItem(at: f)   // 940 缓存文件损坏：删掉，别让 has588 一直以为有结果
                return nil
            }
            return i.preparingForDisplay() ?? i
        }.value
        if let img { memory.setObject(img, forKey: key as NSString, cost: cost940(img)) }
        return img
    }

    static func write(_ img: UIImage, key: String) {
        clearFailure940(key)
        memory.setObject(img, forKey: key as NSString, cost: cost940(img))
        Task.detached(priority: .utility) {
            guard let d = img.jpegData(compressionQuality: 0.9) else { return }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? d.write(to: file(key), options: .atomic)
            prune940()
        }
    }

    /// 940 磁盘 LRU 上限：超容量/超个数按修改时间删最旧（只删本目录的 jpg）
    private static func prune940() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        var rows: [(URL, Int64, Date)] = files.compactMap { u in
            guard u.pathExtension == "jpg", let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return (u, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast)
        }
        var total = rows.reduce(Int64(0)) { $0 + $1.1 }
        rows.sort { $0.2 < $1.2 }
        while total > diskCap940 || rows.count > diskCountCap940, let first = rows.first {
            try? fm.removeItem(at: first.0)
            total -= first.1
            rows.removeFirst()
        }
    }

    static func clear() {
        memory.removeAllObjects()
        failureLock940.lock(); failures940.removeAll(); failureLock940.unlock()
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.removeItem(at: legacyDir)
    }

    static func size() -> Int64 {
        var t: Int64 = 0
        for d in [dir, legacyDir] {
            let files = (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])) ?? []
            t += files.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0) }
        }
        return t
    }
}
