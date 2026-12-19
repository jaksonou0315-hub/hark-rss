import Foundation
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

struct RGBColor: Codable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
}

struct ProcessedArtwork: Sendable {
    let blurredJPEG: Data
    let primary: RGBColor
    let secondary: RGBColor
    let darkness: Double
}

private struct CachedColorMetadata: Codable {
    let primary: RGBColor
    let secondary: RGBColor
    let darkness: Double
}

/// 网络/文件加载、解码、取色、模糊与磁盘缓存均在 actor 内执行。
actor ArtworkProcessor {
    private let cacheDirectory: URL
    private let ciContext = CIContext(options: [.cacheIntermediates: true])
    private var memoryCache: [String: ProcessedArtwork] = [:]
    private var inFlight: [String: Task<ProcessedArtwork, Error>] = [:]
    private let maxDownloadBytes = 20 * 1024 * 1024

    init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        cacheDirectory = base.appendingPathComponent("CinematicArtworkBackground", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }

    /// 1.23.502 只读已缓存取色（内存/磁盘 metadata），不下载、不处理、
    /// 不读背景图：拖动 Preview 只更新预览颜色，未缓存返回 nil。
    func cachedColors(_ source: ArtworkSource, blurRadius: Double = 22) -> (primary: RGBColor, secondary: RGBColor)? {
        let key = Self.cacheKey(source, blurRadius: blurRadius)
        if let cached = memoryCache[key] {
            return (cached.primary, cached.secondary)
        }
        let metadataURL = diskURL(for: key).appendingPathExtension("json")
        guard let metadata = try? Data(contentsOf: metadataURL),
              let cached = try? JSONDecoder().decode(CachedColorMetadata.self, from: metadata)
        else { return nil }
        return (cached.primary, cached.secondary)
    }

    func process(_ source: ArtworkSource, assetData: Data? = nil, blurRadius: Double = 22) async throws -> ProcessedArtwork {
        let key = Self.cacheKey(source, blurRadius: blurRadius)
        if let cached = memoryCache[key] { return cached }
        if let task = inFlight[key] { return try await task.value }

        let task = Task<ProcessedArtwork, Error> {
            let diskURL = self.diskURL(for: key)
            let metadataURL = diskURL.appendingPathExtension("json")
            if let data = try? Data(contentsOf: diskURL),
               let metadata = try? Data(contentsOf: metadataURL),
               let cached = try? JSONDecoder().decode(CachedColorMetadata.self, from: metadata) {
                return ProcessedArtwork(blurredJPEG: data, primary: cached.primary, secondary: cached.secondary, darkness: cached.darkness)
            }
            let original: Data
            switch source {
            case let .remote(url, _):
                guard ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
                    throw ArtworkEngineError.insecureRemoteURL
                }
                var request = URLRequest(url: url)
                request.cachePolicy = .returnCacheDataElseLoad
                request.timeoutInterval = 25
                var dataResponse: (Data, URLResponse)?
                for attempt in 0...2 {
                    if attempt > 0 { try? await Task.sleep(for: .milliseconds(attempt * 600)) }
                    if let result = try? await URLSession.shared.data(for: request) {
                        dataResponse = result; break
                    }
                }
                guard let (data, response) = dataResponse else {
                    throw ArtworkEngineError.downloadFailed
                }
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw ArtworkEngineError.httpStatus(http.statusCode)
                }
                guard data.count <= self.maxDownloadBytes else { throw ArtworkEngineError.imageTooLarge }
                original = data
            case let .localFile(url, _):
                guard url.isFileURL else { throw ArtworkEngineError.invalidFileURL }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                original = try Data(contentsOf: url, options: [.mappedIfSafe])
                guard original.count <= self.maxDownloadBytes else { throw ArtworkEngineError.imageTooLarge }
            case .asset:
                guard let assetData else { throw ArtworkEngineError.missingAssetData }
                original = assetData
            }
            let result = try self.makeProcessedArtwork(from: original, blurRadius: blurRadius)
            try? result.blurredJPEG.write(to: diskURL, options: .atomic)
            let metadata = CachedColorMetadata(primary: result.primary, secondary: result.secondary, darkness: result.darkness)
            if let encoded = try? JSONEncoder().encode(metadata) {
                try? encoded.write(to: diskURL.appendingPathExtension("json"), options: .atomic)
            }
            return result
        }
        inFlight[key] = task
        do {
            let result = try await task.value
            if memoryCache.count >= 60 { memoryCache.removeAll() }
            memoryCache[key] = result
            inFlight[key] = nil
            return result
        } catch {
            inFlight[key] = nil
            throw error
        }
    }

    /// 1.23.565 模糊半径进缓存键：影视 38 与音乐 22 同图不串缓存，默认 22 键不变旧缓存照用
    private static func cacheKey(_ source: ArtworkSource, blurRadius: Double) -> String {
        blurRadius == 22 ? source.cacheKey : source.cacheKey + "|blur\(Int(blurRadius))"
    }

    private func diskURL(for key: String) -> URL {
        // 文件名由稳定 key 的 UTF-8 十六进制表示构成，避免依赖第三方哈希库。
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent(digest + ".jpg")
    }

    private func makeProcessedArtwork(from data: Data, blurRadius: Double = 22) throws -> ProcessedArtwork {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw ArtworkEngineError.invalidImage
        }
        let colors = try sampleColors(from: data)
        let input = CIImage(cgImage: cgImage)
        let scale = min(min(512.0 / Double(cgImage.width), 512.0 / Double(cgImage.height)), 1.0)
        let resized = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = resized.clampedToExtent()
        blur.radius = Float(blurRadius) // 1.23.565 影视海报文字人脸多，调用方传更大半径（38），音乐默认 22 不变
        guard let output = blur.outputImage?.cropped(to: resized.extent),
              let rendered = ciContext.createCGImage(output, from: output.extent) else {
            throw ArtworkEngineError.processingFailed
        }
        let mutable = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(mutable, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ArtworkEngineError.processingFailed
        }
        CGImageDestinationAddImage(destination, rendered, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ArtworkEngineError.processingFailed }
        return ProcessedArtwork(blurredJPEG: mutable as Data, primary: colors.0, secondary: colors.1, darkness: colors.2)
    }

    private func sampleColors(from data: Data) throws -> (RGBColor, RGBColor, Double) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 48] as CFDictionary) else {
            throw ArtworkEngineError.invalidImage
        }
        let width = image.width, height = image.height
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ArtworkEngineError.processingFailed
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var buckets: [String: (count: Double, r: Double, g: Double, b: Double)] = [:]
        var luminanceTotal = 0.0, sampleCount = 0
        for y in stride(from: 0, to: height, by: 2) {
            for x in stride(from: 0, to: width, by: 2) {
                let i = y * bytesPerRow + x * 4
                let r = Double(pixels[i]) / 255, g = Double(pixels[i+1]) / 255, b = Double(pixels[i+2]) / 255
                let maxC = max(r, g, b), minC = min(r, g, b)
                let saturation = maxC == 0 ? 0 : (maxC - minC) / maxC
                let luminance = 0.2126*r + 0.7152*g + 0.0722*b
                luminanceTotal += luminance; sampleCount += 1
                let weight = saturation < 0.12 ? 0.35 : 1.0
                let qr = Int((r * 5).rounded()), qg = Int((g * 5).rounded()), qb = Int((b * 5).rounded())
                let key = "\(qr)-\(qg)-\(qb)"
                var bucket = buckets[key] ?? (0, 0, 0, 0)
                bucket.count += weight
                bucket.r += r * weight; bucket.g += g * weight; bucket.b += b * weight
                buckets[key] = bucket
            }
        }
        let ranked = buckets.values.sorted { $0.count > $1.count }
        func color(_ bucket: (count: Double, r: Double, g: Double, b: Double)?) -> RGBColor {
            guard let bucket, bucket.count > 0 else { return RGBColor(red: 0.18, green: 0.20, blue: 0.25) }
            let total = bucket.count
            return RGBColor(red: min(1, bucket.r / total), green: min(1, bucket.g / total), blue: min(1, bucket.b / total))
        }
        let primary = color(ranked.first)
        let secondary = color(ranked.dropFirst().first ?? ranked.first)
        let darkness = max(0.25, min(0.78, 0.72 - (luminanceTotal / Double(max(1, sampleCount))) * 0.45))
        return (primary, secondary, darkness)
    }
}

enum ArtworkEngineError: Error, LocalizedError {
    case insecureRemoteURL, httpStatus(Int), imageTooLarge, invalidFileURL, missingAssetData, invalidImage, processingFailed, downloadFailed
    var errorDescription: String? {
        switch self {
        case .insecureRemoteURL: return "网络封面地址无效。"
        case .httpStatus(let code): return "图片服务器返回错误：\(code)。"
        case .imageTooLarge: return "图片超过 20 MB 限制。"
        case .invalidFileURL: return "本地图片地址无效。"
        case .missingAssetData: return "没有找到 Assets 图片。"
        case .invalidImage: return "无法识别这张图片。"
        case .processingFailed: return "图片处理失败。"
        case .downloadFailed: return "图片下载失败。"
        }
    }
}
