import Foundation

// MARK: - 875 子任务 C：manual 域（影视手动成果 + 音乐补漏）
// 影视：lib.overrides（手动匹配/季集）/ lib.excluded（+lib.excludedSig 签名）/
//       lib.splitFiles（拆分）。自动匹配结果不进同步（只认 overrides 里的手动项）。
// 音乐：recent 最近播放 / plays 播放次数 / playLog 播放记录（874 favorites 域未接，
//       放本域）+ 手动合并与别名 / 专辑手动合并 / 地区修正 / 歌手照片手动选。
// 通则同 874：逐条 LWW+墓碑、首次并集、pending 只推不应用、applying874 防回声。
// 例外三处合并语义（adjustManual875 后处理）：plays 逐曲取大、playLog 按曲
// 时间戳并集、recent 按最后播放时间排序（删除墓碑须晚于最后播放才生效）。

/// LibraryStore.Override 的镜像（原类型只有 Codable 没有 Equatable，mergeDomain 需要）
struct ICManualOverride875: Codable, Equatable {
    var match: TMDBMatch? = nil     // nil = 手动指定使用原文件数据
    var season: Int? = nil
    var episode: Int? = nil
}

struct ICManualValue875: Codable, Equatable {
    var text: String? = nil         // 别名主名 / 地区代码 / 照片地址 / 专辑合并目标 / 拆分条目键 / 排除签名 name\tsize
    var count: Int? = nil           // plays
    var at: Date? = nil             // recent 最后播放时间
    var times: [Int]? = nil         // playLog 按曲聚合的 epoch 秒（升序，封顶见下）
    var flag: Bool? = nil           // excluded / aliasBlock
    var ovr: ICManualOverride875? = nil
}

extension ICloudFolderSync874 {

    // playLog 取舍：全量 30000 条逐条进同步会让 manual.json 与 known 各涨到数 MB，
    // 且每次播放整表重写。改为按曲聚合时间戳数组，只同步近 366 天（与本机保留期
    // 一致）、每曲最近 60 次：plays 总次数逐曲取大不受影响；单曲一年听超 60 次时
    // 更早的记录不同步，周/月排行在极端重复下会少计，可接受。
    private var playLogWindow875: TimeInterval { 366 * 86400 }
    private var playLogPerTrackCap875: Int { 60 }

    /// 协调者接线用：UserDefaults 变化监听里比对本快照，变了就 schedulePush874
    /// （覆盖影视手动成果/别名/地区/照片/专辑合并这些没有 objectWillChange 的存储；
    /// recent/plays/playLog 已有 MusicUserData.objectWillChange 推送触发可复用）。
    /// applying874 期间的写入由监听方现有 guard 拦住，不回声。
    func manualSnapshot875() -> String {
        let keys = ["lib.overrides", "lib.excluded", "lib.excludedSig", "lib.splitFiles",
                    "music.artistAlias", "music.artistAliasManual", "music.artistAliasBlock",
                    "music.albumMerge", "music.region.artist", "music.region.album",
                    "artist.photo.manual"]
        var parts: [String] = []
        for k in keys {
            guard let v = d.object(forKey: k) else { parts.append(k + "=-"); continue }
            if let data = v as? Data {
                var h: UInt64 = 1469598103934665603
                for b in data { h = (h ^ UInt64(b)) &* 1099511628211 }
                parts.append("\(k)=\(data.count):\(h)")
            } else if let arr = v as? [String] {
                parts.append(k + "=" + arr.sorted().joined(separator: ","))
            } else if let dict = v as? [String: String] {
                parts.append(k + "=" + dict.keys.sorted().map { $0 + ":" + (dict[$0] ?? "") }.joined(separator: ","))
            } else {
                parts.append(k + "=" + String(describing: v))
            }
        }
        return parts.joined(separator: ";")
    }

