import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1.23.277 播客通道「拾音」：推入页（搜索 / 播客源管理 / 导入记录 / 导入 OPML / 添加播客）和公用外观
// 暖色近黑底 + 香槟色强调（设计 --bg #13110f、--acc #d9b99b）；尺寸全部按实测宽度缩放（PodMetrics），不写死 iPhone 数值。

enum PodcastPage: Hashable {
    case add, addRSS, sources, history, opml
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
        case .search(let q): PodcastSearchPage(initial: q)
        }
    }
}

// MARK: - 颜色

enum PodTheme {
    static let bg: Color = Color(red: 0x13 / 255, green: 0x11 / 255, blue: 0x0f / 255)
    static let bg2: Color = Color(red: 0x1c / 255, green: 0x19 / 255, blue: 0x16 / 255)
    static let ink: Color = Color(red: 0xf5 / 255, green: 0xee / 255, blue: 0xe7 / 255)
    static let ink2: Color = Color(red: 0xf5 / 255, green: 0xee / 255, blue: 0xe7 / 255).opacity(0.7)
    static let ink3: Color = Color(red: 0xf5 / 255, green: 0xee / 255, blue: 0xe7 / 255).opacity(0.45)
    static let line: Color = Color(red: 0xf5 / 255, green: 0xee / 255, blue: 0xe7 / 255).opacity(0.1)
    static let acc: Color = Color(red: 0xd9 / 255, green: 0xb9 / 255, blue: 0x9b / 255)
    static let accInk: Color = Color(red: 0x1d / 255, green: 0x17 / 255, blue: 0x12 / 255)
    static let glass: Color = Color(red: 62 / 255, green: 52 / 255, blue: 43 / 255).opacity(0.42)
    static let ring: Color = Color(red: 1, green: 236 / 255, blue: 216 / 255).opacity(0.14)
    static let good: Color = Color(red: 0.45, green: 0.80, blue: 0.50)
    static let bad: Color = Color(red: 0.95, green: 0.50, blue: 0.40)
}

// MARK: - 尺寸：按实测宽度缩放（小屏小、大屏大），iPad regular 宽了多列 / 两栏

struct PodMetrics {
    var width: CGFloat
    var regular: Bool

    /// 缩放系数：390 宽 = 1；手机 0.82–1.12，iPad 最大 1.3
    var s: CGFloat {
        let w: CGFloat = width > 0 ? width : 390
        let base: CGFloat = regular ? min(w, 1100) / 560 + 0.25 : w / 390
        let hi: CGFloat = regular ? 1.3 : 1.12
        return min(max(base, 0.82), hi)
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
        let minSide: CGFloat = regular ? 150 : 96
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
        ZStack {
            if !lite { shape.fill(.ultraThinMaterial).opacity(0.55) }
            shape.fill(PodTheme.glass)
            shape.fill(LinearGradient(colors: [Color(red: 1, green: 0.94, blue: 0.88).opacity(0.14), Color.clear, Color.clear,
                                               Color(red: 1, green: 0.94, blue: 0.88).opacity(0.05)],
                                      startPoint: .top, endPoint: .bottom))
        }
        .overlay { shape.stroke(PodTheme.ring, lineWidth: 0.6) }
        .overlay {
            shape.stroke(LinearGradient(colors: [Color.white.opacity(0.28), Color.clear], startPoint: .top, endPoint: .center), lineWidth: 0.8)
        }
        .shadow(color: lite ? Color.clear : Color.black.opacity(0.3), radius: 12, y: 8)
    }
}

extension View {
    func podGlass(_ r: CGFloat, lite: Bool = false) -> some View {
        background { PodGlassBG(shape: RoundedRectangle(cornerRadius: r, style: .continuous), lite: lite) }
    }
    func podGlassCircle() -> some View { background { PodGlassBG(shape: Circle()) } }
    func podGlassCapsule(lite: Bool = false) -> some View { background { PodGlassBG(shape: Capsule(), lite: lite) } }
}

