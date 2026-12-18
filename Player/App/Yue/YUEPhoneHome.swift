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
            VStack(alignment: .leading, spacing: 16) {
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
                    .font(.system(size: 28, weight: .semibold, design: .serif))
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
                Image(systemName: "plus").font(.headline)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .glass(in: Circle(), interactive: true)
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
                               route: YUEShelfRoute = .shelf) -> some View {
        NavigationLink(value: route) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 19, weight: .semibold, design: .serif))
                    if let sub { Text(sub).font(.caption).foregroundStyle(Self.sub) }
                }
                Spacer()
                Text(trailing).font(.subheadline).foregroundStyle(Self.sub)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Self.sub)
            }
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
        return HStack(alignment: .top, spacing: 10) {
            cover(b, width: 84)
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
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                if !b.author.isEmpty {
                    Text(b.author).font(.footnote).foregroundStyle(Self.sub)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                if let s = b.summary, !s.isEmpty {
                    Text(s).font(.footnote).foregroundStyle(Self.sub)
                        .lineLimit(2).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 4)
                Capsule().fill(Color.black.opacity(0.10)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(Self.amber).frame(width: max(4, g.size.width * pct))
                        }
                    }
                HStack {
                    Text("已读 \(Int((pct * 100).rounded()))%")
                    Spacer()
                    Text(pct >= 0.999 ? "已读完" : "还剩约 \(library.minutesLeft(of: b)) 分钟")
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
                    .frame(width: 44, height: 44)
                    .glass(in: Circle(), interactive: true)
                Text("继续 →").font(.caption2).foregroundStyle(Self.sub)
            }
        }
        .padding(14)
        .frame(minHeight: 154)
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

    // MARK: 阅读目标 + 本周（真实分钟）

    private var goalRow: some View {
        // 定版图比例：阅读目标约占 64%、本周约 36%，同高
        GeometryReader { g in
            HStack(alignment: .top, spacing: 10) {
                goalCard.frame(width: (g.size.width - 10) * 0.64)
                weekCard
            }
        }
        .frame(height: 154)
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
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(.white.opacity(0.55)))
                        .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("阅读目标").font(.subheadline.weight(.semibold))
                        Text(goalDateLine)
                            .font(.caption).foregroundStyle(Self.sub)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                HStack(spacing: 12) {
                    ZStack {
                        Circle().stroke(Color.black.opacity(0.08), lineWidth: 9)
                        Circle().trim(from: 0, to: max(0.02, stats.todayProgress))
                            .stroke(Self.amber, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 1) {
                            Text("\(Int((stats.todayProgress * 100).rounded()))%").font(.headline.bold())
                            Text("\(stats.todayMinutes) / \(stats.dailyGoal) 分钟")
                                .font(.caption2).foregroundStyle(Self.sub)
                                .lineLimit(1).minimumScaleFactor(0.65)
                        }
                    }
                    .frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(stats.todayProgress >= 1 ? "目标达成" : "再读 \(max(0, stats.dailyGoal - stats.todayMinutes)) 分钟")
                            .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        Text(stats.todayProgress >= 1 ? "今天读得很棒" : "即可完成今日目标")
                            .font(.caption).foregroundStyle(Self.sub)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                if stats.streak > 0 {
                    Label("连续阅读 \(stats.streak) 天", systemImage: "flame.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Self.amber)
                        .padding(.horizontal, 9)
                        .frame(height: 20)
                        .background(Capsule().fill(.white.opacity(0.55)))
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.38)) }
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
            Text("本周").font(.subheadline.weight(.semibold))
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    let today = Calendar.current.isDateInToday(days[i])
                    VStack(spacing: 4) {
                        Text(["一", "二", "三", "四", "五", "六", "日"][i])
                            .font(.caption2)
                            .foregroundStyle(today ? Self.amber : Self.sub)
                        Capsule()
                            .fill(mins[i] > 0 ? Self.amber.opacity(0.85) : Color.black.opacity(0.10))
                            .frame(width: 9, height: 16 + 40 * CGFloat(mins[i]) / CGFloat(peak))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 76, alignment: .bottom)
            Label(total >= 60 ? "共 \(total / 60) 小时 \(total % 60) 分" : "共 \(total) 分钟",
                  systemImage: "chart.line.uptrend.xyaxis")
                .font(.caption).foregroundStyle(Self.sub)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.38)) }
        .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("本周阅读共 \(total) 分钟")
    }

    // MARK: 我的书架 / 最近上架：按定版图摆放（封面朝外 + 书脊朝外 + 右侧一本）

    private var shelfSection: some View {
        let sorted = library.books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 6) {
            sectionHeader("我的书架", sub: "木质层板 · 正在收藏", trailing: "管理")
            plank(sorted, source: "yshelf444", faceCount: 4, spineCount: 5, leaning: true)
        }
    }

    private var recentSection: some View {
        let recent = library.books.sorted { $0.addedAt > $1.addedAt }
        return VStack(alignment: .leading, spacing: 6) {
            sectionHeader("最近上架", sub: "2:3 封面 · 立放陈列", trailing: "查看全部", route: .recent)
            plank(recent, source: "yrecent444", faceCount: 3, spineCount: 4, leaning: false)
        }
    }

    /// 定版图摆放（393 屏宽实测比例，整排按内容宽等比缩放不超屏）：
    /// 封面朝外 52×78（2:3）、书脊朝外宽 12.5 同高、右侧一本（我的书架斜靠 11°、最近上架正立靠右），
    /// 全部底边齐平立在木层板上，层板下不放书名（封面/书脊本身带书名）；超出陈列本数的进管理/查看全部。
    private func plank(_ books: [YUEBook], source: String,
                       faceCount: Int, spineCount: Int, leaning: Bool) -> some View {
        let faces = Array(books.prefix(faceCount))
        let spines = Array(books.dropFirst(faceCount).prefix(spineCount))
        let last = books.dropFirst(faceCount + spineCount).first
        return GeometryReader { g in
            let u = g.size.width / 361
            ZStack(alignment: .bottomLeading) {
                plankBar(width: g.size.width + 32, u: u)
                    .offset(x: -16)
                HStack(alignment: .bottom, spacing: 3 * u) {
                    ForEach(faces) { b in
                        plankLink(b, source: source) { plankFace(b, source: source, u: u) }
                    }
                    ForEach(spines) { b in
                        plankLink(b, source: source) { plankSpine(b, u: u) }
                    }
                    if let last {
                        if !leaning { Spacer(minLength: 18 * u) }
                        plankLink(last, source: source) {
                            if leaning {
                                plankFace(last, source: source, u: u)
                                    .rotationEffect(.degrees(11), anchor: .bottomLeading)
                                    .frame(width: 62 * u, height: 78 * u, alignment: .bottomLeading)
                            } else {
                                plankFace(last, source: source, u: u)
                            }
                        }
                    }
                }
                .padding(.bottom, 11 * u)
            }
            .frame(width: g.size.width, height: 92 * u, alignment: .bottomLeading)
        }
        .aspectRatio(CGSize(width: 361, height: 92), contentMode: .fit)
        .padding(.horizontal, 16)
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

    /// 封面朝外：近直角书角、左侧书脊压痕、右侧页边高光；无封面图的纯色封面按比例缩字不挤
    private func plankFace(_ b: YUEBook, source: String, u: CGFloat) -> some View {
        YUECover(book: b)
            .frame(width: 104 * u, height: 156 * u)
            .scaleEffect(0.5)
            .frame(width: 52 * u, height: 78 * u)
            .overlay(alignment: .leading) {
                LinearGradient(colors: [.black.opacity(0.20), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 4 * u)
            }
            .overlay(alignment: .trailing) {
                Rectangle().fill(.white.opacity(0.30)).frame(width: 1.2 * u)
            }
            .clipShape(RoundedRectangle(cornerRadius: 3 * u, style: .continuous))
            .shadow(color: .black.opacity(0.28), radius: 4 * u, x: 2 * u, y: 3 * u)
            .bookZoomSource(YUEZoom.src(b.id, source), corner: 3)
            .contentShape(Rectangle())
    }

    /// 书脊朝外：封面平均色做脊面，书名竖排、作者竖排在下，上下压线同真书脊
    private func plankSpine(_ b: YUEBook, u: CGFloat) -> some View {
        let hex = b.coverHex
        let lum = 0.299 * Double((hex >> 16) & 0xFF) + 0.587 * Double((hex >> 8) & 0xFF)
            + 0.114 * Double(hex & 0xFF)
        let fg: Color = lum > 150 ? Color(red: 0.20, green: 0.14, blue: 0.09) : .white
        return ZStack {
            RoundedRectangle(cornerRadius: 2 * u, style: .continuous)
                .fill(Color(hex: hex))
            LinearGradient(colors: [.black.opacity(0.28), .clear, .white.opacity(0.16), .black.opacity(0.20)],
                           startPoint: .leading, endPoint: .trailing)
                .clipShape(RoundedRectangle(cornerRadius: 2 * u, style: .continuous))
            VStack(spacing: 1.5 * u) {
                Rectangle().fill(fg.opacity(0.55)).frame(height: max(0.8, u))
                Text(String(b.title.prefix(7)).map(String.init).joined(separator: "\n"))
                    .font(.system(size: 8.5 * u, weight: .semibold, design: .serif))
                    .foregroundStyle(fg)
                    .lineSpacing(0)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 2 * u)
                if !b.author.isEmpty {
                    Text(String(b.author.prefix(4)).map(String.init).joined(separator: "\n"))
                        .font(.system(size: 6.5 * u, design: .serif))
                        .foregroundStyle(fg.opacity(0.85))
                        .lineSpacing(0)
                        .multilineTextAlignment(.center)
                }
                Rectangle().fill(fg.opacity(0.55)).frame(height: max(0.8, u))
            }
            .padding(.vertical, 5 * u)
            .padding(.horizontal, 1.5 * u)
        }
        .frame(width: 12.5 * u, height: 78 * u)
        .shadow(color: .black.opacity(0.25), radius: 3 * u, x: 1.5 * u, y: 3 * u)
        .contentShape(Rectangle())
    }

    /// 木质层板：通栏宽、暖棕渐变 + 顶面高光 + 木纹细线 + 下方墙面阴影，书立在板面上
    private func plankBar(width: CGFloat, u: CGFloat) -> some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.64, green: 0.44, blue: 0.27),
                                    Color(red: 0.50, green: 0.33, blue: 0.20),
                                    Color(red: 0.37, green: 0.24, blue: 0.15)],
                           startPoint: .top, endPoint: .bottom)
            Rectangle().fill(.white.opacity(0.40)).frame(height: 1.5 * u)
            VStack(spacing: 2.5 * u) {
                Rectangle().fill(.black.opacity(0.10)).frame(height: max(0.6, 0.7 * u))
                Rectangle().fill(.white.opacity(0.08)).frame(height: max(0.6, 0.7 * u))
            }
            .padding(.top, 4 * u)
        }
        .frame(width: width, height: 11 * u)
        .shadow(color: Color(red: 0.35, green: 0.22, blue: 0.12).opacity(0.45),
                radius: 8 * u, x: 0, y: 7 * u)
        .allowsHitTesting(false)
    }

}
