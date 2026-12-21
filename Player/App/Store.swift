import Foundation
import SwiftUI

@MainActor
final class SourceStore: ObservableObject {
    static let shared = SourceStore()
    @Published private(set) var sources: [MediaSource] = []
    /// 钥匙串里的文件源读成功了（读失败时不能据此清理别的数据）
    private(set) var restored = false
    private var providers: [UUID: SourceProvider] = [:]

    private init() {
        if let d = Keychain.getData("sources"), let s = try? JSONDecoder().decode([MediaSource].self, from: d) {
            sources = s
            restored = true
        }
        if !sources.contains(where: { $0.kind == .local }) {
            sources.insert(MediaSource(kind: .local, name: "本机文件"), at: 0)
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(sources) { Keychain.setData(d, for: "sources") }
    }

    func source(_ id: UUID) -> MediaSource? { sources.first { $0.id == id } }

    /// 705 重复添加判定：只认强身份（同类型 + 同地址/账号），拿不到账号身份的令牌类网盘
    /// （115/夸克/OneDrive 等可多账号）不判重，避免误拦第二个账号。
    func duplicate705(of s: MediaSource) -> MediaSource? {
        func norm(_ v: String) -> String {
            var t = v.trimmed.lowercased()
            while t.hasSuffix("/") { t.removeLast() }
            return t
        }
        return sources.first { o in
            guard o.id != s.id, o.kind == s.kind else { return false }
            switch s.kind {
            case .smb, .webdav, .cd2, .emby, .jellyfin:
                return !norm(s.host).isEmpty && norm(o.host) == norm(s.host)
                    && norm(o.username) == norm(s.username)
            case .pan123, .pcloud:
                return !norm(s.username).isEmpty && norm(o.username) == norm(s.username)
            case .guangya:
                let p = norm(s.extra["phone"] ?? "")
                return !p.isEmpty && norm(o.extra["phone"] ?? "") == p
            case .aliyun, .box:
                let c = norm(s.extra["clientId"] ?? "")
                return !c.isEmpty && norm(o.extra["clientId"] ?? "") == c
            case .baidu:
                let c = norm(s.extra["appKey"] ?? "")
                return !c.isEmpty && norm(o.extra["appKey"] ?? "") == c
            case .local, .pan115, .quark, .onedrive, .dropbox, .yandex:
                return false
            }
        }
    }

    func upsert(_ s: MediaSource) {
        let wasLoggedIn = sources.first { $0.id == s.id }?.isLoggedIn ?? false
        var s = s
        if let i = sources.firstIndex(where: { $0.id == s.id }) {
            // 707 保留首次添加时间（编辑保存不刷新「刚刚添加」）
            if s.extra["addedAt707"] == nil { s.extra["addedAt707"] = sources[i].extra["addedAt707"] }
            sources[i] = s
        } else {
            // 707 新来源记添加时间，已添加的网盘页 10 分钟内显绿色「刚刚添加」
            if s.kind != .local, s.extra["addedAt707"] == nil {
                s.extra["addedAt707"] = String(Date().timeIntervalSince1970)
            }
            sources.append(s)
        }
        providers[s.id] = nil
        save()
        // 多设备同步: a drive just added / logged in → read its snapshot (whole library, no scan)
        if s.isLoggedIn && !wasLoggedIn { LibrarySync.shared.sourceAdded(s) }
    }

    /// Called by providers when tokens are refreshed: keeps the cached provider.
    func updateCredentials(_ s: MediaSource) {
        if let i = sources.firstIndex(where: { $0.id == s.id }) { sources[i] = s; save() }
    }

    func remove(_ s: MediaSource) {
        sources.removeAll { $0.id == s.id }
        providers[s.id] = nil
        save()
        ScanCenter.shared.cancel(s.id)             // stop queued scan jobs, drop snapshots
        LibraryStore.shared.removeSource(s.id)     // cascade: its library folders and items
        FolderFavorites.shared.purge(source: s.id)
        MusicStore.shared.removeSource(s.id)       // 1.23.35：音乐库里这个源的歌、缓存一起移除
        ReadingStore.shared.removeSource(s.id)     // 1.23.198 阅读库里这个源的书、进度、信息、封面、下载的文件一起移除
    }

    /// Drop the cached provider so the next call rebuilds it from stored credentials (token refresh path).
    func resetProvider(_ id: UUID) { providers[id] = nil }

    func move(from: IndexSet, to: Int) { sources.move(fromOffsets: from, toOffset: to); save() }

    func provider(for s: MediaSource) -> SourceProvider {
        if let p = providers[s.id] { return p }
        let p = Providers.make(s)
        providers[s.id] = p
        return p
    }
}

// MARK: - HTTP helper

enum HTTP {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        return URLSession(configuration: c)
    }()
    /// Lane for scraping (TMDB / 豆瓣): background work never queues ahead of drive listing on `session`.
    static let metaSession: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpMaximumConnectionsPerHost = 8
        c.urlCache = nil
        return URLSession(configuration: c)
    }()
    static func isMetaHost(_ u: URL?) -> Bool {
        guard let h = u?.host?.lowercased() else { return false }
        return h.hasSuffix("themoviedb.org") || h.hasSuffix("tmdb.org") || h.hasSuffix("douban.com")
    }

    static func request(_ url: URL, method: String = "GET", headers: [String: String] = [:], json: [String: Any]? = nil, form: [String: String]? = nil, body: Data? = nil) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = method
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        if let json {
            r.httpBody = try? JSONSerialization.data(withJSONObject: json)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if let form {
            r.httpBody = form.map { "\($0.key)=\($0.value.urlQueryEncoded)" }.joined(separator: "&").data(using: .utf8)
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        } else if let body {
            r.httpBody = body
        }
        return r
    }

    /// TMDB API host: api.tmdb.org first (same v3 API, easier to reach from mainland China), api.themoviedb.org as fallback.
    /// The last host that answered is remembered and tried first next time. Images stay on image.tmdb.org.
    enum TMDBHost {
        static let all = ["api.tmdb.org", "api.themoviedb.org"]
        private static let key = "tmdb.apiHost"
        static var current: String {
            get { UserDefaults.standard.string(forKey: key).flatMap { all.contains($0) ? $0 : nil } ?? all[0] }
            set { if UserDefaults.standard.string(forKey: key) != newValue { UserDefaults.standard.set(newValue, forKey: key) } }
        }
        /// 1.23.170 测速：两个 API 域名各发一次轻请求（不带 key，401 也算通），选先回应的；10 分钟内只测一次
        nonisolated(unsafe) private static var probedAt = Date.distantPast
        static func probe() async {
            guard Date().timeIntervalSince(probedAt) > 600 else { return }
            probedAt = Date()
            let best = await withTaskGroup(of: (String, Double?).self) { g -> String? in
                for h in all {
                    g.addTask(priority: .utility) {
                        guard let u = URL(string: "https://\(h)/3/configuration") else { return (h, nil) }
                        var r = URLRequest(url: u); r.timeoutInterval = 6
                        let t0 = Date()
                        guard let (_, resp) = try? await URLSession.shared.data(for: r), resp is HTTPURLResponse else { return (h, nil) }
                        return (h, Date().timeIntervalSince(t0))
                    }
                }
                var times: [(String, Double)] = []
                for await (h, t) in g { if let t { times.append((h, t)) } }
                return times.min { $0.1 < $1.1 }?.0
            }
            if let best, best != current { ScanLog.log(.net, "TMDB 测速：改用 \(best)"); current = best }
        }
        static func isAPI(_ u: URL?) -> Bool { u?.host.map { all.contains($0.lowercased()) } ?? false }
        static func unreachable(_ e: Error) -> Bool {
            guard let u = e as? URLError else { return false }
            switch u.code {
            case .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .dnsLookupFailed,
                 .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .cannotLoadFromNetwork:
                return true
            default: return false
            }
        }
    }

    static func data(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard TMDBHost.isAPI(r.url), let url = r.url, var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return try await send(r) }
        let first = TMDBHost.current
        var lastError: Error?
        for host in [first] + TMDBHost.all.filter({ $0 != first }) {
            comps.host = host
            guard let u = comps.url else { continue }
            var req = r; req.url = u
            req.timeoutInterval = 10
            do {
                // V9 TMDB 统一限速（令牌桶约 4 次/秒）+ 429 / 5xx 按 Retry-After 退避重试 2 次
                await TMDBGate.shared.acquire()
                var out = try await send(req)
                var tries = 0
                while (out.1.statusCode == 429 || out.1.statusCode >= 500), tries < 2, !Task.isCancelled {
                    tries += 1
                    let wait = min(10, max(1, HTTPStatusError.retryAfter(out.1).map(Double.init) ?? Double(tries * 2)))
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    await TMDBGate.shared.acquire()
                    out = try await send(req)
                }
                if host != first { ScanLog.log(.net, "TMDB 改用 \(host)（\(first) 连不上）") }
                TMDBHost.current = host
                return out
            } catch {
                lastError = error
                guard TMDBHost.unreachable(error) else { throw error }
            }
        }
        throw lastError ?? URLError(.cannotConnectToHost)
    }

    private static func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let meta = isMetaHost(r.url)
        let d: Data, resp: URLResponse
        do { (d, resp) = try await (meta ? metaSession : session).data(for: r) }
        catch {
            if meta, !(error is CancellationError) { ScanLog.fail(.net, "\(r.url?.host ?? "") \(r.url?.path ?? "")：\((error as NSError).localizedDescription)") }
            throw error
        }
        guard let h = resp as? HTTPURLResponse else { throw AppError.message("无效响应") }
        if meta, h.statusCode >= 400 { ScanLog.fail(.net, "\(r.url?.host ?? "") \(r.url?.path ?? "") HTTP \(h.statusCode)") }
        return (d, h)
    }

    /// Fetch and decode a JSON object, throwing on non-2xx.
    static func json(_ r: URLRequest) async throws -> [String: Any] {
        let (d, h) = try await data(r)
        let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        guard (200..<300).contains(h.statusCode) else {
            let msg = (obj?["message"] as? String) ?? (obj?["error_description"] as? String) ?? (obj?["error"] as? String) ?? String(data: d.prefix(200), encoding: .utf8) ?? ""
            throw HTTPStatusError(code: h.statusCode, retryAfter: HTTPStatusError.retryAfter(h), message: "HTTP \(h.statusCode) \(msg)")
        }
        guard let obj else { throw AppError.message("无法解析服务器响应") }
        return obj
    }
}

