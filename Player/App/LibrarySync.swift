import Foundation
import UIKit

// MARK: - 880 旧网盘快照同步已删
// 本文件只剩多设备同步（FolderSync）复用的 SyncDrive 身份/打包工具与 DriveSave 用的 115 上传。

/// One drive's hidden folder.
protocol SyncDriveIO: AnyObject {
    /// Time of the newest stored copy when the drive can tell without downloading it (nil = unknown, read it).
    func peek(_ base: String) async throws -> Date?
    func read(_ base: String) async throws -> Data?
    func write(_ base: String, _ data: Data, stamp: Date) async throws
}

enum SyncDrive {
    static let folder = ".harkplayer"

    /// 895 Critical3：身份键会进同步条目 ID 与同步文件，host 里内嵌的
    /// user:pass@、签名/令牌 query、fragment、路径令牌段必须先剥掉，
    /// 否则密码/令牌明文落进别台设备与 iCloud 文件夹。无秘密的 host
    /// 保持原样（不重序列化），已发布的身份键不漂移。
    static func sanitizedHostForIdentity(_ raw: String) -> String {
        var h = raw.trimmed.lowercased()
        // fragment 不进身份
        if let hash = h.firstIndex(of: "#") { h = String(h[..<hash]) }
        // query：只留非秘密参数（原顺序），秘密参数整段丢弃
        if let q = h.firstIndex(of: "?") {
            let head = String(h[..<q])
            let query = String(h[h.index(after: q)...])
            let kept = query.split(separator: "&", omittingEmptySubsequences: true)
                .map(String.init)
                .filter { pair in
                    let name = pair.split(separator: "=", maxSplits: 1)
                        .first.map(String.init) ?? pair
                    return !isSecretQueryName(name)
                }
            h = kept.isEmpty ? head : head + "?" + kept.joined(separator: "&")
        }
        // userinfo：authority 段（scheme:// 之后、首个 / 之前；无 scheme
        // 时为首个 / 之前）里的 user:pass@ 整段剥掉
        let authorityStart: String.Index
        if let scheme = h.range(of: "://") {
            authorityStart = scheme.upperBound
        } else {
            authorityStart = h.startIndex
        }
        let authorityEnd = h[authorityStart...].firstIndex(of: "/") ?? h.endIndex
        if let at = h[authorityStart..<authorityEnd].lastIndex(of: "@") {
            h = String(h[..<authorityStart]) + String(h[h.index(after: at)...])
        }
        // 路径令牌段：/token/<值>/、/auth/<值> 等命名段的值脱敏，
        // JWT 形态的段整段脱敏（与 FSyncDomains890C.cleanURL890 同口径）
        h = scrubPathTokens(h)
        while h.hasSuffix("/") { h.removeLast() }
        return h
    }

    /// query 参数名是否秘密类：按 -/_ 切词判组件，避免 author 误伤 auth
    static func isSecretQueryName(_ rawName: String) -> Bool {
        let name = rawName.lowercased()
            .removingPercentEncoding ?? rawName.lowercased()
        let exact: Set<String> = ["api_key", "apikey", "api-key", "x-api-key",
            "token", "access_token", "access-token", "accesstoken",
            "refresh_token", "refresh-token", "refreshtoken", "id_token",
            "x-emby-token", "x-mediabrowser-token", "auth", "auth_token",
            "authtoken", "authentication", "authorization", "bearer", "jwt",
            "signature", "sign", "x-amz-signature", "x-amz-credential",
            "x-amz-security-token", "x-goog-signature", "ossaccesskeyid",
            "key", "secret", "secret_key", "secretkey", "client_secret",
            "clientsecret", "private_key", "password", "passwd", "pass",
            "pwd", "cookie", "set-cookie", "pickcode", "pc", "session",
            "session_id", "sessionid", "sid", "credential", "credentials",
            "security-token", "otp", "totp", "auth_code", "verification_code"]
        if exact.contains(name) { return true }
        let parts = name.split(whereSeparator: { $0 == "-" || $0 == "_" })
            .map(String.init)
        let secretParts: Set<String> = ["token", "secret", "password",
            "passwd", "pwd", "credential", "credentials", "signature",
            "cookie", "auth", "session", "jwt", "bearer"]
        return parts.contains { secretParts.contains($0) }
    }

