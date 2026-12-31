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
    /// 1023 M18 每次计数失败的时间戳（与 counts 分开存，旧数据无时间戳按 0 处理）
    private static let timesKey1023 = "scrape.failures.at1023"
    /// 1023 M18 同一目标 10 分钟内只计一次失败：原按挂载计，格子滚出滚入
    /// 三次（或 precache+格子各记一次）就攒满封禁，网络抖一下海报永久占位。
    private static let dedupWindow1023: TimeInterval = 600
    /// 1023 M18 封禁 24 小时后自动解封重试一次：原封禁无过期，只能手动清缓存。
    private static let banExpiry1023: TimeInterval = 24 * 3600
    private let lock = NSLock()
    private var counts: [String: Int]
    private var lastFail1023: [String: Double]
    private var saveScheduled = false

    private init() {
        counts = (UserDefaults.standard.dictionary(forKey: Self.defaultsKey) as? [String: Int]) ?? [:]
        lastFail1023 = (UserDefaults.standard.dictionary(forKey: Self.timesKey1023) as? [String: Double]) ?? [:]
    }

    /// true = automatic work should leave this target alone.
    func blocked(_ t: Target) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard (counts[t.key] ?? 0) >= Self.limit else { return false }
        // 1023 封禁过期自动放行（无时间戳的旧封禁 last=0，立即过期重试，成功即清账）
        return Date().timeIntervalSince1970 - (lastFail1023[t.key] ?? 0) < Self.banExpiry1023
    }

    /// 1055 已记失败次数（自愈触发用：真失败 1 次即算死图，不等封禁 3 次）
    func failCount1055(_ t: Target) -> Int {
        lock.lock(); defer { lock.unlock() }
        return counts[t.key] ?? 0
    }

    func fail(_ t: Target) {
        let now = Date().timeIntervalSince1970
        lock.lock()
        let last = lastFail1023[t.key] ?? 0
        if (counts[t.key] ?? 0) > 0, now - last < Self.dedupWindow1023 {
            lock.unlock(); return   // 1023 时间窗内重复挂载/重复上报不重复计数
        }
        // 封禁已过期后的第一次失败重新起算，不一失败就立刻再封 24 小时
        let base = (counts[t.key] ?? 0) >= Self.limit && now - last >= Self.banExpiry1023 ? 0 : (counts[t.key] ?? 0)
        let n = base + 1
        counts[t.key] = n
        lastFail1023[t.key] = now
        lock.unlock()
        if n == Self.limit { ScanLog.fail(.info, "连续失败 \(Self.limit) 次，不再自动重试：\(t.key)") }
        scheduleSave()
    }

    func clear(_ t: Target) {
        lock.lock()
        let had = counts.removeValue(forKey: t.key) != nil
        lastFail1023[t.key] = nil
        lock.unlock()
        if had { scheduleSave() }
    }

    func reset() {
        lock.lock()
        let had = !counts.isEmpty
        counts = [:]; lastFail1023 = [:]
        lock.unlock()
        if had { ScanLog.log(.info, "刮削失败账本已清零"); scheduleSave() }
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
            let times1023 = self.lastFail1023
            self.saveScheduled = false
            self.lock.unlock()
            UserDefaults.standard.set(snap, forKey: Self.defaultsKey)
            UserDefaults.standard.set(times1023, forKey: Self.timesKey1023)
        }
    }
}
