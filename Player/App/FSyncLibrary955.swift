import Foundation
import Combine

// 955 编译负载拆分：原 FSyncDomains890C.swift 按域拆文件，代码原样搬移不改逻辑。

// MARK: - library 域（875E 影视扫库切片）
// 条目级合并、按「条目 × 源」切分：两台各扫不同源时不互相吃掉。
// 删除策略：已在本机落地（applied 集）过的条目/文件夹/收藏在本机消失、
// 且对应源仍在本机时打墓碑传播；源离线/没加源/扫描中/整库为空时 collect
// 返回 nil 或保活携带，宁可多留也不误删别台片库。dirs 永不墓碑。
// 源对齐：切片键含源对齐键（identity 或 src:组合键），值里带脱敏 cfg 做
// 组合键兜底；对不上源的条目留在 store 待对齐，源加进来后下轮自动落地。
// 本机源（.local）不发布：文件只在本机，别台点了也播不了。

@MainActor
extension FSyncDomains890C {

    /// 归一化占位 UUID：切片里的本机 UUID 一律置零，应用时换本机源
    static var zeroID890: UUID { UUID(uuidString: "00000000-0000-0000-0000-000000000000")! }

    /// 只解 srcKey/cfg 的轻量头（粘性键用，避免全量解码切片/dirs）
    struct LibHead890: Decodable {
        var srcKey: String
        var cfg: FSyncSourceCfg890
    }

    /// 从稳定 ID 解析 srcKey：i\u{1}<itemId>\u{1}<srcKey> 取末段，
    /// f/v/d\u{1}<srcKey>\u{1}… 取第二段（srcKey 本身不含 \u{1}）
    nonisolated static func libSrcKey890(_ k: String) -> String? {
        let parts = k.split(separator: "\u{1}", omittingEmptySubsequences: false)
            .map(String.init)
        guard parts.count >= 2 else { return nil }
        return parts[0] == "i" ? parts[parts.count - 1] : parts[1]
    }

    static func collectLibrary890() async -> [String: String]? {
        await LibraryStore.shared.waitLoaded()
        // 源没恢复/扫描中：跳过本轮，不拿半份片库打墓碑误删别台
        guard SourceStore.shared.restored else { return nil }
        guard !LibraryStore.shared.scanning else { return nil }
        let storeItems = storeItems890(.library)
        var storeAlive: [String: String] = [:]
        for item in storeItems {
            if let payload = item.payload { storeAlive[item.id] = payload }
        }
        let libEmpty = LibraryStore.shared.items.isEmpty
            && LibraryStore.shared.folders.isEmpty
        // 整库为空按读失败防护（手动立即同步才允许整域清空传播）
        if libEmpty, !storeAlive.isEmpty, !FSyncBridge890.shared.manualSync890 {
            return nil
        }
        // 指纹缓存：片库/store/落地集都没变就复用上轮结果，别的域变化
        // 触发导出时不全量重切重编码（指纹口径见 libraryFingerprint890）
        let fingerprint = libraryFingerprint890(storeItems: storeItems)
        if let cache = lastLibraryCollect890, cache.fingerprint == fingerprint {
            return cache.out
        }
        // 粘性键表：每个 srcKey 只解一条头的 cfg 算组合键
        var knownKeyByCombo: [String: String] = [:]
        var comboSeenSrcKeys: Set<String> = []
        for (k, payload) in storeAlive where !k.hasPrefix("d\u{1}") {
            guard let srcKey = libSrcKey890(k),
                  !comboSeenSrcKeys.contains(srcKey),
                  let head = decode890(payload, as: LibHead890.self)
            else { continue }
            comboSeenSrcKeys.insert(srcKey)
            // 895：含密旧 srcKey 不粘性沿用，改发脱敏新键
            if keyContainsSecret890(srcKey) { continue }
            let combo = combo890(sanitizedCfg890(head.cfg))
            if let old = knownKeyByCombo[combo], !old.hasPrefix("src:") { continue }
            knownKeyByCombo[combo] = srcKey
        }
        let (current, localSrcKeys) = await currentLibrary890(
            knownKeyByCombo: knownKeyByCombo)
        var values = current
        // dirs 防翻转：本机 dirs 自上次发布后没变、store 又有存活条目时
        // 不重发本机 dirs，改携带 store 原 payload（apply adopt 只填缺
        // 不覆盖，两台 dirs 不同会每轮互相重打 counter，875E 同口径）
        for k in Array(values.keys) where k.hasPrefix("d\u{1}") {
            guard let data = values[k]?.dirsData else { continue }
            let hash = fnv890(data)
            let hashKey = "fSync890c.dirsHash." + k
            let stored = (d.object(forKey: hashKey) as? NSNumber)?.uint64Value
            if stored == hash, storeAlive[k] != nil {
                values[k] = nil
            } else {
                d.set(NSNumber(value: hash), forKey: hashKey)
            }
        }
        // 全量编码放后台（切片可达数千条、dirs 数 MB，不能占主线程）
        let toEncode = values
        var out = await Task.detached(priority: .utility) { () -> [String: String] in
            var encoded: [String: String] = [:]
            for (k, v) in toEncode {
                if let payload = FSyncDomains890C.payload890(v) {
                    encoded[k] = payload
                }
            }
            return encoded
        }.value
        // 保活携带：dirs 永不墓碑；没落地过的、对应源不在本机的（源离线/
        // 没加/已删源）verbatim 带回；落地过+源在本机+本机消失才真删除。
        // 895：含密旧键不携带（墓碑清出同步文件）；本机删除只在 store
        // 条目仍是上次落地版时墓碑传播，别台已改过（重扫/编辑）则
        // 携带等 apply 按新版落地，不误删别台新版
        let applied = appliedKeys890(.library)
        var lastApplied = lastApplied890(.library)
        for (k, payload) in storeAlive where out[k] == nil {
            if keyContainsSecret890(k) { continue }
            if k.hasPrefix("d\u{1}") {
                out[k] = payload
                continue
            }
            if !applied.contains(k) {
                out[k] = payload
                continue
            }
            if let srcKey = libSrcKey890(k), !localSrcKeys.contains(srcKey) {
                out[k] = payload
                continue
            }
            if let appliedFp = parseLastApplied890(lastApplied[k])?.fp,
               appliedFp != fingerprintOf890(payload) {
                out[k] = payload
            }
        }
        saveAppliedKeys890(.library, applied.union(current.keys))
        var editMap = stateMap890("localEditAt", .library)
        for (k, payload) in out where current[k] != nil {
            let fp = fingerprintOf890(payload)
            lastApplied[k] = fp
            // 本机版偏离 store 时打戳，apply 判本机新版 vs 别台新版
            if storeAlive[k] != payload {
                let old = editMap[k]?.split(separator: "|").first
                    .map(String.init)
                if old != fp {
                    editMap[k] = "\(fp)|\(Date().timeIntervalSince1970)"
                }
            }
        }
        editMap = editMap.filter {
            storeAlive[$0.key] != nil || out[$0.key] != nil
        }
        saveStateMap890("localEditAt", .library, editMap)
        lastApplied = lastApplied.filter {
            storeAlive[$0.key] != nil || out[$0.key] != nil
        }
        saveLastApplied890(.library, lastApplied)
        if storeAlive.isEmpty {
            FSyncPendingAlign890.setLibrary(entryCount: 0, sourceCount: 0)
        }
        lastLibraryCollect890 = (fingerprint, out)
        return out
    }

