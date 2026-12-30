import SwiftUI

// MARK: - 1.23.272 有声书通道首页（按用户 2026-12-15 的 Ting 录屏 + 参考代码改版）
// 这里放首页用到的小零件：中性海军蓝主题（AudiobookTheme / AudiobookTint）、页面背景、
// 今日收听统计（AudiobookListenLog）、有声书文件夹自动扫描。
// 1.23.447 背景封面色 / 极光光晕全清：有声书主页 / 书架 / 搜索 / 播放、播客专辑页及更多弹窗
// 统一中性深海军蓝（#171937 向更深渐变 + 极淡白晕），不再随封面变绿 / 红 / 紫；
// 封面本体颜色保留，粉只留收藏 / 正在播放等重点，播客其他奶油页不动。
//   - 今日收听只观察 MusicPlayer（playing + current），不改播放器；按天记秒数存 UserDefaults，只算有声书。

enum AudiobookTheme {
    /// 背景顶色 #171937 午夜海军蓝
    static let navy = Color(red: 0.10, green: 0.10, blue: 0.10) // 1001 中性深灰（原海军蓝）
    /// 背景中段 #10122A
    static let navyMid = Color(red: 0.07, green: 0.07, blue: 0.07)
    /// 背景底色 #08091A
    static let navyDeep = Color(red: 0.03, green: 0.03, blue: 0.03)
    /// 前景中性强调（进度 / 标签 / 图标）：浅蓝灰，白字体系内可读，不随封面变
    static let accent = Color(red: 0.604, green: 0.659, blue: 0.847)
    /// 玻璃 tint / 辉光 / 选中态：中蓝灰（海军蓝同族提亮），白图标 / 白字可读
    static let glassTint = Color(red: 0.145, green: 0.153, blue: 0.173) // 1.23.449 石墨玻璃
    /// 粉 #E15BB6：只留收藏 / 正在播放等重点
    static let pink = Color(red: 0.882, green: 0.357, blue: 0.714)
    /// 兼容旧调用（播放页展开层拿它当背景基色）：固定海军蓝，不再是封面色
    static let fallbackAccent = navy
}

/// 664 有声书主页去玻璃：平底卡白8%无描边无 material（顶胶囊/底栏/迷你条玻璃保留）
extension View {
    func flatCard664(_ radius: CGFloat = 20) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(0.08)))
    }
}

/// 664 书名去掉「有声剧/广播剧」等后缀（只影响主页显示，数据不动）
extension String {
    var displayBookTitle664: String {
        var t = trimmingCharacters(in: .whitespaces)
        for suf in ["有声剧", "广播剧", "有声书", "广播剧版"] where t.hasSuffix(suf) && t.count > suf.count {
            t = String(t.dropLast(suf.count)).trimmingCharacters(in: .whitespaces)
        }
        return t
    }
}

// MARK: 中性海军蓝（447 起不再取封面色；接口保留兼容旧调用）

@MainActor
final class AudiobookTint: ObservableObject {
    static let shared = AudiobookTint()
    /// 背景基色，固定海军蓝（旧代码拿它做背景 / 光晕基色时也只会得到海军蓝）
    @Published private(set) var accent: Color = AudiobookTheme.navy
    /// 最近一次 update 的封面标识（只记标识，不再取色）
    @Published private(set) var key: String?

    private init() {}

    /// 兼容旧调用：在 .task 里调用；447 起不取色、不动画，只记标识
    func update(_ cover: String?) async {
        let k: String = cover ?? ""
        if k != key { key = k }
    }

    /// 兼容旧调用（播放页展开层）：忽略封面调色板，固定返回海军蓝
    nonisolated static func accent(_ p: AlbumPalette) -> Color {
        AudiobookTheme.navy
    }
}

