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
    @Published private(set) var map: [String: String]
    private var autoTask: Task<Void, Never>?

    private init() {
        map = (UserDefaults.standard.dictionary(forKey: mapKey) as? [String: String]) ?? [:]
    }

    static func canon(_ name: String) -> String { shared.map[name.trimmed.lowercased()] ?? name }
    /// 1.23.132 显示名（用户：歌手统一显示中文名，没有中文名的用他国家的原文）
    /// 顺序：联网查到的中文名 → 别名里的简体中文 → 繁体中文 → 韩文 / 日文原名 → 主名
    static func display(_ name: String) -> String {
        let c = canon(name)
        let all = [c] + Array(shared.names(of: c)).sorted()
        // 1.23.221 中国区中文名如果其实就是标成日文的那个全汉字名（米津玄師 → 米津玄师），不当中文
        if let z = shared.zh[c.lowercased()], !z.isEmpty, lang(z) != "ja", !all.contains(where: { lang($0) == "ja" && norm($0) == norm(z) }) { return prettyLatin545(z) }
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
    @Published private(set) var langs: [String: String] = (UserDefaults.standard.dictionary(forKey: "music.artistLang") as? [String: String]) ?? [:]
    /// 标记优先；没有就按假名 / 谚文猜，全汉字不猜（交给 display 的简繁判断）
    static func lang(_ s: String) -> String? {
        if let l = shared.langs[norm(s)], !l.isEmpty { return l }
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
    @Published private(set) var zh: [String: String] = (UserDefaults.standard.dictionary(forKey: "music.artistZh") as? [String: String]) ?? [:]
    /// 这位歌手的所有名字（主名 + 别名，小写）
    func names(of canonical: String) -> Set<String> {
        let c = canonical.lowercased()
        return Set(map.filter { $0.value.lowercased() == c }.keys).union([c])
    }
    func aliases(of canonical: String) -> [String] {
        let c = canonical.lowercased()
        return map.filter { $0.value.lowercased() == c && $0.key != c }.keys.sorted()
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
        for (k, v) in map where v.lowercased() == f { map[k] = target }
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
        for (k, target) in manual875 where k != target.lowercased() {
            for (k2, v) in map where v.lowercased() == k { map[k2] = target }
            map[k] = target
        }
        UserDefaults.standard.set(Array(manual875.keys), forKey: manualKey)
        UserDefaults.standard.set(Array(blocked875), forKey: blockKey)
        save()
    }
    /// 手动：拆开这位歌手的所有别名
    func split(_ canonical: String) {
        let c = canonical.lowercased()
        let keys = map.filter { $0.value.lowercased() == c }.keys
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
        let store = MusicStore.shared
        // 库里出现过的歌手名（专辑歌手 + MV 合唱名单里的每个人）
        var all = Set<String>()
        for a in store.artists { all.insert(a.name) }
        for a in store.albums { all.insert(a.artist) }
        for t in store.mvs { all.formUnion(MusicStore.artistNames(t.artist)) }
        all.formUnion(map.values)
        all = all.filter { $0 != "未知歌手" && !$0.isEmpty && !Self.isCollab($0) }
        // 以前自动合到合唱名下的，先撤掉（手动的不动）
        let manual0 = list(manualKey)
        var purged = false
        for (k, v) in map where !manual0.contains(k) && (Self.isCollab(v) || Self.isCollab(k)) { map[k] = nil; purged = true }
        guard all.count > 1 else { return }
        let block = list(blockKey), manual = list(manualKey)
        let sizes = Dictionary(store.artists.map { ($0.name.lowercased(), $0.albums.count) }, uniquingKeysWith: +)

        // 并查集：同一个人的各种写法
        var parent: [String: String] = [:]
        func find(_ x: String) -> String { var x = x; while let p = parent[x], p != x { x = p }; return x }
        // 1.23.222 两边都有 MusicBrainz ID 且不同：不是同一个人，不合并（标签里的 ID 优先，其次查到的）
        var mbOf: [String: Set<String>] = [:]
        for t in store.musicTracks {
            if let m = t.mbArtistId { for n in MusicStore.artistNames(t.artist) { mbOf[n, default: []].insert(m) } }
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
            for g in groups.values where g.count > 1 {
                let existing = g.map { Self.canon($0) }.first { c in g.contains(c) && map[c.lowercased()] == nil && Self.canon(c) == c }
                let target = existing ?? g.sorted { a, b in
                    let ca = Self.hasCJK(a) && !Self.hasKana(a), cb = Self.hasCJK(b) && !Self.hasKana(b)
                    if ca != cb { return ca }
                    let sa = Self.hans(a) == a.lowercased(), sb = Self.hans(b) == b.lowercased()
                    if sa != sb { return sa }
                    return (sizes[a.lowercased()] ?? 0) > (sizes[b.lowercased()] ?? 0)
                }[0]
                for n in g where n != target {
                    let k = n.lowercased()
                    guard k != target.lowercased(), !block.contains(k), !manual.contains(k), map[k] != target else { continue }
                    for (k2, v) in map where v.lowercased() == k { map[k2] = target }
                    map[k] = target
                    changed = true
                }
            }
        }
        let mb0 = (UserDefaults.standard.dictionary(forKey: mbKey) as? [String: [String]]) ?? [:]
        mergeNicknames(mb0)
        commit()
        if changed || purged { save(); changed = false; purged = false }

        // 2) 联网：按文字去对应地区的 Apple Music 搜歌手，名字完全对得上才记下它的 artistId；同一个 artistId = 同一个人
        var ids = (UserDefaults.standard.dictionary(forKey: idKey) as? [String: String]) ?? [:]
        let todo = all.filter { ids[$0.lowercased()] == nil && !block.contains($0.lowercased()) }.sorted()
        for name in todo.prefix(400) {
            if Task.isCancelled { break }
            ids[name.lowercased()] = await Self.artistId(name) ?? ""
            UserDefaults.standard.set(ids, forKey: idKey)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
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
            for name in todo.prefix(cap) {
                if Task.isCancelled { break }
                let (al, tags, mid, dis) = await Self.mbAliases(name)
                mb[name.lowercased()] = al
                tag(tags)
                if let mid {
                    mbids[Self.canon(name).lowercased()] = mid
                    if let dis, !dis.isEmpty { disambs[mid] = dis }
                    UserDefaults.standard.set(mbids, forKey: Self.mbidKey)
                    UserDefaults.standard.set(disambs, forKey: Self.disambKey)
                }
                UserDefaults.standard.set(mb, forKey: mbKey)
                try? await Task.sleep(nanoseconds: 1_100_000_000)
            }
        }
        let mbTodo = all.filter { Self.isLatin($0) && mb[$0.lowercased()] == nil && !block.contains($0.lowercased()) }.sorted()
        await lookMB(mbTodo, 300)
        applyMB()
        var hitRoots = Set<String>()
        for n in all where mb[n.lowercased()]?.isEmpty == false { hitRoots.insert(find(n)) }
        let mbTodo2 = all.filter { !Self.isLatin($0) && mb[$0.lowercased()] == nil && !block.contains($0.lowercased()) && !hitRoots.contains(find($0)) }.sorted()
        await lookMB(mbTodo2, 200)
        applyMB()
        mergeNicknames(mb)

        // 4) 1.23.132 没有中文名的歌手：用同一个 Apple Music artistId 去中国区取它的中文名，只用来显示
        let canons = Set(all.map { Self.canon($0) })
        for c in canons.sorted().prefix(200) where zh[c.lowercased()] == nil {
            if Task.isCancelled { break }
            let nm = [c] + Array(self.names(of: c))
            if nm.contains(where: { Self.hasCJK($0) && !Self.hasKana($0) }) { continue }
            guard let id = nm.compactMap({ ids[$0.lowercased()] }).first(where: { !$0.isEmpty }) else { continue }
            let z = await Self.zhName(id: id) ?? ""
            zh[c.lowercased()] = z
            if !z.isEmpty { tag([Self.norm(z): "zh-Hans"]) }
            UserDefaults.standard.set(zh, forKey: zhKey)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }

        commit()
        if changed || purged { save() }
    }
    private let idKey = "music.artistAliasIds"
    /// 1.23.132 Apple Music 中国区按 artistId 查歌手名，含汉字（不含假名）才算中文名
    private static func zhName(id: String) async -> String? {
        guard let u = URL(string: "https://itunes.apple.com/lookup?id=\(id)&country=cn"),
              let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let rs = o["results"] as? [[String: Any]],
              let n = rs.first?["artistName"] as? String else { return nil }
        let p = parts(n).first { hasCJK($0) && !hasKana($0) && !hasHangul($0) }
        return p.map { $0.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? $0 }
    }
    private let mbKey = "music.artistAliasMB"   // 名字小写 → MusicBrainz 名字+别名（已规范化）；[] = 没对上
    /// 只认 score 100 且名字或别名和查询完全一致的那一位
    private static func mbAliases(_ name: String) async -> ([String], [String: String], String?, String?) {
        var c = URLComponents(string: "https://musicbrainz.org/ws/2/artist/")!
        c.queryItems = [.init(name: "query", value: "artist:\"\(name)\" OR alias:\"\(name)\""), .init(name: "fmt", value: "json"), .init(name: "limit", value: "3")]
        guard let u = c.url else { return ([], [:], nil, nil) }
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.setValue("HarkPlayer/1.23 ( jaksonou0315@gmail.com )", forHTTPHeaderField: "User-Agent")
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let rs = o["artists"] as? [[String: Any]] else { return ([], [:], nil, nil) }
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
            return (Array(ns), tags, x["id"] as? String, x["disambiguation"] as? String)
        }
        return ([], [:], nil, nil)
    }
    /// 1.23.62：查 artistId 时顺带记下 Apple Music 的流派（名字小写 → primaryGenreName），地区分类用，不额外联网
    nonisolated static let genreKey = "music.artistGenre"   // 名字小写 → Apple Music artistId（"" = 查过没对上）

    /// 按名字的文字选地区（韩文→韩区、日文→日区、中文→中国区再台湾区、拉丁→美区再中国区），名字对得上才算
    private static func artistId(_ name: String) async -> String? {
        let stores: [String] = hasHangul(name) ? ["kr"] : hasKana(name) ? ["jp"] : hasCJK(name) ? ["cn", "tw"] : ["us", "cn"]
        let want = Set(parts(name).map(norm))
        for cc in stores {
            var c = URLComponents(string: "https://itunes.apple.com/search")!
            c.queryItems = [.init(name: "term", value: name), .init(name: "entity", value: "musicArtist"),
                            .init(name: "attribute", value: "artistTerm"), .init(name: "limit", value: "5"), .init(name: "country", value: cc)]
            guard let u = c.url, let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200,
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let rs = o["results"] as? [[String: Any]] else { continue }
            for x in rs {
                guard let an = x["artistName"] as? String, let id = x["artistId"] else { continue }
                if !want.isDisjoint(with: parts(an).map(norm)) {
                    if let g = x["primaryGenreName"] as? String, !g.isEmpty {
                        var d = (UserDefaults.standard.dictionary(forKey: genreKey) as? [String: String]) ?? [:]
                        d[name.lowercased()] = g
                        UserDefaults.standard.set(d, forKey: genreKey)
                    }
                    return "\(id)"
                }
            }
            if cc != stores.last { try? await Task.sleep(nanoseconds: 3_000_000_000) }
        }
        return nil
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
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(store.artists.filter { $0.name != name && (q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)) }) { a in
                    Button {
                        ArtistAlias.shared.merge(name, into: a.name)
                        dismiss()
                    } label: {
                        HStack {
                            Text(a.name).foregroundStyle(.primary)
                            Spacer()
                            Text("\(a.albums.count) 张").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }.glassRows() }.musicSheetPage785()   // 785 白页进白底/深页进原海军蓝（原 glassPage 写死深底漏网）
            .searchable(text: $q, placement: Device.isPad ? .navigationBarDrawer(displayMode: .always) : .automatic, prompt: "搜索歌手")
            .tint(.textSelection833)   // 833 搜索框选区深蓝可见
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
            .navigationTitle("合并到其他歌手")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}
