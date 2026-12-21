import SwiftUI

// 1.23.612 电子书框架重做第一批（用户 1.html 电子书首页 + 8.html 继续阅读，先改两页）：
// 首页全替换为代码包框架——hero 山水图 300 高 + 书法标语、继续阅读卡上叠 -64、
// 目标/本周合并统计卡、连续阅读一行、我的书架/我的收藏横排封面 96×136 + 书名。
// 代码包无 !important、无 zoom，单层 CSS 即最终级联；数值照包：页边距 18、卡 #E9DCC8
// 圆角 16、底 #F4EBDD、墨 #302820、次字 #8D7A66、棕 #98613B、浅棕 #B58A55。
// 功能全保留：继续卡点按直达阅读器、「全部」进新继续阅读页（8.html）、目标卡点按改目标、
// 书架「全部」进书架管理（多选/筛选/排序/导入）、收藏「更多」进收藏页、点书 zoom 进详情、
// 长按收藏/取消收藏/从阅读库移除、空书库导入/Wi-Fi、真实进度与阅读分钟。
// 旧问候头、木质层板、书脊陈列、花瓶摆件随新框架删除；底栏为 App 统一 chrome 不重复画。
// 真入口：媒体库右上角电子书 → YUEEbookChannel → YUELibraryView → iPhone 本页。

struct YUEPhoneHome: View {
    @EnvironmentObject var library: YUELibrary
    @EnvironmentObject var stats: YUEReadingStats
    var onRead: (YUEBook) -> Void
    /// 613 左上返回：退出电子书全屏回媒体库（频道层注入 switchTab(0)+dismiss）
    var onExit613: () -> Void = {}
    /// 613 三点弹窗推页：书架管理/收藏/继续阅读经栈根 NavigationPath 推入
    var onOpenRoute613: (YUEShelfRoute) -> Void = { _ in }

    @State private var importing = false
    @State private var showWiFi = false
    @State private var editingGoal = false
    @State private var showMenu613 = false
    /// 导入后自动联网补全（与书架「＋」菜单同一 UserDefaults 键）
    @AppStorage("autoFetchMetadata") private var autoFetchMetadata = true

    static let ink612 = Color(red: 0.188, green: 0.157, blue: 0.125)      // #302820
    static let sub612 = Color(red: 0.553, green: 0.478, blue: 0.400)      // #8D7A66
    static let accent612 = Color(red: 0.596, green: 0.380, blue: 0.231)   // #98613B
    static let light612 = Color(red: 0.710, green: 0.541, blue: 0.333)    // #B58A55
    static let card612 = Color(red: 0.914, green: 0.863, blue: 0.784)     // #E9DCC8
    static let bg612 = Color(red: 0.957, green: 0.922, blue: 0.867)       // #F4EBDD