    /// 路径里的命名令牌段与 JWT 段脱敏（只动值，保留路径结构）
    static func scrubPathTokens(_ raw: String) -> String {
        guard raw.contains("/") else { return raw }
        let names: Set<String> = ["token", "access_token", "refresh_token",
            "auth", "api_key", "apikey", "password", "passwd", "pass",
            "pwd", "secret", "session", "sid", "key", "sign", "signature",
            "credential", "cookie", "jwt", "bearer"]
        var segments = raw.split(separator: "/", omittingEmptySubsequences: false)
            .map(String.init)
        var changed = false
        for i in segments.indices {
            let seg = segments[i]
            let lower = seg.lowercased()
            if names.contains(lower), i + 1 < segments.count,
               !segments[i + 1].isEmpty {
                segments[i + 1] = "redacted"
                changed = true
            } else if let eq = seg.firstIndex(of: "="),
                      names.contains(String(seg[..<eq]).lowercased()) {
                segments[i] = String(seg[...eq]) + "redacted"
                changed = true
            } else if lower.hasPrefix("eyj"), seg.filter({ $0 == "." }).count == 2 {
                segments[i] = "redacted"
                changed = true
            }
        }
        return changed ? segments.joined(separator: "/") : raw
    }

    /// Same drive on another device → same string (the local source UUIDs differ per device).
    /// 895：host 先经 sanitizedHostForIdentity 脱敏，身份键不含密码/令牌。
    static func identity(_ s: MediaSource) -> String? {
        switch s.kind {
        case .pan115:
            let uid = uid115(s)
            return uid.isEmpty ? nil : "115:" + uid
        case .webdav, .cd2:
            let h = sanitizedHostForIdentity(s.host)
            return h.isEmpty ? nil : "dav:\(h)|\(s.username)"
        case .smb:
            var raw = s.host.trimmed
            if raw.lowercased().hasPrefix("smb://") { raw = String(raw.dropFirst(6)) }
            let h = sanitizedHostForIdentity(raw)
            return h.isEmpty ? nil : "smb:\(h)|\(s.username)"
        default:
            // 账号型网盘：账号 id 查到之后才有身份（CloudSync.resolve）
            if CloudSync.kinds.contains(s.kind), let u = CloudSync.cachedUID(s) { return "cloud:\(s.kind.rawValue):\(u)" }
            return nil      // 分享链接、媒体服务器、夸克（只读接口）、光鸭：只用本机缓存
        }
    }

    /// numeric prefix of the `UID=123456_A1_…` cookie
    static func uid115(_ s: MediaSource) -> String {
        let c = s.extra["cookie"] ?? ""
        guard let r = c.range(of: "UID=") else { return "" }
        return String(c[r.upperBound...].prefix { $0.isNumber })
    }

    static func pack<T: Encodable>(_ v: T) throws -> Data {
        let d = try JSONEncoder().encode(v)
        return try (d as NSData).compressed(using: .zlib) as Data
    }
    static func unpack<T: Decodable>(_ t: T.Type, _ d: Data) throws -> T {
        let raw = (try? (d as NSData).decompressed(using: .zlib) as Data) ?? d
        return try JSONDecoder().decode(t, from: raw)
    }
    static func fnv(_ d: Data) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in d { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return h
    }
}

// MARK: 115 (cookie web API; versions are named "<base>.<ms>", newest wins, older ones deleted)

final class Pan115SyncIO: SyncDriveIO {
    private let s: MediaSource
    init(_ s: MediaSource) { self.s = s }
    private var headers: [String: String] { ["Cookie": s.extra["cookie"] ?? "", "User-Agent": Pan115Provider.ua, "Referer": "https://115.com/"] }
    private var cidKey: String { "sync.115cid." + SyncDrive.uid115(s) }

