import Foundation

struct ParsedName {
    var title: String
    var year: Int?
    var season: Int?
    var episode: Int?
    var isEpisode: Bool { episode != nil }
}

enum NameParser {
    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    private static let seasonEp = re(#"[Ss](\d{1,3})[ ._-]?[Ee][Pp]?(\d{1,4})"#)
    private static let xEp = re(#"(?<![0-9])(\d{1,2})x(\d{2,3})(?![0-9])"#)
    private static let cnEp = re(#"第\s*([0-9一二三四五六七八九十百零]+)\s*[集话話期]"#)
    private static let epOnly = re(#"(?<![A-Za-z0-9])(?:EP?|Episode[ ._]?)(\d{1,4})(?![0-9])"#)
    private static let cnSeason = re(#"第\s*([0-9一二三四五六七八九十]+)\s*季"#)
    private static let enSeason = re(#"(?<![A-Za-z])(?:Season[ ._]?|S)(\d{1,3})(?![0-9])"#)
    private static let yearRe = re(#"(?<![0-9])((?:19|20)\d{2})(?![0-9pPiIxX])"#)
    private static let brackets = re(#"[\[【(（][^\]】)）]*[\]】)）]"#)
    private static let tags = re(#"(?<![A-Za-z0-9])(2160p|1080p|1080i|720p|480p|4k|uhd|bluray|blu-ray|bdrip|brrip|web-?dl|webrip|hdtv|hdrip|dvdrip|x26[45]|h\.?26[45]|hevc|avc|remux|hdr10?\+?|dv|dolby|dts(-hd)?|truehd|atmos|aac|ac3|ddp?5\.1|10bit|60fps|complete|国语|中字|双语|简繁|内封|内嵌)(?![A-Za-z0-9])"#)
    private static let leadingNumber = re(#"^\s*(\d{1,3})\s*$"#)
    /// V5 「Show - 05」「[Group] Show - 05 [1080p]」式集号
    private static let dashEp = re(#"\s-\s(\d{1,3})(?:v\d)?(?![0-9])(?=\s|\[|\(|【|$)"#)
    private static let specialsDir = re(#"^\s*(?:specials?|sp|sps|extras?|特别篇|特別篇|特典|番外|OVA)\s*$"#)

    static func cnNumber(_ s: String) -> Int? {
        if let n = Int(s) { return n }
        let map: [Character: Int] = ["零": 0, "一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        var total = 0, cur = 0
        for ch in s {
            if let d = map[ch] { cur = d }
            else if ch == "十" { total += (cur == 0 ? 1 : cur) * 10; cur = 0 }
            else if ch == "百" { total += (cur == 0 ? 1 : cur) * 100; cur = 0 }
        }
        let r = total + cur
        return r > 0 ? r : nil
    }

    private static func first(_ r: NSRegularExpression, _ s: String) -> NSTextCheckingResult? {
        r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s))
    }
    private static func group(_ m: NSTextCheckingResult, _ i: Int, _ s: String) -> String? {
        guard i < m.numberOfRanges, let r = Range(m.range(at: i), in: s) else { return nil }
        return String(s[r])
    }

    static func cleanTitle(_ raw: String) -> String {
        var s = raw
        s = s.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "_", with: " ")
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " -–·:：,，&+").union(.whitespaces))
        while s.contains("  ") { s = s.replacingOccurrences(of: "  ", with: " ") }
        // "航海王 (1999)" cut at the year leaves a dangling "航海王 (": drop unclosed brackets at the end.
        let trim = CharacterSet(charactersIn: " -–·:：,，&+").union(.whitespaces)
        while let c = s.last, "([（【{〔「".contains(c) { s.removeLast(); s = s.trimmingCharacters(in: trim) }
        return s
    }

    /// 上 / 中 / 下 (上集, 下部, 前篇, Part 2…) of a film split in parts; nil = not a part.
    static func part(_ fileName: String) -> String? {
        let n = (fileName as NSString).deletingPathExtension
        let sep = #"[\s._\-（()\[\]【】]"#
        if let re = try? NSRegularExpression(pattern: "(?:^|\(sep))(上|中|下|前|后|後)(?:集|部|篇|半部)?(?=\(sep)|$)"),
           let m = re.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)), let r = Range(m.range(at: 1), in: n) {
            switch n[r] { case "前": return "上"; case "后", "後": return "下"; default: return String(n[r]) }
        }
        if let re = try? NSRegularExpression(pattern: #"(?i)(?:^|[\s._\-(\[])part[\s._]?(\d{1,2})"#),
           let m = re.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)), let r = Range(m.range(at: 1), in: n) {
            return "Part \(n[r])"
        }
        return nil
    }

    /// `parents` = folder names from nearest to farthest.
    static func parse(_ fileName: String, parents: [String] = []) -> ParsedName {
        let original = (fileName as NSString).deletingPathExtension
        var cutAt = original.endIndex
        var season: Int? = nil, episode: Int? = nil, year: Int? = nil

        func markCut(_ m: NSTextCheckingResult) {
            if let r = Range(m.range, in: original), r.lowerBound < cutAt { cutAt = r.lowerBound }
        }
        if let m = first(seasonEp, original) {
            season = group(m, 1, original).flatMap { Int($0) }; episode = group(m, 2, original).flatMap { Int($0) }; markCut(m)
        } else if let m = first(xEp, original) {
            season = group(m, 1, original).flatMap { Int($0) }; episode = group(m, 2, original).flatMap { Int($0) }; markCut(m)
        } else if let m = first(cnEp, original) {
            episode = group(m, 1, original).flatMap { cnNumber($0) }; markCut(m)
        } else if let m = first(epOnly, original) {
            episode = group(m, 1, original).flatMap { Int($0) }; markCut(m)
        } else if let m = first(leadingNumber, original) {
            episode = group(m, 1, original).flatMap { Int($0) }; markCut(m)
        } else if let m = first(dashEp, original) {
            episode = group(m, 1, original).flatMap { Int($0) }; markCut(m)
        }
        if let m = first(cnSeason, original) {
            if season == nil { season = group(m, 1, original).flatMap { cnNumber($0) } }
            markCut(m)
        }
        // V5 年份：优先括号里的，否则取最后一个（片名里本身带年份如「2046 (2004)」）
        let yms = yearRe.matches(in: original, range: NSRange(original.startIndex..., in: original))
        let ym = yms.first(where: { m in
            guard let r = Range(m.range, in: original), r.lowerBound > original.startIndex else { return false }
            return "([（【".contains(original[original.index(before: r.lowerBound)])
        }) ?? yms.last
        if let m = ym {
            year = group(m, 1, original).flatMap { Int($0) }
            // a leading year ("2012.mkv") is a title, not a year
            if let r = Range(m.range, in: original), r.lowerBound != original.startIndex { markCut(m) } else if original.count <= 5 { year = nil }
        }
        if let m = first(tags, original) { markCut(m) }

        var head = String(original[..<cutAt])
        let withoutBrackets = brackets.stringByReplacingMatches(in: head, range: NSRange(head.startIndex..., in: head), withTemplate: " ")
        if !cleanTitle(withoutBrackets).isEmpty {
            head = withoutBrackets
        } else if let m = first(brackets, head), let r = Range(m.range, in: head) {
            head = String(head[r]).trimmingCharacters(in: CharacterSet(charactersIn: "[]【】()（）"))
        }
        var title = cleanTitle(head)
        // Chinese + English names ("流浪地球 The Wandering Earth") – keep the CJK part for TMDB zh search
        if let cjkEnd = title.firstIndex(where: { $0.isASCII && $0.isLetter }),
           title[..<cjkEnd].contains(where: { !$0.isASCII }),
           // only a real 原名 tail ("流浪地球 The Wandering Earth"): the rest must be all Latin.
           // "哆啦A梦" / "X战警：天启" keep their letters.
           !title[cjkEnd...].contains(where: { !$0.isASCII && $0.isLetter }),
           title[cjkEnd...].filter(\.isLetter).count >= 3,
           // "大叔的爱：In the Sky" is a different show, not a 原名 tail
           !(title[..<cjkEnd].trimmingCharacters(in: .whitespaces).last.map { ":：-–·".contains($0) } ?? false) {
            let cjk = cleanTitle(String(title[..<cjkEnd]))
            if !cjk.isEmpty { title = cjk }
        }

        // Episode files often carry no title: use the folder ("Show/Season 1/01.mkv")
        if title.isEmpty || (episode != nil && title.count <= 2) {
            for p in parents {
                var pp = p
                if let m = first(cnSeason, pp) ?? first(enSeason, pp) {
                    if season == nil { season = group(m, 1, pp).flatMap { cnNumber($0) } }
                    if let r = Range(m.range, in: pp) { pp.removeSubrange(r) }
                }
                let parsedParent = parse(pp + ".x")
                if !parsedParent.title.isEmpty {
                    title = parsedParent.title
                    if year == nil { year = parsedParent.year }
                    break
                }
            }
        }
        // V5 季文件夹（Season 2 / 第二季 / Specials）始终参与：文件名里没有季号时用最近的季文件夹
        if season == nil, episode != nil {
            for p in parents.prefix(2) {
                if first(specialsDir, p) != nil { season = 0; break }
                if let m = first(cnSeason, p) ?? first(enSeason, p), let n = group(m, 1, p).flatMap({ cnNumber($0) }) { season = n; break }
            }
        }
        if episode != nil && season == nil { season = 1 }
        if title.isEmpty { title = cleanTitle(original) }
        return ParsedName(title: title, year: year, season: season, episode: episode)
    }
}

// MARK: - TMDB

struct TMDBMatch: Codable, Hashable {
    var id: Int
    var kind: String          // movie | tv
    var title: String
    var originalTitle: String?
    var year: Int?
    var overview: String?
    var poster: URL?
    var backdrop: URL?
    var rating: Double?
    var genreIds: [Int] = []
    var date: String? = nil
}

/// 1.23.169 一次匹配里 TMDB 搜索是否因为网络失败（超时 / 断网 / 429 重试用完）而没结果；网络失败不算「没匹配到」
final class NetFlag: @unchecked Sendable {
    private let lock = NSLock(); private var v = false
    func set() { lock.lock(); v = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return v }
}

enum TMDB {
    @TaskLocal static var netFlag: NetFlag?
    static func genreName(_ id: Int) -> String? {
        let m: [Int: String] = [28: "动作", 12: "冒险", 16: "动画", 35: "喜剧", 80: "犯罪", 99: "纪录", 18: "剧情", 10751: "家庭",
                                14: "奇幻", 36: "历史", 27: "恐怖", 10402: "音乐", 9648: "悬疑", 10749: "爱情", 878: "科幻",
                                10770: "电视电影", 53: "惊悚", 10752: "战争", 37: "西部", 10759: "动作冒险", 10762: "儿童",
                                10763: "新闻", 10764: "真人秀", 10765: "Sci-Fi & Fantasy", 10766: "肥皂剧", 10767: "脱口秀",
                                10768: "War & Politics"]
        return m[id]
    }
    static let imageBase = "https://image.tmdb.org/t/p/"

    /// 中文译名 from /translations. nil = request failed (ask again later); .some(nil) = TMDB has no Chinese title.
    static func zhTitle(id: Int, tv: Bool) async -> String?? {
        guard id > 0 else { return nil }
        guard let r = request("/\(tv ? "tv" : "movie")/\(id)/translations", [:]), let o = try? await HTTP.json(r) else { return nil }
        let ts = o.arr("translations").filter { $0.str("iso_639_1") == "zh" }
        for region in ["CN", "SG", "TW", "HK"] {
            if let t = ts.first(where: { $0.str("iso_3166_1") == region }),
               let n = t.dict("data")?.str(tv ? "name" : "title")?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return .some(n) }
        }
        return .some(nil)
    }
    /// 中文人名: the person's name if already Chinese, else the first Chinese entry of also_known_as.
    static func zhPersonName(id: Int) async -> String?? {
        guard let r = request("/person/\(id)", [:]), let o = try? await HTTP.json(r) else { return nil }
        if let n = o.str("name"), ZhNames.hasCJK(n) { return .some(n) }
        let aka = (o["also_known_as"] as? [String]) ?? []
        return .some(aka.first { ZhNames.hasCJK($0) })
    }

    private static func request(_ path: String, _ query: [String: String]) -> URLRequest? {
        let key = AppSettings.shared.tmdbKey.trimmed
        guard !key.isEmpty else { return nil }
        var c = URLComponents(string: "https://\(HTTP.TMDBHost.current)/3" + path)!
        var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        items.append(URLQueryItem(name: "language", value: AppSettings.shared.tmdbLanguage))
        var headers = ["Accept": "application/json"]
        if key.hasPrefix("eyJ") { headers["Authorization"] = "Bearer \(key)" } else { items.append(URLQueryItem(name: "api_key", value: key)) }
        c.queryItems = items
        guard let url = c.url else { return nil }
        return HTTP.request(url, headers: headers)
    }

    static func test() async throws {
        guard let r = request("/configuration", [:]) else { throw AppError.message("请先填写 TMDB API Key") }
        _ = try await HTTP.json(r)
    }

    /// One search per show/movie, cached on disk by normalized title + year (rescans and relaunches don't hit TMDB again).
    static func search(title: String, year: Int?, tv: Bool) async -> TMDBMatch? {
        await search(title: title, year: year, tv: tv, hint: MatchHint()).match
    }

    /// 1.23.47：候选打分 + 剧集结构核对 + 豆瓣 / Bangumi 换词。没把握的返回 .pending（前 3 个候选）。
    static func search(title: String, year: Int?, tv: Bool, hint: MatchHint, fresh1064: Bool = false) async -> MatchOutcome {
        let key = "v2|" + TMDBCache.searchKey(title, year, tv) + hint.tag
        // 1064 海报恢复重新刮削绕 30 天匹配缓存：缓存里正是已死旧图时，
        // 不绕过就永远拿回同一死地址。fresh 只用于恢复链，普通匹配不变。
        if !fresh1064, let hit = TMDBCache.shared.match(key) { return .match(hit) }
        // 1023 匹配缓存过期（30 天，见 TMDBCache）：重搜刷新 poster/backdrop 等字段；
        // 重搜无果/待确认/断网时沿用旧匹配并延后 7 天再试，不把已匹配的片打回未匹配。
        let stale1023 = fresh1064 ? nil : TMDBCache.shared.staleMatch(key)   // 1064 fresh 不沿用旧死图兜底
        var queries = queryVariants(title)
        if queries.isEmpty { queries = [title] }
        var pool: [Int: MatchCandidate] = [:]          // key: id * 2 + (tv ? 1 : 0)
        func add(_ cs: [MatchCandidate], fallback: Bool) {
            for var c in cs {
                // 兜底搜索（去掉年份 / 换类型）：年份差 2 年以上不要
                if fallback, let y = year, let my = c.match.year, abs(my - y) >= 2 { continue }
                c.fallback = fallback
                let k = c.match.id * 2 + (c.match.kind == "tv" ? 1 : 0)
                if pool[k] == nil { pool[k] = c }
            }
        }
        func best(_ y: Int?) -> Int {
            pool.values.map { MatchScore.score($0, queries: queries, year: y, tv: tv, hint: hint) }.max() ?? Int.min
        }
        var effYear = year
        for q in queries {
            add(await candidates(q, year: year, tv: tv), fallback: false)
            if best(effYear) >= MatchScore.accept { break }
            if year != nil { add(await candidates(q, year: nil, tv: tv), fallback: true) }
            add(await candidates(q, year: year, tv: !tv), fallback: true)
            if best(effYear) >= MatchScore.accept { break }
        }
        // 豆瓣：中文名搜不准时，拿豆瓣的原名 / 英文名和年份再搜一次
        if best(effYear) < MatchScore.accept, MetaPrefs.layerDouban, let d = await Douban.suggest(title, year: year, tv: tv) {
            if effYear == nil { effYear = d.year }
            for alt in [d.sub, d.title] where !alt.isEmpty && !queries.contains(alt) {
                queries.append(alt)
                add(await candidates(alt, year: effYear, tv: tv), fallback: false)
                if best(effYear) >= MatchScore.accept { break }
            }
        }
        // Bangumi：像动画的，用它的原名（多是日文）再搜
        let looksAnime = hint.anime == true || pool.values.contains { $0.match.genreIds.contains(16) && MatchScore.titleScore(queries, $0.match) >= 30 }
        if best(effYear) < MatchScore.accept, looksAnime, MetaPrefs.layerBangumi, let b = await Bangumi.best(title, year: effYear) {
            if effYear == nil { effYear = b.year }
            for alt in [b.name, b.nameCN] where !alt.isEmpty && !queries.contains(alt) {
                queries.append(alt)
                add(await candidates(alt, year: effYear, tv: tv), fallback: false)
                if alt == b.name { add(await candidates(alt, year: effYear, tv: !tv), fallback: true) }
                if best(effYear) >= MatchScore.accept { break }
            }
        }
        guard !pool.isEmpty else {
            if let stale1023 { TMDBCache.shared.deferMatch(key); return .match(stale1023) }   // 1023
            return .none
        }
        var scored = pool.values.map { c -> MatchCandidate in
            var c = c; c.score = MatchScore.score(c, queries: queries, year: effYear, tv: tv, hint: hint); return c
        }.sorted { $0.score > $1.score }
        // 剧集：用本地季 / 集数核对前 3 个剧集候选
        if !hint.seasons.isEmpty {
            var changed = false
            for i in scored.indices.prefix(3) where scored[i].match.kind == "tv" && scored[i].score >= MatchScore.pending {
                if let st = await tvStructure(scored[i].match.id) {
                    scored[i].score += MatchScore.structureScore(st, local: hint.seasons); changed = true
                }
            }
            if changed { scored.sort { $0.score > $1.score } }
        }
        let top = scored[0]
        if top.score >= MatchScore.accept {
            TMDBCache.shared.setMatch(key, top.match)
            return .match(top.match)
        }
        if let stale1023 { TMDBCache.shared.deferMatch(key); return .match(stale1023) }   // 1023 过期刷新没把握：沿用旧匹配
        if top.score >= MatchScore.pending {
            return .pending(scored.filter { $0.score >= MatchScore.pending - 10 }.prefix(3).map(\.match))
        }
        return .none
    }

    /// 剧集每季的集数（不含特别篇以外的空季），内存缓存。
    /// 1023 带时间戳 3 天过期（连载剧集数会涨，原内存缓存整个进程永不过期）；刷新失败沿用旧值。
    private static let structLock = NSLock()
    nonisolated(unsafe) private static var structCache: [Int: (at: Date, counts: [Int: Int])] = [:]
    static func tvStructure(_ id: Int) async -> [Int: Int]? {
        structLock.lock(); let c = structCache[id]; structLock.unlock()
        if let c, Date().timeIntervalSince(c.at) < 3 * 86_400 { return c.counts }
        guard let r = request("/tv/\(id)", [:]), let o = try? await HTTP.json(r) else { return c?.counts }
        var out: [Int: Int] = [:]
        for s in o.arr("seasons") {
            if let n = s.int("season_number"), let e = s.int("episode_count"), e > 0 { out[n] = e }
        }
        structLock.lock(); structCache[id] = (Date(), out); structLock.unlock()
        return out
    }

    /// 前 10 个结果（带热度），失败重试和 searchOne 一样。
    private static func candidates(_ title: String, year: Int?, tv: Bool) async -> [MatchCandidate] {
        var q = ["query": title, "include_adult": "false"]
        if let year { q[tv ? "first_air_date_year" : "year"] = String(year) }
        guard let r = request(tv ? "/search/tv" : "/search/movie", q) else { return [] }
        for attempt in 0..<4 {
            do {
                let o = try await HTTP.json(r)
                return o.arr("results").prefix(10).map {
                    MatchCandidate(match: match($0, kind: tv ? "tv" : "movie"),
                                   popularity: ($0["popularity"] as? NSNumber)?.doubleValue ?? 0, fallback: false)
                }.filter { $0.match.id > 0 }
            } catch let e as HTTPStatusError where e.code == 429 || e.code >= 500 {
                try? await Task.sleep(for: .seconds(min(10, Double(e.retryAfter ?? (attempt + 1) * 2))))
            } catch {
                try? await Task.sleep(for: .seconds(Double(attempt + 1)))
            }
        }
        netFlag?.set()      // 1.23.169 4 次都失败 = 网络问题
        return []
    }

    /// "X医生：外科医生大门未知子-Doctor-X S01" → full, CJK part, Latin part, each side of ：/-, minus season tags.
    static func queryVariants(_ raw: String) -> [String] {
        func clean(_ s: String) -> String {
            var t = s
            for pat in [#"(?i)\bS\d{1,3}(E\d+)?\b"#, #"(?i)\bseason\s*\d+"#, #"第[一二三四五六七八九十\d]+[季部]"#, #"(?i)\b(complete|全集|国语|粤语|中字|双语|未删减|TVB)\b"#, #"[\[【(（].*?[\]】)）]"#] {
                t = t.replacingOccurrences(of: pat, with: " ", options: .regularExpression)
            }
            return NameParser.cleanTitle(t.replacingOccurrences(of: "-", with: " "))
        }
        var out: [String] = []
        func add(_ s: String) { let c = clean(s); if c.count >= 2, !out.contains(c) { out.append(c) } }
        add(raw)
        let cjk = String(raw.filter { !$0.isASCII || $0 == " " })
        let latin = String(raw.unicodeScalars.filter { $0.isASCII }.map(Character.init))
        if latin.filter(\.isLetter).count >= 3 { add(latin) }
        add(cjk)
        for sep in ["：", ":", " - ", "-", "·", "|", "/"] where raw.contains(sep) {
            for part in raw.components(separatedBy: sep) { add(part) }
        }
        return Array(out.prefix(6))
    }

    private static func searchOne(title: String, year: Int?, tv: Bool) async -> TMDBMatch? {
        var q = ["query": title, "include_adult": "false"]
        if let year { q[tv ? "first_air_date_year" : "year"] = String(year) }
        guard let r = request(tv ? "/search/tv" : "/search/movie", q) else { return nil }
        // retry rate limits / network blips instead of leaving the item in 其他
        for attempt in 0..<4 {
            do {
                let o = try await HTTP.json(r)
                return o.arr("results").first.map { match($0, kind: tv ? "tv" : "movie") }
            } catch let e as HTTPStatusError where e.code == 429 || e.code >= 500 {
                try? await Task.sleep(for: .seconds(min(10, Double(e.retryAfter ?? (attempt + 1) * 2))))
            } catch {
                try? await Task.sleep(for: .seconds(Double(attempt + 1)))
            }
        }
        return nil
    }

    /// All results for the 编辑信息 sheet (no cache, user-driven).
    static func searchList(_ query: String, tv: Bool) async -> [TMDBMatch] {
        guard let r = request(tv ? "/search/tv" : "/search/movie", ["query": query, "include_adult": "false"]),
              let o = try? await HTTP.json(r) else { return [] }
        return o.arr("results").prefix(20).map { match($0, kind: tv ? "tv" : "movie") }
    }

    /// Direct lookup, used for [tmdbid=123] in file / folder names.
    static func byId(_ id: Int, tv: Bool) async -> TMDBMatch? {
        guard id > 0 else { return nil }
        guard let r = request("/\(tv ? "tv" : "movie")/\(id)", [:]), let o = try? await HTTP.json(r) else { return nil }
        var m = match(o, kind: tv ? "tv" : "movie")
        if m.genreIds.isEmpty { m.genreIds = o.arr("genres").compactMap { $0.int("id") } }
        return m.id == 0 ? nil : m
    }

    /// "[tmdbid=123]", "{tmdb-123}", "tmdbid-123" anywhere in a path.
    static func idInPath(_ s: String) -> Int? {
        guard let r = s.range(of: #"tmdb(id)?[=\-]\s*(\d+)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return Int(s[r].filter(\.isNumber))
    }

    static func match(_ it: [String: Any], kind: String) -> TMDBMatch {
        let date = it.str(kind == "tv" ? "first_air_date" : "release_date") ?? ""
        return TMDBMatch(id: it.int("id") ?? 0, kind: kind,
                         title: it.str(kind == "tv" ? "name" : "title") ?? "",
                         originalTitle: it.str(kind == "tv" ? "original_name" : "original_title"),
                         year: Int(date.prefix(4)),
                         overview: it.str("overview"),
                         poster: it.str("poster_path").flatMap { URL(string: imageBase + "w500" + $0) },
                         backdrop: it.str("backdrop_path").flatMap { URL(string: imageBase + "w1280" + $0) },
                         rating: (it["vote_average"] as? NSNumber)?.doubleValue,
                         genreIds: (it["genre_ids"] as? [Int]) ?? [],
                         date: date.isEmpty ? nil : date)
    }

    /// Episode names/stills for a season.
    /// Season details are fetched once per show+season and cached (3 days, so airing shows pick up new episodes).
    static func season(tvId: Int, season: Int) async -> [Int: (name: String, still: URL?, overview: String?)] {
        guard tvId > 0 else { return [:] }
        let key = "\(tvId)|\(season)|\(AppSettings.shared.tmdbLanguage)"
        if let c = TMDBCache.shared.season(key) {
            return Dictionary(uniqueKeysWithValues: c.map { ($0.key, (name: $0.value.name, still: $0.value.still, overview: $0.value.overview)) })
        }
        guard let r = request("/tv/\(tvId)/season/\(season)", [:]) else { return [:] }
        let o: [String: Any]
        do { o = try await HTTP.json(r) }
        catch let e as HTTPStatusError where e.code == 404 { return [:] }      // 这季 TMDB 上没有：不是网络问题
        catch { netFlag?.set(); return [:] }      // V9 分季信息取不到 = 网络失败，matchLoop 不记失败账本、稍后重试
        var out: [Int: (name: String, still: URL?, overview: String?)] = [:]
        var store: [Int: TMDBCache.Ep] = [:]
        for e in o.arr("episodes") {
            guard let n = e.int("episode_number") else { continue }
            out[n] = (e.str("name") ?? "", e.str("still_path").flatMap { URL(string: imageBase + "w300" + $0) }, e.str("overview"))
            store[n] = TMDBCache.Ep(name: out[n]!.name, still: out[n]!.still, overview: out[n]!.overview)
        }
        TMDBCache.shared.setSeason(key, store)
        return out
    }
}

// MARK: - Rich details for the detail page

struct TMDBCast: Hashable, Codable { var name: String; var role: String; var photo: URL?; var id: Int? = nil }

struct TMDBDetails: Codable {
    var title: String
    var date: String?          // yyyy/M/d
    var countries: [String]
    var genres: [String]
    var rating: Double?
    var voteCount: Int?
    var overview: String?
    var logo: URL?
    var posterHi: URL?
    var totalEpisodes: Int?
    var seasonCount: Int?
    var runtime: Int?
    var cast: [TMDBCast]
    var tagline: String?
    var certification: String?
    var related: [Int] = []     // TMDB recommendations + similar, best first
    var keywords: [String] = [] // lowercased
    var collectionId: Int? = nil
    var collectionName: String? = nil
    var collectionPoster: URL? = nil
    var regionCodes: [String] = []
    var lang: String? = nil
    var backdrop: URL? = nil   // 1.23.252 详情页模糊背景用
}

extension TMDB {
    // 1023 内存详情也带时间戳（原只查磁盘 30 天、内存命中永不过期，posterHi/logo 换了进程内不刷新）
    nonisolated(unsafe) private static var cache: [String: (at: Date, d: TMDBDetails)] = [:]
    private static let cacheLock = NSLock()
    // 1.23.39：详情落盘（原来只在内存，重开 App 就要重拉；拉失败的片子详情一直缺）。30 天内有效。
    private static let detailsDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("tmdb-details", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static func detailsFile(_ k: String) -> URL {
        detailsDir.appendingPathComponent("\(k)-\(AppSettings.shared.tmdbLanguage).json")
    }
    private static func cached(_ k: String) -> TMDBDetails? {
        cacheLock.lock()
        if let c = cache[k], Date().timeIntervalSince(c.at) < 30 * 86400 { cacheLock.unlock(); return c.d }
        cacheLock.unlock()
        let f = detailsFile(k)
        guard let attr = try? FileManager.default.attributesOfItem(atPath: f.path), let mod = attr[.modificationDate] as? Date,
              Date().timeIntervalSince(mod) < 30 * 86400,
              let data = try? Data(contentsOf: f), let d = try? JSONDecoder().decode(TMDBDetails.self, from: data) else { return nil }
        cacheLock.lock(); cache[k] = (mod, d); cacheLock.unlock()   // 1023 内存时间戳用文件时间，不续命
        return d
    }
    /// 1023 过期详情兜底：刷新请求失败时先用旧的（海报/简介都在），不整页空白
    private static func cachedStale1023(_ k: String) -> TMDBDetails? {
        cacheLock.lock(); let c = cache[k]?.d; cacheLock.unlock()
        if let c { return c }
        let f = detailsFile(k)
        guard let data = try? Data(contentsOf: f),
              let d = try? JSONDecoder().decode(TMDBDetails.self, from: data) else { return nil }
        return d
    }
    private static func store(_ k: String, _ d: TMDBDetails) {
        cacheLock.lock(); cache[k] = (Date(), d); cacheLock.unlock()
        let f = detailsFile(k)
        DispatchQueue.global(qos: .utility).async { if let data = try? JSONEncoder().encode(d) { try? data.write(to: f, options: .atomic) } }
    }
    /// 只读缓存（内存 / 磁盘），不联网：详情页进来时同步用，避免先空后跳
    static func cachedDetails(id: Int, tv: Bool) -> TMDBDetails? {
        guard id > 0 else { return nil }
        return cached("\(tv ? "tv" : "movie")-\(id)")
    }
    /// 详情页要用的 TMDB id：条目自己的；本地 NFO（负数）或没有时，用文件名 / 路径里的 tmdbid
    static func detailsId(_ item: LibraryItem) -> Int? {
        if let t = item.tmdbId, t > 0 { return t }
        if let t = item.nfoTmdb, t > 0 { return t }
        return item.files.lazy.compactMap { TMDB.idInPath($0.file.path + "/" + $0.file.name) }.first
    }

    /// 1.23.34：只取制作公司 / 播出频道 / 所属合集（分类用），不走缓存、不带 append_to_response
    struct Studios { var nets: [String]; var keywords: [String] = []; var collectionId: Int?; var collectionName: String?; var collectionPoster: URL? }
    static func studios(id: Int, tv: Bool) async -> Studios? {
        guard id > 0, let r = request("/\(tv ? "tv" : "movie")/\(id)", ["append_to_response": "keywords"]), let o = try? await HTTP.json(r) else { return nil }
        let kws = ((o.dict("keywords")?.arr(tv ? "results" : "keywords")) ?? []).compactMap { $0.str("name")?.lowercased() }
        let nets = (o.arr("networks") + o.arr("production_companies")).compactMap { $0.str("name").map { "net:" + $0.lowercased() } }
        let c = o.dict("belongs_to_collection")
        return Studios(nets: nets, keywords: kws, collectionId: c?.int("id"), collectionName: c?.str("name"),
                       collectionPoster: c?.str("poster_path").flatMap { URL(string: imageBase + "w500" + $0) })
    }

    static func details(id: Int, tv: Bool, fresh1064: Bool = false) async -> TMDBDetails? {
        guard id > 0 else { return nil }
        let key = "\(tv ? "tv" : "movie")-\(id)"
        // 1064 海报恢复绕 30 天详情缓存真拉新图；拉取失败也不回旧缓存
        // （旧缓存正是死图来源），返回 nil 让恢复链判失败进冷却重试。
        if !fresh1064, let c = cached(key) { return c }
        let lang = AppSettings.shared.tmdbLanguage
        let short = String(lang.prefix(2))
        guard let r = request("/\(tv ? "tv" : "movie")/\(id)",
                              ["append_to_response": tv ? "aggregate_credits,images,content_ratings,recommendations,similar,keywords" : "credits,images,release_dates,recommendations,similar,keywords",
                               "include_image_language": "\(short),en,null"]),
              let o = try? await HTTP.json(r) else { return fresh1064 ? nil : cachedStale1023(key) }   // 1023；1064 fresh 不回旧死图
        let rawDate = o.str(tv ? "first_air_date" : "release_date") ?? ""
        var date: String?
        let parts = rawDate.split(separator: "-").compactMap { Int($0) }
        if parts.count == 3 { date = "\(parts[0])/\(parts[1])/\(parts[2])" }
        let countryCodes: [String] = tv ? ((o["origin_country"] as? [String]) ?? [])
                                        : o.arr("production_countries").compactMap { $0.str("iso_3166_1") }
        let loc = Locale(identifier: lang)
        let countries = countryCodes.prefix(2).map { loc.localizedString(forRegionCode: $0) ?? $0 }
        let genres = o.arr("genres").compactMap { $0.str("name") }
        // logo: prefer UI language, then English, then any
        let logos = o.dict("images")?.arr("logos") ?? []
        let logo = (logos.first { $0.str("iso_639_1") == short } ?? logos.first { $0.str("iso_639_1") == "en" } ?? logos.first)?
            .str("file_path").flatMap { URL(string: imageBase + "w500" + $0) }
        // cast
        var cast: [TMDBCast] = []
        if tv {
            for c in (o.dict("aggregate_credits")?.arr("cast") ?? []).prefix(20) {
                let role = c.arr("roles").first?.str("character") ?? ""
                cast.append(TMDBCast(name: c.str("name") ?? "", role: role, photo: c.str("profile_path").flatMap { URL(string: imageBase + "w185" + $0) }, id: c.int("id")))
            }
        } else {
            for c in (o.dict("credits")?.arr("cast") ?? []).prefix(20) {
                cast.append(TMDBCast(name: c.str("name") ?? "", role: c.str("character") ?? "", photo: c.str("profile_path").flatMap { URL(string: imageBase + "w185" + $0) }, id: c.int("id")))
            }
        }
        var cert: String?
        if tv {
            let rs = o.dict("content_ratings")?.arr("results") ?? []
            cert = (rs.first { $0.str("iso_3166_1") == "US" } ?? rs.first)?.str("rating")
        } else {
            let rs = o.dict("release_dates")?.arr("results") ?? []
            let pick = rs.first { $0.str("iso_3166_1") == "US" } ?? rs.first
            cert = pick?.arr("release_dates").compactMap { $0.str("certification") }.first { !$0.isEmpty }
        }
        let d = TMDBDetails(title: o.str(tv ? "name" : "title") ?? "",
                            date: date, countries: countries, genres: genres,
                            rating: (o["vote_average"] as? NSNumber)?.doubleValue,
                            voteCount: o.int("vote_count"),
                            overview: o.str("overview"),
                            logo: logo,
                            posterHi: o.str("poster_path").flatMap { URL(string: imageBase + "w780" + $0) },
                            totalEpisodes: o.int("number_of_episodes"),
                            seasonCount: o.int("number_of_seasons"),
                            runtime: o.int("runtime") ?? (o["episode_run_time"] as? [Int])?.first ?? o.dict("last_episode_to_air")?.int("runtime"),
                            cast: cast,
                            tagline: o.str("tagline"),
                            certification: cert,
                            related: {
                                var seen = Set<Int>(); var out: [Int] = []
                                for k in ["recommendations", "similar"] {
                                    for r in o.dict(k)?.arr("results") ?? [] { if let i = r.int("id"), seen.insert(i).inserted { out.append(i) } }
                                }
                                return out
                            }(),
                            keywords: ((o.dict("keywords")?.arr(tv ? "results" : "keywords")) ?? []).compactMap { $0.str("name")?.lowercased() }
                                + (o.arr("networks") + o.arr("production_companies")).compactMap { $0.str("name").map { "net:" + $0.lowercased() } }
                                + ["#v2", "#v3", "#v4", "#v5"],
                            collectionId: o.dict("belongs_to_collection")?.int("id"),
                            collectionName: o.dict("belongs_to_collection")?.str("name"),
                            collectionPoster: o.dict("belongs_to_collection")?.str("poster_path").flatMap { URL(string: imageBase + "w500" + $0) },
                            regionCodes: {
                                var out: [String] = []
                                for c in ((o["origin_country"] as? [String]) ?? []) + o.arr("production_countries").compactMap({ $0.str("iso_3166_1") }) where !out.contains(c) { out.append(c) }
                                return out
                            }(),
                            lang: o.str("original_language"),
                            backdrop: o.str("backdrop_path").flatMap { URL(string: imageBase + "w780" + $0) })
        store(key, d)
        return d
    }
}


// MARK: - TMDB disk cache

final class TMDBCache: @unchecked Sendable {
    static let shared = TMDBCache()
    struct Ep: Codable { var name: String; var still: URL?; var overview: String? }
    fileprivate struct SeasonEntry: Codable { var at: Date; var eps: [Int: Ep] }
    // 1023 匹配带时间戳：30 天过期重搜（TMDB poster_path/backdrop 换了旧 URL 不再永久沿用）。
    // 旧格式（无时间戳）解码兼容见文件末 Disk 扩展：记为 distantPast = 已过期，首次重搜刷新、失败沿用旧值。
    fileprivate struct MatchEntry: Codable { var at: Date; var match: TMDBMatch }
    fileprivate struct Disk: Codable { var matches: [String: MatchEntry] = [:]; var seasons: [String: SeasonEntry] = [:] }
    static let matchTTL1023: TimeInterval = 30 * 86_400
    private var disk = Disk()
    private var dirty = false
    private let lock = NSLock()
    private let url: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("tmdb-cache.json")
    }()

    private init() {
        if let d = try? Data(contentsOf: url), let v = try? JSONDecoder().decode(Disk.self, from: d) { disk = v }
    }

    static func searchKey(_ title: String, _ year: Int?, _ tv: Bool) -> String {
        let norm = title.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
        return "\(tv ? "tv" : "movie")|\(norm)|\(year ?? 0)|\(AppSettings.shared.tmdbLanguage)"
    }

    /// 1023 未过期才算命中；过期返回 nil 触发重搜（旧值走 staleMatch 兜底）
    func match(_ k: String) -> TMDBMatch? {
        lock.lock(); defer { lock.unlock() }
        guard let e = disk.matches[k], Date().timeIntervalSince(e.at) < Self.matchTTL1023 else { return nil }
        return e.match
    }
    /// 1023 不论过期与否的旧匹配（刷新失败兜底用）
    func staleMatch(_ k: String) -> TMDBMatch? { lock.lock(); defer { lock.unlock() }; return disk.matches[k]?.match }
    func setMatch(_ k: String, _ m: TMDBMatch) { lock.lock(); disk.matches[k] = MatchEntry(at: Date(), match: m); dirty = true; lock.unlock() }
    /// 1023 过期刷新无果：把下次重试推迟 7 天（时间戳回拨到 TTL-7天前），不每次扫描都重搜
    func deferMatch(_ k: String) {
        lock.lock()
        if var e = disk.matches[k] { e.at = Date().addingTimeInterval(-(Self.matchTTL1023 - 7 * 86_400)); disk.matches[k] = e; dirty = true }
        lock.unlock()
    }

    func season(_ k: String) -> [Int: Ep]? {
        lock.lock(); defer { lock.unlock() }
        guard let e = disk.seasons[k], Date().timeIntervalSince(e.at) < 3 * 86_400 else { return nil }
        return e.eps
    }
    func clearSeasons() { lock.lock(); disk.seasons = [:]; dirty = true; lock.unlock() }
    func setSeason(_ k: String, _ eps: [Int: Ep]) { lock.lock(); disk.seasons[k] = SeasonEntry(at: Date(), eps: eps); dirty = true; lock.unlock() }

    func flush() {
        lock.lock()
        guard dirty else { lock.unlock(); return }
        dirty = false
        let snapshot = disk
        lock.unlock()
        if let d = try? JSONEncoder().encode(snapshot) { try? d.write(to: url, options: .atomic) }
    }
}

// 1023 TMDBCache.Disk 旧格式兼容解码（encode 仍走合成实现，写新格式）
extension TMDBCache.Disk {
    private enum LegacyKeys1023: String, CodingKey { case matches, seasons }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LegacyKeys1023.self)
        seasons = try c.decodeIfPresent([String: TMDBCache.SeasonEntry].self, forKey: .seasons) ?? [:]
        if let fresh = try? c.decode([String: TMDBCache.MatchEntry].self, forKey: .matches) {
            matches = fresh
        } else if let legacy = try? c.decode([String: TMDBMatch].self, forKey: .matches) {
            matches = legacy.mapValues { TMDBCache.MatchEntry(at: .distantPast, match: $0) }
        } else {
            matches = [:]
        }
    }
}
