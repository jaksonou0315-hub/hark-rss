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
        let minSide: CGFloat = regular ? 106 : 64   // 1.23.451 书架卡缩小统一：手机四列；460 再收（列数不变，封面内缩见 PodShelfTile）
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
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_700_000_000)
            guard g == PodToast.shared.gen else { return }
            withAnimation(.easeOut(duration: 0.25)) { PodToast.shared.text = nil }
        }
    }
}

private struct PodToastHost: ViewModifier {
    @ObservedObject private var toast = PodToast.shared
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let t = toast.text {
                Text(t)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PodTheme.ink)
                    .padding(.horizontal, 15).padding(.vertical, 8)
                    .podGlassCapsule()
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
    }
}

extension View {
    func podToastHost() -> some View { modifier(PodToastHost()) }

}


// MARK: - 文字工具

enum PodText {
    // 1.23.380 DateFormatter 静态缓存（原每行新建）
    private static let dayFmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "yyyy-MM-dd"; return f }()
    private static let monthDayFmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "M月d日"; return f }()
    private static let yearMonthDayFmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "yyyy年M月d日"; return f }()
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
    static func monthDay(_ d: Date?) -> String {
        guard let d else { return "" }
        let f: DateFormatter = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? monthDayFmt : yearMonthDayFmt
        return f.string(from: d)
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

// MARK: - 播客源管理（20）

struct PodcastSourcesPage: View {
    @ObservedObject private var store = PodcastStore.shared
    @State private var changing: PodcastShow?
    @State private var newFeed = ""
    @State private var removing: PodcastShow?
    @State private var working: Set<UUID> = []

    var body: some View {
        PodMeasure { m in
            ScrollView {
                VStack(alignment: .leading, spacing: m.f(18)) {
                    summary(m)
                    if store.shows.isEmpty {
                        Text("还没有订阅源。").font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2).padding(.top, 20)
                    }
                    LazyVGrid(columns: cols(m), alignment: .leading, spacing: m.f(18)) {
                        ForEach(store.shows) { s in
                            PodSourceRow(show: s, m: m, busy: working.contains(s.id),
                                         onRetry: { retry(s.id) },
                                         onChange: { newFeed = s.feed; changing = s },
                                         onRemove: { removing = s })
                        }
                    }
                }
                .padding(.horizontal, m.f(20))
                .padding(.top, 12)
                .padding(.bottom, 120)
            }
        }
        .podPage("播客源管理")
        .alert("更换 RSS 地址", isPresented: changeBinding) {
            TextField("https://", text: $newFeed).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("更换") { if let s = changing { change(s.id, newFeed) }; changing = nil }
            Button("取消", role: .cancel) { changing = nil }
        } message: { Text("读得出单集才会换，收听进度和设置都保留。") }
        .confirmationDialog("移除这个订阅源？", isPresented: removeBinding, titleVisibility: .visible) {
            Button("移除", role: .destructive) { if let s = removing { store.unsubscribe(s.id) }; removing = nil }
            Button("取消", role: .cancel) { removing = nil }
        } message: { Text(removing?.title ?? "") }
    }

    private func cols(_ m: PodMetrics) -> [GridItem] {
        m.wide ? [GridItem(.flexible(), spacing: 20, alignment: .top), GridItem(.flexible(), spacing: 20, alignment: .top)]
               : [GridItem(.flexible(), alignment: .top)]
    }

    private var changeBinding: Binding<Bool> { Binding(get: { changing != nil }, set: { if !$0 { changing = nil } }) }
    private var removeBinding: Binding<Bool> { Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }) }

    private func summary(_ m: PodMetrics) -> some View {
        let bad: Int = store.failedCount
        let ok: Int = store.shows.count - bad
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(ok) 个正常 · \(bad) 个异常").font(.system(size: m.f(19), weight: .bold))
                Text("共 \(store.shows.count) 个订阅源").font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2)
            }
            Spacer(minLength: 8)
            Button { Task { await store.refreshAll() } } label: {
                HStack(spacing: 6) {
                    if store.refreshing { ProgressView().controlSize(.small) }
                    Text(store.refreshing ? "刷新中" : "全部刷新")
                }
                .font(.system(size: m.f(15), weight: .medium))
                .padding(.horizontal, m.f(18)).frame(minHeight: max(44, m.f(48)))
                .podGlassCapsule()
            }
            .buttonStyle(PodPressStyle())
            .disabled(store.refreshing || store.shows.isEmpty)
        }
        .padding(m.f(18))
        .podGlass(m.f(24))
        .frame(maxWidth: 720, alignment: .leading)
    }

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
            catch { PodToast.shared.show(PodcastStore.mapError(error) == .network ? "网络错误，没有更换" : "这个地址读不出单集，没有更换") }
            working.remove(id)
        }
    }
}

