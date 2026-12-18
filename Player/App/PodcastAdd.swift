import SwiftUI

// MARK: - 1.23.376 添加播客照参考图改版：奶油白杂志风落地页（大标题 / RSS 玻璃输入卡 / 搜索胶囊 /
// 热门播客推荐 2 列卡）+ 原多步流程（识别 → 结果 → 导入预览设置选项 → 成功；已添加过 / 失败三页）。
// 功能不变：RSS / Apple Podcasts 链接识别、重复提醒、OPML 导入、导入记录、搜索书架与 Apple 目录、
// 分类 / 备注 / 收藏选项。热门推荐取 Apple 官方播客榜单真实数据（订阅走原识别流程），拿不到时
// 退到真实分类搜索入口，不写假节目。玻璃全走真 Glass.clear 在内容之下，封面只盖高光边+反光带
// 不用 glassEffect 盖封面（309 教训）。顶部 / 底部原菜单不动，不加参考图的底部菜单。

enum PodAddStep: Equatable {
    case choose, input, recognizing, result, preview, success, duplicate
    case failed(PodcastAddError)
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
        if let c = s.category, !c.isEmpty {
            category = c
        } else if let g = s.genre, !g.isEmpty {
            category = PodcastGenre.zh(g)
        }
        note = s.note ?? ""
    }

    func apply(to s: inout PodcastShow) {
        s.hidden = onShelf ? nil : true
        s.autoUpdate = auto ? nil : false
        s.favorite = fav ? true : nil
        let c: String = category.trimmingCharacters(in: .whitespacesAndNewlines)
        s.category = c.isEmpty ? nil : c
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
    static let acc: Color = Color(red: 0.910, green: 0.463, blue: 0.176)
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

/// 奶油底 + 右上蜜桃光晕 + 同心弧 + 声波刻度残影（静态，不逐帧动画）。
/// 1.23.454 回退 452 海报背景：主页 / 添加 / 子页 / 播放页恢复奶油白杂志风整屏底（含导航栏后）。
struct PodAddBackground: View {
    var body: some View {
        GeometryReader { g in
            let w: CGFloat = max(g.size.width, 1)
            let h: CGFloat = max(g.size.height, 1)
            ZStack {
                LinearGradient(colors: [PodAddTheme.bg, PodAddTheme.bg2],
                               startPoint: .top, endPoint: .bottom)
                // 右上蜜桃光晕
                RadialGradient(colors: [Color(red: 1.0, green: 0.85, blue: 0.72, opacity: 0.55),
                                        Color(red: 1.0, green: 0.85, blue: 0.72, opacity: 0)],
                               center: .center, startRadius: 0, endRadius: w * 0.75)
                    .frame(width: w * 1.5, height: w * 1.5)
                    .position(x: w * 0.92, y: h * 0.02)
                // 同心弧残影（右上）
                ForEach(0..<4, id: \.self) { i in
                    let d: CGFloat = w * (0.55 + CGFloat(i) * 0.28)
                    Circle()
                        .stroke(PodAddTheme.acc.opacity(0.10 - Double(i) * 0.018), lineWidth: 1)
                        .frame(width: d, height: d)
                        .position(x: w * 0.98, y: h * 0.04)
                }
                // 声波刻度残影（左下，静态高度）
                HStack(alignment: .center, spacing: 5) {
                    ForEach(Array([10, 22, 34, 18, 42, 26, 14, 30, 20, 38, 16, 24].enumerated()),
                            id: \.offset) { pair in
                        Capsule()
                            .fill(PodAddTheme.ink.opacity(0.07))
                            .frame(width: 3, height: CGFloat(pair.element))
                    }
                }
                .position(x: w * 0.16, y: h * 0.94)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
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
        let (d, _) = try await URLSession.shared.data(from: u)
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
    @State private var searchQ = ""
    @State private var pushSearch = false
    @State private var found: PodcastShow?
    @State private var dupe: PodcastShow?
    @State private var opts = PodOptions()
    @State private var addedId: UUID?
    @State private var task: Task<Void, Never>?
    @State private var showHelp = false
    @State private var updatingDupe = false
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
        .sheet(isPresented: $showHelp) { PodLinkHelpSheet() }
        .navigationDestination(isPresented: $pushSearch) {
            PodcastSearchPage(initial: searchQ.trimmed)
        }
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
        case .success: successView(m)
        case .duplicate: duplicateView(m)
        case .failed(let e): failedView(e, m)
        }
    }

    private func go(_ s: PodAddStep) {
        withAnimation(.easeInOut(duration: 0.25)) { step = s }
    }

    private func back() {
        switch step {
        case .choose, .input: dismiss()
        case .recognizing: task?.cancel(); go(.input)
        case .result, .duplicate, .failed: go(.input)
        case .preview: go(.result)
        case .success: dismiss()
        }
    }

    // MARK: 落地页（参考图）：大标题 + RSS 卡 + 搜索 + 热门推荐，原选择方式三入口并进这一页

    private func landingView(_ m: PodMetrics) -> some View {
        VStack(alignment: .leading, spacing: m.f(16)) {
            landingHeader(m)
            rssSection(m)
            searchCapsule(m)
            entryRow(m)
            trendingSection(m)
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
                    Text("手动添加 →").font(.system(size: m.f(11), weight: .medium))
                        .foregroundStyle(PodAddTheme.ink).frame(minHeight: 32)
                }
                .buttonStyle(.plain)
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
                TextField(rssMode ? "粘贴 RSS 链接" : "粘贴 RSS / Apple 链接", text: $link)
                    .focused($focused)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(recognize)
                    .font(.system(size: m.f(14), weight: .medium))
                    .foregroundStyle(PodAddTheme.ink)
                Text(link.isEmpty ? "https://feeds.example.com/podcast.xml" : kind.label)
                    .font(.system(size: m.f(11))).foregroundStyle(PodAddTheme.ink3)
                    .lineLimit(1).truncationMode(.middle)
            }
            if !link.isEmpty {
                Button { link = "" } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                        .frame(width: 32, height: 44)
                }
                .buttonStyle(.plain).foregroundStyle(PodAddTheme.ink2)
                .hit44(6)
                .accessibilityLabel("清除")
            }
            if link.isEmpty {
            Button { if let s = UIPasteboard.general.string { link = s.trimmed } } label: {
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
            .disabled(kind == .empty)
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
                TextField("搜索播客名称或关键词…", text: $searchQ)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit { pushSearch = true }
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
            Button { pushSearch = true } label: {
                Image(systemName: "slider.horizontal.3")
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
            trendCover(item, m)
            Text(item.title)
                .font(.system(size: m.f(13), weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.75)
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
                Label("已订阅", systemImage: "checkmark")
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
        let t: String = item.title.trimmed.lowercased()
        return store.shows.first { $0.title.trimmed.lowercased() == t }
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
        if let ex = store.existing(forLink: raw) { dupe = ex; go(.duplicate); return }
        go(.recognizing)
        task?.cancel()
        task = Task {
            do {
                let s: PodcastShow = try await PodcastStore.recognize(raw)
                guard !Task.isCancelled, step == .recognizing else { return }
                if let exId = store.subscribed(s.feed), let ex = store.show(exId) { dupe = ex; go(.duplicate); return }
                found = s
                opts = PodOptions(show: s)
                go(.result)
            } catch {
                guard !Task.isCancelled, step == .recognizing else { return }
                go(.failed(PodcastStore.mapError(error)))
            }
        }
    }

    // MARK: 识别结果

    @ViewBuilder private func resultView(_ m: PodMetrics) -> some View {
        if let s = found {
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
        if let s = found {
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

    private func doAdd() {
        guard var s = found else { return }
        opts.apply(to: &s)
        let via: String = s.viaLabel
        addedId = store.add(s, via: via, link: s.link ?? PodcastStore.normalized(link))
        go(.success)
    }

    // MARK: 添加成功

    private func successView(_ m: PodMetrics) -> some View {
        let name: String = found?.title ?? "播客"
        return VStack(spacing: m.f(14)) {
            Image(systemName: "checkmark")
                .font(.system(size: m.f(34), weight: .bold))
                .foregroundStyle(.white)
                .frame(width: m.f(118), height: m.f(118))
                .background(Circle().fill(PodAddTheme.acc).shadow(color: Color.black.opacity(0.25), radius: 24, y: 10))
                .overlay { Circle().stroke(Color.white.opacity(0.6), lineWidth: 1) }
                .padding(.top, m.f(56))
            Text("添加成功！").font(.system(size: m.f(24), weight: .bold, design: .serif)).padding(.top, m.f(10))
            Text(opts.onShelf ? "已将「\(name)」\n加入你的播客书架" : "已添加「\(name)」\n（没有放到首页书架）")
                .font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2)
                .multilineTextAlignment(.center).lineSpacing(4)
            VStack(spacing: m.f(12)) {
                Button(action: startListening) { Text("开始收听") }
                    .buttonStyle(PodAddPrimaryStyle(height: m.f(52)))
                if let id = addedId {
                    NavigationLink(value: MusicRoute.podcast(id)) { Text("查看播客") }
                        .buttonStyle(PodAddSecondaryStyle(height: m.f(52)))
                }
                Button { dismiss() } label: { Text("返回书架") }
                    .buttonStyle(PodAddSecondaryStyle(height: m.f(52)))
            }
            .padding(.top, m.f(24))
        }
    }

    private func startListening() {
        guard let id = addedId, let s = store.show(id) else { return }
        let ts: [MusicTrack] = store.tracks(s)
        guard !ts.isEmpty else { return }
        MusicPlayer.shared.play(ts, start: 0)
        dismiss()
    }

    // MARK: 已添加过

    @ViewBuilder private func duplicateView(_ m: PodMetrics) -> some View {
        if let s = dupe {
            VStack(spacing: m.f(14)) {
                podAddCover(s, size: m.f(190), m: m)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "checkmark")
                            .font(.system(size: m.f(20), weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: m.f(52), height: m.f(52))
                            .background(Circle().fill(PodAddTheme.acc)
                                .overlay { Circle().stroke(PodAddTheme.bg, lineWidth: 4) })
                            .offset(x: m.f(10), y: m.f(10))
                    }
                    .padding(.top, m.f(44))
                Text("你已经添加过这个播客")
                    .font(.system(size: m.f(22), weight: .bold, design: .serif))
                    .multilineTextAlignment(.center).padding(.top, m.f(16))
                Text(dupeText(s)).font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2)
                    .multilineTextAlignment(.center)
                VStack(spacing: m.f(12)) {
                    NavigationLink(value: MusicRoute.podcast(s.id)) { Text("打开播客") }
                        .buttonStyle(PodAddPrimaryStyle(height: m.f(52)))
                    Button { go(.input) } label: { Text("返回") }
                        .buttonStyle(PodAddSecondaryStyle(height: m.f(52)))
                    Button { updateDupe(s.id) } label: {
                        HStack(spacing: 8) {
                            if updatingDupe { ProgressView().controlSize(.small).tint(PodAddTheme.acc) }
                            Text("仍要更新信息")
                        }
                        .font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.acc).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .disabled(updatingDupe)
                }
                .padding(.top, m.f(12))
            }
        }
    }

    private func dupeText(_ s: PodcastShow) -> String {
        var t: String = "「\(s.title)」已在你的书架中"
        if let d = s.added { t += " · 添加于 " + PodText.monthDay(d) }
        return t
    }

    private func updateDupe(_ id: UUID) {
        updatingDupe = true
        Task {
            do { try await store.refresh(id); PodToast.shared.show("已更新节目信息") }
            catch { PodToast.shared.show("更新失败：" + PodcastStore.failText(error)) }
            updatingDupe = false
        }
    }

    // MARK: 失败（暂不支持 / 网络错误 / 无法识别）

    private func failedView(_ e: PodcastAddError, _ m: PodMetrics) -> some View {
        let info: (icon: String, title: String, desc: String) = errorInfo(e)
        let unsupported: Bool = { if case .unsupported = e { return true }; return false }()
        return VStack(spacing: m.f(14)) {
            Image(systemName: info.icon)
                .font(.system(size: m.f(32), weight: .regular))
                .foregroundStyle(PodAddTheme.acc)
                .frame(width: m.f(112), height: m.f(112))
                .podAddGlassCircle()
                .padding(.top, m.f(88))
            Text(info.title).font(.system(size: m.f(24), weight: .bold, design: .serif)).padding(.top, m.f(10))
            Text(info.desc).font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink2)
                .multilineTextAlignment(.center).lineSpacing(4)
            VStack(spacing: m.f(12)) {
                Button(action: recognize) { Text("重试") }
                    .buttonStyle(PodAddPrimaryStyle(height: m.f(52)))
                if unsupported {
                    Button { rssMode = true; link = ""; go(.input) } label: { Text("改用 RSS 导入") }
                        .buttonStyle(PodAddSecondaryStyle(height: m.f(52)))
                } else {
                    Button { go(.input) } label: { Text("返回") }
                        .buttonStyle(PodAddSecondaryStyle(height: m.f(52)))
                }
            }
            .padding(.top, m.f(20))
        }
    }

    private func errorInfo(_ e: PodcastAddError) -> (icon: String, title: String, desc: String) {
        switch e {
        case .unsupported(let n):
            return ("nosign", "暂不支持该平台", "\(n) 节目暂时不能直接导入\n可以改用节目的 RSS 地址添加")
        case .network:
            return ("wifi.slash", "网络错误", "网络连接不稳定\n请检查网络后重试")
        case .unrecognized:
            return ("exclamationmark", "链接无法识别", "请检查链接是否正确\n或尝试其他方式添加")
        }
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
            Text("「\(show.title)」已在你的书架中")
                .font(.system(size: m.f(13))).foregroundStyle(PodAddTheme.ink).lineLimit(2)
            Spacer(minLength: 8)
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
            TextField("分类名", text: $customText)
            Button("好") {
                let t: String = customText.trimmed
                if !t.isEmpty { if !extra.contains(t) { extra.append(t) }; opts.category = t }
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
            TextEditor(text: $opts.note)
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
        ScrollView {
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
        }
        .foregroundStyle(PodAddTheme.ink)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .presentationBackground { PodAddBackground() }
        .environment(\.colorScheme, .light)
    }
}
