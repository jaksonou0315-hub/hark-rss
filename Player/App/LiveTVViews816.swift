import SwiftUI

// 816 IPTV 独立通道页面（海报风设计图口径，440 屏基准量比例）：
// 主页大海报（约 53% 屏高）+ 分类胶囊 + 频道三列网格；节目指南、
// 频道搜索、直播源管理。字号锁定、玻璃在内容后、iPad 列数自适应+宽上限。

enum LiveRoute816: Hashable {
    case player(String, [String])   // channelID, 上下频道切换列表
    case guide
    case manage
}

struct LiveTVHome816: View {   // 837 IPTV 首页走 IPTVStore 门面（数据同 LiveTVStore816）
    @ObservedObject private var store = IPTVStore.shared
    @State private var group: String? = nil
    @State private var path: [LiveRoute816] = []
    @State private var showAdd = false
    @State private var tick818 = Date()   // 818 当前节目随时间推进，不停在进页那一刻
    @State private var visible875 = false   // 875 H20 隐藏时停 tick

    private var hero: LiveChannel816? {
        store.recentChannels.first ?? store.favoriteChannels.first ?? store.visibleChannels830.first
    }
    private var shown: [LiveChannel816] { store.channels(in: group) }

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { outer844 in   // 844 先量状态栏安全区，再让 hero 贴屏顶
            // 858 iPad 横屏内容不再卡 800 居中留大黑边：宽上限放宽到 1120，
            // 手机与 iPad 竖屏口径不变（800 本就 ≥ 屏宽）
            let wide858 = Device.isPad && outer844.size.width > outer844.size.height
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    heroView(topInset844: outer844.safeAreaInsets.top, wide858: wide858)
                    liveErrorBanner933
                    if store.visibleChannels830.isEmpty {
                        emptyView
                    } else {
                        pills
                        grid(wide858: wide858)
                    }
                    Color.clear.frame(height: 90)
                }
                .frame(maxWidth: wide858 ? 1120 : 800)
                .frame(maxWidth: .infinity)
            }
            .background(LiveBG816().ignoresSafeArea())
            .navigationDestination(for: LiveRoute816.self) { r in
                switch r {
                case .player(let id, let list): LivePlayer816(channelID: id, listIDs: list, path871: $path)
                case .guide: LiveGuide816(path: $path)
                case .manage: LiveManage816()
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showAdd) { LiveSubEditor816(sub: nil) }
            .refreshable { await store.refreshAll() }   // 818 下拉刷新口径与菜单「刷新全部」一致
            .onChange(of: store.loaded820) { _, loaded in
                // 820 缓存解码落地后频道仍空且有订阅，才自动刷新（与 task 首判同一口径）
                if loaded, store.visibleChannels830.isEmpty, store.hasEnabledSub830 {
                    Task { await store.refreshAll() }
                }
            }
            .onChange(of: store.groups) { _, gs in
                if let g = group, !gs.contains(g) { group = nil }   // 818 当前分组被删/刷新没了，回到全部不空网格
            }
            .onAppear { visible875 = true; tick818 = Date() }
            .onDisappear { visible875 = false }
            .task(id: visible875) {
                guard visible875 else { return }   // 875 H20 切 tab/推页隐藏停跑
                // 820 本地缓存后台解码未完成时不误判空频道触发全量刷新
                if store.loaded820, store.visibleChannels830.isEmpty, store.hasEnabledSub830 { await store.refreshAll() }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                    tick818 = Date()
                }
            }
            .ignoresSafeArea(edges: .top)   // 844 hero 贴屏顶，消状态栏下空带
            }
        }
        .dynamicTypeSize(.large)
        .preferredColorScheme(.dark)
    }

    private func heroView(topInset844: CGFloat, wide858: Bool = false) -> some View {
        // 847 顶部大图改当前节目图片（无图退 logo，见 LivePoster816）
        let heroProgram847 = hero.flatMap { store.nowNext(for: $0, at: tick818).now }
        return GeometryReader { geo in
            let w = geo.size.width
            // 858 iPad 横屏 hero 略增高配宽幅，竖屏/手机不变
            let h: CGFloat = wide858 ? 400 : (Device.isPad ? 360 : 380)   // 829 缩小: 440屏约40%屏高
            ZStack(alignment: .bottomLeading) {
                LivePoster816(channel: hero, big: true, program847: heroProgram847)
                    .frame(width: w, height: h)
                    .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.55), Color(red: 0.03, green: 0.03, blue: 0.06)],
                               startPoint: .center, endPoint: .bottom)
                    .frame(width: w, height: h)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("IPTV").font(.system(size: 24, weight: .bold))
                        Spacer()
                        Menu {
                            Button { path.append(.guide) } label: { Label("节目指南", systemImage: "calendar") }
                            Button { path.append(.manage) } label: { Label("直播源管理", systemImage: "antenna.radiowaves.left.and.right") }
                            Button { Task { await store.refreshAll() } } label: { Label("刷新全部", systemImage: "arrow.clockwise") }
                        } label: {
                            Group {
                                if !store.refreshing.isEmpty || store.refreshingEPG {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold))
                                }
                            }
                            .frame(width: 44, height: 44).contentShape(Circle())
                            .glass(in: Circle(), interactive: true)   // 820 玻璃移 label 内（照 StudyChrome，数值不变）
                        }
                        .accessibilityLabel("直播菜单")
                    }
                    Spacer()
                    if let hero {
                        Text("● LIVE").font(.system(size: 12, weight: .bold))
                            .padding(.horizontal, 12).frame(height: 26)
                            .background(Color.red, in: Capsule())
                        Text(hero.name).font(.system(size: 26, weight: .bold)).lineLimit(1)
                        Text(heroSubtitle(hero)).font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                        heroButtons818(hero)
                    } else {
                        Text("直播电视").font(.system(size: 26, weight: .bold))
                        Text("添加 M3U / TXT 直播源开始观看").font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 24)
                .padding(.top, topInset844 + 6)   // 844 标题行安全区下6（原48叠安全区空一截）
                .padding(.bottom, 18)
                .frame(width: w, height: h, alignment: .topLeading)
            }
            .frame(width: w, height: h)
        }
        .frame(height: wide858 ? 400 : (Device.isPad ? 360 : 380))
    }

    /// 933 首页明说刷新/EPG 失败（原只在直播源管理页，首页下拉刷新失败无声）
    @ViewBuilder private var liveErrorBanner933: some View {
        let subErrors933 = store.subscriptions.filter { $0.isEnabled830 && $0.lastError != nil }
        if !subErrors933.isEmpty || store.epgLastError818 != nil {
            Button { path.append(.manage) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(subErrors933) { sub933 in
                        Label("「\(sub933.name)」刷新失败：\(sub933.lastError ?? "")",
                              systemImage: "exclamationmark.triangle")
                            .font(.system(size: 13)).lineLimit(2)
                    }
                    if let e933 = store.epgLastError818 {
                        Label(e933, systemImage: "calendar.badge.exclamationmark")
                            .font(.system(size: 13)).lineLimit(2)
                    }
                    Text("点按去直播源管理查看").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                }
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
        }
    }

    private func heroButtons818(_ hero: LiveChannel816) -> some View {
    HStack(spacing: 10) {
        Button { open(hero) } label: {
            Label("立即观看", systemImage: "play.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 20).frame(height: 44).contentShape(Capsule())
                .background { Capsule().fill(Color.white).frame(height: 42) }
        }.buttonStyle(.plain)
        Button { store.toggleFavorite(hero) } label: {
            Label(store.favorites.contains(hero.id) ? "已收藏" : "收藏",
                  systemImage: store.favorites.contains(hero.id) ? "heart.fill" : "heart")
                .font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 14).frame(height: 44).contentShape(Capsule())
        }
        .glass(in: Capsule(), interactive: true)
        Button { path.append(.guide) } label: {
            Text("节目单").font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 14).frame(height: 44).contentShape(Capsule())
        }
        .glass(in: Capsule(), interactive: true)
    }
    }

    private func heroSubtitle(_ c: LiveChannel816) -> String {
        if let now = store.nowNext(for: c, at: tick818).now {
            return "\(now.title) · \(LiveFmt816.time(now.start))–\(LiveFmt816.time(now.stop))"
        }
        return c.group
    }
    private func open(_ c: LiveChannel816) {
        // 818 hero 可能不在当前分组：列表必须含当前频道，否则上下频道假死
        let base = shown.contains(where: { $0.id == c.id }) ? shown : store.visibleChannels830
        path.append(.player(c.id, base.map(\.id)))
    }

    private var pills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                pill("全部", selected: group == nil) { group = nil }
                ForEach(store.groups, id: \.self) { g in
                    pill(g, selected: group == g) { group = g }
                }
            }
            .padding(.horizontal, 24)
        }
    }
    private func pill(_ t: String, selected: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.system(size: 14, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? .black : .white)
                .padding(.horizontal, 18).frame(height: 44).contentShape(Capsule())
                .background { Capsule().fill(selected ? Color.white : Color.white.opacity(0.14)).frame(height: 36) }
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.7))
        }.buttonStyle(.plain)
    }

    private func grid(wide858: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(group ?? "热门频道").font(.system(size: 19, weight: .bold))
                Spacer()
                Text("\(shown.count) 个频道").font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
            }
            .padding(.horizontal, 24)
            if shown.isEmpty {
                VStack(spacing: 12) {
                    Text("这个分组暂时没有频道").font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.65))
                    Button("看全部频道") { group = nil }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 20).frame(height: 42)
                        .background(Color.white, in: Capsule())
                }
                .frame(maxWidth: .infinity).padding(.vertical, 30)
            } else {
                // 858 iPad 横屏卡最小宽 150（1120 内容约 6 列），不摊成一排小卡
                LazyVGrid(columns: [GridItem(.adaptive(minimum: wide858 ? 150 : (Device.isPad ? 128 : 96)), spacing: 12)],
                          spacing: 14) {
                    ForEach(shown) { c in
                        LiveCard816(channel: c, now818: tick818) { open(c) }
                    }
                }
                .padding(.horizontal, 24)
            }
        }
        .foregroundStyle(.white)
    }

    private var emptyView: some View {
        VStack(spacing: 14) {
            Image(systemName: "tv").font(.system(size: 34)).foregroundStyle(.white.opacity(0.5))
            Text(store.subscriptions.isEmpty ? "还没有直播源"
                 : store.hasEnabledSub830 ? "直播源里没有频道" : "直播源已停用")
                .font(.system(size: 16, weight: .semibold))
            Text("支持 M3U / TXT 订阅，XMLTV 节目单可选")
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
            Button { showAdd = true } label: {
                Label("添加直播源", systemImage: "plus")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 22).frame(height: 44)
                    .background(Color.white, in: Capsule())
            }.buttonStyle(.plain)
            if !store.subscriptions.isEmpty {
                Button("直播源管理") { path.append(.manage) }
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.8))
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
    }
}

