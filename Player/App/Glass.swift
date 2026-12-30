import SwiftUI
import UIKit
import ImageIO
import Combine

/// 1.23.669 全局去掉顶部/底部色块：系统导航栏、TabBar、工具栏全透明，
/// 无背景色、无分割线；只在 App 启动时调一次。页面侧再叠 noBars669
/// 隐藏 SwiftUI toolbar 背景与 iOS 26 滚动边缘模糊条。
extension Color {
    /// 833 输入框选区/光标/选字手柄统一深蓝：根部 tint 白、电子书棕 tint
    /// 在浅底上选区高亮都近乎看不见（真机视频实证），输入框逐个钉此色。
    static let textSelection833 = Color(red: 0, green: 0.35, blue: 0.9)
}

enum ClearBars669 {
    static func apply() {
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.backgroundEffect = nil
        nav.shadowColor = .clear
        // 1.23.670 不写死白色标题：深色页白字、奶油浅色页（播客/电子书等
        // colorScheme .light）深字，颜色交给系统按页面外观决定，
        // 否则浅色页标题白字压奶油底看不见。去色块只去背景，不改字色。
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().compactScrollEdgeAppearance = nav

        let tab = UITabBarAppearance()
        tab.configureWithTransparentBackground()
        tab.backgroundEffect = nil
        tab.shadowColor = .clear
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let tool = UIToolbarAppearance()
        tool.configureWithTransparentBackground()
        tool.backgroundEffect = nil
        tool.shadowColor = .clear
        UIToolbar.appearance().standardAppearance = tool
        UIToolbar.appearance().scrollEdgeAppearance = tool
        UIToolbar.appearance().compactAppearance = tool
        UIToolbar.appearance().compactScrollEdgeAppearance = tool

        // 833 系统搜索框/UIKit 输入兜底选区色（SwiftUI 输入框另逐个钉 tint）
        UITextField.appearance().tintColor = .systemBlue
        UITextView.appearance().tintColor = .systemBlue
        UISearchBar.appearance().tintColor = .systemBlue
    }
}

/// 1.23.669 页面侧去色块：隐藏导航栏/TabBar/底栏背景，
/// iOS 26 滚动时顶部/底部自动出现的模糊渐变条一并关掉。
struct NoBars669: ViewModifier {
    func body(content: Content) -> some View {
        let v = content
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .tabBar)
            .toolbarBackground(.hidden, for: .bottomBar)
        if #available(iOS 26.0, *) {
            v.scrollEdgeEffectHidden(true, for: [.top, .bottom])
        } else {
            v
        }
    }
}

extension View {
    func noBars669() -> some View { modifier(NoBars669()) }

    /// 854 条件隐藏。C路850 诚实口径：SwiftUI 无「条件 hidden 保身份」API，
    /// if/else 分支套 hidden() 会换身份销毁保活页的导航栈/滚动/搜索词（593/790 明确要保活），
    /// 真卸载与保活不可兼得，此处降级为停活不卸载：opacity0 + 禁交互 + 禁控件 +
    /// 无障碍隐藏，渲染层仍在树上（玻璃/图片层可能仍合成），不再声称「退出渲染」。
    func hidden854(_ hide: Bool) -> some View {
        opacity(hide ? 0 : 1)
            .allowsHitTesting(!hide)
            .accessibilityHidden(hide)
            .environment(\.isEnabled, !hide)
    }
}

/// glass(in:) 本体：要读 colorScheme 分浅/深，所以走 ViewModifier。
private struct GlassMod758<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color?
    var interactive: Bool
    @Environment(\.colorScheme) private var scheme758
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            // 1.23.322 透明清玻璃不要毛玻璃；浅色页无显式 tint 补淡灰，免得白底上看不见玻璃
            content.glassEffect(Glass.clear.tint(tint ?? (scheme758 == .light ? Color.black.opacity(0.04) : nil)).interactive(interactive), in: shape)
        } else {
            // 旧系统回退：深色页无 tint 用中性深灰压住 material 不发白（1001 去海军蓝）；
            // 浅色页淡灰面 + 灰边（同 GlassPane flat 口径）；显式 tint 保持原 0.16 压法
            content.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(scheme758 == .light ? Color.black.opacity(0.10) : Color.white.opacity(0.18), lineWidth: 0.7))
                .background(shape.fill(tint.map { $0.opacity(0.16) } ?? (scheme758 == .light ? Color.black.opacity(0.04) : NeutralGray1001.mid.opacity(0.16))))
        }
    }
}

