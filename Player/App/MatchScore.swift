import Foundation

/// 1.23.47 刮削打分：TMDB 搜索不再直接取第一个结果，而是给前 10 个候选打分，
/// 再用本地的季 / 集数核对剧集结构；没把握的放进「待确认」。

/// 匹配时能从本地文件看出来的线索（在主线程算好再传进后台）。
struct MatchHint: Sendable, Hashable {
    /// true = 路径或同文件夹看起来是动画；false = 看起来是真人；nil = 看不出来
    var anime: Bool? = nil
    /// 本地的 季号 → 该季最大集号（只算有集号的文件）
    var seasons: [Int: Int] = [:]

    var tag: String { anime == true ? "|a" : anime == false ? "|r" : "" }

    private static let animeWords = ["动画", "動畫", "动漫", "動漫", "番剧", "番劇", "新番", "旧番", "anime", "アニメ", "bangumi", "卡通", "cartoon"]
    private static let liveWords = ["真人", "电视剧", "電視劇", "日剧", "韩剧", "美剧", "英剧", "泰剧", "台剧", "港剧", "国产剧", "大陆剧", "live action", "live-action"]

    /// 路径关键词：两种词都有或都没有 → nil。
    static func fromPaths(_ paths: [String]) -> Bool? {
        let s = paths.joined(separator: "/").lowercased()
        let a = animeWords.contains { s.contains($0) }
        let l = liveWords.contains { s.contains($0) }
        if a == l { return nil }
        return a
    }
}

struct MatchCandidate: Sendable, Hashable {
    var match: TMDBMatch
    var popularity: Double
    var fallback: Bool          // 去掉年份 / 换类型搜到的
    var score = 0
}

enum MatchScore {
    /// 分数 ≥ accept 直接认；pending...accept 之间进「待确认」；更低当没搜到。
    static let accept = 50
    static let pending = 28

    /// 小写、繁转简、去空格和标点。
    static func norm(_ s: String) -> String {
        let simp = s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s
        return simp.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation && !$0.isSymbol }
    }

    private static func bigrams(_ s: String) -> [String] {
        let a = Array(s)
        guard a.count >= 2 else { return a.isEmpty ? [] : [String(a)] }
        return (0..<(a.count - 1)).map { String(a[$0...($0 + 1)]) }
    }
    private static func dice(_ x: String, _ y: String) -> Double {
        let a = bigrams(x), b = bigrams(y)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var pool = b, hit = 0
        for g in a { if let i = pool.firstIndex(of: g) { pool.remove(at: i); hit += 1 } }
        return Double(2 * hit) / Double(a.count + b.count)
    }

    /// 片名相似度 0...45：和中文名 / 原名比，取最高。
    static func titleScore(_ queries: [String], _ m: TMDBMatch) -> Int {
        let names = [m.title, m.originalTitle ?? ""].map(norm).filter { !$0.isEmpty }
        var best = 0.0
        for q in queries.map(norm) where !q.isEmpty {
            for t in names {
                if q == t { return 45 }
                let short = min(q.count, t.count), long = max(q.count, t.count)
                if short >= 2, q.contains(t) || t.contains(q) {
                    best = max(best, 20 + 15 * Double(short) / Double(long))
                }
                best = max(best, 35 * dice(q, t))
            }
        }
        return Int(best.rounded())
    }

    static func score(_ c: MatchCandidate, queries: [String], year: Int?, tv: Bool, hint: MatchHint) -> Int {
        let m = c.match
        var s = titleScore(queries, m)
        if let y = year {
            if let my = m.year {
                switch abs(my - y) {
                case 0: s += 25
                case 1: s += 12
                case 2: s -= 10
                default: s -= 35
                }
            } else { s -= 5 }
        }
        if m.kind == (tv ? "tv" : "movie") { s += 8 }
        let isAnime = m.genreIds.contains(16)
        switch hint.anime {
        case true?: s += isAnime ? 18 : -18
        case false?: s += isAnime ? -14 : 4
        case nil: break
        }
        s += min(10, Int((log10(max(0, c.popularity) + 1) * 4).rounded()))
        return s
    }

    /// 用 TMDB 的分季集数核对本地文件（只看剧集）。返回加减分。
    static func structureScore(_ seasons: [Int: Int], local: [Int: Int]) -> Int {
        let tmdb = seasons.filter { $0.key > 0 }
        guard !tmdb.isEmpty, !local.isEmpty else { return 0 }
        let total = tmdb.values.reduce(0, +)
        let maxSeason = tmdb.keys.max() ?? 1
        var s = 0, allFit = true
        for (sn, maxEp) in local where sn > 0 {
            if let n = tmdb[sn] {
                if maxEp <= n + 1 { s += 4 }
                else if maxEp <= total + 1 { allFit = false }          // 动画绝对集号：第 101 集记在第 1 季
                else { s -= 20; allFit = false }
            } else if sn > maxSeason {
                s -= sn > 1 ? 30 : 0; allFit = false
            } else { allFit = false }
        }
        if allFit { s += 6 }
        return max(-40, min(18, s))
    }
}

