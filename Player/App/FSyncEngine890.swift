// 890 FolderSync 包落地（类名加 FSync*890 前缀防碰撞）
// 895 全修 A：串行操作队列+世代号防断开/更换竞态；import 先读后 collect 再 merge，
// 只 apply 真正变化的域；按域开关过滤导入/导出；撤回持久 pending 对账重试；
// 未下载/解码失败不报已同步；旧 874/875 残留检测。布局/功能口径不变。
import Foundation
import Combine
#if canImport(UIKit)
import UIKit
#endif

/// 自签 App 的多设备同步：
/// 本地 SQLite 为真相；iCloud Drive 中用户选定的文件夹只做「信箱」，
/// 每台设备只写 Devices/<设备ID>/<分类>.json，读所有其他设备的文件并合并。
@MainActor
final class FSyncEngine890: ObservableObject {
    @Published private(set) var isConnected = false
    @Published private(set) var folderName: String?
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var isSyncing = false
    @Published var errorMessage: String?
    /// 旧 874/875 残留提示（设置页显示 + 清理按钮）；nil = 无残留
    @Published private(set) var legacyWarning890: String?
    /// 待撤回文件数（关域/断开后删除失败、等下次对账重试）
    @Published private(set) var pendingWithdrawCount890 = 0
    /// 919 阶段诊断字：选文件夹→连接每一步走到哪、失败在哪，设置页常显；
    /// 持久化到 UserDefaults，杀进程重进也能看到上次停在哪一步。
    @Published private(set) var diag919: String?
    /// 919 连接进行中标记：开关误发关闭信号时不许静默杀掉在途连接
    @Published private(set) var connecting919 = false

    func setDiag919(_ text: String?) {
        diag919 = text
        if let text {
            UserDefaults.standard.set(text, forKey: "fsync919.diag")
        } else {
            UserDefaults.standard.removeObject(forKey: "fsync919.diag")
        }
    }

    let store: FSyncLocalStore890
    // 895 桥接钩子（替代旧 onDidImport890/onWillExport890）：
    // collectBeforeImport890 在 merge 前收集本地未收集改动（防 import 覆盖）；
    // collectBeforeExport890 在写出前收集；applyChangedDomains890 只收到
    // merge 真正变化的域 + 本轮导入是否完整（无未下载/失败文件）。
    var collectBeforeImport890: ((_ manual: Bool) async -> Void)?
    var collectBeforeExport890: ((_ manual: Bool) async -> Void)?
    var applyChangedDomains890: ((_ changed: Set<String>, _ importComplete: Bool) async -> Void)?
    /// 当前启用的域集合；nil = 桥接未接线（不导入不导出，防登录域默认关被绕过）
    var enabledDomains890: (() -> Set<String>)?
    /// 断开/更换文件夹时要撤回已发布文件的域（登录两档，桥接注入）
    var withdrawOnDisconnect890: Set<String> = []
    /// 全部域集合（桥接注入）：接入文件夹时把禁用域的本机旧发布文件撤回
    var allDomains890: Set<String> = []

    private let io: FSyncIO890
    private var root: URL?                       // 已获得访问权的同步文件夹
    private var rootAccessGranted890 = false     // root 的 startAccessing 是否成功（配对 stop）
    private var rootBookmark890: Data?           // 当前 root 的书签（pending 撤回定位旧文件夹用）
    private var presenter: FSyncFolderPresenter890?
    private var exportTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    /// 串行操作队列：import/export/connect/withdraw 逐个跑，杜绝重入交错
    private var opTail890: Task<Void, Never>?
    private var syncDepth890 = 0
    /// 世代号：断开/更换即递增，在途操作在检查点发现世代变化就静默放弃
    private var generation890 = 0
    private var userDisconnected890 = false
    private var importQueued890 = false          // presenter/轮询触发合并，避免队列堆积

    private static let bookmarkKey = "fsync890.bookmark"
    private static let pendingKey = "fsync890.pendingWithdraw"
    private let exportDelay: Double = 2          // 改动后多久写出（秒）
    private let pollInterval: Double = 20        // 前台轮询间隔（秒）