    /// library collect 指纹（895 Low 补全）：条目全部标量/数组字段、
    /// 文件 id/季集/单集信息/文件 meta 与字幕、文件夹与收藏的 dir
    /// 字段与 meta、源脱敏配置指纹、dirs 规模/变更时间/目录 id 集、
    /// store 条目 counter 与 payload 规模、落地集、手动标志。
    /// 纯 meta 变化（改季集/单集名/文件夹名等）不再漏同步。
    static func libraryFingerprint890(storeItems: [FSyncItem890]) -> UInt64 {
        var hash: UInt64 = 1469598103934665603
        func mix(_ str: String) {
            for b in str.utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 }
            hash = (hash ^ 0xff) &* 1099511628211
        }
        func mixInt(_ v: Int64) { mix(String(v)) }
        func mixRemote(_ f: RemoteFile) {
            mix(f.id)
            mix(f.name)
            mix(f.path)
            mixInt(f.size)
            mix(f.posterURL?.absoluteString ?? "-")
            mix(f.overview ?? "-")
            for k in f.meta.keys.sorted() {
                mix(k)
                mix(f.meta[k] ?? "")
            }
        }
        let lib = LibraryStore.shared
        for item in lib.items {
            mix(item.id)
            mix(item.kind)
            mix(item.title)
            mix(item.originalTitle ?? "-")
            mix(item.poster?.absoluteString ?? "-")
            mix(item.backdrop?.absoluteString ?? "-")
            mix(item.logo?.absoluteString ?? "-")
            mix(item.collectionPoster?.absoluteString ?? "-")
            mix(item.overview ?? "-")
            mixInt(Int64(item.tmdbId ?? 0))
            mixInt(Int64(item.year ?? 0))
            mixInt(Int64((item.rating ?? 0) * 1000))
            mix((item.genres ?? []).joined(separator: ","))
            mix(item.certification ?? "-")
            mix((item.countries ?? []).joined(separator: ","))
            mix((item.keywords ?? []).joined(separator: ","))
            mixInt(Int64(item.collectionId ?? 0))
            mix(item.collectionName ?? "-")
            mix((item.regions ?? []).joined(separator: ","))
            mix(item.lang ?? "-")
            mix(item.dbId ?? "-")
            mixInt(Int64((item.dbRating ?? 0) * 1000))
            mix(item.dbIntro ?? "-")
            mix((item.dbGenres ?? []).joined(separator: ","))
            mixInt(Int64(item.nfoTmdb ?? 0))
            mixInt(Int64(item.added.timeIntervalSince1970))
            mixInt(Int64(item.files.count))
            for f in item.files {
                mix(f.id)
                mix(f.sourceId.uuidString)
                mixInt(Int64(f.season ?? -1))
                mixInt(Int64(f.episode ?? -1))
                mix(f.episodeTitle ?? "-")
                mix(f.episodeOverview ?? "-")
                mix(f.still?.absoluteString ?? "-")
                mixRemote(f.file)
                mixInt(Int64(f.subtitles.count))
                for sub in f.subtitles { mixRemote(sub) }
            }
        }
        for folder in lib.folders {
            mix(folder.id.uuidString)
            mix(folder.sourceId.uuidString)
            mix(folder.title)
            mixRemote(folder.dir)
        }
        for fav in FolderFavorites.shared.items {
            mix(fav.id)
            mix(fav.sourceId.uuidString)
            mix(fav.title)
            if let dir = fav.dir { mixRemote(dir) } else { mix("__root__") }
        }
        for s in SourceStore.shared.sources {
            mix(s.id.uuidString)
            mix(s.kind.rawValue)
            mix(key890(s) ?? "-")
            // 切片里带的脱敏 cfg 变化（改名/改址/extra 白名单）也要重发
            mix(fingerprint890(cfg890(s)))
            let dirs = ScanCenter.shared.db(s.id).dirs
            mixInt(Int64(dirs.count))
            var changedSum: Int64 = 0
            var childrenSum: Int64 = 0
            for (dirId, snap) in dirs {
                changedSum &+= Int64(snap.changedAt.timeIntervalSince1970)
                childrenSum &+= Int64(snap.children.count)
                hash ^= fnv890(Data(dirId.utf8))
            }
            mixInt(changedSum)
            mixInt(childrenSum)
        }
        mixInt(Int64(storeItems.count))
        var counterSum: Int64 = 0
        var payloadBytes: Int64 = 0
        for item in storeItems {
            counterSum &+= item.counter
            payloadBytes &+= Int64(item.payload?.utf8.count ?? 0)
            hash ^= fnv890(Data(item.id.utf8))
        }
        mixInt(counterSum)
        mixInt(payloadBytes)
        let applied = appliedKeys890(.library)
        mixInt(Int64(applied.count))
        for k in applied { hash ^= fnv890(Data(k.utf8)) }
        mix(FSyncBridge890.shared.manualSync890 ? "manual" : "auto")
        return hash
    }

    // MARK: library 本地现状 → 条目（按源切分，复制 875 currentLibrary875）

    static func currentLibrary890(knownKeyByCombo: [String: String])
        async -> (values: [String: FSyncLibValue890], localSrcKeys: Set<String>) {
        // 本机源 → 对齐键（895 撞键稳定消歧）：同一对齐键多源时
        // 组合键可区分的各用组合键发布切片，不互相覆盖；组合键也
        // 相同的整组不发布（夸克同名多账号：发出去别台会对错账号，
        // 宁可只存本机等改名），store 旧条目靠保活携带不打墓碑
        let sources = SourceStore.shared.sources.filter { $0.kind != .local }
        var baseOf: [UUID: (key: String, cfg: FSyncSourceCfg890)] = [:]
        var groups: [String: [MediaSource]] = [:]
        for s in sources {
            guard let own = key890(s) else { continue }
            let cfg = cfg890(s)
            let key = knownKeyByCombo[combo890(cfg)] ?? own
            baseOf[s.id] = (key, cfg)
            groups[key, default: []].append(s)
        }
        var keyOf: [UUID: (key: String, cfg: FSyncSourceCfg890)] = [:]
        for (base, group) in groups {
            if group.count == 1, let s = group.first,
               let pair = baseOf[s.id] {
                keyOf[s.id] = pair
                continue
            }
            var combos: [String: [MediaSource]] = [:]
            for s in group {
                combos[combo890(cfg890(s)), default: []].append(s)
            }
            if combos.values.contains(where: { $0.count > 1 }) { continue }
            for s in group {
                guard let pair = baseOf[s.id] else { continue }
                let combo = combo890(pair.cfg)
                // 与 store 粘性键组合键精确命中者保留原键，其余组合键
                let key = knownKeyByCombo[combo] == base
                    ? base : "src:" + combo
                keyOf[s.id] = (key, pair.cfg)
            }
            let assigned = group.compactMap { keyOf[$0.id]?.key }
            if Set(assigned).count != assigned.count {
                for s in group { keyOf[s.id] = nil }
            }
        }
        let localSrcKeys = Set(keyOf.values.map { $0.key })

        var current: [String: FSyncLibValue890] = [:]
        let lib = LibraryStore.shared
        for it in lib.items {
            var bySource: [UUID: [LibraryFile]] = [:]
            for f in it.files where keyOf[f.sourceId] != nil {
                bySource[f.sourceId, default: []].append(f)
            }
            for (sid, files) in bySource {
                guard let (key, cfg) = keyOf[sid] else { continue }
                var slice = it
                // 设备无关归一化：文件 id 的源 UUID 前缀换对齐键、meta 里
                // 的文件夹 UUID 换目录 id、sourceId 置零。否则别台应用后
                // 重发的切片永远与 store 不同，每轮同步互相重打 counter
                slice.files = files.map { lf in
                    var c = sanitizeFile890(lf)
                    let prefix = sid.uuidString + ":"
                    if c.id.hasPrefix(prefix) {
                        // 895：文件 id 后半段含带密 URL 时脱敏，
                        // 秘密不进切片与条目 ID
                        c.id = key + "|"
                            + sanitizeIdRest890(String(c.id.dropFirst(prefix.count)))
                    } else {
                        c.id = sanitizeIdRest890(c.id)
                    }
                    if let fo = c.file.meta["folder"],
                       let folder = lib.folders.first(where: { $0.id.uuidString == fo }) {
                        c.file.meta["folder"] = "dir:" + folder.dir.id
                    }
                    c.sourceId = zeroID890
                    return c
                }
                slice.poster = cleanArtURL890(it.poster)
                slice.backdrop = cleanArtURL890(it.backdrop)
                slice.logo = cleanArtURL890(it.logo)
                slice.collectionPoster = cleanArtURL890(it.collectionPoster)
                // split:<源UUID>:<file id> 的条目 id 含写入设备 UUID，换成对齐键
                let splitPrefix = "split:" + sid.uuidString + ":"
                if slice.id.hasPrefix(splitPrefix) {
                    slice.id = "split:" + key + "|"
                        + sanitizeIdRest890(String(slice.id.dropFirst(splitPrefix.count)))
                }
                current["i\u{1}" + slice.id + "\u{1}" + key] =
                    FSyncLibValue890(srcKey: key, cfg: cfg, item: slice)
            }
        }
        for f in lib.folders {
            guard let (key, cfg) = keyOf[f.sourceId] else { continue }
            var folder = f
            folder.id = zeroID890
            folder.sourceId = zeroID890
            folder.title = f.dir.meta["root"] == "1" ? "" : f.dir.name
            folder.dir = sanitizeRemote890(f.dir)
            current["f\u{1}" + key + "\u{1}" + folder.dir.id] =
                FSyncLibValue890(srcKey: key, cfg: cfg, folder: folder)
        }
        for f in FolderFavorites.shared.items {
            guard let (key, cfg) = keyOf[f.sourceId] else { continue }
            var fav = f
            fav.sourceId = zeroID890
            fav.title = f.dir?.name ?? ""
            fav.added = .distantPast   // 各机收藏时间不同，进切片会翻 counter
            fav.dir = f.dir.map { sanitizeRemote890($0) }
            current["v\u{1}" + key + "\u{1}" + (fav.dir?.id ?? "__root__")] =
                FSyncLibValue890(srcKey: key, cfg: cfg, fav: fav)
        }
        // 目录快照按源一条：让别台下次扫描保持增量。
        // 890 payload 是无压缩 JSON 字符串、dirsData 还要 base64 膨胀，
        // 原始 JSON 上限由 875 的 24MB 降到 6MB；超限跳过这一条
        // （条目照常同步，别台只是要重新列一遍目录，不丢片）
        var dirsJobs: [(key: String, cfg: FSyncSourceCfg890, dirs: [String: DirSnap])] = []
        for (sid, pair) in keyOf {
            let dirs = ScanCenter.shared.db(sid).dirs
            if !dirs.isEmpty { dirsJobs.append((pair.key, pair.cfg, dirs)) }
        }
        let dirsEntries = await Task.detached(priority: .utility) {
            () -> [String: FSyncLibValue890] in
            var out: [String: FSyncLibValue890] = [:]
            for job in dirsJobs {
                var clean: [String: DirSnap] = [:]
                for (k, snap) in job.dirs {
                    var s = snap
                    s.dir = snap.dir.map { FSyncDomains890C.sanitizeRemote890($0) }
                    s.children = snap.children.map {
                        FSyncDomains890C.sanitizeRemote890($0)
                    }
                    clean[k] = s
                }
                guard let data = try? JSONEncoder().encode(clean),
                      data.count <= 6_000_000
                else { continue }
                out["d\u{1}" + job.key] =
                    FSyncLibValue890(srcKey: job.key, cfg: job.cfg, dirsData: data)
            }
            return out
        }.value
        for (k, v) in dirsEntries { current[k] = v }
        return (current, localSrcKeys)
    }
}

