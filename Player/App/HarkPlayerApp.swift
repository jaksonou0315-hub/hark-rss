import SwiftUI

@main
struct HarkPlayerApp: App {
    @UIApplicationDelegateAdaptor(OrientationDelegate.self) private var orientationDelegate
    @StateObject private var sources = SourceStore.shared
    @StateObject private var library = LibraryStore.shared
    @StateObject private var router = PlaybackRouter.shared
    @StateObject private var settings = AppSettings.shared
    @ObservedObject private var catPick = CategoryPicker.shared
    /// 786 海报墙开屏：设置里「开机动画」关掉就直接进主页
    @State private var showSplash = UserDefaults.standard.object(forKey: "boot.video") as? Bool ?? true
    @State private var splashPosters: [Image] = []
    @State private var splashHero: Image?
    @State private var splashHeroHeight: CGFloat = 560
    @State private var splashHeroTop: CGFloat = 0

    init() {
        // 791 存量跟随旋转迁移：785 前该开关是假开关且旧默认 true，存量 true 不是
        // 用户为真功能做的选择；首次启动重置为关（保锁定现状），之后用户再打开才生效。
        if !UserDefaults.standard.bool(forKey: "ctl.followRotation.migrated791") {
            UserDefaults.standard.set(false, forKey: "ctl.followRotation")
            UserDefaults.standard.set(true, forKey: "ctl.followRotation.migrated791")
        }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()   // 1038 iPad 顶部大海报方向
        ClearBars669.apply() // 669 全局导航/Tab/工具栏透明，无顶底色块
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 800 << 20)
        _ = AppActivity.shared
        MPVGuard.checkLastRun()
        Task { @MainActor in KeyboardIdle.shared.start(); AutoScan.shared.start(); AudiobookListenLog.shared.start(); FSyncBridge890.shared.start890(); RadioSupervisor938.shared.start938() }   // 1.23.272 有声书收听统计；874 iCloud 同步；941 电台断流监督 App 启动即守
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView()
                    .noBars669() // 669 全局去顶底色块：toolbar 背景隐藏 + iOS 26 滚动边缘模糊关
                    .environmentObject(sources)
                    .environmentObject(library)
                    .environmentObject(router)
                    .environmentObject(settings)
                    .environment(\.splashActive796, showSplash)   // 796 开屏期 hero 轮播暂停
                // 786 海报墙落位开屏：首页在下面并行加载，海报墙最后放大落在首页大图上；点按跳过。
                // 796 冷启动第一帧就是开屏盖：图未就绪时不透明黑盖（与海报墙同色），
                // 首页/底栏/骨架在开屏结束前不露面（791 透明占位+795 不吃点击曾让首页先露、
                // 海报墙 5 秒后迟到盖上，真机视频实证）；盖上点按即跳过进首页。
                if showSplash {
                    if let hero = splashHero {
                        PosterWallSplash(posters: splashPosters,
                                         hero: hero,
                                         heroHeight: splashHeroHeight,
                                         heroTop: splashHeroTop) {
                            showSplash = false
                        }
                        .transition(.identity)
                        .zIndex(10)
                    } else {
                        Color(red: 0.05, green: 0.05, blue: 0.055)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture { showSplash = false }
                            .accessibilityLabel("跳过开屏动画")
                            .zIndex(10)
                    }
                }
            }
            .task { await loadSplashImages786() }
            .preferredColorScheme(.dark)
            .sheet(item: $catPick.pick) { CategorySheet(pick: $0) }
            // 935 根部呈现仲裁：分类面板要呈现时，电台/播客全屏与音乐
            // 菜单先让位，不然 sheet 被吞、pick 卡非 nil 再也打不开
            .onChange(of: catPick.pick?.id) { _, v in
                if v != nil {
                    MusicExpand.shared.closeFullscreen935()
                    TrackMenu550Center.shared.close()
                    BookSheet555Center.shared.close()
                }
            }
            .tint(.white) // 1.23.447 粉只留随机/收藏/正在播放等重点，全局控件中性
            // 1.23.254 原 YueApp 的 onOpenURL：「用 Hark 影音打开」/ 共享来的 txt、epub、pdf 导入「阅」书库
            // 881 文档类型补齐音频/视频/漫画/字幕歌词后，非电子书走添加本地文件同一入口
            // （复制进本机文件 + 重扫各库，结果进 LocalImportCenter875，文件源页弹窗呈现）
            .onOpenURL { url in
                guard url.isFileURL else { return }
                if ["txt", "epub", "pdf"].contains(url.pathExtension.lowercased()) {
                    YUEBridge.start()
                    YUEBridge.library.importBooks([url])
                } else if !LocalImportCenter875.shared.importing {
                    LocalImportCenter875.shared.importing = true
                    Task { @MainActor in
                        LocalImportCenter875.shared.message = await LocalFileImport821.handleAsync828([url])
                        LocalImportCenter875.shared.importing = false
                    }
                }
            }
        }
    }

    /// 796 开屏取图时序：海报墙解码不依赖片库，与等片库并行；hero 仍等完整片库
    /// loaded 再选（791 口径，防落位跳图）。总等待上限约 2 秒（等片库+读图全算）：
    /// 超时/没图/海报不足/空库直接进首页，海报墙绝不迟到再盖（795 真机 5.3 秒迟到根因：
    /// 串行等片库 2.5 秒后才开始 16 张 800px 解码，且解码无上限）。
    @MainActor private func loadSplashImages786() async {
        guard showSplash else { return }
        let deadline = Date().addingTimeInterval(2.0)
        // 海报墙与等片库并行解码
        let postersTask = Task.detached(priority: .userInitiated) {
            SplashImages786.verticalPosters786(16)
        }
        while !library.loaded, Date() < deadline {
            try? await Task.sleep(nanoseconds: 30_000_000)
            if !showSplash { postersTask.cancel(); return }
        }
        guard showSplash, library.loaded, !library.items.isEmpty, Date() < deadline else {
            postersTask.cancel(); showSplash = false; return
        }
        let heroURLs = SplashImages786.heroURLs791(items: library.items)
        let frame = SplashImages786.heroFrame786()
        // hero 读图与剩余时间竞速：超时放弃开屏，不迟到盖
        let heroTask = Task.detached(priority: .userInitiated) {
            SplashImages786.heroImage796(heroURLs: heroURLs)
        }
        let remaining = deadline.timeIntervalSinceNow
        let hero = await withTaskGroup(of: (image: UIImage, url: URL)??.self) { group in
            group.addTask { await heroTask.value }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0, remaining) * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? nil
        }
        guard showSplash, let hero else {
            postersTask.cancel(); if showSplash { showSplash = false }; return
        }
        // 海报墙同样受总上限约束：已并行解码多半就绪，未就绪且超时就放弃开屏
        let posters = await withTaskGroup(of: [UIImage]?.self) { group in
            group.addTask { await postersTask.value }
            group.addTask {
                let left = deadline.timeIntervalSinceNow
                if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? nil
        }
        guard showSplash, let posters, posters.count >= 8 else {
            if showSplash { showSplash = false }; return
        }
        // hero 图种进内存缓存：首页 hero 首帧同步命中同一张图，不出胶片占位
        PosterCache.shared.seed796(hero.image, hero.url)
        splashPosters = posters.map { Image(uiImage: $0) }
        splashHeroHeight = frame.height
        splashHeroTop = frame.top
        splashHero = Image(uiImage: hero.image)
    }
}