extension View {
    /// 液态玻璃 2.0：iOS 26 真 Glass.clear 透明清玻璃（玻璃在内容之下），旧系统才回退 Material。
    /// 浅色页（白底/奶油底）无显式 tint 时补淡灰 tint + 灰边（同 GlassPane/FrostPane 口径），
    /// 深色页保持原样（无 tint 清玻璃 / 回退中性灰压底，1001）。
    func glass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassMod758(shape: shape, tint: tint, interactive: interactive))
    }

    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        }
    }

    /// 1.23.443 点击区扩到约 44pt、视觉和布局不变（HIG 最低命中区）：
    /// 先 padding 撑大、contentShape 定形、再负 padding 收回布局尺寸，
    /// 只扩大可点范围，圆钮/图标本身大小位置不动。pad 按原尺寸差的一半给。
    func hit44(_ pad: CGFloat = 8) -> some View {
        self.padding(pad).contentShape(Rectangle()).padding(-pad)
    }

    @ViewBuilder
    func minimizingTabBar870() -> some View {
        if #available(iOS 26.0, *) {
            // 870 恢复底栏下滑收回（用户选）：684 曾改 .never 始终展开，
            // 现回 onScrollDown——下滑看内容时底栏缩成只剩选中项圆钮、
            // 回滑展开；听歌时迷你条附件位随之变 inline 紧凑版
            // （MusicAccessoryBar placement 口径不变）。searchTabSelection
            // 保留：搜索仍是右侧独立圆形按钮（同 1.23.150 口径）。
            self.tabBarMinimizeBehavior(.onScrollDown).tabViewSearchActivation(.searchTabSelection)
        } else {
            self
        }
    }
}

/// 1.23.443 纯图标按钮的 VoiceOver 标签：共享圆钮助手只拿到 SF Symbol 名，
/// 按符号名给中文标签，避免纯图标按钮读不出用途。未知符号回退「按钮」，
/// 调用点能写具体语义时仍应直接写 accessibilityLabel 覆盖。
enum IconA11y443 {
    static func label(_ symbol: String) -> String {
        switch symbol {
        case "play.fill", "play": return "播放"
        case "pause.fill", "pause": return "暂停"
        case "stop.fill": return "停止"
        case "backward.fill", "backward.end.fill": return "上一首"
        case "forward.fill", "forward.end.fill": return "下一首"
        case "gobackward", "gobackward.15": return "后退15秒"
        case "goforward", "goforward.15": return "前进15秒"
        case "gobackward.10": return "后退10秒"
        case "goforward.10": return "前进10秒"
        case "gobackward.30": return "后退30秒"
        case "goforward.30": return "前进30秒"
        case "heart", "heart.fill": return "收藏"
        case "star", "star.fill": return "评分"
        case "bookmark", "bookmark.fill": return "书签"
        case "ellipsis", "ellipsis.circle", "ellipsis.circle.fill": return "更多"
        case "chevron.left": return "返回"
        case "chevron.right": return "前进"
        case "chevron.down": return "收起"
        case "chevron.up": return "展开"
        case "xmark", "xmark.circle.fill": return "关闭"
        case "plus", "plus.circle", "plus.circle.fill": return "添加"
        case "minus", "minus.circle": return "减少"
        case "magnifyingglass": return "搜索"
        case "gearshape", "gearshape.fill", "slider.horizontal.3": return "设置"
        case "square.and.arrow.up": return "分享"
        case "trash", "trash.fill": return "删除"
        case "pencil", "square.and.pencil": return "编辑"
        case "checkmark", "checkmark.circle.fill": return "完成"
        case "list.bullet", "list.bullet.rectangle": return "列表"
        case "square.grid.2x2", "square.grid.2x2.fill", "square.grid.3x3": return "网格"
        case "shuffle": return "随机播放"
        case "repeat", "repeat.1": return "循环播放"
        case "speaker.wave.2", "speaker.wave.2.fill", "speaker.wave.3.fill": return "音量"
        case "speaker.slash", "speaker.slash.fill": return "静音"
        case "airplayaudio", "airplayvideo": return "隔空播放"
        case "moon", "moon.fill": return "夜间模式"
        case "sun.max", "sun.max.fill": return "日间模式"
        case "textformat.size", "textformat": return "字号"
        case "book", "book.fill", "books.vertical": return "目录"
        case "headphones": return "听书"
        case "timer", "clock", "clock.fill": return "定时"
        case "arrow.down", "arrow.down.circle": return "下载"
        case "arrow.up", "arrow.up.circle": return "上传"
        case "arrow.clockwise": return "刷新"
        case "arrow.left": return "返回"
        case "arrow.right": return "前进"
        case "eye", "eye.fill": return "查看"
        case "eye.slash": return "隐藏"
        case "info.circle": return "详情"
        case "questionmark.circle": return "帮助"
        case "person", "person.fill", "person.circle": return "我的"
        case "house", "house.fill": return "主页"
        case "music.note", "music.note.list": return "音乐"
        case "radio", "antenna.radiowaves.left.and.right": return "电台"
        case "mic", "mic.fill": return "语音"
        case "camera", "photo", "photo.on.rectangle": return "图片"
        case "folder", "folder.fill": return "文件夹"
        case "doc", "doc.text": return "文档"
        case "link": return "链接"
        case "qrcode": return "扫码"
        case "calendar": return "日历"
        case "bell", "bell.fill": return "通知"
        case "lock", "lock.fill": return "锁定"
        case "lock.open", "lock.open.fill": return "解锁"
        case "wand.and.stars", "sparkles": return "智能"
        case "paintpalette", "paintpalette.fill": return "上色"
        case "crop": return "裁剪"
        case "character.book.closed", "character": return "翻译"
        case "rectangle.split.2x1", "rectangle.split.2x1.fill": return "双页"
        case "arrow.left.arrow.right": return "切换"
        case "arrow.up.arrow.down": return "排序"
        case "line.3.horizontal.decrease.circle", "line.3.horizontal.decrease": return "筛选"
        case "square.stack", "square.stack.fill": return "书架"
        case "checkmark.seal", "checkmark.seal.fill": return "已完成"
        case "exclamationmark.triangle", "exclamationmark.circle": return "提醒"
        case "waveform": return "波形"
        case "crown.fill": return "排行榜"
        case "chevron.up.chevron.down": return "选择"
        case "speaker.fill": return "音量"
        case "film", "film.stack": return "影视"
        case "dot.radiowaves.left.and.right", "dot.radiowaves.up.forward": return "广播"
        case "captions.bubble", "text.bubble", "text.quote": return "字幕"
        case "arrow.down.circle.fill": return "下载"
        case "highlighter": return "划线"
        case "book.pages": return "阅读"
        case "chart.bar.xaxis": return "统计"
        case "play.circle.fill": return "播放"
        case "pause.circle.fill": return "暂停"
        case "person.wave.2": return "声音"
        case "moon.zzz": return "助眠"
        case "tag": return "标签"
        case "target": return "目标"
        case "note.text": return "笔记"
        default: return "按钮"
        }
    }
}

