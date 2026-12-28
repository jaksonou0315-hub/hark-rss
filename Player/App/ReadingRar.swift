import Foundation
import UIKit

// MARK: - 1.23.217 RAR / CBR（RAR4 + RAR5）：系统 libarchive 流式读取，不整包解压到磁盘
// 打开时走一遍列出图片条目（自然排序、跳过 __MACOSX / 隐藏文件 / 路径穿越）；
// 取第 i 张时从当前游标往后读（顺序翻页不用重开），往回翻才重新打开。

enum ReadRarError: LocalizedError {
    case open(String), encrypted, multiVolume, empty, tooLarge940(String)
    var errorDescription: String? {
        switch self {
        case .open(let m): return "RAR 打不开：\(m)"
        case .encrypted: return "RAR 有密码（加密），暂不支持"
        case .multiVolume: return "分卷 RAR（.part2 / .r00…）暂不支持，请合并成一个文件"
        case .empty: return "RAR 里没有图片"
        case .tooLarge940(let m): return m
        }
    }
}

final class ReadRar: @unchecked Sendable {
    struct Entry: Hashable { let name: String; let index: Int; let size: Int64 }
    let url: URL
    private(set) var all: [Entry] = []          // 按包内顺序
    private(set) var imageEntries: [Entry] = []    // 自然排序后的图片
    private let lock = NSLock()
    private var ar: OpaquePointer?
    private var cursor = -1                     // 当前读到的包内序号
    private static let imgExt: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "avif", "bmp", "heic", "heif"]

    static func isRar(_ u: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: u) else { return false }
        defer { try? fh.close() }
        let h = [UInt8](fh.readData(ofLength: 7))
        return h.count >= 7 && h[0] == 0x52 && h[1] == 0x61 && h[2] == 0x72 && h[3] == 0x21 && h[4] == 0x1A && h[5] == 0x07
    }
    static func looksMultiVolume(_ name: String) -> Bool {
        let l = name.lowercased()
        if l.range(of: #"\.part0*([2-9]|\d{2,})\.rar$"#, options: .regularExpression) != nil { return true }
        return l.range(of: #"\.r\d{2}$"#, options: .regularExpression) != nil
    }

    init(url: URL) throws {
        self.url = url
        if Self.looksMultiVolume(url.lastPathComponent) { throw ReadRarError.multiVolume }
        guard let a = Self.openArchive(url) else { throw ReadRarError.open("读取失败") }
        defer { archive_read_free(a) }
        var e: OpaquePointer?
        var i = 0
        while true {
            let r = archive_read_next_header(a, &e)
            if r == 1 { break }                                 // ARCHIVE_EOF
            if r < -20 || e == nil {                            // FATAL
                let msg = archive_error_string(a).map { String(cString: $0) } ?? "未知错误"
                if msg.lowercased().contains("encrypt") || msg.contains("password") { throw ReadRarError.encrypted }
                if msg.lowercased().contains("multivolume") || msg.lowercased().contains("multi-volume") { throw ReadRarError.multiVolume }
                if all.isEmpty { throw ReadRarError.open(msg) }
                break
            }
            if archive_entry_is_encrypted(e) != 0 { throw ReadRarError.encrypted }
            // 940 条目数/单条/总量上限防 rar bomb
            if i >= 20_000 { throw ReadRarError.tooLarge940("RAR 条目太多（超过 20000 个），未打开") }
            if archive_entry_size(e) > 256 * 1024 * 1024 {
                throw ReadRarError.tooLarge940("RAR 里有单个文件过大（超过 256 MB），未打开")
            }
            let p = archive_entry_pathname_utf8(e) ?? archive_entry_pathname(e)
            let name = p.map { String(cString: $0) } ?? ""
            let isFile = (archive_entry_filetype(e) & 0o170000) == 0o100000
            all.append(Entry(name: name, index: i, size: archive_entry_size(e)))
            _ = archive_read_data_skip(a)
            if isFile, Self.safe(name), Self.imgExt.contains((name as NSString).pathExtension.lowercased()) {
                imageEntries.append(all[all.count - 1])
            }
            i += 1
        }
        if all.reduce(Int64(0), { $0 + max(0, $1.size) }) > 2 * 1024 * 1024 * 1024 {
            throw ReadRarError.tooLarge940("RAR 解压后总量超过 2 GB，未打开（防解压炸弹）")
        }
        imageEntries.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    deinit { if let ar { archive_read_free(ar) } }

    private static func safe(_ n: String) -> Bool {
        let parts = n.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        if n.hasPrefix("/") || parts.contains("..") { return false }
        if parts.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }) { return false }
        return true
    }

    private static func openArchive(_ u: URL) -> OpaquePointer? {
        guard let a = archive_read_new() else { return nil }
        _ = archive_read_support_format_rar(a)
        _ = archive_read_support_format_rar5(a)
        _ = archive_read_support_filter_all(a)
        if archive_read_open_filename(a, u.path, 64 * 1024) != 0 { archive_read_free(a); return nil }
        return a
    }

    /// ComicInfo.xml
    var comicInfoData: Data? {
        guard let e = all.first(where: { ($0.name as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }) else { return nil }
        return try? data(e)
    }

    func data(_ target: Entry) throws -> Data {
        // 940 单条上限：声明大小先拦，实际读出再拦（声明撒谎也跑不掉）
        if target.size > 256 * 1024 * 1024 {
            throw ReadRarError.tooLarge940("RAR 里这一页过大（超过 256 MB），未读取")
        }
        lock.lock(); defer { lock.unlock() }
        if ar == nil || target.index <= cursor {
            if let a = ar { archive_read_free(a) }
            ar = Self.openArchive(url); cursor = -1
        }
        guard let a = ar else { throw ReadRarError.open("读取失败") }
        var e: OpaquePointer?
        while cursor < target.index {
            let r = archive_read_next_header(a, &e)
            guard r == 0 || r == -20 else {
                let msg = archive_error_string(a).map { String(cString: $0) } ?? "读取失败"
                archive_read_free(a); ar = nil; cursor = -1
                throw ReadRarError.open(msg)
            }
            cursor += 1
            if cursor < target.index { _ = archive_read_data_skip(a) }
        }
        var out = Data()
        if target.size > 0 { out.reserveCapacity(Int(min(target.size, 200 << 20))) }
        var buf = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            let n = buf.withUnsafeMutableBytes { archive_read_data(a, $0.baseAddress, 256 * 1024) }
            if n > 0 {
                out.append(buf, count: n)
                if out.count > 256 * 1024 * 1024 {
                    archive_read_free(a); ar = nil; cursor = -1
                    throw ReadRarError.tooLarge940("RAR 里这一页过大（超过 256 MB），未读取")
                }
            } else if n == 0 { break } else {
                let msg = archive_error_string(a).map { String(cString: $0) } ?? "解压失败"
                archive_read_free(a); ar = nil; cursor = -1
                if msg.lowercased().contains("encrypt") || msg.contains("password") { throw ReadRarError.encrypted }
                throw ReadRarError.open(msg)
            }
        }
        return out
    }
}

// 851 ReadRarPages（仅旧漫画阅读器用）已随死代码族删除；ReadRar 本体保留
