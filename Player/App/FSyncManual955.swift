import Foundation
import Combine

// 955 编译负载拆分：原 FSyncDomains890C.swift 按域拆文件，代码原样搬移不改逻辑。

// MARK: - manual 域（875C：影视手动成果 + 音乐补漏）
// 影视：lib.overrides（手动匹配/季集）/ lib.excluded（+lib.excludedSig 签名）/
//       lib.splitFiles（拆分）。自动匹配结果不进同步（只认 overrides 手动项）。
// 音乐：recent / plays / playLog + 手动合并与别名 / 专辑手动合并 / 地区修正 /
//       歌手照片手动选。plays 取大、playLog 并集、recent 按最后播放（见文件头）。

@MainActor
extension FSyncDomains890C {

    // playLog 取舍同 875：按曲聚合时间戳数组，只同步近 366 天、每曲最近 60 次
    static var playLogWindow890: TimeInterval { 366 * 86400 }
    static var playLogPerTrackCap890: Int { 60 }

    static func collectManual890() -> [String: String]? {
        let maps = identityMaps890()
        var current = currentManual890(maps: maps)
        let storeAlive = storeAlivePayloads890(.manual)
        // 特殊合并嵌入 collect：本机值与 store 存活值先合并再发布，
        // 否则小计数/旧时间戳会以新 counter 压掉别台的大计数/新播放
        mergeSpecialIntoCurrent890(&current, storeAlive: storeAlive)
        var out: [String: String] = [:]
        for (k, v) in current {
            if let payload = payload890(v) { out[k] = payload }
        }
        // 保活携带：没落地过/映射不回来/整类为空/封顶截断的 store 存活条目
        // verbatim 带回，不让桥接 diff 把它们打成墓碑删别台
        let applied = appliedKeys890(.manual)
        let carry = ManualCarry890(applied: applied, maps: maps)
        for (k, payload) in storeAlive where out[k] == nil {
            // 895：旧含密键不携带，桥接 diff 打墓碑清出同步文件
            if keyContainsSecret890(k) { continue }
            if carry.shouldCarry890(k) { out[k] = payload }
        }
        recordManualSeen890(current: out, storeAlive: storeAlive)
        // 本机现状条目视为已落地：之后本机删掉它们才能正常打墓碑传播
        saveAppliedKeys890(.manual, applied.union(current.keys))
        return out
    }

    /// plays 取大 / playLog 并集 / recent 取最后播放（只合并两边都有的键；
    /// 本机没有的键走保活携带或墓碑，不在这里复活）
    static func mergeSpecialIntoCurrent890(_ current: inout [String: FSyncManualValue890],
                                           storeAlive: [String: String]) {
        let cut = Int(Date().addingTimeInterval(-playLogWindow890).timeIntervalSince1970)
        for k in Array(current.keys) {
            guard k.hasPrefix("mplays|") || k.hasPrefix("mplog|") || k.hasPrefix("mrecent|"),
                  let payload = storeAlive[k],
                  let stored = decode890(payload, as: FSyncManualValue890.self),
                  var mine = current[k]
            else { continue }
            if k.hasPrefix("mplays|") {
                mine.count = max(mine.count ?? 0, stored.count ?? 0)
            } else if k.hasPrefix("mplog|") {
                var set = Set(mine.times ?? [])
                set.formUnion(stored.times ?? [])
                let times = Array(set.filter { $0 >= cut }.sorted()
                    .suffix(playLogPerTrackCap890))
                mine.times = times
            } else {
                if let storedAt = stored.at, storedAt > (mine.at ?? .distantPast) {
                    mine.at = storedAt
                }
            }
            current[k] = mine
        }
    }

    /// 保活判据上下文（整类为空/封顶等状态一轮只算一次，判据复制 875
    /// preserveManual875，known 换成 store、applied 换成本机落地集）
    struct ManualCarry890 {
        var applied: Set<String>
        var maps: (toId: [String: String], toLocal: [String: UUID])
        var recentCapped = false
        var logCapped = false
        var musicEmpty = false
        var filmEmpty = false
        var aliasEmpty = false
        var albumMergeEmpty = false
        var regionEmpty = false
        var photoEmpty = false
        var manualSync = false

