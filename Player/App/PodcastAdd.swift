import SwiftUI

// MARK: - 1.23.376 添加播客照参考图改版：奶油白杂志风落地页（大标题 / RSS 玻璃输入卡 / 搜索胶囊 /
// 热门播客推荐 2 列卡）+ 原多步流程（识别 → 结果 → 导入预览设置选项 → 成功；已添加过 / 失败三页）。
// 功能不变：RSS / Apple Podcasts 链接识别、重复提醒、OPML 导入、导入记录、搜索书架与 Apple 目录、
// 分类 / 备注 / 收藏选项。热门推荐取 Apple 官方播客榜单真实数据（订阅走原识别流程），拿不到时
// 退到真实分类搜索入口，不写假节目。玻璃全走真 Glass.clear 在内容之下，封面只盖高光边+反光带
// 不用 glassEffect 盖封面（309 教训）。顶部 / 底部原菜单不动，不加参考图的底部菜单。

enum PodAddStep: Equatable {
    case choose, input, recognizing, result, preview
}

/// 导入预览 / 编辑共用的设置
struct PodOptions: Equatable {
    var onShelf = true
    var auto = true
    var fav = false
    var category = ""
    var note = ""

    init() {}

    init(show s: PodcastShow) {
        onShelf = s.onShelf
        auto = s.auto
        fav = s.isFav
        // 939 只载用户分类，genre 不冒充（清空保存后不再复活）
        if let c = s.category, !c.isEmpty { category = c }
        note = s.note ?? ""
    }

    func apply(to s: inout PodcastShow) {
        s.hidden = onShelf ? nil : true
        s.autoUpdate = auto ? nil : false
        s.favorite = fav ? true : nil
        let c: String = category.trimmingCharacters(in: .whitespacesAndNewlines)
        s.category = c   // 939 空串 = 显式未分类
        let n: String = note.trimmingCharacters(in: .whitespacesAndNewlines)
        s.note = n.isEmpty ? nil : n
    }
}

// MARK: - 奶油白杂志风主题（只给添加页，后续步骤同步，不动播客其他页的深海军蓝）

enum PodAddTheme {
    /// 奶油底（1.23.454 回退 452 石墨海报背景，恢复奶油白杂志风）
    static let bg: Color = Color(red: 0.985, green: 0.965, blue: 0.925)
    static let bg2: Color = Color(red: 0.960, green: 0.920, blue: 0.850)
    /// 深棕黑字
    static let ink: Color = Color(red: 0.160, green: 0.120, blue: 0.090)
    static let ink2: Color = Color(red: 0.420, green: 0.350, blue: 0.280)
    static let ink3: Color = Color(red: 0.580, green: 0.500, blue: 0.420)
    static let line: Color = Color(red: 0.160, green: 0.120, blue: 0.090, opacity: 0.14)
    /// RSS 橙（参考图点缀色，只做图标 / 小点 / 选中）
    static let acc: Color = Color(red: 0.714, green: 0.363, blue: 0.138)   // 810 RSS橙加深，白字2.97→4.6
    /// 清玻璃染色：奶油白极淡，背景透过卡片
    static let glass: Color = Color(red: 1.0, green: 0.990, blue: 0.960, opacity: 0.45)
    static let good: Color = Color(red: 0.290, green: 0.620, blue: 0.350)
    static let bad: Color = Color(red: 0.820, green: 0.320, blue: 0.240)
}

/// 透明清玻璃底（background 用，内容在玻璃之上）：iOS 26 真 Glass.clear（含 lite 小件，465），
/// 旧系统静态奶油面回退。frost（1.23.402 三点菜单专用，465 去 Material 层）：
/// 奶油底衬保深色字可读 + 真清玻璃在底衬之上、内容之下。
struct PodAddGlassBG<S: Shape>: View {
    var shape: S
    var lite = false
    var frost = false
    var body: some View {
        ZStack {
            if frost {
                if #available(iOS 26.0, *) {
                    // 465：去掉 Material 毛玻璃层，奶油底衬 + 真 Glass.clear
                    shape.fill(PodAddTheme.bg.opacity(0.72))
                    Color.clear.glassEffect(Glass.clear.tint(PodAddTheme.bg.opacity(0.45)), in: shape)
                } else {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(PodAddTheme.bg.opacity(0.72))
                }
            } else if #available(iOS 26.0, *) {
                // 465 lite 同走真清玻璃，tint 按原静态面浓度收淡（无阴影差异保留）
                Color.clear.glassEffect(Glass.clear.tint(lite ? PodAddTheme.glass.opacity(0.55) : PodAddTheme.glass), in: shape)
            } else if lite {
                shape.fill(PodAddTheme.glass.opacity(0.55))
            } else {
                shape.fill(.ultraThinMaterial).opacity(0.35)
                shape.fill(PodAddTheme.glass.opacity(0.6))
            }
        }
        .overlay {
            shape.stroke(LinearGradient(colors: [Color.white.opacity(0.95), Color.white.opacity(0.35),
                                                 PodAddTheme.acc.opacity(0.22)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.9)
        }
        .shadow(color: lite ? Color.clear : Color(red: 0.439, green: 0.322, blue: 0.204).opacity(0.16),
                radius: 14, y: 8)
    }
}

extension View {
    func podAddGlass(_ r: CGFloat, lite: Bool = false, frost: Bool = false) -> some View {
        background { PodAddGlassBG(shape: RoundedRectangle(cornerRadius: r, style: .continuous), lite: lite, frost: frost) }
    }
    func podAddGlassCapsule(lite: Bool = false) -> some View {
        background { PodAddGlassBG(shape: Capsule(), lite: lite) }
    }
    func podAddGlassCircle() -> some View { background { PodAddGlassBG(shape: Circle()) } }
}

/// 主按钮：参考图黑色胶囊
struct PodAddPrimaryStyle: ButtonStyle {
    var height: CGFloat = 44
    var enabled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: max(13, height * 0.30), weight: .semibold))
            .foregroundStyle(enabled ? Color.white : PodAddTheme.ink.opacity(0.45))
            .frame(maxWidth: .infinity)
            .frame(height: max(44, height))
            .background {
                Capsule().fill(enabled ? PodAddTheme.ink : PodAddTheme.ink.opacity(0.18))
                    .overlay { Capsule().stroke(Color.white.opacity(enabled ? 0.35 : 0.1), lineWidth: 0.6) }
                    .shadow(color: Color.black.opacity(enabled ? 0.22 : 0), radius: 10, y: 6)
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// 次按钮：奶油清玻璃胶囊深字
struct PodAddSecondaryStyle: ButtonStyle {
    var height: CGFloat = 44
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: max(13, height * 0.30), weight: .medium))
            .foregroundStyle(PodAddTheme.ink)
            .frame(maxWidth: .infinity)
            .frame(height: max(44, height))
            .background { PodAddGlassBG(shape: Capsule()) }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// 1.23.679 播客背景按用户 SwiftUI：麦克风图（562 资产，对应代码 podcast_bg）
