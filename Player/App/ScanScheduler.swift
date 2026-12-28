import Foundation
import SwiftUI
import UIKit

// MARK: - Errors

/// Non-2xx HTTP response. Message text matches the old AppError wording.
struct HTTPStatusError: LocalizedError {
    let code: Int
    let retryAfter: Int?      // seconds
    let message: String
    var errorDescription: String? { message }

    /// Retry-After is seconds or an HTTP date — never milliseconds.
    static func retryAfter(_ h: HTTPURLResponse) -> Int? {
        guard let v = h.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        if let s = Int(v) { return max(0, s) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let d = f.date(from: v) { return max(0, Int(d.timeIntervalSinceNow.rounded(.up))) }
        return nil
    }
}

enum ScanError: Error {
    case tooManyRequests(retryAfterSeconds: Int?)
    case forbidden, unauthorized, timeout, network, other

    static func classify(_ e: Error) -> ScanError {
        if let h = e as? HTTPStatusError {
            switch h.code {
            case 429, 503: return .tooManyRequests(retryAfterSeconds: h.retryAfter)
            case 401: return .unauthorized
            case 403: return .forbidden
            case 408, 504: return .timeout
            case 500...599: return .network
            default: return .other
            }
        }
        if let u = e as? URLError {
            switch u.code {
            case .timedOut: return .timeout
            case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
                 .dnsLookupFailed, .secureConnectionFailed, .resourceUnavailable, .dataNotAllowed, .internationalRoamingOff:
                return .network
            default: return .other
            }
        }
        let m = e.localizedDescription.lowercased()
        if m.contains("429") || m.contains("频繁") || m.contains("限流") || m.contains("too many") || m.contains("rate limit") || m.contains("稍后") {
            return .tooManyRequests(retryAfterSeconds: nil)
        }
        if m.contains("401") || m.contains("过期") || m.contains("失效") || m.contains("重新登录") || m.contains("unauthorized") { return .unauthorized }
        if m.contains("403") || m.contains("forbidden") || m.contains("无权") { return .forbidden }
        if m.contains("超时") || m.contains("timed out") { return .timeout }
        return .other
    }
}

// MARK: - Deadline

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock(); private var done = false
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

/// Runs `op`, but gives up with URLError(.timedOut) after `seconds` even if `op` ignores cancellation.
func withDeadline<T>(_ seconds: Double, _ op: @escaping () async throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
        let once = OnceFlag()
        let work = Task {
            do { let v = try await op(); if once.claim() { cont.resume(returning: v) } }
            catch { if once.claim() { cont.resume(throwing: error) } }
        }
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if once.claim() { work.cancel(); cont.resume(throwing: URLError(.timedOut)) }
        }
    }
}

// MARK: - Per-source gate (pacing + AIMD + backoff + suspension)

struct GateStats: Hashable {
    var requests = 0
    var throttled = 0
    var errors = 0
    var avgMs = 0
    var delayMs = 0
    var suspendedUntil: Date?
}

actor SourceGate {
    let maxRetries = 5
    private let minDelayMs: Int
    private let maxDelayMs = 15_000
    private var currentDelayMs: Int
    private var nextSlot = Date.distantPast
    private(set) var suspendedUntil = Date.distantPast
    private var requests = 0, throttled = 0, errors = 0
    private var totalMs = 0.0

    init(minDelayMs: Int) {
        self.minDelayMs = minDelayMs
        currentDelayMs = minDelayMs
    }

    /// Reserve the next request slot for this source, then wait for it.
    func waitTurn() async throws {
        let now = Date()
        let slot = max(now, nextSlot)
        nextSlot = slot.addingTimeInterval(Double(currentDelayMs) / 1000)
        let wait = slot.timeIntervalSince(now)
        if wait > 0.001 { try await Task.sleep(for: .milliseconds(Int(wait * 1000))) }
    }

    /// AIMD: speed back up slowly on success…
    func onSuccess(ms: Double) {
        requests += 1; totalMs += ms
        currentDelayMs = max(minDelayMs, Int(Double(currentDelayMs) * 0.9))
    }
    /// …and slow down hard when the server pushes back.
    func onThrottled() {
        requests += 1; throttled += 1
        currentDelayMs = min(maxDelayMs, max(currentDelayMs * 2, max(minDelayMs, 250)))
    }
    func onError() { requests += 1; errors += 1 }

    /// Exponential backoff with jitter (raw/2 … raw).
    func backoffMs(retry: Int) -> Int {
        let base = Double(max(minDelayMs, 1000))
        let raw = min(maxDelayMs, Int(base * pow(1.6, Double(retry))))
        return Int.random(in: max(1, raw / 2)...max(1, raw))
    }

    func suspend(for seconds: TimeInterval) { suspendedUntil = Date().addingTimeInterval(seconds) }
    var isSuspended: Bool { Date() < suspendedUntil }

    func stats() -> GateStats {
        GateStats(requests: requests, throttled: throttled, errors: errors,
                  avgMs: requests > 0 ? Int(totalMs / Double(max(1, requests - throttled - errors))) : 0,
                  delayMs: currentDelayMs, suspendedUntil: isSuspended ? suspendedUntil : nil)
    }
}

// MARK: - App activity (pause metadata work in background instead of dropping it)