    func syncManual875(_ root: URL) async throws -> (pending: Bool, others: [ICOtherDevice874]) {
        let maps = identityMaps874()
        let known = knownEntries874(.manual, as: ICManualValue875.self)
        var current = currentManual875(maps: maps)
        preserveManual875(&current, known: known, maps: maps)
        let r = await mergeDomain874(.manual, root: root, current: current)
        // plays 取大 / playLog 并集 / recent 按最后播放：mergeDomain 的逐条 LWW
        // 表达不了，读全部设备记录再后处理一遍（manual.json 多读一次，可接受）
        let records = await readRecords874(.manual, root: root, as: ICManualValue875.self).records
        let merged = adjustManual875(r.merged, records: records, current: current, known: known)
        if !r.pending {
            applyManual875(merged, maps: maps)
            updateApplied875(merged, maps: maps)
            // pending 时不推进 known（与 874 其余域不同）：否则下一轮本地还没
            // 应用的旧值会以「新变化」身份复活别台的删除墓碑（plays 尤其）
            saveKnown874(.manual, merged)
        }
        try await publish874(.manual, root: root, entries: merged)
        return (r.pending, r.others)
    }

    // MARK: 本地现状 → 同步条目

    private func currentManual875(maps: (toId: [String: String], toLocal: [String: UUID]))
        -> [String: ICManualValue875] {
        var current: [String: ICManualValue875] = [:]

        // 影视手动匹配：条目 id（movie:片名:年 / tv:片名…）跨设备一致；
        // split:文件id 形式的条目 id 要把文件 id 换成网盘身份串
        for (itemId, o) in LibraryStore.shared.overrides {
            let v = ICManualValue875(ovr: ICManualOverride875(match: o.match, season: o.season, episode: o.episode))
            if itemId.hasPrefix("split:") {
                guard let ok = outKey874(String(itemId.dropFirst(6)), maps.toId) else { continue }
                current["vovr|split|" + ok] = v
            } else {
                current["vovr|" + itemId] = v
            }
        }
        // 影视排除：文件 id 带源 UUID，走身份映射；无身份源只存本机。
        // 顺带带上 lib.excludedSig 的签名（文件名+大小），别台路径不同也能靠签名排除
        var sigByFile: [String: String] = [:]
        for (sig, fileId) in VideoIdMigration.excludedSigs() {
            guard let first = sig.firstIndex(of: "|"), let last = sig.lastIndex(of: "|"), first < last else { continue }
            let name = String(sig[sig.index(after: first)..<last])
            let size = String(sig[sig.index(after: last)...])
            sigByFile[fileId] = name + "\t" + size
        }
        for fileId in LibraryStore.excludedFiles() {
            guard let ok = outKey874(fileId, maps.toId) else { continue }
            current["vexc|" + ok] = ICManualValue875(text: sigByFile[fileId], flag: true)
        }
        // 影视拆分：文件 id → 条目键（通常 split:文件id），两边都换身份串
        for (fileId, itemKey) in LibraryStore.splitFiles() {
            guard let ok = outKey874(fileId, maps.toId) else { continue }
            var text: String? = itemKey
            if itemKey.hasPrefix("split:") {
                if let mapped = outKey874(String(itemKey.dropFirst(6)), maps.toId) {
                    text = "split|" + mapped
                } else {
                    text = nil   // 应用时按 split:本机文件id 重建
                }
            }
            current["vsplit|" + ok] = ICManualValue875(text: text, flag: true)
        }

        // 音乐 recent / plays / playLog：键用 musicOut874 身份映射，无身份只存本机
        let music = MusicUserData.shared
        var lastPlay: [String: Date] = [:]
        for m in music.playLog where (lastPlay[m.id] ?? .distantPast) < m.at { lastPlay[m.id] = m.at }
        for (i, id) in music.recent.enumerated() {
            guard let ok = musicOut874(id, maps.toId) else { continue }
            // recent 本身没有时间，用 playLog 最后一次播放时间；查不到的老条目
            // 用 1970 年初的合成时间保序（排在所有真实播放之后）
            let at = lastPlay[id] ?? Date(timeIntervalSince1970: Double(max(0, 200 - i)))
            current["mrecent|" + ok] = ICManualValue875(at: at)
        }
        for (id, n) in music.plays where n > 0 {
            guard let ok = musicOut874(id, maps.toId) else { continue }
            current["mplays|" + ok] = ICManualValue875(count: n)
        }
        let cut = Date().addingTimeInterval(-playLogWindow875)
        var timesByTrack: [String: [Int]] = [:]
        for m in music.playLog where m.at >= cut {
            guard let ok = musicOut874(m.id, maps.toId) else { continue }
            timesByTrack[ok, default: []].append(Int(m.at.timeIntervalSince1970))
        }
        for (ok, times) in timesByTrack {
            let capped = Array(Set(times).sorted().suffix(playLogPerTrackCap875))
            if !capped.isEmpty { current["mplog|" + ok] = ICManualValue875(times: capped) }
        }

        // 手动别名合并：只同步手动设的（music.artistAliasManual 名单 ∩ 别名表），
        // 自动合并的别名别台自己会算，不进同步；手动拆开的进 block 名单
        let aliasMap = ArtistAlias.shared.map
        let manualNames = Set(d.stringArray(forKey: "music.artistAliasManual") ?? [])
        for k in manualNames {
            if let target = aliasMap[k] { current["malias|" + k] = ICManualValue875(text: target) }
        }
        for k in Set(d.stringArray(forKey: "music.artistAliasBlock") ?? []) {
            current["mblock|" + k] = ICManualValue875(flag: true)
        }
        // 专辑手动合并（music.albumMerge，自动 key → 目标自动 key，含 \u{1} 分隔）
        for (k, v) in MusicGrouping.loadMerges() {
            current["malbum|" + k] = ICManualValue875(text: v)
        }
        // 地区修正（music.region.artist 主名小写→代码 / music.region.album 专辑key→代码）
        for (k, v) in MusicRegions.shared.manualArtist {
            current["mregartist|" + k] = ICManualValue875(text: v)
        }
        for (k, v) in MusicRegions.shared.manualAlbum {
            current["mregalbum|" + k] = ICManualValue875(text: v)
        }
        // 歌手照片手动选（artist.photo.manual 歌手名→图片地址）
        let photos = (d.dictionary(forKey: "artist.photo.manual") as? [String: String]) ?? [:]
        for (k, v) in photos where !v.isEmpty {
            current["mphoto|" + k] = ICManualValue875(text: Self.cleanURLString874(v))
        }
        return current
    }

