import Foundation
import SwiftUI

// 816 IPTV 独立通道：独立数据（订阅/频道/收藏/最近/EPG 全在本文件与
// LiveTVViews816 / LiveTVPlayer816 内），不读写影视/音乐/电台/播客/
// 有声书/阅读/漫画的任何数据；根底栏与来源页只是入口壳层。

struct LiveSubscription816: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: String
    var epgURL: String = ""
    var updatedAt: Date? = nil
    var lastError: String? = nil
    /// 830 启用开关：可选字段兼容旧存档（缺键=nil=启用），关掉频道不显示不刷新
    var enabled830: Bool? = nil
    /// 933 用户手动清空节目单地址：刷新时不再从订阅 x-tvg-url 自动加回
    var epgCleared933: Bool? = nil
    var isEnabled830: Bool { enabled830 ?? true }
}

struct LiveChannel816: Codable, Identifiable, Hashable {
    var subID: UUID
    var name: String
    var group: String
    var logo: String = ""          // tvg-logo 原样，不替换不猜
    var tvgID: String = ""
    var urls: [String] = []        // 主线路 + 备线路（TXT # 分隔 / 同名合并）
    var id: String { "\(subID.uuidString)|\(tvgID)|\(name)|\(urls.first ?? "")" }
    var url: URL? { urls.first.flatMap { URL(string: $0) } }
}

struct LiveProgram816: Codable, Hashable {
    var channelKey: String         // XMLTV channel id
    var title: String
    var desc: String = ""
    var start: Date
    var stop: Date
    /// 847 XMLTV 节目图（programme/icon@src 或 image 文本）；可选字段兼容旧存档
    var icon847: String? = nil
    /// 818 稳定 id：多订阅同节目去重后 ForEach 不再 id:\.self 冲突
    var stableID818: String { "\(channelKey)|\(Int(start.timeIntervalSince1970))|\(Int(stop.timeIntervalSince1970))|\(title)" }
}

@MainActor
final class LiveTVStore816: ObservableObject {
    static let shared = LiveTVStore816()
    @Published private(set) var subscriptions: [LiveSubscription816] = [] {
        didSet { groupsCache820 = nil; derivedCache850 = nil }   // 830 开关变化分组随之增减
    }
    @Published private(set) var channels: [LiveChannel816] = [] {
        didSet { groupsCache820 = nil; derivedCache850 = nil }
    }
    @Published private(set) var favorites: Set<String> = [] { didSet { derivedCache850 = nil } }
    @Published private(set) var recents: [String] = [] { didSet { derivedCache850 = nil } }   // channel id，最近在前
    @Published private(set) var programs: [LiveProgram816] = []
    @Published private(set) var epgNames: [String: String] = [:]  // xmltv id -> display-name
    @Published var refreshing: Set<UUID> = []
    @Published var refreshingEPG = false
    @Published private(set) var epgLastError818: String? = nil   // 818 EPG 刷新失败保留旧表并明说
    /// 820 本地缓存后台解码完成（频道/节目单）：完成前不触发自动刷新、不闪空态判定
    @Published private(set) var loaded820 = false
    private var groupsCache820: [String]?   // 820 分组缓存，channels 变化时失效
    /// 850 派生列表缓存：visible/favorite/recent/分组频道原每次 body 求值全频道 filter
    private var derivedCache850: (visible: [LiveChannel816], favorites: [LiveChannel816],
                                  recents: [LiveChannel816], byGroup: [String: [LiveChannel816]])?
    /// 818 EPG 索引：channelKey -> 按 start 排序的节目；display-name -> key（重名歧义不猜，剔除）
    private var programsByKey818: [String: [LiveProgram816]] = [:]
    private var epgKeyByName818: [String: String] = [:]
    /// 818 落盘串行后台队列：M3U/EPG 大 JSON 编码不占主线程
    private let saveQueue818 = DispatchQueue(label: "live816.save", qos: .utility)

    private let d = UserDefaults.standard
    private init() { load() }

