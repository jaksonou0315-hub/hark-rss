import Foundation
import Combine

// MARK: - 875E 影视扫库走 iCloud 文件夹（library 域）
// 选型：条目级合并、按「条目 × 源」切分，不用整库快照新者胜（两台各扫不同源
// 时整库覆盖会互相吃掉），也不用核心 mergeDomain874/publish874——那套未压缩
// （1000 部原始 1–3MB、目录快照更大）、known 存 UserDefaults（数 MB 进偏好
// 文件）、且「known 有、current 无」一律打墓碑（源离线/文件夹没扫到就会把
// 别台的片删掉）。这里自写：Devices/<本机ID>/library.json.z（zlib 压缩，
// 记录结构复用 ICSyncRecord874），known 存 Application Support 压缩文件。
//
// 删除策略（C6 本地删除记忆）：已在本机落地（applied 集）过的条目/
// 文件夹/收藏在本机消失、且对应源仍在本机时，判定为本机删除并打墓碑
// 传播，别台应用墓碑真删，不再约 5 秒被 known 转发加回。源离线/没加
// 源/整库为空（读失败）时不墓碑，宁可多留也不误删别台片库。
//
// 源对齐：条目 id（movie:片名:年 / tv:…）跨设备一致；切片键含源对齐键
// （875D 的 key875：SyncDrive.identity 有则用之，无身份的 Emby/Jellyfin/
// 夸克/光鸭用 src:kind|host|username|name 组合键），值里再带脱敏 cfg 做
// 组合键兜底匹配。对不上源的条目留在 known 里待对齐（pendingAlign 计数
// 存 UserDefaults icsync875e.pendingAlign），源加进来/登录域对齐后下轮
// 自动落地，不丢。组合键撞键（夸克同名多账号）宁可待对齐也不对错账号。
// 本机源（.local）不发布：文件只在本机，别台点了也播不了。

/// 一条同步条目：item 切片（files 只含该源的文件）/ folder / fav / dirs 四选一
struct ICLibValue875: Codable {
    var srcKey: String              // 875D 对齐键（identity 或 src:组合键）
    var cfg: ICSourceCfg875         // 脱敏配置，组合键兜底对齐用（不含凭据）
    var item: LibraryItem? = nil    // 条目切片（设备无关归一化，见 currentLibrary875）
    var folder: LibraryFolder? = nil
    var fav: FavoriteFolder? = nil
    var dirsData: Data? = nil       // [String: DirSnap] 的 JSON（增量扫描目录快照，按源一条）
}

/// start875E 的订阅持有者（extension 不能存属性）
@MainActor
private final class ICLibObserve875 {
    static let shared = ICLibObserve875()
    var started875 = false
    var cancellables875: Set<AnyCancellable> = []
}

extension ICloudFolderSync874 {

    /// 归一化占位 UUID：切片里的本机 UUID 一律置零，应用时换本机源
    static var zeroID875E: UUID { UUID(uuidString: "00000000-0000-0000-0000-000000000000")! }

    // MARK: 入口（协调者在 syncNow874 按 .library 域开关调用）

    /// 875E 本地变化触发：扫库结束 + 文件夹收藏变化 → 防抖推送。
    /// 协调者在 start874 里接线调用一次即可（幂等）；syncLibrary875 与
    /// LibrarySync.noteLibraryChange 也会自装，不接线也能工作。
    func start875E() {
        let obs = ICLibObserve875.shared
        guard !obs.started875 else { return }
        obs.started875 = true
        // 扫库结束（scanning true→false）防抖推送；扫描中途的 save 不推，
        // 免得把扫一半的片库发出去（并集语义下不丢数据，只是白发）
        LibraryStore.shared.$scanning.dropFirst()
            .filter { !$0 }
            .sink { [weak self] _ in
                guard let self, self.domainEnabled874(.library) else { return }
                self.schedulePush874(delay: 5)
            }.store(in: &obs.cancellables875)
        // 文件夹收藏变化也推（收藏整盘不触发扫描时靠这个）
        FolderFavorites.shared.objectWillChange
            .sink { [weak self] _ in
                guard let self, self.domainEnabled874(.library) else { return }
                self.schedulePush874(delay: 5)
            }.store(in: &obs.cancellables875)
    }

