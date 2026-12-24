import SwiftUI

/// 刮削日志: what scanning, matching and poster downloads did (and where they failed), so it can be shared in one tap.
/// Buffered in memory and appended to disk at most every 5 s (disk writes are budgeted by iOS); capped at ~1 MB.
final class ScanLog: @unchecked Sendable {
    static let shared = ScanLog()
    enum Kind: String { case scan = "扫库", match = "匹配", poster = "海报", net = "网络", info = "信息" }

    static let fileURL: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("logs")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("scrape-log.txt")
    }()
    private static let maxBytes = 1_000_000
    private let lock = NSLock()
    private var buf: [String] = []
    private var flushScheduled = false
    private let queue = DispatchQueue(label: "scanlog", qos: .utility)
    private let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()

    static func log(_ kind: Kind, _ msg: String, fail: Bool = false) { shared.add(kind, msg, fail: fail) }
    static func fail(_ kind: Kind, _ msg: String) { shared.add(kind, msg, fail: true) }

    private func add(_ kind: Kind, _ msg: String, fail: Bool) {
        lock.lock()
        let line = "\(fmt.string(from: Date())) \(fail ? "✗" : "·") [\(kind.rawValue)] \(msg)"
        buf.append(line)
        let schedule = !flushScheduled
        flushScheduled = true
        lock.unlock()
        if schedule { queue.asyncAfter(deadline: .now() + 5) { self.flush() } }
    }

    func flush() {
        lock.lock()
        let lines = buf; buf = []; flushScheduled = false
        lock.unlock()
        guard !lines.isEmpty, let data = (lines.joined(separator: "\n") + "\n").data(using: .utf8) else { return }
        let u = Self.fileURL
        if let h = try? FileHandle(forWritingTo: u) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: u)
        }
        // keep the newest half once it grows past the cap
        if let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? nil, size > Self.maxBytes,
           let all = try? Data(contentsOf: u) {
            var tail = all.suffix(Self.maxBytes / 2)
            if let nl = tail.firstIndex(of: 0x0A) { tail = tail[(nl + 1)...] }
            try? Data(tail).write(to: u, options: .atomic)
        }
    }

    /// Flushes on the log queue, then returns the file's lines (newest last).
    func read() async -> [String] {
        await withCheckedContinuation { c in
            queue.async {
                self.flush()
                let s = (try? String(contentsOf: Self.fileURL, encoding: .utf8)) ?? ""
                c.resume(returning: s.split(separator: "\n").map(String.init))
            }
        }
    }

    func clear() {
        queue.async {
            self.lock.lock(); self.buf = []; self.lock.unlock()
            try? FileManager.default.removeItem(at: Self.fileURL)
        }
    }
}

/// 设置 › 资源库 › 刮削日志
struct ScanLogView: View {
    @State private var lines: [String] = []
    @State private var onlyFail = false
    @State private var askClear = false

    private var shown: [String] { (onlyFail ? lines.filter { $0.contains(" ✗ ") } : lines).reversed() }

    var body: some View {
        List { Group {
            Section {
                Picker("", selection: $onlyFail) { Text("全部").tag(false); Text("只看失败").tag(true) }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
            } footer: {
                Text("记录扫库、匹配 TMDB、下载海报的每一步。遇到问题点右上角分享，把日志文件发给我。")
            }
            Section("\(shown.count) 条（最新在上）") {
                if shown.isEmpty {
                    Text(onlyFail ? "没有失败记录" : "还没有日志，扫描或刷新一次后再来看").foregroundStyle(.secondary)
                }
                ForEach(Array(shown.prefix(1500).enumerated()), id: \.offset) { _, l in
                    Text(l).font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(l.contains(" ✗ ") ? Color.red : Color.primary)
                        .textSelection(.enabled)
                }
            }
            // 822 末行避迷你条+底栏
            Color.clear.frame(height: SettingsMetrics.bottomInset)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
        }.glassRows() }.videoHomeBackdrop685()
        .navigationTitle("刮削日志").navigationBarTitleDisplayMode(.inline)
        .dynamicTypeSize(.large)   // 822 字号锁定（刮削日志未走 SettingsPage 壳）
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: ScanLog.fileURL) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("分享日志")
                    .disabled(lines.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { askClear = true } label: { Image(systemName: "trash") }.accessibilityLabel("清空日志")
            }
        }
        .refreshable { lines = await ScanLog.shared.read() }
        .task { lines = await ScanLog.shared.read() }
        .confirmationDialog("清空刮削日志？", isPresented: $askClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { ScanLog.shared.clear(); lines = [] }
        }
    }
}
