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
    /// 1.23.276 电台设置
    @Published private(set) var prefs = RadioPrefs()

    private struct Saved: Codable {
        var stations: [RadioStation]
        var subs: [RadioSub]?
        var homeId: UUID?
        var favs: [UUID]?
        var prefs: RadioPrefs?
    }
    /// 1.23.188：电台自己的目录，旧的 Music/radio.json 第一次启动时复制过来
    private static var file: URL { ChannelDirs.radio.appendingPathComponent("radio.json") }

    private init() {
        ChannelDirs.adopt(MusicStore.dir.appendingPathComponent("radio.json"), Self.file)
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            stations = s.stations; subs = s.subs ?? []; homeId = s.homeId
            favs = s.favs ?? []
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

    private func save() {
        let s = Saved(stations: stations, subs: subs, homeId: homeId, favs: favs, prefs: prefs)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.file, options: .atomic) }
    }

    private var nextSeq: Int { (stations.compactMap(\.seq).max() ?? -1) + 1 }

    func setHome(_ id: UUID?) { homeId = id; save() }
    func sortByName() {
        stations.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        save()
    }

    // MARK: 1.23.276 收藏 / 排序 / 设置

    func isFav(_ id: UUID) -> Bool { favs.contains(id) }
    func toggleFav(_ id: UUID) {
        if let i = favs.firstIndex(of: id) { favs.remove(at: i) } else { favs.append(id) }
        save()
    }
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
    func addSub(_ url: String) async throws -> Int {
        let u = url.trimmed
        guard URL(string: u)?.scheme != nil else { throw URLError(.badURL) }
        if let old = subs.first(where: { $0.url == u }) { return try await refresh(old.id) }
        let sub = RadioSub(url: u)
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
        return keep.count
    }

    func removeSub(_ id: UUID) {
        subs.removeAll { $0.id == id }
        stations.removeAll { $0.subId == id }
        let alive = Set(stations.map(\.id))
        favs.removeAll { !alive.contains($0) }
        save()
    }

    func refreshAll() async {
        for s in subs { _ = try? await refresh(s.id) }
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
    }

    func remove(_ ids: Set<UUID>) {
        stations.removeAll { ids.contains($0.id) }
        favs.removeAll { ids.contains($0) }
        if let h = homeId, ids.contains(h) { homeId = nil }
        save()
    }
    func removeAll() { stations = []; subs = []; homeId = nil; favs = []; save() }
    func move(from: IndexSet, to: Int) { stations.move(fromOffsets: from, toOffset: to); save() }

    /// 解析 M3U：#EXTINF 行带 tvg-logo / group-title，逗号后是台名，下一行是地址。纯地址列表也行。返回新增个数。
    func importM3U(_ text: String) -> Int {
        var added = 0
        var seq: Int = nextSeq
        for s in Self.parse(text) where !stations.contains(where: { $0.url == s.url }) {
            var s = s
            s.seq = seq; seq += 1
            stations.append(s); added += 1
        }
        if added > 0 { save() }
        return added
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
                name = line.split(separator: ",", maxSplits: 1).count > 1 ? String(line.split(separator: ",", maxSplits: 1)[1]).trimmed : ""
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

    func track(_ s: RadioStation) -> MusicTrack {
        let u = URL(string: s.url)
        let f = RemoteFile(id: s.url, name: s.name + "." + (u?.pathExtension.isEmpty == false ? u!.pathExtension : "stream"), path: s.url, isDir: false)
        return MusicTrack(id: "radio:" + s.id.uuidString, sourceId: Self.sid, folderId: Self.sid, file: f,
                          title: s.name, artist: s.group ?? "电台", album: "电台", track: nil, disc: nil, duration: nil,
                          cover: s.logo ?? RadioArtImage.key(s))     // 1.23.279 没台标时迷你条 / 锁屏用柔和渐变台标图
    }

    var tracks: [MusicTrack] { stations.map(track) }
    static func isRadio(_ t: MusicTrack) -> Bool { t.sourceId == sid }
    static func streamType(_ s: RadioStation) -> String {
        let e = (URL(string: s.url)?.pathExtension ?? "").lowercased()
        if e == "m3u8" { return "HLS" }
        if e.isEmpty { return URL(string: s.url)?.scheme?.uppercased() ?? "" }
        return e.uppercased()
    }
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

// MARK: - 台标

/// 1.23.276 台的颜色和台标上的字
enum RadioArt {
    static let palette: [String] = ["#F28C6B", "#3FA9F5", "#A35CFF", "#5CC9A7", "#F2B33D", "#F2545B"]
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

    static func dark(_ s: RadioStation) -> Color {
        if let c = s.color, let v = rgb(c) { return Color(red: v.0 * 0.38, green: v.1 * 0.38, blue: v.2 * 0.38) }
        let h: Double = RadioLogo.hue(s.name)
        return Color(hue: fmod(h + 0.08, 1), saturation: 0.7, brightness: 0.32)
    }

    static func uiColor(_ s: RadioStation) -> UIColor {
        if let c = s.color, let v = rgb(c) { return UIColor(red: v.0, green: v.1, blue: v.2, alpha: 1) }
        return UIColor(hue: RadioLogo.hue(s.name), saturation: 0.55, brightness: 0.72, alpha: 1)
    }

    /// 台标上的两行字：「BCC 中广流行」→（中广流行, BCC）；「Capital FM」→（Capital, FM）；「CNA 938」→（938, CNA）
    static func faceText(_ name: String) -> (String, String) {
        let t: String = name.trimmingCharacters(in: .whitespaces)
        let words: [String] = t.split(separator: " ").map(String.init)
        if words.count >= 2 {
            let first: String = words[0]
            let rest: String = words.dropFirst().joined(separator: " ")
            let allASCII: Bool = t.allSatisfy { $0.isASCII }
            if allASCII {
                let last: String = words[words.count - 1]
                return (words.dropLast().joined(separator: " "), last)
            }
            if first.allSatisfy({ $0.isASCII }) { return (rest, first) }
            return (first, rest)
        }
        let latin = t.prefix { $0.isASCII }
        if !latin.isEmpty && latin.count < t.count {
            return (String(t.dropFirst(latin.count)), String(latin))
        }
        if latin.isEmpty && t.count > 4 { return (String(t.prefix(4)), String(t.dropFirst(4))) }
        return (t, "")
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

    nonisolated static func hue(_ s: String) -> Double {
        var h: UInt32 = 2166136261
        for b in s.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Double(h % 360) / 360
    }
    /// "BCC中广流行" → ("BCC", "中广流行")；"Capital FM" → ("Capital", "FM")；纯中文 → 前 4 字 + 余下
    static func split(_ n: String) -> (String, String) {
        let t = n.trimmingCharacters(in: .whitespaces)
        let latin = t.prefix { $0.isASCII && $0 != " " }
        if !latin.isEmpty && latin.count < t.count {
            return (String(latin), t.dropFirst(latin.count).trimmingCharacters(in: .whitespaces))
        }
        if latin.isEmpty && t.count > 4 { return (String(t.prefix(4)), String(t.dropFirst(4))) }
        return (t, "")
    }

    private var corner: CGFloat { size * 0.2 }

    var body: some View {
        if station.logo != nil {
            MusicCover(cover: station.logo, size: size, corner: corner)
                .overlay {
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 0.8)
                }
        } else {
            generated
        }
    }

    /// 1.23.281 没有台标：梦幻风景小图（RadioScene1…8，按台名哈希固定选一张）+ 下沿柔和压暗，白字；外面一圈玻璃白边 + 顶部高光
    @ViewBuilder private var generated: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack(alignment: .topLeading) {
            RadioSceneFill(name: station.name, width: size, height: size)
            if letter { letterFace } else { textFace }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.fill(RadioPalette.sheen).allowsHitTesting(false) }
        .overlay { shape.stroke(RadioPalette.rim, lineWidth: 1.0) }
    }

    private var letterFace: some View {
        Text(RadioArt.initial(station.name))
            .font(.system(size: size * 0.42, weight: .heavy, design: .rounded))
            .foregroundStyle(Color.white)
            .shadow(color: RadioPalette.inkShadow, radius: size * 0.03, y: size * 0.01)
            .frame(width: size, height: size)
    }

    private var textFace: some View {
        let parts: (String, String) = RadioArt.faceText(station.name)
        return ZStack(alignment: .topLeading) {
            RadioBadge(size: size, ink: Color.white, fill: Color.white.opacity(0.22))
                .padding(size * 0.09)
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                Text(parts.0).font(.system(size: size * 0.15, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.5)
                if !parts.1.isEmpty {
                    Text(parts.1).font(.system(size: size * 0.105, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6).opacity(0.88)
                }
            }
            .foregroundStyle(Color.white)
            .shadow(color: RadioPalette.inkShadow, radius: max(size * 0.025, 1.5), y: 0.5)
            .padding(size * 0.09)
            .frame(width: size, height: size, alignment: .bottomLeading)
        }
        .frame(width: size, height: size, alignment: .topLeading)
    }
}

/// 台标左上角的 ((•)) 小标
struct RadioBadge: View {
    var size: CGFloat
    /// 1.23.279 浅色台标上的小标：图标色 / 底色跟着渐变
    var ink: Color = .white
    var fill: Color = Color.white.opacity(0.24)
    var body: some View {
        Image(systemName: "dot.radiowaves.left.and.right")
            .font(.system(size: max(size * 0.08, 8), weight: .bold))
            .foregroundStyle(ink)
            .padding(.horizontal, max(size * 0.05, 5))
            .padding(.vertical, max(size * 0.025, 3))
            .background { MusicGlassSurface(shape: Capsule(), tint: fill) }
            .overlay { Capsule().stroke(Color.white.opacity(0.35), lineWidth: 0.6) }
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
        Button(role: .destructive) { radio.remove([station.id]) } label: { Label("删除", systemImage: "trash") }
    }
}
