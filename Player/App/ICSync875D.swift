import Foundation
import UIKit

// MARK: - 875D 来源配置脱敏（sources）+ 网盘登录分档（login / loginRotate）
// 红线：sources 域逐字段白名单拷贝，绝不整 struct 编码 MediaSource，
// 任何情况下不含 password/token/refreshToken/cookie/clientSecret/secretKey；
// login/loginRotate 域关时本文件三个入口根本不被调度（syncNow874 按域开关调用），
// 刷新钩子在域关时也不发布（schedulePush874 只跑已开启的域）。
// 合并自写（不用 mergeDomain874）：mergeDomain874 对「known 有、current 无」一律打
// 现在时间的墓碑，pending 未应用 / 待登录占位源无凭据时会在下一轮把别台的条目
// 误杀。这里用 owned 集区分「本机真有过/应用过」与「还没应用到本机」：
// 只有 owned 的条目消失才打墓碑，未 owned 的 known 条目原样保留等应用。
// 首次开启并集合并，之后逐条 LWW + 墓碑；空/损坏记录 readRecords874 已跳过；
// pending 只推不应用；applying874 防回声。

/// 脱敏配置：kind/name/host/username + 非凭据 extra 白名单。
/// guangya 的手机号放 username（重登要填），应用时写回 extra["phone"]。
struct ICSourceCfg875: Codable, Equatable {
    var kind: String
    var name: String
    var host: String
    var username: String
    var extra: [String: String]
}

/// 无轮换档凭据：只带该 kind 真正需要的字段，其余为 nil 不进文件。
struct ICLogin875: Codable, Equatable {
    var cfg: ICSourceCfg875
    var password: String? = nil       // smb/webdav/cd2/emby/jellyfin/pan123/pcloud
    var cookie: String? = nil         // pan115
    var refreshToken: String? = nil   // dropbox（access token 不带，应用后强制刷新）
}

/// 轮换档凭据：token+refreshToken+expiry 成套，secret 带 clientSecret/secretKey/
/// deviceId/refreshURL（与令牌绑定，必须成套搬）。refreshedAt 是合并的
/// 有效时间，旧刷新绝不覆盖新刷新。
struct ICLoginRotate875: Codable, Equatable {
    var cfg: ICSourceCfg875
    var token: String
    var refreshToken: String
    var tokenExpiry: Date? = nil
    var secret: [String: String]
    var refreshedAt: Date
}

/// 刷新前拉取的单飞门（extension 不能存静态变量，单独放一个类）
@MainActor
final class ICRefreshGate875 {
    static let shared = ICRefreshGate875()
    var lastPull875 = Date.distantPast
    var inFlight875: Task<Void, Never>?
    private init() {}
}

extension ICloudFolderSync874 {

    // MARK: 分档与白名单

    /// 无轮换档：账密/cookie/长效 refresh_token，双机共用不会互相顶掉
    static var loginKinds875: Set<SourceKind> { [.smb, .webdav, .cd2, .emby, .jellyfin,
                                                 .pan123, .pcloud, .pan115, .dropbox] }
    /// 轮换档：refresh_token 一次性轮换（光鸭/阿里/夸克/Box）或刷新即换新
    /// （OneDrive/Yandex/百度），必须刷新前拉、刷新后推、按 refreshedAt 合并
    static var rotateKinds875: Set<SourceKind> { [.guangya, .aliyun, .quark, .onedrive,
                                                  .box, .baidu, .yandex] }

    /// 脱敏 extra 白名单（非凭据）：clientId/appKey 是开发者应用 id 不是密钥，
    /// 带上别台才能直接走重登流程；clientSecret/secretKey/cookie/deviceId/
    /// refreshURL（可能带 token 参数）绝不在此列。autoScan 等本机偏好不带。
    static func cfgExtraKeys875(_ kind: SourceKind) -> [String] {
        switch kind {
        case .smb: return ["domain"]
        case .webdav, .cd2: return ["davTimeout832"]   // davInsecure832 关 TLS 校验不扩散到别台（Medium）
        case .pcloud: return ["region"]
        case .quark, .guangya: return ["linkMode"] + (kind == .guangya ? ["clientId"] : [])
        case .aliyun, .box: return ["clientId"]
        case .baidu: return ["appKey"]
        default: return []
        }
    }

