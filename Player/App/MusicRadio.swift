import SwiftUI
import Combine
import Network
import UniformTypeIdentifiers

// MARK: - 电台（1.23.00）：自己添加直播流地址，或导入 M3U / M3U8 列表
// 1.23.276 电台通道按新设计改版（首页 NOW PLAYING / 我的收藏 / 我的电台、播放页、睡眠定时、更多电台、整理 / 批量删除、
// 排序、导入、订阅、设置）。数据仍只存在电台自己的目录 Application Support/Radio/radio.json，和音乐 / 书 / 视频分开。
// 这个文件：数据模型 + RadioStore + 台标（RadioLogo / RadioArt）+ 长按菜单。界面在 RadioHome / RadioPlayer / RadioPages。

struct RadioStation: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var url: String
    /// 851 可分享的链接：URL(string:) 对空串/无 scheme 也能造出对象，
    /// 分享前校验 http/https + host，无效返回 nil 走提示不装死钮
    var shareURL851: URL? {
        guard let u = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = u.host, !host.isEmpty else { return nil }
        return u
    }
    var logo: String?
    var group: String?
    /// 来自哪个订阅（刷新订阅时整体替换）
    var subId: UUID?
    /// 1.23.276 导入电台时选的颜色（#RRGGBB），没有就按台名算
    var color: String?
    /// 1.23.276 加入顺序（排序里的「默认」按它排）
    var seq: Int?
    /// 938 用户手动改过名：订阅刷新保留本机名，不被上游覆盖
    var renamed938: Bool?
    /// 938 用户手动移过分组：订阅刷新保留本机分组
    var groupLocked938: Bool?
}

struct RadioSub: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var url: String
    var updated: Date?
    /// 1.23.276 订阅显示名（没有就用链接里的文件名 / 域名）
    var name: String?
}

/// 938 订阅刷新失败原因（明说，不拿旧台冒充更新成功）
enum RadioSubError938: LocalizedError {
    case http(Int)
    case webPage
    case empty
    case shrunk(Int, Int)
    case gone
    var errorDescription: String? {
        switch self {
        case .http(let c): return "订阅服务器返回错误 \(c)，原有电台未改动"
        case .webPage: return "订阅地址返回的是网页（可能需要登录），不是电台列表，原有电台未改动"
        case .empty: return "订阅里没有识别到电台，原有电台未改动"
        case .shrunk(let old, let new): return "订阅只剩 \(new) 个台（原来 \(old) 个），疑似列表截断或需要登录，未替换原有电台"
        case .gone: return "这个订阅已不存在"
        }
    }
}

/// 1.23.276 电台设置（只给电台用，存在 radio.json 里）
struct RadioPrefs: Codable, Equatable, Sendable {
    /// 0 = 高（不限码率）1 = 标准 128 kbps 2 = 省流 64 kbps（只对 HLS 直播生效）
    var quality: Int = 0
    var wifiOnly: Bool = false
    /// 上次选的睡眠定时分钟数（0 = 没选过）
    var sleepMinutes: Int = 0

    static let qualityTitles: [String] = ["高 · 不限码率", "标准 · 128 kbps", "省流 · 64 kbps"]
    var qualityTitle: String { Self.qualityTitles[min(max(quality, 0), 2)] }
    /// AVPlayerItem.preferredPeakBitRate（0 = 不限）
    var peakBitRate: Double {
        switch quality {
        case 1: return 128_000
        case 2: return 64_000
        default: return 0
        }
    }
}

/// 1.23.673 电台导入结果（单个 / 批量 / M3U 共用结果页）
enum RadioImportFailReason673: Equatable {
    case timeout, notAudio, badURL, unsupported, http(Int), other(String)
    var text: String {
        switch self {
        case .timeout: return "链接打不开（超时）"
        case .notAudio: return "地址不是音频流"
        case .badURL: return "链接格式不对"
        case .unsupported: return "格式不支持"
        case .http(let c): return "服务器返回错误 \(c)"
        case .other(let t): return t
        }
    }
    var detail: String {
        switch self {
        case .timeout: return "连接超时（15 秒没有回应）"
        default: return text
        }
    }
    /// 单个链接探流的中文原因翻成结果页分类
    static func fromProbe673(_ why: String) -> RadioImportFailReason673 {
        if why.contains("超时") { return .timeout }
        if why.contains("格式不对") { return .badURL }
        if why.contains("不支持") { return .unsupported }
        if why.contains("不是音频") || why.contains("无法播放") { return .notAudio }
        return .other(why)
    }
}

struct RadioImportFailure673: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var url: String
    var reason: RadioImportFailReason673
    /// 680 失败上下文：重试/修改时原样带回（台标/分组/单个添加选的颜色）
    var logo: String? = nil
    var group: String? = nil
    var color: String? = nil
}

struct RadioImportDuplicate673: Identifiable, Equatable {
    let id = UUID()
    var station: RadioStation
    var whereIs: String
}

struct RadioImportResult673: Identifiable, Equatable {
    let id = UUID()
    var recognized: Int
    var added: [RadioStation]
    var duplicates: [RadioImportDuplicate673]
    var failures: [RadioImportFailure673]
    var isSingle: Bool
    var category: String? = nil
}

@MainActor
final class RadioStore: ObservableObject {
    static let shared = RadioStore()
    /// 电台不属于任何文件源，播放器靠这个 id 认出来
    static let sid = UUID(uuidString: "5A1D0000-0000-4000-8000-00000000AD10")!

    @Published private(set) var stations: [RadioStation] = []
    @Published private(set) var subs: [RadioSub] = []
    /// 首页大卡默认显示的台
    @Published private(set) var homeId: UUID?
    /// 1.23.276 我的收藏（按收藏先后）
    @Published private(set) var favs: [UUID] = []
    /// 1.23.559 最近收听（按最近播放先后，搜索页「最近收听」用）
    @Published private(set) var recents: [UUID] = []
    /// 1.23.671 最近收听时间（首页「最近收听」显示 今天/昨天/N天前）
    @Published private(set) var recentAt: [String: Date] = [:]
    /// 1.23.276 电台设置
    @Published private(set) var prefs = RadioPrefs()
    /// 875 最近收听清除时间（同步墓碑水位：这个时间之前的最近记录别台也不许写回来）
    @Published private(set) var recentsClearedAt875: Date?

    private struct Saved: Codable, Sendable {
        var stations: [RadioStation]
        var subs: [RadioSub]?
        var homeId: UUID?
        var favs: [UUID]?
        var prefs: RadioPrefs?
        var recents: [UUID]?
        var recentAt: [String: Date]?
        var recentsClearedAt875: Date?   // 875，旧存档没有这个键
    }
    /// 1.23.188：电台自己的目录，旧的 Music/radio.json 第一次启动时复制过来
    private static var file: URL { ChannelDirs.radio.appendingPathComponent("radio.json") }

    // 938 写盘状态：防抖后台写；损坏文件备份失败时暂停写，绝不覆盖原文件
    private var saveBlocked938 = false
    private var saveDirty938 = false
    private var saveGen941 = 0        // 941 快照代次：写成功且是最新代才清 dirty
    private var savePending941 = 0    // 941 在飞写计数：flush 保活等队列排空
    private var saveWork938: DispatchWorkItem?
    private var writeFailed938 = false
    private var writeToastAt938: Date?
    private var bgObservers938: [NSObjectProtocol] = []
    private static let saveQueue938 = DispatchQueue(label: "radio.save938", qos: .utility)