/// 原比例 scaledToFill 铺满不拉伸（不要扩大不要变小），模糊 22（opaque 防边缘
/// 发白）、黑压暗 3% 几乎不压暗；图缺失兜底奶油渐变。共用组件一处改，全部
/// 播客页同步：通道整屏底/首页/订阅播客/源管理/添加/搜索/导入记录/OPML
/// （podPage）等。节目详情主页走 524 封面色引擎背景，不在此列（562 先例）；
/// 导入结果/播放列表 sheet 721 起同用此奶油底（regularMaterial 深底深字已弃）。
struct PodcastBackground: View {
    var image: UIImage? = BgImages467.podcast562
    var blur: CGFloat = 22
    var dim: Double = 0.03
    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [PodAddTheme.bg, PodAddTheme.bg2] as [Color],
                               startPoint: .top, endPoint: .bottom)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .blur(radius: blur, opaque: true)
                        .overlay(Color.black.opacity(dim))
                }
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension View {
    /// 679 固定播客背景，内容在上面滚动（用户代码 podcastBackground()）
    func podcastBackground() -> some View {
        background(PodcastBackground())
    }
}

/// 679 前各页共用名，保留调用点不改：即 PodcastBackground 默认值
/// （麦克风图模糊 22、压暗 3%）。
struct PodAddBackground: View {
    var body: some View { PodcastBackground() }
}

/// 680 播放页深色封面字色自适应：679 背景只压暗 8%，深色封面下深棕字
/// （ink/ink2）几乎看不见。按封面平均亮度叠奶油遮罩把有效底亮度抬到
/// 约 0.74：浅封面遮罩≈0 保持 679 原样，黑封面遮罩 0.77 深字仍可读；
/// 布局/字色/玻璃不动。亮度 24x24 采样按封面缓存，不逐帧重算。
@MainActor
enum PodCoverMask680 {
    private static var cache: [String: (ObjectIdentifier, Double)] = [:]

    static func opacity(cover: String?, image: UIImage) -> Double {
        let key: String = cover ?? ""
        let oid = ObjectIdentifier(image)
        if let hit = cache[key], hit.0 == oid { return hit.1 }
        let base: Double = luminance(image) * 0.92   // 已叠黑 8% 后的亮度
        let target: Double = 0.74
        let a: Double = base >= target ? 0 : min(0.80, (target - base) / (0.96 - base))
        if cache.count > 48 { cache.removeAll() }
        cache[key] = (oid, a)
        return a
    }

    private static func luminance(_ image: UIImage) -> Double {
        guard let cg = image.cgImage else { return 0.5 }
        let w: Int = 24, h: Int = 24
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0.5 }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var total: Double = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            total += (0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])) / 255
        }
        return total / Double(w * h)
    }
}

/// 1.23.679 播客播放页背景按用户代码 podcastPlayerBackground(cover:)：
/// 当前单集封面（无则节目封面）原比例铺满、模糊 60、黑压暗 8%；
/// 封面没加载到/没有封面时退回麦克风图模糊 22 压暗 3%，切集旧封面
/// 垫底到新封面到再交叉淡化，不闪奶油/黑。封面走 ArtworkManager
/// thumb 档（512px，模糊 60 足够，不另解大图）。
struct PodcastPlayerBackground679: View {
    var cover: String?
    @State private var loaded679: UIImage?
    @State private var loadedKey679: String?

    var body: some View {
        // 新封面已缓存直接用；还没到先垫旧集封面（task 失败会清掉退麦克风）
        let img: UIImage? = (loadedKey679 == cover ? loaded679 : nil)
            ?? ArtworkManager.cached(cover, .thumb)
            ?? ArtworkManager.cached(cover, .hero)
            ?? loaded679
        ZStack {
            PodcastBackground()
            if let img {
                GeometryReader { geo in
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .blur(radius: 60, opaque: true)
                        .overlay(Color.black.opacity(0.08))
                        // 680 深色封面奶油遮罩（亮度自适应，浅封面为 0）
                        .overlay(PodAddTheme.bg.opacity(
                            PodCoverMask680.opacity(cover: cover, image: img)))
                }
                .ignoresSafeArea()
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.5), value: loadedKey679)
        .animation(.easeInOut(duration: 0.5), value: cover)
        .allowsHitTesting(false).accessibilityHidden(true)
        .task(id: cover ?? "") {
            guard let c = cover, !c.isEmpty else {
                loaded679 = nil; loadedKey679 = nil; return
            }
            if loadedKey679 == c, loaded679 != nil { return }
            if let m = ArtworkManager.cached(c, .thumb) ?? ArtworkManager.cached(c, .hero) {
                loaded679 = m; loadedKey679 = c; return
            }
            let got = await ArtworkManager.shared.image(c, .thumb)
            guard !Task.isCancelled, cover == c else { return }
            // 拿不到封面清掉旧集封面，露出麦克风兜底，不冒充
            loaded679 = got; loadedKey679 = c
        }
    }
}

struct PodTrendItem: Identifiable, Hashable {
    var id: String
    var title: String
    var author: String
    var artwork: String?
    var genre: String?
    /// Apple 播客节目页链接，点订阅时交给原 recognize 解析 RSS
    var url: String
}

enum PodTrending {
    nonisolated static func load(limit: Int = 12) async throws -> [PodTrendItem] {
        let country: String = (Locale.current.region?.identifier ?? "CN").lowercased()
        let raw: String = "https://rss.applemarketingtools.com/api/v2/\(country)/podcasts/top/\(limit)/podcasts.json"
        guard let u = URL(string: raw) else { throw URLError(.badURL) }
        let (d, resp) = try await URLSession.shared.data(from: u)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        struct R: Decodable { var feed: F }
        struct F: Decodable { var results: [H] }
        struct H: Decodable {
            var id: String
            var name: String
            var artistName: String?
            var artworkUrl100: String?
            var genres: [G]?
            var url: String
        }
        struct G: Decodable { var name: String }
        let r = try JSONDecoder().decode(R.self, from: d)
        return r.feed.results.map { h in
            PodTrendItem(id: h.id, title: h.name, author: h.artistName ?? "",
                         artwork: h.artworkUrl100?.replacingOccurrences(of: "100x100", with: "600x600"),
                         genre: h.genres?.first?.name, url: h.url)
        }
    }
}

