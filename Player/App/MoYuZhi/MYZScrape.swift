import SwiftUI
import UIKit

// MARK: - 1.23.265 墨与纸 · 漫画元数据刮削（5 源回退链）
//
// 字段：封面、标题/别名、作者、简介、标签、评分、连载状态。只做数据层（经 MYZBridge / Library 接入），界面不动。
// 顺序（前面的源已有的字段不被后面的覆盖）：
//   1. 本地 ComicInfo.xml（导入时 ComicInfo.apply / 网盘漫画 ReadingMeta.ci，调用方作为「已知」传进来，永不覆盖）
//   2. Bangumi api.bgm.tv（type=1 书籍，排除小说）——网盘漫画阅读通道已查过（matched / notFound）时不再重复
//   3. MangaUpdates api.mangaupdates.com/v1（公开只读）
//   4. AniList graphql.anilist.co
//   5. MangaDex api.mangadex.org
// 全部不登录。每个请求 5 秒超时（整次 8 秒），连不上 / 429 / 5xx / 返回不是 JSON = 这一源这次跳过，不写任何记录，
// 该源 2 分钟内其它书也直接跳过（免得 VPN 没开时每本书都等满超时），下次（开 VPN 后）自动重试。
// 源确实回了但没有可信匹配 = miss，3 天后再试。匹配成功的结果按源分别缓存（Caches/myz-scrape/records.json，
// 封面缓存成 JPEG 在 Caches/myz-scrape/covers），合并在读取时按顺序现算，所以晚到的高优先级源也能正确接管。
// 中文优先：标题 / 作者 / 简介，若前序源给的不是中文（罗马字、英文），后面源有中文版本就用中文（本地 ComicInfo 除外）；
// 英文标签按对照表转中文，对不上的英文标签丢掉。匹配用 YUEZhFold 折叠键（简繁、全半角、大小写、标点）+ 各源别名。
// 不接任何盗版站。

// MARK: - 数据

struct MYZScrapePart: Codable, Hashable {
    var id: String = ""                 // 源内 id（bgm:8491 / mu:23393951235 / al:53390 / md:uuid）
    var title: String?                  // 这一源能给的最好标题（有中文给中文）
    var original: String?               // 原名（日文 / 韩文 / 罗马字）
    var aliases: [String] = []
    var authors: [String] = []
    var summary: String?
    var tags: [String] = []
    var score: Double?                  // 0–10
    var status: String?                 // 连载中 / 已完结 / 休刊 / 已腰斩 / 未开始
    var cover: String?
    var year: Int?
}

struct MYZScrapeRecord: Codable {
    var parts: [String: MYZScrapePart] = [:]    // 源 → 结果（只存成功匹配的）
    var miss: [String: Date] = [:]              // 源回了但没有可信匹配
    var coverURL: String?                       // 已缓存封面对应的网址
    var coverFile: String?                      // Caches/myz-scrape/covers 里的文件名
    var updated = Date()
}

/// 合并后的结果
struct MYZScraped {
    var title: String?
    var aliases: [String] = []
    var author: String?
    var summary: String?
    var tags: [String]?
    var score: Double?
    var status: String?
    var cover: String?
    var bangumiID: Int?
    var from: [String: String] = [:]            // 字段 → 来源（local / bangumi / mangaupdates / anilist / mangadex）

}

/// 一本书的一次刮削请求
struct MYZScrapeQuery {
    var key: String                     // 网盘漫画 = ReadBook id；本机导入 = "local|<uuid>"
    var names: [String]                 // 书名、ComicInfo Series、已知中文名 / 原名
    var original: String? = nil         // 已知原名（国际站优先拿它搜）
    var authors: [String] = []
    var year: Int? = nil
    var known = MYZScrapePart()         // 第 1 层（ComicInfo / 已有资料）
    var locked: Set<String> = []        // known 里来自 ComicInfo 的字段：title author summary tags
    var skipBangumi = false
    var wantCover = false               // 没有自己的封面时才算「缺封面」
}

enum MYZSource: String, CaseIterable {
    case bangumi, mangaupdates, anilist, mangadex
}

// MARK: - 网络（短超时）

enum MYZNet {
    /// Bangumi 要求的 UA 格式：开发者/应用名/版本 (主页)
    static let ua: String = {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.23"
        return "jaksonou0315-hub/HarkPlayer/\(v) (https://github.com/jaksonou0315-hub/HarkPlayer)"
    }()
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 5
        c.timeoutIntervalForResource = 8
        c.waitsForConnectivity = false
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.httpAdditionalHeaders = ["User-Agent": ua, "Accept": "application/json"]
        return URLSession(configuration: c)
    }()
    static let bangumiGate = ReadRateGate(interval: 1.1)
    static let muGate = ReadRateGate(interval: 1.0)
    static let mdGate = ReadRateGate(interval: 0.3)      // MangaDex 限 5 次/秒

    enum Outcome { case ok(Any), unreachable, miss }

    /// 连不上 / 超时 / 429 / 5xx / 不是 JSON → unreachable（不记录）；其它 4xx → miss
    static func json(_ req: URLRequest, gate: ReadRateGate) async -> Outcome {
        await gate.wait()
        var r = req
        r.setValue(ua, forHTTPHeaderField: "User-Agent")
        r.timeoutInterval = 5
        guard let (d, resp) = try? await session.data(for: r), let h = resp as? HTTPURLResponse else { return .unreachable }
        if h.statusCode == 429 || h.statusCode >= 500 {
            await gate.backoff(h.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 10)
            return .unreachable
        }
        if h.statusCode >= 400 { return .miss }
        guard let o = try? JSONSerialization.jsonObject(with: d) else { return .unreachable }
        return .ok(o)
    }

    static func post(_ url: String, _ body: [String: Any]) -> URLRequest {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return r
    }

    static func image(_ url: String) async -> UIImage? {
        guard let u = URL(string: url) else { return nil }
        var r = URLRequest(url: u, timeoutInterval: 8)
        r.setValue(ua, forHTTPHeaderField: "User-Agent")
        r.setValue("image/*", forHTTPHeaderField: "Accept")
        guard let (d, resp) = try? await session.data(for: r), ((resp as? HTTPURLResponse)?.statusCode ?? 500) < 400, d.count > 1000 else { return nil }
        return await Task.detached(priority: .utility) { ReadImage.downsample(data: d, maxPixel: 1200) }.value
    }
}