    /// 轮换档成套搬的 extra（凭据类，只进 loginRotate 域）
    static func rotateSecretKeys875(_ kind: SourceKind) -> [String] {
        switch kind {
        case .aliyun: return ["clientId", "clientSecret", "refreshURL"]
        case .baidu: return ["appKey", "secretKey"]
        case .box: return ["clientId", "clientSecret"]
        case .quark: return ["deviceId"]
        case .guangya: return ["deviceId", "clientId"]
        default: return []
        }
    }

    // MARK: 脱敏拷贝（逐字段白名单）

    /// host 里可能嵌 user:pass@ 或带 token 的 query，脱敏时剥掉
    static func cleanHost875(_ host: String) -> String {
        // H7：无 scheme 的 user:pass@host、签名参数一并剥（核心脱敏器）
        cleanURLString874(host)
    }

    static func cfg875(_ s: MediaSource) -> ICSourceCfg875 {
        var extra: [String: String] = [:]
        for k in cfgExtraKeys875(s.kind) {
            if let v = s.extra[k], !v.isEmpty { extra[k] = v }
        }
        let username = s.kind == .guangya ? (s.extra["phone"] ?? s.username) : s.username
        return ICSourceCfg875(kind: s.kind.rawValue,
                              name: s.name.trimmed.isEmpty ? s.kind.title : s.name,
                              host: cleanHost875(s.host),
                              username: username,
                              extra: extra)
    }

    /// 把脱敏配置应用到已有源：只动非凭据字段，本机凭据与其它 extra 原样保留
    static func applyingCfg875(_ cfg: ICSourceCfg875, to s: MediaSource) -> MediaSource {
        var s = s
        // Medium：host 变了旧 token/userId 作废，Emby 旧令牌不发到新 host
        if cleanHost875(s.host) != cfg.host, !s.host.isEmpty {
            s.token = ""
            s.userId = ""
            s.tokenExpiry = nil
        }
        s.name = cfg.name
        s.host = cfg.host
        s.username = cfg.username
        if s.kind == .guangya, !cfg.username.isEmpty { s.extra["phone"] = cfg.username }
        for k in cfgExtraKeys875(s.kind) {
            if let v = cfg.extra[k] { s.extra[k] = v } else { s.extra[k] = nil }
        }
        return s
    }

    static func placeholder875(_ cfg: ICSourceCfg875) -> MediaSource? {
        guard let kind = SourceKind(rawValue: cfg.kind), kind != .local else { return nil }
        var s = MediaSource(kind: kind, name: cfg.name)
        s = applyingCfg875(cfg, to: s)
        // 标记同步创建：删源墓碑只级联删这类源，用户手动建的源不被远端删
        s.extra["icsync875placeholder"] = "1"
        return s
    }

    static func hasCred875(_ s: MediaSource) -> Bool {
        !s.password.isEmpty || !s.token.isEmpty || !s.refreshToken.isEmpty
            || !(s.extra["cookie"] ?? "").isEmpty
            || !(s.extra["clientSecret"] ?? "").isEmpty
            || !(s.extra["secretKey"] ?? "").isEmpty
    }

    // MARK: 对齐键
    // SyncDrive.identity 有则用之（115 uid / dav host|user / smb host|user /
    // cloud:kind:账号uid，阿里/百度/123/OneDrive/Dropbox/Box/pCloud/Yandex
    // 在 CloudSync 解析出 uid 后才有）。无身份（夸克/光鸭/Emby/Jellyfin，
    // 以及 uid 未解析的账号型网盘）用组合键 kind|host|username|name：
    // Emby/Jellyfin 靠 host+username，光鸭 username 槽放手机号，
    // 夸克 host/username 皆空只能靠 name 区分（同名多账号会撞键，见回报）。

    static func combo875(_ cfg: ICSourceCfg875) -> String {
        var host = cfg.host.trimmed.lowercased()
        while host.hasSuffix("/") { host.removeLast() }
        let user = cfg.username.trimmed.lowercased()
        return "\(cfg.kind)|\(host)|\(user)|\(cfg.name.trimmed)"
    }

