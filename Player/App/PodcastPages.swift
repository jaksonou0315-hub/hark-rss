import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1.23.277 播客通道「拾音」：推入页（搜索 / 播客源管理 / 导入记录 / 导入 OPML / 添加播客）和公用外观
// 1.23.325 与音乐/电台统一设计系统：深海军蓝 #171937 + 极光、透明清玻璃、荧光粉强调（原暖黑底+香槟+毛玻璃与全 App 不统一）；
// 尺寸全部按实测宽度缩放（PodMetrics），不写死 iPhone 数值。

enum PodcastPage: Hashable {
    case add, addRSS, sources, history, opml, export, categories
    case shelf(String)
    case search(String)
}

struct PodcastPageView: View {
    let page: PodcastPage
    var body: some View {
        switch page {
        case .add: PodcastAddFlow(rssOnly: false)
        case .addRSS: PodcastAddFlow(rssOnly: true)
        case .sources: PodcastSourcesPage()
        case .history: PodcastHistoryPage()
        case .opml: PodcastOPMLPage()
        case .export: PodcastExportOPMLPage()
        case .categories: PodcastCategoriesPage()
        case .shelf(let sel): PodcastShelfAllPage(sel: sel)
        case .search(let q): PodcastSearchPage(initial: q)
        }
    }
}

// MARK: - 颜色

enum PodTheme {
    // 1.23.380 子页（搜索/来源/OPML/历史）与奶油四页统一：同 PodAddTheme 色板
    static let bg: Color = PodAddTheme.bg
    static let bg2: Color = PodAddTheme.bg2
    static let ink: Color = PodAddTheme.ink
    static let ink2: Color = PodAddTheme.ink2
    static let ink3: Color = PodAddTheme.ink3
    static let line: Color = PodAddTheme.line
    /// RSS 橙（只做图标/小点/选中，不铺满）
    static let acc: Color = PodAddTheme.acc
    static let accInk: Color = Color.white
    /// 透明清玻璃染色：奶油白极淡
    static let glass: Color = PodAddTheme.glass
    static let ring: Color = PodAddTheme.ink2.opacity(0.28)
    static let good: Color = PodAddTheme.good
    static let bad: Color = PodAddTheme.bad
}

// MARK: - 尺寸：按实测宽度缩放（小屏小、大屏大），iPad regular 宽了多列 / 两栏

struct PodMetrics {
    var width: CGFloat
    var regular: Bool

    /// 缩放系数：390 宽 = 1；手机 0.82–1.12，iPad 最大 1.3
    /// 1.23.460 全 UI 收一档：系数再乘 0.88（393 屏主页内容宽 361 时 s≈0.81、
    /// 整屏宽页 s≈0.89），标题/卡/封面/间距/字号随 m.f() 同步缩 12%，不超屏；
    /// tap() 的 44 下限与各按钮 max(44,…) 不变，触控区不缩。
    var s: CGFloat {
        let w: CGFloat = width > 0 ? width : 390
        let base: CGFloat = regular ? min(w, 1100) / 560 + 0.25 : w / 390
        let hi: CGFloat = regular ? 1.3 : 1.12
        return min(max(base, 0.82), hi) * 0.88
    }
    func f(_ v: CGFloat) -> CGFloat { (v * s).rounded() }
    /// 至少 44pt 的点按区
    func tap(_ v: CGFloat) -> CGFloat { max(44, f(v)) }
    /// iPad 宽：并排两栏
    var wide: Bool { regular && width >= 700 }
    var gap: CGFloat { f(14) }

    /// 书架格子：手机三列；宽了按最小格宽多列
    func shelfColumns() -> (cols: [GridItem], side: CGFloat) {
        let w: CGFloat = max(width, 280)
        let g: CGFloat = gap
        let minSide: CGFloat = regular ? 106 : 82   // 675 手机四列（代码）   // 1.23.451 书架卡缩小统一：手机四列；460 再收（列数不变，封面内缩见 PodShelfTile）
        let n: Int = max(3, Int((w + g) / (minSide + g)))
        let side: CGFloat = floor((w - g * CGFloat(n - 1)) / CGFloat(n))
        return (Array(repeating: GridItem(.flexible(), spacing: g, alignment: .top), count: n), side)
    }
}

// MARK: - 玻璃 / 按钮