@MainActor
final class AppActivity {
    static let shared = AppActivity()
    private(set) var active = true
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private init() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppActivity.shared.active = false }
        }
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppActivity.shared.resume() }
        }
    }
    private func resume() {
        active = true
        let w = waiters; waiters = []
        w.forEach { $0.resume() }
    }
    func waitUntilActive() async {
        if active { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

// MARK: - Directory snapshots

struct DirSnap: Codable {
    var dir: RemoteFile?          // nil = drive root
    var children: [RemoteFile]    // dirs, videos, subtitles only
    var sig: String
    var verifiedAt: Date
    var changedAt: Date
    var forbidden = false
}

@MainActor
final class SnapshotDB {
    let sourceId: UUID
    private(set) var dirs: [String: DirSnap] = [:]
    private var dirty = false

    nonisolated private static let folder: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("scan", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private var url: URL { Self.folder.appendingPathComponent("\(sourceId.uuidString).json") }

    init(sourceId: UUID) {
        self.sourceId = sourceId
        if let v = Self.read(sourceId) { dirs = v }
    }
    init(sourceId: UUID, dirs: [String: DirSnap]) { self.sourceId = sourceId; self.dirs = dirs }
    /// V18 读盘 + 解码（几十 MB 的快照）可以在后台线程做
    nonisolated static func read(_ id: UUID) -> [String: DirSnap]? {
        let u = folder.appendingPathComponent("\(id.uuidString).json")
        guard let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode([String: DirSnap].self, from: d)
    }

    static func key(_ dir: RemoteFile?) -> String { dir?.id ?? "__root__" }
    subscript(_ key: String) -> DirSnap? { dirs[key] }

    /// Adaptive TTL: recently changed dirs are rechecked within hours, dormant ones about weekly.
    func isDue(_ key: String, now: Date = Date()) -> Bool {
        guard let s = dirs[key] else { return true }
        let sinceChange = now.timeIntervalSince(s.changedAt)
        var ttl = min(7 * 86_400, max(3_600, sinceChange / 4))
        if !s.children.contains(where: { $0.isDir }) { ttl = min(7 * 86_400, ttl * 2) }   // leaf folders change rarely
        return now.timeIntervalSince(s.verifiedAt) > ttl
    }

    /// Store a fresh listing; dirs that vanished are deleted together with all their descendants.
    @discardableResult
    func store(_ dir: RemoteFile?, listing: [RemoteFile], now: Date = Date()) -> Bool {
        let key = Self.key(dir)
        let vbases = LocalArt.videoBases(listing)
        let metaFolder = dir?.name.lowercased() == "metadata"     // Emby/Jellyfin episode thumbs: keep its images
        let kept = listing.filter { $0.isDir || $0.isVideo || $0.isSubtitle || LocalArt.isLocalMeta($0, videoBases: vbases)
            || (metaFolder && LocalArt.isImage($0)) }
        let sig = Self.signature(kept)
        let old = dirs[key]
        if let old {
            let newIds = Set(kept.filter(\.isDir).map(\.id))
            for gone in old.children where gone.isDir && !newIds.contains(gone.id) { cascadeDelete(gone.id) }
        }
        let changed = old?.sig != sig
        dirs[key] = DirSnap(dir: dir, children: kept, sig: sig, verifiedAt: now, changedAt: changed ? now : (old?.changedAt ?? now))
        dirty = true
        return changed
    }

    func markForbidden(_ dir: RemoteFile?) {
        let key = Self.key(dir)
        var s = dirs[key] ?? DirSnap(dir: dir, children: [], sig: "", verifiedAt: Date(), changedAt: Date())
        s.forbidden = true
        s.verifiedAt = Date()
        dirs[key] = s
        dirty = true
    }

    func cascadeDelete(_ key: String) {
        var stack = [key]
        var seen = Set<String>()
        while let k = stack.popLast() {
            guard seen.insert(k).inserted, let s = dirs.removeValue(forKey: k) else { continue }
            stack += s.children.filter(\.isDir).map(\.id)
        }
        dirty = true
    }

    private static let ioQueue = DispatchQueue(label: "scan.snapshot.save", qos: .utility)
    /// Encode + write off the main thread; writes stay in order on one serial queue.
    func flush() {
        guard dirty else { return }
        dirty = false
        let copy = dirs, u = url
        Self.ioQueue.async {
            if let d = try? JSONEncoder().encode(copy) { try? d.write(to: u, options: .atomic) }
        }
    }

    private var lastFlush = Date.distantPast
    func flushIfStale() {
        guard Date().timeIntervalSince(lastFlush) > 20 else { return }
        lastFlush = Date()
        flush()
    }

    /// 多设备同步: listings another device made of this drive (kept where this device has its own).
    func adopt(_ v: [String: DirSnap]) {
        guard !v.isEmpty else { return }
        for (k, s) in v where dirs[k] == nil { dirs[k] = s }
        dirty = true
        flush()
    }

    func purge() {
        dirs = [:]; dirty = false
        try? FileManager.default.removeItem(at: url)
    }

    /// Stable across launches (FNV-1a 64) — Hasher is seeded per process.
    private static func signature(_ files: [RemoteFile]) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for f in files.sorted(by: { $0.id < $1.id }) {
            for b in "\(f.id)|\(f.name)|\(f.size)|\(f.isDir ? 1 : 0)\n".utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        }
        return String(h, radix: 16)
    }
}

// MARK: - Scan rules

enum ScanRules {
    static let maxDepth = 8
    private static let skipNames: Set<String> = [
        "sample", "samples", "extras", "featurettes", "缩略图", "thumbnails", "thumbs", "lost+found",
        "system volume information", "aacs", "certificate", "recycle", "recycler", "回收站", "trash",
    ]
    static func skipDir(_ name: String) -> Bool {
        let l = name.lowercased()
        if l.hasPrefix(".") || l.hasPrefix("@") || l.hasPrefix("#") || l.hasPrefix("$") { return true }   // @eaDir #recycle $RECYCLE.BIN .Trash-1000
        return skipNames.contains(l)
    }
    static func skipFile(_ f: RemoteFile) -> Bool {
        let l = f.name.lowercased()
        return l.hasPrefix("._") || l.hasPrefix(".") || l.contains("sample")
    }
    static func isDiscDir(_ name: String) -> Bool { ["bdmv", "video_ts"].contains(name.lowercased()) }
}

// MARK: - Jobs

enum ScanTaskType: Int { case backgroundDelta = 1, userTriggered = 10 }

private struct ScanJob {
    var key: String
    var dir: RemoteFile?
    var depth: Int
    var type: ScanTaskType
    var retry = 0
    var notBefore = Date.distantPast
    var reauthed = false
    var discLevel = 0          // 1 = inside BDMV (only STREAM followed), 2 = STREAM / VIDEO_TS
    var seq = 0
}

struct ScanFound {
    var source: MediaSource
    var folder: LibraryFolder
    var file: RemoteFile
    var parents: [String]
    var subs: [RemoteFile]
    var titleOverride: String? = nil
}

struct ScanOutcome {
    var found: [ScanFound] = []
    var errors: [String] = []
    var failedFolders = Set<String>()
    var listed = 0
    var skipped = 0
}

// MARK: - 924 影视扫描范围隔离
// 用户：影视区不包含其他分类的同步，同步数据不在影视里显示，在各自页面显示。
// 以前只有已登记进音乐/阅读库的文件夹（MusicDirs/ReadDirs 按 id）才跳过；
// 还没登记/迁移的「漫画」「小说」「音乐」等文件夹（尤其整盘 root 扫描时）
// 会被影视爬完整个子树（截图已读 17 还剩 1010、找到 0 个视频）。
enum ScanScope924 {
    /// 这个文件夹属于音乐/阅读等其他分类，影视扫描不进、不出片。
    /// 手动类型优先：胶囊设成影视类型或 FolderRules 影视规则的照扫；
    /// 设成音频/阅读的跳过。没手动设的按名字判（923 同口径），
    /// 名字带影视词（小说改编电视剧/音乐电影等）不误伤。
    nonisolated static func isNonVideo(_ sid: UUID, _ dir: RemoteFile) -> Bool {
        if dir.meta["root"] == "1" { return false }   // 整盘根照爬，子文件夹逐个过滤
        // 926 手动类型存名字路径（/漫画），dir.path 在 123 等网盘是数字 id 对不上，
        // 原只查 dir.path：手动设影视扫描不认、手动设阅读也漏。名字路径+dir.path 双键查，
        // 且手动影视优先于已登记（改回影视后残留登记不挡扫描）。
        if FolderFavorites.manualVideoMark926(sid, dir.id) { return false }   // 926 显式影视标记最高优先
        let paths = ["/" + dir.name, dir.path].filter { !$0.isEmpty }
        for path in paths {
            if FolderKindStore.effectiveKind924(sourceID: sid.uuidString, path: path).library == .video { return false }
            if FolderRules.effective(sid, path)?.type != nil { return false }
        }
        if MusicDirs.contains(sid, dir.id) || ReadDirs.covers(sid, dir) { return true }
        for path in paths {
            let manual = FolderKindStore.effectiveKind924(sourceID: sid.uuidString, path: path)
            if manual.library == .audio || manual.library == .reading { return true }
        }
        return isNonVideoName924(dir.name)
    }
    /// 924 只按文件夹名判其他分类（影视词守卫同上），给已入库条目的路径过滤用
    nonisolated static func isNonVideoName924(_ name: String) -> Bool {
        let n = name.lowercased()
        if FolderFavorites.filmGuard926(name) { return false }   // 926 与 923 同守卫（含演唱会）
        return FolderFavorites.musicKind(name) != nil || FolderFavorites.readKind923(name) != nil
    }
}

// MARK: - Scan center

@MainActor
final class ScanCenter: ObservableObject {
    // 1.23.202 V8：newOnly / snapshotOnly 不再是全局开关，随每次 collect / CrawlRun 传参（并发的单文件夹重扫不再互相串）
    static let shared = ScanCenter()
    @Published private(set) var stats: [UUID: GateStats] = [:]
    private var gates: [UUID: SourceGate] = [:]
    private var gateMs: [UUID: Int] = [:]
    private var dbs: [UUID: SnapshotDB] = [:]
    private var cancelled = Set<UUID>()

    func gate(_ s: MediaSource) -> SourceGate {
        // 115 低频扫描: 1 s between requests to avoid 115's risk control (setting scan.low115, default on).
        let low115 = s.kind == .pan115 && (UserDefaults.standard.object(forKey: "scan.low115") as? Bool ?? true)
        let ms: Int
        if low115 { ms = 1000 } else {
        switch s.kind {
        case .local, .smb, .emby, .jellyfin: ms = 0
        case .webdav, .cd2: ms = 150
        case .guangya: ms = 150
        default: ms = 300        // cloud drives: be gentle by default
        }
        }
        // Per-source QPS limit (编辑文件源 › 高级 › QPS 限制) overrides the defaults.
        var delay = ms
        if let q = Double(s.extra["qps"] ?? ""), q > 0 { delay = Int(1000 / q) }
        if let g = gates[s.id], gateMs[s.id] == delay { return g }
        let g = SourceGate(minDelayMs: delay)
        gates[s.id] = g
        gateMs[s.id] = delay
        return g
    }
    /// V18 扫描开始前在后台把快照读进来，之后 db() 直接命中，不在主线程解码
    func warmDBs(_ ids: [UUID]) async {
        for id in Set(ids) where dbs[id] == nil {
            let v = await Task.detached(priority: .utility) { SnapshotDB.read(id) }.value
            if dbs[id] == nil { dbs[id] = SnapshotDB(sourceId: id, dirs: v ?? [:]) }
        }
    }
    func db(_ id: UUID) -> SnapshotDB {
        if let d = dbs[id] { return d }
        let d = SnapshotDB(sourceId: id)
        dbs[id] = d
        return d
    }
    private func workers(_ s: MediaSource) -> Int {
        switch s.kind {
        case .local, .smb: return 3
        case .guangya: return 3
        default: return 2
        }
    }

    /// Source deleted: stop its queued jobs and drop its snapshots.
    func cancel(_ id: UUID) {
        cancelled.insert(id)
        db(id).purge()
        dbs[id] = nil
        gates[id] = nil
        stats[id] = nil
    }

    func refreshStats() async {
        for (id, g) in gates { stats[id] = await g.stats() }
    }

    /// One user-facing listing (FolderView): paced through the same gate, refreshes this dir's snapshot.
    func browse(_ s: MediaSource, _ dir: RemoteFile?) async throws -> [RemoteFile] {
        let g = gate(s)
        let provider = SourceStore.shared.provider(for: s)
        var attempt = 0
        while true {
            try await g.waitTurn()
            let t0 = Date()
            do {
                let list = try await provider.list(dir)
                await g.onSuccess(ms: Date().timeIntervalSince(t0) * 1000)
                if !s.kind.isMediaServer { db(s.id).store(dir, listing: list); db(s.id).flush() }
                return list
            } catch {
                if error is CancellationError { throw error }
                let kind = ScanError.classify(error)
                switch kind {
                case .tooManyRequests(let secs) where attempt < 2:
                    await g.onThrottled()
                    var ms = await g.backoffMs(retry: attempt)
                    if let secs { ms = min(secs, 20) * 1000 }
                    try await Task.sleep(for: .milliseconds(ms))
                case .timeout where attempt < 2, .network where attempt < 2:
                    await g.onError()
                    try await Task.sleep(for: .milliseconds(await g.backoffMs(retry: attempt)))
                default:
                    await g.onError()
                    throw error
                }
                attempt += 1
            }
        }
    }

    // MARK: crawl

    /// Crawl every library folder and return the videos found.
    /// force = list every dir now; otherwise only dirs whose snapshot is missing or past its adaptive TTL.
    func collect(_ folders: [LibraryFolder], force: Bool, resume: Bool = false, newOnly: Bool = false, snapshotOnly: Set<UUID> = [], counts: @escaping (Int, Int, Int) -> Void = { _, _, _ in },
                 progress: @escaping (String) -> Void) async -> ScanOutcome {
        var out = ScanOutcome()
        await warmDBs(folders.map(\.sourceId))
        let bySource = Dictionary(grouping: folders, by: \.sourceId)
        for (sid, fs) in bySource {
            // V3 源没读出来（启动还没恢复 / 读取失败）：记为失败文件夹，保留旧条目，绝不当成「空」删光
            guard let src = SourceStore.shared.source(sid) else {
                out.failedFolders.formUnion(fs.map(\.id.uuidString))
                continue
            }
            cancelled.remove(sid)
            if src.kind.isMediaServer {
                await collectServer(src, fs, into: &out, progress: progress)
                continue
            }
            let run = CrawlRun(center: self, source: src, db: db(sid), gate: gate(src), force: force,
                               newOnly: newOnly, snapOnly: snapshotOnly.contains(sid), progress: progress)
            run.resumeWindow = resume ? 900 : 0
            let base = out.found.count
            let listedBase = out.listed + out.skipped
            run.counts = { found, left, read in counts(base + found, left, listedBase + read) }
            for f in fs where f.dir.isDir && !ScanScope924.isNonVideo(sid, f.dir) {     // 924 其他分类文件夹不进影视扫描队列
                run.enqueue(dir: f.dir.meta["root"] == "1" ? nil : f.dir, depth: 0, type: .userTriggered)
            }
            await run.run()
            out.errors += run.errors
            out.listed += run.listed
            out.skipped += run.skipped
            db(sid).flush()
            for f in fs {
                if !f.dir.isDir {
                    var t = f.dir; t.meta["folder"] = f.id.uuidString
                    out.found.append(ScanFound(source: src, folder: f, file: t, parents: [], subs: []))
                    continue
                }
                let rootKey = f.dir.meta["root"] == "1" ? "__root__" : f.dir.id
                if db(sid)[rootKey] == nil { out.failedFolders.insert(f.id.uuidString) }
                let dirs = db(sid).dirs, lang = AppSettings.shared.preferredSubLang
                let parents = f.dir.meta["root"] == "1" ? [] : [f.dir.name]
                let part = await Task.detached(priority: .userInitiated) { () -> [ScanFound] in
                    var r: [ScanFound] = []
                    Self.assemble(src, f, dirs, lang: lang, rootKey: rootKey, rootParents: parents, into: &r)
                    return r
                }.value
                out.found += part
            }
        }
        await refreshStats()
        return out
    }

    /// What the snapshots hold right now (no network) — used to show videos while a crawl is still running.
    /// Walk the snapshot trees off the main thread (it used to run on main every 3 s while scanning: high CPU / 卡).
    func snapshotFound(_ folders: [LibraryFolder]) async -> [ScanFound] {
        var jobs: [(MediaSource, LibraryFolder, [String: DirSnap])] = []
        var dbs: [UUID: [String: DirSnap]] = [:]
        for f in folders {
            guard let src = SourceStore.shared.source(f.sourceId), !src.kind.isMediaServer else { continue }
            if dbs[src.id] == nil { dbs[src.id] = db(src.id).dirs }     // copy-on-write, no real copy
            jobs.append((src, f, dbs[src.id]!))
        }
        let lang = AppSettings.shared.preferredSubLang
        return await Task.detached(priority: .utility) { Self.assembleAll(jobs, lang: lang) }.value
    }

    nonisolated private static func assembleAll(_ jobs: [(MediaSource, LibraryFolder, [String: DirSnap])], lang: String) -> [ScanFound] {
        var found: [ScanFound] = []
        for (src, f, dirs) in jobs {
            if !f.dir.isDir {
                var t = f.dir; t.meta["folder"] = f.id.uuidString
                found.append(ScanFound(source: src, folder: f, file: t, parents: [], subs: []))
                continue
            }
            let rootKey = f.dir.meta["root"] == "1" ? "__root__" : f.dir.id
            assemble(src, f, dirs, lang: lang, rootKey: rootKey, rootParents: f.dir.meta["root"] == "1" ? [] : [f.dir.name], into: &found)
        }
        return found
    }

    func isCancelled(_ id: UUID) -> Bool { cancelled.contains(id) || SourceStore.shared.source(id) == nil }

    /// Walk the snapshot tree (no network) and turn it into found videos.
    nonisolated private static func assemble(_ src: MediaSource, _ folder: LibraryFolder, _ db: [String: DirSnap], lang: String,
                                             rootKey: String, rootParents: [String], into found: inout [ScanFound]) {
        if ScanScope924.isNonVideo(src.id, folder.dir) { return }     // 924 其他分类文件夹不出影片（已扫进去的不在影视库显示）
        var stack: [(String, [String], Int, [[RemoteFile]])] = [(rootKey, rootParents, 0, [])]
        var seen = Set<String>()
        while let top = stack.popLast() { autoreleasepool {
            let (key, parents, depth, anc) = top
            guard seen.insert(key).inserted, let snap = db[key], !snap.forbidden || !snap.children.isEmpty else { return }
            let kids = snap.children
            var side: SubtitleService.Sidecars?
            var prep: LocalArt.Prep?, metaDir: [RemoteFile] = []
            // Blu-ray / DVD folder = one movie: largest stream file, titled by this folder.
            if let disc = kids.first(where: { $0.isDir && ScanRules.isDiscDir($0.name) }),
               let best = discMain(db, disc) {
                var t = best; t.meta["folder"] = folder.id.uuidString; t.meta["disc"] = "1"
                found.append(ScanFound(source: src, folder: folder, file: t, parents: parents, subs: [],
                                       titleOverride: parents.first ?? snap.dir?.name ?? src.name))
            }
            for f in kids {
                if f.isDir {
                    if depth < ScanRules.maxDepth, !ScanRules.skipDir(f.name), !ScanRules.isDiscDir(f.name), !ScanScope924.isNonVideo(src.id, f) {   // 924
                        stack.append((f.id, [f.name] + parents, depth + 1, Array(([kids] + anc).prefix(2))))
                    }
                } else if f.isVideo, !ScanRules.skipFile(f) {
                    var t = f; t.meta["folder"] = folder.id.uuidString
                    // metadata/ sub-folder (Emby/Jellyfin keep episode thumbs there)
                    if prep == nil {
                        prep = LocalArt.prepare(dirs: [kids] + anc)
                        metaDir = kids.first { $0.isDir && $0.name.lowercased() == "metadata" }.flatMap { db[$0.id]?.children } ?? []
                    }
                    LocalArt.tag(&t, prep: prep!, metadata: metaDir)
                    if side == nil { side = SubtitleService.Sidecars(kids, lang: lang) }
                    found.append(ScanFound(source: src, folder: folder, file: t, parents: parents,
                                           subs: side!.for(f)))
                }
            }
        } }
    }

    nonisolated private static func discMain(_ db: [String: DirSnap], _ disc: RemoteFile) -> RemoteFile? {
        guard let s = db[disc.id] else { return nil }
        var pool = s.children.filter { !$0.isDir && $0.isVideo }
        if let stream = s.children.first(where: { $0.isDir && $0.name.lowercased() == "stream" }), let ss = db[stream.id] {
            pool += ss.children.filter { !$0.isDir && $0.isVideo }
        }
        return pool.max { $0.size < $1.size }
    }

    /// Emby / Jellyfin: read the server's own library (flat), never crawl folders.
    private func collectServer(_ src: MediaSource, _ fs: [LibraryFolder], into out: inout ScanOutcome, progress: (String) -> Void) async {
        guard let p = SourceStore.shared.provider(for: src) as? EmbyProvider else { return }
        for f in fs {
            if !f.dir.isDir {
                var t = f.dir; t.meta["folder"] = f.id.uuidString
                out.found.append(ScanFound(source: src, folder: f, file: t, parents: [], subs: []))
                continue
            }
            progress("正在读取 \(src.name) 媒体库…")
            do {
                let items = try await p.allMedia(under: f.dir.meta["root"] == "1" ? nil : f.dir)
                for var it in items {
                    it.meta["folder"] = f.id.uuidString
                    out.found.append(ScanFound(source: src, folder: f, file: it, parents: [], subs: []))
                }
            } catch {
                out.errors.append("\(f.dir.name)：\(error.localizedDescription)")
                out.failedFolders.insert(f.id.uuidString)
            }
        }
    }
}

/// Lets other files start a one-folder crawl without exposing CrawlRun.
enum CrawlRunHandle {
    @MainActor static func make(center: ScanCenter, source: MediaSource, db: SnapshotDB, gate: SourceGate, force: Bool = false,
                                newOnly: Bool = false, progress: @escaping (String) -> Void) -> (RemoteFile?) async -> [String] {
        { dir in
            let run = CrawlRun(center: center, source: source, db: db, gate: gate, force: force, newOnly: newOnly, snapOnly: false, progress: progress)
            run.enqueue(dir: dir, depth: 0, type: .userTriggered)
            await run.run()
            return run.errors   // 933 单文件夹重扫失败要明说，原先错误被丢弃、调用方一律报完成
        }
    }
}

/// One source's crawl: deduped priority queue with notBefore delays; workers never sleep while holding a slot.
@MainActor
private final class CrawlRun {
    let center: ScanCenter
    let source: MediaSource
    let db: SnapshotDB
    let gate: SourceGate
    let force: Bool
    /// Seconds within which a dir listed by an interrupted full rescan is trusted (0 = list everything).
    var resumeWindow: TimeInterval = 0
    let progress: (String) -> Void
    private var pending: [String: ScanJob] = [:]
    private var inFlight = Set<String>()
    private var visited = Set<String>()
    private var seq = 0
    var errors: [String] = []
    var listed = 0
    var skipped = 0
    var videos = 0
    var counts: (Int, Int, Int) -> Void = { _, _, _ in }

    init(center: ScanCenter, source: MediaSource, db: SnapshotDB, gate: SourceGate, force: Bool,
         newOnly: Bool = false, snapOnly: Bool = false, progress: @escaping (String) -> Void) {
        self.center = center; self.source = source; self.db = db; self.gate = gate; self.force = force; self.progress = progress
        self.newOnly = newOnly
        self.snapOnly = snapOnly
    }
    let newOnly: Bool
    let snapOnly: Bool

    func enqueue(dir: RemoteFile?, depth: Int, type: ScanTaskType, retry: Int = 0, delayMs: Int = 0, reauthed: Bool = false, discLevel: Int = 0) {
        let key = SnapshotDB.key(dir)
        if retry == 0 && visited.contains(key) { return }
        if inFlight.contains(key) && retry == 0 { return }
        let notBefore = delayMs > 0 ? Date().addingTimeInterval(Double(delayMs) / 1000) : Date.distantPast
        if var existing = pending[key] {
            if type.rawValue > existing.type.rawValue { existing.type = type }   // keep the higher priority
            existing.notBefore = min(existing.notBefore, notBefore)
            pending[key] = existing
            return
        }
        seq += 1
        pending[key] = ScanJob(key: key, dir: dir, depth: depth, type: type, retry: retry, notBefore: notBefore,
                               reauthed: reauthed, discLevel: discLevel, seq: seq)
    }

    private func nextReady() -> ScanJob? {
        let now = Date()
        guard let job = pending.values.filter({ $0.notBefore <= now })
            .max(by: { ($0.type.rawValue, -$0.seq) < ($1.type.rawValue, -$1.seq) }) else { return nil }
        pending[job.key] = nil
        return job
    }

    func run() async {
        // 115：严格串行（1.23.65）
        let n = source.kind == .pan115 ? 1 : [.local, .smb, .guangya].contains(source.kind) ? 3 : 2
        await withTaskGroup(of: Void.self) { g in
            for _ in 0..<n { g.addTask { await self.worker() } }
        }
    }

    private func worker() async {
        while !Task.isCancelled {
            if center.isCancelled(source.id) { pending.removeAll(); return }
            if let job = nextReady() {
                inFlight.insert(job.key)
                await process(job)
                inFlight.remove(job.key)
                continue
            }
            if pending.isEmpty && inFlight.isEmpty { return }
            // nothing ready: wait for the earliest delayed job (or for an in-flight one to add work)
            let earliest = pending.values.map(\.notBefore).min() ?? Date().addingTimeInterval(0.2)
            let wait = min(max(earliest.timeIntervalSinceNow, 0.05), 0.5)
            try? await Task.sleep(for: .milliseconds(Int(wait * 1000)))
        }
    }

    private func process(_ job: ScanJob) async {
        let key = job.key
        if await gate.isSuspended {
            errors.append("\(source.name)：已暂停扫描（认证失败），30 分钟后再试")
            pending.removeAll()
            return
        }
        // force = relist anything not verified in the last 15 min, so an interrupted full rescan resumes where it stopped
        // (only when the previous full rescan was cut short; a normal 重新扫描 lists every folder so new files always show)
        if snapOnly {
            visited.insert(key)
            if let snap = db[key] { skipped += 1; expand(job, snap.children) }
            return
        }
        let recent = resumeWindow > 0 && (db[key].map { Date().timeIntervalSince($0.verifiedAt) < resumeWindow } ?? false)
        let mustList = job.retry > 0 || (force ? !recent
            : newOnly ? newOnlyMustList(job, key)
            : db.isDue(key))
        if !mustList, let snap = db[key] {
            visited.insert(key)
            skipped += 1
            expand(job, snap.children)
            return
        }
        // the phone is hot: hold the crawl until it cools (scanning is never worth a thermal throttle)
        while ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue, !Task.isCancelled {
            progress("手机温度偏高，扫描暂停中…")
            try? await Task.sleep(for: .seconds(10))
        }
        progress("正在扫描（已读 \(listed) 个文件夹，剩 \(pending.count + inFlight.count)）\(job.dir?.name ?? source.name)")
        let provider = SourceStore.shared.provider(for: source)
        do {
            try await gate.waitTurn()
            let t0 = Date()
            // hard deadline: a listing that never returns (stalled socket after the app was suspended, endless paging)
            // used to park a worker forever, and with every worker parked the crawl froze with folders still waiting
            let dir = job.dir
            let cloudPaged = [.guangya, .quark, .aliyun, .baidu, .pan115].contains(source.kind)
            let list = try await withDeadline(cloudPaged ? 180 : 90) { try await provider.list(dir) }
            await gate.onSuccess(ms: Date().timeIntervalSince(t0) * 1000)
            listed += 1
            visited.insert(key)
            db.store(job.dir, listing: list)
            db.flushIfStale()      // survive the app being suspended / killed mid-scan (re-encoding the whole tree is costly: at most every 20 s)
            expand(job, db[key]?.children ?? [])
        } catch {
            if error is CancellationError { return }
            let name = job.dir?.name ?? source.name
            func giveUp(_ msg: String) {
                errors.append(msg)
                visited.insert(key)
                if let snap = db[key] { expand(job, snap.children) }   // keep last known contents
            }
            func retry(_ ms: Int, reauthed: Bool = false) {
                if job.retry < gate.maxRetries {
                    enqueue(dir: job.dir, depth: job.depth, type: job.type, retry: job.retry + 1, delayMs: ms,
                            reauthed: reauthed || job.reauthed, discLevel: job.discLevel)
                } else {
                    giveUp("\(name)：多次重试失败（\(error.localizedDescription)）")
                }
            }
            switch ScanError.classify(error) {
            case .tooManyRequests(let secs):
                await gate.onThrottled()
                progress("网盘限流，稍后重试 \(name)…")
                let ms: Int
                if let secs { ms = secs * 1000 } else { ms = await gate.backoffMs(retry: job.retry) }
                retry(ms)
            case .timeout, .network:
                await gate.onError()
                retry(await gate.backoffMs(retry: job.retry))
            case .unauthorized:
                await gate.onError()
                if !job.reauthed {
                    SourceStore.shared.resetProvider(source.id)   // new provider re-reads / refreshes the token
                    retry(0, reauthed: true)
                } else {
                    await gate.suspend(for: 30 * 60)
                    giveUp("\(source.name)：登录已失效，请在「已添加的网盘」里重新登录")
                }
            case .forbidden:
                await gate.onError()
                db.markForbidden(job.dir)               // skip only this folder
                giveUp("\(name)：没有访问权限，已跳过")
            case .other:
                await gate.onError()
                giveUp("\(name)：\(error.localizedDescription)")
            }
        }
    }

    /// 1.23.65 只扫新增：
    /// - 没列过的文件夹：列
    /// - 有子文件夹的：列（这样才能拿到子文件夹最新的修改时间）
    /// - 末级文件夹：上层列表给了修改时间（本机、115），和上次一样就不列；没给修改时间的网盘按原来的过期时间
    private func newOnlyMustList(_ job: ScanJob, _ key: String) -> Bool {
        guard let snap = db[key] else { return true }
        if snap.children.contains(where: { $0.isDir }) { return true }
        // 媒体库根文件夹的 RemoteFile 是添加时存下的，修改时间是旧的：只信上层刚列出来的（depth > 0）
        if job.depth > 0, let now = job.dir?.meta["mtime"], !now.isEmpty {
            return snap.dir?.meta["mtime"] != now
        }
        return db.isDue(key)
    }

    private func expand(_ job: ScanJob, _ children: [RemoteFile]) {
        if job.discLevel == 0 { videos += children.filter { !$0.isDir && $0.isVideo && !ScanRules.skipFile($0) }.count }
        else if children.contains(where: { !$0.isDir && $0.isVideo }) && job.discLevel == 2 { videos += 1 }
        defer { counts(videos, pending.count + max(0, inFlight.count - 1), listed + skipped) }
        for c in children where c.isDir {
            if job.discLevel == 1 {
                if c.name.lowercased() == "stream" { enqueue(dir: c, depth: job.depth + 1, type: .backgroundDelta, discLevel: 2) }
                continue
            }
            if job.discLevel == 2 { continue }
            if ScanRules.isDiscDir(c.name) {
                enqueue(dir: c, depth: job.depth + 1, type: .backgroundDelta, discLevel: c.name.lowercased() == "bdmv" ? 1 : 2)
                continue
            }
            guard job.depth + 1 <= ScanRules.maxDepth, !ScanRules.skipDir(c.name), !ScanScope924.isNonVideo(source.id, c) else { continue }   // 924 音乐/阅读等其他分类不进影视扫描队列
            enqueue(dir: c, depth: job.depth + 1, type: .backgroundDelta)
        }
    }
}

// MARK: - Diagnostics

// 701 通用空状态卡片（按用户 SwiftUI，下载管理之后也用）
struct EmptyStateCard701: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        Card684 {
            VStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 34, weight: .regular))
                    .foregroundStyle(.primary.opacity(0.4))
                    .padding(.bottom, 4)
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary.opacity(0.5))
                    .multilineTextAlignment(.center)
                if let actionTitle, let action {
                    Button(action: action) {
                        Text(actionTitle)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 22)
                            .frame(height: 40)
                            .background(Capsule().fill(.green))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 22)
        }
    }
}