    // MARK: 持久化（独立键，不碰其他频道数据）
    private func load() {
        // 820 小数据（订阅/收藏/最近）同步读；频道/节目单大 JSON 解码+去重+建索引移后台，
        // 首次进直播/来源页不再主线程卡解码。后台结果回主线程赋值，期间已有新数据
        // （刷新/添加先到）则不覆盖，收藏/最近在频道落地后再 prune。
        if let data = d.data(forKey: "live816.subs"),
           let v = try? JSONDecoder().decode([LiveSubscription816].self, from: data) { subscriptions = v }
        favorites = Set(d.stringArray(forKey: "live816.favs") ?? [])
        recents = d.stringArray(forKey: "live816.recents") ?? []
        let channelsData = d.data(forKey: "live816.channels")
        let epgData = d.data(forKey: "live816.epg")
        let namesData = d.data(forKey: "live816.epgNames")
        Task { @MainActor [weak self] in
            let decoded = await Task.detached(priority: .userInitiated) {
                let ch = channelsData.flatMap { try? JSONDecoder().decode([LiveChannel816].self, from: $0) } ?? []
                let pr = epgData.flatMap { try? JSONDecoder().decode([LiveProgram816].self, from: $0) } ?? []
                let nm = namesData.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
                let channels = LiveTVStore816.dedupeChannels818(ch)
                let programs = LiveTVStore816.dedupePrograms818(pr)
                let index = LiveTVStore816.buildEPGIndex820(programs: programs, names: nm)
                return (channels, programs, nm, index)
            }.value
            guard let self else { return }
            if self.channels.isEmpty { self.channels = decoded.0 }
            if self.programs.isEmpty {
                self.programs = decoded.1
                self.epgNames = decoded.2
                self.programsByKey818 = decoded.3.byKey
                self.epgKeyByName818 = decoded.3.byName
            }
            self.pruneOrphans818()   // 818 历史悬空收藏/最近清掉，不再占位
            self.loaded820 = true
        }
    }
    // 818 编码+落盘移后台串行队列（快照值类型，顺序入队最后一份胜出）
    private func saveSubs() {
        let v = subscriptions
        saveQueue818.async { UserDefaults.standard.set(try? JSONEncoder().encode(v), forKey: "live816.subs") }
    }
    private func saveChannels() {
        let v = channels
        saveQueue818.async { UserDefaults.standard.set(try? JSONEncoder().encode(v), forKey: "live816.channels") }
    }
    private func saveEPG() {
        let p = programs, n = epgNames
        saveQueue818.async {
            UserDefaults.standard.set(try? JSONEncoder().encode(p), forKey: "live816.epg")
            UserDefaults.standard.set(try? JSONEncoder().encode(n), forKey: "live816.epgNames")
        }
    }
    /// 818 同 id 频道合并线路（多订阅/重复行不再 ForEach id 冲突）
    /// 820 nonisolated：后台解码/EPG 合并时在 detached 任务里跑，不占主线程
    nonisolated static func dedupeChannels818(_ list: [LiveChannel816]) -> [LiveChannel816] {
        var out: [LiveChannel816] = []; var idx: [String: Int] = [:]
        for c in list {
            if let i = idx[c.id] {
                for u in c.urls where !out[i].urls.contains(u) { out[i].urls.append(u) }
                if out[i].logo.isEmpty { out[i].logo = c.logo }
            } else { idx[c.id] = out.count; out.append(c) }
        }
        return out
    }
    nonisolated static func dedupePrograms818(_ list: [LiveProgram816]) -> [LiveProgram816] {
        var idx: [String: Int] = [:]; var out: [LiveProgram816] = []
        for p in list {
            if let i = idx[p.stableID818] {
                // 847 同节目多源合并：后到的节目图/简介补上先到的空缺
                if (out[i].icon847 ?? "").isEmpty { out[i].icon847 = p.icon847 }
                if out[i].desc.isEmpty { out[i].desc = p.desc }
            } else { idx[p.stableID818] = out.count; out.append(p) }
        }
        return out
    }
    /// 820 EPG 索引构建抽纯函数（nonisolated）：load/刷新都在后台算好再回主线程赋值
    nonisolated static func buildEPGIndex820(programs: [LiveProgram816], names: [String: String])
        -> (byKey: [String: [LiveProgram816]], byName: [String: String]) {
        let byKey = Dictionary(grouping: programs, by: \.channelKey)
            .mapValues { $0.sorted { $0.start < $1.start } }
        var byName: [String: String] = [:]; var ambiguous = Set<String>()
        for (k, name) in names {
            if let old = byName[name], old != k { ambiguous.insert(name) } else { byName[name] = k }
        }
        for n in ambiguous { byName.removeValue(forKey: n) }
        return (byKey, byName)
    }
    private func rebuildEPGIndex818() {
        let index = Self.buildEPGIndex820(programs: programs, names: epgNames)
        programsByKey818 = index.byKey
        epgKeyByName818 = index.byName
    }
    /// 818 收藏/最近只留仍存在的频道（删订阅/刷新换 id 后不悬空）
    private func pruneOrphans818() {
        let ids = Set(channels.map(\.id))
        let f = favorites.intersection(ids)
        if f != favorites { favorites = f; d.set(Array(f), forKey: "live816.favs") }
        let r = recents.filter { ids.contains($0) }
        if r != recents { recents = r; d.set(r, forKey: "live816.recents") }
    }
    /// 818 刷新后频道 id 可能因主线路变化而变：按 (订阅,tvg-id,频道名) 把收藏/最近迁到新 id
    private func remapFavorites818(old: [LiveChannel816], new: [LiveChannel816]) {
        func key(_ c: LiveChannel816) -> String { "\(c.subID.uuidString)|\(c.tvgID)|\(c.name)" }
        var map: [String: String] = [:]
        for c in new where map[key(c)] == nil { map[key(c)] = c.id }
        var changed = false
        favorites = Set(favorites.map { id in
            guard let o = old.first(where: { $0.id == id }), let n = map[key(o)] else { return id }
            if n != id { changed = true }; return n
        })
        recents = recents.map { id in
            guard let o = old.first(where: { $0.id == id }), let n = map[key(o)] else { return id }
            if n != id { changed = true }; return n
        }
        if changed {
            d.set(Array(favorites), forKey: "live816.favs"); d.set(recents, forKey: "live816.recents")
        }
    }