struct PodGlassBG<S: Shape>: View {
    var shape: S
    var lite = false
    var body: some View {
        // 1.23.325 透明清玻璃（同 1.23.322）：iOS 26 真 Glass.clear，不要 material 毛玻璃雾面；
        // 465 lite（密集小件）同走真清玻璃，只保留无阴影差异；旧系统静态奶油面回退
        ZStack {
            if #available(iOS 26.0, *) {
                Color.clear.glassEffect(Glass.clear.tint(PodTheme.glass), in: shape)
            } else if lite {
                shape.fill(PodTheme.glass)
            } else {
                shape.fill(.ultraThinMaterial).opacity(0.22)
                shape.fill(PodTheme.glass.opacity(0.7))
            }
        }
        .overlay {
            shape.stroke(LinearGradient(colors: [Color.white.opacity(0.85), PodTheme.ink2.opacity(0.18),
                                                 PodTheme.acc.opacity(0.28)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
        }
        .shadow(color: lite ? Color.clear : PodTheme.ink.opacity(0.14), radius: 12, y: 8)
    }
}

extension View {
    func podGlass(_ r: CGFloat, lite: Bool = false) -> some View {
        background { PodGlassBG(shape: RoundedRectangle(cornerRadius: r, style: .continuous), lite: lite) }
    }
    func podGlassCapsule(lite: Bool = false) -> some View { background { PodGlassBG(shape: Capsule(), lite: lite) } }
}

/// 黑胶囊主按钮（1.23.380 与奶油四页同款）
struct PodPrimaryStyle: ButtonStyle {
    var height: CGFloat = 44
    var enabled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: max(14, height * 0.32), weight: .semibold))
            .foregroundStyle(enabled ? PodTheme.accInk : PodTheme.ink.opacity(0.55))
            .frame(maxWidth: .infinity)
            .frame(height: max(44, height))
            .background {
                Capsule().fill(enabled ? AnyShapeStyle(PodTheme.ink)
                                       : AnyShapeStyle(PodTheme.ink.opacity(0.28)))
                    .overlay { Capsule().stroke(Color.white.opacity(enabled ? 0.35 : 0.08), lineWidth: 0.6) }
                    .shadow(color: PodTheme.ink.opacity(enabled ? 0.22 : 0), radius: 11, y: 8)
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// 描边次按钮
struct PodSecondaryStyle: ButtonStyle {
    var height: CGFloat = 44
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: max(14, height * 0.32), weight: .medium))
            .foregroundStyle(on ? PodTheme.acc : PodTheme.ink)
            .frame(maxWidth: .infinity)
            .frame(height: max(44, height))
            .background { Capsule().stroke(on ? PodTheme.acc : PodTheme.ink.opacity(0.42), lineWidth: 1) }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// 按下缩一点
struct PodPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// 小状态胶囊：● RSS / 正常 / 更新失败
struct PodBadge: View {
    var text: String
    var dot: Color? = PodTheme.good
    var outline = false
    var body: some View {
        HStack(spacing: 5) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            Text(text).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(outline ? PodTheme.acc : PodTheme.ink)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background {
            if outline {
                Capsule().stroke(PodTheme.acc.opacity(0.7), lineWidth: 1)
            } else {
                PodGlassBG(shape: Capsule(), lite: true)   // 465 状态胶囊底走真 Glass.clear（background 层）
            }
        }
    }
}

/// 分类胶囊（选中 = 荧光粉描边；cream = 奶油页选中黑胶囊白字）
struct PodChip: View {
    var title: String
    var on = false
    var dashed = false
    var height: CGFloat = 44
    var cream = false
    var dark = false
    var body: some View {
        Text(title)
            .font(.system(size: cream || dark ? 11 : max(13, height * 0.34), weight: on ? .semibold : .regular))
            .foregroundStyle(dark ? PodDetailTheme.ink
                                   : cream ? (on ? Color.white : PodAddTheme.ink) : (on ? PodTheme.acc : PodTheme.ink))
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, cream || dark ? 11 : max(13, height * 0.4))
            .frame(minHeight: cream || dark ? max(32, height) : max(44, height))
            .background {
                if dark {
                    if dashed {
                        Capsule().stroke(Color.white.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    } else if on {
                        Capsule().fill(Color.white.opacity(0.20))
                    } else {
                        PodDetailGlassBG(shape: Capsule(), lite: true)
                    }
                } else if cream {
                    if dashed {
                        Capsule().stroke(PodAddTheme.ink2.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    } else if on {
                        Capsule().fill(PodAddTheme.ink)   // 1.23.454 奶油风选中黑胶囊白字（回退 452 橙）
                    } else {
                        PodAddGlassBG(shape: Capsule(), lite: true)
                    }
                } else if dashed {
                    Capsule().stroke(PodTheme.ink.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                } else if on {
                    Capsule().fill(PodTheme.acc.opacity(0.12)).overlay { Capsule().stroke(PodTheme.acc, lineWidth: 1) }
                } else {
                    PodGlassBG(shape: Capsule(), lite: true)
                }
            }
            .contentShape(Capsule())
            .hit44(4)   // 460 胶囊视觉收一档，触控区扩回
    }
}

/// 流式排布（分类胶囊换行）
struct PodFlow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW: CGFloat = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let sz: CGSize = v.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX, y: CGFloat = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let sz: CGSize = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

/// 细进度条（荧光粉；cream = 奶油页橙色）
struct PodBar: View {
    var frac: Double
    var cream = false
    var dark = false
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(dark ? Color.white.opacity(0.18) : cream ? PodAddTheme.ink.opacity(0.14) : PodTheme.ink.opacity(0.16))
                Capsule().fill(dark ? Color.white.opacity(0.88) : cream ? PodAddTheme.acc : PodTheme.acc)
                    .frame(width: g.size.width * CGFloat(min(1, max(0, frac))))
            }
        }
        .frame(height: 3)
    }
}

/// 推入页底色：1.23.380 与奶油四页统一奶油底；lake 参数保留兼容调用处
struct PodPageBackground: View {
    var lake = true
    var body: some View { PodAddBackground() }
}