struct RootView: View {
    @EnvironmentObject var router: PlaybackRouter
    @State private var tab = 0
    @State private var lastTab = 0
    @ObservedObject private var favNav = FavoritesNav.shared
    @State private var favSearch = false     // follows favNav.inFolder only while 文件源 is the visible tab
    @ObservedObject private var music = MusicPresence.shared
    /// 歌手页 / 专辑页 / 播放器共用的背景引擎，只在根部创建一次
    @StateObject private var artworkEngine = CinematicArtworkBackgroundEngine()
    /// 在媒体库里停在音乐页面时，右下角搜索换成只搜音乐
    @State private var searchMusic = false
    /// 1.23.399 停在电台通道时，右下角搜索只搜电台（收藏 + 全部电台，不显示其他）
    @State private var searchRadio = false
    /// 1.23.407 停在播客通道时，下方搜索只搜播客（收藏 + 全部订阅 + 单集，不显示其他）
    @State private var searchPodcast = false
    /// 1.23.409 停在有声书通道时，下方搜索只搜有声书（书 / 章节，不显示其他）
    @State private var searchAudiobook = false
    /// 593 搜索页保活：访问过的频道搜索页常驻不销毁，切频道回来状态/滚动不重置
    @State private var visitedSearch593: Set<String> = []
    /// 593 漫画/电子书底栏点搜索是明确进搜索
    @State private var forceSearch593 = false
    @ObservedObject private var sourceHub816 = SourceHubState816.shared   // 816 来源子页白底信号
    @Environment(\.horizontalSizeClass) private var hSize979   // 979 iPad 底栏分流