struct LiveCard816: View {
    let channel: LiveChannel816
    var now818: Date = Date()
    var onTap: () -> Void
    @ObservedObject private var store = IPTVStore.shared
    @State private var health850: StreamProbe.Health839? = nil   // 850 本卡耗时本地状态
    private var urls848: [URL] { channel.urls.compactMap { URL(string: $0) } }
    var body: some View {
        // 847 卡面改当前节目图片，副题与图共用同一次 nowNext
        let nowProgram847 = store.nowNext(for: channel, at: now818).now
        return Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                LivePoster816(channel: channel, big: false, program847: nowProgram847)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        Text("LIVE").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 7).frame(height: 18)
                            .background(Color.red.opacity(0.9), in: Capsule())
                            .padding(8)
                    }
                    .overlay(alignment: .topTrailing) {
                        // 848 右上角网络响应耗时（多线路取最快），收藏心保留在耗时旁
                        HStack(spacing: 4) {
                            latencyBadge848
                            if store.favorites.contains(channel.id) {
                                Image(systemName: "heart.fill").font(.system(size: 13))
                                    .foregroundStyle(.pink)

                            }
                        }
                        .padding(8)
                    }
                Text(channel.name).font(.system(size: 13, weight: .semibold))
                    .lineLimit(1).frame(height: 18, alignment: .leading)
                Text(nowProgram847?.title ?? channel.group)
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1).frame(height: 14, alignment: .leading)
            }
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { store.toggleFavorite(channel) } label: {
                Label(store.favorites.contains(channel.id) ? "取消收藏" : "收藏频道", systemImage: "heart")
            }
        }
        .task(id: channel.id) {
            // 848 卡片出现才测速，错峰发起；60 秒内有结果不重测（StreamProbe 内置）
            let slot = channel.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 6
            if slot > 0 { try? await Task.sleep(nanoseconds: UInt64(slot) * 120_000_000) }
            guard !Task.isCancelled else { return }
            urls848.forEach { StreamProbe.shared.request($0) }
            health850 = await StreamProbe.shared.waitHealth850(urls848)
        }
    }

    /// 848 响应耗时胶囊：绿点 <400ms、橙 <1200ms、红更慢/不可用，未测完显 …
    private var latencyBadge848: some View {
        let health = health850
        return HStack(spacing: 4) {
            Circle().fill(health?.color ?? .gray).frame(width: 6, height: 6)
            Text(health?.label ?? "···")
                .font(.system(size: 9, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 6).frame(height: 18)
        .background(Color.black.opacity(0.45), in: Capsule())
    }
}

/// 海报面：847 优先当前节目图片铺满（EPG 节目图 → 按节目名严格同名查 TMDB
/// backdrop/poster），无图/加载失败退回 tvg-logo 原样居中（不裁不换），
/// 再无 logo 用分组色渐变+电视图标。871 播放页接下来卡传 program847 同口径。
struct LivePoster816: View {
    let channel: LiveChannel816?
    var big: Bool
    var program847: LiveProgram816? = nil
    @State private var art847: (key: String, url: URL)? = nil

    private var programKey847: String { program847?.stableID818 ?? "" }
    /// EPG 自带节目图优先，不用再查
    private var epgArt847: URL? { program847?.icon847.flatMap { LiveFmt816.logoURL818($0) } }
    private var artURL847: URL? {
        if let epgArt847 { return epgArt847 }
        guard art847?.key == programKey847, let u = art847?.url else { return nil }
        // 850 TMDB 图按显示尺寸降档：小卡 w500、大图 w780（原 w1280 解码进 120pt 卡）
        let s = u.absoluteString
        if s.contains("image.tmdb.org") {
            return URL(string: s.replacingOccurrences(of: "/w1280/", with: big ? "/w780/" : "/w500/")) ?? u
        }
        return u
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: LiveFmt816.colors(for: channel?.group ?? "直播"),
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            logoLayer847
            if let artURL847 {
                AsyncImage(url: artURL847) { phase in
                    if let img = phase.image {
                        img.resizable().scaledToFill()
                            .frame(minWidth: 0, maxWidth: .infinity,
                                   minHeight: 0, maxHeight: .infinity)
                            .clipped()
                            .transition(.opacity)
                    } else { Color.clear }   // 加载中/失败露下层 logo，不闪空
                }
                .animation(.easeInOut(duration: 0.25), value: artURL847)
            }
        }
        .task(id: programKey847) {
            guard epgArt847 == nil, let program847 else { return }
            let key = programKey847
            if let url = await LiveProgramArt847.url(for: program847.title, urgent: big) {
                if !Task.isCancelled { art847 = (key, url) }
            }
        }
    }

    private var logoLayer847: some View {
        Group {
            if let logo = channel?.logo, let url = LiveFmt816.logoURL818(logo) {
                AsyncImage(url: url) { phase in
                    if let img = phase.image {
                        if big && Device.isPad {
                            // 858 iPad 大图 logo 封顶 420×180 居中，不再随 800+ 宽 hero 撑满
                            img.resizable().scaledToFit()
                                .frame(maxWidth: 420, maxHeight: 180)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            img.resizable().scaledToFit()
                                .padding(big ? 56 : 14)
                        }
                    } else { fallback }
                }
            } else { fallback }
        }
    }
    private var fallback: some View {
        VStack(spacing: 8) {
            Image(systemName: "tv.fill").font(.system(size: big ? 48 : 26))
                .foregroundStyle(.white.opacity(0.85))
            if big, let n = channel?.name {
                Text(n).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
            }
        }
    }
}

/// 847 当前节目图片查找：EPG 没带节目图时，按清理后的节目名查 TMDB，
/// 只认标题/原名严格同名的结果（新闻/综艺期号查不到就退 logo，不拿错图充数）。
/// 结果（含查不到）按节目名持久缓存，同名节目只查一次；同节目多卡共用在飞任务。
@MainActor
enum LiveProgramArt847 {
    // 875 847 缓存带时间戳：值格式 "<epoch>|<url或空>"；空结果 7 天过期重查、
    // 成功 30 天；旧格式无时间戳视为过期。网络失败不缓存（与无结果区分）。
    private static var cache847: [String: String]? = nil
    private static var inFlight847: [String: Task<URL?, Never>] = [:]
    private static let defaultsKey847 = "live847.programArt"

    private static func cached847(_ title: String) -> (hit: Bool, url: URL?) {
        guard let raw = loadCache847()[title],
              let bar = raw.firstIndex(of: "|"),
              let epoch = Double(raw[..<bar]) else { return (false, nil) }
        let urlStr = String(raw[raw.index(after: bar)...])
        let age = Date().timeIntervalSince1970 - epoch
        let ttl = urlStr.isEmpty ? 7 * 86400.0 : 30 * 86400.0
        guard age < ttl else { return (false, nil) }
        return (true, urlStr.isEmpty ? nil : URL(string: urlStr))
    }

