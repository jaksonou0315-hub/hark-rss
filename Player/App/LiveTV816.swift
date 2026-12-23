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
}

@MainActor
final class LiveTVStore816: ObservableObject {
    static let shared = LiveTVStore816()
    @Published private(set) var subscriptions: [LiveSubscription816] = []
    @Published private(set) var channels: [LiveChannel816] = []
    @Published private(set) var favorites: Set<String> = []
    @Published private(set) var recents: [String] = []        // channel id，最近在前
    @Published private(set) var programs: [LiveProgram816] = []
    @Published private(set) var epgNames: [String: String] = [:]  // xmltv id -> display-name
    @Published var refreshing: Set<UUID> = []
    @Published var refreshingEPG = false

    private let d = UserDefaults.standard
    private init() { load() }

    // MARK: 持久化（独立键，不碰其他频道数据）
    private func load() {
        if let data = d.data(forKey: "live816.subs"),
           let v = try? JSONDecoder().decode([LiveSubscription816].self, from: data) { subscriptions = v }
        if let data = d.data(forKey: "live816.channels"),
           let v = try? JSONDecoder().decode([LiveChannel816].self, from: data) { channels = v }
        favorites = Set(d.stringArray(forKey: "live816.favs") ?? [])
        recents = d.stringArray(forKey: "live816.recents") ?? []
        if let data = d.data(forKey: "live816.epg"),
           let v = try? JSONDecoder().decode([LiveProgram816].self, from: data) { programs = v }
        if let data = d.data(forKey: "live816.epgNames"),
           let v = try? JSONDecoder().decode([String: String].self, from: data) { epgNames = v }
    }
    private func saveSubs() { d.set(try? JSONEncoder().encode(subscriptions), forKey: "live816.subs") }
    private func saveChannels() { d.set(try? JSONEncoder().encode(channels), forKey: "live816.channels") }
    private func saveEPG() {
        d.set(try? JSONEncoder().encode(programs), forKey: "live816.epg")
        d.set(try? JSONEncoder().encode(epgNames), forKey: "live816.epgNames")
    }

    var groups: [String] {
        var seen: [String] = []
        for c in channels where !seen.contains(c.group) { seen.append(c.group) }
        return seen
    }
    func channels(in group: String?) -> [LiveChannel816] {
        guard let group else { return channels }
        return channels.filter { $0.group == group }
    }
    func channel(_ id: String) -> LiveChannel816? { channels.first { $0.id == id } }
    var favoriteChannels: [LiveChannel816] { channels.filter { favorites.contains($0.id) } }
    var recentChannels: [LiveChannel816] { recents.compactMap { channel($0) } }

    func toggleFavorite(_ c: LiveChannel816) {
        if favorites.contains(c.id) { favorites.remove(c.id) } else { favorites.insert(c.id) }
        d.set(Array(favorites), forKey: "live816.favs")
    }
    func markRecent(_ c: LiveChannel816) {
        recents.removeAll { $0 == c.id }
        recents.insert(c.id, at: 0)
        if recents.count > 30 { recents = Array(recents.prefix(30)) }
        d.set(recents, forKey: "live816.recents")
    }

    // MARK: 订阅增删改
    func addSubscription(name: String, url: String, epgURL: String) async {
        var s = LiveSubscription816(name: name.isEmpty ? "直播源" : name, url: url, epgURL: epgURL)
        subscriptions.append(s); saveSubs()
        await refresh(s.id)
        s = subscriptions.first { $0.id == s.id } ?? s
        if !s.epgURL.isEmpty { await refreshEPG() }
    }
    func updateSubscription(_ s: LiveSubscription816) async {
        guard let i = subscriptions.firstIndex(where: { $0.id == s.id }) else { return }
        subscriptions[i] = s; saveSubs()
        await refresh(s.id)
        if !s.epgURL.isEmpty { await refreshEPG() }
    }
    func removeSubscription(_ s: LiveSubscription816) {
        subscriptions.removeAll { $0.id == s.id }
        channels.removeAll { $0.subID == s.id }
        saveSubs(); saveChannels()
    }

    func refreshAll() async {
        for s in subscriptions { await refresh(s.id) }
        if subscriptions.contains(where: { !$0.epgURL.isEmpty }) { await refreshEPG() }
    }