    /// 两类保活，防止误发墓碑：
    /// 1) 本机还没加对应网盘源、映射不回来的已知条目，原样带进 current，
    ///    否则会被当成本地删除传播出去（源加回来后自然恢复应用）。
    /// 2) 本地整类为空而已知有数据（文件损坏/库还没加载完），不清空：
    ///    音乐三项全空、或影视三项全空且片库为空时，保留已知条目。
    ///    真删除（清最近播放、恢复移除等）只清一类，不受此 guard 影响。
    private func preserveManual875(_ current: inout [String: ICManualValue875],
                                   known: [String: ICSyncEntry874<ICManualValue875>],
                                   maps: (toId: [String: String], toLocal: [String: UUID])) {
        let music = MusicUserData.shared
        let musicEmpty = music.recent.isEmpty && music.plays.isEmpty && music.playLog.isEmpty
        let filmEmpty = LibraryStore.shared.overrides.isEmpty
            && LibraryStore.excludedFiles().isEmpty && LibraryStore.splitFiles().isEmpty
            && LibraryStore.shared.items.isEmpty
        let applied = appliedKeys875()
        // 整类清空只在用户点「立即同步」时传播（Medium）；平时整类为空
        // 按读失败防护。封顶截断（recent 200 / playLog 30000）掉出的
        // 条目不是删除，carry 不墓碑（Medium 封顶截断墓碑）。
        let recentCapped875 = music.recent.count >= 200
        let logCapped875 = music.playLog.count >= 30000
        let aliasEmpty875 = ArtistAlias.shared.map.isEmpty
            && (d.stringArray(forKey: "music.artistAliasManual") ?? []).isEmpty
        let albumMergeEmpty875 = MusicGrouping.loadMerges().isEmpty
        let regionEmpty875 = MusicRegions.shared.manualArtist.isEmpty
            && MusicRegions.shared.manualAlbum.isEmpty
        let photoEmpty875 = ((d.dictionary(forKey: "artist.photo.manual")
            as? [String: String]) ?? [:]).isEmpty
        for (k, e) in known where !e.deleted {
            guard let v = e.value, current[k] == nil else { continue }
            if recentCapped875, k.hasPrefix("mrecent|") { current[k] = v; continue }
            if logCapped875, k.hasPrefix("mplog|") { current[k] = v; continue }
            if !manualSync874 {
                if musicEmpty, k.hasPrefix("mrecent|") || k.hasPrefix("mplays|") || k.hasPrefix("mplog|") {
                    current[k] = v; continue
                }
                if filmEmpty, k.hasPrefix("vovr|") || k.hasPrefix("vexc|") || k.hasPrefix("vsplit|") {
                    current[k] = v; continue
                }
                if aliasEmpty875, k.hasPrefix("malias|") || k.hasPrefix("mblock|") {
                    current[k] = v; continue
                }
                if albumMergeEmpty875, k.hasPrefix("malbum|") { current[k] = v; continue }
                if regionEmpty875, k.hasPrefix("mregartist|") || k.hasPrefix("mregalbum|") {
                    current[k] = v; continue
                }
                if photoEmpty875, k.hasPrefix("mphoto|") { current[k] = v; continue }
            }
            // 需要身份映射才能应用的键：映射不回来（源还没加）或从未在本机
            // 落地过（源刚加回来、还没应用）就保活；落地过又消失的才是真删除
            if let part = mappedPart875(k),
               inKey874(part, maps.toLocal) == nil || !applied.contains(k) {
                current[k] = v
            }
        }
    }

