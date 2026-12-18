import SwiftUI

// 1.23.444 电子书主页真机不对修复：
// 根因：1.23.413 的奶油书架改在 ReadingHomeView 上，但那个页面全工程没有任何入口打开它；
// 真入口是媒体库右上角电子书 → YUEEbookChannel → YUELibraryView → iPhone 走本页 YUEPhoneHome，
// 一直是旧的深色「閱」封面背景页，所以 441 真机还是旧样子。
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
            VStack(alignment: .leading, spacing: 22) {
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
                    .font(.system(size: 32, weight: .semibold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("今天也留一点时间给自己。")
                    .font(.subheadline)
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
                    Text(title).font(.system(size: 22, weight: .semibold, design: .serif))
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
        VStack(alignment: .leading, spacing: 12) {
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
        return HStack(alignment: .top, spacing: 16) {
            cover(b, width: 104)
                .bookZoomSource(YUEZoom.src(b.id, "yhome"), corner: 8)
            VStack(alignment: .leading, spacing: 8) {
                Text(started ? (loc.isEmpty ? "正在读" : "正在读 · \(loc)") : "最近上架 · 还未开始")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Self.sub)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(Capsule().fill(.white.opacity(0.55)))
                Text(b.title)
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                if !b.author.isEmpty {
                    Text(b.author).font(.subheadline).foregroundStyle(Self.sub)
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
                Image(systemName: "play.fill").font(.title3)
                    .foregroundStyle(Color(white: 0.12))
                    .frame(width: 52, height: 52)
                    .glass(in: Circle(), interactive: true)
                Text("继续 →").font(.caption).foregroundStyle(Self.sub)
            }
        }
        .padding(16)
        .frame(minHeight: 188)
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
        HStack(alignment: .top, spacing: 12) {
            goalCard
            weekCard
        }
        .padding(.horizontal, 16)
    }

    private var goalCard: some View {
        Button { editingGoal = true } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "target").foregroundStyle(Self.amber)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("阅读目标").font(.headline)
                        Text("今日 · \(ReadingHomeView.dateLine)")
                            .font(.caption).foregroundStyle(Self.sub)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                HStack(spacing: 14) {
                    ZStack {
                        Circle().stroke(Color.black.opacity(0.08), lineWidth: 10)
                        Circle().trim(from: 0, to: max(0.02, stats.todayProgress))
                            .stroke(Self.amber, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 1) {
                            Text("\(Int((stats.todayProgress * 100).rounded()))%").font(.title3.bold())
                            Text("\(stats.todayMinutes) / \(stats.dailyGoal) 分钟")
                                .font(.caption2).foregroundStyle(Self.sub)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    .frame(width: 92, height: 92)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(stats.todayProgress >= 1 ? "目标达成" : "再读 \(max(0, stats.dailyGoal - stats.todayMinutes)) 分钟")
                            .font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                        Text(stats.todayProgress >= 1 ? "今天读得很棒" : "即可完成今日目标")
                            .font(.caption).foregroundStyle(Self.sub)
                    }
                }
                if stats.streak > 0 {
                    Label("连续阅读 \(stats.streak) 天", systemImage: "flame.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Self.amber)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(Capsule().fill(.white.opacity(0.55)))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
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
        return VStack(alignment: .leading, spacing: 10) {
            Text("本周").font(.headline)
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(0..<7, id: \.self) { i in
                    let today = Calendar.current.isDateInToday(days[i])
                    VStack(spacing: 6) {
                        Text(["一", "二", "三", "四", "五", "六", "日"][i])
                            .font(.caption2)
                            .foregroundStyle(today ? Self.amber : Self.sub)
                        Capsule()
                            .fill(mins[i] > 0 ? Self.amber.opacity(0.85) : Color.black.opacity(0.10))
                            .frame(width: 10, height: 22 + 44 * CGFloat(mins[i]) / CGFloat(peak))
                    }
                }
            }
            .frame(height: 92, alignment: .bottom)
            Text(total >= 60 ? "共 \(total / 60) 小时 \(total % 60) 分" : "共 \(total) 分钟")
                .font(.caption).foregroundStyle(Self.sub)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(16)
        .background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.38)) }
        .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("本周阅读共 \(total) 分钟")
    }

    // MARK: 我的书架 / 最近上架：木质层板立放 2:3 封面

    private var shelfSection: some View {
        let sorted = library.books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader("我的书架", sub: "木质层板 · 正在收藏", trailing: "管理")
            plank(sorted, source: "yshelf444")
        }
    }

    private var recentSection: some View {
        let recent = Array(library.books.sorted { $0.addedAt > $1.addedAt }.prefix(12))
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader("最近上架", sub: "2:3 封面 · 立放陈列", trailing: "查看全部", route: .recent)
            plank(recent, source: "yrecent444")
        }
    }

    private func plank(_ books: [YUEBook], source: String) -> some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .bottom, spacing: 14) {
                    ForEach(books) { b in
                        NavigationLink(value: YUEZoom.route(b, source)) {
                            cover(b, width: 92)
                                .overlay(alignment: .bottom) {
                                    Text(b.title)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                        .padding(.horizontal, 6).padding(.vertical, 4)
                                        .frame(maxWidth: .infinity)
                                        .background(LinearGradient(colors: [.clear, .black.opacity(0.55)],
                                                                   startPoint: .top, endPoint: .bottom))
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .bookZoomSource(YUEZoom.src(b.id, source), corner: 5)
                        }
                        .buttonStyle(.plain)
                        .lockedContextMenu {
                            Button(role: .destructive) { library.remove(b) } label: {
                                Label("从阅读库移除", systemImage: "trash")
                            }
                        }
                        .accessibilityLabel(b.title)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 6)
            }
            .scrollIndicators(.hidden)
            // 木质层板：暖棕渐变 + 顶面高光 + 下方阴影，书立在板上
            ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.62, green: 0.42, blue: 0.26),
                                        Color(red: 0.48, green: 0.31, blue: 0.19),
                                        Color(red: 0.36, green: 0.23, blue: 0.14)],
                               startPoint: .top, endPoint: .bottom)
                Rectangle().fill(.white.opacity(0.35)).frame(height: 1.5)
            }
            .frame(height: 14)
            .shadow(color: Color(red: 0.35, green: 0.22, blue: 0.12).opacity(0.45), radius: 8, x: 0, y: 7)
            .padding(.top, -1)
            .allowsHitTesting(false)
        }
    }
}