    var body: some View {
        tabView569
            .modifier(RootHandlers569(tab: $tab, lastTab: $lastTab, favSearch: $favSearch,
                                      searchMusic: $searchMusic, searchRadio: $searchRadio,
                                      searchPodcast: $searchPodcast, searchAudiobook: $searchAudiobook,
                                      forceSearch593: $forceSearch593))
            .onChange(of: tab) { _, t in
                if t == 4 { visitedSearch593.insert(searchMode593) }
                music.setCurrentOwner795(currentOwner795)   // 795 迷你条深详情让位按归属判定
                syncMusicStack935()
            }
            .onChange(of: searchMode593) { _, m in
                if tab == 4 { visitedSearch593.insert(m) }
                music.setCurrentOwner795(currentOwner795)
                syncMusicStack935()
            }
            .task { syncMusicStack935() }   // 935 启动先报归属，MusicNav 不任取登记栈
            .modifier(RootOverlays569(engine: artworkEngine, request: $router.request,
                                      miniLight785: miniLight785, tab979: $tab))
    }

    /// 935 当前正显示的音乐导航栈报给 MusicNav：媒体库 tab = home，
    /// 搜索 tab 且音乐搜索归属 = search，其余 tab 无音乐栈（播放页
    /// 「前往」退回 sheet，不推到保活隐藏的搜索栈里点不开）
    private func syncMusicStack935() {
        if tab == 0 { MusicNav.setActiveStack935("home") }
        else if tab == 4, searchMode593 == "music" { MusicNav.setActiveStack935("search") }
        else { MusicNav.setActiveStack935(nil) }
    }

    /// 795 当前根层归属，与标记栈记录的详情归属比对（MusicPresence.topDetailOwner795）
    private var currentOwner795: String {
        switch tab {
        case 0: return "home"
        case 4: return "search:" + searchMode593
        default: return "tab\(tab)"
        }
    }

    /// 785 迷你播放条是否压在浅底页上（深字）：文件源/服务器/设置白底，
    /// 搜索 tab 按归属（全局/音乐/收藏文件白底、播客奶油为浅，电台/有声书深），
    /// 媒体库 tab 看音乐页标记栈（音乐白页/播客奶油浅，歌手专辑详情/电台/有声书深）。
    private var miniLight785: Bool {
        if tab == 2 { return sourceHub816.light }   // 816 来源主页深底、文件源/服务器子页白底
        // 795 深详情让位按详情所属归属：媒体库栈详情只在媒体库 tab 让位（791 原意，
        // 切白 tab 不白压白），搜索栈详情（专辑/歌手/节目）在搜索 tab 同样让位，
        // 不再按搜索白底翻深字压深底；保活的别归属深详情不压过当前归属判定。
        if music.topDetail785, music.topDetailOwner795 == currentOwner795 { return music.miniLight785 }
        switch tab {
        case 3: return true   // 816 设置白底；直播(1)深底、来源(2)看子页信号
        case 4: return ["library", "music", "favfiles", "podcast"].contains(searchMode593)   // live 深底不在列
        default: return music.miniLight785
        }
    }