/// 香槟色主按钮
struct PodPrimaryStyle: ButtonStyle {
    var height: CGFloat = 48
    var enabled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: max(15, height * 0.32), weight: .semibold))
            .foregroundStyle(enabled ? PodTheme.accInk : PodTheme.ink.opacity(0.55))
            .frame(maxWidth: .infinity)
            .frame(height: max(44, height))
            .background {
                Capsule().fill(enabled ? PodTheme.acc : PodTheme.acc.opacity(0.28))
                    .overlay { Capsule().stroke(Color.white.opacity(enabled ? 0.35 : 0.08), lineWidth: 0.6) }
                    .shadow(color: Color.black.opacity(enabled ? 0.3 : 0), radius: 11, y: 8)
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// 描边次按钮
struct PodSecondaryStyle: ButtonStyle {
    var height: CGFloat = 48
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: max(15, height * 0.32), weight: .medium))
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

/// 玻璃圆钮（≥ 44pt）
struct PodRoundIcon: View {
    var icon: String
    var size: CGFloat = 44
    var ring = false
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: max(15, size * 0.38), weight: .semibold))
            .foregroundStyle(PodTheme.ink)
            .frame(width: max(44, size), height: max(44, size))
            .background {
                if ring {
                    Circle().stroke(PodTheme.ink.opacity(0.42), lineWidth: 1)
                } else {
                    PodGlassBG(shape: Circle())
                }
            }
            .contentShape(Circle())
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
            Text(text).font(.system(size: 13, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(outline ? PodTheme.acc : PodTheme.ink)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background {
            if outline {
                Capsule().stroke(PodTheme.acc.opacity(0.7), lineWidth: 1)
            } else {
                Capsule().fill(Color.black.opacity(0.35)).overlay { Capsule().stroke(PodTheme.ring, lineWidth: 0.6) }
            }
        }
    }
}

/// 分类胶囊（选中 = 香槟描边）
struct PodChip: View {
    var title: String
    var on = false
    var dashed = false
    var height: CGFloat = 44
    var body: some View {
        Text(title)
            .font(.system(size: max(14, height * 0.34), weight: on ? .semibold : .regular))
            .foregroundStyle(on ? PodTheme.acc : PodTheme.ink)
            .padding(.horizontal, max(14, height * 0.4))
            .frame(minHeight: max(44, height))
            .background {
                if dashed {
                    Capsule().stroke(PodTheme.ink.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                } else if on {
                    Capsule().fill(PodTheme.acc.opacity(0.12)).overlay { Capsule().stroke(PodTheme.acc, lineWidth: 1) }
                } else {
                    PodGlassBG(shape: Capsule(), lite: true)
                }
            }
            .contentShape(Capsule())
    }
}

/// 流式排布（分类胶囊换行）
struct PodFlow: Layout {
    var spacing: CGFloat = 10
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

/// 细进度条（香槟色）
struct PodBar: View {
    var frac: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(PodTheme.ink.opacity(0.16))
                Capsule().fill(PodTheme.acc).frame(width: g.size.width * CGFloat(min(1, max(0, frac))))
            }
        }
        .frame(height: 3)
    }
}

/// 静态背景图（JPEG，scaledToFill + clipped，按 focusX 取景；不动画）
struct PodBackdropImage: View {
    var name: String
    /// 横向取景点（0 左 … 1 右）
    var focusX: CGFloat = 0.5
    var aspect: CGFloat
    var body: some View {
        GeometryReader { g in
            let h: CGFloat = max(g.size.height, g.size.width / aspect)
            let w: CGFloat = h * aspect
            let off: CGFloat = min(0, max(g.size.width - w, g.size.width / 2 - w * focusX))
            Image(name)
                .resizable()
                .frame(width: w, height: h)
                .offset(x: off)
        }
        .clipped()
        .allowsHitTesting(false)
    }
}

