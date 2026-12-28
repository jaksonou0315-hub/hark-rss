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
private enum FSyncDomains890C {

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

// MARK: - sources / login / loginRotate 共用（875D 脱敏与对齐键，口径不变）
// 红线：sources 逐字段白名单拷贝，绝不整 struct 编码 MediaSource，任何情况
// 不含 password/token/refreshToken/cookie/clientSecret/secretKey；
// login/loginRotate 只在域开启时被桥接层调用（默认关、关域撤回在桥接层）。

@MainActor
extension FSyncDomains890C {

    /// 无轮换档：账密/cookie/长效 refresh_token，双机共用不会互相顶掉
    static var loginKinds890: Set<SourceKind> {
        [.smb, .webdav, .cd2, .emby, .jellyfin, .pan123, .pcloud, .pan115, .dropbox]
    }
    /// 轮换档：refresh_token 一次性轮换（光鸭/阿里/夸克/Box）或刷新即换新
    /// （OneDrive/Yandex/百度），刷新前拉、刷新后推（桥接层钩子）、按
    /// refreshedAt 判新旧
    static var rotateKinds890: Set<SourceKind> {
        [.guangya, .aliyun, .quark, .onedrive, .box, .baidu, .yandex]
    }

    /// 脱敏 extra 白名单（非凭据）：clientId/appKey 是开发者应用 id 不是密钥，
    /// 带上别台才能直接走重登流程；clientSecret/secretKey/cookie/deviceId/
    /// refreshURL（可能带 token 参数）绝不在此列。autoScan 等本机偏好不带。
    static func cfgExtraKeys890(_ kind: SourceKind) -> [String] {
        switch kind {
        case .smb: return ["domain"]
        case .webdav, .cd2: return ["davTimeout832"]   // davInsecure832 关 TLS 校验不扩散到别台
        case .pcloud: return ["region"]
        case .quark, .guangya: return ["linkMode"] + (kind == .guangya ? ["clientId"] : [])
        case .aliyun, .box: return ["clientId"]
        case .baidu: return ["appKey"]
        default: return []
        }
    }

    /// 轮换档成套搬的 extra（凭据类，只进 loginRotate 域）
    static func rotateSecretKeys890(_ kind: SourceKind) -> [String] {
        switch kind {
        case .aliyun: return ["clientId", "clientSecret", "refreshURL"]
        case .baidu: return ["appKey", "secretKey"]
        case .box: return ["clientId", "clientSecret"]
        case .quark: return ["deviceId"]
        case .guangya: return ["deviceId", "clientId"]
        default: return []
        }
    }

    static func cfg890(_ s: MediaSource) -> FSyncSourceCfg890 {
        var extra: [String: String] = [:]
        for k in cfgExtraKeys890(s.kind) {
            if let v = s.extra[k], !v.isEmpty { extra[k] = v }
        }
        let username = s.kind == .guangya ? (s.extra["phone"] ?? s.username) : s.username
        // host 里可能嵌 user:pass@ 或带 token 的 query，脱敏时剥掉
        return FSyncSourceCfg890(kind: s.kind.rawValue,
                                 name: s.name.trimmed.isEmpty ? s.kind.title : s.name,
                                 host: normalizedCfgHost890(s.host),
                                 username: username,
                                 extra: extra)
    }

    /// 清全部秘密（895 Critical5）：password/token/refreshToken/
    /// userId/tokenExpiry + extra 里的 cookie/clientSecret/secretKey/
    /// deviceId/refreshURL，一个不留。非秘密 extra（domain/region/
    /// clientId 等）保留。
    static func clearingAllSecrets890(_ s: MediaSource) -> MediaSource {
        var s = s
        s.password = ""
        s.token = ""
        s.refreshToken = ""
        s.userId = ""
        s.tokenExpiry = nil
        s.extra["cookie"] = nil
        s.extra["clientSecret"] = nil
        s.extra["secretKey"] = nil
        s.extra["deviceId"] = nil
        s.extra["refreshURL"] = nil
        return s
    }

    /// 远端 cfg 落地前再脱敏一遍：旧版本别台可能发来含密 host 或
    /// 白名单外 extra（含秘密键），一律剥掉再应用/匹配
    static func sanitizedCfg890(_ cfg: FSyncSourceCfg890) -> FSyncSourceCfg890 {
        var cfg = cfg
        cfg.host = normalizedCfgHost890(cfg.host)
        if let kind = SourceKind(rawValue: cfg.kind) {
            let allowed = Set(cfgExtraKeys890(kind))
            cfg.extra = cfg.extra.filter { allowed.contains($0.key) }
        } else {
            cfg.extra = [:]
        }
        return cfg
    }

    /// cfg host 规范化：脱敏 + 去尾斜杠，避免仅尾斜杠差异被判
    /// 改 host 而误清全部秘密
    nonisolated static func normalizedCfgHost890(_ host: String) -> String {
        var h = cleanURL890(host)
        while h.hasSuffix("/") { h.removeLast() }
        return h
    }

    /// 把脱敏配置应用到已有源：只动非凭据字段，本机凭据与其它 extra 原样保留。
    /// 例外（895 Critical5）：host 或账号变了，旧秘密全部作废——旧
    /// password/refreshToken/cookie/clientSecret 等绝不发到新 host/
    /// 新账号；login/loginRotate 域随后会用新凭据回填（顺序在后）。
    static func applyingCfg890(_ cfg: FSyncSourceCfg890, to s: MediaSource) -> MediaSource {
        var s = s
        let hostChanged = !s.host.isEmpty
            && normalizedCfgHost890(s.host) != cfg.host
        let userChanged = !s.username.trimmed.isEmpty
            && !cfg.username.trimmed.isEmpty
            && s.username.trimmed.lowercased()
                != cfg.username.trimmed.lowercased()
        if hostChanged || userChanged {
            s = clearingAllSecrets890(s)
        }
        s.name = cfg.name
        s.host = cfg.host
        s.username = cfg.username
        if s.kind == .guangya, !cfg.username.isEmpty { s.extra["phone"] = cfg.username }
        for k in cfgExtraKeys890(s.kind) {
            if let v = cfg.extra[k] { s.extra[k] = v } else { s.extra[k] = nil }
        }
        return s
    }

    static func placeholder890(_ cfg: FSyncSourceCfg890) -> MediaSource? {
        guard let kind = SourceKind(rawValue: cfg.kind), kind != .local else { return nil }
        var s = MediaSource(kind: kind, name: cfg.name)
        s = applyingCfg890(cfg, to: s)
        // 标记同步创建（沿用 875 标记键，认得出 875 时期建的占位源）：
        // 删源墓碑只级联删这类源，用户手动建的源不被远端删
        s.extra["icsync875placeholder"] = "1"
        return s
    }