// MARK: - library apply（海报墙免扫出现；并集回写 + 墓碑真删）

@MainActor
extension FSyncDomains890C {

    static func applyLibrary890(_ map: [String: String?]) async {
        await LibraryStore.shared.waitLoaded()
        guard !applyUnchanged890(.library, map) else { return }
        // 全量解码放后台（切片数千条、dirs 数 MB）
        let decoded = await Task.detached(priority: .utility) {
            FSyncDomains890C.splitApply890(map, as: FSyncLibValue890.self)
        }.value
        let alive = decoded.alive
        let tombstones = decoded.tombstones
        let updatedAt = storeUpdatedAt890(.library)

        // 源对齐表：对齐键直达 + 组合键兜底；895 撞键（对齐键或
        // 组合键对应多源）不任意选源，靠另一把键消歧，都消不了
        // 就待对齐，绝不把切片/墓碑落到错的源上
        var byKey: [String: MediaSource] = [:]
        var ambiguousKey: Set<String> = []
        var byCombo: [String: MediaSource] = [:]
        var ambiguousCombo: Set<String> = []
        for s in SourceStore.shared.sources where s.kind != .local {
            if let k = key890(s) {
                if let old = byKey[k], old.id != s.id {
                    ambiguousKey.insert(k)
                    byKey[k] = nil
                } else if !ambiguousKey.contains(k) {
                    byKey[k] = s
                }
            }
            let combo = combo890(cfg890(s))
            if let old = byCombo[combo], old.id != s.id {
                ambiguousCombo.insert(combo)
                byCombo[combo] = nil
            } else if !ambiguousCombo.contains(combo) {
                byCombo[combo] = s
            }
        }
        func matchSource(srcKey: String, cfg: FSyncSourceCfg890?) -> MediaSource? {
            if let s = byKey[srcKey] { return s }
            guard let cfg else { return nil }
            let combo = combo890(sanitizedCfg890(cfg))
            if ambiguousCombo.contains(combo) { return nil }
            return byCombo[combo]
        }
        // 同 srcKey 存活条目的 cfg（墓碑无 cfg，靠它做组合键兜底对齐）
        var cfgBySrcKey: [String: FSyncSourceCfg890] = [:]
        for v in alive.values where cfgBySrcKey[v.srcKey] == nil {
            cfgBySrcKey[v.srcKey] = sanitizedCfg890(v.cfg)
        }
        // 本机现状存在集（895 删除传播守卫）：已落地条目在本机
        // 消失且 store 版没变过 = 本机删除，apply 不重新加回，
        // collect 打墓碑传播；store 版变过（别台重扫/编辑）照常落地
        let appliedBefore = appliedKeys890(.library)
        var lastApplied = lastApplied890(.library)
        var folderPresence: Set<String> = []
        for f in LibraryStore.shared.folders {
            folderPresence.insert(
                f.sourceId.uuidString + "|" + sanitizeRemote890(f.dir).id)
        }
        var favPresence: Set<String> = []
        for f in FolderFavorites.shared.items {
            favPresence.insert(f.sourceId.uuidString + "|"
                + (f.dir.map { sanitizeRemote890($0).id } ?? "__root__"))
        }
        var slicePresence: Set<String> = []
        for item in LibraryStore.shared.items {
            for f in item.files {
                slicePresence.insert(item.id + "|" + f.sourceId.uuidString)
            }
        }
        func locallyPresent890(value: FSyncLibValue890,
                               source: MediaSource,
                               restoredItemId: String?) -> Bool {
            if let folder = value.folder {
                return folderPresence.contains(
                    source.id.uuidString + "|" + folder.dir.id)
            }
            if let fav = value.fav {
                return favPresence.contains(
                    source.id.uuidString + "|" + (fav.dir?.id ?? "__root__"))
            }
            if value.item != nil, let restoredItemId {
                return slicePresence.contains(
                    restoredItemId + "|" + source.id.uuidString)
            }
            return true   // dirs 永不按删除/覆盖守卫处理
        }
        /// true = 本轮不落地该条目：本机已删除（store 版没变）或
        /// 本机新版已发布未合并（store 旧版不覆盖本机，collect
        /// 会把本机版以新 counter 发出）；别台更新的版照常落地
        func locallyDeleted890(key: String, value: FSyncLibValue890,
                               source: MediaSource,
                               restoredItemId: String?) -> Bool {
            guard value.dirsData == nil,
                  appliedBefore.contains(key),
                  let appliedFp = parseLastApplied890(lastApplied[key])?.fp,
                  let payload = map[key].flatMap({ $0 })
            else { return false }
            let present = locallyPresent890(value: value, source: source,
                                            restoredItemId: restoredItemId)
            if appliedFp == fingerprintOf890(payload) {
                return !present
            }
            guard present,
                  let editAt = localEditAt890(.library, key: key,
                                              cfgFp: appliedFp),
                  let storeAt = updatedAt[key]
            else { return false }
            return editAt >= storeAt
        }

        var folderEntries: [(FSyncLibValue890, MediaSource)] = []
        var favEntries: [(FSyncLibValue890, MediaSource)] = []
        var slicesByItem: [String: [(key: String, value: FSyncLibValue890,
                                     source: MediaSource)]] = [:]
        var dirsBySource: [UUID: Data] = [:]
        var landed: Set<String> = []
        var pendingAlign = 0
        var pendingSrcKeys: Set<String> = []
        var pendingByKey952: [String: FSyncPendingSource952] = [:]
        // 本机 split 条目文件 id 全集：脱敏 id 反查原始 id 用
        let splitUniverse: Set<String> = Set(
            LibraryStore.shared.items.compactMap {
                $0.id.hasPrefix("split:") ? String($0.id.dropFirst(6)) : nil
            })
        for (k, v) in alive {
            guard let s = matchSource(srcKey: v.srcKey, cfg: v.cfg) else {
                pendingAlign += 1
                pendingSrcKeys.insert(v.srcKey)
                // 952 记下来源名，设置页列名 + 一键重建
                var rec = pendingByKey952[v.srcKey]
                    ?? FSyncPendingSource952(srcKey: v.srcKey,
                                             cfg: sanitizedCfg890(v.cfg),
                                             count: 0)
                rec.count += 1
                pendingByKey952[v.srcKey] = rec
                continue
            }
            landed.insert(k)
            if v.folder != nil {
                if !locallyDeleted890(key: k, value: v, source: s,
                                      restoredItemId: nil) {
                    folderEntries.append((v, s))
                }
            } else if v.fav != nil {
                if !locallyDeleted890(key: k, value: v, source: s,
                                      restoredItemId: nil) {
                    favEntries.append((v, s))
                }
            } else if let data = v.dirsData {
                dirsBySource[s.id] = data
            } else if let item = v.item {
                // split 条目 id 还原成本机源 UUID 形式，与本机
                // splitFiles/manual 域口径一致；后半段脱敏过的
                // 按本机条目 id 全集反查原始 id，防重复条目
                var id = item.id
                let splitPrefix = "split:" + v.srcKey + "|"
                if id.hasPrefix(splitPrefix) {
                    let restored = s.id.uuidString + ":"
                        + id.dropFirst(splitPrefix.count)
                    id = "split:" + restoreLocalId890(restored,
                                                      universe: splitUniverse)
                }
                if !locallyDeleted890(key: k, value: v, source: s,
                                      restoredItemId: id) {
                    slicesByItem[id, default: []].append((k, v, s))
                }
            }
        }
        // 895 pendingAlign 数据接口：条目数 + 涉及源数，设置页读
        // FSyncPendingAlign890 展示（UI 配合点见报告）
        FSyncPendingAlign890.setLibrary(entryCount: pendingAlign,
                                        sourceCount: pendingSrcKeys.count)
        recordPending952(Array(pendingByKey952.values), fromLibrary: true)

        // 墓碑解析：i\u{1}<itemId>\u{1}<srcKey> / f\u{1}<srcKey>\u{1}<dirId> /
        // v\u{1}<srcKey>\u{1}<dirId>；dirs 墓碑忽略（dirs 永不真删）
        var tombstoneRows: [(key: String, source: MediaSource)] = []
        for k in tombstones where !k.hasPrefix("d\u{1}") {
            guard let srcKey = libSrcKey890(k),
                  let src = matchSource(srcKey: srcKey, cfg: cfgBySrcKey[srcKey])
            else { continue }
            tombstoneRows.append((k, src))
        }

        // 目录快照解码放后台，应用时只做 adopt（只填缺、不覆盖本地）
        var decodedDirs: [UUID: [String: DirSnap]] = [:]
        for (sid, data) in dirsBySource {
            let dirs = await Task.detached(priority: .utility) {
                try? JSONDecoder().decode([String: DirSnap].self, from: data)
            }.value
            if let dirs { decodedDirs[sid] = dirs }
        }

        let lib = LibraryStore.shared
        await lib.serialItemsOp {
            // 墓碑真删：文件夹/收藏按源删除，删完不再被加回
            var folders0 = lib.folders
            for (k, src) in tombstoneRows {
                let parts = k.split(separator: "\u{1}",
                                    omittingEmptySubsequences: false).map(String.init)
                guard parts.count >= 3 else { continue }
                if parts[0] == "f" {
                    // 键里是脱敏 dir id，本机原始 id 脱敏后比对
                    folders0.removeAll {
                        $0.sourceId == src.id
                            && ($0.dir.id == parts[2]
                                || sanitizeRemote890($0.dir).id == parts[2])
                    }
                } else if parts[0] == "v" {
                    // 收藏删除 API 按原始 dir id，脱敏键先反查本机收藏
                    let rawDirId = FolderFavorites.shared.items.first {
                        $0.sourceId == src.id
                            && ($0.dir?.id == parts[2]
                                || $0.dir.map { sanitizeRemote890($0).id }
                                    == parts[2])
                    }?.dir?.id ?? parts[2]
                    FolderFavorites.shared.removeSynced875(sourceId: src.id,
                                                           dirId: rawDirId)
                }
            }
            if folders0 != lib.folders { lib.folders = folders0 }

            // 文件夹：同源同目录复用本地的，否则新建（标题按本机源名重算）；
            // fmap 供文件 meta["folder"] 重映射
            var folders = lib.folders
            var fmap: [String: String] = [:]   // 目录 id → 本机文件夹 UUID
            for (v, s) in folderEntries {
                guard let f = v.folder else { continue }
                if let local = folders.first(where: {
                    $0.sourceId == s.id
                        && ($0.dir.id == f.dir.id
                            || sanitizeRemote890($0.dir).id == f.dir.id)
                }) {
                    fmap[f.dir.id] = local.id.uuidString
                } else {
                    var nf = f
                    nf.id = UUID()
                    nf.sourceId = s.id
                    nf.dir = sanitizeRemote890(f.dir)
                    nf.title = f.dir.meta["root"] == "1"
                        ? "\(s.name) · 全部" : "\(s.name) · \(f.dir.name)"
                    folders.append(nf)
                    fmap[f.dir.id] = nf.id.uuidString
                }
            }

            // 条目：同 id 的各源切片并集文件；元数据取最新切片、空字段由
            // 旧切片与本地现有条目补（本地 NFO 假海报剥掉后不该盖掉 TMDB 海报）
            var items = lib.items
            var index: [String: Int] = [:]
            for (i, item) in items.enumerated() where index[item.id] == nil {
                index[item.id] = i
            }
            for (id, slices) in slicesByItem {
                let sorted = slices.sorted {
                    (updatedAt[$0.key] ?? .distantPast)
                        > (updatedAt[$1.key] ?? .distantPast)
                }
                guard let newest = sorted.first, var base = newest.value.item
                else { continue }
                base.id = id
                let coveredSources = Set(sorted.map { $0.source.id })
                var files: [LibraryFile] = []
                var seenFileIds: Set<String> = []
                for slice in sorted {
                    guard let item = slice.value.item else { continue }
                    for lf in item.files {
                        var c = lf
                        // 文件 id 还原：归一化形式 <对齐键>|<file id>，
                        // 兼容旧形式 <写入设备源UUID>:<file id>
                        let keyPrefix = slice.value.srcKey + "|"
                        if c.id.hasPrefix(keyPrefix) {
                            c.id = slice.source.id.uuidString + ":"
                                + c.id.dropFirst(keyPrefix.count)
                        } else {
                            let oldPrefix = lf.sourceId.uuidString
                            if lf.sourceId != zeroID890, c.id.hasPrefix(oldPrefix) {
                                c.id = slice.source.id.uuidString
                                    + c.id.dropFirst(oldPrefix.count)
                            }
                        }
                        c.sourceId = slice.source.id
                        // 旧版本别台切片可能含带密 path/meta，落地前脱敏
                        let folderMeta = c.file.meta["folder"]
                        c.file = sanitizeRemote890(c.file)
                        if let folderMeta { c.file.meta["folder"] = folderMeta }
                        c.subtitles = c.subtitles.map { sanitizeRemote890($0) }
                        if let fo = c.file.meta["folder"], fo.hasPrefix("dir:"),
                           let m = fmap[String(fo.dropFirst(4))] {
                            c.file.meta["folder"] = m
                        }
                        c.file.posterURL = localArt890(
                            cleanArtURL890(c.file.posterURL), slice.source)
                        c.still = localArt890(cleanArtURL890(c.still),
                                              slice.source)
                        if seenFileIds.insert(c.id).inserted { files.append(c) }
                    }
                    // 元数据空字段补齐（只补 nil，不覆盖最新切片的已有值）
                    if base.poster == nil { base.poster = item.poster }
                    if base.backdrop == nil { base.backdrop = item.backdrop }
                    if base.logo == nil { base.logo = item.logo }
                    if base.collectionPoster == nil {
                        base.collectionPoster = item.collectionPoster
                    }
                    if base.overview == nil { base.overview = item.overview }
                    if base.tmdbId == nil { base.tmdbId = item.tmdbId }
                    if base.rating == nil { base.rating = item.rating }
                    if base.year == nil { base.year = item.year }
                    if base.originalTitle == nil {
                        base.originalTitle = item.originalTitle
                    }
                    base.added = min(base.added, item.added)
                }
                base.poster = localArt890(cleanArtURL890(base.poster),
                                          newest.source)
                base.backdrop = localArt890(cleanArtURL890(base.backdrop),
                                            newest.source)
                base.logo = localArt890(cleanArtURL890(base.logo),
                                        newest.source)
                base.collectionPoster = localArt890(
                    cleanArtURL890(base.collectionPoster), newest.source)

                if let i = index[id] {
                    // 本地现有文件：切片覆盖到的源以切片为准（该源重扫后
                    // 删掉的版本随之消失），未覆盖的源（本机源等）原样保留
                    let kept = items[i].files.filter {
                        !coveredSources.contains($0.sourceId)
                    }
                    var mergedFiles = files
                    let have = Set(files.map(\.id))
                    mergedFiles += kept.filter { !have.contains($0.id) }
                    if base.poster == nil { base.poster = items[i].poster }
                    if base.backdrop == nil { base.backdrop = items[i].backdrop }
                    if base.logo == nil { base.logo = items[i].logo }
                    if base.collectionPoster == nil {
                        base.collectionPoster = items[i].collectionPoster
                    }
                    if base.overview == nil { base.overview = items[i].overview }
                    if base.tmdbId == nil { base.tmdbId = items[i].tmdbId }
                    base.added = min(base.added, items[i].added)
                    base.files = mergedFiles
                    items[i] = base
                } else {
                    base.files = files
                    index[id] = items.count
                    items.append(base)
                }
            }

            // 条目切片墓碑：删该源在该条目下的文件，空条目整条删
            for (k, src) in tombstoneRows {
                let parts = k.split(separator: "\u{1}",
                                    omittingEmptySubsequences: false).map(String.init)
                guard parts.count >= 3, parts[0] == "i" else { continue }
                var itemId = parts[1..<(parts.count - 1)].joined(separator: "\u{1}")
                let splitPrefix = "split:" + parts[parts.count - 1] + "|"
                if itemId.hasPrefix(splitPrefix) {
                    itemId = "split:" + src.id.uuidString + ":"
                        + itemId.dropFirst(splitPrefix.count)
                }
                if let i = items.firstIndex(where: { $0.id == itemId }) {
                    items[i].files.removeAll { $0.sourceId == src.id }
                    if items[i].files.isEmpty { items.remove(at: i) }
                }
            }
            // 排除文件不被扫库切片加回：manual 域已排除文件过滤掉；
            // 切片文件 id 后半段脱敏过，排除表原始 id 的脱敏形态
            // 一并比对，防带密 id 文件被切片加回
            let excluded = LibraryStore.excludedFiles()
            if !excluded.isEmpty {
                var excludedForms = excluded
                for id in excluded where id.count > 37 {
                    excludedForms.insert(
                        String(id.prefix(37))
                            + sanitizeIdRest890(String(id.dropFirst(37))))
                }
                for i in items.indices {
                    items[i].files.removeAll { excludedForms.contains($0.id) }
                }
                items.removeAll { $0.files.isEmpty }
            }
            let changed = folders != lib.folders || items != lib.items
            if changed {
                lib.folders = folders
                lib.items = items
            }
            for (sid, dirs) in decodedDirs {
                ScanCenter.shared.db(sid).adopt(dirs)
            }
            var favs: [FavoriteFolder] = []
            for (v, s) in favEntries {
                guard var f = v.fav else { continue }
                f.sourceId = s.id
                f.dir = f.dir.map { sanitizeRemote890($0) }
                if f.title.isEmpty { f.title = f.dir?.name ?? s.name }
                // 本机已有同源同目录收藏（原始 dir id 与脱敏形态
                // 可能不同）不重复添加
                let alreadyHave = FolderFavorites.shared.items.contains {
                    $0.sourceId == s.id
                        && ($0.dir?.id == f.dir?.id
                            || $0.dir.map { sanitizeRemote890($0).id }
                                == f.dir?.id
                            || ($0.dir == nil && f.dir == nil))
                }
                if !alreadyHave { favs.append(f) }
            }
            FolderFavorites.shared.adoptSynced(favs)
            if changed { lib.syncDidImport() }
        }
        // 落地集推进：本轮对上源的存活条目记为已落地，墓碑移出；
        // 不修剪本机独有键（还没发布的切片删掉时靠它判真删除）
        var applied = appliedKeys890(.library).subtracting(tombstones)
        applied.formUnion(landed)
        saveAppliedKeys890(.library, applied)
        // lastApplied 指纹推进：落地条目记当前 payload 指纹，
        // 墓碑移出，修剪到本轮 map 仍存在的键
        for k in landed {
            if let payload = map[k].flatMap({ $0 }) {
                lastApplied[k] = fingerprintOf890(payload)
            }
        }
        for k in tombstones { lastApplied[k] = nil }
        lastApplied = lastApplied.filter { map[$0.key] != nil }
        saveLastApplied890(.library, lastApplied)
    }

