import SwiftUI

// 839 线路测速：对每条直播线路发轻请求计时（HEAD，405 时 GET 首字节），
// 结果供播放页线路菜单显示延迟、换台/卡顿时挑最快线路。60 秒内不重复测。
@MainActor
final class StreamProbe: ObservableObject {
    static let shared = StreamProbe()

    enum Health839: Equatable {
        case ok(Int)          // 毫秒
        case dead
        case unknown          // C路848 RTSP/UDP 等非 HTTP 线路测不了≠不可用（VLC 能播），不误标红
        // C路Low 死代码删：isDead 全工程无调用
        var label: String {
            switch self {
            case .ok(let ms): return "\(ms)ms"
            case .dead: return "不可用"
            case .unknown: return "不可测"
            }
        }
        var color: Color {
            switch self {
            case .ok(let ms): return ms < 400 ? .green : (ms < 1200 ? .orange : .red)
            case .dead: return .red
            case .unknown: return .gray
            }
        }
    }

    @Published private(set) var results839: [URL: Health839] = [:]
    private var stamps839: [URL: Date] = [:]
    private var inflight839: Set<URL> = []
    // 848 卡片批量测速限并发：最多同时 6 条，其余排队，强制测速（播放页）插队
    private var queue848: [URL] = []
    private var queued848: Set<URL> = []

    func health(_ url: URL) -> Health839? { results839[url] }

    /// 848 一个频道多条线路的响应耗时：取已测最快；全测完都死才算不可用，
    /// 还没测完返回 nil（卡片显 …）。
    func bestHealth848(_ urls: [URL]) -> Health839? {
        if urls.isEmpty { return .dead }
        var best: Int? = nil
        var allMeasured = true
        var anyUnknown = false
        for u in urls {
            switch results839[u] {
            case .ok(let ms): best = min(best ?? ms, ms)
            case .dead: break
            case .unknown: anyUnknown = true
            case nil: allMeasured = false
            }
        }
        if let best { return .ok(best) }
        // C路848：有不可测线路（RTSP 等）时不能断言全不可用
        if anyUnknown { return .unknown }
        return allMeasured ? .dead : nil
    }

    func request(_ url: URL, force: Bool = false) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            results839[url] = .unknown; return   // C路848 RTSP/UDP/RTP 等不标不可用
        }
        if inflight839.contains(url) || queued848.contains(url) { return }
        if !force, let t = stamps839[url], Date().timeIntervalSince(t) < 60 { return }
        queued848.insert(url)
        if force { queue848.insert(url, at: 0) } else { queue848.append(url) }
        // C路848 队列上限：快速滑过上千卡片时旧请求堆积无上限，封顶 120 丢最旧的非强制项
        // （卡片再次出现会重新 request），强制测速在队首不受影响。
        while queue848.count > 120 {
            let dropped = queue848.removeLast()
            queued848.remove(dropped)
        }
        pump848()
    }

    private func pump848() {
        while inflight839.count < 6, !queue848.isEmpty {
            let url = queue848.removeFirst()
            queued848.remove(url)
            inflight839.insert(url)
            Task { @MainActor [weak self] in
                let h = await Self.probe839(url)
                guard let self else { return }
                self.inflight839.remove(url)
                self.stamps839[url] = Date()
                self.results839[url] = h
                // C路848 结果表封顶：超 2000 条清掉最旧一半，防长会话无限涨
                if self.results839.count > 2000 {
                    let old = self.stamps839.sorted { $0.value < $1.value }.prefix(1000).map(\.key)
                    for k in old { self.results839[k] = nil; self.stamps839[k] = nil }
                }
                self.pump848()
            }
        }
    }

    func retestAll(_ urls: [URL]) { urls.forEach { request($0, force: true) } }

    /// 850 等这组线路测出结果（最快一条出结果或全测完/超时即返回），
    /// 卡片用本地状态接一次，不再观察整个 results839 字典连带全卡重绘。
    func waitHealth850(_ urls: [URL]) async -> Health839? {
        for _ in 0..<40 {
            if let h = bestHealth848(urls) { return h }
            if Task.isCancelled { return bestHealth848(urls) }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return bestHealth848(urls)
    }

    /// 已测线路里最快的下标（全未测/全死返回 nil）
    func bestIndex839(_ urls: [URL], excluding: Set<Int> = []) -> Int? {
        var best: (Int, Int)? = nil
        for (i, u) in urls.enumerated() where !excluding.contains(i) {
            if case .ok(let ms)? = results839[u], best == nil || ms < best!.1 { best = (i, ms) }
        }
        return best?.0
    }

    private nonisolated static func probe839(_ url: URL) async -> Health839 {
        let start = DispatchTime.now().uptimeNanoseconds   // 单调时钟，改系统时间不影响测速
        func ms() -> Int { max(1, Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)) }
        var req = URLRequest(url: url, timeoutInterval: 6)
        req.httpMethod = "HEAD"
        req.setValue("HarkPlayer/1.23", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (_, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<400).contains(code) { return .ok(ms()) }
            if code == 405 || code == 501 {
                // 服务器不支持 HEAD：GET 只取首字节再计时
                var get = URLRequest(url: url, timeoutInterval: 6)
                get.setValue("bytes=0-0", forHTTPHeaderField: "Range")
                get.setValue("HarkPlayer/1.23", forHTTPHeaderField: "User-Agent")
                // 850 只读响应头+首字节立即取消：原 session.data 收完整响应，
                // 服务器忽略 Range/直连 TS 时会持续下载到超时，抢带宽拖播放
                let (bytes, r2) = try await session.bytes(for: get)
                let c2 = (r2 as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<400).contains(c2) else { return .dead }
                for try await _ in bytes { break }
                return .ok(ms())
            }
            return .dead
        } catch {
            return .dead
        }
    }
}
