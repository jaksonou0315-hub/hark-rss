import Foundation
import SwiftUI
import Combine
import UIKit
import UniformTypeIdentifiers

// MARK: - 874 iCloud 文件夹同步（自签可用，机制学 Coda：不用 CloudKit 权限，
// 用户在文件选择器里授权一个 iCloud Drive 文件夹，iCloud Drive 负责搬文件。
// 每台设备只写 Devices/<本机ID>/ 下自己的域文件（12 域），读全部设备逐条合并。
// 删除用条目级墓碑（deleted=true），空/损坏记录不参与合并、绝不清空本地。

enum ICSyncDomain874: String, CaseIterable {
    case favorites, progress, live, preferences
    case reading, podcastRadio, stats, manual, sources, library, login, loginRotate   // 875 扩域
    var title874: String {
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
        }
    }
    // 875：1–8 默认开，网盘登录两档默认关（明文凭据进用户 iCloud 文件夹，opt-in）
    var defaultOn875: Bool { self != .login && self != .loginRotate }
    var note875: String? {
        switch self {
        case .sources: return "只同步地址和账号名，不含密码；另一台设备需逐个重新登录。地址里内嵌的账号密码与签名参数会被剥掉"
        case .preferences: return "只同步 38 项白名单偏好（播放、弹幕、阅读目标等），不含密码、令牌与 API 密钥"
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

struct ICSyncEntry874<Value: Codable>: Codable {
    var updatedAt: Date
    var deleted: Bool
    var value: Value?
    var origin: String? = nil   // 写入设备 ID：同时间戳分叉时确定性 tiebreak（旧记录无此键）
}

struct ICSyncPayload874<Value: Codable>: Codable {
    var entries: [String: ICSyncEntry874<Value>]
}

struct ICSyncRecord874<Value: Codable>: Codable {
    var schemaVersion: Int
    var deviceID: UUID
    var deviceName: String
    var updatedAt: Date
    var revision: UInt64
    var payload: ICSyncPayload874<Value>?   // nil = 整域墓碑（本实现不主动写，读到按空处理）
}

struct ICFavValue874: Codable, Equatable {
    var order: Int
    var playlist: MusicPlaylist? = nil     // 仅歌单条目带
}

struct ICProgValue874: Codable, Equatable {
    var ms: Int
    var total: Int
}

struct ICLiveValue874: Codable, Equatable {
    var sub: LiveSubscription816? = nil    // 订阅条目带（id 为写入设备本地 id，应用时按 url 对齐）
    var order: Int? = nil                  // 875 最近观看顺序（越小越近；旧记录没有这个键）
}

struct ICPrefValue874: Codable, Equatable {
    var bool: Bool? = nil
    var int: Int? = nil
    var double: Double? = nil
    var string: String? = nil
}

struct ICOtherDevice874: Identifiable {
    var id: UUID
    var name: String
    var updatedAt: Date
}

// 文件夹变化监听：iCloud 把别台设备的文件搬进来时触发拉取
private final class ICDirectoryPresenter874: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let onChange: @Sendable () -> Void
    init(directory: URL, onChange: @escaping @Sendable () -> Void) {
        presentedItemURL = directory
        self.onChange = onChange
        super.init()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }
    func presentedItemDidChange() { onChange() }
    func presentedItemDidMove(to newURL: URL) { onChange() }
    func presentedSubitemDidChange(at url: URL) { onChange() }
    func presentedSubitemDidAppear(at url: URL) { onChange() }
    func presentedSubitemDidMove(at oldURL: URL, to newURL: URL) { onChange() }
    // 深层 Devices/<id>/*.json 变化不一定冒泡到根 presenter：协调读时
    // 系统会问 shouldObserve，答 true 才收得到子项通知（Medium presenter 深层监听）
    func presentedSubitemShouldObserve(at url: URL) -> Bool { true }
}

@MainActor
final class ICloudFolderSync874: ObservableObject {
    static let shared = ICloudFolderSync874()

    @Published private(set) var enabled874: Bool
    @Published private(set) var folderLabel874: String = ""
    @Published private(set) var status874: String = ""
    @Published private(set) var error874: String? = nil
    @Published private(set) var syncing874 = false
    @Published private(set) var lastSyncAt874: Date?
    @Published private(set) var otherDevices874: [ICOtherDevice874] = []
    @Published var domainOn874: [String: Bool] = [:] {
        didSet {
            for (k, v) in domainOn874 { d.set(v, forKey: "icsync874.domain." + k) }
            // H2/H11：关域让在途轮次作废（写回前查 generation）；开域先把
            // 本地现状记为基线（applied 全量 + 关域期间改动不整批重打时间
            // 压别台），并立即触发一轮同步，不等下次本地变化。
            var turnedOn = false
            for domain in ICSyncDomain874.allCases {
                let was = oldValue[domain.rawValue] ?? domain.defaultOn875
                let now = domainOn874[domain.rawValue] ?? domain.defaultOn875
                if was && !now { syncGeneration874 += 1 }
                if !was && now {
                    turnedOn = true
                    let hadSynced = d.data(forKey: "icsync874.known." + domain.rawValue) != nil
                        || d.object(forKey: "icsync874.hash." + domain.rawValue) != nil
                    if hadSynced {
                        d.set(true, forKey: "icsync874.rebaseline." + domain.rawValue)
                    }
                }
            }
            if turnedOn, enabled874 { schedulePull874() }
            // 875 关登录域撤回：删本机已发布的登录文件，明文凭据不再留在
            // iCloud 文件夹；不打墓碑，别台已登录的不受影响。root 未连接时
            // 静默跳过，下次 syncNow874 开头再清（见 withdrawClosedLogin875）。
            for domain in [ICSyncDomain874.login, .loginRotate]
            where oldValue[domain.rawValue] == true && domainOn874[domain.rawValue] == false {
                Task { @MainActor [weak self] in
                    guard let self, let root = self.root874 else { return }
                    await self.withdrawLoginFile875(domain, root: root)
                }
            }
        }
    }

    let d = UserDefaults.standard
    private var root874: URL?
    private var scoped874: URL?
    private var presenter874: ICDirectoryPresenter874?
    private var running874 = false
    private var rerun874 = false
    var applying874 = false
    private var pushTask874: Task<Void, Never>?
    private var pullTask874: Task<Void, Never>?
    private var cancellables874: Set<AnyCancellable> = []
    private var started874 = false
    private var lastPrefSnapshot874 = ""
    private var lastManualSnapshot875 = ""
    // 本轮同步的旁路状态（状态文案属实 / 空表防护 / 域级错误不中断）
    var manualSync874 = false          // 用户点「立即同步」：允许整域清空传播
    var blockedDomains874: Set<String> = []   // 损坏/新版本/空表防护暂停删除的域
    var pendingAlign874 = 0            // 待对齐条目数（reading/live/library 等汇总）
    private(set) var folderBroken874 = false   // 授权在但文件夹连不上
    private var lastSyncEnd874 = Date.distantPast
    private var syncGeneration874 = 0  // 关域/关总开关后在途轮次作废（H11）
    private var lastResolve874 = Date.distantPast

    var deviceID874: UUID {
        // 备份克隆防护（Medium）：UD 随备份到新机时 identifierForVendor 会变，
        // 发现不一致就换新 ID，避免两台共用 Devices/<同一ID> 互相覆盖。
        // 旧安装没有 vendor 记录时先记下不换 ID（不惊动已有同步目录）。
        let vendor = UIDevice.current.identifierForVendor?.uuidString ?? ""
        if let s = d.string(forKey: "icsync874.deviceID"), let u = UUID(uuidString: s) {
            let knownVendor = d.string(forKey: "icsync874.vendorID") ?? ""
            if knownVendor.isEmpty {
                if !vendor.isEmpty { d.set(vendor, forKey: "icsync874.vendorID") }
                return u
            }
            if vendor.isEmpty || vendor == knownVendor { return u }
            let fresh = UUID()
            d.set(fresh.uuidString, forKey: "icsync874.deviceID")
            d.set(vendor, forKey: "icsync874.vendorID")
            // 新身份：清发布 hash 逼全量重发到新目录，known/applied 保留防误墓碑
            for domain in ICSyncDomain874.allCases {
                d.removeObject(forKey: "icsync874.hash." + domain.rawValue)
            }
            return fresh
        }
        let u = UUID()
        d.set(u.uuidString, forKey: "icsync874.deviceID")
        if !vendor.isEmpty { d.set(vendor, forKey: "icsync874.vendorID") }
        return u
    }
    var deviceName874: String {
        // 同名设备区分（Medium）：名字后带本机 ID 短尾，别台列表能分清
        let tail = String(deviceID874.uuidString.prefix(4))
        return UIDevice.current.name + "（" + tail + "）"
    }
    var hasFolder874: Bool { d.data(forKey: "icsync874.bookmark") != nil }
    func domainEnabled874(_ domain: ICSyncDomain874) -> Bool { domainOn874[domain.rawValue] ?? domain.defaultOn875 }

    private init() {
        enabled874 = d.bool(forKey: "icsync874.enabled")
        lastSyncAt874 = d.object(forKey: "icsync874.lastSyncAt") as? Date
        folderLabel874 = d.string(forKey: "icsync874.folderLabel") ?? ""
        var m: [String: Bool] = [:]
        for domain in ICSyncDomain874.allCases {
            m[domain.rawValue] = d.object(forKey: "icsync874.domain." + domain.rawValue) as? Bool ?? domain.defaultOn875
        }
        domainOn874 = m
    }

    // MARK: 启动 / 前台 / 触发

    func start874() {
        guard !started874 else { return }
        started874 = true
        lastPrefSnapshot874 = prefSnapshot874()
        lastManualSnapshot875 = manualSnapshot875()
        start875A()
        start875E()   // 875 影视扫库完成触发
        checkUbiquityAccount874()
        // 本地数据变化 → 防抖推送（应用远端数据期间 applying874 拦住回声）
        NotificationCenter.default.publisher(for: .marksChanged)
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &cancellables874)
        NotificationCenter.default.publisher(for: .resumeChanged)
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &cancellables874)
        MusicUserData.shared.objectWillChange
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &cancellables874)
        LiveTVStore816.shared.objectWillChange
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &cancellables874)
        // 875 扩域触发（应用远端期间 applying874 在 schedulePush874 内拦回声）
        SourceStore.shared.objectWillChange
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &cancellables874)
        ReadingStore.shared.objectWillChange
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &cancellables874)
        YUEBridge.library.objectWillChange
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &cancellables874)
        ReadingMeta.shared.$metas.dropFirst()
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &cancellables874)
        BookPrefs.shared.objectWillChange
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &cancellables874)
        YUEBridge.stats.objectWillChange
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &cancellables874)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in
                // 只在白名单偏好真变时推送，免得同步自己写 known/状态触发无限循环
                guard let self, !self.applying874 else { return }
                let snap = self.prefSnapshot874()
                let manual875 = self.manualSnapshot875()
                guard snap != self.lastPrefSnapshot874 || manual875 != self.lastManualSnapshot875 else { return }
                self.lastPrefSnapshot874 = snap
                self.lastManualSnapshot875 = manual875
                self.schedulePush874(delay: 6)
            }.store(in: &cancellables874)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                self.checkUbiquityAccount874()
                if self.enabled874, self.root874 == nil { self.restore874() }
                self.schedulePull874()
            }.store(in: &cancellables874)
        if enabled874 { restore874() }
    }

    /// H10：等在途轮次跑完再跑一轮（刷新钩子用，防 syncNow 撞 running 直接返回拿旧令牌）
    func syncAndWait874() async {
        var waited = 0
        while running874, waited < 120 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            waited += 1
        }
        await syncNow874()
    }

    func schedulePush874(delay: TimeInterval = 3) {
        guard enabled874, !applying874 else { return }
        // H8 节流：距上轮结束太近就推迟（播放中更慢），防每 5 秒全 12 域
        // 主线程快照。防抖任务只保留最后一个，增量靠各域 hash 不变不写。
        var wait = delay
        let since = Date().timeIntervalSince(lastSyncEnd874)
        let floor: TimeInterval = PlaybackFocus.shared.owner == .none ? 20 : 90
        if since < floor { wait = max(wait, floor - since) }
        pushTask874?.cancel()
        pushTask874 = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.syncNow874()
        }
    }

    private func schedulePull874() {
        guard enabled874 else { return }
        let since = Date().timeIntervalSince(lastSyncEnd874)
        let wait: TimeInterval = since < 15 ? max(2, 15 - since) : 2
        pullTask874?.cancel()
        pullTask874 = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.syncNow874()
        }
    }

    // 换 iCloud 账号后旧授权指向别人的文件夹：断开并要求重选，不往错账号写
    private func checkUbiquityAccount874() {
        let token = FileManager.default.ubiquityIdentityToken
        let archived = token.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: false) }
        let old = d.data(forKey: "icsync874.ubiquityToken")
        if let old, archived != old, hasFolder874 {
            disconnect874(clearBookmark: true)
            enabled874 = false
            d.set(false, forKey: "icsync874.enabled")
            error874 = "iCloud 账号已更换，请重新选择同步文件夹"
            status874 = "已断开"
        }
        if let archived { d.set(archived, forKey: "icsync874.ubiquityToken") }
    }

    // MARK: 连接 / 断开

    /// 用户在文件选择器选好文件夹后调用。所选文件夹下建 HarkPlayer 子文件夹
    /// （选的本身已是 HarkPlayer 或含 repository.json 则直接用）。
    private var connecting884 = false   // 884 连接在途 guard：重复回调/重弹选择器不再并发 connect
    /// 884 选好文件夹后立刻有可见状态，不再静默等协调写（真机视频回页开关关、
    /// 无错误行，用户以为没选上；其实 connect 还在 iCloud 协调写里）
    func noteConnecting884() { status874 = "正在连接同步文件夹…"; error874 = nil }

    func connect874(picked: URL) async {
        guard !connecting884 else { return }
        connecting884 = true
        defer { connecting884 = false }
        noteConnecting884()
        // C4 换文件夹：先撤回旧文件夹里本机已发布的登录文件，凭据不留在旧处
        if let oldRoot = root874 {
            for domain in [ICSyncDomain874.login, .loginRotate] {
                await withdrawLoginFile875(domain, root: oldRoot)
            }
        }
        disconnect874(clearBookmark: false)
        let scoped = picked.startAccessingSecurityScopedResource() ? picked : nil
        let fm = FileManager.default
        let already = picked.lastPathComponent == "HarkPlayer"
            || fm.fileExists(atPath: picked.appendingPathComponent("repository.json").path)
        let root = already ? picked : picked.appendingPathComponent("HarkPlayer", isDirectory: true)
        do {
            // 884 协调写加超时：iCloud 协调写挂住时明说超时，不再无限静默
            // （真机点打开多次不收起/回页无状态，协调写慢或挂是嫌疑之一）
            try await Self.coordinatedWrite874(root, timeout884: 15) {
                try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true)
            }
            let manifest = root.appendingPathComponent("repository.json")
            if !fm.fileExists(atPath: manifest.path) {
                let body = Data("{\"application\":\"HarkPlayer\",\"schemaVersion\":1}".utf8)
                try await Self.coordinatedWrite874(manifest, timeout884: 15) { try body.write(to: $0, options: .atomic) }
            }
            // C5：建完立刻验 repository.json 真在且可读，写不进去就报错不假装连上
            guard fm.fileExists(atPath: manifest.path),
                  let mdata = try? Data(contentsOf: manifest),
                  (try? JSONSerialization.jsonObject(with: mdata)) != nil else {
                throw AppError.message("同步文件夹建好但读不回来，请换一个 iCloud 文件夹")
            }
            // 换到新文件夹：清发布 hash 逼全量重发（旧 hash 会让 publish 跳过、
            // 新文件夹永远没文件却报已同步，C5）
            for domain in ICSyncDomain874.allCases {
                d.removeObject(forKey: "icsync874.hash." + domain.rawValue)
            }
            // 880 书签存用户亲选的文件夹本身（授权只给它），子目录名另存；
            // 旧版存 HarkPlayer 子目录的 minimalBookmark，重启后 startAccessing
            // 可能拿不到授权、文件夹明明在却报不见了/写不进去
            // 884 minimalBookmark 失败再试普通 bookmark，两样都失败才报错
            // （报错文案分阶段，不再一律「写不进去」误导排查）
            let bookmark: Data
            do { bookmark = try picked.bookmarkData(options: .minimalBookmark) }
            catch {
                do { bookmark = try picked.bookmarkData(options: []) }
                catch { throw AppError.message("文件夹授权保存失败：\(error.localizedDescription)") }
            }
            d.set(bookmark, forKey: "icsync874.bookmark")
            d.set(already ? "" : "HarkPlayer", forKey: "icsync874.subpath880")
            folderLabel874 = Self.folderLabel874(root)
            d.set(folderLabel874, forKey: "icsync874.folderLabel")
            scoped874 = scoped
            root874 = root
            folderBroken874 = false
            let ubiquitous = (try? root.resourceValues(forKeys: [.isUbiquitousItemKey]))?
                .isUbiquitousItem ?? false
            if !ubiquitous {
                error874 = "所选文件夹不在 iCloud Drive 里，只会在本机同步；请选 iCloud Drive 中的文件夹"
            }
            enabled874 = true
            d.set(true, forKey: "icsync874.enabled")
            if error874?.hasPrefix("所选文件夹不在") != true { error874 = nil }
            attachPresenter874()
            await syncNow874()
        } catch {
            scoped?.stopAccessingSecurityScopedResource()
            // 884 失败必明说且开关保持关、选择器不重弹（页面 desiredOn884 同步复位）
            if let appError = error as? AppError, let m = appError.errorDescription {
                error874 = m
            } else {
                error874 = "这个文件夹写不进去：\(error.localizedDescription)"
            }
            status874 = "未连接"
        }
    }

    /// 880 文件夹选择器失败时页面明说原因
    func notePickError880(_ e: Error) {
        error874 = "没选上文件夹：\(e.localizedDescription)"
        status874 = "未连接"
    }

    func setEnabled874(_ on: Bool) {
        if on {
            enabled874 = true
            d.set(true, forKey: "icsync874.enabled")
            if root874 == nil { restore874() }
            schedulePull874()
        } else {
            enabled874 = false
            d.set(false, forKey: "icsync874.enabled")
            syncGeneration874 += 1          // 在途轮次作废，不再写回
            pushTask874?.cancel(); pullTask874?.cancel()
            // H11 关总开关补清：登录文件撤回（明文凭据不留在文件夹里）
            if let root = root874 {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    for domain in [ICSyncDomain874.login, .loginRotate] {
                        await self.withdrawLoginFile875(domain, root: root)
                    }
                }
            }
            disconnect874(clearBookmark: false)   // 保留授权，再开不用重选
            status874 = "已关闭"
        }
    }

    private func restore874() {
        guard let bookmark = d.data(forKey: "icsync874.bookmark") else {
            error874 = "还没选同步文件夹"
            return
        }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withoutUI, bookmarkDataIsStale: &stale) else {
            folderBroken874 = true
            error874 = "同步文件夹授权已失效，请重新选择"
            status874 = "未连接"
            return
        }
        let scoped = url.startAccessingSecurityScopedResource() ? url : nil
        // 880 书签是亲选文件夹，同步根在其下子目录（旧书签无 subpath 记录=根就是它）
        let sub880 = d.string(forKey: "icsync874.subpath880") ?? ""
        let root880 = sub880.isEmpty ? url : url.appendingPathComponent(sub880, isDirectory: true)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root880.path, isDirectory: &isDir), isDir.boolValue else {
            scoped?.stopAccessingSecurityScopedResource()
            folderBroken874 = true
            error874 = "同步文件夹不见了（可能被删），请重新选择"
            status874 = "未连接"
            return
        }
        // repository.json 校验（Low）：不是 HarkPlayer 同步仓就报错不乱写；
        // 文件缺失（被删/还没下载）尝试重建，建不了报错（C5）
        let manifest = root880.appendingPathComponent("repository.json")
        if let mdata = try? Data(contentsOf: manifest),
           let obj = try? JSONSerialization.jsonObject(with: mdata) as? [String: Any] {
            if (obj["application"] as? String) != "HarkPlayer" {
                scoped?.stopAccessingSecurityScopedResource()
                folderBroken874 = true
                error874 = "这个文件夹不是 HarkPlayer 同步文件夹，请重新选择"
                status874 = "未连接"
                return
            }
        } else if !FileManager.default.fileExists(atPath: manifest.path) {
            let body = Data("{\"application\":\"HarkPlayer\",\"schemaVersion\":1}".utf8)
            if (try? body.write(to: manifest, options: .atomic)) == nil {
                scoped?.stopAccessingSecurityScopedResource()
                folderBroken874 = true
                error874 = "同步文件夹写不进去（可能被删），请重新选择"
                status874 = "未连接"
                return
            }
            for domain in ICSyncDomain874.allCases {
                d.removeObject(forKey: "icsync874.hash." + domain.rawValue)
            }
        }
        if stale {
            // 880 刷新书签仍存亲选文件夹（根的父级），不存子目录
            let pickedURL = url
            if let fresh = try? pickedURL.bookmarkData(options: .minimalBookmark) {
                d.set(fresh, forKey: "icsync874.bookmark")
            }
        }
        scoped874 = scoped
        root874 = root880
        folderBroken874 = false
        folderLabel874 = Self.folderLabel874(root880)
        error874 = nil
        attachPresenter874()
        schedulePull874()
    }

    private func disconnect874(clearBookmark: Bool) {
        if let presenter874 { NSFileCoordinator.removeFilePresenter(presenter874) }
        presenter874 = nil
        scoped874?.stopAccessingSecurityScopedResource()
        scoped874 = nil
        root874 = nil
        if clearBookmark {
            d.removeObject(forKey: "icsync874.bookmark")
            d.removeObject(forKey: "icsync874.subpath880")
            folderLabel874 = ""
            d.removeObject(forKey: "icsync874.folderLabel")
        }
    }

    private func attachPresenter874() {
        guard let root874 else { return }
        if let presenter874 { NSFileCoordinator.removeFilePresenter(presenter874) }
        let p = ICDirectoryPresenter874(directory: root874) { [weak self] in
            Task { @MainActor in self?.schedulePull874() }
        }
        presenter874 = p
        NSFileCoordinator.addFilePresenter(p)
    }

    private static func folderLabel874(_ root: URL) -> String {
        // 同名文件夹区分（Low）：带上两级父目录，iCloud 根下再标明
        let parent = root.deletingLastPathComponent()
        let grand = parent.deletingLastPathComponent().lastPathComponent
        let p = parent.lastPathComponent
        if p.isEmpty { return root.lastPathComponent }
        if grand.isEmpty || grand == "Mobile Documents" || grand == "Documents" {
            return "\(p) / \(root.lastPathComponent)"
        }
        return "\(grand) / \(p) / \(root.lastPathComponent)"
    }

    // MARK: 文件协调读写（后台执行，不占主线程）

    nonisolated static func coordinatedWrite874(_ url: URL, timeout884: TimeInterval? = nil,
                                                _ body: @escaping @Sendable (URL) throws -> Void) async throws {
        let work = Task.detached(priority: .utility) {
            var coordError: NSError?
            var inner: Error?
            NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordError) { u in
                do { try body(u) } catch { inner = error }
            }
            if let inner { throw inner }
            if let coordError { throw coordError }
        }
        guard let timeout884 else { try await work.value; return }
        // 884 超时只放弃等待：底层协调写可能稍后完成（建目录/写 manifest 无害），
        // 状态按失败明说，用户重试 connect 幂等
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await work.value }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout884 * 1_000_000_000))
                throw AppError.message("连接同步文件夹超时，请检查网络后重新选择")
            }
            defer { group.cancelAll() }
            try await group.next()!
        }
    }

    nonisolated static func coordinatedRead874(_ url: URL) async -> Data? {
        await Task.detached(priority: .utility) {
            var out: Data?
            var coordError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { u in
                out = try? Data(contentsOf: u)
            }
            return out
        }.value
    }

    private func myDir874(_ root: URL) -> URL {
        root.appendingPathComponent("Devices/\(deviceID874.uuidString)", isDirectory: true)
    }

    private var revision874: UInt64 {
        get { (d.object(forKey: "icsync874.revision") as? NSNumber)?.uint64Value ?? 0 }
        set { d.set(NSNumber(value: newValue), forKey: "icsync874.revision") }
    }

    /// LWW 胜负：时间新者胜；同时间按 origin 设备 ID 确定性 tiebreak，
    /// 两台同秒改同一条不再各说各话（Medium 时钟/分叉）。未来时间钳制在
    /// 读入时做（clamp874），时钟快的那台不能长期毒化合并。
    func wins874<Value>(_ e: ICSyncEntry874<Value>, over mine: ICSyncEntry874<Value>) -> Bool {
        if e.updatedAt != mine.updatedAt { return e.updatedAt > mine.updatedAt }
        if e.deleted != mine.deleted { return e.deleted }
        return (e.origin ?? "") > (mine.origin ?? "")
    }

    /// URL 脱敏（H7）：剥 user:pass@（含无 scheme 写法）、签名/令牌类
    /// query 参数与 fragment。无 scheme 的 user:pass@host 也剥。
    nonisolated static func cleanURLString874(_ raw: String) -> String {
        var h = raw.trimmed
        if !h.contains("://"), let at = h.lastIndex(of: "@"),
           h[..<at].contains(":") {
            h = String(h[h.index(after: at)...])
        }
        let withScheme = h.contains("://") ? h : "https://" + h
        guard var c = URLComponents(string: withScheme) else { return h }
        c.user = nil; c.password = nil; c.fragment = nil
        let secret: Set<String> = ["api_key", "apikey", "token", "access_token",
            "auth", "signature", "sign", "x-amz-signature", "x-amz-credential",
            "x-amz-security-token", "key", "secret", "password", "cookie",
            "pickcode", "pc", "session", "sid"]
        if let items = c.queryItems {
            let kept = items.filter { !secret.contains($0.name.lowercased()) }
            c.queryItems = kept.isEmpty ? nil : kept
        }
        guard let out = c.string else { return h }
        return h.contains("://") ? out : String(out.dropFirst("https://".count))
    }

    func clamped874<Value>(_ e: ICSyncEntry874<Value>, origin: UUID) -> ICSyncEntry874<Value> {
        var e = e
        if e.origin == nil { e.origin = origin.uuidString }
        let cap = Date().addingTimeInterval(300)
        if e.updatedAt > cap { e.updatedAt = cap }
        return e
    }

    /// 已在本机落地过的条目键（C1/C3 统一口径，参照 manual/D 域 owned）：
    /// 只有落地过又消失的才打墓碑；从未应用（pending 占位未下载、没加
    /// 对应网盘、待对齐）的 known 条目原样保留，绝不墓碑删别台。
    func appliedKeys874(_ domain: ICSyncDomain874) -> Set<String> {
        Set(d.stringArray(forKey: "icsync874.applied." + domain.rawValue) ?? [])
    }
    func saveApplied874(_ domain: ICSyncDomain874, _ keys: Set<String>) {
        d.set(Array(keys).sorted(), forKey: "icsync874.applied." + domain.rawValue)
    }

    /// 读全部设备的某域记录。占位未下载记 pending；损坏/空文件/新 schema/
    /// 整域墓碑/设备目录与记录 ID 不符记 blocked（H9）：本轮不应用删除、
    /// 不报已同步，等文件修好或新版 App 处理，绝不拿半份数据合并。
    func readRecords874<Value: Codable>(_ domain: ICSyncDomain874, root: URL,
                                                 as _: Value.Type) async -> (records: [ICSyncRecord874<Value>], pending: Bool, blocked: Bool) {
        let devices = root.appendingPathComponent("Devices", isDirectory: true)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            return ([], true, true)   // 根文件夹没了：阻断，不假装已同步（C5）
        }
        guard let subs = try? fm.contentsOfDirectory(at: devices, includingPropertiesForKeys: nil) else {
            // Devices 还不存在 = 新仓，无记录可读（发布时自建）
            return ([], false, false)
        }
        var records: [ICSyncRecord874<Value>] = []
        var pending = false
        var blocked = false
        for dir in subs {
            let file = dir.appendingPathComponent(domain.rawValue + ".json")
            let placeholder = dir.appendingPathComponent("." + domain.rawValue + ".json.icloud")
            if fm.fileExists(atPath: placeholder.path) {
                pending = true
                try? fm.startDownloadingUbiquitousItem(at: file)
                continue
            }
            guard fm.fileExists(atPath: file.path) else { continue }
            guard let data = await Self.coordinatedRead874(file), !data.isEmpty,
                  let rec = try? JSONDecoder().decode(ICSyncRecord874<Value>.self, from: data)
            else { blocked = true; continue }
            // schema 校验（Low/H9）：只认 v1；更新版本不半份应用
            guard rec.schemaVersion == 1, rec.payload != nil else { blocked = true; continue }
            // 目录名必须是记录的 deviceID，防串目录/伪造覆盖别台（Low revision/仓校验）
            if let dirID = UUID(uuidString: dir.lastPathComponent), dirID != rec.deviceID {
                blocked = true; continue
            }
            // revision 单调校验：比见过的还旧 = iCloud 回滚/旧文件复活，阻断不应用
            let revKey = "icsync874.rev." + domain.rawValue + "." + rec.deviceID.uuidString
            let seenRev = (d.object(forKey: revKey) as? NSNumber)?.uint64Value ?? 0
            if rec.revision < seenRev { blocked = true; continue }
            if rec.revision > seenRev { d.set(NSNumber(value: rec.revision), forKey: revKey) }
            records.append(rec)
        }
        return (records, pending || blocked, blocked)
    }

    func knownEntries874<Value: Codable>(_ domain: ICSyncDomain874,
                                                  as _: Value.Type) -> [String: ICSyncEntry874<Value>] {
        // C4：登录域 known 含明文凭据，只存钥匙串不进 UD（UD 随备份走）；
        // 旧 UD 里的迁移进钥匙串后立刻删 UD 副本
        if domain == .login || domain == .loginRotate {
            let key = "icsync874.known." + domain.rawValue
            if let data = Keychain.getData(key),
               let entries = try? JSONDecoder().decode([String: ICSyncEntry874<Value>].self, from: data) {
                if d.data(forKey: key) != nil { d.removeObject(forKey: key) }
                return entries
            }
            if let data = d.data(forKey: key),
               let entries = try? JSONDecoder().decode([String: ICSyncEntry874<Value>].self, from: data) {
                Keychain.setData(data, for: key)
                d.removeObject(forKey: key)
                return entries
            }
            return [:]
        }
        guard let data = d.data(forKey: "icsync874.known." + domain.rawValue),
              let entries = try? JSONDecoder().decode([String: ICSyncEntry874<Value>].self, from: data)
        else { return [:] }
        return entries
    }

    func saveKnown874<Value: Codable>(_ domain: ICSyncDomain874,
                                               _ entries: [String: ICSyncEntry874<Value>]) {
        // 墓碑 GC（Medium）：180 天前的墓碑剪掉，known 不无限长；
        // 别台半年没同步再回来，旧条目可能复活一次，属可接受降级。
        let cut = Date().addingTimeInterval(-180 * 86400)
        let entries = entries.filter { !$0.value.deleted || $0.value.updatedAt > cut }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(entries) {
            if domain == .login || domain == .loginRotate {
                Keychain.setData(data, for: "icsync874.known." + domain.rawValue)
                d.removeObject(forKey: "icsync874.known." + domain.rawValue)
            } else {
                d.set(data, forKey: "icsync874.known." + domain.rawValue)
            }
        }
    }

    /// 一域的完整合并：本地现状与上次已知比对出本地变化，再与全部设备
    /// 记录逐条 LWW。统一防护（全修 A）：
    /// - 未应用条目不墓碑（C1/C3）：known 里有、current 里没有、且从未在
    ///   本机落地（applied 集外）的条目原样保留；
    /// - pending/blocked 时不打新墓碑（C1/H9）；
    /// - 整域 current 为空而 known 有存活条目时空表防护（C7），除非用户
    ///   点「立即同步」确认整域清空（manualSync874）；
    /// - order 类纯顺序变化不重打时间（H1，调用方传 orderOnly 判定）；
    /// - 关域重开 rebaseline：关域期间改动只压 known 基线、不压别台新改动（H2）。
    func mergeDomain874<Value: Codable & Equatable>(
        _ domain: ICSyncDomain874, root: URL,
        current: [String: Value],
        currentTimes: [String: Date] = [:],
        orderOnly: ((Value, Value) -> Bool)? = nil,
        carry: Set<String> = []   // 本机暂时表示不了的 known 键：保留不墓碑、不记落地
    ) async -> (merged: [String: ICSyncEntry874<Value>], pending: Bool, others: [ICOtherDevice874]) {
        let known = knownEntries874(domain, as: Value.self)
        let now = Date()
        let applied = appliedKeys874(domain)
        let rebaseline = d.bool(forKey: "icsync874.rebaseline." + domain.rawValue)
        let (records, pending, blocked) = await readRecords874(domain, root: root, as: Value.self)
        if blocked { blockedDomains874.insert(domain.rawValue) }
        let knownAlive = known.values.contains { !$0.deleted }
        let emptyGuard = current.isEmpty && knownAlive && !manualSync874
        if emptyGuard { blockedDomains874.insert(domain.rawValue) }
        var local = known
        for (k, v) in current {
            if let old = known[k], !old.deleted {
                if old.value == v { continue }
                // H1：只有顺序变了（orderOnly 判定内容等价）保留旧时间与旧值
                // 的时间戳，只更新值里的顺序，整批移位不压别台墓碑/新值
                if let orderOnly, let ov = old.value, orderOnly(ov, v) {
                    var e = old
                    e.value = v
                    local[k] = e
                    continue
                }
                if rebaseline, currentTimes[k] == nil {
                    local[k] = ICSyncEntry874(updatedAt: old.updatedAt.addingTimeInterval(0.001),
                                               deleted: false, value: v,
                                               origin: deviceID874.uuidString)
                    continue
                }
            }
            var stamp = currentTimes[k] ?? now
            if stamp > now.addingTimeInterval(300) { stamp = now.addingTimeInterval(300) }
            local[k] = ICSyncEntry874(updatedAt: stamp, deleted: false, value: v,
                                       origin: deviceID874.uuidString)
        }
        for (k, old) in known where current[k] == nil && !old.deleted {
            if pending || emptyGuard || carry.contains(k) || !applied.contains(k) {
                local[k] = old   // 未应用/待下载/空表防护：保留不墓碑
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
            revision874 = max(revision874, rec.revision)
            if rec.deviceID != deviceID874 {
                others.append(ICOtherDevice874(id: rec.deviceID, name: rec.deviceName, updatedAt: rec.updatedAt))
            }
            guard let payload = rec.payload else { continue }
            for (k, raw) in payload.entries {
                let e = clamped874(raw, origin: rec.deviceID)
                if let mine = merged[k], !wins874(e, over: mine) { continue }
                merged[k] = e
            }
        }
        if !pending {
            // 落地集推进：本轮 current 里有的键算已落地；合并后墓碑的移出。
            // 只在真应用轮次推进，pending 时不推进（C1 第二轮也不误删）。
            var next = applied.union(current.keys)
            next = next.filter { merged[$0]?.deleted != true }
            saveApplied874(domain, next)
            if rebaseline {
                d.removeObject(forKey: "icsync874.rebaseline." + domain.rawValue)
            }
        }
        return (merged, pending, others)
    }

    /// 把合并结果写回本机目录（内容没变不写，免得 iCloud 空转和监听回声）
    func publish874<Value: Codable>(_ domain: ICSyncDomain874, root: URL,
                                             entries: [String: ICSyncEntry874<Value>]) async throws {
        // C5：根文件夹被删/改名后不许靠 createDirectory 悄悄重建空仓报已同步
        var rootIsDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &rootIsDir),
              rootIsDir.boolValue else {
            folderBroken874 = true
            throw AppError.message("同步文件夹不见了（可能被删或改名），请重新选择")
        }
        let payload = ICSyncPayload874(entries: entries)
        // H8：编码+哈希放后台，不占主线程
        let payloadData = try await Task.detached(priority: .utility) { () throws -> Data in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return try encoder.encode(payload)
        }.value
        let hashKey = "icsync874.hash." + domain.rawValue
        let hash = payloadData.withUnsafeBytes { buf -> UInt64 in
            var h: UInt64 = 1469598103934665603
            for b in buf { h = (h ^ UInt64(b)) &* 1099511628211 }
            return h
        }
        let dir0 = myDir874(root)
        let file0 = dir0.appendingPathComponent(domain.rawValue + ".json")
        // C5：hash 相同但文件不在（换文件夹/被删）必须重发，不报假已同步
        if (d.object(forKey: hashKey) as? NSNumber)?.uint64Value == hash,
           FileManager.default.fileExists(atPath: file0.path) { return }
        revision874 += 1
        let record = ICSyncRecord874(schemaVersion: 1, deviceID: deviceID874,
                                      deviceName: deviceName874, updatedAt: Date(),
                                      revision: revision874, payload: payload)
        let data = try await Task.detached(priority: .utility) { () throws -> Data in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return try encoder.encode(record)
        }.value
        let dir = myDir874(root)
        let file = dir.appendingPathComponent(domain.rawValue + ".json")
        try await Self.coordinatedWrite874(dir) {
            try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true)
        }
        try await Self.coordinatedWrite874(file) { try data.write(to: $0, options: .atomic) }
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw AppError.message("同步文件写完却不见了（文件夹可能被删），请重新选择同步文件夹")
        }
        d.set(NSNumber(value: hash), forKey: hashKey)
    }

    /// 875 关登录域撤回：删本机目录下该域已发布文件（含 .icloud 占位），
    /// 清发布 hash（再开域时必须重发，不能被 hash 相同跳过）；known/owned
    /// 保留——不打墓碑，别台不被登出，再开域也能接着合并。
    func withdrawLoginFile875(_ domain: ICSyncDomain874, root: URL) async {
        let dir = myDir874(root)
        let file = dir.appendingPathComponent(domain.rawValue + ".json")
        let placeholder = dir.appendingPathComponent("." + domain.rawValue + ".json.icloud")
        for url in [file, placeholder] where FileManager.default.fileExists(atPath: url.path) {
            try? await Self.coordinatedWrite874(url) { try FileManager.default.removeItem(at: $0) }
        }
        d.removeObject(forKey: "icsync874.hash." + domain.rawValue)
    }

    /// 登录两域哪个关着就撤哪个的本机文件（连接 / 每轮同步开头调用，幂等）
    func withdrawClosedLogin875(_ root: URL) async {
        for domain in [ICSyncDomain874.login, .loginRotate] where !domainEnabled874(domain) {
            let file = myDir874(root).appendingPathComponent(domain.rawValue + ".json")
            let placeholder = myDir874(root).appendingPathComponent("." + domain.rawValue + ".json.icloud")
            if FileManager.default.fileExists(atPath: file.path)
                || FileManager.default.fileExists(atPath: placeholder.path) {
                await withdrawLoginFile875(domain, root: root)
            }
        }
    }

    // MARK: 同步一轮

    func syncNow874(manual: Bool = false) async {
        guard enabled874 else { return }
        if root874 == nil { restore874() }
        // 文件夹被改名/移动：旧路径不存在就按 bookmark 重解析（presenter stale）
        if let r = root874, !FileManager.default.fileExists(atPath: r.path) {
            disconnect874(clearBookmark: false)
            restore874()
        }
        guard let root = root874 else { return }
        if running874 { rerun874 = true; return }
        running874 = true
        syncing874 = true
        manualSync874 = manual
        blockedDomains874 = []
        pendingAlign874 = 0
        let generation = syncGeneration874
        defer {
            running874 = false
            syncing874 = false
            manualSync874 = false
            lastSyncEnd874 = Date()
            // 应用远端写回的 UD 不算本地变化，快照刷新到现状免得回声推送
            lastPrefSnapshot874 = prefSnapshot874()
            lastManualSnapshot875 = manualSnapshot875()
            if rerun874 { rerun874 = false; schedulePull874() }
        }
        // H4 身份解析：iCloud 同步自己触发账号 uid 解析（节流 10 分钟），
        // 自己触发；解析不到的源本轮按组合键/不进同步，下轮再对
        if Date().timeIntervalSince(lastResolve874) > 600,
           SourceStore.shared.sources.contains(where: {
               CloudSync.kinds.contains($0.kind) && $0.isLoggedIn && CloudSync.cachedUID($0) == nil
           }) {
            lastResolve874 = Date()
            await CloudSync.resolve()
        }
        // 875 登录域关着但本机登录文件还在（关时未连接 / 中途发布）：删掉撤回
        await withdrawClosedLogin875(root)
        var othersByID: [UUID: ICOtherDevice874] = [:]
        var anyPending = false
        var domainErrors: [String] = []
        // Low：一域抛错不中断后续域；H11：每域前复查开关与 generation，
        // 关域/关总开关后在途轮次不再写回已关的域
        func run874(_ domain: ICSyncDomain874,
                    _ body: () async throws -> (pending: Bool, others: [ICOtherDevice874])) async {
            guard generation == syncGeneration874, enabled874, domainEnabled874(domain) else { return }
            do {
                let r = try await body()
                anyPending = anyPending || r.pending
                for o in r.others {
                    if let old = othersByID[o.id], old.updatedAt >= o.updatedAt { continue }
                    othersByID[o.id] = o
                }
            } catch {
                domainErrors.append(domain.title874)
                blockedDomains874.insert(domain.rawValue)
            }
            applying874 = false   // 域内抛错也不留 applying 卡死
        }
        await run874(.favorites) { try await syncFavorites874(root) }
        await run874(.progress) { try await syncProgress874(root) }
        await run874(.live) { try await syncLive874(root) }
        await run874(.preferences) { try await syncPreferences874(root) }
        await run874(.reading) { try await syncReading875(root) }
        await run874(.podcastRadio) { try await syncPodcastRadio875(root) }
        await run874(.stats) { try await syncStats875(root) }
        await run874(.manual) { try await syncManual875(root) }
        await run874(.sources) { try await syncSources875(root) }
        await run874(.library) { try await syncLibrary875(root) }
        await run874(.login) { try await syncLogin875(root) }
        await run874(.loginRotate) { try await syncLoginRotate875(root) }
        // H11：在途期间关域/关总开关，轮末再撤回登录文件，防发布竞态写回
        await withdrawClosedLogin875(root)
        if !enabled874 {
            for domain in [ICSyncDomain874.login, .loginRotate] {
                await withdrawLoginFile875(domain, root: root)
            }
        }
        guard generation == syncGeneration874, enabled874 else { return }
        otherDevices874 = othersByID.values.sorted { $0.updatedAt > $1.updatedAt }
        // 状态文案属实（Medium）：有阻断/待下载/待对齐就不报「已同步」
        if !domainErrors.isEmpty {
            error874 = "这些内容同步失败：" + domainErrors.joined(separator: "、")
            status874 = "部分同步失败"
        } else if !blockedDomains874.isEmpty {
            let names = ICSyncDomain874.allCases
                .filter { blockedDomains874.contains($0.rawValue) }
                .map(\.title874).joined(separator: "、")
            error874 = "\(names) 有文件损坏、版本太新或本地数据为空，已暂停删除同步，其余已同步"
            status874 = "部分暂停"
        } else if anyPending {
            if error874?.hasPrefix("所选文件夹不在") != true { error874 = nil }
            status874 = "有文件还在 iCloud 下载中，稍后自动补齐"
        } else if pendingAlign874 > 0 {
            if error874?.hasPrefix("所选文件夹不在") != true { error874 = nil }
            status874 = "已同步，\(pendingAlign874) 条待对齐（加对应网盘后自动落地）"
            lastSyncAt874 = Date()
            d.set(lastSyncAt874, forKey: "icsync874.lastSyncAt")
        } else {
            if error874?.hasPrefix("所选文件夹不在") != true { error874 = nil }
            status874 = "已同步"
            lastSyncAt874 = Date()
            d.set(lastSyncAt874, forKey: "icsync874.lastSyncAt")
        }
    }

    // MARK: 跨设备身份映射（同 LibrarySync 口径：本机源 UUID ↔ 网盘身份串；
    // 无身份的源 Emby/Jellyfin/分享链接只存本机，不进同步文件）

    func identityMaps874() -> (toId: [String: String], toLocal: [String: UUID]) {
        var toId: [String: String] = [:], toLocal: [String: UUID] = [:]
        for s in SourceStore.shared.sources {
            guard let i = SyncDrive.identity(s) else { continue }
            toId[s.id.uuidString] = i
            if toLocal[i] == nil { toLocal[i] = s.id }
        }
        return (toId, toLocal)
    }

    func outKey874(_ k: String, _ m: [String: String]) -> String? {
        guard k.count > 37, k[k.index(k.startIndex, offsetBy: 36)] == ":",
              UUID(uuidString: String(k.prefix(36))) != nil else { return k }
        guard let i = m[String(k.prefix(36))] else { return nil }
        return i + "|" + k.dropFirst(37)
    }

    func musicOut874(_ k: String, _ m: [String: String]) -> String? {
        guard let o = outKey874(k, m), o != k else { return nil }
        return o
    }

    func inKey874(_ k: String, _ m: [String: UUID]) -> String? {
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

    // MARK: 域一 收藏与歌单
    // 影视收藏/待看/已看（ItemMarks）+ 歌曲收藏/歌单（MusicUserData）+
    // 专辑/歌手收藏（FavoriteManager）。首次开启并集合并，之后逐条 LWW+墓碑。

    private func syncFavorites874(_ root: URL) async throws -> (pending: Bool, others: [ICOtherDevice874]) {
        let maps = identityMaps874()
        let marks = ItemMarks.shared
        let music = MusicUserData.shared
        var current: [String: ICFavValue874] = [:]
        for (i, id) in marks.favorites.sorted().enumerated() { current["mark.fav|" + id] = .init(order: i) }
        for (i, id) in marks.watchlist.sorted().enumerated() { current["mark.list|" + id] = .init(order: i) }
        for id in marks.watched {
            if let ok = outKey874(id, maps.toId) { current["mark.watched|" + ok] = .init(order: 0) }
        }
        for (i, id) in music.favorites.enumerated() {
            if let ok = musicOut874(id, maps.toId) { current["track|" + ok] = .init(order: i) }
        }
        for (i, id) in FavoriteManager.shared.favoriteAlbumOrder.enumerated() {
            current["album|" + id] = .init(order: i)
        }
        for (i, id) in FavoriteManager.shared.favoriteArtistOrder.enumerated() {
            current["artist|" + id] = .init(order: i)
        }
        let knownFav874 = knownEntries874(.favorites, as: ICFavValue874.self)
        for (i, p) in music.playlists.enumerated() {
            var synced = p
            synced.tracks = p.tracks.compactMap { musicOut874($0, maps.toId) }
            // C3：歌单里本机没加网盘的曲目不在本地 tracks 里，把 known 歌单
            // 里表示不了的曲目带回，避免整单重打时间把别台曲目冲掉
            if let kv = knownFav874["playlist|" + p.id.uuidString]?.value?.playlist {
                for t in kv.tracks where inKey874(t, maps.toLocal) == nil
                    && !synced.tracks.contains(t) {
                    synced.tracks.append(t)
                }
            }
            current["playlist|" + p.id.uuidString] = .init(order: i, playlist: synced)
        }
        // C3/C7：表示不了的 known 条目 carry；整类本地为空（读失败/没加
        // 网盘）时该类 carry 不墓碑，手动立即同步才允许整类清空传播
        var carryFav874: Set<String> = []
        let classEmpty874: [(String, Bool)] = [
            ("mark.fav|", marks.favorites.isEmpty),
            ("mark.list|", marks.watchlist.isEmpty),
            ("track|", music.favorites.isEmpty),
            ("album|", FavoriteManager.shared.favoriteAlbumOrder.isEmpty),
            ("artist|", FavoriteManager.shared.favoriteArtistOrder.isEmpty),
            ("playlist|", music.playlists.isEmpty),
        ]
        for (k, e) in knownFav874 where !e.deleted && current[k] == nil {
            if k.hasPrefix("track|"),
               inKey874(String(k.dropFirst(6)), maps.toLocal) == nil {
                carryFav874.insert(k); continue
            }
            if k.hasPrefix("mark.watched|"),
               inKey874(String(k.dropFirst(13)), maps.toLocal) == nil {
                carryFav874.insert(k); continue
            }
            if !manualSync874,
               classEmpty874.contains(where: { k.hasPrefix($0.0) && $0.1 }) {
                carryFav874.insert(k)
            }
        }
        if !carryFav874.isEmpty { pendingAlign874 += carryFav874.count }
        if classEmpty874.contains(where: { $0.1 }), !manualSync874,
           knownFav874.keys.contains(where: { k in classEmpty874.contains { k.hasPrefix($0.0) && $0.1 } }) {
            blockedDomains874.insert(ICSyncDomain874.favorites.rawValue)
        }

        let r = await mergeDomain874(.favorites, root: root, current: current,
                                     orderOnly: { $0.playlist == $1.playlist },
                                     carry: carryFav874)
        if !r.pending { applyFavorites874(r.merged, maps: maps) }
        saveKnown874(.favorites, r.merged)
        try await publish874(.favorites, root: root, entries: r.merged)
        return (r.pending, r.others)
    }

    private func applyFavorites874(_ merged: [String: ICSyncEntry874<ICFavValue874>],
                                   maps: (toId: [String: String], toLocal: [String: UUID])) {
        func alive(_ prefix: String) -> [(String, ICFavValue874)] {
            merged.compactMap { k, e in
                guard k.hasPrefix(prefix), !e.deleted, let v = e.value else { return nil }
                return (String(k.dropFirst(prefix.count)), v)
            }.sorted { $0.1.order < $1.1.order }
        }
        applying874 = true
        defer { applying874 = false }
        let marks = ItemMarks.shared
        marks.syncing = true
        marks.favorites = Set(alive("mark.fav|").map(\.0))
        marks.watchlist = Set(alive("mark.list|").map(\.0))
        var watched = Set(alive("mark.watched|").compactMap { inKey874($0.0, maps.toLocal) })
        // 本机无身份源的已看只存本机，合并时保留
        watched.formUnion(marks.watched.filter { outKey874($0, maps.toId) == nil })
        marks.watched = watched
        marks.syncing = false

        let music = MusicUserData.shared
        let localOnlyTracks = music.favorites.filter { musicOut874($0, maps.toId) == nil }
        let tracks = alive("track|").compactMap { inKey874($0.0, maps.toLocal) } + localOnlyTracks
        var playlists: [MusicPlaylist] = []
        for (_, v) in alive("playlist|") {
            guard var p = v.playlist else { continue }
            let localOnly = music.playlists.first { $0.id == p.id }?.tracks
                .filter { musicOut874($0, maps.toId) == nil } ?? []
            p.tracks = p.tracks.compactMap { inKey874($0, maps.toLocal) } + localOnly
            playlists.append(p)
        }
        music.applySync874(favorites: tracks, playlists: playlists)
        FavoriteManager.shared.applySync874(albums: alive("album|").map(\.0),
                                             artists: alive("artist|").map(\.0))
    }

    // MARK: 域二 播放进度
    // 影视继续观看走 Resume（UserDefaults）；有声书/播客不走 Resume，各走自己的
    // MusicResume（Audiobooks/resume.json、Podcasts/resume.json），875 并入本域：
    // 键 abook|<身份>|<file id>（本机源 abook|local|<相对路径>）、pod:<feedKey>:<guid>，
    // 映射与应用见 ICSync875A。电子书/漫画阅读进度不在这里（reading 域另接）。

    private func syncProgress874(_ root: URL) async throws -> (pending: Bool, others: [ICOtherDevice874]) {
        let maps = identityMaps874()
        let snap = Resume.snapshot()
        var current: [String: ICProgValue874] = [:]
        var times: [String: Date] = [:]
        for (k, ms) in snap.ms where ms > 0 {
            guard let ok = outKey874(k, maps.toId) else { continue }
            current[ok] = .init(ms: ms, total: snap.totals[k] ?? 0)
            if let at = snap.at[k] { times[ok] = at }
        }
        // 875 有声书+播客进度并入同一域
        let extra875 = progressExtra875(maps)
        for (k, v) in extra875.current { current[k] = v }
        for (k, t) in extra875.times { times[k] = t }
        // 本机表示不了的已知条目（没加这个网盘/没订这个节目/没有本机源）带回 current，
        // 不然已知比对会误打墓碑把别台的进度删掉；表示得了而本地没有的才是真删除。
        let known = knownEntries874(.progress, as: ICProgValue874.self)
        for (k, e) in known where !e.deleted && current[k] == nil {
            guard let v = e.value else { continue }
            let representable875: Bool
            if k.hasPrefix("abook|") {
                representable875 = abookInKey875(k, maps) != nil
            } else if k.hasPrefix("pod:") {
                representable875 = podInKey875(k) != nil
            } else {
                representable875 = inKey874(k, maps.toLocal) != nil
            }
            if !representable875 { current[k] = v }
        }
        let r = await mergeDomain874(.progress, root: root, current: current, currentTimes: times)
        var merged = r.merged
        // 本地清掉的进度留墓碑带真实清除时间进合并：影视 Resume 的 ms=0，
        // 有声书/播客 MusicResume 的 cleared875（清除整本/标记未听同理）
        var cleared875: [(String, Date)] = extra875.cleared
        for (k, ms) in snap.ms where ms == 0 {
            guard let ok = outKey874(k, maps.toId), let at = snap.at[k] else { continue }
            cleared875.append((ok, at))
        }
        for (ok, at) in cleared875 {
            if let e = merged[ok], e.updatedAt >= at { continue }
            merged[ok] = ICSyncEntry874(updatedAt: at, deleted: true, value: nil)
        }
        if !r.pending {
            applying874 = true
            var changed = false
            for (k, e) in merged {
                // 875 有声书/播客条目不走影视 Resume，单独应用（见 applyProgressExtra875）
                if k.hasPrefix("abook|") || k.hasPrefix("pod:") { continue }
                guard let lk = inKey874(k, maps.toLocal) else { continue }
                let localAt = snap.at[lk] ?? .distantPast
                guard e.updatedAt > localAt else { continue }
                if e.deleted {
                    d.set(0, forKey: "resume." + lk)
                    d.removeObject(forKey: "resume.total." + lk)
                } else if let v = e.value {
                    d.set(v.ms, forKey: "resume." + lk)
                    if v.total > 0 { d.set(v.total, forKey: "resume.total." + lk) }
                } else { continue }
                d.set(e.updatedAt, forKey: "resume.at." + lk)
                changed = true
            }
            applyProgressExtra875(merged, maps)
            applying874 = false
            if changed { NotificationCenter.default.post(name: .resumeChanged, object: nil) }
        }
        saveKnown874(.progress, merged)
        try await publish874(.progress, root: root, entries: merged)
        return (r.pending, r.others)
    }

    // MARK: 域三 直播源与订阅
    // 订阅按 url 认身份（UUID 各机不同）；收藏频道按 订阅url|tvgID|名|首线路 认。
    // 875 最近观看同口径进本域（recent| 前缀，值带 order 顺序）：本地最近没有时间戳，
    // 条目时间近似为同步时刻减 order 分钟，逐条 LWW 后按 order 还原顺序——
    // 双机交替看时顺序是近似拼的，不保证严格按真实观看时刻交错。
    // 源 URL 可能含账号密码，明文进用户自己的 iCloud 文件夹，页面小字已提示。

    private func syncLive874(_ root: URL) async throws -> (pending: Bool, others: [ICOtherDevice874]) {
        let store = LiveTVStore816.shared
        var current: [String: ICLiveValue874] = [:]
        var times: [String: Date] = [:]
        for s in store.subscriptions {
            var synced = s
            // 875 本机 UUID 不进同步值（两边永远不等会每轮互相重打时间翻条目），
            // 应用时新订阅在本机现生成 id，对齐靠 url
            synced.id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
            synced.updatedAt = nil    // 刷新时间/错误是本机状态，进同步会误复活别台删掉的源
            synced.lastError = nil
            current["sub|" + s.url] = .init(sub: synced)
        }
        let subURLByID = Dictionary(store.subscriptions.map { ($0.id, $0.url) },
                                     uniquingKeysWith: { a, _ in a })
        for id in store.favorites {
            guard let ch = store.channel(id), let subURL = subURLByID[ch.subID] else { continue }
            current["fav|\(subURL)|\(ch.tvgID)|\(ch.name)|\(ch.urls.first ?? "")"] = .init()
        }
        // 875 最近观看（最近在前，order 即下标；清空最近靠条目消失打墓碑）
        let now875 = Date()
        for (i, id) in store.recents.enumerated() {
            guard let ch = store.channel(id), let subURL = subURLByID[ch.subID] else { continue }
            let key = "recent|\(subURL)|\(ch.tvgID)|\(ch.name)|\(ch.urls.first ?? "")"
            current[key] = .init(order: i)
            times[key] = now875.addingTimeInterval(-Double(i) * 60)
        }
        // 频道还没刷新出来时收藏/最近对不上号：已知条目带回 current 防误墓碑；
        // 订阅本身已不在本地的（被删）不带，让它正常墓碑。频道在而本地没有 = 真取消。
        let known = knownEntries874(.live, as: ICLiveValue874.self)
        var channelCross875: Set<String> = []
        for ch in store.channels {
            if let subURL = subURLByID[ch.subID] {
                channelCross875.insert("\(subURL)|\(ch.tvgID)|\(ch.name)|\(ch.urls.first ?? "")")
            }
        }
        let localSubURLs875 = store.subscriptions.map(\.url)
        var carryLive874: Set<String> = []
        for (k, e) in known where !e.deleted && current[k] == nil {
            let cross875: String
            if k.hasPrefix("fav|") {
                cross875 = String(k.dropFirst(4))
            } else if k.hasPrefix("recent|") {
                cross875 = String(k.dropFirst(7))
            } else if k.hasPrefix("sub|") {
                // C7：订阅整表为空（读失败）carry 不墓碑；手动同步才整类清空
                if store.subscriptions.isEmpty && !manualSync874 { carryLive874.insert(k) }
                continue
            } else {
                continue
            }
            if channelCross875.contains(cross875) { continue }
            // 频道还没刷新出来/订阅不在本机：carry 待对齐，不记落地（C1）
            if localSubURLs875.contains(where: { cross875.hasPrefix($0 + "|") })
                || store.channels.isEmpty || !store.loaded820 {
                carryLive874.insert(k)
            }
        }
        if !carryLive874.isEmpty { pendingAlign874 += carryLive874.count }
        if store.subscriptions.isEmpty, !manualSync874,
           known.keys.contains(where: { $0.hasPrefix("sub|") }) {
            blockedDomains874.insert(ICSyncDomain874.live.rawValue)
        }
        let r = await mergeDomain874(.live, root: root, current: current,
                                     currentTimes: times, orderOnly: { $0.sub == $1.sub }, carry: carryLive874)
        if !r.pending { applyLive874(r.merged) }
        saveKnown874(.live, r.merged)
        try await publish874(.live, root: root, entries: r.merged)
        return (r.pending, r.others)
    }

    private func applyLive874(_ merged: [String: ICSyncEntry874<ICLiveValue874>]) {
        let store = LiveTVStore816.shared
        var subs: [LiveSubscription816] = []
        var favKeys: [String] = []
        var recentPairs875: [(String, Int)] = []
        for (k, e) in merged where !e.deleted {
            if k.hasPrefix("sub|"), let s = e.value?.sub { subs.append(s) }
            else if k.hasPrefix("fav|") { favKeys.append(String(k.dropFirst(4))) }
            else if k.hasPrefix("recent|") {
                recentPairs875.append((String(k.dropFirst(7)), e.value?.order ?? 999))
            }
        }
        let recentKeys875 = recentPairs875.sorted { $0.1 < $1.1 }.map { $0.0 }
        // 收藏/最近先存待对齐键：频道还没刷新出来时下轮同步再对，不丢
        d.set(favKeys, forKey: "icsync874.liveFavKeys")
        d.set(recentKeys875, forKey: "icsync874.liveRecentKeys")
        let aligned874 = Set(store.channels.compactMap { ch -> String? in
            guard let u = store.subscriptions.first(where: { $0.id == ch.subID })?.url
            else { return nil }
            return "\(u)|\(ch.tvgID)|\(ch.name)|\(ch.urls.first ?? "")"
        })
        pendingAlign874 += favKeys.filter { !aligned874.contains($0) }.count
        pendingAlign874 += recentKeys875.filter { !aligned874.contains($0) }.count
        applying874 = true
        store.applySync874(subscriptions: subs, favoriteKeys874: favKeys, recentKeys874: recentKeys875)
        applying874 = false
    }

    // MARK: 域四 设置偏好（白名单，绝不含密码/token/API key/登录凭据）

    static let prefWhitelist874: [(key: String, kind: String)] = [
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
        ("cruiseSeconds", "int"),
        ("dailyGoal", "int"), ("yearlyGoal", "int"),
        ("book.defaultIntro", "double"), ("book.defaultOutro", "double"),
    ]

    private func prefSnapshot874() -> String {
        Self.prefWhitelist874.map { key, _ in
            "\(key)=\(d.object(forKey: key).map { String(describing: $0) } ?? "-")"
        }.joined(separator: ";")
    }

    private func syncPreferences874(_ root: URL) async throws -> (pending: Bool, others: [ICOtherDevice874]) {
        var current: [String: ICPrefValue874] = [:]
        for (key, kind) in Self.prefWhitelist874 {
            guard d.object(forKey: key) != nil else { continue }   // 没设过的不推，不拿默认值压别台
            switch kind {
            case "bool": current[key] = .init(bool: d.bool(forKey: key))
            case "int": current[key] = .init(int: d.integer(forKey: key))
            case "double": current[key] = .init(double: d.double(forKey: key))
            default: current[key] = .init(string: d.string(forKey: key))
            }
        }
        let r = await mergeDomain874(.preferences, root: root, current: current)
        if !r.pending {
            applying874 = true
            for (key, kind) in Self.prefWhitelist874 {
                guard let e = r.merged[key] else { continue }
                if e.deleted {
                    d.removeObject(forKey: key)
                } else if let v = e.value {
                    switch kind {
                    case "bool": if let x = v.bool { d.set(x, forKey: key) }
                    case "int": if let x = v.int { d.set(x, forKey: key) }
                    case "double": if let x = v.double { d.set(x, forKey: key) }
                    default: if let x = v.string { d.set(x, forKey: key) }
                    }
                }
            }
            // 阅读目标内存态跟上（dailyGoal/yearlyGoal 只写 UD 不生效）
            if let v = d.object(forKey: "dailyGoal") as? Int, YUEBridge.stats.dailyGoal != v {
                YUEBridge.stats.dailyGoal = v
            }
            if let v = d.object(forKey: "yearlyGoal") as? Int, YUEBridge.stats.yearlyGoal != v {
                YUEBridge.stats.yearlyGoal = v
            }
            applying874 = false
            lastPrefSnapshot874 = prefSnapshot874()
        }
        saveKnown874(.preferences, r.merged)
        try await publish874(.preferences, root: root, entries: r.merged)
        return (r.pending, r.others)
    }
}