/// 1.23.309 不再用 GlassEffectContainer 包内容卡片：真机证明容器会把玻璃合并层
/// 盖到卡片文字/图标之上折射（收藏六格、排行榜行、歌手常听行整片模糊看不清）。
/// 容器只适合玻璃本身就是元素（工具栏圆钮组）的场景；内容卡片各自 glassEffect
/// 做 background、内容在玻璃之上，才是正确层级。此处直通，保留调用点结构。
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    var body: some View { content }
}

/// 1.23.447 深色页背景统一：中性深海军蓝（#171937 → 更深），不再跟封面色、不再极光渐变/光晕。
/// 白底统一后文件源/服务器/设置等浅色页走 whitePage758/sourcePage759 纯白，不再用它；
/// 这里只剩深色页兜底/占位底。封面/海报本体、漫画纸底、电子书奶油底不受影响（不在这里）。
enum NeutralNavy447 {
    static let top = Color(red: 0.090, green: 0.098, blue: 0.216)    // #171937
    static let mid = Color(red: 0.063, green: 0.071, blue: 0.169)    // #10122B
    static let bottom = Color(red: 0.027, green: 0.031, blue: 0.094) // #070818
    static var gradient: LinearGradient {
        LinearGradient(stops: [.init(color: top, location: 0),
                               .init(color: mid, location: 0.55),
                               .init(color: bottom, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// 1001 影视无海报兜底 / 海报占位 / 旧系统玻璃压底：中性深灰→近黑渐变
/// （黑玻璃口径），不再海军蓝。NeutralNavy447 保留给景/电子书作者页等
/// 原深底页，本批不改；直播自有蓝黑底也不走这里。
enum NeutralGray1001 {
    static let top = Color(white: 0.16)    // #292929
    static let mid = Color(white: 0.10)    // #1A1A1A
    static let bottom = Color(white: 0.04) // #0A0A0A
    static var gradient: LinearGradient {
        LinearGradient(stops: [.init(color: top, location: 0),
                               .init(color: mid, location: 0.55),
                               .init(color: bottom, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// 全屏中性海军蓝背景层（静态，不参与排版、不挡手势）
struct NeutralNavyBackdrop: View {
    var body: some View {
        NeutralNavy447.gradient
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct AuroraBackground: View {
    // 1.23.447 极光背景全清：深色页中性深海军蓝渐变（名字保留；白底页勿挂，会盖白底）
    var body: some View { NeutralNavyBackdrop() }
}

/// Poster sizes (same defaults as OmniPlay: TMDB w500 file kept as downloaded, decoded to 640 px for display).
/// The old 设置 › 海报保存质量 picker is gone (1.22.30).
enum PosterSpec {
    /// cards and the detail poster are ≤ ~320 pt, so 640 px covers Retina
    static let displayPixel = 640
    static let backdropPixel = 1400
    /// one-time: drop posters saved under the old quality setting (300–600 px re-encodes) so they come back as w500 originals
    static func migrateFromQualitySetting() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "poster.w500original") else { return }
        d.set(true, forKey: "poster.w500original")
        d.removeObject(forKey: "posterQuality")
        guard !((try? FileManager.default.contentsOfDirectory(atPath: PosterCache.dir.path)) ?? []).isEmpty else { return }
        PosterCache.clearDisk()
        ScanLog.log(.info, "海报改为固定 w500 原图，旧质量设置下保存的海报已清除，后台重新下载")
    }
}

extension Notification.Name {
    /// object: the poster URL whose file just landed on disk. Only the card showing that URL reloads.
    static let posterReady = Notification.Name("hark.posterReady")
}

/// 1.23.69：每张海报一条自己的通道。以前全局广播，每下完一张，屏幕上所有格子都被叫醒比对一次。
@MainActor
enum PosterBus {
    private static var subs: [URL: PassthroughSubject<URL, Never>] = [:]
    static func channel(_ u: URL?) -> AnyPublisher<URL, Never> {
        guard let u else { return Empty().eraseToAnyPublisher() }
        if let s = subs[u] { return s.eraseToAnyPublisher() }
        let s = PassthroughSubject<URL, Never>(); subs[u] = s
        return s.eraseToAnyPublisher()
    }
    static func ready(_ u: URL) {
        guard let s = subs.removeValue(forKey: u) else { return }   // 没有格子在等这张就什么都不做
        s.send(u)
    }
}

/// Poster loader: memory cache → own disk cache (Caches/posters, w500 files that survive relaunch)
/// → network (shared in-flight loads, retries). Disk hits show on the first frame after launch like Infuse/VidHub.
@MainActor
final class PosterCache {
    static let shared = PosterCache()
    /// a 640 px poster is ~1 MB decoded; 300 of them keeps two or three screens of a wall without eating an iPhone's RAM
    private let mem: NSCache<NSURL, UIImage> = { let c = NSCache<NSURL, UIImage>(); c.countLimit = 300; c.totalCostLimit = 256 << 20; return c }()
    private var inflight: [URL: Task<UIImage?, Never>] = [:]
    /// disk decodes shared by every card asking for the same file; cancelled when no card is waiting any more
    private var decoding: [URL: (task: Task<UIImage?, Never>, waiters: Int)] = [:]
    private var prefetchGen = 0
    func clearMemory() { mem.removeAllObjects() }
    /// 1.23.75 退到后台：内存里的海报降到 40 MB，系统就不容易把我们杀掉（以前切出去再回来要重新启动）；回前台恢复，磁盘缓存还在，海报很快回来
    private init() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                PosterCache.shared.mem.totalCostLimit = 40 << 20
                URLCache.shared.memoryCapacity = 0
            }
        }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PosterCache.shared.mem.totalCostLimit = 256 << 20; URLCache.shared.memoryCapacity = 64 << 20 }
        }
        nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PosterCache.shared.mem.removeAllObjects() }
        }
    }
    nonisolated static let dir: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("posters", isDirectory: true)
    nonisolated static func clearDisk() {
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: u) }
    }
    /// Own session so on-screen posters don't queue behind background precache / TMDB API calls on URLSession.shared.
    nonisolated static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = nil                      // we keep our own copies; no need to store bodies twice
        c.httpMaximumConnectionsPerHost = 8
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()
    /// Background precache lane: few connections, low priority, so on-screen posters always go first.
    nonisolated static let bgSession: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = nil
        c.httpMaximumConnectionsPerHost = 2
        c.timeoutIntervalForRequest = 30
        c.networkServiceType = .background
        return URLSession(configuration: c)
    }()
    nonisolated static func isBackdrop(_ u: URL) -> Bool { u.absoluteString.contains("/w1280") || u.absoluteString.contains("/w780") }
    nonisolated static func maxPixel(_ u: URL) -> Int { isBackdrop(u) ? PosterSpec.backdropPixel : PosterSpec.displayPixel }
    nonisolated static func networkURL(_ u: URL) -> URL { viaProxy(u, Hosts.proxied) }
    /// V11 TMDB 图片直连失败就改走 https://wsrv.nl/?url=…，记住哪个能用（存 UserDefaults）
    final class Hosts: @unchecked Sendable {
        private static let lock = NSLock()
        private static var v = UserDefaults.standard.bool(forKey: "img.wsrv")
        static var proxied: Bool {
            get { lock.lock(); defer { lock.unlock() }; return v }
            set { lock.lock(); let ch = v != newValue; v = newValue; lock.unlock(); if ch { UserDefaults.standard.set(newValue, forKey: "img.wsrv") } }
        }
    }
    nonisolated static func proxyable(_ u: URL) -> Bool { (u.host ?? "").hasSuffix("tmdb.org") }
    nonisolated static func viaProxy(_ u: URL, _ on: Bool) -> URL {
        guard on, proxyable(u), let q = u.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let p = URL(string: "https://wsrv.nl/?url=" + q) else { return u }
        return p
    }
    nonisolated static func file(_ u: URL) -> URL {
        // FNV-1a 64 of the URL string: stable across launches (Hasher is seeded per process)
        var h: UInt64 = 0xcbf29ce484222325
        for b in u.absoluteString.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return dir.appendingPathComponent(String(h, radix: 16) + ".jpg")
    }
    /// Decode straight to display size (ImageIO thumbnail) instead of full decode + preparingForDisplay.
    nonisolated static func downsample(_ d: Data, maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
    /// Disk → display-size image. A file that no longer decodes is deleted so the next load downloads it again.
    /// V12 本地 NFO 图片另存一份在 Application Support（系统清 Caches 后从这里补回，不用重读网盘）
    nonisolated static let durableDir: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("nfo-images", isDirectory: true)
    nonisolated static func durable(_ u: URL) -> URL { durableDir.appendingPathComponent(file(u).lastPathComponent) }
    nonisolated static func readDisk(_ u: URL) -> UIImage? {
        let f = file(u)
        var data = try? Data(contentsOf: f)
        if data == nil, !(u.scheme ?? "").hasPrefix("http"), let b = try? Data(contentsOf: durable(u)) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? b.write(to: f, options: .atomic)
            data = b
        }
        guard let d = data else { return nil }
        if let img = downsample(d, maxPixel: maxPixel(u)) { return img }
        try? FileManager.default.removeItem(at: f)
        ScanLog.fail(.poster, "本地图片损坏，已删除等待重下：\(u.absoluteString)")
        return nil
    }
    nonisolated static func onDisk(_ u: URL) -> Bool {
        FileManager.default.fileExists(atPath: file(u).path) || (!(u.scheme ?? "").hasPrefix("http") && FileManager.default.fileExists(atPath: durable(u).path))
    }
    /// Network fetch → display-size image; the validated file goes to disk. Never touches the memory cache.
    nonisolated static func fetch(_ u: URL, attempts: Int = 3, background: Bool = false) async -> UIImage? {
        for attempt in 0..<attempts {
            if Task.isCancelled { return nil }
            // V11 奇数次重试换另一条路（直连 ↔ wsrv.nl），成功的那条记下来以后优先
            let useProxy = attempt % 2 == 0 ? Hosts.proxied : !Hosts.proxied
            var r = URLRequest(url: viaProxy(u, useProxy), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            r.setValue("image/*", forHTTPHeaderField: "Accept")
            r.networkServiceType = background ? .background : .responsiveData
            if let (d, resp) = try? await (background ? bgSession : session).data(for: r),
               (resp as? HTTPURLResponse).map({ $0.statusCode < 400 }) ?? true,
               let img = downsample(d, maxPixel: maxPixel(u)) {
                // posters / stills: keep the w500 (w300) bytes as downloaded; hero backdrops re-encoded at display size
                let out: Data? = isBackdrop(u) ? img.jpegData(compressionQuality: 0.85) : d
                if let out {
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try? out.write(to: file(u), options: .atomic)
                }
                if proxyable(u), useProxy != Hosts.proxied { Hosts.proxied = useProxy }
                ScrapeFailures.shared.clear(.image(u))
                Task { @MainActor in PosterBus.ready(u) }
                return img
            }
            if attempt == attempts - 1 { ScanLog.fail(.poster, "下载失败（\(attempts) 次）：\(networkURL(u).absoluteString)") }
            if attempt < attempts - 1 { try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 800_000_000) }
        }
        return nil
    }
    func cached(_ u: URL) -> UIImage? { mem.object(forKey: u as NSURL) }
    /// 796 开屏已解码的 hero 图种进内存缓存：首页 PosterImage 首帧同步命中，不出占位
    func seed796(_ img: UIImage, _ u: URL) { if cached(u) == nil { remember(img, u) } }
    private func remember(_ img: UIImage, _ u: URL) {
        mem.setObject(img, forKey: u as NSURL, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4))
    }
    /// Memory or disk only, no network. Concurrent asks for one file share a single background decode;
    /// when every asking card has scrolled away (its task cancelled) the decode is cancelled too.
    func loadLocal(_ u: URL) async -> UIImage? {
        if let i = cached(u) { return i }
        let t: Task<UIImage?, Never>
        if let d = decoding[u] {
            t = d.task
            decoding[u] = (t, d.waiters + 1)
        } else {
            t = Task.detached(priority: .userInitiated) { Task.isCancelled ? nil : PosterCache.readDisk(u) }
            decoding[u] = (t, 1)
        }
        let img = await withTaskCancellationHandler {
            await t.value
        } onCancel: {
            Task { @MainActor in PosterCache.shared.dropWaiter(u, t, cancel: true) }
        }
        if !Task.isCancelled { dropWaiter(u, t, cancel: false) }
        if let img, cached(u) == nil { remember(img, u) }
        return img
    }
    private func dropWaiter(_ u: URL, _ t: Task<UIImage?, Never>, cancel: Bool) {
        guard let d = decoding[u], d.task == t else { return }
        if d.waiters <= 1 {
            decoding[u] = nil
            if cancel { t.cancel() }
        } else {
            decoding[u] = (t, d.waiters - 1)
        }
    }
    func load(_ u: URL) async -> UIImage? {
        if let i = await loadLocal(u) { return i }
        if Task.isCancelled { return nil }
        if let t = inflight[u] { return await t.value }
        let t = Task.detached(priority: .userInitiated) { await PosterCache.fetch(u) }
        inflight[u] = t
        let img = await t.value
        inflight[u] = nil
        if let img { remember(img, u) }
        return img
    }
    /// Launch: decode the first screens' posters from disk into memory before the shelves draw them.
    func warm(_ urls: [URL]) async {
        let list = urls.filter { cached($0) == nil }
        let imgs = await withTaskGroup(of: (URL, UIImage?).self) { g -> [(URL, UIImage?)] in
            var out: [(URL, UIImage?)] = [], it = list.makeIterator(), running = 0
            while running < 4, let u = it.next() { g.addTask { (u, PosterCache.readDisk(u)) }; running += 1 }
            while let r = await g.next() {
                out.append(r)
                if let u = it.next() { g.addTask { (u, PosterCache.readDisk(u)) } }
            }
            return out
        }
        for (u, i) in imgs { if let i { remember(i, u) } }
    }
    /// Next screen of a poster wall: read + decode up to 240 saved posters into memory on a low-priority lane
    /// (disk only, no network). A newer call (sort / search / scroll changed) makes the older one stop.
    func prefetch(_ urls: [URL]) {
        prefetchGen += 1
        let gen = prefetchGen
        var seen = Set<URL>()
        let list = urls.prefix(240).filter { seen.insert($0).inserted && cached($0) == nil }
        guard !list.isEmpty else { return }
        Task(priority: .utility) { @MainActor in
            var i = 0
            while i < list.count {
                guard gen == self.prefetchGen else { return }
                let chunk = list[i..<min(i + 2, list.count)].filter { self.cached($0) == nil && self.decoding[$0] == nil }
                i += 2
                guard !chunk.isEmpty else { continue }
                let got = await withTaskGroup(of: (URL, UIImage?).self) { g -> [(URL, UIImage?)] in
                    for u in chunk { g.addTask(priority: .utility) { (u, PosterCache.onDisk(u) ? PosterCache.readDisk(u) : nil) } }
                    var out: [(URL, UIImage?)] = []
                    for await r in g { out.append(r) }
                    return out
                }
                guard gen == self.prefetchGen else { return }
                for (u, img) in got { if let img, self.cached(u) == nil { self.remember(img, u) } }
            }
        }
    }
}

