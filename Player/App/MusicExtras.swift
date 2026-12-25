import Foundation
import SwiftUI
import CryptoKit

// MARK: - 音乐第二期：收藏 / 最近播放 / 歌单（多设备同步）、歌词、离线缓存

struct MusicPlayMark: Codable, Hashable {
    var id: String
    var at: Date
}

struct MusicPlaylist: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var tracks: [String]           // MusicTrack ids
    var updatedAt = Date()
}

/// What syncs to the 主盘 along with watch progress (track ids as "<drive identity>|<file id>").
struct MusicUserState: Codable {
    var updatedAt: Date
    var favorites: [String]
    var recent: [String]
    var playlists: [MusicPlaylist]
}

@MainActor
final class MusicUserData: ObservableObject {
    static let shared = MusicUserData()

    @Published private(set) var favorites: [String] = []      // newest first
    @Published private(set) var recent: [String] = []         // newest first, max 200
    @Published private(set) var playlists: [MusicPlaylist] = []
    private(set) var updatedAt: Date = .distantPast

    private static var file: URL { MusicStore.dir.appendingPathComponent("music-user.json") }
    /// 本机播放次数（只存本机，不参与多设备同步），给歌手页「常听」用
    @Published private(set) var plays: [String: Int] = [:]
    /// 本机每次播放的时间（听歌排行按本周 / 本月统计用，只存本机，保留一年）
    @Published private(set) var playLog: [MusicPlayMark] = []
    private struct Saved: Codable { var favorites: [String]; var recent: [String]; var playlists: [MusicPlaylist]; var updatedAt: Date; var plays: [String: Int]? = nil; var playLog: [MusicPlayMark]? = nil }

    private init() {
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            favorites = s.favorites; recent = s.recent; playlists = s.playlists; updatedAt = s.updatedAt; plays = s.plays ?? [:]; playLog = s.playLog ?? []
        }
    }

    private func changed(sync: Bool = true) {
        updatedAt = Date()
        let s = Saved(favorites: favorites, recent: recent, playlists: playlists, updatedAt: updatedAt, plays: plays, playLog: playLog)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.file, options: .atomic) }
        if sync { LibrarySync.shared.noteMusicChange() }
    }

    // favorites
    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }
    func toggleFavorite(_ id: String) {
        if let i = favorites.firstIndex(of: id) { favorites.remove(at: i) } else { favorites.insert(id, at: 0) }
        changed()
    }

    // recent
    func played(_ id: String) {
        // 731 继续听重排延迟0.5秒：点歌先打开播放页，用户看不到列表当面重排叠字
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.recent.removeAll { $0 == id }
            self.recent.insert(id, at: 0)
            if self.recent.count > 200 { self.recent.removeLast(self.recent.count - 200) }
            self.changed()
        }
        plays[id, default: 0] += 1
        playLog.append(MusicPlayMark(id: id, at: Date()))
        let cut = Date().addingTimeInterval(-366 * 86400)
        if playLog.count > 30000 || (playLog.first?.at ?? Date()) < cut {
            playLog.removeAll { $0.at < cut }
            if playLog.count > 30000 { playLog.removeFirst(playLog.count - 30000) }
        }
        changed()
    }
    func clearRecent() { recent = []; changed() }
    /// 1.23.188：有声书 / 播客 / 电台不再记进音乐的最近播放和播放次数；以前记进来的清掉（收藏、歌单不动）
    func dropHistory(_ drop: (String) -> Bool) {
        let r = recent.filter { !drop($0) }
        let p = plays.filter { !drop($0.key) }
        let l = playLog.filter { !drop($0.id) }
        guard r.count != recent.count || p.count != plays.count || l.count != playLog.count else { return }
        recent = r; plays = p; playLog = l
        changed()
    }

    /// 1.23.65：扫描认出歌换了位置（新 id），收藏、最近、歌单、播放次数跟着换
    func remap(_ map: [String: String]) {
        guard !map.isEmpty else { return }
        func r(_ id: String) -> String { map[id] ?? id }
        favorites = favorites.map(r)
        recent = recent.map(r)
        for i in playlists.indices { playlists[i].tracks = playlists[i].tracks.map(r) }
        var p2: [String: Int] = [:]
        for (k, v) in plays { p2[r(k), default: 0] += v }
        plays = p2
        playLog = playLog.map { MusicPlayMark(id: r($0.id), at: $0.at) }
        changed()
    }

    // playlists
    @discardableResult
    func newPlaylist(_ name: String, tracks: [String] = []) -> MusicPlaylist {
        let p = MusicPlaylist(name: name.trimmed.isEmpty ? "新歌单" : name.trimmed, tracks: tracks)
        playlists.insert(p, at: 0)
        changed()
        return p
    }
    func add(_ ids: [String], to pid: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        for id in ids where !playlists[i].tracks.contains(id) { playlists[i].tracks.append(id) }
        playlists[i].updatedAt = Date()
        changed()
    }
    func remove(at offsets: IndexSet, from pid: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        playlists[i].tracks.remove(atOffsets: offsets)
        playlists[i].updatedAt = Date()
        changed()
    }
    func move(from: IndexSet, to: Int, in pid: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        playlists[i].tracks.move(fromOffsets: from, toOffset: to)
        playlists[i].updatedAt = Date()
        changed()
    }
    func rename(_ pid: UUID, _ name: String) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }), !name.trimmed.isEmpty else { return }
        playlists[i].name = name.trimmed
        changed()
    }
    func deletePlaylist(_ pid: UUID) { playlists.removeAll { $0.id == pid }; changed() }
    /// 源文件删了：从收藏、最近播放、歌单、播放次数里去掉（会同步到其他设备）
    func forget(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var dirty = false
        if favorites.contains(where: ids.contains) { favorites.removeAll { ids.contains($0) }; dirty = true }
        if recent.contains(where: ids.contains) { recent.removeAll { ids.contains($0) }; dirty = true }
        for i in playlists.indices where playlists[i].tracks.contains(where: ids.contains) {
            playlists[i].tracks.removeAll { ids.contains($0) }
            playlists[i].updatedAt = Date()
            dirty = true
        }
        for id in ids where plays[id] != nil { plays[id] = nil; dirty = true }
        if dirty { changed() }
    }

    /// Tracks this device knows, in the list's order (a track on a drive not added here is skipped).
    func resolve(_ ids: [String]) -> [MusicTrack] {
        let lib = Dictionary(MusicStore.allTracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { lib[$0] }
    }

    // MARK: sync (called by LibrarySync)

    func exportState(_ out: (String) -> String?) -> MusicUserState {
        MusicUserState(updatedAt: updatedAt, favorites: favorites.compactMap(out), recent: recent.compactMap(out),
                       playlists: playlists.map { var p = $0; p.tracks = p.tracks.compactMap(out); return p })
    }

    /// 874 iCloud 文件夹同步逐条合并后的结果整表写入（本机独有条目调用方已保留）
    func applySync874(favorites newFavorites: [String], playlists newPlaylists: [MusicPlaylist]) {
        guard newFavorites != favorites || newPlaylists != playlists else { return }
        favorites = newFavorites
        playlists = newPlaylists
        changed(sync: false)
    }

    /// 875 manual 域：最近播放 / 播放次数 / 播放记录合并结果整表写入
    /// （本机无身份源条目调用方已保留；同 applySync874 口径落盘不回声）
    func applySync875(recent newRecent: [String], plays newPlays: [String: Int],
                      playLog newPlayLog: [MusicPlayMark]) {
        guard newRecent != recent || newPlays != plays || newPlayLog != playLog else { return }
        recent = newRecent
        plays = newPlays
        playLog = newPlayLog
        changed(sync: false)
    }

    /// The newer side wins as a whole; entries that can't sync (Emby / Jellyfin, share links) stay on this device.
    func importState(_ r: MusicUserState, _ inKey: (String) -> String?, _ out: (String) -> String?) {
        guard r.updatedAt > updatedAt else { return }
        func localOnly(_ ids: [String]) -> [String] { ids.filter { out($0) == nil } }
        favorites = r.favorites.compactMap(inKey) + localOnly(favorites)
        recent = Array((r.recent.compactMap(inKey) + localOnly(recent)).prefix(200))
        var lists = r.playlists.map { p -> MusicPlaylist in var p = p; p.tracks = p.tracks.compactMap(inKey); return p }
        for (i, p) in lists.enumerated() {
            if let mine = playlists.first(where: { $0.id == p.id }) { lists[i].tracks += localOnly(mine.tracks) }
        }
        playlists = lists
        updatedAt = r.updatedAt
        let s = Saved(favorites: favorites, recent: recent, playlists: playlists, updatedAt: updatedAt, plays: plays, playLog: playLog)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.file, options: .atomic) }
    }
}

