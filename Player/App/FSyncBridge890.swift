import Foundation
import Combine
import SwiftUI

// MARK: - 890 FolderSync 桥接层
// 引擎（FSyncEngine890）只管信箱与合并；本层把现有 12 个同步域的业务表
// 逐条双写进 FSyncLocalStore890（put/delete），合并后回写业务表。
// 域适配器在 FSyncDomains890A/B/C.swift 注册 collect/apply：
// collect 返回 [稳定ID: payload JSON 字符串]（活条目全集），
// apply 收到 [稳定ID: payload?]（nil=墓碑删除）回写业务表。
// 旧 874/875 同步数据不迁移：新引擎用新书签/新设备目录，旧 Devices/<旧ID>/*.json
// 格式不同不会被读；各设备重新选同一文件夹后以本地现状重新发布。
//
// 895 全修 A：
// - import 前 collect 本地未收集改动（防覆盖），只 apply merge 真正变化的域；
//   apply 期间的业务触发排队不丢，防抖窗口内改动 import 前必被收集。
// - 登录域默认关：关着不导入落盘、不导出，本机已存记录启动即 purge + 文件撤回。
// - 关任意域：撤回已发布文件（pending 对账）+ 清 store + 清 UD 落地记录；
//   重开 rebaseline：先导入回写再收集发布，不拿旧本地现状压别台新改动。
// - 桥接初始化 Keychain/SQLite 失败走降级不崩，错误在设置页明说。

enum FSyncDomain890: String, CaseIterable {
    case favorites, progress, live, preferences
    case reading, podcastRadio, stats, manual, sources, library, login, loginRotate, folders
    var title890: String {
        switch self {
        case .favorites: return "收藏与歌单"
        case .progress: return "播放进度"
        case .live: return "直播源与订阅"
        case .preferences: return "设置偏好"
        case .reading: return "阅读进度与收藏"
        case .podcastRadio: return "播客与电台"
        case .stats: return "阅读与收听统计"
        case .manual: return "手动成果与音乐记录"
        case .sources: return "来源配置"
        case .library: return "影视扫库"
        case .login: return "网盘登录"
        case .loginRotate: return "轮换型网盘登录"
        case .folders: return "文件源文件夹"
        }
    }
    // 登录两档默认关（明文凭据进用户 iCloud 文件夹，opt-in，沿用 875 口径）
    var defaultOn890: Bool { self != .login && self != .loginRotate }
    var isLogin890: Bool { self == .login || self == .loginRotate }
    var note890: String? {
        switch self {
        case .sources: return "只同步地址和账号名，不含密码；另一台设备需逐个重新登录。地址里内嵌的账号密码与签名参数会被剥掉。本机文件源不同步，文件只在本机，别台点了也播不了"
        case .folders: return "音乐、有声书、漫画与电子书选过的文件夹跟随来源同步到别台；本机文件夹不同步"
        case .preferences: return "只同步白名单偏好（播放、弹幕、阅读目标等），不含密码、令牌与 API 密钥"
        case .live: return "订阅地址可能内嵌账号密码，会明文存入你选择的 iCloud 文件夹"
        case .podcastRadio: return "播客订阅地址与电台地址可能内嵌账号密码，会明文存入你选择的 iCloud 文件夹"
        case .manual: return "含歌手照片地址；地址内嵌的账号密码与签名参数会被剥掉"
        case .library: return "扫库结果与文件夹收藏；本机删除会同步到别台，源离线不会误删"
        case .login: return "登录信息将以明文存入你选择的 iCloud 文件夹，拿到该文件夹即可使用你的网盘；关闭后删除已上传的登录文件"
        case .loginRotate: return "阿里/夸克/光鸭等令牌一次性轮换，双机交替使用可能互相顶下线，需重新登录；关闭后删除已上传的登录文件"
        default: return nil
        }
    }
}

struct FSyncAdapter890 {
    /// 活条目全集 [稳定ID: payload JSON]；返回 nil 表示本轮无法收集（源离线等），跳过不删
    var collect: () async -> [String: String]?
    /// 回写业务表 [稳定ID: payload?]，nil 为墓碑
    var apply: ([String: String?]) async -> Void
    /// 整域清空传播是否允许（默认空收集不打墓碑，防误删别台）
    var allowEmptyClear: Bool = false
}

@MainActor
final class FSyncBridge890: ObservableObject {
    static let shared = FSyncBridge890()

