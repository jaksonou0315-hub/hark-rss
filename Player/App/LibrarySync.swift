import Foundation
import UIKit
import AMSMB2

// MARK: - 多设备片库同步
// Each writable drive (115 / WebDAV / CloudDrive2 / SMB) keeps a hidden `.harkplayer` folder at its root with
// that drive's own scrape results. Another device adding the same drive reads it instead of listing 115 again.
// Watch progress + marks live in one small file on the 主盘 only. Writes are coalesced and rate-limited.

struct DriveSnapshot: Codable {
    var v = 1
    var updatedAt: Date
    var device: String
    var sourceId: UUID                 // the writer's local id for this drive (file ids carry it; remapped on import)
    var folders: [LibraryFolder]
    var favFolders: [FavoriteFolder]
    var items: [LibraryItem]           // only this drive's files
    var dirs: [String: DirSnap]        // folder listings, so the next scan stays incremental
}

struct UserStateFile: Codable {
    struct Entry: Codable { var ms: Int; var total: Int; var at: Date }
    var v = 1
    var updatedAt: Date
    var device: String
    var resume: [String: Entry]        // "<drive identity>|<file id>"
    var marksAt: Date
    var fav: [String]
    var list: [String]
    var watched: [String]
    /// 音乐收藏 / 最近播放 / 歌单（1.22.92 起）
    var music: MusicUserState? = nil
}

/// One drive's hidden folder.
protocol SyncDriveIO: AnyObject {
    /// Time of the newest stored copy when the drive can tell without downloading it (nil = unknown, read it).
    func peek(_ base: String) async throws -> Date?
    func read(_ base: String) async throws -> Data?
    func write(_ base: String, _ data: Data, stamp: Date) async throws
}

enum SyncDrive {
    static let folder = ".harkplayer"

