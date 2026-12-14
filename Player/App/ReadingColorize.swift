import Foundation
import UIKit
import CryptoKit

// MARK: - 漫画 AI 上色 1.23.197
// 模型：ColorUNet-Manga-61M（MIT，github.com/PianoNic/ColorUNet-Manga）onnx/colorizer-fp16.onnx，随 app 打包（CI 下载，不进 git）。
// 图约定（training/export/to_web.py）：输入 gray (1,1,H,W) float32 0…1 整页、small (1,1,h,w) 同页缩到 32 的倍数（长边约 768，见 meta.json）；
// 输出 rgb (1,3,H,W) 0…1，亮度保持原页。引擎 ONNX Runtime 1.20 C API（CPU），一次只跑一页，结果缓存 Caches/reading-colorize。
// 阅读频道自己的通道，播放器不碰。

final class ReadColorize: @unchecked Sendable {
    static let shared = ReadColorize()
    static let longSide = 768      // meta.json longSide
    static let maxFull = 1600      // 整页输入长边上限（控制内存）

    static var modelURL: URL? {
        // 1.23.256 模型不再随包：用墨与纸下载到 Caches/myz-models 的同一个文件
        if let b = Bundle.main.url(forResource: "colorizer-fp16", withExtension: "onnx", subdirectory: "colorize")
            ?? Bundle.main.url(forResource: "colorizer-fp16", withExtension: "onnx") { return b }
        return MYZModels.isInstalled(.colorize) ? MYZModels.fileURL(.colorize) : nil
    }
    static var available: Bool { modelURL != nil }

