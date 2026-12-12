import Foundation
import CryptoKit

// MARK: - 多设备同步：账号型网盘（阿里云盘 / 百度网盘 / 123 云盘 / OneDrive / Dropbox / Box / pCloud / Yandex）
// Same hidden `.harkplayer` folder at the drive root. Every write is a new file "<base>.<ms>"; the newest wins and the
// older copies are deleted afterwards, so no drive here needs overwrite support and the name tells the age without a download.
// 夸克（电视版接口只读）、光鸭（没有可用的上传接口）、Emby/Jellyfin（媒体服务器）不在这里：它们只存本机。

protocol CloudSyncOps: AnyObject {
    var provider: SourceProvider { get }
    /// Stable account id: the same account on another device gives the same string.
    func accountId() async throws -> String
    /// Where the hidden folder lives (nil = the provider's root listing).
    func root() async throws -> RemoteFile?
    func makeFolder(in root: RemoteFile?) async throws
    func upload(_ name: String, _ data: Data, into dir: RemoteFile) async throws
    func delete(_ files: [RemoteFile]) async throws
}

enum CloudSync {
    static let kinds: Set<SourceKind> = [.aliyun, .baidu, .pan123, .onedrive, .dropbox, .box, .pcloud, .yandex]

    static func uidKey(_ s: MediaSource) -> String { "sync.uid." + s.id.uuidString }
    static func dirKey(_ s: MediaSource) -> String { "sync.cloudDir." + s.id.uuidString }
    static func cachedUID(_ s: MediaSource) -> String? {
        guard let u = UserDefaults.standard.string(forKey: uidKey(s)), !u.isEmpty else { return nil }
        return u
    }

    static func ops(_ s: MediaSource, _ p: SourceProvider) -> CloudSyncOps? {
        switch s.kind {
        case .aliyun: return (p as? AliyunProvider).map { AliyunSyncOps($0) }
        case .baidu: return (p as? BaiduProvider).map { BaiduSyncOps($0) }
        case .pan123: return (p as? Pan123Provider).map { Pan123SyncOps($0) }
        case .onedrive: return (p as? OneDriveProvider).map { OneDriveSyncOps($0) }
        case .dropbox: return (p as? DropboxProvider).map { DropboxSyncOps($0) }
        case .box: return (p as? BoxProvider).map { BoxSyncOps($0) }
        case .pcloud: return (p as? PCloudProvider).map { PCloudSyncOps($0) }
        case .yandex: return (p as? YandexProvider).map { YandexSyncOps($0) }
        default: return nil
        }
    }

    /// Account ids not known yet: one small request per drive, once (kept until the drive logs in again).
    @MainActor static func resolve() async {
        for s in SourceStore.shared.sources where kinds.contains(s.kind) && s.isLoggedIn && cachedUID(s) == nil {
            guard let o = ops(s, SourceStore.shared.provider(for: s)) else { continue }
            if let id = try? await o.accountId(), !id.isEmpty { UserDefaults.standard.set(id, forKey: uidKey(s)) }
        }
    }

    /// The drive logged in again (maybe another account): look the account and the folder up afresh.
    static func forget(_ s: MediaSource) {
        UserDefaults.standard.removeObject(forKey: uidKey(s))
        UserDefaults.standard.removeObject(forKey: dirKey(s))
    }

    static func md5(_ d: Data) -> String { Hash.hex(Insecure.MD5.hash(data: d)) }

    static func put(_ url: URL, _ data: Data, headers: [String: String] = [:], what: String) async throws {
        var r = URLRequest(url: url, timeoutInterval: 120)
        r.httpMethod = "PUT"
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = data
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw AppError.message("\(what)上传失败（HTTP \(code)）\(String(data: d.prefix(120), encoding: .utf8) ?? "")")
        }
    }
}

final class CloudSyncIO: SyncDriveIO {
    private let s: MediaSource
    private var cached: CloudSyncOps?
    init(_ s: MediaSource) { self.s = s }

    private func ops() async throws -> CloudSyncOps {
        if let c = cached { return c }
        let s = self.s
        guard let o = await MainActor.run(body: { CloudSync.ops(s, SourceStore.shared.provider(for: s)) }) else {
            throw AppError.message("\(s.kind.title) 不支持写入同步文件")
        }
        cached = o
        return o
    }

