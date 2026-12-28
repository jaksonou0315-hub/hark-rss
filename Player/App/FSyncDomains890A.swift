import Foundation
import Combine

// MARK: - 890 FolderSync 域适配器 A：favorites / live / preferences
// collect 返回活条目全集 [稳定ID: payload JSON]，apply 收全集 [稳定ID: payload?]
// （nil=墓碑）回写业务表。895 自查全修后的语义：
// - 基线 baseline（fsync890A.known.<域>，id→payload，""=已知墓碑）：上次与
//   store 对齐的本地状态。本地偏离基线 = 未收集改动，观察器即时打 dirty
//   时间戳并防抖导出（preferences/FavoriteManager 等桥接无触发的域也覆盖）；
//   apply 不回滚未收集改动：双边都偏离基线时按 dirty 时刻 vs store 条目
//   updatedAt 决胜，新者胜，不再一律本地胜、也不再被旧远端值覆盖。
// - 整类清空可传播：空表防护只防未加载（live loaded820）/未初始化
//   （基线与落地集都没有该条目时 carry 不墓碑）；已落地条目整类删光照常
//   打墓碑，apply 也不复活。注册 allowEmptyClear，整域删光同样传播。
// - 顺序独立条目：order|track/album/artist/playlist、subOrder、recentOrder
//   单独承载顺序，条目本身 order 恒 0/nil。重排只 bump 顺序条目，不再
//   重编号全部条目压过别台墓碑。旧 payload 的 order 仍作兜底排序读。
// - live 交叉键不含首线路 URL：fav/recent 键 = 订阅url|tvgID|名，线路
//   变化不再换键。旧键（尾段为 URL）在 collect/apply 时迁移：新键已存在
//   或频道在场则旧键墓碑清理，频道未刷新时 carry 待对齐。
// - 单条解码失败逐条跳过：apply 跳过该条保本地，collect 原样 carry store
//   payload，不整域停摆、不给未来版本条目打墓碑/覆盖。
// - 墓碑时间守卫：本地改动/重加时刻（dirty）晚于墓碑 updatedAt 才复活，
//   早于墓碑的本地旧值不顶回；删除时刻早于远端新值的，远端胜。
// - 落地集 applied（fsync890A.applied.<域>）沿用：区分「别台新加」与
//   「本机刚删」，基线缺失的旧数据靠它兜底。待对齐键存
//   fsync890A.liveFavKeys/liveRecentKeys（新交叉键格式）。

// MARK: - 值结构

struct FSyncFavValue890A: Codable, Equatable {
    var order: Int
    var playlist: MusicPlaylist? = nil     // 仅歌单条目带
    var ids: [String]? = nil               // 仅 order|* 顺序条目带（稳定ID序）
}

struct FSyncLiveValue890A: Codable, Equatable {
    var sub: LiveSubscription816? = nil    // 订阅条目带（id 已归一化，应用时按 url 对齐）
    var order: Int? = nil                  // 旧版最近观看顺序（只读兜底，新版走 recentOrder）
    var ids: [String]? = nil               // subOrder/recentOrder 顺序条目带
}

struct FSyncPrefValue890A: Codable, Equatable {
    var bool: Bool? = nil
    var int: Int? = nil
    var double: Double? = nil
    var string: String? = nil
}

// MARK: - 通用辅助

private func encode890A<T: Encodable>(_ v: T) -> String? {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]   // 确定性编码，桥接 diff 不误 bump
    guard let data = try? encoder.encode(v) else { return nil }
    return String(decoding: data, as: UTF8.self)
}

private func decode890A<T: Decodable>(_ type: T.Type, _ payload: String) -> T? {
    try? JSONDecoder().decode(type, from: Data(payload.utf8))
}

/// store 现有条目全集（含墓碑与条目时间）；读失败返回 nil，collect 据此放弃本轮不删
@MainActor
private func knownItems890A(_ bridge: FSyncBridge890,
                            _ domain: FSyncDomain890) -> [String: FSyncItem890]? {
    guard let items = try? bridge.engine.store.allItems890(domain: domain.rawValue)
    else { return nil }
    var out: [String: FSyncItem890] = [:]
    for item in items { out[item.id] = item }
    return out
}

private func loadApplied890A(_ domain: FSyncDomain890) -> Set<String> {
    Set(UserDefaults.standard.stringArray(forKey: "fsync890A.applied." + domain.rawValue) ?? [])
}

private func saveApplied890A(_ domain: FSyncDomain890, _ applied: Set<String>) {
    UserDefaults.standard.set(Array(applied).sorted(),
                              forKey: "fsync890A.applied." + domain.rawValue)
}

// MARK: 基线 / dirty（895）

private let fsyncBaselineError890A = "同步基线保存失败，已暂停本轮同步以免误删"
private let fsyncPutError890A = "同步写入未落地，已自动重试"

private func loadJSONMap890A<T: Decodable>(_ key: String) -> [String: T] {
    guard let data = UserDefaults.standard.data(forKey: key),
          let map = try? JSONDecoder().decode([String: T].self, from: data)
    else { return [:] }
    return map
}

private func loadBaseline890A(_ domain: FSyncDomain890) -> [String: String] {
    loadJSONMap890A("fsync890A.known." + domain.rawValue)
}

private func loadBaselineAt890A(_ domain: FSyncDomain890) -> [String: Double] {
    loadJSONMap890A("fsync890A.knownAt." + domain.rawValue)
}

private func loadDirty890A(_ domain: FSyncDomain890) -> [String: Double] {
    loadJSONMap890A("fsync890A.dirty." + domain.rawValue)
}

/// 基线保存失败必须报错并让调用方放弃本轮：基线没存下还发布，
/// 下一轮会把已发布状态误判成未收集改动/删除。
@MainActor
private func saveBaseline890A(_ domain: FSyncDomain890,
                              _ baseline: [String: String],
                              _ at: [String: Double]) -> Bool {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(baseline),
          let atData = try? encoder.encode(at) else {
        FSyncBridge890.shared.engine.errorMessage = fsyncBaselineError890A
        return false
    }
    UserDefaults.standard.set(data, forKey: "fsync890A.known." + domain.rawValue)
    UserDefaults.standard.set(atData, forKey: "fsync890A.knownAt." + domain.rawValue)
    if FSyncBridge890.shared.engine.errorMessage == fsyncBaselineError890A {
        FSyncBridge890.shared.engine.errorMessage = nil
    }
    return true
}

private func saveDirty890A(_ domain: FSyncDomain890,
                           _ dirty: [String: Double],
                           _ values: [String: String]) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    if let data = try? encoder.encode(dirty) {
        UserDefaults.standard.set(data, forKey: "fsync890A.dirty." + domain.rawValue)
    }
    if let data = try? encoder.encode(values) {
        UserDefaults.standard.set(data, forKey: "fsync890A.dirtyVal." + domain.rawValue)
    }
}