    static var cacheDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-colorize", isDirectory: true)
    }

    private let lock = NSLock()
    private var api: UnsafePointer<OrtApi>?
    private var env: OpaquePointer?
    private var session: OpaquePointer?
    private var failed = false

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { _ in
            ReadColorize.shared.release()
        }
    }

    func release() {
        lock.lock(); defer { lock.unlock() }
        if let s = session, let a = api { a.pointee.ReleaseSession!(s) }
        session = nil
    }

    // MARK: 缓存
    static func cacheFile(_ key: String) -> URL {
        let h = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return cacheDir.appendingPathComponent(String(h.prefix(32)) + ".jpg")
    }

    /// 上色（带磁盘缓存）；失败返回 nil（调用方退回原图）
    func colorize(_ cg: CGImage, key: String?) -> CGImage? {
        if let key {
            let f = Self.cacheFile(key)
            if let d = try? Data(contentsOf: f), let img = UIImage(data: d)?.cgImage { return img }
        }
        guard let out = autoreleasepool(invoking: { run(cg) }) else { return nil }
        if let key, let d = UIImage(cgImage: out).jpegData(compressionQuality: 0.88) {
            try? FileManager.default.createDirectory(at: Self.cacheDir, withIntermediateDirectories: true)
            try? d.write(to: Self.cacheFile(key), options: .atomic)
        }
        return out
    }

    // MARK: ONNX Runtime
    private func check(_ st: OpaquePointer?) -> Bool {
        guard let st, let a = api else { return true }
        if let m = a.pointee.GetErrorMessage!(st) { NSLog("[colorize] ORT: %@", String(cString: m)) }
        a.pointee.ReleaseStatus!(st)
        return false
    }

    private func ensureSession() -> Bool {
        if session != nil { return true }
        if failed { return false }
        guard let url = Self.modelURL else { failed = true; return false }
        if api == nil {
            guard let base = OrtGetApiBase(), let a = base.pointee.GetApi!(UInt32(ORT_API_VERSION)) else { failed = true; return false }
            api = a
        }
        guard let a = api?.pointee else { return false }
        if env == nil {
            var e: OpaquePointer?
            guard check(a.CreateEnv!(ORT_LOGGING_LEVEL_WARNING, "colorize", &e)), e != nil else { failed = true; return false }
            env = e
        }
        var opts: OpaquePointer?
        guard check(a.CreateSessionOptions!(&opts)), let o = opts else { failed = true; return false }
        defer { a.ReleaseSessionOptions!(o) }
        _ = check(a.SetIntraOpNumThreads!(o, Int32(max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)))))
        _ = check(a.SetSessionGraphOptimizationLevel!(o, ORT_ENABLE_ALL))
        var s: OpaquePointer?
        let ok = url.path.withCString { check(a.CreateSession!(env, $0, o, &s)) }
        guard ok, s != nil else { failed = true; return false }
        session = s
        return true
    }

    /// 灰度 8 位像素（行优先）
    private static func grayPixels(_ cg: CGImage, w: Int, h: Int) -> [Float]? {
        var px = [UInt8](repeating: 255, count: w * h)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        return px.map { Float($0) / 255 }
    }

    private func run(_ src: CGImage) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        guard ensureSession(), let a = api?.pointee, let sess = session else { return nil }
        // 整页尺寸（长边限 maxFull）
        let sw = src.width, sh = src.height
        guard sw > 8, sh > 8 else { return nil }
        let fs = min(1, Double(Self.maxFull) / Double(max(sw, sh)))
        let W = max(8, Int((Double(sw) * fs).rounded())), H = max(8, Int((Double(sh) * fs).rounded()))
        // 小图：长边约 768，32 的倍数
        let ss = Double(Self.longSide) / Double(max(W, H))
        func m32(_ v: Double) -> Int { max(32, Int((v / 32).rounded()) * 32) }
        let w = m32(Double(W) * ss), h = m32(Double(H) * ss)
        guard var gray = Self.grayPixels(src, w: W, h: H), var small = Self.grayPixels(src, w: w, h: h) else { return nil }

        var mem: OpaquePointer?
        guard check(a.CreateCpuMemoryInfo!(OrtArenaAllocator, OrtMemTypeDefault, &mem)), let mi = mem else { return nil }
        defer { a.ReleaseMemoryInfo!(mi) }

        var gShape: [Int64] = [1, 1, Int64(H), Int64(W)]
        var sShape: [Int64] = [1, 1, Int64(h), Int64(w)]
        var gv: OpaquePointer?, sv: OpaquePointer?
        let okG = gray.withUnsafeMutableBytes { b in
            check(a.CreateTensorWithDataAsOrtValue!(mi, b.baseAddress, b.count, &gShape, 4, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &gv))
        }
        let okS = small.withUnsafeMutableBytes { b in
            check(a.CreateTensorWithDataAsOrtValue!(mi, b.baseAddress, b.count, &sShape, 4, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &sv))
        }
        defer { if let gv { a.ReleaseValue!(gv) }; if let sv { a.ReleaseValue!(sv) } }
        guard okG, okS, gv != nil, sv != nil else { return nil }

        var out: OpaquePointer?
        let inNames = [strdup("gray"), strdup("small")], outNames = [strdup("rgb")]
        defer { (inNames + outNames).forEach { free($0) } }
        var inPtrs: [UnsafePointer<CChar>?] = inNames.map { UnsafePointer($0) }
        var outPtrs: [UnsafePointer<CChar>?] = outNames.map { UnsafePointer($0) }
        var inputs: [OpaquePointer?] = [gv, sv]
        let ran = inPtrs.withUnsafeMutableBufferPointer { ip in
            outPtrs.withUnsafeMutableBufferPointer { op in
                inputs.withUnsafeMutableBufferPointer { iv in
                    check(a.Run!(sess, nil, ip.baseAddress, iv.baseAddress, 2, op.baseAddress, 1, &out))
                }
            }
        }
        // 两次输入都用完，尽早放掉
        gray = []; small = []
        guard ran, let ov = out else { return nil }
        defer { a.ReleaseValue!(ov) }
        var raw: UnsafeMutableRawPointer?
        guard check(a.GetTensorMutableData!(ov, &raw)), let p = raw?.assumingMemoryBound(to: Float.self) else { return nil }

        let n = W * H
        var rgba = [UInt8](repeating: 255, count: n * 4)
        rgba.withUnsafeMutableBufferPointer { d in
            for i in 0..<n {
                d[i * 4] = UInt8(max(0, min(255, p[i] * 255 + 0.5)))
                d[i * 4 + 1] = UInt8(max(0, min(255, p[n + i] * 255 + 0.5)))
                d[i * 4 + 2] = UInt8(max(0, min(255, p[2 * n + i] * 255 + 0.5)))
            }
        }
        guard let prov = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