    func refresh(_ id: UUID) async {
        guard let s = subscriptions.first(where: { $0.id == id }),
              let url = URL(string: s.url.trimmingCharacters(in: .whitespaces)) else {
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
            let text = LiveParse816.decode(data)
            let parsed = LiveParse816.parse(text, subID: id)
            guard !parsed.channels.isEmpty else { setError(id, "没有解析到频道，确认是 M3U / TXT 直播源"); return }
            channels.removeAll { $0.subID == id }
            channels.append(contentsOf: parsed.channels)
            saveChannels()
            if let i = subscriptions.firstIndex(where: { $0.id == id }) {
                subscriptions[i].updatedAt = Date()
                subscriptions[i].lastError = nil
                if subscriptions[i].epgURL.isEmpty, let epg = parsed.epgURL { subscriptions[i].epgURL = epg }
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
    func refreshEPG() async {
        let urls = subscriptions.map(\.epgURL).filter { !$0.isEmpty }
        guard !urls.isEmpty else { return }
        refreshingEPG = true
        defer { refreshingEPG = false }
        var allPrograms: [LiveProgram816] = []
        var allNames: [String: String] = [:]
        for u in urls {
            guard let url = URL(string: u) else { continue }
            var req = URLRequest(url: url, timeoutInterval: 30)
            req.setValue("HarkPlayer/1.23", forHTTPHeaderField: "User-Agent")
            guard let (data, _) = try? await URLSession.shared.data(for: req) else { continue }
            let parsed = LiveEPGParse816.parse(data)
            allPrograms.append(contentsOf: parsed.programs)
            allNames.merge(parsed.names) { a, _ in a }
        }
        // 只留昨天到后天，防节目表无限涨
        let lo = Date().addingTimeInterval(-86400), hi = Date().addingTimeInterval(3 * 86400)
        programs = allPrograms.filter { $0.stop > lo && $0.start < hi }
            .sorted { $0.start < $1.start }
        epgNames = allNames
        saveEPG()
    }

    /// 频道匹配 EPG：tvg-id 精确 → display-name 同名 → 无（不猜、不造节目）
    func epgKey(for c: LiveChannel816) -> String? {
        if !c.tvgID.isEmpty, programs.contains(where: { $0.channelKey == c.tvgID }) { return c.tvgID }
        if let hit = epgNames.first(where: { $0.value == c.name })?.key { return hit }
        return nil
    }
    func nowNext(for c: LiveChannel816, at date: Date = Date()) -> (now: LiveProgram816?, next: LiveProgram816?) {
        guard let key = epgKey(for: c) else { return (nil, nil) }
        let list = programs.filter { $0.channelKey == key }
        let now = list.first { $0.start <= date && date < $0.stop }
        let next = list.first { $0.start > date }
        return (now, next)
    }
    func programs(for c: LiveChannel816, day: Date) -> [LiveProgram816] {
        guard let key = epgKey(for: c) else { return [] }
        let cal = Calendar.current
        return programs.filter { $0.channelKey == key && cal.isDate($0.start, inSameDayAs: day) }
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
                let name = line.components(separatedBy: ",").dropFirst().joined(separator: ",")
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
            if let comma = line.firstIndex(of: ",") {
                let name = String(line[..<comma])
                let rest = String(line[line.index(after: comma)...])
                for u in rest.components(separatedBy: "#") where u.contains("://") {
                    add(name: name, group: txtGroup, logo: "", tvgID: "", url: u)
                }
            }
        }
        return (out, epg)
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
                title = ""; desc = ""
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
            case "programme":
                if let s = progStart, let e = progStop, !progChannel.isEmpty, !title.isEmpty {
                    programs.append(LiveProgram816(channelKey: progChannel, title: title,
                                                   desc: desc, start: s, stop: e))
                }
            default: break
            }
            text = ""
        }
        private static func date(_ s: String) -> Date? {
            // XMLTV: 20261224190000 +0800（时区可缺省，按本地）
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            for fmt in ["yyyyMMddHHmmss Z", "yyyyMMddHHmmssZ", "yyyyMMddHHmmss", "yyyyMMddHHmm"] {
                f.dateFormat = fmt
                if let d = f.date(from: s.trimmingCharacters(in: .whitespaces)) { return d }
            }
            return nil
        }
    }
}