    // MARK: 海报 URL 脱敏与本机还原（复制 875E）
    // Emby/Jellyfin 海报 <base>/Items/<id>/Images/<type>?…&api_key=<token>，
    // token 内嵌 query。发布前剥凭据参数（tag 保留）；应用时按本机源 host
    // 重写 origin 并注入本机 token。本地 NFO 假 URL（local.hark）发布置空。

    nonisolated static func cleanArtURL890(_ url: URL?) -> URL? {
        guard let url else { return nil }
        if url.host?.lowercased() == "local.hark" { return nil }
        // 895：解析失败不原样返回（含密 URL 宁可无图），参数表与
        // cleanURL890 共用 SyncDrive.isSecretQueryName（含 pass/pwd/
        // x-emby-token/refresh_token 等），路径令牌段一并脱敏
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        // 1050 网盘签名图（query 带秘密参数、非媒体服务器图）发布置空：
        // 剥签名后的地址到另一台必死且被冻结；置空后接收端无图触发
        // 海报自愈（重列本机目录拿新地址），不冻结坏 URL。TMDB 图无秘密
        // 参数不受影响；媒体服务器图走下方占位 host + 本机 token 还原。
        let isMediaServerArt1050 = url.path.contains("/Items/") && url.path.contains("/Images/")
        if !isMediaServerArt1050,
           (c.queryItems ?? []).contains(where: { SyncDrive.isSecretQueryName($0.name) }) {
            return nil
        }
        c.user = nil
        c.password = nil
        c.fragment = nil
        // 媒体服务器图片：origin 各机写法不同（局域网 IP/域名），归一化
        // 占位 host，应用时 localArt890 按本机源重写，免得切片每轮翻 counter
        if url.path.contains("/Items/"), url.path.contains("/Images/") {
            c.scheme = "https"
            c.host = "media-server.invalid"
            c.port = nil
        }
        if let items = c.queryItems {
            let kept = items.filter {
                !SyncDrive.isSecretQueryName($0.name)
            }
            c.queryItems = kept.isEmpty ? nil : kept
        }
        c.path = SyncDrive.scrubPathTokens(c.path)
        return c.url
    }