// MARK: - 文字工具

enum MYZText {
    static func han(_ s: String) -> Int { s.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }.count }
    static func kana(_ s: String) -> Int { s.unicodeScalars.filter { (0x3040...0x30FF).contains($0.value) }.count }
    static func hangul(_ s: String) -> Int { s.unicodeScalars.filter { (0xAC00...0xD7AF).contains($0.value) }.count }

    /// 中文标题：有汉字，没有假名 / 韩文
    static func isChineseTitle(_ s: String) -> Bool { han(s) > 0 && kana(s) == 0 && hangul(s) == 0 }
    /// 中文简介：汉字够多、假名很少
    static func isChineseText(_ s: String) -> Bool { let h = han(s); return h >= 8 && kana(s) * 4 < h && hangul(s) * 4 < h }
    /// 作者名：汉字 / 假名写法（諫山創）优先于罗马字（ISAYAMA Hajime）
    static func isCJKName(_ s: String) -> Bool { han(s) + kana(s) > 0 }

    static func clean(_ s: String?) -> String? {
        guard let s else { return nil }
        let t = Metadata.stripHTML(s.replacingOccurrences(of: "\r\n", with: "\n"))
            .replacingOccurrences(of: "\u{3000}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// MangaUpdates / MangaDex 的 Markdown 简介：去掉链接、加粗、标题，以及后面的「Original / Official / Notes」附加段
    static func markdown(_ s: String?) -> String? {
        guard var t = s else { return nil }
        for cut in ["\n**Original", "\n**Official", "\n##### ", "\n---", "\n\n**Links", "\n\n**Notes"] {
            if let r = t.range(of: cut) { t = String(t[..<r.lowerBound]) }
        }
        t = t.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\*\*|__|^#+\s*"#, with: "", options: .regularExpression)
        return clean(t)
    }

    static func uniq(_ a: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for s in a {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            let k = YUEZhFold.fold(t)
            guard !t.isEmpty, !k.isEmpty, !seen.contains(k) else { continue }
            seen.insert(k); out.append(t)
        }
        return out
    }

    /// 英文类型 / 标签 → 中文（对不上的丢掉，中文界面里不混英文标签）
    static let genre: [String: String] = [
        "action": "动作", "adventure": "冒险", "comedy": "喜剧", "drama": "剧情", "fantasy": "奇幻", "horror": "恐怖",
        "mystery": "悬疑", "psychological": "心理", "romance": "恋爱", "sci-fi": "科幻", "science fiction": "科幻",
        "slice of life": "日常", "sports": "运动", "supernatural": "超自然", "thriller": "惊悚", "mecha": "机战",
        "music": "音乐", "ecchi": "擦边", "historical": "历史", "school life": "校园", "shounen": "少年", "shoujo": "少女",
        "seinen": "青年", "josei": "女性向", "martial arts": "格斗", "tragedy": "悲剧", "harem": "后宫", "reverse harem": "逆后宫",
        "isekai": "异世界", "gender bender": "性转", "genderswap": "性转", "yaoi": "耽美", "boys' love": "耽美", "shounen ai": "耽美",
        "yuri": "百合", "girls' love": "百合", "shoujo ai": "百合", "mature": "成人", "adult": "成人", "smut": "成人", "hentai": "成人",
        "award winning": "获奖", "monsters": "怪物", "medical": "医疗", "cooking": "美食", "gourmet": "美食", "crime": "犯罪",
        "military": "军事", "philosophical": "哲学", "superhero": "超级英雄", "magic": "魔法", "magical girls": "魔法少女",
        "mahou shoujo": "魔法少女", "survival": "生存", "time travel": "穿越", "post-apocalyptic": "末世", "vampires": "吸血鬼",
        "zombies": "丧尸", "demons": "恶魔", "ghosts": "灵异", "reincarnation": "转生", "villainess": "恶役千金",
        "office workers": "职场", "video games": "游戏", "delinquents": "不良", "wuxia": "武侠", "oneshot": "短篇",
        "doujinshi": "同人", "long strip": "条漫", "full color": "全彩", "web comic": "网漫", "adaptation": "改编",
        "space": "太空", "dystopian": "反乌托邦", "war": "战争", "detective": "侦探", "police": "警察", "idol": "偶像",
        "school": "校园", "family": "家庭", "animals": "动物", "samurai": "武士", "ninja": "忍者", "aliens": "外星人",
        "lolicon": "成人", "shotacon": "成人", "gyaru": "辣妹", "cultivation": "修仙",
    ]
    static func zhTags(_ en: [String]) -> [String] { uniq(en.compactMap { genre[$0.lowercased()] }) }

    static func status(_ s: String?) -> String? {
        guard let s = s?.lowercased() else { return nil }
        if s.contains("complete") || s.contains("finished") || s.contains("ended") { return "已完结" }
        if s.contains("hiatus") { return "休刊" }
        if s.contains("cancel") || s.contains("discontinued") || s.contains("axed") { return "已腰斩" }
        if s.contains("not_yet") || s.contains("not yet") { return "未开始" }
        if s.contains("ongoing") || s.contains("releasing") { return "连载中" }
        return nil
    }
}

// MARK: - 匹配（简繁折叠 + 别名）

enum MYZMatch {
    /// 0…1
    static func sim(_ a: String, _ b: String) -> Double {
        let x = YUEZhFold.fold(a), y = YUEZhFold.fold(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        if x == y { return 1 }
        if x.contains(y) || y.contains(x) {
            let r = Double(min(x.count, y.count)) / Double(max(x.count, y.count))
            return r >= 0.5 ? 0.7 + 0.25 * r : r
        }
        return dice(x, y)
    }
    static func best(_ ids: [String], _ names: [String]) -> Double {
        var b = 0.0
        for i in ids { for n in names { b = max(b, sim(i, n)); if b >= 1 { return 1 } } }
        return b
    }
    static func authorHit(_ known: [String], _ cand: [String]) -> Bool {
        let k = known.flatMap(YUEZhFold.people).map(YUEZhFold.fold).filter { $0.count >= 2 }
        let c = cand.flatMap(YUEZhFold.people).map(YUEZhFold.fold).filter { $0.count >= 2 }
        return k.contains { a in c.contains { b in a == b || a.contains(b) || b.contains(a) } }
    }
    private static func dice(_ a: String, _ b: String) -> Double {
        func grams(_ s: String) -> [String: Int] {
            let c = Array(s)
            guard c.count > 1 else { return [s: 1] }
            var g: [String: Int] = [:]
            for i in 0..<(c.count - 1) { g[String(c[i...i + 1]), default: 0] += 1 }
            return g
        }
        let x = grams(a), y = grams(b)
        var inter = 0
        for (k, v) in x { inter += min(v, y[k] ?? 0) }
        let tot = x.values.reduce(0, +) + y.values.reduce(0, +)
        return tot == 0 ? 0 : 2 * Double(inter) / Double(tot)
    }

    struct Cand<T> { let item: T; let id: String; let score: Double; let evidence: Bool }
    /// 自动采用：名字 ≥0.95 且（作者 / 年份对得上）；或名字完全一致且这一批里没有别的 ≥0.95 的候选
    static func decide<T>(_ list: [Cand<T>]) -> T? {
        let sorted = list.sorted { $0.score > $1.score }
        guard let top = sorted.first, top.score >= 0.95 else { return nil }
        if let e = sorted.first(where: { $0.score >= 0.95 && $0.evidence }) { return e.item }
        let strong = Set(sorted.filter { $0.score >= 0.95 }.map(\.id))       // 多个查询词搜到同一条只算一个
        return top.score >= 0.999 && strong.count == 1 ? top.item : nil
    }
}

// MARK: - 各源

enum MYZSources {
    enum Result { case found(MYZScrapePart), miss, unreachable }

    struct Ident {
        var names: [String]
        var originals: [String]
        var authors: [String]
        var year: Int?
        func queries(intl: Bool) -> [String] {
            var out: [String] = []
            let base = intl ? originals + names : names + originals
            for n in base {
                for v in YUEZhFold.variants(n) where !out.contains(v) { out.append(v) }
            }
            return Array(out.prefix(3))
        }
        func evidence(authors cand: [String], year cy: Int?) -> Bool {
            if !authors.isEmpty, !cand.isEmpty, MYZMatch.authorHit(authors, cand) { return true }
            if let y = year, let c = cy, abs(y - c) <= 1 { return true }
            return false
        }
    }

    static func fetch(_ s: MYZSource, _ id: Ident) async -> Result {
        switch s {
        case .bangumi: return await bangumi(id)
        case .mangaupdates: return await mangaUpdates(id)
        case .anilist: return await aniList(id)
        case .mangadex: return await mangaDex(id)
        }
    }

    private static func year(_ s: String?) -> Int? { s.flatMap { Int($0.prefix(4)) } }

    // MARK: Bangumi（搜索结果本身就带简介 / 标签 / 评分 / 封面 / infobox，不用再查详情）

    static func bangumi(_ id: Ident) async -> Result {
        var cands: [MYZMatch.Cand<[String: Any]>] = []
        var answered = false
        search: for q in id.queries(intl: false) {
            let req = MYZNet.post("https://api.bgm.tv/v0/search/subjects?limit=10", ["keyword": q, "sort": "match", "filter": ["type": [1]]])
            switch await MYZNet.json(req, gate: MYZNet.bangumiGate) {
            case .unreachable: if !answered { return .unreachable }; continue
            case .miss: answered = true; continue
            case .ok(let o):
                answered = true
                for x in (o as? [String: Any])?["data"] as? [[String: Any]] ?? [] {
                    guard x["id"] is Int, (x["platform"] as? String) != "小说" else { continue }
                    let info = x["infobox"] as? [[String: Any]] ?? []
                    let names = [x["name"] as? String, x["name_cn"] as? String].compactMap { $0 } + BgmAPI.infoValues(info, BgmAPI.aliasKeys)
                    let sc = MYZMatch.best(id.names + id.originals, names)
                    let ev = id.evidence(authors: BgmAPI.infoValues(info, ["作者", "作画", "原作"]), year: year(x["date"] as? String))
                    cands.append(.init(item: x, id: "\(x["id"] ?? "")", score: sc, evidence: ev))
                }
                if MYZMatch.decide(cands) != nil { break search }
            }
        }
        guard let x = MYZMatch.decide(cands), let sid = x["id"] as? Int else { return answered ? .miss : .unreachable }
        let info = x["infobox"] as? [[String: Any]] ?? []
        var p = MYZScrapePart(id: "bgm:\(sid)")
        let name = x["name"] as? String, cn = (x["name_cn"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        p.title = cn ?? name
        p.original = name
        p.aliases = MYZText.uniq([name, cn].compactMap { $0 } + BgmAPI.infoValues(info, BgmAPI.aliasKeys))
        p.authors = MYZText.uniq(BgmAPI.infoValues(info, ["作者", "作画", "原作", "脚本"]))
        p.summary = MYZText.clean(x["summary"] as? String)
        let skip = Set(["漫画", "日本", "日漫", "单行本", "连载", "未完结", "已完结", "完结"].map(YUEZhFold.fold) + p.aliases.map(YUEZhFold.fold) + p.authors.map(YUEZhFold.fold))
        p.tags = Array(((x["tags"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
            .filter { t in !skip.contains(YUEZhFold.fold(t)) && !t.allSatisfy(\.isNumber) && t.count <= 8 }.prefix(8))
        let rating = x["rating"] as? [String: Any]
        let sc = (rating?["score"] as? Double) ?? Double(rating?["score"] as? Int ?? 0)
        p.score = sc > 0 ? sc : nil
        // Bangumi 没有正式的连载状态字段：infobox 有「结束」才算已完结，其余留给后面的源
        if BgmAPI.infoValues(info, ["结束", "完结"]).first.map({ !$0.isEmpty }) == true { p.status = "已完结" }
        let imgs = x["images"] as? [String: Any]
        p.cover = (imgs?["large"] as? String) ?? (x["image"] as? String)
        p.year = year(x["date"] as? String)
        return .found(p)
    }

    // MARK: MangaUpdates（搜索 → 详情拿作者 / 状态 / 别名）

    static func mangaUpdates(_ id: Ident) async -> Result {
        var cands: [MYZMatch.Cand<[String: Any]>] = []
        var answered = false
        search: for q in id.queries(intl: true) {
            let req = MYZNet.post("https://api.mangaupdates.com/v1/series/search", ["search": q, "perpage": 10])
            switch await MYZNet.json(req, gate: MYZNet.muGate) {
            case .unreachable: if !answered { return .unreachable }; continue
            case .miss: answered = true; continue
            case .ok(let o):
                answered = true
                for r in (o as? [String: Any])?["results"] as? [[String: Any]] ?? [] {
                    guard let rec = r["record"] as? [String: Any], rec["series_id"] != nil else { continue }
                    let type = (rec["type"] as? String ?? "").lowercased()
                    if type.contains("novel") { continue }
                    let names = [rec["title"] as? String, r["hit_title"] as? String].compactMap { $0 }
                    let y = (rec["year"] as? String).flatMap { Int($0.prefix(4)) } ?? (rec["year"] as? Int)
                    cands.append(.init(item: r, id: "\(rec["series_id"] ?? "")", score: MYZMatch.best(id.names + id.originals, names), evidence: id.evidence(authors: [], year: y)))
                }
                if MYZMatch.decide(cands) != nil { break search }
            }
        }
        guard let r = MYZMatch.decide(cands), let rec = r["record"] as? [String: Any],
              let sid = (rec["series_id"] as? NSNumber)?.stringValue ?? (rec["series_id"] as? String), !sid.isEmpty else {
            return answered ? .miss : .unreachable
        }
        var p = MYZScrapePart(id: "mu:\(sid)")
        let hit = r["hit_title"] as? String
        p.original = rec["title"] as? String
        p.summary = MYZText.markdown(rec["description"] as? String)
        p.score = (rec["bayesian_rating"] as? Double).flatMap { $0 > 0 ? $0 : nil }
        p.cover = ((rec["image"] as? [String: Any])?["url"] as? [String: Any])?["original"] as? String
        p.tags = MYZText.zhTags(((rec["genres"] as? [[String: Any]]) ?? []).compactMap { $0["genre"] as? String })
        p.year = (rec["year"] as? String).flatMap { Int($0.prefix(4)) }
        var aliases = [p.original, hit].compactMap { $0 }
        // 详情（作者、状态、全部别名）；拿不到就用搜索结果里有的
        if case .ok(let o) = await MYZNet.json(URLRequest(url: URL(string: "https://api.mangaupdates.com/v1/series/\(sid)")!), gate: MYZNet.muGate),
           let d = o as? [String: Any] {
            aliases += ((d["associated"] as? [[String: Any]]) ?? []).compactMap { $0["title"] as? String }
            p.authors = MYZText.uniq(((d["authors"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String })
            if d["completed"] as? Bool == true { p.status = "已完结" } else { p.status = MYZText.status(d["status"] as? String) }
            if p.status == nil, let s = d["status"] as? String, !s.isEmpty, d["completed"] as? Bool == false { p.status = "连载中" }
            if p.score == nil { p.score = (d["bayesian_rating"] as? Double).flatMap { $0 > 0 ? $0 : nil } }
        }
        p.aliases = MYZText.uniq(aliases)
        p.title = p.aliases.first(where: MYZText.isChineseTitle) ?? p.original
        return .found(p)
    }

    // MARK: AniList

    private static let aniQuery = "query($s:String){Page(perPage:8){media(search:$s,type:MANGA,format_not:NOVEL){id title{romaji native english} synonyms status countryOfOrigin coverImage{extraLarge large} description(asHtml:false) averageScore startDate{year} genres staff(perPage:6){edges{role node{name{full native}}}}}}}"

    static func aniList(_ id: Ident) async -> Result {
        var cands: [MYZMatch.Cand<[String: Any]>] = []
        var answered = false
        search: for q in id.queries(intl: true) {
            var req = MYZNet.post("https://graphql.anilist.co", ["query": aniQuery, "variables": ["s": q]])
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            switch await MYZNet.json(req, gate: ReadNet.anilist) {
            case .unreachable: if !answered { return .unreachable }; continue
            case .miss: answered = true; continue
            case .ok(let o):
                answered = true
                let list = (((o as? [String: Any])?["data"] as? [String: Any])?["Page"] as? [String: Any])?["media"] as? [[String: Any]] ?? []
                for x in list {
                    guard x["id"] is Int else { continue }
                    cands.append(.init(item: x, id: "\(x["id"] ?? "")", score: MYZMatch.best(id.names + id.originals, aniNames(x)),
                                       evidence: id.evidence(authors: aniStaff(x), year: (x["startDate"] as? [String: Any])?["year"] as? Int)))
                }
                if MYZMatch.decide(cands) != nil { break search }
            }
        }
        guard let x = MYZMatch.decide(cands), let aid = x["id"] as? Int else { return answered ? .miss : .unreachable }
        var p = MYZScrapePart(id: "al:\(aid)")
        let t = x["title"] as? [String: Any] ?? [:]
        let native = t["native"] as? String
        p.original = native ?? (t["romaji"] as? String)
        p.aliases = MYZText.uniq(aniNames(x))
        let cn = (x["countryOfOrigin"] as? String).map { ["CN", "TW", "HK"].contains($0) } == true ? native : nil
        p.title = cn.flatMap { MYZText.isChineseTitle($0) ? $0 : nil } ?? p.aliases.first(where: MYZText.isChineseTitle) ?? p.original
        p.authors = MYZText.uniq(aniStaff(x))
        p.summary = MYZText.clean(x["description"] as? String)
        if let sc = x["averageScore"] as? Int, sc > 0 { p.score = Double(sc) / 10 }
        p.status = MYZText.status(x["status"] as? String)
        p.tags = MYZText.zhTags(x["genres"] as? [String] ?? [])
        let img = x["coverImage"] as? [String: Any]
        p.cover = (img?["extraLarge"] as? String) ?? (img?["large"] as? String)
        p.year = (x["startDate"] as? [String: Any])?["year"] as? Int
        return .found(p)
    }
    private static func aniNames(_ x: [String: Any]) -> [String] {
        let t = x["title"] as? [String: Any] ?? [:]
        return [t["native"] as? String, t["romaji"] as? String, t["english"] as? String].compactMap { $0 } + (x["synonyms"] as? [String] ?? [])
    }
    private static func aniStaff(_ x: [String: Any]) -> [String] {
        let edges = (x["staff"] as? [String: Any])?["edges"] as? [[String: Any]] ?? []
        return edges.compactMap { e -> String? in
            let role = (e["role"] as? String ?? "").lowercased()
            guard role.contains("story") || role.contains("art") || role.contains("original") else { return nil }
            let n = (e["node"] as? [String: Any])?["name"] as? [String: Any]
            return (n?["native"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (n?["full"] as? String)
        }
    }

    // MARK: MangaDex（标题 / 别名 / 简介有 zh、zh-hk 就用；评分走 statistics）

    static func mangaDex(_ id: Ident) async -> Result {
        var cands: [MYZMatch.Cand<[String: Any]>] = []
        var answered = false
        search: for q in id.queries(intl: true) {
            var c = URLComponents(string: "https://api.mangadex.org/manga")!
            c.queryItems = [URLQueryItem(name: "title", value: q), URLQueryItem(name: "limit", value: "10"),
                            URLQueryItem(name: "includes[]", value: "cover_art"), URLQueryItem(name: "includes[]", value: "author"),
                            URLQueryItem(name: "includes[]", value: "artist"),
                            URLQueryItem(name: "contentRating[]", value: "safe"), URLQueryItem(name: "contentRating[]", value: "suggestive"),
                            URLQueryItem(name: "contentRating[]", value: "erotica")]
            guard let u = c.url else { continue }
            switch await MYZNet.json(URLRequest(url: u), gate: MYZNet.mdGate) {
            case .unreachable: if !answered { return .unreachable }; continue
            case .miss: answered = true; continue
            case .ok(let o):
                answered = true
                for m in (o as? [String: Any])?["data"] as? [[String: Any]] ?? [] {
                    guard m["id"] is String, let a = m["attributes"] as? [String: Any] else { continue }
                    cands.append(.init(item: m, id: m["id"] as? String ?? "", score: MYZMatch.best(id.names + id.originals, mdNames(a)),
                                       evidence: id.evidence(authors: mdPeople(m), year: a["year"] as? Int)))
                }
                if MYZMatch.decide(cands) != nil { break search }
            }
        }
        guard let m = MYZMatch.decide(cands), let mid = m["id"] as? String, let a = m["attributes"] as? [String: Any] else {
            return answered ? .miss : .unreachable
        }
        var p = MYZScrapePart(id: "md:\(mid)")
        let title = a["title"] as? [String: String] ?? [:]
        let alt = a["altTitles"] as? [[String: String]] ?? []
        func altLang(_ l: String) -> String? { alt.first(where: { $0[l] != nil })?[l] }
        p.original = altLang("ja") ?? altLang("ko") ?? title["ja"] ?? title["ja-ro"] ?? title["en"] ?? title.values.first
        let zh = title["zh"] ?? title["zh-hk"] ?? altLang("zh") ?? altLang("zh-hk")
        p.title = zh ?? p.original
        p.aliases = MYZText.uniq(mdNames(a))
        let desc = a["description"] as? [String: String] ?? [:]
        p.summary = MYZText.markdown(desc["zh"] ?? desc["zh-hk"] ?? desc["en"] ?? desc.values.first)
        p.status = MYZText.status(a["status"] as? String)
        p.year = a["year"] as? Int
        p.tags = MYZText.zhTags(((a["tags"] as? [[String: Any]]) ?? []).compactMap {
            (($0["attributes"] as? [String: Any])?["name"] as? [String: String])?["en"]
        })
        p.authors = MYZText.uniq(mdPeople(m))
        let rel = m["relationships"] as? [[String: Any]] ?? []
        if let f = rel.first(where: { $0["type"] as? String == "cover_art" }).flatMap({ ($0["attributes"] as? [String: Any])?["fileName"] as? String }) {
            p.cover = "https://uploads.mangadex.org/covers/\(mid)/\(f).512.jpg"
        }
        if case .ok(let o) = await MYZNet.json(URLRequest(url: URL(string: "https://api.mangadex.org/statistics/manga/\(mid)")!), gate: MYZNet.mdGate),
           let st = ((o as? [String: Any])?["statistics"] as? [String: Any])?[mid] as? [String: Any],
           let r = st["rating"] as? [String: Any] {
            let v = (r["bayesian"] as? Double) ?? (r["average"] as? Double) ?? 0
            if v > 0 { p.score = (v * 10).rounded() / 10 }
        }
        return .found(p)
    }
    private static func mdNames(_ a: [String: Any]) -> [String] {
        let t = Array((a["title"] as? [String: String] ?? [:]).values)
        let alt = (a["altTitles"] as? [[String: String]] ?? []).flatMap { Array($0.values) }
        return t + alt
    }
    private static func mdPeople(_ m: [String: Any]) -> [String] {
        ((m["relationships"] as? [[String: Any]]) ?? []).compactMap { r -> String? in
            guard let t = r["type"] as? String, t == "author" || t == "artist" else { return nil }
            return (r["attributes"] as? [String: Any])?["name"] as? String
        }
    }
}

// MARK: - 刮削器（串行队列 + 缓存）

@MainActor @Observable
final class MYZScraper {
    static let shared = MYZScraper()
    static let updated = Notification.Name("MYZScraper.updated")

    nonisolated static let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("myz-scrape", isDirectory: true)
        try? FileManager.default.createDirectory(at: d.appendingPathComponent("covers", isDirectory: true), withIntermediateDirectories: true)
        return d
    }()
    nonisolated private static var file: URL { dir.appendingPathComponent("records.json") }
    nonisolated private static func coverPath(_ name: String) -> URL { dir.appendingPathComponent("covers", isDirectory: true).appendingPathComponent(name) }

    private(set) var records: [String: MYZScrapeRecord] = [:]
    private var queue: [MYZScrapeQuery] = []
    private var running = false
    private var inflight: Set<String> = []
    // 933 自动刮削进度/结果：离页也能在阅读频道看到
    var busyCount933: Int { queue.count + inflight.count }
    private(set) var result933: String? = nil
    private(set) var resultSeq933 = 0
    private var batchDone933 = 0
    private var batchMiss933 = 0
    private var cooldown: [String: Date] = [:]       // 这本书这次有源连不上：10 分钟内不再排队（只在内存）
    private var down: [MYZSource: Date] = [:]        // 这个源刚连不上：2 分钟内其它书也跳过（只在内存）
    private let missTTL: TimeInterval = 3 * 86400

    /// 940 records.json 损坏提示；备份失败时暂停写，绝不覆盖原件
    private(set) var corruptNotice940: String?
    private var saveBlocked940 = false

    private init() {
        // 940 文件在但解不出 = 损坏：时间戳备份原件+逐条抢救+明说。
        // 原来静默当空缓存，下一次 save 直接覆盖，全部刮削匹配（含封面缓存记录）清零
        if let d = try? Data(contentsOf: Self.file) {
            if let m = try? JSONDecoder().decode([String: MYZScrapeRecord].self, from: d) {
                records = m
            } else {
                let dec = JSONDecoder()
                let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
                for (k, v) in obj {
                    if let data = try? JSONSerialization.data(withJSONObject: v),
                       let r = try? dec.decode(MYZScrapeRecord.self, from: data) { records[k] = r }
                }
                do {
                    let bak = try YUECorruptBackup937.backup(Self.file)
                    corruptNotice940 = "漫画刮削缓存损坏，已备份原件（\(bak?.lastPathComponent ?? "备份")），抢救回 \(records.count) 条匹配记录。备份不会自动删除。"
                } catch {
                    saveBlocked940 = true
                    corruptNotice940 = "漫画刮削缓存损坏且备份失败（\(error.localizedDescription)），已暂停写入以免覆盖原件，抢救回 \(records.count) 条匹配记录。"
                }
            }
        } else if FileManager.default.fileExists(atPath: Self.file.path) {
            saveBlocked940 = true
            corruptNotice940 = "漫画刮削缓存读不出来，已暂停写入以免覆盖原件，请重启 App 再试。"
        }
        if let n = corruptNotice940 {
            Task { @MainActor in MYZBridge.library.notice940("刮削缓存", n) }
        }
    }

    // MARK: 读

    func merged(_ key: String, known: MYZScrapePart, locked: Set<String> = []) -> MYZScraped {
        Self.merge(known, locked: locked, records[key])
    }

    /// 合并：known（第 1 层）→ bangumi → mangaupdates → anilist → mangadex；前面有的不被覆盖，中文优先
    nonisolated static func merge(_ known: MYZScrapePart, locked: Set<String>, _ rec: MYZScrapeRecord?) -> MYZScraped {
        typealias L = (src: String, p: MYZScrapePart)
        var layers: [L] = [("local", known)]
        for s in MYZSource.allCases { if let p = rec?.parts[s.rawValue] { layers.append((s.rawValue, p)) } }
        var out = MYZScraped()

        func pick(_ field: String, _ get: (MYZScrapePart) -> String?, chinese: (String) -> Bool) -> (String, String)? {
            let vals = layers.compactMap { l -> (String, String)? in
                guard let v = get(l.p), !v.isEmpty else { return nil }
                return (l.src, v)
            }
            guard let first = vals.first else { return nil }
            if (first.0 == "local" && locked.contains(field)) || chinese(first.1) { return first }
            return vals.first(where: { chinese($0.1) }) ?? first
        }
        if let r = pick("title", { $0.title }, chinese: MYZText.isChineseTitle) { out.title = r.1; out.from["title"] = r.0 }
        if let r = pick("summary", { $0.summary }, chinese: MYZText.isChineseText) { out.summary = r.1; out.from["summary"] = r.0 }
        if let r = pick("author", { $0.authors.isEmpty ? nil : $0.authors.joined(separator: " / ") }, chinese: MYZText.isCJKName) {
            out.author = r.1; out.from["author"] = r.0
        }
        if let l = layers.first(where: { !$0.p.tags.isEmpty }) { out.tags = Array(l.p.tags.prefix(8)); out.from["tags"] = l.src }
        // 940 评分取第一层有值的（known 在最前）：已有评分不被后面源覆盖
        if let l = layers.first(where: { ($0.p.score ?? 0) > 0 }) { out.score = l.p.score; out.from["score"] = l.src }
        if let l = layers.first(where: { $0.p.status != nil }) { out.status = l.p.status; out.from["status"] = l.src }
        if let l = layers.first(where: { ($0.p.cover ?? "").isEmpty == false }) { out.cover = l.p.cover; out.from["cover"] = l.src }
        out.aliases = Array(MYZText.uniq(layers.flatMap { [$0.p.title, $0.p.original].compactMap { $0 } + $0.p.aliases }).prefix(16))
        if let id = rec?.parts[MYZSource.bangumi.rawValue]?.id, id.hasPrefix("bgm:") { out.bangumiID = Int(id.dropFirst(4)) }
        return out
    }

    /// 还缺字段：空着的；或简介只有外文（不是本地 ComicInfo 给的）——继续往后找中文版
    private func missing(_ m: MYZScraped, wantCover: Bool, locked: Set<String> = []) -> Bool {
        if m.author == nil || m.summary == nil || m.tags == nil || m.score == nil || m.status == nil || (wantCover && m.cover == nil) { return true }
        if let s = m.summary, !MYZText.isChineseText(s), !(m.from["summary"] == "local" && locked.contains("summary")) { return true }
        return false
    }

    private func answered(_ rec: MYZScrapeRecord?, _ s: MYZSource) -> Bool {
        if rec?.parts[s.rawValue] != nil { return true }
        if let t = rec?.miss[s.rawValue], Date().timeIntervalSince(t) < missTTL { return true }
        return false
    }

    private func pending(_ q: MYZScrapeQuery) -> [MYZSource] {
        let rec = records[q.key]
        return MYZSource.allCases.filter { s in !answered(rec, s) && !(s == .bangumi && q.skipBangumi) }
    }

    /// 还要不要查：有没回过话的源，且（还缺字段，或 Bangumi 还没查过）
    func needs(_ q: MYZScrapeQuery) -> Bool {
        guard !q.names.allSatisfy({ YUEZhFold.fold($0).isEmpty }), !inflight.contains(q.key) else { return false }
        if let t = cooldown[q.key], Date().timeIntervalSince(t) < 600 { return false }
        let left = pending(q)
        guard !left.isEmpty else { return false }
        return left.contains(.bangumi) || missing(merged(q.key, known: q.known, locked: q.locked), wantCover: q.wantCover, locked: q.locked)
    }

    // MARK: 排队 / 立即查

    func enqueue(_ q: MYZScrapeQuery) {
        guard needs(q), !queue.contains(where: { $0.key == q.key }) else { return }
        if busyCount933 == 0 { batchDone933 = 0; batchMiss933 = 0 }
        queue.append(q)
        guard !running else { return }
        running = true
        Task { @MainActor in
            while !self.queue.isEmpty {
                let next = self.queue.removeFirst()
                await self.run(next)
            }
            self.running = false
            self.publishResult933()
        }
    }

    private func publishResult933() {
        guard busyCount933 == 0, batchDone933 > 0 else { return }
        result933 = batchMiss933 > 0
            ? "自动刮削完成 \(batchDone933) 本，\(batchMiss933) 本没找到/连不上，可在详情里联网匹配"
            : "自动刮削完成 \(batchDone933) 本"
        resultSeq933 += 1
        batchDone933 = 0; batchMiss933 = 0
    }

    /// 本机导入用：直接查完再返回（同一本在查时等它）
    func scrape(_ q: MYZScrapeQuery) async {
        while inflight.contains(q.key) { try? await Task.sleep(nanoseconds: 300_000_000) }
        guard needs(q) else { return }
        if busyCount933 == 0 { batchDone933 = 0; batchMiss933 = 0 }
        queue.removeAll { $0.key == q.key }
        await run(q)
        publishResult933()
    }

    private func run(_ q: MYZScrapeQuery) async {
        guard needs(q) else { return }
        inflight.insert(q.key)
        defer { inflight.remove(q.key); batchDone933 += 1 }
        var rec = records[q.key] ?? MYZScrapeRecord()
        var unreachable = false
        var changed = false
        for s in MYZSource.allCases {
            if answered(rec, s) || (s == .bangumi && q.skipBangumi) { continue }
            // Bangumi 之后：字段都齐了就不再往下查
            if s != .bangumi, !missing(Self.merge(q.known, locked: q.locked, rec), wantCover: q.wantCover, locked: q.locked) { break }
            if let t = down[s], Date().timeIntervalSince(t) < 120 { unreachable = true; continue }
            switch await MYZSources.fetch(s, ident(q, rec)) {
            case .found(let p): rec.parts[s.rawValue] = p; rec.miss[s.rawValue] = nil; changed = true
            case .miss: rec.miss[s.rawValue] = Date(); changed = true
            case .unreachable: down[s] = Date(); unreachable = true
            }
        }
        if unreachable { cooldown[q.key] = Date() } else { cooldown[q.key] = nil }
        // 封面：要的时候按合并结果下载一张，缓存成 JPEG
        let m = Self.merge(q.known, locked: q.locked, rec)
        if q.wantCover, let u = m.cover, rec.coverURL != u || rec.coverFile.map({ !FileManager.default.fileExists(atPath: Self.coverPath($0).path) }) ?? true {
            if let img = await MYZNet.image(u) {
                let name = ReadExt.hash(q.key + "|" + u) + ".jpg"
                let path = Self.coverPath(name)
                let ok = await Task.detached(priority: .utility) { () -> Bool in
                    guard let d = img.jpegData(compressionQuality: 0.85) else { return false }
                    return (try? d.write(to: path, options: .atomic)) != nil
                }.value
                if ok {
                    if let old = rec.coverFile, old != name { try? FileManager.default.removeItem(at: Self.coverPath(old)) }
                    rec.coverURL = u; rec.coverFile = name; changed = true
                }
            }
        }
        // 933 没查到/连不上也计入结果，不装全成功
        if unreachable || (m.author == nil && m.summary == nil && m.tags == nil && m.score == nil) {
            batchMiss933 += 1
        }
        guard changed else { return }
        rec.updated = Date()
        records[q.key] = rec
        save()
        NotificationCenter.default.post(name: Self.updated, object: q.key)
    }

    /// 后面的源用前面已匹配到的名字（尤其 Bangumi 的日文原名）去搜 / 比对
    private func ident(_ q: MYZScrapeQuery, _ rec: MYZScrapeRecord) -> MYZSources.Ident {
        var names = q.names, originals: [String] = [], authors = q.authors
        var year = q.year
        if let o = q.original { originals.append(o) }
        for s in MYZSource.allCases {
            guard let p = rec.parts[s.rawValue] else { continue }
            if let o = p.original { originals.append(o) }
            if let t = p.title { names.append(t) }
            names += p.aliases.filter { MYZText.han($0) + MYZText.kana($0) > 0 }.prefix(6)
            authors += p.authors
            if year == nil { year = p.year }
        }
        return .init(names: MYZText.uniq(names), originals: MYZText.uniq(originals), authors: MYZText.uniq(authors), year: year)
    }

    // MARK: 封面

    /// 已缓存的封面 JPEG；没有就按合并结果现下（短超时）并缓存
    func cover(_ key: String, known: MYZScrapePart = MYZScrapePart()) async -> UIImage? {
        if let f = records[key]?.coverFile, let img = UIImage(contentsOfFile: Self.coverPath(f).path) { return img }
        guard records[key] != nil || known.cover != nil else { return nil }
        let m = merged(key, known: known)
        guard let u = m.cover, let img = await MYZNet.image(u) else { return nil }
        let name = ReadExt.hash(key + "|" + u) + ".jpg"
        let path = Self.coverPath(name)
        let written940 = await Task.detached(priority: .utility) { () -> Bool in
            (try? img.jpegData(compressionQuality: 0.85)?.write(to: path, options: .atomic)) != nil
        }.value
        // 940 缓存没写上就不记 coverFile，不留指向不存在文件的假缓存记录
        if written940 {
            var rec = records[key] ?? MYZScrapeRecord()
            rec.coverURL = u; rec.coverFile = name
            records[key] = rec
            save()
        }
        return img
    }

    // MARK: 存 / 清

    private var saveTask: Task<Void, Never>?
    private func save() {
        if saveBlocked940 {
            // 940 备份此前失败：先重试备份，成功才恢复写入
            do { _ = try YUECorruptBackup937.backup(Self.file); saveBlocked940 = false }
            catch { return }
        }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, !Task.isCancelled else { return }
            let m = self.records, f = Self.file
            Task.detached(priority: .utility) {
                try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
                if let d = try? JSONEncoder().encode(m) { try? d.write(to: f, options: .atomic) }
            }
        }
    }

    func forget(_ key: String) {
        guard let r = records[key] else { return }
        if let f = r.coverFile { try? FileManager.default.removeItem(at: Self.coverPath(f)) }
        records[key] = nil
        save()
    }

    /// 设置 › 存储与缓存 › 漫画元数据缓存
    func clearAll() {
        saveTask?.cancel()
        saveBlocked940 = false; corruptNotice940 = nil   // 940 用户主动清缓存，损坏暂停一并解除
        records = [:]
        cooldown = [:]
        down = [:]
        try? FileManager.default.removeItem(at: Self.dir)
        try? FileManager.default.createDirectory(at: Self.dir.appendingPathComponent("covers", isDirectory: true), withIntermediateDirectories: true)
        NotificationCenter.default.post(name: Self.updated, object: nil)
    }
}
