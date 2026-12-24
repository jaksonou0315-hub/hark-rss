import SwiftUI

// 816 IPTV 独立通道页面（海报风设计图口径，440 屏基准量比例）：
// 主页大海报（约 53% 屏高）+ 分类胶囊 + 频道三列网格；节目指南、
// 频道搜索、直播源管理。字号锁定、玻璃在内容后、iPad 列数自适应+宽上限。

enum LiveRoute816: Hashable {
    case player(String, [String])   // channelID, 上下频道切换列表
    case guide
    case manage
}

struct LiveTVHome816: View {
    @ObservedObject private var store = LiveTVStore816.shared
    @State private var group: String? = nil
    @State private var path: [LiveRoute816] = []
    @State private var showAdd = false
    @State private var tick818 = Date()   // 818 当前节目随时间推进，不停在进页那一刻

    private var hero: LiveChannel816? {
        store.recentChannels.first ?? store.favoriteChannels.first ?? store.visibleChannels830.first
    }
    private var shown: [LiveChannel816] { store.channels(in: group) }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    heroView
                    if store.visibleChannels830.isEmpty {
                        emptyView
                    } else {
                        pills
                        grid
                    }
                    Color.clear.frame(height: 90)
                }
                .frame(maxWidth: 800)
                .frame(maxWidth: .infinity)
            }
            .background(LiveBG816().ignoresSafeArea())
            .navigationDestination(for: LiveRoute816.self) { r in
                switch r {
                case .player(let id, let list): LivePlayer816(channelID: id, listIDs: list)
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
            .task {
                // 820 本地缓存后台解码未完成时不误判空频道触发全量刷新
                if store.loaded820, store.visibleChannels830.isEmpty, store.hasEnabledSub830 { await store.refreshAll() }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                    tick818 = Date()
                }
            }
        }
        .dynamicTypeSize(.large)
        .preferredColorScheme(.dark)
    }

    private var heroView: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h: CGFloat = Device.isPad ? 360 : 380   // 829 缩小: 440屏约40%屏高
            ZStack(alignment: .bottomLeading) {
                LivePoster816(channel: hero, big: true)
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
                            .frame(width: 40, height: 40).contentShape(Circle())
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
                .padding(.top, 48)
                .padding(.bottom, 18)
                .frame(width: w, height: h, alignment: .topLeading)
            }
            .frame(width: w, height: h)
        }
        .frame(height: Device.isPad ? 360 : 380)
    }

    private func heroButtons818(_ hero: LiveChannel816) -> some View {
    HStack(spacing: 10) {
        Button { open(hero) } label: {
            Label("立即观看", systemImage: "play.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 20).frame(height: 42)
                .background(Color.white, in: Capsule())
        }.buttonStyle(.plain)
        Button { store.toggleFavorite(hero) } label: {
            Label(store.favorites.contains(hero.id) ? "已收藏" : "收藏",
                  systemImage: store.favorites.contains(hero.id) ? "heart.fill" : "heart")
                .font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 14).frame(height: 42)
        }
        .glass(in: Capsule(), interactive: true)
        Button { path.append(.guide) } label: {
            Text("节目单").font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 14).frame(height: 42)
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
                .padding(.horizontal, 18).frame(height: 36)
                .background(selected ? Color.white : Color.white.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.7))
        }.buttonStyle(.plain)
    }

    private var grid: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(group ?? "热门频道").font(.system(size: 19, weight: .bold))
                Spacer()
                Text("\(shown.count) 个频道").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Device.isPad ? 128 : 96), spacing: 12)],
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
    @ObservedObject private var store = LiveTVStore816.shared
    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                LivePoster816(channel: channel, big: false)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        Text("LIVE").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 7).frame(height: 18)
                            .background(Color.red.opacity(0.9), in: Capsule())
                            .padding(8)
                    }
                    .overlay(alignment: .topTrailing) {
                        if store.favorites.contains(channel.id) {
                            Image(systemName: "heart.fill").font(.system(size: 13))
                                .foregroundStyle(.pink).padding(8)
                        }
                    }
                Text(channel.name).font(.system(size: 13, weight: .semibold))
                    .lineLimit(1).frame(height: 18, alignment: .leading)
                Text(store.nowNext(for: channel, at: now818).now?.title ?? channel.group)
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.62))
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
    }
}