// 701 扫描诊断（784 换 SettingsPage/SettingsSection，真实 GateStats/扫描全保留）
struct ScanDiagnosticsView: View {
    @ObservedObject private var center = ScanCenter.shared
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var library: LibraryStore

    private var rows701: [MediaSource] { store.sources.filter { center.stats[$0.id] != nil } }

    var body: some View {
        SettingsPage(title: "扫描诊断") {
            if rows701.isEmpty {
                EmptyStateCard701(
                    systemImage: "waveform.badge.magnifyingglass",
                    title: library.scanning ? "正在扫描…" : "还没有扫描记录",
                    message: "扫描一次后，这里会显示每个文件源的请求统计",
                    actionTitle: library.scanning ? nil : "开始扫描",
                    action: library.scanning ? nil : { scan701() }
                )
                .padding(.top, 8)
            } else {
                if let lastScan = library.lastScan {
                    Text("上次扫描 \(lastScan.formatted(.dateTime.month().day().hour().minute()))")
                        .font(.system(size: 13))
                        .foregroundStyle(.primary.opacity(0.45))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                ForEach(Array(rows701.enumerated()), id: \.element.id) { i, s in
                    let st = center.stats[s.id] ?? GateStats()
                    SettingsSection(title: s.name,
                                    footer: i == rows701.count - 1
                                        ? "失败或限流较多时，可以在「资源库」里移除不需要的文件夹后重新扫描。" : nil,
                                    dividerInset: 16) {
                        statRow701("请求数", st.requests.formatted(), .primary.opacity(0.6))
                        statRow701("失败", st.errors.formatted(), st.errors > 0 ? .red : .primary.opacity(0.6))
                        statRow701("被限流", st.throttled.formatted(), st.throttled > 0 ? .orange : .primary.opacity(0.6))
                        statRow701("平均耗时", "\(st.avgMs) ms", .primary.opacity(0.6))
                        statRow701("当前请求间隔", "\(st.delayMs) ms", .primary.opacity(0.6))
                        if let u = st.suspendedUntil {
                            statRow701("暂停到", u.formatted(date: .omitted, time: .shortened), .orange)
                        }
                    }
                }

                SettingsSection(dividerInset: 16) {
                    Button { scan701() } label: {
                        HStack {
                            Text(library.scanning ? "正在扫描…" : "重新扫描")
                                .font(.system(size: 17, weight: .medium)).foregroundStyle(.green)
                            Spacer()
                            if library.scanning { ProgressView().tint(.green) }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(library.scanning)
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: rows701.isEmpty)
        .task { await center.refreshStats() }
        .onChange(of: library.scanning) { _, scanning in
            if !scanning { Task { await center.refreshStats() } }
        }
    }

    private func statRow701(_ title: String, _ value: String, _ color: Color) -> some View {
        PlainRow687(title: title) {
            Text(value).font(.system(size: 17).monospacedDigit()).foregroundStyle(color)
        }
    }

    private func scan701() {
        Task {
            await library.scan(force: true, manual: true)
            await center.refreshStats()
        }
    }
}