    /// 键里需要身份映射的部分（网盘身份串|文件id），不需要映射的键返回 nil
    private func mappedPart875(_ k: String) -> String? {
        if k.hasPrefix("vovr|split|") { return String(k.dropFirst(11)) }
        if k.hasPrefix("vexc|") { return String(k.dropFirst(5)) }
        if k.hasPrefix("vsplit|") { return String(k.dropFirst(7)) }
        if k.hasPrefix("mrecent|") { return String(k.dropFirst(8)) }
        if k.hasPrefix("mplays|") { return String(k.dropFirst(7)) }
        if k.hasPrefix("mplog|") { return String(k.dropFirst(6)) }
        return nil
    }

    /// 已在本机落地过的映射类条目名单（区分真删除与从未应用）
    private func appliedKeys875() -> Set<String> {
        Set(d.stringArray(forKey: "icsync875c.applied") ?? [])
    }

    private func updateApplied875(_ merged: [String: ICSyncEntry874<ICManualValue875>],
                                  maps: (toId: [String: String], toLocal: [String: UUID])) {
        var applied = appliedKeys875().intersection(Set(merged.keys))
        for (k, e) in merged {
            guard let part = mappedPart875(k) else { continue }
            if e.deleted {
                applied.remove(k)
            } else if inKey874(part, maps.toLocal) != nil {
                applied.insert(k)
            }
        }
        d.set(Array(applied), forKey: "icsync875c.applied")
    }

    // MARK: 特殊合并语义后处理

