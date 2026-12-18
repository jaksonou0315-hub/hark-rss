import SwiftUI

// 1.23.444 电子书主页真机不对修复：
// 根因：1.23.413 的奶油书架改在 ReadingHomeView 上，但那个页面全工程没有任何入口打开它；
// 真入口是媒体库右上角电子书 → YUEEbookChannel → YUELibraryView → iPhone 走本页 YUEPhoneHome，
// 一直是旧的深色「閱」封面背景页，所以 441 真机还是旧样子。
// 1.23.457 真机图修正：卡整体缩小（继续阅读封面104→84、目标/本周等宽、层板封面92→72），
// 目标卡「再读 N 分钟」不再截断、本周星期标签对齐基线，层板封面底部书名叠层去掉（与封面自带书名/作者重叠）。
// 1.23.458 书摆放按定版图：不再横滑一排封面+层板下书名；我的书架=4 本封面朝外+5 本书脊朝外+右侧 1 本斜靠，
// 最近上架=3 本封面朝外+4 本书脊朝外+右侧 1 本封面朝外，全部底边齐平立在木层板上、层板下无书名，
// 超出陈列本数的书进「管理 / 查看全部」看全。
// 1.23.474 电子书主页再按设计图（用户发图指还是没改好，先阅读目标同图）：
// 阅读目标照图——靶心玻璃圆+阅读目标/今日·M月d日、大环（% 与今日/目标分钟在环内）+
// 右侧「再读 N 分钟/即可完成今日目标」+左下火焰连续阅读胶囊，本周同高（星期在柱上、
// 柱高按真实分钟、底部趋势共 N 小时 N 分）；整页按图比例但保持缩小档（卡高/封面/字号
// 均小于设计图绝对尺寸，393 屏不超屏），真实数据不写假分钟/假连续天数。
// 1.23.475 书架精修（用户裁图指书本排列/最右边摆件/实木书架）：封面组间距宽、书脊紧贴且
// 粗细按真实书厚不一（总宽守预算），我的书架右侧黄铜书挡+斜靠书+盆栽半出画，最近上架右侧
// 干枝玻璃瓶，层板改厚实木（顶面受光+木纹木节+墙面柔影），封面/书脊加页边与书脊带细节。
// 1.23.476 书架大小按图（用户指主页下面我的书架/最近上架部分大小按设计图来）：475 为给摆件
// 让位把封面收到 50×75，比图里小一档；本版按图实测比例放大回封面 55×82.5（约屏宽 14%）、
// 书脊同高，区头标题/副题/右侧入口同步放大一档，整排仍 361 基准等比缩放不超屏（靠收窄
// 封面组间距与书脊总预算腾位置，摆件/层板/排列不变）。
// 1.23.477 书架区头文字贴墙（用户指「我的书架」这些文字就像贴在墙壁上一样，要阴影效果）：
// 我的书架/最近上架区头（标题+副题+右侧管理/查看全部）不加卡片/玻璃，直接压在奶油墙面上，
// 墨色略透墙、字距微开，叠上沿奶油高光+右下暖棕柔影的双层阴影，像印/贴在墙上；
// 继续阅读区头不变（它下面是玻璃卡），大小/排列/层板/摆件/路由全不动。
// 本版把定版图（奶油暖底、日期问候、继续阅读大玻璃卡、阅读目标+本周、我的书架/最近上架木质层板）
// 落到真入口本页，数据走阅自己的真实进度与阅读分钟（不写假分钟）；无搜索标识、不加图中底部菜单，
// 右上加号保留导入/Wi-Fi 传书/自动补全，点书进详情（zoom 照旧），继续阅读直达阅读器。

struct YUEPhoneHome: View {
    @EnvironmentObject var library: YUELibrary
    @EnvironmentObject var stats: YUEReadingStats
    var onRead: (YUEBook) -> Void

    @State private var importing = false
    @State private var showWiFi = false
    @State private var editingGoal = false
    @AppStorage("autoFetchMetadata") private var autoFetchMetadata = true

