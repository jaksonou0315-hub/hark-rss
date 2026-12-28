import SwiftUI

// MARK: - 1.23.49 歌手中英文名合并（1.23.52 扩展：韩文/日文/英文/简繁体，见 runAuto）（用户 2026-12-07：「周杰伦不就是 Jay Chou，为什么不放在一起」）
// 别名表：别名（小写）→ 主名。歌手列表、歌手页、MV 都按主名归到一起；歌曲本身的标签不改。
// 自动：库里每个只有拉丁字母的歌手名，到 Apple Music 中国区搜一次歌手（不搜歌、不改标签）；
//      返回的中文名正好是库里另一位歌手时才合并，主名用中文名。每个名字只查一次，结果存本机；间隔 3 秒（iTunes 限流）。
// 手动：歌手页 ⋯ › 合并到其他歌手 / 拆开合并。手动的优先，自动不会覆盖。

@MainActor
final class ArtistAlias: ObservableObject {
    static let shared = ArtistAlias()
    private let mapKey = "music.artistAlias"        // [别名小写: 主名]
    private let manualKey = "music.artistAliasManual" // 手动设的别名小写（自动不碰）
    private let blockKey = "music.artistAliasBlock"   // 手动拆开的别名小写（自动不再合）
    private let lookedKey = "music.artistAliasLooked" // 查过的名字小写
    // 935 反向索引（主名小写 → 别名集合）+ canon/display 缓存：原 names(of:) 每格全量扫 map、
    // display 每格重算简繁/语言，歌手列表/地区分类 O(格子×别名表)。map/zh/langs 一变全失效重建。
    private var byCanon935: [String: Set<String>]?
    private var canonCache935: [String: String] = [:]
    private var displayCache935: [String: String] = [:]
    private var normCache935: [String: String] = [:]
    @Published private(set) var map: [String: String] {
        didSet { byCanon935 = nil; canonCache935 = [:]; displayCache935 = [:] }
    }
    /// 933 后台整理状态（歌手列表顶部显）：原后台查别名/中文名全无提示，
    /// 失败还写负缓存永不重试；现在状态可见、失败明说、负缓存 7 天过期重试
    @Published private(set) var status933: String?
    private var autoTask: Task<Void, Never>?

