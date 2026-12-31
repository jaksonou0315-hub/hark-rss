import Foundation
import AMSMB2

protocol SourceProvider: AnyObject {
    var source: MediaSource { get }
    /// nil = root
    func list(_ dir: RemoteFile?) async throws -> [RemoteFile]
    func playable(_ file: RemoteFile) async throws -> PlayableMedia
    /// Raw bytes of a small file (subtitles).
    func fetchData(_ file: RemoteFile) async throws -> Data
    /// Delete a file on the drive (详情页长按版本 › 删除).
    func deleteRemote(_ file: RemoteFile) async throws
    /// 音乐多选删除用：这个源删文件是进回收站、永久删除，还是不支持
    var deleteKind: RemoteDelete { get }
    /// 批量删除，返回失败的 文件 id → 原因（空 = 全部成功）
    func deleteMany(_ files: [RemoteFile]) async -> [String: String]
}

extension SourceProvider {
    func deleteRemote(_ file: RemoteFile) async throws { throw AppError.message("这个文件源暂不支持在 App 里删除文件") }
    var deleteKind: RemoteDelete { .unsupported }
    /// 默认：逐个调 deleteRemote
    func deleteMany(_ files: [RemoteFile]) async -> [String: String] {
        if deleteKind == .unsupported { return RemoteDelete.failAll(files, "这个文件源暂不支持在 App 里删除文件") }
        var fail: [String: String] = [:]
        for f in files {
            do { try await deleteRemote(f) } catch { fail[f.id] = error.localizedDescription }
        }
        return fail
    }
    func fetchData(_ file: RemoteFile) async throws -> Data {
        let p = try await playable(file)
        if p.url.isFileURL { return try Data(contentsOf: p.url) }
        var r = URLRequest(url: p.url)
        for (k, v) in p.headers { r.setValue(v, forHTTPHeaderField: k) }
        let (d, _) = try await HTTP.data(r)
        return d
    }
    func resumeKey(_ f: RemoteFile) -> String { source.id.uuidString + ":" + f.id }
}

enum Providers {
    static func make(_ s: MediaSource) -> SourceProvider {
        switch s.kind {
        case .local: return LocalProvider(s)
        case .smb: return SMBProvider(s)
        case .webdav: return WebDAVProvider(s)
        case .cd2:
            // CloudDrive2: WebDAV at http://host:19798/dav; root lists every mounted cloud drive.
            var c = s
            var h = c.host.trimmed
            if !h.lowercased().hasPrefix("http") { h = "http://" + h }
            if var u = URLComponents(string: h) {
                if u.port == nil { u.port = 19798 }
                if u.path.isEmpty || u.path == "/" { u.path = "/dav" }
                h = u.string ?? h
            }
            c.host = h
            return WebDAVProvider(c)
        case .emby, .jellyfin: return EmbyProvider(s)
        case .aliyun: return AliyunProvider(s)
        case .pan115: return Pan115Provider(s)
        case .baidu: return BaiduProvider(s)
        case .quark: return QuarkTVProvider(s)
        case .guangya: return GuangyaProvider(s)
        case .pan123: return Pan123Provider(s)
        case .onedrive: return OneDriveProvider(s)
        case .dropbox: return DropboxProvider(s)
        case .box: return BoxProvider(s)
        case .pcloud: return PCloudProvider(s)
        case .yandex: return YandexProvider(s)
        }
    }

    static func sortFiles(_ a: [RemoteFile]) -> [RemoteFile] {
        a.sorted {
            if $0.isDir != $1.isDir { return $0.isDir }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

// MARK: - Local (Documents, filled via Files app / iTunes sharing)

final class LocalProvider: SourceProvider {
    let source: MediaSource
    init(_ s: MediaSource) { source = s }
    private var root: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    func list(_ dir: RemoteFile?) async throws -> [RemoteFile] {
        let url = dir.map { root.appendingPathComponent($0.path) } ?? root
        let items = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey], options: [.skipsHiddenFiles])
        let base = dir?.path ?? ""
        return Providers.sortFiles(items.map { u in
            let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let p = base + "/" + u.lastPathComponent
            var f = RemoteFile(id: p, name: u.lastPathComponent, path: p, isDir: v?.isDirectory ?? false, size: Int64(v?.fileSize ?? 0))
            // 1.23.66：音乐增量扫描用的修改时间
            if let m = v?.contentModificationDate { f.meta["mtime"] = String(Int(m.timeIntervalSince1970)) }
            return f
        })
    }
    func playable(_ file: RemoteFile) async throws -> PlayableMedia {
        PlayableMedia(url: root.appendingPathComponent(file.path), title: file.name, resumeKey: resumeKey(file))
    }
    func deleteRemote(_ file: RemoteFile) async throws { try FileManager.default.removeItem(at: root.appendingPathComponent(file.path)) }
}

// MARK: - SMB (browse with AMSMB2, play with VLC's smb2 access)

final class SMBProvider: SourceProvider {
    let source: MediaSource
    private var manager: SMB2Manager?
    private var share: String?
    init(_ s: MediaSource) { source = s }

    private var hostOnly: String {
        var h = source.host.trimmed
        if h.lowercased().hasPrefix("smb://") { h = String(h.dropFirst(6)) }
        while h.hasSuffix("/") { h.removeLast() }
        return h
    }

    private func client() throws -> SMB2Manager {
        if let m = manager { return m }
        guard let url = URL(string: "smb://\(hostOnly)") else { throw AppError.message("SMB 地址无效") }
        let user = source.username.isEmpty ? "guest" : source.username
        let cred = URLCredential(user: user, password: source.password, persistence: .forSession)
        guard let m = SMB2Manager(url: url, domain: source.extra["domain"] ?? "", credential: cred) else { throw AppError.message("无法创建 SMB 连接") }
        manager = m
        return m
    }

    private func split(_ path: String) -> (String, String) {
        let comps = path.split(separator: "/").map(String.init)
        return (comps.first ?? "", comps.dropFirst().joined(separator: "/"))
    }

    private func connect(_ shareName: String) async throws -> SMB2Manager {
        let m = try client()
        if share != shareName {
            if share != nil { try? await m.disconnectShare() }
            try await m.connectShare(name: shareName)
            share = shareName
        }
        return m
    }

    func connectShareForDownload(_ shareName: String) async throws -> SMB2Manager { try await connect(shareName) }
    /// 1.23.230 字幕 / 歌词存回网盘（path = "/share/dir/name"）
    func putFile(_ path: String, _ data: Data) async throws {
        let (shareName, sub) = split(path)
        let m = try await connect(shareName)
        try await m.write(data: data, toPath: sub, progress: nil)
    }

