// 封面图读取与平均色（合并书斋，2026-12-13）
import UIKit
import CoreImage

enum YUECoverArt {
    private static let images = NSCache<NSString, UIImage>()
    private static let colors = NSCache<NSString, UIColor>()
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])

    /// 书的封面图（有缓存）；没有封面图或读取失败返回 nil
    static func image(for book: YUEBook) -> UIImage? {
        guard let url = book.coverURL else { return nil }
        let key = url.path as NSString
        if let img = images.object(forKey: key) { return img }
        guard let img = UIImage(contentsOfFile: url.path) else { return nil }
        images.setObject(img, forKey: key)
        return img
    }

    /// 1.23.274 只查缓存、不解码（给 body 用）
    static func cachedImage(for book: YUEBook) -> UIImage? {
        guard let url = book.coverURL else { return nil }
        return images.object(forKey: url.path as NSString)
    }

    /// 1.23.274 后台读封面并放进同一个缓存（换封面时 store / forget 会一并清掉）
    static func loadImage(for book: YUEBook) async -> UIImage? {
        if let c = cachedImage(for: book) { return c }
        guard let url = book.coverURL else { return nil }
        let img: UIImage? = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let i = UIImage(contentsOfFile: url.path) else { return nil }
            return i.preparingForDisplay() ?? i
        }.value
        if let img { images.setObject(img, forKey: url.path as NSString) }
        return img
    }

    /// 封面图平均色（有缓存）；没有封面图返回 nil，调用方退回 coverHex
    static func averageColor(for book: YUEBook) -> UIColor? {
        guard let url = book.coverURL else { return nil }
        let key = url.path as NSString
        if let c = colors.object(forKey: key) { return c }
        guard let img = image(for: book), let c = averageColor(of: img) else { return nil }
        colors.setObject(c, forKey: key)
        return c
    }

    /// CIAreaAverage 取整张图的平均色
    static func averageColor(of image: UIImage) -> UIColor? {
        guard let ci = CIImage(image: image) else { return nil }
        let extent = ci.extent
        guard !extent.isEmpty, let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: ci, kCIInputExtentKey: CIVector(cgRect: extent)
        ]), let out = filter.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        context.render(out, toBitmap: &px, rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
        return UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255,
                       blue: CGFloat(px[2]) / 255, alpha: 1)
    }

    static func hex(of color: UIColor) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func c(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return (c(r) << 16) | (c(g) << 8) | c(b)
    }

    /// 存好的封面：文件名（位于书目录内）+ 平均色
    struct StoredCover: Sendable {
        let file: String
        let hex: UInt32
    }

    /// 统一的封面保存方式（导入、联网补全、相册换封面共用）：
    /// 缩放到最长边 BookParser.coverMaxSide，存成 JPEG 到 dir/fileName，并算平均色。可在后台线程调用。
    static func store(_ data: Data, in dir: URL, fileName: String) -> StoredCover? {
        guard let img = UIImage(data: data), img.size.width > 1, img.size.height > 1 else { return nil }
        let jpeg = YUEBookParser.downscaledCover(img) ?? img.jpegData(compressionQuality: 0.85)
        guard let jpeg else { return nil }
        let url = dir.appendingPathComponent(fileName)
        guard (try? jpeg.write(to: url, options: .atomic)) != nil else { return nil }
        images.removeObject(forKey: url.path as NSString)
        colors.removeObject(forKey: url.path as NSString)
        let avg: UInt32 = averageColor(of: img).map { YUECoverArt.hex(of: $0) } ?? YUEBookParser.palette[0]
        return StoredCover(file: fileName, hex: avg)
    }

    /// 存为新的、唯一文件名的封面（cover-<tag>-xxxxxxxx.jpg），避免与缓存里的旧图同名
    static func storeNew(_ data: Data, for bookID: UUID, tag: String) -> StoredCover? {
        let name = "cover-\(tag)-\(UUID().uuidString.prefix(8).lowercased()).jpg"
        return store(data, in: YUEFileLocations.bookDirectory(for: bookID), fileName: name)
    }

    /// 导入时解析出的默认封面（EPUB 内置 / PDF 首页，文件名 cover.jpg）；TXT 等没有则为 nil
    static func defaultCoverFile(for book: YUEBook) -> String? {
        let url = book.directoryURL.appendingPathComponent(YUEBookParser.coverFileName)
        return FileManager.default.fileExists(atPath: url.path) ? YUEBookParser.coverFileName : nil
    }

    /// 删除书时清缓存
    static func forget(_ book: YUEBook) {
        guard let url = book.coverURL else { return }
        images.removeObject(forKey: url.path as NSString)
        colors.removeObject(forKey: url.path as NSString)
    }
}
