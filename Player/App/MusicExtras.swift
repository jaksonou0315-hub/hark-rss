import Foundation
import SwiftUI
import CryptoKit

// MARK: - 音乐第二期：收藏 / 最近播放 / 歌单（多设备同步）、歌词、离线缓存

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
    private struct Saved: Codable { var favorites: [String]; var recent: [String]; var playlists: [MusicPlaylist]; var updatedAt: Date; var plays: [String: Int]? = nil }

    private init() {
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            favorites = s.favorites; recent = s.recent; playlists = s.playlists; updatedAt = s.updatedAt; plays = s.plays ?? [:]
        }
    }

    private func changed(sync: Bool = true) {
        updatedAt = Date()
        let s = Saved(favorites: favorites, recent: recent, playlists: playlists, updatedAt: updatedAt, plays: plays)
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
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        if recent.count > 200 { recent.removeLast(recent.count - 200) }
        plays[id, default: 0] += 1
        changed()
    }
    func clearRecent() { recent = []; changed() }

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

    /// Tracks this device knows, in the list's order (a track on a drive not added here is skipped).
    func resolve(_ ids: [String]) -> [MusicTrack] {
        let lib = Dictionary(MusicStore.shared.tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { lib[$0] }
    }

    // MARK: sync (called by LibrarySync)

    func exportState(_ out: (String) -> String?) -> MusicUserState {
        MusicUserState(updatedAt: updatedAt, favorites: favorites.compactMap(out), recent: recent.compactMap(out),
                       playlists: playlists.map { var p = $0; p.tracks = p.tracks.compactMap(out); return p })
    }

    /// The newer side wins as a whole; entries that can't sync (Emby / Jellyfin, share links) stay on this device.
    func importState(_ r: MusicUserState, _ inKey: (String) -> String?, _ out: (String) -> String?) {
        guard r.updatedAt > updatedAt else { return }
        let localOnly = { (ids: [String]) in ids.filter { out($0) == nil } }
        favorites = r.favorites.compactMap(inKey) + localOnly(favorites)
        recent = Array((r.recent.compactMap(inKey) + localOnly(recent)).prefix(200))
        var lists = r.playlists.map { p -> MusicPlaylist in var p = p; p.tracks = p.tracks.compactMap(inKey); return p }
        for (i, p) in lists.enumerated() {
            if let mine = playlists.first(where: { $0.id == p.id }) { lists[i].tracks += localOnly(mine.tracks) }
        }
        playlists = lists
        updatedAt = r.updatedAt
        let s = Saved(favorites: favorites, recent: recent, playlists: playlists, updatedAt: updatedAt, plays: plays)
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
}

enum Lyrics {
    private static let tagRe = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[\.:](\d{1,3}))?\]"#)
    private static let offsetRe = try! NSRegularExpression(pattern: #"\[offset:\s*([+-]?\d+)\]"#, options: [.caseInsensitive])

    static func decode(_ d: Data) -> String {
        if let s = String(data: d, encoding: .utf8) { return s }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let s = String(data: d, encoding: gb) { return s }
        if let s = String(data: d, encoding: .utf16) { return s }
        return String(decoding: d, as: UTF8.self)
    }

    static func parse(_ text: String) -> [LyricLine] {
        var offset = 0.0
        if let m = offsetRe.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let r = Range(m.range(at: 1), in: text), let v = Double(text[r]) { offset = v / 1000 }
        var timed: [(Double, String)] = []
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
            let body = (line as NSString).substring(from: lastEnd).trimmed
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
                timed.append((max(0, n(1) * 60 + n(2) + frac - offset), body))
            }
        }
        if !timed.isEmpty {
            // 稳定排序：同一时间的原文在前、译文在后
            let sorted = timed.enumerated().sorted { $0.element.0 != $1.element.0 ? $0.element.0 < $1.element.0 : $0.offset < $1.offset }
                .map { $0.element }.filter { !$0.1.isEmpty }
            var out: [LyricLine] = []
            for (t, text) in sorted {
                if let last = out.last, let lt = last.time, abs(lt - t) < 0.01, last.translation == nil, last.text != text {
                    out[out.count - 1].translation = text
                } else {
                    out.append(LyricLine(id: out.count, time: t, text: text))
                }
            }
            return out
        }
        return plain.enumerated().map { LyricLine(id: $0.offset, time: nil, text: $0.element) }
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

    static let dir: URL = {
        let d = MusicStore.dir.appendingPathComponent("Offline", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var v = d
        var rv = URLResourceValues(); rv.isExcludedFromBackup = true
        try? v.setResourceValues(rv)
        return d
    }()

    private init() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.dir.path)) ?? []
        index = Dictionary(names.map { (($0 as NSString).deletingPathExtension, $0) }, uniquingKeysWith: { a, _ in a })
        cachedIds = []
        refreshIds()
    }

    /// md5(track id) → file name
    private var index: [String: String] = [:]

    func refreshIds() {
        let keys = Set(index.keys)
        cachedIds = Set(MusicStore.shared.tracks.map(\.id).filter { keys.contains(Hash.md5($0)) })
    }

    func localURL(_ t: MusicTrack) -> URL? {
        guard let n = index[Hash.md5(t.id)] else { return nil }
        let u = Self.dir.appendingPathComponent(n)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    func isCached(_ t: MusicTrack) -> Bool { index[Hash.md5(t.id)] != nil }

    func download(_ tracks: [MusicTrack]) {
        for t in tracks where !isCached(t) && !downloading.contains(t.id) {
            downloading.insert(t.id)
            queue.append(t)
        }
        guard !running else { return }
        running = true
        Task { await drain() }
    }

    private func drain() async {
        while !queue.isEmpty {
            let t = queue.removeFirst()
            defer { downloading.remove(t.id) }
            guard let s = SourceStore.shared.source(t.sourceId) else { continue }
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
                let name = Hash.md5(t.id) + "." + ext
                let dest = Self.dir.appendingPathComponent(name)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                index[Hash.md5(t.id)] = name
                cachedIds.insert(t.id)
            } catch {
                lastError = "「\(t.title)」缓存失败：\(error.localizedDescription)"
            }
            if s.kind == .pan115 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
        }
        running = false
    }

    func remove(_ t: MusicTrack) {
        guard let n = index.removeValue(forKey: Hash.md5(t.id)) else { return }
        try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(n))
        cachedIds.remove(t.id)
    }

    func removeAll() {
        for n in index.values { try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(n)) }
        index = [:]
        cachedIds = []
    }

    var totalBytes: Int64 {
        index.values.reduce(Int64(0)) { sum, n in
            let a = try? FileManager.default.attributesOfItem(atPath: Self.dir.appendingPathComponent(n).path)
            return sum + ((a?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }
}

/// 只告诉根视图「有没有在放音乐」，避免根视图跟着播放进度刷新
@MainActor
final class MusicPresence: ObservableObject {
    static let shared = MusicPresence()
    @Published private(set) var active = false
    @Published var showNowPlaying = false
    func sync(_ v: Bool) { if active != v { active = v } }
}

/// 全局迷你播放条：iOS 26.1+ 放在标签栏上方的系统附件位，更早的系统浮在标签栏上方
struct MusicAccessory: ViewModifier {
    var active: Bool
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: active) {
                MiniPlayerBar(embedded: true) { MusicPresence.shared.showNowPlaying = true }
            }
        } else {
            content.overlay(alignment: .bottom) {
                if active {
                    MiniPlayerBar { MusicPresence.shared.showNowPlaying = true }
                        .padding(.horizontal, 12).padding(.bottom, 56)
                }
            }
        }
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
        let full = words.joined()
        let initials = String(words.compactMap(\.first))
        return full + " " + initials
    }
}
