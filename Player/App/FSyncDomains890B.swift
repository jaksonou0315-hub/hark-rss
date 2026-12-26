import Foundation
import Combine

// MARK: - 890 FolderSync 域适配器 B：progress / podcastRadio / reading / stats
// 忠实移植 874 核心 syncProgress874 + ICSync875A（progressExtra875/applyProgressExtra875、
// syncPodcastRadio875/applyPodcastRadio875）+ ICSync875B（syncReading875/applyReading875、
// syncStats875/combineStats875）。稳定 ID 与旧一致，值结构复制改 890 后缀。
//
// 与旧引擎的语义对齐方式（新引擎只有 counter LWW + payload 字符串 diff）：
// - 旧 knownEntries（上次已知基线）→ 本文件 UD baseline（fsync890.knownB.<域>，
//   id → payload，"" = 已知墓碑）：collect 时本地 payload == 基线而 store 不同
//   = 本地没改、store 是远端新值，carry store 原样不覆盖；store 有、本地无、
//   基线无 = 还没在本机落地，carry 不打墓碑；基线有、本地无 = 本地真删除，
//   不进 collect 全集由桥接打墓碑。apply 后只把真落地条目推进基线。
// - 旧条目时间（真实事件时间）→ 值里嵌 at（progress 全部、reading 的
//   rprog/yprog/mprog；podcastRadio 的 radiorecent 本就带 at、yfav 带 favAt）：
//   apply 按 at 与本地事件时间比 LWW，collect 时 store 的 at 更新则 carry
//   store 不让旧本地值以新 counter 覆盖。墓碑无 at，用 store 的 updatedAt。
// - progress 清除保留真实清除时间：collect 发 cleared marker 值（ms=0+at），
//   而不是靠条目消失打墓碑——消失墓碑的时间是同步时刻，会误删别台在清除
//   之后、同步之前的新进度（旧 cleared875 墓碑带真实时间，同理）。apply 收到
//   marker 按 at 守卫删除并在本机记下清除，collect 再原样断言，不 churn。
// - stats 禁 LWW：collect 返回 store ∪ 本机账 combine 后的全集（ledger 逐
//   设备 max、读完取最早），apply 只补差额合并。重置用 epoch 代际传播：
//   本地总量倒退检出重置后 epoch+1、旧账作废，别台收到新代际不再把旧
//   总量记回。rday/aday 同步保留上限 400 天、单日上限 86400 秒，剪枝
//   同步清本机账本防乒乓复活（见 stats 段）。
// - 整类清空可传播：空表防护只防未初始化（基线无该条目时 carry 不墓碑）
//   与表示不了/待对齐；已落地条目整类删光照常打墓碑、apply 不复活。
//   注册 allowEmptyClear，整域删光同样传播。
// - 本地变化即时标记：观察各业务表（播客/电台/Yue/有声书设置/进度/统计
//   与 UD 里的漫画收藏等），防抖扫描本地 vs 基线打 dirty 时刻并导出，
//   无触发域的本地改动不再被下一轮 apply 回滚。
// - 双边都改按新旧决胜：progress/reading 进度类按值内 at，其余类按
//   dirty 时刻 vs store 条目 updatedAt，新者胜，不再一律本地胜。
//   墓碑同理守卫：本地改动早于墓碑不复活，删除早于远端新值则远端胜。
// - 顺序独立条目：radiofavOrder/radiorecentOrder 承载收藏/最近顺序，
//   条目本身不带 order，重排只 bump 顺序条目不压别台墓碑。
// - 单条解码/编码失败逐条跳过：apply 跳过保本地，collect 原样 carry
//   store payload，不整域停摆、不给未来版本条目打墓碑。
// 旧 UD 账本键（icsync875.statsMine/statsApplied、yueEditBaseline、
// readingPendingApply）沿用：是本机记账不是同步数据，沿用防统计翻倍/编辑误判。

// MARK: 值结构（复制 874/875 改 890 后缀；at/cleared 为新引擎补的事件时间）

struct FSyncProgValue890: Codable, Equatable {
    var ms: Int
    var total: Int
    var at: Date? = nil        // 真实播放/清除时间（旧条目时间）
    var cleared: Bool? = nil   // true = 清除 marker（ms/total 为 0）
}

struct FSyncPodRadioValue890: Codable, Equatable {
    var show: PodcastShow? = nil      // 播客订阅（已剥 episodes 缓存与本机状态）
    var station: RadioStation? = nil  // 电台自加台（subId=nil 的手动台）
    var sub: RadioSub? = nil          // 电台订阅（只同步 url+name，台本机重拉）
    var order: Int? = nil             // 旧版收藏/最近顺序（只读兜底，新版走顺序条目）
    var at: Date? = nil               // 最近收听时间 / 最近清除水位
    var ids: [String]? = nil          // radiofavOrder/radiorecentOrder 顺序条目带
}

struct FSyncReadingValue890: Codable, Equatable {
    // ReadingStore 进度（at = p.updated，旧条目时间）
    var progChapter: Int? = nil
    var progPage: Int? = nil
    var progPages: Int? = nil
    var progFraction: Double? = nil
    var progPercent: Double? = nil
    var progDirection: String? = nil
    var progChapterFileId: String? = nil
    // Yue 本地书进度（at = lastRead）
    var yueChapter: Int? = nil
    var yueOffset: Double? = nil
    // Yue 收藏（条目存在 = 已收藏；favoritedAt 同时作条目时间）
    var favAt: Date? = nil
    // 手动编辑字段（Yue 书名/作者/简介/出版社）与 reading.titles 改名（只用 title）
    var title: String? = nil
    var author: String? = nil
    var summary: String? = nil
    var publisher: String? = nil
    // 漫画手动覆盖表 / 手动匹配锁定
    var overlay: MYZOverlay? = nil
    var lockedSubject: Int? = nil
    var lockedName: String? = nil
    var lockedNameCN: String? = nil
    var lockedCover: String? = nil
    // 书签 / 高亮（UUID 在键里，值带全量）
    var bookmark: ReadBookmark? = nil
    var yueBookmark: YUEBookmark? = nil
    var highlight: YUEHighlight? = nil
    // 有声书书设置 / 章节书签秒数
    var audioPref: BookPrefs.Book? = nil
    var markSec: Double? = nil
    // 墨与纸本机导入漫画进度（at = lastReadAt）
    var myzChapter: Int? = nil
    var myzPage: Int? = nil
    // 进度类真实事件时间（rprog/yprog/mprog 用，其余类为 nil）
    var at: Date? = nil
}

struct FSyncStatsValue890: Codable, Equatable {
    // 按天秒数的分设备账：deviceID → 该设备累计贡献。合并取逐设备 max 再求和，
    // 同一设备重复同步不重复计数；两台同日各读各的相加，连续天数不断。
    var ledger: [String: Double]? = nil
    var finishedAt: Date? = nil   // 读完记录：并集，取最早日期
    var epoch: Int? = nil         // 重置代际：高代际整账作废低代际
    var resetAt: Date? = nil      // 本代际重置时刻（旧读完记录不复活）
}

typealias FSyncMaps890 = (toId: [String: String], toLocal: [String: UUID])

// MARK: 通用辅助（编码 / store / 基线 / collect 解析）

@MainActor
private let fsyncDefaults890 = UserDefaults.standard

/// payload JSON 必须逐字节稳定（桥接按字符串 diff）：sortedKeys 防字典序漂移
private func fsyncJSON890<T: Encodable>(_ value: T) -> String? {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(value) else { return nil }
    return String(decoding: data, as: UTF8.self)
}

private func fsyncDecode890<T: Decodable>(_ type: T.Type, _ payload: String) -> T? {
    try? JSONDecoder().decode(type, from: Data(payload.utf8))
}

/// 单条编码失败逐条跳过并记 failed：调用方对 failed 条目 carry store
/// 原样，不整域停摆、不因编码失败误打墓碑
private func fsyncEncodeMap890<T: Encodable>(_ values: [String: T])
    -> (map: [String: String], failed: Set<String>) {
    var out: [String: String] = [:]
    var failed: Set<String> = []
    for (id, value) in values {
        if let payload = fsyncJSON890(value) { out[id] = payload }
        else { failed.insert(id) }
    }
    return (out, failed)
}

/// store 现状（旧 known 的角色）；读失败返回 nil，collect 整轮跳过不删
@MainActor
private func fsyncStoreMap890(_ domain: FSyncDomain890) -> [String: FSyncItem890]? {
    guard let items = try? FSyncBridge890.shared.engine.store.allItems890(domain: domain.rawValue)
    else { return nil }
    var out: [String: FSyncItem890] = [:]
    for item in items { out[item.id] = item }
    return out
}

@MainActor
private func fsyncBaseline890(_ domain: FSyncDomain890) -> [String: String] {
    let key = "fsync890.knownB." + domain.rawValue
    guard let data = fsyncDefaults890.data(forKey: key),
          let map = try? JSONDecoder().decode([String: String].self, from: data)
    else { return [:] }
    return map
}

private let fsyncBaselineError890B = "同步基线保存失败，已暂停本轮同步以免误删"
private let fsyncPutError890B = "同步写入未落地，已自动重试"

@MainActor
private func fsyncLoadJSONMap890<T: Decodable>(_ key: String) -> [String: T] {
    guard let data = fsyncDefaults890.data(forKey: key),
          let map = try? JSONDecoder().decode([String: T].self, from: data)
    else { return [:] }
    return map
}

@MainActor
private func fsyncBaselineAt890(_ domain: FSyncDomain890) -> [String: Double] {
    fsyncLoadJSONMap890("fsync890.knownAtB." + domain.rawValue)
}

/// 基线保存失败必须报错：collect 据此放弃本轮，apply 据此明说，
/// 不静默吞掉后下一轮误判删除/改动
@MainActor
@discardableResult
private func fsyncSaveBaseline890(_ domain: FSyncDomain890,
                                  _ baseline: [String: String],
                                  at: [String: Double]? = nil) -> Bool {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(baseline) else {
        FSyncBridge890.shared.engine.errorMessage = fsyncBaselineError890B
        return false
    }
    fsyncDefaults890.set(data, forKey: "fsync890.knownB." + domain.rawValue)
    if let at {
        if let atData = try? encoder.encode(at) {
            fsyncDefaults890.set(atData, forKey: "fsync890.knownAtB." + domain.rawValue)
        } else {
            FSyncBridge890.shared.engine.errorMessage = fsyncBaselineError890B
            return false
        }
    }
    if FSyncBridge890.shared.engine.errorMessage == fsyncBaselineError890B {
        FSyncBridge890.shared.engine.errorMessage = nil
    }
    return true
}

@MainActor
private func fsyncDirty890(_ domain: FSyncDomain890) -> [String: Double] {
    fsyncLoadJSONMap890("fsync890.dirtyB." + domain.rawValue)
}

@MainActor
private func fsyncSaveDirty890(_ domain: FSyncDomain890,
                               _ dirty: [String: Double],
                               _ values: [String: String]) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    if let data = try? encoder.encode(dirty) {
        fsyncDefaults890.set(data, forKey: "fsync890.dirtyB." + domain.rawValue)
    }
    if let data = try? encoder.encode(values) {
        fsyncDefaults890.set(data, forKey: "fsync890.dirtyValB." + domain.rawValue)
    }
}