    func list(_ dir: RemoteFile?) async throws -> [RemoteFile] {
        guard let dir else {
            let m = try client()
            let shares = try await m.listShares()
            return shares.filter { !$0.name.hasSuffix("$") }.map {
                RemoteFile(id: "/" + $0.name, name: $0.name, path: "/" + $0.name, isDir: true, overview: $0.comment.isEmpty ? nil : $0.comment)
            }
        }
        let (shareName, sub) = split(dir.path)
        let m = try await connect(shareName)
        let items = try await m.contentsOfDirectory(atPath: sub)
        let files: [RemoteFile] = items.compactMap { d in
            guard let name = d[.nameKey] as? String, !name.hasPrefix(".") else { return nil }
            let isDir = (d[.fileResourceTypeKey] as? URLFileResourceType) == .directory
            let size = (d[.fileSizeKey] as? NSNumber)?.int64Value ?? 0
            let p = dir.path + "/" + name
            return RemoteFile(id: p, name: name, path: p, isDir: isDir, size: size)
        }
        return Providers.sortFiles(files)
    }

    func playable(_ file: RemoteFile) async throws -> PlayableMedia {
        var auth = ""
        if !source.username.isEmpty {
            auth = source.username.userInfoEncoded + ":" + source.password.userInfoEncoded + "@"
        }
        let s = "smb://\(auth)\(hostOnly)\(file.path.urlPathEncoded)"
        guard let url = URL(string: s) else { throw AppError.message("SMB 路径无效") }
        return PlayableMedia(url: url, title: file.name, resumeKey: resumeKey(file))
    }

    func fetchData(_ file: RemoteFile) async throws -> Data {
        let (shareName, sub) = split(file.path)
        let m = try await connect(shareName)
        let d: Data = try await m.contents(atPath: sub, range: Range<UInt64>?.none, progress: nil)
        return d
    }

    /// 1.23.196 阅读封面：按偏移只读一段
    func readRange(_ file: RemoteFile, _ off: UInt64, _ len: Int) async throws -> Data {
        let (shareName, sub) = split(file.path)
        let m = try await connect(shareName)
        let d: Data = try await m.contents(atPath: sub, range: off..<(off + UInt64(max(len, 1))), progress: nil)
        return d
    }
}

// MARK: - WebDAV

final class WebDAVProvider: SourceProvider {
    let source: MediaSource
    init(_ s: MediaSource) { source = s }

    private var base: URL? {
        var h = source.host.trimmed
        if !h.lowercased().hasPrefix("http") { h = "http://" + h }
        if !h.hasSuffix("/") { h += "/" }
        return URL(string: h)
    }
    private var origin: String {
        guard let b = base, let c = URLComponents(url: b, resolvingAgainstBaseURL: false) else { return "" }
        var s = "\(c.scheme ?? "http")://\(c.host ?? "")"
        if let p = c.port { s += ":\(p)" }
        return s
    }
    private var authHeader: [String: String] {
        guard !source.username.isEmpty else { return [:] }
        let t = Data("\(source.username):\(source.password)".utf8).base64EncodedString()
        return ["Authorization": "Basic \(t)"]
    }
    // 832 表单高级：超时/信任自签真接（extra 存，CD2 无此键走默认）
    private var davTimeout832: Double { Double(source.extra["davTimeout832"] ?? "") ?? 30 }
    private var davInsecure832: Bool { source.extra["davInsecure832"] == "1" }
    private func davData832(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var r = r
        if source.extra["davTimeout832"] != nil { r.timeoutInterval = davTimeout832 }
        guard davInsecure832 else { return try await HTTP.data(r) }
        let session = URLSession(configuration: .ephemeral, delegate: InsecureTLSDelegate832(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (d, resp) = try await session.data(for: r)
        guard let h = resp as? HTTPURLResponse else { throw AppError.message("无效响应") }
        return (d, h)
    }

    func list(_ dir: RemoteFile?) async throws -> [RemoteFile] {
        guard let base else { throw AppError.message("WebDAV 地址无效") }
        let path = dir?.path ?? base.path
        guard let url = URL(string: origin + (path.hasSuffix("/") ? path : path + "/").urlPathEncoded) else { throw AppError.message("路径无效") }
        var h = authHeader
        h["Depth"] = "1"
        h["Content-Type"] = "application/xml"
        let body = #"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:displayname/><d:resourcetype/><d:getcontentlength/><d:getlastmodified/><d:getetag/></d:prop></d:propfind>"#
        let r = HTTP.request(url, method: "PROPFIND", headers: h, body: Data(body.utf8))
        let (d, resp) = try await davData832(r)
        guard (200..<300).contains(resp.statusCode) else {
            throw HTTPStatusError(code: resp.statusCode, retryAfter: HTTPStatusError.retryAfter(resp),
                                  message: resp.statusCode == 401 ? "WebDAV 认证失败" : "WebDAV 错误 HTTP \(resp.statusCode)")
        }
        let entries = DAVParser.parse(d)
        let selfPath = url.path.removingPercentEncoding ?? url.path
        let files: [RemoteFile] = entries.compactMap { e in
            var href = e.href
            if let u = URL(string: href), u.host != nil { href = u.path } // absolute href
            href = href.removingPercentEncoding ?? href
            let trimmedHref = href.hasSuffix("/") ? String(href.dropLast()) : href
            let trimmedSelf = selfPath.hasSuffix("/") ? String(selfPath.dropLast()) : selfPath
            if trimmedHref == trimmedSelf || trimmedHref.isEmpty { return nil }
            let name = e.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? (trimmedHref as NSString).lastPathComponent
            if name.hasPrefix(".") { return nil }
            var f = RemoteFile(id: trimmedHref, name: name, path: trimmedHref, isDir: e.isCollection, size: e.length)
            if let m = e.modified { f.meta["mtime"] = m }
            if let t = e.etag, !e.isCollection { f.meta["hash"] = t }
            return f
        }
        return Providers.sortFiles(files)
    }

    func playable(_ file: RemoteFile) async throws -> PlayableMedia {
        var s = origin
        if !source.username.isEmpty, let r = s.range(of: "://") {
            s.insert(contentsOf: source.username.userInfoEncoded + ":" + source.password.userInfoEncoded + "@", at: r.upperBound)
        }
        guard let url = URL(string: s + file.path.urlPathEncoded) else { throw AppError.message("路径无效") }
        return PlayableMedia(url: url, title: file.name, headers: authHeader, resumeKey: resumeKey(file))
    }
    func deleteRemote(_ file: RemoteFile) async throws {
        guard let url = URL(string: origin + file.path.urlPathEncoded) else { throw AppError.message("路径无效") }
        let r = HTTP.request(url, method: "DELETE", headers: authHeader)
        let (_, resp) = try await davData832(r)
        let code = resp.statusCode
        guard (200..<300).contains(code) || code == 404 else { throw AppError.message("删除失败（HTTP \(code)）") }
    }
    /// 1.23.230 字幕 / 歌词存回网盘
    func putFile(_ path: String, _ data: Data) async throws {
        guard let url = URL(string: origin + path.urlPathEncoded) else { throw AppError.message("路径无效") }
        var h = authHeader; h["Content-Type"] = "application/octet-stream"
        var r = HTTP.request(url, method: "PUT", headers: h, body: data)
        r.timeoutInterval = 60
        let (_, resp) = try await davData832(r)
        let code = resp.statusCode
        guard (200..<300).contains(code) else { throw AppError.message("WebDAV 写入失败（HTTP \(code)）") }
    }
}

final class DAVParser: NSObject, XMLParserDelegate {
    struct Entry { var href = ""; var displayName: String?; var isCollection = false; var length: Int64 = 0; var modified: String?; var etag: String? }
    private var entries: [Entry] = []
    private var cur: Entry?
    private var text = ""

    static func parse(_ d: Data) -> [Entry] {
        let p = XMLParser(data: d)
        let me = DAVParser()
        p.shouldProcessNamespaces = true
        p.delegate = me
        p.parse()
        return me.entries
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        let n = name.lowercased()
        if n == "response" { cur = Entry() }
        if n == "collection" { cur?.isCollection = true }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name.lowercased() {
        case "href": cur?.href = text.trimmed
        case "displayname": cur?.displayName = text.trimmed
        case "getcontentlength": cur?.length = Int64(text.trimmed) ?? 0
        case "getlastmodified": cur?.modified = text.trimmed.isEmpty ? nil : text.trimmed
        case "getetag": cur?.etag = { let v = text.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"")); return v.isEmpty ? nil : v }()
        case "response": if let c = cur { entries.append(c) }; cur = nil
        default: break
        }
    }
}

// MARK: - Emby / Jellyfin

final class EmbyProvider: SourceProvider {
    /// 1.23.34：服务器的 Studios（制作公司 / 电视台），存成「|」分隔，分类时当 net: 关键词用
    /// 1.23.37：服务器上的 Genres + Tags（用来判断 BL / 百合 / LGBTQ）
    static func genreTags(_ it: [String: Any]) -> String? {
        let g = (it["Genres"] as? [String]) ?? []
        let t = (it["Tags"] as? [String]) ?? []
        let all = (g + t).filter { !$0.isEmpty }
        return all.isEmpty ? nil : all.joined(separator: "|")
    }
    static func studioNames(_ it: [String: Any]) -> String? {
        let names = ((it["Studios"] as? [[String: Any]]) ?? []).compactMap { $0["Name"] as? String }.filter { !$0.isEmpty }
        return names.isEmpty ? nil : names.joined(separator: "|")
    }
    private(set) var source: MediaSource
    init(_ s: MediaSource) { source = s }