// MARK: - 874 设置 › 多设备同步 顶部 iCloud 区（按预览图，白底 758 口径、字号锁定）

/// 882 选同步文件夹走 UIKit 原地打开，不用 SwiftUI fileImporter：
/// fileImporter 是拷贝导入语义（asCopy），选文件夹时进空文件夹点「打开」
/// 没反应、选择器不收起（用户真机视频）；目录授权的正规路是
/// UIDocumentPickerViewController(forOpeningContentTypes:[.folder], asCopy:false)，
/// 回 security-scoped URL 再存 bookmark（同 Player.swift SubFilePicker 呈现法）。
final class FolderPicker882: NSObject, UIDocumentPickerDelegate {
    // 884 delegate 改非隔离派发回主线程（同 883 LocalFilePicker883 口径；
    // 882 整类 @MainActor conform delegate 是嫌疑之一），present 在途 guard
    // 防重复触发重弹（真机回页后选择器自行再弹）
    @MainActor private static var current884: FolderPicker882?
    private let onPick882: (URL) -> Void
    private let onCancel884: (Bool) -> Void   // true=回调 urls 为空（没选上），false=用户取消
    private let onFail884: () -> Void
    private init(_ f: @escaping (URL) -> Void, onCancel: @escaping (Bool) -> Void,
                 onFail: @escaping () -> Void) {
        onPick882 = f; onCancel884 = onCancel; onFail884 = onFail
    }