/// 本地偏离基线的条目打 dirty 时刻（值再变则刷新时刻，删除以 "" 记值）。
/// 基线为空 = 本域从未同步过，本地现状不算未收集改动（首次并集合并），不打戳。
@MainActor
@discardableResult
private func stampDirty890A(_ domain: FSyncDomain890,
                            local: [String: String],
                            exclude: Set<String> = []) -> [String: Double] {
    let baseline = loadBaseline890A(domain)
    var dirty = loadDirty890A(domain)
    var values: [String: String] = loadJSONMap890A("fsync890A.dirtyVal." + domain.rawValue)
    guard !baseline.isEmpty else {
        if !dirty.isEmpty { dirty = [:]; values = [:]; saveDirty890A(domain, dirty, values) }
        return dirty
    }
    let now = Date().timeIntervalSince1970
    var ids = Set(local.keys).union(baseline.keys)
    ids.subtract(exclude)
    for id in ids {
        let mine = local[id]
        let known = baseline[id].flatMap { $0.isEmpty ? nil : $0 }
        if mine == known {
            dirty[id] = nil
            values[id] = nil
        } else if values[id] != (mine ?? "") || dirty[id] == nil {
            dirty[id] = now
            values[id] = mine ?? ""
        }
    }
    saveDirty890A(domain, dirty, values)
    return dirty
}

private func clearDirty890A(_ domain: FSyncDomain890, _ ids: Set<String>) {
    guard !ids.isEmpty else { return }
    var dirty = loadDirty890A(domain)
    var values: [String: String] = loadJSONMap890A("fsync890A.dirtyVal." + domain.rawValue)
    for id in ids { dirty[id] = nil; values[id] = nil }
    saveDirty890A(domain, dirty, values)
}

// MARK: collect 解析（本地 + store + 基线 → 发布全集）

/// carry：表示不了/未知/解不开/未落地的 store 条目原样带回不墓碑，基线不推进。
/// forceOmit：旧格式孤儿键等必须墓碑清理的条目。failed：本地编码失败的条目，
/// store 有则 carry、没有则缺席，绝不因编码失败打墓碑。
/// 返回 nil = 基线保存失败，整轮放弃不删。
@MainActor
private func resolveCollect890A(_ domain: FSyncDomain890,
                                local: [String: String],
                                known: [String: FSyncItem890],
                                carry: Set<String>,
                                forceOmit: Set<String> = [],
                                failed: Set<String> = [],
                                excludeDirty: Set<String> = []) -> [String: String]? {
    let baseline = loadBaseline890A(domain)
    var baselineAt = loadBaselineAt890A(domain)
    let dirty = stampDirty890A(domain, local: local,
                               exclude: failed.union(excludeDirty))
    var result: [String: String] = [:]
    var published: Set<String> = []      // 本轮以本地值发布/以删除发布，基线推进
    var preferStore: Set<String> = []    // 远端更新，carry store 等 apply，基线不推进
    var putFailed = false
    func baselineAlive(_ id: String) -> String? {
        baseline[id].flatMap { $0.isEmpty ? nil : $0 }
    }
    for (id, item) in known {
        guard let payload = item.payload else { continue }   // store 墓碑下方处理
        if forceOmit.contains(id) {
            published.insert(id)   // 孤儿清理：缺席即墓碑，基线推进为已知墓碑
            continue
        }
        if carry.contains(id) || failed.contains(id) {
            result[id] = payload
            continue
        }
        if let mine = local[id] {
            if mine == baselineAlive(id), payload != mine {
                // 本地没改而 store 不同：远端新值还没 apply，carry 不覆盖；
                // 若 store 条目比基线推进时刻还旧，说明上轮 put 没落地，报错重试发布
                if let at = baselineAt[id], item.counter < Int64(at * 1000) - 1000 {
                    result[id] = mine
                    published.insert(id)
                    putFailed = true
                } else {
                    result[id] = payload
                    preferStore.insert(id)
                }
            } else if mine != baselineAlive(id), payload != baselineAlive(id),
                      payload != mine, let d = dirty[id], d <= item.updatedAt {
                // 双边都改且远端更新：carry 远端，apply 回写本地
                result[id] = payload
                preferStore.insert(id)
            } else {
                result[id] = mine
                published.insert(id)
            }
        } else if baselineAlive(id) != nil {
            // 本地真删除（含整类删光）：远端在删除之后又有新值才 carry 等 apply，
            // 否则缺席打墓碑
            if payload != baselineAlive(id), let d = dirty[id], d <= item.updatedAt {
                result[id] = payload
                preferStore.insert(id)
            } else {
                published.insert(id)
            }
        } else {
            result[id] = payload   // 还没在本机落地过，carry 不误删别台
        }
    }
    for (id, mine) in local where result[id] == nil {
        if failed.contains(id) { continue }
        if let item = known[id], item.payload == nil {
            // store 已是墓碑：本地就是基线旧值（删除还没 apply）不复活；
            // 本地在墓碑之后重加/改过（dirty 更新）才重新发布；
            // 从未同步过的本地条目按首次并集发布
            if mine == baselineAlive(id) { continue }
            if baseline[id] == nil {
                result[id] = mine
                published.insert(id)
            } else if let d = dirty[id], d > item.updatedAt {
                result[id] = mine
                published.insert(id)
            }
            continue
        }
        result[id] = mine
        published.insert(id)
    }
    for (id, item) in known where item.payload == nil && local[id] == nil
        && !carry.contains(id) {
        published.insert(id)   // 墓碑与本地已对齐，推进基线清 dirty
    }
    if putFailed {
        FSyncBridge890.shared.engine.errorMessage = fsyncPutError890A
    } else if FSyncBridge890.shared.engine.errorMessage == fsyncPutError890A {
        FSyncBridge890.shared.engine.errorMessage = nil
    }
    var next = baseline
    let now = Date().timeIntervalSince1970
    for id in published {
        next[id] = result[id] ?? ""
        baselineAt[id] = now
    }
    guard saveBaseline890A(domain, next, baselineAt) else { return nil }
    clearDirty890A(domain, published)
    // 落地集：本轮以本地值发布的算落地；已墓碑/已消失的旧键剪掉；
    // carry/preferStore 的保持原样（还没落地）
    var applied = loadApplied890A(domain).intersection(Set(result.keys))
    for id in published where result[id] != nil { applied.insert(id) }
    saveApplied890A(domain, applied)
    return result
}

// MARK: apply 决胜（未收集本地改动不回滚，双边都改按新旧）

private struct FSyncDecision890A {
    var effective: [String: String?] = [:]
    var localWins: Set<String> = []   // 本地更新，apply 跳过远端，collect 随后发布
    var carry: Set<String> = []       // 未知/解不开/编码失败，保本地，基线不推进
}