    private func find(_ o: CloudSyncOps, _ root: RemoteFile?) async throws -> RemoteFile? {
        try await o.provider.list(root).first { $0.isDir && $0.name == SyncDrive.folder }
    }

    private func folder(create: Bool, fresh: Bool = false) async throws -> RemoteFile? {
        let key = CloudSync.dirKey(s)
        if !fresh, let d = UserDefaults.standard.data(forKey: key), let f = try? JSONDecoder().decode(RemoteFile.self, from: d) { return f }
        let o = try await ops()
        let root = try await o.root()
        var f = try await find(o, root)
        if f == nil, create {
            var made: Error?
            do { try await o.makeFolder(in: root) } catch { made = error }      // "already there" also lands here
            f = try await find(o, root)
            if f == nil { throw made ?? (AppError.message("\(s.kind.title) 建立同步文件夹失败") as Error) }
        }
        if let f, let d = try? JSONEncoder().encode(f) { UserDefaults.standard.set(d, forKey: key) }
        return f
    }

    /// every stored copy of `base`, newest first
    private func versions(_ base: String, create: Bool) async throws -> (dir: RemoteFile?, list: [(f: RemoteFile, at: Date)]) {
        let o = try await ops()
        func parse(_ fs: [RemoteFile]) -> [(f: RemoteFile, at: Date)] {
            fs.compactMap { f -> (f: RemoteFile, at: Date)? in
                guard !f.isDir, f.name.hasPrefix(base + "."), let ms = Double(f.name.dropFirst(base.count + 1)) else { return nil }
                return (f, Date(timeIntervalSince1970: ms / 1000))
            }.sorted { $0.at > $1.at }
        }
        guard let dir = try await folder(create: create) else { return (nil, []) }
        do {
            return (dir, parse(try await o.provider.list(dir)))
        } catch {
            // the folder was deleted on the drive: look it up once more
            UserDefaults.standard.removeObject(forKey: CloudSync.dirKey(s))
            guard let again = try await folder(create: create, fresh: true) else { return (nil, []) }
            return (again, parse(try await o.provider.list(again)))
        }
    }

    func peek(_ base: String) async throws -> Date? {
        try await versions(base, create: false).list.first?.at ?? .distantPast
    }

    func read(_ base: String) async throws -> Data? {
        guard let v = try await versions(base, create: false).list.first else { return nil }
        return try await ops().provider.fetchData(v.f)
    }

    func write(_ base: String, _ data: Data, stamp: Date) async throws {
        let o = try await ops()
        let (dir, old) = try await versions(base, create: true)
        guard let dir else { throw AppError.message("\(s.kind.title) 没有同步文件夹") }
        try await o.upload("\(base).\(Int64(stamp.timeIntervalSince1970 * 1000))", data, into: dir)
        if !old.isEmpty { try? await o.delete(old.map(\.f)) }
    }
}

// MARK: 阿里云盘（开放平台；写入需要 file:all:write 授权，旧登录要重新扫码）

final class AliyunSyncOps: CloudSyncOps {
    let p: AliyunProvider
    var provider: SourceProvider { p }
    init(_ p: AliyunProvider) { self.p = p }
    private var driveId: String?

    private func info() async throws -> [String: Any] { try await p.call("/adrive/v1.0/user/getDriveInfo", [:]) }
    private func drive() async throws -> String {
        if let d = driveId { return d }
        let o = try await info()
        guard let d = o.str("backup_drive_id") ?? o.str("default_drive_id") else { throw AppError.message("阿里云盘：读取网盘信息失败") }
        driveId = d
        return d
    }
    private func needWrite(_ e: Error) -> Error {
        AppError.message("阿里云盘写入失败，请在文件源里重新扫码登录一次（需要写入权限）：\(e.localizedDescription)")
    }