extension Dictionary where Key == String, Value == Any {
    func str(_ k: String) -> String? {
        if let s = self[k] as? String { return s }
        if let n = self[k] as? NSNumber { return n.stringValue }
        return nil
    }
    func int(_ k: String) -> Int? {
        if let n = self[k] as? NSNumber { return n.intValue }
        if let s = self[k] as? String { return Int(s) }
        return nil
    }
    func int64(_ k: String) -> Int64? {
        if let n = self[k] as? NSNumber { return n.int64Value }
        if let s = self[k] as? String { return Int64(s) }
        return nil
    }
    func dict(_ k: String) -> [String: Any]? { self[k] as? [String: Any] }
    func arr(_ k: String) -> [[String: Any]] { self[k] as? [[String: Any]] ?? [] }
}


/// V9 TMDB 请求令牌桶：桶容量 8，每 0.25 秒补一个；所有 TMDB 调用共用
actor TMDBGate {
    static let shared = TMDBGate()
    private var tokens = 8.0
    private var last = Date()
    func acquire() async {
        while !Task.isCancelled {
            let now = Date()
            tokens = min(8, tokens + now.timeIntervalSince(last) * 4)
            last = now
            if tokens >= 1 { tokens -= 1; break }
            try? await Task.sleep(nanoseconds: UInt64((1 - tokens) / 4 * 1_000_000_000))
        }
    }
}