    static var deviceId: String {
        if let d = UserDefaults.standard.string(forKey: "deviceId") { return d }
        let d = UUID().uuidString
        UserDefaults.standard.set(d, forKey: "deviceId")
        return d
    }
    private var base: String {
        var h = source.host.trimmed
        if !h.lowercased().hasPrefix("http") { h = "http://" + h }
        while h.hasSuffix("/") { h.removeLast() }
        return h
    }
    private var authValue: String {
        var v = #"MediaBrowser Client="HarkPlayer", Device="iOS", DeviceId="\#(Self.deviceId)", Version="1.0.0""#
        if !source.token.isEmpty { v += #", Token="\#(source.token)""# }
        return v
    }
    private var headers: [String: String] {
        var h = ["X-Emby-Authorization": authValue, "Authorization": authValue, "Accept": "application/json"]
        if !source.token.isEmpty { h["X-Emby-Token"] = source.token; h["X-MediaBrowser-Token"] = source.token }
        return h
    }

    /// Returns updated source with token + userId.
    static func login(_ s: MediaSource) async throws -> MediaSource {
        var s = s
        s.token = ""
        let p = EmbyProvider(s)
        guard let url = URL(string: p.base + "/Users/AuthenticateByName") else { throw AppError.message("服务器地址无效") }
        let r = HTTP.request(url, method: "POST", headers: p.headers, json: ["Username": s.username, "Pw": s.password, "Password": s.password])
        let o = try await HTTP.json(r)
        guard let token = o.str("AccessToken"), let uid = o.dict("User")?.str("Id") else { throw AppError.message("登录失败") }
        s.token = token
        s.userId = uid
        return s
    }

    private func get(_ path: String) async throws -> [String: Any] {
        guard let url = URL(string: base + path) else { throw AppError.message("地址无效") }
        return try await HTTP.json(HTTP.request(url, headers: headers))
    }

    private func image(_ id: String, tag: String?, type: String = "Primary") -> URL? {
        // 1023 M9 maxHeight 600→900：600 高（约 400 宽）在 hero/详情大图下发糊，
        // 900 高约 600 宽对齐 w500 档以上，卡片仍按 640px 解码上限显示。
        // 1023 H7 api_key 保留在请求 URL（服务器鉴权需要），但 PosterCache 的
        // 缓存键/文件名/日志已剥除脱敏（canonical1023/redacted1023），令牌轮换不丢缓存。
        var s = "\(base)/Items/\(id)/Images/\(type)?maxHeight=900&quality=90&api_key=\(source.token)"
        if let tag { s += "&tag=\(tag)" }
        return URL(string: s)
    }

    func list(_ dir: RemoteFile?) async throws -> [RemoteFile] {
        if source.token.isEmpty { source = try await EmbyProvider.login(source); await SourceStore.shared.updateCredentials(source) }
        let o: [String: Any]
        if let dir {
            o = try await get("/Users/\(source.userId)/Items?ParentId=\(dir.id)&Fields=Overview,ProductionYear,MediaSources,Path,Studios,Genres,Tags&SortBy=SortName&SortOrder=Ascending&EnableImageTypes=Primary,Backdrop")
        } else {
            o = try await get("/Users/\(source.userId)/Views")
        }
        return o.arr("Items").map { it in
            let id = it.str("Id") ?? ""
            let type = it.str("Type") ?? ""
            let isFolder = (it["IsFolder"] as? Bool) ?? false
            var f = RemoteFile(id: id, name: it.str("Name") ?? "未命名", path: id, isDir: isFolder, size: 0)
            let tag = it.dict("ImageTags")?.str("Primary")
            f.posterURL = image(id, tag: tag)
            f.overview = it.str("Overview")
            f.year = it.int("ProductionYear")
            f.meta["type"] = isFolder ? "Folder:" + type : type
            if let s = it.int("ParentIndexNumber") { f.meta["season"] = String(s) }
            if let e = it.int("IndexNumber") { f.meta["episode"] = String(e) }
            if let series = it.str("SeriesName") { f.meta["series"] = series }
            if let ticks = it.int64("RunTimeTicks") { f.meta["runtime"] = String(ticks / 10_000_000) }
            if let path = it.str("Path") { f.meta["filePath"] = path }
            if let st = EmbyProvider.studioNames(it) { f.meta["studios"] = st }
            if let g = EmbyProvider.genreTags(it) { f.meta["genres"] = g }
            return f
        }
    }

    /// Every movie / episode under a view or folder, straight from the server's library (no folder crawl).
    func allMedia(under dir: RemoteFile?) async throws -> [RemoteFile] {
        if source.token.isEmpty { source = try await EmbyProvider.login(source); await SourceStore.shared.updateCredentials(source) }
        var out: [RemoteFile] = []
        var start = 0
        let parent = dir.map { "&ParentId=\($0.id)" } ?? ""
        while out.count < 50000 {
            let o = try await get("/Users/\(source.userId)/Items?Recursive=true&IncludeItemTypes=Movie,Episode,Video\(parent)&Fields=Overview,ProductionYear,Path,ParentId,Studios,Genres,Tags&SortBy=SortName&StartIndex=\(start)&Limit=500&EnableImageTypes=Primary")
            let items = o.arr("Items")
            for it in items {
                let id = it.str("Id") ?? ""
                var f = RemoteFile(id: id, name: it.str("Name") ?? "未命名", path: id, isDir: false, size: 0)
                let type = it.str("Type") ?? "Video"
                f.meta["type"] = type
                if type != "Episode" { f.posterURL = image(id, tag: it.dict("ImageTags")?.str("Primary")) }
                f.overview = it.str("Overview")
                f.year = it.int("ProductionYear")
                if let s = it.int("ParentIndexNumber") { f.meta["season"] = String(s) }
                if let e = it.int("IndexNumber") { f.meta["episode"] = String(e) }
                if let series = it.str("SeriesName") { f.meta["series"] = series }
                if let sid = it.str("SeriesId") { f.posterURL = image(sid, tag: it.str("SeriesPrimaryImageTag")) }
                if let ticks = it.int64("RunTimeTicks") { f.meta["runtime"] = String(ticks / 10_000_000) }
                if let path = it.str("Path") { f.meta["filePath"] = path }
                if let st = EmbyProvider.studioNames(it) { f.meta["studios"] = st }
                if let g = EmbyProvider.genreTags(it) { f.meta["genres"] = g }
                out.append(f)
            }
            start += items.count
            if items.count < 500 || start >= (o.int("TotalRecordCount") ?? 0) { break }
        }
        return out
    }

    /// 歌词：Jellyfin 10.9+ 的 /Audio/{id}/Lyrics，或 Emby 当作外挂字幕的 .lrc。
    func audioLyrics(_ file: RemoteFile) async -> String? {
        if source.kind == .jellyfin, let o = try? await get("/Audio/\(file.id)/Lyrics") {
            let lines = o.arr("Lyrics")
            if !lines.isEmpty {
                let timed = lines.allSatisfy { $0.int64("Start") != nil }
                return lines.map { l -> String in
                    let text = l.str("Text") ?? ""
                    guard timed, let ticks = l.int64("Start") else { return text }
                    let cs = ticks / 100_000
                    return String(format: "[%02lld:%02lld.%02lld]", cs / 6000, cs / 100 % 60, cs % 100) + text
                }.joined(separator: "\n")
            }
        }
        guard let item = try? await get("/Users/\(source.userId)/Items/\(file.id)"), let ms = item.arr("MediaSources").first else { return nil }
        let msid = ms.str("Id") ?? file.id
        for st in ms.arr("MediaStreams") where st.str("Type") == "Subtitle" {
            guard let idx = st.int("Index") else { continue }
            let path = source.kind == .jellyfin
                ? "/Videos/\(file.id)/\(msid)/Subtitles/\(idx)/0/Stream.lrc"
                : "/Videos/\(file.id)/\(msid)/Subtitles/\(idx)/Stream.lrc"
            guard let u = URL(string: base + path + "?api_key=\(source.token)"),
                  let (d, r) = try? await URLSession.shared.data(for: HTTP.request(u, headers: headers)),
                  (r as? HTTPURLResponse)?.statusCode == 200, !d.isEmpty else { continue }
            return Lyrics.decode(d)
        }
        return nil
    }

    /// 音乐库：服务器里的全部歌曲（标签、专辑封面由服务器给）。
    func allAudio(under dir: RemoteFile?) async throws -> [RemoteFile] {
        if source.token.isEmpty { source = try await EmbyProvider.login(source); await SourceStore.shared.updateCredentials(source) }
        var out: [RemoteFile] = []
        var start = 0
        let parent = dir.map { "&ParentId=\($0.id)" } ?? ""
        while out.count < 100000 {
            let o = try await get("/Users/\(source.userId)/Items?Recursive=true&IncludeItemTypes=Audio\(parent)&Fields=Path,MediaSources&SortBy=Album,ParentIndexNumber,IndexNumber,SortName&StartIndex=\(start)&Limit=500&EnableImageTypes=Primary")
            let items = o.arr("Items")
            for it in items {
                let id = it.str("Id") ?? ""
                var f = RemoteFile(id: id, name: it.str("Name") ?? "未命名", path: id, isDir: false, size: 0)
                f.meta["type"] = "Audio"
                f.meta["album"] = it.str("Album") ?? ""
                f.meta["artist"] = it.str("AlbumArtist") ?? (it["Artists"] as? [String])?.first ?? ""
                if let n = it.int("IndexNumber") { f.meta["episode"] = String(n) }
                if let d = it.int("ParentIndexNumber") { f.meta["season"] = String(d) }
                if let ticks = it.int64("RunTimeTicks") { f.meta["runtime"] = String(ticks / 10_000_000) }
                if let path = it.str("Path") { f.meta["filePath"] = path }
                if let aid = it.str("AlbumId"), let tag = it.str("AlbumPrimaryImageTag") { f.posterURL = image(aid, tag: tag) }
                else if let tag = it.dict("ImageTags")?.str("Primary") { f.posterURL = image(id, tag: tag) }
                out.append(f)
            }
            start += items.count
            if items.count < 500 || start >= (o.int("TotalRecordCount") ?? 0) { break }
        }
        return out
    }

    func playable(_ file: RemoteFile) async throws -> PlayableMedia {
        if source.token.isEmpty { source = try await EmbyProvider.login(source); await SourceStore.shared.updateCredentials(source) }
        if file.meta["type"] == "Audio" {
            // 原文件直出（不转码），杜比 / 无损保持原样
            guard let url = URL(string: "\(base)/Audio/\(file.id)/stream?static=true&api_key=\(source.token)&DeviceId=\(Self.deviceId)") else { throw AppError.message("地址无效") }
            return PlayableMedia(url: url, title: file.name, resumeKey: resumeKey(file))
        }
        let q = UserDefaults.standard.integer(forKey: "av.serverQuality")   // 0 = 原画, else Mbps
        let u = q > 0
            ? "\(base)/Videos/\(file.id)/master.m3u8?MediaSourceId=\(file.id)&api_key=\(source.token)&DeviceId=\(Self.deviceId)&PlaySessionId=\(UUID().uuidString)&VideoCodec=h264&AudioCodec=aac&TranscodingMaxAudioChannels=2&MaxStreamingBitrate=\(q * 1_000_000)&VideoBitrate=\(q * 1_000_000 - 192_000)&AudioBitrate=192000&SegmentContainer=ts"
            : "\(base)/Videos/\(file.id)/stream?static=true&MediaSourceId=\(file.id)&api_key=\(source.token)&DeviceId=\(Self.deviceId)"
        guard let url = URL(string: u) else { throw AppError.message("地址无效") }
        var p = PlayableMedia(url: url, title: file.name, resumeKey: resumeKey(file))
        // external subtitle streams known to the server
        if let item = try? await get("/Users/\(source.userId)/Items/\(file.id)"),
           let ms = item.arr("MediaSources").first {
            let msid = ms.str("Id") ?? file.id
            // 888 服务器外挂字幕按「偏好语言 → codec 优先级（ASS>SSA>SRT>VTT>SMI，
            // 与本地 sidecar 同口径）→ 服务器原序」排序，起播默认选中的第一条才对。
            // 图形轨（pgssub/dvdsub/dvb/xsub 等）过滤不挂：下载验真/副字幕都只认文本，
            // 挂上只会报「未加载」假失败；内封图形轨仍在片源里走引擎，不受影响。
            // 未知 codec 同样不挂（Stream.<未知> 验真必拒），只认文本白名单并归一扩展名。
            let textCodec888: [String: String] = [
                "ass": "ass", "ssa": "ssa", "srt": "srt", "subrip": "srt",
                "vtt": "vtt", "webvtt": "vtt", "smi": "smi", "sami": "smi",
                "lrc": "lrc", "sbv": "sbv",
            ]
            var serverSubs888: [(lang: Bool, rank: Int, order: Int, url: URL)] = []
            for (order, st) in ms.arr("MediaStreams").enumerated()
            where st.str("Type") == "Subtitle" && (st["IsExternal"] as? Bool) == true {
                guard let idx = st.int("Index"),
                      let codec = textCodec888[(st.str("Codec") ?? "srt").lowercased()] else { continue }
                let path = source.kind == .jellyfin
                    ? "/Videos/\(file.id)/\(msid)/Subtitles/\(idx)/0/Stream.\(codec)"
                    : "/Videos/\(file.id)/\(msid)/Subtitles/\(idx)/Stream.\(codec)"
                guard let u = URL(string: base + path + "?api_key=\(source.token)") else { continue }
                let langName = [st.str("Language"), st.str("DisplayTitle")].compactMap { $0 }.joined(separator: " ")
                serverSubs888.append((SubtitleService.trackMatchesPreferred(langName),
                                      SubtitleService.formatRank888(codec), order, u))
            }
            p.subtitleFiles += serverSubs888.sorted {
                if $0.lang != $1.lang { return $0.lang && !$1.lang }
                if $0.rank != $1.rank { return $0.rank > $1.rank }
                return $0.order < $1.order
            }.map(\.url)
        }
        return p
    }
}

// MARK: - 阿里云盘 (Open Platform API: needs the user's own client_id/secret, or an alist-style refresh proxy)

final class AliyunProvider: SourceProvider {
    private(set) var source: MediaSource
    static let api = "https://openapi.alipan.com"
    init(_ s: MediaSource) { source = s }