    private var tabView569: some View {
        TabView(selection: $tab) {
            // 816 底栏四项：媒体库/直播/来源/设置 + 独立搜索圆钮（文件源/服务器收进来源页）
            // 979 iPad 藏系统标签栏换底部胶囊（RootOverlays569）；手机 compact 不藏
            Tab("媒体库", systemImage: "play.rectangle.fill", value: 0) { HomeView().hideSystemTabBar979(Device.isPad && hSize979 == .regular) }
            Tab("直播", systemImage: "antenna.radiowaves.left.and.right", value: 1) { LiveTVHome816().hideSystemTabBar979(Device.isPad && hSize979 == .regular) }
            Tab("来源", systemImage: "externaldrive.fill", value: 2) { SourceHub816().hideSystemTabBar979(Device.isPad && hSize979 == .regular) }
            Tab("设置", systemImage: "gearshape", value: 3) { SettingsView().hideSystemTabBar979(Device.isPad && hSize979 == .regular) }
            searchTab569
        }
        .environmentObject(artworkEngine)
    }

    /// 569 compile fix 6：单个 Tab + AnyView 统一内容类型，
    /// 多分支不同 Tab 泛型在 TabContentBuilder 下冲突。
    private var searchTab569: some TabContent<Int> {
        // 816 搜索圆钮恒为搜索（原文件源 tab 的「添加」口径随文件源收进来源页取消，
        // 添加入口在来源页文件源卡内原样保留）
        Tab("搜索", systemImage: "magnifyingglass", value: 4, role: .search) { searchContent593.hideSystemTabBar979(Device.isPad && hSize979 == .regular) }
    }

    /// 593 当前搜索归属（明确点搜索=媒体库搜索；文件源文件夹内=收藏文件搜索）
    /// 820 来源内搜索按 route 分流：直播源内→直播搜索；文件源保持原口径
    /// （文件夹内收藏文件搜索、根页全局影视搜索）；服务器无专属搜索页，
    /// 保持原口径全局影视搜索（明说，不串频道、不猜路由）。
    private var searchMode593: String {
        if forceSearch593 { return "library" }
        if lastTab == 1 { return "live" }   // 816 直播 tab 搜索只搜直播频道
        if lastTab == 2 && sourceHub816.route820 == .live { return "live" }   // 820 来源›直播源内只搜直播
        if lastTab == 2 && favSearch { return "favfiles" }   // 816 来源内文件源文件夹=收藏文件搜索
        if searchRadio { return "radio" }
        if searchPodcast { return "podcast" }
        if searchAudiobook { return "audiobook" }
        if searchMusic { return "music" }
        return "library"
    }

    /// 593 保活：访问过的搜索页全部常驻 ZStack，只显示当前归属那页，
    /// 切频道不再 AnyView 身份替换销毁状态/滚动；未访问的不建（懒建）。
    private var searchContent593: some View {
        let mode = searchMode593
        let modes = visitedSearch593.union(tab == 4 ? [mode] : [])
        return ZStack {
            if modes.contains("favfiles") { searchPage593("favfiles", mode) { FavoriteFilesSearchView() } }
            if modes.contains("radio") { searchPage593("radio", mode) { RadioSearchView() } }
            if modes.contains("podcast") { searchPage593("podcast", mode) { PodcastSearchView() } }
            if modes.contains("audiobook") { searchPage593("audiobook", mode) { AudiobookSearchView() } }
            if modes.contains("music") { searchPage593("music", mode) { MusicSearchView() } }
            if modes.contains("library") { searchPage593("library", mode) { LibrarySearchView() } }
            if modes.contains("live") { searchPage593("live", mode) { LiveSearch816() } }
        }
    }

    private func searchPage593<V: View>(_ id: String, _ mode: String, @ViewBuilder _ content: () -> V) -> some View {
        content()
            .hidden854(id != mode)   // 850/C路 隐藏保活页停活不卸载（见 Glass.hidden854 降级说明）
            .allowsHitTesting(id == mode)
            .accessibilityHidden(id != mode)
            .environment(\.searchActive593, id == mode)
    }
}