    func syncLibrary875(_ root: URL) async throws -> (pending: Bool, others: [ICOtherDevice874]) {
        start875E()
        await LibraryStore.shared.waitLoaded()
        let known = await loadLibKnown875()
        let current = await currentLibrary875(known: known)
        let (records, pending, blocked875E) = await readLibRecords875(root)
        if blocked875E { blockedDomains874.insert(ICSyncDomain874.library.rawValue) }
        // 合并：known 打底（消失不删），current 变化打现在时间，全部设备逐条 LWW
        // 变化比对的逐条编码放后台（目录快照条目可达数 MB，不能占主线程）
        let unchanged = await Task.detached(priority: .utility) { () -> Set<String> in
            var same: Set<String> = []
            for (k, v) in current {
                if let old = known[k], !old.deleted, let ov = old.value,
                   ICloudFolderSync874.libHash875(ov) == ICloudFolderSync874.libHash875(v) {
                    same.insert(k)
                }
            }
            return same
        }.value
        var merged = known
        let now = Date()
        let rebaseline875E = d.bool(forKey: "icsync874.rebaseline.library")
        for (k, v) in current where !unchanged.contains(k) {
            // dirs 条目特殊：adopt 只填缺不覆盖，别台的 dirs 赢了之后本机
            // current 永远与 known 不同，不拦就会每轮重打时间两台翻来覆去。
            // 本机 dirs 自上次发布后没变过（哈希存 UD）就保留 known 不重打
            if k.hasPrefix("d\u{1}"), known[k] != nil,
               (d.object(forKey: "icsync875e.dirsHash." + k) as? NSNumber)?.uint64Value
                   == Self.libHash875(v) {
                continue
            }
            let stamp = rebaseline875E && known[k] != nil
                ? (known[k]?.updatedAt.addingTimeInterval(0.001) ?? now) : now
            merged[k] = ICSyncEntry874(updatedAt: stamp, deleted: false, value: v,
                                        origin: deviceID874.uuidString)
        }
        // C6 本地删除记忆：applied 过、current 消失、源仍在本机（current
        // 里还有该源的条目或文件夹）→ 墓碑。整库为空/pending/手动清空
        // 规则同其余域：空表防护时不墓碑，手动立即同步才整类传播。
        let libEmpty875E = LibraryStore.shared.items.isEmpty
            && LibraryStore.shared.folders.isEmpty
        let applied875E = appliedKeys874(.library)
        let localSrcKeys875E = Set(current.values.map(\.srcKey))
        if !pending, !(libEmpty875E && !manualSync874) {
            for (k, e) in known where !e.deleted && current[k] == nil
                && applied875E.contains(k) && !k.hasPrefix("d\u{1}") {
                guard let v = e.value, localSrcKeys875E.contains(v.srcKey) else { continue }
                merged[k] = ICSyncEntry874(updatedAt: now, deleted: true, value: nil,
                                            origin: deviceID874.uuidString)
            }
        } else if libEmpty875E, known.values.contains(where: { !$0.deleted }), !manualSync874 {
            blockedDomains874.insert(ICSyncDomain874.library.rawValue)
        }
        var others: [ICOtherDevice874] = []
        for rec in records {
            if rec.deviceID != deviceID874 {
                others.append(ICOtherDevice874(id: rec.deviceID, name: rec.deviceName,
                                               updatedAt: rec.updatedAt))
            }
            guard let payload = rec.payload else { continue }
            for (k, raw) in payload.entries {
                let e = clamped874(raw, origin: rec.deviceID)
                if let mine = merged[k], !wins874(e, over: mine) { continue }
                merged[k] = e
            }
        }
        if !pending {
            await applyLibrary875(merged)
            // 落地集推进：current 有的 + 本轮应用的存活条目
            var nextApplied = appliedKeys874(.library).union(current.keys)
            nextApplied = nextApplied.filter { merged[$0]?.deleted != true }
            saveApplied874(.library, nextApplied)
            if rebaseline875E { d.removeObject(forKey: "icsync874.rebaseline.library") }
        }
        // 记录本机 dirs 哈希（下轮防翻转比对用）
        for (k, v) in current where k.hasPrefix("d\u{1}") {
            d.set(NSNumber(value: Self.libHash875(v)), forKey: "icsync875e.dirsHash." + k)
        }
        await saveLibKnown875(merged)
        try await publishLibrary875(root, entries: merged)
        return (pending, others)
    }