/// 海报面：tvg-logo 原样居中（不裁不换），无 logo 用分组色渐变+频道名首字
struct LivePoster816: View {
    let channel: LiveChannel816?
    var big: Bool
    var body: some View {
        ZStack {
            LinearGradient(colors: LiveFmt816.colors(for: channel?.group ?? "直播"),
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let logo = channel?.logo, let url = LiveFmt816.logoURL818(logo) {
                AsyncImage(url: url) { phase in
                    if let img = phase.image {
                        img.resizable().scaledToFit()
                            .padding(big ? 56 : 14)
                            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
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

// MARK: - 节目指南
struct LiveGuide816: View {
    @Binding var path: [LiveRoute816]
    @ObservedObject private var store = LiveTVStore816.shared
    @State private var dayOffset = 0
    @State private var tick818 = Date()   // 818 正在播/进度随时间推进
    /// 820 指南行预计算缓存：原 body 每次求值全频道 filter 当日节目（tick 每分钟+滚动重绘都扫）
    @State private var rows820: [GuideRow820] = []
    private struct GuideRow820: Identifiable {
        let channel: LiveChannel816
        let list: [LiveProgram816]
        var id: String { channel.id }
    }
    private var day: Date { Calendar.current.date(byAdding: .day, value: dayOffset, to: tick818) ?? tick818 }
    private func recomputeRows820() {
        let d = day
        rows820 = store.visibleChannels830.compactMap { c in   // 830 关掉的源不进指南
            let list = store.programs(for: c, day: d)
            return list.isEmpty ? nil : GuideRow820(channel: c, list: list)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {   // 818 指南懒加载，行不再全量构建
                HStack(spacing: 9) {
                    ForEach([(0, "今天"), (1, "明天"), (2, "后天")], id: \.0) { d in
                        Button { dayOffset = d.0 } label: {
                            Text(d.1).font(.system(size: 14, weight: dayOffset == d.0 ? .semibold : .regular))
                                .foregroundStyle(dayOffset == d.0 ? .black : .white)
                                .padding(.horizontal, 18).frame(height: 36)
                                .background(dayOffset == d.0 ? Color.white : Color.white.opacity(0.14), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                    Spacer()
                    if store.refreshingEPG { ProgressView().tint(.white) }
                    Button { Task { await store.refreshEPG() } } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .semibold))
                            .frame(width: 36, height: 36).contentShape(Circle())
                    }
                    .glass(in: Circle(), interactive: true)
                    .accessibilityLabel("刷新节目单")
                }
                if let e = store.epgLastError818 {
                    Text(e).font(.system(size: 13)).foregroundStyle(.orange)
                }
                if !store.hasEPG {
                    VStack(spacing: 12) {
                        Image(systemName: "calendar.badge.exclamationmark")
                            .font(.system(size: 34)).foregroundStyle(.white.opacity(0.5))
                        Text("还没有节目单").font(.system(size: 16, weight: .semibold))
                        Text("在直播源里填 XMLTV 节目单地址，或等订阅自带 x-tvg-url 刷新")
                            .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.center)
                        Button("去直播源管理") { path.append(.manage) }
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 22).frame(height: 44)
                            .background(Color.white, in: Capsule())
                    }
                    .frame(maxWidth: .infinity).padding(.top, 36)
                } else {
                    // 820 行走预计算缓存（recomputeRows820 在选日/频道/节目单变化时跑）；选日无节目明说不空白
                    if rows820.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "calendar").font(.system(size: 36))
                                .foregroundStyle(.white.opacity(0.5))
                            Text(dayOffset == 0 ? "今天没有节目单数据" : dayOffset == 1 ? "明天没有节目单数据" : "后天没有节目单数据")
                                .font(.system(size: 16, weight: .semibold))
                            Text("节目单可能只覆盖到今天，点右上角刷新试试")
                                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
                        }
                        .frame(maxWidth: .infinity).padding(.top, 50)
                    } else {
                        ForEach(rows820) { row in guideRow(row.channel, row.list) }
                    }
                }
                Color.clear.frame(height: 90)
            }
            .padding(.horizontal, 20).padding(.top, 16)
            .frame(maxWidth: 800).frame(maxWidth: .infinity)
        }
        .background(LiveBG816().ignoresSafeArea())
        .foregroundStyle(.white)
        .navigationTitle("节目指南")
        .navigationBarTitleDisplayMode(.inline)
        .dynamicTypeSize(.large)
        .task {
            recomputeRows820()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                tick818 = Date()
                recomputeRows820()   // 820 跨午夜选日基准变了才真正换行，平时同结果
            }
        }
        .onChange(of: dayOffset) { _, _ in recomputeRows820() }
        .onChange(of: store.channels) { _, _ in recomputeRows820() }
        .onChange(of: store.subscriptions) { _, _ in recomputeRows820() }   // 830 开关增减指南行
        .onChange(of: store.programs) { _, _ in recomputeRows820() }
    }

    private func guideRow(_ c: LiveChannel816, _ list: [LiveProgram816]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { path.append(.player(c.id, store.visibleChannels830.map(\.id))) } label: {
                HStack(spacing: 12) {
                    LivePoster816(channel: c, big: false)
                        .frame(width: 44, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text(c.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Image(systemName: "play.circle.fill").font(.system(size: 22))
                }
                .foregroundStyle(.white).contentShape(Rectangle())
            }.buttonStyle(.plain)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(list, id: \.stableID818) { p in
                        let live = p.start <= tick818 && tick818 < p.stop
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(LiveFmt816.time(p.start))–\(LiveFmt816.time(p.stop))")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(live ? .red : .white.opacity(0.6))
                            Text(p.title).font(.system(size: 13, weight: live ? .semibold : .regular))
                                .lineLimit(2).frame(height: 32, alignment: .topLeading)
                            if live {
                                GeometryReader { g in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.25))
                                        Capsule().fill(Color.red)
                                            .frame(width: g.size.width * progress(p))
                                    }
                                }.frame(height: 4)
                            }
                        }
                        .padding(10).frame(width: 148, alignment: .leading)
                        .background(live ? Color.white.opacity(0.16) : Color.white.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
        }
        .padding(12)
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    private func progress(_ p: LiveProgram816) -> Double {
        let total = p.stop.timeIntervalSince(p.start)
        guard total > 0 else { return 0 }
        return min(1, max(0, tick818.timeIntervalSince(p.start) / total))
    }
}

// MARK: - 频道搜索（根搜索圆钮在直播 tab 时只搜直播，不串频道）
struct LiveSearch816: View {
    @ObservedObject private var store = LiveTVStore816.shared
    @State private var query = ""
    @State private var path: [LiveRoute816] = []
    @State private var showAdd = false