    static func hasCred890(_ s: MediaSource) -> Bool {
        !s.password.isEmpty || !s.token.isEmpty || !s.refreshToken.isEmpty
            || !(s.extra["cookie"] ?? "").isEmpty
            || !(s.extra["clientSecret"] ?? "").isEmpty
            || !(s.extra["secretKey"] ?? "").isEmpty
    }

    // MARK: 对齐键
    // SyncDrive.identity 有则用之（115 uid / dav host|user / smb host|user /
    // cloud:kind:账号uid）。无身份（夸克/光鸭/Emby/Jellyfin 及 uid 未解析的
    // 账号型网盘）用组合键 kind|host|username|name：Emby/Jellyfin 靠
    // host+username，光鸭 username 槽放手机号，夸克 host/username 皆空只能
    // 靠 name 区分（同名多账号撞键，宁可待对齐也不对错账号）。

    nonisolated static func combo890(_ cfg: FSyncSourceCfg890) -> String {
        var host = cfg.host.trimmed.lowercased()
        while host.hasSuffix("/") { host.removeLast() }
        let user = cfg.username.trimmed.lowercased()
        return "\(cfg.kind)|\(host)|\(user)|\(cfg.name.trimmed)"
    }

    static func key890(_ s: MediaSource) -> String? {
        if s.kind == .local { return nil }
        if let identity = SyncDrive.identity(s) { return identity }
        return "src:" + combo890(cfg890(s))
    }

    /// 本机源 → 本轮条目键。store 存活里已有同组合键条目时沿用它的键
    /// （粘性），避免 uid 解析前后键漂移造成墓碑+新建 churn；改名/改址时
    /// 同 kind+host+账号或同 kind+名+账号的存活条目唯一则沿用旧键原地更新。
    static func resolvedKey890(_ s: MediaSource,
                               knownAlive: [String: FSyncSourceCfg890]) -> String? {
        guard let own = key890(s) else { return nil }
        let mine = cfg890(s)
        let combo = combo890(mine)
        var aliases: [String] = []
        for (k, cfg) in knownAlive where combo890(cfg) == combo {
            // 895：含密旧键不粘性沿用，改发脱敏新键，旧键墓碑清除
            if !keyContainsSecret890(k) { aliases.append(k) }
        }
        if aliases.isEmpty {
            var partial: [String] = []
            for (k, cfg) in knownAlive {
                guard cfg.kind == mine.kind, cfg.username == mine.username,
                      !keyContainsSecret890(k) else { continue }
                if cfg.host == mine.host || cfg.name == mine.name {
                    partial.append(k)
                }
            }
            if partial.count == 1 { return partial[0] }
            return own
        }
        // 身份键优先于组合键，其余字典序，保证双机选键一致
        aliases.sort { a, b in
            let ai = a.hasPrefix("src:") ? 1 : 0
            let bi = b.hasPrefix("src:") ? 1 : 0
            return ai != bi ? ai < bi : a < b
        }
        return aliases[0]
    }

    /// 条目 → 本机源：先别名表（store 键→源），再组合键，再计算键
    static func match890(key: String, cfg: FSyncSourceCfg890?,
                         alias: [String: UUID]) -> MediaSource? {
        let store = SourceStore.shared
        if let id = alias[key], let s = store.source(id) { return s }
        if let cfg {
            let combo = combo890(cfg)
            let hits = store.sources.filter {
                $0.kind.rawValue == cfg.kind && combo890(cfg890($0)) == combo
            }
            // 弱键撞键（夸克同名多账号）：宁可待对齐也不把凭据填错账号
            if hits.count == 1 { return hits[0] }
            if hits.count > 1 { return nil }
        }
        // 895 撞键：同键多源时不任意选一个（墓碑/凭据会落错源），
        // 返回 nil 待对齐，靠 cfg 组合键消歧的那条路在上面已走过
        let keyHits = store.sources.filter { key890($0) == key }
        return keyHits.count == 1 ? keyHits[0] : nil
    }

    static func aliasMap890(knownAlive: [String: FSyncSourceCfg890]) -> [String: UUID] {
        var map: [String: UUID] = [:]
        var ambiguous: Set<String> = []
        for s in SourceStore.shared.sources {
            guard let k = key890(s) else { continue }
            if let old = map[k], old != s.id {
                ambiguous.insert(k)
                map[k] = nil
            } else if !ambiguous.contains(k) {
                map[k] = s.id
            }
        }
        for (k, cfg) in knownAlive {
            guard let s = match890(key: k, cfg: cfg, alias: map) else { continue }
            map[k] = s.id
        }
        return map
    }

    /// 895 collect 撞键稳定消歧：一组源算出同一条目键时，组合键
    /// 可区分的改用各自组合键发布（与 store 已有条目组合键精确
    /// 命中者保留原键，避免无谓迁移）；组合键也相同的整组标记
    /// ambiguous，collect 整键保活携带、不发布也不打墓碑。
    /// 返回 (源UUID→条目键, ambiguous 基础键集)。
    static func collectKeys890(sources: [MediaSource],
                               knownCfg: [String: FSyncSourceCfg890])
        -> (keyById: [UUID: String], ambiguous: Set<String>) {
        var baseById: [UUID: String] = [:]
        var groups: [String: [MediaSource]] = [:]
        for s in sources {
            guard let k = resolvedKey890(s, knownAlive: knownCfg) else {
                continue
            }
            baseById[s.id] = k
            groups[k, default: []].append(s)
        }
        var keyById: [UUID: String] = [:]
        var ambiguous: Set<String> = []
        for (base, group) in groups {
            if group.count == 1, let s = group.first {
                keyById[s.id] = base
                continue
            }
            var combos: [String: [MediaSource]] = [:]
            for s in group {
                combos[combo890(cfg890(s)), default: []].append(s)
            }
            if combos.values.contains(where: { $0.count > 1 }) {
                ambiguous.insert(base)
                continue
            }
            for s in group {
                let combo = combo890(cfg890(s))
                // store 已有条目与本源组合键精确命中：保留那个键
                var sticky: [String] = []
                for (k, cfg) in knownCfg
                where combo890(cfg) == combo && !keyContainsSecret890(k) {
                    sticky.append(k)
                }
                sticky.sort { a, b in
                    let ai = a.hasPrefix("src:") ? 1 : 0
                    let bi = b.hasPrefix("src:") ? 1 : 0
                    return ai != bi ? ai < bi : a < b
                }
                keyById[s.id] = sticky.first ?? ("src:" + combo)
            }
            // 消歧后仍撞（理论上不会）：整组保活，不冒险发布
            let assigned = group.compactMap { keyById[$0.id] }
            if Set(assigned).count != assigned.count {
                for s in group { keyById[s.id] = nil }
                ambiguous.insert(base)
            }
        }
        return (keyById, ambiguous)
    }