    /// 830 启用中的订阅 id；关掉的源频道全量保留在 channels 里（重开即恢复），
    /// 但不进任何显示面（主页/分组/收藏/最近/搜索/指南/来源计数）
    var enabledSubIDs830: Set<UUID> { Set(subscriptions.filter(\.isEnabled830).map(\.id)) }
    var visibleChannels830: [LiveChannel816] { derived850.visible }
    private var derived850: (visible: [LiveChannel816], favorites: [LiveChannel816],
                             recents: [LiveChannel816], byGroup: [String: [LiveChannel816]]) {
        if let derivedCache850 { return derivedCache850 }
        let on = enabledSubIDs830
        let vis = channels.filter { on.contains($0.subID) }
        var byGroup: [String: [LiveChannel816]] = [:]
        for c in vis { byGroup[c.group, default: []].append(c) }
        let fav = vis.filter { favorites.contains($0.id) }
        let byID = Dictionary(vis.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let rec = recents.compactMap { byID[$0] }
        let v = (visible: vis, favorites: fav, recents: rec, byGroup: byGroup)
        derivedCache850 = v
        return v
    }
    var hasEnabledSub830: Bool { subscriptions.contains(where: \.isEnabled830) }

    var groups: [String] {
        // 820 缓存：原每次 body 求值全频道扫一遍判重；channels/subscriptions didSet 失效
        if let groupsCache820 { return groupsCache820 }
        var seen: [String] = []
        for c in visibleChannels830 where !seen.contains(c.group) { seen.append(c.group) }
        groupsCache820 = seen
        return seen
    }
    func channels(in group: String?) -> [LiveChannel816] {
        guard let group else { return visibleChannels830 }
        return derived850.byGroup[group] ?? []
    }
    func channel(_ id: String) -> LiveChannel816? { channels.first { $0.id == id } }
    var favoriteChannels: [LiveChannel816] { derived850.favorites }
    var recentChannels: [LiveChannel816] { derived850.recents }

    /// 830 开关真接：持久化随订阅存档；关掉不刷新（refresh/refreshAll/EPG 全跳过），
    /// 打开立即后台刷新该源+节目单；关掉后无启用节目单源则清节目表，有则重拉去掉该源节目
    func setEnabled830(_ on: Bool, for id: UUID) {
        guard let i = subscriptions.firstIndex(where: { $0.id == id }),
              subscriptions[i].isEnabled830 != on else { return }
        subscriptions[i].enabled830 = on
        saveSubs()
        if on {
            refreshInBackground818(id)
        } else if subscriptions.allSatisfy({ !$0.isEnabled830 || $0.epgURL.isEmpty }) {
            if !programs.isEmpty || !epgNames.isEmpty {
                programs = []; epgNames = [:]; rebuildEPGIndex818(); saveEPG()
            }
            epgLastError818 = nil
        } else {
            Task { @MainActor in await refreshEPG() }
        }
    }

    func toggleFavorite(_ c: LiveChannel816) {
        if favorites.contains(c.id) { favorites.remove(c.id) } else { favorites.insert(c.id) }
        d.set(Array(favorites), forKey: "live816.favs")
    }
    /// 864 搜索页「清除」真清最近观看记录（收藏不受影响）
    func clearRecents864() {
        recents = []
        d.set(recents, forKey: "live816.recents")
    }
    func markRecent(_ c: LiveChannel816) {
        recents.removeAll { $0 == c.id }
        recents.insert(c.id, at: 0)
        if recents.count > 30 { recents = Array(recents.prefix(30)) }
        d.set(recents, forKey: "live816.recents")
    }

    // MARK: 订阅增删改
    /// 933 返回非 nil = 重复添加已合并的说明，调用方明说，不再静默合并
    @discardableResult
    func addSubscription(name: String, url: String, epgURL: String) async -> String? {
        let u = url.trimmingCharacters(in: .whitespaces)
        // 818 重复订阅去重：同地址已有就刷新已有那份，不再叠一份频道/节目
        if let i = subscriptions.firstIndex(where: { $0.url.trimmingCharacters(in: .whitespaces) == u }) {
            if !epgURL.isEmpty { subscriptions[i].epgURL = epgURL; subscriptions[i].epgCleared933 = false }
            if !name.isEmpty { subscriptions[i].name = name }
            subscriptions[i].enabled830 = true   // 830 重新添加同地址=重新启用
            let existing933 = subscriptions[i].name
            saveSubs()
            refreshInBackground818(subscriptions[i].id)
            return "这个地址已添加过（「\(existing933)」），没有重复添加，已刷新已有直播源"
        }
        let s = LiveSubscription816(name: name.isEmpty ? "直播源" : name, url: u, epgURL: epgURL)
        subscriptions.append(s); saveSubs()
        refreshInBackground818(s.id)   // 818 保存即返回，刷新后台跑，编辑页不再等约 55 秒
        return nil
    }
    func updateSubscription(_ s: LiveSubscription816) async {
        guard let i = subscriptions.firstIndex(where: { $0.id == s.id }) else { return }
        var s = s
        // 933 编辑时清空节目单 = 明确不要，标记后刷新不再自动加回；填了地址则解除
        s.epgCleared933 = s.epgURL.trimmingCharacters(in: .whitespaces).isEmpty
        subscriptions[i] = s; saveSubs()
        refreshInBackground818(s.id)
    }
    /// 933 保存前验证直播源：拉取并解析，坏源返回原因，编辑页不关页
    func probeSubscription933(url: String) async -> String? {
        let u = url.trimmingCharacters(in: .whitespaces)
        guard let parsedURL = URL(string: u), ["http", "https"].contains((parsedURL.scheme ?? "").lowercased()),
              parsedURL.host != nil else { return "直播源地址无效，请填写 http/https 开头的 M3U / TXT 地址" }
        do {
            var req = URLRequest(url: parsedURL, timeoutInterval: 25)
            req.setValue("HarkPlayer/1.23", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return "直播源服务器返回 \(http.statusCode)，没有保存"
            }
            let parsed = await Task.detached(priority: .userInitiated) {
                LiveParse816.parse(LiveParse816.decode(data), subID: UUID())
            }.value
            if parsed.channels.isEmpty { return "没有解析到频道，确认是 M3U / TXT 直播源，没有保存" }
            return nil
        } catch {
            return "直播源拉取失败：\(error.localizedDescription)，没有保存"
        }
    }
    /// 818 后台刷新订阅 + 随后的 EPG（自带 x-tvg-url 在 refresh 里补上后再拉节目单）
    private func refreshInBackground818(_ id: UUID) {
        Task { @MainActor in
            await refresh(id)
            if subscriptions.contains(where: { $0.isEnabled830 && !$0.epgURL.isEmpty }) { await refreshEPG() }
        }
    }
    /// 874 iCloud 文件夹同步合并结果写入：订阅按 url 对齐（保留本机 id，
    /// 新订阅后台刷新，被删订阅的频道/收藏一并清）；收藏频道按
    /// 订阅url|tvgID|名|首线路 对齐现有频道，对不上的等频道刷新后下轮再对。
    /// 875 最近观看同口径对齐（recentKeys874 已按最近在前排好）。
    func applySync874(subscriptions synced: [LiveSubscription816], favoriteKeys874: [String],
                      recentKeys874: [String] = []) {
        var next: [LiveSubscription816] = []
        var newIDs: [UUID] = []
        for s in synced {
            if let mine = subscriptions.first(where: { $0.url == s.url }) {
                var merged = mine
                merged.name = s.name
                merged.epgURL = s.epgURL
                merged.enabled830 = s.enabled830
                next.append(merged)
                if mine.epgURL != s.epgURL || mine.isEnabled830 != s.isEnabled830 {
                    newIDs.append(mine.id)
                }
            } else {
                var ns = s
                // 875 同步值里的 id 已归一化（或与本机撞 id）：现生成，频道靠新 id 刷新挂上
                if ns.id == UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
                    || subscriptions.contains(where: { $0.id == ns.id })
                    || next.contains(where: { $0.id == ns.id }) {
                    ns.id = UUID()
                }
                next.append(ns)
                newIDs.append(ns.id)
            }
        }
        let removedIDs = Set(subscriptions.map(\.id)).subtracting(next.map(\.id))
        if next != subscriptions {
            subscriptions = next
            saveSubs()
            if !removedIDs.isEmpty {
                channels.removeAll { removedIDs.contains($0.subID) }
                saveChannels()
                pruneOrphans818()
            }
            for id in newIDs where subscriptions.first(where: { $0.id == id })?.isEnabled830 == true {
                refreshInBackground818(id)
            }
        }
        let subURLByID = Dictionary(subscriptions.map { ($0.id, $0.url) },
                                     uniquingKeysWith: { a, _ in a })
        var favs: Set<String> = []
        var idByCrossKey875: [String: String] = [:]
        for ch in channels {
            guard let subURL = subURLByID[ch.subID] else { continue }
            let cross = "\(subURL)|\(ch.tvgID)|\(ch.name)|\(ch.urls.first ?? "")"
            if idByCrossKey875[cross] == nil { idByCrossKey875[cross] = ch.id }
            if favoriteKeys874.contains(cross) {
                favs.insert(ch.id)
            }
        }
        // 875 频道还没加载齐时不对齐收藏与最近：整表替换会把本地的清掉。
        // 本地收藏/最近里频道表暂时没有的（订阅未刷新）保留，频道在而
        // 合并结果没有的才是真取消（C1/C2 同口径）。
        let knownChannelIDs875 = Set(channels.map(\.id))
        favs.formUnion(favorites.filter { !knownChannelIDs875.contains($0) })
        if favs != favorites, !channels.isEmpty || favoriteKeys874.isEmpty {
            favorites = favs
            d.set(Array(favorites), forKey: "live816.favs")
        }
        if !channels.isEmpty || recentKeys874.isEmpty {
            var recs = Array(recentKeys874.compactMap { idByCrossKey875[$0] }.prefix(30))
            for id in recents where !knownChannelIDs875.contains(id) && !recs.contains(id) {
                recs.append(id)
            }
            recs = Array(recs.prefix(30))
            if recs != recents {
                recents = recs
                d.set(recents, forKey: "live816.recents")
            }
        }
    }

    func removeSubscription(_ s: LiveSubscription816) {
        subscriptions.removeAll { $0.id == s.id }
        channels.removeAll { $0.subID == s.id }
        pruneOrphans818()   // 818 该源收藏/最近一并清，不悬空
        saveSubs(); saveChannels()
        // 818 删订阅清旧节目：没有带节目单的订阅了就清空；还有就后台重拉（失败保留旧表）
        if subscriptions.allSatisfy({ !$0.isEnabled830 || $0.epgURL.isEmpty }) {
            if !programs.isEmpty || !epgNames.isEmpty {
                programs = []; epgNames = [:]; rebuildEPGIndex818(); saveEPG()
            }
        } else if s.isEnabled830, !s.epgURL.isEmpty {
            Task { @MainActor in await refreshEPG() }
        }
    }

    func refreshAll() async {
        // 933 没有启用的源时刷新明说，不再静默无事发生
        guard subscriptions.contains(where: { $0.isEnabled830 }) else {
            epgLastError818 = subscriptions.isEmpty ? "还没有直播源，先添加 M3U / TXT 直播源" : "直播源都已停用，打开开关后再刷新"
            return
        }
        for s in subscriptions where s.isEnabled830 { await refresh(s.id) }   // 830 关掉的源不刷新
        if subscriptions.contains(where: { $0.isEnabled830 && !$0.epgURL.isEmpty }) { await refreshEPG() }
    }

    func refresh(_ id: UUID) async {
        guard let s = subscriptions.first(where: { $0.id == id }) else { return }
        guard s.isEnabled830 else { return }   // 830 关掉的源手动刷新也不跑
        guard let url = URL(string: s.url.trimmingCharacters(in: .whitespaces)) else {
            setError(id, "订阅地址无效"); return
        }
        refreshing.insert(id)
        defer { refreshing.remove(id) }
        do {
            var req = URLRequest(url: url, timeoutInterval: 25)
            req.setValue("HarkPlayer/1.23", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                setError(id, "服务器返回 \(http.statusCode)"); return
            }
            // 818 解码+M3U/TXT 解析移后台，大订阅不卡主线程
            let parsed = await Task.detached(priority: .userInitiated) {
                LiveParse816.parse(LiveParse816.decode(data), subID: id)
            }.value
            guard !parsed.channels.isEmpty else { setError(id, "没有解析到频道，确认是 M3U / TXT 直播源"); return }
            // 818 刷新中途被删 / 830 中途被关掉，不回填频道
            guard subscriptions.contains(where: { $0.id == id && $0.isEnabled830 }) else { return }
            let old = channels
            channels.removeAll { $0.subID == id }
            channels.append(contentsOf: parsed.channels)
            channels = Self.dedupeChannels818(channels)
            remapFavorites818(old: old, new: channels)
            pruneOrphans818()
            saveChannels()
            if let i = subscriptions.firstIndex(where: { $0.id == id }) {
                subscriptions[i].updatedAt = Date()
                subscriptions[i].lastError = nil
                // 933 用户手动清空过节目单的不自动加回
                if subscriptions[i].epgURL.isEmpty, subscriptions[i].epgCleared933 != true,
                   let epg = parsed.epgURL { subscriptions[i].epgURL = epg }
                saveSubs()
            }
        } catch {
            setError(id, "刷新失败：\(error.localizedDescription)")
        }
    }
    private func setError(_ id: UUID, _ msg: String) {
        if let i = subscriptions.firstIndex(where: { $0.id == id }) {
            subscriptions[i].lastError = msg; saveSubs()
        }
    }

    // MARK: EPG（XMLTV）
    /// 933 返回本次刷新结果说明，节目单页据此弹提示，不再静默
    @discardableResult
    func refreshEPG() async -> String {
        // 818 同一节目单地址只拉一次（多订阅共用/重复订阅）
        var seen = Set<String>()
        let urls = subscriptions.filter(\.isEnabled830).map(\.epgURL)   // 830 关掉的源节目单不拉
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !urls.isEmpty else {
            epgLastError818 = "没有可刷新的节目单地址，在直播源里填写 XMLTV 地址"
            return epgLastError818!
        }
        guard !refreshingEPG else { return "节目单正在刷新…" }
        refreshingEPG = true
        defer { refreshingEPG = false }
        var allPrograms: [LiveProgram816] = []
        var allNames: [String: String] = [:]
        var okCount = 0
        for u in urls {
            guard let url = URL(string: u) else { continue }
            var req = URLRequest(url: url, timeoutInterval: 30)
            req.setValue("HarkPlayer/1.23", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
            else { continue }
            // 818 XMLTV 解析移后台（原 @MainActor 同步 XMLParser 卡界面）
            let parsed = await Task.detached(priority: .userInitiated) {
                LiveEPGParse816.parse(data)
            }.value
            guard !parsed.programs.isEmpty else { continue }
            okCount += 1
            allPrograms.append(contentsOf: parsed.programs)
            allNames.merge(parsed.names) { a, _ in a }
        }
        // 818 全部失败：保留旧节目单不清空、不落盘覆盖，明说失败
        guard okCount > 0 else {
            epgLastError818 = programs.isEmpty ? "节目单刷新失败" : "节目单刷新失败，已保留上次节目单"
            return epgLastError818!
        }
        epgLastError818 = okCount < urls.count ? "部分节目单刷新失败，已合并可用数据" : nil
        // 820 合并/去重/排序/建索引移后台（大节目单原在主线程全量跑，刷新时卡界面）；
        // 只留昨天到后天，防节目表无限涨。部分失败保留旧表未覆盖节目（818 口径不变）。
        let oldPrograms = programs, oldNames = epgNames
        let partial = okCount < urls.count
        let freshPrograms = allPrograms, freshNames = allNames
        let built = await Task.detached(priority: .userInitiated) {
            let lo = Date().addingTimeInterval(-86400), hi = Date().addingTimeInterval(3 * 86400)
            var merged = freshPrograms
            var names = freshNames
            if partial {
                let freshIDs = Set(freshPrograms.map(\.stableID818))
                merged.append(contentsOf: oldPrograms.filter { !freshIDs.contains($0.stableID818) })
                names.merge(oldNames) { a, _ in a }
            }
            let programs = LiveTVStore816.dedupePrograms818(
                merged.filter { $0.stop > lo && $0.start < hi }).sorted { $0.start < $1.start }
            let index = LiveTVStore816.buildEPGIndex820(programs: programs, names: names)
            return (programs, names, index)
        }.value
        programs = built.0
        epgNames = built.1
        programsByKey818 = built.2.byKey
        epgKeyByName818 = built.2.byName
        saveEPG()
        return epgLastError818 ?? "节目单已刷新（\(programs.count) 个节目）"
    }

    /// 频道匹配 EPG：tvg-id 精确 → display-name 同名 → 无（不猜、不造节目）
    func epgKey(for c: LiveChannel816) -> String? {
        // 818 走索引字典，不再全表 contains / first(where:)
        if !c.tvgID.isEmpty, programsByKey818[c.tvgID] != nil { return c.tvgID }
        return epgKeyByName818[c.name]
    }
    func nowNext(for c: LiveChannel816, at date: Date = Date()) -> (now: LiveProgram816?, next: LiveProgram816?) {
        guard let key = epgKey(for: c), let list = programsByKey818[key] else { return (nil, nil) }
        // 818 只查本频道已排序列表（二分找第一个 start > date）
        var lo = 0, hi = list.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if list[mid].start <= date { lo = mid + 1 } else { hi = mid }
        }
        let next = lo < list.count ? list[lo] : nil
        var now: LiveProgram816? = nil
        if lo > 0 {
            // 向前找覆盖当前时刻的（节目可能重叠，取最近开始的未结束者）
            var i = lo - 1
            while i >= 0, list[i].start > date.addingTimeInterval(-6 * 3600) {
                if date < list[i].stop { now = list[i]; break }
                i -= 1
            }
        }
        return (now, next)
    }
    func programs(for c: LiveChannel816, day: Date) -> [LiveProgram816] {
        guard let key = epgKey(for: c), let list = programsByKey818[key] else { return [] }
        let cal = Calendar.current
        return list.filter { cal.isDate($0.start, inSameDayAs: day) }
    }
    /// 867 节目单时间轴：取与 [from,to) 重叠的节目（跨午夜开始/结束的都不截断）
    func programs867(for c: LiveChannel816, from: Date, to: Date) -> [LiveProgram816] {
        guard let key = epgKey(for: c), let list = programsByKey818[key] else { return [] }
        return list.filter { $0.stop > from && $0.start < to }
    }
    var hasEPG: Bool { !programs.isEmpty }
}

// MARK: - M3U / TXT 解析
enum LiveParse816 {
    static func decode(_ data: Data) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let s = String(data: data, encoding: gb) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    static func parse(_ text: String, subID: UUID) -> (channels: [LiveChannel816], epgURL: String?) {
        let lines = text.components(separatedBy: .newlines)
        var epg: String? = nil
        var out: [LiveChannel816] = []
        var indexByKey: [String: Int] = [:]
        func add(name: String, group: String, logo: String, tvgID: String, url: String) {
            let n = name.trimmingCharacters(in: .whitespaces)
            let u = url.trimmingCharacters(in: .whitespaces)
            guard !n.isEmpty, u.contains("://") else { return }
            let key = "\(tvgID)|\(n)"
            if let i = indexByKey[key] {
                if !out[i].urls.contains(u) { out[i].urls.append(u) }
                if out[i].logo.isEmpty { out[i].logo = logo }
            } else {
                indexByKey[key] = out.count
                out.append(LiveChannel816(subID: subID, name: n,
                                           group: group.isEmpty ? "未分组" : group,
                                           logo: logo, tvgID: tvgID, urls: [u]))
            }
        }
        var pending: (name: String, group: String, logo: String, tvgID: String)? = nil
        var txtGroup = "未分组"
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTM3U") {
                epg = attr(line, "x-tvg-url") ?? attr(line, "url-tvg") ?? epg
                continue
            }
            if line.hasPrefix("#EXTINF") {
                // 818 频道名取引号外第一个逗号之后（属性值里含逗号不再截错名）
                let name = Self.extinfName818(line)
                pending = (name, attr(line, "group-title") ?? "", attr(line, "tvg-logo") ?? "",
                           attr(line, "tvg-id") ?? "")
                continue
            }
            if line.hasPrefix("#EXTGRP:") {
                txtGroup = String(line.dropFirst("#EXTGRP:".count)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line.hasPrefix("#") { continue }
            if let p = pending {
                add(name: p.name, group: p.group.isEmpty ? txtGroup : p.group,
                    logo: p.logo, tvgID: p.tvgID, url: line)
                pending = nil
                continue
            }
            // TXT：分组行「央视,#genre#」；频道行「CCTV-1,http://…#http://…」
            if line.hasSuffix(",#genre#") || line.hasSuffix("，#genre#") {
                txtGroup = String(line.dropLast(8)).trimmingCharacters(in: .whitespaces)
                continue
            }
            // 818 TXT 频道名可含逗号：以「,scheme://」定位分隔，名取 scheme 前最后一个逗号之前
            if let sep = Self.txtSeparator818(line) {
                let name = String(line[..<sep.comma])
                let rest = String(line[sep.urlStart...])
                for u in rest.components(separatedBy: "#") where u.contains("://") {
                    add(name: name, group: txtGroup, logo: "", tvgID: "", url: u)
                }
            }
        }
        return (out, epg)
    }