    private init() {
        ChannelDirs.adopt(MusicStore.dir.appendingPathComponent("radio.json"), Self.file)
        var notice938: String?
        let fm = FileManager.default
        if fm.fileExists(atPath: Self.file.path) {
            if let d = try? Data(contentsOf: Self.file),
               let sv = try? JSONDecoder().decode(Saved.self, from: d) {
                stations = sv.stations; subs = sv.subs ?? []; homeId = sv.homeId
                favs = sv.favs ?? []
                recents = sv.recents ?? []
                recentAt = sv.recentAt ?? [:]
                recentsClearedAt875 = sv.recentsClearedAt875
                prefs = sv.prefs ?? RadioPrefs()
            } else {
                // 938 文件在但解不开（或读不出）：先备份带时间戳副本，再逐条抢救，
                // 不清库、不拿空表覆盖；备份都失败就暂停写入保住原文件
                let backup = Self.file.deletingLastPathComponent()
                    .appendingPathComponent("radio-corrupt-\(Self.stamp938()).json")
                do { try fm.copyItem(at: Self.file, to: backup) }
                catch { saveBlocked938 = true }
                if let d = try? Data(contentsOf: Self.file) { salvage938(d) }
                notice938 = saveBlocked938
                    ? "电台数据文件损坏且备份失败，已暂停写入以免覆盖原文件；抢救回 \(stations.count) 个台"
                    : "电台数据文件损坏，已备份原文件并抢救回 \(stations.count) 个台"
            }
        }
        normalizeLoaded938()
        // 旧数据没有加入顺序：按现在的顺序补上
        if stations.contains(where: { $0.seq == nil }) {
            var next: Int = (stations.compactMap(\.seq).max() ?? -1) + 1
            for i in stations.indices where stations[i].seq == nil {
                stations[i].seq = next
                next += 1
            }
        }
        // 938 进后台/失活刷盘（防抖还没到点也不能丢）
        for name in [UIApplication.didEnterBackgroundNotification,
                     UIApplication.willResignActiveNotification] {
            bgObservers938.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { RadioStore.shared.flushSave938() }
            })
        }
        if let notice938 { Self.notice938(notice938, delay: 1.5) }
    }

    nonisolated static func stamp938() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    /// 938 走现有提示通道（RadioToast）；delay 给界面自己的提示先显示完
    nonisolated static func notice938(_ text: String, delay: TimeInterval = 0) {
        Task { @MainActor in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            RadioToast.shared.show(text)
        }
    }

    /// 938 逐条抢救：顶层解不开时按字段拆，坏掉的那一条丢、其余全留
    private func salvage938(_ d: Data) {
        let dec = JSONDecoder()
        if let list = try? dec.decode([RadioStation].self, from: d) {
            stations = list
            return
        }
        guard let obj = try? JSONSerialization.jsonObject(with: d),
              let dict = obj as? [String: Any] else { return }
        func items<T: Decodable>(_ key: String, _ type: T.Type) -> [T] {
            guard let arr = dict[key] as? [Any] else { return [] }
            return arr.compactMap { item in
                var item = item
                if var dictItem = item as? [String: Any] {
                    // 938 id 缺失/损坏补一个新 id，台本身不丢
                    if (dictItem["id"] as? String).flatMap({ UUID(uuidString: $0) }) == nil {
                        dictItem["id"] = UUID().uuidString
                        item = dictItem
                    }
                }
                guard let data = try? JSONSerialization.data(withJSONObject: item) else { return nil }
                return try? dec.decode(T.self, from: data)
            }
        }
        stations = items("stations", RadioStation.self)
        subs = items("subs", RadioSub.self)
        if let arr = dict["favs"] as? [String] { favs = arr.compactMap { UUID(uuidString: $0) } }
        if let arr = dict["recents"] as? [String] { recents = arr.compactMap { UUID(uuidString: $0) } }
        if let h = dict["homeId"] as? String { homeId = UUID(uuidString: h) }
        if var raw = dict["prefs"] as? [String: Any] {
            if raw["quality"] == nil { raw["quality"] = 0 }
            if raw["wifiOnly"] == nil { raw["wifiOnly"] = false }
            if raw["sleepMinutes"] == nil { raw["sleepMinutes"] = 0 }
            if let data = try? JSONSerialization.data(withJSONObject: raw),
               let p = try? dec.decode(RadioPrefs.self, from: data) { prefs = p }
        }
        if let raw = dict["recentAt"] as? [String: Double] {
            recentAt = raw.mapValues { Date(timeIntervalSinceReferenceDate: $0) }
        }
        if let raw = dict["recentsClearedAt875"] as? Double {
            recentsClearedAt875 = Date(timeIntervalSinceReferenceDate: raw)
        }
    }

    /// 938 读入后归一：重复 id/同地址台只留一份（收藏/最近/首页指向被合并的那份时改指保留份），
    /// 重复订阅合并、悬空的收藏/最近/首页清理
    private func normalizeLoaded938() {
        var subRemap: [UUID: UUID] = [:]
        var seenSub: [String: UUID] = [:]
        var keptSubs: [RadioSub] = []
        for sub in subs {
            let key = Self.subKey938(sub.url)
            if let kept = seenSub[key] { subRemap[sub.id] = kept; continue }
            seenSub[key] = sub.id
            keptSubs.append(sub)
        }
        subs = keptSubs
        let subIds = Set(subs.map(\.id))
        var seenId = Set<UUID>()
        var seenURL: [String: UUID] = [:]
        var remap: [UUID: UUID] = [:]
        var kept: [RadioStation] = []
        for var st in stations {
            if let sid = st.subId {
                if let mapped = subRemap[sid] { st.subId = mapped }
                else if !subIds.contains(sid) { st.subId = nil }
            }
            let key = Self.normalizedURL(st.url)
            if seenId.contains(st.id) || (!key.isEmpty && seenURL[key] != nil) {
                if let target = seenURL[key] { remap[st.id] = target }
                continue
            }
            seenId.insert(st.id)
            if !key.isEmpty { seenURL[key] = st.id }
            kept.append(st)
        }
        stations = kept
        func fix(_ ids: [UUID]) -> [UUID] {
            var out: [UUID] = []
            for id in ids {
                let mapped = remap[id] ?? id
                if seenId.contains(mapped), !out.contains(mapped) { out.append(mapped) }
            }
            return out
        }
        favs = fix(favs)
        recents = Array(fix(recents).prefix(24))
        var fixedAt: [String: Date] = [:]
        for (k, v) in recentAt {
            guard let id = UUID(uuidString: k) else { continue }
            let mapped = remap[id] ?? id
            if seenId.contains(mapped) { fixedAt[mapped.uuidString] = max(fixedAt[mapped.uuidString] ?? .distantPast, v) }
        }
        recentAt = fixedAt.filter { recents.map(\.uuidString).contains($0.key) }
        if let h = homeId {
            let mapped = remap[h] ?? h
            homeId = seenId.contains(mapped) ? mapped : nil
        }
    }

    /// 938 订阅判重键：协议不算数（http/https 同一列表算同一个），其余按 normalizedURL
    nonisolated static func subKey938(_ url: String) -> String {
        let n = normalizedURL(url)
        if let r = n.range(of: "://") { return String(n[r.upperBound...]) }
        return n
    }

    /// 1.23.395 台标自动获取：查无结果的缓存（带时间戳，14 天后重查），存 Radio/logo-cache-448.json（448 换新缓存，旧查无记录不挡新台标源）
    private var logoCache: [String: RadioLogoCacheEntry]?
    private var logoFetching = false
    private static var logoCacheFile: URL { ChannelDirs.radio.appendingPathComponent("logo-cache-448.json") }

    private func snapshot938() -> Saved {
        Saved(stations: stations, subs: subs, homeId: homeId, favs: favs, prefs: prefs,
              recents: recents, recentAt: recentAt, recentsClearedAt875: recentsClearedAt875)
    }

    /// 938 防抖后台写：主线程只拍快照，编码+写盘在后台串行队列（顺序即调用顺序，
    /// 后写的不会被先写的盖掉）；写失败明说并留脏标记，下次改动/进后台重试
    private func save() {
        if saveBlocked938 {
            saveDirty938 = true
            noteWriteToast938("电台数据文件损坏且备份失败，已暂停写入，原文件未被覆盖")
            return
        }
        saveDirty938 = true
        saveGen941 += 1
        let gen941 = saveGen941
        let snap = snapshot938()
        saveWork938?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                // 941 不再入队就清 dirty：写成功（且无更新快照）才清，
                // 进后台 flush 见 dirty/在飞写会保活等落盘，不丢最后一笔
                RadioStore.shared.enqueueWrite941(snap, gen: gen941)
            }
        }
        saveWork938 = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func enqueueWrite941(_ snap: Saved, gen: Int, bg: UIBackgroundTaskIdentifier = .invalid) {
        savePending941 += 1
        Self.saveQueue938.async {
            let err = Self.writeFile938(snap, to: Self.file)
            Task { @MainActor in
                RadioStore.shared.noteWriteResult938(err, gen: gen)
                if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
            }
        }
    }

    /// 938 立即刷盘（进后台/失活）：取消防抖，带着后台任务写完；
    /// 941 已有写在飞也保活等串行队列排空（台标缓存同队列，一并等到）
    func flushSave938() {
        saveWork938?.cancel()
        saveWork938 = nil
        flushLogoCache938()
        guard !saveBlocked938, saveDirty938 || savePending941 > 0 || logoCachePending941 > 0 else { return }
        saveGen941 += 1
        let gen941 = saveGen941
        let snap = snapshot938()
        var bg: UIBackgroundTaskIdentifier = .invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "radio-save938") {
            UIApplication.shared.endBackgroundTask(bg)
        }
        enqueueWrite941(snap, gen: gen941, bg: bg)
    }

    nonisolated private static func writeFile938<T: Encodable>(_ value: T, to file: URL) -> String? {
        do {
            let d = try JSONEncoder().encode(value)
            try d.write(to: file, options: .atomic)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func noteWriteResult938(_ err: String?, gen: Int) {
        savePending941 = max(0, savePending941 - 1)
        if let err {
            saveDirty938 = true   // 留脏，下次改动/进后台自动重试
            writeFailed938 = true
            noteWriteToast938("电台数据保存失败：\(err)（改动还在，下次会自动重试）")
        } else {
            if gen == saveGen941 { saveDirty938 = false }   // 941 旧代写成功不掩盖更新的未落盘改动
            if writeFailed938 {
                writeFailed938 = false
                Self.notice938("电台数据已恢复保存")
            }
        }
    }

    private func noteWriteToast938(_ text: String) {
        let now = Date()
        if let at = writeToastAt938, now.timeIntervalSince(at) < 30 { return }
        writeToastAt938 = now
        Self.notice938(text)
    }

    private var nextSeq: Int { (stations.compactMap(\.seq).max() ?? -1) + 1 }

    func setHome(_ id: UUID?) {
        if let id, !stations.contains(where: { $0.id == id }) { return }   // 938 悬空 id 不设首页
        homeId = id; save()
    }

    // MARK: 1.23.276 收藏 / 排序 / 设置

    func isFav(_ id: UUID) -> Bool { favs.contains(id) }
    func toggleFav(_ id: UUID) {
        if let i = favs.firstIndex(of: id) { favs.remove(at: i) }
        else if stations.contains(where: { $0.id == id }) { favs.append(id) }   // 938 台不存在不记悬空收藏
        else { return }
        save()
    }
    /// 1.23.559 最近收听的台（删掉的自动过滤，最多留 24 个）
    var recentStations: [RadioStation] {
        let byId: [UUID: RadioStation] = Dictionary(stations.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return recents.compactMap { byId[$0] }
    }
    func notePlayed(_ id: UUID) {
        recents.removeAll { $0 == id }
        recents.insert(id, at: 0)
        if recents.count > 24 { recents = Array(recents.prefix(24)) }
        recentAt[id.uuidString] = Date()
        let keep: Set<String> = Set(recents.map(\.uuidString))
        recentAt = recentAt.filter { keep.contains($0.key) }
        save()
    }
    /// 1.23.671 首页最近收听「清除」
    func clearRecents671() { recents = []; recentAt = [:]; recentsClearedAt875 = Date(); save() }   // 875 留清除水位，同步不复活
    func recentDate671(_ id: UUID) -> Date? { recentAt[id.uuidString] }

    var favStations: [RadioStation] {
        let byId: [UUID: RadioStation] = Dictionary(stations.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return favs.compactMap { byId[$0] }
    }

    /// 排序面板「完成」：按给的 id 顺序重排（不在里面的放到最后）
    func setOrder(_ ids: [UUID]) {
        var rank: [UUID: Int] = [:]
        for (i, id) in ids.enumerated() { rank[id] = i }
        let big: Int = ids.count + 1
        stations.sort { (rank[$0.id] ?? big) < (rank[$1.id] ?? big) }
        save()
    }

    func setPrefs(_ p: RadioPrefs) {
        guard p != prefs else { return }
        prefs = p
        save()
    }

    func station(for t: MusicTrack?) -> RadioStation? {
        guard let t, Self.isRadio(t) else { return nil }
        return stations.first { "radio:" + $0.id.uuidString == t.id }
    }

    // MARK: 订阅

    /// 938 同一订阅并发刷新合并成一次（同步新订阅与手动刷新撞上不双拉、不互相覆盖）
    private var refreshTasks938: [UUID: Task<Int, Error>] = [:]

    /// 添加订阅：下载 M3U，台都挂在这个订阅下；返回导入个数。
    /// 938 判重按 subKey938（http/https、末尾斜杠、域名大小写都算同一个），已有就刷新它不重复建。
    func addSub(_ url: String, name: String? = nil) async throws -> Int {
        let u = url.trimmed
        guard let parsed = URL(string: u), ["http", "https"].contains(parsed.scheme?.lowercased() ?? ""),
              !(parsed.host ?? "").isEmpty else { throw URLError(.badURL) }
        if let old = subs.first(where: { Self.subKey938($0.url) == Self.subKey938(u) }) {
            if let name, !name.trimmed.isEmpty { renameSub(old.id, name) }
            return try await refresh(old.id)
        }
        var sub = RadioSub(url: u)
        if let name, !name.trimmed.isEmpty { sub.name = name.trimmed }
        subs.append(sub)
        save()
        do { return try await refresh(sub.id) }
        catch {
            subs.removeAll { $0.id == sub.id }
            stations.removeAll { $0.subId == sub.id }
            cleanupDangling938()
            save()
            throw error
        }
    }

    /// 重新下载订阅，替换它原来的台（手动加的不动）
    @discardableResult
    func refresh(_ id: UUID) async throws -> Int {
        if let t = refreshTasks938[id] { return try await t.value }
        let task = Task { try await self.refreshNow938(id) }
        refreshTasks938[id] = task
        defer { refreshTasks938[id] = nil }
        return try await task.value
    }

    private func refreshNow938(_ id: UUID) async throws -> Int {
        guard let sub = subs.first(where: { $0.id == id }), let u = URL(string: sub.url) else {
            throw RadioSubError938.gone   // 938 不再回 0 冒充更新成功
        }
        var req = URLRequest(url: u, timeoutInterval: 30)
        req.setValue("HarkPlayer", forHTTPHeaderField: "User-Agent")
        let (d, resp) = try await URLSession.shared.data(for: req)
        // 938 验 HTTP 状态：404/500 的错误页不许整组替换、不许假成功
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw RadioSubError938.http(http.statusCode)
        }
        let text = MusicCue.decode(d) ?? String(decoding: d, as: UTF8.self)   // A14 M3U 编码检测（GBK/Big5）
        // 938 登录页/网页（200 但不是列表）不替换
        let head = text.prefix(512).lowercased()
        if head.contains("<!doctype html") || head.contains("<html") {
            throw RadioSubError938.webPage
        }
        let parsed = Self.parse(text).map { var st = $0; st.subId = id; return st }
        guard !parsed.isEmpty else { throw RadioSubError938.empty }
        // 938 下载期间订阅被删：不把台复活回来
        guard subs.contains(where: { $0.id == id }) else { throw RadioSubError938.gone }
        let oldList: [RadioStation] = stations.filter { $0.subId == id }
        // 938 列表骤缩（截断/半个登录页）：宁可报错保旧台，也不整组换掉
        if oldList.count >= 10, parsed.count * 4 < oldList.count {
            throw RadioSubError938.shrunk(oldList.count, parsed.count)
        }
        loadLogoCache()
        // 与本订阅无关的已有台（手动/别的订阅）：同地址不重复添加
        let outsideKeys = Set(stations.filter { $0.subId != id }.map { Self.normalizedURL($0.url) })
        var oldByKey: [String: RadioStation] = [:]
        for o in oldList where oldByKey[Self.normalizedURL(o.url)] == nil {
            oldByKey[Self.normalizedURL(o.url)] = o
        }
        // 第一遍按地址对齐；对不上的新台留给按名迁移
        var claimedOld = Set<UUID>()
        var matched: [String: RadioStation] = [:]   // normalizedURL -> 旧台
        for st in parsed {
            let key = Self.normalizedURL(st.url)
            if let o = oldByKey[key], !claimedOld.contains(o.id) {
                matched[key] = o
                claimedOld.insert(o.id)
            }
        }
        // 938 地址变了但台名没变：收藏/首页/最近里的旧台按唯一台名迁移（id 不变，收藏跟着走）；
        // 同名多个分不清就不迁，下面明说丢了几个收藏
        func nameKey938(_ n: String) -> String { n.trimmed.lowercased() }
        var newByName: [String: [RadioStation]] = [:]
        for st in parsed where matched[Self.normalizedURL(st.url)] == nil {
            newByName[nameKey938(st.name), default: []].append(st)
        }
        var oldByName: [String: [RadioStation]] = [:]
        for o in oldList where !claimedOld.contains(o.id) {
            oldByName[nameKey938(o.name), default: []].append(o)
        }
        var ambiguousFav938 = 0
        for o in oldList where !claimedOld.contains(o.id) {
            let important = favs.contains(o.id) || homeId == o.id || recents.contains(o.id)
            guard important else { continue }
            let cands = newByName[nameKey938(o.name)] ?? []
            let sameNameOld = oldByName[nameKey938(o.name)] ?? []
            if cands.count == 1, sameNameOld.count == 1, let target = cands.first {
                matched[Self.normalizedURL(target.url)] = o
                claimedOld.insert(o.id)
                newByName[nameKey938(o.name)] = []
            } else if favs.contains(o.id), !cands.isEmpty {
                ambiguousFav938 += 1
            }
        }
        var seq: Int = nextSeq
        var keep: [RadioStation] = []
        var skippedDup938 = 0
        for st in parsed {
            var st = st
            let key = Self.normalizedURL(st.url)
            if outsideKeys.contains(key) { skippedDup938 += 1; continue }
            if let o = matched[key] {
                st.id = o.id
                st.color = o.color
                st.seq = o.seq
                st.renamed938 = o.renamed938
                st.groupLocked938 = o.groupLocked938
                if o.renamed938 == true { st.name = o.name }        // 938 保留用户改名
                if o.groupLocked938 == true { st.group = o.group }  // 938 保留用户分组
                else if st.group == nil { st.group = o.group }
                // 台标：新列表没带、或带的是已知死链，保留本机已有的（含自动获取的）
                if st.logo == nil || logoCache?[key]?.dead938 == st.logo { st.logo = o.logo }
            } else {
                st.seq = seq; seq += 1
                if let logo = st.logo, logoCache?[key]?.dead938 == logo { st.logo = nil }
            }
            keep.append(st)
        }
        let favBefore = Set(favs)
        if let i = stations.firstIndex(where: { $0.subId == id }) {
            stations.removeAll { $0.subId == id }
            stations.insert(contentsOf: keep, at: min(i, stations.count))
        } else {
            stations.append(contentsOf: keep)
        }
        cleanupDangling938()
        let droppedFav938 = favBefore.subtracting(Set(favs)).count
        if let i = subs.firstIndex(where: { $0.id == id }) {
            subs[i].updated = Date()
            // 938 订阅名自动读取真读：列表自带标题（#PLAYLIST / #EXTM3U name）且用户没起名时采用
            if (subs[i].name ?? "").trimmed.isEmpty, let title = Self.playlistTitle938(text) {
                subs[i].name = title
            }
        }
        save()
        fetchMissingLogos()   // 1.23.395 导入 / 订阅刷新后自动补台标
        var notes938: [String] = []
        if droppedFav938 > 0 {
            notes938.append(ambiguousFav938 > 0
                ? "\(droppedFav938) 个收藏台在订阅里找不到了（同名多个没法自动迁移），收藏已移除"
                : "\(droppedFav938) 个收藏台在订阅里找不到了，收藏已移除")
        }
        if skippedDup938 > 0 { notes938.append("订阅里 \(skippedDup938) 个台与已有电台重复，未重复添加") }
        if !notes938.isEmpty { Self.notice938(notes938.joined(separator: "；"), delay: 2) }
        return keep.count
    }

    /// 938 列表自带标题：#PLAYLIST:名字 或 #EXTM3U 的 name="名字"
    nonisolated static func playlistTitle938(_ text: String) -> String? {
        for raw in text.components(separatedBy: .newlines).prefix(20) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.uppercased().hasPrefix("#PLAYLIST:") {
                let t = String(line.dropFirst("#PLAYLIST:".count)).trimmed
                if !t.isEmpty { return t }
            }
            if line.uppercased().hasPrefix("#EXTM3U"), let t = attr938(line, "name"), !t.isEmpty {
                return t
            }
        }
        return nil
    }

    /// 938 清悬空引用：收藏/最近/最近时间/首页指向不存在的台就清掉（顺序去重保留）
    private func cleanupDangling938() {
        let alive = Set(stations.map(\.id))
        var seenFav = Set<UUID>()
        favs = favs.filter { alive.contains($0) && seenFav.insert($0).inserted }
        var seenRecent = Set<UUID>()
        recents = Array(recents.filter { alive.contains($0) && seenRecent.insert($0).inserted }.prefix(24))
        let keepAt = Set(recents.map(\.uuidString))
        recentAt = recentAt.filter { keepAt.contains($0.key) }
        if let h = homeId, !alive.contains(h) { homeId = nil }
    }

    /// 1.23.557 删订阅源不影响收藏：收藏过的台保留（脱离订阅），没收藏的跟着删
    func removeSub(_ id: UUID) {
        subs.removeAll { $0.id == id }
        for i in stations.indices where stations[i].subId == id && favs.contains(stations[i].id) {
            stations[i].subId = nil
        }
        stations.removeAll { $0.subId == id }
        cleanupDangling938()   // 938 最近/首页悬空一并清
        save()
    }

    /// 1.23.557 整理页「移动分类」：批量改分组（写 group，分类胶囊立刻按新分组归类）
    func setGroup(_ ids: Set<UUID>, _ group: String) {
        guard !ids.isEmpty else { return }
        let g = group.trimmed
        for i in stations.indices where ids.contains(stations[i].id) {
            stations[i].group = g.isEmpty ? nil : g
            stations[i].groupLocked938 = g.isEmpty ? nil : true   // 938 手动分组，刷新不覆盖
        }
        save()
    }

    func renameSub(_ id: UUID, _ name: String) {
        guard let i = subs.firstIndex(where: { $0.id == id }) else { return }
        let n: String = name.trimmed
        subs[i].name = n.isEmpty ? nil : n
        save()
    }

    func stationCount(sub id: UUID) -> Int { stations.filter { $0.subId == id }.count }

    static func subTitle(_ s: RadioSub) -> String {
        if let n = s.name, !n.isEmpty { return n }
        guard let u = URL(string: s.url) else { return s.url }
        let base: String = u.deletingPathExtension().lastPathComponent
        if !base.isEmpty && base != "/" { return base }
        return u.host ?? s.url
    }

    // MARK: 台

    @discardableResult
    func add(name: String, url: String, logo: String? = nil, group: String? = nil, color: String? = nil) -> Bool {
        let u = Self.fixupStreamURL938(url)
        guard let parsed = URL(string: u),
              let scheme = parsed.scheme?.lowercased(), Self.streamSchemes938.contains(scheme),
              !(parsed.host ?? "").isEmpty, duplicate(of: u) == nil else { return false }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        loadLogoCache()
        var logo = logo?.isEmpty == false ? logo : nil
        if let l = logo, logoCache?[Self.normalizedURL(u)]?.dead938 == l { logo = nil }   // 938 已知死台标不收
        var s = RadioStation(name: n.isEmpty ? (parsed.host ?? "电台") : n, url: u, logo: logo)
        s.group = (group?.trimmed.isEmpty == false) ? group?.trimmed : nil
        s.color = color
        s.seq = nextSeq
        stations.append(s)
        save()
        fetchMissingLogos()   // 1.23.395 添加后自动补台标（已有 tvg-logo 的不动）
        return true
    }

    /// 1.23.278 判重用的地址：去空白、协议和域名小写、去掉末尾的 /
    nonisolated static func normalizedURL(_ url: String) -> String {
        var u: String = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while u.hasSuffix("/") { u.removeLast() }
        guard let r = u.range(of: "://") else { return u }
        let scheme: String = String(u[..<r.lowerBound]).lowercased()
        let rest: Substring = u[r.upperBound...]
        let hostEnd: String.Index = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
        let host: String = String(rest[..<hostEnd]).lowercased()
        let tail: String = String(rest[hostEnd...])
        return scheme + "://" + host + tail
    }

    /// 1.23.278 同一个流地址的台（导入页「重复添加」用）
    func duplicate(of url: String) -> RadioStation? {
        let key: String = Self.normalizedURL(url)
        guard !key.isEmpty else { return nil }
        return stations.first { Self.normalizedURL($0.url) == key }
    }

    /// 刚加的那个台（add 返回 true 之后）；938 按补全后的地址归一匹配，
    /// add 给没协议地址补了 http:// 也找得回来，不误报添加失败
    func station(url: String) -> RadioStation? {
        let key = Self.normalizedURL(Self.fixupStreamURL938(url))
        return stations.first { Self.normalizedURL($0.url) == key }
    }

    func rename(_ id: UUID, _ name: String) {
        guard let i = stations.firstIndex(where: { $0.id == id }), !name.trimmed.isEmpty else { return }
        stations[i].name = name.trimmed
        stations[i].renamed938 = true   // 938 手动改名，订阅刷新保留
        save()
        if stations[i].logo == nil {   // 1.23.395 改了名按新名重查台标
            loadLogoCache()
            let key = Self.normalizedURL(stations[i].url)
            let dead = logoCache?[key]?.dead938   // 938 死台标记忆保留，别又把死链查回来
            logoCache?[key] = dead.map { RadioLogoCacheEntry(logo: nil, at: .distantPast, dead938: $0) }
            saveLogoCache()
            fetchMissingLogos()
        }
    }

    /// 938 原地改流地址：保 id（收藏顺序/最近/首页全保），订阅台脱离订阅
    func updateURL938(_ id: UUID, _ url: String) -> Bool {
        let u = Self.fixupStreamURL938(url)
        guard let i = stations.firstIndex(where: { $0.id == id }),
              let parsed = URL(string: u),
              let scheme = parsed.scheme?.lowercased(), Self.streamSchemes938.contains(scheme),
              !(parsed.host ?? "").isEmpty,
              duplicate(of: u).map({ $0.id == id }) ?? true else { return false }
        stations[i].url = u
        stations[i].subId = nil
        save()
        if stations[i].logo == nil { fetchMissingLogos() }
        return true
    }

    func remove(_ ids: Set<UUID>) {
        stations.removeAll { ids.contains($0.id) }
        favs.removeAll { ids.contains($0) }
        recents.removeAll { ids.contains($0) }
        for id in ids { recentAt[id.uuidString] = nil }
        if let h = homeId, ids.contains(h) { homeId = nil }
        save()
    }
    func removeAll() { stations = []; subs = []; homeId = nil; favs = []; recents = []; recentAt = [:]; recentsClearedAt875 = Date(); save() }

    /// 875 iCloud 同步合并结果整表写入（对齐由调用方做好，见 ICSync875A；homeId 指向的台没了就清）
    func applySync875(stations newStations: [RadioStation], subs newSubs: [RadioSub],
                      favs newFavs: [UUID], recents newRecents: [UUID],
                      recentAt newRecentAt: [String: Date], recentsClearedAt875 newClearedAt: Date?) {
        // 938 同步不覆盖本机台标：本机已有台标（自动获取/手动）保留，同步来的空台标或别的台标都不顶掉
        var localLogoById: [UUID: String] = [:]
        var localLogoByKey: [String: String] = [:]
        for st in stations {
            guard let logo = st.logo, !logo.isEmpty else { continue }
            localLogoById[st.id] = logo
            if localLogoByKey[Self.normalizedURL(st.url)] == nil {
                localLogoByKey[Self.normalizedURL(st.url)] = logo
            }
        }
        var merged = newStations
        for i in merged.indices {
            if let logo = localLogoById[merged[i].id] ?? localLogoByKey[Self.normalizedURL(merged[i].url)] {
                merged[i].logo = logo
            }
        }
        let oldSubIds = Set(subs.map(\.id))
        let same = merged == stations && newSubs == subs && newFavs == favs
            && newRecents == recents && newRecentAt == recentAt && newClearedAt == recentsClearedAt875
        guard !same else { return }
        stations = merged
        subs = newSubs
        favs = newFavs
        recents = newRecents
        recentAt = newRecentAt
        recentsClearedAt875 = newClearedAt
        cleanupDangling938()   // 938 收藏/最近/首页悬空一并清
        save()
        fetchMissingLogos()
        // 938 同步新来的订阅本机拉取：失败明说（与同步引擎自己的拉取经 refresh 并发合并，只拉一次）
        let fresh = newSubs.filter { !oldSubIds.contains($0.id) }
        for sub in fresh {
            Task { @MainActor in
                do { _ = try await self.refresh(sub.id) }
                catch {
                    Self.notice938("同步来的订阅「\(Self.subTitle(sub))」拉取失败：\(error.localizedDescription) 可到电台订阅页手动刷新")
                }
            }
        }
    }

    /// 680 EXTINF 台名 = 引号外第一个逗号之后（属性值里有逗号、台名含逗号都不截错）
    nonisolated static func extinfName673(_ line: String) -> String {
        var inQuotes = false
        for i in line.indices {
            let c: Character = line[i]
            if c == "\"" { inQuotes.toggle() }
            else if c == "," && !inQuotes { return String(line[line.index(after: i)...]).trimmed }
        }
        return ""
    }

    /// 938 能播的流协议：http/https 走系统解码，rtsp/rtmp/mms 等 MPV 能播也收（批量导入不再误拒）
    nonisolated static let streamSchemes938: Set<String> = ["http", "https", "rtsp", "rtmp", "rtmps", "mms", "mmsh", "udp", "rtp"]

    /// 938 EXTINF 属性：大小写不敏感、双引号/单引号/无引号都认，键名要有边界（x-tvg-logo 不冒充 tvg-logo）
    nonisolated static func attr938(_ line: String, _ key: String) -> String? {
        var searchFrom = line.startIndex
        while let r = line.range(of: key, options: .caseInsensitive, range: searchFrom..<line.endIndex) {
            let beforeOK = r.lowerBound == line.startIndex
                || line[line.index(before: r.lowerBound)] == " "
                || line[line.index(before: r.lowerBound)] == "\t"
            var i = r.upperBound
            while i < line.endIndex, line[i] == " " || line[i] == "\t" { i = line.index(after: i) }
            if beforeOK, i < line.endIndex, line[i] == "=" {
                i = line.index(after: i)
                while i < line.endIndex, line[i] == " " || line[i] == "\t" { i = line.index(after: i) }
                guard i < line.endIndex else { return nil }
                if line[i] == "\"" || line[i] == "'" {
                    let q = line[i]
                    let start = line.index(after: i)
                    guard let end = line[start...].firstIndex(of: q) else { return nil }
                    let v = String(line[start..<end]).trimmingCharacters(in: .whitespaces)
                    return v.isEmpty ? nil : v
                }
                var end = i
                while end < line.endIndex, line[end] != " ", line[end] != "\t", line[end] != "," {
                    end = line.index(after: end)
                }
                let v = String(line[i..<end]).trimmingCharacters(in: .whitespaces)
                return v.isEmpty ? nil : v
            }
            searchFrom = r.upperBound
        }
        return nil
    }

    /// 938 地址补全：//host/… 和没写协议的 host/… 按 http 收（很多列表这么写），其余原样
    nonisolated static func fixupStreamURL938(_ raw: String) -> String {
        let u = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.contains("://") { return u }
        if u.hasPrefix("//") { return "http:" + u }
        if !u.contains(" "), !u.contains("\t"), u.contains("."),
           let f = u.first, f.isLetter || f.isNumber {
            return "http://" + u
        }
        return u
    }

    /// 938 「台名,地址」/「台名|地址」拆分：找第一个其后是地址的分隔符
    /// （台名含逗号、地址查询串含逗号都不拆错）
    nonisolated static func splitNameURL938(_ line: String) -> (name: String, url: String)? {
        for i in line.indices where line[i] == "," || line[i] == "|" {
            let name = String(line[..<i]).trimmed
            let rest = String(line[line.index(after: i)...]).trimmed
            guard !name.isEmpty, !name.contains("://"), !rest.isEmpty, !rest.contains(" ") else { continue }
            let fixed = fixupStreamURL938(rest)
            if fixed.contains("://"), let u = URL(string: fixed), !(u.host ?? "").isEmpty {
                return (name, fixed)
            }
        }
        return nil
    }

    /// 1.23.673 批量粘贴 / M3U 文件详细导入：识别、新增、重复、失败分开记，结果页用。
    /// 判重与单个链接同口径（normalizedURL：协议/域名小写、去末尾斜杠），文件内重复也算重复。
    /// 938 批量不逐台探流（大列表会卡），导入后明说未探；协议放宽到 MPV 能播的 rtsp/rtmp/mms。
    func importDetailed673(_ text: String) -> RadioImportResult673 {
        loadLogoCache()
        var added: [RadioStation] = []
        var duplicates: [RadioImportDuplicate673] = []
        var failures: [RadioImportFailure673] = []
        var recognized = 0
        var seq: Int = nextSeq
        var pendingName = ""
        var pendingLogo: String?
        var pendingGroup: String?
        var hasPending = false
        var currentGroup938: String?   // #EXTGRP: 对后续台生效
        // 938 判重预建索引，不再每行全表归一化扫描
        var dupMap938: [String: RadioStation] = [:]
        for st in stations where dupMap938[Self.normalizedURL(st.url)] == nil {
            dupMap938[Self.normalizedURL(st.url)] = st
        }

        func flushPendingFailure() {
            guard hasPending else { return }
            recognized += 1
            failures.append(RadioImportFailure673(name: pendingName.isEmpty ? "未命名电台" : pendingName,
                                                  url: "", reason: .badURL,
                                                  logo: pendingLogo, group: pendingGroup))
            pendingName = ""; pendingLogo = nil; pendingGroup = nil; hasPending = false
        }

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTINF") {
                flushPendingFailure()
                pendingName = Self.extinfName673(line)
                if pendingName.isEmpty { pendingName = Self.attr938(line, "tvg-name") ?? "" }
                pendingLogo = Self.attr938(line, "tvg-logo")
                pendingGroup = Self.attr938(line, "group-title")
                hasPending = true
                continue
            }
            if line.uppercased().hasPrefix("#EXTGRP:") {
                currentGroup938 = String(line.dropFirst("#EXTGRP:".count)).trimmed
                if currentGroup938?.isEmpty == true { currentGroup938 = nil }
                continue
            }
            if line.hasPrefix("#") { continue }   // #EXTVLCOPT 等不打断 EXTINF 与地址的配对
            // 938 任何非注释行都消费掉待配对的 EXTINF，坏行不把台名/台标串给下一台
            recognized += 1
            var u = line
            var n = pendingName
            if n.isEmpty, let split = Self.splitNameURL938(line) {
                n = split.name
                u = split.url
            }
            u = Self.fixupStreamURL938(u)
            var logo = pendingLogo
            let group = pendingGroup ?? currentGroup938
            pendingName = ""; pendingLogo = nil; pendingGroup = nil; hasPending = false
            if let l = logo, logoCache?[Self.normalizedURL(u)]?.dead938 == l { logo = nil }
            let displayName = n.isEmpty ? (URL(string: u)?.host ?? u) : n
            guard let parsed = URL(string: u), let scheme = parsed.scheme?.lowercased(),
                  !(parsed.host ?? "").isEmpty else {
                failures.append(RadioImportFailure673(name: displayName, url: u, reason: .badURL,
                                                      logo: logo, group: group))
                continue
            }
            guard Self.streamSchemes938.contains(scheme) else {
                failures.append(RadioImportFailure673(name: displayName, url: u, reason: .unsupported,
                                                      logo: logo, group: group))
                continue
            }
            if let dup = dupMap938[Self.normalizedURL(u)] {
                duplicates.append(RadioImportDuplicate673(station: dup,
                                                          whereIs: isFav(dup.id) ? "收藏" : "全部电台"))
                continue
            }
            var st = RadioStation(name: n.isEmpty ? (parsed.host ?? "电台") : n, url: u, logo: logo, group: group)
            st.seq = seq; seq += 1
            stations.append(st)
            added.append(st)
            dupMap938[Self.normalizedURL(u)] = st
        }
        flushPendingFailure()
        if !added.isEmpty {
            save(); fetchMissingLogos()
            // 938 明说未探流，不让用户以为导入的都验过能播
            Self.notice938("已导入 \(added.count) 个电台（批量导入未逐台探流，播不了的会在播放时提示）", delay: 0.3)
        }
        return RadioImportResult673(recognized: recognized, added: added,
                                    duplicates: duplicates, failures: failures, isSingle: false)
    }

    nonisolated static func parse(_ text: String) -> [RadioStation] {
        var out: [RadioStation] = []
        var seen = Set<String>()
        var name = "", logo: String?, group: String?
        var currentGroup938: String?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTINF") {
                name = Self.extinfName673(line)
                if name.isEmpty { name = Self.attr938(line, "tvg-name") ?? "" }
                logo = Self.attr938(line, "tvg-logo")
                group = Self.attr938(line, "group-title")
            } else if line.uppercased().hasPrefix("#EXTGRP:") {
                currentGroup938 = String(line.dropFirst("#EXTGRP:".count)).trimmed
                if currentGroup938?.isEmpty == true { currentGroup938 = nil }
            } else if line.hasPrefix("#") {
                continue
            } else {
                // 938 非注释行一律消费待配对信息：坏行/无协议行不再把台名台标串给下一台
                var u = line, n = name
                if n.isEmpty, let split = Self.splitNameURL938(line) {
                    n = split.name
                    u = split.url
                }
                u = Self.fixupStreamURL938(u)
                let g = group ?? currentGroup938
                let l = logo
                name = ""; logo = nil; group = nil
                guard let parsed = URL(string: u),
                      let scheme = parsed.scheme?.lowercased(),
                      Self.streamSchemes938.contains(scheme),
                      !(parsed.host ?? "").isEmpty else { continue }
                let key = Self.normalizedURL(u)
                if !seen.contains(key) {
                    seen.insert(key)
                    out.append(RadioStation(name: n.isEmpty ? (parsed.host ?? "电台") : n, url: u, logo: l, group: g))
                }
            }
        }
        return out
    }

    // MARK: 1.23.395 台标自动获取（没台标的台后台补，已有 tvg-logo 的不动）

    private var logoCacheWork938: DispatchWorkItem?
    private var logoCacheDirty938 = false
    private var logoCacheGen941 = 0
    private var logoCachePending941 = 0
    private var logoFetchAgain938 = false
    private var deadLogoChecked938: [String: Date] = [:]   // 死链判定节流（本机内存）

    private func loadLogoCache() {
        guard logoCache == nil else { return }
        if let d = try? Data(contentsOf: Self.logoCacheFile),
           let m = try? JSONDecoder().decode([String: RadioLogoCacheEntry].self, from: d) {
            logoCache = m
        } else {
            // 938 缓存文件损坏：留一份副本再从空开始，不静默盖掉
            if FileManager.default.fileExists(atPath: Self.logoCacheFile.path) {
                let backup = Self.logoCacheFile.deletingLastPathComponent()
                    .appendingPathComponent("logo-cache-corrupt-\(Self.stamp938()).json")
                try? FileManager.default.copyItem(at: Self.logoCacheFile, to: backup)
            }
            logoCache = [:]
        }
    }

    /// 938 台标缓存防抖后台写（补标时不再每找到一个就全量写盘）；失败明说
    private func saveLogoCache() {
        guard logoCache != nil else { return }
        logoCacheDirty938 = true
        logoCacheGen941 += 1
        logoCacheWork938?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated { RadioStore.shared.flushLogoCache938() }
        }
        logoCacheWork938 = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func flushLogoCache938() {
        logoCacheWork938?.cancel()
        logoCacheWork938 = nil
        guard logoCacheDirty938, let cache = logoCache else { return }
        // 941 写成功且是最新代才清 dirty；flushSave938 见 pending 会保活等排空
        logoCacheGen941 += 1
        let gen941 = logoCacheGen941
        logoCachePending941 += 1
        Self.saveQueue938.async {
            let err = Self.writeFile938(cache, to: Self.logoCacheFile)
            Task { @MainActor in
                let store = RadioStore.shared
                store.logoCachePending941 = max(0, store.logoCachePending941 - 1)
                if let err {
                    store.logoCacheDirty938 = true
                    store.noteWriteToast938("台标缓存保存失败：\(err)")
                } else if gen941 == store.logoCacheGen941 {
                    store.logoCacheDirty938 = false
                }
            }
        }
    }

    /// 938 台标显示失败（RadioLogo 验到图加载不出来）：分类判定——
    /// 确定死链（404/410/403/非图片/SVG 等显示不了）清掉台标回退生成台标并重查；
    /// 临时失败（断网/5xx/超时）保留台标，不误杀，下次再验。
    func noteLogoLoadFailed938(stationId: UUID, logo: String) {
        let now = Date()
        if let at = deadLogoChecked938[logo], now.timeIntervalSince(at) < 3600 { return }
        deadLogoChecked938[logo] = now
        Task { @MainActor in
            let verdict = await RadioLogoFetcher.classifyLogo938(logo)
            guard verdict == .dead else { return }
            guard let i = self.stations.firstIndex(where: { $0.id == stationId }),
                  self.stations[i].logo == logo else { return }
            self.stations[i].logo = nil
            self.loadLogoCache()
            // 记住这条死链：订阅刷新/再导入带回同一死台标时直接丢弃；at=远古让重查立刻跑
            self.logoCache?[Self.normalizedURL(self.stations[i].url)] =
                RadioLogoCacheEntry(logo: nil, at: .distantPast, dead938: logo)
            self.saveLogoCache()
            self.save()
            self.fetchMissingLogos()
        }
    }

    /// 后台逐个给没台标的台找台标：电台目录（radio-browser，含中国大陆电台）严格匹配，官网图标兜底。
    /// 查不到保留生成渐变台标；938 负缓存分级：全源都查过记 14 天，部分源连不上/临时失败只记 1 天；
    /// 已知死台标先清掉再重查。938 并发 4 路、整批跑完（不再只补前 80 个就停），写盘全走防抖。
    func fetchMissingLogos() {
        if logoFetching { logoFetchAgain938 = true; return }
        loadLogoCache()
        logoFetching = true
        Task { @MainActor in
            defer { self.logoFetching = false }
            repeat {
                self.logoFetchAgain938 = false
                await self.fetchMissingLogosRound938()
            } while self.logoFetchAgain938
        }
    }

    private func fetchMissingLogosRound938() async {
        var attempted938 = Set<UUID>()   // 本轮试过的不再重试（全源连不上不记缓存，防死循环）
        while true {
            loadLogoCache()
            let now = Date()
            var targets: [RadioStation] = []
            var changed938 = false
            for st in stations {
                let key = Self.normalizedURL(st.url)
                let entry = logoCache?[key]
                if let logo = st.logo, !logo.isEmpty {
                    if entry?.dead938 == logo {
                        // 已知死台标：清掉回退生成台标，下面按没台标重查
                        if let i = stations.firstIndex(where: { $0.id == st.id }) {
                            stations[i].logo = nil
                            changed938 = true
                        }
                    } else {
                        continue
                    }
                }
                if let e = entry {
                    if let logo = e.logo, !logo.isEmpty, e.dead938 != logo {
                        if let i = stations.firstIndex(where: { $0.id == st.id }),
                           (stations[i].logo ?? "").isEmpty {
                            stations[i].logo = logo
                            changed938 = true
                        }
                        continue
                    }
                    let ttl: TimeInterval = e.partial938 == true ? 24 * 3600 : 14 * 24 * 3600
                    if now.timeIntervalSince(e.at) < ttl { continue }
                }
                if let cur = stations.first(where: { $0.id == st.id }), (cur.logo ?? "").isEmpty,
                   !attempted938.contains(cur.id) {
                    targets.append(cur)
                }
            }
            if changed938 { save() }
            if targets.isEmpty { return }
            // 938 4 路并发分片，整批处理完再看有没有新台进来
            for st in targets { attempted938.insert(st.id) }
            var idx = 0
            while idx < targets.count {
                let chunk = Array(targets[idx..<min(idx + 4, targets.count)])
                idx += chunk.count
                let results = await withTaskGroup(of: (UUID, String, RadioLogoFetchResult).self) { group in
                    for st in chunk {
                        group.addTask {
                            (st.id, st.url, await RadioLogoFetcher.fetch(name: st.name, url: st.url, group: st.group))
                        }
                    }
                    var out: [(UUID, String, RadioLogoFetchResult)] = []
                    for await r in group { out.append(r) }
                    return out
                }
                var stationChanged938 = false
                for (sid, url, result) in results {
                    let key = Self.normalizedURL(url)
                    let dead = logoCache?[key]?.dead938
                    switch result {
                    case .found(let logo):
                        logoCache?[key] = RadioLogoCacheEntry(logo: logo, at: Date(), dead938: dead)
                        if let i = stations.firstIndex(where: { $0.id == sid }),
                           (stations[i].logo ?? "").isEmpty {
                            stations[i].logo = logo
                            stationChanged938 = true
                        }
                    case .notFound(let partial):
                        logoCache?[key] = RadioLogoCacheEntry(logo: nil, at: Date(),
                                                              partial938: partial, dead938: dead)
                    case .failed:
                        break   // 全源连不上不记负缓存，下次再试
                    }
                }
                saveLogoCache()
                if stationChanged938 { save() }
            }
        }
    }

    func track(_ s: RadioStation) -> MusicTrack {
        let u = URL(string: s.url)
        let f = RemoteFile(id: s.url, name: s.name + "." + (u?.pathExtension.isEmpty == false ? u!.pathExtension : "stream"), path: s.url, isDir: false)
        return MusicTrack(id: "radio:" + s.id.uuidString, sourceId: Self.sid, folderId: Self.sid, file: f,
                          title: s.name, artist: s.group ?? "电台", album: "电台", track: nil, disc: nil, duration: nil,
                          cover: (s.logo?.isEmpty == false ? s.logo : nil) ?? RadioArtImage.key(s))   // 938 空台标也走生成图
    }

    var tracks: [MusicTrack] { stations.map(track) }
    static func isRadio(_ t: MusicTrack) -> Bool { t.sourceId == sid }
    /// 1.23.276 新设计里的格式说明：HLS / MP3 / AAC / FLAC / OGG，其他都叫「直播流」
    static func formatLabel(_ s: RadioStation) -> String {
        let e = (URL(string: s.url)?.pathExtension ?? "").lowercased()
        switch e {
        case "m3u8": return "HLS"
        case "mp3": return "MP3"
        case "aac", "aacp", "adts": return "AAC"
        case "flac": return "FLAC"
        case "ogg", "opus": return "OGG"
        default: return "直播流"
        }
    }
}