    // 933 负缓存时间戳：key = "id:/mb:/zh:" + 名字小写 → 查无时刻
    private let negKey933 = "music.artistAliasNeg933"
    // 935 负缓存时间戳内存缓存 + 合并落盘：原每查一位歌手整表读+写 UserDefaults（400 位 = 400 次整表）。
    // 负缓存丢了只是下次重查，不丢用户数据，故防抖 2 秒合并写。
    private var negCache935: [String: Double]?
    private var negWriteTask935: Task<Void, Never>?
    private func negDict935() -> [String: Double] {
        if let d = negCache935 { return d }
        let d = (UserDefaults.standard.dictionary(forKey: negKey933) as? [String: Double]) ?? [:]
        negCache935 = d
        return d
    }
    private func negExpired933(_ kind: String, _ name: String) -> Bool {
        guard let at = negDict935()[kind + ":" + name.lowercased()] else { return true }   // 旧负缓存无时间戳：过期重查一次
        return Date().timeIntervalSince1970 - at > 7 * 86400
    }
    private func markNeg933(_ kind: String, _ name: String) {
        var d = negDict935()
        d[kind + ":" + name.lowercased()] = Date().timeIntervalSince1970
        negCache935 = d
        guard negWriteTask935 == nil else { return }
        negWriteTask935 = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self else { return }
            self.negWriteTask935 = nil
            if let d = self.negCache935 { UserDefaults.standard.set(d, forKey: self.negKey933) }
        }
    }

    private init() {
        map = (UserDefaults.standard.dictionary(forKey: mapKey) as? [String: String]) ?? [:]
    }

    static func canon(_ name: String) -> String {
        if let c = shared.canonCache935[name] { return c }
        let c = shared.map[name.trimmed.lowercased()] ?? name
        if shared.canonCache935.count > 8192 { shared.canonCache935 = [:] }
        shared.canonCache935[name] = c
        return c
    }
    /// 935 norm 记忆化（繁→简 transform 是 display/lang 的大头）；纯函数，名字集合有界
    static func normCached935(_ s: String) -> String {
        if let n = shared.normCache935[s] { return n }
        let n = norm(s)
        if shared.normCache935.count > 8192 { shared.normCache935 = [:] }
        shared.normCache935[s] = n
        return n
    }
    /// 1.23.132 显示名（用户：歌手统一显示中文名，没有中文名的用他国家的原文）
    /// 顺序：联网查到的中文名 → 别名里的简体中文 → 繁体中文 → 韩文 / 日文原名 → 主名
    static func display(_ name: String) -> String {
        if let d = shared.displayCache935[name] { return d }
        let d = displayUncached935(name)
        if shared.displayCache935.count > 8192 { shared.displayCache935 = [:] }
        shared.displayCache935[name] = d
        return d
    }
    private static func displayUncached935(_ name: String) -> String {
        let c = canon(name)
        let all = [c] + Array(shared.names(of: c)).sorted()
        // 1.23.221 中国区中文名如果其实就是标成日文的那个全汉字名（米津玄師 → 米津玄师），不当中文
        if let z = shared.zh[c.lowercased()], !z.isEmpty, lang(z) != "ja", !all.contains(where: { lang($0) == "ja" && normCached935($0) == normCached935(z) }) { return prettyLatin545(z) }
        func rank(_ s: String) -> Int {
            let l = lang(s)
            if l == "ja" || l == "ko" || hasHangul(s) || hasKana(s) { return 2 }
            if hasCJK(s) {
                if l == "zh-Hans" { return 0 }
                if l == "zh-Hant" { return 1 }
                return hans(s) == s.lowercased() ? 0 : 1
            }
            return 3
        }
        let best = all.min { rank($0) < rank($1) } ?? c
        return prettyLatin545(rank(best) < rank(c) ? best : c)
    }
    /// 1.23.545 纯拉丁小写艺名显示首字母大写（iu→IU、jay chou→Jay Chou）：
    /// 只动全小写拉丁词（≤3 字母短名全大写），混合大小写/中文/韩文日文原样不碰
    static func prettyLatin545(_ s: String) -> String {
        s.split(separator: " ", omittingEmptySubsequences: false).map { w -> String in
            let word = String(w)
            let letters = word.filter { $0.isLetter }
            guard !letters.isEmpty, letters.allSatisfy({ $0.isASCII && $0.isLowercase }) else { return word }
            if letters.count <= 3 { return word.uppercased() }
            return word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }
    // MARK: 1.23.221 别名语言标记（规整后的名字 → zh-Hans / zh-Hant / ja / ko / en）；没标记的按文字猜
    nonisolated static let langKey = "music.artistLang"
    @Published private(set) var langs: [String: String] = (UserDefaults.standard.dictionary(forKey: "music.artistLang") as? [String: String]) ?? [:] {
        didSet { displayCache935 = [:] }
    }
    /// 标记优先；没有就按假名 / 谚文猜，全汉字不猜（交给 display 的简繁判断）
    static func lang(_ s: String) -> String? {
        if let l = shared.langs[normCached935(s)], !l.isEmpty { return l }
        if hasKana(s) { return "ja" }
        if hasHangul(s) { return "ko" }
        return nil
    }
    /// 记标记（已有的不覆盖）
    func tag(_ names: [String: String]) {
        var changed = false
        for (n, l) in names where !n.isEmpty && !l.isEmpty && langs[n] == nil { langs[n] = l; changed = true }
        if changed { UserDefaults.standard.set(langs, forKey: Self.langKey) }
    }
    static func mbLang(_ locale: String?) -> String? {
        guard let l = locale?.lowercased() else { return nil }
        if l.hasPrefix("ja") { return "ja" }
        if l.hasPrefix("ko") { return "ko" }
        if l.hasPrefix("en") { return "en" }
        if l == "zh_hant" || l.hasPrefix("zh_tw") || l.hasPrefix("zh_hk") || l.hasPrefix("zh_mo") { return "zh-Hant" }
        if l.hasPrefix("zh") { return "zh-Hans" }
        return nil
    }

    // MARK: 1.23.222 外部 ID：主名小写 → MusicBrainz MBID / Apple Music artistId；MBID → 说明（disambiguation）
    nonisolated static let mbidKey = "music.artistMBID"
    nonisolated static let appleIdKey = "music.artistAppleId"
    nonisolated static let disambKey = "music.artistMBDisamb"
    private(set) var mbids: [String: String] = (UserDefaults.standard.dictionary(forKey: "music.artistMBID") as? [String: String]) ?? [:]
    private(set) var disambs: [String: String] = (UserDefaults.standard.dictionary(forKey: "music.artistMBDisamb") as? [String: String]) ?? [:]
    /// 同名不同人时名字后面的说明：MusicBrainz disambiguation，没有就用 MBID 前 8 位
    func disambiguation(_ mbid: String) -> String {
        if let d = disambs[mbid], !d.isEmpty { return d }
        return "MBID " + String(mbid.prefix(8))
    }
    /// 库里所有歌手名 + 别名（小写）
    static func knownNames(_ names: [String]) -> Set<String> {
        var s = Set<String>()
        for n in names { s.insert(n.lowercased()); s.formUnion(shared.names(of: canon(n))) }
        return s
    }
    /// 真合唱：拆出 ≥2 个名字且每个都是库里已有的歌手或别名（Simon & Garfunkel 这类整体名不拆）
    static func isTrueCollab(_ name: String, known: Set<String>) -> Bool {
        let whole = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let ps = MusicStore.artistNames(name).subtracting([whole])
        guard ps.count >= 2 else { return false }
        return ps.allSatisfy { known.contains($0) || known.contains(canon($0).lowercased()) }
    }

    private let zhKey = "music.artistZh"   // 主名小写 → Apple Music 中国区中文名（"" = 没有）
    @Published private(set) var zh: [String: String] = (UserDefaults.standard.dictionary(forKey: "music.artistZh") as? [String: String]) ?? [:] {
        didSet { displayCache935 = [:] }
    }
    /// 935 反向索引懒建：主名小写 → 指向它的别名 key 集合（与原 filter 口径一致）
    private func reverseIndex935() -> [String: Set<String>] {
        if let r = byCanon935 { return r }
        var r: [String: Set<String>] = [:]
        for (k, v) in map { r[v.lowercased(), default: []].insert(k) }
        byCanon935 = r
        return r
    }
    /// 这位歌手的所有名字（主名 + 别名，小写）
    func names(of canonical: String) -> Set<String> {
        let c = canonical.lowercased()
        return (reverseIndex935()[c] ?? []).union([c])
    }
    func aliases(of canonical: String) -> [String] {
        let c = canonical.lowercased()
        return (reverseIndex935()[c] ?? []).filter { $0 != c }.sorted()
    }

    /// 1.23.252 补 歌手页「名字写法」：曲库标签里归到这位歌手的原始写法（保留大小写）+ 别名表里的写法 + 查到的中文名，去重
    func spellings(of canonical: String) -> [String] {
        let c = canonical.lowercased()
        var seen = Set<String>()
        var out: [String] = []
        func add(_ s: String) {
            let t = s.trimmed
            guard !t.isEmpty, t != "未知歌手", seen.insert(t.lowercased()).inserted else { return }
            out.append(t)
        }
        add(canonical)
        for a in MusicStore.shared.albums where a.artist.lowercased() == c {
            for t in a.tracks {
                add(MusicCoverSearch.cleanArtist(t.rawAlbumArtistName))
                if Self.canon(t.artist).lowercased() == c { add(t.artist) }
            }
        }
        for k in names(of: canonical).sorted() { add(k) }
        if let z = zh[c], !z.isEmpty { add(z) }
        return out
    }

    private func save() {
        MusicEntity.invalidate()      // 1.23.252 补 歌手 ID 索引重建
        MusicRegions.shared.schedule()
        UserDefaults.standard.set(map, forKey: mapKey)
        MusicStore.shared.regroup()
    }
    private func list(_ key: String) -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }

    /// 手动：把 `from` 并到 `into`（`from` 原来的别名一起跟过去）
    func merge(_ from: String, into: String) {
        let f = from.lowercased(), target = Self.canon(into)
        guard f != target.lowercased() else { return }
        for k in reverseIndex935()[f] ?? [] { map[k] = target }
        map[f] = target
        var manual = list(manualKey); manual.insert(f)
        UserDefaults.standard.set(Array(manual), forKey: manualKey)
        var block = list(blockKey); block.remove(f)
        UserDefaults.standard.set(Array(block), forKey: blockKey)
        save()
    }
    /// 875 manual 域：手动合并 / 手动拆开名单全量应用。blocked 从别名表移除，
    /// manual 写入（指向它的旧别名一并改指主名，同 merge 口径），本地原手动
    /// 名单里已不在 manual 的条目一并撤掉；自动合并的别名不动。
    func applySync875(manual: [String: String], blocked: Set<String>) {
        let manual875 = Dictionary(manual.map { ($0.key.lowercased(), $0.value) },
                                   uniquingKeysWith: { a, _ in a })
        let blocked875 = Set(blocked.map { $0.lowercased() })
        for k in list(manualKey) where manual875[k] == nil { map[k] = nil }
        for k in blocked875 { map[k] = nil }
        // 935 反向索引随改随更新，避免每条手动合并全量扫 map
        var rev875 = reverseIndex935()
        for (k, target) in manual875 where k != target.lowercased() {
            for k2 in rev875[k] ?? [] {
                if let old = map[k2] { rev875[old.lowercased()]?.remove(k2) }
                map[k2] = target
                rev875[target.lowercased(), default: []].insert(k2)
            }
            if let old = map[k] { rev875[old.lowercased()]?.remove(k) }
            map[k] = target
            rev875[target.lowercased(), default: []].insert(k)
        }
        UserDefaults.standard.set(Array(manual875.keys), forKey: manualKey)
        UserDefaults.standard.set(Array(blocked875), forKey: blockKey)
        save()
    }
    /// 手动：拆开这位歌手的所有别名
    func split(_ canonical: String) {
        let c = canonical.lowercased()
        let keys = reverseIndex935()[c] ?? []
        var block = list(blockKey)
        for k in keys { map[k] = nil; block.insert(k) }
        UserDefaults.standard.set(Array(block), forKey: blockKey)
        save()
    }

    // MARK: 自动

    func scheduleAuto() {
        autoTask?.cancel()
        autoTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.runAuto()
        }
    }

    private static func hasCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }
    }
    private static func isLatin(_ s: String) -> Bool {
        s.unicodeScalars.contains { CharacterSet.letters.contains($0) } &&
            !s.unicodeScalars.contains { $0.value > 0x24F && CharacterSet.letters.contains($0) }
    }
    nonisolated private static func hans(_ s: String) -> String { (s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s).lowercased() }

    // 1.23.52（用户 2026-12-07：「不同国家的文字以及简体繁体名字都放在一个歌手的页面」）
    /// 比较用：繁→简、小写、去掉空格和标点
    nonisolated static func norm(_ s: String) -> String {
        hans(s).folding(options: [.widthInsensitive, .diacriticInsensitive], locale: nil).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }
    /// 1.23.252 补 常见中文粉丝昵称（规整后）→ 歌手原名（规整后）。只在两边都出现在库里（或原名在 MusicBrainz 别名里）时合并
    static let nicknames: [String: String] = [
        "霉霉": "taylorswift", "水果姐": "katyperry", "卡姐": "ladygaga", "碧梨": "billieeilish",
        "黴黴": "taylorswift",
    ].reduce(into: [:]) { $0[norm($1.key)] = norm($1.value) }
    /// 「아이유 (IU)」「周杰倫（Jay Chou）」→ 整个名字 + 括号外 + 括号里
    static func parts(_ s: String) -> [String] {
        var out = [s]
        let r = s.replacingOccurrences(of: "（", with: "(").replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
        if let a = r.firstIndex(of: "("), let b = r[a...].firstIndex(of: ")") {
            let outer = (String(r[..<a]) + String(r[r.index(after: b)...])).trimmed
            let inner = String(r[r.index(after: a)..<b]).trimmed
            if !outer.isEmpty { out.append(outer) }
            if !inner.isEmpty { out.append(inner) }
        }
        return out
    }
    private static func hasHangul(_ s: String) -> Bool { s.unicodeScalars.contains { (0xAC00...0xD7AF).contains($0.value) || (0x1100...0x11FF).contains($0.value) } }
    private static func hasKana(_ s: String) -> Bool { s.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) } }

    /// 合唱名（「HIGH4 & 아이유 (IU)」）：不参与自动合并，也不能当主名（1.24.0，用户 2026-12-08「歌手名字也改错了」）
    static func isCollab(_ s: String) -> Bool { MusicStore.artistNames(s).count >= 3 }
    private func runAuto() async {
        defer { if Task.isCancelled { status933 = nil } }   // 933 被新一轮取消不留假状态
        // 935 合唱判定/拆名按名字记忆化：原 all 过滤、purge、mbOf 逐首/逐名重复拆分解析
        var collabCache935: [String: Bool] = [:]
        func collab935(_ n: String) -> Bool {
            if let c = collabCache935[n] { return c }
            let c = Self.isCollab(n); collabCache935[n] = c; return c
        }
        var namesCache935: [String: Set<String>] = [:]
        func artistNames935(_ n: String) -> Set<String> {
            if let c = namesCache935[n] { return c }
            let c = MusicStore.artistNames(n); namesCache935[n] = c; return c
        }
        let store = MusicStore.shared
        // 库里出现过的歌手名（专辑歌手 + MV 合唱名单里的每个人）
        var all = Set<String>()
        for a in store.artists { all.insert(a.name) }
        for a in store.albums { all.insert(a.artist) }
        for t in store.mvs { all.formUnion(artistNames935(t.artist)) }
        all.formUnion(map.values)
        all = all.filter { $0 != "未知歌手" && !$0.isEmpty && !collab935($0) }
        // 以前自动合到合唱名下的，先撤掉（手动的不动）
        let manual0 = list(manualKey)
        var purged = false
        for (k, v) in map where !manual0.contains(k) && (collab935(v) || collab935(k)) { map[k] = nil; purged = true }
        guard all.count > 1 else { return }
        let block = list(blockKey), manual = list(manualKey)
        let sizes = Dictionary(store.artists.map { ($0.name.lowercased(), $0.albums.count) }, uniquingKeysWith: +)

        // 并查集：同一个人的各种写法
        var parent: [String: String] = [:]
        func find(_ x: String) -> String { var x = x; while let p = parent[x], p != x { x = p }; return x }
        // 1.23.222 两边都有 MusicBrainz ID 且不同：不是同一个人，不合并（标签里的 ID 优先，其次查到的）
        var mbOf: [String: Set<String>] = [:]
        for t in store.musicTracks {
            if let m = t.mbArtistId { for n in artistNames935(t.artist) { mbOf[n, default: []].insert(m) } }
            if let m = t.mbAlbumArtistId, let aa = t.albumArtist { mbOf[aa.lowercased(), default: []].insert(m) }
        }
        for (k, v) in mbids where mbOf[k] == nil { mbOf[k] = [v] }
        var groupMB: [String: Set<String>] = [:]
        func union(_ a: String, _ b: String) {
            let ra = find(a), rb = find(b)
            guard ra != rb else { return }
            let ma = groupMB[ra] ?? mbOf[ra.lowercased()] ?? [], mb2 = groupMB[rb] ?? mbOf[rb.lowercased()] ?? []
            if !ma.isEmpty, !mb2.isEmpty, ma.isDisjoint(with: mb2) { return }
            parent[ra] = rb
            groupMB[rb] = ma.union(mb2)
        }
        for n in all { parent[n] = n }
        // 已经合并过的（含手动）留在一起
        for n in all { let c = Self.canon(n); if c != n, all.contains(c) { union(n, c) } }

        // 1) 本机：简繁体 / 大小写 / 空格标点不同的同一个名字；括号里的另一个名字（아이유 (IU) = 아이유 = IU）
        var byNorm: [String: String] = [:]
        for n in all.sorted() {
            for p in Self.parts(n) {
                let k = Self.norm(p)
                guard k.count >= 2 || Self.hasCJK(p) || Self.hasHangul(p) else { continue }   // 太短的拉丁名不按括号合（如「G」）
                if let o = byNorm[k] { union(n, o) } else { byNorm[k] = n }
            }
        }
        // 1.23.252 补 粉丝昵称（霉霉 = Taylor Swift）：昵称和对应歌手都在库里才合并
        func mergeNicknames(_ mbAl: [String: [String]]) {
            for (nick, target) in Self.nicknames {
                guard let a = byNorm[nick] else { continue }
                if let b = byNorm[target] { union(a, b); continue }
                for n in all where mbAl[n.lowercased()]?.contains(target) == true { union(a, n) }
            }
        }

        // 合并：主名优先用已有的主名，其次中文（简体），再其次专辑多的
        // 1.23.252 补：本机规则（简繁 / 大小写 / 标点 / 括号 / 昵称）先合并一次，不用等后面联网查完
        var changed = false
        func commit() {
            var groups: [String: [String]] = [:]
            for n in all { groups[find(n), default: []].append(n) }
            // 935 反向索引建一次随改随更新（原每改一位全量扫 map）；主名排序键预计算（原比较器里反复 hans 转换）
            var rev935 = reverseIndex935()
            for g in groups.values where g.count > 1 {
                let gSet935 = Set(g)
                let existing = g.map { Self.canon($0) }.first { c in gSet935.contains(c) && map[c.lowercased()] == nil && Self.canon(c) == c }
                let target = existing ?? g.map { n -> (String, Bool, Bool, Int) in
                    (n, Self.hasCJK(n) && !Self.hasKana(n), Self.hans(n) == n.lowercased(), sizes[n.lowercased()] ?? 0)
                }.sorted { a, b in
                    if a.1 != b.1 { return a.1 }
                    if a.2 != b.2 { return a.2 }
                    return a.3 > b.3
                }[0].0
                for n in g where n != target {
                    let k = n.lowercased()
                    guard k != target.lowercased(), !block.contains(k), !manual.contains(k), map[k] != target else { continue }
                    for k2 in rev935[k] ?? [] {
                        if let old = map[k2] { rev935[old.lowercased()]?.remove(k2) }
                        map[k2] = target
                        rev935[target.lowercased(), default: []].insert(k2)
                    }
                    if let old = map[k] { rev935[old.lowercased()]?.remove(k) }
                    map[k] = target
                    rev935[target.lowercased(), default: []].insert(k)
                    changed = true
                }
            }
        }
        let mb0 = (UserDefaults.standard.dictionary(forKey: mbKey) as? [String: [String]]) ?? [:]
        mergeNicknames(mb0)
        commit()
        if changed || purged { save(); changed = false; purged = false }

        // 2) 联网：按文字去对应地区的 Apple Music 搜歌手，名字完全对得上才记下它的 artistId；同一个 artistId = 同一个人
        var failed933 = 0
        var ids = (UserDefaults.standard.dictionary(forKey: idKey) as? [String: String]) ?? [:]
        // 933 查无（"") 7 天后重试，网络失败不写负缓存下次再查
        let todo = all.filter { (ids[$0.lowercased()] == nil || (ids[$0.lowercased()] == "" && negExpired933("id", $0))) && !block.contains($0.lowercased()) }.sorted()
        if !todo.isEmpty { status933 = "正在整理歌手别名（还剩 \(min(todo.count, 400)) 位）…" }
        for (i933, name) in todo.prefix(400).enumerated() {
            if Task.isCancelled { break }
            let r933 = await Self.artistId(name)
            if r933.failed { failed933 += 1 }   // 网络失败：不写负缓存
            else {
                ids[name.lowercased()] = r933.id ?? ""
                if r933.id == nil { markNeg933("id", name) }
                // 935 每 20 位合并落盘一次（原每位整表写）；循环后统一补写，取消也不丢已查结果
                if i933 % 20 == 19 { UserDefaults.standard.set(ids, forKey: idKey) }
            }
            if i933 % 10 == 9 { status933 = "正在整理歌手别名（还剩 \(max(0, min(todo.count, 400) - i933 - 1)) 位）…" }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
        UserDefaults.standard.set(ids, forKey: idKey)   // 935 合并落盘收尾
        var apple = (UserDefaults.standard.dictionary(forKey: Self.appleIdKey) as? [String: String]) ?? [:]
        for n in all { if let id = ids[n.lowercased()], !id.isEmpty, apple[Self.canon(n).lowercased()] == nil { apple[Self.canon(n).lowercased()] = id } }
        UserDefaults.standard.set(apple, forKey: Self.appleIdKey)
        var byId: [String: String] = [:]
        for n in all {
            guard let id = ids[n.lowercased()], !id.isEmpty else { continue }
            if let o = byId[id] { union(n, o) } else { byId[id] = n }
        }

        // 3) 1.23.114 MusicBrainz 别名（免费，1 次/秒）：拉丁名查到的歌手，名字或别名里正好有库里另一个名字才合并
        // 1.23.252 补：拉丁名先查；之后同组里还没有任何名字查到的，再用中文 / 日文 / 韩文名去查（MusicBrainz 别名带各语言写法）
        var mb = (UserDefaults.standard.dictionary(forKey: mbKey) as? [String: [String]]) ?? [:]
        func applyMB() {
            for n in all {
                guard let al = mb[n.lowercased()], !al.isEmpty else { continue }
                for a in al where a != Self.norm(n) { if let o = byNorm[a], o != n { union(n, o) } }
            }
        }
        func lookMB(_ todo: [String], _ cap: Int) async {
            var sinceWrite935 = 0
            for name in todo.prefix(cap) {
                if Task.isCancelled { break }
                let (al, tags, mid, dis, failedMB933) = await Self.mbAliases(name)
                if failedMB933 { failed933 += 1; try? await Task.sleep(nanoseconds: 1_100_000_000); continue }   // 933 网络失败不写负缓存
                mb[name.lowercased()] = al
                if al.isEmpty { markNeg933("mb", name) }
                tag(tags)
                if let mid {
                    mbids[Self.canon(name).lowercased()] = mid
                    if let dis, !dis.isEmpty { disambs[mid] = dis }
                }
                // 935 每 20 位合并落盘（原每位三张表整表写）；函数尾统一补写
                sinceWrite935 += 1
                if sinceWrite935 >= 20 {
                    sinceWrite935 = 0
                    UserDefaults.standard.set(mb, forKey: mbKey)
                    UserDefaults.standard.set(mbids, forKey: Self.mbidKey)
                    UserDefaults.standard.set(disambs, forKey: Self.disambKey)
                }
                try? await Task.sleep(nanoseconds: 1_100_000_000)
            }
            UserDefaults.standard.set(mb, forKey: mbKey)
            UserDefaults.standard.set(mbids, forKey: Self.mbidKey)
            UserDefaults.standard.set(disambs, forKey: Self.disambKey)
        }
        // 947: split hot predicates for type-checker (logic unchanged)
        func mbMissing947(_ n: String) -> Bool {
            let v: [String]? = mb[n.lowercased()]
            if v == nil { return true }
            return v?.isEmpty == true && negExpired933("mb", n)
        }
        let mbTodo = all.filter { Self.isLatin($0) && mbMissing947($0) && !block.contains($0.lowercased()) }.sorted()
        await lookMB(mbTodo, 300)
        applyMB()
        var hitRoots = Set<String>()
        for n in all where mb[n.lowercased()]?.isEmpty == false { hitRoots.insert(find(n)) }
        let mbTodo2 = all.filter { !Self.isLatin($0) && mbMissing947($0) && !block.contains($0.lowercased()) && !hitRoots.contains(find($0)) }.sorted()
        await lookMB(mbTodo2, 200)
        applyMB()
        mergeNicknames(mb)

        // 4) 1.23.132 没有中文名的歌手：用同一个 Apple Music artistId 去中国区取它的中文名，只用来显示
        let canons = Set(all.map { Self.canon($0) })
        var zhSinceWrite935 = 0
        for c in canons.sorted().prefix(200) where zh[c.lowercased()] == nil || (zh[c.lowercased()] == "" && negExpired933("zh", c)) {
            if Task.isCancelled { break }
            let nm = [c] + Array(self.names(of: c))
            if nm.contains(where: { Self.hasCJK($0) && !Self.hasKana($0) }) { continue }
            guard let id = nm.compactMap({ ids[$0.lowercased()] }).first(where: { !$0.isEmpty }) else { continue }
            let r933 = await Self.zhName(id: id)
            if r933.failed { failed933 += 1 }   // 933 网络失败不写负缓存
            else {
                let z = r933.name ?? ""
                zh[c.lowercased()] = z
                if z.isEmpty { markNeg933("zh", c) } else { tag([Self.norm(z): "zh-Hans"]) }
                zhSinceWrite935 += 1   // 935 合并落盘，循环后补写
                if zhSinceWrite935 >= 20 { zhSinceWrite935 = 0; UserDefaults.standard.set(zh, forKey: zhKey) }
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
        UserDefaults.standard.set(zh, forKey: zhKey)

        commit()
        if changed || purged { save() }
        status933 = nil
        // 933 后台失败明说（原全静默+负缓存永不重试）
        if failed933 > 0, !Task.isCancelled {
            MusicToast851.shared.show("歌手别名整理：\(failed933) 位没查成（网络问题），下次打开自动重试", seconds: 4)
        }
    }
    private let idKey = "music.artistAliasIds"
    /// 1.23.132 Apple Music 中国区按 artistId 查歌手名，含汉字（不含假名）才算中文名
    /// 933 failed = 网络/服务失败（不写负缓存）；name nil 且不 failed = 确实没有中文名
    private static func zhName(id: String) async -> (name: String?, failed: Bool) {
        guard let u = URL(string: "https://itunes.apple.com/lookup?id=\(id)&country=cn") else { return (nil, true) }
        guard let (d, r) = try? await URLSession.shared.data(from: u),
              (r as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let rs = o["results"] as? [[String: Any]] else { return (nil, true) }
        guard let n = rs.first?["artistName"] as? String else { return (nil, false) }
        let p = parts(n).first { hasCJK($0) && !hasKana($0) && !hasHangul($0) }
        return (p.map { $0.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? $0 }, false)
    }
    private let mbKey = "music.artistAliasMB"   // 名字小写 → MusicBrainz 名字+别名（已规范化）；[] = 没对上
    /// 只认 score 100 且名字或别名和查询完全一致的那一位
    /// 933 末位 failed = 网络/服务失败（不写负缓存）；空数组且不 failed = 确实没对上
    private static func mbAliases(_ name: String) async -> ([String], [String: String], String?, String?, Bool) {
        var c = URLComponents(string: "https://musicbrainz.org/ws/2/artist/")!
        c.queryItems = [.init(name: "query", value: "artist:\"\(name)\" OR alias:\"\(name)\""), .init(name: "fmt", value: "json"), .init(name: "limit", value: "3")]
        guard let u = c.url else { return ([], [:], nil, nil, true) }
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.setValue("HarkPlayer/1.23 ( jaksonou0315@gmail.com )", forHTTPHeaderField: "User-Agent")
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let rs = o["artists"] as? [[String: Any]] else { return ([], [:], nil, nil, true) }
        let want = norm(name)
        for x in rs {
            guard (x["score"] as? Int ?? 0) >= 100, let an = x["name"] as? String else { continue }
            let al = (x["aliases"] as? [[String: Any]]) ?? []
            var names = [an] + al.compactMap { $0["name"] as? String }
            if let sn = x["sort-name"] as? String { names.append(sn) }
            let ns = Set(names.map(norm)).filter { !$0.isEmpty }
            guard ns.contains(want) else { continue }
            // 1.23.221 顺带记语言：别名自带 locale；没有的看假名 / 谚文；全汉字且歌手国家是 JP → ja
            let jp = (x["country"] as? String)?.uppercased() == "JP"
            var tags: [String: String] = [:]
            func guess(_ n: String) -> String? {
                if hasKana(n) { return "ja" }
                if hasHangul(n) { return "ko" }
                if jp, hasCJK(n) { return "ja" }
                return nil
            }
            for a in al {
                guard let n = a["name"] as? String else { continue }
                if let l = mbLang(a["locale"] as? String) ?? guess(n) { tags[norm(n)] = l }
            }
            if tags[norm(an)] == nil, let l = guess(an) { tags[norm(an)] = l }
            MusicBio.saveInfo(x)   // 1.23.223 出生 / 国家 / 流派，顺带存
            return (Array(ns), tags, x["id"] as? String, x["disambiguation"] as? String, false)
        }
        return ([], [:], nil, nil, false)
    }
    /// 1.23.62：查 artistId 时顺带记下 Apple Music 的流派（名字小写 → primaryGenreName），地区分类用，不额外联网
    nonisolated static let genreKey = "music.artistGenre"   // 名字小写 → Apple Music artistId（"" = 查过没对上）

    /// 按名字的文字选地区（韩文→韩区、日文→日区、中文→中国区再台湾区、拉丁→美区再中国区），名字对得上才算
    /// 933 failed = 任一区网络/服务失败（不写负缓存）；id nil 且不 failed = 确实没对上
    private static func artistId(_ name: String) async -> (id: String?, failed: Bool) {
        let stores: [String] = hasHangul(name) ? ["kr"] : hasKana(name) ? ["jp"] : hasCJK(name) ? ["cn", "tw"] : ["us", "cn"]
        let want = Set(parts(name).map(norm))
        var anyFail933 = false
        for cc in stores {
            var c = URLComponents(string: "https://itunes.apple.com/search")!
            c.queryItems = [.init(name: "term", value: name), .init(name: "entity", value: "musicArtist"),
                            .init(name: "attribute", value: "artistTerm"), .init(name: "limit", value: "5"), .init(name: "country", value: cc)]
            guard let u = c.url, let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200,
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let rs = o["results"] as? [[String: Any]] else { anyFail933 = true; continue }
            for x in rs {
                guard let an = x["artistName"] as? String, let id = x["artistId"] else { continue }
                if !want.isDisjoint(with: parts(an).map(norm)) {
                    if let g = x["primaryGenreName"] as? String, !g.isEmpty {
                        var d = (UserDefaults.standard.dictionary(forKey: genreKey) as? [String: String]) ?? [:]
                        d[name.lowercased()] = g
                        UserDefaults.standard.set(d, forKey: genreKey)
                    }
                    return ("\(id)", false)
                }
            }
            if cc != stores.last { try? await Task.sleep(nanoseconds: 3_000_000_000) }
        }
        return (nil, anyFail933)
    }
}

/// 歌手页 ⋯ › 合并到其他歌手
struct ArtistMergeSheet: View {
    let name: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = MusicStore.shared
    @State private var q = ""
    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    Text("把「\(name)」并到选中的歌手名下（例如 Jay Chou 并到 周杰伦）。只改归类，不改歌曲标签；可以在歌手页 ⋯ 里拆开。")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
                ForEach(store.artists.filter { $0.name != name && (q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)) }) { a in
                    Button {
                        ArtistAlias.shared.merge(name, into: a.name)
                        dismiss()
                    } label: {
                        HStack {
                            Text(a.name).foregroundStyle(.primary)
                            Spacer()
                            Text("\(a.albums.count) 张").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                }
            }.glassRows() }.musicSheetPage785()   // 785 白页进白底/934 深页统一播放菜单 glass787
            .searchable(text: $q, placement: Device.isPad ? .navigationBarDrawer(displayMode: .always) : .automatic, prompt: "搜索歌手")
            .tint(.textSelection833)   // 833 搜索框选区深蓝可见
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
            .navigationTitle("合并到其他歌手")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}
