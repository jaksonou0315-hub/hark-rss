import Foundation

// 953 编译修复：952 folders 域 extension 从 FSyncDomains890C.swift
// （3773 行全项目最大文件）拆出独立文件，降单文件前端峰值；
// 逻辑原样搬移，不改功能。

// MARK: - 952 文件源文件夹域（音乐/有声书/漫画/电子书文件夹跟随来源同步）
// 此前只有影视 LibraryStore.folders 在 library 域同步，源同步过去了
// 音乐等文件夹不过去，别台还要重选。952 新域 folders：条目键
// lib\u{1}srcKey\u{1}dirId\u{1}kind（lib=music|reading），按源对齐键 +
// 目录 id 对齐，复用影视口径（collectKeys890 撞键消歧、match890 对齐、
// 保活携带、删除只认墓碑/本机真删）。本机源（.local）永不同步。
// 落地走现有 addFolder/add（频道互斥 + 自动扫描），墓碑走现有移除
// （连带清曲目/书），不另造一套。待对齐来源记名供设置页一键重建。

@MainActor
extension FSyncDomains890C {

    /// 待对齐名单合并：影视与文件夹两路各记一份，设置页读合并集
    static func recordPending952(_ list: [FSyncPendingSource952],
                                 fromLibrary: Bool) {
        let key = fromLibrary ? "fSync952.pendingAlign.library"
                              : "fSync952.pendingAlign.folders"
        if let data = try? JSONEncoder().encode(list) {
            d.set(data, forKey: key)
        }
        var merged: [String: FSyncPendingSource952] = [:]
        for k in ["fSync952.pendingAlign.library",
                  "fSync952.pendingAlign.folders"] {
            guard let data = d.data(forKey: k),
                  let rows = try? JSONDecoder().decode(
                    [FSyncPendingSource952].self, from: data)
            else { continue }
            for row in rows {
                if var old = merged[row.srcKey] {
                    old.count += row.count
                    merged[row.srcKey] = old
                } else {
                    merged[row.srcKey] = row
                }
            }
        }
        FSyncPendingAlign890.setPendingSources952(Array(merged.values))
    }

    /// 一键重建：清删除意图/抑制，按脱敏 cfg 建待登录占位源，
    /// 再触发一轮同步让影视/文件夹待对齐条目对齐落地。
    static func rebuildPendingSources952() {
        guard SourceStore.shared.restored else { return }
        let pending = FSyncPendingAlign890.pendingSources952
        guard !pending.isEmpty else { return }
        var suppressed = suppressed890()
        for rec in pending {
            // 绕过删除意图：三域意图 + 抑制表一并清，用户明确要重建
            for domain in [FSyncDomain890.sources, .login, .loginRotate] {
                clearDeletedIntent890(domain, key: rec.srcKey)
            }
            suppressed[rec.srcKey] = nil
            // 本机已有对应源（刚手动加过）就不重复建
            let alias = aliasMap890(knownAlive: [rec.srcKey: rec.cfg])
            if match890(key: rec.srcKey, cfg: rec.cfg, alias: alias) != nil {
                continue
            }
            if let ph = placeholder890(rec.cfg) {
                SourceStore.shared.upsert(ph)
            }
        }
        saveSuppressed890(suppressed)
        let bridge = FSyncBridge890.shared
        if bridge.engine.isConnected {
            Task { @MainActor in await bridge.syncNow890(manual: false) }
        }
    }

    private static func folderKey952(lib: String, srcKey: String,
                                     dirId: String, kind: String) -> String {
        lib + "\u{1}" + srcKey + "\u{1}" + dirId + "\u{1}" + kind
    }

