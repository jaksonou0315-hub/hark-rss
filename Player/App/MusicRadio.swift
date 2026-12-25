import SwiftUI
import Combine
import Network
import UniformTypeIdentifiers

// MARK: - 电台（1.23.00）：自己添加直播流地址，或导入 M3U / M3U8 列表
// 1.23.276 电台通道按新设计改版（首页 NOW PLAYING / 我的收藏 / 我的电台、播放页、睡眠定时、更多电台、整理 / 批量删除、
// 排序、导入、订阅、设置）。数据仍只存在电台自己的目录 Application Support/Radio/radio.json，和音乐 / 书 / 视频分开。
// 这个文件：数据模型 + RadioStore + 台标（RadioLogo / RadioArt）+ 长按菜单。界面在 RadioHome / RadioPlayer / RadioPages。

struct RadioStation: Codable, Identifiable, Hashable {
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
}

struct RadioSub: Codable, Identifiable, Hashable {
    var id = UUID()
    var url: String
    var updated: Date?
    /// 1.23.276 订阅显示名（没有就用链接里的文件名 / 域名）
    var name: String?
}

/// 1.23.276 电台设置（只给电台用，存在 radio.json 里）
struct RadioPrefs: Codable, Equatable {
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

    private struct Saved: Codable {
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

    private init() {
        ChannelDirs.adopt(MusicStore.dir.appendingPathComponent("radio.json"), Self.file)
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            stations = s.stations; subs = s.subs ?? []; homeId = s.homeId
            favs = s.favs ?? []
            recents = s.recents ?? []
            recentAt = s.recentAt ?? [:]
            recentsClearedAt875 = s.recentsClearedAt875
            prefs = s.prefs ?? RadioPrefs()
        }
        // 旧数据没有加入顺序：按现在的顺序补上
        if stations.contains(where: { $0.seq == nil }) {
            var next: Int = (stations.compactMap(\.seq).max() ?? -1) + 1
            for i in stations.indices where stations[i].seq == nil {
                stations[i].seq = next
                next += 1
            }
        }
    }

    /// 1.23.395 台标自动获取：查无结果的缓存（带时间戳，14 天后重查），存 Radio/logo-cache-448.json（448 换新缓存，旧查无记录不挡新台标源）
    private var logoCache: [String: RadioLogoCacheEntry]?
    private var logoFetching = false
    private static var logoCacheFile: URL { ChannelDirs.radio.appendingPathComponent("logo-cache-448.json") }