/// 推入页统一外观：奶油浅色、透明导航栏、量宽度
struct PodPageChrome: ViewModifier {
    var title: String
    var lake = true
    func body(content: Content) -> some View {
        // 1.23.403 子页背景与播客主页一样：奶油 PodAddBackground 整屏铺满（含导航栏后面），不露深色底
        // 1.23.404 书架「管理」进的播客源管理页同此：背景层明确忽略安全区，顶部/底部都不露深色底
        ZStack {
            PodPageBackground(lake: lake)
                .ignoresSafeArea()
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .environment(\.colorScheme, .light)
            .foregroundStyle(PodTheme.ink)
            .tint(PodTheme.acc)
            .podToastHost()
    }
}

extension View {
    func podPage(_ title: String, lake: Bool = true) -> some View { modifier(PodPageChrome(title: title, lake: lake)) }
}

/// 量宽度 → PodMetrics
struct PodMeasure<Content: View>: View {
    @ViewBuilder var content: (PodMetrics) -> Content
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var width: CGFloat = 0
    var body: some View {
        content(PodMetrics(width: width, regular: hSize == .regular))
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                if abs(w - width) > 0.5 { width = w }
            }
    }
}

// MARK: - 轻提示

@MainActor
final class PodToast: ObservableObject {
    static let shared = PodToast()
    @Published private(set) var text: String?
    private var gen = 0
    private init() {}
    func show(_ t: String) {
        gen += 1
        let g: Int = gen
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { text = t }
        let secs939: Double = min(6, max(1.7, Double(t.count) * 0.12))   // 939 长句读得完
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(secs939 * 1_000_000_000))
            guard g == PodToast.shared.gen else { return }
            withAnimation(.easeOut(duration: 0.25)) { PodToast.shared.text = nil }
        }
    }
}

/// 660 播客长按取消订阅确认中心：书架/最近更新长按菜单只登记待取消节目，
/// 由当前最上层 podToastHost 弹确认，与详情/源管理同口径，避免多 host 重复呈现。
@MainActor
final class PodUnsubscribe660: ObservableObject {
    static let shared = PodUnsubscribe660()
    @Published private(set) var targetID: UUID?
    @Published private(set) var targetTitle: String = ""
    @Published private(set) var activeHost: UUID?
    private var hosts: [UUID] = []
    private init() {}
    func ask(id: UUID) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            self.targetTitle = PodcastStore.shared.show(id)?.title ?? ""
            self.targetID = id
        }
    }
    func register(_ id: UUID) {
        // 939 每次出现都移到队尾：确认框只弹在当前可见页，不被隐藏搜索页抢锚点
        hosts.removeAll { $0 == id }
        hosts.append(id)
        activeHost = hosts.last
    }
    func unregister(_ id: UUID) { hosts.removeAll { $0 == id }; activeHost = hosts.last }
    func clear() { targetID = nil; targetTitle = "" }
}

private struct PodToastHost: ViewModifier {
    @ObservedObject private var toast = PodToast.shared
    @ObservedObject private var unsub660 = PodUnsubscribe660.shared
    @State private var hostID660 = UUID()
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let t = toast.text {
                Text(t)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PodTheme.ink)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
                    .padding(.horizontal, 15).padding(.vertical, 8)
                    .podGlassCapsule()
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .onAppear { unsub660.register(hostID660) }
        .onDisappear { unsub660.unregister(hostID660) }
        .confirmationDialog("取消订阅这个播客？",
                            isPresented: Binding(get: { unsub660.targetID != nil && unsub660.activeHost == hostID660 },
                                                 set: { if !$0 { unsub660.clear() } }),
                            titleVisibility: .visible) {
            Button("取消订阅", role: .destructive) {
                if let id = unsub660.targetID { PodcastStore.shared.unsubscribe(id) }
                unsub660.clear()
            }
            Button("保留", role: .cancel) { unsub660.clear() }
        } message: { Text(unsub660.targetTitle.isEmpty ? "单集列表会从书架移除，收听进度保留在本机。" : "「\(unsub660.targetTitle)」的单集列表会从书架移除，收听进度保留在本机。") }
    }
}

extension View {
    func podToastHost() -> some View { modifier(PodToastHost()) }

}


// MARK: - 文字工具

enum PodText {
    // 1.23.380 DateFormatter 静态缓存（原每行新建）
    private static let dayFmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "yyyy-MM-dd"; return f }()
    private static let stampFmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "yyyy-MM-dd HH:mm"; return f }()
    static func ago(_ d: Date?) -> String {
        guard let d else { return "从未" }
        let s: Double = Date().timeIntervalSince(d)
        if s < 60 { return "刚刚" }
        if s < 3600 { return "\(Int(s / 60)) 分钟前" }
        if s < 86400 { return "\(Int(s / 3600)) 小时前" }
        if s < 86400 * 30 { return "\(Int(s / 86400)) 天前" }
        return day(d)
    }
    static func day(_ d: Date?) -> String {
        guard let d else { return "" }
        return dayFmt.string(from: d)
    }
    static func stamp(_ d: Date) -> String {
        return stampFmt.string(from: d)
    }
    static func minutes(_ sec: Double?) -> String? {
        guard let sec, sec > 0 else { return nil }
        return "\(max(1, Int((sec / 60).rounded())))分钟"
    }
    /// 剩余 N 分钟 / 已听完 / nil
    @MainActor static func remain(_ tid: String, _ dur: Double?) -> String? {
        let r = MusicResume.podcasts
        if r.finished(tid) { return "已听完" }
        guard let p = r.progress(tid), p > 0.01 else { return nil }
        let d: Double = dur ?? r.items[tid]?.dur ?? 0
        guard d > 0 else { return "听到 \(Int(p * 100))%" }
        return "剩余 \(max(1, Int((d * (1 - p) / 60).rounded()))) 分钟"
    }
    /// 「声波实验室 · 第111期」
    static func showLine(_ s: PodcastShow, _ e: PodcastEpisode) -> String {
        if let n = e.number { return s.title + " · 第\(n)期" }
        return s.title
    }
}