    static func collectFolders952() async -> [String: String]? {
        guard SourceStore.shared.restored else { return nil }
        await MusicStore.shared.waitLoaded()
        await MusicStore.books.waitLoaded()
        let storeAlive = storeAlivePayloads890(.folders)
        var knownCfg: [String: FSyncSourceCfg890] = [:]
        for payload in storeAlive.values {
            if let v = decode890(payload, as: FSyncFolderValue952.self) {
                knownCfg[v.srcKey] = sanitizedCfg890(v.cfg)
            }
        }
        let sources = SourceStore.shared.sources.filter { $0.kind != .local }
        let (keyById, ambiguous) = collectKeys890(sources: sources,
                                                  knownCfg: knownCfg)
        var current: [String: FSyncFolderValue952] = [:]
        for store in MusicStore.stores {
            for f in store.folders {
                guard let srcKey = keyById[f.sourceId],
                      let src = SourceStore.shared.source(f.sourceId)
                else { continue }
                var nf = f
                nf.id = zeroID890
                nf.sourceId = zeroID890
                nf.scannedAt = nil      // 各机扫描时间不同，进切片翻 counter
                nf.stamps = nil         // 增量戳是本机扫描状态，不同步
                nf.dir = f.dir.map { sanitizeRemote890($0) }
                nf.title = f.dir.map { $0.name } ?? ""
                let dirId = nf.dir?.id ?? "__root__"
                let k = folderKey952(lib: "music", srcKey: srcKey,
                                     dirId: dirId, kind: f.k.rawValue)
                current[k] = FSyncFolderValue952(
                    srcKey: srcKey, cfg: cfg890(src), lib: "music", music: nf)
            }
        }
        for f in ReadingStore.shared.folders {
            guard let srcKey = keyById[f.sourceId],
                  let src = SourceStore.shared.source(f.sourceId)
            else { continue }
            var nf = f
            nf.sourceId = zeroID890
            nf.sourceName = src.name
            nf.dir = f.dir.map { sanitizeRemote890($0) }
            let dirId = nf.dir?.id ?? "__root__"
            let k = folderKey952(lib: "reading", srcKey: srcKey,
                                 dirId: dirId, kind: f.kind.rawValue)
            current[k] = FSyncFolderValue952(
                srcKey: srcKey, cfg: cfg890(src), lib: "reading", read: nf)
        }
        var out: [String: String] = [:]
        for (k, v) in current {
            if let payload = payload890(v) { out[k] = payload }
        }
        // 保活携带：没落地过的、源不在本机/撞键的 verbatim 带回；
        // 落地过 + 源在本机 + 本机消失 + store 仍是上次落地版才真删
        let applied = appliedKeys890(.folders)
        var lastApplied = lastApplied890(.folders)
        let localSrcKeys = Set(keyById.values).union(ambiguous)
        for (k, payload) in storeAlive where out[k] == nil {
            if keyContainsSecret890(k) { continue }
            guard applied.contains(k),
                  let v = decode890(payload, as: FSyncFolderValue952.self),
                  localSrcKeys.contains(v.srcKey),
                  !ambiguous.contains(v.srcKey)
            else { out[k] = payload; continue }
            if let appliedFp = parseLastApplied890(lastApplied[k])?.fp,
               appliedFp != fingerprintOf890(payload) {
                out[k] = payload   // 别台改过，携带等 apply 落地新版
            }
        }
        saveAppliedKeys890(.folders, applied.union(current.keys))
        for (k, payload) in out where current[k] != nil {
            lastApplied[k] = fingerprintOf890(payload)
        }
        lastApplied = lastApplied.filter {
            storeAlive[$0.key] != nil || out[$0.key] != nil
        }
        saveLastApplied890(.folders, lastApplied)
        return out
    }