    /// cfg 指纹（895 改哈希：旧版返回 JSON 原文，name/host 含 |
    /// 时 lastApplied/意图记录的 | 分隔解析会错位；哈希也避免
    /// 把配置原文存进本机状态表）
    static func fingerprint890(_ cfg: FSyncSourceCfg890) -> String {
        fingerprintOf890(payload890(cfg) ?? "")
    }

    /// 墓碑抑制表（沿用 875 键）：远端删源但本机是手动建的已登录源时保留源、
    /// 记住指纹，配置没再改就不重新发布，免得删源在别台复活成占位源
    static func suppressed890() -> [String: String] {
        d.dictionary(forKey: "icsync875d.suppressed.sources") as? [String: String] ?? [:]
    }

    static func saveSuppressed890(_ suppressed: [String: String]) {
        guard suppressed890() != suppressed else { return }
        d.set(suppressed, forKey: "icsync875d.suppressed.sources")
    }

    /// 轮换刷新时间记录（沿用 875 键，只存时间不存凭据）
    static func refreshedAt890(_ id: UUID) -> Date? {
        let map = d.dictionary(forKey: "icsync875d.refreshedAt") as? [String: Double]
        return map?[id.uuidString].map { Date(timeIntervalSince1970: $0) }
    }

    static func recordRefreshed890(_ id: UUID, at date: Date = Date()) {
        var map = d.dictionary(forKey: "icsync875d.refreshedAt") as? [String: Double] ?? [:]
        map[id.uuidString] = date.timeIntervalSince1970
        d.set(map, forKey: "icsync875d.refreshedAt")
    }

    /// 本轮可收集的源键全集（owned 修剪用，不含抑制过滤；
    /// 撞键消歧口径与 collect 一致，ambiguous 基础键也算可收集，
    /// 免得 owned 修剪把保活中的撞键条目误判成本机删除）
    static func collectableKeys890(knownAlive: [String: FSyncSourceCfg890],
                                   kinds: Set<SourceKind>? = nil) -> Set<String> {
        let sources = SourceStore.shared.sources.filter {
            $0.kind != .local && (kinds?.contains($0.kind) ?? true)
        }
        let (keyById, ambiguous) = collectKeys890(sources: sources,
                                                  knownCfg: knownAlive)
        return Set(keyById.values).union(ambiguous)
    }
}

// MARK: - sources 域（来源配置脱敏，默认开）

@MainActor
extension FSyncDomains890C {

    static func collectSources890() -> [String: String]? {
        // 源列表还没恢复（读失败/启动中）：跳过本轮，不把别台条目墓碑掉
        guard SourceStore.shared.restored else { return nil }
        // 待登录标记清除：占位源已有凭据就摘标记
        for s in SourceStore.shared.sources
        where s.extra["icsync875placeholder"] == "1" && hasCred890(s) {
            var c = s
            c.extra["icsync875placeholder"] = nil
            SourceStore.shared.upsert(c)
        }
        let storeAlive = storeAlivePayloads890(.sources)
        var knownAlive: [String: FSyncSourceCfg890] = [:]
        for (k, payload) in storeAlive {
            if let cfg = decode890(payload, as: FSyncSourceCfg890.self) {
                knownAlive[k] = sanitizedCfg890(cfg)
            }
        }
        let sources = SourceStore.shared.sources.filter { $0.kind != .local }
        // 895 撞键稳定消歧：可区分的各发组合键，不可区分的整键保活
        let (keyById, ambiguous) = collectKeys890(sources: sources,
                                                  knownCfg: knownAlive)
        var suppressed = suppressed890()
        var current: [String: FSyncSourceCfg890] = [:]
        var suppressedKeys: Set<String> = []
        var lastApplied = lastApplied890(.sources)
        for s in sources {
            guard let k = keyById[s.id] else { continue }
            let cfg = cfg890(s)
            let cfgFp = fingerprint890(cfg)
            // 抑制表旧值是 cfg JSON 原文，一并认，免得升级后抑制失效复活
            if let fp = suppressed[k],
               fp == cfgFp || fp == (payload890(cfg) ?? "") {
                suppressedKeys.insert(k)
                continue
            }
            suppressed[k] = nil
            current[k] = cfg
            // 本机配置偏离 store 时打戳（apply 两边都改时判新旧）
            if let storeCfg = knownAlive[k],
               fingerprint890(storeCfg) != cfgFp {
                stampLocalEdit890(.sources, key: k, cfgFp: cfgFp)
            }
            lastApplied[k] = cfgFp + "|" + s.id.uuidString
            // 源还在/已重建：旧删除意图作废（新源 UUID 不同时尤其）
            if let intent = parseIntent890(deletedIntent890(.sources)[k]),
               intent.sourceId != s.id.uuidString {
                clearDeletedIntent890(.sources, key: k)
            }
        }
        // 抑制表修剪：源已不在本机的抑制记录清掉，免得日后重加同
        // 配置源被永久抑制发布
        let collectable = Set(keyById.values).union(ambiguous)
        suppressed = suppressed.filter { collectable.contains($0.key) }
        saveSuppressed890(suppressed)
        var out: [String: String] = [:]
        for (k, cfg) in current {
            if let payload = payload890(cfg) { out[k] = payload }
        }
        // 保活/墓碑判定（895）：没落地过的 verbatim 携带；撞键与
        // 抑制中的整键携带不打墓碑；本机真删源（owned 过、源已不在、
        // store 条目仍是上次落地版）才放行墓碑传播删除；store 条目
        // 已被别台改过（指纹不同）则携带等 apply 重建，不误删新版；
        // 含密旧键不携带，墓碑清出同步文件
        let owned = ownedKeys890(.sources)
        let intents = deletedIntent890(.sources)
        for (k, payload) in storeAlive where out[k] == nil {
            if keyContainsSecret890(k) { continue }
            if ambiguous.contains(k) || suppressedKeys.contains(k) {
                out[k] = payload
                continue
            }
            let storeFp = knownAlive[k].map { fingerprint890($0) }
                ?? fingerprintOf890(payload)
            if let intent = parseIntent890(intents[k]), intent.fp == storeFp {
                continue   // 本机删除意图：墓碑传播
            }
            if owned.contains(k), !collectable.contains(k) {
                let appliedFp = parseLastApplied890(lastApplied[k])?.fp
                if appliedFp == nil || appliedFp == storeFp {
                    recordDeletedIntent890(
                        .sources, key: k, fp: storeFp,
                        sourceId: parseLastApplied890(lastApplied[k])?.sourceId)
                    continue   // 本机真删源：墓碑传播
                }
            }
            out[k] = payload
        }
        // owned/lastApplied 修剪到仍相关键，防陈旧记录误伤日后重加
        var nextOwned = owned.intersection(
            Set(storeAlive.keys).union(current.keys).union(ambiguous))
        nextOwned.formUnion(current.keys)
        saveOwnedKeys890(.sources, nextOwned)
        lastApplied = lastApplied.filter {
            storeAlive[$0.key] != nil || current[$0.key] != nil
        }
        saveLastApplied890(.sources, lastApplied)
        return out
    }