/// 节目一行（搜索 / 相似推荐）
struct PodShowRow: View {
    var show: PodcastShow
    var m: PodMetrics
    var cream = false
    var dark = false
    var body: some View {
        NavigationLink(value: MusicRoute.podcast(show.id)) {
            HStack(spacing: m.f(12)) {
                MusicCover(cover: show.artwork, size: cream || dark ? m.f(56) : m.f(78), corner: m.f(12),
                           gen: (show.title, show.author))
                VStack(alignment: .leading, spacing: 3) {
                    Text(show.title)
                        .font(.system(size: cream || dark ? m.f(14) : m.f(17), weight: .medium))
                        .foregroundStyle(dark ? PodDetailTheme.ink : cream ? PodAddTheme.ink : PodTheme.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(sub).font(.system(size: cream || dark ? m.f(11) : m.f(13)))
                        .foregroundStyle(dark ? PodDetailTheme.ink2 : cream ? PodAddTheme.ink2 : PodTheme.ink2).lineLimit(1)
                }
                Spacer(minLength: 0)
                if cream || dark {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(dark ? PodDetailTheme.ink3 : PodAddTheme.ink3)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PodPressStyle())
    }
    private var sub: String {
        show.author.isEmpty ? show.categoryLabel : show.categoryLabel + " · " + show.author
    }
}

// 1.23.561 播客搜索页移至 PodcastSearch561.swift（按用户代码包改版，旧平铺列表删除）

// MARK: - 播客源管理（677 按用户 SwiftUI：insetGrouped 列表、状态点+域名、下拉刷新全部、
// 左滑移除（先确认）/更换地址、异常行点按重试；顶栏标题居中带数量、右上＋添加。背景不动。）

struct PodcastSourcesPage: View {
    @ObservedObject private var store = PodcastStore.shared
    @State private var changing: PodcastShow?
    @State private var newFeed = ""
    @State private var removing: PodcastShow?
    @State private var working: Set<UUID> = []
    @State private var openShow939: UUID?

    private var bad677: Int { store.failedCount }

    var body: some View {
        List {
            Section {
                if store.shows.isEmpty {
                    Text("还没有订阅源。").font(.subheadline)
                        .foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27))
                        .listRowBackground(rowBG677)
                }
                ForEach(store.shows) { show in row677(show) }
            } header: {
                HStack {
                    Text(bad677 == 0
                         ? (store.shows.contains { $0.checked == nil } ? "还没检查过，下拉刷新" : "全部正常")
                         : "\(store.shows.count - bad677) 个正常 · \(bad677) 个异常")
                        .foregroundStyle(bad677 == 0 ? Color(red: 0.42, green: 0.34, blue: 0.27)
                                                     : Color(red: 0.75, green: 0.22, blue: 0.17))
                    Spacer()
                    if store.refreshing {
                        Button("取消刷新") { store.cancelRefreshAll939() }
                            .foregroundStyle(Color(red: 0.75, green: 0.22, blue: 0.17))
                    } else {
                        Text("下拉刷新全部").foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27).opacity(0.7))
                    }
                }
                .font(.footnote).textCase(nil)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await store.refreshAll(announce933: true) }
        .contentMargins(.bottom, 110, for: .scrollContent)
        .frame(maxWidth: 760)   // 978 播客源管理 List 封顶居中（背景 podPage 全宽；手机不变）
        .frame(maxWidth: .infinity)
        .podPage("播客源管理")
        .navigationDestination(item: $openShow939) { id in MusicRouteView(route: .podcast(id)) }
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("播客源管理").font(.headline)
                    Text("\(store.shows.count)").font(.caption.weight(.medium))
                        .foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27))
                }
                .foregroundStyle(Color(red: 0.17, green: 0.11, blue: 0.07))
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: MusicRoute.podcastPage(.add)) { Image(systemName: "plus") }
            }
        }
        .alert("更换 RSS 地址", isPresented: changeBinding) {
            TextField("https://", text: $newFeed).tint(.textSelection833).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("更换") { if let s = changing { change(s.id, newFeed) }; changing = nil }
            Button("取消", role: .cancel) { changing = nil }
        } message: { Text("读得出单集才会换，收听进度和设置都保留。") }
        .confirmationDialog("移除这个订阅源？", isPresented: removeBinding, titleVisibility: .visible) {
            Button("移除", role: .destructive) { if let s = removing { store.unsubscribe(s.id) }; removing = nil }
            Button("取消", role: .cancel) { removing = nil }
        } message: { Text(removing?.title ?? "") }
    }

    private var rowBG677: some View { PodAddGlassBG(shape: Rectangle(), lite: true) }

    private func row677(_ show: PodcastShow) -> some View {
        let busy677: Bool = working.contains(show.id)
        return Button {
            if busy677 { return }
            if show.failed != nil { retry(show.id) }
            else { openShow939 = show.id }   // 939 正常行点按进节目页，不再假箭头
        } label: {
            HStack(spacing: 12) {
                MusicCover(cover: show.artwork, size: 46, corner: 10, gen: (show.title, show.author))
                VStack(alignment: .leading, spacing: 2) {
                    Text(show.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(host677(show.feed)).font(.caption)
                        .foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27)).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(show.failed == nil ? Color(red: 0.37, green: 0.60, blue: 0.35)
                                                     : Color(red: 0.75, green: 0.22, blue: 0.17))
                            .frame(width: 7, height: 7)
                        Text(show.failed == nil ? "正常 · " + PodText.ago(show.checked ?? show.updated) + "检查"
                                                : "无法访问 · 点按重试")
                            .font(.caption)
                            .foregroundStyle(show.failed == nil ? Color(red: 0.42, green: 0.34, blue: 0.27)
                                                                : Color(red: 0.75, green: 0.22, blue: 0.17))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if busy677 {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.right").font(.caption)
                        .foregroundStyle(Color(red: 0.42, green: 0.34, blue: 0.27).opacity(0.6))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(red: 0.17, green: 0.11, blue: 0.07))
        .listRowBackground(rowBG677)
        .swipeActions(edge: .trailing) {
            Button("移除", role: .destructive) { removing = show }
            Button("更换地址") { if !busy677 { newFeed = show.feed; changing = show } }
                .tint(Color(red: 0.42, green: 0.34, blue: 0.27))
        }
    }

    private func host677(_ feed: String) -> String {
        URL(string: feed)?.host() ?? PodcastStore.stripQuery(feed)
    }

    private var changeBinding: Binding<Bool> { Binding(get: { changing != nil }, set: { if !$0 { changing = nil } }) }
    private var removeBinding: Binding<Bool> { Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }) }

    private func retry(_ id: UUID) {
        working.insert(id)
        Task {
            do { try await store.refresh(id); PodToast.shared.show("已更新") } catch { PodToast.shared.show("更新失败") }
            working.remove(id)
        }
    }

    private func change(_ id: UUID, _ feed: String) {
        working.insert(id)
        Task {
            do { try await store.changeFeed(id, to: feed); PodToast.shared.show("已更换 RSS 地址") }
            catch { PodToast.shared.show(PodcastStore.mapError(error) == .network ? "网络错误，没有更换" : PodcastStore.failText(error) + "，没有更换") }
            working.remove(id)
        }
    }
}

