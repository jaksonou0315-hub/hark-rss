import Foundation
import Combine

// MARK: - 890 FolderSync 域适配器 C：manual / sources / login / loginRotate / library
// 来源：ICSync875C（manual）、ICSync875D（sources 脱敏 + login/loginRotate 分档）、
// ICSync875E（library 扫库切片）。值结构复制改 890 后缀，稳定 ID 与 875 完全一致：
//   manual  vovr| / vexc| / vsplit| / mrecent| / mplays| / mplog| / malias| /
//           mblock| / malbum| / mregartist| / mregalbum| / mphoto|
//   sources/login/loginRotate  SyncDrive.identity 或 src:kind|host|username|name
//   library i\u{1}<itemId>\u{1}<srcKey> / f\u{1}<srcKey>\u{1}<dirId> /
//           v\u{1}<srcKey>\u{1}<dirId> / d\u{1}<srcKey>
//
// 与 875 的语义翻译（桥接层模型：collect 活全集 diff 打墓碑、apply 全集回写、
// import 先于 collect、引擎逐条 LWW counter 合并）：
// 1) 保活携带：store 里活着但本轮 collect 不在 current 的条目，只有「已在本机
//    落地过（applied/owned 集）且能映射回本机」才判定为本机真删除、放行墓碑；
//    没落地过/源还没加/整类为空（读失败防护）/封顶截断掉出的，原样携带进
//    collect 结果。携带一律用 store 原 payload 字符串 verbatim：桥接 diff 判等
//    不重写，条目 device 不变——登录域尤其重要，别台凭据不会被本机转发发布
//    （对应 875D publishLoginFiltered875 只发本机条目）。
// 2) apply 并集回写：import 在 collect 之前，整表替换会吃掉本机还没收集的
//    条目，故 apply 只做「存活条目 upsert + 墓碑删除」，不在 store 里的本机
//    条目保留，等下一轮 collect 发布。删除只认墓碑。
// 3) manual 特殊合并（875 adjustManual875）：plays 逐曲取大、playLog 时间戳
//    并集、recent 按最后播放——嵌入 collect（与 store 存活值合并后发布）与
//    apply（与本机现状合并、墓碑按 store updatedAt 判播放时间前后）。
// 4) 登录两档默认关、关域撤回已发布文件：桥接层处理（defaultOn890 +
//    withdrawDomain890），本文件 collect/apply 只管条目，域关时根本不被调用。
//    sources 脱敏口径不变：逐字段白名单，绝不含 password/token/refreshToken/
//    cookie/clientSecret/secretKey（见 cfg890 / cfgExtraKeys890）。
// 5) library 源离线/扫描中/片库为空（非手动同步）collect 返回 nil 跳过本轮，
//    不打墓碑误删别台；dirs 条目永不墓碑（875E C6 口径），且本机 dirs 没变过
//    时携带 store 原 payload，防双机 dirs 翻来覆去重打 counter。
//
// 本机状态（只存键/指纹/时间，不存凭据）：
//   fSync890c.applied.<domain> / fSync890c.owned.<domain>  落地集（新键，
//     首次为空 = 全部保活，apply 后逐步建立，方向 fail-safe 不误删）
//   icsync875d.suppressed.sources / icsync875d.refreshedAt /
//     extra["icsync875placeholder"]  沿用旧键，保住 875 时期的抑制/刷新记录/
//     待登录占位标记，不让换同步把它们丢掉
//   fSync890c.rotateSeen  轮换令牌变更快照（哈希+首次见到时间，不存令牌明文）
//   fSync890c.dirsHash.<key>  本机 dirs 上次发布哈希
//   fSync890c.pendingAlign.library  待对齐条目数（FSyncPendingAlign890 接口，
//     设置页 UI 配合点见 895 报告，本文件只提供数据接口不改布局）
//   fSync890c.lastApplied.<domain>  上次落地/发布的条目指纹+源 UUID
//     （只存哈希，判本机删除/改配置/清凭据与远端新版的区别，防 apply 竞态）
//   fSync890c.deletedIntent.<domain>  本机删除/退出登录意图（指纹+时间+源 UUID）
//   fSync890c.localEditAt.<domain>  本机配置偏离 store 的首次观察时间
//   fSync890c.manualSeen  manual 条目指纹+首次见到时间（墓碑时间守卫）
//
// 895 全修要点：身份键/条目 ID 脱敏（host user:pass@、?token=、路径令牌
// 不进 ID 与同步文件，旧含密键不再携带、由桥接 diff 墓碑清除）；sources
// 改 host/账号清全部秘密；撞键稳定消歧（组合键区分）或整键保活，绝不
// 打墓碑删别台源/清别台凭据；apply 不重建本机已删占位、不回填已清凭据、
// 不覆盖本机新改配置，删除靠意图记录传播；manual 墓碑时间守卫；
// library 删除传播守卫 + pendingAlign 计数接口。登录默认关/脱敏口径不变。