/// Episode thumbnail: 单集缩略图 → TMDB 横屏海报 (also when the still fails to load) → 竖版海报 on 中性深灰底（1001）。
struct EpisodeThumb: View {
    var still: URL?
    var backdrop: URL?
    var poster: URL?
    var title: String = ""
    var body: some View {
        if let main = still ?? backdrop {
            PosterImage(url: main, title: title, fallback: still != nil ? (backdrop ?? poster) : poster)
        } else if let poster {
            ZStack {
                // 1001 背景不用模糊封面色：中性深灰垫底（原海军蓝），竖版海报本体保留
                NeutralGray1001.gradient
                PosterImage(url: poster, title: title).aspectRatio(2 / 3, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)).padding(.vertical, 6)
            }
            .clipped()
        } else {
            PosterImage(url: nil, title: title)
        }
    }
}

struct PosterImage: View {
    var url: URL?
    var title: String
    /// shown instead when `url` can't be loaded (e.g. an episode still that 404s → the show's backdrop)
    var fallback: URL? = nil
    /// 1003 iPad hero 完整显示不裁头：true 时 scaledToFit（默认 fill，其余调用点不变）
    var fit1003 = false
    @State private var image: UIImage?
    var body: some View {
        let img = image ?? url.flatMap { PosterCache.shared.cached($0) }
        Group {
            if let img {
                // fill the frame but never spill past it: Color sizes to the proposed frame, the image is an overlay
                Color.clear.overlay { Image(uiImage: img).resizable().aspectRatio(contentMode: fit1003 ? .fit : .fill).allowsHitTesting(false) }.clipped()
            } else {
                ZStack {
                    LinearGradient(colors: [NeutralGray1001.top, NeutralGray1001.bottom], startPoint: .top, endPoint: .bottom) // 1001 占位底中性深灰（原海军蓝）
                    VStack(spacing: 6) {
                        Image(systemName: "film").font(.title2)
                        Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center).lineLimit(3).padding(.horizontal, 6)
                    }
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let c = PosterCache.shared.cached(url) { if image !== c { image = c }; return }
            // saved copy on disk: show at once, no fade
            if let d = await PosterCache.shared.loadLocal(url) { image = d; return }
            if Task.isCancelled { return }
            image = nil
            // 3 automatic failures in a row: stop asking the network for it (刮削失败账本); still show the fallback
            if ScrapeFailures.shared.blocked(.image(url)) {
                if let fallback, let f = await loadFallback(fallback) { image = f }
                return
            }
            // a failed load (busy network while matching) retries while the tile stays on screen
            for (n, wait) in ([0, 3, 8, 20, 45] as [UInt64]).enumerated() {
                if wait > 0 { try? await Task.sleep(nanoseconds: wait * 1_000_000_000) }
                if Task.isCancelled { return }
                if let i = await PosterCache.shared.load(url) {
                    MenuGate.after("poster." + url.absoluteString) { withAnimation(.easeOut(duration: 0.2)) { image = i } }
                    return
                }
                if Task.isCancelled { return }
                // first try failed: show the fallback meanwhile; a later success still replaces it
                if n == 0, let fallback, image == nil, let f = await loadFallback(fallback) {
                    withAnimation(.easeOut(duration: 0.2)) { image = f }
                    break
                }
            }
            if !Task.isCancelled { ScrapeFailures.shared.fail(.image(url)) }
        }
        // a background download finished for this very URL: reload just this card, not the whole wall
        .onReceive(PosterBus.channel(url)) { u0 in
            // 1.23.69：已经有图就不换（以前后台预缓存每下完一张都把格子重绘一次，长按菜单开着时就会被弹回顶部）
            let u = u0
            guard u == url, image == nil, PosterCache.shared.cached(u) == nil else { return }
            Task {
                guard let i = await PosterCache.shared.loadLocal(u) else { return }
                MenuGate.after("poster." + u.absoluteString) { if image == nil { withAnimation(.easeOut(duration: 0.2)) { image = i } } }
            }
        }
    }

    private func loadFallback(_ u: URL) async -> UIImage? {
        if ScrapeFailures.shared.blocked(.image(u)) { return await PosterCache.shared.loadLocal(u) }
        if let i = await PosterCache.shared.load(u) { return i }
        if !Task.isCancelled { ScrapeFailures.shared.fail(.image(u)) }
        return nil
    }
}

/// 1.23.669 顶部自加渐变/磨砂遮挡删除：只关 iOS 26 滚动边缘模糊，
/// 不再铺海军蓝渐变或玻璃色块，背景直接透到顶（签名保留兼容调用方）。
struct PosterTopFade: ViewModifier {
    var cover: String?
    var blur = false
    var hidden = false
    func body(content: Content) -> some View {
        content.modifier(HideTopEdge())
    }
    static func dark(_ c: UIColor?) -> Color { NeutralGray1001.top }   // 1001 去海军蓝（当前无调用方）
}

private struct HideTopEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.scrollEdgeEffectHidden(true, for: [.top, .bottom]) } else { content }
    }
}

