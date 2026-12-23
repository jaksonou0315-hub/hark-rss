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

    private func check() async {
        let m = minutes
        guard m > 0, !running, AppActivity.shared.active else { return }
        guard Date().timeIntervalSince(launchedAt) >= 600 else { return }
        guard Date().timeIntervalSince(last) >= Double(m) * 60 else { return }
        let lib = LibraryStore.shared, music = MusicStore.shared
        guard !lib.scanning, MusicStore.stores.allSatisfy({ $0.scanning == nil }) else { return }
        running = true
        defer { running = false }
        last = Date()
        await lib.scanNewOnly(include115: false)
        for f in MusicStore.allFolders {       // 1.23.188 音乐库 + 有声书库，scan 交给各自的库
            if Task.isCancelled || !AppActivity.shared.active { break }
            guard let s = SourceStore.shared.source(f.sourceId), s.kind != .pan115 else { continue }
            await music.scan(f)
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
