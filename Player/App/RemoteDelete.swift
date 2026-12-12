import Foundation

// MARK: - 删除网盘文件（音乐多选 › 删除源文件）
// 能进回收站的源都只进回收站；本机 / WebDAV / CloudDrive2 是永久删除；夸克、光鸭、SMB、Emby / Jellyfin 不支持。

enum RemoteDelete: Equatable {
    case unsupported
    case permanent
    /// 进回收站，附带一句说明（例如「移入 115 回收站」）
    case trash(String)

    var note: String {
        switch self {
        case .unsupported: return "暂不支持删除，会跳过"
        case .permanent: return "永久删除，无法恢复"
        case .trash(let t): return t
        }
    }

    static func failAll(_ files: [RemoteFile], _ why: String) -> [String: String] {
        Dictionary(files.map { ($0.id, why) }, uniquingKeysWith: { a, _ in a })
    }
    static func chunks(_ files: [RemoteFile], _ n: Int) -> [[RemoteFile]] {
        stride(from: 0, to: files.count, by: n).map { Array(files[$0..<min($0 + n, files.count)]) }
    }
    /// 一个一个删的源：每个之间停一下，别把接口打满
    static func oneByOne(_ files: [RemoteFile], gap: Double = 0.3, _ del: (RemoteFile) async throws -> Void) async -> [String: String] {
        var fail: [String: String] = [:]
        for (i, f) in files.enumerated() {
            if i > 0 { try? await Task.sleep(nanoseconds: UInt64(gap * 1_000_000_000)) }
            do { try await del(f) } catch { fail[f.id] = error.localizedDescription }
        }
        return fail
    }
}

extension LocalProvider { var deleteKind: RemoteDelete { .permanent } }
extension WebDAVProvider { var deleteKind: RemoteDelete { .permanent } }

// 阿里云盘开放平台：openFile/recyclebin/trash（需要写入权限，1.22.90 之前登录的要重新扫码）
extension AliyunProvider {
    var deleteKind: RemoteDelete { .trash("移入阿里云盘回收站") }
    func deleteMany(_ files: [RemoteFile]) async -> [String: String] {
        await RemoteDelete.oneByOne(files) { f in
            let o = try await self.call("/adrive/v1.0/openFile/recyclebin/trash", ["drive_id": f.meta["drive"] ?? "", "file_id": f.path])
            if let c = o.str("code"), !c.isEmpty { throw AppError.message("阿里云盘：\(o.str("message") ?? c)") }
        }
    }
}

