import Foundation
import Combine

// 955 编译负载拆分：原 FSyncDomains890C.swift 按域拆文件，代码原样搬移不改逻辑。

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