/// 搜索的结果：直接认的、要用户确认的、什么都没有。
enum MatchOutcome: Sendable {
    case match(TMDBMatch)
    case pending([TMDBMatch])
    case none
    var match: TMDBMatch? { if case .match(let m) = self { return m }; return nil }
}

/// 待确认的条目：条目 id → 最多 3 个候选。线程安全，存在 UserDefaults。
final class PendingMatches: @unchecked Sendable {
    static let shared = PendingMatches()
    private static let key = "lib.pendingMatches"
    private let lock = NSLock()
    private var map: [String: [TMDBMatch]]

    private init() {
        map = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: [TMDBMatch]].self, from: $0) } ?? [:]
    }
    private func persist() {
        let d = try? JSONEncoder().encode(map)
        UserDefaults.standard.set(d, forKey: Self.key)
    }
    var all: [String: [TMDBMatch]] { lock.lock(); defer { lock.unlock() }; return map }
    var count: Int { lock.lock(); defer { lock.unlock() }; return map.count }
    func set(_ id: String, _ cands: [TMDBMatch]) {
        lock.lock(); map[id] = Array(cands.prefix(3)); persist(); lock.unlock()
    }
    func clear(_ id: String) {
        lock.lock()
        if map.removeValue(forKey: id) != nil { persist() }
        lock.unlock()
    }
    /// 去掉已经不在片库里的条目。
    func prune(keeping ids: Set<String>) {
        lock.lock()
        let before = map.count
        map = map.filter { ids.contains($0.key) }
        if map.count != before { persist() }
        lock.unlock()
    }
}

/// Bangumi（bgm.tv 公开接口）：动画的中文名 / 原名 / 开播年份比 TMDB 全，用来给 TMDB 换一个更准的搜索词。
enum Bangumi {
    struct Hit: Sendable { var name: String; var nameCN: String; var year: Int? }

    static func search(_ q: String) async -> [Hit] {
        guard let enc = q.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))),
              let url = URL(string: "https://api.bgm.tv/search/subject/\(enc)?type=2&responseGroup=small&max_results=6") else { return [] }
        var r = URLRequest(url: url, timeoutInterval: 12)
        r.setValue("HarkPlayer/1.0 (https://github.com/jaksonou0315-hub/HarkPlayer)", forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (d, resp) = try? await HTTP.metaSession.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let list = o["list"] as? [[String: Any]] else { return [] }
        return list.compactMap { x in
            let name = (x["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let cn = (x["name_cn"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty || !cn.isEmpty else { return nil }
            let y = (x["air_date"] as? String).flatMap { Int($0.prefix(4)) }
            return Hit(name: name, nameCN: cn, year: (y ?? 0) > 1900 ? y : nil)
        }
    }

    /// 和片名最像的一条（中文名或原名相同 / 包含），年份对得上优先。
    static func best(_ q: String, year: Int?) async -> Hit? {
        let nq = MatchScore.norm(q)
        var best: (Hit, Int)?
        for h in await search(q) {
            var s = 0
            let a = MatchScore.norm(h.nameCN), b = MatchScore.norm(h.name)
            if a == nq || b == nq { s += 4 } else if (!a.isEmpty && (a.contains(nq) || nq.contains(a))) || (!b.isEmpty && (b.contains(nq) || nq.contains(b))) { s += 2 }
            if let y = year, let hy = h.year { s += hy == y ? 3 : abs(hy - y) == 1 ? 1 : -3 }
            if best == nil || s > best!.1 { best = (h, s) }
        }
        guard let b = best, b.1 >= 2 else { return nil }
        return b.0
    }
}