    let engine: FSyncEngine890
    /// 本地库降级说明（SQLite/Keychain 失败时设置页明说，nil = 正常）
    @Published private(set) var storeWarning890: String?
    @Published var domainOn890: [String: Bool] = [:] {
        didSet {
            guard !suppressDomainSideEffects890 else { return }
            for (k, v) in domainOn890 { d.set(v, forKey: "fsync890.domain." + k) }
            var turnedOn: [FSyncDomain890] = []
            for domain in FSyncDomain890.allCases {
                let was = oldValue[domain.rawValue] ?? domain.defaultOn890
                let now = domainEnabled890(domain)
                if was && !now {
                    // 关域（登录与非登录一视同仁）：清 UD 落地记录 +
                    // 撤回已发布文件并清 store（pending 持久化对账重试）
                    clearDomainRecords890(domain)
                    rebaselineDomains890.remove(domain.rawValue)
                    engine.requestWithdraw890(domain.rawValue)
                } else if !was && now {
                    // 重开 rebaseline：清旧落地记录，先导入回写再收集，
                    // 不拿关域期间的旧本地现状以新 counter 压别台
                    clearDomainRecords890(domain)
                    rebaselineDomains890.insert(domain.rawValue)
                    engine.cancelPendingWithdraw890(domain: domain.rawValue, currentRootOnly: true)
                    turnedOn.append(domain)
                }
            }
            if !turnedOn.isEmpty, engine.isConnected {
                Task { @MainActor [weak self] in await self?.engine.syncNow() }
            }
        }
    }

    private let d = UserDefaults.standard
    private var adapters: [String: FSyncAdapter890] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var started = false
    private var applying = false
    private var collecting890 = false
    private var collectTask: Task<Void, Never>?
    private var collectGeneration890 = 0
    /// apply 期间到达的业务变化：排队，apply 完再收集导出，不丢
    private var pendingCollect890 = false
    /// 刚重开、还没完成首轮导入回写的域：collect 跳过，apply 后放行
    private var rebaselineDomains890: Set<String> = []
    private var suppressDomainSideEffects890 = false
    /// 用户点「立即同步」时允许整域清空传播（只在 collect 期间为 true）
    var manualSync890 = false

    private init() {
        let identity = FSyncDeviceIdentity890.currentWithFallback890()
        let opened = Self.openStore890(deviceID: identity.id)
        engine = FSyncEngine890(store: opened.store)
        var warnings: [String] = []
        if let w = identity.warning { warnings.append(w) }
        if let w = opened.warning { warnings.append(w) }
        storeWarning890 = warnings.isEmpty ? nil : warnings.joined(separator: "；")
        var m: [String: Bool] = [:]
        for domain in FSyncDomain890.allCases {
            m[domain.rawValue] = d.object(forKey: "fsync890.domain." + domain.rawValue) as? Bool
                ?? domain.defaultOn890
        }
        suppressDomainSideEffects890 = true
        domainOn890 = m
        suppressDomainSideEffects890 = false
        // 引擎接线（enabledDomains/withdraw 集合初始化即生效，
        // restore 之前登录域默认关就已是过滤口径）
        engine.enabledDomains890 = { [weak self] in
            guard let self else { return [] }
            return Set(FSyncDomain890.allCases.filter { self.domainEnabled890($0) }.map(\.rawValue))
        }
        engine.withdrawOnDisconnect890 = Set(FSyncDomain890.allCases.filter(\.isLogin890).map(\.rawValue))
        engine.allDomains890 = Set(FSyncDomain890.allCases.map(\.rawValue))
        // 登录域关着：本机已存记录（旧版本/上次没撤干净）立即 purge，
        // 已发布文件登记 pending 撤回，连接后对账删除
        for domain in FSyncDomain890.allCases where domain.isLogin890 && !domainEnabled890(domain) {
            clearDomainRecords890(domain)
            engine.requestWithdraw890(domain.rawValue)
        }
    }