    static func applySources890(_ map: [String: String?]) {
        // 源没恢复时不回写：占位源 upsert 会把钥匙串源表覆盖成只剩占位
        guard SourceStore.shared.restored else { return }
        guard !applyUnchanged890(.sources, map) else { return }
        let (rawAlive, tombstones) = splitApply890(map, as: FSyncSourceCfg890.self)
        var alive: [String: FSyncSourceCfg890] = [:]
        for (k, cfg) in rawAlive { alive[k] = sanitizedCfg890(cfg) }
        let alias = aliasMap890(knownAlive: alive)
        let updatedAt = storeUpdatedAt890(.sources)
        var suppressed = suppressed890()
        var landed: Set<String> = []
        var lastApplied = lastApplied890(.sources)
        // 先应用存活条目，再处理墓碑；墓碑若与另一存活条目指向同一源则跳过
        // （键迁移收敛期两条并存，不能把刚填好凭据的源删掉）
        for (k, cfg) in alive {
            let cfgFp = fingerprint890(cfg)
            if let local = match890(key: k, cfg: cfg, alias: alias) {
                // 895 apply 竞态：本机已改配置、store 还是旧版时不覆盖
                // 本机修改（collect 会把本机版发布出去）
                if localCfgDiverged890(domain: .sources, key: k, local: local,
                                       storeCfg: cfg,
                                       storeUpdatedAt: updatedAt[k]) {
                    landed.insert(k)
                    continue
                }
                let updated = applyingCfg890(cfg, to: local)
                if updated != local { SourceStore.shared.upsert(updated) }
                lastApplied[k] = cfgFp + "|" + local.id.uuidString
                clearDeletedIntent890(.sources, key: k)
                landed.insert(k)
            } else {
                // 895：本机删过这个源且 store 条目没变过，不重建占位，
                // 删除意图留给 collect 打墓碑传播；别台改过配置
                // （指纹不同）才按新版重建
                let intent = parseIntent890(deletedIntent890(.sources)[k])
                let applied = parseLastApplied890(lastApplied[k])
                let wasLanded = applied != nil
                    || ownedKeys890(.sources).contains(k)
                if (intent != nil && intent?.fp == cfgFp)
                    || (wasLanded && applied?.fp == cfgFp) {
                    if intent == nil {
                        recordDeletedIntent890(.sources, key: k, fp: cfgFp,
                                               sourceId: applied?.sourceId)
                    }
                    landed.insert(k)   // 保留 owned，collect 才能墓碑
                    continue
                }
                if let ph = placeholder890(cfg) {
                    // 待登录占位源，未登录徽标+编辑页重登
                    SourceStore.shared.upsert(ph)
                    lastApplied[k] = cfgFp + "|" + ph.id.uuidString
                    clearDeletedIntent890(.sources, key: k)
                    landed.insert(k)
                }
            }
        }
        for k in tombstones {
            lastApplied[k] = nil
            clearDeletedIntent890(.sources, key: k)
            guard let local = match890(key: k, cfg: nil, alias: alias) else { continue }
            var aliveElsewhere = false
            for (ok, ocfg) in alive where ok != k {
                if match890(key: ok, cfg: ocfg, alias: alias)?.id == local.id {
                    aliveElsewhere = true
                    break
                }
            }
            if aliveElsewhere { continue }
            let isPlaceholder = local.extra["icsync875placeholder"] == "1"
            let hasFolders = LibraryStore.shared.folders.contains { $0.sourceId == local.id }
            if isPlaceholder && !hasCred890(local) && !hasFolders {
                SourceStore.shared.remove(local)
            } else {
                // 手动建的/已登录的/已有媒体库文件夹的源不被远端级联删，
                // 只抑制重新发布；用户改配置后指纹变化会自动恢复同步
                suppressed[k] = fingerprint890(cfg890(local))
            }
        }
        saveSuppressed890(suppressed)
        saveLastApplied890(.sources, lastApplied)
        // owned = 本轮落地 + 本机现可收集键，墓碑移出、陈旧键修剪；
        // 待对齐/删除意图中的存活键保留 owned，防 collect 误携带复活
        var owned = landed.union(collectableKeys890(knownAlive: alive))
        owned.formUnion(ownedKeys890(.sources).intersection(Set(alive.keys)))
        owned.subtract(tombstones)
        saveOwnedKeys890(.sources, owned)
    }
}

// MARK: - login 域（网盘登录·无轮换档，默认关，桥接层管开关与撤回）

@MainActor
extension FSyncDomains890C {

    static func loginValue890(_ s: MediaSource) -> FSyncLogin890? {
        let cfg = cfg890(s)
        switch s.kind {
        case .smb, .webdav, .cd2:
            // 访客/匿名也算配置：用户名或密码任一非空才同步
            guard !s.username.isEmpty || !s.password.isEmpty else { return nil }
            return FSyncLogin890(cfg: cfg, password: s.password)
        case .emby, .jellyfin:
            // 只同步账密，不同步 token/userId：别台用账密重新登录拿自己的 token
            guard !s.username.isEmpty else { return nil }
            return FSyncLogin890(cfg: cfg, password: s.password)
        case .pan123, .pcloud:
            guard !s.password.isEmpty else { return nil }
            return FSyncLogin890(cfg: cfg, password: s.password)
        case .pan115:
            let cookie = s.extra["cookie"] ?? ""
            guard !cookie.isEmpty else { return nil }
            return FSyncLogin890(cfg: cfg, cookie: cookie)
        case .dropbox:
            guard !s.refreshToken.isEmpty else { return nil }
            return FSyncLogin890(cfg: cfg, refreshToken: s.refreshToken)
        default:
            return nil
        }
    }