@MainActor
private func decideApply890A(_ domain: FSyncDomain890,
                             map: [String: String?],
                             local: [String: String],
                             carry: Set<String>,
                             failed: Set<String> = [],
                             excludeDirty: Set<String> = []) -> FSyncDecision890A {
    let baseline = loadBaseline890A(domain)
    let dirty = stampDirty890A(domain, local: local,
                               exclude: failed.union(excludeDirty))
    let known = knownItems890A(FSyncBridge890.shared, domain) ?? [:]
    var decision = FSyncDecision890A()
    for (id, remote) in map {
        if carry.contains(id) || failed.contains(id) {
            decision.carry.insert(id)
            if let mine = local[id] { decision.effective[id] = mine }
            continue
        }
        let knownBaseline = baseline[id] != nil
        let baselineAlive = baseline[id].flatMap { $0.isEmpty ? nil : $0 }
        let mine = local[id]
        if mine == baselineAlive {
            decision.effective.updateValue(remote, forKey: id)
        } else if remote == baselineAlive {
            if knownBaseline, !(remote == nil && dirty[id] != nil
                && (known[id]?.updatedAt ?? 0) > dirty[id]!) {
                // 远端没变、本地有未收集改动（含删除）：保本地，等 collect 发布。
                // 例外：远端是比本地重加更新的墓碑（别台又删了一次），墓碑胜。
                decision.effective.updateValue(mine, forKey: id)
                decision.localWins.insert(id)
            } else {
                // 从未同步过：墓碑照常应用，本地旧值不复活已删条目
                decision.effective.updateValue(remote, forKey: id)
            }
        } else if mine == remote {
            decision.effective.updateValue(remote, forKey: id)
        } else {
            // 双边都改：dirty 时刻 vs store 条目时刻，新者胜；
            // 无 dirty 戳（首次合并/改动发生在观察器启动前）远端胜
            let remoteAt = known[id]?.updatedAt ?? 0
            if let d = dirty[id], d > remoteAt {
                decision.effective.updateValue(mine, forKey: id)
                decision.localWins.insert(id)
            } else {
                decision.effective.updateValue(remote, forKey: id)
            }
        }
    }
    return decision
}

/// apply 后推进基线：只推进真应用远端的条目；本地胜/carry 的保留旧基线，
/// 下轮 collect 发布本地/继续 carry。本地胜时立即安排导出，不等下一轮触发。
@MainActor
private func finalizeApply890A(_ domain: FSyncDomain890,
                               map: [String: String?],
                               decision: FSyncDecision890A) {
    var baseline = loadBaseline890A(domain)
    var baselineAt = loadBaselineAt890A(domain)
    let now = Date().timeIntervalSince1970
    var appliedIDs: Set<String> = []
    for (id, remote) in map
    where !decision.localWins.contains(id) && !decision.carry.contains(id) {
        baseline[id] = remote ?? ""
        baselineAt[id] = now
        appliedIDs.insert(id)
    }
    _ = saveBaseline890A(domain, baseline, baselineAt)
    clearDirty890A(domain, appliedIDs)
    if !decision.localWins.isEmpty {
        scheduleScan890A()
    }
}

/// applied 集按决胜结果修正：本地胜/carry 条目保持 apply 前的落地状态，
/// 不被远端墓碑移出、也不因远端活条目误记落地。
private func restoreApplied890A(_ domain: FSyncDomain890,
                                before: Set<String>,
                                next: inout Set<String>,
                                decision: FSyncDecision890A) {
    for id in decision.localWins.union(decision.carry) {
        if before.contains(id) { next.insert(id) } else { next.remove(id) }
    }
}

// MARK: - 跨设备身份映射（本机源 UUID ↔ 网盘身份串；
// 无身份的源 Emby/Jellyfin/分享链接只存本机，不进同步文件）

@MainActor
private func identityMaps890A() -> (toId: [String: String], toLocal: [String: UUID]) {
    var toId: [String: String] = [:]
    var toLocal: [String: UUID] = [:]
    for s in SourceStore.shared.sources {
        guard let i = SyncDrive.identity(s) else { continue }
        toId[s.id.uuidString] = i
        if toLocal[i] == nil { toLocal[i] = s.id }
    }
    return (toId, toLocal)
}

private func outKey890A(_ k: String, _ m: [String: String]) -> String? {
    guard k.count > 37, k[k.index(k.startIndex, offsetBy: 36)] == ":",
          UUID(uuidString: String(k.prefix(36))) != nil else { return k }
    guard let i = m[String(k.prefix(36))] else { return nil }
    return i + "|" + k.dropFirst(37)
}

private func musicOut890A(_ k: String, _ m: [String: String]) -> String? {
    guard let o = outKey890A(k, m), o != k else { return nil }
    return o
}

private func inKey890A(_ k: String, _ m: [String: UUID]) -> String? {
    guard let bar = k.firstIndex(of: "|"),
          k.hasPrefix("115:") || k.hasPrefix("dav:") || k.hasPrefix("smb:") || k.hasPrefix("cloud:")
    else { return k }
    var cut = k.endIndex
    while let r = k[..<cut].lastIndex(of: "|"), r >= bar {
        if let u = m[String(k[..<r])] { return u.uuidString + ":" + k[k.index(after: r)...] }
        cut = r
    }
    return nil
}

// MARK: - 域 favorites：收藏与歌单
// 稳定ID：mark.fav|<影视id>、mark.list|<影视id>、mark.watched|<身份串|余下或原id>、
// track|<身份串|余下>、album|<专辑id>、artist|<歌手id>、playlist|<歌单既有UUID>，
// 顺序条目 order|track/album/artist/playlist（ids 为稳定ID序）。

private let favPrefixes890A = ["mark.fav|", "mark.list|", "mark.watched|",
                               "track|", "album|", "artist|", "playlist|", "order|"]

private func favDecodable890A(_ k: String, _ payload: String) -> Bool {
    guard favPrefixes890A.contains(where: { k.hasPrefix($0) }) else { return false }
    guard let v = decode890A(FSyncFavValue890A.self, payload) else { return false }
    if k.hasPrefix("playlist|") { return v.playlist != nil }
    if k.hasPrefix("order|") { return v.ids != nil }
    return true
}

/// 本地现状 → payload 全集。条目 order 恒 0，顺序只进 order|* 条目，
/// 重排/增删不再重编号全部条目。单条编码失败只记 failed，不整域放弃。
@MainActor
private func favoritesLocal890A(_ known: [String: FSyncItem890])
    -> (local: [String: String], failed: Set<String>, injected: Set<String>,
        maps: (toId: [String: String], toLocal: [String: UUID])) {
    let maps = identityMaps890A()
    let marks = ItemMarks.shared
    let music = MusicUserData.shared
    let favMgr = FavoriteManager.shared
    var values: [String: FSyncFavValue890A] = [:]
    for id in marks.favorites { values["mark.fav|" + id] = FSyncFavValue890A(order: 0) }
    for id in marks.watchlist { values["mark.list|" + id] = FSyncFavValue890A(order: 0) }
    for id in marks.watched {
        if let ok = outKey890A(id, maps.toId) {
            values["mark.watched|" + ok] = FSyncFavValue890A(order: 0)
        }
    }
    var trackIDs: [String] = []
    for id in music.favorites {
        if let ok = musicOut890A(id, maps.toId) {
            values["track|" + ok] = FSyncFavValue890A(order: 0)
            trackIDs.append("track|" + ok)
        }
    }
    var albumIDs: [String] = []
    for id in favMgr.favoriteAlbumOrder {
        values["album|" + id] = FSyncFavValue890A(order: 0)
        albumIDs.append("album|" + id)
    }
    var artistIDs: [String] = []
    for id in favMgr.favoriteArtistOrder {
        values["artist|" + id] = FSyncFavValue890A(order: 0)
        artistIDs.append("artist|" + id)
    }
    var playlistIDs: [String] = []
    var injected: Set<String> = []
    for p in music.playlists {
        var synced = p
        synced.tracks = p.tracks.compactMap { musicOut890A($0, maps.toId) }
        // 歌单里本机没加网盘的曲目不在本地 tracks 里，把 known 歌单里
        // 表示不了的曲目带回，避免整单重打时间把别台曲目冲掉
        if let payload = known["playlist|" + p.id.uuidString]?.payload,
           let kv = decode890A(FSyncFavValue890A.self, payload),
           let knownPlaylist = kv.playlist {
            for t in knownPlaylist.tracks
            where inKey890A(t, maps.toLocal) == nil && !synced.tracks.contains(t) {
                synced.tracks.append(t)
                injected.insert("playlist|" + p.id.uuidString)
            }
        }
        values["playlist|" + p.id.uuidString] =
            FSyncFavValue890A(order: 0, playlist: synced)
        playlistIDs.append("playlist|" + p.id.uuidString)
    }
    // 顺序条目只在该类有条目时发布；整类删光时顺序条目一并缺席打墓碑
    if !trackIDs.isEmpty {
        values["order|track"] = FSyncFavValue890A(order: 0, ids: trackIDs)
    }
    if !albumIDs.isEmpty {
        values["order|album"] = FSyncFavValue890A(order: 0, ids: albumIDs)
    }
    if !artistIDs.isEmpty {
        values["order|artist"] = FSyncFavValue890A(order: 0, ids: artistIDs)
    }
    if !playlistIDs.isEmpty {
        values["order|playlist"] = FSyncFavValue890A(order: 0, ids: playlistIDs)
    }
    var local: [String: String] = [:]
    var failed: Set<String> = []
    for (k, v) in values {
        if let s = encode890A(v) { local[k] = s } else { failed.insert(k) }
    }
    return (local, failed, injected, maps)
}

