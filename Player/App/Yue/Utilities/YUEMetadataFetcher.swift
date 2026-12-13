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

    /// 先 Google Books（书名+作者 → 仅书名），都没有再 Open Library（书名+作者 → 仅书名）
    static func search(title: String, author: String? = nil) async -> [YUEMetadataCandidate] {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }
        let a = normalizedAuthor(author)

        if !a.isEmpty {
            let r = await searchGoogleBooks(title: t, author: a)
            if !r.isEmpty { return r }
        }
        let g = await searchGoogleBooks(title: t, author: "")
        if !g.isEmpty { return g }

        if !a.isEmpty {
            let r = await searchOpenLibrary(title: t, author: a)
            if !r.isEmpty { return r }
        }
        return await searchOpenLibrary(title: t, author: "")
    }

    /// 自动补全用：在候选里挑书名对得上的（互相包含，忽略空白与标点）；对不上返回 nil，避免张冠李戴
    static func bestMatch(_ candidates: [YUEMetadataCandidate], title: String) -> YUEMetadataCandidate? {
        matching(candidates, title: title).first
    }

    /// 所有书名对得上的候选（保持原顺序）
    static func matching(_ candidates: [YUEMetadataCandidate], title: String) -> [YUEMetadataCandidate] {
        let key = matchKey(title)
        guard !key.isEmpty else { return [] }
        return candidates.filter { c in
            let k = matchKey(c.title)
            return !k.isEmpty && (k.contains(key) || key.contains(k))
        }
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

    static func searchGoogleBooks(title: String, author: String) async -> [YUEMetadataCandidate] {
        var q = "intitle:" + title
        if !author.isEmpty { q += " inauthor:" + author }
        let s = "https://www.googleapis.com/books/v1/volumes?q=\(encode(q))&maxResults=\(maxResults)"
        guard let url = URL(string: s), let data = await get(url),
              let r = try? JSONDecoder().decode(GBResponse.self, from: data) else { return [] }
        return (r.items ?? []).compactMap { item -> YUEMetadataCandidate? in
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

    static func searchOpenLibrary(title: String, author: String) async -> [YUEMetadataCandidate] {
        var s = "https://openlibrary.org/search.json?title=\(encode(title))&limit=\(maxResults)"
        if !author.isEmpty { s += "&author=\(encode(author))" }
        s += "&fields=key,title,author_name,publisher,cover_i"
        guard let url = URL(string: s), let data = await get(url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let docs = json["docs"] as? [[String: Any]] else { return [] }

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
        guard !out.isEmpty else { return [] }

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
        return out.map { c in
            var c = c
            c.summary = summaries[c.id]
            return c
        }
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

    private static func get(_ url: URL) async -> Data? {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            return data
        } catch {
            return nil
        }
    }

    /// 查询参数编码：只保留 RFC 3986 非保留字符，其余（含 + & = 空格 与中文）一律百分号编码
    static func encode(_ s: String) -> String {
        // 注意不能用 .alphanumerics（含中文等 Unicode 字母，不会被编码）
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// 「未知作者」等占位不参与查询
    private static func normalizedAuthor(_ author: String?) -> String {
        let a = (author ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (a == "未知作者" || a == "佚名") ? "" : a
    }

    /// 书名比对键：小写、去空白与常见标点
    private static func matchKey(_ s: String) -> String {
        let drop = CharacterSet.whitespacesAndNewlines
            .union(.punctuationCharacters)
            .union(.symbols)
            .union(CharacterSet(charactersIn: "\u{3000}《》「」『』"))
        var out = String.UnicodeScalarView()
        for u in s.lowercased().unicodeScalars where !drop.contains(u) { out.append(u) }
        return String(out)
    }
}