// MARK: - 播放（电台页的所有入口都走这里：仅 Wi-Fi 检查 + 从电台列表起播）

@MainActor
enum RadioPlay {
    /// 播放这个台；返回提示（nil = 开始播放了）
    @discardableResult
    static func play(_ s: RadioStation) -> String? {
        let radio: RadioStore = RadioStore.shared
        if radio.prefs.wifiOnly && !RadioNet.shared.onWiFi {
            return "已开启仅 Wi-Fi 播放，当前不是 Wi-Fi"
        }
        guard let i = radio.stations.firstIndex(where: { $0.id == s.id }) else { return "这个电台已不存在" }   // 938 不假装开始播放
        RadioSupervisor938.shared.start938()        // 941 首次起播即启动监督（App 启动也已启动，重复调无害）
        RadioSupervisor938.shared.noteManualPlay938()
        radio.notePlayed(s.id)   // 1.23.559 记最近收听（搜索页用）
        MusicPlayer.shared.play(radio.tracks, start: i)
        return nil
    }

    /// 正在放这个台就暂停 / 继续，否则换台
    @discardableResult
    static func tap(_ s: RadioStation) -> String? {
        let p: MusicPlayer = MusicPlayer.shared
        if RadioStore.shared.station(for: p.current)?.id == s.id {
            // 941 同台继续播放也查仅 Wi-Fi 并明说（MusicPlayer.resume 源头还有兜底）
            if !p.playing, RadioSupervisor938.wifiBlocked938 { return RadioSupervisor938.wifiMessage938 }
            if !p.playing { RadioSupervisor938.shared.start938(); RadioSupervisor938.shared.noteManualPlay938() }
            p.toggle()
            return nil
        }
        return play(s)
    }