    private static let ink = Color(red: 0.23, green: 0.16, blue: 0.11)
    private static let sub = Color(red: 0.45, green: 0.36, blue: 0.28)
    private static let amber = ReadingHomeView.amber

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                header
                if library.books.isEmpty {
                    emptyCard
                } else {
                    continueSection
                    goalRow
                    shelfSection
                    recentSection
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 40)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background { EbookCreamBackground() }
        .foregroundStyle(Self.ink)
        .toolbar(.hidden, for: .navigationBar)
        .environment(\.colorScheme, .light)
        .modifier(YUEImportHandling(importing: $importing, showWiFi: $showWiFi))
        .sheet(isPresented: $editingGoal) { YUEGoalSettings().presentationDetents([.height(300)]) }
    }

    // MARK: 头部：日期 + 问候（无搜索标识），右上加号添加

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(ReadingHomeView.dateLine)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Self.amber)
                Text(ReadingHomeView.greeting)
                    .font(.system(size: 27, weight: .semibold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("今天也留一点时间给自己。")
                    .font(.footnote)
                    .foregroundStyle(Self.sub)
            }
            Spacer(minLength: 8)
            Menu {
                Button { importing = true } label: { Label("从「文件」导入", systemImage: "folder") }
                Button { showWiFi = true } label: { Label("Wi‑Fi 传书", systemImage: "wifi") }
                Divider()
                Toggle(isOn: $autoFetchMetadata) { Label("导入后联网补全封面与简介", systemImage: "sparkles") }
            } label: {
                Image(systemName: "plus").font(.system(size: 16, weight: .semibold))
                    .frame(width: 38, height: 38)
                    .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .glass(in: RoundedRectangle(cornerRadius: 13, style: .continuous), interactive: true)
            .hit44(3)
            .accessibilityLabel("添加书籍")
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
    }

    private var emptyCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical").font(.system(size: 46)).foregroundStyle(Self.amber)
            Text("还没有电子书").font(.headline)
            Text("点右上角加号从「文件」导入，或到「文件源」里长按放电子书的文件夹，选「添加到阅读库」→「电子书」。支持 EPUB、PDF 和 TXT。")
                .font(.footnote)
                .foregroundStyle(Self.sub)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.white.opacity(0.38)) }
        .glass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 30)
    }

    // MARK: 区头

    private func sectionHeader(_ title: String, sub: String? = nil, trailing: String,
                               route: YUEShelfRoute = .shelf, big: Bool = false) -> some View {
        NavigationLink(value: route) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .top, spacing: 3) {
                        Text(title)
                            .font(.system(size: big ? 20 : 18, weight: .semibold, design: .serif))
                            .tracking(big ? 0.4 : 0)
                            .foregroundStyle(Self.ink.opacity(big ? 0.94 : 1))
                        Circle().fill(Self.amber).frame(width: 5, height: 5).padding(.top, 3)
                    }
                    if let sub {
                        Text(sub)
                            .font(.system(size: big ? 13 : 12))
                            .tracking(big ? 0.6 : 0)
                            .foregroundStyle(Self.sub.opacity(big ? 0.92 : 1))
                    }
                }
                Spacer()
                Text(trailing)
                    .font(.system(size: big ? 14 : 13))
                    .tracking(big ? 0.4 : 0)
                    .foregroundStyle(Self.sub.opacity(big ? 0.92 : 1))
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(Self.sub.opacity(big ? 0.92 : 1))
            }
            // 477 贴墙阴影（只书架/最近上架 big 区头）：无卡片无玻璃，文字直接压墙面，
            // 上沿奶油高光 + 右下暖棕柔影，像墨字印/贴在墙壁上；继续阅读区头不加。
            .modifier(YUEWallText477(enabled: big))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .accessibilityLabel("\(title)，\(trailing)")
    }

    // MARK: 继续阅读大玻璃卡

    @ViewBuilder private var continueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("继续阅读", trailing: "全部")
            if let b = library.currentlyReading {
                Button { onRead(b) } label: { continueCard(b, started: true) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("继续阅读 \(b.title)")
            } else if let b = library.books.max(by: { $0.addedAt < $1.addedAt }) {
                NavigationLink(value: YUEZoom.route(b, "yhome")) { continueCard(b, started: false) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("最近上架 \(b.title)，还未开始")
            }
        }
    }

    private func continueCard(_ b: YUEBook, started: Bool) -> some View {
        let pct = min(1, max(0, library.percent(of: b)))
        let loc = library.locationTitle(of: b)
        return HStack(alignment: .top, spacing: 12) {
            cover(b, width: 88)
                .bookZoomSource(YUEZoom.src(b.id, "yhome"), corner: 8)
            VStack(alignment: .leading, spacing: 6) {
                Text(started ? (loc.isEmpty ? "正在读" : "正在读 · \(loc)") : "最近上架 · 还未开始")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Self.sub)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(Capsule().fill(.white.opacity(0.55)))
                Text(b.title)
                    .font(.system(size: 19, weight: .semibold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                let byline = [b.author, b.publisher ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                if !byline.isEmpty {
                    Text(byline).font(.footnote).foregroundStyle(Self.sub)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                if let s = b.summary, !s.isEmpty {
                    Text("“\(s)”").font(.system(size: 13, design: .serif)).foregroundStyle(Self.sub)
                        .lineLimit(2).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 4)
                Capsule().fill(Color.black.opacity(0.10)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(LinearGradient(colors: [Self.amber.opacity(0.55), Self.amber], startPoint: .leading, endPoint: .trailing)).frame(width: max(4, g.size.width * pct))
                        }
                    }
                HStack {
                    Text("已读 \(Int((pct * 100).rounded()))%")
                    Spacer()
                    Text(pct >= 0.999 ? "已读完" : "还剩 \(Self.leftText474(library.minutesLeft(of: b)))")
                }
                .font(.caption)
                .foregroundStyle(Self.sub)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            VStack(spacing: 4) {
                Spacer()
                Image(systemName: "play.fill").font(.body)
                    .foregroundStyle(Color(white: 0.12))
                    .frame(width: 40, height: 40)
                    .glass(in: Circle(), interactive: true)
                Text("继续 →").font(.caption2).foregroundStyle(Self.sub)
            }
        }
        .padding(12)
        .frame(minHeight: 156)
        .background { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.white.opacity(0.38)) }
        .glass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
    }

    /// 2:3 封面 + 书脊侧阴影 + 页边高光
    private func cover(_ b: YUEBook, width: CGFloat) -> some View {
        YUECover(book: b)
            .frame(width: width, height: width * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.18)).frame(width: 5) }
            .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.35)).frame(width: 1.5) }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 10, x: 0, y: 6)
    }

    /// 设计图口径「还剩 5 小时 12 分」（真实剩余分钟换算，不足 1 小时只显分钟）
    private static func leftText474(_ m: Int) -> String {
        m >= 60 ? "\(m / 60) 小时 \(m % 60) 分" : "\(m) 分钟"
    }

    // MARK: 阅读目标 + 本周（真实分钟）

    private var goalRow: some View {
        // 定版图比例：阅读目标约占 64%、本周约 36%，同高
        GeometryReader { g in
            HStack(alignment: .top, spacing: 10) {
                goalCard.frame(width: (g.size.width - 10) * 0.64)
                weekCard
            }
        }
        .frame(height: 164)
        .padding(.horizontal, 16)
    }

    private var goalDateLine: String {
        let c = Calendar.current.dateComponents([.month, .day], from: Date())
        return "今日 · \(c.month ?? 1)月\(c.day ?? 1)日"
    }

    private var goalCard: some View {
        Button { editingGoal = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "target").font(.footnote.weight(.semibold))
                        .foregroundStyle(Self.ink)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(.white.opacity(0.55)))
                        .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("阅读目标").font(.system(size: 15, weight: .semibold))
                        Text(goalDateLine)
                            .font(.caption).foregroundStyle(Self.sub)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                HStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(Color.black.opacity(0.07), lineWidth: 10)
                        Circle().trim(from: 0, to: max(0.02, stats.todayProgress))
                            .stroke(LinearGradient(colors: [Self.amber.opacity(0.45), Self.amber],
                                                   startPoint: .bottom, endPoint: .top),
                                    style: StrokeStyle(lineWidth: 10, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 1) {
                            Text("\(Int((stats.todayProgress * 100).rounded()))%").font(.system(size: 20, weight: .bold))
                            Text("\(stats.todayMinutes) / \(stats.dailyGoal) 分钟")
                                .font(.caption2).foregroundStyle(Self.sub)
                                .lineLimit(1).minimumScaleFactor(0.65)
                        }
                    }
                    .frame(width: 82, height: 82)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(stats.todayProgress >= 1 ? "目标达成" : "再读 \(max(0, stats.dailyGoal - stats.todayMinutes)) 分钟")
                            .font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                        Text(stats.todayProgress >= 1 ? "今天读得很棒" : "即可完成今日目标")
                            .font(.caption).foregroundStyle(Self.sub)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                Label(stats.streak > 0 ? "连续阅读 \(stats.streak) 天" : "开始连续阅读", systemImage: "flame.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Self.amber)
                    .padding(.horizontal, 9)
                    .frame(height: 20)
                    .background(Capsule().fill(.white.opacity(0.55)))
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.42)) }
            .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("阅读目标，今日 \(stats.todayMinutes) / \(stats.dailyGoal) 分钟，点按调整")
    }

    private var weekCard: some View {
        let days = stats.week
        let mins = days.map { stats.minutes(on: $0) }
        let peak = max(1, mins.max() ?? 1)
        let total = mins.reduce(0, +)
        return VStack(alignment: .leading, spacing: 8) {
            Text("本周").font(.system(size: 15, weight: .semibold))
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    let today = Calendar.current.isDateInToday(days[i])
                    VStack(spacing: 4) {
                        Text(["一", "二", "三", "四", "五", "六", "日"][i])
                            .font(.caption2)
                            .foregroundStyle(today ? Self.amber : Self.sub)
                        Capsule()
                            .fill(mins[i] > 0 ? Self.amber.opacity(0.85) : Color.black.opacity(0.10))
                            .frame(width: 10, height: 14 + 44 * CGFloat(mins[i]) / CGFloat(peak))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 82, alignment: .bottom)
            Label(total >= 60 ? "共 \(total / 60) 小时 \(total % 60) 分" : "共 \(total) 分钟",
                  systemImage: "chart.line.uptrend.xyaxis")
                .font(.caption).foregroundStyle(Self.sub)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.42)) }
        .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("本周阅读共 \(total) 分钟")
    }

    // MARK: 我的书架 / 最近上架：按定版图摆放（封面朝外 + 书脊朝外 + 右侧一本）

    private var shelfSection: some View {
        let sorted = library.books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 6) {
            sectionHeader("我的书架", sub: "木质层板 · 正在收藏", trailing: "管理", big: true)
            plank(sorted, source: "yshelf444", faceCount: 4, spineCount: 5, leaning: true)
        }
    }

    private var recentSection: some View {
        let recent = library.books.sorted { $0.addedAt > $1.addedAt }
        return VStack(alignment: .leading, spacing: 6) {
            sectionHeader("最近上架", sub: "2:3 封面 · 立放陈列", trailing: "查看全部", route: .recent, big: true)
            plank(recent, source: "yrecent444", faceCount: 3, spineCount: 4, leaning: false)
        }
    }

    /// 475 书架精修（照用户裁图）：封面组间距宽、书脊组紧贴且粗细按书厚不一，
    /// 我的书架右侧黄铜书挡+斜靠一本+盆栽摆件，最近上架右侧干枝玻璃瓶摆件，
    /// 层板改厚实木（顶面受光+正面木纹/木节+底边深线+墙面阴影）。
    /// 476 大小按图：封面 55×82.5（2:3，约屏宽 14% 同设计图实测）、书脊同高，
    /// 整排 361 基准等比缩放不超屏，层板下无书名；
    /// 超出陈列本数的进「管理 / 查看全部」。摆件纯装饰不挡点按。
    private func plank(_ books: [YUEBook], source: String,
                       faceCount: Int, spineCount: Int, leaning: Bool) -> some View {
        let faces = Array(books.prefix(faceCount))
        let spines = Array(books.dropFirst(faceCount).prefix(spineCount))
        let last = books.dropFirst(faceCount + spineCount).first
        let spineBudget: CGFloat = leaning ? 48 : 42
        let widths = spineWidths475(spines, budget: spineBudget)
        return GeometryReader { g in
            let u = g.size.width / 361
            ZStack(alignment: .bottomLeading) {
                plankBar(width: g.size.width + 32, u: u)
                    .offset(x: -16)
                HStack(alignment: .bottom, spacing: 0) {
                    HStack(alignment: .bottom, spacing: 3 * u) {
                        ForEach(faces) { b in
                            plankLink(b, source: source) { plankFace(b, source: source, u: u) }
                        }
                    }
                    if !spines.isEmpty {
                        Color.clear.frame(width: 4 * u, height: 1)
                        HStack(alignment: .bottom, spacing: 1 * u) {
                            ForEach(Array(spines.enumerated()), id: \.element.id) { i, b in
                                plankLink(b, source: source) { plankSpine(b, width: widths[i], u: u) }
                            }
                        }
                    }
                    if let last {
                        if leaning {
                            Color.clear.frame(width: 2 * u, height: 1)
                            bookend475(u: u)
                            Color.clear.frame(width: 1 * u, height: 1)
                            plankLink(last, source: source) {
                                plankFace(last, source: source, u: u)
                                    .rotationEffect(.degrees(12), anchor: .bottomLeading)
                                    .frame(width: 66 * u, height: 90 * u, alignment: .bottomLeading)
                            }
                        } else {
                            Color.clear.frame(width: 12 * u, height: 1)
                            plankLink(last, source: source) { plankFace(last, source: source, u: u) }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 13 * u)
            }
            .frame(width: g.size.width, height: 107 * u, alignment: .bottomLeading)
            .overlay(alignment: .bottomTrailing) {
                Group {
                    if leaning { plant475(u: u) } else { vase475(u: u) }
                }
                .padding(.bottom, 13 * u)
                .offset(x: (leaning ? 15 : 11) * u)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .aspectRatio(CGSize(width: 361, height: 107), contentMode: .fit)
        .padding(.horizontal, 16)
    }

    /// 书脊粗细按真实书厚（页数/章数）不一，总宽守预算不超屏，单本封顶 14
    private func spineWidths475(_ books: [YUEBook], budget: CGFloat) -> [CGFloat] {
        guard !books.isEmpty else { return [] }
        let weights = books.map { b -> Double in
            let n = b.pageCount ?? max(1, b.chapters.count * 18)
            return min(1.25, 0.75 + 0.18 * log10(Double(max(10, n))))
        }
        let sum = weights.reduce(0, +)
        return weights.map { min(14, budget * CGFloat($0 / sum)) }
    }

    /// 层板上单本书的点按/长按：点进详情（zoom 照旧），长按从阅读库移除
    private func plankLink<Content: View>(_ b: YUEBook, source: String,
                                          @ViewBuilder content: () -> Content) -> some View {
        NavigationLink(value: YUEZoom.route(b, source)) { content() }
            .buttonStyle(.plain)
            .lockedContextMenu {
                Button(role: .destructive) { library.remove(b) } label: {
                    Label("从阅读库移除", systemImage: "trash")
                }
            }
            .accessibilityLabel(b.author.isEmpty ? b.title : "\(b.title)，\(b.author)")
    }

    /// 封面朝外：近直角书角、左侧书脊压痕+铰链线、右侧/底部页边（奶油页块），无封面纯色封面缩字
    private func plankFace(_ b: YUEBook, source: String, u: CGFloat) -> some View {
        YUECover(book: b)
            .frame(width: 110 * u, height: 165 * u)
            .scaleEffect(0.5)
            .frame(width: 55 * u, height: 82.5 * u)
            .overlay(alignment: .leading) {
                LinearGradient(colors: [.black.opacity(0.22), .black.opacity(0.06), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 5 * u)
            }
            .overlay(alignment: .leading) {
                Rectangle().fill(.black.opacity(0.16)).frame(width: max(0.6, 0.8 * u))
                    .padding(.leading, 3.4 * u)
            }
            .overlay(alignment: .trailing) {
                LinearGradient(colors: [.white.opacity(0.10),
                                        Color(red: 0.96, green: 0.92, blue: 0.84).opacity(0.90)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 1.8 * u)
            }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear,
                                        Color(red: 0.94, green: 0.89, blue: 0.80).opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 1.6 * u)
            }
            .clipShape(RoundedRectangle(cornerRadius: 2.2 * u, style: .continuous))
            .shadow(color: .black.opacity(0.30), radius: 4 * u, x: 2.5 * u, y: 3 * u)
            .bookZoomSource(YUEZoom.src(b.id, source), corner: 2)
            .contentShape(Rectangle())
    }

    /// 书脊朝外：封面平均色脊面、两侧压暗中间受光，上下凸起书脊带、书名竖排、
    /// 作者竖排在下、底部出版社小标记（同真书脊）
    private func plankSpine(_ b: YUEBook, width w: CGFloat, u: CGFloat) -> some View {
        let hex = b.coverHex
        let lum = 0.299 * Double((hex >> 16) & 0xFF) + 0.587 * Double((hex >> 8) & 0xFF)
            + 0.114 * Double(hex & 0xFF)
        let fg: Color = lum > 150 ? Color(red: 0.20, green: 0.14, blue: 0.09) : .white
        return ZStack {
            RoundedRectangle(cornerRadius: 1.6 * u, style: .continuous)
                .fill(Color(hex: hex))
            LinearGradient(colors: [.black.opacity(0.30), .clear, .white.opacity(0.18), .black.opacity(0.24)],
                           startPoint: .leading, endPoint: .trailing)
                .clipShape(RoundedRectangle(cornerRadius: 1.6 * u, style: .continuous))
            VStack(spacing: 2 * u) {
                Rectangle().fill(fg.opacity(0.50)).frame(height: max(0.7, 1.1 * u))
                    .padding(.horizontal, 1.6 * u)
                Text(String(b.title.prefix(6)).map(String.init).joined(separator: "\n"))
                    .font(.system(size: min(8.2, max(6.0, (w - 2.4) * 0.92)) * u, weight: .semibold, design: .serif))
                    .foregroundStyle(fg)
                    .lineSpacing(-2 * u)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 1 * u)
                if !b.author.isEmpty {
                    Text(String(b.author.prefix(3)).map(String.init).joined(separator: "\n"))
                        .font(.system(size: 5.8 * u, design: .serif))
                        .foregroundStyle(fg.opacity(0.85))
                        .lineSpacing(-1.6 * u)
                        .multilineTextAlignment(.center)
                }
                ZStack {
                    RoundedRectangle(cornerRadius: 1 * u).stroke(fg.opacity(0.65), lineWidth: max(0.5, 0.7 * u))
                    Circle().fill(fg.opacity(0.65)).frame(width: 1.6 * u, height: 1.6 * u)
                }
                .frame(width: 5 * u, height: 5 * u)
                Rectangle().fill(fg.opacity(0.50)).frame(height: max(0.7, 1.1 * u))
                    .padding(.horizontal, 1.6 * u)
            }
            .padding(.vertical, 4 * u)
            .padding(.horizontal, 1.2 * u)
        }
        .frame(width: w * u, height: 82.5 * u)
        .shadow(color: .black.opacity(0.26), radius: 3 * u, x: 1.5 * u, y: 3 * u)
        .contentShape(Rectangle())
    }

    /// 黄铜书挡（475 摆件）：竖板+底脚 L 形，挡住斜靠的书
    private func bookend475(u: CGFloat) -> some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 1 * u)
                .fill(LinearGradient(colors: [Color(red: 0.62, green: 0.44, blue: 0.20),
                                              Color(red: 0.82, green: 0.63, blue: 0.34),
                                              Color(red: 0.52, green: 0.36, blue: 0.16)],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: 10 * u, height: 2.6 * u)
            RoundedRectangle(cornerRadius: 1.4 * u)
                .fill(LinearGradient(colors: [Color(red: 0.86, green: 0.68, blue: 0.38),
                                              Color(red: 0.66, green: 0.47, blue: 0.22),
                                              Color(red: 0.46, green: 0.31, blue: 0.14)],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: 5.5 * u, height: 34 * u)
                .overlay(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.35)).frame(width: max(0.6, 0.9 * u))
                }
                .clipShape(RoundedRectangle(cornerRadius: 1.4 * u))
                .shadow(color: .black.opacity(0.25), radius: 2 * u, x: 1.5 * u, y: 2 * u)
        }
        .frame(width: 6.5 * u, height: 34 * u, alignment: .bottomTrailing)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 盆栽摆件（475，我的书架最右，照图半出画）：陶盆+绿叶，压在斜靠书右下
    private func plant475(u: CGFloat) -> some View {
        let angles: [Double] = [-40, -24, -9, 7, 22, 38]
        return ZStack(alignment: .bottom) {
            ForEach(Array(angles.enumerated()), id: \.offset) { i, a in
                Ellipse()
                    .fill(Color(red: 0.30 + 0.03 * Double(i % 3),
                                green: 0.46 + 0.04 * Double(i % 2),
                                blue: 0.26).opacity(0.92))
                    .frame(width: 9 * u, height: 21 * u)
                    .rotationEffect(.degrees(a), anchor: .bottom)
                    .offset(x: CGFloat(sin(a * .pi / 180)) * 11 * u, y: -24 * u)
            }
            Path { p in
                p.move(to: CGPoint(x: 2 * u, y: 0))
                p.addLine(to: CGPoint(x: 28 * u, y: 0))
                p.addLine(to: CGPoint(x: 24.5 * u, y: 21 * u))
                p.addLine(to: CGPoint(x: 5.5 * u, y: 21 * u))
                p.closeSubpath()
            }
            .fill(LinearGradient(colors: [Color(red: 0.62, green: 0.55, blue: 0.48),
                                          Color(red: 0.44, green: 0.38, blue: 0.32)],
                                 startPoint: .leading, endPoint: .trailing))
            .frame(width: 30 * u, height: 21 * u)
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: 1.6 * u)
                    .fill(Color(red: 0.55, green: 0.48, blue: 0.41))
                    .frame(width: 31 * u, height: 4.5 * u)
            }
            .shadow(color: .black.opacity(0.28), radius: 3 * u, x: 2 * u, y: 3 * u)
        }
        .frame(width: 34 * u, height: 50 * u, alignment: .bottom)
    }

    /// 干枝玻璃瓶摆件（475，最近上架最右，照图）：细枝+小芽+透明瓶身
    private func vase475(u: CGFloat) -> some View {
        let angles: [Double] = [-26, -14, -4, 8, 20]
        return ZStack(alignment: .bottom) {
            ForEach(Array(angles.enumerated()), id: \.offset) { i, a in
                ZStack(alignment: .top) {
                    Capsule()
                        .fill(Color(red: 0.55, green: 0.42, blue: 0.28).opacity(0.85))
                        .frame(width: max(0.8, 1.3 * u), height: 52 * u)
                    ForEach(0..<4, id: \.self) { j in
                        Ellipse()
                            .fill(Color(red: 0.72, green: 0.58, blue: 0.38).opacity(0.90))
                            .frame(width: 4.6 * u, height: 7 * u)
                            .rotationEffect(.degrees(j % 2 == 0 ? -32 : 32))
                            .offset(x: (j % 2 == 0 ? -3.4 : 3.4) * u,
                                    y: CGFloat(j) * 9 * u + 2 * u)
                    }
                }
                .frame(width: 10 * u, height: 54 * u, alignment: .top)
                .rotationEffect(.degrees(a), anchor: .bottom)
                .offset(y: -30 * u)
                .opacity(0.75 + 0.06 * Double(i))
            }
            Path { p in
                p.move(to: CGPoint(x: 9 * u, y: 0))
                p.addLine(to: CGPoint(x: 17 * u, y: 0))
                p.addCurve(to: CGPoint(x: 24 * u, y: 16 * u),
                           control1: CGPoint(x: 17.5 * u, y: 7 * u),
                           control2: CGPoint(x: 24 * u, y: 9 * u))
                p.addLine(to: CGPoint(x: 24 * u, y: 30 * u))
                p.addQuadCurve(to: CGPoint(x: 2 * u, y: 30 * u),
                               control: CGPoint(x: 13 * u, y: 34.5 * u))
                p.addLine(to: CGPoint(x: 2 * u, y: 16 * u))
                p.addCurve(to: CGPoint(x: 9 * u, y: 0),
                           control1: CGPoint(x: 2 * u, y: 9 * u),
                           control2: CGPoint(x: 8.5 * u, y: 7 * u))
                p.closeSubpath()
            }
            .fill(LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.10),
                                          Color(red: 0.78, green: 0.66, blue: 0.50).opacity(0.28)],
                                 startPoint: .leading, endPoint: .trailing))
            .frame(width: 26 * u, height: 33 * u)
            .overlay(alignment: .leading) {
                Capsule().fill(.white.opacity(0.45))
                    .frame(width: 2.4 * u, height: 18 * u)
                    .padding(.leading, 4.5 * u)
                    .padding(.bottom, 5 * u)
            }
            .shadow(color: .black.opacity(0.22), radius: 3 * u, x: 2 * u, y: 3 * u)
        }
        .frame(width: 54 * u, height: 88 * u, alignment: .bottom)
    }

    /// 实木层板（475 精修）：通栏厚板，顶面浅木受光+前缘高光，正面暖棕渐变+
    /// 横向木纹细线（长短浓淡不一）+木节，底边深线，下方墙面柔影
    private func plankBar(width: CGFloat, u: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.35, green: 0.22, blue: 0.12).opacity(0.30), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: 14 * u)
                .offset(y: 13 * u)
            LinearGradient(colors: [Color(red: 0.66, green: 0.46, blue: 0.29),
                                    Color(red: 0.56, green: 0.37, blue: 0.22),
                                    Color(red: 0.42, green: 0.26, blue: 0.15)],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: 13 * u)
            ForEach(0..<16, id: \.self) { i in
                let fx = 0.04 + 0.86 * abs(sin(Double(i) * 2.39))
                let fw = 0.10 + 0.30 * abs(cos(Double(i) * 1.71))
                let fy = 4.6 + 6.4 * abs(sin(Double(i) * 3.13 + 0.7))
                Capsule()
                    .fill(i % 3 == 0 ? Color.white.opacity(0.10) : Color.black.opacity(0.13))
                    .frame(width: width * CGFloat(fw), height: max(0.6, 0.8 * u))
                    .offset(x: width * CGFloat(fx) - width * CGFloat(fw) / 2, y: CGFloat(fy) * u)
            }
            ForEach([0.23, 0.68], id: \.self) { fx in
                Ellipse()
                    .stroke(Color.black.opacity(0.22), lineWidth: max(0.6, 0.8 * u))
                    .frame(width: 9 * u, height: 3.6 * u)
                    .offset(x: width * CGFloat(fx), y: 6.4 * u)
                Ellipse()
                    .fill(Color.black.opacity(0.20))
                    .frame(width: 2.6 * u, height: 1.4 * u)
                    .offset(x: width * CGFloat(fx) + 3.2 * u, y: 7.5 * u)
            }
            LinearGradient(colors: [Color(red: 0.80, green: 0.60, blue: 0.40),
                                    Color(red: 0.68, green: 0.48, blue: 0.30)],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: 2.8 * u)
            Rectangle().fill(.white.opacity(0.50)).frame(width: width, height: max(0.6, 0.9 * u))
            Rectangle().fill(.black.opacity(0.26)).frame(width: width, height: max(0.6, 0.9 * u))
                .offset(y: 2.8 * u)
            Rectangle().fill(.black.opacity(0.34)).frame(width: width, height: max(0.8, 1.1 * u))
                .offset(y: 11.9 * u)
        }
        .frame(width: width, height: 13 * u, alignment: .topLeading)
        .allowsHitTesting(false)
    }

}

/// 477 书架区头文字贴墙阴影：上沿奶油高光（光从上方来、字缘受光）+
/// 右下暖棕柔影（字贴在墙面上投下的浅影），两层都极淡，不糊字、不做浮起卡片感。
private struct YUEWallText477: ViewModifier {
    var enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content
                .shadow(color: Color(red: 1.0, green: 0.97, blue: 0.90).opacity(0.65),
                        radius: 0, x: -0.4, y: -0.7)
                .shadow(color: Color(red: 0.42, green: 0.28, blue: 0.16).opacity(0.28),
                        radius: 1.6, x: 0.7, y: 1.2)
        } else {
            content
        }
    }
}