    /// 把无轮换凭据写进源；密码/令牌真变了才清旧 token 强制重新登录
    static func applyingLogin890(_ v: FSyncLogin890, to s: MediaSource) -> MediaSource {
        var s = applyingCfg890(v.cfg, to: s)
        switch s.kind {
        case .smb, .webdav, .cd2:
            s.password = v.password ?? s.password
        case .emby, .jellyfin, .pan123, .pcloud:
            if let p = v.password, p != s.password {
                s.password = p
                s.token = ""
                s.userId = ""
                s.tokenExpiry = nil
            }
        case .pan115:
            if let c = v.cookie { s.extra["cookie"] = c }
        case .dropbox:
            if let rt = v.refreshToken, rt != s.refreshToken {
                s.refreshToken = rt
                s.token = ""
                s.tokenExpiry = nil
            }
        default:
            break
        }
        return s
    }

    /// 退出登录/删源墓碑应用：只清全部秘密，源配置本身保留（变回待登录占位）
    static func clearingCred890(_ s: MediaSource) -> MediaSource {
        clearingAllSecrets890(s)
    }

    /// 本机凭据是否与 login 条目一致（判本机退出登录/手动改密后
    /// 不被旧条目回填；只比该 kind 真正同步的字段）
    static func loginCredMatches890(_ v: FSyncLogin890,
                                    _ s: MediaSource) -> Bool {
        switch s.kind {
        case .pan115:
            return (s.extra["cookie"] ?? "") == (v.cookie ?? "")
        case .dropbox:
            return s.refreshToken == (v.refreshToken ?? "")
        default:
            return s.password == (v.password ?? "")
        }
    }

    static func collectLogin890() -> [String: String]? {
        guard SourceStore.shared.restored else { return nil }
        let storeAlive = storeAlivePayloads890(.login)
        var knownCfg: [String: FSyncSourceCfg890] = [:]
        for (k, payload) in storeAlive {
            if let v = decode890(payload, as: FSyncLogin890.self) {
                knownCfg[k] = sanitizedCfg890(v.cfg)
            }
        }
        let sources = SourceStore.shared.sources
            .filter { loginKinds890.contains($0.kind) }
        // 895 撞键稳定消歧：可区分的各发组合键（凭据填对账号），
        // 不可区分的整键保活携带，绝不打墓碑清别台凭据
        let (keyById, ambiguous) = collectKeys890(sources: sources,
                                                  knownCfg: knownCfg)
        var current: [String: FSyncLogin890] = [:]
        var lastApplied = lastApplied890(.login)
        for s in sources {
            guard let k = keyById[s.id], let v = loginValue890(s) else {
                continue
            }
            current[k] = v
            if let payload = payload890(v) {
                lastApplied[k] = fingerprintOf890(payload) + "|"
                    + fingerprint890(v.cfg) + "|" + s.id.uuidString
            }
            if let intent = parseIntent890(deletedIntent890(.login)[k]),
               intent.sourceId != s.id.uuidString {
                clearDeletedIntent890(.login, key: k)
            }
        }
        var out: [String: String] = [:]
        for (k, v) in current {
            if let payload = payload890(v) { out[k] = payload }
        }
        // 保活携带 verbatim：payload 与 store 原串相同，桥接 diff 不重写、
        // 条目 device 不变，别台凭据不会被本机转发发布（875 C4 口径）。
        // 895 判定：撞键整键携带；本机退出登录/删源（owned 过、当前
        // 无凭据条目、store 仍是上次落地版）才放行墓碑清别台凭据；
        // store 已被别台改过则携带等 apply；含密旧键不携带清出文件
        let owned = ownedKeys890(.login)
        let intents = deletedIntent890(.login)
        for (k, payload) in storeAlive where out[k] == nil {
            if keyContainsSecret890(k) { continue }
            if ambiguous.contains(k) {
                out[k] = payload
                continue
            }
            let storeFp = fingerprintOf890(payload)
            if let intent = parseIntent890(intents[k]), intent.fp == storeFp {
                continue
            }
            if owned.contains(k) {
                let appliedFp = parseLastApplied890(lastApplied[k])?.fp
                if appliedFp == nil || appliedFp == storeFp {
                    recordDeletedIntent890(
                        .login, key: k, fp: storeFp,
                        sourceId: parseLastApplied890(lastApplied[k])?.sourceId)
                    continue   // 退出登录/删源：墓碑传播清凭据
                }
            }
            out[k] = payload
        }
        var nextOwned = owned.intersection(
            Set(storeAlive.keys).union(current.keys).union(ambiguous))
        nextOwned.formUnion(current.keys)
        saveOwnedKeys890(.login, nextOwned)
        lastApplied = lastApplied.filter {
            storeAlive[$0.key] != nil || current[$0.key] != nil
        }
        saveLastApplied890(.login, lastApplied)
        return out
    }