/// 推入页底色：近黑暖底 + 湖面图（可选）
struct PodPageBackground: View {
    var lake = true
    var body: some View {
        ZStack {
            PodTheme.bg
            if lake {
                PodBackdropImage(name: "PodcastBgLake", focusX: 0.5, aspect: 900.0 / 1613.0)
                    .opacity(0.55)
                LinearGradient(colors: [PodTheme.bg, PodTheme.bg.opacity(0.75), PodTheme.bg.opacity(0.2), PodTheme.bg.opacity(0.55)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
    }
}

/// 推入页统一外观：深色、透明导航栏、量宽度
struct PodPageChrome: ViewModifier {
    var title: String
    var lake = true
    func body(content: Content) -> some View {
        content
            .background { PodPageBackground(lake: lake) }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .environment(\.colorScheme, .dark)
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
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PodTheme.ink)
                    .padding(.horizontal, 18).padding(.vertical, 10)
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

    /// 播客的底部面板
    func podSheet(_ detents: Set<PresentationDetent>) -> some View {
        self.presentationDetents(detents)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(32)
            .presentationSizing(.form)
            .presentationBackground { PodSheetBackground() }
            .environment(\.colorScheme, .dark)
    }
}

struct PodSheetBackground: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            LinearGradient(colors: [Color(red: 0.25, green: 0.21, blue: 0.17).opacity(0.92), PodTheme.bg2.opacity(0.96)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

// MARK: - 文字工具

enum PodText {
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
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
    static func monthDay(_ d: Date?) -> String {
        guard let d else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? "M月d日" : "yyyy年M月d日"
        return f.string(from: d)
    }
    static func stamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: d)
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
    var body: some View {
        NavigationLink(value: MusicRoute.podcast(show.id)) {
            HStack(spacing: m.f(14)) {
                MusicCover(cover: show.artwork, size: m.f(78), corner: m.f(14))
                VStack(alignment: .leading, spacing: 4) {
                    Text(show.title).font(.system(size: m.f(17), weight: .medium)).lineLimit(1)
                    Text(sub).font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2).lineLimit(1)
                }
                Spacer(minLength: 0)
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

// MARK: - 搜索（30 / 31）

struct PodcastSearchPage: View {
    var initial: String
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var q = ""
    @State private var category: String?
    @State private var hits: [PodcastSearchHit] = []
    @State private var searching = false
    @State private var err: String?
    @State private var busy: String?
    @FocusState private var focused: Bool

    var body: some View {
        PodMeasure { m in
            ScrollView {
                VStack(alignment: .leading, spacing: m.f(24)) {
                    field(m)
                    content(m)
                }
                .padding(.horizontal, m.f(20))
                .padding(.top, 8)
                .padding(.bottom, 120)
                .frame(maxWidth: m.regular ? 900 : .infinity)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .podPage("搜索", lake: false)
        .onAppear {
            if q.isEmpty && !initial.isEmpty { q = initial; online() } else if initial.isEmpty { focused = true }
        }
    }

    private func field(_ m: PodMetrics) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(PodTheme.ink2)
            TextField("搜索节目、单集、主播", text: $q)
                .focused($focused)
                .submitLabel(.search)
                .onSubmit(online)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(.system(size: m.f(17)))
            if !q.isEmpty {
                Button { q = ""; hits = []; err = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除")
            }
        }
        .padding(.leading, 16)
        .frame(minHeight: max(48, m.f(52)))
        .background { Capsule().fill(Color.black.opacity(0.25)).overlay { Capsule().stroke(PodTheme.acc.opacity(focused ? 0.8 : 0.3), lineWidth: 1) } }
    }

    @ViewBuilder private func content(_ m: PodMetrics) -> some View {
        let t: String = q.trimmed
        if t.isEmpty {
            categorySection(m)
            showList(m, title: category ?? "全部节目", list: filtered)
        } else {
            results(m, t)
        }
    }

    private var categories: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for s in store.shows where seen.insert(s.categoryLabel).inserted { out.append(s.categoryLabel) }
        return out
    }

    private var filtered: [PodcastShow] {
        guard let c = category else { return store.shows }
        return store.shows.filter { $0.categoryLabel == c }
    }

    @ViewBuilder private func categorySection(_ m: PodMetrics) -> some View {
        let cats: [String] = categories
        if !cats.isEmpty {
            VStack(alignment: .leading, spacing: m.f(14)) {
                Text("按分类找").font(.system(size: m.f(22), weight: .bold))
                PodFlow(spacing: 10) {
                    ForEach(cats, id: \.self) { c in
                        Button { category = category == c ? nil : c } label: { PodChip(title: c, on: category == c, height: m.f(46)) }
                            .buttonStyle(PodPressStyle())
                    }
                }
            }
        }
    }

    private func showList(_ m: PodMetrics, title: String, list: [PodcastShow]) -> some View {
        VStack(alignment: .leading, spacing: m.f(12)) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: m.f(22), weight: .bold))
                Spacer()
                Text("\(list.count) 个").font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2)
            }
            if list.isEmpty {
                Text("书架上还没有节目。输入关键词，可以在 Apple 播客目录里找。")
                    .font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink2).padding(.vertical, 8)
            }
            LazyVStack(alignment: .leading, spacing: m.f(14)) {
                ForEach(list) { s in PodShowRow(show: s, m: m) }
            }
        }
    }

    @ViewBuilder private func results(_ m: PodMetrics, _ t: String) -> some View {
        let shows: [PodcastShow] = matchShows(t)
        let eps: [PodcastStore.Latest] = matchEpisodes(t)
        if !shows.isEmpty { showList(m, title: "节目", list: shows) }
        if !eps.isEmpty {
            VStack(alignment: .leading, spacing: m.f(12)) {
                HStack(alignment: .firstTextBaseline) {
                    Text("单集").font(.system(size: m.f(22), weight: .bold))
                    Spacer()
                    Text("\(eps.count) 期").font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2)
                }
                LazyVStack(alignment: .leading, spacing: m.f(14)) {
                    ForEach(eps) { x in episodeHit(x, m) }
                }
            }
        }
        if shows.isEmpty && eps.isEmpty && hits.isEmpty && !searching {
            Text("书架里没有找到「\(t)」").font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink2)
        }
        onlineSection(m, t)
    }

