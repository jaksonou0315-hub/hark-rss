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
    @State private var pendingRemove737: YUEBook?   // 737 长按移除先确认
    /// 导入后自动联网补全（与书架「＋」菜单同一 UserDefaults 键）
    @AppStorage("autoFetchMetadata") private var autoFetchMetadata = true

    static let ink612 = Color(red: 0.188, green: 0.157, blue: 0.125)      // #302820
    static let sub612 = Color(red: 0.553, green: 0.478, blue: 0.400)      // #8D7A66
    static let accent612 = Color(red: 0.596, green: 0.380, blue: 0.231)   // #98613B
    static let light612 = Color(red: 0.710, green: 0.541, blue: 0.333)    // #B58A55
    static let card612 = Color(red: 0.914, green: 0.863, blue: 0.784)     // #E9DCC8
    static let bg612 = Color(red: 0.957, green: 0.922, blue: 0.867)       // #F4EBDD

    var body: some View {
        ZStack(alignment: .topLeading) {
            if library.books.isEmpty {
                ScrollView(showsIndicators: false) {
                    emptyCard.padding(.top, 120).padding(.bottom, 26)
                }
                .background(EbookInk750.bg.ignoresSafeArea())
                .ignoresSafeArea(edges: .top)
            } else {
                // 750 整换：EbookHomeView750（头图/书架/最近/精选/分类），真实数据映射；
                // 右上三点接原菜单保导入等入口，阅读目标卡留分类下方，底栏用现有频道底栏
                EbookHomeView750(
                    recent: recentBooks733,
                    featured: featured750,
                    featuredTitle: library.favoriteBooks.isEmpty ? "书架书籍" : "我的收藏",
                    onShelf: { onOpenRoute613(.shelf) },
                    onBell: { withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu613 = true } },
                    onRead: onRead,
                    onSeeAllRecent: { onOpenRoute613(.continueReading) },
                    onSeeAllFeatured: { onOpenRoute613(library.favoriteBooks.isEmpty ? .shelf : .favorites) },
                    onCategory: { c in onOpenRoute613(c.filterIndex == 0 ? .shelf : .shelfFiltered(c.filterIndex)) },
                    onToggleFavorite: { library.toggleFavorite($0) },
                    onRemove: { pendingRemove737 = $0 },
                    footer750: { AnyView(goalCard733) })
            }
            topBar613
        }
        .foregroundStyle(Self.ink612)
        .dynamicTypeSize(.large)   // 750 字号锁定，不跟系统文字大小
        .toolbar(.hidden, for: .navigationBar)
        .environment(\.colorScheme, .light)
        .overlay {
            if showMenu613 {
                MusicSheet552(tint: Self.accent612, cream614: true, onClose: { closeMenu613() }) { menu613 }
                    .allowsHitTesting(showMenu613)   // 615 滑出动画期间行钮失效，防双推同页
            }
        }
        .modifier(YUEImportHandling(importing: $importing, showWiFi: $showWiFi))
        .sheet(isPresented: $editingGoal) { YUEGoalSettings().dynamicTypeSize(.large) }   // 726 fit 奶油底在 YUEGoalSettings 内统一
        .onAppear { library.objectWillChange.send() }
        .alert("从阅读库移除《\(pendingRemove737?.title ?? "")》？", isPresented: Binding(
            get: { pendingRemove737 != nil },
            set: { if !$0 { pendingRemove737 = nil } })) {
            Button("取消", role: .cancel) { pendingRemove737 = nil }
            Button("移除", role: .destructive) {
                if let b = pendingRemove737 { library.remove(b) }
                pendingRemove737 = nil
            }
        } message: {
            Text("只从阅读库移除，不删源文件。")
        }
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
                Text("共 \(library.shelfBookCount) 本 · 收藏 \(library.favoriteBooks.count) 本")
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

    // MARK: 750 数据映射（最近阅读 lastRead 倒序/精选收藏优先，阅读目标卡 733 保留）

    private var recentBooks733: [YUEBook] {
        library.books.filter { library.progress[$0.id]?.lastRead != nil }
            .sorted { (library.progress[$0.id]?.lastRead ?? .distantPast) > (library.progress[$1.id]?.lastRead ?? .distantPast) }
    }
    /// 750 书架书籍/我的收藏真实数据：收藏优先，否则书架书（无评分不造星级，不冒充精选）
    private var featured750: [YUEBook] {
        Array((library.favoriteBooks.isEmpty ? shelfBooks612 : library.favoriteBooks).prefix(12))
    }

    private var goalCard733: some View {
        YUEReadingGoalCard733(onEdit: { editingGoal = true },
                              onContinue: { if let b = recentBooks733.first ?? library.currentlyReading { onRead(b) } })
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