    func accountId() async throws -> String { try await info().str("user_id") ?? "" }
    func root() async throws -> RemoteFile? {
        let d = try await drive()
        return RemoteFile(id: "\(d):root", name: "备份盘", path: "root", isDir: true, meta: ["drive": d])
    }
    func makeFolder(in root: RemoteFile?) async throws {
        do {
            _ = try await p.call("/adrive/v1.0/openFile/create", ["drive_id": try await drive(), "parent_file_id": "root",
                                                                   "name": SyncDrive.folder, "type": "folder", "check_name_mode": "refuse"])
        } catch { throw needWrite(error) }
    }
    func upload(_ name: String, _ data: Data, into dir: RemoteFile) async throws {
        let d: String
        if let m = dir.meta["drive"], !m.isEmpty { d = m } else { d = try await drive() }
        do {
            let o = try await p.call("/adrive/v1.0/openFile/create", ["drive_id": d, "parent_file_id": dir.path, "name": name, "type": "file",
                                                                       "check_name_mode": "auto_rename", "size": data.count,
                                                                       "part_info_list": [["part_number": 1]]])
            guard let fid = o.str("file_id"), let uid = o.str("upload_id"),
                  let us = o.arr("part_info_list").first?.str("upload_url"), let u = URL(string: us) else {
                throw AppError.message(o.str("message") ?? "创建上传失败")
            }
            try await CloudSync.put(u, data, headers: ["Content-Type": ""], what: "阿里云盘")
            _ = try await p.call("/adrive/v1.0/openFile/complete", ["drive_id": d, "file_id": fid, "upload_id": uid])
        } catch { throw needWrite(error) }
    }
    func delete(_ files: [RemoteFile]) async throws {
        let d = try await drive()
        for f in files {
            _ = try? await p.call("/adrive/v1.0/openFile/recyclebin/trash", ["drive_id": f.meta["drive"] ?? d, "file_id": f.path])
        }
    }
}

// MARK: 百度网盘（xpan 开放接口：precreate → superfile2 分片 → create，rtype=3 覆盖）

final class BaiduSyncOps: CloudSyncOps {
    let p: BaiduProvider
    var provider: SourceProvider { p }
    init(_ p: BaiduProvider) { self.p = p }
    private static let api = "https://pan.baidu.com/rest/2.0/xpan"
    private static let block = 4 * 1024 * 1024

    private func token() async throws -> String { try await p.refreshIfNeeded(); return p.source.token }
    private func post(_ method: String, _ form: [String: String], extra: String = "") async throws -> [String: Any] {
        let t = try await token()
        let u = URL(string: "\(Self.api)/file?method=\(method)\(extra)&access_token=\(t)")!
        let o = try await HTTP.json(HTTP.request(u, method: "POST", headers: ["User-Agent": BaiduProvider.ua], form: form))
        if let e = o.int("errno"), e != 0 { throw AppError.message("百度网盘错误 \(e)") }
        return o
    }

    func accountId() async throws -> String {
        let t = try await token()
        let o = try await HTTP.json(HTTP.request(URL(string: "\(Self.api)/nas?method=uinfo&access_token=\(t)")!, headers: ["User-Agent": BaiduProvider.ua]))
        return o.str("uk") ?? ""
    }
    func root() async throws -> RemoteFile? { nil }
    func makeFolder(in root: RemoteFile?) async throws {
        _ = try await post("create", ["path": "/" + SyncDrive.folder, "isdir": "1", "rtype": "0"])
    }
    func upload(_ name: String, _ data: Data, into dir: RemoteFile) async throws {
        let path = (dir.path.hasSuffix("/") ? dir.path : dir.path + "/") + name
        var chunks: [Data] = []
        var i = 0
        while i < data.count { chunks.append(data.subdata(in: i..<min(i + Self.block, data.count))); i += Self.block }
        if chunks.isEmpty { chunks = [Data()] }
        let md5s = chunks.map { CloudSync.md5($0) }
        let list = "[" + md5s.map { "\"\($0)\"" }.joined(separator: ",") + "]"
        let pre = try await post("precreate", ["path": path, "size": "\(data.count)", "isdir": "0", "autoinit": "1", "rtype": "3", "block_list": list])
        guard let upId = pre.str("uploadid") else { throw AppError.message("百度网盘：预上传失败") }
        let t = try await token()
        for (n, c) in chunks.enumerated() {
            var comps = URLComponents(string: "https://d.pcs.baidu.com/rest/2.0/pcs/superfile2")!
            comps.queryItems = [.init(name: "method", value: "upload"), .init(name: "access_token", value: t), .init(name: "type", value: "tmpfile"),
                                .init(name: "path", value: path), .init(name: "uploadid", value: upId), .init(name: "partseq", value: "\(n)")]
            let b = "----HarkSync\(UUID().uuidString)"
            var body = Data()
            body.append("--\(b)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
            body.append(c)
            body.append("\r\n--\(b)--\r\n".data(using: .utf8)!)
            var r = URLRequest(url: comps.url!, timeoutInterval: 120)
            r.httpMethod = "POST"
            r.setValue("multipart/form-data; boundary=\(b)", forHTTPHeaderField: "Content-Type")
            r.setValue(BaiduProvider.ua, forHTTPHeaderField: "User-Agent")
            r.httpBody = body
            let o = try await HTTP.json(r)
            if let e = o.int("error_code") ?? o.int("errno"), e != 0 { throw AppError.message("百度网盘上传分片失败（\(e)）") }
        }
        _ = try await post("create", ["path": path, "size": "\(data.count)", "isdir": "0", "rtype": "3", "uploadid": upId, "block_list": list])
    }
    func delete(_ files: [RemoteFile]) async throws {
        let list = "[" + files.map { "\"\($0.path)\"" }.joined(separator: ",") + "]"
        _ = try await post("filemanager", ["async": "0", "filelist": list], extra: "&opera=delete")
    }
}

// MARK: 123 云盘（网页接口，同 OpenList 123 驱动：upload_request → S3 预签名 PUT → upload_complete）

final class Pan123SyncOps: CloudSyncOps {
    let p: Pan123Provider
    var provider: SourceProvider { p }
    init(_ p: Pan123Provider) { self.p = p }