/// LibraryStore.Override 的镜像（同 875：原类型无 Equatable）
struct FSyncManualOverride890: Codable, Equatable {
    var match: TMDBMatch? = nil     // nil = 手动指定使用原文件数据
    var season: Int? = nil
    var episode: Int? = nil
}

struct FSyncManualValue890: Codable, Equatable {
    var text: String? = nil         // 别名主名 / 地区代码 / 照片地址 / 专辑合并目标 / 拆分条目键 / 排除签名 name\tsize
    var count: Int? = nil           // plays
    var at: Date? = nil             // recent 最后播放时间
    var times: [Int]? = nil         // playLog 按曲聚合的 epoch 秒（升序，封顶 60）
    var flag: Bool? = nil           // excluded / aliasBlock
    var ovr: FSyncManualOverride890? = nil
}

/// 脱敏配置：kind/name/host/username + 非凭据 extra 白名单。
/// guangya 的手机号放 username（重登要填），应用时写回 extra["phone"]。
struct FSyncSourceCfg890: Codable, Equatable {
    var kind: String
    var name: String
    var host: String
    var username: String
    var extra: [String: String]
}

/// 无轮换档凭据：只带该 kind 真正需要的字段，其余为 nil 不进 payload。
struct FSyncLogin890: Codable, Equatable {
    var cfg: FSyncSourceCfg890
    var password: String? = nil       // smb/webdav/cd2/emby/jellyfin/pan123/pcloud
    var cookie: String? = nil         // pan115
    var refreshToken: String? = nil   // dropbox（access token 不带，应用后强制刷新）
}

/// 轮换档凭据：token+refreshToken+expiry 成套，secret 带 clientSecret/secretKey/
/// deviceId/refreshURL（与令牌绑定，必须成套搬）。refreshedAt 是令牌新旧判据。
struct FSyncLoginRotate890: Codable, Equatable {
    var cfg: FSyncSourceCfg890
    var token: String
    var refreshToken: String
    var tokenExpiry: Date? = nil
    var secret: [String: String]
    var refreshedAt: Date
}

/// library 一条同步条目：item 切片（files 只含该源的文件）/ folder / fav / dirs 四选一
struct FSyncLibValue890: Codable {
    var srcKey: String              // 对齐键（identity 或 src:组合键）
    var cfg: FSyncSourceCfg890      // 脱敏配置，组合键兜底对齐用（不含凭据）
    var item: LibraryItem? = nil    // 条目切片（设备无关归一化，见 currentLibrary890）
    var folder: LibraryFolder? = nil
    var fav: FavoriteFolder? = nil
    var dirsData: Data? = nil       // [String: DirSnap] 的 JSON（增量扫描目录快照，按源一条）
}

/// 952 文件源文件夹一条：音乐/有声书（MusicFolder）或阅读（ReadFolder），
/// 按源对齐键 + 目录 id 对齐（复用影视 library 口径），不含凭据。
struct FSyncFolderValue952: Codable {
    var srcKey: String
    var cfg: FSyncSourceCfg890
    var lib: String                 // music | reading
    var music: MusicFolder? = nil
    var read: ReadFolder? = nil
}

/// 952 待对齐来源（设置页列名 + 一键重建用，只存脱敏 cfg）
struct FSyncPendingSource952: Codable, Equatable {
    var srcKey: String
    var cfg: FSyncSourceCfg890
    var count: Int
}