        @MainActor
        init(applied: Set<String>,
             maps: (toId: [String: String], toLocal: [String: UUID])) {
            self.applied = applied
            self.maps = maps
            let music = MusicUserData.shared
            // 封顶截断（recent 200 / playLog 30000）掉出的条目不是删除
            recentCapped = music.recent.count >= 200
            logCapped = music.playLog.count >= 30000
            manualSync = FSyncBridge890.shared.manualSync890
            musicEmpty = music.recent.isEmpty && music.plays.isEmpty
                && music.playLog.isEmpty
            filmEmpty = LibraryStore.shared.overrides.isEmpty
                && LibraryStore.excludedFiles().isEmpty
                && LibraryStore.splitFiles().isEmpty
                && LibraryStore.shared.items.isEmpty
            let d = UserDefaults.standard
            aliasEmpty = ArtistAlias.shared.map.isEmpty
                && (d.stringArray(forKey: "music.artistAliasManual") ?? []).isEmpty
            albumMergeEmpty = MusicGrouping.loadMerges().isEmpty
            regionEmpty = MusicRegions.shared.manualArtist.isEmpty
                && MusicRegions.shared.manualAlbum.isEmpty
            photoEmpty = ((d.dictionary(forKey: "artist.photo.manual")
                as? [String: String]) ?? [:]).isEmpty
        }

        func shouldCarry890(_ k: String) -> Bool {
            if recentCapped, k.hasPrefix("mrecent|") { return true }
            if logCapped, k.hasPrefix("mplog|") { return true }
            if !manualSync {
                // 整类为空按读失败防护（文件损坏/库没加载完），不清空别台；
                // 真删除只清一类不受影响；手动立即同步才整类传播
                if musicEmpty, k.hasPrefix("mrecent|") || k.hasPrefix("mplays|")
                    || k.hasPrefix("mplog|") { return true }
                if filmEmpty, k.hasPrefix("vovr|") || k.hasPrefix("vexc|")
                    || k.hasPrefix("vsplit|") { return true }
                if aliasEmpty, k.hasPrefix("malias|") || k.hasPrefix("mblock|") {
                    return true
                }
                if albumMergeEmpty, k.hasPrefix("malbum|") { return true }
                if regionEmpty, k.hasPrefix("mregartist|")
                    || k.hasPrefix("mregalbum|") { return true }
                if photoEmpty, k.hasPrefix("mphoto|") { return true }
            }
            // 需要身份映射才能落地的键：映射不回来（源还没加）就保活，
            // 源加回来后 apply 落地、applied 记录，之后删除才传播
            if let part = FSyncDomains890C.mappedPart890(k),
               FSyncDomains890C.inKey890(part, maps.toLocal) == nil {
                return true
            }
            // 从未在本机落地过的条目（刚导入还没 apply / 业务表还没接住）
            // 不判定为本机删除
            return !applied.contains(k)
        }
    }

    /// 键里需要身份映射的部分（网盘身份串|文件id），不需要映射的键返回 nil
    nonisolated static func mappedPart890(_ k: String) -> String? {
        if k.hasPrefix("vovr|split|") { return String(k.dropFirst(11)) }
        if k.hasPrefix("vexc|") { return String(k.dropFirst(5)) }
        if k.hasPrefix("vsplit|") { return String(k.dropFirst(7)) }
        if k.hasPrefix("mrecent|") { return String(k.dropFirst(8)) }
        if k.hasPrefix("mplays|") { return String(k.dropFirst(7)) }
        if k.hasPrefix("mplog|") { return String(k.dropFirst(6)) }
        return nil
    }

    // MARK: manual 本地现状 → 同步条目（复制 875 currentManual875）