    private func folderCid(create: Bool) async throws -> String? {
        if let c = UserDefaults.standard.string(forKey: cidKey), !c.isEmpty, c != "0" { return c }
        var comps = URLComponents(string: "https://webapi.115.com/files/getid")!
        comps.queryItems = [URLQueryItem(name: "path", value: "/" + SyncDrive.folder)]
        let o = try await HTTP.json(HTTP.request(comps.url!, headers: headers))
        if let id = o.str("id"), !id.isEmpty, id != "0" { UserDefaults.standard.set(id, forKey: cidKey); return id }
        guard create else { return nil }
        let r = HTTP.request(URL(string: "https://webapi.115.com/files/add")!, method: "POST", headers: headers,
                             form: ["pid": "0", "cname": SyncDrive.folder])
        let a = try await HTTP.json(r)
        guard let id = a.str("cid") ?? a.str("file_id"), !id.isEmpty else {
            throw AppError.message("115 建立同步文件夹失败：" + (a.str("error") ?? a.str("errmsg") ?? "未知错误"))
        }
        UserDefaults.standard.set(id, forKey: cidKey)
        return id
    }
    /// (fid, pickcode, stamp) of every stored version of `base`, newest first
    private func versions(_ base: String, cid: String) async throws -> [(fid: String, pc: String, at: Date)] {
        let u = URL(string: "https://webapi.115.com/files?aid=1&cid=\(cid)&o=file_name&asc=1&offset=0&show_dir=0&limit=200&format=json")!
        let o = try await HTTP.json(HTTP.request(u, headers: headers))
        if let st = o["state"] as? Bool, !st {
            // the folder was deleted on the drive: forget its id
            UserDefaults.standard.removeObject(forKey: cidKey)
            return []
        }
        var out: [(String, String, Date)] = []
        for it in o.arr("data") {
            guard let n = it.str("n"), n.hasPrefix(base + "."), let ms = Double(n.dropFirst(base.count + 1)) else { continue }
            out.append((it.str("fid") ?? "", it.str("pc") ?? "", Date(timeIntervalSince1970: ms / 1000)))
        }
        return out.sorted { $0.2 > $1.2 }.map { (fid: $0.0, pc: $0.1, at: $0.2) }
    }
    func peek(_ base: String) async throws -> Date? {
        guard let cid = try await folderCid(create: false) else { return .distantPast }
        return try await versions(base, cid: cid).first?.at ?? .distantPast
    }
    func read(_ base: String) async throws -> Data? {
        guard let cid = try await folderCid(create: false), let v = try await versions(base, cid: cid).first, !v.pc.isEmpty else { return nil }
        var f = RemoteFile(id: v.fid, name: base, path: v.fid, isDir: false)
        f.meta["pickcode"] = v.pc
        return try await Pan115Provider(s).fetchData(f)
    }
    /// one small file into folder `cid` (also used by 1.23.230 字幕 / 歌词存回网盘)
    static func upload(_ s: MediaSource, name: String, _ data: Data, cid: String) async throws {
        let headers: [String: String] = ["Cookie": s.extra["cookie"] ?? "", "User-Agent": Pan115Provider.ua, "Referer": "https://115.com/"]
        let uid = SyncDrive.uid115(s)
        let ini = try await HTTP.json(HTTP.request(URL(string: "https://uplb.115.com/3.0/sampleinitupload.php")!, method: "POST", headers: headers,
                                                   form: ["userid": uid, "filename": name, "filesize": "\(data.count)", "target": "U_1_\(cid)"]))
        guard let host = ini.str("host"), let hostURL = URL(string: host), let object = ini.str("object") else {
            throw AppError.message("115 上传初始化失败：" + (ini.str("errmsg") ?? ini.str("error") ?? "未知错误"))
        }
        let b = "----HarkSync\(UUID().uuidString)"
        var body = Data()
        func field(_ k: String, _ v: String) {
            body.append("--\(b)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".data(using: .utf8)!)
        }
        field("name", name)
        field("key", object)
        field("policy", ini.str("policy") ?? "")
        field("OSSAccessKeyId", ini.str("accessid") ?? "")
        field("success_action_status", "200")
        field("callback", ini.str("callback") ?? "")      // already base64: pass through as is
        field("signature", ini.str("signature") ?? "")
        body.append("--\(b)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(b)--\r\n".data(using: .utf8)!)
        var r = URLRequest(url: hostURL, timeoutInterval: 120)
        r.httpMethod = "POST"
        r.setValue("multipart/form-data; boundary=\(b)", forHTTPHeaderField: "Content-Type")
        r.setValue(Pan115Provider.ua, forHTTPHeaderField: "User-Agent")
        r.httpBody = body
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        guard (200..<300).contains(code), (o?["state"] as? Bool) != false else {
            throw AppError.message("115 上传同步文件失败（HTTP \(code)\((o?["message"] as? String).map { "，" + $0 } ?? "")）")
        }
    }
    func write(_ base: String, _ data: Data, stamp: Date) async throws {
        guard let cid = try await folderCid(create: true) else { throw AppError.message("115 没有同步文件夹") }
        let old = (try? await versions(base, cid: cid)) ?? []
        let name = "\(base).\(Int64(stamp.timeIntervalSince1970 * 1000))"
        try await Self.upload(s, name: name, data, cid: cid)
        // keep only the new copy
        let stale = old.map { $0.fid }.filter { !$0.isEmpty }
        if !stale.isEmpty {
            var form: [String: String] = ["pid": cid]
            for (i, f) in stale.enumerated() { form["fid[\(i)]"] = f }
            _ = try? await HTTP.json(HTTP.request(URL(string: "https://webapi.115.com/rb/delete")!, method: "POST", headers: headers, form: form))
        }
    }
}