@MainActor
private func collectFavorites890A(_ bridge: FSyncBridge890) -> [String: String]? {
    guard let known = knownItems890A(bridge, .favorites) else { return nil }
    let snap = favoritesLocal890A(known)
    let baseline = loadBaseline890A(.favorites)
    let applied = loadApplied890A(.favorites)
    var carry: Set<String> = []
    for (k, item) in known {
        guard let payload = item.payload else { continue }
        if !favDecodable890A(k, payload) {
            carry.insert(k)   // 未知前缀/未来版本解不开：原样 carry，不墓碑不覆盖
        } else if k.hasPrefix("track|"),
                  inKey890A(String(k.dropFirst(6)), snap.maps.toLocal) == nil {
            carry.insert(k)   // 本机没加这个网盘，表示不了
        } else if k.hasPrefix("mark.watched|"),
                  inKey890A(String(k.dropFirst(13)), snap.maps.toLocal) == nil {
            carry.insert(k)
        } else if !applied.contains(k), baseline[k] == nil {
            carry.insert(k)   // 从未在本机落地（未初始化），不墓碑
        }
    }
    // 941 音乐收藏/歌单存档曾损坏：本地缺席可能是抢救不全而非真删除，
    // 缺席条目一律 carry 不打墓碑，防删除传播到别台；本地有的照常发布
    if MusicUserData.shared.damaged941 || FavoriteManager.shared.damaged941 {
        for (k, item) in known where item.payload != nil && snap.local[k] == nil {
            carry.insert(k)
        }
    }
    return resolveCollect890A(.favorites, local: snap.local, known: known,
                              carry: carry, failed: snap.failed,
                              excludeDirty: snap.injected)
}

@MainActor
private func applyFavorites890A(_ map: [String: String?]) {
    let known = knownItems890A(FSyncBridge890.shared, .favorites) ?? [:]
    let snap = favoritesLocal890A(known)
    var carry: Set<String> = []
    for (k, entry) in map {
        guard let payload = entry else { continue }
        if !favDecodable890A(k, payload) { carry.insert(k) }
    }
    let decision = decideApply890A(.favorites, map: map, local: snap.local,
                                   carry: carry, failed: snap.failed,
                                   excludeDirty: snap.injected)
    let effective = decision.effective
    let baseline = loadBaseline890A(.favorites)
    let maps = snap.maps
    let marks = ItemMarks.shared
    let music = MusicUserData.shared
    let favMgr = FavoriteManager.shared
    let appliedBefore = loadApplied890A(.favorites)

    // 单条解码失败逐条跳过保本地（carry 已替换为本地值），不整域停摆
    var alive: [String: FSyncFavValue890A] = [:]
    for (k, payload) in effective {
        guard let payload, favPrefixes890A.contains(where: { k.hasPrefix($0) }),
              let v = decode890A(FSyncFavValue890A.self, payload) else { continue }
        if k.hasPrefix("playlist|"), v.playlist == nil { continue }
        alive[k] = v
    }
    // 顺序条目 → 各类排序下标；没有顺序条目时退回旧 payload 的 order
    var orderIndex: [String: [String: Int]] = [:]
    for (k, v) in alive where k.hasPrefix("order|") {
        var index: [String: Int] = [:]
        for (i, id) in (v.ids ?? []).enumerated() where index[id] == nil { index[id] = i }
        orderIndex[String(k.dropFirst(6))] = index
    }

    let localMarkFav = Set(marks.favorites.map { "mark.fav|" + $0 })
    let localMarkList = Set(marks.watchlist.map { "mark.list|" + $0 })
    var localWatched: Set<String> = []
    for id in marks.watched {
        if let ok = outKey890A(id, maps.toId) { localWatched.insert("mark.watched|" + ok) }
    }
    var localTracks: Set<String> = []
    for id in music.favorites {
        if let ok = musicOut890A(id, maps.toId) { localTracks.insert("track|" + ok) }
    }
    let localAlbums = Set(favMgr.favoriteAlbumOrder.map { "album|" + $0 })
    let localArtists = Set(favMgr.favoriteArtistOrder.map { "artist|" + $0 })
    let localPlaylists = Set(music.playlists.map { "playlist|" + $0.id.uuidString })

    // 已落地、本地已删、合并结果仍活且基线缺失（旧数据兜底）：不复活，
    // 下一轮 collect 打墓碑。基线在场时删除/复活已由决胜层按新旧定好，
    // 整类删光也不再被空表防护复活。
    func aliveList(_ prefix: String, orderClass: String?,
                   localKeys: Set<String>) -> [(String, String, FSyncFavValue890A)] {
        var rows: [(String, String, FSyncFavValue890A)] = []
        for (k, v) in alive where k.hasPrefix(prefix) {
            let pendingDelete = appliedBefore.contains(k) && !localKeys.contains(k)
                && baseline[k] == nil
            if pendingDelete { continue }
            rows.append((k, String(k.dropFirst(prefix.count)), v))
        }
        let index = orderClass.flatMap { orderIndex[$0] } ?? [:]
        rows.sort {
            let a = index[$0.0] ?? Int.max
            let b = index[$1.0] ?? Int.max
            if a != b { return a < b }
            if $0.2.order != $1.2.order { return $0.2.order < $1.2.order }
            return $0.0 < $1.0
        }
        return rows
    }

    marks.syncing = true
    var newMarkFav = Set(aliveList("mark.fav|", orderClass: nil,
                                   localKeys: localMarkFav).map { $0.1 })
    for id in marks.favorites where effective["mark.fav|" + id] == nil {
        newMarkFav.insert(id)   // 本地未发布，首次并集保留
    }
    marks.favorites = newMarkFav
    var newMarkList = Set(aliveList("mark.list|", orderClass: nil,
                                    localKeys: localMarkList).map { $0.1 })
    for id in marks.watchlist where effective["mark.list|" + id] == nil {
        newMarkList.insert(id)
    }
    marks.watchlist = newMarkList
    var watched: Set<String> = []
    for row in aliveList("mark.watched|", orderClass: nil, localKeys: localWatched) {
        if let lk = inKey890A(row.1, maps.toLocal) { watched.insert(lk) }
    }
    for id in marks.watched {
        if let ok = outKey890A(id, maps.toId) {
            if effective["mark.watched|" + ok] == nil { watched.insert(id) }
        } else {
            watched.insert(id)   // 本机无身份源的已看只存本机
        }
    }
    marks.watched = watched
    marks.syncing = false

    var tracks: [String] = []
    for row in aliveList("track|", orderClass: "track", localKeys: localTracks) {
        if let lk = inKey890A(row.1, maps.toLocal), !tracks.contains(lk) {
            tracks.append(lk)
        }
    }
    for id in music.favorites {
        let keep: Bool
        if let ok = musicOut890A(id, maps.toId) {
            keep = effective["track|" + ok] == nil
        } else {
            keep = true   // 本机独有曲目（无身份源）保留
        }
        if keep && !tracks.contains(id) { tracks.append(id) }
    }
    var playlists: [MusicPlaylist] = []
    for row in aliveList("playlist|", orderClass: "playlist",
                         localKeys: localPlaylists) {
        guard var p = row.2.playlist else { continue }
        var localOnly: [String] = []
        if let mine = music.playlists.first(where: { $0.id == p.id }) {
            localOnly = mine.tracks.filter { musicOut890A($0, maps.toId) == nil }
        }
        var mapped = p.tracks.compactMap { inKey890A($0, maps.toLocal) }
        for t in localOnly where !mapped.contains(t) { mapped.append(t) }
        p.tracks = mapped
        playlists.append(p)
    }
    for p in music.playlists where effective["playlist|" + p.id.uuidString] == nil {
        playlists.append(p)   // 本地未发布歌单并集保留
    }
    music.applySync874(favorites: tracks, playlists: playlists)

    var albums = aliveList("album|", orderClass: "album",
                           localKeys: localAlbums).map { $0.1 }
    for id in favMgr.favoriteAlbumOrder where effective["album|" + id] == nil {
        if !albums.contains(id) { albums.append(id) }
    }
    var artists = aliveList("artist|", orderClass: "artist",
                            localKeys: localArtists).map { $0.1 }
    for id in favMgr.favoriteArtistOrder where effective["artist|" + id] == nil {
        if !artists.contains(id) { artists.append(id) }
    }
    favMgr.applySync874(albums: albums, artists: artists)

    var next = appliedBefore
    for (k, payload) in effective where payload == nil { next.remove(k) }
    let landedClasses: [(String, String?, Set<String>)] = [
        ("mark.fav|", nil, localMarkFav),
        ("mark.list|", nil, localMarkList),
        ("mark.watched|", nil, localWatched),
        ("track|", "track", localTracks),
        ("album|", "album", localAlbums),
        ("artist|", "artist", localArtists),
        ("playlist|", "playlist", localPlaylists),
    ]
    for (prefix, orderClass, localKeys) in landedClasses {
        for row in aliveList(prefix, orderClass: orderClass, localKeys: localKeys) {
            if prefix == "track|" || prefix == "mark.watched|" {
                if inKey890A(row.1, maps.toLocal) == nil { continue }
            }
            next.insert(row.0)
        }
    }
    for k in alive.keys where k.hasPrefix("order|") { next.insert(k) }
    restoreApplied890A(.favorites, before: appliedBefore, next: &next,
                       decision: decision)
    saveApplied890A(.favorites, next)
    finalizeApply890A(.favorites, map: map, decision: decision)
}

