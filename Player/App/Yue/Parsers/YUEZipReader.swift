// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation
import Compression

enum YUEZipError: LocalizedError {
    case notZip, corrupted, unsupportedMethod(Int), encrypted, unsafePath(String), decompressFailed(String)
    case tooLarge937(String)   // 937 解压总量/单文件/条目数超上限（防 zip 炸弹撑爆存储/内存）

    var errorDescription: String? {
        switch self {
        case .notZip: return "不是有效的 ZIP 文件"
        case .corrupted: return "ZIP 文件已损坏"
        case .unsupportedMethod(let m): return "不支持的压缩方式 \(m)"
        case .encrypted: return "不支持加密的 ZIP"
        case .unsafePath(let p): return "非法路径：\(p)"
        case .decompressFailed(let p): return "解压失败：\(p)"
        case .tooLarge937(let m): return m
        }
    }
}

struct YUEZipEntry: Sendable {
    let path: String
    let method: Int          // 0 stored, 8 deflate
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
    let flags: Int
    var isDirectory: Bool { path.hasSuffix("/") }
}

/// 极简 ZIP 读取器：解析 EOCD 与中央目录，支持 stored / deflate。不支持 ZIP64 与加密。
struct YUEZipReader {
    let data: Data
    private(set) var entries: [YUEZipEntry] = []

    init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    init(data: Data) throws {
        self.data = data
        self.entries = try parseCentralDirectory()
    }

    func entry(named path: String) -> YUEZipEntry? {
        if let e = entries.first(where: { $0.path == path }) { return e }
        let lower = path.lowercased()
        return entries.first { $0.path.lowercased() == lower }
    }

    /// 937 解压上限：条目数 / 单文件 / 总量
    static let maxEntries937 = 10_000
    static let maxEntryBytes937 = 512 * 1024 * 1024
    static let maxTotalBytes937 = 2 * 1024 * 1024 * 1024

    /// 读取单个条目的解压数据
    func extract(_ e: YUEZipEntry) throws -> Data {
        if e.flags & 1 != 0 { throw YUEZipError.encrypted }
        guard e.uncompressedSize <= Self.maxEntryBytes937 else {
            throw YUEZipError.tooLarge937("EPUB 里有文件解开后超过 512 MB（\(e.path)），已拒绝导入")
        }
        let lh = e.localHeaderOffset
        guard lh + 30 <= data.count, u32(lh) == 0x04034b50 else { throw YUEZipError.corrupted }
        let start = lh + 30 + u16(lh + 26) + u16(lh + 28)
        guard start + e.compressedSize <= data.count else { throw YUEZipError.corrupted }
        let base = data.startIndex
        let raw = data.subdata(in: (base + start)..<(base + start + e.compressedSize))
        switch e.method {
        case 0:
            return raw
        case 8:
            return try inflate(raw, expected: e.uncompressedSize, path: e.path)
        default:
            throw YUEZipError.unsupportedMethod(e.method)
        }
    }

    func extract(path: String) throws -> Data? {
        guard let e = entry(named: path) else { return nil }
        return try extract(e)
    }

    /// 解压全部条目到目录（拒绝 .. 与绝对路径）
    func extractAll(to dir: URL) throws {
        // 937 先按中央目录声明的大小查总量，超限整本拒绝，不解一半撑爆存储
        guard entries.count <= Self.maxEntries937 else {
            throw YUEZipError.tooLarge937("EPUB 里文件太多（超过 \(Self.maxEntries937) 个），已拒绝导入")
        }
        var declared937 = 0
        for e in entries where !e.isDirectory {
            declared937 += e.uncompressedSize
            guard declared937 <= Self.maxTotalBytes937 else {
                throw YUEZipError.tooLarge937("EPUB 解开后超过 2 GB，已拒绝导入")
            }
        }
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var written937 = 0   // 937 声明大小可能造假，按实际写出再查一遍
        let root = dir.standardizedFileURL.path
        for e in entries {
            let safe = try Self.sanitize(e.path)
            if safe.isEmpty { continue }
            let target = dir.appendingPathComponent(safe).standardizedFileURL
            guard target.path.hasPrefix(root) else { throw YUEZipError.unsafePath(e.path) }
            if e.isDirectory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data937 = try extract(e)
            written937 += data937.count
            guard written937 <= Self.maxTotalBytes937 else {
                throw YUEZipError.tooLarge937("EPUB 解开后超过 2 GB，已拒绝导入")
            }
            try data937.write(to: target, options: .atomic)
        }
    }