extension View {
    func posterTopFade(_ cover: String?, blur: Bool = false, hidden: Bool = false) -> some View { modifier(PosterTopFade(cover: cover, blur: blur, hidden: hidden)) }
    /// 1.23.116 大海报页去掉 iOS 26 顶部滚动边缘模糊
    func hideTopEdge() -> some View { modifier(HideTopEdge()) }
}

// MARK: - 1.23.122 全局玻璃（液态玻璃 2.0 真清玻璃，旧系统才回退 Material）
// 新写的 Form / List：Group { … }.glassRows()，白底页配 whitePage758()/sourcePage759()，
// 深色页才配 glassPage()（海军蓝底）。
extension View {
    /// 763 列表行：浅灰卡底 #F6F6F9 + 细分隔线（行自己写了 listRowBackground 的以行为准）
    func glassRows() -> some View {
        modifier(GlassRowsMod())
    }
    /// 1.23.129 深色 Form / List 页背景：铺深色底，去掉系统灰底。
    /// 1.23.447 默认分支极光/封面色全清，改中性深海军蓝；music / unified 路由保留
    /// （音乐背景本体在音乐文件里统一处理）。白底页不要用它，走 whitePage758/sourcePage759。
    func glassPage(music: Bool = false, unified: Bool = false) -> some View {
        // 849 深底钉深色：原只铺海军蓝底不钉环境，从白页/浅色页呈现时
        // primary/secondary 仍是深字 → 深底黑字（843 同类）。底与字同侧。
        scrollContentBackground(.hidden)
            .background { if unified { MusicUnifiedBackdrop() } else if music { MusicBackdrop() } else { NeutralNavyBackdrop() } }
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
    }
    /// 1.23.129 深色页公用背景（ScrollView / VStack 页面用）：海军蓝底；白底页走 whitePage758
    func appBackground() -> some View {
        // 849 同 glassPage：深海军蓝底钉深色环境，浅色页呈现不黑字压深底
        background { AuroraBackground() }
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
    }
}