/// 本地偏离基线的条目打 dirty 时刻（值再变刷新时刻，删除以 "" 记值）。
/// 基线为空 = 本域从未同步，本地现状不算未收集改动，不打戳。
@MainActor
@discardableResult
private func fsyncStampDirty890(_ domain: FSyncDomain890,
                                local: [String: String],
                                exclude: Set<String> = []) -> [String: Double] {
    let baseline = fsyncBaseline890(domain)
    var dirty = fsyncDirty890(domain)
    var values: [String: String] =
        fsyncLoadJSONMap890("fsync890.dirtyValB." + domain.rawValue)
    guard !baseline.isEmpty else {
        if !dirty.isEmpty {
            dirty = [:]; values = [:]
            fsyncSaveDirty890(domain, dirty, values)
        }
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
    fsyncSaveDirty890(domain, dirty, values)
    return dirty
}

@MainActor
private func fsyncClearDirty890(_ domain: FSyncDomain890, _ ids: Set<String>) {
    guard !ids.isEmpty else { return }
    var dirty = fsyncDirty890(domain)
    var values: [String: String] =
        fsyncLoadJSONMap890("fsync890.dirtyValB." + domain.rawValue)
    for id in ids { dirty[id] = nil; values[id] = nil }
    fsyncSaveDirty890(domain, dirty, values)
}

/// collect 全集解析：本地现状 + store 现状 + 基线 → 发布全集，并推进基线。
/// carry：表示不了/待对齐/解不开/编码失败条目，store 原样带回不墓碑
/// （基线不推进，落地前每轮都 carry）。preferStore：事件时间 store 更新，
/// carry store 原样（本地旧值不以新 counter 覆盖；store 是墓碑时不复活）。
/// 双边都改按 dirty 时刻 vs store updatedAt 决胜；整类删光照常传播，
/// 只有基线无该条目（未初始化/未落地）才 carry。基线保存失败返回 nil
/// 整轮放弃并报错；上轮 put 未落地（store 条目比基线时刻旧）报错重试。
@MainActor
private func fsyncResolveCollect890(_ domain: FSyncDomain890,
                                    local: [String: String],
                                    store: [String: FSyncItem890],
                                    carry: Set<String>,
                                    preferStore: Set<String>,
                                    allowEmpty: Bool,
                                    excludeDirty: Set<String> = []) -> [String: String]? {
    let baseline = fsyncBaseline890(domain)
    var baselineAt = fsyncBaselineAt890(domain)
    let dirty = fsyncStampDirty890(domain, local: local,
                                   exclude: carry.union(excludeDirty))
    var result: [String: String] = [:]
    var published: Set<String> = []
    var prefer = preferStore
    var putFailed = false
    func baselineAlive(_ id: String) -> String? {
        baseline[id].flatMap { $0.isEmpty ? nil : $0 }
    }
    for (id, item) in store {
        guard let payload = item.payload else { continue }   // store 墓碑下方处理
        if carry.contains(id) || preferStore.contains(id) {
            result[id] = payload
            continue
        }
        if let mine = local[id] {
            if mine == baselineAlive(id), payload != mine {
                // 本地没改而 store 不同 = 远端新值还没落地，carry 不覆盖；
                // store 条目比基线推进时刻还旧 = 上轮 put 没落地，报错重发
                if let at = baselineAt[id], item.counter < Int64(at * 1000) - 1000 {
                    result[id] = mine
                    published.insert(id)
                    putFailed = true
                } else {
                    result[id] = payload
                    prefer.insert(id)
                }
            } else if mine != baselineAlive(id), payload != baselineAlive(id),
                      payload != mine, let d = dirty[id], d <= item.updatedAt {
                result[id] = payload   // 双边都改且远端更新，carry 等 apply
                prefer.insert(id)
            } else {
                result[id] = mine
                published.insert(id)
            }
        } else if baselineAlive(id) != nil {
            // 本地真删除（含整类删光）：远端在删除之后又有新值才 carry，
            // 否则缺席打墓碑
            if payload != baselineAlive(id), let d = dirty[id], d <= item.updatedAt {
                result[id] = payload
                prefer.insert(id)
            } else {
                published.insert(id)
            }
        } else {
            result[id] = payload   // 还没在本机落地过，carry 不误删别台
        }
    }
    for (id, mine) in local where result[id] == nil {
        if carry.contains(id) { continue }
        if let item = store[id], item.payload == nil {
            // store 已是墓碑：本地就是基线旧值不复活；本地在墓碑之后
            // 重加/改过（dirty 更新）才重新发布；从未同步过的按并集发布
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
    // store 已是墓碑且本地也无：删除已对齐，基线推进并清 dirty，
    // 免得删除戳残留反复触发导出。本地仍有旧值输给墓碑的不推进，
    // 等 apply 删掉本地后由 markApplied 推进。
    for (id, item) in store where item.payload == nil && local[id] == nil
        && !carry.contains(id) {
        published.insert(id)
    }
    let storeAlive = store.values.contains { $0.payload != nil }
    if result.isEmpty, storeAlive, !allowEmpty { return nil }
    if putFailed {
        FSyncBridge890.shared.engine.errorMessage = fsyncPutError890B
    } else if FSyncBridge890.shared.engine.errorMessage == fsyncPutError890B {
        FSyncBridge890.shared.engine.errorMessage = nil
    }
    var next = baseline
    let now = Date().timeIntervalSince1970
    for id in published {
        next[id] = result[id] ?? ""
        baselineAt[id] = now
    }

    guard fsyncSaveBaseline890(domain, next, at: baselineAt) else { return nil }
    fsyncClearDirty890(domain, published)
    return result
}

/// apply 后推进基线：只推进真落地条目，未落地（表示不了/待对齐）保留旧基线，
/// 下轮 collect 继续 carry、apply 继续重试，不被误墓碑。保存失败报错。
@MainActor
private func fsyncMarkApplied890(_ domain: FSyncDomain890,
                                 map: [String: String?],
                                 appliedIDs: Set<String>) {
    var baseline = fsyncBaseline890(domain)
    var baselineAt = fsyncBaselineAt890(domain)
    let now = Date().timeIntervalSince1970
    for id in appliedIDs {
        guard let entry = map[id] else { continue }
        baseline[id] = entry ?? ""
        baselineAt[id] = now
    }
    _ = fsyncSaveBaseline890(domain, baseline, at: baselineAt)
    fsyncClearDirty890(domain, appliedIDs)
}

/// 双边都改且本地更新的条目：apply 跳过保本地，collect 随后发布。
/// 双边都改但远端更新的不跳过，apply 远端值。无 dirty 戳（首次合并/
/// 改动发生在观察器启动前）远端胜。进度类由调用方按 at 决胜，不走这里。
@MainActor
private func fsyncBothChanged890(_ domain: FSyncDomain890,
                                 local: [String: String],
                                 map: [String: String?],
                                 excludeDirty: Set<String> = []) -> Set<String> {
    let baseline = fsyncBaseline890(domain)
    let dirty = fsyncStampDirty890(domain, local: local, exclude: excludeDirty)
    let store = fsyncStoreMap890(domain) ?? [:]
    var out: Set<String> = []
    for (id, entry) in map {
        let known = baseline[id]
        let knownAlive = (known != nil && known != "") ? known : nil
        let mine = local[id]
        let remote = entry
        guard mine != knownAlive, remote != knownAlive, mine != remote else { continue }
        guard known != nil || dirty[id] != nil else { continue }   // 首次合并远端胜
        let remoteAt = store[id]?.updatedAt ?? 0
        if let d = dirty[id], d > remoteAt {
            out.insert(id)
        }
    }
    if !out.isEmpty {
        fsyncScheduleScan890B([domain])   // 本地胜条目尽快导出发布
    }
    return out
}

// MARK: 跨设备身份映射（复制 874：本机源 UUID ↔ 网盘身份串；
// 无身份的源 Emby/Jellyfin/分享链接只存本机，不进同步）

@MainActor
private func fsyncIdentityMaps890() -> FSyncMaps890 {
    var toId: [String: String] = [:], toLocal: [String: UUID] = [:]
    for s in SourceStore.shared.sources {
        guard let i = SyncDrive.identity(s) else { continue }
        toId[s.id.uuidString] = i
        if toLocal[i] == nil { toLocal[i] = s.id }
    }
    return (toId, toLocal)
}

private func fsyncOutKey890(_ k: String, _ m: [String: String]) -> String? {
    guard k.count > 37, k[k.index(k.startIndex, offsetBy: 36)] == ":",
          UUID(uuidString: String(k.prefix(36))) != nil else { return k }
    guard let i = m[String(k.prefix(36))] else { return nil }
    return i + "|" + k.dropFirst(37)
}

private func fsyncInKey890(_ k: String, _ m: [String: UUID]) -> String? {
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

// MARK: - progress 域（874 syncProgress874 + 875A progressExtra875/applyProgressExtra875）
// 键：影视 <网盘身份>|<file id>（无 UUID 前缀的键原样）；有声书
// abook|<网盘身份>|<file id>，本机源伪身份 abook|local|<相对路径>；
// 播客 pod:<feedKey>:<episode guid>。无身份的其它源不进同步。

@MainActor
private func fsyncAbookOutKey890(_ id: String, _ maps: FSyncMaps890) -> String? {
    guard id.count > 37, id[id.index(id.startIndex, offsetBy: 36)] == ":",
          let uuid = UUID(uuidString: String(id.prefix(36))) else { return nil }
    if let identity = maps.toId[uuid.uuidString] {
        return "abook|" + identity + "|" + id.dropFirst(37)
    }
    guard SourceStore.shared.source(uuid)?.kind == .local else { return nil }
    return "abook|local|" + id.dropFirst(37)
}

@MainActor
private func fsyncAbookInKey890(_ key: String, _ maps: FSyncMaps890) -> String? {
    guard key.hasPrefix("abook|") else { return nil }
    let rest = String(key.dropFirst(6))
    if rest.hasPrefix("local|") {
        guard let local = SourceStore.shared.sources.first(where: { $0.kind == .local })
        else { return nil }
        return local.id.uuidString + ":" + rest.dropFirst(6)
    }
    return fsyncInKey890(rest, maps.toLocal)
}

@MainActor
private func fsyncPodOutKey890(_ id: String, _ showsByID: [UUID: PodcastShow]) -> String? {
    guard id.hasPrefix("pod:"), id.count > 41,
          let uuid = UUID(uuidString: String(id.dropFirst(4).prefix(36))),
          let show = showsByID[uuid] else { return nil }
    let guid = id.dropFirst(41)   // "pod:" + 36 位 UUID + ":"
    guard !guid.isEmpty else { return nil }
    return "pod:" + PodcastStore.feedKey(show.feed) + ":" + guid
}

@MainActor
private func fsyncPodInKey890(_ key: String) -> String? {
    guard key.hasPrefix("pod:") else { return nil }
    let rest = String(key.dropFirst(4))
    // feedKey 本身可能含冒号（端口），按已知节目逐个比前缀，取最长的那个
    var best: (show: PodcastShow, guid: String)?
    for show in PodcastStore.shared.shows {
        let prefix = PodcastStore.feedKey(show.feed) + ":"
        guard rest.hasPrefix(prefix) else { continue }
        let guid = String(rest.dropFirst(prefix.count))
        if !guid.isEmpty, guid.count < (best?.guid.count ?? Int.max) {
            best = (show, guid)
        }
    }
    guard let best else { return nil }
    return "pod:" + best.show.id.uuidString + ":" + best.guid
}

/// 本机表示得了的 progress 键（表示不了的 store 条目 collect 时 carry 不墓碑）
@MainActor
private func fsyncProgressRepresentable890(_ key: String, _ maps: FSyncMaps890) -> Bool {
    if key.hasPrefix("abook|") { return fsyncAbookInKey890(key, maps) != nil }
    if key.hasPrefix("pod:") { return fsyncPodInKey890(key) != nil }
    return fsyncInKey890(key, maps.toLocal) != nil
}

/// 本地进度全集：影视 Resume + 有声书/播客 MusicResume，清除发 marker。
/// 同键活条目与清除并存时取 at 更新的（正常不会并存，防御）。
@MainActor
private func fsyncProgressLocal890(_ maps: FSyncMaps890) -> [String: FSyncProgValue890] {
    var current: [String: FSyncProgValue890] = [:]
    func put890(_ key: String, _ value: FSyncProgValue890) {
        if let old = current[key], (old.at ?? .distantPast) > (value.at ?? .distantPast) { return }
        current[key] = value
    }
    func ms890(_ sec: Double) -> Int {   // 防非有限/异常大值 Int 转换溢出
        guard sec.isFinite else { return 0 }
        return Int(min(max(sec, 0), 7 * 86400) * 1000)
    }
    let snap = Resume.snapshot()
    for (k, ms) in snap.ms {
        guard let ok = fsyncOutKey890(k, maps.toId) else { continue }
        if ms > 0 {
            put890(ok, .init(ms: ms, total: snap.totals[k] ?? 0, at: snap.at[k]))
        } else if let at = snap.at[k] {
            put890(ok, .init(ms: 0, total: 0, at: at, cleared: true))
        }
    }
    let books = MusicResume.shared
    for (id, e) in books.items where !MusicResume.isPod(id) {
        guard let key = fsyncAbookOutKey890(id, maps) else { continue }
        put890(key, .init(ms: ms890(e.pos), total: ms890(e.dur), at: e.at))
    }
    for (id, at) in books.cleared875 where !MusicResume.isPod(id) {
        guard let key = fsyncAbookOutKey890(id, maps) else { continue }
        put890(key, .init(ms: 0, total: 0, at: at, cleared: true))
    }
    let showsByID = Dictionary(PodcastStore.shared.shows.map { ($0.id, $0) },
                               uniquingKeysWith: { a, _ in a })
    let pods = MusicResume.podcasts
    for (id, e) in pods.items {
        guard let key = fsyncPodOutKey890(id, showsByID) else { continue }
        put890(key, .init(ms: ms890(e.pos), total: ms890(e.dur), at: e.at))
    }
    for (id, at) in pods.cleared875 {
        guard let key = fsyncPodOutKey890(id, showsByID) else { continue }
        put890(key, .init(ms: 0, total: 0, at: at, cleared: true))
    }
    return current
}

@MainActor
private func fsyncCollectProgress890() async -> [String: String]? {
    guard let store = fsyncStoreMap890(.progress) else { return nil }
    let maps = fsyncIdentityMaps890()
    let localValues = fsyncProgressLocal890(maps)
    let encoded = fsyncEncodeMap890(localValues)
    let local = encoded.map
    var carry: Set<String> = encoded.failed   // 编码失败逐条 carry store，不墓碑
    var preferStore: Set<String> = []
    for (id, item) in store {
        if let payload = item.payload,
           fsyncDecode890(FSyncProgValue890.self, payload) == nil {
            carry.insert(id)   // 未来版本/损坏条目原样 carry，不覆盖不墓碑
            continue
        }
        if item.payload != nil, local[id] == nil,
           !fsyncProgressRepresentable890(id, maps) {
            carry.insert(id)   // 没加这个网盘/没订这个节目/没有本机源，不误墓碑
            continue
        }
        guard let mine = localValues[id] else { continue }
        let myAt = mine.at ?? .distantPast
        if let payload = item.payload {
            let remote = fsyncDecode890(FSyncProgValue890.self, payload)
            let remoteAt = remote?.at ?? Date(timeIntervalSince1970: item.updatedAt)
            if remoteAt > myAt { preferStore.insert(id) }
        } else if Date(timeIntervalSince1970: item.updatedAt) > myAt {
            preferStore.insert(id)   // 墓碑比本地进度新，不复活
        }
    }
    return fsyncResolveCollect890(.progress, local: local, store: store,
                                  carry: carry, preferStore: preferStore,
                                  allowEmpty: true,
                                  excludeDirty: encoded.failed)
}

@MainActor
private func fsyncApplyProgress890(_ map: [String: String?]) async {
    let maps = fsyncIdentityMaps890()
    let store = fsyncStoreMap890(.progress) ?? [:]
    let snap = Resume.snapshot()
    var applied: Set<String> = []
    var filmChanged = false
    typealias Change890 = (id: String, entry: MusicResume.Entry?, at: Date, albumKey: String?)
    var bookChanges: [Change890] = []
    var podChanges: [Change890] = []
    let bookAlbumKeys = Dictionary(MusicStore.books.tracks.map { ($0.id, $0.albumKey) },
                                   uniquingKeysWith: { a, _ in a })
    for (k, entry) in map {
        let storeAt = store[k].map { Date(timeIntervalSince1970: $0.updatedAt) }
        let value = entry.flatMap { fsyncDecode890(FSyncProgValue890.self, $0) }
        if entry != nil, value == nil { continue }   // 解不开不落地，下轮重试
        let at = value?.at ?? storeAt ?? .distantPast
        let cleared = entry == nil || value?.cleared == true
        if k.hasPrefix("abook|") {
            guard let localID = fsyncAbookInKey890(k, maps) else { continue }
            let e: MusicResume.Entry? = cleared ? nil
                : value.map { .init(pos: Double($0.ms) / 1000, dur: Double($0.total) / 1000, at: at) }
            bookChanges.append((localID, e, at, bookAlbumKeys[localID]))
            applied.insert(k)
        } else if k.hasPrefix("pod:") {
            guard let localID = fsyncPodInKey890(k) else { continue }
            var albumKey: String?
            if let uuid = UUID(uuidString: String(localID.dropFirst(4).prefix(36))),
               let show = PodcastStore.shared.show(uuid) {
                // 与 PodcastStore.track 的 legacyAlbumKey 同口径（artist\u{1}album 小写）
                let artist = show.author.isEmpty ? show.title : show.author
                albumKey = (artist + "\u{1}" + show.title).lowercased()
            }
            let e: MusicResume.Entry? = cleared ? nil
                : value.map { .init(pos: Double($0.ms) / 1000, dur: Double($0.total) / 1000, at: at) }
            podChanges.append((localID, e, at, albumKey))
            applied.insert(k)
        } else {
            guard let lk = fsyncInKey890(k, maps.toLocal) else { continue }
            applied.insert(k)
            let localAt = snap.at[lk] ?? .distantPast
            guard at > localAt else { continue }   // 本地更新，collect 发布本地
            if cleared {
                fsyncDefaults890.set(0, forKey: "resume." + lk)
                fsyncDefaults890.removeObject(forKey: "resume.total." + lk)
            } else if let v = value {
                fsyncDefaults890.set(v.ms, forKey: "resume." + lk)
                if v.total > 0 { fsyncDefaults890.set(v.total, forKey: "resume.total." + lk) }
            } else {
                continue
            }
            fsyncDefaults890.set(at, forKey: "resume.at." + lk)
            filmChanged = true
        }
    }
    // MusicResume.applySync875 内有 at LWW 守卫，本机自己的条目回写被挡住
    if !bookChanges.isEmpty { MusicResume.shared.applySync875(bookChanges) }
    if !podChanges.isEmpty { MusicResume.podcasts.applySync875(podChanges) }
    if filmChanged { NotificationCenter.default.post(name: .resumeChanged, object: nil) }
    fsyncMarkApplied890(.progress, map: map, appliedIDs: applied)
}

// MARK: - podcastRadio 域（875A syncPodcastRadio875/applyPodcastRadio875）
// 键：podshow|<feedKey>、radiosub|<normalizedURL>、radiostation|<normalizedURL>、
// radiofav|<normalizedURL>、radiorecent|<normalizedURL>（+ __cleared875__ 清除水位）。
// 退订/删台/删订阅/取消收藏靠条目消失打墓碑；清空最近另有水位条目，
// 首次同步前清的也不会被别台旧记录复活。节目级收藏在 show.favorite 里随订阅走。

/// 本地现状 → 同步值全集。各机本地 UUID/seq 不进同步值：进了的话两边值永远
/// 不等，每轮同步互相重打时间、整条翻来覆去。应用时新条目在本机现生成 id
/// （对齐靠 feedKey/URL）。
@MainActor
private func fsyncPodRadioLocal890() -> [String: FSyncPodRadioValue890] {
    let pod = PodcastStore.shared
    let radio = RadioStore.shared
    var current: [String: FSyncPodRadioValue890] = [:]
    let zeroID890 = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    for s in pod.shows {
        var synced = s
        synced.id = zeroID890
        synced.episodes = []        // 单集缓存不进同步，别台订阅后本机重拉
        synced.checked = nil        // 本机检查状态不进同步（进了会误复活/误报失败）
        synced.failed = nil
        synced.updated = nil        // feed 更新时间随刷新变，进了会整条重打时间压别台用户字段
        synced.via = nil            // 来源/原始链接是各机 provenance，不同写法会让整条每轮翻
        synced.link = nil
        current["podshow|" + PodcastStore.feedKey(s.feed)] = .init(show: synced)
    }
    for sub in radio.subs {
        var synced = sub
        synced.id = zeroID890
        synced.updated = nil
        current["radiosub|" + RadioStore.normalizedURL(sub.url)] = .init(sub: synced)
    }
    for st in radio.stations where st.subId == nil {
        var synced = st
        synced.id = zeroID890
        synced.seq = nil            // 加入顺序各机不同，进了同样每轮翻
        current["radiostation|" + RadioStore.normalizedURL(st.url)] = .init(station: synced)
    }
    let stationByID = Dictionary(radio.stations.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    // 顺序只进 radiofavOrder/radiorecentOrder 条目，条目本身不带 order，
    // 重排只 bump 顺序条目，不重编号全部收藏/最近压别台墓碑
    var favIDs: [String] = []
    for id in radio.favs {
        guard let st = stationByID[id] else { continue }
        let key = "radiofav|" + RadioStore.normalizedURL(st.url)
        if current[key] == nil { favIDs.append(key) }
        current[key] = .init()
    }
    var recentIDs: [String] = []
    for id in radio.recents {
        guard let st = stationByID[id] else { continue }
        let key = "radiorecent|" + RadioStore.normalizedURL(st.url)
        if current[key] == nil { recentIDs.append(key) }
        current[key] = .init(at: radio.recentAt[id.uuidString])
    }
    if !favIDs.isEmpty { current["radiofavOrder"] = .init(ids: favIDs) }
    if !recentIDs.isEmpty { current["radiorecentOrder"] = .init(ids: recentIDs) }
    if let cleared = radio.recentsClearedAt875 {
        current["radiorecent|__cleared875__"] = .init(at: cleared)
    }
    return current
}

@MainActor
private func fsyncCollectPodRadio890() async -> [String: String]? {
    guard let store = fsyncStoreMap890(.podcastRadio) else { return nil }
    let radio = RadioStore.shared
    let clearedKey890 = "radiorecent|__cleared875__"
    var localValues = fsyncPodRadioLocal890()
    // 清除水位（本地与 store 取新）之前的最近记录不发布：别台还没同步到
    // 清除、旧记录后到也不复活（旧合并后墓碑的等价前置）
    let storeMarkerAt = store[clearedKey890]?.payload
        .flatMap { fsyncDecode890(FSyncPodRadioValue890.self, $0)?.at }
    let clearedAt = [radio.recentsClearedAt875, storeMarkerAt].compactMap { $0 }.max()
    if let clearedAt {
        for (k, v) in localValues where k != clearedKey890 && k.hasPrefix("radiorecent|") {
            if let at = v.at, at <= clearedAt { localValues[k] = nil }
        }
    }
    let encoded = fsyncEncodeMap890(localValues)
    let local = encoded.map
    let localStationKeys = Set(radio.stations.map { RadioStore.normalizedURL($0.url) })
    var carry: Set<String> = encoded.failed
    var preferStore: Set<String> = []
    for (id, item) in store where item.payload != nil {
        if let payload = item.payload,
           fsyncDecode890(FSyncPodRadioValue890.self, payload) == nil {
            carry.insert(id)   // 解不开原样 carry，不覆盖不墓碑
            continue
        }
        if id == clearedKey890 {
            // 清除水位只进不退：本地没有或更旧时 carry store 的
            let mine = localValues[id]?.at
            if mine == nil || (storeMarkerAt != nil && storeMarkerAt! > mine!) {
                carry.insert(id)
            }
            continue
        }
        if local[id] == nil {
            // 本机暂时表示不了的已知收藏/最近（台还没随订阅刷新出来）carry，
            // 不然会误打墓碑。台在本地而不在收藏/最近里 = 真取消，照常墓碑。
            if id.hasPrefix("radiofav|"),
               !localStationKeys.contains(String(id.dropFirst(9))) {
                carry.insert(id)
            } else if id.hasPrefix("radiorecent|"),
                      !localStationKeys.contains(String(id.dropFirst(12))) {
                // 水位之前的旧最近不 carry，任其墓碑
                let remoteAt = item.payload
                    .flatMap { fsyncDecode890(FSyncPodRadioValue890.self, $0)?.at }
                if clearedAt == nil || remoteAt == nil || remoteAt! > clearedAt! {
                    carry.insert(id)
                }
            }
            // 播客/电台订阅/自加台整类删光照常墓碑传播；未初始化/未落地
            // 由 resolve 的基线缺失 carry 防护，不再整类空表挡删除
            continue
        }
        // 最近收听按真实时间决胜：store 的更新时 carry，不让旧顺序覆盖
        if id.hasPrefix("radiorecent|"), let mine = localValues[id] {
            let remoteAt = item.payload
                .flatMap { fsyncDecode890(FSyncPodRadioValue890.self, $0)?.at }
            if let remoteAt, remoteAt > (mine.at ?? .distantPast) {
                preferStore.insert(id)
            }
        }
    }
    return fsyncResolveCollect890(.podcastRadio, local: local, store: store,
                                  carry: carry, preferStore: preferStore,
                                  allowEmpty: true,
                                  excludeDirty: encoded.failed)
}

@MainActor
private func fsyncApplyPodRadio890(_ map: [String: String?]) async {
    let pod = PodcastStore.shared
    let radio = RadioStore.shared
    // 整表应用：有效集 = 本地现状 ∪ store 全集，本地独有条目不被首次
    // 导入清掉；双边都改按 dirty 时刻 vs store 时刻决胜，本地更新的
    // 跳过远端、collect 随后发布。解不开的条目逐条跳过保本地不落地。
    let localValues = fsyncPodRadioLocal890()
    let encoded = fsyncEncodeMap890(localValues)
    var bothChanged = fsyncBothChanged890(.podcastRadio, local: encoded.map,
                                          map: map, excludeDirty: encoded.failed)
    bothChanged.remove("radiorecent|__cleared875__")   // 清除水位只进不退，下方取 max
    bothChanged.formUnion(encoded.failed)
    var effective: [String: FSyncPodRadioValue890] = localValues
    var applied: Set<String> = []
    for (k, entry) in map where !bothChanged.contains(k) {
        guard let payload = entry else {
            effective[k] = nil
            applied.insert(k)
            continue
        }
        guard let value = fsyncDecode890(FSyncPodRadioValue890.self, payload) else { continue }
        effective[k] = value
        applied.insert(k)
    }
    func alive890(_ prefix: String) -> [(String, FSyncPodRadioValue890)] {
        effective.compactMap { k, v in
            guard k.hasPrefix(prefix) else { return nil }
            return (String(k.dropFirst(prefix.count)), v)
        }
    }

    // 播客：feedKey 对齐。已有节目保留本机 id/单集缓存/检查状态，只换元信息+用户字段
    // （换 id 会让本地 pod:<id>:<guid> 进度成孤儿）；新节目整条收下，单集随后本机重拉。
    var nextShows: [PodcastShow] = []
    var newShowIDs: [UUID] = []
    for (_, v) in alive890("podshow|") {
        guard let synced = v.show else { continue }
        let key = PodcastStore.feedKey(synced.feed)
        if let mine = pod.shows.first(where: { PodcastStore.feedKey($0.feed) == key }) {
            var m = mine
            m.feed = synced.feed    // 同 feedKey 的写法差异收养胜方，不然整条每轮翻
            m.title = synced.title
            m.author = synced.author
            m.artwork = synced.artwork
            m.summary = synced.summary
            m.genre = synced.genre
            m.website = synced.website
            m.favorite = synced.favorite
            m.category = synced.category
            m.note = synced.note
            m.autoUpdate = synced.autoUpdate
            m.hidden = synced.hidden
            m.appleId = synced.appleId   // via/link 本机 provenance，不覆盖
            m.added = synced.added
            nextShows.append(m)
        } else {
            var s = synced
            s.id = UUID()           // 同步值里的 id 已归一化，本机现生成
            s.episodes = []
            nextShows.append(s)
            newShowIDs.append(s.id)
        }
    }
    // 本地顺序本就是加入时间倒序（add 插队首），同步后按 added 倒序近似还原
    nextShows.sort { ($0.added ?? .distantPast) > ($1.added ?? .distantPast) }

    // 电台订阅：normalizedURL 对齐，保留本机 id/刷新时间；本地顺序优先，
    // 新订阅按 url 排序追加（字典迭代顺序不定会让订阅列表每轮洗牌）
    var nextSubs: [RadioSub] = []
    var newSubIDs: [UUID] = []
    var subByKey: [String: RadioSub] = [:]
    for (_, v) in alive890("radiosub|") {
        if let synced = v.sub {
            subByKey[RadioStore.normalizedURL(synced.url)] = synced
        }
    }
    var placedSubKeys: Set<String> = []
    for mine in radio.subs {
        let key = RadioStore.normalizedURL(mine.url)
        guard let synced = subByKey[key], !placedSubKeys.contains(key) else { continue }
        var m = mine
        m.url = synced.url      // 同 normalizedURL 的写法差异收养胜方
        m.name = synced.name
        nextSubs.append(m)
        placedSubKeys.insert(key)
    }
    for key in subByKey.keys.sorted() where !placedSubKeys.contains(key) {
        var s = subByKey[key]!
        s.id = UUID()
        nextSubs.append(s)
        newSubIDs.append(s.id)
    }

    // 电台台表：从本地表出发增删改，订阅派生台的位置/存续随订阅走。
    // 被删订阅的台：收藏过的脱离订阅保留（同 removeSub 口径），没收藏的跟着删。
    let nextSubIDs = Set(nextSubs.map(\.id))
    let favIDSet = Set(radio.favs)
    var nextStations: [RadioStation] = radio.stations.compactMap { st in
        guard let sid = st.subId, !nextSubIDs.contains(sid) else { return st }
        guard favIDSet.contains(st.id) else { return nil }
        var m = st
        m.subId = nil
        return m
    }
    let localManualSeq = Dictionary(
        radio.stations.filter { $0.subId == nil }
            .map { (RadioStore.normalizedURL($0.url), $0.seq ?? Int.max) },
        uniquingKeysWith: { a, _ in a })
    let aliveManual = alive890("radiostation|").compactMap { $0.1.station }
        .sorted {
            let a = localManualSeq[RadioStore.normalizedURL($0.url)] ?? Int.max
            let b = localManualSeq[RadioStore.normalizedURL($1.url)] ?? Int.max
            if a != b { return a < b }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    let aliveManualKeys = Set(aliveManual.map { RadioStore.normalizedURL($0.url) })
    nextStations.removeAll {
        $0.subId == nil && !aliveManualKeys.contains(RadioStore.normalizedURL($0.url))
    }
    for synced in aliveManual {
        let key = RadioStore.normalizedURL(synced.url)
        if let i = nextStations.firstIndex(where: {
            $0.subId == nil && RadioStore.normalizedURL($0.url) == key
        }) {
            var m = nextStations[i]
            m.url = synced.url      // 同 normalizedURL 的写法差异收养胜方
            m.name = synced.name
            m.logo = synced.logo
            m.group = synced.group
            m.color = synced.color
            nextStations[i] = m   // 保留本机 id/seq
        } else if nextStations.contains(where: { RadioStore.normalizedURL($0.url) == key }) {
            continue   // 本机是订阅派生台，不再叠一份手动台；收藏/最近对齐到它
        } else {
            var s = synced
            s.id = UUID()
            s.subId = nil
            s.seq = (nextStations.compactMap(\.seq).max() ?? -1) + 1
            nextStations.append(s)
        }
    }

    // 收藏/最近：normalizedURL 对齐台表；对不上的不记落地，下轮再对（不丢、不误墓碑）
    func stationID890(_ urlKey: String) -> UUID? {
        nextStations.first { RadioStore.normalizedURL($0.url) == urlKey }?.id
    }
    func orderIndex890(_ entry: String) -> [String: Int] {
        var index: [String: Int] = [:]
        for (i, id) in (effective[entry]?.ids ?? []).enumerated()
        where index[id] == nil { index[id] = i }
        return index
    }
    let favIndex = orderIndex890("radiofavOrder")
    let favPairs = alive890("radiofav|").sorted {
        let a = favIndex["radiofav|" + $0.0] ?? Int.max
        let b = favIndex["radiofav|" + $1.0] ?? Int.max
        if a != b { return a < b }
        if ($0.1.order ?? 999) != ($1.1.order ?? 999) {
            return ($0.1.order ?? 999) < ($1.1.order ?? 999)
        }
        return $0.0 < $1.0
    }
    var nextFavs: [UUID] = []
    for (urlKey, _) in favPairs {
        if let id = stationID890(urlKey) {
            nextFavs.append(id)
        } else {
            applied.remove("radiofav|" + urlKey)
        }
    }
    var clearedAt = radio.recentsClearedAt875
    if let markerAt = effective["radiorecent|__cleared875__"]?.at,
       markerAt > (clearedAt ?? .distantPast) {
        clearedAt = markerAt
    }
    let recentIndex = orderIndex890("radiorecentOrder")
    let recentPairs = alive890("radiorecent|")
        .filter { $0.0 != "__cleared875__" }
        .filter { pair in   // 水位之前的最近不复活
            guard let clearedAt, let at = pair.1.at else { return true }
            return at > clearedAt
        }
        .sorted {
            let a = recentIndex["radiorecent|" + $0.0] ?? Int.max
            let b = recentIndex["radiorecent|" + $1.0] ?? Int.max
            if a != b { return a < b }
            if ($0.1.order ?? 999) != ($1.1.order ?? 999) {
                return ($0.1.order ?? 999) < ($1.1.order ?? 999)
            }
            if ($0.1.at ?? .distantPast) != ($1.1.at ?? .distantPast) {
                return ($0.1.at ?? .distantPast) > ($1.1.at ?? .distantPast)
            }
            return $0.0 < $1.0
        }
    var nextRecents: [UUID] = []
    var nextRecentAt: [String: Date] = [:]
    for (urlKey, v) in recentPairs {
        guard let id = stationID890(urlKey), !nextRecents.contains(id) else {
            if stationID890(urlKey) == nil { applied.remove("radiorecent|" + urlKey) }
            continue
        }
        nextRecents.append(id)
        if let at = v.at { nextRecentAt[id.uuidString] = at }
    }

    pod.applySync875(shows: nextShows)
    radio.applySync875(stations: nextStations, subs: nextSubs, favs: nextFavs,
                       recents: Array(nextRecents.prefix(24)), recentAt: nextRecentAt,
                       recentsClearedAt875: clearedAt)
    fsyncMarkApplied890(.podcastRadio, map: map, appliedIDs: applied)

    // 新订阅本机重拉（播客单集/电台台列表）；失败留空表，用户手动刷新可补
    for id in newShowIDs {
        Task { try? await PodcastStore.shared.refresh(id) }
    }
    for id in newSubIDs {
        Task { _ = try? await RadioStore.shared.refresh(id) }
    }
}

// MARK: - reading 域（875B syncReading875/applyReading875）
// 身份：ReadingStore 书 id 里的本机源 UUID 换成网盘身份串，本机导入书 id
// （i|kind|hash(文件名|大小)）本身跨设备稳定；无身份的源（Emby 等）不进同步。
// Yue 本地书按 sourceKey（文件名|字节数），绝不整文件同步 library.json（内嵌全文），只抽字段。
// 应用不了的条目（书不在本机等）记进 pendingApply，
// 下一轮不拿本地旧状态重新断言，避免把远端墓碑/新值顶回去（复活）。

/// ReadBook id → 同步键。e|c|<源UUID>|<余下> 把 UUID 换身份串并把原位置打 *；
/// i| 本机导入原样加 imp| 前缀；卷 id 的 #文件id 后缀原样保留。无身份源返回 nil。
private func fsyncBookKeyOut890(_ id: String, _ maps: FSyncMaps890) -> String? {
    var base = id
    var suffix = ""
    if let h = id.firstIndex(of: "#") {
        base = String(id[..<h])
        suffix = String(id[h...])
    }
    if base.hasPrefix("i|") { return "imp|" + base + suffix }
    let seg = base.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
    guard seg.count >= 3, seg[0] == "e" || seg[0] == "c", UUID(uuidString: seg[1]) != nil,
          let identity = maps.toId[seg[1]] else { return nil }
    let rest = seg.dropFirst(2).joined(separator: "|")
    return identity + "|" + seg[0] + "|*|" + rest + suffix
}

/// 同步键 → 本机 ReadBook id。身份串本身可能含 |，从最长前缀试起（同 inKey 口径）。
private func fsyncBookKeyIn890(_ key: String, _ maps: FSyncMaps890) -> String? {
    if key.hasPrefix("imp|") { return String(key.dropFirst(4)) }
    var cut = key.endIndex
    while let bar = key[..<cut].lastIndex(of: "|") {
        let head = String(key[..<bar])
        let rest = String(key[key.index(after: bar)...])
        if let local = maps.toLocal[head] {
            let seg = rest.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard seg.count >= 3, seg[0] == "e" || seg[0] == "c", seg[1] == "*" else { return nil }
            return seg[0] + "|" + local.uuidString + "|" + seg.dropFirst(2).joined(separator: "|")
        }
        cut = bar
    }
    return nil
}

/// Yue 书同步键：网盘书按 ReadingStore id 变换，本地书按 sourceKey（文件名|字节数）。
private func fsyncYueKey890(_ b: YUEBook, _ maps: FSyncMaps890) -> String? {
    if let sk = b.sourceKey, sk.hasPrefix("hark|") {
        guard let bk = fsyncBookKeyOut890(String(sk.dropFirst(5)), maps) else { return nil }
        return "ybrg|" + bk
    }
    if let sk = b.sourceKey, !sk.isEmpty { return "yloc|" + sk }
    // 旧本地书没 sourceKey：书名|作者|章数兜底（同文件两台导入通常一致）
    return "yloc|legacy|" + b.title + "|" + b.author + "|" + String(b.chapters.count)
}

/// 有声书书键：多数是 艺人\u{1}专辑名（本身跨设备稳定）；带文件夹 UUID 的换身份串。
private func fsyncAlbumKeyOut890(_ k: String, _ maps: FSyncMaps890) -> String? {
    guard k.count > 37, k[k.index(k.startIndex, offsetBy: 36)] == "\u{1}",
          UUID(uuidString: String(k.prefix(36))) != nil else { return k }
    guard let identity = maps.toId[String(k.prefix(36))] else { return nil }
    return identity + "\u{1}" + String(k.dropFirst(37))
}

private func fsyncAlbumKeyIn890(_ k: String, _ maps: FSyncMaps890) -> String? {
    guard let sep = k.firstIndex(of: "\u{1}") else { return k }
    let head = String(k[..<sep])
    let rest = String(k[k.index(after: sep)...])
    if head.hasPrefix("115:") || head.hasPrefix("dav:") || head.hasPrefix("smb:") || head.hasPrefix("cloud:") {
        guard let local = maps.toLocal[head] else { return nil }
        return local.uuidString + "\u{1}" + rest
    }
    return k
}

private struct FSyncReadingSnap890 {
    var current: [String: FSyncReadingValue890] = [:]
    var yueBooks: [String: YUEBook] = [:]     // yueKey → 书
    var myzLocal: [String: UUID] = [:]        // sourceKey875 → 墨与纸本机书 id
}

private func fsyncEditValue890(_ b: YUEBook) -> FSyncReadingValue890 {
    var v = FSyncReadingValue890()
    v.title = b.title; v.author = b.author
    v.summary = b.summary; v.publisher = b.publisher
    return v
}

/// reading 域快照（本地现状 → current；进度类 at 带真实事件时间）
@MainActor
private func fsyncReadingSnapshot890(_ maps: FSyncMaps890) -> FSyncReadingSnap890 {
    // 桥接书单先重建：同步可能在打开阅读频道之前跑，网盘书不在 library.books 里
    // 会被误判为本地已删、打出墓碑。
    YUEBridge.resync()
    MYZBridge.resync()
    var snap = FSyncReadingSnap890()
    let store = ReadingStore.shared
    let d = fsyncDefaults890

    // 电子书/漫画进度：Reading/progress.json（ReadingStore）为权威源，含系列卷 id
    for (id, p) in store.progress {
        guard let bk = fsyncBookKeyOut890(id, maps) else { continue }
        var v = FSyncReadingValue890()
        v.progChapter = p.chapter; v.progPage = p.page; v.progPages = p.pages
        v.progFraction = p.fraction; v.progPercent = p.percent
        v.progDirection = p.direction; v.progChapterFileId = p.chapterFileId
        v.at = p.updated
        snap.current["rprog|" + bk] = v
    }
    // ReadingStore 书签（UUID 并集+墓碑）
    for (id, marks) in store.bookmarks {
        guard let bk = fsyncBookKeyOut890(id, maps) else { continue }
        for m in marks {
            var v = FSyncReadingValue890(); v.bookmark = m
            snap.current["rbm|" + bk + "|" + m.id.uuidString] = v
        }
    }
    // 改名表 reading.titles（键为书 id 或 书id#文件id）
    let titles = d.dictionary(forKey: "reading.titles") as? [String: String] ?? [:]
    for (id, t) in titles {
        guard let bk = fsyncBookKeyOut890(id, maps) else { continue }
        var v = FSyncReadingValue890(); v.title = t
        snap.current["rtitle|" + bk] = v
    }
    // 漫画收藏 comic.favorites（无时间戳：存在即收藏，取消靠墓碑）
    for id in d.stringArray(forKey: "comic.favorites") ?? [] {
        guard let bk = fsyncBookKeyOut890(id, maps) else { continue }
        snap.current["cfav|" + bk] = FSyncReadingValue890()
    }
    // 漫画隐藏表 myz.hidden（存在即隐藏）
    for id in d.stringArray(forKey: "myz.hidden") ?? [] {
        guard let bk = fsyncBookKeyOut890(id, maps) else { continue }
        snap.current["chidden|" + bk] = FSyncReadingValue890()
    }
    // 漫画手动覆盖表 myz.overlays（只含手动改的字段，自动匹配结果不在里面）
    if let data = d.data(forKey: "myz.overlays"),
       let overlays = try? JSONDecoder().decode([String: MYZOverlay].self, from: data) {
        for (id, o) in overlays where !o.isEmpty {
            guard let bk = fsyncBookKeyOut890(id, maps) else { continue }
            var v = FSyncReadingValue890(); v.overlay = o
            snap.current["covl|" + bk] = v
        }
    }
    // 漫画手动匹配锁定（meta.json 中 locked 的才同步，自动匹配不同步）
    for (id, m) in ReadingMeta.shared.metas where m.locked {
        guard let bk = fsyncBookKeyOut890(id, maps), let subject = m.subject else { continue }
        var v = FSyncReadingValue890()
        v.lockedSubject = subject; v.lockedName = m.name
        v.lockedNameCN = m.nameCN; v.lockedCover = m.cover
        snap.current["clock|" + bk] = v
    }

    // Yue 电子书：只抽进度/收藏/手动编辑字段/书签/高亮，绝不整文件同步
    let yue = YUEBridge.library
    var baseline = d.dictionary(forKey: "icsync875.yueEditBaseline") as? [String: String] ?? [:]
    var baselineDirty = false
    for b in yue.books where !yue.isSample(b) {
        guard let key = fsyncYueKey890(b, maps) else { continue }
        snap.yueBooks[key] = b
        let bridged = b.sourceKey?.hasPrefix("hark|") == true
        if !bridged, let p = yue.progress[b.id], let last = p.lastRead {
            var v = FSyncReadingValue890()
            v.yueChapter = p.chapter; v.yueOffset = p.offset; v.at = last
            snap.current["yprog|" + key] = v
        }
        if b.isFavorite {
            var v = FSyncReadingValue890(); v.favAt = b.favoritedAt
            snap.current["yfav|" + key] = v
        }
        // 手动编辑判定：与首次见到时记下的基线比。自动联网补全只填简介/出版社
        // 且会翻 metadataFetched，这种变化吸收进基线不发布；其余字段变化按手动编辑发布。
        // 基线之前就改过的（开启同步前）识别不出来，属已知降级。
        // 网盘占位书（没打开过、章节为空）字段是占位值，打开解析后会变，不记基线不发布。
        if bridged && b.chapters.isEmpty {
            // 只跳过编辑判定，收藏/书签/高亮照常（见下）
        } else {
            let fields = [b.title, b.author, b.summary ?? "", b.publisher ?? ""]
            let fetched = b.metadataFetched ? "1" : "0"
            if let base = baseline[key] {
                let parts = base.components(separatedBy: "\u{1}")
                if parts.count == 6 {
                    let baseFields = Array(parts[0..<4])
                    let baseFetched = parts[4]
                    let applied = parts[5] == "1"
                    if fields != baseFields {
                        if fetched != baseFetched && fields[0] == baseFields[0] && fields[1] == baseFields[1] {
                            baseline[key] = (fields + [fetched, applied ? "1" : "0"]).joined(separator: "\u{1}")
                            baselineDirty = true
                        } else {
                            snap.current["yedit|" + key] = fsyncEditValue890(b)
                        }
                    } else if applied {
                        // 已应用过远端编辑：条目必须留在 current 里，否则下一轮被墓碑
                        snap.current["yedit|" + key] = fsyncEditValue890(b)
                    }
                }
            } else {
                baseline[key] = (fields + [fetched, "0"]).joined(separator: "\u{1}")
                baselineDirty = true
                // store 里已有远端编辑而本地没改过：不发布本地字段，等应用（pendingApply 兜底）
            }
        }
        for m in yue.bookmarks[b.id] ?? [] {
            var v = FSyncReadingValue890(); v.yueBookmark = m
            snap.current["ybm|" + key + "|" + m.id.uuidString] = v
        }
        for h in yue.highlights[b.id] ?? [] {
            var v = FSyncReadingValue890(); v.highlight = h
            // 不带 at：笔记/颜色编辑后靠值变化发布，createdAt 会让编辑输给旧值
            snap.current["yhl|" + key + "|" + h.id.uuidString] = v
        }
    }
    if baselineDirty { d.set(baseline, forKey: "icsync875.yueEditBaseline") }

    // 墨与纸本机导入漫画：进度+收藏，按 sourceKey875 稳定键
    let myz = MYZBridge.library
    var myzDirty = false
    for i in myz.books.indices where !MYZBridge.isBridged(myz.books[i].id) {
        let b = myz.books[i]
        var key = b.sourceKey875
        if key == nil {
            // 旧数据兜底：书名|解压后字节数|页数，算一次写回，之后改名也不漂
            key = "legacy|" + b.title + "|" + String(b.bytes) + "|" + String(b.pageCount)
            myz.books[i].sourceKey875 = key
            myzDirty = true
        }
        guard let key else { continue }
        snap.myzLocal[key] = b.id
        if let p = b.progress {
            var v = FSyncReadingValue890()
            v.myzChapter = p.chapter; v.myzPage = p.page; v.at = b.lastReadAt
            snap.current["mprog|" + key] = v
        }
        if b.favorite { snap.current["mfav|" + key] = FSyncReadingValue890() }
    }
    if myzDirty { myz.save() }

    // 有声书：books.json 书设置（跳片头尾/归档/隐藏/置顶/标记互移）+ 章节书签
    let prefs = BookPrefs.shared
    for (k, pref) in prefs.books {
        guard let ak = fsyncAlbumKeyOut890(k, maps) else { continue }
        var v = FSyncReadingValue890(); v.audioPref = pref
        snap.current["abook|" + ak] = v
    }
    for (tid, secs) in prefs.marks {
        guard let tk = fsyncOutKey890(tid, maps.toId) else { continue }
        for s in secs {
            var v = FSyncReadingValue890(); v.markSec = s
            snap.current["amark|" + tk + "|" + String(s.bitPattern)] = v
        }
    }
    return snap
}

/// 值比较忽略 at（apply 会把 rprog 的 updated 打成应用时刻，位置没变不算变化）
private func fsyncReadingSame890(_ a: FSyncReadingValue890?,
                                 _ b: FSyncReadingValue890?) -> Bool {
    var x = a, y = b
    x?.at = nil
    y?.at = nil
    return x == y
}

@MainActor
private func fsyncCollectReading890() async -> [String: String]? {
    guard let store = fsyncStoreMap890(.reading) else { return nil }
    let maps = fsyncIdentityMaps890()
    let snap = fsyncReadingSnapshot890(maps)
    var current = snap.current
    // 上一轮没应用成的条目：本地旧状态不重新断言，免得顶掉远端新值/墓碑
    let pendingApply = Set(fsyncDefaults890.stringArray(forKey: "icsync875.readingPendingApply") ?? [])
    for k in pendingApply {
        guard let cur = current[k] else { continue }
        let known = store[k]?.payload.flatMap { fsyncDecode890(FSyncReadingValue890.self, $0) }
        if fsyncReadingSame890(known, cur) { continue }
        current[k] = nil
    }
    let encoded = fsyncEncodeMap890(current)
    let local = encoded.map
    // 待对齐/表示不了/解不开/编码失败的 store 条目 carry 不墓碑；
    // 整类删光照常传播，未初始化由 resolve 基线缺失 carry 防护
    var carry: Set<String> = pendingApply.union(encoded.failed)
    for (k, item) in store where item.payload != nil {
        if let payload = item.payload,
           fsyncDecode890(FSyncReadingValue890.self, payload) == nil {
            carry.insert(k)
            continue
        }
        guard local[k] == nil else { continue }
        guard let bar = k.firstIndex(of: "|") else { continue }
        let kind = String(k[..<bar])
        let rest = String(k[k.index(after: bar)...])
        switch kind {
        case "rprog", "rtitle", "cfav", "chidden", "covl", "clock":
            if fsyncBookKeyIn890(rest, maps) == nil { carry.insert(k) }
        case "rbm":
            if let cut = rest.lastIndex(of: "|"),
               fsyncBookKeyIn890(String(rest[..<cut]), maps) == nil { carry.insert(k) }
        case "yprog", "yfav", "yedit":
            if snap.yueBooks[rest] == nil { carry.insert(k) }
        case "ybm", "yhl":
            if let cut = rest.lastIndex(of: "|"),
               snap.yueBooks[String(rest[..<cut])] == nil { carry.insert(k) }
        case "mprog", "mfav":
            if snap.myzLocal[rest] == nil { carry.insert(k) }
        case "abook":
            if fsyncAlbumKeyIn890(rest, maps) == nil { carry.insert(k) }
        case "amark":
            if let cut = rest.lastIndex(of: "|"),
               fsyncInKey890(String(rest[..<cut]), maps.toLocal) == nil { carry.insert(k) }
        default:
            carry.insert(k)   // 未知类（未来版本）原样 carry，不墓碑
        }
    }
    // 进度类事件时间决胜 + 位置没变 carry store 原样（保原 at，防 apply
    // 重打 updated 后每轮 churn）；yfav 同理保原 favAt
    var preferStore: Set<String> = []
    for (k, item) in store {
        guard let mine = current[k] else { continue }
        let isProg = k.hasPrefix("rprog|") || k.hasPrefix("yprog|") || k.hasPrefix("mprog|")
        if let payload = item.payload {
            guard let remote = fsyncDecode890(FSyncReadingValue890.self, payload) else { continue }
            if isProg {
                if (remote.at ?? .distantPast) > (mine.at ?? .distantPast) {
                    preferStore.insert(k)
                } else if k.hasPrefix("rprog|"), fsyncReadingSame890(remote, mine) {
                    carry.insert(k)
                }
            } else if k.hasPrefix("yfav|"),
                      (remote.favAt ?? .distantPast) >= (mine.favAt ?? .distantPast) {
                carry.insert(k)
            }
        } else if isProg,
                  Date(timeIntervalSince1970: item.updatedAt) > (mine.at ?? .distantPast) {
            preferStore.insert(k)   // 墓碑比本地进度新，不复活
        }
    }
    return fsyncResolveCollect890(.reading, local: local, store: store,
                                  carry: carry, preferStore: preferStore,
                                  allowEmpty: true,
                                  excludeDirty: pendingApply.union(encoded.failed))
}

@MainActor
private func fsyncApplyReading890(_ map: [String: String?]) async {
    let maps = fsyncIdentityMaps890()
    let store = fsyncStoreMap890(.reading) ?? [:]
    let d = fsyncDefaults890
    // 双边都改按新旧决胜，本地更新才跳过（进度类按 at 决胜不跳过；
    // pendingApply 条目必须应用不跳过）
    let snapBefore = fsyncReadingSnapshot890(maps)
    let encoded = fsyncEncodeMap890(snapBefore.current)
    let pendingBefore = Set(d.stringArray(forKey: "icsync875.readingPendingApply") ?? [])
    var skip890 = fsyncBothChanged890(.reading, local: encoded.map, map: map,
                                      excludeDirty: pendingBefore.union(encoded.failed))
    skip890.formUnion(encoded.failed)   // 本地编码失败条目保本地，不被远端覆盖
    skip890 = skip890.filter { k in
        !pendingBefore.contains(k)
            && !k.hasPrefix("rprog|") && !k.hasPrefix("yprog|") && !k.hasPrefix("mprog|")
    }
    var effective: [String: String?] = [:]
    for (k, entry) in map where !skip890.contains(k) { effective[k] = entry }

    let store2 = ReadingStore.shared
    let yue = YUEBridge.library
    let myz = MYZBridge.library
    let yueBooks = snapBefore.yueBooks
    let myzLocal = snapBefore.myzLocal
    var yueDirty = false
    var myzDirty = false
    var comicFavIDs: [String]? = nil

    for (k, entry) in effective {
        guard let bar = k.firstIndex(of: "|") else { continue }
        let kind = String(k[..<bar])
        let rest = String(k[k.index(after: bar)...])
        let deleted = entry == nil
        let v = entry.flatMap { fsyncDecode890(FSyncReadingValue890.self, $0) }
        if entry != nil, v == nil { continue }   // 解不开不落地，下轮重试
        // 条目时间：值里 at（真实事件时间），墓碑用 store 写入时间
        let entryAt = v?.at ?? store[k].map { Date(timeIntervalSince1970: $0.updatedAt) }
            ?? .distantPast
        switch kind {
        case "rprog":
            guard let id = fsyncBookKeyIn890(rest, maps) else { continue }
            let local = store2.prog(id)
            if deleted {
                if let local, entryAt > local.updated { store2.clearProgress(id) }
            } else if let v, local == nil || entryAt > (local?.updated ?? .distantPast) {
                var p = ReadProgress()
                p.chapter = v.progChapter ?? 0; p.page = v.progPage ?? 0
                p.pages = v.progPages ?? 0; p.fraction = v.progFraction ?? 0
                p.percent = v.progPercent ?? 0; p.direction = v.progDirection
                p.chapterFileId = v.progChapterFileId
                // setProgress 会把 updated 打成现在；collect 位置没变时 carry
                // store 原 payload 保原 at，LWW 不受影响，只是继续阅读排序按应用时刻。
                // 书不在本机也先存，扫到即接上。
                store2.setProgress(id, p)
            }
        case "rbm":
            guard let cut = rest.lastIndex(of: "|"),
                  let id = fsyncBookKeyIn890(String(rest[..<cut]), maps),
                  let mid = UUID(uuidString: String(rest[rest.index(after: cut)...])) else { continue }
            if deleted {
                if store2.marks(id).contains(where: { $0.id == mid }) { store2.removeMark(id, mid) }
            } else if let m = v?.bookmark, !store2.marks(id).contains(where: { $0.id == mid }) {
                store2.addMark(id, m)
            }
        case "rtitle":
            guard let id = fsyncBookKeyIn890(rest, maps) else { continue }
            let titles = d.dictionary(forKey: "reading.titles") as? [String: String] ?? [:]
            if deleted {
                // 只能删表项；已显示的改名要等重扫才 revert（removeTitle875 内已注明降级）
                store2.removeTitle875(id)
            } else if let t = v?.title, titles[id] != t {
                store2.rename(id, t)
            }
        case "cfav":
            if comicFavIDs == nil {
                // 无身份源、以及有效集里根本没有该键（未应用/待对齐/双边都改）
                // 的本地收藏保留；只有明确墓碑才删（全量应用不清本地）
                comicFavIDs = (d.stringArray(forKey: "comic.favorites") ?? [])
                    .filter { id in
                        guard let bk = fsyncBookKeyOut890(id, maps) else { return true }
                        return !effective.keys.contains("cfav|" + bk)
                    }
            }
            if !deleted, let id = fsyncBookKeyIn890(rest, maps), comicFavIDs?.contains(id) == false {
                comicFavIDs?.append(id)
            }
        case "chidden", "covl":
            // 隐藏表 / 覆盖表在循环后按有效集全量应用，逐条分支不处理
            continue
        case "clock":
            guard let id = fsyncBookKeyIn890(rest, maps) else { continue }
            let local = ReadingMeta.shared.metas[id]
            if deleted {
                if local?.locked == true, let b = store2.book(id) { ReadingMeta.shared.unlock(b) }
            } else if let subject = v?.lockedSubject,
                      !(local?.locked == true && local?.subject == subject) {
                let cand = BgmCandidate(id: subject, name: v?.lockedName ?? "",
                                        nameCN: v?.lockedNameCN ?? "", image: v?.lockedCover,
                                        date: nil, volumes: nil, series: false, aliases: [])
                await ReadingMeta.shared.lock(id, cand)   // 内部会按 subject 拉详情补全
            }
        case "yprog":
            guard let b = yueBooks[rest] else { continue }
            let local = yue.progress[b.id]
            if deleted {
                if let last = local?.lastRead, entryAt > last {
                    yue.progress[b.id] = nil; yueDirty = true
                }
            } else if let v, entryAt > (local?.lastRead ?? .distantPast) {
                yue.progress[b.id] = YUEProgress(chapter: v.yueChapter ?? 0,
                                                 offset: v.yueOffset ?? 0, lastRead: entryAt)
                yueDirty = true
            }
        case "yfav", "yedit":
            guard let b = yueBooks[rest],
                  let i = yue.books.firstIndex(where: { $0.id == b.id }) else { continue }
            var nb = yue.books[i]
            if kind == "yfav" {
                let want = !deleted
                if nb.isFavorite != want {
                    nb.isFavorite = want
                    nb.favoritedAt = want ? (v?.favAt ?? entryAt) : nil
                    yue.books[i] = nb
                    YUEBridge.didUpdate(nb)   // 网盘书收藏写 drive.json，本地书为空操作
                    yueDirty = true
                }
            } else if deleted {
                // 编辑墓碑（多半是别台删了书）：不还原字段，把基线重置为现状，
                // 之后本地再编辑能正常发布，不被 pendingApply 永久压住
                var baseline = d.dictionary(forKey: "icsync875.yueEditBaseline") as? [String: String] ?? [:]
                let fields = [nb.title, nb.author, nb.summary ?? "", nb.publisher ?? ""]
                baseline[rest] = (fields + [nb.metadataFetched ? "1" : "0", "0"]).joined(separator: "\u{1}")
                d.set(baseline, forKey: "icsync875.yueEditBaseline")
            } else if let v {
                let changed = nb.title != (v.title ?? nb.title) || nb.author != (v.author ?? nb.author) ||
                    nb.summary != v.summary || nb.publisher != v.publisher
                if changed {
                    if let t = v.title { nb.title = t }
                    if let a = v.author { nb.author = a }
                    nb.summary = v.summary
                    nb.publisher = v.publisher
                    yue.books[i] = nb
                    YUEBridge.didUpdate(nb)
                    yueDirty = true
                }
                var baseline = d.dictionary(forKey: "icsync875.yueEditBaseline") as? [String: String] ?? [:]
                let fields = [nb.title, nb.author, nb.summary ?? "", nb.publisher ?? ""]
                baseline[rest] = (fields + [nb.metadataFetched ? "1" : "0", "1"]).joined(separator: "\u{1}")
                d.set(baseline, forKey: "icsync875.yueEditBaseline")
            }
        case "ybm", "yhl":
            guard let cut = rest.lastIndex(of: "|"),
                  let b = yueBooks[String(rest[..<cut])],
                  let mid = UUID(uuidString: String(rest[rest.index(after: cut)...])) else { continue }
            if kind == "ybm" {
                var list = yue.bookmarks[b.id] ?? []
                if deleted {
                    let n = list.count
                    list.removeAll { $0.id == mid }
                    if list.count != n { yue.bookmarks[b.id] = list; yueDirty = true }
                } else if let m = v?.yueBookmark, !list.contains(where: { $0.id == mid }) {
                    list.append(m); yue.bookmarks[b.id] = list; yueDirty = true
                }
            } else {
                var list = yue.highlights[b.id] ?? []
                if deleted {
                    let n = list.count
                    list.removeAll { $0.id == mid }
                    if list.count != n { yue.highlights[b.id] = list; yueDirty = true }
                } else if let h = v?.highlight {
                    if let i = list.firstIndex(where: { $0.id == mid }) {
                        if list[i] != h { list[i] = h; yue.highlights[b.id] = list; yueDirty = true }
                    } else {
                        list.append(h); yue.highlights[b.id] = list; yueDirty = true
                    }
                }
            }
        case "mprog", "mfav":
            guard let bid = myzLocal[rest],
                  let i = myz.books.firstIndex(where: { $0.id == bid }) else { continue }
            if kind == "mfav" {
                if myz.books[i].favorite == deleted {
                    myz.books[i].favorite = !deleted
                    myzDirty = true
                }
            } else if deleted {
                if let at = myz.books[i].lastReadAt, entryAt > at {
                    myz.books[i].progress = nil
                    myz.books[i].lastReadAt = nil
                    myzDirty = true
                }
            } else if let v, entryAt > (myz.books[i].lastReadAt ?? .distantPast) {
                myz.books[i].progress = ReadingProgress(chapter: v.myzChapter ?? 0, page: v.myzPage ?? 0)
                myz.books[i].lastReadAt = entryAt
                myzDirty = true
            }
        case "abook":
            guard let key = fsyncAlbumKeyIn890(rest, maps) else { continue }
            if deleted {
                if BookPrefs.shared.books[key] != nil {
                    BookPrefs.shared.update(key) { $0 = BookPrefs.Book() }
                }
            } else if let pref = v?.audioPref, BookPrefs.shared.get(key) != pref {
                BookPrefs.shared.update(key) { $0 = pref }
            }
        case "amark":
            guard let cut = rest.lastIndex(of: "|"),
                  let tid = fsyncInKey890(String(rest[..<cut]), maps.toLocal) else { continue }
            let sec: Double
            if let s = v?.markSec {
                sec = s
            } else if let bits = UInt64(String(rest[rest.index(after: cut)...])) {
                sec = Double(bitPattern: bits)
            } else { continue }
            if deleted {
                BookPrefs.shared.removeMark(tid, sec)
            } else if !(BookPrefs.shared.marks[tid] ?? []).contains(sec) {
                BookPrefs.shared.addMark(tid, sec)
            }
        default:
            continue
        }
    }
    if let ids = comicFavIDs {
        let old = Set(d.stringArray(forKey: "comic.favorites") ?? [])
        if old != Set(ids) { d.set(ids, forKey: "comic.favorites") }
    }
    // 漫画隐藏表 / 手动覆盖表全量应用：有效集里能映射回本机的条目加上
    // 本机无身份源的本地条目（保留不被清掉），整表交给 MYZBridge
    var hidden890 = Set((d.stringArray(forKey: "myz.hidden") ?? [])
        .filter { id in
            guard let bk = fsyncBookKeyOut890(id, maps) else { return true }
            return !effective.keys.contains("chidden|" + bk)   // 无记录不删，墓碑才删
        })
    for (k, entry) in effective where k.hasPrefix("chidden|") && entry != nil {
        if let id = fsyncBookKeyIn890(String(k.dropFirst(8)), maps) { hidden890.insert(id) }
    }
    MYZBridge.applyHidden875(hidden890)
    var overlays890: [String: MYZOverlay] = [:]
    if let data = d.data(forKey: "myz.overlays"),
       let cur = try? JSONDecoder().decode([String: MYZOverlay].self, from: data) {
        for (id, o) in cur {
            guard let bk = fsyncBookKeyOut890(id, maps) else { overlays890[id] = o; continue }
            if !effective.keys.contains("covl|" + bk) { overlays890[id] = o }
        }
    }
    for (k, entry) in effective where k.hasPrefix("covl|") {
        guard let payload = entry,
              let o = fsyncDecode890(FSyncReadingValue890.self, payload)?.overlay,
              let id = fsyncBookKeyIn890(String(k.dropFirst(5)), maps) else { continue }
        overlays890[id] = o
    }
    MYZBridge.applyOverlays875(overlays890)
    if yueDirty { yue.save() }
    if myzDirty { myz.save() }
    // 桥接书单按新进度/收藏/改名重建（网盘漫画 favorite、电子书进度带进阅）
    MYZBridge.resync()
    YUEBridge.resync()

    // 重算 pendingApply：有效集与应用后本地现状不一致的条目记下（at 不比）
    let after = fsyncReadingSnapshot890(maps)
    var still: [String] = []
    for (k, entry) in effective {
        let cur = after.current[k]
        // 进度类本地事件时间更新 = 本地胜（collect 发布本地），不是没应用成
        let isProg = k.hasPrefix("rprog|") || k.hasPrefix("yprog|") || k.hasPrefix("mprog|")
        if isProg, let curAt = cur?.at {
            let wantAt = entry.flatMap { fsyncDecode890(FSyncReadingValue890.self, $0)?.at }
                ?? store[k].map { Date(timeIntervalSince1970: $0.updatedAt) }
            if let wantAt, curAt > wantAt { continue }
        }
        if entry == nil {
            if cur != nil { still.append(k) }
        } else {
            let want = entry.flatMap { fsyncDecode890(FSyncReadingValue890.self, $0) }
            if !fsyncReadingSame890(cur, want) {
                // clock 应用后详情字段会被拉全、yfav 本地 favoritedAt 可能为 nil：
                // 主体一致即算应用成功，不进 pending（否则永久压住本地后续修改）
                if k.hasPrefix("clock|"), cur?.lockedSubject != nil,
                   cur?.lockedSubject == want?.lockedSubject { continue }
                if k.hasPrefix("yfav|"), cur != nil { continue }
                still.append(k)
            }
        }
    }
    d.set(still, forKey: "icsync875.readingPendingApply")
    // 基线只推进真落地条目（pending 的不推进，下轮 collect carry + apply 重试）
    let applied = Set(effective.keys).subtracting(still)
    fsyncMarkApplied890(.reading, map: map, appliedIDs: applied)
}

// MARK: - stats 域（875B syncStats875/combineStats875，分设备账求和，禁 LWW）
// 键：rday|<yyyy-MM-dd> 电子书按天秒数、aday|<yyyy-MM-dd> 有声书按天秒数、
// rfin|<yueKey> 读完记录。collect 返回 store ∪ 本机账 combine 后的全集
// （ledger 逐设备 max、读完取最早），apply 只补差额与本地合并；墓碑一律
// 忽略（统计只增不减，过期靠保留上限剪枝）。
// 895：
// - 重置传播：本地总量倒退（数据被清/重置）检出后 epoch+1 发新代际账，
//   高代际整账作废低代际，别台不再把旧总量记回；收到新代际时本机账本
//   归零重记增量。本地业务表无降值接口（YUEReadingStats/AudiobookListenLog
//   只增），重置后本机显示的旧秒数降不下来，但同步账不再复活/翻倍，
//   之后的新增量按新代际正常累计（见回报未修项）。
// - 剪枝防乒乓：rday/aday 同步保留上限 400 天，剪枝同步清 mine/applied/
//   epoch 账本，apply 忽略超限旧条目，别台旧账不再把剪掉的条目发回来。
// - 单日上限 86400 秒：本地总量与 ledger 逐项钳制，异常值不污染总账。
// - 差额取整：rday 差额四舍五入到整秒应用，不再截断丢小数尾巴。
// - 单条解码失败 carry store 原样，不墓碑不整域停摆。

private let fsyncStatsRetentionDays890 = 400
private let fsyncStatsDayCap890 = 86400.0

private func fsyncStatsCutoff890() -> String {
    YUEReadingStats.key(Calendar.current.date(
        byAdding: .day, value: -fsyncStatsRetentionDays890, to: Date()) ?? Date())
}

/// 是否超保留上限的按天条目（rday/aday 日期早于 cutoff）
private func fsyncStatsExpired890(_ key: String, cutoff: String) -> Bool {
    if key.hasPrefix("rday|") || key.hasPrefix("aday|") {
        return String(key.dropFirst(5)) < cutoff
    }
    return false
}

private func fsyncStatsClamp890(_ sec: Double) -> Double {
    guard sec.isFinite else { return 0 }
    return min(max(sec, 0), fsyncStatsDayCap890)
}

/// 分设备账合并：高 epoch 整账胜；同 epoch ledger 逐设备 max、读完取最早
private func fsyncCombineStats890(_ a: FSyncStatsValue890?,
                                  _ b: FSyncStatsValue890) -> FSyncStatsValue890 {
    guard let a else { return b }
    let ea = a.epoch ?? 0
    let eb = b.epoch ?? 0
    if ea != eb { return ea > eb ? a : b }
    var v = FSyncStatsValue890()
    var ledger = a.ledger ?? [:]
    for (dev, sec) in b.ledger ?? [:] {
        ledger[dev] = fsyncStatsClamp890(max(ledger[dev] ?? 0, sec))
    }
    v.ledger = ledger.isEmpty ? nil : ledger
    switch (a.finishedAt, b.finishedAt) {
    case let (x?, y?): v.finishedAt = min(x, y)
    case let (x?, nil): v.finishedAt = x
    case let (nil, y?): v.finishedAt = y
    case (nil, nil): v.finishedAt = nil
    }
    v.epoch = ea == 0 ? nil : ea
    v.resetAt = [a.resetAt, b.resetAt].compactMap { $0 }.max()
    return v
}

@MainActor
private func fsyncStatsYueBooks890(_ maps: FSyncMaps890) -> [String: YUEBook] {
    var yueBooks: [String: YUEBook] = [:]
    for b in YUEBridge.library.books where !YUEBridge.library.isSample(b) {
        if let key = fsyncYueKey890(b, maps) { yueBooks[key] = b }
    }
    return yueBooks
}

private func fsyncDayDate890(_ day: String) -> Date? {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    var c = DateComponents()
    c.year = parts[0]; c.month = parts[1]; c.day = parts[2]; c.hour = 12
    return Calendar.current.date(from: c)
}

/// 本地按天总量（钳制单日上限、只含保留期内）+ 读完记录
@MainActor
private func fsyncStatsLocal890(_ maps: FSyncMaps890, cutoff: String)
    -> (totals: [String: Double], finished: [String: Date],
        yueBooks: [String: YUEBook]) {
    YUEBridge.resync()
    let stats = YUEBridge.stats
    var totals: [String: Double] = [:]
    for (day, sec) in stats.seconds where sec > 0 && day >= cutoff {
        totals["rday|" + day] = fsyncStatsClamp890(Double(sec))
    }
    let listenDays = fsyncDefaults890.dictionary(forKey: "book.listen.days.v1")
        as? [String: Double] ?? [:]
    for (day, sec) in listenDays where sec > 0 && day >= cutoff {
        totals["aday|" + day] = fsyncStatsClamp890(sec)
    }
    var finished: [String: Date] = [:]
    let yueBooks = fsyncStatsYueBooks890(maps)
    for (uuid, date) in stats.finished {
        // finished 以 Yue 书 UUID 为键；书已不在库里就映射不出稳定键，只留本地
        if let pair = yueBooks.first(where: { $0.value.id == uuid }) {
            finished[pair.key] = date
        }
    }
    return (totals, finished, yueBooks)
}

@MainActor
private func fsyncStatsEpochs890() -> [String: Int] {
    fsyncLoadJSONMap890("fsync890.statsEpoch")
}

@MainActor
private func fsyncSaveStatsEpochs890(_ epochs: [String: Int],
                                     _ resetAts: [String: Double]) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    if let data = try? encoder.encode(epochs) {
        fsyncDefaults890.set(data, forKey: "fsync890.statsEpoch")
    }
    if let data = try? encoder.encode(resetAts) {
        fsyncDefaults890.set(data, forKey: "fsync890.statsResetAt")
    }
}

@MainActor
private func fsyncCollectStats890() async -> [String: String]? {
    guard let store = fsyncStoreMap890(.stats) else { return nil }
    let maps = fsyncIdentityMaps890()
    let cutoff = fsyncStatsCutoff890()
    let local = fsyncStatsLocal890(maps, cutoff: cutoff)
    let localTotals = local.totals
    var mine = fsyncDefaults890.dictionary(forKey: "icsync875.statsMine")
        as? [String: Double] ?? [:]
    var applied = fsyncDefaults890.dictionary(forKey: "icsync875.statsApplied")
        as? [String: Double] ?? [:]
    var epochs = fsyncStatsEpochs890()
    var resetAts: [String: Double] = fsyncLoadJSONMap890("fsync890.statsResetAt")
    var finishedKnown = Set(fsyncDefaults890.stringArray(
        forKey: "fsync890.statsFinishedKnown") ?? [])
    // 剪枝账本：超保留期的 mine/applied/epoch 一并清，防剪掉的条目被
    // 本机账重新发回（乒乓）；本地业务数据不动，只退同步保留
    for key in Array(mine.keys) where fsyncStatsExpired890(key, cutoff: cutoff) {
        mine[key] = nil
    }
    for key in Array(applied.keys) where fsyncStatsExpired890(key, cutoff: cutoff) {
        applied[key] = nil
    }
    for key in Array(epochs.keys) where fsyncStatsExpired890(key, cutoff: cutoff) {
        epochs[key] = nil
        resetAts[key] = nil
    }
    // 重装清 UD 翻倍防护：账本基线丢了就从 store 总量重建 applied，
    // 本地总量里已含别台/旧身份贡献的部分不再记到本机名下重复求和
    if applied.isEmpty {
        for (k, item) in store where !fsyncStatsExpired890(k, cutoff: cutoff) {
            guard let payload = item.payload,
                  let v = fsyncDecode890(FSyncStatsValue890.self, payload)
            else { continue }
            let total = (v.ledger ?? [:]).values.reduce(0, +)
            if total > 0 { applied[k] = fsyncStatsClamp890(total) }
            if let e = v.epoch, e > (epochs[k] ?? 0) { epochs[k] = e }
        }
    }
    // 本机贡献账 + 重置检出：本地总量相对已记总量倒退 = 数据被清/重置，
    // epoch+1 发新代际（本机贡献 = 重置后本地总量），旧账整账作废
    let now = Date()
    for key in Set(localTotals.keys).union(applied.keys)
    where key.hasPrefix("rday|") || key.hasPrefix("aday|") {
        let total = localTotals[key] ?? 0
        let known = applied[key] ?? 0
        if total < known - 0.5 {
            epochs[key] = (epochs[key] ?? 0) + 1
            resetAts[key] = now.timeIntervalSince1970
            mine[key] = total
            applied[key] = total
        } else {
            let delta = total - known
            if delta > 0 { mine[key, default: 0] += delta }
            if localTotals[key] != nil { applied[key] = total }
        }
    }
    // 读完记录重置：已知读完的书还在库里但 finished 没了 = 被清，
    // 发新代际 marker（finishedAt 空 + resetAt），旧记录不复活
    for key in finishedKnown where local.finished[key] == nil
        && local.yueBooks[key] != nil {
        let id = "rfin|" + key
        epochs[id] = (epochs[id] ?? 0) + 1
        resetAts[id] = now.timeIntervalSince1970
        finishedKnown.remove(key)
    }
    for key in local.finished.keys { finishedKnown.insert(key) }
    fsyncDefaults890.set(mine, forKey: "icsync875.statsMine")
    fsyncDefaults890.set(applied, forKey: "icsync875.statsApplied")
    fsyncSaveStatsEpochs890(epochs, resetAts)
    fsyncDefaults890.set(Array(finishedKnown).sorted(),
                         forKey: "fsync890.statsFinishedKnown")
    // 全集 = store 现状 combine 本机账与读完记录；超保留期条目不进全集
    // （桥接打墓碑，别台 apply 忽略并清账，不乒乓）；解不开的原样 carry
    var combined: [String: FSyncStatsValue890] = [:]
    var carryRaw: [String: String] = [:]
    for (k, item) in store where !fsyncStatsExpired890(k, cutoff: cutoff) {
        guard let payload = item.payload else { continue }
        guard let v = fsyncDecode890(FSyncStatsValue890.self, payload) else {
            carryRaw[k] = payload
            continue
        }
        combined[k] = v
    }
    let myID = FSyncBridge890.shared.engine.store.deviceID
    for (k, sec) in mine where !fsyncStatsExpired890(k, cutoff: cutoff) {
        var v = FSyncStatsValue890()
        v.ledger = [myID: fsyncStatsClamp890(sec)]
        v.epoch = epochs[k]
        v.resetAt = resetAts[k].map { Date(timeIntervalSince1970: $0) }
        combined[k] = fsyncCombineStats890(combined[k], v)
    }
    // 重置 marker：mine 为 0/缺席也要发新代际，压住别台旧账
    for (k, epoch) in epochs where epoch > 0
        && !fsyncStatsExpired890(k, cutoff: cutoff) && combined[k]?.epoch != epoch {
        var v = FSyncStatsValue890()
        v.epoch = epoch
        v.resetAt = resetAts[k].map { Date(timeIntervalSince1970: $0) }
        if k.hasPrefix("rday|") || k.hasPrefix("aday|") {
            v.ledger = [myID: fsyncStatsClamp890(mine[k] ?? 0)]
        }
        combined[k] = fsyncCombineStats890(combined[k], v)
    }
    for (key, date) in local.finished {
        let id = "rfin|" + key
        // 重置时刻之前的本地旧读完记录不重新断言（业务表降不下来，
        // 靠 resetAt 压住，重置后重新读完的 date 更新则正常发布）
        if let reset = resetAts[id], date.timeIntervalSince1970 <= reset { continue }
        var v = FSyncStatsValue890()
        v.finishedAt = date
        v.epoch = epochs[id]
        v.resetAt = resetAts[id].map { Date(timeIntervalSince1970: $0) }
        combined[id] = fsyncCombineStats890(combined[id], v)
    }
    let encoded = fsyncEncodeMap890(combined)
    var result = encoded.map
    for (k, payload) in carryRaw { result[k] = payload }
    for k in encoded.failed {
        if let payload = store[k]?.payload { result[k] = payload }
    }
    return result
}

@MainActor
private func fsyncApplyStats890(_ map: [String: String?]) async {
    let maps = fsyncIdentityMaps890()
    let cutoff = fsyncStatsCutoff890()
    let local = fsyncStatsLocal890(maps, cutoff: cutoff)
    let stats = YUEBridge.stats
    var mine = fsyncDefaults890.dictionary(forKey: "icsync875.statsMine")
        as? [String: Double] ?? [:]
    var applied = fsyncDefaults890.dictionary(forKey: "icsync875.statsApplied")
        as? [String: Double] ?? [:]
    var epochs = fsyncStatsEpochs890()
    var resetAts: [String: Double] = fsyncLoadJSONMap890("fsync890.statsResetAt")
    var finishedKnown = Set(fsyncDefaults890.stringArray(
        forKey: "fsync890.statsFinishedKnown") ?? [])
    // 账本基线丢了先从 store 总量重建（同 collect 的翻倍防护）
    if applied.isEmpty {
        for (k, entry) in map where !fsyncStatsExpired890(k, cutoff: cutoff) {
            guard let payload = entry,
                  let v = fsyncDecode890(FSyncStatsValue890.self, payload)
            else { continue }
            let total = (v.ledger ?? [:]).values.reduce(0, +)
            if total > 0 { applied[k] = fsyncStatsClamp890(total) }
        }
    }
    // 新代际（别台重置）：本机账归零重记，applied 锚到本地现状总量，
    // 之后只有重置后的新增量进账，旧总量不再被记回新代际
    var resetKeys: Set<String> = []
    for (k, entry) in map where !fsyncStatsExpired890(k, cutoff: cutoff) {
        guard let payload = entry,
              let v = fsyncDecode890(FSyncStatsValue890.self, payload),
              let epoch = v.epoch, epoch > (epochs[k] ?? 0) else { continue }
        epochs[k] = epoch
        if let reset = v.resetAt { resetAts[k] = reset.timeIntervalSince1970 }
        resetKeys.insert(k)
        if k.hasPrefix("rday|") || k.hasPrefix("aday|") {
            mine[k] = 0
            applied[k] = local.totals[k] ?? 0
        }
        if k.hasPrefix("rfin|"), v.finishedAt == nil {
            finishedKnown.remove(String(k.dropFirst(5)))
        }
    }
    // 电子书按天秒数：只补差额（取整应用），重复同步差额为 0 不重复计数；
    // 合并总量小于本地时不动本地；超保留期忽略并清账防乒乓
    for (k, entry) in map where k.hasPrefix("rday|") {
        if fsyncStatsExpired890(k, cutoff: cutoff) {
            mine[k] = nil
            applied[k] = nil
            epochs[k] = nil
            resetAts[k] = nil
            continue
        }
        guard let payload = entry, !resetKeys.contains(k),
              let v = fsyncDecode890(FSyncStatsValue890.self, payload)
        else { continue }
        let day = String(k.dropFirst(5))
        let total = fsyncStatsClamp890((v.ledger ?? [:]).values.reduce(0, +))
        let localSec = stats.seconds[day] ?? 0
        let delta = Int(total.rounded()) - localSec
        if delta > 0, let date = fsyncDayDate890(day) {
            stats.add(seconds: delta, on: date)
            applied[k] = Double(Int(total.rounded()))
        } else if delta == 0 {
            applied[k] = Double(localSec)
        }
        // 本地领先（增量还没 collect 发布）时不推进 applied，
        // 免得把未发布增量当已记账吞掉
    }
    // 有声书按天秒数 aday：合并总量逐天取大应用；applied 同步推进，
    // 免得下一轮把别台秒数当成本机增量重复记账；超保留期忽略清账
    var adayTotals890: [String: Double] = [:]
    for (k, entry) in map where k.hasPrefix("aday|") {
        if fsyncStatsExpired890(k, cutoff: cutoff) {
            mine[k] = nil
            applied[k] = nil
            epochs[k] = nil
            resetAts[k] = nil
            continue
        }
        guard let payload = entry, !resetKeys.contains(k),
              let v = fsyncDecode890(FSyncStatsValue890.self, payload)
        else { continue }
        adayTotals890[String(k.dropFirst(5))] =
            fsyncStatsClamp890((v.ledger ?? [:]).values.reduce(0, +))
    }
    AudiobookListenLog.shared.applyDays875(adayTotals890)
    for (day, total) in adayTotals890 {
        applied["aday|" + day] = max(applied["aday|" + day] ?? 0, total)
    }
    // 读完记录：按真实读完日期应用（并集取最早）；重置代际的空 marker
    // 不应用、旧记录靠 resetAt 在 collect 压住；书不在本机时 store 保留
    for (k, entry) in map where k.hasPrefix("rfin|") {
        guard let payload = entry,
              let v = fsyncDecode890(FSyncStatsValue890.self, payload),
              let finishedAt = v.finishedAt,
              let b = local.yueBooks[String(k.dropFirst(5))] else { continue }
        if let reset = resetAts[k],
           finishedAt.timeIntervalSince1970 <= reset,
           (v.epoch ?? 0) <= (epochs[k] ?? 0) {
            continue
        }
        stats.applyFinished875(b.id, finishedAt)
        finishedKnown.insert(String(k.dropFirst(5)))
    }
    fsyncDefaults890.set(mine, forKey: "icsync875.statsMine")
    fsyncDefaults890.set(applied, forKey: "icsync875.statsApplied")
    fsyncSaveStatsEpochs890(epochs, resetAts)
    fsyncDefaults890.set(Array(finishedKnown).sorted(),
                         forKey: "fsync890.statsFinishedKnown")
}

// MARK: - 本地变化观察（895 Critical1：无触发域即时标记 dirty 并导出）
// 桥接层触发器只有 marks/resume/music/live/source/ReadingStore，
// podcastRadio（PodcastStore/RadioStore）、reading 的 Yue/有声书设置/
// UD 漫画收藏、progress 的 MusicResume、stats 都不在内：本地改动若等
// 下一轮 import 先 apply 会被远端旧值回滚。这里观察各业务表，防抖后
// 扫描本地 vs 基线打 dirty 时刻，有未收集改动立即导出 collect。
// apply 回写触发的观察在扫描时基线已推进、dirty 为空，不空转导出。
// 墨与纸本机库（MYZBridge.library）无 objectWillChange，其进度/收藏
// 靠其它触发顺带 collect + apply 决胜兜底（见回报）。

@MainActor
private final class FSyncObserve890B {
    static let shared = FSyncObserve890B()
    var started = false
    var cancellables: Set<AnyCancellable> = []
    var scanTask: Task<Void, Never>?
    var pendingDomains: Set<FSyncDomain890> = []
    var udFingerprint = ""
    private init() {}
}

@MainActor
private func fsyncScheduleScan890B(_ domains: Set<FSyncDomain890>) {
    let obs = FSyncObserve890B.shared
    obs.pendingDomains.formUnion(domains)
    obs.scanTask?.cancel()
    obs.scanTask = Task { @MainActor in
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        guard !Task.isCancelled else { return }
        let pending = obs.pendingDomains
        obs.pendingDomains = []
        fsyncScanDirty890B(pending)
    }
}

@MainActor
private func fsyncScanDirty890B(_ domains: Set<FSyncDomain890>) {
    let bridge = FSyncBridge890.shared
    var anyDirty = false
    for domain in domains where bridge.domainEnabled890(domain) {
        switch domain {
        case .progress:
            let maps = fsyncIdentityMaps890()
            let encoded = fsyncEncodeMap890(fsyncProgressLocal890(maps))
            if !fsyncStampDirty890(.progress, local: encoded.map,
                                   exclude: encoded.failed).isEmpty {
                anyDirty = true
            }
        case .podcastRadio:
            let encoded = fsyncEncodeMap890(fsyncPodRadioLocal890())
            if !fsyncStampDirty890(.podcastRadio, local: encoded.map,
                                   exclude: encoded.failed).isEmpty {
                anyDirty = true
            }
        case .reading:
            let maps = fsyncIdentityMaps890()
            let snap = fsyncReadingSnapshot890(maps)
            let encoded = fsyncEncodeMap890(snap.current)
            let pending = Set(fsyncDefaults890.stringArray(
                forKey: "icsync875.readingPendingApply") ?? [])
            if !fsyncStampDirty890(.reading, local: encoded.map,
                                   exclude: pending.union(encoded.failed)).isEmpty {
                anyDirty = true
            }
        case .stats:
            // 统计无基线 payload：本地总量与已记 applied 不一致（含倒退
            // 重置）即需导出，collect 里记账/发新代际
            let cutoff = fsyncStatsCutoff890()
            let local = fsyncStatsLocal890(fsyncIdentityMaps890(), cutoff: cutoff)
            let applied = fsyncDefaults890.dictionary(
                forKey: "icsync875.statsApplied") as? [String: Double] ?? [:]
            let keys = Set(local.totals.keys).union(applied.keys)
                .filter { $0.hasPrefix("rday|") || $0.hasPrefix("aday|") }
            if keys.contains(where: {
                abs((local.totals[$0] ?? 0) - (applied[$0] ?? 0)) > 0.5
            }) {
                anyDirty = true
            }
        default:
            break
        }
    }
    if anyDirty, bridge.engine.isConnected {
        Task { @MainActor in await bridge.engine.exportNow() }
    }
}

/// UD 里无 objectWillChange 的 reading/stats 数据指纹
@MainActor
private func fsyncUDFingerprint890B() -> String {
    let d = fsyncDefaults890
    let overlays = d.data(forKey: "myz.overlays")
    return [
        (d.stringArray(forKey: "comic.favorites") ?? []).joined(separator: ","),
        (d.stringArray(forKey: "myz.hidden") ?? []).joined(separator: ","),
        "\(overlays?.count ?? 0)-\(overlays?.hashValue ?? 0)",
        String(describing: d.dictionary(forKey: "reading.titles") ?? [:]),
        String(describing: d.dictionary(forKey: "book.listen.days.v1") ?? [:]),
    ].joined(separator: ";")
}

@MainActor
private func fsyncStartObservers890B() {
    let obs = FSyncObserve890B.shared
    guard !obs.started else { return }
    obs.started = true
    obs.udFingerprint = fsyncUDFingerprint890B()
    let triggers: [(AnyPublisher<Void, Never>, Set<FSyncDomain890>)] = [
        (PodcastStore.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
         [.podcastRadio, .progress]),
        (RadioStore.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
         [.podcastRadio]),
        (YUEBridge.library.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
         [.reading, .stats]),
        (YUEBridge.stats.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
         [.stats]),
        (BookPrefs.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
         [.reading]),
        (ReadingStore.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
         [.reading]),
        (MusicResume.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
         [.progress]),
        (MusicResume.podcasts.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
         [.progress]),
        (AudiobookListenLog.shared.objectWillChange.map { _ in () }
            .eraseToAnyPublisher(), [.stats]),
    ]
    for (publisher, domains) in triggers {
        publisher
            .sink { _ in Task { @MainActor in fsyncScheduleScan890B(domains) } }
            .store(in: &obs.cancellables)
    }
    NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
        .sink { _ in
            Task { @MainActor in
                let obs = FSyncObserve890B.shared
                let fingerprint = fsyncUDFingerprint890B()
                if fingerprint != obs.udFingerprint {
                    obs.udFingerprint = fingerprint
                    fsyncScheduleScan890B([.reading, .stats])
                }
            }
        }
        .store(in: &obs.cancellables)
}

// MARK: 注册（桥接 start890 调用；collect/apply 在 MainActor 上跑业务表）

@MainActor
func registerFSyncDomains890B(_ bridge: FSyncBridge890) {
    // allowEmptyClear：整域删光可传播，未初始化/表示不了由 collect 的
    // 基线缺失 carry 防护。stats 只增不减，不开清空传播。
    bridge.register890(.progress, FSyncAdapter890(
        collect: { await fsyncCollectProgress890() },
        apply: { map in await fsyncApplyProgress890(map) },
        allowEmptyClear: true))
    bridge.register890(.podcastRadio, FSyncAdapter890(
        collect: { await fsyncCollectPodRadio890() },
        apply: { map in await fsyncApplyPodRadio890(map) },
        allowEmptyClear: true))
    bridge.register890(.reading, FSyncAdapter890(
        collect: { await fsyncCollectReading890() },
        apply: { map in await fsyncApplyReading890(map) },
        allowEmptyClear: true))
    bridge.register890(.stats, FSyncAdapter890(
        collect: { await fsyncCollectStats890() },
        apply: { map in await fsyncApplyStats890(map) }))
    fsyncStartObservers890B()
}