    static func applyLogin890(_ map: [String: String?]) {
        guard SourceStore.shared.restored else { return }
        guard !applyUnchanged890(.login, map) else { return }
        let (rawAlive, tombstones) = splitApply890(map, as: FSyncLogin890.self)
        var alive: [String: FSyncLogin890] = [:]
        var knownCfg: [String: FSyncSourceCfg890] = [:]
        for (k, v) in rawAlive {
            var v = v
            v.cfg = sanitizedCfg890(v.cfg)
            alive[k] = v
            knownCfg[k] = v.cfg
        }
        let alias = aliasMap890(knownAlive: knownCfg)
        let updatedAt = storeUpdatedAt890(.login)
        var landed: Set<String> = []
        var lastApplied = lastApplied890(.login)
        for (k, v) in alive {
            let payloadFp = map[k].flatMap { $0 }
                .map { fingerprintOf890($0) } ?? ""
            let cfgFp = fingerprint890(v.cfg)
            let applied = parseLastApplied890(lastApplied[k])
            if let local = match890(key: k, cfg: v.cfg, alias: alias) {
                // 895 apply 竞态一：本机改过配置、store 还是旧版，
                // 不覆盖本机配置也不回填旧凭据
                if localCfgDiverged890(domain: .login, key: k, local: local,
                                       storeCfg: v.cfg,
                                       storeUpdatedAt: updatedAt[k]) {
                    landed.insert(k)
                    continue
                }
                // 895 apply 竞态二：同一源上次落地后本机退出登录/
                // 手动改密，store 条目没变过则不回填已清凭据；
                // 换了新源（UUID 不同）或别台改过凭据则照常填
                if let applied,
                   applied.sourceId == local.id.uuidString,
                   !loginCredMatches890(v, local) {
                    // 本机当前凭据正是上次发布版（collect 已记录、
                    // 导出还没合并回来）时，store 旧条目同样不覆盖
                    let localFp = loginValue890(local)
                        .flatMap { payload890($0) }
                        .map { fingerprintOf890($0) }
                    if applied.fp == payloadFp || localFp == applied.fp {
                        if applied.fp == payloadFp {
                            recordDeletedIntent890(
                                .login, key: k, fp: payloadFp,
                                sourceId: local.id.uuidString)
                        }
                        landed.insert(k)
                        continue
                    }
                }
                // 已有同身份源只写凭据字段，不覆盖本机其它配置
                var updated = applyingLogin890(v, to: local)
                if hasCred890(updated) { updated.extra["icsync875placeholder"] = nil }
                if updated != local { SourceStore.shared.upsert(updated) }
                lastApplied[k] = payloadFp + "|" + cfgFp + "|"
                    + local.id.uuidString
                clearDeletedIntent890(.login, key: k)
                landed.insert(k)
            } else {
                // 本机删过源且条目没变：不连凭据重建，删除传播；
                // 别台改过才重建
                let intent = parseIntent890(deletedIntent890(.login)[k])
                let wasLanded = applied != nil
                    || ownedKeys890(.login).contains(k)
                if (intent != nil && intent?.fp == payloadFp)
                    || (wasLanded && applied?.fp == payloadFp) {
                    if intent == nil {
                        recordDeletedIntent890(.login, key: k, fp: payloadFp,
                                               sourceId: applied?.sourceId)
                    }
                    landed.insert(k)
                    continue
                }
                if let ph = placeholder890(v.cfg) {
                    // 本机无此源：连同脱敏配置一次建源。sources 域先跑时占位源
                    // 已建好、这里按 key/组合键命中只填凭据，不会重复建
                    var created = applyingLogin890(v, to: ph)
                    if hasCred890(created) { created.extra["icsync875placeholder"] = nil }
                    SourceStore.shared.upsert(created)
                    lastApplied[k] = payloadFp + "|" + cfgFp + "|"
                        + created.id.uuidString
                    clearDeletedIntent890(.login, key: k)
                    landed.insert(k)
                }
            }
        }
        for k in tombstones {
            lastApplied[k] = nil
            clearDeletedIntent890(.login, key: k)
            guard let local = match890(key: k, cfg: nil, alias: alias) else { continue }
            var aliveElsewhere = false
            for (ok, ov) in alive where ok != k {
                if match890(key: ok, cfg: ov.cfg, alias: alias)?.id == local.id {
                    aliveElsewhere = true
                    break
                }
            }
            if aliveElsewhere { continue }
            let cleared = clearingCred890(local)
            if cleared != local { SourceStore.shared.upsert(cleared) }
        }
        saveLastApplied890(.login, lastApplied)
        var owned = landed.union(collectableKeys890(knownAlive: knownCfg,
                                                    kinds: loginKinds890))
        owned.formUnion(ownedKeys890(.login).intersection(Set(alive.keys)))
        owned.subtract(tombstones)
        saveOwnedKeys890(.login, owned)
    }
}

// MARK: - loginRotate 域（网盘登录·轮换档，默认关，桥接层管开关与撤回）
// 桥接层 afterRefresh890 只触发导出、不记 refreshedAt；本域用令牌变更快照
// （哈希+首次见到时间）区分「本机刚轮换/手动粘贴」与「别台轮换后本机旧
// 令牌」：前者发布新令牌，后者跳过并保活 store 条目，等 import apply 把
// 本机令牌更新成别台的新令牌，绝不拿旧令牌以新 counter 顶掉新令牌。

@MainActor
extension FSyncDomains890C {

    static func rotateValue890(_ s: MediaSource, refreshedAt: Date) -> FSyncLoginRotate890? {
        guard rotateKinds890.contains(s.kind), !s.refreshToken.isEmpty else { return nil }
        var secret: [String: String] = [:]
        for k in rotateSecretKeys890(s.kind) {
            if let v = s.extra[k], !v.isEmpty { secret[k] = v }
        }
        return FSyncLoginRotate890(cfg: cfg890(s), token: s.token,
                                   refreshToken: s.refreshToken,
                                   tokenExpiry: s.tokenExpiry,
                                   secret: secret, refreshedAt: refreshedAt)
    }

    static func applyingRotate890(_ v: FSyncLoginRotate890, to s: MediaSource) -> MediaSource {
        var s = applyingCfg890(v.cfg, to: s)
        s.token = v.token
        s.refreshToken = v.refreshToken
        s.tokenExpiry = v.tokenExpiry
        for k in rotateSecretKeys890(s.kind) {
            if let x = v.secret[k] { s.extra[k] = x } else { s.extra[k] = nil }
        }
        return s
    }

    // MARK: 令牌变更快照（只存 FNV 哈希，不存令牌明文）

    struct RotateSeen890 {
        var hash: String
        var at: Date
        var localChange: Bool   // true = 本机令牌自上次 collect 后变过（轮换/粘贴）
    }

    static func tokenHash890(_ token: String) -> String {
        String(fnv890(Data(token.utf8)), radix: 16)
    }

    static func rotateSeen890(_ id: UUID) -> RotateSeen890? {
        let map = d.dictionary(forKey: "fSync890c.rotateSeen") as? [String: String] ?? [:]
        guard let raw = map[id.uuidString] else { return nil }
        let parts = raw.split(separator: "|").map(String.init)
        guard parts.count == 3, let epoch = Double(parts[1]) else { return nil }
        return RotateSeen890(hash: parts[0],
                             at: Date(timeIntervalSince1970: epoch),
                             localChange: parts[2] == "1")
    }

    static func saveRotateSeen890(_ id: UUID, _ seen: RotateSeen890) {
        var map = d.dictionary(forKey: "fSync890c.rotateSeen") as? [String: String] ?? [:]
        let epoch = seen.at.timeIntervalSince1970
        map[id.uuidString] = "\(seen.hash)|\(epoch)|\(seen.localChange ? 1 : 0)"
        d.set(map, forKey: "fSync890c.rotateSeen")
    }