    /// 上一台 / 下一台（按「我的电台」的顺序，首尾相接）
    @discardableResult
    static func step(_ d: Int, from s: RadioStation?) -> String? {
        let list: [RadioStation] = RadioStore.shared.stations
        let n: Int = list.count
        guard n > 0 else { return "还没有电台" }   // 938
        if n == 1 { return "只有一台，没法切台" }   // 851 单台上下台不再等于重连
        let cur: Int = s.flatMap { x in list.firstIndex { $0.id == x.id } } ?? 0
        let j: Int = ((cur + d) % n + n) % n
        return play(list[j])
    }
}

/// 1.23.276 仅 Wi-Fi 播放用：网络状态
@MainActor
final class RadioNet: ObservableObject {
    static let shared = RadioNet()
    @Published private(set) var onWiFi = true
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let wifi: Bool = path.status == .satisfied && !path.isExpensive && !path.usesInterfaceType(.cellular)
            Task { @MainActor in RadioNet.shared.set(wifi) }
        }
        monitor.start(queue: DispatchQueue(label: "radio.net"))
    }

    private func set(_ v: Bool) { if v != onWiFi { onWiFi = v } }
}

/// 1.23.276 播放页「已收听 mm:ss」：当前台连续收听的时长（暂停不计，换台归零）
@MainActor
final class RadioListenClock {
    static let shared = RadioListenClock()
    private var stationId: String?
    private var accum: TimeInterval = 0
    private var since: Date?
    private var bag: AnyCancellable?