/// 569 compile fix 5：RootView 修饰链拆独立 ViewModifier，消 type-check 超时
private struct RootHandlers569: ViewModifier {
    @Binding var tab: Int
    @Binding var lastTab: Int
    @Binding var favSearch: Bool
    @Binding var searchMusic: Bool
    @Binding var searchRadio: Bool
    @Binding var searchPodcast: Bool
    @Binding var searchAudiobook: Bool
    @Binding var forceSearch593: Bool
    @ObservedObject private var favNav = FavoritesNav.shared
    @ObservedObject private var music = MusicPresence.shared
    @ObservedObject private var router = PlaybackRouter.shared
    @State private var captureTask813: Task<Void, Never>?

    /// 818 非搜索 tab 快照刷新（原只启动/切 tab 后 0.8s 抓一次：同 tab
    /// 滚动/推详情/换歌后下层旧图，0.8s 内进搜索下层是上个 tab/nil 露黑）：
    /// 切 tab 后 0.4s 抓（转场落定）+ 停留期每 4s 周期抓（自动换歌/轮播），
    /// 触摸结束另有 SwipeBack 内防抖抓；进搜索关闸门防抓到搜索页本身。
    private func scheduleCapture813() {
        captureTask813?.cancel()
        SwipeBack813Store.shared.captureEnabled818 = tab != 4
        guard tab != 4 else { return }
        // 850 卡顿止血：删每 4 秒周期全屏抓图（主线程 drawHierarchy 是切页顿挫主因），
        // 只在切到非搜索 tab 落定后抓一次；同 tab 滚动后下层略旧可接受（暗幕下不可见）。
        captureTask813 = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            if !Task.isCancelled, tab != 4 { SwipeBack813Store.shared.capture813() }
        }
    }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .harkSearchSwipeBack518)) { _ in
                // 813 切 tab 关动画：原 TabView 交叉淡入/缩放与滑出叠成重影；
                // 滑出后下层快照与目的地同图，瞬切不可见。800 取消回页同走此路。
                if tab == 4 {
                    var t = Transaction(); t.disablesAnimations = true
                    withTransaction(t) { tab = lastTab }
                }
            }
            .task { scheduleCapture813() }
            .onChange(of: tab) { _, _ in scheduleCapture813() }   // 818 进搜索也走：关闸门+停周期抓
            .onReceive(NotificationCenter.default.publisher(for: .harkSwitchRootTab490)) { n in
                if let t = n.object as? Int { forceSearch593 = (t == 4); tab = t; if t != 4 { lastTab = t } }   // 593 底栏点搜索必进搜索
            }
            .onReceive(NotificationCenter.default.publisher(for: .readingAddSource)) { _ in
                tab = 2; lastTab = 2   // 816 阅读添加来源进来源页
                // 820 H9 状态驱动：置 pending 请求，来源页/文件源页挂载后消费，
                // 不再 0.4s 延时发通知（慢挂载时通知丢失、面板不开）
                SourceHubState816.shared.pendingAddSource820 = true
            }
            .modifier(RootTabChange569(tab: $tab, lastTab: $lastTab, favSearch: $favSearch,
                                       searchMusic: $searchMusic, searchRadio: $searchRadio,
                                       searchPodcast: $searchPodcast, searchAudiobook: $searchAudiobook,
                                       forceSearch593: $forceSearch593))
    }
}

private struct RootTabChange569: ViewModifier {
    @Binding var tab: Int
    @Binding var lastTab: Int
    @Binding var favSearch: Bool
    @Binding var searchMusic: Bool
    @Binding var searchRadio: Bool
    @Binding var searchPodcast: Bool
    @Binding var searchAudiobook: Bool
    @Binding var forceSearch593: Bool
    @ObservedObject private var favNav = FavoritesNav.shared
    @ObservedObject private var music = MusicPresence.shared
    @ObservedObject private var router = PlaybackRouter.shared

