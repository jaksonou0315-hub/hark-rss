import SwiftUI
import UIKit

// MARK: - 1.23.272 有声书通道首页（按用户 2026-12-15 的 Ting 录屏 + 参考代码改版）
// 这里放首页用到的小零件：封面取色（AudiobookTint）、页面背景、今日收听统计（AudiobookListenLog）、有声书文件夹自动扫描。
// 规则：
//   - 取色不在 body 里做：后台用 ArtworkManager 的 thumb + AlbumLook.dominant 算，结果进 AlbumPaletteStore（已有的 Caches/album-palette.json）
//     和本类的内存表；换书时 0.45 秒交叉淡入。用户批准：只有有声书首页背景随「继续收听」那本书的封面主色变（静态径向渐变，不持续动画）。
//   - 今日收听只观察 MusicPlayer（playing + current），不改播放器；按天记秒数存 UserDefaults，只算有声书。

enum AudiobookTheme {
    static let fallbackAccent = Color(red: 0.25, green: 0.71, blue: 0.66)
}

// MARK: 封面主色（换书时交叉淡入）

@MainActor
final class AudiobookTint: ObservableObject {
    static let shared = AudiobookTint()
    @Published private(set) var accent: Color = AudiobookTheme.fallbackAccent
    /// 当前颜色对应的封面（nil = 还没定过）
    @Published private(set) var key: String?
    private var memo: [String: Color] = [:]

    private init() {}

    /// 在 .task 里调用（不要在 body 里）
    func update(_ cover: String?) async {
        let k: String = cover ?? ""
        if k == key { return }
        var c: Color = AudiobookTheme.fallbackAccent
        if !k.isEmpty {
            if let m = memo[k] {
                c = m
            } else if let p = await Self.palette(k) {
                let a: Color = Self.accent(p)
                memo[k] = a
                c = a
            }
        }
        if Task.isCancelled { return }
        if key == nil {
            accent = c
            key = k
        } else {
            withAnimation(.easeInOut(duration: 0.45)) {
                accent = c
                key = k
            }
        }
    }

    private static func palette(_ k: String) async -> AlbumPalette? {
        if let p = AlbumPaletteStore.cached(k) { return p }
        await AlbumPaletteStore.ready()
        if let p = AlbumPaletteStore.cached(k) { return p }
        guard let img = await ArtworkManager.shared.image(k, .thumb), let cg = img.cgImage else { return nil }
        let p: AlbumPalette? = await Task.detached(priority: .utility) { () -> AlbumPalette? in
            AlbumLook.dominant(cg)
        }.value
        if let p { AlbumPaletteStore.put(p, k) }
        return p
    }

    private nonisolated static func hsb(_ r: Double, _ g: Double, _ b: Double) -> (h: CGFloat, s: CGFloat, v: CGFloat) {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        UIColor(red: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return (h, s, v)
    }

    /// 主色提亮提饱和（同参考代码）；主色发灰时先找有颜色的次色
    nonisolated static func accent(_ p: AlbumPalette) -> Color {
        var cands: [[Double]] = [[p.r, p.g, p.b]]
        if let alts = p.alts { cands.append(contentsOf: alts) }
        var pick: (h: CGFloat, s: CGFloat, v: CGFloat) = hsb(p.r, p.g, p.b)
        for c in cands where c.count >= 3 {
            let x = hsb(c[0], c[1], c[2])
            if x.s >= 0.12 { pick = x; break }
        }
        if pick.s < 0.08 { return Color(white: 0.82) }
        let sat: Double = Double(min(pick.s * 1.4 + 0.15, 0.9))
        let bri: Double = Double(max(pick.v, 0.72))
        return Color(hue: Double(pick.h), saturation: sat, brightness: bri)
    }
}

/// 1.23.367 有声书首页背景照预览图：只用「继续收听」海报提取的颜色做整屏渐变，
/// 不是海报图本身。主色先压灰压暗保白字对比，上亮下深 + 一团同色光晕。
struct AudiobookHomeBackdrop: View {
    @ObservedObject private var tint = AudiobookTint.shared
    var body: some View {
        let c: Color = tint.accent
        let top: Color = c.mix(with: Color.white, by: 0.42).mix(with: MusicGlassTone.navy, by: 0.38)
        let mid: Color = c.mix(with: MusicGlassTone.navy, by: 0.55)
        let bottom: Color = c.mix(with: Color.black, by: 0.72)
        ZStack {
            LinearGradient(colors: [top, mid, bottom], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [c.opacity(0.38), Color.clear], center: UnitPoint(x: 0.5, y: 0.18), startRadius: 0, endRadius: 460)
            LinearGradient(colors: [Color.white.opacity(0.10), Color.clear, Color.black.opacity(0.28)],
                           startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.45), value: tint.key)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// 1.23.367 书籍封面盖一层比封面大一点的透明玻璃（照预览图/362 玻璃叠层）：
/// 玻璃只做 background + 高光边 overlay，不用 glassEffect 盖封面（309 教训）；
/// 长网格走静态面保滚动帧率，少量大卡传 live=true 走真 Glass.clear。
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
                if live {
                    MusicGlassSurface(shape: shape, tint: MusicGlassTone.deepPurple.opacity(0.22), clear: true)
                } else {
                    MusicRowStaticSurface(shape: shape)
                }
            }
            .overlay {
                shape.stroke(LinearGradient(
                    colors: [Color.white.opacity(0.70), Color.white.opacity(0.20), MusicGlassTone.pink.opacity(0.32)],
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
    var size: CGFloat = 32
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

/// 今日已听 / 连续天数两枚卡片（单独观察统计，分钟变了只重绘这里）
struct AudiobookStatChips: View {
    var accent: Color
    @ObservedObject private var log = AudiobookListenLog.shared

    var body: some View {
        HStack(spacing: 10) {
            todayChip
            streakChip
            Spacer(minLength: 0)
        }
    }

    private var todayChip: some View {
        let m: Int = log.todayMinutes
        let goal: Int = AudiobookListenLog.goalMinutes
        let v: Double = min(Double(m) / Double(goal), 1)
        return HStack(spacing: 10) {
            AudiobookRing(value: v, color: accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("今日已听 \(m) 分钟").font(.system(size: 13, weight: .semibold)).minimumScaleFactor(0.8).lineLimit(1)
                Text("目标 \(goal) 分钟").font(.system(size: 13)).minimumScaleFactor(0.8).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .musicGlass(18)
    }

    private var streakChip: some View {
        let n: Int = log.streak
        return HStack(spacing: 10) {
            Text("🔥").font(.subheadline)
                .frame(width: 32, height: 32)
                .background(Color.white.opacity(0.08), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("连续 \(n) 天").font(.system(size: 13, weight: .semibold)).minimumScaleFactor(0.8).lineLimit(1)
                Text("保持住").font(.system(size: 13)).minimumScaleFactor(0.8).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .musicGlass(18)
    }
}

// MARK: 书库筛选

enum AudiobookFilter: Int, CaseIterable, Identifiable {
    case all, listening, notStarted, finished
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .all: return "全部"
        case .listening: return "在听"
        case .notStarted: return "未开始"
        case .finished: return "已听完"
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
