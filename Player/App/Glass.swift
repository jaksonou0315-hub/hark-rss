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
/// 白底统一后文件源/服务器/设置等浅色页走 whitePage758/sourcePage759 纯白，不再用它。
/// 保留在用：电子书作者页（YUELibraryView）整屏底仍走 NeutralNavy447.gradient，
/// 本批死代码清理不删它；其余零引用海军蓝背景件已删。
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
/// （黑玻璃口径），不再海军蓝。NeutralNavy447 保留给电子书作者页
/// （YUELibraryView 在用），本批不改；直播自有蓝黑底也不走这里。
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

/// Poster sizes (same defaults as OmniPlay: TMDB w500 file kept as downloaded, decoded to 640 px for display).
/// The old 设置 › 海报保存质量 picker is gone (1.22.30).
enum PosterSpec {
    /// cards and the detail poster are ≤ ~320 pt, so 640 px covers Retina
    static let displayPixel = 640
    /// 1023 M9 档位分清：w780（posterHi，hero 手机全宽 440pt×3≈1320px 的源图上限）
    /// 解码上限 1170 不再和 backdrop 混档；w1280 backdrop / iPad hero 上限 1920
    /// （原 1400 在 iPad 全宽下发糊）；original（logo）1024（原落 displayPixel 640）。
    /// 上限只放行源图已有的像素，不放大；w780 源本身 780 宽仍是 hero 清晰度上限，
    /// 要更清需上游给 w1280 poster（Metadata posterHi，不在本批文件内）。
    static let hiPixel1023 = 1170
    static let backdropPixel = 1920
    static let originalPixel1023 = 1024
    /// 1023 Low 单图体积上限：超限不落盘不解码（海报 15MB / backdrop·original 25MB）
    static let maxBytes1023 = 15 << 20
    static let maxBackdropBytes1023 = 25 << 20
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
    /// 1023 M16 海报磁盘缓存已清：背景引擎层据此清旧帧并按当前海报重喂，
    /// 不再出现「清了缓存背景还是旧色」。tone 内存表在 DetailView，不在此列。
    static let posterCacheCleared1023 = Notification.Name("hark.posterCacheCleared1023")
}

/// 1.23.69：每张海报一条自己的通道。以前全局广播，每下完一张，屏幕上所有格子都被叫醒比对一次。
/// 1023 M20 订阅只增不减修复：通道键走 canonical（剥 api_key，同图不同令牌一条通道）；
/// ready 发送后即删（原有）；格子拿到图后 done() 主动删；总数封顶 384 按建序淘汰最旧
/// （被淘汰的格子还有自身重试环兜底，不会永久占位），字典不再随滚动无限涨。
@MainActor
enum PosterBus {
    private static var subs: [URL: PassthroughSubject<URL, Never>] = [:]
    private static var order1023: [URL] = []
    private static let cap1023 = 384
    static func channel(_ u: URL?) -> AnyPublisher<URL, Never> {
        guard let u else { return Empty().eraseToAnyPublisher() }
        let k = PosterCache.canonical1023(u)
        if let s = subs[k] { return s.eraseToAnyPublisher() }
        let s = PassthroughSubject<URL, Never>(); subs[k] = s; order1023.append(k)
        while subs.count > cap1023, let old = order1023.first {
            order1023.removeFirst()
            if old != k { subs[old] = nil }
        }
        return s.eraseToAnyPublisher()
    }
    static func ready(_ u: URL) {
        let k = PosterCache.canonical1023(u)
        guard let s = subs.removeValue(forKey: k) else { return }   // 没有格子在等这张就什么都不做
        order1023.removeAll { $0 == k }
        s.send(k)
    }
    /// 格子已拿到这张图（磁盘/网络/fallback 主图）：通道使命结束，立即回收。
    /// 同 URL 另一格子若还在等，失去唤醒但自身 task 重试环仍在，且图已落盘可 loadLocal。
    static func done1023(_ u: URL) {
        let k = PosterCache.canonical1023(u)
        subs[k] = nil
        order1023.removeAll { $0 == k }
    }
    static func reset1023() { subs = [:]; order1023 = [] }
}

