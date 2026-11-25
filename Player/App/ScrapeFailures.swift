import Foundation

/// 刮削失败账本: how many times an automatic attempt failed for each target (a poster file, an episode still, an item's
/// TMDB match). After 3 automatic failures in a row the target is skipped by automatic work, so items without art stop
/// costing a request every pass. Manual actions (手动匹配, 换海报, the 重新扫描 buttons, clearing caches) bypass or reset it.
/// Kept in UserDefaults; idea borrowed from OmniPlay, own implementation.
final class ScrapeFailures: @unchecked Sendable {
    static let shared = ScrapeFailures()
    static let limit = 3

    enum Target {
        case image(URL)          // poster / backdrop / episode still, keyed by its cache file name
        case match(String)       // library item id
        var key: String {
            switch self {
            case .image(let u):
                let kind = u.absoluteString.contains("/w300/") ? "still" : "poster"
                return kind + ":" + PosterCache.file(u).lastPathComponent
            case .match(let id): return "match:" + id
            }
        }
    }

    private static let defaultsKey = "scrape.failures"
    private let lock = NSLock()
    private var counts: [String: Int]
    private var saveScheduled = false

    private init() {
        counts = (UserDefaults.standard.dictionary(forKey: Self.defaultsKey) as? [String: Int]) ?? [:]
    }

    /// true = automatic work should leave this target alone.
    func blocked(_ t: Target) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return (counts[t.key] ?? 0) >= Self.limit
    }

    func fail(_ t: Target) {
        lock.lock()
        let n = (counts[t.key] ?? 0) + 1
        counts[t.key] = n
        lock.unlock()
        if n == Self.limit { ScanLog.fail(.info, "连续失败 \(Self.limit) 次，不再自动重试：\(t.key)") }
        scheduleSave()
    }

    func clear(_ t: Target) {
        lock.lock()
        let had = counts.removeValue(forKey: t.key) != nil
        lock.unlock()
        if had { scheduleSave() }
    }

    func reset() {
        lock.lock()
        let had = !counts.isEmpty
        counts = [:]
        lock.unlock()
        if had { ScanLog.log(.info, "刮削失败账本已清零"); scheduleSave() }
    }

    var gaveUpCount: Int {
        lock.lock(); defer { lock.unlock() }
        return counts.values.filter { $0 >= Self.limit }.count
    }

    /// Batched: a pass can record hundreds of failures; write UserDefaults at most every 3 s.
    private func scheduleSave() {
        lock.lock()
        let go = !saveScheduled
        saveScheduled = true
        lock.unlock()
        guard go else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
            self.lock.lock()
            let snap = self.counts
            self.saveScheduled = false
            self.lock.unlock()
            UserDefaults.standard.set(snap, forKey: Self.defaultsKey)
        }
    }
}