    private var clientId: String { source.extra["clientId"] ?? "" }
    private var clientSecret: String { source.extra["clientSecret"] ?? "" }

    // QR login
    static func startQR(clientId: String, clientSecret: String) async throws -> (qrURL: String, sid: String) {
        let r = HTTP.request(URL(string: api + "/oauth/authorize/qrcode")!, method: "POST",
                             json: ["client_id": clientId, "client_secret": clientSecret,
                                    "scopes": ["user:base", "file:all:read", "file:all:write"], "width": 430, "height": 430])
        let o = try await HTTP.json(r)
        guard let u = o.str("qrCodeUrl"), let sid = o.str("sid") else { throw AppError.message("获取二维码失败") }
        return (u, sid)
    }
    /// returns authCode when confirmed
    static func pollQR(sid: String) async throws -> (status: String, authCode: String?) {
        let o = try await HTTP.json(HTTP.request(URL(string: api + "/oauth/qrcode/\(sid)/status")!))
        return (o.str("status") ?? "", o.str("authCode"))
    }
    static func exchange(_ s: MediaSource, code: String) async throws -> MediaSource {
        var s = s
        let o = try await HTTP.json(HTTP.request(URL(string: api + "/oauth/access_token")!, method: "POST",
            json: ["client_id": s.extra["clientId"] ?? "", "client_secret": s.extra["clientSecret"] ?? "", "grant_type": "authorization_code", "code": code]))
        s.token = o.str("access_token") ?? ""
        s.refreshToken = o.str("refresh_token") ?? ""
        s.tokenExpiry = Date().addingTimeInterval(Double(o.int("expires_in") ?? 7000) - 120)
        if s.token.isEmpty { throw AppError.message("换取令牌失败") }
        return s
    }