    private init() {}

    func start() {
        guard bag == nil else { return }
        update()
        bag = MusicPlayer.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { _ in RadioListenClock.shared.update() }
    }

    private func update() {
        let p: MusicPlayer = MusicPlayer.shared
        let id: String? = p.current.flatMap { RadioStore.isRadio($0) ? $0.id : nil }
        let on: Bool = id != nil && p.playing
        let now = Date()
        if id != stationId {
            stationId = id
            accum = 0
            since = on ? now : nil
            return
        }
        if on, since == nil { since = now }
        if !on, let s = since { accum += now.timeIntervalSince(s); since = nil }
    }

    func elapsed(_ now: Date) -> TimeInterval {
        let live: TimeInterval = since.map { now.timeIntervalSince($0) } ?? 0
        return accum + max(live, 0)
    }

    static func text(_ t: TimeInterval) -> String {
        let s: Int = Int(t)
        let h: Int = s / 3600
        let m: Int = (s % 3600) / 60
        let sec: Int = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%02d:%02d", m, sec)
    }
}


// MARK: - 1.23.395 台标自动获取
// 没台标的台：先按流地址、再按台名匹配 radio-browser 公开电台目录（含中国大陆电台，favicon 字段），
// 匹配严格防错台（台名核心一致 / 包含、频率不冲突、中文台名只认华语地区、最佳候选要唯一）；
// 目录图标没有或打不开时，用匹配到的官网图标（apple-touch-icon / favicon）兜底。
// 目录没收录又没官网图标的台查不到，保留生成渐变台标。已有 tvg-logo 的台不走这里。