/// library 待对齐计数数据接口（895）：条目数 + 涉及源数。
/// 设置页配合点：在多设备同步一节读 libraryEntryCount/librarySourceCount
/// 展示，监听 libraryChangedNotification 刷新；本文件不含 UI。
enum FSyncPendingAlign890 {
    static let libraryChangedNotification =
        Notification.Name("fSync890c.pendingAlign.library.changed")
    static var libraryEntryCount: Int {
        UserDefaults.standard.integer(forKey: "fSync890c.pendingAlign.library")
    }
    static var librarySourceCount: Int {
        UserDefaults.standard.integer(
            forKey: "fSync890c.pendingAlign.library.sources")
    }
    static func setLibrary(entryCount: Int, sourceCount: Int) {
        let d = UserDefaults.standard
        guard d.integer(forKey: "fSync890c.pendingAlign.library") != entryCount
            || d.integer(forKey: "fSync890c.pendingAlign.library.sources")
                != sourceCount
        else { return }
        d.set(entryCount, forKey: "fSync890c.pendingAlign.library")
        d.set(sourceCount, forKey: "fSync890c.pendingAlign.library.sources")
        NotificationCenter.default.post(name: libraryChangedNotification,
                                        object: nil)
    }
    /// 952 待对齐来源名单（影视 + 文件夹合并，设置页列名）
    static var pendingSources952: [FSyncPendingSource952] {
        guard let data = UserDefaults.standard.data(
            forKey: "fSync952.pendingAlign.sources"),
              let list = try? JSONDecoder().decode(
                [FSyncPendingSource952].self, from: data)
        else { return [] }
        return list
    }
    static func setPendingSources952(_ list: [FSyncPendingSource952]) {
        let sorted = list.sorted { $0.cfg.name < $1.cfg.name }
        guard sorted != pendingSources952 else { return }
        if let data = try? JSONEncoder().encode(sorted) {
            UserDefaults.standard.set(data,
                                      forKey: "fSync952.pendingAlign.sources")
        }
        NotificationCenter.default.post(name: libraryChangedNotification,
                                        object: nil)
    }
    /// 952 一键重建待对齐来源：绕过本机删除意图，按脱敏 cfg 建待登录
    /// 占位源，影视/文件夹条目下轮同步自动对齐落地。
    @MainActor
    static func rebuildPending952() {
        FSyncDomains890C.rebuildPendingSources952()
    }
}

@MainActor
func registerFSyncDomains890C(_ bridge: FSyncBridge890) {
    bridge.register890(.manual, FSyncAdapter890(
        collect: { await FSyncDomains890C.collectManual890() },
        apply: { map in await FSyncDomains890C.applyManual890(map) }))
    bridge.register890(.sources, FSyncAdapter890(
        collect: { await FSyncDomains890C.collectSources890() },
        apply: { map in await FSyncDomains890C.applySources890(map) }))
    bridge.register890(.login, FSyncAdapter890(
        collect: { await FSyncDomains890C.collectLogin890() },
        apply: { map in await FSyncDomains890C.applyLogin890(map) }))
    bridge.register890(.loginRotate, FSyncAdapter890(
        collect: { await FSyncDomains890C.collectLoginRotate890() },
        apply: { map in await FSyncDomains890C.applyLoginRotate890(map) }))
    bridge.register890(.library, FSyncAdapter890(
        collect: { await FSyncDomains890C.collectLibrary890() },
        apply: { map in await FSyncDomains890C.applyLibrary890(map) }))
    bridge.register890(.folders, FSyncAdapter890(
        collect: { await FSyncDomains890C.collectFolders952() },
        apply: { map in await FSyncDomains890C.applyFolders952(map) }))
    FSyncDomains890C.startObservers890()
}

/// 触发观察持有者（manual 无 objectWillChange 的存储靠 UD 快照比对；
/// library 靠扫描结束 + 文件夹收藏变化，同 875E start875E）
@MainActor
private final class FSyncDomains890CObserve {
    static let shared = FSyncDomains890CObserve()
    var started890 = false
    var cancellables890: Set<AnyCancellable> = []
    var manualSnapshot890 = ""
    var manualTask890: Task<Void, Never>?
    var libraryTask890: Task<Void, Never>?
    private init() {}
}

@MainActor
enum FSyncDomains890C {   // 953 去 private：952 folders extension 拆到 FSyncFolders952.swift

    static let d = UserDefaults.standard

    /// apply 去重缓存：store 全集 + 源签名没变就不重复回写（桥接层每次
    /// import 都调 apply，library/manual 全量解码重建不能每轮跑；源签名
    /// 进哈希保证新加源后待对齐条目能落地）
    static var lastApplyHash890: [String: UInt64] = [:]
    /// library collect 缓存：片库指纹 + store 版本没变就复用上轮结果，
    /// 免得别的域变化触发导出时全量重切重编码片库
    static var lastLibraryCollect890: (fingerprint: UInt64, out: [String: String])?

    // MARK: 通用：payload 编解码 / store 现状 / 落地集