    func body(content: Content) -> some View {
        content
            .onChange(of: tab) { _, new in
                if new != 4 {
                    forceSearch593 = false
                    lastTab = new
                    if new != 0 { music.clearChannels593() }   // 593 离开媒体库清频道标志，回媒体库由 MusicView onAppear 重设，不误伤子页
                    searchRadio = new == 0 && music.radioOn
                    searchPodcast = new == 0 && music.podcastOn
                    searchAudiobook = new == 0 && music.audiobookOn
                    searchMusic = new == 0 && !music.radioOn && !music.podcastOn && !music.audiobookOn && !music.pages.isEmpty
                }
            }
            .onChange(of: music.pages) { _, p in if tab != 4 { searchMusic = tab == 0 && !music.radioOn && !music.podcastOn && !music.audiobookOn && !p.isEmpty } }
            .onChange(of: music.radioOn) { _, r in
                if tab != 4 {
                    searchRadio = tab == 0 && r
                    searchMusic = tab == 0 && !r && !music.podcastOn && !music.audiobookOn && !music.pages.isEmpty
                }
            }
            .onChange(of: music.podcastOn) { _, r in
                if tab != 4 {
                    searchPodcast = tab == 0 && r
                    searchMusic = tab == 0 && !r && !music.radioOn && !music.audiobookOn && !music.pages.isEmpty
                }
            }
            .onChange(of: music.audiobookOn) { _, r in
                if tab != 4 {
                    searchAudiobook = tab == 0 && r
                    searchMusic = tab == 0 && !r && !music.radioOn && !music.podcastOn && !music.pages.isEmpty
                }
            }
            .onChange(of: favNav.inFolder) { _, v in if tab == 2 { favSearch = v } }   // 816 文件源在来源 tab 内
            .onChange(of: router.request?.id) { _, v in if v != nil { PlaybackFocus.shared.claim(.video) } else { PlaybackFocus.shared.release(.video) } }
    }
}

private struct RootOverlays569: ViewModifier {
    let engine: CinematicArtworkBackgroundEngine
    @Binding var request: PlayRequest?
    var miniLight785 = false   // 785 迷你条浅底深字信号（RootView 算）
    @Binding var tab979: Int   // 979 iPad 胶囊桥接现有根 tab 状态
    @ObservedObject private var padHide979 = PadBarHide979.shared
    @ObservedObject private var music = MusicPresence.shared
    @ObservedObject private var swipeStore818 = SwipeBack813Store.shared
    /// 935 根部多呈现仲裁观察：单曲菜单/有声书菜单/编辑弹窗/删除确认
    /// 同在根层，两个同时置呈现必有一个被系统吞且状态卡住
    @ObservedObject private var trackMenu935 = TrackMenu550Center.shared
    @ObservedObject private var bookSheet935 = BookSheet555Center.shared
    @ObservedObject private var editCenter935 = MusicEditCenter.shared
    @ObservedObject private var deleteCenter935 = MusicDeleteCenter.shared
    @Environment(\.horizontalSizeClass) private var hSize929