    private static func extinfName818(_ line: String) -> String {
        var inQuotes = false
        for i in line.indices {
            let ch = line[i]
            if ch == "\"" { inQuotes.toggle() }
            else if ch == ",", !inQuotes { return String(line[line.index(after: i)...]) }
        }
        return ""
    }
    private static func txtSeparator818(_ line: String) -> (comma: String.Index, urlStart: String.Index)? {
        guard let scheme = line.range(of: "://") else { return nil }
        var start = scheme.lowerBound
        while start > line.startIndex {
            let prev = line.index(before: start)
            let ch = line[prev]
            if ch.isLetter || ch.isNumber || ch == "+" || ch == "-" || ch == "." { start = prev } else { break }
        }
        guard start > line.startIndex else { return nil }
        let comma = line.index(before: start)
        guard line[comma] == "," || line[comma] == "，" else { return nil }
        return (comma, start)
    }
    private static func attr(_ line: String, _ key: String) -> String? {
        guard let r = line.range(of: "\(key)=\"") else { return nil }
        let rest = line[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let v = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? nil : v
    }
}

// MARK: - XMLTV 解析
enum LiveEPGParse816 {
    static func parse(_ data: Data) -> (programs: [LiveProgram816], names: [String: String]) {
        let delegate = Delegate816()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return (delegate.programs, delegate.names)
    }