    static func currentManual890(maps: (toId: [String: String], toLocal: [String: UUID]))
        -> [String: FSyncManualValue890] {
        var current: [String: FSyncManualValue890] = [:]

        // 影视手动匹配：条目 id（movie:片名:年 / tv:片名…）跨设备一致；
        // split:文件id 形式的条目 id 要把文件 id 换成网盘身份串
        for (itemId, o) in LibraryStore.shared.overrides {
            let v = FSyncManualValue890(
                ovr: FSyncManualOverride890(match: o.match, season: o.season,
                                            episode: o.episode))
            if itemId.hasPrefix("split:") {
                guard let ok = outKey890(String(itemId.dropFirst(6)), maps.toId)
                else { continue }
                current["vovr|split|" + ok] = v
            } else {
                current["vovr|" + itemId] = v
            }
        }
        // 影视排除：文件 id 带源 UUID，走身份映射；无身份源只存本机。
        // 顺带带上 lib.excludedSig 的签名（文件名+大小），别台路径不同也能靠签名排除
        var sigByFile: [String: String] = [:]
        for (sig, fileId) in VideoIdMigration.excludedSigs() {
            guard let first = sig.firstIndex(of: "|"),
                  let last = sig.lastIndex(of: "|"), first < last else { continue }
            let name = String(sig[sig.index(after: first)..<last])
            let size = String(sig[sig.index(after: last)...])
            sigByFile[fileId] = name + "\t" + size
        }
        for fileId in LibraryStore.excludedFiles() {
            guard let ok = outKey890(fileId, maps.toId) else { continue }
            current["vexc|" + ok] = FSyncManualValue890(text: sigByFile[fileId], flag: true)
        }
        // 影视拆分：文件 id → 条目键（通常 split:文件id），两边都换身份串
        for (fileId, itemKey) in LibraryStore.splitFiles() {
            guard let ok = outKey890(fileId, maps.toId) else { continue }
            var text: String? = itemKey
            if itemKey.hasPrefix("split:") {
                if let mapped = outKey890(String(itemKey.dropFirst(6)), maps.toId) {
                    text = "split|" + mapped
                } else {
                    text = nil   // 应用时按 split:本机文件id 重建
                }
            }
            current["vsplit|" + ok] = FSyncManualValue890(text: text, flag: true)
        }

        // 音乐 recent / plays / playLog：键用 musicOut890 身份映射，无身份只存本机
        let music = MusicUserData.shared
        var lastPlay: [String: Date] = [:]
        for m in music.playLog where (lastPlay[m.id] ?? .distantPast) < m.at {
            lastPlay[m.id] = m.at
        }
        for (i, id) in music.recent.enumerated() {
            guard let ok = musicOut890(id, maps.toId) else { continue }
            // recent 本身没有时间，用 playLog 最后一次播放时间；查不到的老条目
            // 用 1970 年初的合成时间保序（排在所有真实播放之后）
            let at = lastPlay[id] ?? Date(timeIntervalSince1970: Double(max(0, 200 - i)))
            current["mrecent|" + ok] = FSyncManualValue890(at: at)
        }
        for (id, n) in music.plays where n > 0 {
            guard let ok = musicOut890(id, maps.toId) else { continue }
            current["mplays|" + ok] = FSyncManualValue890(count: n)
        }
        let cut = Date().addingTimeInterval(-playLogWindow890)
        var timesByTrack: [String: [Int]] = [:]
        for m in music.playLog where m.at >= cut {
            guard let ok = musicOut890(m.id, maps.toId) else { continue }
            timesByTrack[ok, default: []].append(Int(m.at.timeIntervalSince1970))
        }
        for (ok, times) in timesByTrack {
            let capped = Array(Set(times).sorted().suffix(playLogPerTrackCap890))
            if !capped.isEmpty { current["mplog|" + ok] = FSyncManualValue890(times: capped) }
        }

        // 手动别名合并：只同步手动设的（music.artistAliasManual 名单 ∩ 别名表），
        // 自动合并的别名别台自己会算，不进同步；手动拆开的进 block 名单
        let aliasMap = ArtistAlias.shared.map
        let manualNames = Set(d.stringArray(forKey: "music.artistAliasManual") ?? [])
        for k in manualNames {
            if let target = aliasMap[k] {
                current["malias|" + k] = FSyncManualValue890(text: target)
            }
        }
        for k in Set(d.stringArray(forKey: "music.artistAliasBlock") ?? []) {
            current["mblock|" + k] = FSyncManualValue890(flag: true)
        }
        // 专辑手动合并（music.albumMerge，自动 key → 目标自动 key，含 \u{1} 分隔）
        for (k, v) in MusicGrouping.loadMerges() {
            current["malbum|" + k] = FSyncManualValue890(text: v)
        }
        // 地区修正（music.region.artist 主名小写→代码 / music.region.album 专辑key→代码）
        for (k, v) in MusicRegions.shared.manualArtist {
            current["mregartist|" + k] = FSyncManualValue890(text: v)
        }
        for (k, v) in MusicRegions.shared.manualAlbum {
            current["mregalbum|" + k] = FSyncManualValue890(text: v)
        }
        // 歌手照片手动选（artist.photo.manual 歌手名→图片地址，地址脱敏）
        let photos = (d.dictionary(forKey: "artist.photo.manual") as? [String: String]) ?? [:]
        for (k, v) in photos where !v.isEmpty {
            current["mphoto|" + k] = FSyncManualValue890(text: cleanURL890(v))
        }
        return current
    }
}

