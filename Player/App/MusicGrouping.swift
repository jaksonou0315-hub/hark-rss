import Foundation

// MARK: - 1.23.33 专辑归并：同一张专辑读完标签后不再被拆成多张
// 规则（按优先级）：
// 1. 同一文件夹（CD1 / Disc 2 这层子文件夹算同一个）里专辑名归一后相同 → 一张，不管歌手
// 2. 合辑：标签有合辑标记（TCMP / COMPILATION / cpil），或者专辑里歌手太分散 → 专辑艺人「群星」
// 3. 同专辑只要有一首写了专辑艺人，其余空的都用它
// 4. 专辑名归一只用来比较：去多余空格、全半角统一、去掉 [Disc 1] / CD2 等后缀（转成碟号）、繁简统一；显示仍用原名
// 5. 有 MusicBrainz 专辑 ID 时按它分组（同文件夹里不同 ID 的分开，不同文件夹同一 ID 的合并）
// 7. 手动「合并为一张」：按自动 key 记在 UserDefaults（music.albumMerge），重扫不覆盖
// 8. 启动时对已有歌曲重算（不重扫网盘），旧 key 上的有声书设置 / 隐藏 / 标记互移 / 收听位置迁到新 key
// 只处理「音乐」类型文件夹里的歌；有声书 / 播客按原来的文件夹规则不动。
// 1.23.32 之前导入、还没记录子文件夹的歌，按「音乐库文件夹 + 专辑名」归并，重新扫描一次后按子文件夹精确归并。

struct MusicGroupInfo {
    var key: String
    var auto: String
    var artist: String
    var title: String
    var disc: Int?
}

enum MusicGrouping {
    static let various = "群星"
    static let mergeKey = "music.albumMerge"