/// Poster loader: memory cache → own disk cache (Caches/posters, w500 files that survive relaunch)
/// → network (shared in-flight loads, retries). Disk hits show on the first frame after launch like Infuse/VidHub.
@MainActor
final class PosterCache {
    static let shared = PosterCache()
    /// a 640 px poster is ~1 MB decoded; 300 of them keeps two or three screens of a wall without eating an iPhone's RAM
    private let mem: NSCache<NSURL, UIImage> = { let c = NSCache<NSURL, UIImage>(); c.countLimit = 300; c.totalCostLimit = 256 << 20; return c }()
    private var inflight: [URL: (task: Task<UIImage?, Never>, attempts: Int)] = [:]   // 1050 记首建者 attempts，等待者要求更高时补试
    /// disk decodes shared by every card asking for the same file; cancelled when no card is waiting any more
    private var decoding: [URL: (task: Task<UIImage?, Never>, waiters: Int)] = [:]
    private var prefetchGen = 0
    func clearMemory() { mem.removeAllObjects() }
    /// 1030 毒缓存失效：删内存+磁盘副本，下次 load 重新下载（hero 竖海报档解出横图时用）。
    @MainActor static func invalidate1030(_ u: URL) {
        try? FileManager.default.removeItem(at: file(u))
        PosterCache.shared.mem.removeObject(forKey: canonical1023(u) as NSURL)
    }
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