// MARK: - 域 live：直播源与订阅
// 稳定ID：sub|<订阅url>、fav|<订阅url>|<tvgID>|<名>、recent|<同 fav 交叉键>、
// subOrder / recentOrder 顺序条目。交叉键不含首线路 URL，线路变化不换键。
// 订阅 UUID 各机不同不进 ID，值里 id 归一化零 UUID。
// 源 URL 可能含账号密码，明文进用户自己的 iCloud 文件夹（设置页小字已提示）。

@MainActor
private func liveCrossKey890A(_ subURL: String, _ ch: LiveChannel816) -> String {
    "\(subURL)|\(ch.tvgID)|\(ch.name)"
}

/// 旧版交叉键尾段是首线路 URL：尾段像 URL 时剥掉得到新键，否则不是旧键。
private func liveMigratedCross890A(_ cross: String) -> String? {
    guard let bar = cross.lastIndex(of: "|") else { return nil }
    let tail = String(cross[cross.index(after: bar)...])
    let urlLike = tail.contains("://") || tail.hasPrefix("udp:")
        || tail.hasPrefix("rtp:") || tail.hasPrefix("rtsp:")
    guard urlLike else { return nil }
    return String(cross[..<bar])
}

private func liveDecodable890A(_ k: String, _ payload: String) -> Bool {
    guard k == "subOrder" || k == "recentOrder" || k.hasPrefix("sub|")
        || k.hasPrefix("fav|") || k.hasPrefix("recent|") else { return false }
    guard let v = decode890A(FSyncLiveValue890A.self, payload) else { return false }
    if k.hasPrefix("sub|") { return v.sub != nil }
    if k == "subOrder" || k == "recentOrder" { return v.ids != nil }
    return true
}

private struct FSyncLiveSnap890A {
    var local: [String: String] = [:]
    var failed: Set<String> = []
    var subURLByID: [UUID: String] = [:]
    var channelCross: Set<String> = []
    var localFavCross: Set<String> = []
    var localRecentCross: [String] = []
    var localSubURLs: [String] = []
}

/// 本地现状 → payload 全集。订阅顺序进 subOrder、最近顺序进 recentOrder，
/// 条目本身不带 order，重排/观看只 bump 顺序条目与新增条目。
@MainActor
private func liveLocal890A() -> FSyncLiveSnap890A {
    let store = LiveTVStore816.shared
    var snap = FSyncLiveSnap890A()
    var values: [String: FSyncLiveValue890A] = [:]
    for s in store.subscriptions {
        var synced = s
        synced.id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
        synced.updatedAt = nil    // 刷新时间/错误是本机状态，进同步会误复活别台删掉的源
        synced.lastError = nil
        values["sub|" + s.url] = FSyncLiveValue890A(sub: synced)
        snap.localSubURLs.append(s.url)
        if snap.subURLByID[s.id] == nil { snap.subURLByID[s.id] = s.url }
    }
    for ch in store.channels {
        if let subURL = snap.subURLByID[ch.subID] {
            snap.channelCross.insert(liveCrossKey890A(subURL, ch))
        }
    }
    for id in store.favorites {
        guard let ch = store.channel(id), let subURL = snap.subURLByID[ch.subID]
        else { continue }
        let cross = liveCrossKey890A(subURL, ch)
        values["fav|" + cross] = FSyncLiveValue890A()
        snap.localFavCross.insert(cross)
    }
    var recentIDs: [String] = []
    for id in store.recents {
        guard let ch = store.channel(id), let subURL = snap.subURLByID[ch.subID]
        else { continue }
        let cross = liveCrossKey890A(subURL, ch)
        if values["recent|" + cross] == nil {
            values["recent|" + cross] = FSyncLiveValue890A()
            recentIDs.append("recent|" + cross)
            snap.localRecentCross.append(cross)
        }
    }
    if !snap.localSubURLs.isEmpty {
        values["subOrder"] = FSyncLiveValue890A(ids: snap.localSubURLs)
    }
    if !recentIDs.isEmpty {
        values["recentOrder"] = FSyncLiveValue890A(ids: recentIDs)
    }
    for (k, v) in values {
        if let s = encode890A(v) { snap.local[k] = s } else { snap.failed.insert(k) }
    }
    return snap
}