    private static let suffixRe = try! NSRegularExpression(
        pattern: #"[\s\-_:·]*[\[\(（【<]?\s*(?<![a-z0-9])(?:cd|disc|disk|碟|第)\s*[-_.]?\s*(\d{1,2})\s*(?:碟|张)?\s*[\]\)）】>]?\s*$"#,
        options: [.caseInsensitive])
    private static let spaceRe = try! NSRegularExpression(pattern: #"\s+"#)
    private static let artistSplit = CharacterSet(charactersIn: "/&、,，;；")
    @MainActor private static var normCache: [String: (String, Int?)] = [:]

    /// 专辑名归一（只用于比较）+ 后缀里的碟号
    @MainActor static func normalize(_ raw: String) -> (name: String, disc: Int?) {
        if let c = normCache[raw] { return c }
        var s = raw.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? raw
        s = s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s
        s = s.lowercased()
        s = spaceRe.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
            .trimmingCharacters(in: .whitespaces)
        var disc: Int?
        let ns = s as NSString
        if let m = suffixRe.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.range.location > 0 {
            disc = Int(ns.substring(with: m.range(at: 1)))
            s = ns.substring(to: m.range.location).trimmingCharacters(in: CharacterSet(charactersIn: " -_:·"))
        }
        let r = (s, disc)
        // 935 归一缓存设上限：原只增不减，长期运行/大曲库内存持续涨；满了整表清重算
        if normCache.count > 8192 { normCache.removeAll() }
        normCache[raw] = r
        return r
    }

    /// 原名去掉碟号后缀（显示用，保留原来的大小写和繁简）
    static func stripDisc(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        let ns = s as NSString
        guard let m = suffixRe.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.range.location > 0 else { return s }
        return ns.substring(to: m.range.location).trimmingCharacters(in: CharacterSet(charactersIn: " -_:·"))
    }

    static func primaryArtist(_ a: String) -> String {
        var s = a
        for sep in [" feat.", " feat ", " ft.", " ft ", "(feat", "（feat", " featuring "] {
            if let r = s.range(of: sep, options: .caseInsensitive) { s = String(s[..<r.lowerBound]) }
        }
        return s.components(separatedBy: artistSplit).first?.trimmingCharacters(in: .whitespaces) ?? s
    }

    static func loadMerges() -> [String: String] {
        (UserDefaults.standard.dictionary(forKey: mergeKey) as? [String: String]) ?? [:]
    }

    private static func mostCommon(_ xs: [String]) -> String? {
        var c: [String: Int] = [:]
        var order: [String] = []
        for x in xs where !x.isEmpty { if c[x] == nil { order.append(x) }; c[x, default: 0] += 1 }
        return order.max { c[$0]! < c[$1]! }
    }

    /// 算出每首歌（只含 musicFolders 里的）的分组
    @MainActor static func compute(_ tracks: [MusicTrack], musicFolders: Set<UUID>, merges: [String: String]) -> [String: MusicGroupInfo] {
        // 1) 文件夹 + 归一专辑名
        var clusters: [String: [Int]] = [:]
        var order: [String] = []
        var discFromName: [Int: Int] = [:]
        for (i, t) in tracks.enumerated() where musicFolders.contains(t.folderId) {
            let (name, disc) = normalize(t.album)
            if let disc { discFromName[i] = disc }
            let container = t.folderId.uuidString + (t.dir.map { ":" + $0 } ?? "?")
            let k = container + "\u{1}" + name
            if clusters[k] == nil { order.append(k) }
            clusters[k, default: []].append(i)
        }
        // 2) 同一组里有两个以上不同的 MusicBrainz ID：按 ID 再分（没 ID 的跟最大的那组）
        var units: [[Int]] = []
        for k in order {
            let idx = clusters[k]!
            let ids = Set(idx.compactMap { tracks[$0].mbAlbumId })
            if ids.count < 2 { units.append(idx); continue }
            var by: [String: [Int]] = [:]
            var none: [Int] = []
            for i in idx { if let m = tracks[i].mbAlbumId { by[m, default: []].append(i) } else { none.append(i) } }
            let biggest = by.max { $0.value.count < $1.value.count }!.key
            by[biggest]! += none
            units += by.keys.sorted().map { by[$0]! }
        }
        // 1.24.0（用户 2026-12-08「不用专辑放在一起了」）：同名专辑里曲目号撞车（两个 1、两个 2）且年份不同 → 是不同专辑（꽃갈피 / 꽃갈피 둘），按年份拆开
        units = units.flatMap { idx -> [[Int]] in
            let slots = idx.compactMap { i in tracks[i].track.map { "\(tracks[i].disc ?? discFromName[i] ?? 1):\($0)" } }
            guard Set(slots).count < slots.count else { return [idx] }
            var by: [Int: [Int]] = [:]
            var none: [Int] = []
            for i in idx { if let y = tracks[i].year { by[y, default: []].append(i) } else { none.append(i) } }
            guard by.count >= 2 else { return [idx] }
            let biggest = by.max { $0.value.count < $1.value.count }!.key
            by[biggest]! += none
            return by.keys.sorted().map { by[$0]! }
        }
        // 691：同文件夹、同专辑名、曲目号不撞 → 自动合并，不因 albumArtist 标签不同拆成两张
        // （如原声大碟曲目 1/3 与 2/4 分在两个子目录、专辑艺人写了不同组合）。
        // 防误合并：曲目须全有编号且不撞、MusicBrainz ID 与年份不冲突，且至少有一条同专辑证据
        // （同封面 / 歌手或专辑艺人有交集 / 同父目录或同名子目录 / 合辑或原声标记 / 曲目号交错且并集连续）；
        // 通用名（Greatest Hits、精选等）只认同封面、歌手交集、同父目录，不靠交错编号或合辑标记。
        func slots691(_ idx: [Int]) -> Set<String> {
            Set(idx.compactMap { i in tracks[i].track.map { "\(tracks[i].disc ?? discFromName[i] ?? 1):\($0)" } })
        }
        func artistTokens691(_ idx: [Int]) -> Set<String> {
            var out: Set<String> = []
            for i in idx {
                let p = normalize(primaryArtist(tracks[i].artist)).name
                if !p.isEmpty { out.insert(p) }
                if let aa = tracks[i].albumArtist {
                    for part in aa.components(separatedBy: artistSplit) {
                        let n = normalize(primaryArtist(part.trimmingCharacters(in: .whitespaces))).name
                        if !n.isEmpty { out.insert(n) }
                    }
                }
            }
            return out
        }
        func compatible691(_ a: [Int], _ b: [Int], title: String) -> Bool {
            let sa = slots691(a), sb = slots691(b)
            guard sa.count == a.count, sb.count == b.count, sa.isDisjoint(with: sb) else { return false }
            let mbA = Set(a.compactMap { tracks[$0].mbAlbumId }), mbB = Set(b.compactMap { tracks[$0].mbAlbumId })
            guard mbA.isEmpty || mbB.isEmpty || !mbA.isDisjoint(with: mbB) else { return false }
            let yA = Set(a.compactMap { tracks[$0].year }), yB = Set(b.compactMap { tracks[$0].year })
            guard yA.isEmpty || yB.isEmpty || !yA.isDisjoint(with: yB) else { return false }
            let coversA = Set(a.compactMap { tracks[$0].cover }), coversB = Set(b.compactMap { tracks[$0].cover })
            let sameCover = !coversA.isEmpty && !coversA.isDisjoint(with: coversB)
            let artistOverlap = !artistTokens691(a).isDisjoint(with: artistTokens691(b))
            func dirParts(_ idx: [Int]) -> [(parent: String, leaf: String)] {
                idx.compactMap { tracks[$0].dir }.map { d in
                    let parts = d.split(separator: "/").map(String.init)
                    return (parts.dropLast().joined(separator: "/"), parts.last ?? "")
                }
            }
            let da = dirParts(a), db = dirParts(b)
            let sameParent = da.contains { x in !x.parent.isEmpty && db.contains { $0.parent == x.parent } }
            let sameLeaf = da.contains { x in !x.leaf.isEmpty && db.contains { normalize($0.leaf).name == normalize(x.leaf).name } }
            let generic = ["greatest hits", "精选", "精选集", "合辑", "live", "现场", "同名专辑", "专辑", "未知专辑", "unknown album"].contains(title)
            if generic { return sameCover || artistOverlap || sameParent }
            if sameCover || artistOverlap || sameParent || sameLeaf { return true }
            let ostLike = title.contains("原声") || title.contains("soundtrack") || title.contains("影视")
                || title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains("ost")
            if ostLike || a.contains(where: { tracks[$0].compilation == true }) || b.contains(where: { tracks[$0].compilation == true }) { return true }
            // 曲目号交错（如 1/3 与 2/4）且并集连续：同一张专辑被拆开的强证据
            func byDisc(_ s: Set<String>) -> [Int: Set<Int>] {
                var m: [Int: Set<Int>] = [:]
                for x in s { let p = x.split(separator: ":"); if p.count == 2, let d = Int(p[0]), let n = Int(p[1]) { m[d, default: []].insert(n) } }
                return m
            }
            let ma = byDisc(sa), mbd = byDisc(sb)
            for (d, na) in ma {
                guard let nb = mbd[d], let loA = na.min(), let hiA = na.max(), let loB = nb.min(), let hiB = nb.max() else { continue }
                let union = na.union(nb)
                if loA <= hiB && loB <= hiA, let lo = union.min(), let hi = union.max(), hi - lo + 1 == union.count { return true }
            }
            return false
        }
        var merged691: [[Int]] = []
        var candPos691: [String: [Int]] = [:]
        for idx in units {
            let title = normalize(mostCommon(idx.map { tracks[$0].album }) ?? tracks[idx[0]].album).name
            let cand = tracks[idx[0]].folderId.uuidString + "\u{1}" + title
            var placed = false
            for pos in candPos691[cand, default: []] where compatible691(merged691[pos], idx, title: title) {
                merged691[pos] += idx
                placed = true
                break
            }
            if !placed {
                candPos691[cand, default: []].append(merged691.count)
                merged691.append(idx)
            }
        }
        units = merged691
        var slotsByKey: [String: Set<String>] = [:]
        // 3) 每组定专辑艺人、显示名、key
        var out: [String: MusicGroupInfo] = [:]
        var byNorm: [String: (key: String, mb: String?)] = [:]
        var byMB: [String: String] = [:]
        var infoByAuto: [String: (artist: String, title: String)] = [:]
        for idx in units {
            let ts = idx.map { tracks[$0] }
            let artist: String
            let aas = ts.compactMap { $0.albumArtist?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            // 专辑歌手标签要占一半以上才算（只有一首合唱曲写了「HIGH4 & 아이유」时不能把整张专辑记到合唱名下）
            if aas.count * 2 >= ts.count, let a = mostCommon(aas) {
                artist = a
            } else if ts.contains(where: { $0.compilation == true }) {
                artist = various
            } else {
                let prim = ts.map { primaryArtist($0.artist) }.filter { !$0.isEmpty }
                var c: [String: Int] = [:]
                for p in prim { c[p, default: 0] += 1 }
                if let top = mostCommon(prim), c[top]! * 2 >= ts.count {
                    artist = top
                } else if c.count >= 3 {
                    artist = various
                } else {
                    artist = mostCommon(prim) ?? ts[0].artist
                }
            }
            let originals = ts.map { $0.album.trimmingCharacters(in: .whitespaces) }
            let common = mostCommon(originals) ?? ts[0].album
            let title = Set(originals).count > 1 ? stripDisc(common) : common
            let mb = mostCommon(ts.compactMap(\.mbAlbumId))
            let unitSlots = Set(idx.compactMap { i in tracks[i].track.map { "\(tracks[i].disc ?? discFromName[i] ?? 1):\($0)" } })
            let normBase = normalize(artist).name + "\u{1}" + normalize(title).name
            var key: String
            if let mb, let k = byMB[mb] {
                key = k
            } else if let e = byNorm[normBase], e.mb == nil || mb == nil || e.mb == mb,
                      slotsByKey[e.key, default: []].isDisjoint(with: unitSlots) {
                key = e.key
            } else {
                key = (artist + "\u{1}" + title).lowercased()
                if byNorm[normBase] != nil {
                    if let mb { key += "\u{2}" + mb }
                    else { key += "\u{2}" + (ts.compactMap(\.year).first.map(String.init) ?? String(units.count)) }
                    while infoByAuto[key] != nil { key += "+" }
                }
                byNorm[normBase] = byNorm[normBase] ?? (key, mb)
            }
            if let mb, byMB[mb] == nil { byMB[mb] = key }
            slotsByKey[key, default: []].formUnion(unitSlots)
            if infoByAuto[key] == nil { infoByAuto[key] = (artist, title) }
            for i in idx {
                out[tracks[i].id] = MusicGroupInfo(key: key, auto: key, artist: infoByAuto[key]!.artist,
                                                   title: infoByAuto[key]!.title, disc: discFromName[i])
            }
        }
        // 4) 手动合并
        if !merges.isEmpty {
            for (id, g0) in out {
                var g = g0
                var k = g.auto
                var hops = 0
                while let n = merges[k], n != k, hops < 8 { k = n; hops += 1 }
                if k != g.auto, let inf = infoByAuto[k] {
                    g.key = k; g.artist = inf.artist; g.title = inf.title
                    out[id] = g
                }
            }
        }
        return out
    }
}

extension MusicStore {
    /// 按新规则重算专辑分组，写回 groupKey 等；旧 key 上的设置迁到新 key；同组没封面的歌用组里的封面。
    /// before：调用方已经改过字段时，传进来「改之前的 key」（trackId → key）。返回是否有变化。
    @discardableResult
    func applyGrouping(before: [String: String] = [:]) -> Bool {
        let music = Set(folders.filter { $0.k == .music }.map(\.id))
        guard !music.isEmpty else { return false }
        var all = tracks
        let info = MusicGrouping.compute(all, musicFolders: music, merges: MusicGrouping.loadMerges())
        var changed = false
        var votes: [String: [String: Int]] = [:]
        for i in all.indices {
            guard let g = info[all[i].id] else { continue }
            let old = before[all[i].id] ?? all[i].albumKey
            if all[i].groupKey != g.key || all[i].groupArtist != g.artist || all[i].groupTitle != g.title || all[i].groupAuto != g.auto {
                all[i].groupKey = g.key; all[i].groupArtist = g.artist; all[i].groupTitle = g.title; all[i].groupAuto = g.auto
                changed = true
            }
            if all[i].disc == nil, let d = g.disc { all[i].disc = d; changed = true }
            if old != g.key { votes[old, default: [:]][g.key, default: 0] += 1 }
        }
        // 同组没封面的歌用组里第一张封面
        var covers: [String: String] = [:]
        for t in all where t.groupKey != nil { if let c = t.cover, covers[t.groupKey!] == nil { covers[t.groupKey!] = c } }
        for i in all.indices where all[i].cover == nil {
            if let k = all[i].groupKey, let c = covers[k] { all[i].cover = c; changed = true }
        }
        guard changed || !votes.isEmpty else { return false }
        tracks = all
        // 旧 key → 新 key（取多数）：有声书设置、隐藏、标记互移、最近听到哪首
        let map = votes.compactMapValues { $0.max { $0.value < $1.value }?.key }
        if !map.isEmpty {
            BookPrefs.shared.migrate(map)
            for (o, n) in map { MusicResume.shared.moveBook(o, to: n) }
        }
        regroup()
        return true
    }

    /// 专辑页/OST 页多选「合并为一张」（690）：并到歌最多的那张，记住（重扫、读标签都不拆开）
    func mergeAlbums(_ keys: [String]) {
        // 935 一次遍历找每组首曲（原每 key 全表 first 扫 + filter 内 keys.contains 线性查，O(n×k)）
        let keySet935 = Set(keys)
        var firstByKey935: [String: MusicTrack] = [:]
        for t in tracks where keySet935.contains(t.albumKey) && firstByKey935[t.albumKey] == nil {
            firstByKey935[t.albumKey] = t
        }
        let picked = keys.compactMap { firstByKey935[$0] }
        guard picked.count >= 2 else { return }
        let count = Dictionary(grouping: tracks.filter { keySet935.contains($0.albumKey) }, by: \.albumKey).mapValues(\.count)
        guard let target = picked.max(by: { (count[$0.albumKey] ?? 0) < (count[$1.albumKey] ?? 0) }) else { return }
        let targetAuto = target.groupAuto ?? target.albumKey
        var m = MusicGrouping.loadMerges()
        for t in picked {
            let a = t.groupAuto ?? t.albumKey
            if a != targetAuto { m[a] = targetAuto }
        }
        // 已经并到这些专辑上的也跟过去
        let autos = Set(picked.map { $0.groupAuto ?? $0.albumKey })
        for (k, v) in m where autos.contains(v) && v != targetAuto { m[k] = targetAuto }
        UserDefaults.standard.set(m, forKey: MusicGrouping.mergeKey)
        applyGrouping()
        save()
    }
}