/// 1.23.447 中性深海军蓝整屏背景：#171937 向更深渐变 + 极淡白晕，无封面色 / 极光色。
/// 有声书主页 / 书架 / 搜索与播客专辑页 / 更多弹窗共用这一张，保证各页一致。
struct AudiobookNavyBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [AudiobookTheme.navy, AudiobookTheme.navyMid, AudiobookTheme.navyDeep],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.white.opacity(0.07), Color.clear],
                           center: UnitPoint(x: 0.5, y: 0.18), startRadius: 0, endRadius: 460)
            LinearGradient(colors: [Color.white.opacity(0.04), Color.clear, Color.black.opacity(0.25)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 1.23.449 有声书主页背景：继续收听海报模糊+黑遮罩+取色光影+颗粒（AudiobookTint.key 由主页喂）
struct AudiobookHomeBackdrop: View {
    @ObservedObject private var tint = AudiobookTint.shared
    var body: some View {
        // 只读继续收听海报（主页 heroBook 喂 tint.key），不拿音乐播放封面兜底
        BackgroundCrossfade(key: tint.key ?? "")
            .ignoresSafeArea()
    }
}

/// 1.23.367 书籍封面盖一层比封面大一点的透明玻璃（照预览图/362 玻璃叠层）：
/// 玻璃只做 background（465 长网格也真 Glass.clear）+ 高光边 overlay，
/// 不用 glassEffect 盖封面（309 教训）；live 参数保留兼容旧调用，现统一真玻璃。
struct AudiobookCoverGlass<Content: View>: View {
    var corner: CGFloat = 10
    var inset: CGFloat = 5
    var live: Bool = false
    @ViewBuilder var content: Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner + inset, style: .continuous)
        content
            .padding(inset)
            .background {
                MusicGlassSurface(shape: shape, tint: AudiobookTheme.navy.opacity(0.22), clear: true)
            }
            .overlay {
                shape.stroke(LinearGradient(
                    colors: [Color.white.opacity(0.70), Color.white.opacity(0.20), Color.white.opacity(0.28)],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

// MARK: 今日收听 / 连续天数（只算有声书）

@MainActor
final class AudiobookListenLog: ObservableObject {
    static let shared = AudiobookListenLog()
    static let goalMinutes = 60
    @Published private(set) var todayMinutes = 0
    @Published private(set) var streak = 0
    private var days: [String: Double] = [:]
    private var timer: Timer?
    private var lastTick = Date()
    private static let storeKey = "book.listen.days.v1"

    private init() {
        days = (UserDefaults.standard.dictionary(forKey: Self.storeKey) as? [String: Double]) ?? [:]
        publish()
    }

    /// App 启动时调用一次；每 15 秒看一眼播放器
    func start() {
        guard timer == nil else { return }
        lastTick = Date()
        let t = Timer(timeInterval: 15, repeats: true) { _ in
            Task { @MainActor in AudiobookListenLog.shared.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = Date()
        let dt: Double = min(max(now.timeIntervalSince(lastTick), 0), 20)
        lastTick = now
        if isListening() {
            let k: String = Self.dayKey(now)
            days[k, default: 0] += dt
            trim()
            UserDefaults.standard.set(days, forKey: Self.storeKey)
        }
        publish()
    }

    private func isListening() -> Bool {
        let p = MusicPlayer.shared
        guard p.playing, let t = p.current else { return false }
        return MusicStore.shared.kind(of: t) == .audiobook
    }

    /// 875 stats 域：别台有声书按天秒数总量逐天取大应用（只增不减，不重复计数）
    func applyDays875(_ totals: [String: Double]) {
        var changed = false
        for (day, sec) in totals where sec > (days[day] ?? 0) {
            days[day] = sec
            changed = true
        }
        guard changed else { return }
        trim()
        UserDefaults.standard.set(days, forKey: Self.storeKey)
        publish()
    }

    private func trim() {
        guard days.count > 400 else { return }
        let old = days.keys.sorted().prefix(days.count - 370)
        for k in old { days.removeValue(forKey: k) }
    }

    /// 只在分钟数 / 天数变了才通知界面（不让首页每 15 秒重绘）
    private func publish() {
        let today: Double = days[Self.dayKey(Date())] ?? 0
        let m = Int(today / 60)
        let s = computeStreak()
        if m != todayMinutes { todayMinutes = m }
        if s != streak { streak = s }
    }

    private func computeStreak() -> Int {
        let cal = Calendar.current
        var d = Date()
        if (days[Self.dayKey(d)] ?? 0) < 60 {
            d = cal.date(byAdding: .day, value: -1, to: d) ?? d
        }
        var n = 0
        while n < 400, (days[Self.dayKey(d)] ?? 0) >= 60 {
            n += 1
            guard let p = cal.date(byAdding: .day, value: -1, to: d) else { break }
            d = p
        }
        return n
    }

    static func dayKey(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

struct AudiobookRing: View {
    var value: Double
    var color: Color
    var size: CGFloat = 28
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 4)
            Circle().trim(from: 0, to: value)
                .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
}

/// 进度条（固定高度，格子不跳）
struct AudiobookBar: View {
    var value: Double
    var color: Color
    var height: CGFloat = 3
    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width * CGFloat(min(max(value, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule().fill(color).frame(width: w)
            }
        }
        .frame(height: height)
    }
}

/// 今日已听 / 连续天数 / 收藏三枚胶囊（1.23.529 收藏加在连续后面，三枚等宽一排）
struct AudiobookStatChips: View {
    var accent: Color
    /// 1.23.520 首页一屏缩放（440x956 为 1）
    var compactK: CGFloat = 1
    /// 收藏计数与入口用的书单（主页传入；收藏 = 全章已收藏，同 BookMenu 口径）
    var books: [MusicAlbum] = []
    @ObservedObject private var log = AudiobookListenLog.shared
    @ObservedObject private var user = MusicUserData.shared

    private var favoriteCount: Int {
        books.filter { !$0.tracks.isEmpty && $0.tracks.allSatisfy { user.isFavorite($0.id) } }.count
    }

    var body: some View {
        HStack(spacing: 8) {
            todayChip
            streakChip
            favoriteChip
        }
    }

    private var todayChip: some View {
        let m: Int = log.todayMinutes
        let goal: Int = AudiobookListenLog.goalMinutes
        let v: Double = min(Double(m) / Double(goal), 1)
        return HStack(spacing: 7) {
            AudiobookRing(value: v, color: accent, size: 26 * compactK)
            VStack(alignment: .leading, spacing: 2) {
                Text("今日已听 \(m) 分").font(.system(size: 14, weight: .semibold)).minimumScaleFactor(0.8).lineLimit(1)
                Text("目标 \(goal) 分").font(.system(size: 12)).minimumScaleFactor(0.8).foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 52 * compactK)   // 664 三统计高52
        .flatCard664(16)   // 664 平底卡去玻璃
    }

    private var streakChip: some View {
        let n: Int = log.streak
        return HStack(spacing: 7) {
            Text("🔥").font(.subheadline)
                .frame(width: 26 * compactK, height: 26 * compactK)
                .background(Circle().fill(Color.white.opacity(0.08)))   // 664 图标平底去玻璃
            VStack(alignment: .leading, spacing: 2) {
                Text("连续 \(n) 天").font(.system(size: 14, weight: .semibold)).minimumScaleFactor(0.8).lineLimit(1)
                Text("保持住").font(.system(size: 12)).minimumScaleFactor(0.8).foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 52 * compactK)   // 664 三统计高52
        .flatCard664(16)   // 664 平底卡去玻璃
    }

    /// 收藏胶囊：爱心 + 收藏本数，点进全部书库页的收藏筛选（真实入口）
    private var favoriteChip: some View {
        NavigationLink {
            AudiobookHome(books: books, fullLibrary: true, initialFilter: .favorite)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AudiobookTheme.pink)
                    .frame(width: 26 * compactK, height: 26 * compactK)
                    .background(Circle().fill(Color.white.opacity(0.08)))   // 664 图标平底去玻璃
                VStack(alignment: .leading, spacing: 2) {
                    Text("收藏 \(favoriteCount) 本").font(.system(size: 14, weight: .semibold)).minimumScaleFactor(0.8).lineLimit(1)
                    Text("我的收藏").font(.system(size: 12)).minimumScaleFactor(0.8).foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 52 * compactK)   // 664 三统计高52
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .flatCard664(16)   // 664 平底卡去玻璃
        }
        .buttonStyle(.plain)
        .accessibilityLabel("我的收藏，共 \(favoriteCount) 本").hit44(3)   // 663 收藏胶囊38-40扩命中区
    }
}

// MARK: 书库筛选

enum AudiobookFilter: Int, CaseIterable, Identifiable {
    case all, listening, notStarted, finished, favorite
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .all: return "全部"
        case .listening: return "在听"
        case .notStarted: return "未开始"
        case .finished: return "已听完"
        case .favorite: return "收藏"
        }
    }
}

enum AudiobookText {
    static func greeting(_ d: Date = Date()) -> String {
        let h = Calendar.current.component(.hour, from: d)
        switch h {
        case 5..<11: return "早上好"
        case 11..<14: return "中午好"
        case 14..<18: return "下午好"
        default: return "晚上好"
        }
    }

    /// 剩余 3 小时 24 分
    static func remaining(_ s: Double) -> String {
        let m = Int(s / 60)
        if m >= 60 { return "剩余 \(m / 60) 小时 \(m % 60) 分" }
        return "剩余 \(m) 分"
    }

    /// 3 天前 / 1 周前
    static func ago(_ d: Date) -> String {
        let cal = Calendar.current
        let a = cal.startOfDay(for: d)
        let b = cal.startOfDay(for: Date())
        let n: Int = cal.dateComponents([.day], from: a, to: b).day ?? 0
        if n <= 0 { return "今天" }
        if n == 1 { return "昨天" }
        if n < 7 { return "\(n) 天前" }
        if n < 30 { return "\(n / 7) 周前" }
        if n < 365 { return "\(n / 30) 个月前" }
        return "\(n / 365) 年前"
    }

    static func author(_ b: MusicAlbum) -> String {
        b.artist == "未知歌手" || b.artist.isEmpty ? "\(b.tracks.count) 章" : b.artist
    }
}

// MARK: - 有声书文件夹：「文件」App › Hark 影音 › 有声书（本机文件源），自动加进有声书库（1.23.412 加号导入面板取消）

enum AudiobookImport {
    static let folderName = "有声书"
    nonisolated static var folderURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(folderName, isDirectory: true)
    }
    @MainActor private static func localSource() -> MediaSource? {
        SourceStore.shared.sources.first { $0.kind == .local }
    }
    private static var dirFile: RemoteFile {
        RemoteFile(id: "/" + folderName, name: folderName, path: "/" + folderName, isDir: true)
    }

    /// 首页出现时：建好文件夹；里面有东西但还没加进库就加，文件夹变过就扫一次
    @MainActor static func autoCheck() async {
        let root = folderURL
        let info: (has: Bool, mtime: Date?) = await Task.detached(priority: .utility) { () -> (has: Bool, mtime: Date?) in
            let fm = FileManager.default
            try? fm.createDirectory(at: root, withIntermediateDirectories: true)
            let items: [String] = ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).filter { !$0.hasPrefix(".") }
            let m = (try? fm.attributesOfItem(atPath: root.path))?[.modificationDate] as? Date
            return (!items.isEmpty, m)
        }.value
        guard info.has, let s = localSource() else { return }
        if let f = MusicStore.folder(s.id, dirFile) {
            guard f.k == .audiobook else { return }
            let stale: Bool = f.scannedAt.map { d in (info.mtime ?? .distantPast) > d } ?? true
            if stale { await MusicStore.books.scan(f) }
            return
        }
        if MusicStore.allFolders.contains(where: { $0.sourceId == s.id && $0.dir == nil }) { return }
        _ = MusicStore.books.addFolder(source: s, dir: dirFile, kind: .audiobook)
    }
}