    private func save() {
        let s = Saved(stations: stations, subs: subs, homeId: homeId, favs: favs, prefs: prefs, recents: recents, recentAt: recentAt, recentsClearedAt875: recentsClearedAt875)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.file, options: .atomic) }
    }

    private var nextSeq: Int { (stations.compactMap(\.seq).max() ?? -1) + 1 }

    func setHome(_ id: UUID?) { homeId = id; save() }

    // MARK: 1.23.276 收藏 / 排序 / 设置

    func isFav(_ id: UUID) -> Bool { favs.contains(id) }
    func toggleFav(_ id: UUID) {
        if let i = favs.firstIndex(of: id) { favs.remove(at: i) } else { favs.append(id) }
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

    /// 添加订阅：下载 M3U，台都挂在这个订阅下；返回导入个数
    func addSub(_ url: String, name: String? = nil) async throws -> Int {
        let u = url.trimmed
        guard let parsed = URL(string: u), ["http", "https"].contains(parsed.scheme?.lowercased() ?? "") else { throw URLError(.badURL) }
        if let old = subs.first(where: { $0.url == u }) {
            if let name, !name.trimmed.isEmpty { renameSub(old.id, name) }
            return try await refresh(old.id)
        }
        var sub = RadioSub(url: u)
        if let name, !name.trimmed.isEmpty { sub.name = name.trimmed }
        subs.append(sub)
        save()
        do { return try await refresh(sub.id) } catch { subs.removeAll { $0.id == sub.id }; save(); throw error }
    }

    /// 重新下载订阅，替换它原来的台（手动加的不动）
    @discardableResult
    func refresh(_ id: UUID) async throws -> Int {
        guard let sub = subs.first(where: { $0.id == id }), let u = URL(string: sub.url) else { return 0 }
        let (d, _) = try await URLSession.shared.data(from: u)
        let text = MusicCue.decode(d) ?? String(decoding: d, as: UTF8.self)   // A14 M3U 编码检测（GBK/Big5）
        let parsed = Self.parse(text).map { var s = $0; s.subId = id; return s }
        guard !parsed.isEmpty else { throw URLError(.cannotParseResponse) }
        let oldList: [RadioStation] = stations.filter { $0.subId == id }
        let old: [String: RadioStation] = Dictionary(oldList.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        var seq: Int = nextSeq
        let keep: [RadioStation] = parsed.map { s -> RadioStation in
            var s = s
            if let o = old[s.url] {
                s.id = o.id; s.color = o.color; s.seq = o.seq
                if s.logo == nil { s.logo = o.logo }   // 1.23.395 订阅没带台标时保留已有的（含自动获取的）
            } else {
                s.seq = seq; seq += 1
            }
            return s
        }
        if let i = stations.firstIndex(where: { $0.subId == id }) {
            stations.removeAll { $0.subId == id }
            stations.insert(contentsOf: keep, at: min(i, stations.count))
        } else {
            stations.append(contentsOf: keep)
        }
        let alive = Set(stations.map(\.id))
        favs.removeAll { !alive.contains($0) }
        if let i = subs.firstIndex(where: { $0.id == id }) { subs[i].updated = Date() }
        save()
        fetchMissingLogos()   // 1.23.395 导入 / 订阅刷新后自动补台标
        return keep.count
    }

    /// 1.23.557 删订阅源不影响收藏：收藏过的台保留（脱离订阅），没收藏的跟着删
    func removeSub(_ id: UUID) {
        subs.removeAll { $0.id == id }
        for i in stations.indices where stations[i].subId == id && favs.contains(stations[i].id) {
            stations[i].subId = nil
        }
        stations.removeAll { $0.subId == id }
        let alive = Set(stations.map(\.id))
        favs.removeAll { !alive.contains($0) }
        save()
    }

    /// 1.23.557 整理页「移动分类」：批量改分组（写 group，分类胶囊立刻按新分组归类）
    func setGroup(_ ids: Set<UUID>, _ group: String) {
        guard !ids.isEmpty else { return }
        for i in stations.indices where ids.contains(stations[i].id) {
            stations[i].group = group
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
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: u), parsed.scheme != nil, duplicate(of: u) == nil else { return false }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var s = RadioStation(name: n.isEmpty ? (parsed.host ?? "电台") : n, url: u, logo: logo?.isEmpty == false ? logo : nil)
        s.group = group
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

    /// 刚加的那个台（add 返回 true 之后）
    func station(url: String) -> RadioStation? {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        return stations.first { $0.url == u }
    }

    func rename(_ id: UUID, _ name: String) {
        guard let i = stations.firstIndex(where: { $0.id == id }), !name.trimmed.isEmpty else { return }
        stations[i].name = name.trimmed
        save()
        if stations[i].logo == nil {   // 1.23.395 改了名按新名重查台标
            loadLogoCache()
            logoCache?[Self.normalizedURL(stations[i].url)] = nil
            saveLogoCache()
            fetchMissingLogos()
        }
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
        let same = newStations == stations && newSubs == subs && newFavs == favs
            && newRecents == recents && newRecentAt == recentAt && newClearedAt == recentsClearedAt875
        guard !same else { return }
        stations = newStations
        subs = newSubs
        favs = newFavs
        recents = newRecents
        recentAt = newRecentAt
        recentsClearedAt875 = newClearedAt
        if let h = homeId, !stations.contains(where: { $0.id == h }) { homeId = nil }
        save()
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

    /// 1.23.673 批量粘贴 / M3U 文件详细导入：识别、新增、重复、失败分开记，结果页用。
    /// 判重与单个链接同口径（normalizedURL：协议/域名小写、去末尾斜杠），文件内重复也算重复。
    /// 失败只记解析层（格式不对 / 协议不支持），不逐台探流，避免大列表导入卡住。
    func importDetailed673(_ text: String) -> RadioImportResult673 {
        var added: [RadioStation] = []
        var duplicates: [RadioImportDuplicate673] = []
        var failures: [RadioImportFailure673] = []
        var recognized = 0
        var seq: Int = nextSeq
        var pendingName = ""
        var pendingLogo: String?
        var pendingGroup: String?
        var hasPending = false

        func attr(_ line: String, _ key: String) -> String? {
            guard let r = line.range(of: key + "=\"") else { return nil }
            let rest = line[r.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { return nil }
            let v = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : v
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
                pendingLogo = attr(line, "tvg-logo")
                pendingGroup = attr(line, "group-title")
                hasPending = true
                continue
            }
            if line.hasPrefix("#") { continue }
            recognized += 1
            var u = line
            var n = pendingName
            if n.isEmpty, let c = line.lastIndex(of: ","), line[line.index(after: c)...].contains("://") {
                n = String(line[..<c]).trimmed
                u = String(line[line.index(after: c)...]).trimmed
            }
            let logo = pendingLogo
            let group = pendingGroup
            pendingName = ""; pendingLogo = nil; pendingGroup = nil; hasPending = false
            let displayName = n.isEmpty ? (URL(string: u)?.host ?? u) : n
            guard let parsed = URL(string: u), let scheme = parsed.scheme?.lowercased(),
                  !(parsed.host ?? "").isEmpty else {
                failures.append(RadioImportFailure673(name: displayName, url: u, reason: .badURL,
                                                      logo: logo, group: group))
                continue
            }
            guard scheme == "http" || scheme == "https" else {
                failures.append(RadioImportFailure673(name: displayName, url: u, reason: .unsupported,
                                                      logo: logo, group: group))
                continue
            }
            if let dup = duplicate(of: u) {
                duplicates.append(RadioImportDuplicate673(station: dup,
                                                          whereIs: isFav(dup.id) ? "收藏" : "全部电台"))
                continue
            }
            var st = RadioStation(name: n.isEmpty ? (parsed.host ?? "电台") : n, url: u, logo: logo, group: group)
            st.seq = seq; seq += 1
            stations.append(st)
            added.append(st)
        }
        flushPendingFailure()
        if !added.isEmpty { save(); fetchMissingLogos() }
        return RadioImportResult673(recognized: recognized, added: added,
                                    duplicates: duplicates, failures: failures, isSingle: false)
    }

    nonisolated static func parse(_ text: String) -> [RadioStation] {
        var out: [RadioStation] = []
        var seen = Set<String>()
        var name = "", logo: String?, group: String?
        func attr(_ line: String, _ key: String) -> String? {
            guard let r = line.range(of: key + "=\"") else { return nil }
            let rest = line[r.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { return nil }
            let v = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : v
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTINF") {
                name = Self.extinfName673(line)
                logo = attr(line, "tvg-logo")
                group = attr(line, "group-title")
            } else if line.hasPrefix("#") {
                continue
            } else if line.contains("://") {
                // 「台名,地址」这种 txt 格式也认
                var u = line, n = name
                if n.isEmpty, let c = line.lastIndex(of: ","), line[line.index(after: c)...].contains("://") {
                    n = String(line[..<c]).trimmed
                    u = String(line[line.index(after: c)...]).trimmed
                }
                if !seen.contains(u), URL(string: u) != nil {
                    seen.insert(u)
                    out.append(RadioStation(name: n.isEmpty ? (URL(string: u)?.host ?? "电台") : n, url: u, logo: logo, group: group))
                }
                name = ""; logo = nil; group = nil
            }
        }
        return out
    }


    // MARK: 1.23.395 台标自动获取（没台标的台后台补，已有 tvg-logo 的不动）

    private func loadLogoCache() {
        guard logoCache == nil else { return }
        if let d = try? Data(contentsOf: Self.logoCacheFile),
           let m = try? JSONDecoder().decode([String: RadioLogoCacheEntry].self, from: d) {
            logoCache = m
        } else {
            logoCache = [:]
        }
    }

    private func saveLogoCache() {
        guard let logoCache, let d = try? JSONEncoder().encode(logoCache) else { return }
        try? d.write(to: Self.logoCacheFile, options: .atomic)
    }

    /// 后台逐个给没台标的台找台标：电台目录（radio-browser，含中国大陆电台）严格匹配，官网图标兜底。
    /// 查不到保留生成渐变台标，查无结果记 14 天不反复查；网络失败不记，下次进电台页再试。不卡 UI。
    func fetchMissingLogos() {
        guard !logoFetching else { return }
        loadLogoCache()
        let now = Date()
        var targets: [RadioStation] = []
        for st in stations where (st.logo ?? "").isEmpty {
            if let e = logoCache?[Self.normalizedURL(st.url)] {
                if let logo = e.logo, !logo.isEmpty {
                    if let i = stations.firstIndex(where: { $0.id == st.id }) { stations[i].logo = logo }
                    continue
                }
                if now.timeIntervalSince(e.at) < 14 * 24 * 3600 { continue }
            }
            targets.append(st)
        }
        if targets.isEmpty { save(); return }
        logoFetching = true
        let batch: [RadioStation] = Array(targets.prefix(80))
        Task { @MainActor in
            defer { self.logoFetching = false }
            for st in batch {
                let result = await RadioLogoFetcher.fetch(name: st.name, url: st.url, group: st.group)
                let key = Self.normalizedURL(st.url)
                switch result {
                case .found(let logo):
                    self.logoCache?[key] = RadioLogoCacheEntry(logo: logo, at: Date())
                    if let i = self.stations.firstIndex(where: { $0.id == st.id }), (self.stations[i].logo ?? "").isEmpty {
                        self.stations[i].logo = logo
                        self.save()
                    }
                case .notFound:
                    self.logoCache?[key] = RadioLogoCacheEntry(logo: nil, at: Date())
                case .failed:
                    break   // 网络问题不记查无，下次再试
                }
                self.saveLogoCache()
            }
        }
    }

    func track(_ s: RadioStation) -> MusicTrack {
        let u = URL(string: s.url)
        let f = RemoteFile(id: s.url, name: s.name + "." + (u?.pathExtension.isEmpty == false ? u!.pathExtension : "stream"), path: s.url, isDir: false)
        return MusicTrack(id: "radio:" + s.id.uuidString, sourceId: Self.sid, folderId: Self.sid, file: f,
                          title: s.name, artist: s.group ?? "电台", album: "电台", track: nil, disc: nil, duration: nil,
                          cover: s.logo ?? RadioArtImage.key(s))     // 1.23.279 没台标时迷你条 / 锁屏用柔和渐变台标图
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
        guard let i = radio.stations.firstIndex(where: { $0.id == s.id }) else { return nil }
        radio.notePlayed(s.id)   // 1.23.559 记最近收听（搜索页用）
        MusicPlayer.shared.play(radio.tracks, start: i)
        return nil
    }

    /// 正在放这个台就暂停 / 继续，否则换台
    @discardableResult
    static func tap(_ s: RadioStation) -> String? {
        let p: MusicPlayer = MusicPlayer.shared
        if RadioStore.shared.station(for: p.current)?.id == s.id {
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
        guard n > 0 else { return nil }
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

struct RadioLogoCacheEntry: Codable {
    var logo: String?
    var at: Date
}

enum RadioLogoFetchResult {
    case found(String)
    case notFound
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
        // 0) 1.23.448 用户的 china-radio-logos 台标库（1391 个大陆台标，index.json 按台名严格匹配）优先
        if let logo = await chinaLogo(name: name, group: group) { return .found(logo) }
        var reached = false
        // 1) 流地址精确匹配（带令牌的地址不外发）
        let lower = url.lowercased()
        if !lower.contains("token=") && !lower.contains("password") && !lower.contains("auth=") {
            if let list = await query(path: "json/stations/byurl", items: [URLQueryItem(name: "url", value: url)]) {
                reached = true
                for c in list {
                    if let logo = await validLogo(c.favicon) { return .found(logo) }
                    if let logo = await homepageLogo(c.homepage) { return .found(logo) }
                }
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
                    if let logo = await validLogo(best.favicon) { return .found(logo) }
                    if let logo = await homepageLogo(best.homepage) { return .found(logo) }
                }
            }
        }
        return reached ? .notFound : .failed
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
        func load() async -> [ChinaLogoEntry]? {
            if let entries { return entries }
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

    nonisolated private static func chinaLogo(name: String, group: String?) async -> String? {
        guard let entries = await ChinaLogoIndex.shared.load() else { return nil }
        let core = chinaCore(name)
        guard core.count >= 2 else { return nil }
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
        guard let top = scored.first, let file = top.1.file else { return nil }
        if scored.count > 1, top.0 - scored[1].0 < 10,
           (scored[1].1.file ?? "") != file {
            return nil   // 同名台多省分不清，宁可不给也不错台
        }
        let rel = file.hasPrefix("./") ? String(file.dropFirst(2)) : file
        if rel.hasPrefix("http://") || rel.hasPrefix("https://") {
            return await validLogo(rel)
        }
        let enc = rel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rel
        for base in ["https://raw.githubusercontent.com/jaksonou0315-hub/-china-radio-logos/main/",
                     "https://cdn.jsdelivr.net/gh/jaksonou0315-hub/-china-radio-logos@main/"] {
            if let logo = await validLogo(base + enc) { return logo }
        }
        return nil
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

    /// 图标地址验活：能下载、是图片、尺寸够（SVG 解不了，跳过）
    nonisolated private static func validLogo(_ raw: String?) async -> String? {
        guard let raw, let u = URL(string: raw), u.scheme == "http" || u.scheme == "https" else { return nil }
        if u.pathExtension.lowercased() == "svg" { return nil }
        var req = URLRequest(url: u, timeoutInterval: 8)
        req.setValue("HarkPlayer/1.23.395", forHTTPHeaderField: "User-Agent")
        guard let (d, r) = try? await URLSession.shared.data(for: req),
              (r as? HTTPURLResponse)?.statusCode == 200,
              d.count <= 3_000_000,
              let img = UIImage(data: d), img.size.width >= 16, img.size.height >= 16 else { return nil }
        return raw
    }

    /// 官网图标兜底：apple-touch-icon 优先，其次 favicon
    nonisolated private static func homepageLogo(_ homepage: String?) async -> String? {
        guard let homepage, let u = URL(string: homepage), let host = u.host else { return nil }
        for path in ["/apple-touch-icon.png", "/apple-touch-icon-precomposed.png", "/favicon.png", "/favicon.ico"] {
            var comps = URLComponents()
            comps.scheme = u.scheme == "http" ? "http" : "https"
            comps.host = host
            comps.path = path
            if let logo = await validLogo(comps.url?.absoluteString) { return logo }
        }
        return nil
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

    var body: some View {
        Group {
            if station.logo != nil {
                MusicCover(cover: station.logo, size: size, corner: corner)
            } else {
                generated
            }
        }
        .shadow(color: Color.black.opacity(0.45), radius: 8, y: 6)   // 671 去厚框，只留圆角+阴影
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