// MARK: - 导入记录（21）

struct PodcastHistoryPage: View {
    @ObservedObject private var store = PodcastStore.shared

    private struct Row: Identifiable {
        var id: String
        var showId: UUID?
        var title: String
        var artwork: String?
        var via: String
        var date: Date
    }

    private var rows: [Row] {
        // 939 同节目多条导入只留最新一条，计数不虚高
        var seen939 = Set<UUID>()
        var out: [Row] = store.imports.filter { seen939.insert($0.showId).inserted }.map { r in
            Row(id: r.id.uuidString, showId: store.show(r.showId) != nil ? r.showId : nil, title: r.title, artwork: r.artwork, via: r.via, date: r.date)
        }
        let recorded = Set(store.imports.map(\.showId))
        for s in store.shows where !recorded.contains(s.id) {
            out.append(Row(id: s.id.uuidString, showId: s.id, title: s.title, artwork: s.artwork, via: s.viaLabel, date: s.addedAt ?? .distantPast))
        }
        return out.sorted { $0.date > $1.date }
    }

    var body: some View {
        PodMeasure { m in
            ScrollView {
                VStack(spacing: m.f(18)) {
                    let list: [Row] = rows
                    Text("共 \(list.count) 条，按添加时间排列").font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2)
                    if !list.isEmpty {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { i, r in
                                row(r, m)
                                if i < list.count - 1 { Rectangle().fill(PodTheme.line).frame(height: 0.6).padding(.horizontal, m.f(20)) }
                            }
                        }
                        .padding(.vertical, m.f(6))
                        .podGlass(m.f(28))
                    }
                }
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, m.f(20))
                .padding(.top, 12)
                .padding(.bottom, 120)
            }
        }
        .podPage("导入记录")
    }

    @ViewBuilder private func row(_ r: Row, _ m: PodMetrics) -> some View {
        if let id = r.showId {
            NavigationLink(value: MusicRoute.podcast(id)) { rowBody(r, m) }.buttonStyle(PodPressStyle())
        } else {
            HStack(spacing: 8) {
                rowBody(r, m).opacity(0.6)
                VStack(spacing: 4) {
                    Text("已取消订阅").font(.system(size: m.f(11))).foregroundStyle(PodTheme.ink2)
                    NavigationLink(value: MusicRoute.podcastPage(.add)) {
                        Text("重新添加").font(.system(size: m.f(12), weight: .semibold))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func rowBody(_ r: Row, _ m: PodMetrics) -> some View {
        HStack(spacing: m.f(14)) {
            MusicCover(cover: r.artwork, size: m.f(52), corner: m.f(12))
            VStack(alignment: .leading, spacing: 4) {
                Text(r.title).font(.system(size: m.f(14), weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                Text(r.date == .distantPast ? "时间未知" : PodText.stamp(r.date)).font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink2)
            }
            Spacer(minLength: 8)
            PodBadge(text: r.via, dot: nil, outline: true)
        }
        .padding(.horizontal, m.f(20)).padding(.vertical, m.f(12))
        .contentShape(Rectangle())
    }
}

// MARK: - 导入 OPML（22）

/// 881 OPML 导入会话放全局：添加中离页不丢进度/结果，回页仍可见
/// （原 @State 离页即销毁，添加任务写回已消失的 State，结果丢失）。
@MainActor final class PodcastOPMLSession881: ObservableObject {
    static let shared = PodcastOPMLSession881()
    @Published var text = ""
    @Published var items: [PodcastStore.OPMLItem] = []
    @Published var parsed = false
    @Published var adding = false
    @Published var reading881 = false
    @Published var done: [String: Bool] = [:]
    @Published var progress = 0
    @Published var total881 = 0
    @Published var result676: PodImportResult676?
    @Published var retrying680: Set<UUID> = []
    @Published var fileError881: String?
    var task939: Task<Void, Never>?
    private init() {}
}

struct PodcastOPMLPage: View {
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var session881 = PodcastOPMLSession881.shared
    @State private var picking = false
    // 881 以下均为 session881 的透传，离页不丢
    private var text: String { session881.text }
    private var items: [PodcastStore.OPMLItem] { session881.items }
    private var parsed: Bool { session881.parsed }
    private var adding: Bool { session881.adding }
    private var done: [String: Bool] { session881.done }
    private var progress: Int { session881.progress }

    var body: some View {
        PodMeasure { m in
            ScrollView {
                VStack(alignment: .leading, spacing: m.f(18)) {
                    Text("粘贴 OPML 文本，或选择从其他播客 App 导出的 .opml 文件")
                        .font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    editor(m)
                    HStack(spacing: 12) {
                        // 881 添加中/读文件中不能换文件，避免进度与列表对不上
                        Button { picking = true } label: { Text(session881.reading881 ? "读取中…" : "选择文件").fontWeight(.bold) }
                            .buttonStyle(PodSecondaryStyle(height: m.f(52)))
                            .disabled(adding || session881.reading881)
                        Button {
                            if let s = UIPasteboard.general.string, !s.trimmed.isEmpty { session881.text = s; session881.fileError881 = nil }
                            else { session881.fileError881 = "剪贴板是空的，先复制 OPML 文本再粘贴" }   // 933 空剪贴板明说
                        } label: { Text("从剪贴板粘贴") }
                            .buttonStyle(PodSecondaryStyle(height: m.f(52)))
                            .disabled(adding || session881.reading881)
                    }
                    Button(action: { parse() }) { Text("解析 OPML") }
                        .buttonStyle(PodPrimaryStyle(height: m.f(52), enabled: !text.trimmed.isEmpty && !adding && !session881.reading881))
                        .disabled(text.trimmed.isEmpty || adding || session881.reading881)
                    if let e = session881.fileError881 {
                        Text(e).font(.system(size: m.f(14))).foregroundStyle(PodTheme.bad)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if parsed { resultSection(m) }
                }
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, m.f(20))
                .padding(.top, 12)
                .padding(.bottom, 120)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .podPage("导入 OPML")
        .sheet(item: $session881.result676) { r in
            PodcastImportResult676View(result: r, onRetry: { item in if let item { retry676(item) } },
                                       retrying680: session881.retrying680)
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: types) { r in
            switch r {
            case .success(let u):
                guard !session881.adding, !session881.reading881 else { return }
                session881.reading881 = true
                session881.fileError881 = nil
                // 881 后台读文件，不冻主线程；安全作用域在读线程内开/关
                Task { @MainActor in
                    let loaded: Result<String, Error> = await Task.detached(priority: .userInitiated) {
                        let ok: Bool = u.startAccessingSecurityScopedResource()
                        defer { if ok { u.stopAccessingSecurityScopedResource() } }
                        do {
                            let d = try Data(contentsOf: u)
                            return .success(String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self))
                        } catch { return .failure(error) }
                    }.value
                    session881.reading881 = false
                    switch loaded {
                    case .success(let t):
                        session881.text = t
                        parse(sourceName881: u.lastPathComponent)
                    case .failure(let e):
                        session881.fileError881 = "\(u.lastPathComponent)：读不了这个文件（\(e.localizedDescription)）"
                    }
                }
            case .failure(let e):
                // 881 用户取消静默；真失败明说
                if !isPodcastImportCancel881(e) {
                    session881.fileError881 = "选择文件失败：\(e.localizedDescription)"
                }
            }
        }
    }

    private var types: [UTType] {
        var t: [UTType] = [.xml, .plainText, .data]
        if let o = UTType(filenameExtension: "opml") { t.insert(o, at: 0) }
        return t
    }

    private func editor(_ m: PodMetrics) -> some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<opml version=\"2.0\">\n  <body>\n    <outline type=\"rss\" text=\"…\" xmlUrl=\"https://…\" />")
                    .font(.system(size: m.f(14), design: .monospaced)).foregroundStyle(PodTheme.ink3)
                    .padding(.horizontal, 5).padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $session881.text).tint(.textSelection833)
                .font(.system(size: m.f(14), design: .monospaced))
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .disabled(adding || session881.reading881)   // 881 添加中不能改文本换一批
        }
        .frame(height: m.f(140))
        .padding(m.f(14))
        .background { PodAddGlassBG(shape: RoundedRectangle(cornerRadius: m.f(22), style: .continuous)) }
        .overlay { RoundedRectangle(cornerRadius: m.f(22), style: .continuous).stroke(PodTheme.ring, lineWidth: 0.8) }
    }

    private func parse(sourceName881: String? = nil) {
        guard !session881.adding else { return }   // 881 添加中不换批，进度与列表对齐
        let parsed939 = PodcastStore.parseOPML939(session881.text)
        session881.items = parsed939.items
        if parsed939.incomplete || parsed939.skippedNoFeed > 0 {
            var msg939 = ""
            if parsed939.incomplete { msg939 += "文件可能不完整，只读到 \(parsed939.items.count) 个订阅源。" }
            if parsed939.skippedNoFeed > 0 { msg939 += "\(parsed939.skippedNoFeed) 个条目没有 RSS 地址，已跳过。" }
            session881.fileError881 = msg939
        }
        session881.parsed = true
        session881.done = [:]
        session881.progress = 0
        session881.total881 = 0
        if session881.items.isEmpty {
            let msg = (sourceName881.map { "\($0)：" } ?? "") + "没有找到订阅源"
            session881.fileError881 = msg
            PodToast.shared.show(msg)
        }
    }

    private var newItems: [PodcastStore.OPMLItem] { items.filter { store.subscribed($0.feed) == nil && done[$0.feed] == nil } }

    @ViewBuilder private func resultSection(_ m: PodMetrics) -> some View {
        let fresh: Int = newItems.count
        let have: Int = items.filter { store.subscribed($0.feed) != nil }.count
        Text("共 \(items.count) 个订阅源 · \(have) 个已在书架 · \(fresh) 个可添加").font(.system(size: m.f(16), weight: .medium))
        if !items.isEmpty {
            LazyVStack(spacing: 0) {
                ForEach(items) { it in itemRow(it, m) }
            }
            .padding(.vertical, m.f(6))
            .podGlass(m.f(26))
        }
        Button(action: addAll) {
            if adding { Text("正在添加 \(progress)/\(max(1, session881.total881))…") } else { Text("添加 \(fresh) 个节目") }
        }
        .buttonStyle(PodPrimaryStyle(height: m.f(52), enabled: fresh > 0 && !adding))
        .disabled(fresh == 0 || adding)
        if adding {
            Button("取消导入") { session881.task939?.cancel() }
                .buttonStyle(PodSecondaryStyle(height: m.f(48)))
        }
    }

    private func itemRow(_ it: PodcastStore.OPMLItem, _ m: PodMetrics) -> some View {
        let existing: UUID? = store.subscribed(it.feed)
        let art: String? = existing.flatMap { store.show($0)?.artwork }
        return HStack(spacing: m.f(14)) {
            MusicCover(cover: art, size: m.f(56), corner: m.f(12), gen: (it.title, ""))
            VStack(alignment: .leading, spacing: 3) {
                Text(it.title).font(.system(size: m.f(14), weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                Text(it.feed).font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            itemStatus(it, existing: existing)
        }
        .padding(.horizontal, m.f(18)).padding(.vertical, m.f(10))
    }

    @ViewBuilder private func itemStatus(_ it: PodcastStore.OPMLItem, existing: UUID?) -> some View {
        if done[it.feed] == false {
            PodBadge(text: "失败", dot: PodTheme.bad)
        } else if done[it.feed] == true {
            PodBadge(text: "已添加", dot: PodTheme.good)
        } else if existing != nil {
            PodBadge(text: "已在书架", dot: nil)
        } else {
            PodBadge(text: "新增", dot: nil, outline: true)
        }
    }

    private func addAll() {
        guard !adding else { return }   // 680 busy guard（按钮禁用之外再挡一层）
        let list: [PodcastStore.OPMLItem] = newItems
        guard !list.isEmpty else { return }
        // 676 批量结果：已订阅的先记重复跳过，成功/失败逐条收集
        var dup676: [PodImportItem676] = items.compactMap { it in
            guard let exId = store.subscribed(it.feed) else { return nil }
            let ex = store.show(exId)
            return PodImportItem676(title: ex?.title ?? it.title, artwork: ex?.artwork, url: it.feed)
        }
        session881.adding = true; session881.progress = 0; session881.total881 = list.count
        // 933 离页有进度胶囊、完成有结果提示（原离页无声）
        MusicToast851.shared.show("开始导入 OPML（\(list.count) 个），可离开本页，进度在底部胶囊", seconds: 3.5)
        session881.task939 = Task {
            var ok676: [PodImportItem676] = []
            var failed676: [PodImportItem676] = []
            for it in list {
                if Task.isCancelled { break }   // 939 可取消
                do {
                    var s = try await PodcastStore.fetch(it.feed)
                    if s.title.isEmpty { s.title = it.title }
                    let added939 = store.add939(s, via: "OPML", link: nil)
                    session881.done[it.feed] = true
                    if added939.isNew {
                        ok676.append(PodImportItem676(title: s.title, artwork: s.artwork, url: it.feed))
                    } else {
                        // 939 官网 alternate 解析到已订阅 RSS：计重复不假报成功
                        dup676.append(PodImportItem676(title: s.title, artwork: s.artwork, url: it.feed))
                    }
                } catch {
                    session881.done[it.feed] = false
                    failed676.append(PodImportItem676(title: it.title, artwork: nil, url: it.feed, reason: PodcastStore.failText(error)))
                }
                session881.progress += 1
            }
            session881.adding = false
            session881.result676 = PodImportResult676(kind: .batch(ok: ok676, dup: dup676, failed: failed676))
            MusicToast851.shared.show("OPML 导入完成：成功 \(ok676.count) 个"
                + (dup676.isEmpty ? "" : "，已订阅跳过 \(dup676.count) 个")
                + (failed676.isEmpty ? "" : "，失败 \(failed676.count) 个（回导入页看原因）"), seconds: 5)
        }
    }

    /// 676 失败行重试：成功移进成功组，失败更新原因，结果 sheet 原地刷新。
    /// 680 修两处：①原每次赋值新 UUID 的 PodImportResult676，sheet(item:)
    /// 认作新 item 先关再重弹——改保留同一 id 只换 kind，原地刷新；
    /// ②busy guard：同行重试中连点不再并行 fetch/重复 add，行按钮同步禁用。
    private func retry676(_ item: PodImportItem676) {
        guard !session881.retrying680.contains(item.id) else { return }
        session881.retrying680.insert(item.id)
        Task { @MainActor in
            defer { session881.retrying680.remove(item.id) }
            do {
                var s = try await PodcastStore.fetch(item.url)
                if s.title.isEmpty { s.title = item.title }
                store.add(s, via: "OPML", link: nil)
                session881.done[item.url] = true
                updateBatch680 { ok, dup, failed in
                    (ok + [PodImportItem676(title: s.title, artwork: s.artwork, url: item.url)],
                     dup, failed.filter { $0.id != item.id })
                }
            } catch {
                updateBatch680 { ok, dup, failed in
                    (ok, dup, failed.map {
                        guard $0.id == item.id else { return $0 }
                        var r = $0; r.reason = PodcastStore.failText(error); return r
                    })
                }
            }
        }
    }

    /// 680 原地更新批量结果：保留 result id（sheet 不关重弹），只换分组内容
    private func updateBatch680(
        _ f: ([PodImportItem676], [PodImportItem676], [PodImportItem676])
            -> ([PodImportItem676], [PodImportItem676], [PodImportItem676])) {
        guard var r = session881.result676, case let .batch(ok, dup, failed) = r.kind else { return }
        let g = f(ok, dup, failed)
        r.kind = .batch(ok: g.0, dup: g.1, failed: g.2)
        session881.result676 = r
    }
}

// MARK: - 导出 OPML（1.23.403 独立页，背景与播客主页一样奶油 + 液态玻璃 2.0）

struct PodcastExportOPMLPage: View {
    @ObservedObject private var store = PodcastStore.shared

    var body: some View {
        PodMeasure { m in
            ScrollView {
                VStack(alignment: .leading, spacing: m.f(18)) {
                    Text("把书架里的订阅导出成 OPML 文件，可导入其他播客 App")
                        .font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: m.f(12)) {
                        Text("共 \(store.shelf.count) 个订阅").font(.system(size: m.f(19), weight: .bold))
                        if store.shelf.isEmpty {
                            Text("还没有订阅，先添加播客再导出。").font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink2)
                        } else {
                            ForEach(store.shelf) { s in
                                HStack(spacing: m.f(12)) {
                                    MusicCover(cover: s.artwork, size: m.f(44), corner: m.f(10))
                                    Text(s.title).font(.system(size: m.f(14), weight: .medium))
                                        .lineLimit(1).minimumScaleFactor(0.8)
                                    Spacer(minLength: 8)
                                }
                            }
                        }
                    }
                    .padding(m.f(18))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .podGlass(m.f(24))
                    ShareLink(item: PodcastOPMLFile(text: store.exportOPML()), preview: SharePreview("拾音订阅.opml")) {
                        Text("导出 OPML")
                            .font(.system(size: m.f(16), weight: .semibold))
                            .foregroundStyle(store.shelf.isEmpty ? PodTheme.ink.opacity(0.55) : Color.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: max(44, m.f(52)))
                            .background { Capsule().fill(store.shelf.isEmpty ? PodTheme.ink.opacity(0.28) : PodTheme.ink) }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PodPressStyle())
                    .disabled(store.shelf.isEmpty)
                }
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, m.f(20))
                .padding(.top, 12)
                .padding(.bottom, 120)
            }
        }
        .podPage("导出 OPML")
    }
}

/// 881 fileImporter 取消判定：用户取消静默，真失败才报错
func isPodcastImportCancel881(_ e: Error) -> Bool {
    if let c = e as? CocoaError, c.code == .userCancelled { return true }
    if let u = e as? URLError, u.code == .cancelled { return true }
    return (e as NSError).code == NSUserCancelledError
}