// MARK: - manual apply（并集回写：存活 upsert + 墓碑删除，本机独有条目保留）

@MainActor
extension FSyncDomains890C {

    /// manual 条目首次见到记录（指纹|epoch）：collect 时打戳。
    /// 与 store 同指纹的存量条目记 epoch 0（不是本机新作，不挡墓碑）；
    /// 本机新作/改动记当前时间，供墓碑时间守卫判新旧。
    static func recordManualSeen890(current: [String: String],
                                    storeAlive: [String: String]) {
        var seen = d.dictionary(forKey: "fSync890c.manualSeen")
            as? [String: String] ?? [:]
        var next: [String: String] = [:]
        for (k, payload) in current {
            let fp = fingerprintOf890(payload)
            if let raw = seen[k],
               raw.split(separator: "|").first.map(String.init) == fp {
                next[k] = raw
            } else if storeAlive[k] == payload {
                next[k] = fp + "|0"
            } else {
                next[k] = "\(fp)|\(Date().timeIntervalSince1970)"
            }
        }
        // store 里还有、本机暂时没有的条目保留记录（删除传播判据）
        for k in storeAlive.keys where next[k] == nil {
            if let raw = seen[k] { next[k] = raw }
        }
        guard seen != next else { return }
        d.set(next, forKey: "fSync890c.manualSeen")
    }

    static func applyManual890(_ map: [String: String?]) async {
        await LibraryStore.shared.waitLoaded()
        guard !applyUnchanged890(.manual, map) else { return }
        let (alive, tombstones) = splitApply890(map, as: FSyncManualValue890.self)
        let maps = identityMaps890()
        let updatedAt = storeUpdatedAt890(.manual)
        // 895 墓碑时间守卫：本机条目在墓碑之后新作/改动过（指纹偏离
        // 上次记录，或首次见到时间晚于墓碑时刻）则墓碑不删本机条目，
        // collect 会以新 counter 复活；无记录的存量条目墓碑照常生效
        let current = currentManual890(maps: maps)
        let seen = d.dictionary(forKey: "fSync890c.manualSeen")
            as? [String: String] ?? [:]
        func tombstoneWins890(_ k: String) -> Bool {
            guard let local = current[k],
                  let raw = seen[k] else { return true }
            let parts = raw.split(separator: "|").map(String.init)
            guard parts.count == 2 else { return true }
            let localPayload = payload890(local) ?? ""
            if parts[0] != fingerprintOf890(localPayload) { return false }
            guard let epoch = Double(parts[1]), epoch > 0,
                  let tombAt = updatedAt[k] else { return true }
            return Date(timeIntervalSince1970: epoch) <= tombAt
        }
        applyFilm890(alive: alive, tombstones: tombstones, maps: maps,
                     tombstoneWins: tombstoneWins890)
        applyMusic890(alive: alive, tombstones: tombstones, maps: maps,
                      updatedAt: updatedAt, tombstoneWins: tombstoneWins890)
        applyAlias890(alive: alive, tombstones: tombstones,
                      updatedAt: updatedAt, tombstoneWins: tombstoneWins890)
        applyAlbumMerge890(alive: alive, tombstones: tombstones,
                           tombstoneWins: tombstoneWins890)
        applyRegion890(alive: alive, tombstones: tombstones,
                       tombstoneWins: tombstoneWins890)
        applyPhoto890(alive: alive, tombstones: tombstones,
                      tombstoneWins: tombstoneWins890)
        // 落地集推进：存活且能映射回本机（或不需映射）的记为已落地；
        // 墓碑移出；不在本轮 map 里的本机条目保留旧记录（还没发布过）
        var applied = appliedKeys890(.manual).subtracting(tombstones)
        for k in alive.keys {
            if let part = mappedPart890(k) {
                if inKey890(part, maps.toLocal) != nil { applied.insert(k) }
            } else {
                applied.insert(k)
            }
        }
        // 修剪已从 store 消失且本机也不再有的陈旧键，防日后同键条目被误判删除
        let currentKeys = Set(currentManual890(maps: maps).keys)
        applied = applied.filter { map[$0] != nil || currentKeys.contains($0) }
        saveAppliedKeys890(.manual, applied)
    }