    private func adjustManual875(_ mergedIn: [String: ICSyncEntry874<ICManualValue875>],
                                 records: [ICSyncRecord874<ICManualValue875>],
                                 current: [String: ICManualValue875],
                                 known: [String: ICSyncEntry874<ICManualValue875>])
        -> [String: ICSyncEntry874<ICManualValue875>] {
        var merged = mergedIn
        // 收集全部设备对特殊键的条目
        var byKey: [String: [ICSyncEntry874<ICManualValue875>]] = [:]
        for rec in records {
            guard let payload = rec.payload else { continue }
            for (k, e) in payload.entries where isSpecial875(k) {
                byKey[k, default: []].append(e)
            }
        }
        for k in merged.keys where isSpecial875(k) {
            var entries = byKey[k] ?? []
            if let m = merged[k] { entries.append(m) }
            // 本地现状也算一个候选：没变过用已知时间（别压过别台的删除墓碑），
            // 变过（刚播放/刚清）用现在
            if let cur = current[k] {
                let at: Date
                if let old = known[k], !old.deleted, old.value == cur { at = old.updatedAt }
                else { at = Date() }
                entries.append(ICSyncEntry874(updatedAt: at, deleted: false, value: cur))
            }
            let tombstoneAt = entries.filter { $0.deleted }.map { $0.updatedAt }.max()
            let aliveAll = entries.filter { !$0.deleted && $0.value != nil }
            // plays 没有自带时间，只能按条目时间判墓碑前后；
            // mplog/mrecent 自带播放时间，下面按播放时间判，不受条目时间刷新影响
            let alive = aliveAll.filter { e in
                if let t = tombstoneAt, e.updatedAt <= t { return false }
                return true
            }
            if k.hasPrefix("mplays|") {
                // 逐曲取大：双机各听各的不会重复计数，也不会被新设备的小计数压掉；
                // 代价是计数只能涨不能降（forget 清掉后别台再播会带回旧计数+新播放）
                guard let best = alive.compactMap({ $0.value?.count }).max() else {
                    if let t = tombstoneAt {
                        merged[k] = ICSyncEntry874(updatedAt: t, deleted: true, value: nil)
                    }
                    continue
                }
                let at = alive.map { $0.updatedAt }.max() ?? Date()
                merged[k] = ICSyncEntry874(updatedAt: at, deleted: false,
                                            value: ICManualValue875(count: best))
            } else if k.hasPrefix("mplog|") {
                var set = Set<Int>()
                for e in aliveAll { set.formUnion(e.value?.times ?? []) }
                let cut = Int(Date().addingTimeInterval(-playLogWindow875).timeIntervalSince1970)
                // 墓碑之前的播放记录不复活，墓碑之后的新播放保留
                let tombEpoch = tombstoneAt.map { Int($0.timeIntervalSince1970) } ?? 0
                let times = Array(set.filter { $0 >= cut && $0 > tombEpoch }
                    .sorted().suffix(playLogPerTrackCap875))
                guard !times.isEmpty else {
                    if let t = tombstoneAt {
                        merged[k] = ICSyncEntry874(updatedAt: t, deleted: true, value: nil)
                    }
                    continue
                }
                let at = aliveAll.map { $0.updatedAt }.max() ?? Date()
                merged[k] = ICSyncEntry874(updatedAt: at, deleted: false,
                                            value: ICManualValue875(times: times))
            } else if k.hasPrefix("mrecent|") {
                // 以最后播放时间为准：删除墓碑晚于最后播放才算删掉，
                // 别台播了别的歌导致条目时间被刷新的，不复活已清掉的记录
                guard let bestAt = aliveAll.compactMap({ $0.value?.at }).max() else { continue }
                if let t = tombstoneAt, t >= bestAt {
                    merged[k] = ICSyncEntry874(updatedAt: t, deleted: true, value: nil)
                } else {
                    let at = aliveAll.map { $0.updatedAt }.max() ?? Date()
                    merged[k] = ICSyncEntry874(updatedAt: at, deleted: false,
                                                value: ICManualValue875(at: bestAt))
                }
            }
        }
        return merged
    }