    private func matchShows(_ t: String) -> [PodcastShow] {
        store.shows.filter { s in
            s.title.localizedCaseInsensitiveContains(t) || s.author.localizedCaseInsensitiveContains(t)
                || s.categoryLabel.localizedCaseInsensitiveContains(t) || (s.note ?? "").localizedCaseInsensitiveContains(t)
        }
    }

    private func matchEpisodes(_ t: String) -> [PodcastStore.Latest] {
        var out: [PodcastStore.Latest] = []
        for s in store.shows {
            for e in s.episodes where e.title.localizedCaseInsensitiveContains(t) {
                out.append(PodcastStore.Latest(show: s, episode: e))
                if out.count >= 60 { return out }
            }
        }
        return out
    }

    private func episodeHit(_ x: PodcastStore.Latest, _ m: PodMetrics) -> some View {
        Button {
            let s: PodcastShow = x.show
            player.play(store.tracks(s), start: s.episodes.firstIndex(of: x.episode) ?? 0)
        } label: {
            HStack(spacing: m.f(14)) {
                MusicCover(cover: x.episode.image ?? x.show.artwork, size: m.f(78), corner: m.f(14))
                VStack(alignment: .leading, spacing: 4) {
                    Text(x.episode.title).font(.system(size: m.f(16), weight: .medium)).lineLimit(2)
                    Text(epSub(x)).font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PodPressStyle())
    }

    private func epSub(_ x: PodcastStore.Latest) -> String {
        var parts: [String] = [PodText.showLine(x.show, x.episode)]
        if let mm = PodText.minutes(x.episode.duration) { parts.append(mm) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func onlineSection(_ m: PodMetrics, _ t: String) -> some View {
        VStack(alignment: .leading, spacing: m.f(12)) {
            HStack(alignment: .firstTextBaseline) {
                Text("Apple 播客目录").font(.system(size: m.f(22), weight: .bold))
                Spacer()
                if searching { ProgressView().controlSize(.small) }
            }
            if hits.isEmpty && !searching {
                Button(action: online) {
                    Label("在 Apple 播客目录搜索「\(t)」", systemImage: "magnifyingglass")
                }
                .buttonStyle(PodSecondaryStyle(height: m.f(46)))
            }
            if let err { Text(err).font(.system(size: m.f(13))).foregroundStyle(PodTheme.bad) }
            LazyVStack(alignment: .leading, spacing: m.f(14)) {
                ForEach(hits) { h in hitRow(h, m) }
            }
        }
    }

    private func hitRow(_ h: PodcastSearchHit, _ m: PodMetrics) -> some View {
        HStack(spacing: m.f(14)) {
            MusicCover(cover: h.artwork, size: m.f(64), corner: m.f(12))
            VStack(alignment: .leading, spacing: 3) {
                Text(h.title).font(.system(size: m.f(16), weight: .medium)).lineLimit(2)
                Text([h.author, h.genre ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2).lineLimit(1)
            }
            Spacer(minLength: 8)
            hitAction(h)
        }
    }

    @ViewBuilder private func hitAction(_ h: PodcastSearchHit) -> some View {
        if let id = store.subscribed(h.feed) {
            NavigationLink(value: MusicRoute.podcast(id)) {
                Text("已在书架").font(.system(size: 13, weight: .semibold)).foregroundStyle(PodTheme.ink2)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
        } else if busy == h.feed {
            ProgressView().controlSize(.small).frame(width: 44, height: 44)
        } else {
            Button { subscribe(h) } label: {
                Text("添加").font(.system(size: 14, weight: .semibold)).foregroundStyle(PodTheme.accInk)
                    .padding(.horizontal, 16).frame(minHeight: 36)
                    .background(Capsule().fill(PodTheme.acc))
                    .frame(minHeight: 44)
            }
            .buttonStyle(PodPressStyle())
        }
    }

    private func online() {
        let t: String = q.trimmed
        guard !t.isEmpty, !searching else { return }
        searching = true; err = nil
        Task {
            do {
                let r = try await PodcastStore.search(t)
                hits = r
                if r.isEmpty { err = "Apple 播客目录里没有找到「\(t)」" }
            } catch {
                err = PodcastStore.mapError(error) == .network ? "网络错误，请检查网络后重试" : "搜索失败"
            }
            searching = false
        }
    }

    private func subscribe(_ h: PodcastSearchHit) {
        busy = h.feed
        Task {
            do {
                try await store.subscribe(h.feed, artwork: h.artwork, genre: h.genre, via: "Apple Podcasts")
                PodToast.shared.show("已添加「\(h.title)」")
            } catch {
                PodToast.shared.show(PodcastStore.mapError(error) == .network ? "网络错误" : "这个节目读不出单集")
            }
            busy = nil
        }
    }
}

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
                .background { Capsule().stroke(PodTheme.ink.opacity(0.42), lineWidth: 1) }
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
                MusicCover(cover: show.artwork, size: m.f(64), corner: m.f(14))
                VStack(alignment: .leading, spacing: 3) {
                    Text(show.title).font(.system(size: m.f(17), weight: .medium)).lineLimit(1)
                    Text(PodcastStore.stripQuery(show.feed).replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: ""))
                        .font(.system(size: m.f(13), design: .monospaced)).foregroundStyle(PodTheme.ink2).lineLimit(1).truncationMode(.middle)
                    Text("上次检查：" + PodText.ago(show.checked ?? show.updated)).font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2)
                }
                Spacer(minLength: 6)
                status
            }
            HStack(spacing: 10) {
                Spacer().frame(width: m.f(64))
                if show.failed != nil { small("重试", action: onRetry) }
                small("更换 RSS 地址", action: onChange)
                small("移除", red: true, action: onRemove)
            }
            Rectangle().fill(PodTheme.line).frame(height: 0.6)
        }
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
                .padding(.horizontal, m.f(16)).frame(minHeight: 44)
                .podGlassCapsule(lite: true)
        }
        .buttonStyle(PodPressStyle())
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
            MusicCover(cover: r.artwork, size: m.f(64), corner: m.f(14))
            VStack(alignment: .leading, spacing: 4) {
                Text(r.title).font(.system(size: m.f(17), weight: .medium)).lineLimit(1)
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
        .frame(height: m.f(180))
        .padding(m.f(14))
        .background { RoundedRectangle(cornerRadius: m.f(22), style: .continuous).fill(Color.black.opacity(0.35)) }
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
                Text(it.title).font(.system(size: m.f(17), weight: .medium)).lineLimit(1)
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