    static func url(for rawTitle: String, urgent: Bool) async -> URL? {
        let title = cleanTitle847(rawTitle)
        guard title.count >= 2, !isGeneric875(title) else { return nil }
        let c0 = cached847(title)
        if c0.hit { return c0.url }
        if let task = inFlight847[title] { return await task.value }
        // 卡片错峰查（大图不等）；延迟在调用方任务里，快速滑过取消就不发请求
        if !urgent {
            let slot = title.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 5
            if slot > 0 { try? await Task.sleep(nanoseconds: UInt64(slot) * 150_000_000) }
            guard !Task.isCancelled else { return nil }
            let c1 = cached847(title)
            if c1.hit { return c1.url }
            if let task = inFlight847[title] { return await task.value }
        }
        let task = Task<URL?, Never> { @MainActor in
            let result = await lookup847(title)
            switch result {
            case .found(let u): store847(title, u)
            case .notFound: store847(title, nil)          // 真无结果才缓存空（7 天）
            case .failed, .noKey: break                   // 875 网络失败/无 Key 不缓存，下次重查
            }
            inFlight847[title] = nil
            if case .found(let u) = result { return u }
            return nil
        }
        inFlight847[title] = task
        return await task.value
    }

    private enum Lookup875 { case found(URL), notFound, failed, noKey }

    /// 875 通用名拒绝：新闻/天气类节目名同名必错配，退 logo 不查
    private static func isGeneric875(_ title: String) -> Bool {
        let t = normalize847(title)
        let exact: Set<String> = ["新闻", "天气预报", "天气", "新闻联播", "焦点访谈",
                                  "朝闻天下", "新闻直播间", "整点新闻", "午间新闻",
                                  "晚间新闻", "新闻30分", "共同关注", "东方时空",
                                  "天气预报节目", "气象", "资讯", "直播", "转播", "重播"]
        if exact.contains(t) { return true }
        return ["新闻", "天气预报", "天气资讯", "气象预报"].contains { t.hasSuffix($0) }
    }

    /// tv 严格同名优先，其次 movie；同名但无 backdrop/poster 的跳过继续找；
    /// 任一侧网络失败且另一侧无命中 = failed（不缓存空结果冒充无此节目）
    private static func lookup847(_ title: String) async -> Lookup875 {
        let want = normalize847(title)
        var sawFailure875 = false
        for tv in [true, false] {
            switch await search875(title, tv: tv) {
            case .failed: sawFailure875 = true
            case .noKey: return .noKey
            case .hits(let hits):
                if let m = hits.first(where: {
                    (normalize847($0.title) == want
                     || normalize847($0.originalTitle ?? "") == want)
                    && (Device.isPad ? $0.backdrop != nil : $0.poster != nil)
                }), let u = Device.isPad ? m.backdrop : m.poster {
                    return .found(u)
                }
            }
        }
        return sawFailure875 ? .failed : .notFound
    }

    private enum Search875 { case hits([TMDBMatch]), failed, noKey }

    /// 自建 TMDB 搜索请求区分失败/无结果（searchList 两者同为 []）；
    /// 请求口径照 Metadata.request：Bearer/ api_key、language、TMDBHost。
    private static func search875(_ query: String, tv: Bool) async -> Search875 {
        let key = AppSettings.shared.tmdbKey.trimmed
        guard !key.isEmpty else { return .noKey }
        var c = URLComponents(string: "https://\(HTTP.TMDBHost.current)/3/search/\(tv ? "tv" : "movie")")!
        var items = [URLQueryItem(name: "query", value: query),
                     URLQueryItem(name: "include_adult", value: "false"),
                     URLQueryItem(name: "language", value: AppSettings.shared.tmdbLanguage)]
        var headers = ["Accept": "application/json"]
        if key.hasPrefix("eyJ") { headers["Authorization"] = "Bearer \(key)" }
        else { items.append(URLQueryItem(name: "api_key", value: key)) }
        c.queryItems = items
        guard let url = c.url else { return .failed }
        do {
            let o = try await HTTP.json(HTTP.request(url, headers: headers))
            return .hits(o.arr("results").prefix(20).map { TMDB.match($0, kind: tv ? "tv" : "movie") })
        } catch {
            return .failed
        }
    }

    /// 去集数/期号/括号备注：「寻秦记 (23)」「超级农人秀-2026-171」→ 节目名本身
    static func cleanTitle847(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"[\[【(（][^\]】)）]*[\]】)）]"#,
            #"(?i)\bS\d{1,3}(E\d{1,3})?\b"#,
            #"第[一二三四五六七八九十百\d]+[集期回部季]"#,
            #"[-_—·\s]+\d{4}[-_]\d{1,4}$"#,
            #"[-_—·\s]+\d{1,4}$"#,
            #"[-_—·\s]+(重播|直播|首播|精选)$"#,
        ]
        for p in patterns {
            t = t.replacingOccurrences(of: p, with: " ", options: .regularExpression)
        }
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " -_—·:：|/"))
    }

    private static func normalize847(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func loadCache847() -> [String: String] {
        if let cache847 { return cache847 }
        let v = UserDefaults.standard.dictionary(forKey: defaultsKey847) as? [String: String] ?? [:]
        cache847 = v
        return v
    }
    private static var saveTask850: Task<Void, Never>?
    private static func store847(_ title: String, _ url: URL?) {
        var v = loadCache847()
        if v.count >= 600 { v.removeAll() }   // 封顶防无限涨，清掉重查
        v[title] = "\(Int(Date().timeIntervalSince1970))|\(url?.absoluteString ?? "")"
        cache847 = v
        // 850 合并落盘：原每个结果都把整份 600 项字典写 UserDefaults（主线程）
        saveTask850?.cancel()
        saveTask850 = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let cache847 else { return }
            UserDefaults.standard.set(cache847, forKey: defaultsKey847)
        }
    }
}

/// 845 节目指南行首图：只显频道 logo（不再套分组渐变把 logo 缩小），
/// 白底衬保证深色/黑色 logo 在深卡上也看得清；无 logo/加载失败只留电视图标。
/// 867 时间轴左列沿用此口径，频道名在 logo 下方。
struct LiveGuideLogo845: View {
    let channel: LiveChannel816
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.94))
            if let url = LiveFmt816.logoURL818(channel.logo) {
                AsyncImage(url: url) { phase in
                    if let img = phase.image {
                        img.resizable().scaledToFit().padding(4)
                    } else { fallback845 }
                }
            } else { fallback845 }
        }
        .frame(width: 52, height: 38)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    private var fallback845: some View {
        Image(systemName: "tv.fill").font(.system(size: 18))
            .foregroundStyle(Color.black.opacity(0.35))
    }
}

struct LiveBG816: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.07, green: 0.08, blue: 0.14),
                                Color(red: 0.03, green: 0.03, blue: 0.06)],
                       startPoint: .top, endPoint: .bottom)
    }
}

enum LiveFmt816 {
    private static let timeFmt818: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()
    static func time(_ d: Date) -> String { timeFmt818.string(from: d) }
    /// 839 时长文案（已播/还剩/节目时长）
    static func minutes839(_ t: TimeInterval) -> String {
        let m = max(Int(t / 60), 0)
        return m >= 60 ? "\(m / 60) 小时 \(m % 60) 分钟" : "\(m) 分钟"
    }
    /// 818 logo 地址含空格/中文/协议相对时编码后加载（原值不改，只为能打开）
    static func logoURL818(_ logo: String) -> URL? {
        let t = logo.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let full = t.hasPrefix("//") ? "https:" + t : t
        if let u = URL(string: full), u.scheme != nil { return u }
        return full.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
            .flatMap { URL(string: $0) }
    }
    static func colors(for group: String) -> [Color] {
        let palette: [[Color]] = [
            [.indigo, .purple], [.blue, .cyan], [.orange, .pink], [.teal, .green],
            [.red, .orange], [.purple, .pink], [.blue, .indigo], [.brown, .orange],
        ]
        var h = 0
        for u in group.unicodeScalars { h = (h &* 31 &+ Int(u.value)) % palette.count }
        return palette[abs(h) % palette.count].map { $0.opacity(0.75) }
    }
}

// MARK: - 直播收藏/最近（864 按直播主页风截图重做；866 顶部搜索取消，只剩收藏+最近观看）
struct LiveSearch816: View {
    @ObservedObject private var store = LiveTVStore816.shared
    @State private var path: [LiveRoute816] = []
    @State private var showAdd = false
    @State private var editing864 = false
    @State private var showAll864 = false
    @State private var confirmClear864 = false
    @State private var avgMs864: Int? = nil
    // 868 按节目找合并进本页（顶部不要搜索框，右下角搜索圆打开的就是本页、无输入框）：
    // 分类胶囊+即将开始+正在热播+明天值得看，收藏/最近原样保留在下方。
    private enum Cat868: Equatable { case all, fav, group(String) }
    private struct Item868: Identifiable {
        let channel: LiveChannel816
        let program: LiveProgram816
        var id: String { channel.id + "|" + program.stableID818 }
    }
    @State private var category868: Cat868 = .all
    @State private var tick868 = Date()
    @State private var upcoming868: [Item868] = []
    @State private var hot868: [Item868] = []
    @State private var tomorrow868: [Item868] = []
    @State private var reminderIDs868: Set<String> = []
    @State private var toast868: String? = nil
    @State private var toastTask868: Task<Void, Never>? = nil
    @State private var alert868: String? = nil
    // 869 底部浮动搜索胶囊（用户发视频确认：点底栏搜索圆进本页，底部胶囊点开
    // 键盘升起、输入胶囊贴键盘上方+历史词胶囊+右侧圆形关闭；顶部不要常显搜索框）。
    private enum Filter869 { case all, channel, program }
    @State private var searching869 = false
    @State private var query869 = ""
    @FocusState private var focused869: Bool
    @State private var filter869: Filter869 = .all
    @State private var history869: [String] = []
    @State private var channelResults869: [LiveChannel816] = []
    @State private var programResults869: [Item868] = []
    @State private var searched869 = false   // 当前词防抖搜索已完成（区分未搜/无结果）
    @ObservedObject private var music869 = MusicPresence.shared   // 869 旧系统迷你条避让
    @Environment(\.searchActive593) private var searchActive875   // 875 H20 保活隐藏页停跑
    @State private var recomputeGen875 = 0
    @State private var searchGen875 = 0
    private static let historyKey869 = "live816.searchHistory869"   // 直播独立历史，不串其他频道
    private var trimmed869: String { query869.trimmingCharacters(in: .whitespaces) }