    // MARK: 本地现状 → 条目（按源切分）

    private func currentLibrary875(known: [String: ICSyncEntry874<ICLibValue875>])
        async -> [String: ICLibValue875] {
        // 粘性键：known 里已有同组合键条目时沿用它的 srcKey，避免账号 uid
        // 解析前后键从 src:组合键 漂移到 identity 造成重复切片
        var knownKeyByCombo: [String: String] = [:]
        for (_, e) in known where !e.deleted {
            guard let v = e.value else { continue }
            let combo = Self.combo875(v.cfg)
            if let old = knownKeyByCombo[combo], !old.hasPrefix("src:") { continue }
            knownKeyByCombo[combo] = v.srcKey
        }
        // 本机源 → 对齐键；组合键撞键且无 identity 区分的源整源不发布
        // （夸克同名多账号：发出去别台会对错账号，宁可只存本机等改名）
        let sources = SourceStore.shared.sources.filter { $0.kind != .local }
        var comboCount: [String: Int] = [:]
        for s in sources { comboCount[Self.combo875(Self.cfg875(s)), default: 0] += 1 }
        var keyOf: [UUID: (key: String, cfg: ICSourceCfg875)] = [:]
        for s in sources {
            guard let own = Self.key875(s) else { continue }
            let cfg = Self.cfg875(s)
            let combo = Self.combo875(cfg)
            if own.hasPrefix("src:"), (comboCount[combo] ?? 0) > 1 { continue }
            keyOf[s.id] = (knownKeyByCombo[combo] ?? own, cfg)
        }

        var current: [String: ICLibValue875] = [:]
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
                // 重发的切片永远与 known 不同，每轮同步互相重打时间空转
                slice.files = files.map { lf in
                    var c = Self.sanitizeFile875(lf)
                    let prefix = sid.uuidString + ":"
                    if c.id.hasPrefix(prefix) {
                        c.id = key + "|" + c.id.dropFirst(prefix.count)
                    }
                    if let fo = c.file.meta["folder"],
                       let folder = lib.folders.first(where: { $0.id.uuidString == fo }) {
                        c.file.meta["folder"] = "dir:" + folder.dir.id
                    }
                    c.sourceId = Self.zeroID875E
                    return c
                }
                slice.poster = Self.cleanArtURL875(it.poster)
                slice.backdrop = Self.cleanArtURL875(it.backdrop)
                slice.logo = Self.cleanArtURL875(it.logo)
                slice.collectionPoster = Self.cleanArtURL875(it.collectionPoster)
                // split:<源UUID>:<file id> 的条目 id 含写入设备 UUID，换成对齐键
                let splitPrefix = "split:" + sid.uuidString + ":"
                if slice.id.hasPrefix(splitPrefix) {
                    slice.id = "split:" + key + "|" + slice.id.dropFirst(splitPrefix.count)
                }
                current["i\u{1}" + slice.id + "\u{1}" + key] =
                    ICLibValue875(srcKey: key, cfg: cfg, item: slice)
            }
        }
        for f in lib.folders {
            guard let (key, cfg) = keyOf[f.sourceId] else { continue }
            var folder = f
            folder.id = Self.zeroID875E
            folder.sourceId = Self.zeroID875E
            folder.title = f.dir.meta["root"] == "1" ? "" : f.dir.name
            folder.dir = Self.sanitizeRemote875(f.dir)
            current["f\u{1}" + key + "\u{1}" + f.dir.id] =
                ICLibValue875(srcKey: key, cfg: cfg, folder: folder)
        }
        for f in FolderFavorites.shared.items {
            guard let (key, cfg) = keyOf[f.sourceId] else { continue }
            var fav = f
            fav.sourceId = Self.zeroID875E
            fav.title = f.dir?.name ?? ""
            fav.added = .distantPast   // 各机收藏时间不同，进切片会翻时间
            fav.dir = f.dir.map { Self.sanitizeRemote875($0) }
            current["v\u{1}" + key + "\u{1}" + (f.dir?.id ?? "__root__")] =
                ICLibValue875(srcKey: key, cfg: cfg, fav: fav)
        }
        // 目录快照按源一条：让别台下次扫描保持增量（同老快照 dirs）。
        // 超大库的 dirs 可达几十 MB，原始 JSON 超 24MB 就跳过这一条
        // （条目照常同步，别台只是要重新列一遍目录，不丢片）
        var dirsJobs: [(key: String, cfg: ICSourceCfg875, dirs: [String: DirSnap])] = []
        for (sid, (key, cfg)) in keyOf {
            let dirs = ScanCenter.shared.db(sid).dirs
            if !dirs.isEmpty { dirsJobs.append((key, cfg, dirs)) }
        }
        let dirsEntries = await Task.detached(priority: .utility) {
            () -> [String: ICLibValue875] in
            var out: [String: ICLibValue875] = [:]
            for job in dirsJobs {
                var clean: [String: DirSnap] = [:]
                for (k, snap) in job.dirs {
                    var s = snap
                    s.dir = snap.dir.map { ICloudFolderSync874.sanitizeRemote875($0) }
                    s.children = snap.children.map { ICloudFolderSync874.sanitizeRemote875($0) }
                    clean[k] = s
                }
                guard let data = try? JSONEncoder().encode(clean), data.count <= 24_000_000
                else { continue }
                out["d\u{1}" + job.key] =
                    ICLibValue875(srcKey: job.key, cfg: job.cfg, dirsData: data)
            }
            return out
        }.value
        for (k, v) in dirsEntries { current[k] = v }
        return current
    }

    // MARK: 应用合并结果（海报墙免扫出现；不删任何本地条目）

    private func applyLibrary875(_ merged: [String: ICSyncEntry874<ICLibValue875>]) async {
        // 源对齐表：对齐键直达 + 组合键兜底；组合键撞键的源不参与兜底
        var byKey: [String: MediaSource] = [:]
        var byCombo: [String: MediaSource] = [:]
        var ambiguousCombo: Set<String> = []
        for s in SourceStore.shared.sources where s.kind != .local {
            if let k = Self.key875(s), byKey[k] == nil { byKey[k] = s }
            let combo = Self.combo875(Self.cfg875(s))
            if let old = byCombo[combo], old.id != s.id {
                ambiguousCombo.insert(combo)
                byCombo[combo] = nil
            } else if !ambiguousCombo.contains(combo) {
                byCombo[combo] = s
            }
        }
        func match(_ v: ICLibValue875) -> MediaSource? {
            if let s = byKey[v.srcKey] { return s }
            let combo = Self.combo875(v.cfg)
            if ambiguousCombo.contains(combo) { return nil }
            return byCombo[combo]
        }

        var folderEntries: [(ICLibValue875, MediaSource)] = []
        var favEntries: [(ICLibValue875, MediaSource)] = []
        var slicesByItem: [String: [(entry: ICSyncEntry874<ICLibValue875>, source: MediaSource)]] = [:]
        var dirsBySource: [UUID: Data] = [:]
        var pendingAlign = 0
        var tombstones875E: [(String, ICLibValue875, MediaSource)] = []
        for (k, e) in merged where e.deleted {
            // 墓碑值为空，靠键解析：i\u{1}<itemId>\u{1}<srcKey> /
            // f\u{1}<srcKey>\u{1}<dirId> / v\u{1}<srcKey>\u{1}<dirId>
            let parts = k.split(separator: "\u{1}", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3 else { continue }
            let srcKey = parts[0] == "i" ? parts[parts.count - 1] : parts[1]
            let probe = ICLibValue875(srcKey: srcKey,
                                      cfg: ICSourceCfg875(kind: "", name: "", host: "",
                                                          username: "", extra: [:]))
            if let src = byKey[srcKey] ?? match(probe) {
                tombstones875E.append((k, probe, src))
            }
        }
        for (_, e) in merged where !e.deleted {
            guard let v = e.value else { continue }
            guard let s = match(v) else { pendingAlign += 1; continue }
            if v.folder != nil { folderEntries.append((v, s)) }
            else if v.fav != nil { favEntries.append((v, s)) }
            else if let data = v.dirsData { dirsBySource[s.id] = data }
            else if let item = v.item {
                // split 条目 id 还原成本机源 UUID 形式，与本机 splitFiles/manual 域口径一致
                var id = item.id
                let splitPrefix = "split:" + v.srcKey + "|"
                if id.hasPrefix(splitPrefix) {
                    id = "split:" + s.id.uuidString + ":" + id.dropFirst(splitPrefix.count)
                }
                slicesByItem[id, default: []].append((e, s))
            }
        }
        d.set(pendingAlign, forKey: "icsync875e.pendingAlign")
        pendingAlign874 += pendingAlign

        // 目录快照解码放后台（可达数 MB），应用时只做 adopt（只填缺、不覆盖本地）
        var decodedDirs: [UUID: [String: DirSnap]] = [:]
        for (sid, data) in dirsBySource {
            let dirs = await Task.detached(priority: .utility) {
                try? JSONDecoder().decode([String: DirSnap].self, from: data)
            }.value
            if let dirs { decodedDirs[sid] = dirs }
        }

        let lib = LibraryStore.shared
        await lib.serialItemsOp { [weak self] in
            guard let self else { return }
            self.applying874 = true
            defer { self.applying874 = false }

            // C6 墓碑真删：文件夹/收藏/条目切片按源删除，删完不再被加回
            var folders0 = lib.folders
            for (k, _, src) in tombstones875E {
                let parts = k.split(separator: "\u{1}", omittingEmptySubsequences: false).map(String.init)
                guard parts.count >= 3 else { continue }
                if parts[0] == "f" {
                    folders0.removeAll { $0.sourceId == src.id && $0.dir.id == parts[2] }
                } else if parts[0] == "v" {
                    FolderFavorites.shared.removeSynced875(sourceId: src.id, dirId: parts[2])
                }
            }
            if folders0 != lib.folders { lib.folders = folders0 }

            // 文件夹：同源同目录复用本地的，否则新建（标题按本机源名重算，
            // 同 LibrarySync.apply 口径）；fmap 供文件 meta["folder"] 重映射
            var folders = lib.folders
            var fmap: [String: String] = [:]   // 目录 id → 本机文件夹 UUID
            for (v, s) in folderEntries {
                guard let f = v.folder else { continue }
                if let local = folders.first(where: { $0.sourceId == s.id && $0.dir.id == f.dir.id }) {
                    fmap[f.dir.id] = local.id.uuidString
                } else {
                    var nf = f
                    nf.id = UUID()
                    nf.sourceId = s.id
                    nf.title = f.dir.meta["root"] == "1" ? "\(s.name) · 全部" : "\(s.name) · \(f.dir.name)"
                    folders.append(nf)
                    fmap[f.dir.id] = nf.id.uuidString
                }
            }

            // 条目：同 id 的各源切片并集文件；元数据取最新切片、空字段由
            // 旧切片与本地现有条目补（本地 NFO 假海报剥掉后不该盖掉 TMDB 海报）
            var items = lib.items
            var index = Dictionary(items.enumerated().map { ($1.id, $0) },
                                   uniquingKeysWith: { a, _ in a })
            for (id, slices) in slicesByItem {
                let sorted = slices.sorted { $0.entry.updatedAt > $1.entry.updatedAt }
                guard let newest = sorted.first, var base = newest.entry.value?.item
                else { continue }
                base.id = id
                let coveredSources = Set(sorted.map { $0.source.id })
                var files: [LibraryFile] = []
                var seenFileIds: Set<String> = []
                for slice in sorted {
                    guard let item = slice.entry.value?.item else { continue }
                    for lf in item.files {
                        var c = lf
                        // 文件 id 还原：归一化形式 <对齐键>|<file id>，
                        // 兼容旧形式 <写入设备源UUID>:<file id>
                        let keyPrefix = (slice.entry.value?.srcKey ?? "") + "|"
                        if !keyPrefix.isEmpty, c.id.hasPrefix(keyPrefix) {
                            c.id = slice.source.id.uuidString + ":" + c.id.dropFirst(keyPrefix.count)
                        } else {
                            let oldPrefix = lf.sourceId.uuidString
                            if lf.sourceId != Self.zeroID875E, c.id.hasPrefix(oldPrefix) {
                                c.id = slice.source.id.uuidString + c.id.dropFirst(oldPrefix.count)
                            }
                        }
                        c.sourceId = slice.source.id
                        if let fo = c.file.meta["folder"], fo.hasPrefix("dir:"),
                           let m = fmap[String(fo.dropFirst(4))] {
                            c.file.meta["folder"] = m
                        }
                        c.file.posterURL = Self.localArt875(c.file.posterURL, slice.source)
                        c.still = Self.localArt875(c.still, slice.source)
                        if seenFileIds.insert(c.id).inserted { files.append(c) }
                    }
                    // 元数据空字段补齐（只补 nil，不覆盖最新切片的已有值）
                    if base.poster == nil { base.poster = item.poster }
                    if base.backdrop == nil { base.backdrop = item.backdrop }
                    if base.logo == nil { base.logo = item.logo }
                    if base.collectionPoster == nil { base.collectionPoster = item.collectionPoster }
                    if base.overview == nil { base.overview = item.overview }
                    if base.tmdbId == nil { base.tmdbId = item.tmdbId }
                    if base.rating == nil { base.rating = item.rating }
                    if base.year == nil { base.year = item.year }
                    if base.originalTitle == nil { base.originalTitle = item.originalTitle }
                    base.added = min(base.added, item.added)
                }
                base.poster = Self.localArt875(base.poster, newest.source)
                base.backdrop = Self.localArt875(base.backdrop, newest.source)
                base.logo = Self.localArt875(base.logo, newest.source)
                base.collectionPoster = Self.localArt875(base.collectionPoster, newest.source)

                if let i = index[id] {
                    // 本地现有文件：切片覆盖到的源以切片为准（该源重扫后
                    // 删掉的版本随之消失），未覆盖的源（本机源等）原样保留
                    let kept = items[i].files.filter { !coveredSources.contains($0.sourceId) }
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
            for (k, _, src) in tombstones875E {
                let parts = k.split(separator: "\u{1}", omittingEmptySubsequences: false).map(String.init)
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
            // 排除/拆分不被扫库切片加回（C6）：manual 域已排除文件过滤掉
            let excluded875E = LibraryStore.excludedFiles()
            if !excluded875E.isEmpty {
                for i in items.indices {
                    items[i].files.removeAll { excluded875E.contains($0.id) }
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
            FolderFavorites.shared.adoptSynced(favEntries.compactMap { (v, s) in
                guard var f = v.fav else { return nil }
                f.sourceId = s.id
                if f.title.isEmpty { f.title = f.dir?.name ?? s.name }
                return f
            })
            if changed { lib.syncDidImport() }
        }
    }

    // MARK: 文件读写（压缩、哈希不变不写，仿 publish874）

    private var libKnownURL875: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory,
                                           in: .userDomainMask)[0]
        return dir.appendingPathComponent("icsync875e-known.json.z")
    }

    private func loadLibKnown875() async -> [String: ICSyncEntry874<ICLibValue875>] {
        let url = libKnownURL875
        return await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url),
                  let entries = try? SyncDrive.unpack(
                      [String: ICSyncEntry874<ICLibValue875>].self, data)
            else { return [:] }
            return entries
        }.value
    }

    private func saveLibKnown875(_ entries: [String: ICSyncEntry874<ICLibValue875>]) async {
        let url = libKnownURL875
        let cut = Date().addingTimeInterval(-180 * 86400)
        let entries = entries.filter { !$0.value.deleted || $0.value.updatedAt > cut }
        await Task.detached(priority: .utility) {
            if let data = try? SyncDrive.pack(entries) {
                try? data.write(to: url, options: .atomic)
            }
        }.value
    }

    /// 读全部设备的 library.json.z；.icloud 占位触发下载并记 pending
    /// （pending 本轮只推不应用，同其余域口径；损坏/空文件跳过不清空本地）
    private func readLibRecords875(_ root: URL)
        async -> (records: [ICSyncRecord874<ICLibValue875>], pending: Bool, blocked: Bool) {
        let devices = root.appendingPathComponent("Devices", isDirectory: true)
        let fm = FileManager.default
        guard let subs = try? fm.contentsOfDirectory(at: devices, includingPropertiesForKeys: nil)
        else { return ([], false, false) }
        var records: [ICSyncRecord874<ICLibValue875>] = []
        var pending = false
        var blocked = false
        for dir in subs {
            let file = dir.appendingPathComponent("library.json.z")
            let placeholder = dir.appendingPathComponent(".library.json.z.icloud")
            if fm.fileExists(atPath: placeholder.path) {
                pending = true
                try? fm.startDownloadingUbiquitousItem(at: file)
                continue
            }
            guard fm.fileExists(atPath: file.path) else { continue }
            guard let data = await Self.coordinatedRead874(file), !data.isEmpty
            else { blocked = true; continue }
            let rec = await Task.detached(priority: .utility) {
                try? SyncDrive.unpack(ICSyncRecord874<ICLibValue875>.self, data)
            }.value
            if let rec, rec.schemaVersion == 1, rec.payload != nil {
                if let dirID = UUID(uuidString: dir.lastPathComponent),
                   dirID != rec.deviceID { blocked = true } else { records.append(rec) }
            } else { blocked = true }
        }
        return (records, pending || blocked, blocked)
    }

    private func publishLibrary875(_ root: URL,
                                   entries: [String: ICSyncEntry874<ICLibValue875>]) async throws {
        var rootIsDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &rootIsDir),
              rootIsDir.boolValue else {
            throw AppError.message("同步文件夹不见了（可能被删或改名），请重新选择")
        }
        let payload = ICSyncPayload874(entries: entries)
        let packed = await Task.detached(priority: .utility) { () -> (hash: UInt64, data: Data)? in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]   // 字典序稳定，哈希才不空转
            guard let payloadData = try? encoder.encode(payload) else { return nil }
            return (SyncDrive.fnv(payloadData), payloadData)
        }.value
        guard let packed else { return }
        let hashKey = "icsync874.hash.library"
        let file0 = root.appendingPathComponent(
            "Devices/\(deviceID874.uuidString)/library.json.z")
        if (d.object(forKey: hashKey) as? NSNumber)?.uint64Value == packed.hash,
           FileManager.default.fileExists(atPath: file0.path) { return }
        let revKey = "icsync875e.revision"
        let revision = ((d.object(forKey: revKey) as? NSNumber)?.uint64Value ?? 0) + 1
        let record = ICSyncRecord874(schemaVersion: 1, deviceID: deviceID874,
                                     deviceName: deviceName874, updatedAt: Date(),
                                     revision: revision, payload: payload)
        let data = try await Task.detached(priority: .utility) {
            try SyncDrive.pack(record)
        }.value
        let dir = root.appendingPathComponent("Devices/\(deviceID874.uuidString)",
                                              isDirectory: true)
        let file = dir.appendingPathComponent("library.json.z")
        try await Self.coordinatedWrite874(dir) {
            try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true)
        }
        try await Self.coordinatedWrite874(file) { try data.write(to: $0, options: .atomic) }
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw AppError.message("同步文件写完却不见了（文件夹可能被删），请重新选择同步文件夹")
        }
        d.set(NSNumber(value: revision), forKey: revKey)
        d.set(NSNumber(value: packed.hash), forKey: hashKey)
    }

    nonisolated static func libHash875(_ v: ICLibValue875) -> UInt64 {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(v) else { return 0 }
        return SyncDrive.fnv(data)
    }

    // MARK: 海报 URL 脱敏与本机还原
    // Emby/Jellyfin 海报在 Providers.image() 构造：<base>/Items/<id>/Images/
    // <type>?maxHeight=600&quality=90&api_key=<token>[&tag=…]，token 内嵌
    // query。发布前剥掉 api_key 等凭据参数（tag 保留）；应用时按本机源的
    // host 重写 origin 并注入本机 token（别台的 host 写法/ token 都不能用）。
    // 本地 NFO 海报是 https://local.hark/w500/… 假 URL（LocalNFO.store 只
    // 在本机缓存里有图），发布时如实置空，不造假；别台靠 meta["art.*"]
    // 里编码的原图文件在扫描/详情时自行重建。

    nonisolated static func cleanArtURL875(_ url: URL?) -> URL? {
        guard let url else { return nil }
        if url.host?.lowercased() == "local.hark" { return nil }
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        c.user = nil
        c.password = nil
        // 媒体服务器图片：origin 各机写法不同（局域网 IP/域名），归一化
        // 占位 host，应用时 localArt875 按本机源重写，免得切片每轮翻时间
        if url.path.contains("/Items/"), url.path.contains("/Images/") {
            c.scheme = "https"
            c.host = "media-server.invalid"
            c.port = nil
        }
        let secretNames: Set<String> = ["api_key", "apikey", "token", "access_token",
                                        "x-emby-token", "x-mediabrowser-token", "auth",
                                        "signature", "sign", "x-amz-signature",
                                        "x-amz-credential", "x-amz-security-token",
                                        "key", "secret", "password", "cookie",
                                        "pickcode", "pc", "session", "sid"]
        if let items = c.queryItems {
            let kept = items.filter { !secretNames.contains($0.name.lowercased()) }
            c.queryItems = kept.isEmpty ? nil : kept
        }
        return c.url ?? url
    }

    nonisolated static func localArt875(_ url: URL?, _ s: MediaSource) -> URL? {
        // Medium collectionPoster 裂图：占位 host 还原不了就置空，不留裂图 URL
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
            c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "api_key", value: s.token)]
        }
        return c.url ?? url
    }

    nonisolated static func sanitizeRemote875(_ f: RemoteFile) -> RemoteFile {
        var c = f
        c.posterURL = cleanArtURL875(f.posterURL)
        // H7：path/id 若是带凭据的 URL 剥 user:pass 与签名参数
        if c.path.contains("://") || c.path.contains("@") {
            c.path = cleanURLString874(c.path)
        }
        if c.id.contains("://") {
            c.id = cleanURLString874(c.id)
        }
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
                inner = sanitizeRemote875(inner)
                if let encoded = try? JSONEncoder().encode(inner),
                   let str = String(data: encoded, encoding: .utf8) {
                    meta[k] = str
                }
            } else if keepMeta.contains(k) {
                meta[k] = v.contains("://") || v.contains("api_key=")
                    ? cleanURLString874(v) : v
            }
        }
        c.meta = meta
        return c
    }

    nonisolated static func sanitizeFile875(_ f: LibraryFile) -> LibraryFile {
        var c = f
        c.file = sanitizeRemote875(f.file)
        c.subtitles = f.subtitles.map { sanitizeRemote875($0) }
        c.still = cleanArtURL875(f.still)
        return c
    }
}