    func accountId() async throws -> String { try await p.request("/user/info").dict("data")?.str("UID") ?? "" }
    func root() async throws -> RemoteFile? { nil }
    func makeFolder(in root: RemoteFile?) async throws {
        _ = try await p.request("/file/upload_request", method: "POST", json: [
            "driveId": 0, "etag": "", "fileName": SyncDrive.folder, "parentFileId": 0, "size": 0, "type": 1,
            "duplicate": 1, "NotReuse": true, "event": "newCreateFolder", "operateType": 1])
    }
    func upload(_ name: String, _ data: Data, into dir: RemoteFile) async throws {
        let o = try await p.request("/file/upload_request", method: "POST", json: [
            "driveId": 0, "duplicate": 2, "etag": CloudSync.md5(data), "fileName": name,
            "parentFileId": Int64(dir.id) ?? 0, "size": data.count, "type": 0])
        let d = o.dict("data") ?? [:]
        if d.bool("Reuse") == true { return }                       // same content already on the server: done
        guard let key = d.str("Key"), !key.isEmpty, let fileId = d.int64("FileId") else { throw AppError.message("123 云盘：上传申请失败") }
        let a = try await p.request("/file/s3_upload_object/auth", method: "POST", json: [
            "bucket": d.str("Bucket") ?? "", "key": key, "partNumberEnd": 2, "partNumberStart": 1,
            "uploadId": d.str("UploadId") ?? "", "StorageNode": d.str("StorageNode") ?? ""])
        guard let us = a.dict("data")?.dict("presignedUrls")?.str("1"), let u = URL(string: us) else {
            throw AppError.message("123 云盘：拿不到上传地址")
        }
        try await CloudSync.put(u, data, what: "123 云盘")
        _ = try await p.request("/file/upload_complete/v2", method: "POST", json: [
            "fileId": fileId, "bucket": d.str("Bucket") ?? "", "key": key, "uploadId": d.str("UploadId") ?? "",
            "StorageNode": d.str("StorageNode") ?? "", "isMultipart": false, "fileSize": data.count])
    }
    func delete(_ files: [RemoteFile]) async throws {
        // 1.23.235 补齐 123 真实的 Etag / S3KeyFlag，补不齐就报错，不带空 Etag
        var list: [[String: Any]] = []
        for f in files {
            let ff = try await p.facts(f)
            list.append(["FileId": Int64(f.id) ?? 0, "FileName": f.name, "Etag": ff.etag, "S3KeyFlag": ff.s3, "Size": ff.size, "Type": 0])
        }
        _ = try await p.request("/file/trash", method: "POST", json: ["driveId": 0, "operation": true, "fileTrashInfoList": list])
    }
}

// MARK: OneDrive（Graph：小文件直接 PUT，大于 4 MB 用上传会话）

final class OneDriveSyncOps: CloudSyncOps {
    let p: OneDriveProvider
    var provider: SourceProvider { p }
    init(_ p: OneDriveProvider) { self.p = p }
    private var g: String { OneDriveProvider.graph }