    /// alive 里某前缀的条目（键去掉前缀）
    nonisolated static func alivePrefixed890(_ alive: [String: FSyncManualValue890],
                                             _ prefix: String)
        -> [(String, FSyncManualValue890)] {
        var out: [(String, FSyncManualValue890)] = []
        for (k, v) in alive where k.hasPrefix(prefix) {
            out.append((String(k.dropFirst(prefix.count)), v))
        }
        return out
    }

    nonisolated static func tombPrefixed890(_ tombstones: Set<String>,
                                            _ prefix: String) -> [String] {
        tombstones.filter { $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) }
    }

    static func applyFilm890(alive: [String: FSyncManualValue890],
                             tombstones: Set<String>,
                             maps: (toId: [String: String], toLocal: [String: UUID]),
                             tombstoneWins: (String) -> Bool) {
        // 本机文件 id 全集：脱敏后半段反查原始 id 用
        var fileUniverse: Set<String> = []
        for item in LibraryStore.shared.items {
            for f in item.files { fileUniverse.insert(f.id) }
        }
        fileUniverse.formUnion(LibraryStore.excludedFiles())
        fileUniverse.formUnion(LibraryStore.splitFiles().keys)
        // overrides：本机现状打底，存活 upsert、墓碑删除（无身份源的
        // split: 本机条目不在 store 里，自然保留）
        var overrides = LibraryStore.shared.overrides
        for rest in tombPrefixed890(tombstones, "vovr|")
        where tombstoneWins("vovr|" + rest) {
            if rest.hasPrefix("split|") {
                guard let mapped = inKey890(String(rest.dropFirst(6)), maps.toLocal)
                else { continue }
                let local = restoreLocalId890(mapped, universe: fileUniverse)
                overrides["split:" + local] = nil
            } else {
                overrides[rest] = nil
            }
        }
        for (rest, v) in alivePrefixed890(alive, "vovr|") {
            guard let o = v.ovr else { continue }
            let itemId: String
            if rest.hasPrefix("split|") {
                guard let mapped = inKey890(String(rest.dropFirst(6)), maps.toLocal)
                else { continue }
                itemId = "split:" + restoreLocalId890(mapped,
                                                      universe: fileUniverse)
            } else {
                itemId = rest
            }
            overrides[itemId] = LibraryStore.Override(match: o.match,
                                                      season: o.season,
                                                      episode: o.episode)
        }
        // 排除 / 签名：本机打底增删
        var excluded = LibraryStore.excludedFiles()
        var sigs = VideoIdMigration.excludedSigs()
        for ok in tombPrefixed890(tombstones, "vexc|")
        where tombstoneWins("vexc|" + ok) {
            guard let mapped = inKey890(ok, maps.toLocal) else { continue }
            let local = restoreLocalId890(mapped, universe: fileUniverse)
            excluded.remove(local)
            sigs = sigs.filter { $0.value != local }
        }
        for (ok, v) in alivePrefixed890(alive, "vexc|") {
            guard let mapped = inKey890(ok, maps.toLocal) else { continue }
            let local = restoreLocalId890(mapped, universe: fileUniverse)
            excluded.insert(local)
            if let text = v.text {
                let parts = text.split(separator: "\t", maxSplits: 1).map(String.init)
                if parts.count == 2, let uuid = UUID(uuidString: String(local.prefix(36))) {
                    sigs[uuid.uuidString + "|" + parts[0] + "|" + parts[1]] = local
                }
            }
        }
        // 拆分：本机打底增删
        var split = LibraryStore.splitFiles()
        for ok in tombPrefixed890(tombstones, "vsplit|")
        where tombstoneWins("vsplit|" + ok) {
            guard let mapped = inKey890(ok, maps.toLocal) else { continue }
            split[restoreLocalId890(mapped, universe: fileUniverse)] = nil
        }
        for (ok, v) in alivePrefixed890(alive, "vsplit|") {
            guard let mapped = inKey890(ok, maps.toLocal) else { continue }
            let local = restoreLocalId890(mapped, universe: fileUniverse)
            if let text = v.text, text.hasPrefix("split|"),
               let targetMapped = inKey890(String(text.dropFirst(6)), maps.toLocal) {
                let target = restoreLocalId890(targetMapped,
                                               universe: fileUniverse)
                split[local] = "split:" + target
            } else if let text = v.text, !text.hasPrefix("split|") {
                split[local] = text
            } else {
                split[local] = "split:" + local
            }
        }
        let curOverrides = LibraryStore.shared.overrides
        let sameOverrides = curOverrides.count == overrides.count
            && curOverrides.allSatisfy { k, o in
                guard let n = overrides[k] else { return false }
                return o.match == n.match && o.season == n.season
                    && o.episode == n.episode
            }
        guard !sameOverrides || excluded != LibraryStore.excludedFiles()
            || split != LibraryStore.splitFiles()
            || sigs != VideoIdMigration.excludedSigs() else { return }
        // LibraryStore.applySync875：overrides 设内存（didSet 落盘）、写
        // lib.excluded/lib.splitFiles/lib.excludedSig 并让片库即时生效
        LibraryStore.shared.applySync875(overrides: overrides, excluded: excluded,
                                          split: split, sigs: sigs)
        NotificationCenter.default.post(name: .itemEdited, object: nil)
    }

    static func applyMusic890(alive: [String: FSyncManualValue890],
                              tombstones: Set<String>,
                              maps: (toId: [String: String], toLocal: [String: UUID]),
                              updatedAt: [String: Date],
                              tombstoneWins: (String) -> Bool) {
        let music = MusicUserData.shared
        // 本机曲目 id 全集：脱敏后半段反查原始 id 用
        var trackUniverse: Set<String> = Set(music.recent)
        trackUniverse.formUnion(music.plays.keys)
        for m in music.playLog { trackUniverse.insert(m.id) }
        func restoreTrack890(_ ok: String) -> String? {
            guard let mapped = inKey890(ok, maps.toLocal) else { return nil }
            return restoreLocalId890(mapped, universe: trackUniverse)
        }
        var lastPlay: [String: Date] = [:]
        for m in music.playLog where (lastPlay[m.id] ?? .distantPast) < m.at {
            lastPlay[m.id] = m.at
        }
        // recent：存活条目按最后播放倒序；墓碑晚于本机最后播放才删
        // （本机墓碑后又播过则保留，collect 会以新时间复活）；不在 store
        // 里的本机条目排在后面保序（还没发布/无身份）
        var recentRows: [(String, Date)] = []
        var handledRecent: Set<String> = []
        for (ok, v) in alivePrefixed890(alive, "mrecent|") {
            guard let local = restoreTrack890(ok), let at = v.at else { continue }
            let best = max(at, lastPlay[local] ?? .distantPast)
            recentRows.append((local, best))
            handledRecent.insert(local)
        }
        var recentDead: Set<String> = []
        for ok in tombPrefixed890(tombstones, "mrecent|")
        where tombstoneWins("mrecent|" + ok) {
            guard let local = restoreTrack890(ok) else { continue }
            let tombAt = updatedAt["mrecent|" + ok] ?? .distantFuture
            if tombAt >= (lastPlay[local] ?? .distantPast) {
                recentDead.insert(local)
            }
        }
        recentRows.sort { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        var recent: [String] = []
        var seen = Set<String>()
        for (id, _) in recentRows where seen.insert(id).inserted { recent.append(id) }
        for id in music.recent
        where !handledRecent.contains(id) && !recentDead.contains(id)
            && seen.insert(id).inserted {
            recent.append(id)
        }
        recent = Array(recent.prefix(200))
        // plays：逐曲取大（本机与存活值），墓碑删
        var plays = music.plays
        for ok in tombPrefixed890(tombstones, "mplays|")
        where tombstoneWins("mplays|" + ok) {
            guard let local = restoreTrack890(ok) else { continue }
            plays[local] = nil
        }
        for (ok, v) in alivePrefixed890(alive, "mplays|") {
            guard let local = restoreTrack890(ok), let n = v.count else { continue }
            plays[local] = max(plays[local] ?? 0, n)
        }
        // playLog：本机全量 ∪ 存活时间戳；墓碑删墓碑时刻之前的本机记录，
        // 之后的保留；最后按本机规则修剪（366 天 / 30000 条）
        var tombAtByTrack: [String: Date] = [:]
        for ok in tombPrefixed890(tombstones, "mplog|")
        where tombstoneWins("mplog|" + ok) {
            guard let local = restoreTrack890(ok) else { continue }
            tombAtByTrack[local] = updatedAt["mplog|" + ok] ?? .distantFuture
        }
        var marks = music.playLog.filter { m in
            guard let t = tombAtByTrack[m.id] else { return true }
            return m.at > t
        }
        var markSet = Set(marks.map { $0.id + "\t" + String(Int($0.at.timeIntervalSince1970)) })
        for (ok, v) in alivePrefixed890(alive, "mplog|") {
            guard let local = restoreTrack890(ok) else { continue }
            for t in v.times ?? [] {
                let key = local + "\t" + String(t)
                if markSet.insert(key).inserted {
                    marks.append(MusicPlayMark(id: local,
                                               at: Date(timeIntervalSince1970: Double(t))))
                }
            }
        }
        let cut = Date().addingTimeInterval(-playLogWindow890)
        marks = marks.filter { $0.at >= cut }.sorted { $0.at < $1.at }
        if marks.count > 30000 { marks.removeFirst(marks.count - 30000) }
        let curMarks = music.playLog.sorted { $0.at < $1.at }
        guard recent != music.recent || plays != music.plays || marks != curMarks
        else { return }
        // MusicUserData.applySync875：整表赋值后落盘不回声
        music.applySync875(recent: recent, plays: plays, playLog: marks)
    }

    static func applyAlias890(alive: [String: FSyncManualValue890],
                              tombstones: Set<String>,
                              updatedAt: [String: Date],
                              tombstoneWins: (String) -> Bool) {
        // 本机现状打底：手动名单 ∩ 别名表 / block 名单
        let curManualNames = Set(d.stringArray(forKey: "music.artistAliasManual") ?? [])
        var manual: [String: String] = [:]
        for k in curManualNames {
            if let t = ArtistAlias.shared.map[k] { manual[k] = t }
        }
        var blocked = Set(d.stringArray(forKey: "music.artistAliasBlock") ?? [])
        // 墓碑先删，再上存活；同名 malias 与 mblock 同时存活时条目时间新者赢
        for name in tombPrefixed890(tombstones, "malias|")
        where tombstoneWins("malias|" + name) { manual[name] = nil }
        for name in tombPrefixed890(tombstones, "mblock|")
        where tombstoneWins("mblock|" + name) { blocked.remove(name) }
        var names = Set<String>()
        for (k, _) in alivePrefixed890(alive, "malias|") { names.insert(k) }
        for (k, _) in alivePrefixed890(alive, "mblock|") { names.insert(k) }
        for name in names {
            let aliasValue = alive["malias|" + name]
            let blockAlive = alive["mblock|" + name] != nil
            if let target = aliasValue?.text, blockAlive {
                let aliasAt = updatedAt["malias|" + name] ?? .distantPast
                let blockAt = updatedAt["mblock|" + name] ?? .distantPast
                if aliasAt >= blockAt {
                    manual[name] = target
                    blocked.remove(name)
                } else {
                    manual[name] = nil
                    blocked.insert(name)
                }
            } else if let target = aliasValue?.text {
                manual[name] = target
                blocked.remove(name)
            } else if blockAlive {
                manual[name] = nil
                blocked.insert(name)
            }
        }
        var curManual: [String: String] = [:]
        for k in curManualNames {
            if let t = ArtistAlias.shared.map[k] { curManual[k] = t }
        }
        let curBlocked = Set(d.stringArray(forKey: "music.artistAliasBlock") ?? [])
        guard manual != curManual || blocked != curBlocked else { return }
        // ArtistAlias.applySync875：blocked 从别名表移除、manual 写入并同步名单
        ArtistAlias.shared.applySync875(manual: manual, blocked: blocked)
    }

    static func applyAlbumMerge890(alive: [String: FSyncManualValue890],
                                   tombstones: Set<String>,
                                   tombstoneWins: (String) -> Bool) {
        var merges = MusicGrouping.loadMerges()
        for k in tombPrefixed890(tombstones, "malbum|")
        where tombstoneWins("malbum|" + k) { merges[k] = nil }
        for (k, v) in alivePrefixed890(alive, "malbum|") {
            if let target = v.text { merges[k] = target }
        }
        guard merges != MusicGrouping.loadMerges() else { return }
        d.set(merges, forKey: MusicGrouping.mergeKey)
        MusicStore.shared.applyGrouping()
        MusicStore.shared.save()
    }

    static func applyRegion890(alive: [String: FSyncManualValue890],
                               tombstones: Set<String>,
                               tombstoneWins: (String) -> Bool) {
        // 走现有 setter：内存+UserDefaults+重算调度一起更新
        let regions = MusicRegions.shared
        for name in tombPrefixed890(tombstones, "mregartist|")
        where tombstoneWins("mregartist|" + name) {
            if regions.manualArtist[name] != nil {
                regions.setArtist(name, nil)
            }
        }
        for (name, v) in alivePrefixed890(alive, "mregartist|") {
            if regions.manualArtist[name] != v.text {
                regions.setArtist(name, v.text.flatMap { RegionTag(code: $0) })
            }
        }
        for key in tombPrefixed890(tombstones, "mregalbum|")
        where tombstoneWins("mregalbum|" + key) {
            if regions.manualAlbum[key] != nil {
                regions.setAlbum(key, nil)
            }
        }
        for (key, v) in alivePrefixed890(alive, "mregalbum|") {
            if regions.manualAlbum[key] != v.text {
                regions.setAlbum(key, v.text.flatMap { RegionTag(code: $0) })
            }
        }
    }

    static func applyPhoto890(alive: [String: FSyncManualValue890],
                              tombstones: Set<String>,
                              tombstoneWins: (String) -> Bool) {
        var photos = (d.dictionary(forKey: "artist.photo.manual") as? [String: String]) ?? [:]
        for name in tombPrefixed890(tombstones, "mphoto|")
        where tombstoneWins("mphoto|" + name) {
            // 895：走 ArtistPhotoStore.remove 同步清内存缓存+落盘，
            // 墓碑删照片立即生效，不再等重启（旧降级已修）
            if photos[name] != nil {
                ArtistPhotoStore.remove(name)
                photos[name] = nil
            }
        }
        for (name, v) in alivePrefixed890(alive, "mphoto|") {
            // 旧版本别台可能发来含密地址，落地前再脱敏一遍
            if let raw = v.text {
                let url = cleanURL890(raw)
                if photos[name] != url {
                    ArtistPhotoStore.set(name, url)   // 同步更新内存缓存
                    photos[name] = url
                }
            }
        }
    }
}