    private func refreshIfNeeded() async throws {
        if !source.token.isEmpty, let e = source.tokenExpiry, e > Date() { return }
        // 875 轮换档：刷新前先拉别台最新令牌，拉到的令牌还有效就不刷（旧 rt 可能已作废）
        let before875 = source.refreshToken
        source = await FSyncBridge890.beforeRefresh890(source)
        if source.refreshToken != before875, !source.token.isEmpty,
           (source.tokenExpiry ?? .distantPast) > Date() { return }
        guard !source.refreshToken.isEmpty else { throw AppError.message("请先扫码登录阿里云盘") }
        let o: [String: Any]
        if let proxy = source.extra["refreshURL"], !proxy.isEmpty, let u = URL(string: proxy) {
            o = try await HTTP.json(HTTP.request(u, method: "POST", json: ["refresh_token": source.refreshToken, "grant_type": "refresh_token"]))
        } else {
            o = try await HTTP.json(HTTP.request(URL(string: Self.api + "/oauth/access_token")!, method: "POST",
                json: ["client_id": clientId, "client_secret": clientSecret, "grant_type": "refresh_token", "refresh_token": source.refreshToken]))
        }
        guard let at = o.str("access_token") else { throw AppError.message("阿里云盘令牌刷新失败，请重新登录") }
        source.token = at
        if let rt = o.str("refresh_token") { source.refreshToken = rt }
        source.tokenExpiry = Date().addingTimeInterval(Double(o.int("expires_in") ?? 7000) - 120)
        await SourceStore.shared.updateCredentials(source)
        await FSyncBridge890.afterRefresh890(source)   // 875 刷新后立即发布新令牌
    }

    func call(_ path: String, _ body: [String: Any]) async throws -> [String: Any] {
        try await refreshIfNeeded()
        let r = HTTP.request(URL(string: Self.api + path)!, method: "POST", headers: ["Authorization": "Bearer \(source.token)"], json: body)
        return try await HTTP.json(r)
    }

