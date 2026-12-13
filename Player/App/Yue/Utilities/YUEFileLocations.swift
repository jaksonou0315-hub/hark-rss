// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation

/// 沙盒目录约定：
/// Documents/Books/<uuid>/   每本书的文件（content.txt / book.pdf / EPUB 解压内容）
/// Documents/Fonts/          用户导入的字体
/// Documents/Inbox/          系统“打开方式”投递目录（系统管理）
/// tmp/Yue/                  临时文件（导入中转、Wi-Fi 上传、导出笔记）
enum YUEFileLocations {
    /// Hark 影音：文档根目录是「本机」文件源，阅的数据改放 Application Support/Yue/（library.json、Books/、Fonts/、stats.json）
    static var documents: URL {
        ensure(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Yue", isDirectory: true))
    }

    static var books: URL { ensure(documents.appendingPathComponent("Books", isDirectory: true)) }
    static var fonts: URL { ensure(documents.appendingPathComponent("Fonts", isDirectory: true)) }
    static var temp: URL {
        ensure(FileManager.default.temporaryDirectory.appendingPathComponent("Yue", isDirectory: true))
    }

    /// Documents/Books/<id>/（不创建目录，供界面只读访问，如封面图）
    static func bookDirectoryURL(for id: UUID) -> URL {
        documents.appendingPathComponent("Books", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// Documents/Books/<id>/（自动创建）
    static func bookDirectory(for id: UUID) -> URL {
        ensure(books.appendingPathComponent(id.uuidString, isDirectory: true))
    }

    /// 新的唯一临时文件 URL（不创建文件），保留扩展名
    static func newTempFile(extension ext: String) -> URL {
        let name = UUID().uuidString + (ext.isEmpty ? "" : ".\(ext)")
        return temp.appendingPathComponent(name)
    }

    /// 删除一本书的全部文件
    static func removeBookFiles(for id: UUID) {
        let url = books.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: url)
    }

    /// 清空临时目录
    static func clearTemp() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Yue", isDirectory: true)
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    static func ensure(_ url: URL) -> URL {
        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) || !isDir.boolValue {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    /// 文件大小（字节），失败为 0
    static func fileSize(_ url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// 目录总大小
    static func directorySize(_ url: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e {
            total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