@MainActor
private func collectLive890A(_ bridge: FSyncBridge890) -> [String: String]? {
    let store = LiveTVStore816.shared
    // 频道缓存还没解码完：收藏/最近对不上号，整轮无法收集，跳过不删（未加载防护）
    guard store.loaded820 else { return nil }
    guard let known = knownItems890A(bridge, .live) else { return nil }
    let snap = liveLocal890A()
    let baseline = loadBaseline890A(.live)
    let applied = loadApplied890A(.live)
    var carry: Set<String> = []
    var forceOmit: Set<String> = []
    for (k, item) in known {
        guard let payload = item.payload else { continue }
        if !liveDecodable890A(k, payload) {
            carry.insert(k)
            continue
        }
        if k.hasPrefix("fav|") || k.hasPrefix("recent|") {
            let prefix = k.hasPrefix("fav|") ? "fav|" : "recent|"
            let cross = String(k.dropFirst(prefix.count))
            // 旧键迁移：新键已在本地/store、或频道在场（真取消/重复）→ 旧键
            // 墓碑清理；频道还没刷新出来且订阅还在 → carry 待对齐，不误墓碑
            if !snap.channelCross.contains(cross),
               let migrated = liveMigratedCross890A(cross) {
                let newKey = prefix + migrated
                if snap.local[newKey] != nil || known[newKey] != nil
                    || snap.channelCross.contains(migrated) {
                    forceOmit.insert(k)
                } else if store.channels.isEmpty
                    || snap.localSubURLs.contains(where: { migrated.hasPrefix($0 + "|") }) {
                    carry.insert(k)
                } else {
                    forceOmit.insert(k)   // 订阅已删，孤儿旧键清理
                }
                continue
            }
            // 频道还没刷新出来/订阅不在本机但曾落地：订阅还在或频道表为空时
            // carry 待对齐；频道在而本地没有 = 真取消（含整类清空），照常墓碑
            if !snap.channelCross.contains(cross), snap.local[k] == nil,
               baseline[k] != nil || applied.contains(k) {
                if store.channels.isEmpty
                    || snap.localSubURLs.contains(where: { cross.hasPrefix($0 + "|") }) {
                    carry.insert(k)
                    continue
                }
            }
        }
        if !applied.contains(k), baseline[k] == nil, snap.local[k] == nil {
            carry.insert(k)   // 从未落地（未初始化/待对齐），不墓碑
        }
    }
    return resolveCollect890A(.live, local: snap.local, known: known,
                              carry: carry, forceOmit: forceOmit,
                              failed: snap.failed)
}

@MainActor
private func applyLive890A(_ map: [String: String?]) {
    let store = LiveTVStore816.shared
    let snap = liveLocal890A()
    // 旧键迁移：新键不在合并结果里时旧键按新键应用；新键已存在（含墓碑）
    // 则旧键忽略，防已删收藏被旧键复活
    var migratedMap: [String: String?] = [:]
    for (k, entry) in map {
        if k.hasPrefix("fav|") || k.hasPrefix("recent|") {
            let prefix = k.hasPrefix("fav|") ? "fav|" : "recent|"
            let cross = String(k.dropFirst(prefix.count))
            if !snap.channelCross.contains(cross),
               let migrated = liveMigratedCross890A(cross) {
                let newKey = prefix + migrated
                if map[newKey] == nil, migratedMap[newKey] == nil {
                    migratedMap[newKey] = entry
                }
                continue
            }
        }
        migratedMap[k] = entry
    }
    var carry: Set<String> = []
    for (k, entry) in migratedMap {
        guard let payload = entry else { continue }
        if !liveDecodable890A(k, payload) { carry.insert(k) }
    }
    let decision = decideApply890A(.live, map: migratedMap, local: snap.local,
                                   carry: carry, failed: snap.failed)
    let effective = decision.effective
    let baseline = loadBaseline890A(.live)
    let appliedBefore = loadApplied890A(.live)
    let d = UserDefaults.standard

    var alive: [String: FSyncLiveValue890A] = [:]
    for (k, payload) in effective {
        guard let payload, liveDecodable890A(k, payload),
              let v = decode890A(FSyncLiveValue890A.self, payload) else { continue }
        alive[k] = v
    }
    let localSubURLSet = Set(snap.localSubURLs)
    // 已落地、本地已删、合并结果仍活且基线缺失（旧数据兜底）不复活；
    // 基线在场时由决胜层按删除/远端新旧定，整表删光也不复活
    func pendingDelete(_ key: String, localPresent: Bool) -> Bool {
        appliedBefore.contains(key) && !localPresent && baseline[key] == nil
    }

    // 订阅：subOrder 定序（订阅排序同步），本地未发布订阅按本地序跟在后面，
    // 顺序条目没覆盖的新订阅按 url 排序追加；applySync874 按 url 对齐保留本机 id
    var subsByURL: [String: LiveSubscription816] = [:]
    for s in store.subscriptions {
        let key = "sub|" + s.url
        if effective[key] == nil {
            subsByURL[s.url] = s
        } else if let synced = alive[key]?.sub {
            subsByURL[s.url] = synced
        }
    }
    for (k, v) in alive where k.hasPrefix("sub|") {
        let url = String(k.dropFirst(4))
        if subsByURL[url] == nil, let synced = v.sub,
           !pendingDelete(k, localPresent: localSubURLSet.contains(url)) {
            subsByURL[url] = synced
        }
    }
    var subs: [LiveSubscription816] = []
    var placed: Set<String> = []
    for url in alive["subOrder"]?.ids ?? [] {
        if let s = subsByURL[url], !placed.contains(url) {
            subs.append(s)
            placed.insert(url)
        }
    }
    for s in store.subscriptions where subsByURL[s.url] != nil && !placed.contains(s.url) {
        subs.append(subsByURL[s.url]!)
        placed.insert(s.url)
    }
    for url in subsByURL.keys.sorted() where !placed.contains(url) {
        subs.append(subsByURL[url]!)
        placed.insert(url)
    }

    var favKeys: [String] = []
    for (k, _) in alive where k.hasPrefix("fav|") {
        let cross = String(k.dropFirst(4))
        if !pendingDelete(k, localPresent: snap.localFavCross.contains(cross)) {
            favKeys.append(cross)
        }
    }
    favKeys.sort()
    for cross in snap.localFavCross.sorted() where effective["fav|" + cross] == nil {
        if !favKeys.contains(cross) { favKeys.append(cross) }
    }

    var recentRows: [(String, Int, Int)] = []   // cross, recentOrder 下标, 旧 order
    var recentIndex: [String: Int] = [:]
    for (i, id) in (alive["recentOrder"]?.ids ?? []).enumerated()
    where recentIndex[id] == nil {
        recentIndex[id] = i
    }
    for (k, v) in alive where k.hasPrefix("recent|") {
        let cross = String(k.dropFirst(7))
        if !pendingDelete(k, localPresent: snap.localRecentCross.contains(cross)) {
            recentRows.append((cross, recentIndex[k] ?? Int.max, v.order ?? 999))
        }
    }
    recentRows.sort {
        if $0.1 != $1.1 { return $0.1 < $1.1 }
        if $0.2 != $1.2 { return $0.2 < $1.2 }
        return $0.0 < $1.0
    }
    var recentKeys = recentRows.map { $0.0 }
    for cross in snap.localRecentCross where effective["recent|" + cross] == nil {
        if !recentKeys.contains(cross) { recentKeys.append(cross) }
    }

    // 收藏/最近先存待对齐键（新交叉键）：频道还没刷新出来时下轮再对，不丢
    d.set(favKeys, forKey: "fsync890A.liveFavKeys")
    d.set(recentKeys, forKey: "fsync890A.liveRecentKeys")
    // store.applySync874 仍按旧交叉键（带首线路）对齐频道，这里展开成
    // 当前频道的旧键再传；频道未到的键原样传，store 对不上也不误删本地
    func expandedKeys890A(_ crosses: [String]) -> [String] {
        var oldByCross: [String: String] = [:]
        for ch in store.channels {
            guard let subURL = snap.subURLByID[ch.subID] else { continue }
            let cross = liveCrossKey890A(subURL, ch)
            if oldByCross[cross] == nil {
                oldByCross[cross] = "\(cross)|\(ch.urls.first ?? "")"
            }
        }
        return crosses.map { oldByCross[$0] ?? $0 }
    }
    store.applySync874(subscriptions: subs,
                       favoriteKeys874: expandedKeys890A(favKeys),
                       recentKeys874: expandedKeys890A(recentKeys))

    var next = appliedBefore
    for (k, payload) in effective where payload == nil { next.remove(k) }
    for (k, _) in alive {
        if k.hasPrefix("sub|") {
            let url = String(k.dropFirst(4))
            if subsByURL[url] != nil { next.insert(k) }
        } else if k.hasPrefix("fav|") {
            let cross = String(k.dropFirst(4))
            if snap.channelCross.contains(cross),
               !pendingDelete(k, localPresent: snap.localFavCross.contains(cross)) {
                next.insert(k)
            }
        } else if k.hasPrefix("recent|") {
            let cross = String(k.dropFirst(7))
            if snap.channelCross.contains(cross),
               !pendingDelete(k, localPresent: snap.localRecentCross.contains(cross)) {
                next.insert(k)
            }
        } else {
            next.insert(k)   // subOrder/recentOrder
        }
    }
    restoreApplied890A(.live, before: appliedBefore, next: &next, decision: decision)
    saveApplied890A(.live, next)
    finalizeApply890A(.live, map: migratedMap, decision: decision)
}