    private var stats864: String {
        let n = store.visibleChannels830.count
        if let avgMs864 { return "\(n) 个频道 · 平均 \(avgMs864)ms" }
        return "\(n) 个频道 · 收藏 \(store.favoriteChannels.count)"
    }
    private func refreshAvg864() {
        // 864 平均耗时只算已真测速的收藏/最近频道最快线路，无样本不显平均不造数
        var vals: [Int] = []
        for c in store.favoriteChannels + store.recentChannels {
            let urls = c.urls.compactMap { URL(string: $0) }
            if case .ok(let ms)? = StreamProbe.shared.bestHealth848(urls) { vals.append(ms) }
        }
        avgMs864 = vals.isEmpty ? nil : vals.reduce(0, +) / vals.count
    }

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { outer864 in
                // 864 iPad 横屏同 858 口径内容上限 1120，手机/iPad 竖屏 800
                let wide864 = Device.isPad && outer864.size.width > outer864.size.height
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header864
                        if searching869 {
                            searchSections869
                        } else {
                            chips868
                            upcomingSection868
                            hotSection868
                            if !tomorrow868.isEmpty { tomorrowSection868 }
                            favorites864
                            if !store.recentChannels.isEmpty {
                                section864("最近观看", Array(store.recentChannels.prefix(8))) {
                                    Button("清除") { confirmClear864 = true }
                                        .font(.system(size: 14)).foregroundStyle(.white.opacity(0.75))
                                        .frame(height: 44).contentShape(Rectangle())
                                }
                            }
                            addCard
                        }
                        // 869 底部留白：浮动胶囊由 safeAreaInset 占位，这里再留
                        // 迷你播放条高度，最后一区不被胶囊/迷你条压住
                        Color.clear.frame(height: 90)
                    }
                    .padding(.horizontal, 20).padding(.top, 18)
                    .frame(maxWidth: wide864 ? 1120 : 800).frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.immediately)   // 869 同其他搜索页口径
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar869(wide864: wide864) }
                .background { if Device.isPad { LiveBG816().ignoresSafeArea() } else { Color(red: 0.03, green: 0.03, blue: 0.06).ignoresSafeArea() } }   // 978 iPad 同主页渐变；983 手机恢复原纯色
                .foregroundStyle(.white)
                .toolbar(.hidden, for: .navigationBar)
                .tapBlankDismissKeyboard801()   // 801 点空白收键盘不吞点按
                .navigationDestination(for: LiveRoute816.self) { r in
                    switch r {
                    case .player(let id, let list): LivePlayer816(channelID: id, listIDs: list, path871: $path)
                    case .guide: LiveGuide816(path: $path)
                    case .manage: LiveManage816()
                    }
                }
                .sheet(isPresented: $showAdd) { LiveSubEditor816(sub: nil) }
                .sheet(isPresented: $showAll864) { allChannels864 }
                .confirmationDialog("清除最近观看？", isPresented: $confirmClear864, titleVisibility: .visible) {
                    Button("清除", role: .destructive) { store.clearRecents864() }
                    Button("取消", role: .cancel) {}
                } message: { Text("最近观看记录会全部清掉，收藏不受影响。") }
                .overlay(alignment: .bottom) {
                    if let toast868 {
                        Text(toast868).font(.system(size: 13, weight: .medium))
                            .padding(.horizontal, 16).frame(height: 38)
                            .background(Color.black.opacity(0.82), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
                            .padding(.bottom, searching869 ? 150 : 170)   // 869 浮动胶囊上方，不压胶囊/底栏
                    }
                }
                .alert("开播提醒", isPresented: Binding(
                    get: { alert868 != nil },
                    set: { if !$0 { alert868 = nil } }
                )) {
                    Button("好", role: .cancel) {}
                } message: {
                    Text(alert868 ?? "")
                }
                .task(id: searchActive875) {
                    // 875 H20 保活隐藏时整段停跑（task 随 id 取消），激活再重算
                    guard searchActive875 else { return }
                    tick868 = Date()
                    recompute868()
                    reminderIDs868 = await LiveReminder839.reconcile875()
                    recompute868()   // 已提醒的明天节目读到待触发通知后再入选
                    var rounds868 = 0
                    while !Task.isCancelled {
                        refreshAvg864()
                        try? await Task.sleep(nanoseconds: 15_000_000_000)   // 875 tick 15 秒不过期
                        rounds868 += 1
                        tick868 = Date()
                        if rounds868 % 4 == 0 {   // 每分钟后台重算节目区
                            recompute868()
                            reminderIDs868 = await LiveReminder839.reconcile875()
                        }
                    }
                }
                .onAppear {
                    history869 = UserDefaults.standard.stringArray(forKey: Self.historyKey869) ?? []
                }
                .task(id: query869) {
                    // 869 输入防抖 250ms 再搜，不每字全扫频道/EPG
                    let q = trimmed869
                    searched869 = false
                    if q.isEmpty {
                        channelResults869 = []; programResults869 = []
                        return
                    }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled, searchActive875 else { return }
                    await runSearch869(q)
                }
                .onChange(of: category868) { _, _ in if searchActive875 { recompute868() } }
                .onChange(of: store.channels) { _, _ in
                    // 875 删频道后搜索结果同步剔除，点结果不再进死页
                    let alive875 = Set(store.visibleChannels830.map(\.id))
                    channelResults869.removeAll { !alive875.contains($0.id) }
                    programResults869.removeAll { !alive875.contains($0.channel.id) }
                    if searchActive875 { recompute868() }
                }
                .onChange(of: store.programs) { _, _ in if searchActive875 { recompute868() } }
                .onChange(of: store.favorites) { _, _ in if searchActive875 { recompute868() } }
                .onChange(of: store.recents) { _, _ in if searchActive875 { recompute868() } }
                .onChange(of: store.groups) { _, gs in
                    if case .group(let g) = category868, !gs.contains(g) { category868 = .all }
                }
            }
        }
        .dynamicTypeSize(.large)
        .preferredColorScheme(.dark)
        .searchSwipeBackRoot518()
    }

    private var header864: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("直播").font(.system(size: 34, weight: .bold))
            Spacer()
            Text(stats864).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
        }
    }

    // MARK: - 868 节目发现区（分类/即将开始/正在热播/明天值得看）
    // EPG 数据无节目类型字段，分类不写死电影/综艺等假类型：全部/收藏/真实分组，
    // 只过滤下面三个节目区，收藏/最近区不受影响。
    private var chips868: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                chip868("全部", selected: category868 == .all) { category868 = .all }
                chip868("收藏", selected: category868 == .fav) { category868 = .fav }
                ForEach(store.groups, id: \.self) { g in
                    chip868(g, selected: category868 == .group(g)) { category868 = .group(g) }
                }
            }
            .padding(.vertical, 1)
        }
    }
    private func chip868(_ t: String, selected: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.system(size: 14, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? .black : .white)
                .lineLimit(1)
                .padding(.horizontal, 18).frame(height: 44).contentShape(Capsule())
                .background { Capsule().fill(selected ? Color.white : Color.white.opacity(0.14)).frame(height: 36) }
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.7))
        }.buttonStyle(.plain)
    }

    private func sectionHead868(_ title: String, _ trailing: String) -> some View {
        HStack {
            Text(title).font(.system(size: 20, weight: .bold))
            Spacer()
            Text(trailing).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
        }
    }
    private func empty868(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(.white.opacity(0.72))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
    }

    private var upcomingSection868: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHead868("即将开始", "未来 30 分钟")
            if upcoming868.isEmpty {
                empty868(store.hasEPG ? "未来 30 分钟没有要开播的节目" : "暂无节目单，添加带节目单的直播源后这里会显示即将开始的节目")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(upcoming868) { item in upcomingCard868(item) }
                    }
                    .padding(.vertical, 1)
                }
                    }
        }
    }
    private func upcomingCard868(_ item: Item868) -> some View {
        let mins = max(1, Int(ceil(item.program.start.timeIntervalSince(tick868) / 60)))
        let reminded = reminderIDs868.contains(LiveReminder839.id(item.channel.id, item.program))
        return Button { toggleReminder868(item) } label: {
            VStack(alignment: .leading, spacing: 0) {
                LivePoster816(channel: item.channel, big: false, program847: item.program)
                    .frame(width: 156, height: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        Text("\(mins) 分钟后").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9).frame(height: 24)
                            .background(Color(red: 232 / 255, green: 52 / 255, blue: 52 / 255), in: Capsule())
                            .padding(10)
                    }
                Text(item.program.title).font(.system(size: 15, weight: .semibold))
                    .lineLimit(1).padding(.top, 8)
                Text("\(item.channel.name) · \(LiveFmt816.time(item.program.start)) 开始")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1).padding(.top, 3)
                remindPill868(reminded).padding(.top, 10)
            }
            .frame(width: 156, alignment: .leading)
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.program.title)，\(mins) 分钟后在\(item.channel.name)开播，\(reminded ? "已设提醒，点按取消" : "点按设提醒")")
    }
    private func remindPill868(_ reminded: Bool) -> some View {
        Text(reminded ? "已提醒" : "提醒我")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(reminded ? Color(red: 60 / 255, green: 40 / 255, blue: 0) : .black)
            .padding(.horizontal, 16).frame(height: 28)
            .background(reminded ? Color(red: 1, green: 196 / 255, blue: 64 / 255) : Color.white,
                        in: Capsule())
    }

    private var hotSection868: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHead868("正在热播", hot868.isEmpty ? "" : "\(hot868.count) 个节目")
            if hot868.isEmpty {
                empty868(store.hasEPG ? "这个分类现在没有正在播的节目" : "暂无节目单，添加带节目单的直播源后这里会显示正在播的节目")
            } else {
                VStack(spacing: 16) {
                    ForEach(hot868) { item in hotRow868(item) }
                }
            }
        }
    }
    private func hotRow868(_ item: Item868) -> some View {
        let total = max(item.program.stop.timeIntervalSince(item.program.start), 1)
        let frac = min(max(tick868.timeIntervalSince(item.program.start) / total, 0), 1)
        let left = max(1, Int(ceil(item.program.stop.timeIntervalSince(tick868) / 60)))
        return Button {
            let list = hot868.map { $0.channel.id }
            path.append(.player(item.channel.id, list.contains(item.channel.id) ? list : [item.channel.id]))
        } label: {
            HStack(spacing: 14) {
                LivePoster816(channel: item.channel, big: false, program847: item.program)
                    .frame(width: 104, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        Text("LIVE").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 7).frame(height: 20)
                            .background(Color.red.opacity(0.92), in: Capsule())
                            .padding(8)
                    }
                    .overlay(alignment: .bottomLeading) {
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.28))
                            Rectangle().fill(Color(red: 1, green: 74 / 255, blue: 74 / 255))
                                .frame(width: 104 * frac)
                        }
                        .frame(width: 104, height: 4)
                    }
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.program.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    Text("\(item.channel.name) · 还剩 \(left) 分钟")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "play.fill").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 48, height: 48)
                    .background(Color.white, in: Circle())
            }
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放\(item.channel.name)的\(item.program.title)")
    }

    private var tomorrowSection868: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHead868("明天值得看", "")
            VStack(spacing: 12) {
                ForEach(tomorrow868) { item in tomorrowRow868(item) }
            }
        }
    }
    private func tomorrowRow868(_ item: Item868) -> some View {
        let reminded = reminderIDs868.contains(LiveReminder839.id(item.channel.id, item.program))
        return Button { toggleReminder868(item) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.program.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text("\(item.channel.name) · 明天 \(LiveFmt816.time(item.program.start))")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(reminded ? "已提醒" : "提醒我")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(reminded ? Color(red: 60 / 255, green: 40 / 255, blue: 0) : .black)
                    .padding(.horizontal, 18).frame(height: 34)
                    .background(reminded ? Color(red: 1, green: 196 / 255, blue: 64 / 255) : Color.white,
                                in: Capsule())
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.program.title)，明天在\(item.channel.name)播出，\(reminded ? "已设提醒，点按取消" : "点按设提醒")")
    }

    // 868 数据预计算 + 875 H20：主线程只取快照，全扫 EPG 移 detached，
    // 世代号防旧结果覆盖。明天值得看分类过滤与上两区一致（含已提醒项：
    // 旧实现已提醒项不限分类、收藏/常看项才过滤，口径不一致）。
    private func recompute868() {
        let now = tick868
        let channels: [LiveChannel816]
        switch category868 {
        case .all: channels = store.visibleChannels830
        case .fav: channels = store.favoriteChannels
        case .group(let g): channels = store.channels(in: g)
        }
        let visible875 = store.visibleChannels830
        let favRecent875 = store.favoriteChannels + store.recentChannels
        let favIDs875 = store.favorites
        let recents875 = store.recents
        let reminderIDs875 = reminderIDs868
        let category875 = category868
        let allPrograms875 = store.programs
        let names875 = LiveTVStore816.shared.epgNames
        recomputeGen875 += 1
        let gen875 = recomputeGen875
        Task { @MainActor in
            let built875 = await Task.detached(priority: .userInitiated) { () -> ([Item868], [Item868], [Item868]) in
                let cal = Calendar.current
                let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now
                let dayEnd = cal.date(byAdding: .day, value: 1, to: tomorrow) ?? tomorrow
                var byKey875: [String: [LiveProgram816]] = [:]
                for prog in allPrograms875 where prog.stop > now && prog.start < dayEnd {
                    byKey875[prog.channelKey, default: []].append(prog)
                }
                var keyByName875: [String: String] = [:]
                for (k, name) in names875 where (byKey875[k] != nil) && (keyByName875[name] == nil) {   // 988 编译修复：比较加括号
                    keyByName875[name] = k
                }
                func list875(_ c: LiveChannel816, _ from: Date, _ to: Date) -> [LiveProgram816] {
                    let key = (!c.tvgID.isEmpty && byKey875[c.tvgID] != nil) ? c.tvgID : keyByName875[c.name]
                    guard let key, let list = byKey875[key] else { return [] }
                    return list.filter { $0.stop > from && $0.start < to }
                }
                func inCategory875(_ c: LiveChannel816) -> Bool {
                    switch category875 {
                    case .all: return true
                    case .fav: return favIDs875.contains(c.id)
                    case .group(let g): return c.group == g
                    }
                }
                var upcoming: [Item868] = []
                var hot: [Item868] = []
                for c in channels {
                    for prog in list875(c, now, now.addingTimeInterval(30 * 60))
                    where prog.start > now && prog.start <= now.addingTimeInterval(30 * 60) {
                        upcoming.append(Item868(channel: c, program: prog))
                    }
                    if let cur = list875(c, now, now.addingTimeInterval(1))
                        .filter({ $0.start <= now && now < $0.stop })
                        .max(by: { $0.start < $1.start }) {
                        hot.append(Item868(channel: c, program: cur))
                    }
                }
                let upcomingOut = Array(upcoming.sorted { $0.program.start < $1.program.start }.prefix(20))
                let recentRank = Dictionary(recents875.enumerated().map { ($0.element, $0.offset) },
                                            uniquingKeysWith: { a, _ in a })
                let hotOut = Array(hot.sorted { a, b in
                    let fa = favIDs875.contains(a.channel.id), fb = favIDs875.contains(b.channel.id)
                    if fa != fb { return fa }
                    let ra = recentRank[a.channel.id] ?? Int.max
                    let rb = recentRank[b.channel.id] ?? Int.max
                    if ra != rb { return ra < rb }
                    return a.channel.name < b.channel.name
                }.prefix(6))
                // 明天值得看
                let evening = cal.date(bySettingHour: 18, minute: 0, second: 0, of: tomorrow) ?? tomorrow
                var picked: [Item868] = []
                var seen = Set<String>()
                for c in visible875 where inCategory875(c) {
                    for prog in list875(c, tomorrow, dayEnd)
                    where reminderIDs875.contains(LiveReminder839.id(c.id, prog)) {
                        let item = Item868(channel: c, program: prog)
                        if seen.insert(item.id).inserted { picked.append(item) }
                    }
                }
                var chanSeen = Set<String>()
                for c in favRecent875 where chanSeen.insert(c.id).inserted && inCategory875(c) {
                    for prog in list875(c, evening, dayEnd)
                    where prog.start >= evening && prog.start < dayEnd {
                        let item = Item868(channel: c, program: prog)
                        if seen.insert(item.id).inserted { picked.append(item) }
                    }
                }
                let tomorrowOut = Array(picked.sorted { $0.program.start < $1.program.start }.prefix(6))
                return (upcomingOut, hotOut, tomorrowOut)
            }.value
            guard gen875 == recomputeGen875 else { return }
            upcoming868 = built875.0
            hot868 = built875.1
            tomorrow868 = built875.2
        }
    }

    private func toggleReminder868(_ item: Item868) {
        let id = LiveReminder839.id(item.channel.id, item.program)
        if reminderIDs868.contains(id) {
            LiveReminder839.cancel(id)
            reminderIDs868.remove(id)
            showToast868("已取消开播提醒")
            recompute868()
        } else {
            Task { @MainActor in
                // 839/867 口径：只在点提醒时请求权限，失败如实弹窗不假成功
                if let err = await LiveReminder839.schedule851(id, channel: item.channel.name,
                                                               item: item.program) {
                    alert868 = err
                } else {
                    reminderIDs868.insert(id)
                    showToast868("已设置提醒，开播前通知你")
                    recompute868()
                }
            }
        }
    }
    private func showToast868(_ msg: String) {
        toast868 = msg
        toastTask868?.cancel()
        toastTask868 = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled { toast868 = nil }
        }
    }

    // MARK: - 869 底部浮动搜索胶囊 + 搜索态（照用户视频：胶囊贴键盘上方、
    // 历史词胶囊在胶囊上方、右侧圆形关闭；顶部筛选全部/频道/节目真过滤）
    /// 胶囊底距：safeAreaInset 已避开底栏（iOS 26.1 迷你条附件位也在安全区内）；
    /// 旧系统迷你条是 overlay 压在底栏上方，未搜索且迷你条在时再抬高避让。
    private var capsuleBottom869: CGFloat {
        // 875 搜索态键盘升起时迷你条附件位仍占底，胶囊抬到迷你条上方不叠放
        if searching869 { return (music869.active && !music869.hideMini672) ? 76 : 10 }
        if #available(iOS 26.1, *) { return 12 }
        return (music869.active && !music869.hideMini672) ? 76 : 12
    }

    private func bottomBar869(wide864: Bool) -> some View {
        VStack(spacing: 10) {
            if searching869, !history869.isEmpty { historyRow869 }
            HStack(spacing: 10) {
                capsule869
                if searching869 {
                    Button { exitSearch869() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glass(in: Circle(), interactive: true)
                    .accessibilityLabel("关闭搜索")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, capsuleBottom869)
        .frame(maxWidth: wide864 ? 1120 : 800)
        .frame(maxWidth: .infinity)
        .background {
            // 胶囊背后渐隐底，滚动内容从胶囊下穿过时文字不打架（玻璃只作背景）
            LinearGradient(colors: [Color(red: 0.03, green: 0.03, blue: 0.06).opacity(0),
                                    Color(red: 0.03, green: 0.03, blue: 0.06).opacity(0.92)],   // 978 渐隐色随 LiveBG816 底色
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
        .animation(.easeInOut(duration: 0.22), value: searching869)
    }

    @ViewBuilder private var capsule869: some View {
        if searching869 {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                TextField("搜索频道或节目", text: $query869)
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
                    .tint(.textSelection833)   // 875 833 深蓝选区口径
                    .focused($focused869)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit {
                        recordHistory869(trimmed869)
                        Task { await runSearch869(trimmed869) }
                    }
                if !query869.isEmpty {
                    Button { query869 = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索词")
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 52)
            // 846 教训：交互玻璃容器会吞内层点按，胶囊玻璃只作背景
            .background(Color.black.opacity(0.35), in: Capsule())
            .glass(in: Capsule(), interactive: false)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.7))
        } else {
            Button { enterSearch869() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                    Text("搜索频道或节目")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                }
                .padding(.horizontal, 18)
                .frame(height: 52)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .background(Color.black.opacity(0.35), in: Capsule())
            .glass(in: Capsule(), interactive: true)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.7))
            .accessibilityLabel("搜索频道或节目")
        }
    }

    private var historyRow869: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(history869, id: \.self) { word in
                    Button {
                        query869 = word
                        recordHistory869(word)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "clock")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.6))
                            Text(word).font(.system(size: 13)).lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13).frame(height: 44).contentShape(Capsule())
                        .background { Capsule().fill(Color.black.opacity(0.40)).frame(height: 34) }
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.7))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) { removeHistory869(word) } label: {
                            Label("删除这条历史", systemImage: "trash")
                        }
                    }
                }
                Button { clearHistory869() } label: {
                    Text("清除历史").font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 13).frame(height: 44)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 1)
        }
    }

    private func enterSearch869() {
        searching869 = true
        filter869 = .all
        // 输入框随搜索态出现，下一帧再聚焦键盘才升得起来
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)
            if searching869 { focused869 = true }
        }
    }
    private func exitSearch869() {
        // 取消口径：清词+收键盘+回 868 浏览内容（历史保留）
        query869 = ""
        focused869 = false
        searching869 = false
        channelResults869 = []
        programResults869 = []
        searched869 = false
    }
    private func recordHistory869(_ word: String) {
        let w = word.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty else { return }
        history869.removeAll { $0 == w }
        history869.insert(w, at: 0)
        if history869.count > 12 { history869 = Array(history869.prefix(12)) }
        UserDefaults.standard.set(history869, forKey: Self.historyKey869)
    }
    private func removeHistory869(_ word: String) {
        history869.removeAll { $0 == word }
        UserDefaults.standard.set(history869, forKey: Self.historyKey869)
    }
    private func clearHistory869() {
        history869 = []
        UserDefaults.standard.removeObject(forKey: Self.historyKey869)
    }

    // MARK: - 869 搜索态内容（筛选胶囊 + 最近打开 / 两组结果）
    @ViewBuilder private var searchSections869: some View {
        filterChips869
        if trimmed869.isEmpty {
            recentOpen869
        } else if !searched869 {
            empty868("正在搜索…")
        } else if channelResults869.isEmpty && programResults869.isEmpty {
            empty868("没有找到「\(trimmed869)」相关的频道或节目")
        } else {
            if filter869 != .program, !channelResults869.isEmpty { channelResultsSection869 }
            if filter869 != .channel, !programResults869.isEmpty { programResultsSection869 }
            if (filter869 == .channel && channelResults869.isEmpty)
                || (filter869 == .program && programResults869.isEmpty) {
                empty868(filter869 == .channel ? "没有匹配的频道" : "没有匹配的节目")
            }
        }
    }

    private var filterChips869: some View {
        HStack(spacing: 10) {
            chip868("全部", selected: filter869 == .all) { filter869 = .all }
            chip868("频道", selected: filter869 == .channel) { filter869 = .channel }
            chip868("节目", selected: filter869 == .program) { filter869 = .program }
            Spacer()
        }
    }

    /// 最近打开 = 真实最近观看频道（与浏览态最近观看同一份数据/清除口径）
    @ViewBuilder private var recentOpen869: some View {
        if store.recentChannels.isEmpty {
            empty868("输入频道名或节目名开始搜索")
        } else {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("最近打开").font(.system(size: 20, weight: .bold))
                    Spacer()
                    Button("清除") { confirmClear864 = true }
                        .font(.system(size: 14)).foregroundStyle(.white.opacity(0.75))
                        .frame(height: 44).contentShape(Rectangle())
                }
                VStack(spacing: 6) {
                    ForEach(Array(store.recentChannels.prefix(8))) { c in
                        channelRow869(c, list: store.recentChannels.map(\.id))
                    }
                }
            }
        }
    }

    private var channelResultsSection869: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHead868("频道", "\(channelResults869.count) 个")
            VStack(spacing: 6) {
                ForEach(channelResults869) { c in
                    channelRow869(c, list: channelResults869.map(\.id))
                }
            }
        }
    }

    private func channelRow869(_ c: LiveChannel816, list: [String]) -> some View {
        let nowProgram = store.nowNext(for: c, at: tick868).now
        return Button {
            guard store.channel(c.id) != nil else {
                showToast868("该频道已不在直播源中")
                channelResults869.removeAll { $0.id == c.id }
                return
            }
            recordHistory869(trimmed869)
            focused869 = false
            path.append(.player(c.id, list.contains(c.id) ? list : [c.id]))
        } label: {
            HStack(spacing: 12) {
                LiveGuideLogo845(channel: c)
                VStack(alignment: .leading, spacing: 3) {
                    Text(c.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(nowProgram?.title ?? c.group)
                        .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                Spacer(minLength: 8)
                LiveLatencyCapsule869(channel: c)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.white.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放\(c.name)")
    }

    private var programResultsSection869: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHead868("节目", "\(programResults869.count) 个")
            VStack(spacing: 6) {
                ForEach(programResults869) { item in programRow869(item) }
            }
        }
    }

    private func programRow869(_ item: Item868) -> some View {
        let now = Date()   // 875 点按判定用实时时刻
        let isNow = item.program.start <= now && now < item.program.stop
        let reminded = reminderIDs868.contains(LiveReminder839.id(item.channel.id, item.program))
        return Button {
            guard store.channel(item.channel.id) != nil else {
                showToast868("该频道已不在直播源中")
                programResults869.removeAll { $0.channel.id == item.channel.id }
                return
            }
            recordHistory869(trimmed869)
            if isNow {
                focused869 = false
                let list = programResults869.map { $0.channel.id }
                path.append(.player(item.channel.id, list.contains(item.channel.id) ? list : [item.channel.id]))
            } else {
                toggleReminder868(item)
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.program.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(programSub869(item, isNow: isNow, now: now))
                        .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                Spacer(minLength: 8)
                if isNow {
                    Text("LIVE").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 8).frame(height: 20)
                        .background(Color.red.opacity(0.92), in: Capsule())
                } else {
                    Text(reminded ? "已提醒" : "提醒我")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(reminded ? Color(red: 60 / 255, green: 40 / 255, blue: 0) : .black)
                        .padding(.horizontal, 16).frame(height: 32)
                        .background(reminded ? Color(red: 1, green: 196 / 255, blue: 64 / 255) : Color.white,
                                    in: Capsule())
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color.white.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isNow
            ? "播放\(item.channel.name)的\(item.program.title)"
            : "\(item.program.title)，\(reminded ? "已设提醒，点按取消" : "点按设提醒")")
    }

    private func programSub869(_ item: Item868, isNow: Bool, now: Date) -> String {
        if isNow {
            let left = max(1, Int(ceil(item.program.stop.timeIntervalSince(now) / 60)))
            return "\(item.channel.name) · 正在播 · 还剩 \(left) 分钟"
        }
        let cal = Calendar.current
        let day: String
        if cal.isDateInToday(item.program.start) { day = "今天" }
        else if cal.isDateInTomorrow(item.program.start) { day = "明天" }
        else {
            let f = DateFormatter(); f.dateFormat = "M月d日"
            day = f.string(from: item.program.start)
        }
        return "\(item.channel.name) · \(day) \(LiveFmt816.time(item.program.start)) 开始"
    }

    /// 869 搜索执行（防抖后调用）+ 875：全扫移 detached；节目范围按 EPG
    /// 实际保留窗修正为未来 3 天（旧写 7 天实约 3 天）；每频道封顶 5 条
    /// 后全频道扫完再排序，旧实现累计 300 即停、靠后频道节目被偏置漏掉。
    private func runSearch869(_ q: String) async {
        let query = q.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            channelResults869 = []; programResults869 = []; searched869 = false
            return
        }
        let favIDs875 = store.favorites
        let visible875 = store.visibleChannels830
        let allPrograms875 = store.programs
        let names875 = LiveTVStore816.shared.epgNames
        searchGen875 += 1
        let gen875 = searchGen875
        let built875 = await Task.detached(priority: .userInitiated) { () -> ([LiveChannel816], [Item868]) in
            let channels = visible875.filter {
                $0.name.localizedCaseInsensitiveContains(query)
                    || $0.group.localizedCaseInsensitiveContains(query)
            }
            let channelOut = Array(channels.sorted { a, b in
                let pa = a.name.lowercased().hasPrefix(query.lowercased())
                let pb = b.name.lowercased().hasPrefix(query.lowercased())
                if pa != pb { return pa }
                let fa = favIDs875.contains(a.id), fb = favIDs875.contains(b.id)
                if fa != fb { return fa }
                return a.name < b.name
            }.prefix(30))
            let now = Date()
            let horizon = now.addingTimeInterval(3 * 24 * 3600)   // EPG 保留窗：昨天到后天
            var byKey875: [String: [LiveProgram816]] = [:]
            for prog in allPrograms875 where prog.stop > now && prog.start < horizon
                && prog.title.localizedCaseInsensitiveContains(query) {
                byKey875[prog.channelKey, default: []].append(prog)
            }
            var keyByName875: [String: String] = [:]
            for (k, name) in names875 where (byKey875[k] != nil) && (keyByName875[name] == nil) {   // 988 编译修复：比较加括号
                keyByName875[name] = k
            }
            var programs: [Item868] = []
            for c in visible875 {
                let key = (!c.tvgID.isEmpty && byKey875[c.tvgID] != nil) ? c.tvgID : keyByName875[c.name]
                guard let key, let list = byKey875[key] else { continue }
                for prog in list.sorted(by: { $0.start < $1.start }).prefix(5) {
                    programs.append(Item868(channel: c, program: prog))
                }
            }
            let programOut = Array(programs.sorted { $0.program.start < $1.program.start }.prefix(30))
            return (channelOut, programOut)
        }.value
        guard gen875 == searchGen875, trimmed869 == query else { return }
        channelResults869 = built875.0
        programResults869 = built875.1
        searched869 = true
    }

    private var favorites864: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("我的收藏").font(.system(size: 22, weight: .bold))
                Spacer()
                if !store.favoriteChannels.isEmpty {
                    Button(editing864 ? "完成" : "编辑") { editing864.toggle() }
                        .font(.system(size: 14)).foregroundStyle(.white.opacity(0.75))
                        .frame(height: 44).contentShape(Rectangle())
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Device.isPad ? 170 : 150, maximum: 230), spacing: 14)],
                      spacing: 18) {
                ForEach(store.favoriteChannels) { c in
                    LiveSearchCard864(channel: c, editing864: editing864) {
                        if editing864 { store.toggleFavorite(c) }
                        else { path.append(.player(c.id, store.favoriteChannels.map(\.id))) }
                    }
                }
                if store.favoriteChannels.count < 4 || store.favoriteChannels.count % 2 == 1 {
                    addFavoriteCard864
                }
            }
        }
    }

    private var addFavoriteCard864: some View {
        Button { showAll864 = true } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 26, weight: .light))
                Text("添加收藏").font(.system(size: 14))
            }
            .foregroundStyle(.white.opacity(0.65))
            .frame(maxWidth: .infinity)
            .aspectRatio(4 / 3, contentMode: .fit)
            .background(Color.white.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.30),
                              style: StrokeStyle(lineWidth: 1, dash: [6, 5])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func section864<Trailing: View>(_ title: String, _ list: [LiveChannel816],
                                            @ViewBuilder trailing: () -> Trailing) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title).font(.system(size: 22, weight: .bold))
                Spacer()
                trailing()
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Device.isPad ? 170 : 150, maximum: 230), spacing: 14)],
                      spacing: 18) {
                ForEach(list) { c in
                    LiveSearchCard864(channel: c, editing864: false) {
                        path.append(.player(c.id, list.map(\.id)))
                    }
                }
            }
        }
    }
    /// 864 添加收藏真入口：全部频道列表，点心收藏/取消，点行播放
    private var allChannels864: some View {
        NavigationStack {
            List(store.visibleChannels830) { c in
                Button {
                    // 875 行点按真播放：先关 sheet 再推播放页
                    showAll864 = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        path.append(.player(c.id, store.visibleChannels830.map(\.id)))
                    }
                } label: {
                HStack(spacing: 12) {
                    LiveGuideLogo845(channel: c)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(c.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text(c.group).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Button { store.toggleFavorite(c) } label: {
                        Image(systemName: store.favorites.contains(c.id) ? "heart.fill" : "heart")
                            .font(.system(size: 17))
                            .foregroundStyle(store.favorites.contains(c.id) ? .pink : .white.opacity(0.6))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(store.favorites.contains(c.id) ? "取消收藏" : "收藏")
                }
                .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放\(c.name)")
                .listRowBackground(Color.white.opacity(0.06))
            }
            .scrollContentBackground(.hidden)
            .background { if Device.isPad { LiveBG816().ignoresSafeArea() } else { Color(red: 0.03, green: 0.03, blue: 0.06).ignoresSafeArea() } }   // 978 iPad 同主页渐变；983 手机恢复原纯色
            .foregroundStyle(.white)
            .navigationTitle("全部频道")
            .navigationBarTitleDisplayMode(.inline)
        }
        .dynamicTypeSize(.large)
        .preferredColorScheme(.dark)
    }

    private var addCard: some View {
        Button { showAdd = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "link").font(.system(size: 19))
                    .frame(width: 44, height: 44)
                    .background(LinearGradient(colors: [.orange, .pink],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("添加订阅源").font(.system(size: 15, weight: .semibold))
                    Text("M3U / TXT 订阅地址").font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
                Text("添加").font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 18).frame(height: 38)
                    .background(Color.white, in: Capsule())
            }
            .padding(12).foregroundStyle(.white).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
    }
}

/// 869 搜索结果频道行耗时胶囊：只显真测速结果（848 同口径，未测完不显不造 ms）
struct LiveLatencyCapsule869: View {
    let channel: LiveChannel816
    @State private var health869: StreamProbe.Health839? = nil
    private var urls869: [URL] { channel.urls.compactMap { URL(string: $0) } }
    var body: some View {
        Group {
            if let health869 {
                HStack(spacing: 4) {
                    Circle().fill(health869.color).frame(width: 6, height: 6)
                    Text(health869.label)
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white).lineLimit(1)
                }
                .padding(.horizontal, 7).frame(height: 20)
                .background(Color.black.opacity(0.45), in: Capsule())
            }
        }
        .task(id: channel.id) {
            let slot = channel.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 6
            if slot > 0 { try? await Task.sleep(nanoseconds: UInt64(slot) * 120_000_000) }
            guard !Task.isCancelled else { return }
            urls869.forEach { StreamProbe.shared.request($0) }
            health869 = await StreamProbe.shared.waitHealth850(urls869)
        }
    }
}