    static func key875(_ s: MediaSource) -> String? {
        if s.kind == .local { return nil }
        if let identity = SyncDrive.identity(s) { return identity }
        return "src:" + combo875(cfg875(s))
    }

    /// 本机源 → 本轮条目键。known 里已有同组合键的条目时沿用它的键（粘性），
    /// 避免 uid 解析前后键漂移造成墓碑+新建 churn；无 known 别名才用新键。
    func resolvedKey875<Value>(_ s: MediaSource,
                               known: [String: ICSyncEntry874<Value>],
                               cfgOf: (Value) -> ICSourceCfg875) -> String? {
        guard let own = Self.key875(s) else { return nil }
        let combo = Self.combo875(Self.cfg875(s))
        var aliases: [String] = []
        for (k, e) in known where !e.deleted {
            if let v = e.value, Self.combo875(cfgOf(v)) == combo { aliases.append(k) }
        }
        if aliases.isEmpty {
            // H6 改名/改址不双份：同 kind+host+账号（改名）或同 kind+名+账号
            // （改址）的 known 条目唯一时沿用旧键，配置原地更新不新建源
            let mine = Self.cfg875(s)
            var partial: [String] = []
            for (k, e) in known where !e.deleted {
                guard let v = e.value else { continue }
                let c = cfgOf(v)
                guard c.kind == mine.kind, c.username == mine.username else { continue }
                if c.host == mine.host || c.name == mine.name { partial.append(k) }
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

    /// 条目 → 本机源：先别名表（known 键→源），再组合键，再计算键
    func match875(key: String, cfg: ICSourceCfg875?,
                  alias: [String: UUID]) -> MediaSource? {
        let store = SourceStore.shared
        if let id = alias[key], let s = store.source(id) { return s }
        if let cfg {
            let combo = Self.combo875(cfg)
            let hits = store.sources.filter {
                $0.kind.rawValue == cfg.kind && Self.combo875(Self.cfg875($0)) == combo
            }
            // H5 弱键撞键（夸克同名多账号）：宁可待对齐也不把凭据填错账号
            if hits.count == 1 { return hits[0] }
            if hits.count > 1 { return nil }
        }
        return store.sources.first { Self.key875($0) == key }
    }

    func aliasMap875<Value>(known: [String: ICSyncEntry874<Value>],
                            cfgOf: (Value) -> ICSourceCfg875) -> [String: UUID] {
        var map: [String: UUID] = [:]
        for s in SourceStore.shared.sources {
            if let k = Self.key875(s) { map[k] = s.id }
        }
        for (k, e) in known where !e.deleted {
            guard let v = e.value, let s = match875(key: k, cfg: cfgOf(v), alias: map)
            else { continue }
            map[k] = s.id
        }
        return map
    }

    // MARK: owned / 抑制 / refreshedAt 本机状态（只存键与时间，不存凭据）

    func owned875(_ domain: ICSyncDomain874) -> Set<String> {
        Set(d.stringArray(forKey: "icsync875d.owned." + domain.rawValue) ?? [])
    }

    func saveOwned875(_ domain: ICSyncDomain874, _ owned: Set<String>) {
        d.set(Array(owned).sorted(), forKey: "icsync875d.owned." + domain.rawValue)
    }

    static func refreshedAt875(_ id: UUID) -> Date? {
        let map = UserDefaults.standard.dictionary(forKey: "icsync875d.refreshedAt") as? [String: Double]
        return map?[id.uuidString].map { Date(timeIntervalSince1970: $0) }
    }

    static func recordRefreshed875(_ id: UUID, at date: Date = Date()) {
        var map = UserDefaults.standard.dictionary(forKey: "icsync875d.refreshedAt") as? [String: Double] ?? [:]
        map[id.uuidString] = date.timeIntervalSince1970
        UserDefaults.standard.set(map, forKey: "icsync875d.refreshedAt")
    }

    // MARK: 自写合并（owned 才打墓碑；effectiveTime 决定 LWW）

    func merge875<Value: Codable & Equatable>(
        _ domain: ICSyncDomain874, root: URL,
        current: [String: Value],
        currentTimes: [String: Date] = [:],
        owned: Set<String>,
        effectiveTime: @escaping (ICSyncEntry874<Value>) -> Date
    ) async -> (merged: [String: ICSyncEntry874<Value>], pending: Bool, others: [ICOtherDevice874]) {
        let known = knownEntries874(domain, as: Value.self)
        let now = Date()
        let rebaseline = d.bool(forKey: "icsync874.rebaseline." + domain.rawValue)
        let (records, pending, blocked) = await readRecords874(domain, root: root, as: Value.self)
        if blocked { blockedDomains874.insert(domain.rawValue) }
        // C7 空表防护：源列表读失败（restored=false）或整域 current 为空
        // 而 known 有存活时不墓碑；手动立即同步才允许整域清空
        let emptyGuard = (!SourceStore.shared.restored
            || (current.isEmpty && known.values.contains { !$0.deleted })) && !manualSync874
        if emptyGuard { blockedDomains874.insert(domain.rawValue) }
        var local: [String: ICSyncEntry874<Value>] = [:]
        for (k, v) in current {
            if let old = known[k], !old.deleted, old.value == v {
                local[k] = old
            } else if rebaseline, let old = known[k], !old.deleted, currentTimes[k] == nil {
                local[k] = ICSyncEntry874(updatedAt: old.updatedAt.addingTimeInterval(0.001),
                                           deleted: false, value: v,
                                           origin: deviceID874.uuidString)
            } else {
                var stamp = currentTimes[k] ?? now
                if stamp > now.addingTimeInterval(300) { stamp = now.addingTimeInterval(300) }
                local[k] = ICSyncEntry874(updatedAt: stamp, deleted: false, value: v,
                                           origin: deviceID874.uuidString)
            }
        }
        for (k, old) in known where current[k] == nil {
            if old.deleted {
                local[k] = old                       // 墓碑保留，不复活
            } else if pending || emptyGuard || !owned.contains(k) {
                local[k] = old                       // C1 pending/未应用/空表：不误杀
            } else if rebaseline {
                local[k] = ICSyncEntry874(updatedAt: old.updatedAt.addingTimeInterval(0.001),
                                           deleted: true, value: nil,
                                           origin: deviceID874.uuidString)
            } else {
                local[k] = ICSyncEntry874(updatedAt: now, deleted: true, value: nil,
                                           origin: deviceID874.uuidString)
            }
        }
        var merged = local
        var others: [ICOtherDevice874] = []
        for rec in records {
            if rec.deviceID != deviceID874 {
                others.append(ICOtherDevice874(id: rec.deviceID, name: rec.deviceName,
                                               updatedAt: rec.updatedAt))
            }
            guard let payload = rec.payload else { continue }
            for (k, raw) in payload.entries {
                let e = clamped874(raw, origin: rec.deviceID)
                if let mine = merged[k] {
                    let et = effectiveTime(e), mt = effectiveTime(mine)
                    if et < mt { continue }
                    if et == mt, !wins874(e, over: mine) { continue }
                }
                merged[k] = e
            }
        }
        if !pending, rebaseline {
            d.removeObject(forKey: "icsync874.rebaseline." + domain.rawValue)
        }
        return (merged, pending, others)
    }

    /// C4 登录域发布过滤：只发本机真正拥有/改动过的条目与本机墓碑，
    /// 不转发别台凭据全集。A 关域撤回后，B 下轮发布不再带 A 的凭据。
    func publishLoginFiltered875<Value: Codable>(
        _ domain: ICSyncDomain874, root: URL,
        merged: [String: ICSyncEntry874<Value>],
        currentKeys: Set<String>,
        known: [String: ICSyncEntry874<Value>]
    ) async throws {
        var out: [String: ICSyncEntry874<Value>] = [:]
        for (k, e) in merged {
            if e.deleted {
                if e.origin == deviceID874.uuidString { out[k] = e }
            } else if currentKeys.contains(k),
                      e.origin == deviceID874.uuidString
                        || (known[k] == nil && e.origin == deviceID874.uuidString) {
                out[k] = e
            }
        }
        try await publish874(domain, root: root, entries: out)
    }

    // MARK: 域八 来源配置脱敏（默认开）

    func syncSources875(_ root: URL) async throws -> (pending: Bool, others: [ICOtherDevice874]) {
        let known = knownEntries874(.sources, as: ICSourceCfg875.self)
        let owned = owned875(.sources)
        // 墓碑抑制：远端删源但本机是手动建的已登录源时保留源、记住指纹，
        // 配置没再改就不重新发布（免得删源在别台复活成占位源）
        var suppressed = d.dictionary(forKey: "icsync875d.suppressed.sources") as? [String: String] ?? [:]
        // 待登录标记清除（Medium）：占位源已有凭据就摘标记
        applying874 = true
        for s in SourceStore.shared.sources
        where s.extra["icsync875placeholder"] == "1" && Self.hasCred875(s) {
            var c = s
            c.extra["icsync875placeholder"] = nil
            SourceStore.shared.upsert(c)
        }
        applying874 = false
        var current: [String: ICSourceCfg875] = [:]
        var dupKeys875: Set<String> = []
        for s in SourceStore.shared.sources where s.kind != .local {
            guard let k = resolvedKey875(s, known: known, cfgOf: { $0 }) else { continue }
            if current[k] != nil { dupKeys875.insert(k); continue }   // H5 撞键整键不发
            
            let cfg = Self.cfg875(s)
            if let fp = suppressed[k], fp == Self.fingerprint875(cfg) { continue }
            suppressed[k] = nil
            current[k] = cfg
        }
        for k in dupKeys875 { current[k] = nil }
        if !dupKeys875.isEmpty { pendingAlign874 += dupKeys875.count }
        let alias = aliasMap875(known: known, cfgOf: { $0 })
        let r = await merge875(.sources, root: root, current: current,
                               owned: owned, effectiveTime: { $0.updatedAt })
        var appliedAlive: Set<String> = []
        if !r.pending {
            applying874 = true
            // 先应用存活条目，再处理墓碑；墓碑若与另一存活条目指向同一源则跳过
            // （键迁移收敛期两条并存，不能把刚填好凭据的源删掉）
            for (k, e) in r.merged where !e.deleted {
                guard let cfg = e.value else { continue }
                if let local = match875(key: k, cfg: cfg, alias: alias) {
                    let updated = Self.applyingCfg875(cfg, to: local)
                    if updated != local { SourceStore.shared.upsert(updated) }
                    appliedAlive.insert(k)
                } else if let ph = Self.placeholder875(cfg) {
                    SourceStore.shared.upsert(ph)   // 待登录占位源，未登录徽标+编辑页重登
                    appliedAlive.insert(k)
                }
            }
            for (k, e) in r.merged where e.deleted {
                guard let local = match875(key: k, cfg: nil, alias: alias) else { continue }
                let aliveElsewhere = r.merged.contains { ok, oe in
                    ok != k && !oe.deleted && oe.value.map {
                        match875(key: ok, cfg: $0, alias: alias)?.id == local.id
                    } == true
                }
                if aliveElsewhere { continue }
                let isPlaceholder = local.extra["icsync875placeholder"] == "1"
                let hasFolders = LibraryStore.shared.folders.contains { $0.sourceId == local.id }
                if isPlaceholder && !Self.hasCred875(local) && !hasFolders {
                    SourceStore.shared.remove(local)
                } else {
                    // 手动建的/已登录的/已有媒体库文件夹的源不被远端级联删，
                    // 只抑制重新发布；用户改配置后指纹变化会自动恢复同步
                    suppressed[k] = Self.fingerprint875(Self.cfg875(local))
                }
            }
            applying874 = false
        }
        d.set(suppressed, forKey: "icsync875d.suppressed.sources")
        saveOwned875(.sources, r.pending ? owned.union(current.keys)
                                         : Set(current.keys).union(appliedAlive))
        saveKnown874(.sources, r.merged)
        try await publish874(.sources, root: root, entries: r.merged)
        return (r.pending, r.others)
    }

    static func fingerprint875(_ cfg: ICSourceCfg875) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(cfg)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    // MARK: 域十a 网盘登录·无轮换档（默认关）

    static func loginValue875(_ s: MediaSource) -> ICLogin875? {
        let cfg = cfg875(s)
        switch s.kind {
        case .smb, .webdav, .cd2:
            // 访客/匿名也算配置：用户名或密码任一非空才同步
            guard !s.username.isEmpty || !s.password.isEmpty else { return nil }
            return ICLogin875(cfg: cfg, password: s.password)
        case .emby, .jellyfin:
            // 只同步账密，不同步 token/userId：别台用账密重新登录拿自己的 token
            guard !s.username.isEmpty else { return nil }
            return ICLogin875(cfg: cfg, password: s.password)
        case .pan123, .pcloud:
            guard !s.password.isEmpty else { return nil }
            return ICLogin875(cfg: cfg, password: s.password)
        case .pan115:
            let cookie = s.extra["cookie"] ?? ""
            guard !cookie.isEmpty else { return nil }
            return ICLogin875(cfg: cfg, cookie: cookie)
        case .dropbox:
            guard !s.refreshToken.isEmpty else { return nil }
            return ICLogin875(cfg: cfg, refreshToken: s.refreshToken)
        default:
            return nil
        }
    }

    /// 把无轮换凭据写进源；密码/令牌真变了才清旧 token 强制重新登录
    static func applyingLogin875(_ v: ICLogin875, to s: MediaSource) -> MediaSource {
        var s = applyingCfg875(v.cfg, to: s)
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

    /// 退出登录/删源墓碑应用：只清凭据，源配置本身保留（变回待登录占位）
    static func clearingCred875(_ s: MediaSource) -> MediaSource {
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

    func syncLogin875(_ root: URL) async throws -> (pending: Bool, others: [ICOtherDevice874]) {
        let known = knownEntries874(.login, as: ICLogin875.self)
        var current: [String: ICLogin875] = [:]
        var dupLogin875: Set<String> = []
        for s in SourceStore.shared.sources where Self.loginKinds875.contains(s.kind) {
            guard let v = Self.loginValue875(s),
                  let k = resolvedKey875(s, known: known, cfgOf: { $0.cfg }) else { continue }
            if current[k] != nil { dupLogin875.insert(k); continue }
            current[k] = v
        }
        for k in dupLogin875 { current[k] = nil }
        if !dupLogin875.isEmpty { pendingAlign874 += dupLogin875.count }
        let alias = aliasMap875(known: known, cfgOf: { $0.cfg })
        let r = await merge875(.login, root: root, current: current,
                               owned: owned875(.login), effectiveTime: { $0.updatedAt })
        var appliedAlive: Set<String> = []
        if !r.pending {
            applying874 = true
            for (k, e) in r.merged where !e.deleted {
                guard let v = e.value else { continue }
                if let local = match875(key: k, cfg: v.cfg, alias: alias) {
                    // 已有同身份源只写凭据字段，不覆盖本机其它配置
                    var updated = Self.applyingLogin875(v, to: local)
                    if Self.hasCred875(updated) { updated.extra["icsync875placeholder"] = nil }
                    if updated != local { SourceStore.shared.upsert(updated) }
                    appliedAlive.insert(k)
                } else if let ph = Self.placeholder875(v.cfg) {
                    // 本机无此源：连同脱敏配置一次建源。sources 域先跑时占位源
                    // 已建好、这里按 key/组合键命中只填凭据，不会重复建
                    var created875 = Self.applyingLogin875(v, to: ph)
                    if Self.hasCred875(created875) { created875.extra["icsync875placeholder"] = nil }
                    SourceStore.shared.upsert(created875)
                    appliedAlive.insert(k)
                }
            }
            for (k, e) in r.merged where e.deleted {
                guard let local = match875(key: k, cfg: nil, alias: alias) else { continue }
                let aliveElsewhere = r.merged.contains { ok, oe in
                    ok != k && !oe.deleted && oe.value.map {
                        match875(key: ok, cfg: $0.cfg, alias: alias)?.id == local.id
                    } == true
                }
                if aliveElsewhere { continue }
                let cleared = Self.clearingCred875(local)
                if cleared != local { SourceStore.shared.upsert(cleared) }
            }
            applying874 = false
        }
        saveOwned875(.login, r.pending ? owned875(.login).union(current.keys)
                                       : Set(current.keys).union(appliedAlive))
        saveKnown874(.login, r.merged)
        try await publishLoginFiltered875(.login, root: root, merged: r.merged,
                                          currentKeys: Set(current.keys), known: known)
        return (r.pending, r.others)
    }

    // MARK: 域十b 网盘登录·轮换档（默认关）

    static func rotateValue875(_ s: MediaSource, refreshedAt: Date) -> ICLoginRotate875? {
        guard rotateKinds875.contains(s.kind), !s.refreshToken.isEmpty else { return nil }
        var secret: [String: String] = [:]
        for k in rotateSecretKeys875(s.kind) {
            if let v = s.extra[k], !v.isEmpty { secret[k] = v }
        }
        return ICLoginRotate875(cfg: cfg875(s), token: s.token,
                                refreshToken: s.refreshToken,
                                tokenExpiry: s.tokenExpiry,
                                secret: secret, refreshedAt: refreshedAt)
    }

    static func applyingRotate875(_ v: ICLoginRotate875, to s: MediaSource) -> MediaSource {
        var s = applyingCfg875(v.cfg, to: s)
        s.token = v.token
        s.refreshToken = v.refreshToken
        s.tokenExpiry = v.tokenExpiry
        for k in rotateSecretKeys875(s.kind) {
            if let x = v.secret[k] { s.extra[k] = x } else { s.extra[k] = nil }
        }
        return s
    }

    func syncLoginRotate875(_ root: URL) async throws -> (pending: Bool, others: [ICOtherDevice874]) {
        let known = knownEntries874(.loginRotate, as: ICLoginRotate875.self)
        var current: [String: ICLoginRotate875] = [:]
        var times: [String: Date] = [:]
        var dupRotate875: Set<String> = []
        for s in SourceStore.shared.sources where Self.rotateKinds875.contains(s.kind) {
            guard !s.refreshToken.isEmpty,
                  let k = resolvedKey875(s, known: known, cfgOf: { $0.cfg }) else { continue }
            if current[k] != nil { dupRotate875.insert(k); continue }
            // C8：无 refreshedAt 记录不得当「现在」。known 里已有别台条目且
            // 令牌不同 = 本机多半是旧令牌，不发布、等应用别台新令牌；
            // 无 known 时时间记 epoch，别台有真实刷新时间的条目必胜。
            // 手动粘贴新令牌后刷新一次或重新登录即有记录（降级说明）。
            if Self.refreshedAt875(s.id) == nil {
                if let old = known[k], !old.deleted, let ov = old.value,
                   ov.refreshToken != s.refreshToken {
                    continue
                }
                let at = Date(timeIntervalSince1970: 0)
                guard let v = Self.rotateValue875(s, refreshedAt: at) else { continue }
                current[k] = v
                times[k] = at
                continue
            }
            var at = Self.refreshedAt875(s.id) ?? Date(timeIntervalSince1970: 0)
            // 手动粘贴新 refresh_token 等非刷新路径的凭据变化：记录时间不比
            // known 新时抬到现在，否则会被别台旧条目按 refreshedAt 压回去
            if let old = known[k], !old.deleted, let ov = old.value,
               ov.refreshToken != s.refreshToken, at <= ov.refreshedAt {
                at = Date()
                Self.recordRefreshed875(s.id, at: at)
            }
            guard let v = Self.rotateValue875(s, refreshedAt: at) else { continue }
            current[k] = v
            times[k] = at
        }
        for k in dupRotate875 { current[k] = nil; times[k] = nil }
        if !dupRotate875.isEmpty { pendingAlign874 += dupRotate875.count }
        let alias = aliasMap875(known: known, cfgOf: { $0.cfg })
        // 有效时间取 max(updatedAt, refreshedAt)：mergeDomain874 只看 updatedAt，
        // 条目被别台原样转发/时钟偏差时旧令牌可能靠 updatedAt 覆盖新令牌，故自写
        let r = await merge875(.loginRotate, root: root, current: current,
                               currentTimes: times, owned: owned875(.loginRotate),
                               effectiveTime: { e in
                                   max(e.updatedAt, e.value?.refreshedAt ?? .distantPast)
                               })
        var appliedAlive: Set<String> = []
        if !r.pending {
            applying874 = true
            for (k, e) in r.merged where !e.deleted {
                guard let v = e.value else { continue }
                if let local = match875(key: k, cfg: v.cfg, alias: alias) {
                    var updated = Self.applyingRotate875(v, to: local)
                    if Self.hasCred875(updated) { updated.extra["icsync875placeholder"] = nil }
                    if updated != local {
                        SourceStore.shared.upsert(updated)   // upsert 清 provider 缓存
                        Self.recordRefreshed875(local.id, at: v.refreshedAt)
                    }
                    appliedAlive.insert(k)
                } else if let ph = Self.placeholder875(v.cfg) {
                    var created = Self.applyingRotate875(v, to: ph)
                    if Self.hasCred875(created) { created.extra["icsync875placeholder"] = nil }
                    SourceStore.shared.upsert(created)
                    Self.recordRefreshed875(created.id, at: v.refreshedAt)
                    appliedAlive.insert(k)
                }
            }
            for (k, e) in r.merged where e.deleted {
                guard let local = match875(key: k, cfg: nil, alias: alias) else { continue }
                let aliveElsewhere = r.merged.contains { ok, oe in
                    ok != k && !oe.deleted && oe.value.map {
                        match875(key: ok, cfg: $0.cfg, alias: alias)?.id == local.id
                    } == true
                }
                if aliveElsewhere { continue }
                let cleared = Self.clearingCred875(local)
                if cleared != local { SourceStore.shared.upsert(cleared) }
            }
            applying874 = false
        }
        saveOwned875(.loginRotate, r.pending ? owned875(.loginRotate).union(current.keys)
                                             : Set(current.keys).union(appliedAlive))
        saveKnown874(.loginRotate, r.merged)
        try await publishLoginFiltered875(.loginRotate, root: root, merged: r.merged,
                                          currentKeys: Set(current.keys), known: known)
        return (r.pending, r.others)
    }

    // MARK: 轮换刷新协调钩子（provider 刷新入口调用，见各 provider 改动处）

    /// 刷新前先拉最新：别台刚轮换过的话，本机旧 refresh_token 已作废，
    /// 必须先拿到新令牌再决定要不要刷。返回拉取后本机最新的源（凭据可能已换）。
    /// 域关/同步关/应用远端期间直接返回原源，绝不触发任何凭据写入。
    static func beforeRefresh875(_ s: MediaSource) async -> MediaSource {
        let sync = ICloudFolderSync874.shared
        guard rotateKinds875.contains(s.kind), sync.enabled874,
              sync.domainEnabled874(.loginRotate), !sync.applying874 else { return s }
        let gate = ICRefreshGate875.shared
        if let inFlight = gate.inFlight875 {
            await inFlight.value
        } else if Date().timeIntervalSince(gate.lastPull875) >= 10 {
            gate.lastPull875 = Date()
            // syncAndWait：已有轮次在跑时等它结束再拉一轮，不拿旧令牌去刷
            let task = Task { @MainActor in await sync.syncAndWait874() }
            gate.inFlight875 = task
            await task.value
            gate.inFlight875 = nil
            gate.lastPull875 = Date()
        }
        return SourceStore.shared.source(s.id) ?? s
    }

    /// 刷新后立即发布：记 refreshedAt（合并有效时间）+ 短延迟推送。
    /// 域关时只记本机时间、不发布，同步文件里不会出现任何凭据。
    static func afterRefresh875(_ s: MediaSource) {
        guard rotateKinds875.contains(s.kind) else { return }
        recordRefreshed875(s.id)
        let sync = ICloudFolderSync874.shared
        guard sync.enabled874, sync.domainEnabled874(.loginRotate),
              !sync.applying874 else { return }
        // H10 后台保活：刷新后立刻发布并用 background task 兜住，
        // App 切后台也不丢新令牌（旧令牌已作废，丢发布=别台顶下线）
        let bg = UIApplication.shared.beginBackgroundTask(expirationHandler: nil)
        Task { @MainActor in
            await sync.syncAndWait874()
            if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
        }
    }
}