    nonisolated static func payload890<T: Encodable>(_ v: T) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]   // 字典序稳定，diff 才不空转
        guard let data = try? encoder.encode(v) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    nonisolated static func decode890<T: Decodable>(_ payload: String, as _: T.Type) -> T? {
        try? JSONDecoder().decode(T.self, from: Data(payload.utf8))
    }

    /// apply 入参拆分：存活值表 + 墓碑键集；解码失败的存活条目整条跳过
    /// （损坏 payload 不当墓碑删业务数据，也不进落地集）
    nonisolated static func splitApply890<T: Decodable>(_ map: [String: String?],
                                                        as _: T.Type)
        -> (alive: [String: T], tombstones: Set<String>) {
        var alive: [String: T] = [:]
        var tombstones: Set<String> = []
        for (k, payload) in map {
            guard let payload else { tombstones.insert(k); continue }
            if let v = decode890(payload, as: T.self) { alive[k] = v }
        }
        return (alive, tombstones)
    }

    static func storeItems890(_ domain: FSyncDomain890) -> [FSyncItem890] {
        (try? FSyncBridge890.shared.engine.store.allItems890(domain: domain.rawValue)) ?? []
    }

    /// store 存活条目原 payload（保活携带 verbatim 用）
    static func storeAlivePayloads890(_ domain: FSyncDomain890) -> [String: String] {
        var out: [String: String] = [:]
        for item in storeItems890(domain) {
            if let payload = item.payload { out[item.id] = payload }
        }
        return out
    }

    /// store 条目时间（墓碑时刻 / 别名冲突新旧 / 切片新旧判据）
    static func storeUpdatedAt890(_ domain: FSyncDomain890) -> [String: Date] {
        var out: [String: Date] = [:]
        for item in storeItems890(domain) {
            out[item.id] = Date(timeIntervalSince1970: item.updatedAt)
        }
        return out
    }

    static func appliedKeys890(_ domain: FSyncDomain890) -> Set<String> {
        Set(d.stringArray(forKey: "fSync890c.applied." + domain.rawValue) ?? [])
    }

    static func saveAppliedKeys890(_ domain: FSyncDomain890, _ keys: Set<String>) {
        guard appliedKeys890(domain) != keys else { return }
        d.set(Array(keys).sorted(), forKey: "fSync890c.applied." + domain.rawValue)
    }

    static func ownedKeys890(_ domain: FSyncDomain890) -> Set<String> {
        Set(d.stringArray(forKey: "fSync890c.owned." + domain.rawValue) ?? [])
    }

    static func saveOwnedKeys890(_ domain: FSyncDomain890, _ keys: Set<String>) {
        guard ownedKeys890(domain) != keys else { return }
        d.set(Array(keys).sorted(), forKey: "fSync890c.owned." + domain.rawValue)
    }

    /// apply 入参是否与上轮相同（相同则跳过回写）。哈希含源签名：
    /// 本机新加/删除源会改变签名，待对齐条目下轮重新落地。
    static func applyUnchanged890(_ domain: FSyncDomain890,
                                  _ map: [String: String?]) -> Bool {
        var hash: UInt64 = 1469598103934665603
        func mix(_ str: String) {
            for b in str.utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 }
            hash = (hash ^ 0xff) &* 1099511628211
        }
        for k in map.keys.sorted() {
            mix(k)
            mix((map[k] ?? nil) ?? "\u{0}tombstone")
        }
        for s in SourceStore.shared.sources {
            mix(s.id.uuidString)
            mix(s.kind.rawValue)
            mix(key890(s) ?? "-")
            // 895 apply 竞态：本机改配置/清凭据/删源后签名必须变化，
            // apply 才会重跑并走意图守卫（旧签名只看 id/kind/键，
            // 改名改址后要么不重跑、要么重跑把本机修改覆盖回去）
            mix(fingerprint890(cfg890(s)))
            mix(hasCred890(s) ? "cred" : "nocred")
            mix(s.extra["icsync875placeholder"] ?? "-")
        }
        if lastApplyHash890[domain.rawValue] == hash { return true }
        lastApplyHash890[domain.rawValue] = hash
        return false
    }

    nonisolated static func fnv890(_ data: Data) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in data { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return h
    }

    /// payload/配置指纹（只存哈希，不存凭据明文）
    nonisolated static func fingerprintOf890(_ payload: String) -> String {
        String(fnv890(Data(payload.utf8)), radix: 16)
    }

    // MARK: 895 apply 竞态状态（lastApplied / 删除意图 / 本机改配置时间）
    // lastApplied 值格式：sources = cfg指纹|源UUID；
    // login/loginRotate = payload指纹|cfg指纹|源UUID；library = payload指纹。
    // 删除意图值格式：指纹|epoch|源UUID（源UUID 可空）。
    // 本机改配置值格式：cfg指纹|epoch。

    static func stateMap890(_ name: String, _ domain: FSyncDomain890)
        -> [String: String] {
        d.dictionary(forKey: "fSync890c." + name + "." + domain.rawValue)
            as? [String: String] ?? [:]
    }

    static func saveStateMap890(_ name: String, _ domain: FSyncDomain890,
                                _ map: [String: String]) {
        guard stateMap890(name, domain) != map else { return }
        d.set(map, forKey: "fSync890c." + name + "." + domain.rawValue)
    }

    static func lastApplied890(_ domain: FSyncDomain890) -> [String: String] {
        stateMap890("lastApplied", domain)
    }

    static func saveLastApplied890(_ domain: FSyncDomain890,
                                   _ map: [String: String]) {
        saveStateMap890("lastApplied", domain, map)
    }

    /// lastApplied 记录拆分：(主指纹, cfg指纹?, 源UUID?)
    nonisolated static func parseLastApplied890(_ raw: String?)
        -> (fp: String, cfgFp: String?, sourceId: String?)? {
        guard let raw else { return nil }
        let parts = raw.split(separator: "|", omittingEmptySubsequences: false)
            .map(String.init)
        guard let fp = parts.first, !fp.isEmpty else { return nil }
        if parts.count >= 3 {
            return (fp, parts[1], parts[2].isEmpty ? nil : parts[2])
        }
        if parts.count == 2 {
            // sources 格式 cfg指纹|源UUID：主指纹即 cfg 指纹
            return (fp, fp, parts[1].isEmpty ? nil : parts[1])
        }
        return (fp, nil, nil)
    }

    /// 某键上次落地的 cfg 指纹（跨 sources/login/loginRotate 三域取，
    /// 键相同、cfg 口径相同，任一域记录都可判本机是否改过配置）
    static func appliedCfgFp890(_ key: String) -> String? {
        for domain in [FSyncDomain890.sources, .login, .loginRotate] {
            if let rec = parseLastApplied890(lastApplied890(domain)[key]),
               let cfgFp = rec.cfgFp {
                return cfgFp
            }
        }
        return nil
    }

    static func deletedIntent890(_ domain: FSyncDomain890) -> [String: String] {
        stateMap890("deletedIntent", domain)
    }

    /// 删除意图拆分：(指纹, 时间, 源UUID?)
    nonisolated static func parseIntent890(_ raw: String?)
        -> (fp: String, at: Date, sourceId: String?)? {
        guard let raw else { return nil }
        let parts = raw.split(separator: "|", omittingEmptySubsequences: false)
            .map(String.init)
        guard parts.count >= 2, !parts[0].isEmpty,
              let epoch = Double(parts[1]) else { return nil }
        return (parts[0], Date(timeIntervalSince1970: epoch),
                parts.count >= 3 && !parts[2].isEmpty ? parts[2] : nil)
    }

    static func recordDeletedIntent890(_ domain: FSyncDomain890, key: String,
                                       fp: String, sourceId: String?) {
        var map = deletedIntent890(domain)
        if let old = parseIntent890(map[key]), old.fp == fp { return }
        let epoch = Date().timeIntervalSince1970
        map[key] = "\(fp)|\(epoch)|\(sourceId ?? "")"
        saveStateMap890("deletedIntent", domain, map)
    }

    static func clearDeletedIntent890(_ domain: FSyncDomain890, key: String) {
        var map = deletedIntent890(domain)
        guard map[key] != nil else { return }
        map[key] = nil
        saveStateMap890("deletedIntent", domain, map)
    }

    /// 本机配置偏离 store 的首次观察时间（collect 时打戳，同指纹不刷新）
    static func stampLocalEdit890(_ domain: FSyncDomain890, key: String,
                                  cfgFp: String) {
        var map = stateMap890("localEditAt", domain)
        if let raw = map[key],
           raw.split(separator: "|").first.map(String.init) == cfgFp {
            return
        }
        map[key] = "\(cfgFp)|\(Date().timeIntervalSince1970)"
        saveStateMap890("localEditAt", domain, map)
    }

    static func localEditAt890(_ domain: FSyncDomain890, key: String,
                               cfgFp: String) -> Date? {
        guard let raw = stateMap890("localEditAt", domain)[key] else {
            return nil
        }
        let parts = raw.split(separator: "|").map(String.init)
        guard parts.count == 2, parts[0] == cfgFp,
              let epoch = Double(parts[1]) else { return nil }
        return Date(timeIntervalSince1970: epoch)
    }

    /// 本机配置是否已偏离且不应被 store 旧配置覆盖（895 apply 竞态）：
    /// 本机与 store 不同，且 store 仍是上次落地版（本机新改）或本机
    /// 已是上次发布版（store 是旧版），或两边都改过但本机改动不早于
    /// store 条目时间。无落地记录（首次同步）不守卫，照常应用。
    static func localCfgDiverged890(domain: FSyncDomain890, key: String,
                                    local: MediaSource,
                                    storeCfg: FSyncSourceCfg890,
                                    storeUpdatedAt: Date?) -> Bool {
        let localFp = fingerprint890(cfg890(local))
        let storeFp = fingerprint890(storeCfg)
        if localFp == storeFp { return false }
        guard let applied = appliedCfgFp890(key) else { return false }
        if storeFp == applied || localFp == applied { return true }
        if let editAt = localEditAt890(domain, key: key, cfgFp: localFp),
           let storeUpdatedAt, editAt < storeUpdatedAt {
            return false   // 两边都改、store 更新：应用 store
        }
        return true
    }

    /// 条目 ID 是否含内嵌秘密（旧版本发布的 user:pass@ / ?token= 键）：
    /// 这类键不再携带/粘性沿用，由桥接 diff 墓碑清除出同步文件。
    /// 只查 authority 段的 userinfo 与秘密 query 参数名，邮箱账号名
    /// （在 | 之后）不误伤。
    nonisolated static func keyContainsSecret890(_ key: String) -> Bool {
        let lower = key.lowercased()
        // 秘密 query 参数：?name= / &name=
        for sep in ["?", "&"] {
            var rest = lower[...]
            while let r = rest.range(of: sep) {
                let tail = rest[r.upperBound...]
                let name = tail.split(whereSeparator: {
                    $0 == "=" || $0 == "&" || $0 == "|" || $0 == "\u{1}"
                }).first.map(String.init) ?? ""
                if tail.contains("="), SyncDrive.isSecretQueryName(name) {
                    return true
                }
                rest = tail
            }
        }
        // userinfo：scheme://user:pass@ 或段首 user:pass@（段以 | 或 \u{1} 分隔）
        let segments = lower.split(whereSeparator: { $0 == "|" || $0 == "\u{1}" })
            .map(String.init)
        for seg in segments {
            let authority: Substring
            if let scheme = seg.range(of: "://") {
                let after = seg[scheme.upperBound...]
                authority = after.split(separator: "/").first ?? after[...]
            } else {
                authority = seg.split(separator: "/").first ?? seg[...]
            }
            if let at = authority.lastIndex(of: "@"),
               authority[..<at].contains(":") {
                // 段首的 dav:/smb:/src: 等前缀冒号不算 user:pass 分隔：
                // @ 之前除已知前缀外还须有冒号
                var userinfo = String(authority[..<at])
                for prefix in ["dav:", "smb:", "src:", "115:", "cloud:",
                               "split:", "vovr:", "vexc:", "vsplit:"] {
                    if userinfo.hasPrefix(prefix) {
                        userinfo = String(userinfo.dropFirst(prefix.count))
                        break
                    }
                }
                if userinfo.contains(":") { return true }
            }
        }
        return false
    }

    /// 文件/条目 id 的后半段脱敏：含 URL 形态秘密才清洗，普通路径原样
    nonisolated static func sanitizeIdRest890(_ rest: String) -> String {
        let lower = rest.lowercased()
        let looksSecret = lower.contains("://")
            || keyContainsSecret890(rest)
            || lower.contains("/token/") || lower.contains("/auth/")
            || lower.contains("api_key=") || lower.contains("token=")
        if !looksSecret {
            // 相对路径首段就是令牌名（token/<值>/…）也要脱敏
            return SyncDrive.scrubPathTokens(rest)
        }
        return cleanURL890(rest)
    }

    // MARK: 跨设备身份映射（复制自 874 identityMaps874/outKey874/musicOut874/
    // inKey874：本机源 UUID ↔ 网盘身份串；无身份源只存本机，不进同步）

    /// 895 撞键稳定消歧：同一身份键对应多个本机源（同 host+账号、
    /// 不同名）时改用组合键 src:kind|host|username|name 区分，
    /// manual 条目不会串到另一个源；组合键也完全相同（配置不可
    /// 区分）则整组不映射、条目保活待对齐，绝不任意选一个源落地。
    static func identityMaps890() -> (toId: [String: String], toLocal: [String: UUID]) {
        var byIdentity: [String: [MediaSource]] = [:]
        for s in SourceStore.shared.sources {
            guard let i = SyncDrive.identity(s) else { continue }
            byIdentity[i, default: []].append(s)
        }
        var toId: [String: String] = [:]
        var toLocal: [String: UUID] = [:]
        for (identity, group) in byIdentity {
            if group.count == 1, let s = group.first {
                toId[s.id.uuidString] = identity
                toLocal[identity] = s.id
                continue
            }
            var combos: [String: [MediaSource]] = [:]
            for s in group {
                combos["src:" + combo890(cfg890(s)), default: []].append(s)
            }
            for (comboKey, same) in combos where same.count == 1 {
                guard let s = same.first else { continue }
                toId[s.id.uuidString] = comboKey
                toLocal[comboKey] = s.id
            }
        }
        return (toId, toLocal)
    }

    nonisolated static func outKey890(_ k: String, _ m: [String: String]) -> String? {
        guard k.count > 37, k[k.index(k.startIndex, offsetBy: 36)] == ":",
              UUID(uuidString: String(k.prefix(36))) != nil else {
            // 非源 UUID 前缀的键也可能内嵌带密 URL，发布前脱敏
            return sanitizeIdRest890(k)
        }
        guard let i = m[String(k.prefix(36))] else { return nil }
        // 895：文件 id 后半段若是带 user:pass@/?token= 的 URL 先脱敏，
        // 秘密不进条目 ID（apply 侧靠本机 id 全集反查还原）
        return i + "|" + sanitizeIdRest890(String(k.dropFirst(37)))
    }

    nonisolated static func musicOut890(_ k: String, _ m: [String: String]) -> String? {
        // 只认源 UUID 前缀的曲目 id；无身份映射只存本机（脱敏后的
        // 本地 id 不能当跨设备键发布）
        guard k.count > 37, k[k.index(k.startIndex, offsetBy: 36)] == ":",
              UUID(uuidString: String(k.prefix(36))) != nil,
              let o = outKey890(k, m), o != k else { return nil }
        return o
    }

    nonisolated static func inKey890(_ k: String, _ m: [String: UUID]) -> String? {
        guard let bar = k.firstIndex(of: "|"),
              k.hasPrefix("115:") || k.hasPrefix("dav:")
                || k.hasPrefix("smb:") || k.hasPrefix("cloud:")
                || k.hasPrefix("src:")
        else { return k }
        var cut = k.endIndex
        while let r = k[..<cut].lastIndex(of: "|"), r >= bar {
            if let u = m[String(k[..<r])] {
                return u.uuidString + ":" + k[k.index(after: r)...]
            }
            cut = r
        }
        return nil
    }

    /// 脱敏后的本机 id 还原：apply 重建的 id（源UUID:脱敏后半段）若
    /// 不在本机已知 id 全集里，按脱敏形态反查原始 id；查不到原样返回
    /// （签名排除等兜底仍可生效）。全集由调用方按域提供。
    nonisolated static func restoreLocalId890(_ local: String,
                                              universe: Set<String>) -> String {
        if universe.contains(local) { return local }
        guard local.count > 37,
              local[local.index(local.startIndex, offsetBy: 36)] == ":"
        else { return local }
        let prefix = String(local.prefix(37))
        let rest = String(local.dropFirst(37))
        var hit: String?
        for candidate in universe where candidate.hasPrefix(prefix) {
            if sanitizeIdRest890(String(candidate.dropFirst(37))) == rest {
                if hit != nil { return local }   // 反查撞键不猜
                hit = candidate
            }
        }
        return hit ?? local
    }

    /// URL 脱敏（895 补全）：剥 user:pass@（含无 scheme 写法）、全部
    /// 秘密类 query 参数（pass/pwd/x-emby-token/refresh_token 等，
    /// 口径与 SyncDrive.isSecretQueryName 一致）、fragment 与路径
    /// 令牌段。解析失败时走字符串手术兜底，绝不原样返回含密串。
    nonisolated static func cleanURL890(_ raw: String) -> String {
        var h = raw.trimmed
        if !h.contains("://"), let at = h.lastIndex(of: "@"),
           h[..<at].contains(":") {
            // 无 scheme 的 user:pass@host 写法：只剥 authority 段的
            // userinfo（@ 在首个 / 之后的是路径内容，不动）
            let slash = h.firstIndex(of: "/") ?? h.endIndex
            if at < slash {
                h = String(h[h.index(after: at)...])
            }
        }
        let hadScheme = h.contains("://")
        let withScheme = hadScheme ? h : "https://" + h
        if var c = URLComponents(string: withScheme) {
            c.user = nil
            c.password = nil
            c.fragment = nil
            if let items = c.queryItems {
                let kept = items.filter {
                    !SyncDrive.isSecretQueryName($0.name)
                }
                c.queryItems = kept.isEmpty ? nil : kept
            }
            c.path = SyncDrive.scrubPathTokens(c.path)
            if let out = c.string {
                return hadScheme ? out
                    : String(out.dropFirst("https://".count))
            }
        }
        // 解析失败兜底：字符串手术剥 fragment / 秘密 query / userinfo /
        // 路径令牌；仍含 authority @ 的直接截到 @ 之后，宁可地址
        // 不可用也不把含密串原样写进同步文件
        var t = h
        if let hash = t.firstIndex(of: "#") { t = String(t[..<hash]) }
        if let q = t.firstIndex(of: "?") {
            let head = String(t[..<q])
            let query = String(t[t.index(after: q)...])
            let kept = query.split(separator: "&", omittingEmptySubsequences: true)
                .map(String.init)
                .filter { pair in
                    let name = pair.split(separator: "=", maxSplits: 1)
                        .first.map(String.init) ?? pair
                    return !SyncDrive.isSecretQueryName(name)
                }
            t = kept.isEmpty ? head : head + "?" + kept.joined(separator: "&")
        }
        let authorityStart: String.Index
        if let scheme = t.range(of: "://") {
            authorityStart = scheme.upperBound
        } else {
            authorityStart = t.startIndex
        }
        let authorityEnd = t[authorityStart...].firstIndex(of: "/") ?? t.endIndex
        if let at = t[authorityStart..<authorityEnd].lastIndex(of: "@") {
            t = String(t[..<authorityStart]) + String(t[t.index(after: at)...])
        }
        return SyncDrive.scrubPathTokens(t)
    }

    // MARK: 触发观察（manual UD 快照 / library 扫描结束+文件夹收藏）

    static func startObservers890() {
        let obs = FSyncDomains890CObserve.shared
        guard !obs.started890 else { return }
        obs.started890 = true
        obs.manualSnapshot890 = manualSnapshot890()
        // manual 影视手动成果/别名/地区/照片/专辑合并没有 objectWillChange，
        // 靠 UD 变化后比对快照（同 875 manualSnapshot875 接线口径）；防抖 2 秒
        // 合并一串 UD 写，apply 回写触发的快照变化只多跑一轮无 diff 的导出
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { _ in Task { @MainActor in scheduleManualCheck890() } }
            .store(in: &obs.cancellables890)
        // 扫库结束（scanning true→false）防抖导出；扫描中途不推，免得把
        // 扫一半的片库发出去（collect 扫描中也返回 nil 双保险）
        LibraryStore.shared.$scanning.dropFirst()
            .filter { !$0 }
            .sink { _ in Task { @MainActor in scheduleExport890(delay: 5) } }
            .store(in: &obs.cancellables890)
        FolderFavorites.shared.objectWillChange
            .sink { _ in Task { @MainActor in scheduleExport890(delay: 5) } }
            .store(in: &obs.cancellables890)
        // 952 音乐/有声书文件夹增删改类型 → 防抖导出（只盯 folders，
        // 扫描进度变化不触发）；阅读文件夹靠桥接层 ReadingStore 触发
        for store in MusicStore.stores {
            store.$folders.dropFirst()
                .sink { _ in Task { @MainActor in scheduleExport890(delay: 5) } }
                .store(in: &obs.cancellables890)
        }
    }

    static func scheduleManualCheck890() {
        let obs = FSyncDomains890CObserve.shared
        obs.manualTask890?.cancel()
        obs.manualTask890 = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            let now = manualSnapshot890()
            guard now != obs.manualSnapshot890 else { return }
            obs.manualSnapshot890 = now
            let bridge = FSyncBridge890.shared
            guard bridge.engine.isConnected, bridge.domainEnabled890(.manual) else { return }
            await bridge.engine.exportNow()
        }
    }

    static func scheduleExport890(delay: UInt64) {
        let obs = FSyncDomains890CObserve.shared
        obs.libraryTask890?.cancel()
        obs.libraryTask890 = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard !Task.isCancelled else { return }
            obs.manualSnapshot890 = manualSnapshot890()
            let bridge = FSyncBridge890.shared
            guard bridge.engine.isConnected, bridge.domainEnabled890(.library) || bridge.domainEnabled890(.folders) else { return }
            await bridge.engine.exportNow()
        }
    }

    /// manual 相关 UD 键快照（复制自 875 manualSnapshot875）
    static func manualSnapshot890() -> String {
        let keys = ["lib.overrides", "lib.excluded", "lib.excludedSig", "lib.splitFiles",
                    "music.artistAlias", "music.artistAliasManual", "music.artistAliasBlock",
                    "music.albumMerge", "music.region.artist", "music.region.album",
                    "artist.photo.manual"]
        var parts: [String] = []
        for k in keys {
            guard let v = d.object(forKey: k) else { parts.append(k + "=-"); continue }
            if let data = v as? Data {
                parts.append("\(k)=\(data.count):\(fnv890(data))")
            } else if let arr = v as? [String] {
                parts.append(k + "=" + arr.sorted().joined(separator: ","))
            } else if let dict = v as? [String: String] {
                let body = dict.keys.sorted()
                    .map { $0 + ":" + (dict[$0] ?? "") }
                    .joined(separator: ",")
                parts.append(k + "=" + body)
            } else {
                parts.append(k + "=" + String(describing: v))
            }
        }
        return parts.joined(separator: ";")
    }
}


// 955：manual/sources/login/library 三域 extension 拆到 FSyncManual955/FSyncSources955/FSyncLibrary955.swift（降单文件编译峰值，逻辑不变）