/// 864 双列大卡（866 起用于收藏/最近观看）：节目图/logo（LivePoster816 同主页口径），无 logo 渐变+居中频道名大字；
/// 左上 LIVE 同主页口径全卡显，右上耗时只显真测速结果（未测完不显，不造 ms）+收藏心。
struct LiveSearchCard864: View {
    let channel: LiveChannel816
    var editing864: Bool = false
    var onTap: () -> Void
    @ObservedObject private var store = LiveTVStore816.shared
    @State private var health864: StreamProbe.Health839? = nil
    private var urls864: [URL] { channel.urls.compactMap { URL(string: $0) } }
    var body: some View {
        let nowProgram864 = store.nowNext(for: channel, at: Date()).now
        return Button(action: onTap) {
            VStack(alignment: .leading, spacing: 7) {
                ZStack {
                    LivePoster816(channel: channel, big: false, program847: nowProgram864)
                    if channel.logo.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text(channel.name)
                            .font(.system(size: 24, weight: .heavy))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2).minimumScaleFactor(0.55)
                            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                            .padding(.horizontal, 14)
                    }
                }
                .aspectRatio(4 / 3, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(alignment: .topLeading) {
                    Text("LIVE").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 8).frame(height: 20)
                        .background(Color.red.opacity(0.92), in: Capsule())
                        .padding(10)
                }
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 5) {
                        if let health864 {
                            HStack(spacing: 4) {
                                Circle().fill(health864.color).frame(width: 6, height: 6)
                                Text(health864.label)
                                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                                    .foregroundStyle(.white).lineLimit(1)
                            }
                            .padding(.horizontal, 7).frame(height: 20)
                            .background(Color.black.opacity(0.45), in: Capsule())
                        }
                        if editing864 {
                            Image(systemName: "minus.circle.fill").font(.system(size: 20))
                                .foregroundStyle(.red)
                                .background(Circle().fill(Color.white).padding(3))
                        } else if store.favorites.contains(channel.id) {
                            Image(systemName: "heart.fill").font(.system(size: 14))
                                .foregroundStyle(.pink)
                        }
                    }
                    .padding(10)
                }
                Text(channel.name).font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text(nowProgram864?.title ?? channel.group)
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { store.toggleFavorite(channel) } label: {
                Label(store.favorites.contains(channel.id) ? "取消收藏" : "收藏频道", systemImage: "heart")
            }
        }
        .task(id: channel.id) {
            // 848 同口径：卡出现才测速、错峰、限并发 6（StreamProbe 内置）
            let slot = channel.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 6
            if slot > 0 { try? await Task.sleep(nanoseconds: UInt64(slot) * 120_000_000) }
            guard !Task.isCancelled else { return }
            urls864.forEach { StreamProbe.shared.request($0) }
            health864 = await StreamProbe.shared.waitHealth850(urls864)
        }
    }
}

