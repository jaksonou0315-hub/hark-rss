import SwiftUI

@main
struct HarkPlayerApp: App {
    @UIApplicationDelegateAdaptor(OrientationDelegate.self) private var orientationDelegate
    @StateObject private var sources = SourceStore.shared
    @StateObject private var library = LibraryStore.shared
    @StateObject private var router = PlaybackRouter.shared
    @StateObject private var settings = AppSettings.shared
    @ObservedObject private var catPick = CategoryPicker.shared
    @State private var showIntro = true

    init() {
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 800 << 20)
        _ = AppActivity.shared
        MPVGuard.checkLastRun()
        Task { @MainActor in KeyboardIdle.shared.start(); LibrarySync.shared.start(); AutoScan.shared.start(); AudiobookListenLog.shared.start() }     // 1.23.272 有声书今日收听统计（只观察播放器）
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView()
                    .hideTopEdge() // 1.23.117 全局去掉 iOS 26 顶部滚动边缘模糊
                    .environmentObject(sources)
                    .environmentObject(library)
                    .environmentObject(router)
                    .environmentObject(settings)
                // 1.23.76：开机动画改为 boot.mp4；设置里「开机动画」关掉就直接进主页
                if showIntro && UserDefaults.standard.object(forKey: "boot.video") as? Bool ?? true {
                    BootVideo { showIntro = false }.zIndex(10)
                }
            }
            .preferredColorScheme(.dark)
            .sheet(item: $catPick.pick) { CategorySheet(pick: $0) }
            .tint(.white) // 1.23.447 粉只留随机/收藏/正在播放等重点，全局控件中性
            // 1.23.254 原 YueApp 的 onOpenURL：「用 Hark 影音打开」/ 共享来的 txt、epub、pdf 导入「阅」书库
            .onOpenURL { url in
                guard url.isFileURL, ["txt", "epub", "pdf"].contains(url.pathExtension.lowercased()) else { return }
                YUEBridge.start()
                YUEBridge.library.importBooks([url])
            }
        }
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

    var body: some View {
        tabView569
    }

    private var tabView569: some View {
        TabView(selection: $tab) {
            Tab("媒体库", systemImage: "play.rectangle.fill", value: 0) { HomeView() }
            Tab("文件源", systemImage: "folder", value: 1) { FavoriteSourcesView() }
            Tab("服务器", systemImage: "server.rack", value: 2) { SourcesView(mode: .servers) }
            Tab("设置", systemImage: "gearshape", value: 3) { SettingsView() }
            if lastTab == 1 && favSearch {
                Tab(value: 4, role: .search) { FavoriteFilesSearchView() }
            } else if lastTab == 1 {
                Tab("添加", systemImage: "plus", value: 4, role: .search) { Color.clear }
            } else if searchRadio {
                Tab(value: 4, role: .search) { RadioSearchView() }
            } else if searchPodcast {
                Tab(value: 4, role: .search) { PodcastSearchView() }
            } else if searchAudiobook {
                Tab(value: 4, role: .search) { AudiobookSearchView() }
            } else if searchMusic {
                Tab(value: 4, role: .search) { MusicSearchView() }
            } else {
                Tab(value: 4, role: .search) { LibrarySearchView() }
            }
        }
        .environmentObject(artworkEngine)
        // 1.23.490 电子书/漫画全屏页底部菜单点根项：切到对应根 tab（cover 那边随后 dismiss）
        // 1.23.518 搜索页右滑返回上一页（搜索页已取消上方返回键）
        .onReceive(NotificationCenter.default.publisher(for: .harkSearchSwipeBack518)) { _ in
            if tab == 4 { tab = lastTab }
        }
        .onReceive(NotificationCenter.default.publisher(for: .harkSwitchRootTab490)) { n in
            if let t = n.object as? Int { tab = t; if t != 4 { lastTab = t } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .readingAddSource)) { _ in
            // 1.23.218 阅读「添加文件夹来源」：去文件源，打开添加来源
            tab = 1; lastTab = 1
            ReadAfter.run(0.4) { NotificationCenter.default.post(name: .openSourceManager, object: nil) }
        }
        .onChange(of: tab) { old, new in
            if new == 4 && lastTab == 1 && !favSearch {
                // On 文件源 the search slot is a ＋ that opens 文件源管理.
                tab = 1
                NotificationCenter.default.post(name: .openSourceManager, object: nil)
                return
            }
            if new != 4 {
                lastTab = new
                searchRadio = new == 0 && music.radioOn
                searchPodcast = new == 0 && music.podcastOn
                searchAudiobook = new == 0 && music.audiobookOn
                searchMusic = new == 0 && !music.radioOn && !music.podcastOn && !music.audiobookOn && !music.pages.isEmpty
            }
        }
        // 切到搜索时音乐页会消失，所以只在不在搜索标签时更新
        .onChange(of: music.pages) { _, p in if tab != 4 { searchMusic = tab == 0 && !music.radioOn && !music.podcastOn && !music.audiobookOn && !p.isEmpty } }
        // 1.23.399 切到 / 离开电台通道时换搜索页；正在搜索标签里不换（免得搜一半被换掉）
        .onChange(of: music.radioOn) { _, r in
            if tab != 4 {
                searchRadio = tab == 0 && r
                searchMusic = tab == 0 && !r && !music.podcastOn && !music.audiobookOn && !music.pages.isEmpty
            }
        }
        // 1.23.407 切到 / 离开播客通道时换搜索页；正在搜索标签里不换，离开播客恢复原搜索
        .onChange(of: music.podcastOn) { _, r in
            if tab != 4 {
                searchPodcast = tab == 0 && r
                searchMusic = tab == 0 && !r && !music.radioOn && !music.audiobookOn && !music.pages.isEmpty
            }
        }
        // 1.23.409 切到 / 离开有声书通道时换搜索页；正在搜索标签里不换，离开有声书恢复原搜索
        .onChange(of: music.audiobookOn) { _, r in
            if tab != 4 {
                searchAudiobook = tab == 0 && r
                searchMusic = tab == 0 && !r && !music.radioOn && !music.podcastOn && !music.pages.isEmpty
            }
        }
        .onChange(of: favNav.inFolder) { _, v in if tab == 1 { favSearch = v } }
        .onChange(of: router.request?.id) { _, v in if v != nil { PlaybackFocus.shared.claim(.video) } else { PlaybackFocus.shared.release(.video) } }   // 1.23.199 看视频时音乐 / 朗读让出，关掉后交还
        .minimizingTabBar()
        .modifier(MusicAccessory(active: music.active))
        // 1.23.252 第四阶段：音乐播放页 = 同层覆盖层，从迷你条展开（不再是 sheet）；底部标签栏不动，展开后被盖住
        .overlay { MusicExpandHost().environmentObject(artworkEngine) } // 496 播放器覆盖层在 TabView 注入范围外，单独注入同一引擎防 EnvironmentObject 缺失崩溃
        .overlay { TrackMenu550Host().environmentObject(artworkEngine) } // 1.23.552 单曲 ⋯ 底部弹窗宿主（盖播放页）
        .overlay { BookSheet555Host() } // 1.23.555 长按有声书底部弹窗宿主
        .background { RadioPlayerPresenter() }     // 1.23.279 电台在放时迷你条打开电台播放页
        .background { PodcastPlayerPresenter() }   // 播客在放时迷你条打开奶油播客播放页（与播客主页 / 详情同一页）
        .modifier(MusicDeleteHost())
        .modifier(MusicEditHost())
        // 1.23.267 有声书播放页也在上面的 MusicExpandHost 覆盖层里（原来是 sheet）

        .fullScreenCover(item: $router.request) { r in
            PlayerEntry(request: r)
                .onAppear { TimeMeshPause.shared.videoFullscreen = true }       // 1.23.135 背景动画暂停省电
                .onDisappear { TimeMeshPause.shared.videoFullscreen = false }
        }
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
    @MainActor static var isLandscape: Bool {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.interfaceOrientation.isLandscape ?? false
    }
    /// Snap back to portrait without the rotation animation, then close the player without its slide,
    /// so the library reappears already upright (like Infuse/VidHub).
    @MainActor static func leavePlayer(_ then: @escaping () -> Void) {
        let wasLand = isLandscape
        if wasLand { UIView.setAnimationsEnabled(false) }
        set(.portrait, force: .portrait)
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasLand ? 0.12 : 0)) {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { then() }
            if wasLand { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { UIView.setAnimationsEnabled(true) } }
        }
    }
}

final class OrientationDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }
}