    init(store: FSyncLocalStore890) {
        self.store = store
        self.io = FSyncIO890(deviceID: store.deviceID)
        pendingWithdrawCount890 = Self.loadPending890().count
        diag919 = UserDefaults.standard.string(forKey: "fsync919.diag")
        observers.append(NotificationCenter.default.addObserver(
            forName: .fsyncStoreDidChange890, object: store, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.scheduleExport() }
            })
        #if canImport(UIKit)
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.exportInBackground890() }
            })
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.isConnected else { return }
                    await self.syncNow()
                    self.startPolling()
                }
            })
        #endif
    }

    // MARK: - 操作队列

    private func enqueue890(_ op: @escaping @MainActor () async -> Void) async {
        let prev = opTail890
        let task = Task { @MainActor in
            await prev?.value
            await op()
        }
        opTail890 = task
        await task.value
    }

    private func enqueueDetached890(_ op: @escaping @MainActor () async -> Void) {
        let prev = opTail890
        opTail890 = Task { @MainActor in
            await prev?.value
            await op()
        }
    }

    /// isSyncing 全程覆盖：队列里每个同步类操作都计入深度
    private func withSyncing890(_ body: () async -> Void) async {
        syncDepth890 += 1
        isSyncing = true
        await body()
        syncDepth890 -= 1
        if syncDepth890 <= 0 { syncDepth890 = 0; isSyncing = false }
    }

    // MARK: - 连接

    /// 启动时调用：有书签就恢复连接。书签失效/文件夹不存在/无授权时
    /// 清掉书签并明说，不假装已连接。
    func restore() async {
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) else {
            if diag919 == nil { setDiag919("还没选过同步文件夹：打开开关，进文件夹后点右上「打开」") }
            // 没连接也要对账 pending 撤回（上次关域后被杀进程等）
            enqueueDetached890 { [weak self] in await self?.processPendingWithdraw890() }
            return
        }
        await enqueue890 { [weak self] in
            guard let self, !self.isConnected else { return }
            await self.withSyncing890 {
                var stale = false
                do {
                    #if os(macOS)
                    let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                      bookmarkDataIsStale: &stale)
                    #else
                    let url = try URL(resolvingBookmarkData: data, options: .withoutUI, bookmarkDataIsStale: &stale)
                    #endif
                    try self.validateFolder890(url)
                    try await self.attach890(url, saveBookmark: stale)
                } catch {
                    // 书签指向的文件夹已不存在/无授权：清书签，避免每次启动重复失败
                    UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
                    self.errorMessage = FSyncError890.folderUnavailable.localizedDescription
                    self.setDiag919("✗ 启动恢复失败：保存的文件夹授权失效（\(error.localizedDescription)），请重新打开开关选文件夹")
                    await self.processPendingWithdraw890()
                }
            }
        }
    }

    /// 用户在选择器里选好文件夹后调用。更换时旧文件夹的登录文件先撤回；
    /// 新文件夹接不上则保留旧连接（不丢现有同步），只报错。
    func connect(to url: URL) async {
        userDisconnected890 = false
        connecting919 = true
        setDiag919("③ 已选「\(url.lastPathComponent)」，正在校验文件夹授权…")
        await enqueue890 { [weak self] in
            guard let self else { return }
            await self.withSyncing890 {
                let oldRoot = self.root
                let oldBookmark = self.rootBookmark890
                do {
                    try self.validateFolder890(url)
                    self.setDiag919("④ 授权校验通过，正在创建同步目录…")
                    try await self.attach890(url, saveBookmark: true)
                    // 换到新文件夹：旧文件夹里本机已发布的登录文件撤回（pending 兜底）
                    if let oldRoot, oldRoot.standardizedFileURL != url.standardizedFileURL {
                        for domain in self.withdrawOnDisconnect890 {
                            self.recordPendingWithdraw890(domain: domain, bookmark: oldBookmark, rootPath: oldRoot.path)
                        }
                        await self.processPendingWithdraw890()
                    }
                } catch {
                    self.errorMessage = error.localizedDescription
                    self.setDiag919("✗ 连接失败：\(error.localizedDescription)（文件夹「\(url.lastPathComponent)」）")
                }
            }
            self.connecting919 = false
        }
    }

    /// 关闭同步：只停本机，不删云端非登录文件；登录文件撤回（pending 持久化，
    /// 删除失败下次启动/连接对账重试）；清书签与错误状态。
    func disconnect() {
        // 919：连接途中收到关闭信号要留痕，不许静默复位装没事
        if connecting919 {
            setDiag919("✗ 连接途中收到关闭信号，连接已中断，请重新打开开关选文件夹")
        }
        userDisconnected890 = true
        generation890 += 1
        // 先把登录域撤回登记进 pending（用当前书签定位），再清书签
        if isConnected {
            for domain in withdrawOnDisconnect890 {
                recordPendingWithdraw890(domain: domain, bookmark: rootBookmark890, rootPath: root?.path)
                try? store.purgeDomain890(domain)
            }
        }
        detach890()
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        rootBookmark890 = nil
        errorMessage = nil
        lastSyncedAt = nil
        legacyWarning890 = nil
        // 在途操作先跑完（世代号已让它放弃后续步骤），再对账删除+清 io
        enqueueDetached890 { [weak self] in
            guard let self else { return }
            await self.processPendingWithdraw890()
            if !self.isConnected {
                await self.io.reset()
                if self.userDisconnected890 {
                    UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
                }
            }
        }
    }

    /// 文件夹存在性/目录/授权校验：先 startAccessing 再查存在性
    /// （书签 URL 没拿到授权时 fileExists 可能误报不存在）。
    /// attach890 会再 startAccessing 一次配对 stop；这里停掉校验这次。
    private func validateFolder890(_ url: URL) throws {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        guard exists, isDir.boolValue else { throw FSyncError890.folderUnavailable }
        if !granted && !FileManager.default.isReadableFile(atPath: url.path) {
            throw FSyncError890.folderUnavailable
        }
    }

    /// 接上新 root。失败时不破坏旧连接：io.prepare 成功前不提交新 root，
    /// presenter/root/bookmark 全部在成功后才切换。
    private func attach890(_ url: URL, saveBookmark: Bool) async throws {
        let gen = generation890
        let granted = url.startAccessingSecurityScopedResource()
        do {
            try await io.prepare(root: url)
        } catch {
            if granted { url.stopAccessingSecurityScopedResource() }
            throw error
        }
        guard gen == generation890, !userDisconnected890 else {
            // 接入途中用户断开了：放弃本次连接，io 退回无 root；919 明说不静默
            if granted { url.stopAccessingSecurityScopedResource() }
            await io.reset()
            errorMessage = "连接被中断，请重新打开开关选文件夹"
            setDiag919("✗ 接入途中连接被中断（开关关闭信号），同步未开启，请重新打开开关")
            return
        }
        // 书签：能生成就存（pending 撤回靠它定位）；生成失败不拖垮连接，
        // 但下次启动恢复不了，明说
        var bookmarkData: Data?
        #if os(macOS)
        bookmarkData = try? url.bookmarkData(options: .withSecurityScope)
        #else
        bookmarkData = try? url.bookmarkData(options: .minimalBookmark)
        #endif
        if saveBookmark {
            if let bookmarkData {
                UserDefaults.standard.set(bookmarkData, forKey: Self.bookmarkKey)
            } else {
                errorMessage = "已连接，但保存文件夹授权失败，下次启动需重新选择"
            }
        }
        // 切换：旧 presenter/root 在新连接就绪后才释放
        if let presenter { NSFileCoordinator.removeFilePresenter(presenter) }
        let oldRoot = root
        let oldGranted = rootAccessGranted890
        root = url
        rootAccessGranted890 = granted
        rootBookmark890 = bookmarkData ?? UserDefaults.standard.data(forKey: Self.bookmarkKey)
        if let oldRoot, oldGranted, oldRoot.standardizedFileURL != url.standardizedFileURL {
            oldRoot.stopAccessingSecurityScopedResource()
        }
        isConnected = true
        folderName = url.lastPathComponent
        if saveBookmark, bookmarkData != nil { errorMessage = nil }
        // 919 诊断：书签存没存下、能否解析回文件夹，当场验给用户看
        if saveBookmark {
            if let bookmarkData {
                var stale919 = false
                let resolved919 = try? URL(resolvingBookmarkData: bookmarkData,
                                           options: .withoutUI, bookmarkDataIsStale: &stale919)
                setDiag919(resolved919 != nil
                    ? "⑤ 已连接「\(url.lastPathComponent)」，授权已保存，下次启动自动恢复"
                    : "⑤ 已连接「\(url.lastPathComponent)」，但授权解析回验失败，下次启动可能要重选")
            } else {
                setDiag919("⑤ 已连接「\(url.lastPathComponent)」，但保存授权失败，下次启动需重新选择")
            }
        } else {
            setDiag919("⑤ 已连接「\(url.lastPathComponent)」")
        }

        let p = FSyncFolderPresenter890(url: url.appendingPathComponent("Devices", isDirectory: true)) { [weak self] in
            Task { @MainActor in self?.requestImport890() }
        }
        NSFileCoordinator.addFilePresenter(p)
        presenter = p

        // 禁用域（含默认关的登录域）在该文件夹里的本机旧发布文件撤回：
        // 关着就不能留明文登录文件在文件夹里，pending 对账保证删掉
        let enabledNow = enabledDomains890?() ?? []
        for domain in allDomains890 where !enabledNow.contains(domain) {
            try? store.purgeDomain890(domain)
            recordPendingWithdraw890(domain: domain, bookmark: rootBookmark890, rootPath: url.path)
        }
        await processPendingWithdraw890()
        await syncInternal890(manual: false)
        startPolling()
    }

    private func detach890() {
        stopPolling()
        exportTask?.cancel()
        exportTask = nil
        if let presenter { NSFileCoordinator.removeFilePresenter(presenter) }
        presenter = nil
        if rootAccessGranted890 { root?.stopAccessingSecurityScopedResource() }
        rootAccessGranted890 = false
        root = nil
        isConnected = false
        folderName = nil
    }

    // MARK: - 同步（公开入口全部进串行队列）

    /// 先读入别人的，再写出自己的。manual=true 允许整域清空传播（桥接口径）。
    func syncNow(manual890 manual: Bool = false) async {
        await enqueue890 { [weak self] in
            guard let self else { return }
            await self.withSyncing890 { await self.syncInternal890(manual: manual) }
        }
    }

    func importNow() async {
        await enqueue890 { [weak self] in
            guard let self else { return }
            await self.withSyncing890 { _ = await self.importInternal890(manual: false) }
        }
    }

    func exportNow() async {
        exportTask?.cancel()
        await enqueue890 { [weak self] in
            guard let self else { return }
            await self.withSyncing890 { _ = await self.exportInternal890(manual: false) }
        }
    }

    /// presenter/轮询触发：已排队或正在同步就合并，不堆队列
    private func requestImport890() {
        guard isConnected, !importQueued890, syncDepth890 == 0 else { return }
        importQueued890 = true
        enqueueDetached890 { [weak self] in
            guard let self else { return }
            self.importQueued890 = false
            await self.withSyncing890 { _ = await self.importInternal890(manual: false) }
        }
    }

    private func syncInternal890(manual: Bool) async {
        guard isConnected else { return }
        await processPendingWithdraw890()
        let imported = await importInternal890(manual: manual)
        let exported = await exportInternal890(manual: manual, updateLastSynced: imported)
        if imported && exported {
            lastSyncedAt = Date()
            if errorMessage != nil { errorMessage = nil }
        }
    }

    /// 导入：先读（未变文件 seen 跳过，轮询便宜）→ 有新条目才 collect 本地
    /// 未收集改动 → merge → 只 apply 真正变化的域。
    /// 返回 true = 本轮完整（无未下载/解码失败）；不完整不报已同步。
    @discardableResult
    private func importInternal890(manual: Bool) async -> Bool {
        guard isConnected, let enabled = enabledDomains890?() else { return false }
        let gen = generation890
        do {
            let result = try await io.readOthers(enabledDomains: enabled)
            guard gen == generation890, isConnected else { return false }
            legacyWarning890 = result.legacyWarning
            let complete = result.pendingCount == 0 && result.failedCount == 0
            if !result.items.isEmpty {
                // Critical1：merge 前先把本地防抖窗口内的改动收集进 store，
                // 本地新改动拿到新 counter，不被别台旧条目覆盖
                await collectBeforeImport890?(manual)
                guard gen == generation890, isConnected else { return false }
                // collect 期间用户可能关了某域：merge 前按当前开关再过滤，
                // 关掉的登录域绝不落盘
                let nowEnabled = enabledDomains890?() ?? []
                let toMerge = result.items.filter { nowEnabled.contains($0.domain) }
                let changed = try store.merge(toMerge)
                await applyChangedDomains890?(changed, complete)
            } else {
                // 文件未变不 apply（20s 轮询性能）；仍通知桥接导入完整性
                // （重开域 rebaseline 等待放行靠这个信号）
                await applyChangedDomains890?([], complete)
            }
            guard gen == generation890, isConnected else { return false }
            if complete {
                if !result.items.isEmpty { lastSyncedAt = Date() }
                if errorMessage?.hasPrefix("同步未完成") == true { errorMessage = nil }
            } else {
                var parts: [String] = []
                if result.pendingCount > 0 { parts.append("\(result.pendingCount) 个文件还没下载完") }
                if result.failedCount > 0 { parts.append("\(result.failedCount) 个文件读取失败") }
                errorMessage = "同步未完成：" + parts.joined(separator: "，") + "，稍后自动重试"
            }
            return complete
        } catch {
            if gen == generation890 { handle(error) }
            return false
        }
    }

    /// 导出：只写启用域；启用域在本机无自有条目时删掉旧发布文件（防残留）。
    @discardableResult
    private func exportInternal890(manual: Bool, updateLastSynced: Bool = true) async -> Bool {
        guard isConnected, let enabled = enabledDomains890?() else { return false }
        let gen = generation890
        await collectBeforeExport890?(manual)
        guard gen == generation890, isConnected else { return false }
        do {
            var byDomain: [String: [FSyncItem890]] = [:]
            for domain in enabled {
                byDomain[domain] = try store.itemsWrittenHere(domain: domain)
            }
            try await io.writeMine(byDomain)
            guard gen == generation890, isConnected else { return false }
            if updateLastSynced { lastSyncedAt = Date() }
            // 本域已成功发布，旧的待撤回记录作废（只限当前文件夹）
            for domain in enabled { cancelPendingWithdraw890(domain: domain, currentRootOnly: true) }
            return true
        } catch {
            if gen == generation890 { handle(error) }
            return false
        }
    }

    // MARK: - 撤回（关域/disconnect/更换）

    /// 同步登记撤回：立即清本机 store 记录 + 持久化 pending，再排队删文件。
    /// 进程被杀也不丢：下次启动/连接/同步对账重试。
    func requestWithdraw890(_ domain: String) {
        try? store.purgeDomain890(domain)
        // 未连接（启动初期）时用已存书签定位文件夹，连接后对账删除
        let bookmark = rootBookmark890 ?? UserDefaults.standard.data(forKey: Self.bookmarkKey)
        recordPendingWithdraw890(domain: domain, bookmark: bookmark, rootPath: root?.path)
        enqueueDetached890 { [weak self] in
            guard let self else { return }
            await self.withSyncing890 { await self.processPendingWithdraw890() }
        }
    }

    /// 旧入口保留：等价 requestWithdraw + 等删除对账完成
    func withdrawDomain890(_ domain: String) async {
        requestWithdraw890(domain)
        await enqueue890 { [weak self] in await self?.processPendingWithdraw890() }
    }

    /// 域重新开启：取消当前文件夹下该域的待撤回（别的文件夹的保留，防登录文件残留）
    func cancelPendingWithdraw890(domain: String, currentRootOnly: Bool) {
        var pending = Self.loadPending890()
        let before = pending.count
        pending.removeAll { entry in
            guard entry.domain == domain else { return false }
            if !currentRootOnly { return true }
            return isCurrentRoot890(entry)
        }
        if pending.count != before {
            Self.savePending890(pending)
            pendingWithdrawCount890 = pending.count
        }
    }

    private struct PendingWithdraw890 {
        var domain: String
        var bookmark: Data?
        var rootPath: String?
    }

    private static func loadPending890() -> [PendingWithdraw890] {
        let raw = UserDefaults.standard.stringArray(forKey: pendingKey) ?? []
        return raw.compactMap { line in
            // 格式：域 \t 书签base64（可空）\t 文件夹路径（可空，路径可含 tab 时取余下全部）
            let parts = line.split(separator: "\t", maxSplits: 2,
                                   omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, !parts[0].isEmpty else { return nil }
            let bookmark = parts[1].isEmpty ? nil : Data(base64Encoded: parts[1])
            let path = parts.count > 2 && !parts[2].isEmpty ? parts[2] : nil
            guard bookmark != nil || path != nil else { return nil }
            return PendingWithdraw890(domain: parts[0], bookmark: bookmark, rootPath: path)
        }
    }

    private static func savePending890(_ pending: [PendingWithdraw890]) {
        let raw = pending.map { entry -> String in
            entry.domain + "\t" + (entry.bookmark?.base64EncodedString() ?? "")
                + "\t" + (entry.rootPath ?? "")
        }
        UserDefaults.standard.set(raw, forKey: pendingKey)
    }

    /// pending 条目是否指向当前文件夹（路径优先：同一文件夹每次生成的
    /// 书签字节可能不同，只比书签会误判）
    private func isCurrentRoot890(_ entry: PendingWithdraw890) -> Bool {
        if let path = entry.rootPath, let rootPath = root?.path {
            return URL(fileURLWithPath: path).standardizedFileURL
                == URL(fileURLWithPath: rootPath).standardizedFileURL
        }
        return entry.bookmark != nil && entry.bookmark == rootBookmark890
    }

    private func recordPendingWithdraw890(domain: String, bookmark: Data?, rootPath: String?) {
        guard bookmark != nil || rootPath != nil else { return }
        var pending = Self.loadPending890()
        let exists = pending.contains {
            $0.domain == domain && $0.bookmark == bookmark && $0.rootPath == rootPath
        }
        if !exists {
            pending.append(PendingWithdraw890(domain: domain, bookmark: bookmark, rootPath: rootPath))
            Self.savePending890(pending)
        }
        pendingWithdrawCount890 = pending.count
    }

    /// 对账：逐条删 Devices/<本机ID>/<域>.json；文件不存在算成功；
    /// 域已重新启用且指向当前文件夹的条目作废（新发布优先）；
    /// 删不掉的保留 pending，下次再试。
    private func processPendingWithdraw890() async {
        var pending = Self.loadPending890()
        guard !pending.isEmpty else { pendingWithdrawCount890 = 0; return }
        let enabled = enabledDomains890?() ?? []
        var remaining: [PendingWithdraw890] = []
        for entry in pending {
            let isCurrentRoot = isCurrentRoot890(entry)
            if isCurrentRoot && isConnected && enabled.contains(entry.domain) {
                continue   // 已重开并在当前文件夹发布，撤回作废
            }
            if await deleteWithdrawnFile890(entry) {
                continue
            }
            remaining.append(entry)
        }
        pending = remaining
        Self.savePending890(pending)
        pendingWithdrawCount890 = pending.count
    }

    private func deleteWithdrawnFile890(_ entry: PendingWithdraw890) async -> Bool {
        var url: URL?
        var stale = false
        if let bookmark = entry.bookmark {
            #if os(macOS)
            url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                           bookmarkDataIsStale: &stale)
            #else
            url = try? URL(resolvingBookmarkData: bookmark, options: .withoutUI, bookmarkDataIsStale: &stale)
            #endif
        }
        if url == nil, let path = entry.rootPath {
            url = URL(fileURLWithPath: path, isDirectory: true)
        }
        guard let rootURL = url else { return false }
        let granted = rootURL.startAccessingSecurityScopedResource()
        defer { if granted { rootURL.stopAccessingSecurityScopedResource() } }
        let safeDomain = entry.domain.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
        let file = rootURL.appendingPathComponent("Devices/\(store.deviceID)/\(safeDomain).json")
        if !FileManager.default.fileExists(atPath: file.path) { return true }
        return await io.deleteFile890(at: file)
    }

    // MARK: - 旧残留清理

    /// 清理旧 874/875 残留：本机旧目录整删 + 其他旧目录里的登录类文件。
    /// 新格式（数组 JSON）文件永不删。
    func cleanupLegacy890() async {
        await enqueue890 { [weak self] in
            guard let self, self.isConnected else { return }
            await self.withSyncing890 {
                let name = self.currentDeviceName890()
                let removed = await self.io.cleanupLegacy(deviceName: name)
                self.legacyWarning890 = await self.io.legacyWarning()
                if removed == 0, self.legacyWarning890 != nil {
                    self.errorMessage = "旧同步文件没能删除，请在「文件」App 里手动删除旧 Devices 文件夹"
                }
            }
        }
    }

    private func currentDeviceName890() -> String {
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return Host.current().localizedName ?? ""
        #endif
    }

    // MARK: - 调度

    private func scheduleExport() {
        // 同步操作进行中 store 写入来自 collect 本身，不再叠一轮导出；
        // 业务变化由桥接触发器排队，不丢
        guard isConnected, syncDepth890 == 0 else { return }
        exportTask?.cancel()
        exportTask = Task { [weak self, exportDelay] in
            try? await Task.sleep(nanoseconds: UInt64(exportDelay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.exportNow()
        }
    }

    private func startPolling() {
        guard isConnected, pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval = self?.pollInterval ?? 20
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled else { return }
                // 正在同步就跳过这一轮，不堆队列
                self?.requestImport890()
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// 进后台：申请后台时间把导出做完再停轮询，不半途被挂起
    private func exportInBackground890() async {
        stopPolling()
        guard isConnected else { return }
        #if canImport(UIKit)
        var taskID: UIBackgroundTaskIdentifier = .invalid
        taskID = UIApplication.shared.beginBackgroundTask(withName: "FSync890Export") {
            if taskID != .invalid { UIApplication.shared.endBackgroundTask(taskID); taskID = .invalid }
        }
        await exportNow()
        if taskID != .invalid { UIApplication.shared.endBackgroundTask(taskID); taskID = .invalid }
        #else
        await exportNow()
        #endif
    }

    private func handle(_ error: Error) {
        let ns = error as NSError
        // 文件夹被删、权限丢失：断开并提示重新选择（书签一并清，防恢复循环）
        if ns.domain == NSCocoaErrorDomain,
           [NSFileNoSuchFileError, NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(ns.code) {
            generation890 += 1
            detach890()
            UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
            rootBookmark890 = nil
            errorMessage = FSyncError890.folderUnavailable.localizedDescription
        } else {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 文件读写（后台串行）

struct FSyncReadResult890 {
    var items: [FSyncItem890] = []
    var pendingCount = 0      // 还没下载完的文件数
    var failedCount = 0       // 读取/解码失败的文件数（不 mark seen，下次重试）
    var legacyWarning: String?
}

actor FSyncIO890 {
    private let deviceID: String
    private var root: URL?
    /// 文件 -> 上次读入时的修改时间+大小，没变就跳过
    private var seen: [String: String] = [:]
    /// 旧格式分类缓存 path|mod|size -> 是否旧格式
    private var legacyClassCache: [String: Bool] = [:]
    private var lastLegacyWarning: String?

    init(deviceID: String) { self.deviceID = deviceID }

    func reset() { root = nil; seen = [:]; legacyClassCache = [:]; lastLegacyWarning = nil }

    /// prepare 成功才提交 root：更换文件夹失败时旧 root 不受影响
    func prepare(root: URL) throws {
        let mine = root.appendingPathComponent("Devices/\(safe(deviceID))", isDirectory: true)
        try coordinate(mine, writing: true) { url in
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        // 不存在就创建说明文件，方便在「文件」里认出这个文件夹
        let readme = root.appendingPathComponent("README.txt")
        if !FileManager.default.fileExists(atPath: readme.path) {
            try? coordinate(readme, writing: true) { url in
                try Data("同步数据，请勿手动修改。每台设备一个子文件夹。\n".utf8).write(to: url, options: .atomic)
            }
        }
        self.root = root
        seen = [:]
        legacyClassCache = [:]
    }

    /// 只写传入的域（桥接按开关过滤）；条目为空的域删掉旧发布文件防残留
    func writeMine(_ byDomain: [String: [FSyncItem890]]) throws {
        guard let root else { throw FSyncError890.notConnected }
        let dir = root.appendingPathComponent("Devices/\(safe(deviceID))", isDirectory: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for (domain, items) in byDomain {
            let file = dir.appendingPathComponent("\(safe(domain)).json")
            if items.isEmpty {
                if FileManager.default.fileExists(atPath: file.path) {
                    try coordinate(file, writing: true) { try FileManager.default.removeItem(at: $0) }
                }
                continue
            }
            let data = try encoder.encode(items.sorted { $0.id < $1.id })
            // 内容没变就不写，避免无意义地触发其他设备
            if let old = try? coordinate(file, writing: false, { try Data(contentsOf: $0) }), old == data { continue }
            try coordinate(file, writing: true) { url in
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            }
        }
    }

    /// 读其他设备启用域的文件。禁用域文件不读不 mark seen（重开后能读到）；
    /// 文件名域与条目域不一致的条目丢弃（防登录条目混进别的域文件）。
    func readOthers(enabledDomains: Set<String>) throws -> FSyncReadResult890 {
        guard let root else { throw FSyncError890.notConnected }
        let fm = FileManager.default
        let devicesDir = root.appendingPathComponent("Devices", isDirectory: true)
        let devices = try coordinate(devicesDir, writing: false) { url in
            try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        }
        var result = FSyncReadResult890()
        var presentPaths: Set<String> = []
        for dev in devices where dev.lastPathComponent != safe(deviceID) {
            var devIsDir: ObjCBool = false
            guard fm.fileExists(atPath: dev.path, isDirectory: &devIsDir), devIsDir.boolValue
            else { continue }
            let files: [URL]
            do {
                files = try fm.contentsOfDirectory(at: dev, includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles])
            } catch {
                result.failedCount += 1
                continue
            }
            for file in files where file.pathExtension == "json" {
                let domain = file.deletingPathExtension().lastPathComponent
                guard enabledDomains.contains(domain) else { continue }
                presentPaths.insert(file.path)
                var f = file
                f.removeAllCachedResourceValues()
                let values = try? f.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey,
                                                              .contentModificationDateKey,
                                                              .fileSizeKey])
                if values?.ubiquitousItemDownloadingStatus == .notDownloaded {
                    try? fm.startDownloadingUbiquitousItem(at: f)   // 下载好后下次再读
                    result.pendingCount += 1
                    continue
                }
                // iCloud 冲突副本：每个文件只由一台设备写，直接保留当前版本
                if let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: f), !conflicts.isEmpty {
                    conflicts.forEach { $0.isResolved = true }
                    try? NSFileVersion.removeOtherVersionsOfItem(at: f)
                }
                let mod = values?.contentModificationDate ?? .distantPast
                let stamp = "\(mod.timeIntervalSince1970)|\(values?.fileSize ?? -1)"
                if seen[f.path] == stamp { continue }
                guard let data = try? coordinate(f, writing: false, { try Data(contentsOf: $0) }) else {
                    result.failedCount += 1
                    continue
                }
                // 旧 874/875 格式是 JSON 对象（新格式是数组）：跳过不算失败，
                // 残留提示由 scanLegacy 统一出
                if Self.isLegacyFormat(data) {
                    seen[f.path] = stamp
                    continue
                }
                guard let items = try? JSONDecoder().decode([FSyncItem890].self, from: data) else {
                    // 解码失败不 mark seen：文件写完/下载完后下轮重试，不永久跳过
                    result.failedCount += 1
                    continue
                }
                result.items += items.filter { $0.domain == domain }
                seen[f.path] = stamp
            }
        }
        // 已消失文件的 seen 记录清掉，同名重建能重新读
        seen = seen.filter { presentPaths.contains($0.key) }
        result.legacyWarning = scanLegacy()
        return result
    }

    func deleteFile890(at file: URL) -> Bool {
        if !FileManager.default.fileExists(atPath: file.path) { return true }
        do {
            try coordinate(file, writing: true) { try FileManager.default.removeItem(at: $0) }
            return !FileManager.default.fileExists(atPath: file.path)
        } catch {
            return false
        }
    }

    // MARK: 旧 874/875 残留

    private struct LegacyEntry890 {
        var dir: URL
        var credentialFiles: [URL]
        var allFiles: [URL]
    }

    /// 扫描 root/Devices 与 root/HarkPlayer/Devices（874 在所选文件夹下建
    /// HarkPlayer 子文件夹）里的旧格式目录。只读文件头判格式，不整读大文件。
    private func legacyEntries() -> [LegacyEntry890] {
        guard let root else { return [] }
        let fm = FileManager.default
        var bases = [root.appendingPathComponent("Devices", isDirectory: true)]
        let nested = root.appendingPathComponent("HarkPlayer/Devices", isDirectory: true)
        if fm.fileExists(atPath: nested.path) { bases.append(nested) }
        var entries: [LegacyEntry890] = []
        for base in bases {
            let dirs = (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil,
                                                    options: [.skipsHiddenFiles])) ?? []
            for dir in dirs {
                // 本机新目录永不当残留（HarkPlayer 下的同名目录是旧的，不豁免）
                let isOwnNew = base == bases[0] && dir.lastPathComponent == safe(deviceID)
                if isOwnNew { continue }
                let files = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil,
                                                           options: [.skipsHiddenFiles])) ?? [])
                    .filter { $0.pathExtension == "json" }
                var legacyFiles: [URL] = []
                var credentialFiles: [URL] = []
                for file in files where isLegacyFile(file) {
                    legacyFiles.append(file)
                    if Self.isCredentialName(file.lastPathComponent) {
                        credentialFiles.append(file)
                    }
                }
                if !legacyFiles.isEmpty {
                    entries.append(LegacyEntry890(dir: dir, credentialFiles: credentialFiles,
                                                  allFiles: legacyFiles))
                }
            }
        }
        return entries
    }

    private func isLegacyFile(_ file: URL) -> Bool {
        var f = file
        f.removeAllCachedResourceValues()
        let values = try? f.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey,
                                                      .ubiquitousItemDownloadingStatusKey])
        if values?.ubiquitousItemDownloadingStatus == .notDownloaded {
            // 没下载判不了格式：不误报，下轮下载完再判
            try? FileManager.default.startDownloadingUbiquitousItem(at: f)
            return false
        }
        let stamp = "\(f.path)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(values?.fileSize ?? -1)"
        if let cached = legacyClassCache[stamp] { return cached }
        var legacy = false
        if let handle = try? FileHandle(forReadingFrom: f) {
            let head = (try? handle.read(upToCount: 512)) ?? nil
            try? handle.close()
            if let head { legacy = Self.isLegacyFormat(head) }
        }
        if legacyClassCache.count > 512 { legacyClassCache = [:] }
        legacyClassCache[stamp] = legacy
        return legacy
    }

    private static func isLegacyFormat(_ data: Data) -> Bool {
        for byte in data {
            if byte == 0x7B { return true }          // { 旧格式对象
            if byte == 0x5B { return false }         // [ 新格式数组
            if byte != 0x20 && byte != 0x0A && byte != 0x0D && byte != 0x09 { return false }
        }
        return false
    }

    private static func isCredentialName(_ name: String) -> Bool {
        let lower = name.lowercased()
        let keywords = ["login", "credential", "token", "secret", "password", "cookie", "account", "auth"]
        return keywords.contains { lower.contains($0) }
    }

    @discardableResult
    private func scanLegacy() -> String? {
        let entries = legacyEntries()
        let credentialCount = entries.reduce(0) { $0 + $1.credentialFiles.count }
        if entries.isEmpty {
            lastLegacyWarning = nil
        } else if credentialCount > 0 {
            lastLegacyWarning = "发现旧版同步残留文件（含 \(credentialCount) 个登录信息文件，明文存放在该文件夹中），建议清理"
        } else {
            lastLegacyWarning = "发现旧版同步残留文件（旧版本 Devices 目录），不再使用，可清理"
        }
        return lastLegacyWarning
    }

    func legacyWarning() -> String? { scanLegacy() }

    /// 清理：本机旧目录（deviceName 与本机一致）整删；其他旧目录只删登录类文件。
    /// 返回删除的文件/目录数。
    func cleanupLegacy(deviceName: String) -> Int {
        var removed = 0
        for entry in legacyEntries() {
            if !deviceName.isEmpty, legacyDirBelongsToThisDevice(entry, deviceName: deviceName) {
                if deleteFile890(at: entry.dir) { removed += 1 }
                continue
            }
            for file in entry.credentialFiles where deleteFile890(at: file) {
                removed += 1
            }
        }
        _ = scanLegacy()
        return removed
    }

    private func legacyDirBelongsToThisDevice(_ entry: LegacyEntry890, deviceName: String) -> Bool {
        for file in entry.allFiles {
            guard let handle = try? FileHandle(forReadingFrom: file) else { continue }
            let data = (try? handle.read(upToCount: 262_144)) ?? nil
            try? handle.close()
            guard let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            for key in ["deviceName", "device_name", "name"] {
                if let value = obj[key] as? String, value == deviceName { return true }
            }
        }
        return false
    }

    private func safe(_ name: String) -> String {
        name.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
    }

    private func coordinate<T>(_ url: URL, writing: Bool, _ body: (URL) throws -> T) throws -> T {
        var coordError: NSError?
        var result: Result<T, Error>?
        let c = NSFileCoordinator(filePresenter: nil)
        if writing {
            c.coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { (u: URL) in result = Result { try body(u) } }
        } else {
            c.coordinate(readingItemAt: url, options: [], error: &coordError) { (u: URL) in result = Result { try body(u) } }
        }
        if let coordError { throw coordError }
        guard let result else { throw FSyncError890.folderUnavailable }
        return try result.get()
    }
}

// MARK: - 文件夹变化通知

final class FSyncFolderPresenter890: NSObject, NSFilePresenter {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let onChange: () -> Void
    private var pending: DispatchWorkItem?
    private let lock = NSLock()

    init(url: URL, onChange: @escaping () -> Void) {
        presentedItemURL = url
        self.onChange = onChange
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }

    func presentedSubitemDidChange(at url: URL) { fire() }
    func presentedSubitemDidAppear(at url: URL) { fire() }
    func presentedItemDidChange() { fire() }

    /// 合并 1 秒内的连续通知（回调在 presenter 队列，pending 加锁防竞态）
    private func fire() {
        lock.lock()
        pending?.cancel()
        let work = DispatchWorkItem { [onChange] in onChange() }
        pending = work
        lock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}