// MARK: - 域 preferences：设置偏好（白名单，绝不含密码/token/API key/登录凭据）
// 稳定ID = UserDefaults 键本身。

private let prefWhitelist890A: [(key: String, kind: String)] = [
    ("autoFetchMetadata", "bool"), ("autoMatch", "bool"),
    ("av.fill", "int"), ("av.followVideo", "bool"),
    ("av.pip", "bool"), ("av.pipAuto", "bool"), ("av.serverQuality", "int"),
    ("ctl.back", "int"), ("ctl.fwd", "int"), ("ctl.defaultRate", "double"),
    ("ctl.hide", "double"), ("ctl.longPress", "bool"), ("ctl.longRate", "double"),
    ("ctl.followRotation", "bool"), ("ctl.lockGestures", "bool"),
    ("ctl.btnSub", "bool"), ("ctl.btnAudio", "bool"), ("ctl.btnSpeed", "bool"),
    ("ctl.btnSkipMarks", "bool"), ("ctl.seekButtons", "bool"),
    ("ctl.shotButton", "bool"), ("ctl.swipeLevels", "bool"),
    ("ctl.pinch", "bool"), ("ctl.rotateButton", "bool"),
    ("ctl.dtCenter", "string"), ("ctl.dtSides", "string"), ("ctl.longRestore", "string"),
    ("dm.on", "bool"), ("dm.size", "double"), ("dm.opacity", "double"),
    ("dm.area", "double"), ("dm.speed", "double"), ("dm.max", "double"),
    ("dm.mode851", "string"), ("dm.offset901", "double"),   // 904 851 风格/901 时间偏移进同步白名单
    ("dm.outline", "bool"), ("dm.protect", "bool"), ("dm.spacing", "double"),
    ("cruiseSeconds", "int"),
    ("dailyGoal", "int"), ("yearlyGoal", "int"),
    ("book.defaultIntro", "double"), ("book.defaultOutro", "double"),
]

private func prefSnapshot890A() -> String {
    let d = UserDefaults.standard
    return prefWhitelist890A.map { key, _ in
        "\(key)=\(d.object(forKey: key).map { String(describing: $0) } ?? "-")"
    }.joined(separator: ";")
}

private func refreshPrefSnapshot890A() {
    let d = UserDefaults.standard
    let snap = prefSnapshot890A()
    if d.string(forKey: "fsync890A.prefSnapshot") != snap {
        d.set(snap, forKey: "fsync890A.prefSnapshot")
    }
}

@MainActor
private func preferencesLocal890A() -> (local: [String: String], failed: Set<String>) {
    let d = UserDefaults.standard
    var local: [String: String] = [:]
    var failed: Set<String> = []
    for (key, kind) in prefWhitelist890A {
        guard d.object(forKey: key) != nil else { continue }   // 没设过的不推，不拿默认值压别台
        let v: FSyncPrefValue890A
        switch kind {
        case "bool": v = FSyncPrefValue890A(bool: d.bool(forKey: key))
        case "int": v = FSyncPrefValue890A(int: d.integer(forKey: key))
        case "double": v = FSyncPrefValue890A(double: d.double(forKey: key))
        default: v = FSyncPrefValue890A(string: d.string(forKey: key))
        }
        if let s = encode890A(v) { local[key] = s } else { failed.insert(key) }
    }
    return (local, failed)
}

@MainActor
private func collectPreferences890A(_ bridge: FSyncBridge890) -> [String: String]? {
    guard let known = knownItems890A(bridge, .preferences) else { return nil }
    let snap = preferencesLocal890A()
    let whitelistKeys = Set(prefWhitelist890A.map { $0.key })
    let baseline = loadBaseline890A(.preferences)
    let applied = loadApplied890A(.preferences)
    var carry: Set<String> = []
    for (k, item) in known {
        guard let payload = item.payload else { continue }
        if !whitelistKeys.contains(k)
            || decode890A(FSyncPrefValue890A.self, payload) == nil {
            carry.insert(k)   // 未知键/解不开原样 carry
        } else if !applied.contains(k), baseline[k] == nil, snap.local[k] == nil {
            carry.insert(k)   // 从未落地，不墓碑；已落地整类重置照常传播
        }
    }
    let result = resolveCollect890A(.preferences, local: snap.local, known: known,
                                    carry: carry, failed: snap.failed)
    if result != nil { refreshPrefSnapshot890A() }
    return result
}