    static func collectLoginRotate890() -> [String: String]? {
        guard SourceStore.shared.restored else { return nil }
        let storeAlive = storeAlivePayloads890(.loginRotate)
        var known: [String: FSyncLoginRotate890] = [:]
        var knownCfg: [String: FSyncSourceCfg890] = [:]
        for (k, payload) in storeAlive {
            if let v = decode890(payload, as: FSyncLoginRotate890.self) {
                var v = v
                v.cfg = sanitizedCfg890(v.cfg)
                known[k] = v
                knownCfg[k] = v.cfg
            }
        }
        let sources = SourceStore.shared.sources
            .filter { rotateKinds890.contains($0.kind) && !$0.refreshToken.isEmpty }
        // 895 撞键稳定消歧：可区分的各发组合键，不可区分的整键
        // 保活携带，绝不打墓碑清别台令牌
        let (keyById, ambiguous) = collectKeys890(sources: sources,
                                                  knownCfg: knownCfg)
        var current: [String: FSyncLoginRotate890] = [:]
        var forceCarry: Set<String> = []
        var lastApplied = lastApplied890(.loginRotate)
        for s in sources {
            guard let k = keyById[s.id] else { continue }
            if let v = rotateCollectValue890(s, known: known[k]) {
                current[k] = v
                if let payload = payload890(v) {
                    lastApplied[k] = fingerprintOf890(payload) + "|"
                        + fingerprint890(v.cfg) + "|" + s.id.uuidString
                }
                if let intent = parseIntent890(
                    deletedIntent890(.loginRotate)[k]),
                   intent.sourceId != s.id.uuidString {
                    clearDeletedIntent890(.loginRotate, key: k)
                }
            } else {
                // 本机令牌疑似旧令牌：不发布、保活 store 条目等 apply 更新
                forceCarry.insert(k)
            }
        }
        var out: [String: String] = [:]
        for (k, v) in current {
            if let payload = payload890(v) { out[k] = payload }
        }
        // 895 判定：撞键/疑似旧令牌整键携带；本机退出登录/删源
        // （owned 过、当前无条目、store 仍是上次落地版）才墓碑清
        // 别台令牌；store 已被别台轮换改过则携带等 apply；
        // 含密旧键不携带清出同步文件
        let owned = ownedKeys890(.loginRotate)
        let intents = deletedIntent890(.loginRotate)
        for (k, payload) in storeAlive where out[k] == nil {
            if keyContainsSecret890(k) { continue }
            if forceCarry.contains(k) || ambiguous.contains(k) {
                out[k] = payload   // verbatim 携带，不转发别台凭据
                continue
            }
            let storeFp = fingerprintOf890(payload)
            if let intent = parseIntent890(intents[k]), intent.fp == storeFp {
                continue
            }
            if owned.contains(k) {
                let appliedFp = parseLastApplied890(lastApplied[k])?.fp
                if appliedFp == nil || appliedFp == storeFp {
                    recordDeletedIntent890(
                        .loginRotate, key: k, fp: storeFp,
                        sourceId: parseLastApplied890(lastApplied[k])?.sourceId)
                    continue
                }
            }
            out[k] = payload
        }
        var nextOwned = owned.intersection(
            Set(storeAlive.keys).union(current.keys).union(ambiguous))
        nextOwned.formUnion(current.keys)
        saveOwnedKeys890(.loginRotate, nextOwned)
        lastApplied = lastApplied.filter {
            storeAlive[$0.key] != nil || current[$0.key] != nil
        }
        saveLastApplied890(.loginRotate, lastApplied)
        // 轮换快照/刷新记录修剪：源已删的记录清掉防误判新源
        let liveIds = Set(SourceStore.shared.sources.map { $0.id.uuidString })
        var seenMap = d.dictionary(forKey: "fSync890c.rotateSeen")
            as? [String: String] ?? [:]
        seenMap = seenMap.filter { liveIds.contains($0.key) }
        d.set(seenMap, forKey: "fSync890c.rotateSeen")
        var refreshedMap = d.dictionary(forKey: "icsync875d.refreshedAt")
            as? [String: Double] ?? [:]
        refreshedMap = refreshedMap.filter { liveIds.contains($0.key) }
        d.set(refreshedMap, forKey: "icsync875d.refreshedAt")
        return out
    }

    /// 单源轮换条目组装；返回 nil 表示本机令牌疑似旧令牌、本轮不发布。
    /// 判据见本节头注释；875 C8「无 refreshedAt 记录不得当现在」保留。
    static func rotateCollectValue890(_ s: MediaSource,
                                      known ov: FSyncLoginRotate890?)
        -> FSyncLoginRotate890? {
        let hash = tokenHash890(s.refreshToken)
        let seen = rotateSeen890(s.id)
        let localChange: Bool
        let firstSeen: Date
        if let seen, seen.hash == hash {
            localChange = seen.localChange
            firstSeen = seen.at
        } else if seen != nil {
            // 令牌自上次 collect 后变过：本机刚轮换或手动粘贴
            localChange = true
            firstSeen = Date()
            saveRotateSeen890(s.id, RotateSeen890(hash: hash, at: firstSeen,
                                                  localChange: true))
        } else {
            // 首次见到：不算本机变更，时间记 store 条目的 refreshedAt 或 epoch
            localChange = false
            firstSeen = ov?.refreshedAt ?? Date(timeIntervalSince1970: 0)
            saveRotateSeen890(s.id, RotateSeen890(hash: hash, at: firstSeen,
                                                  localChange: false))
        }
        let recorded = refreshedAt890(s.id)
        if let ov, ov.refreshToken != s.refreshToken {
            if localChange {
                // 别台 refreshedAt 比本机变更还新：别台令牌更新，不顶掉
                if ov.refreshedAt > firstSeen { return nil }
                let at = max(firstSeen, recorded ?? .distantPast)
                recordRefreshed890(s.id, at: at)
                return rotateValue890(s, refreshedAt: at)
            }
            if let recorded, recorded > ov.refreshedAt {
                // 本机刷新记录比别台新：令牌是本机轮换的（875 时期记录）
                return rotateValue890(s, refreshedAt: recorded)
            }
            // 无记录或记录不比别台新、令牌又没在本机变过：本机是旧令牌
            return nil
        }
        if let ov {
            // 同一令牌：refreshedAt 取三方最大，值与 store 相同则 payload
            // 与原串一致、diff 不重写；cfg 改名等变化照常发布
            var at = ov.refreshedAt
            if let recorded, recorded > at { at = recorded }
            if localChange, firstSeen > at { at = firstSeen }
            return rotateValue890(s, refreshedAt: at)
        }
        // store 无此条目：有刷新记录用记录，本机刚变更用变更时刻，
        // 都没有记 epoch（别台有真实刷新时间的条目必胜，875 C8）
        let at = recorded ?? (localChange ? firstSeen
                             : Date(timeIntervalSince1970: 0))
        if localChange { recordRefreshed890(s.id, at: at) }
        return rotateValue890(s, refreshedAt: at)
    }