struct PodSourceRow: View {
    var show: PodcastShow
    var m: PodMetrics
    var busy: Bool
    var onRetry: () -> Void
    var onChange: () -> Void
    var onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: m.f(12)) {
            HStack(alignment: .top, spacing: m.f(14)) {
                MusicCover(cover: show.artwork, size: m.f(52), corner: m.f(12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(show.title).font(.system(size: m.f(14), weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(PodcastStore.stripQuery(show.feed).replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: ""))
                        .font(.system(size: m.f(13), design: .monospaced)).foregroundStyle(PodTheme.ink2).lineLimit(1).truncationMode(.middle)
                    Text("上次检查：" + PodText.ago(show.checked ?? show.updated)).font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2)
                }
                Spacer(minLength: 6)
                status
            }
            HStack(spacing: 10) {
                Spacer().frame(width: m.f(52))
                if show.failed != nil { small("重试", action: onRetry) }
                small("更换 RSS 地址", action: onChange)
                small("移除", red: true, action: onRemove)
            }
        }
        .padding(m.f(16))
        .podGlass(m.f(24), lite: true)
    }

    @ViewBuilder private var status: some View {
        if busy {
            ProgressView().controlSize(.small)
        } else if let f = show.failed {
            PodBadge(text: "更新失败", dot: PodTheme.bad).accessibilityHint(f)
        } else {
            PodBadge(text: "正常", dot: PodTheme.good)
        }
    }

    private func small(_ t: String, red: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: m.f(14), weight: .medium))
                .foregroundStyle(red ? PodTheme.bad : PodTheme.ink)
                .padding(.horizontal, m.f(16)).frame(minHeight: 40)
                .podGlassCapsule(lite: true)
        }
        .buttonStyle(PodPressStyle())
        .hit44(2)
        .disabled(busy)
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
        var out: [Row] = store.imports.map { r in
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
            rowBody(r, m).opacity(0.6)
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

struct PodcastOPMLPage: View {
    @ObservedObject private var store = PodcastStore.shared
    @State private var text = ""
    @State private var items: [PodcastStore.OPMLItem] = []
    @State private var parsed = false
    @State private var picking = false
    @State private var adding = false
    @State private var done: [String: Bool] = [:]
    @State private var progress = 0

    var body: some View {
        PodMeasure { m in
            ScrollView {
                VStack(alignment: .leading, spacing: m.f(18)) {
                    Text("粘贴 OPML 文本，或选择从其他播客 App 导出的 .opml 文件")
                        .font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    editor(m)
                    HStack(spacing: 12) {
                        Button { picking = true } label: { Text("选择文件").fontWeight(.bold) }
                            .buttonStyle(PodSecondaryStyle(height: m.f(52)))
                        Button { if let s = UIPasteboard.general.string { text = s } } label: { Text("从剪贴板粘贴") }
                            .buttonStyle(PodSecondaryStyle(height: m.f(52)))
                    }
                    Button(action: parse) { Text("解析 OPML") }
                        .buttonStyle(PodPrimaryStyle(height: m.f(52), enabled: !text.trimmed.isEmpty))
                        .disabled(text.trimmed.isEmpty)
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
        .fileImporter(isPresented: $picking, allowedContentTypes: types) { r in
            guard case .success(let u) = r else { return }
            let ok: Bool = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: u) {
                text = String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
                parse()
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
            TextEditor(text: $text)
                .font(.system(size: m.f(14), design: .monospaced))
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
        .frame(height: m.f(140))
        .padding(m.f(14))
        .background { PodAddGlassBG(shape: RoundedRectangle(cornerRadius: m.f(22), style: .continuous)) }
        .overlay { RoundedRectangle(cornerRadius: m.f(22), style: .continuous).stroke(PodTheme.ring, lineWidth: 0.8) }
    }

    private func parse() {
        items = PodcastStore.parseOPML(text)
        parsed = true
        done = [:]
        if items.isEmpty { PodToast.shared.show("没有找到订阅源") }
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
            if adding { Text("正在添加 \(progress)/\(max(1, fresh + progress))…") } else { Text("添加 \(fresh) 个节目") }
        }
        .buttonStyle(PodPrimaryStyle(height: m.f(52), enabled: fresh > 0 && !adding))
        .disabled(fresh == 0 || adding)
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
        let list: [PodcastStore.OPMLItem] = newItems
        guard !list.isEmpty else { return }
        adding = true; progress = 0
        Task {
            var ok = 0
            for it in list {
                do {
                    var s = try await PodcastStore.fetch(it.feed)
                    if s.title.isEmpty { s.title = it.title }
                    store.add(s, via: "OPML", link: nil)
                    done[it.feed] = true; ok += 1
                } catch {
                    done[it.feed] = false
                }
                progress += 1
            }
            adding = false
            PodToast.shared.show("已添加 \(ok) 个节目")
        }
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
                        Text("共 \(store.shows.count) 个订阅").font(.system(size: m.f(19), weight: .bold))
                        if store.shows.isEmpty {
                            Text("还没有订阅，先添加播客再导出。").font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink2)
                        } else {
                            ForEach(store.shows) { s in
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
                            .foregroundStyle(store.shows.isEmpty ? PodTheme.ink.opacity(0.55) : Color.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: max(44, m.f(52)))
                            .background { Capsule().fill(store.shows.isEmpty ? PodTheme.ink.opacity(0.28) : PodTheme.ink) }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PodPressStyle())
                    .disabled(store.shows.isEmpty)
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