// MARK: - 歌词

struct LyricLine: Identifiable, Hashable {
    var id: Int
    var time: Double?          // nil = unsynced text
    var text: String
    /// 同一时间戳的第二行（译文）
    var translation: String?
    /// 逐字歌词（增强 LRC 的 <mm:ss.xx>），每段的开始时间
    var words: [LyricWord]?
}

struct LyricWord: Hashable {
    var time: Double
    var text: String
}

enum Lyrics {
    private static let tagRe = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[\.:](\d{1,3}))?\]"#)
    private static let wordRe = try! NSRegularExpression(pattern: #"<(\d{1,3}):(\d{1,2})(?:[\.:](\d{1,3}))?>"#)
    private static let offsetRe = try! NSRegularExpression(pattern: #"\[offset:\s*([+-]?\d+)\]"#, options: [.caseInsensitive])

    static func decode(_ d: Data) -> String {
        if let s = String(data: d, encoding: .utf8) { return s }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let s = String(data: d, encoding: gb) { return s }
        if let s = String(data: d, encoding: .utf16) { return s }
        return String(decoding: d, as: UTF8.self)
    }

    static func parse(_ text: String) -> [LyricLine] {
        // 855 同名 .ttml / 内嵌 TTML 先转增强 LRC 再走下面同一套解析
        if let lrc = TTMLLyrics855.toEnhancedLRC(text) { return parse(lrc) }
        var offset = 0.0
        if let m = offsetRe.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let r = Range(m.range(at: 1), in: text), let v = Double(text[r]) { offset = v / 1000 }
        var timed: [(Double, String, [LyricWord]?)] = []
        var plain: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let ns = NSRange(line.startIndex..., in: line)
            let ms = tagRe.matches(in: line, range: ns)
            if ms.isEmpty {
                // [ti:] [ar:] 之类的头信息不显示
                if line.hasPrefix("[") && line.hasSuffix("]") { continue }
                if !line.isEmpty { plain.append(line) }
                continue
            }
            let lastEnd = ms.last!.range.location + ms.last!.range.length
            var body = (line as NSString).substring(from: lastEnd).trimmed
            // 1.23.517 逐字时间跟每一行走，不再按歌词文本做字典 key：
            // 副歌重复行文本相同、逐字时间不同，旧写法后一行覆盖前一行，
            // 前面几遍副歌拿的是最后一遍的时间，逐字高亮根本对不上。
            var lineWords: [LyricWord]? = nil
            if let w = words(body, offset: offset) {
                body = w.map(\.text).joined().trimmed
                lineWords = w
            }
            for m in ms {
                func n(_ i: Int) -> Double {
                    guard let r = Range(m.range(at: i), in: line) else { return 0 }
                    return Double(line[r]) ?? 0
                }
                var frac = 0.0
                if let r = Range(m.range(at: 3), in: line) {
                    let f = String(line[r])
                    frac = (Double(f) ?? 0) / pow(10, Double(f.count))
                }
                timed.append((max(0, n(1) * 60 + n(2) + frac - offset), body, lineWords))
            }
        }
        if !timed.isEmpty {
            // 稳定排序：同一时间的原文在前、译文在后
            let sorted = timed.enumerated().sorted { $0.element.0 != $1.element.0 ? $0.element.0 < $1.element.0 : $0.offset < $1.offset }
                .map { $0.element }.filter { !$0.1.isEmpty }
            var out: [LyricLine] = []
            for (t, text, w) in sorted {
                if let last = out.last, let lt = last.time, abs(lt - t) < 0.01, last.translation == nil, last.text != text {
                    out[out.count - 1].translation = text
                } else {
                    out.append(LyricLine(id: out.count, time: t, text: text, words: w))
                }
            }
            return out
        }
        return plain.enumerated().map { LyricLine(id: $0.offset, time: nil, text: $0.element) }
    }

    /// 「<00:12.34>我<00:12.80>爱你」→ 逐字段；没有逐字标记返回 nil
    private static func words(_ body: String, offset: Double) -> [LyricWord]? {
        let ns = body as NSString
        let ms = wordRe.matches(in: body, range: NSRange(location: 0, length: ns.length))
        guard ms.count >= 2 else { return nil }
        var out: [LyricWord] = []
        for (i, m) in ms.enumerated() {
            func n(_ k: Int) -> Double { m.range(at: k).location == NSNotFound ? 0 : Double(ns.substring(with: m.range(at: k))) ?? 0 }
            var frac = 0.0
            if m.range(at: 3).location != NSNotFound {
                let f = ns.substring(with: m.range(at: 3))
                frac = (Double(f) ?? 0) / pow(10, Double(f.count))
            }
            let start = m.range.location + m.range.length
            let end = i + 1 < ms.count ? ms[i + 1].range.location : ns.length
            let text = end > start ? ns.substring(with: NSRange(location: start, length: end - start)) : ""
            if !text.isEmpty { out.append(LyricWord(time: max(0, n(1) * 60 + n(2) + frac - offset), text: text)) }
        }
        return out.isEmpty ? nil : out
    }

    private static let dir: URL = {
        let d = MusicStore.dir.appendingPathComponent("Lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static func cacheURL(_ trackId: String) -> URL { dir.appendingPathComponent(Hash.md5(trackId) + ".lrc") }
    static func cached(_ trackId: String) -> String? {
        guard let d = try? Data(contentsOf: cacheURL(trackId)) else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func store(_ trackId: String, _ text: String) { try? text.data(using: .utf8)?.write(to: cacheURL(trackId)) }
}

// MARK: - 离线缓存

@MainActor
final class MusicOffline: ObservableObject {
    static let shared = MusicOffline()

    @Published private(set) var downloading: Set<String> = []
    @Published private(set) var cachedIds: Set<String> = []
    @Published var lastError: String?
    private var queue: [MusicTrack] = []
    private var running = false

    /// 音乐的本机缓存；有声书的在 Audiobooks/Offline（1.23.188 分开存，下载队列还是这一个）
    static let dir: URL = {
        let d = MusicStore.dir.appendingPathComponent("Offline", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var v = d
        var rv = URLResourceValues(); rv.isExcludedFromBackup = true
        try? v.setResourceValues(rv)
        return d
    }()
    static var bookDir: URL { AudiobookStore.offlineDir }

    private init() {
        index = Self.scan()
        cachedIds = []
        refreshIds()
    }

    /// md5(track id) → 本机文件
    private var index: [String: URL] = [:]
    private static func scan() -> [String: URL] {
        var out: [String: URL] = [:]
        for d in [dir, bookDir] {
            for n in (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? [] where out[(n as NSString).deletingPathExtension] == nil {
                out[(n as NSString).deletingPathExtension] = d.appendingPathComponent(n)
            }
        }
        return out
    }
    /// A7 歌换了位置：已缓存的文件改成新 id 对应的文件名
    func remap(_ pairs: [(old: MusicTrack, new: MusicTrack)]) {
        let fm = FileManager.default
        var moved = false
        for p in pairs {
            let k1 = Hash.md5(p.old.offlineId), k2 = Hash.md5(p.new.offlineId)
            guard k1 != k2, index[k2] == nil, let u = index[k1] else { continue }
            let ext = u.pathExtension
            let dst = u.deletingLastPathComponent().appendingPathComponent(ext.isEmpty ? k2 : k2 + "." + ext)
            guard (try? fm.moveItem(at: u, to: dst)) != nil else { continue }
            index[k1] = nil; index[k2] = dst; moved = true
        }
        if moved { refreshIds() }
    }
    /// 两个库读完 / 迁移挪过文件后重新索引
    func reindex() { index = Self.scan(); refreshIds() }
    /// 这首该缓存到哪个目录（有声书库里的 → 有声书缓存）
    private func folder(for t: MusicTrack) -> URL { MusicStore.store(ofTrack: t.id) === MusicStore.books ? Self.bookDir : Self.dir }
    /// 文件夹换了库：已缓存的文件挪到那个库的缓存目录
    func relocate(_ ts: [MusicTrack]) {
        let fm = FileManager.default
        for t in ts {
            let k = Hash.md5(t.offlineId)
            guard let u = index[k] else { continue }
            let dst = folder(for: t).appendingPathComponent(u.lastPathComponent)
            guard dst != u, !fm.fileExists(atPath: dst.path), (try? fm.moveItem(at: u, to: dst)) != nil else { continue }
            index[k] = dst
        }
    }

    /// A16 offlineId → md5 记住，不每次全库重算
    private var md5Memo: [String: String] = [:]
    private func key(_ t: MusicTrack) -> String {
        let o = t.offlineId
        if let k = md5Memo[o] { return k }
        let k = Hash.md5(o); md5Memo[o] = k; return k
    }
    func refreshIds() {
        let keys = Set(index.keys)
        guard !keys.isEmpty else { cachedIds = []; return }
        cachedIds = Set(MusicStore.allTracks.filter { keys.contains(key($0)) }.map(\.id))
    }

    func localURL(_ t: MusicTrack) -> URL? {
        guard let u = index[Hash.md5(t.offlineId)] else { return nil }
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    func isCached(_ t: MusicTrack) -> Bool { index[Hash.md5(t.offlineId)] != nil }
    /// 音乐库里已缓存的（音乐页的「本机缓存」只算音乐）
    var musicCachedIds: Set<String> { cachedIds.intersection(MusicStore.shared.tracks.map(\.id)) }

    func download(_ tracks: [MusicTrack]) {
        var seen = Set<String>()
        var queued = 0
        var queuedTitle851 = ""
        for t in tracks where !isCached(t) && !downloading.contains(t.id) && seen.insert(t.offlineId).inserted {
            downloading.insert(t.id)
            queue.append(t)
            queued += 1
            if queuedTitle851.isEmpty { queuedTitle851 = t.title }
        }
        // 851 缓存不再零反馈：没排上队要说明原因，排上了报正在缓存（结果在 drain 汇总）
        if queued == 0 {
            if !tracks.isEmpty && tracks.allSatisfy({ isCached($0) }) { MusicToast851.shared.show("已在本机缓存") }
            else if tracks.contains(where: { downloading.contains($0.id) }) { MusicToast851.shared.show("正在缓存中") }
            else { MusicToast851.shared.show("没有可缓存的内容") }
        } else {
            MusicToast851.shared.show(queued == 1 ? "正在缓存「\(queuedTitle851)」" : "正在缓存 \(queued) 首")
        }
        guard !running else { return }
        running = true
        Task { await drain() }
    }

    private func drain() async {
        var ok851 = 0, fail851 = 0
        var firstFail851: String?
        while !queue.isEmpty {
            let t = queue.removeFirst()
            defer { downloading.remove(t.id) }
            guard let s = SourceStore.shared.source(t.sourceId) else {
                // 851 源已删不再静默跳过：记失败并在汇总里报出来
                fail851 += 1
                if firstFail851 == nil { firstFail851 = "「\(t.title)」缓存失败：文件源已删除" }
                lastError = firstFail851
                continue
            }
            let p = SourceStore.shared.provider(for: s)
            do {
                let m = try await p.playable(t.file)
                var req = URLRequest(url: m.url)
                for (k, v) in m.headers { req.setValue(v, forHTTPHeaderField: k) }
                let (tmp, resp) = try await URLSession.shared.download(for: req)
                if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
                    throw AppError.message("服务器返回 \(h.statusCode)")
                }
                let ext = t.file.ext.isEmpty ? (m.url.pathExtension.isEmpty ? "audio" : m.url.pathExtension) : t.file.ext
                let name = Hash.md5(t.offlineId) + "." + ext
                let dest = folder(for: t).appendingPathComponent(name)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                index[Hash.md5(t.offlineId)] = dest
                refreshIds()
                ok851 += 1
            } catch {
                fail851 += 1
                lastError = "「\(t.title)」缓存失败：\(error.localizedDescription)"
                if firstFail851 == nil { firstFail851 = lastError }
            }
            if s.kind == .pan115 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
        }
        running = false
        // 851 一批缓存跑完汇总反馈（lastError 以前只写不显示）
        if fail851 > 0 {
            MusicToast851.shared.show(ok851 > 0
                ? "缓存完成 \(ok851) 首，失败 \(fail851) 首"
                : (firstFail851 ?? "缓存失败"))
        } else if ok851 > 0 {
            MusicToast851.shared.show(ok851 == 1 ? "已缓存到本机" : "已缓存 \(ok851) 首到本机")
        }
    }

    func remove(_ t: MusicTrack) {
        guard let u = index.removeValue(forKey: Hash.md5(t.offlineId)) else { return }
        try? FileManager.default.removeItem(at: u)
        refreshIds()
    }

    /// 音乐页「全部删除」：只删音乐的缓存（有声书的在设置 › 存储与缓存里单独清）
    func removeAll() {
        for (k, u) in index where u.deletingLastPathComponent().standardizedFileURL == Self.dir.standardizedFileURL {
            try? FileManager.default.removeItem(at: u); index[k] = nil
        }
        refreshIds()
    }

    /// 音乐缓存占用
    var totalBytes: Int64 {
        index.values.filter { $0.deletingLastPathComponent().standardizedFileURL == Self.dir.standardizedFileURL }.reduce(Int64(0)) { sum, u in
            let a = try? FileManager.default.attributesOfItem(atPath: u.path)
            return sum + ((a?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }
}

/// 只告诉根视图「有没有在放音乐」，避免根视图跟着播放进度刷新
@MainActor
final class MusicPresence: ObservableObject {
    static let shared = MusicPresence()
    @Published private(set) var active = false
    /// 1.23.252 第四阶段：音乐播放页改成从迷你条展开的同层覆盖层（MusicExpand），不再用 sheet。
    /// 1.23.267 有声书 / 播客也走同一个覆盖层（原 showBookPlayer sheet 去掉）。原来设 showNowPlaying = true 的地方照旧能打开。
    var showNowPlaying: Bool {
        get { MusicExpand.shared.isOpen }
        set {
            if newValue { openNowPlaying() }
            else { MusicExpand.shared.collapse() }
        }
    }
    func openNowPlaying() { MusicExpand.shared.expand() }
    func sync(_ v: Bool) { if active != v { active = v } }
    /// 当前显示着的音乐页面（音乐页、专辑页、歌手页…），非空时右下角搜索只搜音乐
    @Published private(set) var pages: Set<UUID> = []
    func enter(_ id: UUID) { pages.insert(id) }
    func leave(_ id: UUID) { pages.remove(id) }
    /// 785 迷你播放条浅/深字信号：标记栈按进页顺序叠，栈顶（当前页）决定。
    /// 迷你条挂根部附件位、拿不到页面环境，原写死白字在音乐白页/播客奶油页
    /// 压浅玻璃看不见；白页标记 light=true 时翻深字，深页原白字。
    @Published private(set) var miniLight785 = false
    /// 785 栈顶是推入的深色详情页（专辑/歌手/书/电台/播客节目）：根层 tab 白底
    /// 判定要让位给它，如从音乐搜索白页推专辑详情，迷你条仍白字压取色底
    @Published private(set) var topDetail785 = false
    /// 795 栈顶详情所属归属（home=媒体库 tab / search:模式=搜索 tab 各归属 / tabN）：
    /// 让位只对详情自己那个 tab/归属生效。791 只限 tab0，搜索 tab 推深详情时
    /// 根层按搜索白底翻深字压深底；反之保活的搜索深详情也不能压过别的归属白页。
    @Published private(set) var topDetailOwner795: String? = nil
    /// 795 当前根层归属，RootView 按 tab+搜索模式同步（见 HarkPlayerApp.currentOwner795）
    private(set) var currentOwner795 = "home"
    func setCurrentOwner795(_ owner: String) { currentOwner795 = owner }
    private var lightMarks785: [(id: UUID, light: Bool, detail: Bool, owner: String)] = []
    func enterLight785(_ id: UUID, light: Bool, detail: Bool = false, owner: String? = nil) {
        lightMarks785.removeAll { $0.id == id }
        lightMarks785.append((id, light, detail, owner ?? currentOwner795))
        syncMiniLight785()
    }
    func leaveLight785(_ id: UUID) {
        lightMarks785.removeAll { $0.id == id }
        syncMiniLight785()
    }
    /// 791 歌手/专辑亮封面：栈顶详情标记原地翻浅，迷你条深字不压浅底（暗封面翻回白字）。
    /// 795 校验归属：只翻栈顶本身且属于当前归属的详情。迟到回调（已推入别的页/
    /// 已切 tab）直接丢弃，不翻错页；回该页时 artworkBackground 的 task 重跑会再报，自愈。
    func setDetailLight791(light: Bool) {
        guard let top = lightMarks785.last, top.detail, top.owner == currentOwner795 else { return }
        lightMarks785[lightMarks785.count - 1].light = light
        syncMiniLight785()
    }
    /// 同一页浅/深变了（音乐通道切播客/电台）原地更新，不改栈序
    func updateLight785(_ id: UUID, light: Bool) {
        guard let i = lightMarks785.firstIndex(where: { $0.id == id }) else { return }
        lightMarks785[i].light = light
        syncMiniLight785()
    }
    private func syncMiniLight785() {
        let v = lightMarks785.last?.light ?? false
        if miniLight785 != v { miniLight785 = v }
        let d = lightMarks785.last?.detail ?? false
        if topDetail785 != d { topDetail785 = d }
        let o = d ? lightMarks785.last?.owner : nil
        if topDetailOwner795 != o { topDetailOwner795 = o }
    }
    /// 1.23.399 当前停在电台通道：右下角搜索只搜电台，不显示音乐 / 其他内容
    @Published private(set) var radioOn = false
    func setRadio(_ v: Bool) { if radioOn != v { radioOn = v } }
    /// 1.23.407 当前停在播客通道：下方搜索只搜播客（收藏 / 全部订阅 / 单集），不显示音乐 / 其他内容
    @Published private(set) var podcastOn = false
    func setPodcast(_ v: Bool) { if podcastOn != v { podcastOn = v } }
    /// 1.23.409 当前停在有声书通道：下方搜索只搜有声书（书 / 章节），不显示音乐 / 其他内容
    @Published private(set) var audiobookOn = false
    func setAudiobook(_ v: Bool) { if audiobookOn != v { audiobookOn = v } }
    /// 1.23.408 电台主页 ⋯ 菜单开关：按钮在导航栏右上（MusicView 工具栏），面板画在电台主页里
    @Published var radioMenuOpen = false
    /// 672 整理电台编辑模式：底操作栏替换迷你播放条（根层附件位停用）
    @Published private(set) var hideMini672 = false
    func setHideMini672(_ v: Bool) { if hideMini672 != v { hideMini672 = v } }
    /// 593 离开媒体库 tab 时清频道标志（推子页 tab 不变、不触发；回媒体库 MusicView onAppear 重设）
    func clearChannels593() { setRadio(false); setPodcast(false); setAudiobook(false); radioMenuOpen = false }
}

/// 给音乐页面打标记，让标签栏的搜索知道现在在音乐里
struct MusicPageMark: ViewModifier {
    /// 785 当前页是否浅底（音乐白页/播客奶油）：迷你播放条据此翻深/白字
    var light785 = false
    /// 785 推入的深色详情页标记（根层白 tab 判定让位，见 MusicPresence.topDetail785）
    var detail785 = false
    @State private var id = UUID()
    @Environment(\.musicStackID) private var stack      // 1.23.252 补 播放页「前往」推到这个栈
    func body(content: Content) -> some View {
        content
            .onAppear {
                MusicPresence.shared.enter(id); MusicNav.enter(id, stack)
                // 795 归属：已知栈按栈定（home=媒体库 / search=音乐搜索），
                // 其余栈（播客/有声书搜索、前往弹窗等）按进页时当前根层归属记
                let owner795: String? = switch stack {
                case "home": "home"
                case "search": "search:music"
                default: nil
                }
                MusicPresence.shared.enterLight785(id, light: light785, detail: detail785, owner: owner795)
            }
            .onDisappear {
                MusicPresence.shared.leave(id); MusicNav.leave(id)
                MusicPresence.shared.leaveLight785(id)
            }
            .onChange(of: light785) { _, v in MusicPresence.shared.updateLight785(id, light: v) }
    }
}

/// 全局迷你播放条：iOS 26.1+ 放在标签栏上方的系统附件位，更早的系统浮在标签栏上方
struct MusicAccessory: ViewModifier {
    var active: Bool
    /// 785 当前页浅底（根层 tab/搜索归属 + MusicPresence 标记栈算出）：迷你条翻深字
    var light785 = false
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: active) {
                MusicAccessoryBar(light785: light785)
                    .dynamicTypeSize(.large)   // 822 迷你条字号锁定，条高不随系统大字号涨
            }
        } else {
            content.overlay(alignment: .bottom) {
                if active {
                    MiniPlayerBar(light785: light785) { MusicPresence.shared.showNowPlaying = true }
                        .dynamicTypeSize(.large)   // 822 同上
                        .padding(.horizontal, 12).padding(.bottom, 56)
                }
            }
        }
    }
}

/// 附件位：展开时整条，收起（和视频、搜索浮钮并排）时紧凑版
@available(iOS 26.1, *)
private struct MusicAccessoryBar: View {
    var light785 = false
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    var body: some View {
        MiniPlayerBar(embedded: true, compact: placement == .inline, light785: light785) { MusicPresence.shared.showNowPlaying = true }
    }
}

/// 中文转拼音的搜索键：「周杰伦」→「zhoujielun zjl」。没有汉字返回空。
enum PinyinKey {
    static func key(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }) else { return "" }
        let m = NSMutableString(string: s)
        CFStringTransform(m, nil, kCFStringTransformMandarinLatin, false)
        CFStringTransform(m, nil, kCFStringTransformStripDiacritics, false)
        let words = (m as String).lowercased().split(whereSeparator: { $0 == " " || $0 == "\u{2019}" || $0 == "'" })
        return words.joined(separator: " ")    // 1.23.85：保留音节边界「zhou jie lun」
    }
    /// 1.23.85：拼音只从音节开头匹配（「iu」不再命中「liu」），首字母至少 2 个字母才算
    static func match(_ key: String, _ q: String) -> Bool {
        let syl = key.split(separator: " ").map(String.init)
        guard !syl.isEmpty else { return false }
        let initials = String(syl.compactMap(\.first))
        if q.count >= 2 && initials.contains(q) { return true }
        for i in syl.indices {
            var rest = Substring(q)
            for sy in syl[i...] {
                if rest.isEmpty { break }
                if rest.hasPrefix(sy) { rest = rest.dropFirst(sy.count) }
                else if sy.hasPrefix(rest) { rest = ""; break }
                else { break }
            }
            if rest.isEmpty { return true }
        }
        return false
    }
}

// MARK: - 在线歌词 / 封面

enum MusicOnline {
    static var lyricsOn: Bool {
        get { UserDefaults.standard.object(forKey: "music.onlineLyrics") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "music.onlineLyrics") }
    }
    static var coversOn: Bool {
        get { UserDefaults.standard.object(forKey: "music.onlineCovers") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "music.onlineCovers") }
    }

    // MARK: 自定义接口（兼容 LrcApi 一类：GET 返回 LRC 文本 / 图片，或带歌词 / 图片地址的 JSON）

    static var customLyricsURL: String {
        get { UserDefaults.standard.string(forKey: "music.customLyricsURL") ?? "" }
        set { UserDefaults.standard.set(newValue.trimmed, forKey: "music.customLyricsURL") }
    }
    static var customCoverURL: String {
        get { UserDefaults.standard.string(forKey: "music.customCoverURL") ?? "" }
        set { UserDefaults.standard.set(newValue.trimmed, forKey: "music.customCoverURL") }
    }
    /// 放进 Authorization 请求头，可留空
    static var customAuth: String {
        get { UserDefaults.standard.string(forKey: "music.customAuth") ?? "" }
        set { UserDefaults.standard.set(newValue.trimmed, forKey: "music.customAuth") }
    }
    static var hasCustomCover: Bool { !customCoverURL.isEmpty }

    /// 地址里写了 {title} {artist} {album} {duration} 就替换；没写就在后面加 ?title=&artist=&album=
    static func fill(_ tpl: String, title: String, artist: String, album: String, duration: Double?) -> URL? {
        guard !tpl.isEmpty else { return nil }
        let dur = duration.map { String(Int($0.rounded())) } ?? ""
        if tpl.contains("{") {
            func enc(_ v: String) -> String { v.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }
            let u = tpl.replacingOccurrences(of: "{title}", with: enc(title))
                .replacingOccurrences(of: "{artist}", with: enc(artist))
                .replacingOccurrences(of: "{album}", with: enc(album))
                .replacingOccurrences(of: "{duration}", with: dur)
            return URL(string: u)
        }
        guard var c = URLComponents(string: tpl) else { return nil }
        var q = c.queryItems ?? []
        q.append(URLQueryItem(name: "title", value: title))
        q.append(URLQueryItem(name: "artist", value: artist))
        if !album.isEmpty { q.append(URLQueryItem(name: "album", value: album)) }
        if !dur.isEmpty { q.append(URLQueryItem(name: "duration", value: dur)) }
        c.queryItems = q
        return c.url
    }

    private static func fetch(_ u: URL, auth: Bool) async -> (Data, String)? {
        var r = URLRequest(url: u, timeoutInterval: 12)
        r.setValue("HarkPlayer/1.0", forHTTPHeaderField: "User-Agent")
        if auth, !customAuth.isEmpty { r.setValue(customAuth, forHTTPHeaderField: "Authorization") }
        guard let (d, resp) = try? await URLSession.shared.data(for: r),
              let h = resp as? HTTPURLResponse, h.statusCode == 200, !d.isEmpty else { return nil }
        return (d, (h.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased())
    }

    /// JSON 里按常见字段名找字符串（顶层、data 下、数组前几项）
    private static func find(_ o: Any, _ keys: [String]) -> String? {
        if let d = o as? [String: Any] {
            for k in keys { if let v = d[k] as? String, !v.trimmed.isEmpty { return v } }
            for k in ["data", "result", "results", "items"] { if let v = d[k], let s = find(v, keys) { return s } }
        } else if let a = o as? [Any] {
            for v in a.prefix(5) { if let s = find(v, keys) { return s } }
        }
        return nil
    }

    static func customLyrics(title: String, artist: String, album: String, duration: Double?) async -> String? {
        guard !title.isEmpty, let u = fill(customLyricsURL, title: title, artist: artist, album: album, duration: duration),
              let (d, type) = await fetch(u, auth: true) else { return nil }
        if type.contains("json") || d.first == UInt8(ascii: "{") || d.first == UInt8(ascii: "[") {
            guard let o = try? JSONSerialization.jsonObject(with: d) else { return nil }
            return find(o, ["syncedLyrics", "lrc", "lyrics", "lyric", "plainLyrics", "content"])
        }
        let t = Lyrics.decode(d)
        if t.trimmed.isEmpty || t.lowercased().contains("<html") { return nil }
        return t
    }

    /// 先自定义接口，再 LRCLIB
    static func lyrics(_ t: MusicTrack) async -> String? {
        if !customLyricsURL.isEmpty, let s = await customLyrics(title: t.title, artist: t.artist, album: t.album, duration: t.duration) { return s }
        // 1.23.224 自定义接口 →（韩文 Bugs）→ 网易云 → QQ → 酷狗 → LRCLIB（无中日韩文字时提到网易云前）→ Genius
        return await LyricSrc.auto(t) { await lrclib(t) }
    }

    /// 自定义封面接口：直接返回图片，或 JSON 里给图片地址
    static func customCover(album: String, artist: String) async -> Data? {
        guard !album.isEmpty, let u = fill(customCoverURL, title: album, artist: artist, album: album, duration: nil),
              let (d, _) = await fetch(u, auth: true) else { return nil }
        if UIImage(data: d) != nil { return d }
        guard let o = try? JSONSerialization.jsonObject(with: d),
              let str = find(o, ["url", "cover", "image", "img", "pic", "artworkUrl", "artwork"]), let iu = URL(string: str),
              let (img, _) = await fetch(iu, auth: false), UIImage(data: img) != nil else { return nil }
        return img
    }

    private static func json(_ u: URL) async -> Any? {
        var r = URLRequest(url: u, timeoutInterval: 12)
        r.setValue("HarkPlayer/1.0 (https://github.com/jaksonou0315-hub/HarkPlayer)", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }

    private static func url(_ base: String, _ q: [String: String]) -> URL? {
        var c = URLComponents(string: base)
        c?.queryItems = q.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c?.url
    }

    /// LRCLIB：先精确匹配（歌名 + 歌手 + 专辑 + 时长），再搜索并按时长挑（相差 3 秒内）。优先带时间轴的歌词。
    static func lrclib(_ t: MusicTrack) async -> String? {
        guard !t.title.isEmpty, !t.artist.isEmpty else { return nil }
        func pick(_ o: [String: Any]) -> String? {
            if let s = o["syncedLyrics"] as? String, !s.trimmed.isEmpty { return s }
            if let s = o["plainLyrics"] as? String, !s.trimmed.isEmpty { return s }
            return nil
        }
        var q = ["track_name": t.title, "artist_name": t.artist]
        if !t.album.isEmpty { q["album_name"] = t.album }
        if let d = t.duration, d > 0 { q["duration"] = String(Int(d.rounded())) }
        if let u = url("https://lrclib.net/api/get", q), let o = await json(u) as? [String: Any], let s = pick(o) { return s }
        guard let u = url("https://lrclib.net/api/search", ["track_name": t.title, "artist_name": t.artist]),
              let arr = await json(u) as? [[String: Any]] else { return nil }
        let ok = arr.filter { o in
            guard let d = t.duration, d > 0, let od = o["duration"] as? Double else { return true }
            return abs(od - d) <= 3
        }
        for o in ok.sorted(by: { ($0["syncedLyrics"] as? String != nil ? 0 : 1) < ($1["syncedLyrics"] as? String != nil ? 0 : 1) }) {
            if let s = pick(o) { return s }
        }
        return nil
    }

    /// 刮削页「手动搜索」用：LRCLIB 搜索的多条结果
    static func lrclibSearch(_ term: String, limit: Int) async -> [MusicLyricHit] {
        guard !term.trimmed.isEmpty, let u = url("https://lrclib.net/api/search", ["q": term]),
              let arr = await json(u) as? [[String: Any]] else { return [] }
        var out: [MusicLyricHit] = []
        for o in arr {
            let synced = (o["syncedLyrics"] as? String).flatMap { $0.trimmed.isEmpty ? nil : $0 }
            guard let text = synced ?? (o["plainLyrics"] as? String).flatMap({ $0.trimmed.isEmpty ? nil : $0 }) else { continue }
            out.append(MusicLyricHit(id: "lrclib-\(o["id"] as? Int ?? out.count)", title: o["trackName"] as? String ?? "",
                                     artist: o["artistName"] as? String ?? "", album: o["albumName"] as? String ?? "",
                                     duration: o["duration"] as? Double, text: text, synced: synced != nil, source: "LRCLIB"))
            if out.count >= limit { break }
        }
        return out
    }

    /// 自定义歌词接口只回一份歌词
    static func customLyricsHit(title: String, artist: String, album: String, duration: Double?) async -> MusicLyricHit? {
        guard !customLyricsURL.isEmpty,
              let t = await customLyrics(title: title, artist: artist, album: album, duration: duration), !t.trimmed.isEmpty else { return nil }
        return MusicLyricHit(id: "custom", title: title, artist: artist, album: "", duration: nil, text: t,
                             synced: t.contains("[0") || t.contains("[1"), source: "歌词 API 服务")
    }

    struct CoverHit: Identifiable, Hashable {
        var id: String { url.absoluteString }
        var url: URL
        var album: String
        var artist: String
    }

    /// iTunes Search 的专辑封面（600×600），先中国区再美区
    static func coverCandidates(album: String, artist: String) async -> [CoverHit] {
        let term = [artist, album].filter { !$0.isEmpty }.joined(separator: " ")
        guard !term.isEmpty else { return [] }
        var out: [CoverHit] = []
        for country in ["cn", "us"] {
            guard let u = url("https://itunes.apple.com/search", ["term": term, "entity": "album", "limit": "10", "country": country]),
                  let o = await json(u) as? [String: Any], let rs = o["results"] as? [[String: Any]] else { continue }
            for r in rs {
                guard let a = r["artworkUrl100"] as? String,
                      let big = URL(string: a.replacingOccurrences(of: "100x100bb", with: "600x600bb")),
                      !out.contains(where: { $0.url == big }) else { continue }
                out.append(CoverHit(url: big, album: r["collectionName"] as? String ?? "", artist: r["artistName"] as? String ?? ""))
            }
            if !out.isEmpty { break }
        }
        return out
    }

    private static func norm(_ s: String) -> String {
        s.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    /// 自动选：专辑名和歌手名都对得上才用，否则留给手动选
    static func autoCover(album: String, artist: String) async -> URL? {
        let a = norm(album), r = norm(artist)
        guard !a.isEmpty else { return nil }
        let hits = await coverCandidates(album: album, artist: artist)
        return hits.first { h in
            let ha = norm(h.album), hr = norm(h.artist)
            let albumOK = ha == a || (a.count >= 3 && (ha.hasPrefix(a) || a.hasPrefix(ha)))
            let artistOK = r.isEmpty || hr.contains(r) || r.contains(hr)
            return albumOK && artistOK
        }?.url
    }
}


// MARK: - 有声书 / 播客的收听进度（只存本机）
// 1.23.188：分开存。有声书（含网盘里旧的播客文件夹）→ Audiobooks/resume.json；在线播客 → Podcasts/resume.json。
// MusicResume.shared 是有声书的；传进来的是在线播客单集（id 以 pod: 开头）时自动转给 MusicResume.podcasts，播放器和播放页不用改。

@MainActor
final class MusicResume: ObservableObject {
    static let shared = MusicResume(file: AudiobookStore.dir.appendingPathComponent("resume.json"))
    static let podcasts = MusicResume(file: PodcastStore.dir.appendingPathComponent("resume.json"))
    struct Entry: Codable { var pos: Double; var dur: Double; var at: Date }
    private struct Saved: Codable {
        var items: [String: Entry]
        var last: [String: String]
        /// 875 清除墓碑（旧存档没有这个键，解码为 nil）
        var cleared: [String: Date]? = nil
    }
    /// 1.23.28：不用 @Published。播放中每 5 秒的定时保存不通知界面（否则书架、书页每 5 秒重绘，长按菜单会乱跳），
    /// 只有换集、标记已听完、清除位置这类变化才通知
    private(set) var items: [String: Entry] = [:]
    /// 专辑（书）→ 最近听的那一集
    private(set) var last: [String: String] = [:]
    /// 875 清除进度 / 标记未听的墓碑：id → 清除时间。单独存，不塞进 items——
    /// items 里有条目会被判「收听中」、at 会顶「最近收听」，墓碑不能污染这两处。
    /// 同步时带真实清除时间进 LWW，别台旧进度不会把已清的写回来（仿 Resume 的 ms=0 墓碑）。
    private(set) var cleared875: [String: Date] = [:]
    private var saveTask: Task<Void, Never>?
    private let file: URL

    private init(file: URL) {
        self.file = file
        Self.splitLegacy()
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            items = s.items; last = s.last; cleared875 = s.cleared ?? [:]
        }
    }

    /// 旧版本有声书和播客的进度在同一个 Music/resume.json：拆成两份（一次，旧文件留着）
    private static func splitLegacy() {
        let key = "channels.resume.split.v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        defer { UserDefaults.standard.set(true, forKey: key) }
        let old = ChannelDirs.music.appendingPathComponent("resume.json")
        guard let d = try? Data(contentsOf: old), let s = try? JSONDecoder().decode(Saved.self, from: d) else { return }
        let bookFile = AudiobookStore.dir.appendingPathComponent("resume.json"), podFile = PodcastStore.dir.appendingPathComponent("resume.json")
        let book = Saved(items: s.items.filter { !isPod($0.key) }, last: s.last.filter { !isPod($0.value) })
        let pod = Saved(items: s.items.filter { isPod($0.key) }, last: s.last.filter { isPod($0.value) })
        let enc = JSONEncoder()
        if !FileManager.default.fileExists(atPath: bookFile.path), let x = try? enc.encode(book) { try? x.write(to: bookFile, options: .atomic) }
        if !FileManager.default.fileExists(atPath: podFile.path), let x = try? enc.encode(pod) { try? x.write(to: podFile, options: .atomic) }
    }
    nonisolated static func isPod(_ id: String) -> Bool { id.hasPrefix("pod:") }
    /// 在线播客单集交给播客自己的进度
    private func route(_ id: String) -> MusicResume { self === Self.shared && Self.isPod(id) ? Self.podcasts : self }
    private func notify() {
        objectWillChange.send()
        if self !== Self.shared { Self.shared.objectWillChange.send() }      // 播放页 / 目录观察的是 shared
    }

    func finished(_ id: String) -> Bool {
        let r = route(id); if r !== self { return r.finished(id) }
        return items[id].map { $0.dur > 0 && $0.dur - $0.pos < 20 } ?? false
    }
    /// 续播位置：没听过或已听完返回 nil
    func position(_ id: String) -> Double? {
        let r = route(id); if r !== self { return r.position(id) }
        guard let e = items[id], e.pos > 5, !finished(id) else { return nil }
        return e.pos
    }
    func progress(_ id: String) -> Double? {
        let r = route(id); if r !== self { return r.progress(id) }
        return items[id].flatMap { $0.dur > 0 ? min(1, $0.pos / $0.dur) : nil }
    }

    func save(_ t: MusicTrack, pos: Double, dur: Double, quiet: Bool = false) {
        let r = route(t.id); if r !== self { r.save(t, pos: pos, dur: dur, quiet: quiet); return }
        guard pos.isFinite, pos >= 0 else { return }
        // 851 已标已听的不被播放中每 5 秒的续播保存覆盖回未听完：
        // 只有存到结尾（仍算已听完）才放行；真重听时 load() 的 touch 先把位置清零解除已听
        if finished(t.id), !(dur > 0 && dur - pos < 20) { return }
        let wasDone = finished(t.id)
        let newEntry = Entry(pos: pos, dur: dur.isFinite ? dur : 0, at: Date())
        // 换了一集、或者刚好听完 / 不再算听完：要让界面知道
        let visible = !quiet || last[t.albumKey] != t.id || items[t.id] == nil
            || wasDone != (newEntry.dur > 0 && newEntry.dur - newEntry.pos < 20)
        if visible { notify() }
        cleared875[t.id] = nil   // 875 又听了，清除墓碑作废
        items[t.id] = newEntry
        last[t.albumKey] = t.id
        persist()
    }
    /// 1.23.368：刚开始放这一章就记「最近收听」（只更新时间 / 最近一集，不动已存位置）。
    /// 以前只靠播放中每 5 秒的定时保存记时间：换书后听不到 5 秒、或还在加载就暂停 / 切去听歌，
    /// 新书没有记录，首页「继续收听」回退到上一本。已听完的章节重听时位置清零（本来就从头放）。
    func touch(_ t: MusicTrack) {
        let r = route(t.id); if r !== self { r.touch(t); return }
        notify()
        var e = items[t.id] ?? Entry(pos: 0, dur: t.duration ?? 0, at: Date())
        if e.dur > 0, e.dur - e.pos < 20 { e.pos = 0 }
        if e.dur <= 0, let d = t.duration { e.dur = d }
        e.at = Date()
        cleared875[t.id] = nil   // 875
        items[t.id] = e
        last[t.albumKey] = t.id
        persist()
    }
    func reset(_ ids: [String]) {
        let pods = self === Self.shared ? ids.filter(Self.isPod) : []
        if !pods.isEmpty { Self.podcasts.reset(pods) }
        let mine = ids.filter { !pods.contains($0) }
        guard !mine.isEmpty else { return }
        notify()
        let now875 = Date()
        for i in mine { items[i] = nil; cleared875[i] = now875 }   // 875 留墓碑，同步时别台旧进度不复活
        persist()
    }
    /// 书改名后，「最近听到哪一集」跟着换 key
    func moveBook(_ old: String, to new: String) {
        if let v = last.removeValue(forKey: old) { notify(); last[new] = v; persist() }
    }
    func lastPlayed(_ ids: [String]) -> Date? {
        if self === Self.shared, ids.contains(where: Self.isPod) {
            return [Self.podcasts.lastPlayed(ids.filter(Self.isPod)), ids.compactMap { items[$0]?.at }.max()].compactMap { $0 }.max()
        }
        return ids.compactMap { items[$0]?.at }.max()
    }
    func markDone(_ ts: [MusicTrack]) {
        let pods = self === Self.shared ? ts.filter { Self.isPod($0.id) } : []
        if !pods.isEmpty { Self.podcasts.markDone(pods) }
        let mine = ts.filter { !(self === Self.shared && Self.isPod($0.id)) }
        guard !mine.isEmpty else { return }
        notify()
        for t in mine {
            let d = max(1, t.duration ?? items[t.id]?.dur ?? 1)
            cleared875[t.id] = nil   // 875
            items[t.id] = Entry(pos: d, dur: d, at: Date())
        }
        persist()
    }

    /// 875 iCloud 同步合并结果写入：逐条 LWW（at 不比本地条目/墓碑新就跳过，
    /// 本机自己的条目回写也靠这条挡住，不空通知）。entry 为 nil = 别台清除了进度。
    /// albumKey 有值时顺带更新「最近一集」（只在不比现有最近一集旧时）。
    func applySync875(_ changes: [(id: String, entry: Entry?, at: Date, albumKey: String?)]) {
        var hit = false
        for c in changes {
            let localAt = max(items[c.id]?.at ?? .distantPast, cleared875[c.id] ?? .distantPast)
            guard c.at > localAt else { continue }
            if let e = c.entry {
                items[c.id] = e
                cleared875[c.id] = nil
                if let ak = c.albumKey {
                    let curAt = last[ak].flatMap { items[$0]?.at } ?? .distantPast
                    if e.at >= curAt { last[ak] = c.id }
                }
            } else {
                items[c.id] = nil
                cleared875[c.id] = c.at
                for (k, v) in last where v == c.id { last[k] = nil }
            }
            hit = true
        }
        if hit { notify(); persist() }
    }

    /// A7 歌换了位置（新 id）：续播位置和「最近一集」跟着换
    func remap(_ map: [String: String]) {
        guard !map.isEmpty else { return }
        var hit = false
        for (o, n) in map where o != n {
            if let e = items.removeValue(forKey: o) { if items[n] == nil { items[n] = e }; hit = true }
            if let c = cleared875.removeValue(forKey: o) { if cleared875[n] == nil { cleared875[n] = c }; hit = true }
        }
        for (k, v) in last { if let n = map[v] { last[k] = n; hit = true } }
        if hit { persist(); notify() }
    }

    /// A10 进后台：同步写盘（不等 1 秒防抖）
    func flushNow() {
        guard saveTask != nil else { return }
        saveTask?.cancel(); saveTask = nil
        if let d = try? JSONEncoder().encode(Saved(items: items, last: last, cleared: cleared875.isEmpty ? nil : cleared875)) { try? d.write(to: file, options: .atomic) }
    }

    private func persist() {
        saveTask?.cancel()
        let s = Saved(items: items, last: last, cleared: cleared875.isEmpty ? nil : cleared875)
        let url = file
        saveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Task.isCancelled { return }
            if let d = try? JSONEncoder().encode(s) { try? d.write(to: url, options: .atomic) }
        }
    }
}


struct MusicLyricHit: Identifiable, Hashable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: Double?
    var text: String
    var synced: Bool
    var source: String
    var lines: Int { text.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count }
}