    static func applyFolders952(_ map: [String: String?]) async {
        guard SourceStore.shared.restored else { return }
        await MusicStore.shared.waitLoaded()
        await MusicStore.books.waitLoaded()
        guard !applyUnchanged890(.folders, map) else { return }
        let (alive, tombstones) = splitApply890(
            map, as: FSyncFolderValue952.self)
        var knownCfg: [String: FSyncSourceCfg890] = [:]
        for v in alive.values { knownCfg[v.srcKey] = sanitizedCfg890(v.cfg) }
        let alias = aliasMap890(knownAlive: knownCfg)
        let appliedBefore = appliedKeys890(.folders)
        var lastApplied = lastApplied890(.folders)
        var landed: Set<String> = []
        var pendingByKey: [String: FSyncPendingSource952] = [:]

        // 本机现状存在集（删除守卫：落地过、本机消失、store 没变
        // = 本机真删，不加回，collect 打墓碑传播）
        func present952(_ v: FSyncFolderValue952, _ src: MediaSource) -> Bool {
            if v.lib == "music", let mf = v.music {
                return MusicStore.allFolders.contains {
                    $0.sourceId == src.id && $0.k == mf.k
                        && ($0.dir?.id == mf.dir?.id
                            || $0.dir.map { sanitizeRemote890($0).id }
                                == mf.dir?.id)
                }
            }
            if v.lib == "reading", let rf = v.read {
                return ReadingStore.shared.folders.contains {
                    $0.sourceId == src.id && $0.kind == rf.kind
                        && ($0.dir?.id == rf.dir?.id
                            || $0.dir.map { sanitizeRemote890($0).id }
                                == rf.dir?.id)
                }
            }
            return false
        }

        // 先墓碑真删，再落地存活（同文件夹换类型时旧删新加不打架）
        for k in tombstones {
            lastApplied[k] = nil
            let parts = k.split(separator: "\u{1}",
                                omittingEmptySubsequences: false)
                .map(String.init)
            guard parts.count >= 4 else { continue }
            let srcKey = parts[1]
            guard let src = match890(key: srcKey, cfg: knownCfg[srcKey],
                                     alias: alias)
            else { continue }
            let dirId = parts[2] == "__root__" ? nil : parts[2]
            if parts[0] == "music" {
                let hits = MusicStore.allFolders.filter {
                    $0.sourceId == src.id && $0.k.rawValue == parts[3]
                        && ($0.dir?.id == dirId
                            || $0.dir.map { sanitizeRemote890($0).id }
                                == dirId)
                }
                for f in hits { MusicStore.store(for: f).removeFolder(f) }
            } else if parts[0] == "reading" {
                let hits = ReadingStore.shared.folders.filter {
                    $0.sourceId == src.id && $0.kind.rawValue == parts[3]
                        && ($0.dir?.id == dirId
                            || $0.dir.map { sanitizeRemote890($0).id }
                                == dirId)
                }
                for f in hits { ReadingStore.shared.remove(f) }
            }
        }

        for (k, v) in alive {
            guard let src = match890(key: v.srcKey, cfg: v.cfg, alias: alias)
            else {
                var rec = pendingByKey[v.srcKey]
                    ?? FSyncPendingSource952(srcKey: v.srcKey,
                                             cfg: sanitizedCfg890(v.cfg),
                                             count: 0)
                rec.count += 1
                pendingByKey[v.srcKey] = rec
                continue
            }
            landed.insert(k)
            // 本机真删守卫：落地过、本机没了、store 还是上次落地版
            if appliedBefore.contains(k), !present952(v, src),
               let appliedFp = parseLastApplied890(lastApplied[k])?.fp,
               let payload = map[k].flatMap({ $0 }),
               appliedFp == fingerprintOf890(payload) {
                continue
            }
            if present952(v, src) {
                lastApplied[k] = map[k].flatMap({ $0 })
                    .map { fingerprintOf890($0) }
                continue
            }
            // 新文件夹落地：走现有添加（频道互斥 + 自动扫描）
            if v.lib == "music", let mf = v.music {
                _ = MusicStore.store(forKind: mf.k)
                    .addFolder(source: src, dir: mf.dir, kind: mf.k)
            } else if v.lib == "reading", let rf = v.read {
                _ = ReadingStore.shared.add(source: src, dir: rf.dir,
                                            kind: rf.kind)
            }
            lastApplied[k] = map[k].flatMap({ $0 })
                .map { fingerprintOf890($0) }
        }
        recordPending952(Array(pendingByKey.values), fromLibrary: false)
        saveLastApplied890(.folders, lastApplied)
        saveAppliedKeys890(.folders,
                           appliedBefore.union(landed).subtracting(tombstones))
    }
}
