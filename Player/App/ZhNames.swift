import Foundation

/// 中文名缓存: Chinese titles / person names that TMDB's zh-CN answer leaves in the original language, looked up once
/// (translations / also_known_as) and kept on disk. A confirmed "no Chinese name" is kept too and not asked again
/// for 30 days. Idea borrowed from OmniPlay, own implementation.
final class ZhNames: @unchecked Sendable {
    static let shared = ZhNames()
    static let negativeTTL: TimeInterval = 30 * 86400

    private struct Entry: Codable { var name: String?; var at: Date }
    private let lock = NSLock()
    private var map: [String: Entry]
    private var saveScheduled = false
    static let fileURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("zh-names.json")

    private init() {
        map = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: Self.fileURL))) ?? [:]
    }

    /// hit = answered from cache (name may be nil = known to have none, still fresh)
    private func cached(_ key: String) -> (hit: Bool, name: String?) {
        lock.lock(); defer { lock.unlock() }
        guard let e = map[key] else { return (false, nil) }
        if let n = e.name { return (true, n) }
        return Date().timeIntervalSince(e.at) < Self.negativeTTL ? (true, nil) : (false, nil)
    }

    private func store(_ key: String, _ name: String?) {
        lock.lock()
        map[key] = Entry(name: name, at: Date())
        let go = !saveScheduled
        saveScheduled = true
        lock.unlock()
        guard go else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) {
            self.lock.lock()
            let snap = self.map
            self.saveScheduled = false
            self.lock.unlock()
            if let d = try? JSONEncoder().encode(snap) { try? d.write(to: Self.fileURL, options: .atomic) }
        }
    }

    func clear() {
        lock.lock(); map = [:]; lock.unlock()
        try? FileManager.default.removeItem(at: Self.fileURL)
    }

    static func hasCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }
    }
    /// V20 已经是想要的中文：有日文假名的不算；要简体（zh-CN/SG）时繁体名也不算，仍去取 zh-CN 译名
    static func alreadyWanted(_ s: String) -> Bool {
        guard hasCJK(s) else { return false }
        if s.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return false }
        let lang = AppSettings.shared.tmdbLanguage.lowercased()
        if lang == "zh-cn" || lang == "zh-sg" || lang == "zh" { return ReadName.toHans(s) == s }
        return true
    }
    static var wantsChinese: Bool { AppSettings.shared.tmdbLanguage.lowercased().hasPrefix("zh") }

    /// A matched film / show whose title came back non-Chinese: use its zh translation when TMDB has one.
    static func localized(_ m: TMDBMatch) async -> TMDBMatch {
        guard wantsChinese, m.id > 0, !alreadyWanted(m.title) else { return m }
        var out = m
        let key = "\(m.kind):\(m.id)"
        let c = shared.cached(key)
        if c.hit { if let n = c.name { out.title = n }; return out }
        guard let answer = await TMDB.zhTitle(id: m.id, tv: m.kind == "tv") else { return out }    // network error: ask again later
        shared.store(key, answer)
        if let n = answer { out.title = n; ScanLog.log(.match, "中文名：\(m.title) → \(n)") }
        return out
    }

    /// Cast names without Chinese characters: zh name from the person's also_known_as (4 lookups at a time, first 15).
    static func localizeCast(_ cast: [TMDBCast]) async -> [TMDBCast] {
        guard wantsChinese else { return cast }
        var out = cast
        var todo: [(Int, Int)] = []          // (index, person id)
        for (i, c) in cast.enumerated() where !hasCJK(c.name) {
            guard let pid = c.id else { continue }
            let r = shared.cached("person:\(pid)")
            if r.hit { if let n = r.name { out[i].name = n } } else if todo.count < 15 { todo.append((i, pid)) }
        }
        guard !todo.isEmpty else { return out }
        let got = await withTaskGroup(of: (Int, String??).self) { g -> [(Int, String??)] in
            var res: [(Int, String??)] = [], it = todo.makeIterator(), running = 0
            while running < 4, let t = it.next() { g.addTask { (t.0, await TMDB.zhPersonName(id: t.1)) }; running += 1 }
            while let r = await g.next() {
                res.append(r)
                if let t = it.next() { g.addTask { (t.0, await TMDB.zhPersonName(id: t.1)) } }
            }
            return res
        }
        for (i, answer) in got {
            guard let answer, let pid = cast[i].id else { continue }
            shared.store("person:\(pid)", answer)
            if let n = answer { out[i].name = n }
        }
        return out
    }
}