    func body(content: Content) -> some View {
        content
            // 929 iPad 根底栏回底部（用户：其他频道顶栏也移到底部）：影视/
            // 直播/来源/设置/搜索及媒体库内音乐/电台/播客/有声书同根
            // TabView 一并生效；regular 才套 tabBarOnly，手机不变。
            // 870 下滑收回与迷你条附件位口径不变（附件位随底栏回底部，
            // 收回时 inline 紧凑版同手机）。
            // 979 iPad 不再走系统底栏（928/870 只留手机）：系统栏已藏，
            // 底部换手绘胶囊；手机 compact 两行口径原样
            .modifier(BottomBarPad928(enabled: Device.isPad && hSize929 == .regular))   // 928 tabBarOnly 防 iPad 侧边栏形态，979 系统栏本身已藏；983 手机横屏不套
            .modifier(MinimizingPhone979(pad: Device.isPad && hSize929 == .regular))
            .modifier(PadScrollMinimize1089(enabled: Device.isPad && hSize929 == .regular))   // 1089 iPad 胶囊下滑收回同手机，手机不挂
            // 818 根搜索右滑拖动中藏真实迷你条（底栏在 SwipeBack 内藏），
            // 只留快照里的迷你条/底栏，消双影；滑出切 tab/回弹落定后恢复
            .modifier(MusicAccessory(active: music.active && !music.hideMini672 && !swipeStore818.dragging818, light785: miniLight785, pad979: Device.isPad && hSize929 == .regular, padBarHidden979: padHide979.hidden))   // 672 整理电台时操作栏替换迷你条；785 浅底翻深字；979 iPad 迷你条浮胶囊上方
            // 979 iPad 底部玻璃胶囊：safeAreaInset 占高内容不被压，
            // 详情/播放/阅读器页登记隐藏时整条撤下不留空高
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if Device.isPad, hSize929 == .regular, !padHide979.rootHidden979 {   // 983 壳/详情登记任一在场根胶囊让位
                    PadBottomBar979(selection: tab979,
                                    fg: miniLight785 ? Color(red: 0.16, green: 0.13, blue: 0.11) : .white,
                                    miniGap1089: music.active && !music.hideMini672 && !swipeStore818.dragging818 ? 420 : 0) { t in   // 1089 收回态给紧凑迷你条留位
                        tab979 = t   // 搜索同系统圆口径：lastTab 不变，搜索归属按来路分流
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.25), value: padHide979.rootHidden979)
            .onChange(of: tab979) { _, _ in PadBarMinimize1089.shared.set1089(false) }   // 1089 切 tab 回展开态
            .onChange(of: padHide979.rootHidden979) { _, hidden in if hidden { PadBarMinimize1089.shared.set1089(false) } }   // 进详情/壳先展开，回来不卡收回态
            .overlay { MusicExpandHost().environmentObject(engine) }
            .overlay { TrackMenu550Host().environmentObject(engine) }
            .overlay { BookSheet555Host() }
            .background { RadioPlayerPresenter() }
            .background { PodcastPlayerPresenter() }
            .modifier(MusicDeleteHost())
            .modifier(MusicEditHost())
            .fullScreenCover(item: $request) { r in
                PlayerEntry(request: r)
                    .onAppear { TimeMeshPause.shared.videoFullscreen = true }
                    .onDisappear { TimeMeshPause.shared.videoFullscreen = false }
            }
            // 935 菜单互斥：后开的菜单关先开的（同为根层 SystemSheet623，
            // 同时呈现后者被吞、状态卡非 nil 再也打不开）
            .onChange(of: trackMenu935.item?.id) { _, v in
                if v != nil { bookSheet935.close() }
            }
            .onChange(of: bookSheet935.item?.id) { _, v in
                if v != nil { trackMenu935.close() }
            }
            // 935 编辑弹窗/删除确认是菜单动作的落点：它们要呈现时菜单
            // 先让位（编辑中心自带 0.35 延迟期间用户又开了菜单的情形），
            // 不然弹窗被菜单 sheet 吞、状态卡住
            .onChange(of: editCenter935.sheet?.id) { _, v in
                if v != nil { trackMenu935.close(); bookSheet935.close() }
            }
            .onChange(of: deleteCenter935.ask) { _, v in
                if v { trackMenu935.close(); bookSheet935.close() }
            }
            // 935 根部呈现仲裁：影视全屏要呈现时，电台/播客全屏意图与
            // 音乐菜单先让位，不然 cover 被吞、request 卡非 nil 点不开；
            // 反过来电台/播客 presenter 也等 request 为空才呈现
            .onChange(of: request?.id) { _, v in
                if v != nil {
                    MusicExpand.shared.closeFullscreen935()
                    TrackMenu550Center.shared.close()
                    BookSheet555Center.shared.close()
                }
            }
    }
}


/// 593 搜索页是否当前归属（保活页重新激活时刷新历史/索引）
private struct SearchActive593Key: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var searchActive593: Bool {
        get { self[SearchActive593Key.self] }
        set { self[SearchActive593Key.self] = newValue }
    }
}

enum Device {
    static let isPad = UIDevice.current.userInterfaceIdiom == .pad
    /// the app window's size (right in iPad split view / Stage Manager, where UIScreen.main.bounds is not)
    @MainActor static var windowSize: CGSize {
        (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.bounds.size) ?? UIScreen.main.bounds.size
    }
}