    private final class Delegate816: NSObject, XMLParserDelegate {
        var programs: [LiveProgram816] = []
        var names: [String: String] = [:]
        private var channelID = ""
        private var progChannel = "", progStart: Date?, progStop: Date?
        private var text = "", inTitle = false, inDesc = false, inName = false
        private var title = "", desc = ""
        private var inProgramme847 = false, inImage847 = false, progIcon847 = ""

        func parser(_ p: XMLParser, didStartElement el: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            text = ""
            switch el {
            case "channel": channelID = attributes["id"] ?? ""
            case "display-name": inName = true
            case "programme":
                progChannel = attributes["channel"] ?? ""
                progStart = Self.date(attributes["start"] ?? "")
                progStop = Self.date(attributes["stop"] ?? "")
                title = ""; desc = ""; progIcon847 = ""; inProgramme847 = true
            case "icon":
                // 847 只取 programme 内的 icon（channel 的 icon 是台标，不当节目图）
                if inProgramme847, progIcon847.isEmpty, let src = attributes["src"] { progIcon847 = src }
            case "image": if inProgramme847 { inImage847 = true }
            case "title": inTitle = true
            case "desc": inDesc = true
            default: break
            }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ p: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch el {
            case "display-name":
                if inName, !channelID.isEmpty, names[channelID] == nil, !t.isEmpty { names[channelID] = t }
                inName = false
            case "title": if inTitle { title = t }; inTitle = false
            case "desc": if inDesc { desc = t }; inDesc = false
            case "image":
                if inImage847, progIcon847.isEmpty, t.contains("://") { progIcon847 = t }
                inImage847 = false
            case "programme":
                inProgramme847 = false
                if let s = progStart, let e = progStop, !progChannel.isEmpty, !title.isEmpty {
                    programs.append(LiveProgram816(channelKey: progChannel, title: title,
                                                   desc: desc, start: s, stop: e,
                                                   icon847: progIcon847.isEmpty ? nil : progIcon847))
                }
            default: break
            }
            text = ""
        }
        /// 818 手工解析 XMLTV 时间，不再每节目新建 DateFormatter 试 4 种格式
        private static func date(_ s: String) -> Date? {
            // XMLTV: 20261224190000 +0800（时区可缺省，按本地；秒可缺省）
            let t = s.trimmingCharacters(in: .whitespaces)
            let digits = t.prefix(while: { $0.isNumber })
            guard digits.count == 14 || digits.count == 12 else { return nil }
            let n = Array(digits)
            func num(_ a: Int, _ b: Int) -> Int { Int(String(n[a..<b])) ?? 0 }
            let year = num(0, 4), month = num(4, 6), day = num(6, 8)
            let hour = num(8, 10), minute = num(10, 12)
            let second = digits.count == 14 ? num(12, 14) : 0
            guard (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 61
            else { return nil }
            var offset = TimeZone.current.secondsFromGMT()
            let rest = t.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
            if rest.count >= 5, let sign = rest.first, sign == "+" || sign == "-" {
                let d = rest.dropFirst().filter(\.isNumber)
                if d.count >= 4, let v = Int(d.prefix(4)) {
                    offset = (sign == "-" ? -1 : 1) * ((v / 100) * 3600 + (v % 100) * 60)
                }
            }
            // days-from-civil（Howard Hinnant）算 epoch，不依赖 formatter/calendar
            let y = month <= 2 ? year - 1 : year
            let era = (y >= 0 ? y : y - 399) / 400
            let yoe = y - era * 400
            let mp = (month + 9) % 12
            let doy = (153 * mp + 2) / 5 + day - 1
            let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
            let days = era * 146097 + doe - 719468
            let epoch = days * 86400 + hour * 3600 + minute * 60 + second - offset
            return Date(timeIntervalSince1970: TimeInterval(epoch))
        }
    }
}
