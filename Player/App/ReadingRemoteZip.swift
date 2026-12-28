import Foundation
import UIKit

// 1.23.196 书架生成封面不下载整本：远程 CBZ / ZIP / EPUB 用 HTTP Range（SMB 按偏移）只读 ZIP 尾部
// （EOCD + 中央目录）和需要的几个条目（第一张图 / ComicInfo.xml / OPF + 封面图）。
// 源不支持 Range（没有 206）就返回 nil，调用方退回原来的整本下载。只在后台线程调用 data()（会阻塞等网络）。

// 1.23.198 读取改成 async（不再用信号量占住并发线程池）；HTTP 分段用 bytes(for:) 先看响应头，不是 206 立即取消。
// 只有 EPUB 的 Pack（同步接口）需要阻塞读：放在 GCD 线程上（RemoteZip.offPool），不占 Swift 并发线程。

final class RemoteZip: @unchecked Sendable {
    typealias Reader = @Sendable (UInt64, Int) async -> Data?
    let entries: [ReadZip.Entry]
    private let read: Reader

    private init(entries: [ReadZip.Entry], read: @escaping Reader) {
        self.entries = entries
        self.read = read
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.httpCookieStorage = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// 主线程调用；返回 nil = 这个源 / 文件不能分段读（调用方整本下载）
    @MainActor
    static func open(_ sid: UUID, _ f: RemoteFile) async -> RemoteZip? {
        guard !f.isDir, let src = SourceStore.shared.source(sid) else { return nil }
        let p = SourceStore.shared.provider(for: src)
        var size = UInt64(max(0, f.size))
        let reader: Reader
        var tail: Data?
        if let smb = p as? SMBProvider {
            guard size > 22 else { return nil }
            reader = { off, len in
                await Task { @MainActor in try? await smb.readRange(f, off, len) }.value
            }
        } else {
            guard let m = try? await p.playable(f) else { return nil }
            if m.url.isFileURL {
                guard let h = try? FileHandle(forReadingFrom: m.url), let end = try? h.seekToEnd() else { return nil }
                size = end
                let lock = NSLock()
                reader = { off, len in
                    lock.withLock { () -> Data? in
                        guard (try? h.seek(toOffset: off)) != nil else { return nil }
                        return h.readData(ofLength: len)
                    }
                }
            } else {
                let url = m.url, headers = m.headers
                // 先试尾部：必须回 206 才算支持 Range（200 = 不支持，立刻断开）
                var r = URLRequest(url: url, timeoutInterval: 30)
                for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
                let want: UInt64 = 65_557
                r.setValue(size > 0 ? "bytes=\(size > want ? size - want : 0)-\(size - 1)" : "bytes=-\(want)", forHTTPHeaderField: "Range")
                guard let res = try? await session.bytes(for: r) else { return nil }
                let (bytes, resp) = res
                guard let h = resp as? HTTPURLResponse, h.statusCode == 206,
                      let cr = h.value(forHTTPHeaderField: "Content-Range"), let total = cr.split(separator: "/").last.flatMap({ UInt64($0) }) else {
                    bytes.task.cancel(); return nil
                }
                var d = Data()
                do { for try await b in bytes { d.append(b); if d.count > Int(want) + 1024 { break } } } catch { return nil }
                bytes.task.cancel()
                size = total
                tail = d
                reader = { off, len in
                    var q = URLRequest(url: url, timeoutInterval: 30)
                    for (k, v) in headers { q.setValue(v, forHTTPHeaderField: k) }
                    let n = max(len, 1)
                    q.setValue("bytes=\(off)-\(off + UInt64(n) - 1)", forHTTPHeaderField: "Range")
                    guard let res = try? await session.bytes(for: q) else { return nil }
                    let (bytes, resp) = res
                    guard (resp as? HTTPURLResponse)?.statusCode == 206 else { bytes.task.cancel(); return nil }   // 整个文件回来了：立刻断开
                    var d = Data(); d.reserveCapacity(n)
                    do { for try await b in bytes { d.append(b); if d.count >= n { break } } } catch { bytes.task.cancel(); return nil }
                    bytes.task.cancel()
                    return d
                }
            }
        }
        let sz = size, tl = tail
        return await Task.detached(priority: .utility) { () -> RemoteZip? in
            let tailLen = Int(min(sz, 65_557))
            var td0 = tl
            if td0 == nil { td0 = await reader(sz - UInt64(tailLen), tailLen) }
            guard sz >= 22, let td = td0 else { return nil }
            let t = [UInt8](td)
            let base = sz - UInt64(t.count)
            var e = -1
            var i = t.count - 22
            while i >= 0 {
                if t[i] == 0x50 && t[i + 1] == 0x4B && t[i + 2] == 0x05 && t[i + 3] == 0x06 { e = i; break }
                i -= 1
            }
            guard e >= 0 else { return nil }
            var total = UInt64(ReadZip.u16(t, e + 10))
            var cdSize = UInt64(ReadZip.u32(t, e + 12))
            var cdOff = UInt64(ReadZip.u32(t, e + 16))
            if cdOff == 0xFFFF_FFFF || cdSize == 0xFFFF_FFFF || total == 0xFFFF {
                let l = e - 20
                guard l >= 0, ReadZip.u32(t, l) == 0x0706_4b50 else { return nil }
                let recOff = ReadZip.u64(t, l + 8)
                guard let rd = await reader(recOff, 56) else { return nil }
                let rec = [UInt8](rd)
                guard rec.count >= 56, ReadZip.u32(rec, 0) == 0x0606_4b50 else { return nil }
                total = ReadZip.u64(rec, 32); cdSize = ReadZip.u64(rec, 40); cdOff = ReadZip.u64(rec, 48)
            }
            // 940 条目数上限防 zip bomb（远程只读目录，不整本下载）
            guard total <= 20_000 else { return nil }
            guard cdSize > 0, cdSize < 64 * 1024 * 1024 else { return nil }
            let cd: [UInt8]
            if cdOff >= base, cdOff + cdSize <= base + UInt64(t.count) {
                let a = Int(cdOff - base)
                cd = Array(t[a..<(a + Int(cdSize))])       // 中央目录已经在尾部里了
            } else {
                guard let d = await reader(cdOff, Int(cdSize)), d.count == Int(cdSize) else { return nil }
                cd = [UInt8](d)
            }
            let list = ReadZip.parseCD(cd, total: total)
            guard !list.isEmpty else { return nil }
            return RemoteZip(entries: list, read: reader)
        }.value
    }

    /// 读取一个条目
    func data(_ e: ReadZip.Entry) async -> Data? {
        // 940 单条上限：stored 条目 usize/csize 都查，不绕过
        guard e.csize < 64 * 1024 * 1024, e.usize <= 256 * 1024 * 1024 else { return nil }
        let slack = 1024
        guard let d = await read(e.offset, 30 + Int(e.csize) + slack), d.count >= 30 else { return nil }
        let h = [UInt8](d.prefix(30))
        guard ReadZip.u32(h, 0) == 0x0403_4b50 else { return nil }
        let skip = 30 + Int(ReadZip.u16(h, 26)) + Int(ReadZip.u16(h, 28))
        var comp: Data
        if skip + Int(e.csize) <= d.count {
            comp = d.subdata(in: (d.startIndex + skip)..<(d.startIndex + skip + Int(e.csize)))
        } else {
            guard let x = await read(e.offset + UInt64(skip), Int(e.csize)), x.count == Int(e.csize) else { return nil }
            comp = x
        }
        guard let out = try? ReadZip.inflate(comp, e), out.count <= 256 * 1024 * 1024 else { return nil }
        return out
    }

    var imageEntries: [ReadZip.Entry] {
        entries.filter { e in
            !e.isDir && ReadExt.isImage(e.name) && !e.name.contains("__MACOSX") && !((e.name as NSString).lastPathComponent.hasPrefix("."))
        }.sorted { ReadExt.natural($0.name, $1.name) }
    }

    func comicInfo() async -> ReadComicInfo? {
        guard let e = entries.first(where: { ($0.name as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }),
              e.usize < 2_000_000, let d = await data(e) else { return nil }
        return ComicInfoParser.parse(d)
    }

    /// 同步读一个条目：只能在 GCD 线程（offPool 里）调用
    func blockingData(_ e: ReadZip.Entry) -> Data? {
        let sem = DispatchSemaphore(value: 0)
        let box = Box()
        Task.detached(priority: .utility) { box.v = await self.data(e); sem.signal() }
        _ = sem.wait(timeout: .now() + 60)
        return box.v
    }
    private final class Box: @unchecked Sendable { var v: Data? }

    /// 在 GCD 线程上跑同步工作（里面可以用 blockingData），不占 Swift 并发线程池
    static func offPool<T>(_ w: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in DispatchQueue.global(qos: .utility).async { c.resume(returning: w()) } }
    }
}

extension ReadEpub.Pack {
    static func remote(_ z: RemoteZip) -> ReadEpub.Pack {
        ReadEpub.Pack(names: z.entries.map(\.name)) { n in z.entries.first { $0.name == n }.flatMap { z.blockingData($0) } }
    }
}
