import Foundation
import SwiftUI

/// 1.23.247 环境音按需下载：初版 18 个声音（+ silence）随 App 打包，v5 新增的 70 个第一次点时再下载。
/// 文件放在 hark-rss 公开仓库的 jing-a / jing-b 分支（每个不到 30 MB），先走 jsDelivr，失败再走 GitHub raw。
/// 下好的存在 Application Support/Jing/sounds（「存储与缓存」里有一行「环境音下载」）。
final class JingDownloads: ObservableObject {
    static let shared = JingDownloads()

    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Jing/sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// jing-a 分支里的声音，其余按需声音在 jing-b
    private static let branchA: Set<String> = ["airplane", "airport", "alpha", "bar", "beehive", "beta", "breeze", "bubbles", "car-rain", "carousel", "chickens", "chimes", "church", "clock", "construction", "cows", "crowd", "crows", "delta", "dog", "droplets", "dryer", "fireworks", "frog", "gale", "gamma", "gravel", "heavy-rain", "highway", "horse", "jungle", "kettle", "keyboard", "lab", "laundry", "leaf-rain", "leaves"]

    /// 正在下载的声音
    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var failed: Set<String> = []
    private var waiters: [String: [(Bool) -> Void]] = [:]

    static func bundled(_ id: String) -> URL? {
        ["m4a", "mp3", "wav", "caf"].lazy.compactMap {
            Bundle.main.url(forResource: id, withExtension: $0)
                ?? Bundle.main.url(forResource: id, withExtension: $0, subdirectory: "Sounds")
        }.first
    }

    static func local(_ id: String) -> URL? {
        if let b = bundled(id) { return b }
        let f = dir.appendingPathComponent("\(id).m4a")
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }

    static func isReady(_ id: String) -> Bool { local(id) != nil }

    func isLoading(_ id: String) -> Bool { progress[id] != nil }

    private static func urls(_ id: String) -> [URL] {
        let b = branchA.contains(id) ? "jing-a" : "jing-b"
        return [
            "https://cdn.jsdelivr.net/gh/jaksonou0315-hub/hark-rss@\(b)/\(id).m4a",
            "https://fastly.jsdelivr.net/gh/jaksonou0315-hub/hark-rss@\(b)/\(id).m4a",
            "https://raw.githubusercontent.com/jaksonou0315-hub/hark-rss/\(b)/\(id).m4a",
        ].compactMap(URL.init(string:))
    }

    /// 下载一个声音（在主线程调用）；已在下载就排队等结果。done(true) = 文件已就绪
    func fetch(_ id: String, done: ((Bool) -> Void)? = nil) {
        if Self.isReady(id) { done?(true); return }
        if let done { waiters[id, default: []].append(done) }
        guard progress[id] == nil else { return }
        progress[id] = 0
        failed.remove(id)
        let urls = Self.urls(id)
        Task.detached {
            var ok = false
            for u in urls {
                if await Self.download(u, id: id) { ok = true; break }
            }
            DispatchQueue.main.async {
                self.progress[id] = nil
                if !ok { self.failed.insert(id) }
                let ws = self.waiters.removeValue(forKey: id) ?? []
                ws.forEach { $0(ok) }
            }
        }
    }

    private static func download(_ url: URL, id: String) async -> Bool {
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        do {
            let (tmp, resp) = try await URLSession.shared.download(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let size = (try? FileManager.default.attributesOfItem(atPath: tmp.path))?[.size] as? Int,
                  size > 1024 else { return false }
            let dst = Self.dir.appendingPathComponent("\(id).m4a")
            try? FileManager.default.removeItem(at: dst)
            try FileManager.default.moveItem(at: tmp, to: dst)
            return true
        } catch { return false }
    }
}