    /// SQLite 打开降级链：主库 → 损坏改名保留后重建 → 备用库 → 内存库。
    /// 永不 try! 崩溃；降级原因经 storeWarning890 明说。
    private static func openStore890(deviceID: String) -> (store: FSyncLocalStore890, warning: String?) {
        if let store = try? FSyncLocalStore890(filename: "fsync890.sqlite", deviceID: deviceID) {
            return (store, nil)
        }
        // 主库打不开（损坏等）：改名保留原件再重建，同步记录可由业务表重新收集
        let fm = FileManager.default
        if let dir = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                 appropriateFor: nil, create: true) {
            let stamp = Int(Date().timeIntervalSince1970)
            for suffix in ["", "-wal", "-shm"] {
                let src = dir.appendingPathComponent("fsync890.sqlite" + suffix)
                let dst = dir.appendingPathComponent("fsync890.sqlite.corrupt-\(stamp)" + suffix)
                try? fm.moveItem(at: src, to: dst)
            }
        }
        if let store = try? FSyncLocalStore890(filename: "fsync890.sqlite", deviceID: deviceID) {
            return (store, "本地同步数据库损坏已重建，同步记录将重新收集")
        }
        if let store = try? FSyncLocalStore890(filename: "fsync890-fallback.sqlite", deviceID: deviceID) {
            return (store, "本地同步数据库打不开，已改用备用库")
        }
        // 内存库再失败只能是系统级问题；仍不崩，返回内存库的第二次尝试结果
        // （:memory: 打开几乎不可能失败）
        let memory = try? FSyncLocalStore890(filename: ":memory:", deviceID: deviceID)
        if let memory {
            return (memory, "本地同步数据库打不开，已临时使用内存库，重启后同步记录需重新收集")
        }
        // 兜底的兜底：用临时目录文件库
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("fsync890-\(UUID().uuidString).sqlite").path
        // 路径含 / 时 LocalStore 按绝对路径打开（见其 init）
        if let store = try? FSyncLocalStore890(filename: tmp, deviceID: deviceID) {
            return (store, "本地同步数据库打不开，已临时使用临时库")
        }
        // 理论不可达：降级空库占位，读写抛错明说，永不崩溃
        return (FSyncLocalStore890.degraded890(deviceID: deviceID),
                "本地同步数据库不可用，同步暂停")
    }

    func domainEnabled890(_ domain: FSyncDomain890) -> Bool {
        domainOn890[domain.rawValue] ?? domain.defaultOn890
    }

    func register890(_ domain: FSyncDomain890, _ adapter: FSyncAdapter890) {
        adapters[domain.rawValue] = adapter
    }

    func start890() {
        guard !started else { return }
        started = true
        registerFSyncDomains890A(self)
        registerFSyncDomains890B(self)
        registerFSyncDomains890C(self)
        engine.collectBeforeImport890 = { [weak self] manual in
            await self?.collectAll890(manual: manual, beforeImport: true)
        }
        engine.collectBeforeExport890 = { [weak self] manual in
            await self?.collectAll890(manual: manual, beforeImport: false)
        }
        engine.applyChangedDomains890 = { [weak self] changed, complete in
            await self?.applyChangedDomains890(changed, importComplete: complete)
        }
        // 本地业务变化 → 防抖收集+导出；触发统一切主线程，
        // apply 期间到达的排队不丢（见 scheduleCollect890）
        let triggers: [AnyPublisher<Void, Never>] = [
            NotificationCenter.default.publisher(for: .marksChanged).map { _ in () }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: .resumeChanged).map { _ in () }.eraseToAnyPublisher(),
            MusicUserData.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            LiveTVStore816.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            SourceStore.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ReadingStore.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
        ]
        for t in triggers {
            t.receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.scheduleCollect890() }
                .store(in: &cancellables)
        }
        Task { @MainActor [weak self] in await self?.engine.restore() }
    }

    private func scheduleCollect890() {
        guard engine.isConnected else {
            // 未连接时的改动不排队：连接后 syncNow 的 collect 会全量收集
            return
        }
        if applying {
            pendingCollect890 = true
            return
        }
        collectGeneration890 += 1
        let gen = collectGeneration890
        collectTask?.cancel()
        collectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self, gen == self.collectGeneration890,
                  self.engine.isConnected else { return }
            if self.applying {
                // 防抖到期时正 apply：排队，apply 完立即收集（不丢窗口内改动）
                self.pendingCollect890 = true
                return
            }
            await self.engine.exportNow()   // collectBeforeExport 先 collect 再写出
        }
    }

    /// 收集各启用域活条目，与 store 现状 diff 后 put/delete（无变化不 bump counter）。
    /// beforeImport 时跳过 rebaseline 域（先导入回写再收集）；
    /// 导出收集同样跳过尚未完成首轮导入的 rebaseline 域，防旧本地压别台。
    func collectAll890(manual: Bool = false, beforeImport: Bool = false) async {
        guard !applying, !collecting890 else {
            // collect 重入（触发器在 collect 期间又来）：排队补一轮
            if !beforeImport { pendingCollect890 = true }
            return
        }
        collecting890 = true
        manualSync890 = manual
        defer {
            collecting890 = false
            manualSync890 = false
            if pendingCollect890 {
                pendingCollect890 = false
                scheduleCollect890()
            }
        }
        for domain in FSyncDomain890.allCases where domainEnabled890(domain) {
            if rebaselineDomains890.contains(domain.rawValue) { continue }
            guard let adapter = adapters[domain.rawValue] else { continue }
            guard let current = await adapter.collect() else { continue }
            // collect 期间用户关了该域：不再写回 store（登录域关后不落盘）
            guard domainEnabled890(domain) else { continue }
            let existing = (try? engine.store.allItems890(domain: domain.rawValue)) ?? []
            let aliveExisting = existing.filter { $0.payload != nil }
            // 空表防护：整域收集为空但 store 有活条目时默认不传播清空
            if current.isEmpty, !aliveExisting.isEmpty, !adapter.allowEmptyClear, !manualSync890 {
                continue
            }
            var byID: [String: FSyncItem890] = [:]
            for item in existing { byID[item.id] = item }
            for (id, payload) in current where byID[id]?.payload != payload {
                try? engine.store.putPayload890(payload, domain: domain.rawValue, id: id)
            }
            for item in aliveExisting where current[item.id] == nil {
                try? engine.store.deletePayload890(domain: domain.rawValue, id: item.id)
            }
        }
    }

    /// 只 apply merge 真正变化的域；rebaseline 域在导入完整后即使没变化也
    /// apply 一次（把别台现状落地）再放行 collect。文件未变的轮询不进这里的
    /// apply（changed 为空且无 rebaseline 时直接返回）。
    func applyChangedDomains890(_ changed: Set<String>, importComplete: Bool) async {
        let rebaselineReady = importComplete
            ? rebaselineDomains890.filter { domain in
                FSyncDomain890(rawValue: domain).map { domainEnabled890($0) } ?? false
              }
            : []
        let targets = changed.union(rebaselineReady)
        if !targets.isEmpty {
            applying = true
            for domain in FSyncDomain890.allCases
            where targets.contains(domain.rawValue) && domainEnabled890(domain) {
                guard let adapter = adapters[domain.rawValue] else { continue }
                let items = (try? engine.store.allItems890(domain: domain.rawValue)) ?? []
                var map: [String: String?] = [:]
                for item in items { map[item.id] = item.payload }
                // rebaseline 域 store 为空也要 apply 空集？不：空集会让域把
                // 本地业务当全删。store 空说明别台也没数据，跳过 apply 直接放行
                if map.isEmpty && !changed.contains(domain.rawValue) { continue }
                await adapter.apply(map)
            }
            applying = false
        }
        // rebaseline 放行：导入完整且已回写，后续 collect 以合并后现状为基线
        if importComplete {
            rebaselineDomains890.subtract(rebaselineReady)
        }
        if pendingCollect890 {
            pendingCollect890 = false
            scheduleCollect890()
        }
    }

    func syncNow890(manual: Bool = false) async {
        await engine.syncNow(manual890: manual)
    }

    /// 关域清 UD 落地记录（桥接侧统一清 A/B/C 三套键，域文件不用改）：
    /// applied/known/owned 是「已落地/已发布」记忆，关域后留着会在重开时
    /// 把别台条目误判已落地或把本地删除误传播。
    private func clearDomainRecords890(_ domain: FSyncDomain890) {
        let keys = [
            "fsync890A.applied." + domain.rawValue,
            "fsync890.knownB." + domain.rawValue,
            "fSync890c.applied." + domain.rawValue,
            "fSync890c.owned." + domain.rawValue,
        ]
        for key in keys { d.removeObject(forKey: key) }
        // A 域直播收藏/最近与偏好快照是跨域共享键，只在对应域关时清
        if domain == .live {
            d.removeObject(forKey: "fsync890A.liveFavKeys")
            d.removeObject(forKey: "fsync890A.liveRecentKeys")
        }
        if domain == .preferences {
            d.removeObject(forKey: "fsync890A.prefSnapshot")
        }
    }

    // MARK: - 登录令牌刷新钩子（沿用 875 调用点口径）
    // 刷新前先导入并回写最新令牌，刷新后收集发布新令牌；域未开/未连接原样返回。
    // importNow 走串行队列：在途同步先完成，不读到半成品。

    static func beforeRefresh890(_ source: MediaSource) async -> MediaSource {
        let bridge = shared
        guard bridge.engine.isConnected,
              bridge.domainEnabled890(.login) || bridge.domainEnabled890(.loginRotate)
        else { return source }
        await bridge.engine.importNow()
        return SourceStore.shared.source(source.id) ?? source
    }

    static func afterRefresh890(_ source: MediaSource) async {
        let bridge = shared
        guard bridge.engine.isConnected,
              bridge.domainEnabled890(.login) || bridge.domainEnabled890(.loginRotate)
        else { return }
        await bridge.engine.exportNow()
    }
}
