import SwiftUI
import UIKit

// MARK: - 1.23.193 漫画：系列名清洗 + Bangumi 在线补全 + ComicInfo.xml
// 阅读自己的通道：信息存 Application Support/Reading/meta.json，Bangumi 封面图缓存 Caches/reading-bgm。
// 不读写影视 / 音乐 / 有声书的数据。

/// 文件名 / 文件夹名清洗：去掉卷 / 话编号、汉化组、[..]【..】(..) 标签
enum ReadName {
    private static func re(_ p: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    private static let num = "[0-9０-９零〇一二三四五六七八九十百千两兩]+"
    private static let brackets = re(#"\[[^\]]*\]|【[^】]*】|\([^)]*\)|（[^）]*）|\{[^}]*\}|〔[^〕]*〕"#)
    private static let groups = re(#"\S*(汉化组|漢化組|汉化|漢化|翻译组|翻譯組|字幕组|字幕組|扫图组|掃圖組|嵌字|集云数据|集雲數據|扫图|掃圖|个人汉化|個人漢化)\S*"#)
    private static let volch = re("第\\s*\(num)(\\.\\d+)?\\s*[话話回卷巻册冊集章部篇季]|第\\s*[0-9]+(?![0-9])|季\\s*\(num)|\(num)\\s*[话話卷巻册冊]|\\b(vol|volume|ch|chap|chapter|ep|episode|act|no)\\.?\\s*\\d+(\\.\\d+)?|#\\s*\\d+")
    private static let markers = re(#"(全一[话話]|全[0-9一二三四五六七八九十]+[话話卷巻]|序章|前篇|後篇|后篇|上卷|中卷|下卷|上[册冊巻]|下[册冊巻]|完结|完結|全彩|無修正|无修正|无修|無修|dl版|单行本|單行本|单行|單行|连载|連載|番外篇?|特典|\bend\b|\bfinal\b|\bfin\b)"#)
    /// 1.23.195 附属 / 标记词：只当后缀或卷信息去掉，永远不当书名（清完只剩这些 = 空，用上级文件夹名）
    private static let extras = re(#"(短篇集?|中篇|长篇|長篇|读切|讀切|单话|單話|番外|特别篇|特別篇|特装版|特裝版|爱藏版|愛藏版|新装版|新裝版|完全版|豪华版|豪華版|后记|後記|后日谈|後日談|前言|序言|尾声|尾聲|附录|附錄|彩页|彩頁|扉页|扉頁|插图|插圖|插画|插畫|贺图|賀圖|贺图|设定资料集?|設定資料集?|设定集|設定集|设定|設定|资料|資料|原画集?|原畫集?|画集|畫集|动画化|動畫化|动画|動畫|场景|場景|道具|服装|服裝|人物|角色|合集|合辑|合輯|封面|特典|广告|廣告|外传|外傳|杂志版?|雜誌版?|生肉|熟肉|彩色版?|黑白版?|扫图|掃圖)"#)
    private static let tailExtras = re(#"(短篇集?|番外篇?|特别篇|特別篇|后记|後記|爱藏版|愛藏版|新装版|新裝版|完全版|豪华版|豪華版)$"#)
    private static let tailNum = re(#"(?<=[\p{Han}\p{Hiragana}\p{Katakana}A-Za-z])[0-9０-９]{1,3}$"#)
    private static let digits = re(#"(^|[\s_\-.~])\d{1,4}(\.\d+)?(?=$|[\s_\-.~])"#)
    private static let seps = re(#"[\s_\-.~·・,，、:：|]+"#)

    private static func sub(_ r: NSRegularExpression?, _ s: String, _ t: String = " ") -> String {
        guard let r else { return s }
        return r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }

    /// 只剩系列名（可能是空串：文件名只有卷 / 话编号）
    // 1.23.198 clean / norm 结果缓存（繁简 ICU 转换很贵，扫描分组时同一名字反复算）
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cleanCache: [String: String] = [:]
    nonisolated(unsafe) private static var normCache: [String: String] = [:]
    static func clean(_ raw: String) -> String {
        cacheLock.lock(); let hit = cleanCache[raw]; cacheLock.unlock()
        if let hit { return hit }
        let v = cleanRaw(raw)
        cacheLock.lock(); if cleanCache.count > 20_000 { cleanCache.removeAll() }; cleanCache[raw] = v; cacheLock.unlock()
        return v
    }
    static func norm(_ s: String) -> String {
        cacheLock.lock(); let hit = normCache[s]; cacheLock.unlock()
        if let hit { return hit }
        let v = normRaw(s)
        cacheLock.lock(); if normCache.count > 20_000 { normCache.removeAll() }; normCache[s] = v; cacheLock.unlock()
        return v
    }
    private static func cleanRaw(_ raw: String) -> String {
        let s = cleanKeep(raw)
        // 1.23.195 清完只剩标记词（短篇 / 后记 / 动画化 / 第二季完…）→ 不算名字
        if s.isEmpty { return "" }
        var t = sub(extras, s, " ")
        t = sub(seps, t, " ").trimmingCharacters(in: .whitespaces)
        if t.isEmpty || ["完", "季", "话", "話", "卷", "集", "篇", "上", "下", "中", "版"].contains(t) { return "" }
        // 只在末尾的标记词才去掉（「XX短篇集」→「XX」），名字中间的保留
        if let r = tailExtras, let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let rr = Range(m.range, in: s), rr.upperBound == s.endIndex {
            let head = sub(seps, String(s[..<rr.lowerBound]), " ").trimmingCharacters(in: .whitespaces)
            if head.count >= 2 { return head }
        }
        return s
    }

    /// 名字是不是只有标记词（短篇 / 后记 / 第2季完 …）
    static func isMarkerOnly(_ raw: String) -> Bool { clean(raw).isEmpty }

    private static func cleanKeep(_ raw: String) -> String {
        var s = raw.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? raw
        if s.lowercased().hasSuffix(".cbz") || s.lowercased().hasSuffix(".zip") || s.lowercased().hasSuffix(".cbr") || s.lowercased().hasSuffix(".pdf") {
            s = (s as NSString).deletingPathExtension
        }
        s = sub(brackets, s)
        s = sub(groups, s)
        s = sub(volch, s)
        s = sub(markers, s)
        // 数字两侧有分隔符才删（保留「86」这种书名本身的数字要看情况：两侧都是分隔符 / 开头结尾才删）
        for _ in 0..<2 { s = sub(digits, s, " ") }
        s = s.trimmingCharacters(in: .whitespaces)
        s = sub(tailNum, s, "")          // 1.23.195「地狱老师爱藏版03」「很荣幸能负责教育01」末尾紧贴的编号
        s = sub(seps, s, " ")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_.~·")))
        if s.allSatisfy({ $0.isNumber || $0 == " " }) { return "" }
        return s
    }

    /// 比较用：繁 → 简、小写、只留字母数字
    private static func normRaw(_ s: String) -> String {
        let w = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        let h = w.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? w
        return String(h.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// 1.23.194 电子书：只去掉扩展名、括号里的组名，不删数字
    static func cleanBook(_ raw: String) -> String {
        let s = sub(groups, sub(brackets, raw)).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_.~")))
        return s.isEmpty ? raw : s
    }
    /// 1.23.203 电子书分卷：去掉卷号（1권 / 第1卷 / 2巻 / 上册 / vol.1 / 末尾编号）和외전 / 番外 / 外传，只剩系列名
    private static let bookVol = re(#"第\s*[0-9０-９零〇一二三四五六七八九十百两兩]+\s*[卷巻册冊部集话話篇]|[0-9０-９一二三四五六七八九十]+\s*(권|화|巻|卷|册|冊|부|편)|\b(vol|volume|book|part|tome)\.?\s*[0-9]+|외전|번외|番外篇?|外传|外傳|特别篇|特別篇|[上中下][册冊卷巻]|完结篇|完結篇|增补版?|增補版?|新装版|新裝版|完全版|爱藏版|愛藏版"#)
    private static let bookTail = re(#"((^|[\s_\-.#~·])[0-9]{1,3}|(^|[\s_\-.·])[上中下]|(?<=[\p{Han}\p{Hangul}\p{Hiragana}\p{Katakana}])[0-9]{1,2})$"#)
    private static let bookExtra = re(#"외전|번외|番外|外传|外傳|特别篇|特別篇|增补|增補"#)
    /// 1.23.233 漫画：名字是「另一部 + 增补 / 番外 / 外传 / 特别篇 / 新装版 / 完全版 / 画集…」→ 返回那一部的规整名
    private static let extraTails: [String] = ["增补版", "增补", "番外篇", "番外", "外传", "特别篇", "新装版", "完全版", "爱藏版", "画集", "设定集", "短篇集", "后日谈"].map { normRaw($0) }
    static func extraBase(_ n: String) -> String? {
        for t in extraTails where n.hasSuffix(t) && n.count - t.count >= 2 { return String(n.dropLast(t.count)) }
        return nil
    }
    static func bookCore(_ title: String) -> String {
        var s = sub(brackets, title.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? title, " ")
        s = sub(bookVol, s, " ")
        for _ in 0..<2 {
            s = s.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "-_.~·,，、:：")))
            s = sub(bookTail, s, "")
        }
        s = sub(seps, s, " ").trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "-_.~·")))
        return s
    }
    static func isExtraVolume(_ title: String) -> Bool {
        guard let r = bookExtra else { return false }
        return r.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil
    }
    /// 1.23.203 拉丁文名字开头至少两个词一样（且后面还有别的词）的分成一组；只返回 ≥2 个不同名字的组
    struct PrefixCluster { var title: String; var idx: [Int]; var count: Int { idx.count } }
    static func prefixClusters(_ titles: [String]) -> [PrefixCluster] {
        func words(_ t: String) -> [String] {
            t.split(whereSeparator: { $0 == " " }).map(String.init)
        }
        func fold(_ w: String) -> String { w.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased() }
        func latin(_ w: String) -> Bool { w.unicodeScalars.contains { CharacterSet.letters.contains($0) } && w.unicodeScalars.allSatisfy { $0.value < 0x250 } }
        var order: [String] = []
        var byKey: [String: [Int]] = [:]
        for (i, t) in titles.enumerated() {
            let ws = words(t)
            guard ws.count >= 3, latin(ws[0]), latin(ws[1]) else { continue }
            let k = fold(ws[0]) + " " + fold(ws[1])
            guard k.count >= 6 else { continue }
            if byKey[k] == nil { order.append(k) }
            byKey[k, default: []].append(i)
        }
        var out: [PrefixCluster] = []
        for k in order {
            guard let idx = byKey[k], Set(idx.map { fold(titles[$0]) }).count >= 2 else { continue }
            let ws = idx.map { words(titles[$0]) }
            var n = 2
            while ws.allSatisfy({ $0.count > n + 1 }) && Set(ws.map { fold($0[n]) }).count == 1 { n += 1 }
            out.append(PrefixCluster(title: ws[0].prefix(n).joined(separator: " "), idx: idx))
        }
        return out
    }
    static func toHans(_ s: String) -> String { s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s }
    static func toHant(_ s: String) -> String { s.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? s }

    /// 卷 / 话排序：卷在前，按编号；没编号的排最后
    static func order(_ t: String) -> (Int, Double) {
        // 1.23.198 先去掉 [汉化组] (2019) 之类的标签，免得标签里的数字当成卷号；vol 按词边界（不误中 revolution）
        let stripped = sub(brackets, t, " ").trimmingCharacters(in: .whitespaces)
        let l = (stripped.isEmpty ? t : stripped).lowercased()
        let isVol = l.range(of: #"第\s*[0-9０-９零〇一二三四五六七八九十百千]+\s*[卷巻册冊部]|\bvol(ume)?\b|\bvol\.?\s*\d|[0-9]\s*[卷巻册冊]"#, options: .regularExpression) != nil
        let rank = isVol ? 0 : 1
        let pats = [#"第\s*([0-9０-９]+(\.\d+)?)"#, #"(?:\bvol|\bvolume|\bch|\bchap|\bchapter|\bep|#)\.?\s*([0-9]+(\.\d+)?)"#, #"([0-9]+(\.\d+)?)"#]
        for p in pats {
            if let r = try? NSRegularExpression(pattern: p, options: .caseInsensitive),
               let m = r.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)), m.numberOfRanges > 1,
               let rr = Range(m.range(at: 1), in: l) {
                let n = String(l[rr]).applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? String(l[rr])
                if let d = Double(n) { return (rank, d) }
            }
        }
        if let cn = chineseNumber(l) { return (rank, cn) }
        return (rank, .greatestFiniteMagnitude)
    }

    private static func chineseNumber(_ s: String) -> Double? {
        guard let r = s.range(of: "第[零〇一二三四五六七八九十百两兩]+", options: .regularExpression) else { return nil }
        let map: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "兩": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        var total = 0, cur = 0
        for ch in s[r].dropFirst() {
            if let v = map[ch] { cur = v }
            else if ch == "十" { total += max(1, cur) * 10; cur = 0 }
            else if ch == "百" { total += max(1, cur) * 100; cur = 0 }
        }
        return Double(total + cur)
    }

    /// 1.23.196 有子文件夹分段：段内按编号，段按 单行本 → 连载 → 其他 → 番外；只有一段就不分段
    static func sortSectioned(_ cs: [ReadChapter]) -> [ReadChapter] {
        let names = Array(Set(cs.map { $0.section ?? "" }))
        if names.count <= 1 { return sortChapters(cs.map { var c = $0; c.section = nil; return c }) }
        func rank(_ n: String) -> Int {
            if n.isEmpty { return 0 }
            let h = norm(n)
            if h.contains("单行") { return 1 }
            if h.contains("连载") { return 2 }
            if h.contains("番外") || h.contains("短篇") || h.contains("特典") || h.contains("画集") { return 4 }
            return 3
        }
        let ordered = names.sorted { rank($0) != rank($1) ? rank($0) < rank($1) : ReadExt.natural($0, $1) }
        return ordered.flatMap { n in sortChapters(cs.filter { ($0.section ?? "") == n }) }
    }

    static func sortChapters(_ cs: [ReadChapter]) -> [ReadChapter] {
        cs.sorted { a, b in
            let x = order(a.title), y = order(b.title)
            if x.0 != y.0 { return x.0 < y.0 }
            if x.1 != y.1 { return x.1 < y.1 }
            return ReadExt.natural(a.title, b.title)
        }
    }

    /// 卷 / 话显示名：去掉标签和系列名
    static func label(_ title: String, series: String) -> String {
        var s = sub(brackets, title)
        s = sub(groups, s)
        if !series.isEmpty { s = s.replacingOccurrences(of: series, with: " ") }
        s = sub(seps, s, " ").trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? title : s
    }

    static func isVolume(_ t: String) -> Bool { order(t).0 == 0 }

    /// 1.23.214 章节卡只显示章名：「0 5 序章」→「序章」，「1 第01话」→「第01话」，「12」→「第12话」
    static func chapterName(_ title: String, series: String) -> String {
        let l = label(title, series: series)
        let ns = l as NSString
        var start: Int?
        for r in [volch, markers] {
            if let m = r?.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) { start = min(start ?? m.range.location, m.range.location) }
        }
        if let st = start, st > 0 {
            let head = ns.substring(to: st).trimmingCharacters(in: .whitespaces)
            // 前面只是编号 / 空白才切掉
            if head.allSatisfy({ $0.isNumber || $0.isWhitespace || "#._-".contains($0) }) {
                return ns.substring(from: st).trimmingCharacters(in: .whitespaces)
            }
            return l
        }
        if start == nil {
            let t = l.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, t.allSatisfy({ $0.isNumber }), let n = Int(t) { return "第\(n)话" }
            // 「3 东老师」：去掉前面的纯数字
            let parts = t.split(separator: " ", maxSplits: 1)
            if parts.count == 2, parts[0].allSatisfy({ $0.isNumber }) { return String(parts[1]) }
        }
        return l
    }
}

// MARK: - 信息

struct ReadComment: Codable, Hashable, Identifiable {
    var id: Int
    var user: String
    var rate: Int
    var text: String
    var date: Date?
}

struct ReadComicInfo: Codable, Hashable {
    var series: String?
    var title: String?
    var summary: String?
    var writer: String?
    var penciller: String?
    var genre: String?
    var tags: String?
    var year: String?
    var count: String?
    var isEmpty: Bool { [series, title, summary, writer, penciller, genre, tags, year].allSatisfy { ($0 ?? "").isEmpty } }
}

struct ReadMeta: Codable, Hashable {
    enum State: Int, Codable { case none = 0, matched = 1, notFound = 2, failed = 3 }
    var state: State = .none
    var subject: Int?
    var name: String?
    var nameCN: String?
    var cover: String?
    var summary: String?
    var authors: [String] = []
    var score: Double?
    var votes: Int?
    var rank: Int?
    var tags: [String] = []
    var date: String?
    var volumes: Int?
    var comments: [ReadComment] = []
    var commentsOK = false
    var locked = false          // 手动匹配：自动补全不改它
    var fetched: Date?
    var ci: ReadComicInfo?      // ComicInfo.xml（优先于 Bangumi，不被覆盖）
    var anilist: Int?           // 1.23.214 Bangumi 没匹配时用 AniList 补全
    var isbn: String?           // 1.23.220 电子书按 ISBN 匹配
    var suggest: [BgmCandidate]?    // 1.23.220 证据不够没自动采用的前几个候选（手动匹配时直接列出）

    var displaySummary: String? { (ci?.summary).flatMap { $0.isEmpty ? nil : $0 } ?? summary }
    var displayAuthors: String? {
        let c = [ci?.writer, ci?.penciller].compactMap { $0 }.filter { !$0.isEmpty }
        if !c.isEmpty { return Array(NSOrderedSet(array: c)).compactMap { $0 as? String }.joined(separator: " / ") }
        return authors.isEmpty ? nil : authors.joined(separator: " / ")
    }
    var displayName: String? { nameCN.flatMap { $0.isEmpty ? nil : $0 } ?? name }
}

struct BgmCandidate: Identifiable, Hashable, Codable {
    var id: Int
    var name: String
    var nameCN: String
    var image: String?
    var date: String?
    var volumes: Int?
    var series: Bool
    var aliases: [String]
    var authors: [String] = []       // 1.23.214 打分用（作者）
    var score: Double? = nil         // 1.23.220 自动匹配时的分数和依据（手动匹配列表里显示）
    var why: String? = nil
    var title: String { nameCN.isEmpty ? name : nameCN }
    var year: String? { date.map { String($0.prefix(4)) } }
}

// MARK: - Bangumi 客户端（串行、限速）

enum BgmAPI {
    static let ua = "HarkPlayer/1.23 (github.com/jaksonou0315-hub)"
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.httpCookieStorage = nil
        c.httpAdditionalHeaders = ["User-Agent": ua, "Accept": "application/json"]
        return URLSession(configuration: c)
    }()
    private static let gate = BgmGate()

    static func json(_ req: URLRequest) async throws -> Any {
        await gate.wait()
        var r = req
        r.setValue(ua, forHTTPHeaderField: "User-Agent")
        var (d, resp) = try await session.data(for: r)
        if let h = resp as? HTTPURLResponse, h.statusCode == 429 || h.statusCode >= 500 {
            await gate.backoff(h.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 10)
            await gate.wait()
            (d, resp) = try await session.data(for: r)
        }
        guard let code = (resp as? HTTPURLResponse)?.statusCode, code < 400 else {
            throw AppError.message("Bangumi 请求失败（\((resp as? HTTPURLResponse)?.statusCode ?? 0)）")
        }
        return try JSONSerialization.jsonObject(with: d)
    }

    static func search(_ keyword: String, limit: Int = 12) async throws -> [BgmCandidate] {
        var r = URLRequest(url: URL(string: "https://api.bgm.tv/v0/search/subjects?limit=\(limit)")!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["keyword": keyword, "filter": ["type": [1]]])
        let o = try await json(r) as? [String: Any]
        let list = o?["data"] as? [[String: Any]] ?? []
        return list.compactMap { x in
            guard let id = x["id"] as? Int else { return nil }
            let imgs = x["images"] as? [String: Any]
            let info = x["infobox"] as? [[String: Any]] ?? []
            return BgmCandidate(id: id, name: x["name"] as? String ?? "", nameCN: x["name_cn"] as? String ?? "",
                                image: (imgs?["common"] as? String) ?? (imgs?["small"] as? String),
                                date: x["date"] as? String, volumes: x["volumes"] as? Int, series: x["series"] as? Bool ?? false,
                                aliases: infoValues(info, Self.aliasKeys), authors: infoValues(info, ["作者", "作画", "原作"]))
        }
    }

    /// 1.23.196 比较用的全部名字（infobox 里的别名，繁简两种写法都算）
    static let aliasKeys = ["别名", "別名", "中文名", "简体中文名", "繁体中文名", "繁體中文名", "原名", "日文名", "英文名", "其他名称", "其它名称"]
    static func infoValues(_ info: [[String: Any]], _ keys: [String]) -> [String] {
        var out: [String] = []
        for it in info {
            guard let k = it["key"] as? String, keys.contains(k) else { continue }
            if let v = it["value"] as? String { out.append(v) }
            else if let arr = it["value"] as? [[String: Any]] { out.append(contentsOf: arr.compactMap { $0["v"] as? String }) }
        }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func detail(_ id: Int, into m: inout ReadMeta) async throws {
        let o = try await json(URLRequest(url: URL(string: "https://api.bgm.tv/v0/subjects/\(id)")!)) as? [String: Any] ?? [:]
        m.subject = id
        m.name = o["name"] as? String
        m.nameCN = o["name_cn"] as? String
        m.summary = (o["summary"] as? String)?.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let imgs = o["images"] as? [String: Any]
        m.cover = (imgs?["large"] as? String) ?? (o["image"] as? String)
        let info = o["infobox"] as? [[String: Any]] ?? []
        var authors = infoValues(info, ["作者", "作画", "原作", "脚本"])
        authors = authors.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        m.authors = authors
        let rating = o["rating"] as? [String: Any]
        let sc = (rating?["score"] as? Double) ?? Double(rating?["score"] as? Int ?? 0)
        m.score = sc > 0 ? sc : nil
        m.votes = rating?["total"] as? Int
        m.rank = (rating?["rank"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        m.tags = (o["tags"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.prefix(12).map { $0 }
        m.date = o["date"] as? String
        m.volumes = (o["volumes"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        m.state = .matched
        m.fetched = Date()
    }

    /// 短评：next.bgm.tv 的 p1 接口（网页用的，不是正式 v0 API，可能变；失败就没有短评）
    static func comments(_ id: Int) async -> [ReadComment]? {
        guard let o = try? await json(URLRequest(url: URL(string: "https://next.bgm.tv/p1/subjects/\(id)/comments?limit=20&offset=0")!)) as? [String: Any],
              let list = o["data"] as? [[String: Any]] else { return nil }
        return list.compactMap { x in
            guard let cid = x["id"] as? Int, let t = x["comment"] as? String, !t.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            let u = x["user"] as? [String: Any]
            let ts = (x["updatedAt"] as? Double) ?? Double(x["updatedAt"] as? Int ?? 0)
            return ReadComment(id: cid, user: u?["nickname"] as? String ?? "", rate: x["rate"] as? Int ?? 0, text: t,
                               date: ts > 0 ? Date(timeIntervalSince1970: ts) : nil)
        }.prefix(10).map { $0 }
    }

    /// 名字相似度 0…1
    static func similarity(_ q: String, _ c: BgmCandidate) -> Double {
        let a = ReadName.norm(q)
        guard !a.isEmpty else { return 0 }
        var best = 0.0
        for n in [c.name, c.nameCN] + c.aliases {
            let b = ReadName.norm(ReadName.clean(n).isEmpty ? n : ReadName.clean(n))
            guard !b.isEmpty else { continue }
            var s = 0.0
            if a == b { s = 1 }
            else if a.contains(b) || b.contains(a) {
                let r = Double(min(a.count, b.count)) / Double(max(a.count, b.count))
                s = r >= 0.5 ? 0.7 + 0.25 * r : r
            } else { s = dice(a, b) }
            best = max(best, s)
        }
        return best + (c.series ? 0.05 : 0)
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
}

actor BgmGate {
    private var last = Date.distantPast
    /// 1.23.198 先占时隙再睡（并发调用不会同时醒来）
    func wait() async {
        let slot = max(Date(), last.addingTimeInterval(1.1))
        last = slot
        let d = slot.timeIntervalSinceNow
        if d > 0 { try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000)) }
    }
    /// 429 / Retry-After：后面的请求一起往后推
    func backoff(_ sec: Double) { last = max(last, Date().addingTimeInterval(min(max(sec, 2), 120))) }
}

// MARK: - 信息库

@MainActor
final class ReadingMeta: ObservableObject {
    static let shared = ReadingMeta()
    @Published private(set) var metas: [String: ReadMeta] = [:]
    @Published private(set) var busy: Set<String> = []

    private static var file: URL { ReadingStore.dir.appendingPathComponent("meta.json") }
    private var queue: [(String, String, Bool)] = []    // (bookId, title, force)
    private var running = false

    /// 940 meta.json 损坏提示；备份失败时暂停写，绝不覆盖原件
    @Published private(set) var corruptNotice940: String?
    private var saveBlocked940 = false

    private init() {
        // 940 文件在但解不出 = 损坏：时间戳备份原件+逐条抢救+明说。
        // 原来静默当空表，手动匹配锁定全丢、自动补全重查，下一次 save 覆盖原件
        if let d = try? Data(contentsOf: Self.file) {
            if let m = try? JSONDecoder().decode([String: ReadMeta].self, from: d) {
                metas = m
            } else {
                let dec = JSONDecoder()
                let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
                for (k, v) in obj {
                    if let data = try? JSONSerialization.data(withJSONObject: v),
                       let m = try? dec.decode(ReadMeta.self, from: data) { metas[k] = m }
                }
                let locked = metas.values.filter(\.locked).count
                do {
                    let bak = try YUECorruptBackup937.backup(Self.file)
                    corruptNotice940 = "漫画匹配资料损坏，已备份原件（\(bak?.lastPathComponent ?? "备份")），抢救回 \(metas.count) 条（其中手动匹配锁定 \(locked) 条）。备份不会自动删除。"
                } catch {
                    saveBlocked940 = true
                    corruptNotice940 = "漫画匹配资料损坏且备份失败（\(error.localizedDescription)），已暂停写入以免覆盖原件，抢救回 \(metas.count) 条（其中手动匹配锁定 \(locked) 条）。"
                }
            }
        } else if FileManager.default.fileExists(atPath: Self.file.path) {
            saveBlocked940 = true
            corruptNotice940 = "漫画匹配资料读不出来，已暂停写入以免覆盖原件，请重启 App 再试。"
        }
        if let n = corruptNotice940 {
            Task { @MainActor in ReadingStore.shared.noteCorrupt940(n) }
        }
    }

    func meta(_ id: String) -> ReadMeta? { metas[id] }
    /// 1.23.194 书架 / 轮播显示名：清洗后的系列名 → ComicInfo Series → Bangumi 中文名（卷 / 话只放副标题）
    static func displayTitle(_ b: ReadBook) -> String {
        if b.kind == .ebook { return b.title }
        let m = shared.meta(b.id)
        // 1.23.198 ComicInfo.xml 的 Series 优先于文件名
        if let s = m?.ci?.series.map(ReadName.clean), !s.isEmpty { return s }
        let t = ReadName.clean(b.title)
        if !t.isEmpty { return t }
        if let n = m?.nameCN, !n.isEmpty { return n }
        return b.title
    }

    private var saveTask: Task<Void, Never>?
    private func save() {
        if saveBlocked940 {
            // 940 备份此前失败：先重试备份，成功才恢复写入（锁定不被空表覆盖）
            do { _ = try YUECorruptBackup937.backup(Self.file); saveBlocked940 = false }
            catch { return }
        }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, !Task.isCancelled else { return }
            let m = self.metas, f = Self.file
            Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(m) { try? d.write(to: f, options: .atomic) } }
        }
    }

    /// 书架出现 / 扫描完：没补全过的漫画排队（一次一本，限速）
    func autoFill(_ books: [ReadBook]) {
        for b in books where b.kind == .comic {
            let m = metas[b.id]
            if m == nil || m?.state == ReadMeta.State.none || (m?.state == .failed && (m?.fetched ?? .distantPast) < Date().addingTimeInterval(-6 * 3600)) {
                // 933 排队就记进扫描详情：离页也能看进度/失败重试（原来 update 只更新已有条目）
                if !busy.contains(b.id), !queue.contains(where: { $0.0 == b.id }) {
                    ReadImport.shared.book(b, .queued)
                }
                enqueue(b.id, b.title, force: false, front: false)
            }
        }
    }

    /// 「重试在线补全」
    func retry(_ b: ReadBook) { enqueue(b.id, b.title, force: true, front: true) }

    private func enqueue(_ id: String, _ title: String, force: Bool, front: Bool) {
        if let i = queue.firstIndex(where: { $0.0 == id }) {
            if force { queue[i].2 = true }
            if front { let x = queue.remove(at: i); queue.insert(x, at: 0) }
        } else if front { queue.insert((id, title, force), at: 0) } else { queue.append((id, title, force)) }
        guard !running else { return }
        running = true
        Task { await run() }
    }

    private func run() async {
        while !queue.isEmpty {
            let (id, title, force) = queue.removeFirst()
            busy.insert(id)
            ReadImport.shared.update(bookId: id, .matching)
            await fill(id, title, force: force)
            busy.remove(id)
            if metas[id]?.state == .failed { ReadImport.shared.update(bookId: id, .failed, error: "补全资料失败：网络请求失败，可点重试") }
            else { ReadImport.shared.update(bookId: id, .completed) }
        }
        running = false
    }

    private func fill(_ id: String, _ title: String, force: Bool) async {
        var m = metas[id] ?? ReadMeta()
        // 手动匹配过：只按那个条目刷新，不重新搜索
        if m.locked, let sid = m.subject {
            guard force else { return }
            do { try await BgmAPI.detail(sid, into: &m); m.locked = true } catch { setFailed(id); return }
            if let c = await BgmAPI.comments(sid) { m.comments = c; m.commentsOK = true }
            commit(id, m); return
        }
        let base = (m.ci?.series).flatMap { $0.isEmpty ? nil : ReadName.clean($0) } ?? ReadName.clean(title)
        let q = base.isEmpty ? title : base
        var variants: [String] = []
        for v in [q, ReadName.toHans(q), ReadName.toHant(q)] where !v.isEmpty && !variants.contains(v) { variants.append(v) }
        // 1.23.214 打分：书名相似度（含别名 / 繁简）+ 作者；高分才自动采用，低分保持「未找到」（可手动匹配）
        let writer = ReadName.norm([m.ci?.writer, m.ci?.penciller].compactMap { $0 }.joined(separator: " "))
        func score(_ c: BgmCandidate) -> Double {
            var s = BgmAPI.similarity(q, c)
            if !writer.isEmpty, c.authors.contains(where: { let a = ReadName.norm($0); return !a.isEmpty && (writer.contains(a) || a.contains(writer)) }) { s += 0.15 }
            return s
        }
        // 1.23.220 自动采用要两项证据：书名 ≥0.95 且（作者 / 年份差 ≤1 / 卷数接近）之一；或书名完全一致且只有这一个高分候选
        let localYear = (m.ci?.year).flatMap { Int($0.prefix(4)) }
        let book = ReadingStore.shared.book(id)
        let volCount: Int? = book.flatMap { b in b.chapters.count > 1 && ReadName.isVolume(b.chapters[0].title) ? b.chapters.count : nil }
        var scored: [(c: BgmCandidate, name: Double, author: Bool, year: Bool, vol: Bool)] = []
        var seen = Set<Int>()
        var bgmOK = true
        do {
            for v in variants {
                let list = try await BgmAPI.search(v)
                for c in list where !seen.contains(c.id) {
                    seen.insert(c.id)
                    let name = min(1, BgmAPI.similarity(q, c) - (c.series ? 0.05 : 0))
                    let au = !writer.isEmpty && c.authors.contains(where: { let a = ReadName.norm($0); return !a.isEmpty && (writer.contains(a) || a.contains(writer)) })
                    let yr = localYear != nil && c.year.flatMap { Int($0) }.map { abs($0 - localYear!) <= 1 } == true
                    let vo = volCount != nil && c.volumes.map { abs($0 - volCount!) <= 1 } == true
                    scored.append((c, name, au, yr, vo))
                }
                if scored.contains(where: { $0.name >= 0.95 && ($0.author || $0.year || $0.vol) }) { break }
            }
        } catch { bgmOK = false }
        let high = scored.filter { $0.name >= 0.78 }
        let ok = scored.filter { x in (x.name >= 0.95 && (x.author || x.year || x.vol)) || (x.name >= 0.999 && high.count == 1) }
        let pick = ok.max(by: { $0.name < $1.name })?.c
        guard let pick else {
            // 前几个候选留着，手动匹配时直接列出
            let top = scored.sorted { $0.name > $1.name }.prefix(5).map { x -> BgmCandidate in
                var c = x.c
                c.score = (x.name * 100).rounded() / 100
                c.why = (["书名"] + (x.author ? ["作者"] : []) + (x.year ? ["年份"] : []) + (x.vol ? ["卷数"] : [])).joined(separator: "+")
                return c
            }
            // 1.23.214 兜底：AniList（免 key）
            if top.isEmpty, let a = await AniListAPI.match(variants, score: { BgmAPI.similarity(q, $0) }) {
                if metas[id]?.locked == true { return }
                var n = a
                n.ci = metas[id]?.ci
                commit(id, n); return
            }
            if !bgmOK && top.isEmpty { setFailed(id); return }
            var n = metas[id] ?? ReadMeta()
            if !n.locked { n.state = .notFound; n.fetched = Date(); n.suggest = top.isEmpty ? nil : top }
            commit(id, n); return
        }
        do { try await BgmAPI.detail(pick.id, into: &m) } catch { setFailed(id); return }
        if let c = await BgmAPI.comments(pick.id) { m.comments = c; m.commentsOK = true }
        // 期间被手动匹配了：不覆盖
        if metas[id]?.locked == true { return }
        m.ci = metas[id]?.ci
        commit(id, m)
    }

    private func setFailed(_ id: String) {
        var n = metas[id] ?? ReadMeta()
        if n.state != .matched { n.state = .failed }
        n.fetched = Date()
        commit(id, n)
    }

    private func commit(_ id: String, _ m: ReadMeta) {
        var m = m
        if m.ci == nil { m.ci = metas[id]?.ci }
        metas[id] = m
        save()
    }

    /// 手动匹配：锁定这个条目
    func lock(_ bookId: String, _ c: BgmCandidate) async {
        busy.insert(bookId)
        defer { busy.remove(bookId) }
        queue.removeAll { $0.0 == bookId }
        var m = ReadMeta()
        m.ci = metas[bookId]?.ci
        m.locked = true
        m.subject = c.id; m.name = c.name; m.nameCN = c.nameCN; m.cover = c.image; m.state = .matched
        metas[bookId] = m
        do { try await BgmAPI.detail(c.id, into: &m) } catch {}
        if let cm = await BgmAPI.comments(c.id) { m.comments = cm; m.commentsOK = true }
        m.locked = true
        commit(bookId, m)
    }

    /// 1.23.220 电子书：有有效 ISBN 时按 ISBN 补全（已匹配 / 已锁定的不重算）
    func fillISBN(_ bookId: String, _ isbn: String) {
        let cur = metas[bookId]
        guard cur?.locked != true, cur?.state != .matched, !busy.contains(bookId) else { return }
        busy.insert(bookId)
        Task {
            let m = await ReadISBN.meta(isbn)
            busy.remove(bookId)
            guard metas[bookId]?.locked != true else { return }
            if var m { m.ci = metas[bookId]?.ci; commit(bookId, m) }
        }
    }

    /// 解除手动匹配（之后可再自动补全）
    func unlock(_ b: ReadBook) {
        var m = metas[b.id] ?? ReadMeta()
        m.locked = false; m.state = .none
        metas[b.id] = m; save()
        retry(b)
    }

    /// ComicInfo.xml（只填空着的字段，已有的不改）
    func setComicInfo(_ bookId: String, _ ci: ReadComicInfo) {
        guard !ci.isEmpty else { return }
        var m = metas[bookId] ?? ReadMeta()
        if m.ci == nil { m.ci = ci } else { return }
        metas[bookId] = m
        save()
        // 1.23.198 新拿到 Series：没手动锁定的按 Series 重新补全
        if let sr = ci.series, !sr.isEmpty, !m.locked, m.state != .matched, ReadName.norm(sr) != ReadName.norm(ReadingStore.shared.book(bookId)?.title ?? "") {
            enqueue(bookId, sr, force: true, front: false)
        }
    }

    /// 1.23.198 书 id 变了（重新分组）：信息搬到新 id
    func migrate(_ from: String, _ to: String) {
        guard from != to, let m = metas[from] else { return }
        if metas[to] == nil || (m.locked && metas[to]?.locked != true) { metas[to] = m }
        metas[from] = nil
        queue.removeAll { $0.0 == from }
        save()
    }
    /// 1.23.198 书被移除：信息一起删
    func forget(_ ids: [String]) {
        var changed = false
        for id in ids where metas[id] != nil { metas[id] = nil; changed = true }
        let s = Set(ids); queue.removeAll { s.contains($0.0) }
        if changed { save() }
    }
}

// MARK: - ComicInfo.xml

final class ComicInfoParser: NSObject, XMLParserDelegate {
    private var vals: [String: String] = [:]
    private var cur = ""
    private var text = ""
    static func parse(_ d: Data) -> ReadComicInfo? {
        let me = ComicInfoParser()
        let p = XMLParser(data: d)
        p.delegate = me
        guard p.parse() || !me.vals.isEmpty else { return nil }
        let v = me.vals
        func g(_ k: String) -> String? { v[k].flatMap { $0.isEmpty ? nil : $0 } }
        return ReadComicInfo(series: g("Series"), title: g("Title"), summary: g("Summary"), writer: g("Writer"), penciller: g("Penciller"),
                             genre: g("Genre"), tags: g("Tags"), year: g("Year"), count: g("Count"))
    }
    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) { cur = e; text = "" }
    func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
    func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        if e == cur { vals[e] = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        cur = ""; text = ""
    }
}

extension ReadZip {
    var comicInfo: ReadComicInfo? {
        guard let e = entries.first(where: { ($0.name as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }),
              e.usize < 2_000_000, let d = try? data(e) else { return nil }
        return ComicInfoParser.parse(d)
    }
}

// MARK: - Bangumi 封面图缓存（Caches/reading-bgm）

@MainActor
enum BgmImages {
    nonisolated static let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-bgm", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static let mem: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 40; return c }()
    nonisolated static func file(_ url: String) -> URL { dir.appendingPathComponent(ReadExt.hash(url) + ".jpg") }
    static func clearMemory() { mem.removeAllObjects() }

    static func cached(_ url: String) -> UIImage? {
        if let i = mem.object(forKey: url as NSString) { return i }
        let f = file(url)
        guard let i = UIImage(contentsOfFile: f.path) else { return nil }
        mem.setObject(i, forKey: url as NSString)
        return i
    }

    static func load(_ url: String, maxPixel: Int = 1200) async -> UIImage? {
        if let i = cached(url) { return i }
        guard let u = URL(string: url) else { return nil }
        var r = URLRequest(url: u)
        r.setValue(BgmAPI.ua, forHTTPHeaderField: "User-Agent")
        guard let res = try? await URLSession.shared.data(for: r), ((res.1 as? HTTPURLResponse)?.statusCode ?? 500) < 400 else { return nil }
        let d = res.0
        let f = file(url)
        let img = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let i = ReadImage.downsample(data: d, maxPixel: maxPixel) else { return nil }
            try? i.jpegData(compressionQuality: 0.85)?.write(to: f, options: .atomic)
            return i
        }.value
        if let img { mem.setObject(img, forKey: url as NSString) }
        return img
    }
}


// MARK: - 1.23.214 AniList 兜底（https://graphql.anilist.co，免 key，type MANGA）

enum AniListAPI {
    private static let q = "query($s:String){Page(perPage:8){media(search:$s,type:MANGA){id title{romaji native english} synonyms coverImage{extraLarge large} description(asHtml:false) averageScore startDate{year} volumes genres staff(perPage:4){nodes{name{full native}}}}}}"
    static func match(_ variants: [String], score: (BgmCandidate) -> Double) async -> ReadMeta? {
        var best: ([String: Any], Double)?
        var highs = 0
        for v in variants {
            var r = URLRequest(url: URL(string: "https://graphql.anilist.co")!, timeoutInterval: 15)
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue("application/json", forHTTPHeaderField: "Accept")
            r.httpBody = try? JSONSerialization.data(withJSONObject: ["query": q, "variables": ["s": v]])
            guard let d = await ReadNet.fetch(r, gate: ReadNet.anilist, cacheKey: "anilist|" + v),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let list = ((o["data"] as? [String: Any])?["Page"] as? [String: Any])?["media"] as? [[String: Any]] else { continue }
            for x in list {
                guard let id = x["id"] as? Int else { continue }
                let t = x["title"] as? [String: Any] ?? [:]
                let c = BgmCandidate(id: id, name: t["native"] as? String ?? "", nameCN: t["romaji"] as? String ?? "", image: nil, date: nil, volumes: nil, series: false,
                                     aliases: ([t["english"] as? String] + (x["synonyms"] as? [String] ?? []).map { Optional($0) }).compactMap { $0 })
                let s = score(c)
                if s >= 0.78 { highs += 1 }
                if s >= 0.95, s > (best?.1 ?? 0) { best = (x, s) }
            }
            if best != nil { break }
        }
        // 1.23.220 书名几乎一致且只有这一个高分候选才自动采用
        guard let x = best?.0, highs == 1 else { return nil }
        var m = ReadMeta()
        let t = x["title"] as? [String: Any] ?? [:]
        m.anilist = x["id"] as? Int
        m.name = (t["native"] as? String) ?? (t["romaji"] as? String)
        // 中文名：同义名里有汉字且不含假名的那个
        m.nameCN = (x["synonyms"] as? [String] ?? []).first { $0.range(of: #"\p{Han}"#, options: .regularExpression) != nil && $0.range(of: #"[\p{Hiragana}\p{Katakana}]"#, options: .regularExpression) == nil }
        let img = x["coverImage"] as? [String: Any]
        m.cover = (img?["extraLarge"] as? String) ?? (img?["large"] as? String)
        m.summary = (x["description"] as? String)?.replacingOccurrences(of: "<br>", with: "\n").replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        if let sc = x["averageScore"] as? Int, sc > 0 { m.score = Double(sc) / 10 }
        m.tags = x["genres"] as? [String] ?? []
        if let y = (x["startDate"] as? [String: Any])?["year"] as? Int { m.date = "\(y)" }
        m.volumes = (x["volumes"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        let staff = ((x["staff"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []).compactMap { n -> String? in
            let nm = n["name"] as? [String: Any]
            return (nm?["native"] as? String) ?? (nm?["full"] as? String)
        }
        m.authors = staff.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        m.state = .matched
        m.fetched = Date()
        return m
    }
}

// MARK: - 1.23.214 电子书 ISBN 封面兜底（Open Library → Google Books）

enum ReadISBN {
    static func get(_ id: String) -> String? { (UserDefaults.standard.dictionary(forKey: "reading.isbn") as? [String: String])?[id] }
    static func set(_ id: String, _ v: String) {
        var m = UserDefaults.standard.dictionary(forKey: "reading.isbn") as? [String: String] ?? [:]
        m[id] = v
        UserDefaults.standard.set(m, forKey: "reading.isbn")
    }
    /// dc:identifier 里的 ISBN：校验位不对的丢掉；ISBN-10 一律转成 978 开头的 ISBN-13
    static func extract(_ ids: [String]) -> String? {
        for s in ids {
            let d = s.uppercased().filter { $0.isNumber || $0 == "X" }
            if let v = normalize(d) { return v }
        }
        return nil
    }
    static func normalize(_ d: String) -> String? {
        let c = Array(d)
        if c.count == 13, d.hasPrefix("978") || d.hasPrefix("979"), c.allSatisfy(\.isNumber) {
            let n = c.compactMap { $0.wholeNumberValue }
            let sum = n.prefix(12).enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 1 : 3) }
            return (10 - sum % 10) % 10 == n[12] ? d : nil
        }
        if c.count == 10, c.prefix(9).allSatisfy(\.isNumber) {
            let n = c.prefix(9).compactMap { $0.wholeNumberValue }
            let last = c[9] == "X" ? 10 : (c[9].wholeNumberValue ?? -1)
            guard last >= 0 else { return nil }
            let sum = n.enumerated().reduce(0) { $0 + $1.element * (10 - $1.offset) } + last
            guard sum % 11 == 0 else { return nil }
            let body = "978" + String(c.prefix(9))
            let b = Array(body).compactMap { $0.wholeNumberValue }
            let s13 = b.enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 1 : 3) }
            return body + String((10 - s13 % 10) % 10)
        }
        return nil
    }
    /// 1.23.220 按 ISBN 拿书名 / 作者 / 简介 / 封面（Google Books → Open Library），ISBN 一致才采用
    static func meta(_ isbn: String) async -> ReadMeta? {
        if let u = URL(string: "https://www.googleapis.com/books/v1/volumes?q=isbn:\(isbn)"),
           let d = await ReadNet.fetch(URLRequest(url: u, timeoutInterval: 20), gate: ReadNet.google, cacheKey: "gb|" + isbn),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let items = o["items"] as? [[String: Any]] {
            for it in items {
                guard let vi = it["volumeInfo"] as? [String: Any] else { continue }
                let ids = (vi["industryIdentifiers"] as? [[String: Any]] ?? []).compactMap { ($0["identifier"] as? String).flatMap(normalize) }
                guard ids.contains(isbn) else { continue }
                var m = ReadMeta()
                m.isbn = isbn
                m.name = vi["title"] as? String
                m.authors = vi["authors"] as? [String] ?? []
                m.summary = vi["description"] as? String
                m.date = (vi["publishedDate"] as? String).map { String($0.prefix(4)) }
                if let l = vi["imageLinks"] as? [String: Any], let c = (l["extraLarge"] ?? l["large"] ?? l["medium"] ?? l["thumbnail"]) as? String {
                    m.cover = c.replacingOccurrences(of: "http://", with: "https://").replacingOccurrences(of: "&edge=curl", with: "")
                }
                m.state = .matched; m.fetched = Date()
                return m
            }
        }
        guard let u = URL(string: "https://openlibrary.org/search.json?isbn=\(isbn)&fields=title,author_name,first_publish_year,cover_i,isbn&limit=1"),
              let d = await ReadNet.fetch(URLRequest(url: u, timeoutInterval: 20), gate: ReadNet.openLibrary, cacheKey: "ol|" + isbn),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let doc = (o["docs"] as? [[String: Any]])?.first,
              (doc["isbn"] as? [String] ?? []).compactMap(normalize).contains(isbn) else { return nil }
        var m = ReadMeta()
        m.isbn = isbn
        m.name = doc["title"] as? String
        m.authors = doc["author_name"] as? [String] ?? []
        m.date = (doc["first_publish_year"] as? Int).map { "\($0)" }
        if let ci = doc["cover_i"] as? Int { m.cover = "https://covers.openlibrary.org/b/id/\(ci)-L.jpg" }
        m.state = .matched; m.fetched = Date()
        return m
    }
    static func cover(_ isbn: String) async -> Data? {
        // 1.23.219 查过没封面的 ISBN 7 天内不再请求
        let missKey = "isbn-miss|" + isbn
        if ReadNet.recentMiss(missKey) { return nil }
        if let u = URL(string: "https://covers.openlibrary.org/b/isbn/\(isbn)-L.jpg?default=false"),
           let d = await ReadNet.fetch(URLRequest(url: u, timeoutInterval: 20), gate: ReadNet.openLibrary, cacheKey: "ol-cover|" + isbn), d.count > 2000 { return d }
        guard let u = URL(string: "https://www.googleapis.com/books/v1/volumes?q=isbn:\(isbn)"),
              let d = await ReadNet.fetch(URLRequest(url: u, timeoutInterval: 20), gate: ReadNet.google, cacheKey: "gb|" + isbn),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let items = o["items"] as? [[String: Any]],
              let links = (items.first?["volumeInfo"] as? [String: Any])?["imageLinks"] as? [String: Any],
              var s = (links["extraLarge"] ?? links["large"] ?? links["medium"] ?? links["thumbnail"]) as? String else { ReadNet.markMiss(missKey); return nil }
        s = s.replacingOccurrences(of: "http://", with: "https://").replacingOccurrences(of: "&edge=curl", with: "")
        guard let iu = URL(string: s), let img = await ReadNet.fetch(URLRequest(url: iu, timeoutInterval: 20), gate: ReadNet.google, cacheKey: "gb-cover|" + isbn), img.count > 2000 else {
            ReadNet.markMiss(missKey); return nil
        }
        return img
    }
}


// MARK: - 1.23.219 阅读元数据在线请求：统一 UA、按站点限速、429 / 5xx 退避重试、本地缓存（查无结果也记，7 天后再试）

enum ReadNet {
    static let ua: String = {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"
        return "HarkPlayer/\(v) (jaksonou0315@gmail.com)"
    }()
    /// Open Library ≤ 3 次/秒；AniList、Google Books ≤ 1 次/秒
    static let openLibrary = ReadRateGate(interval: 0.34)
    static let anilist = ReadRateGate(interval: 1.0)
    static let google = ReadRateGate(interval: 1.0)

    private static var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-net", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private static func file(_ key: String) -> URL { dir.appendingPathComponent(ReadExt.hash(key)) }

    static func recentMiss(_ key: String) -> Bool {
        guard let m = UserDefaults.standard.dictionary(forKey: "reading.net.miss") as? [String: Double], let t = m[key] else { return false }
        return Date().timeIntervalSince1970 - t < 7 * 86400
    }
    static func markMiss(_ key: String) {
        var m = UserDefaults.standard.dictionary(forKey: "reading.net.miss") as? [String: Double] ?? [:]
        m[key] = Date().timeIntervalSince1970
        UserDefaults.standard.set(m, forKey: "reading.net.miss")
    }

    /// 带缓存的请求：命中缓存直接返回；404 / 查无记为 miss（7 天内不再请求）；429 / 5xx 退避后最多再试 2 次
    static func fetch(_ req: URLRequest, gate: ReadRateGate, cacheKey: String) async -> Data? {
        let f = file(cacheKey)
        if let d = try? Data(contentsOf: f), !d.isEmpty { return d }
        if recentMiss(cacheKey) { return nil }
        var r = req
        r.setValue(ua, forHTTPHeaderField: "User-Agent")
        for attempt in 0..<3 {
            await gate.wait()
            guard let (d, resp) = try? await URLSession.shared.data(for: r), let h = resp as? HTTPURLResponse else {
                if attempt < 2 { await gate.backoff(Double(2 << attempt)) ; continue }
                return nil
            }
            if h.statusCode == 429 || h.statusCode >= 500 {
                await gate.backoff(h.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? Double(4 << attempt))
                continue
            }
            if h.statusCode == 404 { markMiss(cacheKey); return nil }
            guard h.statusCode < 400, !d.isEmpty else { return nil }
            try? d.write(to: f, options: .atomic)
            return d
        }
        return nil
    }
}

actor ReadRateGate {
    private var last = Date.distantPast
    private let interval: Double
    init(interval: Double) { self.interval = interval }
    func wait() async {
        let slot = max(Date(), last.addingTimeInterval(interval))
        last = slot
        let d = slot.timeIntervalSinceNow
        if d > 0 { try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000)) }
    }
    func backoff(_ sec: Double) { last = max(last, Date().addingTimeInterval(min(max(sec, 1), 120))) }
}