@MainActor
private func applyPreferences890A(_ map: [String: String?]) {
    let d = UserDefaults.standard
    let snap = preferencesLocal890A()
    let whitelistKeys = Set(prefWhitelist890A.map { $0.key })
    var carry: Set<String> = []
    for (k, entry) in map {
        guard let payload = entry else { continue }
        if !whitelistKeys.contains(k)
            || decode890A(FSyncPrefValue890A.self, payload) == nil {
            carry.insert(k)   // 单条解不开逐条跳过保本地，不整域停摆
        }
    }
    let decision = decideApply890A(.preferences, map: map, local: snap.local,
                                   carry: carry, failed: snap.failed)
    let effective = decision.effective
    let baseline = loadBaseline890A(.preferences)
    let appliedBefore = loadApplied890A(.preferences)
    var landed: Set<String> = []
    for (key, kind) in prefWhitelist890A {
        guard let entry = effective[key] else { continue }   // 合并结果没有=本地未发布，保留
        guard let payload = entry else {
            d.removeObject(forKey: key)   // 墓碑：恢复默认
            continue
        }
        guard let v = decode890A(FSyncPrefValue890A.self, payload) else { continue }
        // 已落地而本地已删且基线缺失（旧数据兜底）：不复活，下一轮 collect
        // 打墓碑。基线在场时决胜层已按新旧定好，整类重置也不复活。
        if appliedBefore.contains(key), d.object(forKey: key) == nil,
           baseline[key] == nil {
            continue
        }
        switch kind {
        case "bool": if let x = v.bool { d.set(x, forKey: key); landed.insert(key) }
        case "int": if let x = v.int { d.set(x, forKey: key); landed.insert(key) }
        case "double": if let x = v.double { d.set(x, forKey: key); landed.insert(key) }
        default: if let x = v.string { d.set(x, forKey: key); landed.insert(key) }
        }
    }
    // 阅读目标内存态跟上（dailyGoal/yearlyGoal 只写 UD 不生效）
    if let v = d.object(forKey: "dailyGoal") as? Int, YUEBridge.stats.dailyGoal != v {
        YUEBridge.stats.dailyGoal = v
    }
    if let v = d.object(forKey: "yearlyGoal") as? Int, YUEBridge.stats.yearlyGoal != v {
        YUEBridge.stats.yearlyGoal = v
    }
    refreshPrefSnapshot890A()
    var next = appliedBefore
    for (k, payload) in effective where payload == nil { next.remove(k) }
    next.formUnion(landed)
    restoreApplied890A(.preferences, before: appliedBefore, next: &next,
                       decision: decision)
    saveApplied890A(.preferences, next)
    finalizeApply890A(.preferences, map: map, decision: decision)
}

// MARK: - 本地变化观察（895 Critical1：无触发域即时标记 dirty 并导出）
// 桥接层触发器没有 preferences（UD 白名单）与 FavoriteManager，本地改动
// 若等下一轮 import 先 apply 会被远端旧值回滚。这里观察各业务表变化，
// 防抖后扫描本地 vs 基线打 dirty 时刻，有未收集改动就立即导出 collect。
// apply 回写触发的观察在扫描时基线已推进、dirty 为空，不会空转导出；
// 本地胜条目 dirty 保留，扫描会导出发布。

@MainActor
private final class FSyncObserve890A {
    static let shared = FSyncObserve890A()
    var started = false
    var cancellables: Set<AnyCancellable> = []
    var scanTask: Task<Void, Never>?
    var prefTask: Task<Void, Never>?
    private init() {}
}

@MainActor
private func scheduleScan890A() {
    let obs = FSyncObserve890A.shared
    obs.scanTask?.cancel()
    obs.scanTask = Task { @MainActor in
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        guard !Task.isCancelled else { return }
        scanDirty890A()
    }
}

@MainActor
private func scanDirty890A() {
    let bridge = FSyncBridge890.shared
    var anyDirty = false
    if bridge.domainEnabled890(.favorites) {
        let known = knownItems890A(bridge, .favorites) ?? [:]
        let snap = favoritesLocal890A(known)
        if !stampDirty890A(.favorites, local: snap.local,
                           exclude: snap.failed.union(snap.injected)).isEmpty {
            anyDirty = true
        }
    }
    if bridge.domainEnabled890(.live), LiveTVStore816.shared.loaded820 {
        let snap = liveLocal890A()
        if !stampDirty890A(.live, local: snap.local,
                           exclude: snap.failed).isEmpty { anyDirty = true }
    }
    if bridge.domainEnabled890(.preferences) {
        let snap = preferencesLocal890A()
        if !stampDirty890A(.preferences, local: snap.local,
                           exclude: snap.failed).isEmpty { anyDirty = true }
    }
    if anyDirty, bridge.engine.isConnected {
        Task { @MainActor in await bridge.engine.exportNow() }
    }
}

@MainActor
private func startObservers890A() {
    let obs = FSyncObserve890A.shared
    guard !obs.started else { return }
    obs.started = true
    if UserDefaults.standard.string(forKey: "fsync890A.prefSnapshot") == nil {
        refreshPrefSnapshot890A()
    }
    let triggers: [AnyPublisher<Void, Never>] = [
        FavoriteManager.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
        ItemMarks.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
        MusicUserData.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
        LiveTVStore816.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
    ]
    for t in triggers {
        t.sink { _ in Task { @MainActor in scheduleScan890A() } }
            .store(in: &obs.cancellables)
    }
    // preferences 在 UD 里没有 objectWillChange：UD 变化后比对白名单指纹，
    // 变了才扫描（apply 回写后指纹已刷新，不误触发）
    NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
        .sink { _ in
            Task { @MainActor in
                let obs = FSyncObserve890A.shared
                obs.prefTask?.cancel()
                obs.prefTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    guard !Task.isCancelled else { return }
                    if UserDefaults.standard.string(forKey: "fsync890A.prefSnapshot")
                        != prefSnapshot890A() {
                        // 先即时打 dirty 戳（决胜用真实改动时刻），再防抖导出
                        let snap = preferencesLocal890A()
                        stampDirty890A(.preferences, local: snap.local,
                                       exclude: snap.failed)
                        scheduleScan890A()
                    }
                }
            }
        }
        .store(in: &obs.cancellables)
}

// MARK: - 注册

@MainActor
func registerFSyncDomains890A(_ bridge: FSyncBridge890) {
    // allowEmptyClear：整域删光可传播，未加载/未初始化由 collect 的
    // nil/carry 防护，不再靠桥接空表防护挡住真清空
    bridge.register890(.favorites, FSyncAdapter890(
        collect: { [weak bridge] in
            guard let bridge else { return nil }
            return await collectFavorites890A(bridge)
        },
        apply: { map in await applyFavorites890A(map) },
        allowEmptyClear: true))
    bridge.register890(.live, FSyncAdapter890(
        collect: { [weak bridge] in
            guard let bridge else { return nil }
            return await collectLive890A(bridge)
        },
        apply: { map in await applyLive890A(map) },
        allowEmptyClear: true))
    bridge.register890(.preferences, FSyncAdapter890(
        collect: { [weak bridge] in
            guard let bridge else { return nil }
            return await collectPreferences890A(bridge)
        },
        apply: { map in await applyPreferences890A(map) },
        allowEmptyClear: true))
    startObservers890A()
}