    /// 已有选择器在呈现/重试中时忽略重复触发（返回 true 不报错），防重弹循环；
    /// 找不到顶层 VC 或重试耗尽走 onFail 明说，不静默
    @MainActor static func present882(_ f: @escaping (URL) -> Void,
                                      onCancel: @escaping (Bool) -> Void = { _ in },
                                      onFail: @escaping () -> Void = {}) -> Bool {
        guard current884 == nil else { return true }
        let picker = FolderPicker882(f, onCancel: onCancel, onFail: onFail)
        current884 = picker
        present884(attempt: 0, picker: picker)
        return true
    }

    @MainActor private static func present884(attempt: Int, picker: FolderPicker882) {
        guard current884 === picker else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let root = (scenes.flatMap(\.windows).first { $0.isKeyWindow }
                          ?? scenes.first?.windows.first)?.rootViewController else {
            current884 = nil; picker.onFail884(); return
        }
        var top = root
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        // 上一层还在收起动画里：等它收净再呈现，免得 present 被系统吞掉
        if top.isBeingDismissed || top.transitionCoordinator != nil {
            guard attempt < 10 else { current884 = nil; picker.onFail884(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                present884(attempt: attempt + 1, picker: picker)
            }
            return
        }
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        vc.delegate = picker
        vc.allowsMultipleSelection = false
        top.present(vc, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let f = onPick882, c = onCancel884
        Task { @MainActor in
            Self.current884 = nil
            if let u = urls.first { f(u) } else { c(true) }
        }
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        let c = onCancel884
        Task { @MainActor in Self.current884 = nil; c(false) }
    }
}

struct ICloudSyncSection874: View {
    @ObservedObject private var sync = ICloudFolderSync874.shared
    // 884 开关状态机：旧绑定 get=enabled874、set(true) 只弹选择器不改状态，
    // 选择器收起后 SwiftUI 把开关内部 on 态重放 set(true)，hasFolder 仍假
    // 就再弹选择器（真机回页后自行重弹）。desiredOn884 承接用户意图：
    // 选/连期间开关保持开，取消/失败复位，成功由 enabled874 接管
    @State private var desiredOn884 = false
    @State private var connecting884 = false

    // 878 编译修复：body 拆命名分区，防 type-check 超时
    var body: some View {
        Group {
            mainSection874
            if sync.enabled874 {
                domainsSection874
                statusSection874
            }
        }
        // 884 enabled 被别处关掉（换账号断开等）时意图态跟随复位，不残留假开
        .onChange(of: sync.enabled874) { _, on in
            if !on && !connecting884 { desiredOn884 = false }
        }
    }

    private func pickFolder882() {
        _ = FolderPicker882.present882({ url in
            connecting884 = true
            sync.noteConnecting884()
            Task { @MainActor in
                await sync.connect874(picked: url)
                connecting884 = false
                if !sync.enabled874 { desiredOn884 = false }
            }
        }, onCancel: { empty in
            connecting884 = false
            desiredOn884 = false
            if empty {
                sync.notePickError880(NSError(domain: "HarkPlayer", code: 884,
                                              userInfo: [NSLocalizedDescriptionKey: "没选上文件夹，请重新选择"]))
            }
        }, onFail: {
            connecting884 = false
            desiredOn884 = false
            sync.notePickError880(NSError(domain: "HarkPlayer", code: 882,
                                          userInfo: [NSLocalizedDescriptionKey: "文件夹选择器打不开，请重试"]))
        })
    }

    private var mainSection874: some View {
        Group {
            SettingsSection(footer: "开启后选择 iCloud Drive 中的文件夹（选本机文件夹只在本机存，不会同步到别台），各设备选同一个。同步文件放在你选的文件夹里，删掉文件夹需重新选择。直播源、播客与电台地址可能内嵌账号密码，会明文存在该文件夹中。影视扫库结果也走 iCloud 文件夹同步。整类数据在本机为空时默认不传播清空，确认要清空到别台时点「立即同步」。", dividerInset: 16) {
                PlainToggleRow687(title: "iCloud 同步",
                                  subtitle: "在设备间同步收藏、进度、直播源和设置",
                                  isOn: Binding(
                                    get: { sync.enabled874 || desiredOn884 },
                                    set: { on in
                                        if on {
                                            if sync.hasFolder874 { sync.setEnabled874(true) }
                                            else if !connecting884 {
                                                desiredOn884 = true
                                                pickFolder882()
                                            }
                                        } else {
                                            desiredOn884 = false
                                            sync.setEnabled874(false)
                                        }
                                    }))
                if sync.hasFolder874 || sync.error874 != nil || connecting884 {
                    PlainRow687(title: sync.folderLabel874.isEmpty ? "同步文件夹" : sync.folderLabel874,
                                subtitle: connecting884 ? "正在连接同步文件夹…" : sync.error874) {
                        Button(connecting884 ? "连接中" : (sync.error874 == nil ? "更换" : "重新选择")) {
                            if !connecting884 { desiredOn884 = true; pickFolder882() }
                        }
                        .font(.system(size: SettingsMetrics.valueSize))
                        .foregroundStyle(.blue)
                        .disabled(connecting884)
                    }
                }
            }
        }
    }

    private var domainsSection874: some View {
                SettingsSection(title: "同步内容", dividerInset: 16) {
                    ForEach(ICSyncDomain874.allCases, id: \.rawValue) { domain in
                        PlainToggleRow687(title: domain.title874, subtitle: domain.note875, isOn: Binding(
                            get: { sync.domainEnabled874(domain) },
                            set: { sync.domainOn874[domain.rawValue] = $0 }
                        ))
                    }
                }

    }

    private var statusSection874: some View {
                SettingsSection(dividerInset: 16) {
                    PlainRow687(title: "上次同步", subtitle: statusLine874) {
                        if sync.syncing874 { ProgressView() }
                    }
                    if sync.otherDevices874.isEmpty {
                        PlainRow687(title: "其他设备",
                                    subtitle: "还没有其他设备同步过，各设备选同一个 iCloud 文件夹后会出现在这里") {
                            EmptyView()
                        }
                    }
                    ForEach(sync.otherDevices874) { dev in
                        PlainRow687(title: dev.name) {
                            Text(relative874(dev.updatedAt))
                                .font(.system(size: SettingsMetrics.valueSize))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        Task { await sync.syncNow874(manual: true) }
                    } label: {
                        Text(sync.syncing874 ? "同步中…" : "立即同步")
                            .font(.system(size: SettingsMetrics.titleSize, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(Color(white: 0.12), in: Capsule())
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(sync.syncing874)
                }
    }

    private var statusLine874: String {
        if let e = sync.error874 { return e }
        guard let at = sync.lastSyncAt874 else {
            return sync.status874.isEmpty ? "还没有同步记录" : sync.status874
        }
        let base = "\(relative874(at)) · \(sync.deviceName874)（本机）"
        return sync.status874.isEmpty || sync.status874 == "已同步" ? base : "\(base) · \(sync.status874)"
    }

    private func relative874(_ date: Date) -> String {
        let s = Date().timeIntervalSince(date)
        if s < 60 { return "刚刚" }
        if s < 3600 { return "\(Int(s / 60)) 分钟前" }
        if s < 86400 { return "\(Int(s / 3600)) 小时前" }
        let f = DateFormatter()
        f.dateFormat = "M月d日 HH:mm"
        return f.string(from: date)
    }
}