struct RadioLogoCacheEntry: Codable, Sendable {
    var logo: String?
    var at: Date
    /// 938 部分台标源没查成（源连不上/临时失败）：负缓存只记 1 天，不记 14 天
    var partial938: Bool?
    /// 938 已确认的死台标地址：刷新/导入再带回来直接丢弃
    var dead938: String?
}

enum RadioLogoFetchResult: Sendable {
    case found(String)
    /// partial = 有源没查成，负缓存短期
    case notFound(partial: Bool)
    case failed
}

enum RadioLogoFetcher {
    private struct Candidate: Decodable {
        var name: String?
        var url: String?
        var urlResolved: String?
        var homepage: String?
        var favicon: String?
        var countrycode: String?
        enum CodingKeys: String, CodingKey {
            case name, url, homepage, favicon, countrycode
            case urlResolved = "url_resolved"
        }
    }

    private static let servers: [String] = ["de1.api.radio-browser.info", "de2.api.radio-browser.info"]

    nonisolated static func fetch(name: String, url: String, group: String? = nil) async -> RadioLogoFetchResult {
        var reached = false
        var partial938 = false   // 938 有源没查成：查无只记短期负缓存
        // 0) 1.23.448 用户的 china-radio-logos 台标库（1391 个大陆台标，index.json 按台名严格匹配）优先
        let china = await chinaLogo938(name: name, group: group)
        if let logo = china.logo { return .found(logo) }
        if china.indexDown { partial938 = true }
        // 1) 流地址精确匹配（带令牌的地址不外发）
        let lower = url.lowercased()
        if !lower.contains("token=") && !lower.contains("password") && !lower.contains("auth=") {
            if let list = await query(path: "json/stations/byurl", items: [URLQueryItem(name: "url", value: url)]) {
                reached = true
                for c in list {
                    let fav = await validLogo938(c.favicon)
                    if let logo = fav.logo { return .found(logo) }
                    if fav.transient { partial938 = true }
                    let home = await homepageLogo938(c.homepage)
                    if let logo = home.logo { return .found(logo) }
                    if home.transient { partial938 = true }
                }
            } else {
                partial938 = true
            }
        }
        // 2) 台名匹配
        let term = searchTerm(name)
        if !term.isEmpty {
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "/")
            let enc = term.addingPercentEncoding(withAllowedCharacters: allowed) ?? term
            if let list = await query(path: "json/stations/byname/" + enc,
                                      items: [URLQueryItem(name: "hidebroken", value: "true"),
                                              URLQueryItem(name: "order", value: "votes"),
                                              URLQueryItem(name: "reverse", value: "true"),
                                              URLQueryItem(name: "limit", value: "30")]) {
                reached = true
                if let best = bestMatch(name: name, in: list) {
                    let fav = await validLogo938(best.favicon)
                    if let logo = fav.logo { return .found(logo) }
                    if fav.transient { partial938 = true }
                    let home = await homepageLogo938(best.homepage)
                    if let logo = home.logo { return .found(logo) }
                    if home.transient { partial938 = true }
                }
            } else {
                partial938 = true
            }
        }
        if reached { return .notFound(partial: partial938) }
        return .failed
    }


    // MARK: 1.23.448 china-radio-logos 台标库
    // jaksonou0315-hub/-china-radio-logos：index.json（name/province/city/frequency/file），
    // file 为仓库内相对路径（如 中央/中国之声.png），raw 优先、jsDelivr 兜底。已有台标的台不走这里。

    struct ChinaLogoEntry: Decodable, Sendable {
        var name: String?
        var province: String?
        var city: String?
        var frequency: Double?
        var file: String?
        enum CodingKeys: String, CodingKey { case name, province, city, frequency, file }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name)
            province = try c.decodeIfPresent(String.self, forKey: .province)
            city = try c.decodeIfPresent(String.self, forKey: .city)
            file = try c.decodeIfPresent(String.self, forKey: .file)
            if let v = try? c.decodeIfPresent(Double.self, forKey: .frequency) {
                frequency = v
            } else if let t = try? c.decodeIfPresent(String.self, forKey: .frequency) {
                frequency = Double(t.filter { $0.isNumber || $0 == "." })
            } else {
                frequency = nil
            }
        }
    }

    private actor ChinaLogoIndex {
        static let shared = ChinaLogoIndex()
        private var entries: [ChinaLogoEntry]?
        private var failedAt938: Date?
        func load() async -> [ChinaLogoEntry]? {
            if let entries { return entries }
            // 938 索引拉不到记 10 分钟，不让每个台都去等两个地址超时
            if let failedAt938, Date().timeIntervalSince(failedAt938) < 600 { return nil }
            let urls = [
                "https://raw.githubusercontent.com/jaksonou0315-hub/-china-radio-logos/main/index.json",
                "https://cdn.jsdelivr.net/gh/jaksonou0315-hub/-china-radio-logos@main/index.json",
            ]
            struct Wrapper: Decodable {
                var stations: [ChinaLogoEntry]?
                var items: [ChinaLogoEntry]?
                var data: [ChinaLogoEntry]?
            }
            for raw in urls {
                guard let u = URL(string: raw) else { continue }
                var req = URLRequest(url: u, timeoutInterval: 15)
                req.setValue("HarkPlayer/1.23.448", forHTTPHeaderField: "User-Agent")
                guard let (d, r) = try? await URLSession.shared.data(for: req),
                      (r as? HTTPURLResponse)?.statusCode == 200 else { continue }
                if let list = try? JSONDecoder().decode([ChinaLogoEntry].self, from: d), !list.isEmpty {
                    entries = list
                    return list
                }
                if let w = try? JSONDecoder().decode(Wrapper.self, from: d),
                   let list = w.stations ?? w.items ?? w.data, !list.isEmpty {
                    entries = list
                    return list
                }
            }
            failedAt938 = Date()
            return nil
        }
    }

    /// 台名核心再去 CNR/BCC/CRI 等台网前缀（「CNR 中国之声」→「中国之声」）
    nonisolated private static func chinaCore(_ name: String) -> String {
        var c = coreName(name)
        let raw: String = name.trimmingCharacters(in: .whitespaces).lowercased()
        for pre in ["cnr", "bcc", "cri", "cctv"] where c.hasPrefix(pre) && c.count > pre.count + 1 {
            // 680 边界：Crimson 这类英文词以 cri 开头不是 CRI 台网，不剥
            if raw.hasPrefix(pre) {
                let rest: String = String(raw.dropFirst(pre.count))
                if let f = rest.first, f.isASCII && f.isLetter { continue }
            }
            c = String(c.dropFirst(pre.count))
            break
        }
        return c
    }

    nonisolated private static func chinaLogo938(name: String, group: String?) async -> (logo: String?, indexDown: Bool) {
        let chinese = name.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        guard let entries = await ChinaLogoIndex.shared.load() else { return (nil, chinese) }
        let core = chinaCore(name)
        guard core.count >= 2 else { return (nil, false) }
        let freqs = frequencies(name)
        var scored: [(Int, ChinaLogoEntry)] = []
        for e in entries {
            guard let en = e.name, let file = e.file, !file.isEmpty else { continue }
            let ec = chinaCore(en)
            guard ec.count >= 2 else { continue }
            var score = 0
            if ec == core {
                score = 100
            } else if ec.contains(core) || core.contains(ec) {
                let shorter = min(ec.count, core.count)
                let longer = max(ec.count, core.count)
                guard shorter >= 4, Double(shorter) / Double(longer) >= 0.6 else { continue }
                score = 80
            } else {
                continue
            }
            if let f = e.frequency, f >= 87, f <= 108, !freqs.isEmpty {
                if freqs.contains(Int(f)) { score += 15 } else { continue }   // 频率冲突不是这个台
            }
            if let province = e.province, !province.isEmpty,
               (group ?? "").contains(province) || name.contains(province) { score += 5 }
            if let city = e.city, city.count >= 2, name.contains(city) { score += 5 }
            scored.append((score, e))
        }
        scored.sort { $0.0 > $1.0 }
        guard let top = scored.first, let file = top.1.file else { return (nil, false) }
        if scored.count > 1, top.0 - scored[1].0 < 10,
           (scored[1].1.file ?? "") != file {
            return (nil, false)   // 同名台多省分不清，宁可不给也不错台
        }
        let rel = file.hasPrefix("./") ? String(file.dropFirst(2)) : file
        if rel.hasPrefix("http://") || rel.hasPrefix("https://") {
            let v = await validLogo938(rel)
            return (v.logo, v.transient)
        }
        let enc = rel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rel
        var transient938 = false
        for base in ["https://raw.githubusercontent.com/jaksonou0315-hub/-china-radio-logos/main/",
                     "https://cdn.jsdelivr.net/gh/jaksonou0315-hub/-china-radio-logos@main/"] {
            let v = await validLogo938(base + enc)
            if let logo = v.logo { return (logo, false) }
            if v.transient { transient938 = true }
        }
        return (nil, transient938)
    }

    /// 目录查询：两台服务器轮着试，都连不上返回 nil（算网络失败，不记查无）
    nonisolated private static func query(path: String, items: [URLQueryItem]) async -> [Candidate]? {
        for host in servers {
            var comps = URLComponents()
            comps.scheme = "https"
            comps.host = host
            comps.percentEncodedPath = "/" + path   // path 里的台名已百分号编码
            comps.queryItems = items
            guard let u = comps.url else { continue }
            var req = URLRequest(url: u, timeoutInterval: 10)
            req.setValue("HarkPlayer/1.23.395", forHTTPHeaderField: "User-Agent")
            guard let (d, r) = try? await URLSession.shared.data(for: req),
                  (r as? HTTPURLResponse)?.statusCode == 200,
                  let list = try? JSONDecoder().decode([Candidate].self, from: d) else { continue }
            return list
        }
        return nil
    }

    /// 严格挑最佳候选：台名核心一致或包含、频率不冲突、中文台名只认华语地区、第一名要甩开第二名
    nonisolated private static func bestMatch(name: String, in list: [Candidate]) -> Candidate? {
        let core = coreName(name)
        guard core.count >= 2 else { return nil }
        let freqs = frequencies(name)
        let chinese = name.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        var scored: [(Int, Candidate)] = []
        for c in list {
            guard let cn = c.name else { continue }
            let cc = coreName(cn)
            guard cc.count >= 2 else { continue }
            var score = 0
            if cc == core {
                score = 100
            } else if cc.contains(core) || core.contains(cc) {
                let shorter = min(cc.count, core.count)
                let longer = max(cc.count, core.count)
                guard shorter >= 4, Double(shorter) / Double(longer) >= 0.6 else { continue }
                score = 80
            } else {
                continue
            }
            let cf = frequencies(cn)
            if !freqs.isEmpty && !cf.isEmpty && freqs.isDisjoint(with: cf) { continue }
            if chinese {
                let code = (c.countrycode ?? "").uppercased()
                if ["CN", "TW", "HK", "MO", "SG", "MY"].contains(code) {
                    score += 10
                } else if !code.isEmpty {
                    continue
                }
            }
            scored.append((score, c))
        }
        scored.sort { $0.0 > $1.0 }
        guard let top = scored.first else { return nil }
        if scored.count > 1, top.0 - scored[1].0 < 10,
           (top.1.favicon ?? "") != (scored[1].1.favicon ?? "") {
            return nil   // 两家分不清，宁可不给也不错台
        }
        return top.1
    }

    /// 台名核心：去括号段、频率、标点空格和「电台 / 广播 / radio / fm」等通用词
    nonisolated static func coreName(_ name: String) -> String {
        var t = name.lowercased()
        for pair in [("【", "】"), ("[", "]"), ("(", ")"), ("（", "）")] {
            while let a = t.range(of: pair.0), let b = t.range(of: pair.1, range: a.upperBound..<t.endIndex) {
                t.removeSubrange(a.lowerBound..<b.upperBound)
            }
        }
        t = " " + t + " "
        t = t.replacingOccurrences(of: " fm ", with: " ").replacingOccurrences(of: " am ", with: " ")
        var out = ""
        for ch in t where ch.isLetter || ch.isNumber { out.append(ch) }
        // 去掉纯数字（频率 / 频道号）和通用词，剩下的才是台名核心
        out = out.filter { !$0.isNumber }
        for w in ["广播电台", "电台", "广播", "radio", "直播", "在线", "频道"] {
            out = out.replacingOccurrences(of: w, with: "")
        }
        return out
    }

    /// 台名里的 FM 频率整数部（87–108），判冲突用
    nonisolated static func frequencies(_ name: String) -> Set<Int> {
        var set = Set<Int>()
        var num = ""
        func flush() {
            if let v = Double(num), v >= 87, v <= 108 { set.insert(Int(v)) }
            num = ""
        }
        for ch in name {
            if ch.isNumber || ch == "." { num.append(ch) } else { flush() }
        }
        flush()
        return set
    }

    /// 搜索词：原台名去括号段和频率，保留中文核心
    nonisolated private static func searchTerm(_ name: String) -> String {
        var t = name
        for pair in [("【", "】"), ("[", "]"), ("(", ")"), ("（", "）")] {
            while let a = t.range(of: pair.0), let b = t.range(of: pair.1, range: a.upperBound..<t.endIndex) {
                t.removeSubrange(a.lowerBound..<b.upperBound)
            }
        }
        let words = t.replacingOccurrences(of: "/", with: " ").split(separator: " ").map(String.init).filter { w in
            let lw = w.lowercased()
            if lw == "fm" || lw == "am" || Double(w) != nil { return false }
            if (lw.hasPrefix("fm") || lw.hasPrefix("am")), Double(String(lw.dropFirst(2))) != nil { return false }
            return true
        }
        return words.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// 938 图标验活分类：transient = 临时失败（断网/5xx/429/超时），不算查无、不算死链
    nonisolated static func validLogo938(_ raw: String?) async -> (logo: String?, transient: Bool) {
        guard let raw, let u = URL(string: raw), u.scheme == "http" || u.scheme == "https" else {
            return (nil, false)
        }
        if u.pathExtension.lowercased() == "svg" { return (nil, false) }   // SVG 解不了
        var req = URLRequest(url: u, timeoutInterval: 8)
        req.setValue("HarkPlayer/1.23.395", forHTTPHeaderField: "User-Agent")
        do {
            let (d, r) = try await URLSession.shared.data(for: req)
            let code = (r as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 || code >= 500 { return (nil, true) }
            guard code == 200, d.count <= 3_000_000,
                  let img = UIImage(data: d), img.size.width >= 16, img.size.height >= 16 else {
                return (nil, false)
            }
            return (raw, false)
        } catch {
            return (nil, true)
        }
    }

    /// 官网图标兜底：apple-touch-icon 优先，其次 favicon
    nonisolated private static func homepageLogo938(_ homepage: String?) async -> (logo: String?, transient: Bool) {
        guard let homepage, let u = URL(string: homepage), let host = u.host else { return (nil, false) }
        var transient938 = false
        for path in ["/apple-touch-icon.png", "/apple-touch-icon-precomposed.png", "/favicon.png", "/favicon.ico"] {
            var comps = URLComponents()
            comps.scheme = u.scheme == "http" ? "http" : "https"
            comps.host = host
            comps.path = path
            let v = await validLogo938(comps.url?.absoluteString)
            if let logo = v.logo { return (logo, false) }
            if v.transient { transient938 = true }
        }
        return (nil, transient938)
    }

    enum LogoVerdict938 { case ok, dead, transient }

    /// 938 已有台标显示失败时分类：dead 才清台标，transient 保留
    nonisolated static func classifyLogo938(_ raw: String) async -> LogoVerdict938 {
        guard let u = URL(string: raw), u.scheme == "http" || u.scheme == "https" else {
            return .dead   // 相对路径/data: 等本机显示不了
        }
        if u.pathExtension.lowercased() == "svg" { return .dead }
        var req = URLRequest(url: u, timeoutInterval: 8)
        req.setValue("image/*", forHTTPHeaderField: "Accept")   // 与封面加载同口径验
        do {
            let (d, r) = try await URLSession.shared.data(for: req)
            let code = (r as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 || code >= 500 { return .transient }
            guard code == 200, !d.isEmpty, UIImage(data: d) != nil else { return .dead }
            return .ok
        } catch {
            return .transient
        }
    }
}

// MARK: - 台标

/// 1.23.276 台的颜色和台标上的字
enum RadioArt {
    static let categories: [String] = ["流行", "新闻", "电子", "爵士", "古典", "其他"]

    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        var h: String = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let n = UInt32(h, radix: 16) else { return nil }
        let r: Double = Double((n >> 16) & 0xFF) / 255
        let g: Double = Double((n >> 8) & 0xFF) / 255
        let b: Double = Double(n & 0xFF) / 255
        return (r, g, b)
    }

    static func color(_ s: RadioStation) -> Color {
        if let c = s.color, let v = rgb(c) { return Color(red: v.0, green: v.1, blue: v.2) }
        return Color(hue: RadioLogo.hue(s.name), saturation: 0.55, brightness: 0.72)
    }

    /// 大封面 / 快速切台用的首字母
    static func initial(_ name: String) -> String {
        guard let c = name.trimmingCharacters(in: .whitespaces).first else { return "台" }
        return String(c).uppercased()
    }
}

/// 台标：有图用图；没有按台名 / 颜色生成（左上 ((•)) 标、左下两行台名）
struct RadioLogo: View {
    var station: RadioStation
    var size: CGFloat
    /// true = 大写首字母（播放页大封面 / 快速切台）
    var letter: Bool = false
    /// 1.23.671 指定圆角（首页待播放卡 14 / 最近收听 11 / 全部列表 10），不传 = size*0.2
    var corner671: CGFloat? = nil

    nonisolated static func hue(_ s: String) -> Double {
        var h: UInt32 = 2166136261
        for b in s.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Double(h % 360) / 360
    }

    private var corner: CGFloat { corner671 ?? size * 0.2 }
    /// 938 这张台标图加载失败：回退生成台标，不再留黑底音符
    @State private var failedLogo938: String?

    var body: some View {
        Group {
            if let logo = station.logo, !logo.isEmpty, failedLogo938 != logo {
                MusicCover(cover: logo, size: size, corner: corner)
            } else {
                generated
            }
        }
        .shadow(color: Color.black.opacity(0.45), radius: 8, y: 6)   // 671 去厚框，只留圆角+阴影
        .task(id: station.logo) {
            guard let logo = station.logo, !logo.isEmpty else { return }
            // 与 MusicCover 同一缓存/合并请求，只多一次命中检查
            let tier: ArtworkTier = size >= 200 ? .hero : .thumb
            let img = await ArtworkManager.shared.image(logo, tier)
            guard !Task.isCancelled, img == nil else { return }
            failedLogo938 = logo
            RadioStore.shared.noteLogoLoadFailed938(stationId: station.id, logo: logo)
        }
    }

    /// 1.23.671 没有真台标：自动文字台标——暖棕渐变（按简称稳定哈希选色，不用 hashValue）
    /// + 右下电波水印 + 简称大字/品牌小字居中。简称：去前缀品牌（BCC/CNR/CMG/CRI、中广）
    /// 和后缀（广播/之声/电台/台）取两字；英文取第一个词。
    @ViewBuilder private var generated: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let p: (main: String, sub: String) = Self.parse671(station.name)
        let c: (Color, Color) = Self.palette671[Self.stableHash671(p.main) % Self.palette671.count]
        ZStack {
            LinearGradient(colors: [c.0, c.1], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: size * 0.55, weight: .light))
                .foregroundStyle(Color.white.opacity(0.16))
                .offset(x: size * 0.28, y: size * 0.28)
            if letter {
                letterFace
            } else {
                VStack(spacing: size * 0.03) {
                    Text(p.main)
                        .font(.system(size: p.main.count <= 2 ? size * 0.30 : size * 0.19, weight: .heavy))
                        .minimumScaleFactor(0.6).lineLimit(1)
                    if !p.sub.isEmpty {
                        Text(p.sub).font(.system(size: size * 0.12, weight: .bold)).kerning(1).opacity(0.7)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, size * 0.08)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
    }

    private static let palette671: [(Color, Color)] = [
        (Color(hex: 0xC9853A), Color(hex: 0x7A4A1C)),
        (Color(hex: 0xB86B4B), Color(hex: 0x6A3424)),
        (Color(hex: 0x8F7A4A), Color(hex: 0x4F4226)),
        (Color(hex: 0xA35D3D), Color(hex: 0x5A2F1E)),
        (Color(hex: 0xB2924F), Color(hex: 0x625024)),
        (Color(hex: 0x7D6A58), Color(hex: 0x3F342A)),
    ]

    /// 680 边界：品牌前缀后接英文字母不剥（Crimson 不是 CRI）；「中广/中央人民广播电台」
    /// 单独成名不剥空；英文主字截 10、副字截 14 不溢出台标；空名兜底「台」。
    static func parse671(_ raw: String) -> (main: String, sub: String) {
        var s: String = raw.trimmingCharacters(in: .whitespaces)
        var brand: String = ""
        for b in ["BCC", "CNR", "CMG", "CRI"] where s.uppercased().hasPrefix(b) {
            let rest: String = String(s.dropFirst(b.count))
            if let f = rest.first, f.isASCII && f.isLetter { continue }
            brand = b
            s = rest.trimmingCharacters(in: .whitespaces)
            break
        }
        if s.isEmpty { return (brand.isEmpty ? "台" : brand, "") }
        for p in ["中央人民广播电台", "中广"] where s.hasPrefix(p) {
            let rest: String = String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { s = rest }
            break
        }
        if s.range(of: "^[A-Za-z]", options: .regularExpression) != nil {
            let parts: [String] = s.split(separator: " ").map(String.init)
            if parts.count >= 2 {
                let first: String = parts.count >= 3 ? parts.prefix(2).joined(separator: " ") : parts[0]
                let rest: String = parts.count >= 3 ? parts.dropFirst(2).joined(separator: " ") : parts[1]
                return (String(first.prefix(10)).trimmingCharacters(in: .whitespaces),
                        brand.isEmpty ? String(rest.prefix(14)).trimmingCharacters(in: .whitespaces) : brand)
            }
            return (String(s.prefix(10)), brand)
        }
        for suf in ["广播", "之声", "电台", "台"] where s.hasSuffix(suf) && s.count > suf.count {
            s = String(s.dropLast(suf.count))
        }
        let main: String = String(s.trimmingCharacters(in: .whitespaces).prefix(2))
        return (main.isEmpty ? "台" : main, brand)
    }

    static func stableHash671(_ s: String) -> Int {
        var h: UInt32 = 2166136261
        for u in s.unicodeScalars { h = (h ^ u.value) &* 16777619 }
        return Int(h % 1000)
    }

    private var letterFace: some View {
        Text(RadioArt.initial(station.name))
            .font(.system(size: size * 0.42, weight: .heavy, design: .rounded))
            .foregroundStyle(Color.white)
            .shadow(color: Color.black.opacity(0.3), radius: size * 0.03, y: size * 0.01)
            .frame(width: size, height: size)
    }
}

/// 长按台的菜单（选了只做这件事，不跳页）
struct RadioStationMenu: View {
    var station: RadioStation
    var onRename: (() -> Void)? = nil
    @ObservedObject private var radio = RadioStore.shared
    var body: some View {
        let fav: Bool = radio.isFav(station.id)
        Button { radio.toggleFav(station.id) } label: {
            Label(fav ? "取消收藏" : "收藏", systemImage: fav ? "heart.slash" : "heart")
        }
        Button { radio.setHome(radio.homeId == station.id ? nil : station.id) } label: {
            Label(radio.homeId == station.id ? "取消首页电台" : "设为首页电台", systemImage: "house")
        }
        if let onRename {
            Button(action: onRename) { Label("重命名", systemImage: "pencil") }
        }
        Button { UIPasteboard.general.string = station.url } label: { Label("复制地址", systemImage: "doc.on.doc") }
        Button(role: .destructive) { RadioDelete660.shared.ask(station) } label: { Label("删除…", systemImage: "trash") }   // 660 单删先确认，与批量删除同口径
    }
}