/// Library and settings stay portrait on iPhone; only the player unlocks landscape.
enum OrientationLock {
    static var mask: UIInterfaceOrientationMask = UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
    @MainActor static func set(_ m: UIInterfaceOrientationMask, force: UIInterfaceOrientationMask? = nil) {
        if UIDevice.current.userInterfaceIdiom == .pad { return }
        mask = m
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for w in scene.windows { w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            if let f = force { scene.requestGeometryUpdate(.iOS(interfaceOrientations: f)) { _ in } }
        }
    }
    /// 974 强制横屏全屏（直播/MV/影视共用）：点全屏自动横屏、退出恢复竖屏。
    /// 跟握持边转（横握哪边转哪边，竖握默认右横）；cover 呈现动画期间
    /// requestGeometryUpdate 会被系统吞掉，故 0.4/1.0 秒后仍竖屏就重试，
    /// 代次防退出后旧重试把页面又拽回横屏。iPad 不强制、跟随系统。
    @MainActor private static var forceGen974 = 0
    /// 983 当前窗口场景：原 connectedScenes.first 可能不是窗口场景
    ///（外接屏等），isLandscape 恒 false 会让重试/leavePlayer 判定全错
    @MainActor private static var windowScene983: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive && $0.keyWindow != nil }
            ?? scenes.first { $0.keyWindow != nil } ?? scenes.first
    }
    /// 983 跟握持边：横握哪边转哪边，竖握/平放默认右横
    @MainActor private static var gripSide983: UIInterfaceOrientationMask {
        switch UIDevice.current.orientation {
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        default: return .landscapeRight
        }
    }
    @MainActor static func enterFullscreen974() {
        if UIDevice.current.userInterfaceIdiom == .pad { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        forceGen974 += 1
        let gen = forceGen974
        // 983 已经横屏（如 PiP 回全屏/切集新页）保持当前横边，
        // 原竖握默认右横会把画面 180° 翻到另一边
        let side: UIInterfaceOrientationMask
        switch windowScene983?.interfaceOrientation {
        case .landscapeLeft: side = .landscapeLeft
        case .landscapeRight: side = .landscapeRight
        default: side = gripSide983
        }
        set(.landscape, force: side)
        // 983 重试延到 1.8 秒且每次按当前握持边重算（原固定进场那一边，
        // 用户中途换握持边会被旧方向拽回去）；代次/mask 守卫不变
        for delay in [0.4, 1.0, 1.8] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard gen == forceGen974, mask == .landscape, !isLandscape else { return }
                set(.landscape, force: gripSide983)
            }
        }
    }
    /// 974 退出全屏恢复竖屏（原样子）；重试同理，代次作废进全屏的重试
    @MainActor static func exitFullscreen974() {
        if UIDevice.current.userInterfaceIdiom == .pad { return }
        forceGen974 += 1
        let gen = forceGen974
        set(.portrait, force: .portrait)
        // 983 退出重试补 1.0 秒一档（原只有 0.4，cover 关闭动画期请求
        // 被吞后无后手，库页会横着回不来）
        for delay in [0.4, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard gen == forceGen974, mask == .portrait, isLandscape else { return }
                set(.portrait, force: .portrait)
            }
        }
    }
    @MainActor static var isLandscape: Bool {
        windowScene983?.interfaceOrientation.isLandscape ?? false
    }
    /// Snap back to portrait without the rotation animation, then close the player without its slide,
    /// so the library reappears already upright (like Infuse/VidHub).
    /// 935 代次：连关两次播放器时旧的延迟关闭作废，不重复执行 then、
    /// 不提前把动画开关打开（旧版无代次，两个延迟都跑）
    @MainActor private static var leaveGen935 = 0
    @MainActor static func leavePlayer(_ then: @escaping () -> Void) {
        forceGen974 += 1   // 974 作废进全屏的横屏重试，退出不被拽回
        leaveGen935 += 1
        let gen = leaveGen935
        let wasLand = isLandscape
        if wasLand { UIView.setAnimationsEnabled(false) }
        set(.portrait, force: .portrait)
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasLand ? 0.12 : 0)) {
            guard gen == leaveGen935 else { return }
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { then() }
            if wasLand {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    if gen == leaveGen935 { UIView.setAnimationsEnabled(true) }
                }
            }
            // 983 leavePlayer 的竖屏请求被关闭动画吞掉时补一发：
            // mask 已被新播放器改回横屏则守卫拦下，不拽新页
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard gen == leaveGen935, mask == .portrait, isLandscape else { return }
                set(.portrait, force: .portrait)
            }
        }
    }
}

final class OrientationDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }
}