    func accountId() async throws -> String { try await p.call { HTTP.request(URL(string: self.g)!) }.str("id") ?? "" }
    func root() async throws -> RemoteFile? { nil }
    func makeFolder(in root: RemoteFile?) async throws {
        _ = try await p.call { HTTP.request(URL(string: self.g + "/root/children")!, method: "POST",
                                            json: ["name": SyncDrive.folder, "folder": [String: Any](), "@microsoft.graph.conflictBehavior": "fail"]) }
    }
    func upload(_ name: String, _ data: Data, into dir: RemoteFile) async throws {
        let item = "\(g)/items/\(dir.id):/\(name.urlQueryEncoded)"
        if data.count <= 4_000_000 {
            _ = try await p.call { HTTP.request(URL(string: item + ":/content")!, method: "PUT",
                                                headers: ["Content-Type": "application/octet-stream"], body: data) }
            return
        }
        let s = try await p.call { HTTP.request(URL(string: item + ":/createUploadSession")!, method: "POST",
                                                json: ["item": ["@microsoft.graph.conflictBehavior": "replace"]]) }
        guard let us = s.str("uploadUrl"), let u = URL(string: us) else { throw AppError.message("OneDrive：建立上传会话失败") }
        let chunk = 327_680 * 32           // 10 MiB, a multiple of 320 KiB as Graph requires
        var i = 0
        while i < data.count {
            let end = min(i + chunk, data.count)
            try await CloudSync.put(u, data.subdata(in: i..<end), headers: ["Content-Range": "bytes \(i)-\(end - 1)/\(data.count)"], what: "OneDrive")
            i = end
        }
    }
    func delete(_ files: [RemoteFile]) async throws {
        for f in files { _ = try? await p.call { HTTP.request(URL(string: "\(self.g)/items/\(f.id)")!, method: "DELETE") } }
    }
}

// MARK: Dropbox

final class DropboxSyncOps: CloudSyncOps {
    let p: DropboxProvider
    var provider: SourceProvider { p }
    init(_ p: DropboxProvider) { self.p = p }
    private var api: String { DropboxProvider.api }

    func accountId() async throws -> String {
        try await p.call { HTTP.request(URL(string: self.api + "/users/get_current_account")!, method: "POST") }.str("account_id") ?? ""
    }
    func root() async throws -> RemoteFile? { nil }
    func makeFolder(in root: RemoteFile?) async throws {
        _ = try await p.call { HTTP.request(URL(string: self.api + "/files/create_folder_v2")!, method: "POST",
                                            json: ["path": "/" + SyncDrive.folder, "autorename": false]) }
    }
    func upload(_ name: String, _ data: Data, into dir: RemoteFile) async throws {
        let arg: [String: Any] = ["path": (dir.path.isEmpty ? "/" + SyncDrive.folder : dir.path) + "/" + name, "mode": "overwrite", "mute": true]
        let argStr = String(data: try JSONSerialization.data(withJSONObject: arg), encoding: .utf8) ?? "{}"
        _ = try await p.call { HTTP.request(URL(string: "https://content.dropboxapi.com/2/files/upload")!, method: "POST",
                                            headers: ["Dropbox-API-Arg": argStr, "Content-Type": "application/octet-stream"], body: data) }
    }
    func delete(_ files: [RemoteFile]) async throws {
        for f in files { _ = try? await p.call { HTTP.request(URL(string: self.api + "/files/delete_v2")!, method: "POST", json: ["path": f.path]) } }
    }
}

// MARK: Box

final class BoxSyncOps: CloudSyncOps {
    let p: BoxProvider
    var provider: SourceProvider { p }
    init(_ p: BoxProvider) { self.p = p }
    private var api: String { BoxProvider.api }

