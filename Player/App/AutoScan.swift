import SwiftUI

// MARK: - 1.23.30 自动扫描（影视 + 音乐/有声书，不含 115）
// 设置 › 媒体库 › 自动扫描：关闭 / 30 分钟 / 1 / 3 / 6 / 12 / 24 小时。
// 启动时不扫：App 打开后至少过 10 分钟、并且离上次自动扫描满一个间隔才扫。只在前台扫。
// 影视走「只扫新增」（scanNewOnly，本来就跳过 115）；音乐库逐个文件夹重扫，115 的文件夹跳过。

@MainActor
final class AutoScan {
    static let shared = AutoScan()
    static let key = "autoscan.minutes"
    static let options: [(Int, String)] = [(0, "关闭"), (30, "每 30 分钟"), (60, "每 1 小时"), (180, "每 3 小时"),
                                           (360, "每 6 小时"), (720, "每 12 小时"), (1440, "每 24 小时")]
    private var task: Task<Void, Never>?
    private let launchedAt = Date()
    private var running = false

    var minutes: Int { UserDefaults.standard.integer(forKey: Self.key) }
    private var last: Date {
        get { (UserDefaults.standard.object(forKey: "autoscan.last") as? Date) ?? launchedAt }
        set { UserDefaults.standard.set(newValue, forKey: "autoscan.last") }
    }

    func start() {
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                await self?.check()
            }
        }
    }

    /// 941 上次自动扫描没完整跑完（切后台中断/影视没真开始/有文件夹失败）：
    /// 不记时，下次到点补扫；失败类隔 15 分钟再补，免得坏源每分钟全量重扫
    private var incomplete941: Bool {
        get { UserDefaults.standard.bool(forKey: "autoscan.incomplete941") }
        set { UserDefaults.standard.set(newValue, forKey: "autoscan.incomplete941") }
    }
    private var retryAfter941: Date {
        get { (UserDefaults.standard.object(forKey: "autoscan.retryAfter941") as? Date) ?? .distantPast }
        set { UserDefaults.standard.set(newValue, forKey: "autoscan.retryAfter941") }
    }

    private func check() async {
        let m = minutes
        guard m > 0, !running, AppActivity.shared.active else { return }
        guard Date().timeIntervalSince(launchedAt) >= 600 else { return }
        // 941 完整跑完才记时：未完成的不等满间隔，retryAfter 到点就补扫
        guard Date() >= retryAfter941 else { return }
        guard incomplete941 || Date().timeIntervalSince(last) >= Double(m) * 60 else { return }
        let lib = LibraryStore.shared, music = MusicStore.shared
        guard !lib.scanning, MusicStore.stores.allSatisfy({ $0.scanning == nil }) else { return }
        running = true
        defer { running = false }
        var complete941 = true
        // 影视：scan 忙时只排队、源未恢复超时都直接 return，以 lastScan 更新为准真跑完
        let before941 = lib.lastScan
        await lib.scanNewOnly(include115: false)
        while lib.scanning || lib.scanQueued933 {
            if !AppActivity.shared.active { complete941 = false; break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        if lib.lastScan == before941 { complete941 = false }
        var failed933: [ObjectIdentifier: Int] = [:]
        if complete941 || AppActivity.shared.active {
            for f in MusicStore.allFolders {       // 1.23.188 音乐库 + 有声书库，scan 交给各自的库
                if Task.isCancelled || !AppActivity.shared.active { complete941 = false; break }
                guard let s = SourceStore.shared.source(f.sourceId), s.kind != .pan115 else { continue }
                if await music.scan(f) == nil {
                    failed933[ObjectIdentifier(MusicStore.store(for: f)), default: 0] += 1
                }
            }
        }
        // 933 自动扫描单夹失败不被后面文件夹的成功盖掉
        for st in MusicStore.stores {
            if let n = failed933[ObjectIdentifier(st)], n > 0 {
                st.lastResult = "自动扫描结束：\(n) 个文件夹扫描失败，已保留原有歌曲"
            }
        }
        if complete941, failed933.isEmpty {
            last = Date()          // 941 完整跑完才记时
            incomplete941 = false
            retryAfter941 = .distantPast
        } else {
            incomplete941 = true   // 941 未完成下次补扫，不记时
            // 失败/没真开始隔 15 分钟补；纯切后台中断回前台后 1 分钟轮询即补
            retryAfter941 = (!failed933.isEmpty || lib.lastScan == before941)
                ? Date().addingTimeInterval(900) : .distantPast
        }
    }
}

// 717: Menu 显示当前间隔（Picker 直接塞行里 label 被吃、整行撑开）；真实档位含每 30 分钟保留
struct AutoScanPicker: View {
    @AppStorage(AutoScan.key) private var minutes = 0
    var body: some View {
        Menu {
            Picker("自动扫描", selection: $minutes) {
                ForEach(AutoScan.options, id: \.0) { Text($0.1).tag($0.0) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(AutoScan.options.first { $0.0 == minutes }?.1 ?? "关闭")
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold))
            }
            .font(.system(size: 17))
            .foregroundStyle(.primary.opacity(0.55))
            .fixedSize()
        }
    }
}