    // MARK: 1023 海报身份/脱敏（H1/H7）
    /// 本地 NFO 假 URL：图只在本机磁盘（Caches + durable），绝不走网络/DNS。
    nonisolated static func isLocalFake1023(_ u: URL) -> Bool { u.host?.lowercased() == "local.hark" }
    /// 缓存身份：剥掉凭据类 query（Emby api_key 等）后才是同一张图。
    /// tag/maxHeight 等影响图本身的参数保留。无凭据参数时与原 URL 完全一致，
    /// 旧磁盘缓存文件名不变；带 api_key 的旧文件成孤儿由磁盘淘汰回收，重下一次。
    nonisolated static func canonical1023(_ u: URL) -> URL {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false),
              let q = c.queryItems, q.contains(where: { Self.secretParams1023.contains($0.name.lowercased()) })
        else { return u }
        c.queryItems = q.filter { !Self.secretParams1023.contains($0.name.lowercased()) }
        if c.queryItems?.isEmpty == true { c.queryItems = nil }
        return c.url ?? u
    }
    nonisolated private static let secretParams1023: Set<String> = ["api_key", "apikey", "api-key", "token", "access_token", "x-emby-token", "x-mediabrowser-token", "auth", "signature", "sig"]
    /// 日志脱敏：凭据参数值打码，其余保留便于定位（H7 失败日志不再打印完整带钥 URL）。
    nonisolated static func redacted1023(_ u: URL) -> String {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false), let q = c.queryItems,
              q.contains(where: { Self.secretParams1023.contains($0.name.lowercased()) }) else { return u.absoluteString }
        c.queryItems = q.map { Self.secretParams1023.contains($0.name.lowercased()) ? URLQueryItem(name: $0.name, value: "***") : $0 }
        return c.string ?? u.absoluteString
    }

    /// 1023 M16 清缓存一并清：海报磁盘 + 详情 tone 磁盘（poster-tone）+
    /// 背景引擎磁盘（CinematicArtworkBackground）+ 内存 + PosterBus，并广播
    /// 让背景层清旧帧重喂。durable（Application Support/nfo-images）不清：
    /// 本地 NFO 图清缓存后靠它自恢复（H1），清掉就只能重扫网盘。
    /// tone 内存表（DetailView.toneMem）不在本文件，清后详情背景色可能残留到重启。
    nonisolated static func clearDisk() {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        for d in [dir, caches.appendingPathComponent("poster-tone", isDirectory: true),
                  caches.appendingPathComponent("CinematicArtworkBackground", isDirectory: true)] {
            for u in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: u) }
        }
        Task { @MainActor in
            PosterCache.shared.clearMemory()
            PosterBus.reset1023()
            NotificationCenter.default.post(name: .posterCacheCleared1023, object: nil)
        }
    }

    /// 1023 M16 磁盘淘汰：海报目录超 600MB 时按修改时间删最旧到 450MB 内。
    /// 原先无淘汰，清缓存前只涨不缩。节流 10 分钟查一次，fetch 落盘后触发。
    nonisolated private static let pruneLock1023 = NSLock()
    nonisolated(unsafe) private static var lastPrune1023 = Date.distantPast
    nonisolated static func pruneDisk1023() {
        pruneLock1023.lock()
        let go = Date().timeIntervalSince(lastPrune1023) > 600
        if go { lastPrune1023 = Date() }
        pruneLock1023.unlock()
        guard go else { return }
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            let files = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? [])
                .compactMap { u -> (URL, Int, Date)? in
                    guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
                    return (u, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast)
                }
            var total = files.reduce(0) { $0 + $1.1 }
            guard total > 600 << 20 else { return }
            for f in files.sorted(by: { $0.2 < $1.2 }) where total > 450 << 20 {
                if (try? fm.removeItem(at: f.0)) != nil { total -= f.1 }
            }
            ScanLog.log(.info, "海报磁盘缓存超限，已淘汰最旧文件至约 \(total >> 20)MB")
        }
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
    /// 1023 M9：w1280 才是 backdrop 档；w780 是 posterHi（竖版高清）单独一档，
    /// 原先两者混档导致 posterHi 被当 backdrop 重编码压缩。
    nonisolated static func isBackdrop(_ u: URL) -> Bool { u.absoluteString.contains("/w1280") }
    nonisolated static func isHi1023(_ u: URL) -> Bool { u.absoluteString.contains("/w780") }
    nonisolated static func maxPixel(_ u: URL) -> Int {
        if isBackdrop(u) { return PosterSpec.backdropPixel }
        if isHi1023(u) { return PosterSpec.hiPixel1023 }
        if u.absoluteString.contains("/original/") { return PosterSpec.originalPixel1023 }
        return PosterSpec.displayPixel
    }
    nonisolated static func maxBytes1023(_ u: URL) -> Int {
        (isBackdrop(u) || u.absoluteString.contains("/original/")) ? PosterSpec.maxBackdropBytes1023 : PosterSpec.maxBytes1023
    }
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
        // FNV-1a 64 of the canonical URL string (1023 H7: api_key 不进缓存文件名):
        // stable across launches (Hasher is seeded per process)
        var h: UInt64 = 0xcbf29ce484222325
        for b in canonical1023(u).absoluteString.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return dir.appendingPathComponent(String(h, radix: 16) + ".jpg")
    }
    /// Decode straight to display size (ImageIO thumbnail) instead of full decode + preparingForDisplay.
    /// 1023 Low：先看图头尺寸，单边 >12000px 或总像素 >60MP 直接拒（防解码炸弹），不真解码。
    nonisolated static func downsample(_ d: Data, maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
           w > 12_000 || h > 12_000 || w * h > 60_000_000 { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
    /// Disk → display-size image. A file that no longer decodes is deleted so the next load downloads it again.
    /// V12 本地 NFO 图片另存一份在 Application Support（系统清 Caches 后从这里补回，不用重读网盘）
    nonisolated static let durableDir: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("nfo-images", isDirectory: true)
    nonisolated static func durable(_ u: URL) -> URL { durableDir.appendingPathComponent(file(u).lastPathComponent) }
    /// 1023 H1：durable 只认本地图——local.hark 假 URL（scheme 是 https，
    /// 原条件 `scheme 非 http` 把它排除，清 Caches 后读不回、全占位还去 DNS 重试）
    /// 或非 http(s) scheme。远程图不读 durable（那是本地 NFO 的备份区）。
    nonisolated static func hasDurable1023(_ u: URL) -> Bool {
        isLocalFake1023(u) || !["http", "https"].contains((u.scheme ?? "").lowercased())
    }
    nonisolated static func readDisk(_ u: URL) -> UIImage? {
        let f = file(u)
        var data = try? Data(contentsOf: f)
        var fromDurable1023 = false
        if data == nil, hasDurable1023(u), let b = try? Data(contentsOf: durable(u)) {
            // 清 Caches 后自恢复：durable 补回 Caches，不走网络
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? b.write(to: f, options: .atomic)
            data = b; fromDurable1023 = true
        }
        guard let d = data else { return nil }
        if d.count <= maxBytes1023(u), let img = downsample(d, maxPixel: maxPixel(u)) { return img }
        if d.count > maxBytes1023(u) {
            ScanLog.fail(.poster, "本地图片超体积上限已删除：\(redacted1023(u))（\(d.count >> 20)MB）")
        }
        try? FileManager.default.removeItem(at: f)
        // Caches 副本坏、durable 还在：从 durable 恢复再试一次，不误杀好副本
        if !fromDurable1023, hasDurable1023(u), let b = try? Data(contentsOf: durable(u)),
           b.count <= maxBytes1023(u), let img = downsample(b, maxPixel: maxPixel(u)) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? b.write(to: f, options: .atomic)
            return img
        }
        // durable 副本也坏了就一并删，免得每次读都把坏图补回 Caches 死循环；
        // 本地图删后靠重扫 LocalNFO.store 从源文件重取，远程图靠重下。
        if hasDurable1023(u) { try? FileManager.default.removeItem(at: durable(u)) }
        ScanLog.fail(.poster, "本地图片损坏，已删除等待重下：\(redacted1023(u))")
        return nil
    }
    nonisolated static func onDisk(_ u: URL) -> Bool {
        FileManager.default.fileExists(atPath: file(u).path)
            || (hasDurable1023(u) && FileManager.default.fileExists(atPath: durable(u).path))
    }
    /// 1023 M19 并发合并表：precache（Library 直调 fetch）与屏上 load() 同图
    /// 只发一份网络请求。原先 precache 绕过 load 的 inflight，同图并发双下。
    nonisolated private static let fetchLock1023 = NSLock()
    nonisolated(unsafe) private static var fetchInflight1023: [String: (task: Task<UIImage?, Never>, attempts: Int)] = [:]   // 1050 同上

    /// Network fetch → display-size image; the validated file goes to disk. Never touches the memory cache.
    /// 1023：本地假 URL / 非 http(s) 只读磁盘（durable 自恢复），绝不 DNS；
    /// 先查磁盘（precache 与屏上竞态时后到者不重下）；同图并发合并一份请求
    /// （先到者的 attempts/background 为准）；超体积上限不解码不落盘。
    nonisolated static func fetch(_ u: URL, attempts: Int = 3, background: Bool = false) async -> UIImage? {
        if isLocalFake1023(u) || !["http", "https"].contains((u.scheme ?? "").lowercased()) {
            return readDisk(u)
        }
        if let hit = readDisk(u) { return hit }
        let key = canonical1023(u).absoluteString
        fetchLock1023.lock()
        if let e = fetchInflight1023[key] {
            fetchLock1023.unlock()
            let img = await e.task.value
            if img != nil || e.attempts >= attempts || Task.isCancelled { return img }
            // 1050 首建者 attempts 更低（如类型卡 fast=1/2 先建）：等待者要求
            // 更高时不被毒化，共享下载失败后按自己的 attempts 补试一轮。
            fetchLock1023.lock()
            if fetchInflight1023[key]?.task == e.task { fetchInflight1023[key] = nil }
            fetchLock1023.unlock()
            return await fetch(u, attempts: attempts, background: background)
        }
        // detached：任一等待者取消不连带取消共享下载（图落盘后其他格子直接用）
        let t = Task.detached(priority: background ? .utility : .userInitiated) {
            await fetchOnce1023(u, attempts: attempts, background: background)
        }
        fetchInflight1023[key] = (t, attempts)
        fetchLock1023.unlock()
        let img = await t.value
        fetchLock1023.lock()
        if fetchInflight1023[key]?.task == t { fetchInflight1023[key] = nil }
        fetchLock1023.unlock()
        return img
    }

    nonisolated private static func fetchOnce1023(_ u: URL, attempts: Int, background: Bool) async -> UIImage? {
        for attempt in 0..<attempts {
            if Task.isCancelled { return nil }
            // V11 奇数次重试换另一条路（直连 ↔ wsrv.nl），成功的那条记下来以后优先
            let useProxy = attempt % 2 == 0 ? Hosts.proxied : !Hosts.proxied
            var r = URLRequest(url: viaProxy(u, useProxy), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            r.setValue("image/*", forHTTPHeaderField: "Accept")
            r.networkServiceType = background ? .background : .responsiveData
            if let (d, resp) = try? await (background ? bgSession : session).data(for: r),
               (resp as? HTTPURLResponse).map({ $0.statusCode < 400 }) ?? true {
                // 1023 Low 体积上限：Content-Length 已知超限或实收超限都拒，不解码不落盘。
                // 无 Content-Length 的响应仍是整包收完才判（URLSession.data 口径），残留见回报。
                let limit = maxBytes1023(u)
                guard d.count <= limit, resp.expectedContentLength <= Int64(limit),
                      let img = downsample(d, maxPixel: maxPixel(u)) else {
                    if d.count > limit {
                        ScanLog.fail(.poster, "图片超体积上限已拒绝：\(redacted1023(u))（\(d.count >> 20)MB）")
                        return nil   // 超限重试也不会变小，不浪费重试
                    }
                    if attempt == attempts - 1 { ScanLog.fail(.poster, "下载失败（\(attempts) 次）：\(redacted1023(networkURL(u)))") }
                    if attempt < attempts - 1 { try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 800_000_000) }
                    continue
                }
                // 1023 M9：poster/still/posterHi(w780) 保留原字节不重编码（原 w780 被当
                // backdrop 二次 JPEG 压缩发糊）；只有大体积 w1280 backdrop 才压到显示档落盘。
                let out: Data? = (isBackdrop(u) && d.count > 1_500_000) ? img.jpegData(compressionQuality: 0.85) : d
                if let out {
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try? out.write(to: file(u), options: .atomic)
                    pruneDisk1023()
                }
                if proxyable(u), useProxy != Hosts.proxied { Hosts.proxied = useProxy }
                ScrapeFailures.shared.clear(.image(u))
                Task { @MainActor in PosterBus.ready(u) }
                return img
            }
            if attempt == attempts - 1 { ScanLog.fail(.poster, "下载失败（\(attempts) 次）：\(redacted1023(networkURL(u)))") }
            if attempt < attempts - 1 { try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 800_000_000) }
        }
        return nil
    }
    /// 1023 H7 内存键同样走 canonical：api_key 轮换不丢已缓存图、不占双份。
    func cached(_ u: URL) -> UIImage? { mem.object(forKey: Self.canonical1023(u) as NSURL) }
    /// 796 开屏已解码的 hero 图种进内存缓存：首页 PosterImage 首帧同步命中，不出占位
    func seed796(_ img: UIImage, _ u: URL) { if cached(u) == nil { remember(img, u) } }
    private func remember(_ img: UIImage, _ u: URL) {
        mem.setObject(img, forKey: Self.canonical1023(u) as NSURL, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4))
    }
    /// Memory or disk only, no network. Concurrent asks for one file share a single background decode;
    /// when every asking card has scrolled away (its task cancelled) the decode is cancelled too.
    func loadLocal(_ u: URL) async -> UIImage? {
        if let i = cached(u) { return i }
        let k = Self.canonical1023(u)   // 1023 解码合并键 canonical，同图不同 api_key 只解一份
        let t: Task<UIImage?, Never>
        if let d = decoding[k] {
            t = d.task
            decoding[k] = (t, d.waiters + 1)
        } else {
            t = Task.detached(priority: .userInitiated) { Task.isCancelled ? nil : PosterCache.readDisk(u) }
            decoding[k] = (t, 1)
        }
        let img = await withTaskCancellationHandler {
            await t.value
        } onCancel: {
            Task { @MainActor in PosterCache.shared.dropWaiter(k, t, cancel: true) }
        }
        if !Task.isCancelled { dropWaiter(k, t, cancel: false) }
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
    /// 1040 attempts1040：在屏快速定案的卡传 1，不串行重试拖住占位；默认 3 不变。
    func load(_ u: URL, attempts1040: Int = 3) async -> UIImage? {
        if let i = await loadLocal(u) { return i }
        if Task.isCancelled { return nil }
        // 1023 H1 本地图磁盘/durable 都没有就到此为止，不走网络（fetch 也有同守卫，双保险）；
        // 恢复靠重扫 LocalNFO.store 从源文件重取，不靠 DNS 重试假域名。
        if Self.isLocalFake1023(u) || !["http", "https"].contains((u.scheme ?? "").lowercased()) { return nil }
        let k = Self.canonical1023(u)
        if let e = inflight[k] {
            let img = await e.task.value
            if img != nil || e.attempts >= attempts1040 || Task.isCancelled {
                if let img { remember(img, u) }
                return img
            }
            // 1050 同 fetch：低 attempts 首建者失败后，高要求等待者补试
            if inflight[k]?.task == e.task { inflight[k] = nil }
            return await load(u, attempts1040: attempts1040)
        }
        let t = Task.detached(priority: .userInitiated) { await PosterCache.fetch(u, attempts: attempts1040) }
        inflight[k] = (t, attempts1040)
        let img = await t.value
        // 1053 M5 只清自己建的那条：等待者可能已清掉本条并新建补试任务，
        // 无条件清表会把新任务的 inflight 抹掉，后来者重复发请求。
        if inflight[k]?.task == t { inflight[k] = nil }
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
                let chunk = list[i..<min(i + 2, list.count)].filter { self.cached($0) == nil && self.decoding[PosterCache.canonical1023($0)] == nil }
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
    @State private var stillFailed1032 = false
    var body: some View {
        // 1031 still 共用，兜底只走本通道：手机 poster、iPad backdrop
        // 1032 R3 手机 still 失败：PosterImage onFailure 切灰底居中竖图不裁，
        // 仍走 PosterCache/失败账/重试（成功回调切回 still），不绕 AsyncImage。
        if !Device.isPad, let still {
            ZStack {
                phonePosterOnGray1032
                PosterImage(url: still, title: title,
                            onFailure1032: { stillFailed1032 = true },
                            onSuccess1032: { stillFailed1032 = false })
                    .opacity(stillFailed1032 ? 0 : 1)
            }
            .clipped()
            .onChange(of: still) { stillFailed1032 = false }
        } else if let main = still ?? (Device.isPad ? backdrop : nil) {
            PosterImage(url: main, title: title, fallback: still != nil ? backdrop : nil)
        } else if let poster, !Device.isPad {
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
    @ViewBuilder private var phonePosterOnGray1032: some View {
        if let poster {
            ZStack {
                NeutralGray1001.gradient
                PosterImage(url: poster, title: title).aspectRatio(2 / 3, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)).padding(.vertical, 6)
            }.clipped()
        } else { PosterImage(url: nil, title: title) }
    }
}

struct PosterImage: View {
    var url: URL?
    var title: String
    /// shown instead when `url` can't be loaded (e.g. an episode still that 404s → the show's backdrop)
    var fallback: URL? = nil
    /// 1003 iPad hero 完整显示不裁头：true 时 scaledToFit（默认 fill，其余调用点不变）
    var fit1003 = false
    /// 1032 R3 主图最终失败/成功回调（选集图失败切灰底竖图，仍走 PosterCache 链）
    var onFailure1032: (() -> Void)? = nil
    var onSuccess1032: (() -> Void)? = nil
    @State private var image: UIImage?
    /// 1023 H2 身份校验：image 属于哪个 URL（主图或 fallback）。格子复用到新条目时
    /// 旧图身份对不上当前 url/fallback 就绝不显示（原 `image ?? cached(url)` 旧图压新图串图）。
    @State private var imageFor1023: URL?
    /// 1023 H2 代次：每次 task 重启 +1。MenuGate 延迟闭包捕获的是旧 View 快照，
    /// 靠代次（@State 读的是当前存储）判断自己是否已过期，过期不赋值，
    /// 免得菜单关后旧图盖掉新图、或把新格子打回占位。
    @State private var gen1023 = 0
    /// 1023 M13 占位三态：0 加载中（spinner）/ 1 无图（url 为 nil）/ 2 失败（区别图标）。
    /// 版式颜色字号不变，只换占位中央符号。
    @State private var phase1023 = 0

    /// 当前可显示的图：身份对得上才用 image；否则同步查内存缓存（主图优先、fallback 次之，
    /// 两者都按 URL 取，身份天然正确）。
    private var shown1023: UIImage? {
        if let image, imageFor1023 == url { return image }
        if let url, let c = PosterCache.shared.cached(url) { return c }
        if let image, let f = imageFor1023, f == fallback { return image }
        if let fallback, let c = PosterCache.shared.cached(fallback) { return c }
        return nil
    }
    private var isFallbackShown1023: Bool {
        guard let f = imageFor1023 else { return false }
        return f == fallback && f != url
    }

    var body: some View {
        let img = shown1023
        Group {
            if let img {
                // fill the frame but never spill past it: Color sizes to the proposed frame, the image is an overlay
                Color.clear.overlay { Image(uiImage: img).resizable().aspectRatio(contentMode: fit1003 ? .fit : .fill).allowsHitTesting(false) }.clipped()
            } else {
                ZStack {
                    LinearGradient(colors: [NeutralGray1001.top, NeutralGray1001.bottom], startPoint: .top, endPoint: .bottom) // 1001 占位底中性深灰（原海军蓝）
                    VStack(spacing: 6) {
                        if url != nil, phase1023 == 0 {
                            ProgressView().tint(.white.opacity(0.85))
                        } else {
                            Image(systemName: phase1023 == 2 ? "photo.badge.exclamationmark" : "film").font(.title2)
                        }
                        Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center).lineLimit(3).padding(.horizontal, 6)
                    }
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        // 1023 M18 task 身份含 fallback：fallback 变化也重载（原只盯 url，换兜底图不生效）
        .task(id: "\(url.map { PosterCache.canonical1023($0).absoluteString } ?? "-")|\(fallback.map { PosterCache.canonical1023($0).absoluteString } ?? "-")") {
            gen1023 += 1
            let gen = gen1023
            guard let url else {
                image = nil; imageFor1023 = nil; phase1023 = 1
                return
            }
            let fb = fallback
            // 身份对不上的旧图先清掉，占位走加载态，不串图
            if imageFor1023 != url, imageFor1023 != fb { image = nil; imageFor1023 = nil }
            if imageFor1023 == url, image != nil { phase1023 = 0; PosterBus.done1023(url); return }
            phase1023 = 0
            if let c = PosterCache.shared.cached(url) { assign1023(c, for: url, gen: gen); return }
            // saved copy on disk: show at once, no fade
            if let d = await PosterCache.shared.loadLocal(url) {
                guard !Task.isCancelled, gen == gen1023 else { return }
                assign1023(d, for: url, gen: gen); return
            }
            if Task.isCancelled || gen != gen1023 { return }
            // 1023 H1 本地图磁盘/durable 都没有：不网络重试、不记失败账本
            // （恢复靠重扫从源文件重取）；有 fallback 先顶上，无则失败态占位。
            if PosterCache.isLocalFake1023(url) {
                if let fb, let f = await loadFallback(fb, gen: gen) {
                    guard !Task.isCancelled, gen == gen1023 else { return }
                    assign1023(f, for: fb, gen: gen)
                } else if gen == gen1023 { phase1023 = 2; onFailure1032?() }
                return
            }
            // 1034 失败账封禁只挡后台自动活（预缓存/刮削），不挡在屏格子：
            // 原封禁期直接失败占位、网络恢复也不试。下方重试环照常试，成功清账。
            // a failed load (busy network while matching) retries while the tile stays on screen
            for (n, wait) in ([0, 3, 8, 20, 45] as [UInt64]).enumerated() {
                if wait > 0 { try? await Task.sleep(nanoseconds: wait * 1_000_000_000) }
                if Task.isCancelled || gen != gen1023 { return }
                if let i = await PosterCache.shared.load(url) {
                    if Task.isCancelled || gen != gen1023 { return }
                    // MenuGate 延迟期间格子可能已复用到别的条目：闭包内复核代次（H2）
                    MenuGate.after("poster." + PosterCache.canonical1023(url).absoluteString) {
                        guard gen == gen1023 else { return }
                        withAnimation(.easeOut(duration: 0.2)) { assign1023(i, for: url, gen: gen) }
                    }
                    return
                }
                if Task.isCancelled || gen != gen1023 { return }
                // first try failed: show the fallback meanwhile; later retries still replace it
                // 1023 M18 原此处 break 退出重试环，主图永远等不到；改继续重试。
                if n == 0, let fb, imageFor1023 != fb, let f = await loadFallback(fb, gen: gen) {
                    guard !Task.isCancelled, gen == gen1023 else { return }
                    withAnimation(.easeOut(duration: 0.2)) { assign1023(f, for: fb, gen: gen) }
                }
            }
            if !Task.isCancelled, gen == gen1023 {
                // 1023 M18 失败账本由 ScrapeFailures 内部按时间窗去重，
                // 格子反复挂载不再快速攒满封禁；已显示 fallback 时不算失败态。
                ScrapeFailures.shared.fail(.image(url))
                if !isFallbackShown1023 { phase1023 = 2; onFailure1032?() }
            }
        }
        // a background download finished for this very URL: reload just this card, not the whole wall
        .onReceive(PosterBus.channel(url)) { u0 in
            // 1023 通道键已 canonical，u0 是剥钥后的身份，与当前 url 的 canonical 比对；
            // 已显示主图就不换（1.23.69 防长按菜单被重绘弹回），显示的是 fallback 则允许主图顶替。
            guard let url, u0 == PosterCache.canonical1023(url), imageFor1023 != url else { return }
            let gen = gen1023
            Task {
                guard let i = await PosterCache.shared.loadLocal(url) else { return }
                MenuGate.after("poster." + u0.absoluteString) {
                    guard gen == gen1023, imageFor1023 != url else { return }
                    withAnimation(.easeOut(duration: 0.2)) { assign1023(i, for: url, gen: gen) }
                }
            }
        }
    }

    private func assign1023(_ img: UIImage, for u: URL, gen: Int) {
        guard gen == gen1023 else { return }
        image = img; imageFor1023 = u; phase1023 = 0
        if u == url { PosterBus.done1023(u); onSuccess1032?() }
    }

    private func loadFallback(_ u: URL, gen: Int) async -> UIImage? {
        if let c = PosterCache.shared.cached(u) { return c }
        // 1034 在屏 fallback 同样不被失败账封禁挡（见主图口径）
        if let i = await PosterCache.shared.load(u) { return i }
        if !Task.isCancelled, gen == gen1023, !PosterCache.isLocalFake1023(u) {
            ScrapeFailures.shared.fail(.image(u))
        }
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
// 新写的 Form / List：Group { … }.glassRows()，白底页配 whitePage758()/sourcePage759()。
// 旧海军蓝底公用背景零引用已删，各页背景自带。
extension View {
    /// 763 列表行：浅灰卡底 #F6F6F9 + 细分隔线（行自己写了 listRowBackground 的以行为准）
    func glassRows() -> some View {
        modifier(GlassRowsMod())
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