    func list(_ dir: RemoteFile?) async throws -> [RemoteFile] {
        guard let dir else {
            let info = try await call("/adrive/v1.0/user/getDriveInfo", [:])
            var roots: [RemoteFile] = []
            if let d = info.str("backup_drive_id") ?? info.str("default_drive_id") {
                roots.append(RemoteFile(id: "\(d):root", name: "备份盘", path: "root", isDir: true, meta: ["drive": d]))
            }
            if let d = info.str("resource_drive_id") {
                roots.append(RemoteFile(id: "\(d):root", name: "资源库", path: "root", isDir: true, meta: ["drive": d]))
            }
            return roots
        }
        let drive = dir.meta["drive"] ?? ""
        var out: [RemoteFile] = []
        var marker = ""
        repeat {
            var body: [String: Any] = ["drive_id": drive, "parent_file_id": dir.path, "limit": 100, "order_by": "name", "order_direction": "ASC"]
            if !marker.isEmpty { body["marker"] = marker }
            let o = try await call("/adrive/v1.0/openFile/list", body)
            for it in o.arr("items") {
                let fid = it.str("file_id") ?? ""
                var f = RemoteFile(id: "\(drive):\(fid)", name: it.str("name") ?? "", path: fid, isDir: it.str("type") == "folder", size: it.int64("size") ?? 0)
                f.meta["drive"] = drive
                f.meta["pid"] = dir.path          // 1.23.230 字幕 / 歌词存回原文件夹
                if let m = it.str("updated_at") { f.meta["mtime"] = m }
                if let h = it.str("content_hash"), !h.isEmpty { f.meta["hash"] = h }
                if let t = it.str("thumbnail"), let u = URL(string: t) { f.posterURL = u }
                out.append(f)
            }
            marker = o.str("next_marker") ?? ""
        } while !marker.isEmpty && out.count < 50000
        return Providers.sortFiles(out)
    }

    func playable(_ file: RemoteFile) async throws -> PlayableMedia {
        let o = try await call("/adrive/v1.0/openFile/getDownloadUrl", ["drive_id": file.meta["drive"] ?? "", "file_id": file.path, "expire_sec": 14400])
        guard let s = o.str("url"), let u = URL(string: s) else { throw AppError.message("获取播放地址失败") }
        return PlayableMedia(url: u, title: file.name, headers: ["Referer": "https://www.alipan.com/"], resumeKey: resumeKey(file))
    }
}

// MARK: - 115 (unofficial web API, QR login via 115 app; experimental)

final class Pan115Provider: SourceProvider {
    private(set) var source: MediaSource
    static let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36 115Browser/27.0.5.7"
    init(_ s: MediaSource) { source = s }
    private var cookie: String { source.extra["cookie"] ?? "" }

    /// One request on a brand-new connection, retried on dropped / stale connections.
    /// 「The network connection was lost.」(-1005) on cellular came from URLSession.shared reusing a socket 115 had already closed.
    static func fresh(_ r: URLRequest, tries: Int = 3) async throws -> (Data, URLResponse) {
        let retry: Set<URLError.Code> = [.networkConnectionLost, .timedOut, .cannotConnectToHost, .secureConnectionFailed, .cannotFindHost, .dnsLookupFailed]
        var last: Error = URLError(.unknown)
        for i in 0..<max(1, tries) {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpShouldUsePipelining = false
            cfg.httpMaximumConnectionsPerHost = 1
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            cfg.httpCookieAcceptPolicy = .never
            cfg.httpShouldSetCookies = false
            let session = URLSession(configuration: cfg)
            defer { session.finishTasksAndInvalidate() }
            do { return try await session.data(for: r) }
            catch let e as URLError where retry.contains(e.code) {
                last = e
                if i < tries - 1 { try? await Task.sleep(nanoseconds: UInt64(600_000_000 * (i + 1))) }
            }
        }
        throw last
    }
    private var headers: [String: String] { ["Cookie": cookie, "User-Agent": Self.ua, "Referer": "https://115.com/"] }

    static func startQR() async throws -> (uid: String, time: String, sign: String, qr: String) {
        let o = try await HTTP.json(HTTP.request(URL(string: "https://qrcodeapi.115.com/api/1.0/web/1.0/token/")!, headers: ["User-Agent": ua]))
        guard let d = o.dict("data"), let uid = d.str("uid"), let t = d.str("time"), let sign = d.str("sign") else { throw AppError.message("获取 115 二维码失败") }
        return (uid, t, sign, d.str("qrcode") ?? "https://115.com/scan/dg-\(uid)")
    }
    /// 0 等待, 1 已扫码, 2 已确认, -1 过期, -2 取消
    static func pollQR(uid: String, time: String, sign: String) async throws -> Int {
        let u = URL(string: "https://qrcodeapi.115.com/get/status/?uid=\(uid)&time=\(time)&sign=\(sign)&_=\(Int(Date().timeIntervalSince1970))")!
        var r = HTTP.request(u, headers: ["User-Agent": ua])
        r.timeoutInterval = 40
        let o = try await HTTP.json(r)
        return o.dict("data")?.int("status") ?? 0
    }
    static func finishQR(uid: String, app: String = "alipaymini") async throws -> String {
        let r = HTTP.request(URL(string: "https://passportapi.115.com/app/1.0/\(app)/1.0/login/qrcode/")!, method: "POST",
                             headers: ["User-Agent": ua], form: ["account": uid, "app": app])
        let o = try await HTTP.json(r)
        guard let c = o.dict("data")?.dict("cookie") else { throw AppError.message((o.str("message") ?? o.str("error")) ?? "115 登录失败") }
        return c.map { "\($0.key)=\(($0.value as? String) ?? "")" }.joined(separator: "; ")
    }

    func list(_ dir: RemoteFile?) async throws -> [RemoteFile] {
        guard !cookie.isEmpty else { throw AppError.message("请先扫码登录 115") }
        let cid = dir?.path ?? "0"
        var out: [RemoteFile] = []
        var offset = 0
        while true {
            let u = URL(string: "https://webapi.115.com/files?aid=1&cid=\(cid)&o=file_name&asc=1&offset=\(offset)&show_dir=1&limit=1000&snap=0&natsort=1&record_open_time=1&format=json")!
            let o = try await HTTP.json(HTTP.request(u, headers: headers))
            if let st = o["state"] as? Bool, !st { throw AppError.message(o.str("error") ?? "115 请求失败，cookie 可能已失效") }
            let data = o.arr("data")
            for it in data {
                let isDir = it["fid"] == nil
                let name = it.str("n") ?? ""
                if isDir && name == SyncDrive.folder && cid == "0" { continue }     // 多设备同步的隐藏文件夹
                if isDir {
                    let id = it.str("cid") ?? ""
                    var d = RemoteFile(id: id, name: name, path: id, isDir: true)
                    if let m = it.str("te") ?? it.str("t") { d.meta["mtime"] = m }
                    out.append(d)
                } else {
                    let fid = it.str("fid") ?? ""
                    var f = RemoteFile(id: fid, name: name, path: fid, isDir: false, size: it.int64("s") ?? 0)
                    f.meta["pickcode"] = it.str("pc") ?? ""
                    f.meta["pid"] = cid
                    if let m = it.str("te") ?? it.str("t") { f.meta["mtime"] = m }
                    if let h = it.str("sha"), !h.isEmpty { f.meta["hash"] = h }
                    if let t = it.str("u"), let tu = URL(string: t) { f.posterURL = tu }
                    out.append(f)
                }
            }
            let count = o.int("count") ?? 0
            offset += data.count
            if data.isEmpty || offset >= count || offset > 50000 { break }
        }
        return Providers.sortFiles(out)
    }