    static func applyLoginRotate890(_ map: [String: String?]) {
        guard SourceStore.shared.restored else { return }
        guard !applyUnchanged890(.loginRotate, map) else { return }
        let (rawAlive, tombstones) = splitApply890(map, as: FSyncLoginRotate890.self)
        var alive: [String: FSyncLoginRotate890] = [:]
        var knownCfg: [String: FSyncSourceCfg890] = [:]
        for (k, v) in rawAlive {
            var v = v
            v.cfg = sanitizedCfg890(v.cfg)
            alive[k] = v
            knownCfg[k] = v.cfg
        }
        let alias = aliasMap890(knownAlive: knownCfg)
        let updatedAt = storeUpdatedAt890(.loginRotate)
        var landed: Set<String> = []
        var lastApplied = lastApplied890(.loginRotate)
        for (k, v) in alive {
            let payloadFp = map[k].flatMap { $0 }
                .map { fingerprintOf890($0) } ?? ""
            let cfgFp = fingerprint890(v.cfg)
            let applied = parseLastApplied890(lastApplied[k])
            if let local = match890(key: k, cfg: v.cfg, alias: alias) {
                // 895 apply 竞态一：本机改过配置、store 还是旧版，
                // 不覆盖配置也不回填旧令牌
                if localCfgDiverged890(domain: .loginRotate, key: k,
                                       local: local, storeCfg: v.cfg,
                                       storeUpdatedAt: updatedAt[k]) {
                    landed.insert(k)
                    continue
                }
                // 895 轮换手动令牌守卫：本机令牌与条目不同且
                // 变更快照没见过这个令牌（手动粘贴/刚轮换、collect
                // 还没跑），绝不被 store 旧条目覆盖；打戳成本机
                // 变更，下轮 collect 把它发布出去。快照见过且非
                // 本机变更的才是旧令牌，照常被新条目更新。
                if !local.refreshToken.isEmpty,
                   local.refreshToken != v.refreshToken {
                    let seen = rotateSeen890(local.id)
                    let localHash = tokenHash890(local.refreshToken)
                    if seen == nil || seen?.hash != localHash {
                        saveRotateSeen890(
                            local.id,
                            RotateSeen890(hash: localHash, at: Date(),
                                          localChange: true))
                        landed.insert(k)
                        continue
                    }
                    // 本机刚轮换还没发布的新令牌不被 store 旧条目覆盖，
                    // collect 会把它发布出去（变更快照判据）
                    if let seen, seen.localChange, seen.at > v.refreshedAt {
                        landed.insert(k)
                        continue
                    }
                }
                // 895 apply 竞态二：同一源退出登录清了令牌、条目
                // 没变过，不回填；换新源/别台轮换过则照常填
                if local.refreshToken.isEmpty, let applied,
                   applied.fp == payloadFp,
                   applied.sourceId == local.id.uuidString {
                    recordDeletedIntent890(.loginRotate, key: k,
                                           fp: payloadFp,
                                           sourceId: local.id.uuidString)
                    landed.insert(k)
                    continue
                }
                var updated = applyingRotate890(v, to: local)
                if hasCred890(updated) { updated.extra["icsync875placeholder"] = nil }
                if updated != local {
                    SourceStore.shared.upsert(updated)   // upsert 清 provider 缓存
                }
                recordRefreshed890(local.id, at: v.refreshedAt)
                saveRotateSeen890(local.id,
                                  RotateSeen890(hash: tokenHash890(v.refreshToken),
                                                at: v.refreshedAt,
                                                localChange: false))
                lastApplied[k] = payloadFp + "|" + cfgFp + "|"
                    + local.id.uuidString
                clearDeletedIntent890(.loginRotate, key: k)
                landed.insert(k)
            } else {
                // 本机删过源且条目没变：不连令牌重建，删除传播
                let intent = parseIntent890(deletedIntent890(.loginRotate)[k])
                let wasLanded = applied != nil
                    || ownedKeys890(.loginRotate).contains(k)
                if (intent != nil && intent?.fp == payloadFp)
                    || (wasLanded && applied?.fp == payloadFp) {
                    if intent == nil {
                        recordDeletedIntent890(.loginRotate, key: k,
                                               fp: payloadFp,
                                               sourceId: applied?.sourceId)
                    }
                    landed.insert(k)
                    continue
                }
                if let ph = placeholder890(v.cfg) {
                    var created = applyingRotate890(v, to: ph)
                    if hasCred890(created) { created.extra["icsync875placeholder"] = nil }
                    SourceStore.shared.upsert(created)
                    recordRefreshed890(created.id, at: v.refreshedAt)
                    saveRotateSeen890(created.id,
                                      RotateSeen890(hash: tokenHash890(v.refreshToken),
                                                    at: v.refreshedAt,
                                                    localChange: false))
                    lastApplied[k] = payloadFp + "|" + cfgFp + "|"
                        + created.id.uuidString
                    clearDeletedIntent890(.loginRotate, key: k)
                    landed.insert(k)
                }
            }
        }
        for k in tombstones {
            lastApplied[k] = nil
            clearDeletedIntent890(.loginRotate, key: k)
            guard let local = match890(key: k, cfg: nil, alias: alias) else { continue }
            var aliveElsewhere = false
            for (ok, ov) in alive where ok != k {
                if match890(key: ok, cfg: ov.cfg, alias: alias)?.id == local.id {
                    aliveElsewhere = true
                    break
                }
            }
            if aliveElsewhere { continue }
            let cleared = clearingCred890(local)
            if cleared != local { SourceStore.shared.upsert(cleared) }
        }
        saveLastApplied890(.loginRotate, lastApplied)
        var owned = landed.union(collectableKeys890(knownAlive: knownCfg,
                                                    kinds: rotateKinds890))
        owned.formUnion(ownedKeys890(.loginRotate).intersection(Set(alive.keys)))
        owned.subtract(tombstones)
        saveOwnedKeys890(.loginRotate, owned)
    }
}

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