    func accountId() async throws -> String { try await p.call { HTTP.request(URL(string: self.api + "/users/me")!) }.str("id") ?? "" }
    func root() async throws -> RemoteFile? { nil }
    func makeFolder(in root: RemoteFile?) async throws {
        _ = try await p.call { HTTP.request(URL(string: self.api + "/folders")!, method: "POST",
                                            json: ["name": SyncDrive.folder, "parent": ["id": "0"]]) }
    }
    func upload(_ name: String, _ data: Data, into dir: RemoteFile) async throws {
        let b = "----HarkSync\(UUID().uuidString)"
        let attrs = "{\"name\":\"\(name)\",\"parent\":{\"id\":\"\(dir.id)\"}}"
        var body = Data()
        body.append("--\(b)\r\nContent-Disposition: form-data; name=\"attributes\"\r\n\r\n\(attrs)\r\n".data(using: .utf8)!)
        body.append("--\(b)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(b)--\r\n".data(using: .utf8)!)
        _ = try await p.call { HTTP.request(URL(string: "https://upload.box.com/api/2.0/files/content")!, method: "POST",
                                            headers: ["Content-Type": "multipart/form-data; boundary=\(b)"], body: body) }
    }
    func delete(_ files: [RemoteFile]) async throws {
        for f in files { _ = try? await p.call { HTTP.request(URL(string: "\(self.api)/files/\(f.id)")!, method: "DELETE") } }
    }
}

// MARK: pCloud

final class PCloudSyncOps: CloudSyncOps {
    let p: PCloudProvider
    var provider: SourceProvider { p }
    init(_ p: PCloudProvider) { self.p = p }

    func accountId() async throws -> String { try await p.call("userinfo", [:]).str("userid") ?? "" }
    func root() async throws -> RemoteFile? { nil }
    func makeFolder(in root: RemoteFile?) async throws {
        _ = try await p.call("createfolderifnotexists", ["folderid": "0", "name": SyncDrive.folder])
    }
    func upload(_ name: String, _ data: Data, into dir: RemoteFile) async throws {
        if p.source.token.isEmpty { _ = try await p.call("userinfo", [:]) }        // logs in
        var c = URLComponents(string: PCloudProvider.host(p.source) + "/uploadfile")!
        c.queryItems = [.init(name: "folderid", value: dir.id), .init(name: "filename", value: name), .init(name: "nopartial", value: "1"),
                        .init(name: "auth", value: p.source.token)]
        var r = URLRequest(url: c.url!, timeoutInterval: 120)
        r.httpMethod = "PUT"
        r.httpBody = data
        let o = try await HTTP.json(r)
        if let e = o.int("result"), e != 0 { throw AppError.message("pCloud 上传失败：\(o.str("error") ?? "错误 \(e)")") }
    }
    func delete(_ files: [RemoteFile]) async throws {
        for f in files { _ = try? await p.call("deletefile", ["fileid": f.id]) }
    }
}

// MARK: Yandex.Disk

final class YandexSyncOps: CloudSyncOps {
    let p: YandexProvider
    var provider: SourceProvider { p }
    init(_ p: YandexProvider) { self.p = p }
    private var api: String { YandexProvider.api }
    private func url(_ path: String, _ q: [String: String]) -> URL {
        var c = URLComponents(string: api + path)!
        c.queryItems = q.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url!
    }

    func accountId() async throws -> String { try await p.call { HTTP.request(URL(string: self.api)!) }.dict("user")?.str("uid") ?? "" }
    func root() async throws -> RemoteFile? { nil }
    func makeFolder(in root: RemoteFile?) async throws {
        let u = url("/resources", ["path": "disk:/" + SyncDrive.folder])
        _ = try await p.call { HTTP.request(u, method: "PUT") }
    }
    func upload(_ name: String, _ data: Data, into dir: RemoteFile) async throws {
        let u = url("/resources/upload", ["path": dir.path + "/" + name, "overwrite": "true"])
        let o = try await p.call { HTTP.request(u) }
        guard let h = o.str("href"), let hu = URL(string: h) else { throw AppError.message("Yandex：拿不到上传地址") }
        try await CloudSync.put(hu, data, what: "Yandex")
    }
    func delete(_ files: [RemoteFile]) async throws {
        for f in files {
            let u = url("/resources", ["path": f.path, "permanently": "true"])
            _ = try? await p.call { HTTP.request(u, method: "DELETE") }
        }
    }
}