    /// 115 网页的删除 = 移入回收站（rb/delete），不会永久删除。
    /// 防风控：每次最多 100 个，批次间隔 3 秒；有一批失败就停下，不再继续请求。
    var deleteKind: RemoteDelete { .trash("移入 115 回收站") }
    func deleteMany(_ files: [RemoteFile]) async -> [String: String] {
        guard !cookie.isEmpty else { return RemoteDelete.failAll(files, "请先扫码登录 115") }
        var fail: [String: String] = [:]
        let chunks = RemoteDelete.chunks(files, 100)
        for (n, c) in chunks.enumerated() {
            if n > 0 { try? await Task.sleep(nanoseconds: 3_000_000_000) }
            var form = ["ignore_warn": "1"]
            for (i, f) in c.enumerated() { form["fid[\(i)]"] = f.id }
            var msg: String?
            do {
                let o = try await HTTP.json(HTTP.request(URL(string: "https://webapi.115.com/rb/delete")!, method: "POST", headers: headers, form: form))
                if (o["state"] as? Bool) != true { msg = o.str("error") ?? o.str("msg") ?? "115 删除失败，cookie 可能已失效" }
            } catch { msg = error.localizedDescription }
            if let msg {
                for f in c { fail[f.id] = msg }
                for rest in chunks.dropFirst(n + 1) { for f in rest { fail[f.id] = "前一批删除失败，为防 115 风控已停止" } }
                break
            }
        }
        return fail
    }

    func playable(_ file: RemoteFile) async throws -> PlayableMedia {
        let pc = file.meta["pickcode"] ?? ""
        // proapi (chrome/downurl) first: no size limit; the old webapi one refuses big files (「文件大小超出限制」)
        var proErr: String?
        if let got = try? await proURL(pc, &proErr) {
            let url = got.0, fileCookie = got.1
            // the CDN wants the cookie downurl sets (「no cookie value」 otherwise), plus the same UA
            let ck = [fileCookie, cookie].filter { !$0.isEmpty }.joined(separator: "; ")
            let h = ["User-Agent": Self.ua, "Cookie": ck]
            // probe the CDN link with the same headers so a refusal shows as a readable error instead of a black screen
            var pr = URLRequest(url: url, timeoutInterval: 12)
            for (k, v) in h { pr.setValue(v, forHTTPHeaderField: k) }
            pr.setValue("bytes=0-1", forHTTPHeaderField: "Range")
            do {
                pr.httpShouldHandleCookies = false
                let (body, resp) = try await Self.fresh(pr, tries: 2)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code != 200 && code != 206 {
                    let msg = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["message"] as? String
                    throw AppError.message("115 下载服务器拒绝了播放请求（HTTP \(code)\(msg.map { "，" + $0 } ?? "")\(fileCookie.isEmpty ? "，未拿到文件 cookie" : "")）")
                }
            } catch let e as AppError { throw e } catch {
                // the probe itself dropped (5G / reused connection, -1005): don't block playback on it,
                // let the player try the link; a real refusal still surfaces from the player / HLS fallback
            }
            return PlayableMedia(url: url, title: file.name, headers: h, resumeKey: resumeKey(file))
        }
        let u = URL(string: "https://webapi.115.com/files/download?pickcode=\(pc)&_=\(Int(Date().timeIntervalSince1970))")!
        let o = try await HTTP.json(HTTP.request(u, headers: headers))
        guard let s = o.str("file_url"), let url = URL(string: s) else {
            throw AppError.message(proErr ?? o.str("msg") ?? o.str("error") ?? "115 获取下载地址失败（该接口为非官方接口，可能已被限制）")
        }
        return PlayableMedia(url: url, title: file.name, headers: ["User-Agent": Self.ua, "Cookie": cookie, "Referer": "https://115.com/"], resumeKey: resumeKey(file))
    }

    /// 115's own transcode: https://115.com/api/video/m3u8/<pickcode>.m3u8 (master playlist, needs the login cookie).
    /// Empty body = not transcoded yet.
    nonisolated(unsafe) static var lastDirectError: String?
    func hls(_ file: RemoteFile) async throws -> PlayableMedia {
        let pc = file.meta["pickcode"] ?? ""
        guard !pc.isEmpty else { throw AppError.message("115 没有这个文件的提取码") }
        // 1.23.102：115.com 的转码地址 403 时换 v.anxia.com 再试；都不行就把原文件失败的原因一起显示
        var u = URL(string: "https://115.com/api/video/m3u8/\(pc).m3u8")!
        var code = 0, text = ""
        for base in ["https://115.com/api/video/m3u8/", "https://v.anxia.com/site/api/video/m3u8/"] {
            guard let uu = URL(string: base + pc + ".m3u8") else { continue }
            var r = URLRequest(url: uu, timeoutInterval: 15)
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            if base.contains("anxia") { r.setValue("https://v.anxia.com/", forHTTPHeaderField: "Referer") }
            r.httpShouldHandleCookies = false
            guard let (d, resp) = try? await Self.fresh(r) else { continue }
            code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            text = String(decoding: d, as: UTF8.self)
            u = uu
            if code == 200, text.contains("#EXTM3U") { break }
        }
        guard code == 200, text.contains("#EXTM3U") else {
            let orig = Self.lastDirectError.map { "\n原文件：" + $0 } ?? ""
            throw AppError.message((code == 200 ? "115 还没有转码好这个视频" : "115 转码地址打不开（HTTP \(code)\(code == 403 ? "，可能需要 115 VIP 或登录已失效，请重新扫码" : "")）") + orig)
        }
        // pick the best rendition 115 lists (原画 YH › 4K BD › 1080P UD › 超清 HD › 高清 SD › 标清 3G)
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        var best: (rank: Int, url: String)?
        for (i, l) in lines.enumerated() where l.hasPrefix("#EXT-X-STREAM-INF") {
            guard i + 1 < lines.count else { continue }
            let next = lines[i + 1]
            guard !next.isEmpty, !next.hasPrefix("#") else { continue }
            let order = ["\"YH\"", "\"BD\"", "\"UD\"", "\"HD\"", "\"SD\"", "\"3G\""]
            let rank = order.firstIndex(where: { l.contains($0) }) ?? order.count
            if best == nil || rank < best!.rank { best = (rank, next) }
        }
        // alternate audio groups only work through the master playlist
        if text.contains("#EXT-X-MEDIA") { best = nil }
        let target = best.flatMap { URL(string: $0.url, relativeTo: u)?.absoluteURL } ?? u
        return PlayableMedia(url: target, title: file.name, headers: headers, resumeKey: resumeKey(file))
    }