    private func isSpecial875(_ k: String) -> Bool {
        k.hasPrefix("mplays|") || k.hasPrefix("mplog|") || k.hasPrefix("mrecent|")
    }

    // MARK: 应用合并结果

    private func applyManual875(_ merged: [String: ICSyncEntry874<ICManualValue875>],
                                maps: (toId: [String: String], toLocal: [String: UUID])) {
        applying874 = true
        defer { applying874 = false }
        applyFilm875(merged, maps: maps)
        applyMusic875(merged, maps: maps)
        applyAlias875(merged)
        applyAlbumMerge875(merged)
        applyRegion875(merged)
        applyPhoto875(merged)
    }

    private func alive875C(_ merged: [String: ICSyncEntry874<ICManualValue875>],
                          _ prefix: String) -> [(String, ICManualValue875)] {
        merged.compactMap { k, e in
            guard k.hasPrefix(prefix), !e.deleted, let v = e.value else { return nil }
            return (String(k.dropFirst(prefix.count)), v)
        }
    }

    private func applyFilm875(_ merged: [String: ICSyncEntry874<ICManualValue875>],
                              maps: (toId: [String: String], toLocal: [String: UUID])) {
        var overrides: [String: LibraryStore.Override] = [:]
        for (rest, v) in alive875C(merged, "vovr|") {
            guard let o = v.ovr else { continue }
            let itemId: String
            if rest.hasPrefix("split|") {
                guard let local = inKey874(String(rest.dropFirst(6)), maps.toLocal) else { continue }
                itemId = "split:" + local
            } else {
                itemId = rest
            }
            overrides[itemId] = LibraryStore.Override(match: o.match, season: o.season, episode: o.episode)
        }
        // 本机无身份源的排除/拆分只存本机，合并时保留
        var excluded = Set(LibraryStore.excludedFiles().filter { outKey874($0, maps.toId) == nil })
        var sigs = VideoIdMigration.excludedSigs().filter { outKey874($0.value, maps.toId) == nil }
        for (ok, v) in alive875C(merged, "vexc|") {
            guard let local = inKey874(ok, maps.toLocal) else { continue }
            excluded.insert(local)
            if let text = v.text {
                let parts = text.split(separator: "\t", maxSplits: 1).map(String.init)
                if parts.count == 2, let uuid = UUID(uuidString: String(local.prefix(36))) {
                    sigs[uuid.uuidString + "|" + parts[0] + "|" + parts[1]] = local
                }
            }
        }
        var split = LibraryStore.splitFiles().filter { outKey874($0.key, maps.toId) == nil }
        for (ok, v) in alive875C(merged, "vsplit|") {
            guard let local = inKey874(ok, maps.toLocal) else { continue }
            if let text = v.text, text.hasPrefix("split|"),
               let target = inKey874(String(text.dropFirst(6)), maps.toLocal) {
                split[local] = "split:" + target
            } else if let text = v.text, !text.hasPrefix("split|") {
                split[local] = text
            } else {
                split[local] = "split:" + local
            }
        }
        let curOverrides = LibraryStore.shared.overrides
        let sameOverrides = curOverrides.count == overrides.count && curOverrides.allSatisfy { k, o in
            guard let n = overrides[k] else { return false }
            return o.match == n.match && o.season == n.season && o.episode == n.episode
        }
        guard !sameOverrides || excluded != LibraryStore.excludedFiles()
            || split != LibraryStore.splitFiles()
            || sigs != VideoIdMigration.excludedSigs() else { return }
        // LibraryStore.applySync875 已接线(overrides:excluded:split:sigs:)
        // —— overrides 是 private(set) 内存态，只写 UserDefaults 会被下次本地
        // applyMatch 整表覆盖并误发墓碑；方法内设 overrides（didSet 落盘）、写
        // lib.excluded/lib.splitFiles/lib.excludedSig，并让片库即时生效
        // （过滤已排除文件/拆出条目/重应用手动匹配，或至少下次扫描生效并明说）。
        LibraryStore.shared.applySync875(overrides: overrides, excluded: excluded,
                                          split: split, sigs: sigs)
        NotificationCenter.default.post(name: .itemEdited, object: nil)
    }

