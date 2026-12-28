// 封面与简介（2026-12-13）：按书名（+作者）联网查书目信息
// 数据来源：Google Books API → 查不到再试 Open Library。均为 https，无需 ATS 例外；无需 API Key。
import Foundation
import UIKit

/// 联网查到的一条候选书目
struct YUEMetadataCandidate: Identifiable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var author: String
    var summary: String?
    var publisher: String?
    var coverURL: URL?
    /// 来源名（「Google Books」/「Open Library」），用于列表里的小字
    var source: String = ""
}

/// 无状态、非主线程隔离；所有请求超时 10 秒，失败静默（返回空数组 / nil）
enum YUEMetadataFetcher {
    static let timeout: TimeInterval = 10
    static let maxResults = 5

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = YUEMetadataFetcher.timeout
        config.timeoutIntervalForResource = YUEMetadataFetcher.timeout
        config.requestCachePolicy = .useProtocolCachePolicy
        return URLSession(configuration: config)
    }()

    // MARK: - 入口

    /// 简繁统一（1.23.263）：书名/作者各发原文、简体、繁体（去重），原书名（译本）也一起搜。
    /// 分阶段：Google（书名+作者）→ Google（仅书名）→ Google（不加 intitle 的自由词）→ Open Library（书名+作者）→ Open Library（仅书名）。
    /// 每阶段各字形并发；结果累积去重，一旦累积结果里有书名/原书名折叠后对得上的就停；最后按匹配度排序（对得上的在前，不丢其它候选）。
    static func search(title: String, author: String? = nil, originalTitle: String? = nil) async -> [YUEMetadataCandidate] {
        await searchDetailed933(title: title, author: author, originalTitle: originalTitle).list
    }

    /// 933 带错误版：断网/源不可用与「真没找到」分开，联网查找页据此显错误+重试
    struct SearchResult933: Sendable { var list: [YUEMetadataCandidate] = []; var error: String? = nil }
    private struct Fetch933: Sendable { var list: [YUEMetadataCandidate] = []; var error: String? = nil; var reached = false }

    static func searchDetailed933(title: String, author: String? = nil, originalTitle: String? = nil) async -> SearchResult933 {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return SearchResult933(error: "先输入书名或作者，再查找") }
        let a = normalizedAuthor(author)
        let orig = (originalTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        // (书名, 作者) 成对按同一字形转换：原文/原文、简/简、繁/繁
        var pairs: [(String, String)] = []
        func addPair(_ x: String, _ y: String) {
            guard !x.isEmpty, !pairs.contains(where: { $0.0 == x && $0.1 == y }) else { return }
            pairs.append((x, y))
        }
        addPair(t, a)
        addPair(YUEZhFold.hans(t), YUEZhFold.hans(a))
        addPair(YUEZhFold.hant(t), YUEZhFold.hant(a))
        if !orig.isEmpty, YUEZhFold.fold(orig) != YUEZhFold.fold(t) { addPair(orig, "") }
        var titles: [String] = []
        for p in pairs where !titles.contains(p.0) { titles.append(p.0) }
        let withAuthor = a.isEmpty ? [] : pairs.filter { !$0.1.isEmpty }

        var acc: [YUEMetadataCandidate] = []
        func absorb(_ list: [YUEMetadataCandidate]) {
            for c in list {
                let k = dedupKey(c)
                if let i = acc.firstIndex(where: { dedupKey($0) == k }) {
                    // 同一本：缺什么补什么
                    if acc[i].coverURL == nil { acc[i].coverURL = c.coverURL }
                    if (acc[i].summary ?? "").isEmpty { acc[i].summary = c.summary }
                    if (acc[i].publisher ?? "").isEmpty { acc[i].publisher = c.publisher }
                } else {
                    acc.append(c)
                }
            }
        }
        func done() -> Bool { !matching(acc, title: t, author: a, originalTitle: orig).isEmpty }

        let stages: [[Job]] = [
            withAuthor.map { Job.google($0.0, $0.1) },
            titles.map { Job.google($0, "") },
            pairs.map { Job.googleFree($0.1.isEmpty ? $0.0 : $0.0 + " " + $0.1) },
            withAuthor.map { Job.openLibrary($0.0, $0.1) },
            titles.map { Job.openLibrary($0, "") },
        ]
        var reachedAny933 = false
        var firstError933: String? = nil
        for stage in stages where !stage.isEmpty {
            let results: [Fetch933] = await withTaskGroup(of: (Int, Fetch933).self) { g in
                for (i, job) in stage.enumerated() { g.addTask { (i, await run(job)) } }
                var r = Array(repeating: Fetch933(), count: stage.count)
                for await (i, f) in g { r[i] = f }
                return r
            }
            for f in results {
                absorb(f.list)
                if f.reached { reachedAny933 = true }
                if firstError933 == nil { firstError933 = f.error }
            }
            if done() { break }
        }
        let list = ranked(acc, title: t, author: a, originalTitle: orig)
        // 933 一个源都没连上且无结果 = 网络问题，不装「没有找到」
        if list.isEmpty, !reachedAny933, let e = firstError933 {
            return SearchResult933(list: [], error: e)
        }
        return SearchResult933(list: list)
    }

    /// 自动补全用：在候选里挑书名对得上的（简繁、全半角、空白标点不敏感，互相包含）；对不上返回 nil，避免张冠李戴
    static func bestMatch(_ candidates: [YUEMetadataCandidate], title: String, author: String? = nil, originalTitle: String? = nil) -> YUEMetadataCandidate? {
        matching(candidates, title: title, author: author, originalTitle: originalTitle).first
    }

    /// 所有书名（或原书名）对得上的候选；作者/译者也对得上的排前面，其余保持原顺序
    static func matching(_ candidates: [YUEMetadataCandidate], title: String, author: String? = nil, originalTitle: String? = nil) -> [YUEMetadataCandidate] {
        let keys = [matchKey(title), matchKey(originalTitle ?? "")].filter { !$0.isEmpty }
        guard !keys.isEmpty else { return [] }
        let hits = candidates.filter { c in
            let k = matchKey(c.title)
            return keys.contains { YUEZhFold.keysMatch(k, $0) }
        }
        let a = normalizedAuthor(author)
        guard !a.isEmpty else { return hits }
        return hits.filter { YUEZhFold.sharePerson($0.author, a) } + hits.filter { !YUEZhFold.sharePerson($0.author, a) }
    }

    /// 全部候选按匹配度排：书名+作者 > 书名 > 只有作者/译者对得上 > 其它（编辑信息列表用，不过滤）
    static func ranked(_ candidates: [YUEMetadataCandidate], title: String, author: String? = nil, originalTitle: String? = nil) -> [YUEMetadataCandidate] {
        let a = normalizedAuthor(author)
        let titled = matching(candidates, title: title, author: a, originalTitle: originalTitle)
        let ids = Set(titled.map(\.id))
        let rest = candidates.filter { !ids.contains($0.id) }
        let byAuthor = a.isEmpty ? [] : rest.filter { YUEZhFold.sharePerson($0.author, a) }
        let authorIDs = Set(byAuthor.map(\.id))
        return titled + byAuthor + rest.filter { !authorIDs.contains($0.id) }
    }

    private enum Job: Sendable {
        case google(String, String)
        case googleFree(String)
        case openLibrary(String, String)
    }

    private static func run(_ job: Job) async -> Fetch933 {
        switch job {
        case .google(let t, let a): return await searchGoogleBooks(title: t, author: a)
        case .googleFree(let q): return await searchGoogleBooks(freeText: q)
        case .openLibrary(let t, let a): return await searchOpenLibrary(title: t, author: a)
        }
    }

    private static func dedupKey(_ c: YUEMetadataCandidate) -> String {
        c.source + "|" + matchKey(c.title) + "|" + YUEZhFold.fold(c.author)
    }

    /// 下载封面图；不是图片或太小（占位图）返回 nil
    static func downloadImage(_ url: URL) async -> Data? {
        guard url.scheme == "https" else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  data.count > 1_000, let img = UIImage(data: data),
                  img.size.width > 20, img.size.height > 20 else { return nil }
            return data
        } catch {
            return nil
        }
    }

    // MARK: - Google Books

    private struct GBResponse: Decodable { let items: [GBItem]? }
    private struct GBItem: Decodable { let volumeInfo: GBVolume? }
    private struct GBVolume: Decodable {
        let title: String?
        let subtitle: String?
        let authors: [String]?
        let publisher: String?
        let summary: String?
        let imageLinks: GBImageLinks?
        enum CodingKeys: String, CodingKey {
            case title, subtitle, authors, publisher, imageLinks
            case summary = "description"
        }
    }
    private struct GBImageLinks: Decodable {
        let thumbnail: String?
        let smallThumbnail: String?
    }

    private static func searchGoogleBooks(title: String, author: String) async -> Fetch933 {
        var q = "intitle:" + title
        if !author.isEmpty { q += " inauthor:" + author }
        return await googleQuery(q)
    }

    /// 不加 intitle/inauthor 的自由检索（译名、带副标题的书名 intitle 常常搜不到）
    private static func searchGoogleBooks(freeText: String) async -> Fetch933 {
        await googleQuery(freeText)
    }

    private static func googleQuery(_ q: String) async -> Fetch933 {
        let s = "https://www.googleapis.com/books/v1/volumes?q=\(encode(q))&maxResults=\(maxResults)"
        guard let url = URL(string: s) else { return Fetch933(error: "查找地址不对") }
        let got = await getDetailed933(url)
        guard let data = got.data else { return Fetch933(error: got.error ?? "连不上 Google Books") }
        guard let r = try? JSONDecoder().decode(GBResponse.self, from: data) else {
            return Fetch933(error: "Google Books 返回内容无法解析", reached: true)
        }
        let list = (r.items ?? []).compactMap { item -> YUEMetadataCandidate? in
            guard let v = item.volumeInfo, let t = v.title, !t.isEmpty else { return nil }
            let summary = v.summary.map { YUEHTMLText.cleanSummary($0) }
            let publisher = v.publisher?.trimmingCharacters(in: .whitespacesAndNewlines)
            return YUEMetadataCandidate(title: t,
                                     author: (v.authors ?? []).joined(separator: "、"),
                                     summary: (summary?.isEmpty ?? true) ? nil : summary,
                                     publisher: (publisher?.isEmpty ?? true) ? nil : publisher,
                                     coverURL: googleCoverURL(v.imageLinks?.thumbnail ?? v.imageLinks?.smallThumbnail),
                                     source: "Google Books")
        }
        return Fetch933(list: list, reached: true)
    }

    /// http → https；zoom=1 → zoom=2（更清晰）；去掉卷角效果
    static func googleCoverURL(_ raw: String?) -> URL? {
        guard var s = raw, !s.isEmpty else { return nil }
        if s.hasPrefix("http://") { s = "https://" + String(s.dropFirst("http://".count)) }
        s = s.replacingOccurrences(of: "zoom=1", with: "zoom=2")
        s = s.replacingOccurrences(of: "&edge=curl", with: "")
        return URL(string: s)
    }

    // MARK: - Open Library

    private static func searchOpenLibrary(title: String, author: String) async -> Fetch933 {
        var s = "https://openlibrary.org/search.json?title=\(encode(title))&limit=\(maxResults)"
        if !author.isEmpty { s += "&author=\(encode(author))" }
        s += "&fields=key,title,author_name,publisher,cover_i"
        guard let url = URL(string: s) else { return Fetch933(error: "查找地址不对") }
        let got = await getDetailed933(url)
        guard let data = got.data else { return Fetch933(error: got.error ?? "连不上 Open Library") }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let docs = json["docs"] as? [[String: Any]] else {
            return Fetch933(error: "Open Library 返回内容无法解析", reached: true)
        }

        var out: [YUEMetadataCandidate] = []
        var workKeys: [UUID: String] = [:]
        for d in docs {
            guard let t = d["title"] as? String, !t.isEmpty else { continue }
            let authors = (d["author_name"] as? [String]) ?? []
            let publisher = ((d["publisher"] as? [String]) ?? []).first
            var cover: URL? = nil
            if let id = d["cover_i"] as? Int {
                cover = URL(string: "https://covers.openlibrary.org/b/id/\(id)-L.jpg?default=false")
            }
            let c = YUEMetadataCandidate(title: t, author: authors.joined(separator: "、"),
                                      summary: nil, publisher: publisher, coverURL: cover,
                                      source: "Open Library")
            if let key = d["key"] as? String, key.hasPrefix("/works/") { workKeys[c.id] = key }
            out.append(c)
        }
        guard !out.isEmpty else { return Fetch933(reached: true) }

        // 搜索结果不含简介：并发读每个作品页的 description
        let summaries: [UUID: String] = await withTaskGroup(of: (UUID, String?).self, returning: [UUID: String].self) { group in
            for (id, key) in workKeys {
                group.addTask { (id, await openLibraryDescription(workKey: key)) }
            }
            var result: [UUID: String] = [:]
            for await (id, text) in group {
                if let text, !text.isEmpty { result[id] = text }
            }
            return result
        }
        let list = out.map { c in
            var c = c
            c.summary = summaries[c.id]
            return c
        }
        return Fetch933(list: list, reached: true)
    }

    /// 作品页 description 可能是字符串，也可能是 {"type": ..., "value": "..."}
    private static func openLibraryDescription(workKey: String) async -> String? {
        guard let url = URL(string: "https://openlibrary.org\(workKey).json"), let data = await get(url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var raw: String?
        if let s = json["description"] as? String {
            raw = s
        } else if let obj = json["description"] as? [String: Any] {
            raw = obj["value"] as? String
        }
        guard let raw else { return nil }
        let cleaned = YUEHTMLText.cleanSummary(raw)
        return cleaned.isEmpty ? nil : cleaned
    }

    // MARK: - 工具

    private static func get(_ url: URL) async -> Data? { await getDetailed933(url).data }

    /// 933 带原因版：断网/超时/HTTP 错误分开说
    private static func getDetailed933(_ url: URL) async -> (data: Data?, error: String?) {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return (nil, "服务器没有正常响应") }
            guard (200..<300).contains(http.statusCode) else { return (nil, "服务器返回 \(http.statusCode)") }
            return (data, nil)
        } catch let e as URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return (nil, "现在没有网络连接")
            case .timedOut:
                return (nil, "连接超时")
            case .cancelled:
                return (nil, "查找已取消")
            default:
                return (nil, e.localizedDescription)
            }
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    /// 查询参数编码：只保留 RFC 3986 非保留字符，其余（含 + & = 空格 与中文）一律百分号编码
    static func encode(_ s: String) -> String {
        // 注意不能用 .alphanumerics（含中文等 Unicode 字母，不会被编码）
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// 「未知作者」等占位不参与查询；「[日]村上春树 著；林少华 译」只取第一个人名去查（译者等留给打分）
    private static func normalizedAuthor(_ author: String?) -> String {
        let a = (author ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !YUEZhFold.isPlaceholderAuthor(a) else { return "" }
        return YUEZhFold.people(a).first ?? ""
    }

    /// 书名比对键：全角半角、繁→简、小写、去空白与标点（·・ 书名号等）——简繁统一（1.23.263）
    private static func matchKey(_ s: String) -> String {
        YUEZhFold.fold(s)
    }
}