    var body: some View {
        // 618 比例修复：615 用 scaleEffect 把 931 自然高塞进可用高，
        // 等比缩放连宽度一起缩（440 屏 hero 两侧留奶油窄条、卡片
        // 内缩），且 overlay 在 ignoresSafeArea 之内量到安全区 0，
        // 返回/三点压状态栏。代码包本身是滚动页（main 底距 110、
        // 总高约 1041 > 设计高 844）：改 ScrollView 照包数值全宽排，
        // 440 屏 hero 440×300、卡宽 404、总高 931+底距 18，可用高
        // 约 852（956-底栏占高 104），下滚约 97 收藏排完整露出
        // 底栏上方，不再缩放。顶钮用未忽略安全区的 GeometryReader
        // 定位（安全区顶+6，440 屏约 65 起、钮底 109 不压状态栏）。
        GeometryReader { g in
            let contentW = min(g.size.width, 640)
            ZStack(alignment: .top) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        if library.books.isEmpty {
                            emptyCard.padding(.top, 120)   // 626 GeometryReader 已在安全区内，不再叠加 safeAreaInsets.top
                        } else {
                            hero612(width: contentW)
                            continueCard612
                                .padding(.horizontal, 18)
                                .padding(.top, -64)
                            statCard612
                                .padding(.horizontal, 18)
                                .padding(.top, 12)
                            streak612
                            section612("我的书架", trailing: "全部", route: .shelf)
                            rail612(shelfBooks612, source: "yshelf612")
                            section612("我的收藏", trailing: "更多", route: .favorites)
                            if library.favoriteBooks.isEmpty {
                                Text("还没有收藏，长按书架上的书点「收藏」")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Self.sub612)
                                    .padding(.horizontal, 20)
                                    .frame(height: 64, alignment: .topLeading)
                            } else {
                                rail612(library.favoriteBooks, source: "yfav612")
                            }
                        }
                    }
                    // 621 底距 26：底栏 safeAreaInset 占高约 104（菜单 70+Home 区 34），
                    // 末排距屏底 130、距底栏胶囊顶约 30，不被压（包 main 底距 110 含假底栏口径）
                    .padding(.bottom, 26)
                    .frame(width: contentW, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                .ignoresSafeArea(edges: .top)
                topBar613   // 626 固定安全区顶+6（topBar613 内 padding.top 6）、左右16，不随滚动；原叠加 safeAreaInsets.top 双倍下推压标语
            }
        }
        .background { YUEPkg621.pageBackground }   // 621 包底 #F4EBDD+噪点（hero 图盖上段，hero 下底面露噪点）
        .foregroundStyle(Self.ink612)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .toolbar(.hidden, for: .navigationBar)
        .environment(\.colorScheme, .light)
        .overlay {
            if showMenu613 {
                MusicSheet552(tint: Self.accent612, cream614: true, onClose: { closeMenu613() }) { menu613 }
                    .allowsHitTesting(showMenu613)   // 615 滑出动画期间行钮失效，防双推同页
            }
        }
        .modifier(YUEImportHandling(importing: $importing, showWiFi: $showWiFi))
        .sheet(isPresented: $editingGoal) { YUEGoalSettings().sheetSize623(.fixed) }
        .onAppear { library.objectWillChange.send() }
    }

    // MARK: 613 顶角钮 + 三点底部弹窗（真实入口，底贴底栏上方/三分之一上拉走共用外壳）

    private var topBar613: some View {
        HStack {
            Button { onExit613() } label: {
                YUECircleIcon(systemName: "chevron.left", foreground: Self.ink612)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回媒体库")
            Spacer()
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu613 = true }
            } label: {
                YUECircleIcon(systemName: "ellipsis", foreground: Self.ink612)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private func closeMenu613() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu613 = false }
    }

    /// 615 弹窗入口统一口径（同全仓 MusicSheet552 调用方）：先关弹窗，
    /// 0.3s 滑出后再推页/弹 sheet/fileImporter/刷新，不与关闭动画同帧叠跑
    private func run613(_ action: @escaping () -> Void) {
        closeMenu613()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { action() }   // 623 等系统 sheet 收完再推页/弹呈现
    }

    // 614 首页三点菜单按 2.html：奶油 sheet、头图标 48 圆角 14 卡底、
    // 标题 20 衬线 + 共 N 本、关闭钮 30；快捷卡高 84 圆角 18 间距 10；
    // 组卡圆角 16 行高 52。包内继续读取标签/自定义封面接口电子书无
    // 对应功能，不加假项，快捷位放真实导入/Wi-Fi，余下真实入口进组卡。
    @ViewBuilder private var menu613: some View {
        HStack(spacing: 12) {
            Image(systemName: "books.vertical")
                .font(.system(size: 22))
                .foregroundStyle(Self.accent612)
                .frame(width: 48, height: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Self.card612))
            VStack(alignment: .leading, spacing: 3) {
                Text("电子书").font(YUEPkg621.serif(20))
                Text("共 \(library.books.count) 本 · 收藏 \(library.favoriteBooks.count) 本")
                    .font(.system(size: 12.5)).foregroundStyle(Self.sub612)
            }
            Spacer(minLength: 0)
            Button { closeMenu613() } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color(red: 125/255, green: 106/255, blue: 87/255))   // 621 包关闭图标 #7D6A57
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Self.ink612.opacity(0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain).accessibilityLabel("关闭").hit44(7)   // 663 菜单关闭钮30扩命中区
        }
        .padding(.horizontal, 4).padding(.bottom, 16)
        HStack(spacing: 10) {
            quick614("从「文件」导入", "folder") { run613 { importing = true } }
            quick614("Wi‑Fi 传书", "wifi") { run613 { showWiFi = true } }
        }
        .padding(.bottom, 10)
        VStack(spacing: 0) {
            row614("刷新书库", "arrow.clockwise") { run613 { YUEBridge.resync() } }
            sep614
            row614("书架管理", "books.vertical", chevron: true) { run613 { onOpenRoute613(.shelf) } }
            sep614
            row614("我的收藏", "heart", chevron: true) { run613 { onOpenRoute613(.favorites) } }
            sep614
            row614("继续阅读", "book", chevron: true) { run613 { onOpenRoute613(.continueReading) } }
            sep614
            row614("阅读目标", "target", value: "\(stats.todayMinutes)/\(stats.dailyGoal) 分钟", chevron: true) {
                run613 { editingGoal = true }
            }
            sep614
            row614("导入后联网补全封面与简介", "sparkles", value: autoFetchMetadata ? "开" : "关") {
                autoFetchMetadata.toggle()
            }
        }
        .yuePkgGroup621()   // 621 平面组卡+双影，去玻璃
    }

    private func quick614(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 22)).foregroundStyle(Self.accent612)
                Text(title).font(.system(size: 13.5)).foregroundStyle(Self.ink612).lineLimit(1)
            }
            .frame(maxWidth: .infinity).frame(height: 84)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Self.card612))
            // 621 包快捷卡影 0 6 16 rgba(80,55,30,.08)（CSS blur16→radius8）
            .shadow(color: YUEPkg621.shadowBrown.opacity(0.08), radius: 8, x: 0, y: 6)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var sep614: some View {
        // 615 包内分隔是 ::before 叠加不占高；负 padding 抵掉布局高，
        // 组卡 6 行回到 312（原分隔多占 5）
        Rectangle().fill(Self.ink612.opacity(0.09)).frame(height: 1)
            .padding(.leading, 16).padding(.vertical, -0.5)
    }

    private func row614(_ title: String, _ icon: String, value: String? = nil,
                        chevron: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon).font(.system(size: 18))
                    .foregroundStyle(Self.accent612).frame(width: 30, alignment: .leading)
                Text(title).font(.system(size: 16)).foregroundStyle(Self.ink612)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                if let value {
                    Text(value).font(.system(size: 13)).foregroundStyle(Self.sub612).lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))   // 621 包行尾箭头 15
                        .foregroundStyle(Self.sub612).padding(.leading, 6)
                }
            }
            .padding(.horizontal, 16).frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var shelfBooks612: [YUEBook] {
        library.books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // MARK: hero（包 .hero 高 300，图 object-position 60% 40%，底渐隐 120）

    private func hero612(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if let img = BgImages467.ebookHero612 {
                // 621 包 object-position 60% 40%：按 cover 缩放后溢出量 60%/40% 处对齐裁切
                // （900×704 图在 440×300 框横向无溢出、纵向溢出约 44，上移约 17.6 而非居中 22）
                let scale621 = max(width / img.size.width, 300 / img.size.height)
                let iw621 = img.size.width * scale621, ih621 = img.size.height * scale621
                Image(uiImage: img)
                    .resizable()
                    .frame(width: iw621, height: ih621)
                    .offset(x: -(iw621 - width) * 0.6, y: -(ih621 - 300) * 0.4)
                    .frame(width: width, height: 300, alignment: .topLeading)
                    .clipped()
            } else {
                Self.card612.frame(width: width, height: 300)
            }
            LinearGradient(colors: ([Self.bg612.opacity(0), Self.bg612] as [Color]),
                           startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: 120)
                .frame(maxHeight: .infinity, alignment: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Text("一页一页")
                    .font(YUEPkg621.brush(40))   // 621 包 Brush 书法体 40
                    .frame(height: 44, alignment: .leading)
                Text("走进更远的地方")
                    .font(YUEPkg621.brush(40))
                    .frame(height: 44, alignment: .leading)
                    .padding(.leading, 22)
                Text("今天也读一点吧 —")
                    .font(.system(size: 13))
                    .tracking(1)
                    .foregroundStyle(Color(red: 0.290, green: 0.227, blue: 0.173))
                    .padding(.leading, 24)
                    .padding(.top, 10)
            }
            .foregroundStyle(Color(red: 0.165, green: 0.125, blue: 0.094))
            .shadow(color: Color(red: 1, green: 0.941, blue: 0.843).opacity(0.7), radius: 5)
            .padding(.leading, 22)
            .padding(.top, 118)   // 626 顶钮安全区顶+6高44底约109，标语118起避开，两行88+副句23=229，继续卡顶236不挡副句
        }
        .frame(width: width, height: 300)
        .clipped()
        .accessibilityHidden(true)
    }

    // MARK: 继续阅读卡（包 .cont：内边距 12/14、封面 62×88、播放钮 44）

    @ViewBuilder private var continueCard612: some View {
        if let b = library.currentlyReading {
            continueRow612(b, started: true)
        } else if let b = library.books.max(by: { $0.addedAt < $1.addedAt }) {
            continueRow612(b, started: false)
        }
    }

    private func continueRow612(_ b: YUEBook, started: Bool) -> some View {
        let pct = min(1, max(0, library.percent(of: b)))
        return HStack(alignment: .center, spacing: 14) {
            if started {
                Button { onRead(b) } label: {
                    cover612(b, width: 62, height: 88)
                        .bookZoomSource(YUEZoom.src(b.id, "yhome612"), corner: 8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("继续阅读 \(b.title)")
            } else {
                NavigationLink(value: YUEZoom.route(b, "yhome612")) {
                    cover612(b, width: 62, height: 88)
                        .bookZoomSource(YUEZoom.src(b.id, "yhome612"), corner: 8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(b.title)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(started ? "继续阅读 ·" : "最近上架 ·")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Self.sub612)
                    NavigationLink(value: YUEShelfRoute.continueReading) {
                        Text("全部 ›")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Self.accent612)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("继续阅读，全部").hit44(12)   // 663 「全部 ›」小字扩命中区
                }
                Text(b.title)
                    .font(YUEPkg621.serif(20))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.top, 4)
                // 616 新版 1.html：作者单独一行，已读/还剩移到进度条下方（margin-top 5）
                Text(b.author.isEmpty ? "未知作者" : b.author)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Self.sub612)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 3)
                Capsule().fill(Self.accent612.opacity(0.15)).frame(height: 3)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(Self.accent612)
                                .frame(width: max(pct > 0 ? 3 : 0, g.size.width * pct))
                        }
                    }
                    .padding(.top, 8)
                Text("已读 \(Int((pct * 100).rounded()))% · \(pct >= 0.999 ? "已读完" : "还剩 \(Self.leftText612(library.minutesLeft(of: b)))")")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Self.sub612)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 5)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { onRead(b) } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Self.accent612))
                    .shadow(color: Self.accent612.opacity(0.35), radius: 7, x: 0, y: 6)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("继续阅读 \(b.title)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(height: 112)
        // 621 平面卡去玻璃：包 rgba 卡底 .92+backdrop blur，平面 fill .92 保留半透明感+内高光双影
        .yuePkgCard621(fill: Self.card612.opacity(0.92))
    }

    // MARK: 目标 + 本周合并卡（包 .stat：环 44、分隔线、本周柱宽 6）

    private var statCard612: some View {
        // 615 包 .st flex1.2 / .st2 flex1（612 写成等分，440 左半窄16）；
        // 内宽扣两处 gap12 + 分隔1 后按 1.2:1 分，440 左191.5/右159.5
        GeometryReader { g in
        let flexW = g.size.width - 28 - 25
        HStack(alignment: .center, spacing: 12) {
            Button { editingGoal = true } label: {
                HStack(spacing: 10) {
                    ZStack {
                        // 621 包目标环外径约 40.4、描边约 4.2：路径径 36.2+描边 4.2=外径 40.4
                        Circle().stroke(Self.accent612.opacity(0.15), lineWidth: 4.2)
                        Circle().trim(from: 0, to: max(0.01, stats.todayProgress))
                            .stroke(Self.accent612, style: StrokeStyle(lineWidth: 4.2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(Int((stats.todayProgress * 100).rounded()))%")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .frame(width: 36.2, height: 36.2)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(stats.todayProgress >= 1 ? "目标达成" : "再读 \(max(0, stats.dailyGoal - stats.todayMinutes)) 分钟")
                            .font(.system(size: 15, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text("今日 \(Self.todayText612) · \(stats.todayMinutes)/\(stats.dailyGoal) 分钟")
                            .font(.system(size: 11))
                            .foregroundStyle(Self.sub612)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.top, 3)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: flexW * 1.2 / 2.2, alignment: .leading)
            .accessibilityLabel("阅读目标，今日 \(stats.todayMinutes) / \(stats.dailyGoal) 分钟，点按调整")
            Rectangle().fill(Self.ink612.opacity(0.1)).frame(width: 1, height: 57)
            week612
                .frame(width: flexW / 2.2, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: g.size.width, height: 81)
        }
        .frame(height: 81)
        .yuePkgCard621()   // 621 平面卡+内高光双影，去玻璃
    }

    private static var todayText612: String {
        let c = Calendar.current.dateComponents([.month, .day], from: Date())
        return "\(c.month ?? 1)月\(c.day ?? 1)日"
    }

    private var week612: some View {
        let days = stats.week
        let mins = days.map { stats.minutes(on: $0) }
        let peak = max(60, stats.dailyGoal)
        let total = mins.reduce(0, +)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("本周").font(.system(size: 12.5)).foregroundStyle(Self.sub612)
                Spacer()
                Text("\(total) 分钟").font(.system(size: 12.5, weight: .bold))
            }
            // 621 包周柱 justify-content:space-between：首柱贴左、末柱贴右、中间等距
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    if i > 0 { Spacer(minLength: 0) }
                    VStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(mins[i] > 0 ? Self.light612 : Self.accent612.opacity(0.15))
                            .frame(width: 6, height: max(4, 24 * min(1, CGFloat(mins[i]) / CGFloat(peak))))
                        Text(["一", "二", "三", "四", "五", "六", "日"][i])
                            .font(.system(size: 10))
                            .foregroundStyle(Color(red: 0.639, green: 0.565, blue: 0.486))
                    }
                    .frame(height: 36, alignment: .bottom)
                }
            }
            .padding(.top, 6)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("本周阅读共 \(total) 分钟")
    }

    private var streak612: some View {
        Text(stats.streak > 0
             ? "🔥 连续阅读 \(stats.streak) 天，今天读满 \(stats.dailyGoal) 分钟继续保持"
             : "🔥 开始连续阅读，今天读满 \(stats.dailyGoal) 分钟就算第 1 天")
            .font(.system(size: 12.5))
            .foregroundStyle(Self.accent612)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 22)
            .padding(.top, 10)
            .frame(height: 28, alignment: .topLeading)
    }

    // MARK: 区头 + 横排（包 .sec 19 衬线 / .hs 间距 12 / .tl 96×136 书名 13）

    private func section612(_ title: String, trailing: String, route: YUEShelfRoute) -> some View {
        NavigationLink(value: route) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(YUEPkg621.serif(19))
                Spacer()
                Text("\(trailing) ›")
                    .font(.system(size: 13))
                    .foregroundStyle(Self.sub612)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 12)
        .frame(height: 59, alignment: .top)
        .accessibilityLabel("\(title)，\(trailing)")
    }

    private func rail612(_ books: [YUEBook], source: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(books) { b in
                    NavigationLink(value: YUEZoom.route(b, source)) {
                        VStack(alignment: .leading, spacing: 0) {
                            cover612(b, width: 96, height: 136)
                                .bookZoomSource(YUEZoom.src(b.id, source), corner: 8)
                            Text(b.title)
                                .font(YUEPkg621.serif(13))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(width: 96, alignment: .leading)
                                .padding(.top, 7)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .lockedContextMenu {
                        Button { library.toggleFavorite(b) } label: {
                            Label(b.isFavorite ? "取消收藏" : "收藏",
                                  systemImage: b.isFavorite ? "heart.slash" : "heart")
                        }
                        Button(role: .destructive) { library.remove(b) } label: {
                            Label("从阅读库移除", systemImage: "trash")
                        }
                    }
                    .accessibilityLabel(b.author.isEmpty ? b.title : "\(b.title)，\(b.author)")
                }
            }
            .padding(.horizontal, 18)
        }
        .frame(height: 159)   // 621 包横排高 159（原 163）
    }

    /// 621 YUECover 已自带包 .cv 左4右8圆角+内高光+影，此处只定尺寸不叠 clip/影
    func cover612(_ b: YUEBook, width: CGFloat, height: CGFloat) -> some View {
        YUECover(book: b)
            .frame(width: width, height: height)
    }

    static func leftText612(_ m: Int) -> String {
        m >= 60 ? "\(m / 60) 小时 \(m % 60) 分" : "\(m) 分钟"
    }

    private var emptyCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical").font(.system(size: 46)).foregroundStyle(Self.accent612)
            Text("还没有电子书").font(.headline)
            Text("从「文件」导入，或到「文件源」里长按放电子书的文件夹，选「添加到阅读库」→「电子书」。支持 EPUB、PDF 和 TXT。")
                .font(.footnote)
                .foregroundStyle(Self.sub612)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button { importing = true } label: {
                    Label("从「文件」导入", systemImage: "folder")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                }
                .glass(in: Capsule(), interactive: true).hit44(4)   // 663 空态胶囊约36扩命中区
                Button { showWiFi = true } label: {
                    Label("Wi‑Fi 传书", systemImage: "wifi")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                }
                .glass(in: Capsule(), interactive: true).hit44(4)   // 663 空态胶囊约36扩命中区
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .yuePkgCard621()   // 621 平面卡去玻璃（空态钮的交互玻璃保留）
        .padding(.horizontal, 18)
    }
}