// MARK: - 添加流程

struct PodcastAddFlow: View {
    var rssOnly: Bool
    @ObservedObject private var store = PodcastStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var step: PodAddStep
    @State private var rssMode: Bool
    @State private var link = ""
    @State private var pasteNote933: String?
    @State private var searchQ = ""
    @State private var pushSearch = false
    @State private var found: PodcastShow?
    @State private var opts = PodOptions()
    @State private var addedId: UUID?
    @State private var task: Task<Void, Never>?
    @State private var showHelp = false
    @State private var result676: PodImportResult676?
    @State private var openShow676: UUID?
    @State private var trending: [PodTrendItem] = []
    @State private var trendLoading = false
    @State private var trendFailed = false
    @State private var showAllTrend = false
    @FocusState private var focused: Bool
    @FocusState private var searchFocused: Bool

    init(rssOnly: Bool) {
        self.rssOnly = rssOnly
        _step = State(initialValue: rssOnly ? .input : .choose)
        _rssMode = State(initialValue: rssOnly)
    }

    var body: some View {
        PodMeasure { m in
            ScrollView {
                stepView(m)
                    .frame(maxWidth: m.regular ? 640 : .infinity)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, m.f(20))
                    .padding(.top, m.f(10))
                    .padding(.bottom, 120)
            }
            .scrollDismissesKeyboard(.interactively)
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        }
        .background { PodAddBackground() }
        .foregroundStyle(PodAddTheme.ink)
        .tint(PodAddTheme.acc)
        .environment(\.colorScheme, .light)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PodAddTheme.ink)
                        .frame(width: 39, height: 39)
                        .podAddGlassCircle()
                }
                .buttonStyle(PodPressStyle())
                .hit44(3)
                .accessibilityLabel("返回")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showHelp = true } label: {
                    Image(systemName: "questionmark").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PodAddTheme.ink)
                        .frame(width: 39, height: 39)
                        .podAddGlassCircle()
                }
                .buttonStyle(PodPressStyle())
                .hit44(3)
                .accessibilityLabel("如何获取链接")
            }
        }
        .sheet(isPresented: $showHelp) { PodLinkHelpSheet() }   // 档位只在 PodLinkHelpSheet 内 .fit 一处（原外层 .fixed 与内层 .fit 双档冲突）
        .sheet(item: $result676) { r in
            PodcastImportResult676View(result: r,
                onPlay: { result676 = nil; startListening() },
                onOpen: { id in result676 = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { openShow676 = id } },
                onEditLink: { result676 = nil; go(.input) },
                onRetry: { _ in result676 = nil; recognize() })
        }
        .navigationDestination(item: $openShow676) { id in MusicRouteView(route: .podcast(id)) }
        .navigationDestination(isPresented: $pushSearch) {
            PodcastSearchPage(initial: searchQ.trimmed)
        }
        .podToastHost()   // 939 添加流程内 toast 可见
        .task { await loadTrending() }
        .onDisappear { task?.cancel() }
    }

    private var title: String {
        switch step {
        case .result: return "识别结果"
        case .preview: return "导入预览"
        default: return ""
        }
    }

    @ViewBuilder private func stepView(_ m: PodMetrics) -> some View {
        switch step {
        case .choose, .input: landingView(m)
        case .recognizing: PodRecognizing(m: m)
        case .result: resultView(m)
        case .preview: previewView(m)
        }
    }

    private func go(_ s: PodAddStep) {
        withAnimation(.easeInOut(duration: 0.25)) { step = s }
    }

    private func back() {
        switch step {
        case .choose, .input: dismiss()
        case .recognizing: task?.cancel(); go(.input)
        case .result: go(.input)
        case .preview: go(.result)
        }
    }

    // MARK: 落地页（参考图）：大标题 + RSS 卡 + 搜索 + 热门推荐，原选择方式三入口并进这一页

    private func landingView(_ m: PodMetrics) -> some View {
        VStack(alignment: .leading, spacing: m.f(16)) {
            landingHeader(m)
            rssSection(m)
            if !rssOnly {   // 939 RSS 入口只留 RSS，不混搜索/热门
                searchCapsule(m)
                entryRow(m)
                trendingSection(m)
            }
            Text("✦  已为你精选 · 发现更多好声音  ✦")
                .font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink3)
                .frame(maxWidth: .infinity)
                .padding(.top, m.f(6))
        }
    }

    private func landingHeader(_ m: PodMetrics) -> some View {
        VStack(alignment: .leading, spacing: m.f(8)) {
            HStack(spacing: 10) {
                Text("ADD PODCAST").font(.system(size: m.f(11), weight: .semibold)).tracking(2.5)
                    .foregroundStyle(PodAddTheme.ink2)
                Rectangle().fill(PodAddTheme.line).frame(width: m.f(44), height: 1)
            }
            Text("添加播客")
                .font(.system(size: m.f(42), weight: .bold, design: .serif))
                .lineLimit(1).minimumScaleFactor(0.7)
            HStack(spacing: 6) {
                Text("✦").font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.acc)
                Text("Subscribe to more voices.")
                    .font(.system(size: m.f(12), design: .serif).italic())
                    .foregroundStyle(PodAddTheme.ink2)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Text("粘贴 RSS 或 Apple Podcasts 链接，\n或搜索你喜欢的节目，让声音，自然抵达。")
                .font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2).lineSpacing(3)
        }
    }

    private func rssSection(_ m: PodMetrics) -> some View {
        let kind: PodcastLinkKind = PodcastStore.classify(link)
        let existing: PodcastShow? = store.existing(forLink: link)
        return VStack(alignment: .leading, spacing: m.f(10)) {
            HStack(spacing: 6) {
                Image(systemName: "dot.radiowaves.up.forward")
                    .font(.system(size: m.f(12), weight: .bold)).foregroundStyle(.white)
                    .frame(width: m.f(20), height: m.f(20))
                    .background(Circle().fill(PodAddTheme.acc))
                Text("RSS / Apple Podcasts 链接订阅").font(.system(size: m.f(13), weight: .semibold))
                Spacer()
                Text("RSS / ATOM / APPLE").font(.system(size: m.f(10), weight: .medium)).foregroundStyle(PodAddTheme.ink2)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .podAddGlassCapsule(lite: true)
            }
            rssCard(m, kind: kind, existing: existing)
            if kind != .empty {
                HStack(spacing: 8) {
                    Text("识别为").font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink2)
                    PodAddBadge(text: kind.label, dot: kind.ok ? PodAddTheme.good : PodAddTheme.bad)
                    Spacer()
                }
            }
            if let ex = existing { PodDupeNotice(show: ex, m: m) }
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle").font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink2)
                Text("支持 RSS / Atom / Apple Podcasts，自动获取封面与更新")
                    .font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink2)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Button { showHelp = true } label: {
                    Text("如何获取链接 →").font(.system(size: m.f(11), weight: .medium))
                        .foregroundStyle(PodAddTheme.ink).frame(minHeight: 32)
                }
                .buttonStyle(.plain)
                .hit44(6)   // 663 手动添加文字钮 32 触控扩至 44
            }
        }
    }

    private func rssCard(_ m: PodMetrics, kind: PodcastLinkKind, existing: PodcastShow?) -> some View {
        HStack(spacing: m.f(10)) {
            Image(systemName: "dot.radiowaves.up.forward")
                .font(.system(size: m.f(19), weight: .semibold)).foregroundStyle(PodAddTheme.acc)
                .frame(width: m.f(42), height: m.f(42))
                .podAddGlassCircle()
            VStack(alignment: .leading, spacing: 2) {
                TextField(rssMode ? "粘贴 RSS 链接" : "粘贴 RSS / Apple 链接", text: $link).tint(.textSelection833)
                    .focused($focused)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(recognize)
                    .font(.system(size: m.f(14), weight: .medium))
                    .foregroundStyle(PodAddTheme.ink)
                    .onChange(of: link) { _, _ in pasteNote933 = nil }
                Text(pasteNote933 ?? (link.isEmpty ? "https://feeds.example.com/podcast.xml" : kind.label))
                    .font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink3)
                    .lineLimit(1).truncationMode(.middle)
            }
            if !link.isEmpty {
                Button { link = ""; pasteNote933 = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                        .frame(width: 32, height: 44)
                }
                .buttonStyle(.plain).foregroundStyle(PodAddTheme.ink2)
                .hit44(6)
                .accessibilityLabel("清除")
            }
            if link.isEmpty {
            Button {
                // 933 剪贴板空明说，不静默
                if let s = UIPasteboard.general.string, !s.trimmed.isEmpty { link = s.trimmed; pasteNote933 = nil }
                else { pasteNote933 = "剪贴板是空的，先复制 RSS / Apple 链接再粘贴" }
            } label: {
                Label("粘贴", systemImage: "doc.on.clipboard")
                    .font(.system(size: m.f(13), weight: .medium))
                    .padding(.horizontal, m.f(12)).frame(minHeight: 37)
                    .podAddGlassCapsule()
            }
            .buttonStyle(PodPressStyle())
            .hit44(4)
            .foregroundStyle(PodAddTheme.ink)
            }
            Button(action: recognize) {
                Label("识别添加", systemImage: "plus.circle")
                    .font(.system(size: m.f(13), weight: .semibold))
                    .foregroundStyle(kind == .empty || existing != nil ? PodAddTheme.ink.opacity(0.45) : .white)
                    .padding(.horizontal, m.f(14)).frame(minHeight: 37)
                    .background(Capsule().fill(kind == .empty || existing != nil
                                               ? PodAddTheme.ink.opacity(0.18) : PodAddTheme.ink))
            }
            .buttonStyle(PodPressStyle())
            .hit44(4)
            .disabled(kind == .empty || existing != nil)   // 939 已订阅真禁用
        }
        .padding(.horizontal, m.f(12)).padding(.vertical, m.f(10))
        .podAddGlass(m.f(26))
    }

    /// 原选择方式的其余入口：OPML 导入 / 导入记录（定版图搜索胶囊下两张玻璃卡）
    private func entryRow(_ m: PodMetrics) -> some View {
        HStack(spacing: m.f(12)) {
            entryCard(m, icon: "square.and.arrow.down", title: "导入 OPML", sub: "从文件导入订阅列表", page: .opml)
            entryCard(m, icon: "clock.arrow.circlepath", title: "导入记录", sub: "查看以前添加的节目", page: .history)
        }
    }

    private func entryCard(_ m: PodMetrics, icon: String, title: String, sub: String, page: PodcastPage) -> some View {
        NavigationLink(value: MusicRoute.podcastPage(page)) {
            HStack(spacing: m.f(10)) {
                Image(systemName: icon)
                    .font(.system(size: m.f(16), weight: .medium)).foregroundStyle(PodAddTheme.ink2)
                    .frame(width: m.f(40), height: m.f(40))
                    .podAddGlassCircle()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: m.f(13), weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(sub).font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink2)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 2)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PodAddTheme.ink3)
            }
            .foregroundStyle(PodAddTheme.ink)
            .padding(.horizontal, m.f(12)).padding(.vertical, m.f(10))
            .frame(maxWidth: .infinity, alignment: .leading)
            .podAddGlass(m.f(18), lite: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(PodPressStyle())
    }

    private func searchCapsule(_ m: PodMetrics) -> some View {
        HStack(spacing: m.f(10)) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(PodAddTheme.ink2)
                TextField("搜索播客名称或关键词…", text: $searchQ).tint(.textSelection833)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit { if !searchQ.trimmed.isEmpty { pushSearch = true } }
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.system(size: m.f(14)))
                    .foregroundStyle(PodAddTheme.ink)
                if !searchQ.isEmpty {
                    Button { searchQ = "" } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                            .frame(width: 32, height: 44)
                    }
                    .buttonStyle(.plain).foregroundStyle(PodAddTheme.ink2)
                    .hit44(6)
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.leading, m.f(16)).padding(.trailing, 4)
            .frame(minHeight: max(44, m.f(50)))
            .podAddGlassCapsule()
            Button { if !searchQ.trimmed.isEmpty { pushSearch = true } } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: m.f(16), weight: .medium)).foregroundStyle(PodAddTheme.ink)
                    .frame(width: max(42, m.f(50)), height: max(42, m.f(50)))
                    .podAddGlassCircle()
            }
            .buttonStyle(PodPressStyle())
            .hit44(1)
            .accessibilityLabel("搜索播客目录")
        }
        .padding(.top, m.f(4))
    }

    // MARK: 热门推荐

    private func trendingSection(_ m: PodMetrics) -> some View {
        VStack(alignment: .leading, spacing: m.f(12)) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("TRENDING").font(.system(size: m.f(10), weight: .semibold)).tracking(2.5)
                        .foregroundStyle(PodAddTheme.ink3)
                        .padding(.leading, m.f(52))
                    HStack(spacing: 6) {
                        Text("热门播客推荐")
                            .font(.system(size: m.f(20), weight: .bold, design: .serif))
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Circle().fill(PodAddTheme.acc).frame(width: 6, height: 6)
                    }
                }
                Spacer()
                if trending.count > 6 {
                    Button { withAnimation(.easeInOut(duration: 0.25)) { showAllTrend.toggle() } } label: {
                        Text(showAllTrend ? "收起 ‹" : "查看全部 ›")
                            .font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink2)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.plain)
                    .hit44(4)   // 663 查看全部文字钮 36 触控扩至 44
                }
            }
            if trendLoading && trending.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small).tint(PodAddTheme.acc)
                    Text("正在加载 Apple 播客热门榜…")
                        .font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink2)
                }
                .frame(maxWidth: .infinity, minHeight: 56)
            } else if trending.isEmpty {
                trendFallback(m)
            } else {
                trendGrid(m)
            }
        }
        .padding(.top, m.f(8))
    }

    private func trendGrid(_ m: PodMetrics) -> some View {
        let items: [PodTrendItem] = showAllTrend ? trending : Array(trending.prefix(6))
        let cols: [GridItem] = [GridItem(.flexible(), spacing: m.f(14), alignment: .top),
                                GridItem(.flexible(), spacing: m.f(14), alignment: .top)]
        return LazyVGrid(columns: cols, alignment: .leading, spacing: m.f(18)) {
            ForEach(items) { item in trendCard(item, m) }
        }
    }

    private func trendCard(_ item: PodTrendItem, _ m: PodMetrics) -> some View {
        let existing: PodcastShow? = existingShow(forTrend: item)
        return VStack(alignment: .leading, spacing: m.f(7)) {
            Button {
                if let existing { openShow676 = existing.id } else { subscribeTrend(item) }
            } label: {
                VStack(alignment: .leading, spacing: m.f(7)) {
                    trendCover(item, m)
                    Text(item.title)
                        .font(.system(size: m.f(13), weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .multilineTextAlignment(.leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PodPressStyle())
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.author.isEmpty ? "Apple 播客热门" : item.author)
                        .font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink2)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    HStack(spacing: 4) {
                        Circle().fill(PodAddTheme.acc).frame(width: 5, height: 5)
                        Text(item.genre.map { PodcastGenre.zh($0) } ?? "播客")
                            .font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 2)
                trendAction(item, existing: existing, m: m)
            }
        }
    }

    /// 封面盖一层透明清玻璃：玻璃底比封面大一圈在内容之下，高光边 + 斜反光带在上不折射封面
    private func trendCover(_ item: PodTrendItem, _ m: PodMetrics) -> some View {
        Color.clear
            .aspectRatio(1.55, contentMode: .fit)
            .overlay { MusicCoverFill(cover: item.artwork) }
            .clipShape(RoundedRectangle(cornerRadius: m.f(14), style: .continuous))
            .padding(m.f(5))
            .background { PodAddGlassBG(shape: RoundedRectangle(cornerRadius: m.f(18), style: .continuous), lite: true) }
            .overlay {
                RoundedRectangle(cornerRadius: m.f(18), style: .continuous)
                    .stroke(LinearGradient(colors: [Color.white.opacity(0.95), Color.white.opacity(0.25),
                                                    PodAddTheme.acc.opacity(0.20)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .overlay {
                LinearGradient(colors: [Color.white.opacity(0.34), Color.white.opacity(0.05), Color.clear],
                               startPoint: .topLeading, endPoint: UnitPoint(x: 0.75, y: 0.8))
                    .clipShape(RoundedRectangle(cornerRadius: m.f(18), style: .continuous))
                    .allowsHitTesting(false)
            }
    }

    @ViewBuilder private func trendAction(_ item: PodTrendItem, existing: PodcastShow?, m: PodMetrics) -> some View {
        if let ex = existing {
            NavigationLink(value: MusicRoute.podcast(ex.id)) {
                Label(ex.onShelf ? "已订阅" : "已隐藏", systemImage: "checkmark")
                    .font(.system(size: m.f(11), weight: .medium)).foregroundStyle(PodAddTheme.ink2)
                    .padding(.horizontal, m.f(10)).frame(minHeight: 32)
                    .podAddGlassCapsule(lite: true)
            }
            .buttonStyle(PodPressStyle())
            .hit44(6)
        } else {
            Button { subscribeTrend(item) } label: {
                Label("订阅", systemImage: "plus")
                    .font(.system(size: m.f(11), weight: .semibold)).foregroundStyle(PodAddTheme.ink)
                    .padding(.horizontal, m.f(11)).frame(minHeight: 32)
                    .podAddGlassCapsule()
            }
            .buttonStyle(PodPressStyle())
            .hit44(6)
        }
    }

    /// 榜单拿不到：真实分类搜索入口（进原搜索页搜 Apple 目录），不冒充热门节目
    private func trendFallback(_ m: PodMetrics) -> some View {
        VStack(alignment: .leading, spacing: m.f(10)) {
            Text(trendFailed ? "热门榜单暂时加载不到，可以按分类去 Apple 播客目录找：" : "按分类去 Apple 播客目录找：")
                .font(.system(size: m.f(12))).foregroundStyle(PodAddTheme.ink2)
            PodFlow(spacing: 8) {
                ForEach(["生活", "科技", "文化", "商业", "故事", "新闻"], id: \.self) { c in
                    NavigationLink(value: MusicRoute.podcastPage(.search(c))) {
                        Text(c).font(.system(size: m.f(12), weight: .medium)).foregroundStyle(PodAddTheme.ink)
                            .padding(.horizontal, m.f(14)).frame(minHeight: 33)
                            .podAddGlassCapsule(lite: true)
                    }
                    .buttonStyle(PodPressStyle())
                    .hit44(5)
                }
            }
            Button { Task { await loadTrending(force: true) } } label: {
                Label("重试加载热门榜", systemImage: "arrow.clockwise")
                    .font(.system(size: m.f(12), weight: .medium)).foregroundStyle(PodAddTheme.acc)
                    .frame(minHeight: 36)
            }
            .buttonStyle(.plain)
            .hit44(4)   // 663 重试文字钮 36 触控扩至 44
        }
        .padding(m.f(14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .podAddGlass(m.f(20), lite: true)
    }

    private func loadTrending(force: Bool = false) async {
        if trendLoading || (!force && !trending.isEmpty) { return }
        trendLoading = true
        do {
            let items: [PodTrendItem] = try await PodTrending.load()
            trending = items
            trendFailed = items.isEmpty
        } catch {
            trendFailed = true
        }
        trendLoading = false
    }

    private func existingShow(forTrend item: PodTrendItem) -> PodcastShow? {
        // 939 按 Apple id 判重，同名不同节目不误报
        if let s = store.shows.first(where: { $0.appleId == item.id }) { return s }
        return store.existing(forLink: item.url)
    }

    private func subscribeTrend(_ item: PodTrendItem) {
        rssMode = false
        link = item.url
        recognize()
    }

    private func recognize() {
        let raw: String = link.trimmed
        guard !raw.isEmpty else { return }
        focused = false
        searchFocused = false
        if let ex = store.existing(forLink: raw) { go(.input); result676 = .init(kind: .duplicate(showId: ex.id, title: ex.title, artwork: ex.artwork)); return }
        go(.recognizing)
        task?.cancel()
        task = Task {
            do {
                let s: PodcastShow = try await PodcastStore.recognize(raw)
                guard !Task.isCancelled, step == .recognizing else { return }
                if let exId = store.subscribed(s.feed), let ex = store.show(exId) { go(.input); result676 = .init(kind: .duplicate(showId: ex.id, title: ex.title, artwork: ex.artwork)); return }
                found = s
                opts = PodOptions(show: s)
                go(.result)
            } catch {
                guard !Task.isCancelled, step == .recognizing else { return }
                go(.input); let e676 = PodcastStore.mapError(error); result676 = .init(kind: .failure(url: raw, hint: hint676(e676)))
            }
        }
    }

    // MARK: 识别结果

    @ViewBuilder private func resultView(_ m: PodMetrics) -> some View {
        if found == nil {
            VStack(spacing: 14) {
                Text("识别结果已失效").font(.system(size: m.f(16), weight: .semibold))
                Button { go(.input) } label: { Text("返回重新识别") }
                    .buttonStyle(PodAddPrimaryStyle(height: m.f(52))).frame(maxWidth: 280)
            }
            .frame(maxWidth: .infinity).padding(.top, 80)
        } else if let s = found {
            VStack(spacing: m.f(12)) {
                podAddCover(s, size: min(m.f(230), 280), m: m)
                Text(s.title).font(.system(size: m.f(22), weight: .bold, design: .serif))
                    .multilineTextAlignment(.center).padding(.top, m.f(8))
                    .lineLimit(3).minimumScaleFactor(0.8)
                if !s.author.isEmpty {
                    Text("主理人：" + s.author).font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2)
                        .multilineTextAlignment(.center).lineLimit(2)
                }
                HStack(spacing: 8) {
                    PodAddBadge(text: s.viaLabel)
                    if let g = s.genre { PodAddBadge(text: PodcastGenre.zh(g), dot: nil, outline: true) }
                }
                PodStats(show: s, m: m).padding(.vertical, m.f(6))
                PodSummaryCard(text: s.summary ?? "这个节目没有填写简介。", m: m)
                Button { go(.preview) } label: { Text("确认添加") }
                    .buttonStyle(PodAddPrimaryStyle(height: m.f(52)))
                    .padding(.top, m.f(10))
            }
        }
    }

    /// 大封面盖玻璃框：玻璃底在封面之下大一圈，高光边在上
    private func podAddCover(_ s: PodcastShow, size: CGFloat, m: PodMetrics) -> some View {
        MusicCover(cover: s.artwork, size: size, corner: m.f(20), gen: (s.title, s.author))
            .padding(m.f(7))
            .background { PodAddGlassBG(shape: RoundedRectangle(cornerRadius: m.f(26), style: .continuous)) }
            .overlay {
                RoundedRectangle(cornerRadius: m.f(26), style: .continuous)
                    .stroke(LinearGradient(colors: [Color.white.opacity(0.95), Color.white.opacity(0.3),
                                                    PodAddTheme.acc.opacity(0.22)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    // MARK: 导入预览（设置选项 / 分类 / 备注 / 收藏）

    @ViewBuilder private func previewView(_ m: PodMetrics) -> some View {
        if found == nil {
            VStack(spacing: 14) {
                Text("识别结果已失效").font(.system(size: m.f(16), weight: .semibold))
                Button { go(.input) } label: { Text("返回重新识别") }
                    .buttonStyle(PodAddPrimaryStyle(height: m.f(52))).frame(maxWidth: 280)
            }
            .frame(maxWidth: .infinity).padding(.top, 80)
        } else if let s = found {
            VStack(alignment: .leading, spacing: m.f(16)) {
                HStack(alignment: .center, spacing: m.f(14)) {
                    podAddCover(s, size: m.f(104), m: m)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(s.title).font(.system(size: m.f(19), weight: .bold, design: .serif))
                            .lineLimit(2).minimumScaleFactor(0.8)
                        if !s.author.isEmpty {
                            Text("主理人：" + s.author).font(.system(size: m.f(12)))
                                .foregroundStyle(PodAddTheme.ink2).lineLimit(1)
                        }
                        Text("已更新：" + PodText.ago(s.latestDate)).font(.system(size: m.f(12)))
                            .foregroundStyle(PodAddTheme.ink2)
                    }
                    Spacer(minLength: 0)
                }
                PodFactsCard(show: s, m: m)
                PodOptionsForm(opts: $opts, m: m, cream: true)
                Button(action: doAdd) { Text("添加到我的播客") }
                    .buttonStyle(PodAddPrimaryStyle(height: m.f(52)))
                    .padding(.top, m.f(4))
            }
        }
    }

    @State private var adding939 = false
    private func doAdd() {
        guard var s = found, !adding939 else { return }
        adding939 = true
        defer { adding939 = false }
        opts.apply(to: &s)
        let via: String = s.viaLabel
        let added939 = store.add939(s, via: via, link: s.link ?? PodcastStore.normalized(link))
        addedId = added939.id
        go(.input)
        if added939.isNew {
            if !opts.onShelf && opts.fav {
                MusicToast851.shared.show("已添加但已隐藏，收藏页也看不到；可在订阅源管理恢复显示", seconds: 5)
            }
            result676 = .init(kind: .success(showId: added939.id, title: s.title, artwork: s.artwork, info: "\(s.episodes.count) 期 · \(PodcastStore.cadence(s))"))
        } else {
            // 939 重复不假成功；把本次选项 apply 到已有节目
            let o = opts
            store.update(added939.id) { o.apply(to: &$0) }
            result676 = .init(kind: .duplicate(showId: added939.id, title: s.title, artwork: s.artwork))
        }
    }

    private func hint676(_ e: PodcastAddError) -> String {
        switch e {
        case .unsupported(let n): return "暂不支持 \(n)，可以改用节目的 RSS 地址添加"
        case .network: return "网络错误，请检查网络后重试"
        case .unrecognized: return "链接无法识别，请检查链接是否正确"
        }
    }

    private func startListening() {
        guard let id = addedId, let s = store.show(id) else { return }
        let ts: [MusicTrack] = store.tracks(s)
        guard !ts.isEmpty else { PodToast.shared.show("还没有单集，刷新后再听"); return }
        MusicPlayer.shared.play(ts, start: 0)
        dismiss()
    }

}

// MARK: - 小部件（奶油版，只给添加页）

struct PodAddBadge: View {
    var text: String
    var dot: Color? = PodAddTheme.good
    var outline = false
    var body: some View {
        HStack(spacing: 5) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            Text(text).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(outline ? PodAddTheme.acc : PodAddTheme.ink)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background {
            if outline {
                Capsule().stroke(PodAddTheme.acc.opacity(0.7), lineWidth: 1)
            } else {
                PodAddGlassBG(shape: Capsule(), lite: true)
            }
        }
    }
}

/// 输入时就发现已在书架
struct PodDupeNotice: View {
    var show: PodcastShow
    var m: PodMetrics
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(PodAddTheme.acc)
            Text(show.onShelf ? "「\(show.title)」已在你的书架中" : "「\(show.title)」已订阅但已隐藏")
                .font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink).lineLimit(2)
            Spacer(minLength: 8)
            if !show.onShelf {
                Button {
                    PodcastStore.shared.unhide939(show.id)
                    PodToast.shared.show("已恢复显示")
                } label: {
                    Text("恢复显示").font(.system(size: m.f(13), weight: .bold))
                        .foregroundStyle(PodAddTheme.acc).frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            NavigationLink(value: MusicRoute.podcast(show.id)) {
                Text("打开").font(.system(size: m.f(13), weight: .bold))
                    .foregroundStyle(PodAddTheme.acc).frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, m.f(16)).padding(.vertical, 4)
        .background {
            RoundedRectangle(cornerRadius: m.f(20), style: .continuous).fill(PodAddTheme.acc.opacity(0.10))
                .overlay { RoundedRectangle(cornerRadius: m.f(20), style: .continuous)
                    .stroke(PodAddTheme.acc.opacity(0.55), lineWidth: 1) }
        }
    }
}

struct PodRecognizing: View {
    var m: PodMetrics
    @State private var spin = false
    var body: some View {
        VStack(spacing: m.f(12)) {
            ZStack {
                Circle().stroke(PodAddTheme.acc.opacity(0.30), lineWidth: 1.5)
                Circle().trim(from: 0, to: 0.22)
                    .stroke(PodAddTheme.acc, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(spin ? 360 : 0))
                Image(systemName: "waveform").font(.system(size: m.f(34), weight: .medium))
                    .foregroundStyle(PodAddTheme.acc)
            }
            .frame(width: m.f(160), height: m.f(160))
            .padding(.top, m.f(104))
            Text("正在识别链接…").font(.system(size: m.f(22), weight: .bold, design: .serif)).padding(.top, m.f(22))
            Text("请稍候片刻").font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2)
        }
        .frame(maxWidth: .infinity)
        .onAppear { withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { spin = true } }
    }
}

struct PodStats: View {
    var show: PodcastShow
    var m: PodMetrics
    var body: some View {
        HStack(spacing: 0) {
            stat("\(show.episodes.count)", "节目数")
            Rectangle().fill(PodAddTheme.line).frame(width: 1, height: m.f(40))
            stat(PodcastStore.avgMinutes(show).map { "\($0) 分" } ?? "—", "单集时长")
            Rectangle().fill(PodAddTheme.line).frame(width: 1, height: m.f(40))
            stat(PodText.ago(show.latestDate), "更新")
        }
    }
    private func stat(_ v: String, _ k: String) -> some View {
        VStack(spacing: 5) {
            Text(v).font(.system(size: m.f(19), weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(k).font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink2)
        }
        .frame(maxWidth: .infinity)
    }
}

struct PodSummaryCard: View {
    var text: String
    var m: PodMetrics
    @State private var open = true
    var body: some View {
        VStack(alignment: .leading, spacing: m.f(10)) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                HStack {
                    Text("播客简介").font(.system(size: m.f(15), weight: .bold))
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").foregroundStyle(PodAddTheme.ink2)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                Text(text).font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2)
                    .lineSpacing(4).lineLimit(8)
            }
        }
        .padding(.horizontal, m.f(18)).padding(.vertical, m.f(8))
        .padding(.bottom, open ? m.f(8) : 0)
        .podAddGlass(m.f(22))
    }
}

/// 共 N 集 / 单集时长 / 更新频率
struct PodFactsCard: View {
    var show: PodcastShow
    var m: PodMetrics
    var body: some View {
        VStack(spacing: 0) {
            row("line.3.horizontal", "共 \(show.episodes.count) 集")
            Rectangle().fill(PodAddTheme.line).frame(height: 0.6)
            row("clock", PodcastStore.avgMinutes(show).map { "单集时长约 \($0) 分钟" } ?? "单集时长未知")
            Rectangle().fill(PodAddTheme.line).frame(height: 0.6)
            row("calendar", "更新频率：" + PodcastStore.cadence(show))
        }
        .padding(.horizontal, m.f(18))
        .podAddGlass(m.f(22))
    }
    private func row(_ icon: String, _ t: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(PodAddTheme.acc).frame(width: 20)
            Text(t).font(.system(size: m.f(13)))
            Spacer()
        }
        .frame(minHeight: max(44, m.f(50)))
    }
}

/// 设置选项 / 分类 / 备注（导入预览和编辑共用；cream = 添加页奶油版，节目页编辑保持深色版）
struct PodOptionsForm: View {
    @Binding var opts: PodOptions
    var m: PodMetrics
    var cream = false
    @ObservedObject private var store = PodcastStore.shared
    @State private var customOpen = false
    @State private var customText = ""
    @State private var extra: [String] = []

    private var ink: Color { cream ? PodAddTheme.ink : PodTheme.ink }
    private var ink2: Color { cream ? PodAddTheme.ink2 : PodTheme.ink2 }
    private var acc: Color { cream ? PodAddTheme.acc : PodTheme.acc }
    private var line: Color { cream ? PodAddTheme.line : PodTheme.line }
    private var head: CGFloat { cream ? m.f(16) : m.f(20) }

    var body: some View {
        VStack(alignment: .leading, spacing: m.f(12)) {
            Text("设置选项").font(.system(size: head, weight: .bold)).foregroundStyle(ink)
            settings
            Text("分类").font(.system(size: head, weight: .bold)).foregroundStyle(ink).padding(.top, m.f(6))
            PodFlow(spacing: 8) {
                ForEach(categoryChoices, id: \.self) { c in
                    Button { opts.category = opts.category == c ? "" : c } label: {
                        PodChip(title: c, on: opts.category == c, height: cream ? m.f(40) : m.f(50), cream: cream)
                    }
                    .buttonStyle(PodPressStyle())
                }
                Button { customText = ""; customOpen = true } label: {
                    PodChip(title: "＋ 自定义", dashed: true, height: cream ? m.f(40) : m.f(50), cream: cream)
                }
                .buttonStyle(PodPressStyle())
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("备注").font(.system(size: head, weight: .bold)).foregroundStyle(ink)
                Text("（可选）").font(.system(size: m.f(12))).foregroundStyle(ink2)
            }
            .padding(.top, m.f(6))
            noteEditor
        }
        .alert("自定义分类", isPresented: $customOpen) {
            TextField("分类名", text: $customText).tint(.textSelection833)
            Button("好") {
                let t: String = customText.trimmed
                if !t.isEmpty {
                    if let exist = (extra + categoryChoices).first(where: { $0.lowercased() == t.lowercased() }) {
                        opts.category = exist
                    } else {
                        extra.append(t); opts.category = t
                    }
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var settings: some View {
        VStack(spacing: 0) {
            toggleRow("添加到我的播客", "出现在首页书架", isOn: $opts.onShelf)
            Rectangle().fill(line).frame(height: 0.6)
            toggleRow("自动更新", "有新节目时自动为你更新", isOn: $opts.auto)
            Rectangle().fill(line).frame(height: 0.6)
            Button { opts.fav.toggle() } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("收藏").font(.system(size: cream ? m.f(14) : m.f(18))).foregroundStyle(ink)
                        Text("收藏后出现在书架「收藏」里")
                            .font(.system(size: cream ? m.f(11) : m.f(14))).foregroundStyle(ink2)
                    }
                    Spacer()
                    Image(systemName: opts.fav ? "star.fill" : "star")
                        .font(.system(size: cream ? m.f(18) : m.f(22)))
                        .foregroundStyle(opts.fav ? acc : ink)
                }
                .padding(.vertical, m.f(12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(opts.fav ? .isSelected : [])
        }
        .padding(.horizontal, m.f(18))
        .background {
            if cream {
                PodAddGlassBG(shape: RoundedRectangle(cornerRadius: m.f(22), style: .continuous))
            } else {
                PodGlassBG(shape: RoundedRectangle(cornerRadius: m.f(26), style: .continuous))
            }
        }
    }

    private func toggleRow(_ t: String, _ sub: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(t).font(.system(size: cream ? m.f(14) : m.f(18))).foregroundStyle(ink)
                Text(sub).font(.system(size: cream ? m.f(11) : m.f(14))).foregroundStyle(ink2)
            }
        }
        .tint(acc)
        .padding(.vertical, m.f(12))
    }

    private var categoryChoices: [String] {
        var out: [String] = PodcastGenre.presets
        for s in store.shows { if let c = s.category, !c.isEmpty, !out.contains(c) { out.append(c) } }
        for c in extra where !out.contains(c) { out.append(c) }
        if !opts.category.isEmpty, !out.contains(opts.category) { out.insert(opts.category, at: 0) }
        return out
    }

    private var noteEditor: some View {
        ZStack(alignment: .topLeading) {
            if opts.note.isEmpty {
                Text("添加一些备注…")
                    .font(.system(size: cream ? m.f(13) : m.f(17)))
                    .foregroundStyle(cream ? PodAddTheme.ink3 : PodTheme.ink3)
                    .padding(.horizontal, 5).padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $opts.note).tint(.textSelection833)
                .font(.system(size: cream ? m.f(13) : m.f(17)))
                .foregroundStyle(ink)
                .scrollContentBackground(.hidden)
        }
        .frame(minHeight: cream ? m.f(84) : m.f(110))
        .padding(m.f(12))
        .background {
            if cream {
                PodAddGlassBG(shape: RoundedRectangle(cornerRadius: m.f(20), style: .continuous), lite: true)
            } else {
                RoundedRectangle(cornerRadius: m.f(24), style: .continuous).fill(Color.black.opacity(0.3))
                    .overlay { RoundedRectangle(cornerRadius: m.f(24), style: .continuous)
                        .stroke(PodTheme.ring, lineWidth: 0.8) }
            }
        }
    }
}

/// 如何获取链接（奶油版）
struct PodLinkHelpSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let items: [(String, String)] = [
        ("Apple Podcasts", "打开节目页，点右上角「···」→「拷贝链接」。"),
        ("RSS 地址", "在节目官网或主播简介里找「RSS」，复制以 .xml 或 /feed 结尾的地址；也可以直接贴节目官网，页面里带 RSS 链接的能自动找到。"),
        ("小宇宙", "小宇宙不提供公开 RSS，暂时不能直接导入；可以在节目官网或主播简介里找 RSS 地址。"),
        ("Spotify", "Spotify 独家节目没有公开 RSS；非独家节目可以在 Apple 播客或节目官网找到 RSS。"),
    ]
    var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Text("如何获取链接？")
                    .font(.system(size: 20, weight: .bold, design: .serif))
                    .padding(.top, 24).padding(.bottom, 8)
                ForEach(items.indices, id: \.self) { i in
                    let it: (String, String) = items[i]
                    VStack(alignment: .leading, spacing: 5) {
                        Text(it.0).font(.system(size: 14, weight: .semibold)).foregroundStyle(PodAddTheme.acc)
                        Text(it.1).font(.system(size: 12)).foregroundStyle(PodAddTheme.ink2).lineSpacing(3)
                    }
                    .padding(.vertical, 10)
                    Rectangle().fill(PodAddTheme.line).frame(height: 0.6)
                }
                Button { dismiss() } label: { Text("知道了") }
                    .buttonStyle(PodAddPrimaryStyle(height: 46))
                    .padding(.top, 18)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        .foregroundStyle(PodAddTheme.ink)
        .sheetSize623(.fit)   // 662 四条短说明贴内容高
        .presentationDragIndicator(.visible)
        .presentationBackground { PodAddBackground() }
        .environment(\.colorScheme, .light)
    }
}