// MARK: - 直播源管理
struct LiveManage816: View {
    @ObservedObject private var store = LiveTVStore816.shared
    @State private var editing: LiveSubscription816?
    @State private var showAdd = false
    @State private var deleting: LiveSubscription816?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if store.subscriptions.isEmpty {
                    Text("还没有直播源，点右上角 + 添加 M3U / TXT 订阅")
                        .font(.system(size: 15)).foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity).padding(.top, 50)
                }
                if let e = store.epgLastError818 {
                    Text(e).font(.system(size: 13)).foregroundStyle(.orange)
                }
                ForEach(store.subscriptions) { s in subRow818(s) }
                Color.clear.frame(height: 90)
            }
            .padding(.horizontal, 20).padding(.top, 16)
            .frame(maxWidth: 800).frame(maxWidth: .infinity)
        }
        .background(LiveBG816().ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)   // 823 来源主页改白底后本页自带深色，不串色
        .toolbarColorScheme(.dark, for: .navigationBar, .tabBar)
        .navigationTitle("直播源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAdd = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("添加直播源")
            }
        }
        .sheet(isPresented: $showAdd) { LiveSubEditor816(sub: nil) }
        .sheet(item: $editing) { LiveSubEditor816(sub: $0) }
        .confirmationDialog("删除直播源「\(deleting?.name ?? "")」？",
                            isPresented: Binding(get: { deleting != nil },
                                                 set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let s = deleting { store.removeSubscription(s) }; deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: { Text("这个源的频道会一起移除，收藏和最近观看里属于它的频道也会消失。") }
        .dynamicTypeSize(.large)
    }

    @ViewBuilder private func subRow818(_ s: LiveSubscription816) -> some View {
        let count = store.channels.filter { $0.subID == s.id }.count
        // 830 开关放卡片靠右边中间（与内容同行垂直居中），不在删除后面
        HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 17))
                    .frame(width: 40, height: 40)
                    .background(LinearGradient(colors: [.orange, .pink],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text("\(count) 个频道\(s.epgURL.isEmpty ? "" : " · 带节目单")\(s.isEnabled830 ? "" : " · 已停用")")
                        .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
                if store.refreshing.contains(s.id) { ProgressView().tint(.white) }
            }
            Text(s.url).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
            if let e = s.lastError {
                Text(e).font(.system(size: 12.5)).foregroundStyle(.orange)
            } else if let t = s.updatedAt {
                Text("上次刷新 \(t.formatted(date: .abbreviated, time: .shortened))")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
            }
            HStack(spacing: 10) {
                smallBtn("刷新", "arrow.clockwise") { Task { await store.refresh(s.id) } }
                    .disabled(!s.isEnabled830)
                    .opacity(s.isEnabled830 ? 1 : 0.4)
                smallBtn("编辑", "pencil") { editing = s }
                smallBtn("删除", "trash", red: true) { deleting = s }
            }
        }
        .opacity(s.isEnabled830 ? 1 : 0.55)
        Toggle("", isOn: Binding(get: { s.isEnabled830 },
                                 set: { store.setEnabled830($0, for: s.id) }))
            .labelsHidden()
            .tint(.green)
            .accessibilityLabel("\(s.name)启用开关")
        }
        .padding(12)
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func smallBtn(_ t: String, _ icon: String, red: Bool = false,
                          _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Label(t, systemImage: icon).font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(red ? .red : .white)
                .padding(.horizontal, 12).frame(height: 34)
                .background(Color.white.opacity(0.12), in: Capsule())
        }.buttonStyle(.plain)
    }
}