// 百度 xpan filemanager delete：进回收站
extension BaiduProvider {
    var deleteKind: RemoteDelete { .trash("移入百度网盘回收站") }
    func deleteMany(_ files: [RemoteFile]) async -> [String: String] {
        do { try await refreshIfNeeded() } catch { return RemoteDelete.failAll(files, error.localizedDescription) }
        var fail: [String: String] = [:]
        for (n, c) in RemoteDelete.chunks(files, 100).enumerated() {
            if n > 0 { try? await Task.sleep(nanoseconds: 1_000_000_000) }
            let paths = c.map(\.path)
            let list = (try? JSONSerialization.data(withJSONObject: paths)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            let u = URL(string: "https://pan.baidu.com/rest/2.0/xpan/file?method=filemanager&opera=delete&access_token=\(source.token)")!
            do {
                let o = try await HTTP.json(HTTP.request(u, method: "POST", headers: ["User-Agent": Self.ua], form: ["async": "0", "filelist": list]))
                let errno = o.int("errno") ?? 0
                var byPath: [String: Int] = [:]
                for it in o.arr("info") { if let p = it.str("path") { byPath[p] = it.int("errno") ?? 0 } }
                for f in c {
                    let e = byPath[f.path] ?? errno
                    if e != 0 { fail[f.id] = "百度网盘错误 \(e)" }
                }
            } catch {
                for f in c { fail[f.id] = error.localizedDescription }
            }
        }
        return fail
    }
}

// 123 云盘网页接口 file/trash（与 OpenList 的 123 驱动相同）：进回收站
extension Pan123Provider {
    var deleteKind: RemoteDelete { .trash("移入 123 云盘回收站") }
    func deleteMany(_ files: [RemoteFile]) async -> [String: String] {
        var fail: [String: String] = [:]
        for (n, c0) in RemoteDelete.chunks(files, 100).enumerated() {
            if n > 0 { try? await Task.sleep(nanoseconds: 1_000_000_000) }
            // 1.23.235 文件补齐 123 真实的 Etag / S3KeyFlag，补不齐的这项报错、不带空 Etag 去删
            var c: [RemoteFile] = []
            for f0 in c0 {
                var f = f0
                if !f.isDir && f.meta["t123"] != "1" && ((f.meta["etag"] ?? "").isEmpty || (f.meta["s3"] ?? "").isEmpty) {
                    do { let ff = try await facts(f); f.meta["etag"] = ff.etag; f.meta["s3"] = ff.s3; if f.size <= 0 { f.size = ff.size } }
                    catch { if !error.localizedDescription.contains("文件夹") { fail[f.id] = error.localizedDescription; continue }; f.isDir = true }
                }
                if f.meta["t123"] == "1" { f.isDir = true }
                c.append(f)
            }
            if c.isEmpty { continue }
            let info: [[String: Any]] = c.map { f in
                ["FileId": Int64(f.id) ?? 0, "FileName": f.name, "Type": f.isDir ? 1 : 0, "Size": f.size,
                 "Etag": f.meta["etag"] ?? "", "S3KeyFlag": f.meta["s3"] ?? ""]
            }
            do { _ = try await request("/file/trash", method: "POST", json: ["driveId": 0, "operation": true, "fileTrashInfoList": info]) }
            catch { for f in c { fail[f.id] = error.localizedDescription } }
        }
        return fail
    }
}

// OneDrive：DELETE item = 进回收站
extension OneDriveProvider {
    var deleteKind: RemoteDelete { .trash("移入 OneDrive 回收站") }
    func deleteMany(_ files: [RemoteFile]) async -> [String: String] {
        await RemoteDelete.oneByOne(files) { f in
            _ = try await self.call { HTTP.request(URL(string: "\(Self.graph)/items/\(f.id)")!, method: "DELETE") }
        }
    }
}

// Dropbox：delete_v2 后可在网页「已删除的文件」里恢复（保留期看套餐）
extension DropboxProvider {
    var deleteKind: RemoteDelete { .trash("移到 Dropbox 已删除文件（可在网页恢复）") }
    func deleteMany(_ files: [RemoteFile]) async -> [String: String] {
        await RemoteDelete.oneByOne(files) { f in
            _ = try await self.call { HTTP.request(URL(string: Self.api + "/files/delete_v2")!, method: "POST", json: ["path": f.path]) }
        }
    }
}

// Box：DELETE file = 进回收站
extension BoxProvider {
    var deleteKind: RemoteDelete { .trash("移入 Box 回收站") }
    func deleteMany(_ files: [RemoteFile]) async -> [String: String] {
        await RemoteDelete.oneByOne(files) { f in
            _ = try await self.call { HTTP.request(URL(string: "\(Self.api)/files/\(f.id)")!, method: "DELETE") }
        }
    }
}

// Yandex：permanently=false = 进回收站
extension YandexProvider {
    var deleteKind: RemoteDelete { .trash("移入 Yandex 回收站") }
    func deleteMany(_ files: [RemoteFile]) async -> [String: String] {
        await RemoteDelete.oneByOne(files) { f in
            var c = URLComponents(string: Self.api + "/resources")!
            c.queryItems = [.init(name: "path", value: f.path), .init(name: "permanently", value: "false")]
            _ = try await self.call { HTTP.request(c.url!, method: "DELETE") }
        }
    }
}

// pCloud：deletefile = 进回收站
extension PCloudProvider {
    var deleteKind: RemoteDelete { .trash("移入 pCloud 回收站") }
    func deleteMany(_ files: [RemoteFile]) async -> [String: String] {
        await RemoteDelete.oneByOne(files) { f in _ = try await self.call("deletefile", ["fileid": f.id]) }
    }
}