    /// Same drive on another device → same string (the local source UUIDs differ per device).
    static func identity(_ s: MediaSource) -> String? {
        switch s.kind {
        case .pan115:
            let uid = uid115(s)
            return uid.isEmpty ? nil : "115:" + uid
        case .webdav, .cd2:
            var h = s.host.trimmed.lowercased()
            while h.hasSuffix("/") { h.removeLast() }
            return h.isEmpty ? nil : "dav:\(h)|\(s.username)"
        case .smb:
            var h = s.host.trimmed.lowercased()
            if h.hasPrefix("smb://") { h = String(h.dropFirst(6)) }
            while h.hasSuffix("/") { h.removeLast() }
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

    static func io(_ s: MediaSource) -> SyncDriveIO? {
        guard identity(s) != nil, s.isLoggedIn else { return nil }
        switch s.kind {
        case .pan115: return Pan115SyncIO(s)
        case .webdav, .cd2:
            guard let p = Providers.make(s) as? WebDAVProvider else { return nil }
            return DAVSyncIO(p.source)          // CloudDrive2's host already normalized to …/dav
        case .smb: return SMBSyncIO(s)
        default: return CloudSync.kinds.contains(s.kind) ? CloudSyncIO(s) : nil
        }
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

// MARK: WebDAV / CloudDrive2

final class DAVSyncIO: SyncDriveIO {
    private let s: MediaSource
    init(_ s: MediaSource) { self.s = s }
    private var dirURL: URL? {
        var h = s.host.trimmed
        if !h.lowercased().hasPrefix("http") { h = "http://" + h }
        if !h.hasSuffix("/") { h += "/" }
        return URL(string: h)?.appendingPathComponent(SyncDrive.folder, isDirectory: true)
    }
    private func req(_ u: URL, _ method: String, body: Data? = nil) -> URLRequest {
        var r = URLRequest(url: u, timeoutInterval: 30)
        r.httpMethod = method
        if !s.username.isEmpty {
            r.setValue("Basic " + Data("\(s.username):\(s.password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        }
        r.httpBody = body
        return r
    }
    func peek(_ base: String) async throws -> Date? { nil }
    func read(_ base: String) async throws -> Data? {
        guard let d = dirURL else { return nil }
        let (data, resp) = try await URLSession.shared.data(for: req(d.appendingPathComponent(base), "GET"))
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { return nil }
        guard (200..<300).contains(code) else { throw AppError.message("WebDAV 读取同步文件失败（HTTP \(code)）") }
        return data
    }
    func write(_ base: String, _ data: Data, stamp: Date) async throws {
        guard let d = dirURL else { throw AppError.message("WebDAV 地址无效") }
        _ = try? await URLSession.shared.data(for: req(d, "MKCOL"))        // 405 = already there
        var r = req(d.appendingPathComponent(base), "PUT", body: data)
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw AppError.message("WebDAV 写入同步文件失败（HTTP \(code)），可能是只读") }
    }
}

// MARK: SMB (the share of the first library folder, else the first visible share)

final class SMBSyncIO: SyncDriveIO {
    private let s: MediaSource
    private var manager: SMB2Manager?
    init(_ s: MediaSource) { self.s = s }
    private func client() throws -> SMB2Manager {
        if let m = manager { return m }
        var h = s.host.trimmed
        if h.lowercased().hasPrefix("smb://") { h = String(h.dropFirst(6)) }
        while h.hasSuffix("/") { h.removeLast() }
        guard let url = URL(string: "smb://\(h)") else { throw AppError.message("SMB 地址无效") }
        let cred = URLCredential(user: s.username.isEmpty ? "guest" : s.username, password: s.password, persistence: .forSession)
        guard let m = SMB2Manager(url: url, domain: s.extra["domain"] ?? "", credential: cred) else { throw AppError.message("无法创建 SMB 连接") }
        manager = m
        return m
    }
    private func shares() async throws -> [String] {
        let m = try client()
        var out: [String] = []
        let first = await MainActor.run { () -> String? in
            LibraryStore.shared.folders.first { $0.sourceId == self.s.id && !$0.dir.path.isEmpty }
                .flatMap { $0.dir.path.split(separator: "/").first.map(String.init) }
        }
        if let first { out.append(first) }
        for sh in try await m.listShares() where !sh.name.hasSuffix("$") && !out.contains(sh.name) { out.append(sh.name) }
        return out
    }
    func peek(_ base: String) async throws -> Date? { nil }
    func read(_ base: String) async throws -> Data? {
        let m = try client()
        for sh in try await shares() {
            do {
                try await m.connectShare(name: sh)
                let d: Data = try await m.contents(atPath: SyncDrive.folder + "/" + base, range: Range<UInt64>?.none, progress: nil)
                try? await m.disconnectShare()
                return d
            } catch { try? await m.disconnectShare() }
        }
        return nil
    }
    func write(_ base: String, _ data: Data, stamp: Date) async throws {
        let m = try client()
        guard let sh = try await shares().first else { throw AppError.message("SMB 没有可写的共享") }
        try await m.connectShare(name: sh)
        defer { Task { try? await m.disconnectShare() } }
        try? await m.createDirectory(atPath: SyncDrive.folder)
        let path = SyncDrive.folder + "/" + base
        try? await m.removeItem(atPath: path)
        try await m.write(data: data, toPath: path, progress: nil)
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

// MARK: - Coordinator

@MainActor
final class LibrarySync: ObservableObject {
    static let shared = LibrarySync()
    static let libBase = "library-snapshot.json.z"
    static let userBase = "user-state.json.z"

    @Published var enabled: Bool = UserDefaults.standard.object(forKey: "sync.enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "sync.enabled") }
    }
    /// identity of the drive holding progress + marks ("" = automatic: first writable drive in the library)
    @Published var primaryChoice: String = UserDefaults.standard.string(forKey: "sync.primary") ?? "" {
        didSet { UserDefaults.standard.set(primaryChoice, forKey: "sync.primary") }
    }
    @Published private(set) var status: String = UserDefaults.standard.string(forKey: "sync.status") ?? ""

    private let d = UserDefaults.standard
    private var started = false
    private var libDirty = false
    private var userDirty = false
    private var running = false
    private var pulledThisRun = Set<UUID>()
    private let device: String = (UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString) + "|" + UIDevice.current.model

    private init() {
        NotificationCenter.default.addObserver(forName: .resumeChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LibrarySync.shared.userDirty = true }
        }
        NotificationCenter.default.addObserver(forName: .marksChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LibrarySync.shared.userDirty = true }
        }
    }

    // per-drive bookkeeping (keyed by identity)
    private func syncedAt(_ id: String) -> Date { (d.object(forKey: "sync.at." + id) as? Date) ?? .distantPast }
    private func syncedSig(_ id: String) -> UInt64? { (d.object(forKey: "sync.sig." + id) as? NSNumber)?.uint64Value }
    private func setSynced(_ id: String, at: Date, sig: UInt64?) {
        d.set(at, forKey: "sync.at." + id)
        if let sig { d.set(NSNumber(value: sig), forKey: "sync.sig." + id) }
    }
    private func lastWrite(_ key: String) -> Date { (d.object(forKey: "sync.w." + key) as? Date) ?? .distantPast }
    private func lastPull(_ id: String) -> Date { (d.object(forKey: "sync.p." + id) as? Date) ?? .distantPast }

    /// 115 风控: writes ≥ 10 min apart, checks ≥ 6 h apart; LAN / WebDAV: 3 min and every launch.
    /// 账号型网盘（阿里、百度、123、OneDrive…）：5 分钟写一次，10 分钟查一次。
    private func writeGap(_ s: MediaSource) -> TimeInterval { s.kind == .pan115 ? 600 : CloudSync.kinds.contains(s.kind) ? 300 : 180 }
    private func pullGap(_ s: MediaSource) -> TimeInterval { s.kind == .pan115 ? 6 * 3600 : CloudSync.kinds.contains(s.kind) ? 600 : 60 }

    var writableSources: [MediaSource] { SourceStore.shared.sources.filter { SyncDrive.identity($0) != nil && $0.isLoggedIn } }
    var primary: MediaSource? {
        let w = writableSources
        if !primaryChoice.isEmpty, let s = w.first(where: { SyncDrive.identity($0) == primaryChoice }) { return s }
        let inLib = Set(LibraryStore.shared.folders.map(\.sourceId))
        return w.first { inLib.contains($0.id) } ?? w.first
    }

    // MARK: 875E iCloud 门控
    // iCloud 文件夹同步开启且对应域开时，老网盘办法的对应部分停用防双写；
    // iCloud 未开启（或没选文件夹）时全部为 false，下面的老路径原样走。
    private var icloudOn875: Bool {
        // H3：只看 bookmark 会在文件夹被删/授权失效时把老同步也停掉、
        // 两边都不工作；连不上就恢复老网盘同步兜底并在设置页明说
        let ic = ICloudFolderSync874.shared
        return ic.enabled874 && ic.hasFolder874 && !ic.folderBroken874
    }
    /// H3 单开一域时另一半暂停的明说（设置页小字）
    var pausedNote875: String? {
        let ic = ICloudFolderSync874.shared
        guard ic.enabled874, ic.hasFolder874 else { return nil }
        if ic.folderBroken874 {
            return "iCloud 同步文件夹连不上，已暂时恢复网盘快照同步；重新选择文件夹后自动切回。"
        }
        var paused: [String] = []
        if marksViaICloud875 != musicRecentViaICloud875 {
            paused.append(marksViaICloud875 ? "音乐最近播放" : "音乐收藏与歌单")
        }
        if libViaICloud875 != resumeViaICloud875 {
            paused.append(libViaICloud875 ? "播放进度（网盘）" : "影视扫库（网盘）")
        }
        guard !paused.isEmpty else { return nil }
        return "只开了一部分 iCloud 同步内容：\(paused.joined(separator: "、"))暂时暂停同步，避免新旧两套互相覆盖；把对应内容也打开即可恢复。"
    }
    /// 影视扫库走 iCloud（ICSync875E）：网盘 library-snapshot 停写停读
    private var libViaICloud875: Bool {
        icloudOn875 && ICloudFolderSync874.shared.domainEnabled874(.library)
    }
    /// 播放进度走 iCloud progress 域：user-state 的 resume 停写停读
    private var resumeViaICloud875: Bool {
        icloudOn875 && ICloudFolderSync874.shared.domainEnabled874(.progress)
    }
    /// 影视收藏/待看/已看 + 音乐收藏/歌单走 iCloud favorites 域
    private var marksViaICloud875: Bool {
        icloudOn875 && ICloudFolderSync874.shared.domainEnabled874(.favorites)
    }
    /// 音乐最近播放走 iCloud manual 域
    private var musicRecentViaICloud875: Bool {
        icloudOn875 && ICloudFolderSync874.shared.domainEnabled874(.manual)
    }
    /// 音乐收藏/歌单与最近同在 MusicUserState 一个整表新者胜结构里，
    /// 任一走 iCloud 就整段停用老办法（写空字段会把没开 iCloud 的设备
    /// 整表冲掉）；两域都开走 iCloud、都关走网盘，单开一域时另一半
    /// 暂停同步但绝不写坏数据
    private var musicViaICloud875: Bool { marksViaICloud875 || musicRecentViaICloud875 }
    /// user-state 全部内容都已走 iCloud：整个文件停写停读
    private var userStateViaICloud875: Bool {
        resumeViaICloud875 && marksViaICloud875 && musicRecentViaICloud875
    }

    func noteLibraryChange() {
        libDirty = true
        // 875E：片库变化（含扫库落盘）防抖推 iCloud；扫描/匹配中途不推，
        // 扫完由 start875E 的 scanning 观察者补推
        if libViaICloud875 {
            ICloudFolderSync874.shared.start875E()
            let lib = LibraryStore.shared
            if !lib.scanning && !lib.matching {
                ICloudFolderSync874.shared.schedulePush874(delay: 5)
            }
        }
    }
    func noteMusicChange() { userDirty = true }

    private func setStatus(_ s: String) {
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"
        status = "\(f.string(from: Date()))  \(s)"
        d.set(status, forKey: "sync.status")
    }

    /// App launch: the library already on screen comes from disk; drive sync starts later, at low priority.
    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let me = LibrarySync.shared
                guard me.enabled, me.userDirty || me.libDirty else { return }
                let app = UIApplication.shared
                let bg = app.beginBackgroundTask(expirationHandler: nil)
                Task { @MainActor in
                    await me.pushDue(final: true)
                    app.endBackgroundTask(bg)
                }
            }
        }
        Task(priority: .background) { @MainActor in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            await self.pullAll(force: false)
            // first pass after launch: write any drive whose content differs from what it last got (signature check)
            self.libDirty = true; self.userDirty = true
            while true {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                await AppActivity.shared.waitUntilActive()
                await self.pushDue(final: false)
            }
        }
    }

    /// 设置 › 立即同步
    func syncNow() async {
        // 875E：走 iCloud 的部分一并立即同步，老办法只跑没被门控的部分
        if libViaICloud875 || resumeViaICloud875 || marksViaICloud875 || musicRecentViaICloud875 {
            await ICloudFolderSync874.shared.syncNow874()
        }
        await pullAll(force: true)
        libDirty = true; userDirty = true
        await pushDue(final: true, ignoreGap: true)
    }

    /// A drive was just added on this device: read its snapshot before anything lists it.
    func sourceAdded(_ s: MediaSource) {
        // 875E：扫库走 iCloud 时新源靠 iCloud 拉取对齐（海报墙免扫），
        // 不再读网盘快照；与老办法开关 enabled 无关
        // H4 换账号：新登录先忘旧 uid 再解析，iCloud 路径也一样
        if CloudSync.kinds.contains(s.kind) { CloudSync.forget(s) }
        if libViaICloud875 {
            Task(priority: .utility) { @MainActor in
                await CloudSync.resolve()
                ICloudFolderSync874.shared.schedulePush874(delay: 2)
            }
            return
        }
        guard enabled else { return }
        Task(priority: .utility) { @MainActor in
            await CloudSync.resolve()
            guard let cur = SourceStore.shared.source(s.id), SyncDrive.io(cur) != nil else { return }
            _ = await self.pull(cur, force: true)
        }
    }

    /// addFolder / addRoot ask first: when the drive's snapshot already holds this folder, no scan is needed.
    func covers(source s: MediaSource, dir: RemoteFile?) async -> Bool {
        if libViaICloud875 {
            // 先拉一轮 iCloud 应用别台扫库结果，已覆盖就免扫；没覆盖
            // 返回 false 走正常扫描（扫描结果随后经 iCloud 发布）
            await ICloudFolderSync874.shared.syncNow874()
        } else {
            guard enabled else { return false }
            await CloudSync.resolve()
            guard SyncDrive.io(s) != nil else { return false }
            if !pulledThisRun.contains(s.id) { _ = await pull(s, force: true) }
        }
        let lib = LibraryStore.shared
        let hasFiles = lib.items.contains { $0.files.contains { $0.sourceId == s.id } }
        guard hasFiles else { return false }
        return lib.folders.contains { f in
            f.sourceId == s.id && (dir.map { f.dir.id == $0.id } ?? (f.dir.meta["root"] == "1"))
                && ScanCenter.shared.db(s.id)[SnapshotDB.key(f.dir.meta["root"] == "1" ? nil : f.dir)] != nil
        }
    }

    private func pullAll(force: Bool) async {
        guard enabled else { return }
        await LibraryStore.shared.waitLoaded()
        await CloudSync.resolve()
        if !libViaICloud875 {
            for s in writableSources {
                _ = await pull(s, force: force)
            }
        }
        await pullUserState()
    }

    // MARK: library snapshot

    private func buildSnapshot(_ s: MediaSource, at: Date) -> DriveSnapshot {
        let lib = LibraryStore.shared
        let items: [LibraryItem] = lib.items.compactMap { it in
            let fs = it.files.filter { $0.sourceId == s.id }
            guard !fs.isEmpty else { return nil }
            var c = it; c.files = fs
            return c
        }
        return DriveSnapshot(updatedAt: at, device: device, sourceId: s.id,
                             folders: lib.folders.filter { $0.sourceId == s.id },
                             favFolders: FolderFavorites.shared.items.filter { $0.sourceId == s.id },
                             items: items, dirs: ScanCenter.shared.db(s.id).dirs)
    }
    /// content signature (time-independent), computed off the main thread
    private func signature(_ s: MediaSource) async -> UInt64? {
        let snap = buildSnapshot(s, at: Date(timeIntervalSince1970: 0))
        return await Task.detached(priority: .utility) { () -> UInt64? in
            guard let d = try? JSONEncoder().encode(snap) else { return nil }
            return SyncDrive.fnv(d)
        }.value
    }

    /// Returns true when the drive's snapshot replaced this device's copy.
    @discardableResult
    private func pull(_ s: MediaSource, force: Bool) async -> Bool {
        guard !libViaICloud875 else { return false }   // 875E 网盘快照停读
        guard let id = SyncDrive.identity(s), let io = SyncDrive.io(s) else { return false }
        pulledThisRun.insert(s.id)
        if !force, Date().timeIntervalSince(lastPull(id)) < pullGap(s) { return false }
        do {
            if let p = try await io.peek(Self.libBase), p <= syncedAt(id) {
                d.set(Date(), forKey: "sync.p." + id); return false
            }
            guard let data = try await io.read(Self.libBase) else { d.set(Date(), forKey: "sync.p." + id); return false }
            let snap = try await Task.detached(priority: .utility) { try SyncDrive.unpack(DriveSnapshot.self, data) }.value
            d.set(Date(), forKey: "sync.p." + id)
            guard snap.updatedAt > syncedAt(id) else { return false }
            let lib = LibraryStore.shared
            let mine = lib.items.contains { $0.files.contains { $0.sourceId == s.id } }
            if mine, snap.device != device {
                // this device has its own unsent changes too: the newer side wins
                let localSig = await signature(s)
                let localChanged = localSig != syncedSig(id)
                let localAt = (d.object(forKey: "sync.lc." + id) as? Date) ?? .distantPast
                if localChanged && localAt > snap.updatedAt { return false }
            } else if mine, snap.device == device {
                return false
            }
            // 1.23.202 V8：片库正在扫描 / 重建时不整表替换 items，等它结束再套用
            await lib.serialItemsOp { [weak self] in self?.apply(snap, to: s) }
            setSynced(id, at: snap.updatedAt, sig: await signature(s))
            setStatus("已从「\(s.name)」读取片库（\(snap.items.count) 个条目）")
            return true
        } catch {
            setStatus("读取「\(s.name)」同步文件失败：\(error.localizedDescription)")
            return false
        }
    }

    private func apply(_ snap: DriveSnapshot, to s: MediaSource) {
        let lib = LibraryStore.shared
        let old = snap.sourceId.uuidString, new = s.id.uuidString
        // folders: reuse a local one on the same remote dir, else add it under this device's source
        var fmap: [String: String] = [:]
        var folders = lib.folders
        for f in snap.folders {
            if let local = folders.first(where: { $0.sourceId == s.id && $0.dir.id == f.dir.id }) {
                fmap[f.id.uuidString] = local.id.uuidString
            } else {
                var nf = f
                nf.id = UUID(); nf.sourceId = s.id
                nf.title = f.dir.meta["root"] == "1" ? "\(s.name) · 全部" : "\(s.name) · \(f.dir.name)"
                folders.append(nf)
                fmap[f.id.uuidString] = nf.id.uuidString
            }
        }
        func remap(_ lf: LibraryFile) -> LibraryFile {
            var c = lf
            if c.id.hasPrefix(old) { c.id = new + c.id.dropFirst(old.count) }
            c.sourceId = s.id
            if let fo = c.file.meta["folder"], let m = fmap[fo] { c.file.meta["folder"] = m }
            return c
        }
        // drop this drive's files, then lay the snapshot's in
        var items: [LibraryItem] = lib.items.compactMap { it in
            var c = it
            c.files.removeAll { $0.sourceId == s.id }
            return c.files.isEmpty ? nil : c
        }
        var index = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        for ri in snap.items {
            let files = ri.files.map(remap)
            if let i = index[ri.id] {
                let have = Set(items[i].files.map(\.id))
                if items[i].tmdbId == nil && ri.tmdbId != nil {
                    var m = ri; m.files = items[i].files; items[i] = m
                }
                items[i].files += files.filter { !have.contains($0.id) }
            } else {
                var c = ri; c.files = files
                index[c.id] = items.count
                items.append(c)
            }
        }
        lib.folders = folders
        lib.items = items
        ScanCenter.shared.db(s.id).adopt(snap.dirs)
        FolderFavorites.shared.adoptSynced(snap.favFolders.map { var f = $0; f.sourceId = s.id; return f })
        lib.syncDidImport()
    }

    // MARK: user state (主盘 only)

    private func resumeIdentityMaps() -> (toId: [String: String], toLocal: [String: UUID]) {
        var toId: [String: String] = [:], toLocal: [String: UUID] = [:]
        for s in SourceStore.shared.sources {
            guard let i = SyncDrive.identity(s) else { continue }
            toId[s.id.uuidString] = i
            if toLocal[i] == nil { toLocal[i] = s.id }
        }
        return (toId, toLocal)
    }
    /// "<uuid>:<file id>" ↔ "<identity>|<file id>"; item ids ("movie:…", "tv:…") pass through
    private func outKey(_ k: String, _ m: [String: String]) -> String? {
        guard k.count > 37, k[k.index(k.startIndex, offsetBy: 36)] == ":", UUID(uuidString: String(k.prefix(36))) != nil else { return k }
        guard let i = m[String(k.prefix(36))] else { return nil }
        return i + "|" + k.dropFirst(37)
    }
    /// a music track id only syncs when its drive has an identity (not Emby / Jellyfin / share links)
    private func musicOut(_ k: String, _ m: [String: String]) -> String? {
        guard let o = outKey(k, m), o != k else { return nil }
        return o
    }
    private func inKey(_ k: String, _ m: [String: UUID]) -> String? {
        guard let bar = k.firstIndex(of: "|"), k.hasPrefix("115:") || k.hasPrefix("dav:") || k.hasPrefix("smb:") || k.hasPrefix("cloud:") else { return k }
        // identities contain "|" themselves (dav:host|user) → split on the last one that leaves a known identity
        var cut = k.endIndex
        while let r = k[..<cut].lastIndex(of: "|"), r >= bar {
            if let u = m[String(k[..<r])] { return u.uuidString + ":" + k[k.index(after: r)...] }
            cut = r
        }
        return nil
    }

    private func localUserState() -> UserStateFile {
        let maps = resumeIdentityMaps()
        var out: [String: UserStateFile.Entry] = [:]
        if !resumeViaICloud875 {
            let snap = Resume.snapshot()
            for (k, ms) in snap.ms {
                guard let at = snap.at[k], let ok = outKey(k, maps.toId) else { continue }
                out[ok] = .init(ms: ms, total: snap.totals[k] ?? 0, at: at)
            }
        }
        let marks = ItemMarks.shared
        // 875E：走 iCloud 的部分写空 + marksAt 置 distantPast。空 resume
        // 按条合并无害；marksAt 不置空的话没开 iCloud 的设备会拿空收藏
        // 整表覆盖（mergeUserState 只认 marksAt 新旧）
        return UserStateFile(updatedAt: Date(), device: device, resume: out,
                             marksAt: marksViaICloud875 ? .distantPast
                                 : ((d.object(forKey: "sync.marksAt") as? Date) ?? .distantPast),
                             fav: marksViaICloud875 ? [] : Array(marks.favorites).sorted(),
                             list: marksViaICloud875 ? [] : Array(marks.watchlist).sorted(),
                             watched: marksViaICloud875 ? []
                                 : marks.watched.compactMap { outKey($0, maps.toId) }.sorted(),
                             music: musicViaICloud875 ? nil
                                 : MusicUserData.shared.exportState { self.musicOut($0, maps.toId) })
    }

    private func pullUserState() async {
        guard !userStateViaICloud875 else { return }   // 875E 全走 iCloud，停读
        guard let p = primary, let io = SyncDrive.io(p), let pid = SyncDrive.identity(p) else { return }
        let key = "user:" + pid
        if p.kind == .pan115, Date().timeIntervalSince(lastPull(key)) < pullGap(p) { return }
        do {
            if let at = try await io.peek(Self.userBase), at <= syncedAt(key) { d.set(Date(), forKey: "sync.p." + key); return }
            guard let data = try await io.read(Self.userBase) else { d.set(Date(), forKey: "sync.p." + key); return }
            let remote = try SyncDrive.unpack(UserStateFile.self, data)
            d.set(Date(), forKey: "sync.p." + key)
            mergeUserState(remote)
            setSynced(key, at: remote.updatedAt, sig: nil)
        } catch {
            setStatus("读取播放进度失败：\(error.localizedDescription)")
        }
    }

    /// progress: per file, the newer one wins; marks: the newer set wins as a whole
    private func mergeUserState(_ r: UserStateFile) {
        let maps = resumeIdentityMaps()
        let local = Resume.snapshot()
        var changed = false
        for (k, e) in resumeViaICloud875 ? [:] : r.resume {
            guard let lk = inKey(k, maps.toLocal) else { continue }
            if let la = local.at[lk], la >= e.at { continue }
            d.set(e.ms, forKey: "resume." + lk)
            if e.total > 0 { d.set(e.total, forKey: "resume.total." + lk) }
            d.set(e.at, forKey: "resume.at." + lk)
            changed = true
        }
        let localMarks = (d.object(forKey: "sync.marksAt") as? Date) ?? .distantPast
        if !marksViaICloud875, r.marksAt > localMarks {
            let m = ItemMarks.shared
            m.syncing = true
            m.favorites = Set(r.fav)
            m.watchlist = Set(r.list)
            m.watched = Set(r.watched.compactMap { inKey($0, maps.toLocal) })
            m.syncing = false
            d.set(r.marksAt, forKey: "sync.marksAt")
        }
        if let m = r.music, !musicViaICloud875 {
            MusicUserData.shared.importState(m, { self.inKey($0, maps.toLocal) }, { self.musicOut($0, maps.toId) })
        }
        if changed {
            NotificationCenter.default.post(name: .resumeChanged, object: nil)
            userDirty = false          // that post was ours
        }
    }

    // MARK: writing (coalesced, rate-limited)

    private func pushDue(final: Bool, ignoreGap: Bool = false) async {
        guard enabled, !running, LibraryStore.shared.loaded else { return }
        let lib = LibraryStore.shared
        // never in the middle of a scan / scrape: the snapshot would be half done and rewritten minutes later
        if !final && (lib.scanning || lib.matching) { return }
        running = true
        defer { running = false }
        await CloudSync.resolve()
        if libViaICloud875 { libDirty = false }   // 875E 网盘快照停写
        if libDirty {
            libDirty = false
            for s in writableSources where lib.folders.contains(where: { $0.sourceId == s.id }) {
                guard let id = SyncDrive.identity(s), let io = SyncDrive.io(s) else { continue }
                guard let sig = await signature(s), sig != syncedSig(id) else { continue }
                if d.object(forKey: "sync.lc." + id) == nil || (d.object(forKey: "sync.lc." + id) as? Date ?? .distantPast) < syncedAt(id) {
                    d.set(Date(), forKey: "sync.lc." + id)      // first moment this device diverged
                }
                if !ignoreGap, Date().timeIntervalSince(lastWrite(id)) < writeGap(s) { libDirty = true; continue }
                // another device wrote since we last synced: newer side wins (115 checks the file name, no download)
                if await pull(s, force: true) { continue }
                let at = Date()
                let snap = buildSnapshot(s, at: at)
                do {
                    let data = try await Task.detached(priority: .utility) { try SyncDrive.pack(snap) }.value
                    d.set(Date(), forKey: "sync.w." + id)
                    try await io.write(Self.libBase, data, stamp: at)
                    setSynced(id, at: at, sig: sig)
                    setStatus("片库已写入「\(s.name)」（\(snap.items.count) 个条目）")
                } catch {
                    setStatus("「\(s.name)」写不进同步文件，片库只存本机：\(error.localizedDescription)")
                }
            }
        }
        if userStateViaICloud875 { userDirty = false }   // 875E 全走 iCloud，停写
        if userDirty, let p = primary, let pid = SyncDrive.identity(p), let io = SyncDrive.io(p) {
            let key = "user:" + pid
            if ignoreGap || Date().timeIntervalSince(lastWrite(key)) >= writeGap(p) {
                userDirty = false
                var st = localUserState()
                let sigData = (try? JSONEncoder().encode(UserStateFile(updatedAt: .distantPast, device: "", resume: st.resume, marksAt: st.marksAt,
                                                                       fav: st.fav, list: st.list, watched: st.watched,
                                                                       music: st.music.map { MusicUserState(updatedAt: $0.updatedAt, favorites: [], recent: [], playlists: []) }))) ?? Data()
                let sig = SyncDrive.fnv(sigData)
                if sig != syncedSig(key) {
                    do {
                        // fold in what other devices wrote since, then write the union
                        let peeked: Date? = (try? await io.peek(Self.userBase)) ?? nil
                        if peeked.map({ $0 > syncedAt(key) }) ?? true,
                           let rd = try? await io.read(Self.userBase), let r = try? SyncDrive.unpack(UserStateFile.self, rd), r.updatedAt > syncedAt(key) {
                            mergeUserState(r)
                            st = localUserState()
                        }
                        st.updatedAt = Date()
                        let data = try SyncDrive.pack(st)
                        d.set(Date(), forKey: "sync.w." + key)
                        try await io.write(Self.userBase, data, stamp: st.updatedAt)
                        setSynced(key, at: st.updatedAt, sig: sig)
                    } catch {
                        setStatus("播放进度写不进「\(p.name)」，只存本机：\(error.localizedDescription)")
                    }
                }
            }
        }
    }
}