    private func proURL(_ pc: String, _ err: inout String?) async throws -> (URL, String)? {
        let key = M115.newKey()
        guard !pc.isEmpty, let data = M115.encode(Array(#"{"pickcode":"\#(pc)"}"#.utf8), key: key) else { return nil }
        var r = URLRequest(url: URL(string: "https://proapi.115.com/app/chrome/downurl?t=\(Int(Date().timeIntervalSince1970))")!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
        r.setValue(cookie, forHTTPHeaderField: "Cookie")
        r.httpShouldHandleCookies = false
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        r.httpBody = ("data=" + (data.addingPercentEncoding(withAllowedCharacters: allowed) ?? data)).data(using: .utf8)
        let (d, resp) = try await Self.fresh(r)
        var fileCookie = ""
        if let hr = resp as? HTTPURLResponse, let ru = hr.url {
            let fields = hr.allHeaderFields.reduce(into: [String: String]()) { m, kv in
                if let k = kv.key as? String, let v = kv.value as? String { m[k] = v }
            }
            fileCookie = HTTPCookie.cookies(withResponseHeaderFields: fields, for: ru).map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        }
        guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        guard (o["state"] as? Bool) == true, let enc = o["data"] as? String,
              let plain = M115.decode(enc, key: key),
              let info = try JSONSerialization.jsonObject(with: Data(plain)) as? [String: Any] else {
            err = (o["msg"] as? String) ?? (o["error"] as? String); return nil
        }
        for case let v as [String: Any] in info.values {
            if let u = (v["url"] as? [String: Any])?["url"] as? String, let url = URL(string: u) { return (url, fileCookie) }
        }
        return nil
    }
}

// MARK: - 百度网盘 (xpan open API; needs the user's own AppKey/SecretKey)

final class BaiduProvider: SourceProvider {
    private(set) var source: MediaSource
    init(_ s: MediaSource) { source = s }
    static let ua = "pan.baidu.com"

    struct DeviceCode { var deviceCode: String; var userCode: String; var verifyURL: String; var qrURL: String; var interval: Int }
    static func startDevice(appKey: String) async throws -> DeviceCode {
        let u = URL(string: "https://openapi.baidu.com/oauth/2.0/device/code?response_type=device_code&client_id=\(appKey)&scope=basic,netdisk")!
        let o = try await HTTP.json(HTTP.request(u))
        guard let dc = o.str("device_code") else { throw AppError.message(o.str("error_description") ?? "获取授权码失败") }
        return DeviceCode(deviceCode: dc, userCode: o.str("user_code") ?? "", verifyURL: o.str("verification_url") ?? "https://openapi.baidu.com/device",
                          qrURL: o.str("qrcode_url") ?? "", interval: o.int("interval") ?? 5)
    }
    /// nil while pending
    static func pollDevice(_ s: MediaSource, code: String) async throws -> MediaSource? {
        let u = URL(string: "https://openapi.baidu.com/oauth/2.0/token?grant_type=device_token&code=\(code)&client_id=\(s.extra["appKey"] ?? "")&client_secret=\(s.extra["secretKey"] ?? "")")!
        let (d, _) = try await HTTP.data(HTTP.request(u))
        let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
        if let at = o.str("access_token") {
            var s = s
            s.token = at
            s.refreshToken = o.str("refresh_token") ?? ""
            s.tokenExpiry = Date().addingTimeInterval(Double(o.int("expires_in") ?? 2_592_000) - 600)
            return s
        }
        let err = o.str("error") ?? ""
        if err == "authorization_pending" || err == "slow_down" { return nil }
        throw AppError.message(o.str("error_description") ?? "授权失败")
    }

    func refreshIfNeeded() async throws {
        if !source.token.isEmpty, let e = source.tokenExpiry, e > Date() { return }
        // 875 轮换档：刷新前先拉别台最新令牌
        let before875 = source.refreshToken
        source = await FSyncBridge890.beforeRefresh890(source)
        if source.refreshToken != before875, !source.token.isEmpty,
           (source.tokenExpiry ?? .distantPast) > Date() { return }
        guard !source.refreshToken.isEmpty else { throw AppError.message("请先登录百度网盘") }
        let u = URL(string: "https://openapi.baidu.com/oauth/2.0/token?grant_type=refresh_token&refresh_token=\(source.refreshToken)&client_id=\(source.extra["appKey"] ?? "")&client_secret=\(source.extra["secretKey"] ?? "")")!
        let o = try await HTTP.json(HTTP.request(u))
        guard let at = o.str("access_token") else { throw AppError.message("百度令牌刷新失败，请重新登录") }
        source.token = at
        source.refreshToken = o.str("refresh_token") ?? source.refreshToken
        source.tokenExpiry = Date().addingTimeInterval(Double(o.int("expires_in") ?? 2_592_000) - 600)
        await SourceStore.shared.updateCredentials(source)
        await FSyncBridge890.afterRefresh890(source)   // 875 刷新后立即发布
    }

    func list(_ dir: RemoteFile?) async throws -> [RemoteFile] {
        try await refreshIfNeeded()
        let path = dir?.path ?? "/"
        var out: [RemoteFile] = []
        var start = 0
        while true {
            let u = URL(string: "https://pan.baidu.com/rest/2.0/xpan/file?method=list&dir=\(path.urlQueryEncoded)&order=name&start=\(start)&limit=1000&web=1&access_token=\(source.token)")!
            let o = try await HTTP.json(HTTP.request(u, headers: ["User-Agent": Self.ua]))
            if let errno = o.int("errno"), errno != 0 { throw AppError.message("百度网盘错误 \(errno)") }
            let list = o.arr("list")
            for it in list {
                var f = RemoteFile(id: it.str("fs_id") ?? "", name: it.str("server_filename") ?? "", path: it.str("path") ?? "",
                                   isDir: it.int("isdir") == 1, size: it.int64("size") ?? 0)
                f.meta["fsid"] = it.str("fs_id") ?? ""
                if let m = it.int64("server_mtime") { f.meta["mtime"] = String(m) }
                if let h = it.str("md5"), !h.isEmpty { f.meta["hash"] = h }
                if let th = it.dict("thumbs")?.str("url3"), let tu = URL(string: th) { f.posterURL = tu }
                out.append(f)
            }
            if list.count < 1000 { break }
            start += 1000
        }
        return Providers.sortFiles(out)
    }

    func playable(_ file: RemoteFile) async throws -> PlayableMedia {
        try await refreshIfNeeded()
        let u = URL(string: "https://pan.baidu.com/rest/2.0/xpan/multimedia?method=filemetas&fsids=%5B\(file.meta["fsid"] ?? file.id)%5D&dlink=1&access_token=\(source.token)")!
        let o = try await HTTP.json(HTTP.request(u, headers: ["User-Agent": Self.ua]))
        guard let dl = o.arr("list").first?.str("dlink"), let url = URL(string: dl + "&access_token=\(source.token)") else {
            throw AppError.message("获取百度网盘播放地址失败")
        }
        return PlayableMedia(url: url, title: file.name, headers: ["User-Agent": Self.ua], resumeKey: resumeKey(file))
    }
}