    private var results: [LiveChannel816] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return store.visibleChannels830.filter {   // 830 关掉的源不进搜索
            $0.name.localizedCaseInsensitiveContains(q) || $0.group.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 9) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.6))
                        TextField("搜索频道或分组", text: $query)
                            .font(.system(size: 16)).foregroundStyle(.white)
                            .autocorrectionDisabled()
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.5))
                            }.accessibilityLabel("清除")
                        }
                    }
                    .padding(.horizontal, 16).frame(height: 50)
                    .glass(in: Capsule(), interactive: true)

                    if query.isEmpty {
                        if !store.favoriteChannels.isEmpty {
                            section("我的收藏", store.favoriteChannels)
                        }
                        if !store.recentChannels.isEmpty {
                            section("最近观看", store.recentChannels)
                        }
                        addCard
                    } else if results.isEmpty {
                        Text("没有找到「\(query)」").font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.65))
                            .frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        section("搜索结果", results)
                    }
                    Color.clear.frame(height: 90)
                }
                .padding(.horizontal, 20).padding(.top, 18)
                .frame(maxWidth: 800).frame(maxWidth: .infinity)
            }
            .background(LiveBG816().ignoresSafeArea())
            .foregroundStyle(.white)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: LiveRoute816.self) { r in
                switch r {
                case .player(let id, let list): LivePlayer816(channelID: id, listIDs: list)
                case .guide: LiveGuide816(path: $path)
                case .manage: LiveManage816()
                }
            }
            .sheet(isPresented: $showAdd) { LiveSubEditor816(sub: nil) }
        }
        .dynamicTypeSize(.large)
        .preferredColorScheme(.dark)
        .searchSwipeBackRoot518()
    }

    private func section(_ title: String, _ list: [LiveChannel816]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 18, weight: .bold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Device.isPad ? 150 : 108), spacing: 14)],
                      spacing: 18) {
                ForEach(list) { c in
                    LiveCard816(channel: c) { path.append(.player(c.id, list.map(\.id))) }
                }
            }
        }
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

    var body: some View {
        NavigationStack {
            Form {
                Section("订阅") {
                    TextField("名称（可选）", text: $name).font(.system(size: 16))
                    TextField("M3U / TXT 地址", text: $url)
                        .font(.system(size: 16))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                Section("节目单（可选）") {
                    TextField("XMLTV 地址", text: $epg)
                        .font(.system(size: 16))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL)
                    Text("订阅自带 x-tvg-url 时会自动带上，不填也可以。")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(sub == nil ? "添加直播源" : "编辑直播源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "保存中…" : "保存") { save() }
                        .disabled(busy || url.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if let sub { name = sub.name; url = sub.url; epg = sub.epgURL }
            }
        }
        .dynamicTypeSize(.large)
        .preferredColorScheme(.dark)
    }

    private func save() {
        busy = true
        let n = name.trimmingCharacters(in: .whitespaces)
        let u = url.trimmingCharacters(in: .whitespaces)
        let e = epg.trimmingCharacters(in: .whitespaces)
        Task {
            // 818 保存即关页，订阅/节目单后台刷新（状态看直播源列表），不再等约 55 秒
            if var s = sub {
                s.name = n.isEmpty ? "直播源" : n; s.url = u; s.epgURL = e
                await store.updateSubscription(s)
            } else {
                await store.addSubscription(name: n, url: u, epgURL: e)
            }
            busy = false
            dismiss()
        }
    }
}