    private func applyMusic875(_ merged: [String: ICSyncEntry874<ICManualValue875>],
                               maps: (toId: [String: String], toLocal: [String: UUID])) {
        let music = MusicUserData.shared
        // recent：按最后播放时间倒序，本机无身份的排在后面保序
        var recentRows: [(String, Date)] = []
        for (ok, v) in alive875C(merged, "mrecent|") {
            guard let local = inKey874(ok, maps.toLocal), let at = v.at else { continue }
            recentRows.append((local, at))
        }
        recentRows.sort { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        var recent: [String] = []
        var seen = Set<String>()
        for (id, _) in recentRows where seen.insert(id).inserted { recent.append(id) }
        for id in music.recent where musicOut874(id, maps.toId) == nil && seen.insert(id).inserted {
            recent.append(id)
        }
        recent = Array(recent.prefix(200))
        // plays：合并结果（已逐曲取大）+ 本机无身份的
        var plays: [String: Int] = [:]
        for (ok, v) in alive875C(merged, "mplays|") {
            guard let local = inKey874(ok, maps.toLocal), let n = v.count else { continue }
            plays[local] = max(plays[local] ?? 0, n)
        }
        for (id, n) in music.plays where musicOut874(id, maps.toId) == nil {
            plays[id] = max(plays[id] ?? 0, n)
        }
        // playLog：本地全量 ∪ 合并时间戳（本地超封顶的旧记录不因应用被删），
        // 墓碑曲目删掉墓碑时间之前的本地记录；最后按本机规则修剪
        var tombAt: [String: Date] = [:]
        for (k, e) in merged where k.hasPrefix("mplog|") && e.deleted {
            if let local = inKey874(String(k.dropFirst(6)), maps.toLocal) { tombAt[local] = e.updatedAt }
        }
        var marks = music.playLog.filter { m in
            guard let t = tombAt[m.id] else { return true }
            return m.at > t
        }
        var markSet = Set(marks.map { $0.id + "\t" + String(Int($0.at.timeIntervalSince1970)) })
        for (ok, v) in alive875C(merged, "mplog|") {
            guard let local = inKey874(ok, maps.toLocal) else { continue }
            for t in v.times ?? [] {
                let key = local + "\t" + String(t)
                if markSet.insert(key).inserted {
                    marks.append(MusicPlayMark(id: local, at: Date(timeIntervalSince1970: Double(t))))
                }
            }
        }
        let cut = Date().addingTimeInterval(-playLogWindow875)
        marks = marks.filter { $0.at >= cut }.sorted { $0.at < $1.at }
        if marks.count > 30000 { marks.removeFirst(marks.count - 30000) }
        let curMarks = music.playLog.sorted { $0.at < $1.at }
        guard recent != music.recent || plays != music.plays || marks != curMarks else { return }
        // MusicUserData.applySync875 已接线(recent:plays:playLog:)
        // —— 三者 private(set) 且整表写 music-user.json，只改文件会被下次
        // changed() 覆盖并误发墓碑；方法内赋值后 changed(sync: false) 落盘
        // （同 applySync874 口径，applying874 已拦 objectWillChange 回声）。
        music.applySync875(recent: recent, plays: plays, playLog: marks)
    }

    private func applyAlias875(_ merged: [String: ICSyncEntry874<ICManualValue875>]) {
        // 同名同时有手动合并和手动拆开时，条目时间新的一边赢
        var manual: [String: String] = [:]
        var blocked = Set<String>()
        var names = Set<String>()
        for (k, _) in alive875C(merged, "malias|") { names.insert(k) }
        for (k, _) in alive875C(merged, "mblock|") { names.insert(k) }
        for name in names {
            let aliasEntry = merged["malias|" + name]
            let blockEntry = merged["mblock|" + name]
            let aliasAlive = aliasEntry.map { !$0.deleted && $0.value?.text != nil } ?? false
            let blockAlive = blockEntry.map { !$0.deleted } ?? false
            if aliasAlive && blockAlive {
                if (aliasEntry?.updatedAt ?? .distantPast) >= (blockEntry?.updatedAt ?? .distantPast) {
                    manual[name] = aliasEntry?.value?.text
                } else {
                    blocked.insert(name)
                }
            } else if aliasAlive {
                manual[name] = aliasEntry?.value?.text
            } else if blockAlive {
                blocked.insert(name)
            }
        }
        let curManualNames = Set(d.stringArray(forKey: "music.artistAliasManual") ?? [])
        var curManual: [String: String] = [:]
        for k in curManualNames { if let t = ArtistAlias.shared.map[k] { curManual[k] = t } }
        let curBlocked = Set(d.stringArray(forKey: "music.artistAliasBlock") ?? [])
        guard manual != curManual || blocked != curBlocked else { return }
        // ArtistAlias.applySync875 已接线(manual:blocked:)
        // —— map 是 private(set) 内存态，只写 UserDefaults 会被 save()/自动合并
        // 整表覆盖；方法内：blocked 的名字从 map 移除，manual 的写入 map，
        // 同步更新 music.artistAliasManual/Block 名单，最后走现有 save()
        // （含 MusicEntity.invalidate + MusicRegions.schedule + regroup）。
        // 自动合并的别名条目不要动。
        ArtistAlias.shared.applySync875(manual: manual, blocked: blocked)
    }

    private func applyAlbumMerge875(_ merged: [String: ICSyncEntry874<ICManualValue875>]) {
        var merges: [String: String] = [:]
        for (k, v) in alive875C(merged, "malbum|") {
            if let target = v.text { merges[k] = target }
        }
        guard merges != MusicGrouping.loadMerges() else { return }
        d.set(merges, forKey: MusicGrouping.mergeKey)
        MusicStore.shared.applyGrouping()
        MusicStore.shared.save()
    }

    private func applyRegion875(_ merged: [String: ICSyncEntry874<ICManualValue875>]) {
        // 走现有 setter：内存+UserDefaults+重算调度一起更新，不会被整表覆盖
        let regions = MusicRegions.shared
        for (k, e) in merged where k.hasPrefix("mregartist|") {
            let name = String(k.dropFirst(11))
            let code = e.deleted ? nil : e.value?.text
            if regions.manualArtist[name] != code {
                regions.setArtist(name, code.flatMap { RegionTag(code: $0) })
            }
        }
        for (k, e) in merged where k.hasPrefix("mregalbum|") {
            let key = String(k.dropFirst(10))
            let code = e.deleted ? nil : e.value?.text
            if regions.manualAlbum[key] != code {
                regions.setAlbum(key, code.flatMap { RegionTag(code: $0) })
            }
        }
    }

    private func applyPhoto875(_ merged: [String: ICSyncEntry874<ICManualValue875>]) {
        var photos = (d.dictionary(forKey: "artist.photo.manual") as? [String: String]) ?? [:]
        var changed = false
        for (k, e) in merged where k.hasPrefix("mphoto|") {
            let name = String(k.dropFirst(7))
            if e.deleted {
                if photos[name] != nil { photos[name] = nil; changed = true }
            } else if let url = e.value?.text, photos[name] != url {
                // 走现有 setter 同步更新内存缓存；删除没有现成 API，只能写
                // UserDefaults，ArtistPhotoStore 内存缓存要等重启才失效
                // （本机没有删手动照片的入口，墓碑只会来自别台，属降级）
                ArtistPhotoStore.set(name, url)
                photos[name] = url
            }
        }
        if changed { d.set(photos, forKey: "artist.photo.manual") }
    }
}