    /// 规范化条目路径：反斜杠转斜杠、去掉前导 /、拒绝 ..
    static func sanitize(_ path: String) throws -> String {
        let parts = path.replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { $0 != "." }
        if parts.contains("..") { throw YUEZipError.unsafePath(path) }
        return parts.joined(separator: "/")
    }

    // MARK: - 解析

    private func parseCentralDirectory() throws -> [YUEZipEntry] {
        guard data.count >= 22 else { throw YUEZipError.notZip }
        // 从尾部向前找 EOCD 签名（注释最长 65535）
        var eocd = -1
        let minPos = max(0, data.count - 22 - 65535)
        var p = data.count - 22
        while p >= minPos {
            if u32(p) == 0x06054b50 { eocd = p; break }
            p -= 1
        }
        guard eocd >= 0 else { throw YUEZipError.notZip }
        let count = u16(eocd + 10)
        let cdOffset = u32(eocd + 16)
        var pos = cdOffset
        var result: [YUEZipEntry] = []
        result.reserveCapacity(count)
        for _ in 0..<count {
            guard pos + 46 <= data.count, u32(pos) == 0x02014b50 else { throw YUEZipError.corrupted }
            let flags = u16(pos + 8)
            let method = u16(pos + 10)
            let csize = u32(pos + 20)
            let usize = u32(pos + 24)
            let nameLen = u16(pos + 28)
            let extraLen = u16(pos + 30)
            let commentLen = u16(pos + 32)
            let lho = u32(pos + 42)
            guard pos + 46 + nameLen <= data.count else { throw YUEZipError.corrupted }
            let base = data.startIndex
            let nameData = data.subdata(in: (base + pos + 46)..<(base + pos + 46 + nameLen))
            let name: String
            if flags & 0x800 != 0 {
                name = String(decoding: nameData, as: UTF8.self)
            } else {
                name = String(data: nameData, encoding: .utf8)
                    ?? String(data: nameData, encoding: YUETextDecoder.gb18030)
                    ?? String(decoding: nameData, as: UTF8.self)
            }
            result.append(YUEZipEntry(path: name, method: method, compressedSize: csize,
                                   uncompressedSize: usize, localHeaderOffset: lho, flags: flags))
            pos += 46 + nameLen + extraLen + commentLen
        }
        return result
    }

    private func inflate(_ src: Data, expected: Int, path: String) throws -> Data {
        if expected == 0 { return Data() }
        guard expected <= Self.maxEntryBytes937 else {
            throw YUEZipError.tooLarge937("EPUB 里有文件解开后超过 512 MB（\(path)），已拒绝导入")
        }
        var capacity = max(expected, 64)
        for _ in 0..<2 {
            var out = Data(count: capacity)
            let written = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
                src.withUnsafeBytes { (s: UnsafeRawBufferPointer) -> Int in
                    guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                          let sp = s.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(d, capacity, sp, src.count, nil, COMPRESSION_ZLIB)
                }
            }
            if written > 0 && written < capacity || written == expected {
                out.count = written
                return out
            }
            // 937 大小字段可能不可靠，放大重试但不越单文件上限
            if capacity >= Self.maxEntryBytes937 { break }
            capacity = min(capacity * 4, Self.maxEntryBytes937)
        }
        throw YUEZipError.decompressFailed(path)
    }

    private func u16(_ o: Int) -> Int {
        guard o >= 0, o + 2 <= data.count else { return 0 }
        let b = data.startIndex + o
        return Int(data[b]) | Int(data[b + 1]) << 8
    }

    private func u32(_ o: Int) -> Int {
        guard o >= 0, o + 4 <= data.count else { return 0 }
        let b = data.startIndex + o
        return Int(data[b]) | Int(data[b + 1]) << 8 | Int(data[b + 2]) << 16 | Int(data[b + 3]) << 24
    }
}