struct LiveSubEditor816: View {
    let sub: LiveSubscription816?
    @ObservedObject private var store = LiveTVStore816.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var epg = ""
    @State private var busy = false
    @State private var saveError933: String?
    @State private var saveNotice933: String?

    var body: some View {
        // 831 SourceSheetKit 壳（直播深色保留，取消/保存胶囊、分组卡、字段高56）
        SourceSheet(title: sub == nil ? "添加直播源" : "编辑直播源",
                    cancelEnabled: !busy,
                    saveTitle: busy ? "正在验证直播源…" : "保存",
                    saveEnabled: !busy && !url.trimmingCharacters(in: .whitespaces).isEmpty,
                    onCancel: { dismiss() },
                    onSave: { save() }) {
            SheetSection(title: "订阅") {
                SheetGroup {
                    SheetField(placeholder: "名称（可选）", text: $name)
                    SourceSheetDivider831()
                    SheetField(placeholder: "M3U / TXT 地址", text: $url, keyboard: .URL)
                }
            }
            SheetSection(title: "节目单（可选）",
                         note: "订阅自带 x-tvg-url 时会自动带上，不填也可以。编辑时清空地址后不会再自动加回。") {
                SheetGroup {
                    SheetField(placeholder: "XMLTV 地址", text: $epg, keyboard: .URL)
                }
            }
            if let saveError933 {
                Text(saveError933).font(.system(size: 13)).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .alert("直播源", isPresented: Binding(get: { saveNotice933 != nil },
                                              set: { if !$0 { saveNotice933 = nil } })) {
            Button("好") { saveNotice933 = nil; dismiss() }
        } message: { Text(saveNotice933 ?? "") }
        // 849 删 preferred dark：843 SourceSheet 已钉浅玻璃深字，外层再钉 dark 会让胶囊/指示条按深色解析（小面积深底黑字）
        .preferredColorScheme(.light)
        .onAppear {
            if let sub { name = sub.name; url = sub.url; epg = sub.epgURL }
        }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        let u = url.trimmingCharacters(in: .whitespaces)
        let e = epg.trimmingCharacters(in: .whitespaces)
        // 933 地址格式先验，坏源不关页
        if !e.isEmpty {
            let epgURL933 = URL(string: e)
            guard let epgURL933, ["http", "https"].contains((epgURL933.scheme ?? "").lowercased()),
                  epgURL933.host != nil else {
                saveError933 = "节目单地址无效，请填写 http/https 开头的 XMLTV 地址，或清空不填"
                return
            }
        }
        // 933 改成与已有源相同地址明说，不静默合并
        if let dup933 = store.subscriptions.first(where: {
            $0.url.trimmingCharacters(in: .whitespaces) == u && $0.id != sub?.id
        }) {
            saveError933 = "这个地址已添加过（「\(dup933.name)」），不会重复添加"
            return
        }
        busy = true
        saveError933 = nil
        Task {
            // 933 保存前真拉取解析验证，坏源留在本页明说，不再保存关页后才失败
            if let why933 = await store.probeSubscription933(url: u) {
                busy = false
                saveError933 = why933
                return
            }
            if var s = sub {
                s.name = n.isEmpty ? "直播源" : n; s.url = u; s.epgURL = e
                await store.updateSubscription(s)
                busy = false
                dismiss()
            } else if let notice933 = await store.addSubscription(name: n, url: u, epgURL: e) {
                busy = false
                saveNotice933 = notice933   // 重复合并明说，点好再关页
            } else {
                busy = false
                dismiss()
            }
        }
    }
}