/// 1.23.140 全 App 统一「透明玻璃」：液态玻璃 2.0，iOS 26 一律真 Glass.clear 清玻璃
/// （独立卡片 stroke: true 与 Form 分组行 stroke: false 行玻璃都是），玻璃做背景在内容之下；
/// 更早系统才退回静态深色面。以前的 ultraThinMaterial 在深色背景上发灰（用户 IMG_5150/5151）。
struct GlassPane<S: Shape>: View {
    var shape: S
    var stroke = true
    @Environment(\.colorScheme) private var scheme758   // 758 白底页玻璃改淡灰 tint/灰边，深色页不变
    // 独立卡片加细白渐变边 + 中性投影（Form 分组行 stroke: false 不加，免得每行一条光边）；
    // 行玻璃同为真 Glass.clear，只是不加边/投影。
    var body: some View {
        ZStack {
            if #available(iOS 26.0, *) {
                Color.clear.glassEffect(Glass.clear.tint(scheme758 == .light ? Color.black.opacity(0.04) : NeutralGray1001.top.opacity(0.10)), in: shape) // 758 浅色淡灰/深色海军蓝
            } else { flat }
        }
        .overlay {
            if stroke {
                shape.stroke(LinearGradient(colors: scheme758 == .light
                                                ? [.black.opacity(0.10), .black.opacity(0.04), .black.opacity(0.08)]
                                                : [.white.opacity(0.30), .white.opacity(0.06), .white.opacity(0.18)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.7)
            }
        }
        .shadow(color: stroke ? Color.black.opacity(scheme758 == .light ? 0.06 : 0.18) : .clear, radius: 14) // 1.23.447 去青色光晕，改中性投影
    }
    @ViewBuilder private var flat: some View {
        // 仅 iOS<26 回退：静态深色面，不用 Material 模拟（长列表逐行采样贵且雾面）
        // 1001 中性深灰 + 一点白压底（原海军蓝），保证在深底上仍有层次
        if scheme758 == .light { shape.fill(Color.black.opacity(0.04)) }
        else {
            shape.fill(NeutralGray1001.top.opacity(0.32))
            shape.fill(Color.white.opacity(0.05))
        }
    }
}

/// 763 列表行：白底页（isWhitePage758 标记）浅灰卡底 #F6F6F9 + 细分隔线（和文件源卡片同色）；
/// 深色页保持玻璃底。行自己写了 listRowBackground 的以行为准。
struct GlassRowsMod: ViewModifier {
    @Environment(\.isWhitePage758) private var whitePage
    @Environment(\.isSheetGlass787) private var glass787   // 934 音乐弹窗统一分组卡
    func body(content: Content) -> some View {
        if whitePage {
            // 白底页：浅灰卡底 + 细分隔线
            content
                .listRowBackground(SourceInk759.card)
                .listRowSeparatorTint(SourceInk759.divider)
        } else if glass787 {
            // 934 同播放菜单 sheetGroupGlass：白 7.5% 无描边、分隔白 10%、边距 16
            content
                .listRowBackground(Color.white.opacity(0.075))
                .listRowSeparatorTint(Color.white.opacity(0.10))
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        } else {
            // 深色页（音乐、有声书等）：原来的玻璃底
            content.listRowBackground(GlassPane(shape: Rectangle(), stroke: false))
        }
    }
}