    nonisolated static func localArt890(_ url: URL?, _ s: MediaSource) -> URL? {
        // 占位 host 还原不了就置空，不留裂图 URL
        if url?.host?.lowercased() == "media-server.invalid", !s.kind.isMediaServer {
            return nil
        }
        guard let url, s.kind.isMediaServer, url.path.contains("/Images/"),
              var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url }
        var host = s.host.trimmed
        if !host.lowercased().hasPrefix("http") { host = "http://" + host }
        while host.hasSuffix("/") { host.removeLast() }
        if let base = URLComponents(string: host), let h = base.host {
            c.scheme = base.scheme
            c.host = h
            c.port = base.port
        }
        if !s.token.isEmpty,
           !(c.queryItems ?? []).contains(where: { $0.name == "api_key" }) {
            c.queryItems = (c.queryItems ?? [])
                + [URLQueryItem(name: "api_key", value: s.token)]
        }
        return c.url ?? url
    }

    nonisolated static func sanitizeRemote890(_ f: RemoteFile) -> RemoteFile {
        var c = f
        c.posterURL = cleanArtURL890(f.posterURL)
        // path/id 若是带凭据的 URL 剥 user:pass、秘密参数与路径令牌
        c.path = sanitizeIdRest890(c.path)
        c.id = sanitizeIdRest890(c.id)
        c.name = c.name.contains("://") ? cleanURL890(c.name) : c.name
        // meta 白名单：pickcode/t123/s3/pid/gcid/fsid 等可直接取文件的
        // 字段全剥，只留展示/匹配需要的（art.* 内层递归脱敏）
        let keepMeta: Set<String> = ["root", "folder", "mtime", "absEp", "type",
            "season", "episode", "studios", "runtime", "genres", "series",
            "fileType", "artist", "album", "hash", "etag", "dirPath"]
        var meta: [String: String] = [:]
        for (k, v) in c.meta {
            if k.hasPrefix("art."),
               let data = v.data(using: .utf8),
               var inner = try? JSONDecoder().decode(RemoteFile.self, from: data) {
                inner = sanitizeRemote890(inner)
                if let encoded = try? JSONEncoder().encode(inner),
                   let str = String(data: encoded, encoding: .utf8) {
                    meta[k] = str
                }
            } else if keepMeta.contains(k) {
                // 895：meta 值含 URL/userinfo/秘密参数/路径令牌一律脱敏
                meta[k] = sanitizeIdRest890(v)
            }
        }
        c.meta = meta
        return c
    }

    nonisolated static func sanitizeFile890(_ f: LibraryFile) -> LibraryFile {
        var c = f
        c.file = sanitizeRemote890(f.file)
        c.subtitles = f.subtitles.map { sanitizeRemote890($0) }
        c.still = cleanArtURL890(f.still)
        return c
    }
    // 注：LibraryFile.id 的源 UUID 前缀在 currentLibrary890 换对齐键时
    // 对后半段做 sanitizeIdRest890，条目 ID 不含秘密
}
