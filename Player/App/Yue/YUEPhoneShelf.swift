import SwiftUI
import UniformTypeIdentifiers

// 1.23.444 电子书书架真入口按 414 定版图改（本地叠加，暂不出包）：
// 主页「继续阅读·全部 / 我的书架·更多」→ .shelf 管理模式（多选 / 筛选 / 排序 / 底部已选操作条），
// 「我的收藏·更多」→ .favorites 收藏模式（482：只列真收藏的书，按收藏时间倒序+时间筛选，
// 点书 zoom 进详情，长按取消收藏/移除；原 .recent 最近上架模式已删）。
// 奶油暖底 + 浅色 + 深棕字（621 起平面卡/胶囊，见下）；
// 无搜索标识（query 绑定保留兼容，进页清空、不使用），不加定版图底部菜单，
// 图中加入书单 / 移动 / 标签无真实功能，不做假按钮。
// 保留：Wi‑Fi 传书 / 自动补全、拖放导入、网格 ↔ 列表切换、长按从阅读库移除。
// 624 右上角整合：原网格/列表钮 + 加号菜单（文件导入/Wi‑Fi/自动补全）
// 改为单个三点钮 → 底部弹窗 fit（623 机制奶油主题）；加号与文件导入
// 入口取消（导入保留电子书首页三点），其余三功能进三点菜单不丢。
// 收藏模式同视图同顶栏，一并整合。
// 625 书架默认浏览模式：原 isManage（mode==.shelf）兼作选择模式，一进书架
// 就全选/已选/圆圈且点封面只勾选打不开书。拆 selecting625 独立状态默认关：
// 浏览点封面 zoom 进详情；选择只经三点菜单「选择书籍」/长按菜单进入，
// 底部条「完成」或三点菜单退出。收藏页原已默认浏览，同拆同入口。
// 1.23.458 书架里按钮/胶囊/封面都缩小：圆钮 44→36（hit44 保点击区）、全选胶囊 38→32、筛选胶囊 36→30、
// 网格 3 列→4 列（封面约 110×164→81×122）、列表封面 48×72→40×60、标题/字号/间距同步收一档。
// 621 批次对包（6/7.html）：噪点底 + 平面卡/胶囊（去玻璃折射）+ 包衬线字体；
// 全选 / 已选计数 / 删除条统一当前筛选口径。

/// 734 选择模式藏底栏（onSelectionModeChange 等效：书架回调→频道层底栏 hidden）
final class YUEBottomHide734: ObservableObject {
    static let shared = YUEBottomHide734()
    @Published var hidden = false
}

struct YUEPhoneShelf: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    @Binding var grid: Bool
    @Binding var query: String
    var mode: YUEShelfRoute = .shelf

    @State private var importing = false   // 624 本页无文件导入入口，仅 YUEImportHandling 拖放/进度共用
    @State private var showWiFi = false
    @State private var showMenu624 = false
    @State private var selected: Set<UUID> = []
    @State private var selecting625 = false   // 625 选择模式独立状态，默认浏览
    @State private var shelfFilter = 0
    @State private var favFilter = 0
    @State private var sort = 0
    @State private var confirmDelete = false
    @State private var pendingRemove737: YUEBook?   // 737 长按移除先确认
    @AppStorage("autoFetchMetadata") private var autoFetchMetadata = true

    // 614 按 6/7.html：墨 #302820、次字 #8D7A66、棕 #98613B、浅棕
    // #B58A55、卡 #E9DCC8、底 #F4EBDD；网格 3 列列距 14 行距 20。
    private static let ink = Color(red: 48/255, green: 40/255, blue: 32/255)
    private static let sub = Color(red: 141/255, green: 122/255, blue: 102/255)
    private static let amber = Color(red: 152/255, green: 97/255, blue: 59/255)
    private static let card614 = Color(red: 233/255, green: 220/255, blue: 200/255)
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)   // 734 代码列距12
    static let ink734 = Color(red: 0.169, green: 0.129, blue: 0.094)
    static let sub734 = Color(red: 0.420, green: 0.357, blue: 0.302)
    static let brown734 = Color(red: 0.545, green: 0.353, blue: 0.235)
    static let brownLite734 = Color(red: 0.604, green: 0.392, blue: 0.251)
    static let chipOn734 = Color(red: 0.431, green: 0.247, blue: 0.145)
    static let cream734 = Color(red: 0.984, green: 0.961, blue: 0.918)
    private let shelfFilters = ["全部", "在读", "已读", "想读"]   // 655 已读完→已读
    private let favFilters = ["全部", "本周收藏", "本月收藏", "更早"]
    private let sorts = ["书名", "作者", "最近阅读", "最近添加"]   // 655 四排序

    private var isManage: Bool { mode == .shelf }

    /// 621 已选计数口径与全选一致：只算当前筛选结果里选中的（切筛选不带出隐藏已选数，
    /// 删除条 / 取消选择也只作用于当前筛选的已选，其它筛选下的选择保留不动）
    private var selectedShownBooks: [YUEBook] { shown.filter { selected.contains($0.id) } }

    private var shown: [YUEBook] {
        isManage ? manageShown : favoritesShown
    }

    /// 管理：想读 = 进度 0，在读 0<p<0.99，已读完 p>=0.99；排序真实生效
    private var manageShown: [YUEBook] {
        let base = library.books.filter { b in
            let p = library.percent(of: b)
            switch shelfFilter {
            case 1: return p > 0 && p < 0.99
            case 2: return p >= 0.99
            case 3: return p == 0
            default: return true
            }
        }
        switch sort {
        case 1:
            return base.sorted {
                let c = $0.author.localizedStandardCompare($1.author)
                return c == .orderedSame
                    ? $0.title.localizedStandardCompare($1.title) == .orderedAscending
                    : c == .orderedAscending
            }
        case 2:   // 655 最近阅读：lastRead 倒序，没读过排后面按添加倒序
            return base.sorted {
                let a = library.progress[$0.id]?.lastRead
                let b = library.progress[$1.id]?.lastRead
                if let a, let b { return a > b }
                if a != nil { return true }
                if b != nil { return false }
                return $0.addedAt > $1.addedAt
            }
        case 3: return base.sorted { $0.addedAt > $1.addedAt }
        default:
            return base.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    /// 收藏：真收藏的书按收藏时间降序（favoriteBooks）；本周 / 本月按收藏时间区间，更早 = 本月之前
    private var favoritesShown: [YUEBook] {
        let cal = Calendar.current
        let now = Date()
        let week = cal.dateInterval(of: .weekOfYear, for: now)
        let month = cal.dateInterval(of: .month, for: now)
        return library.favoriteBooks.filter { b in
            let d = b.favoritedAt ?? b.addedAt
            switch favFilter {
            case 1: return week?.contains(d) ?? false
            case 2: return month?.contains(d) ?? false
            case 3: return month.map { d < $0.start } ?? false
            default: return true
            }
        }
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                if isManage {
                    hero734
                    stats734.padding(.horizontal, 16).padding(.top, -60)   // 736 代码统计卡压顶图 -60
                    HStack(spacing: 8) {
                        Text("我的书籍").font(YUEPkg621.serif(18)).foregroundStyle(Self.ink734)
                        if selecting625 {
                            Text("已选 \(selectedShownBooks.count) 本").font(.system(size: 13)).foregroundStyle(Self.sub734)
                            Spacer(minLength: 8)
                            selectAllButton   // 737 书架管理恢复全选（作用于当前筛选）
                        }
                    }
                    .padding(.horizontal, 16).padding(.top, 24)
                } else {
                    header
                }
                filterRow
                    .padding(.top, isManage ? 10 : 16)
                    .padding(.bottom, isManage ? 14 : 18)
                if shown.isEmpty {
                    emptyCard
                } else if grid {
                    gridBody
                } else {
                    listBody
                }
                if isManage { importCard734.padding(.horizontal, 16).padding(.top, 24) }
            }
            .padding(.top, isManage ? 0 : 66)
            .padding(.bottom, 130)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: isManage ? .top : [])
        .overlay(alignment: .top) {   // 626 返回/三点固定安全区顶+6、左右16，不随滚动
            HStack(spacing: 12) {
                Button { dismiss() } label: { topCircle("chevron.left", iconSize: 22) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回")
                Spacer(minLength: 0)
                Button { showMenu624 = true } label: { topCircle("ellipsis", iconSize: 20) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("更多")
            }
            .padding(.horizontal, 16).padding(.top, 6)
        }
        .background {
            if isManage { EbookPaperBackground736() }   // 736 纸色渐变页底，顶图下沿渐隐露出纸色
            else { EbookPaperBg720(image: BgImages467.ebookFav720) }   // 收藏页口径不变：03全页背景
        }
        .foregroundStyle(Self.ink)
        .overlay(alignment: .bottom) { selectionBar }
        .sheet(isPresented: $showMenu624) {   // 734 代码三点面板 height400 ultraThin
            VStack(spacing: 0) { menu624; Spacer(minLength: 0) }
                .padding(.horizontal, 20)
                .presentationDetents([.height(400)])
                .presentationCornerRadius(28)
                .presentationBackground(.ultraThinMaterial)
                .presentationDragIndicator(.visible)
        }
        .animation(.snappy(duration: 0.25), value: selected)
        .animation(.snappy(duration: 0.25), value: selecting625)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .environment(\.colorScheme, .light)
        .modifier(YUEImportHandling(importing: $importing, showWiFi: $showWiFi))
        .onAppear { if !query.isEmpty { query = "" } }
        .onDisappear { YUEBottomHide734.shared.hidden = false }   // 734 离页恢复底栏
        .alert("从阅读库移除已选的 \(selectedShownBooks.count) 本？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                for b in selectedShownBooks { library.remove(b); selected.remove(b.id) }
                setSelecting734(false)   // 734 移出后退出选择恢复底栏
            }
        } message: {
            Text("只从阅读库移除，不删源文件。")
        }
        .alert("从阅读库移除《\(pendingRemove737?.title ?? "")》？", isPresented: Binding(
            get: { pendingRemove737 != nil },
            set: { if !$0 { pendingRemove737 = nil } })) {
            Button("取消", role: .cancel) { pendingRemove737 = nil }
            Button("移除", role: .destructive) {
                if let b = pendingRemove737 { selected.remove(b.id); library.remove(b) }
                pendingRemove737 = nil
            }
        } message: {
            Text("只从阅读库移除，不删源文件。")
        }
    }

    // MARK: 页头：返回平面圆钮 + 衬线大标题 + 琥珀点 + 副题；右上单个三点钮（624）

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 8) {
                HStack(alignment: .top, spacing: 5) {   // 621 琥珀点间隙 5
                    Text(isManage ? "我的书架" : "我的收藏")
                        .font(YUEPkg621.serif(30))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Circle().fill(Color(red: 181/255, green: 138/255, blue: 85/255)).frame(width: 7, height: 7).padding(.top, 6)
                }
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if selecting625 { selectAllButton }
            }
            .padding(.top, 0)   // 626 标题距固定顶钮由内容上距54统一（原18在钮行下）
            Text(selecting625
                 ? "已选 \(selectedShownBooks.count) 本"
                 : isManage
                 ? "共 \(library.books.count) 本"
                 : "共 \(library.favoriteBooks.count) 本 · 按收藏时间排序")
                .font(.system(size: 13))
                .foregroundStyle(Self.sub)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 6)   // 615 包 .sub margin-top6（原10）
        }
        .padding(.horizontal, 16)   // 626 左右统一16
    }

    /// 621 顶钮平面圆：白 .45 底 + 1px 白 .8 描边 + 影 0/4/12 棕 .10（去玻璃）
    private func topCircle(_ systemName: String, iconSize: CGFloat) -> some View {
        Image(systemName: systemName)
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundStyle(Self.ink)
            .frame(width: isManage ? 44 : 42, height: isManage ? 44 : 42)
            .background { if isManage { Circle().fill(.ultraThinMaterial) } else { Circle().fill(.white.opacity(0.45)) } }
            .overlay { Circle().stroke(.white.opacity(0.8), lineWidth: 1) }
            .shadow(color: YUEPkg621.shadowBrown.opacity(0.10), radius: 6, x: 0, y: 4)
            .contentShape(Circle())
            .hit44(1)
    }

    /// 全选 / 取消全选：作用于当前筛选结果
    private var allShownSelected: Bool {
        !shown.isEmpty && shown.allSatisfy { selected.contains($0.id) }
    }

    private var selectAllButton: some View {
        Button {
            if allShownSelected {
                selected.subtract(shown.map { $0.id })
            } else {
                selected.formUnion(shown.map { $0.id })
            }
        } label: {
            Text(allShownSelected ? "取消全选" : "全选")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Self.amber)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background {
                    Capsule().fill(Self.card614)
                        .overlay { Capsule().stroke(Self.amber.opacity(0.35), lineWidth: 1) }
                }
                .shadow(color: YUEPkg621.shadowBrown.opacity(0.06), radius: 3, x: 0, y: 2)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hit44(6)
        .disabled(shown.isEmpty)
        .opacity(shown.isEmpty ? 0.45 : 1)
    }

    /// 624 三点底部弹窗（623 fit 奶油，同首页三点 614 规格：头图标 48
    /// 圆角 14、标题 20 衬线、组卡圆角 16 行高 52）：网格/列表切换、
    /// Wi‑Fi 传书、导入后联网补全开关。文件导入不在本页（首页三点保留）。
    @ViewBuilder private var menu624: some View {
        HStack(spacing: 12) {
            Image(systemName: isManage ? "books.vertical" : "heart")
                .font(.system(size: 22))
                .foregroundStyle(Self.amber)
                .frame(width: 48, height: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Self.card614))
            VStack(alignment: .leading, spacing: 3) {
                Text(isManage ? "我的书架" : "我的收藏").font(YUEPkg621.serif(20))
                Text(isManage ? "共 \(library.books.count) 本" : "共 \(library.favoriteBooks.count) 本")
                    .font(.system(size: 12.5)).foregroundStyle(Self.sub)
            }
            Spacer(minLength: 0)
            Button { showMenu624 = false } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color(red: 125/255, green: 106/255, blue: 87/255))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Self.ink.opacity(0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain).accessibilityLabel("关闭").hit44(7)   // 663 菜单关闭钮30扩命中区
        }
        .padding(.horizontal, 4).padding(.top, 24).padding(.bottom, 16)
        VStack(spacing: 0) {
            row624(selecting625 ? "退出选择" : "选择书籍", "checkmark.circle",
                   value: selecting625 ? "已选 \(selectedShownBooks.count) 本" : nil) {
                showMenu624 = false
                setSelecting734(!selecting625)
            }
            sep624
            row624(grid ? "列表显示" : "网格显示",
                   grid ? "list.bullet" : "square.grid.2x2",
                   value: grid ? "网格" : "列表") {
                grid.toggle()
                showMenu624 = false
            }
            sep624
            row624("Wi‑Fi 传书", "wifi", chevron: true) {
                showMenu624 = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { showWiFi = true }   // 734 WiFi接现有
            }
            sep624
            row624("导入后联网补全封面与简介", "sparkles",
                   value: autoFetchMetadata ? "开" : "关") {
                autoFetchMetadata.toggle()
            }
        }
        .yuePkgGroup621()
    }

    private var sep624: some View {
        Rectangle().fill(Self.ink.opacity(0.09)).frame(height: 1)
            .padding(.leading, 16).padding(.vertical, -0.5)
    }

    private func row624(_ title: String, _ icon: String, value: String? = nil,
                        chevron: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon).font(.system(size: 18))
                    .foregroundStyle(Self.amber).frame(width: 30, alignment: .leading)
                Text(title).font(.system(size: 16)).foregroundStyle(Self.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                if let value {
                    Text(value).font(.system(size: 13)).foregroundStyle(Self.sub).lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Self.sub).padding(.leading, 6)
                }
            }
            .padding(.horizontal, 16).frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 筛选胶囊（选中蜜桃/琥珀）+ 管理模式排序菜单

    private var filterRow: some View {
        HStack(spacing: 8) {
            if isManage {
                ForEach(shelfFilters.indices, id: \.self) { i in
                    filterCapsule(shelfFilters[i], on: shelfFilter == i) { shelfFilter = i }
                }
                Spacer(minLength: 4)
                sortMenu
            } else {
                ForEach(favFilters.indices, id: \.self) { i in
                    filterCapsule(favFilters[i], on: favFilter == i) { favFilter = i }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 16)
    }

    private func filterCapsule(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: isManage ? 14 : 15, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Self.cream734 : (isManage ? Self.sub734 : Color(white: 0.35)))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, isManage ? 16 : 14)
                .frame(height: isManage ? 36 : 34)
                .background {
                    if isManage && !on { Capsule().fill(.ultraThinMaterial) }
                    else { Capsule().fill(on ? Self.chipOn734 : Color.black.opacity(0.05)) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hit44(5)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }

    /// 655 排序缩成图标+两字，点开 623 fit 底部选择（原 Menu 下拉删）
    private var sortMenu: some View {
        Button { withAnimation(.snappy) { sort = (sort + 1) % sorts.count } } label: {   // 734 代码点按轮换排序
            HStack(spacing: 3) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 12, weight: .semibold))
                Text(sorts[sort])
                    .font(.system(size: 14))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(Color(white: 0.4))
            .frame(height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hit44(5)
        .accessibilityLabel("排序，当前\(sorts[sort])")
    }

    // MARK: 空态：平面卡

    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "books.vertical")
                .font(.system(size: 32))
                .foregroundStyle(Self.amber)
            Text(emptyTitle).font(YUEPkg621.serif(17))
            Text(emptyHint)
                .font(.footnote)
                .foregroundStyle(Self.sub)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .yuePkgCard621(radius: 16)   // 621 空态平面卡圆角 16
        .padding(.horizontal, 18)
        .padding(.top, 24)
    }

    private var emptyTitle: String {
        if library.books.isEmpty { return "还没有电子书" }
        if !isManage && library.favoriteBooks.isEmpty { return "还没有收藏" }
        return isManage ? "这个分类下还没有书" : "这个时间段还没有收藏的书"
    }

    private var emptyHint: String {
        if library.books.isEmpty {
            return "回电子书首页点三点菜单从「文件」导入，或点右上角三点用 Wi‑Fi 传书。支持 EPUB、PDF 和 TXT。"
        }
        if !isManage && library.favoriteBooks.isEmpty {
            return "在书架长按一本书点「收藏」，或进书籍详情点心形，这里就会出现。"
        }
        return isManage ? "换个筛选看看，或回电子书首页三点菜单导入新书。" : "换个时间段看看，或在书架长按一本书收藏。"
    }

    // MARK: 网格：3 列 2:3 封面（YUECover 自带 clip/高光/影），书名作者单行省略

    private var gridBody: some View {
        LazyVGrid(columns: cols, spacing: 20) {
            ForEach(shown) { b in
                if selecting625 {
                    Button { toggle(b) } label: { gridCell(b) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenuItems(b) }
                        .accessibilityLabel("\(b.title)，\(selected.contains(b.id) ? "已选" : "未选")")
                        .accessibilityAddTraits(selected.contains(b.id) ? AccessibilityTraits.isSelected : AccessibilityTraits())
                } else {
                    NavigationLink(value: YUEZoom.route(b, isManage ? "yshelfgrid625" : "yfavgrid")) { gridCell(b) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenuItems(b) }
                        .accessibilityLabel(b.title)
                }
            }
        }
        .padding(.horizontal, 18)
    }

    private func gridCell(_ b: YUEBook) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cover(b)
                .overlay(alignment: .topTrailing) {
                    if selecting625 { selectMark(selected.contains(b.id)).padding(6) }
                }
            Text(b.title)
                .font(YUEPkg621.serif(isManage ? 14 : 14.5))
                .foregroundStyle(Self.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 8)
            Text(isManage ? status734(b) : authorLine(b))
                .font(.system(size: 12))
                .foregroundStyle(isManage ? Self.sub734 : Self.sub)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 2)
            if !isManage {
                Text(favLine(b))
                    .font(.system(size: 12))
                    .foregroundStyle(Color(red: 181/255, green: 138/255, blue: 85/255))
                    .lineLimit(1)
                    .padding(.top, 2)
            }
        }
        .contentShape(Rectangle())
    }

    /// 2:3 封面（clip 左4右8 + 内高光 + 影 YUECover 自带，外层不再叠）；收藏模式带 zoom 来源
    private func cover(_ b: YUEBook) -> some View {
        let base = Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay { YUECover(book: b) }
        return Group {
            if selecting625 {
                base
            } else {
                base.bookZoomSource(YUEZoom.src(b.id, isManage ? "yshelfgrid625" : "yfavgrid"), corner: 8)
            }
        }
    }

    /// 选中圈：未选按包 22 / 1.6 白描边 / 底 rgba(48,32,20,.18) / 影 0/1/4 黑 .2；
    /// 选中态保留功能样式（琥珀实心勾 + 白底）
    @ViewBuilder private func selectMark(_ on: Bool) -> some View {
        if on {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(Self.amber)
                .background(Circle().fill(.white).padding(1))
                .shadow(color: .black.opacity(0.20), radius: 2, y: 1)
                .accessibilityHidden(true)
        } else {
            Circle()
                .fill(Color(red: 48/255, green: 32/255, blue: 20/255).opacity(0.18))
                .overlay { Circle().stroke(.white, lineWidth: 1.6) }
                .frame(width: 22, height: 22)
                .shadow(color: .black.opacity(0.20), radius: 2, y: 1)
                .accessibilityHidden(true)
        }
    }

    // MARK: 列表：平面行卡；管理行左选中圈多选，收藏点进详情 zoom

    private var listBody: some View {
        LazyVStack(spacing: 8) {
            ForEach(shown) { b in
                if selecting625 {
                    Button { toggle(b) } label: { listRow(b) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenuItems(b) }
                        .accessibilityLabel("\(b.title)，\(selected.contains(b.id) ? "已选" : "未选")")
                        .accessibilityAddTraits(selected.contains(b.id) ? AccessibilityTraits.isSelected : AccessibilityTraits())
                } else {
                    NavigationLink(value: YUEZoom.route(b, isManage ? "yshelflist625" : "yfavlist")) { listRow(b) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenuItems(b) }
                        .accessibilityLabel(b.title)
                }
            }
        }
        .padding(.horizontal, 18)
    }

    private func listRow(_ b: YUEBook) -> some View {
        HStack(spacing: 10) {
            if selecting625 { selectMark(selected.contains(b.id)) }
            listCover(b)
            VStack(alignment: .leading, spacing: 4) {
                Text(b.title)
                    .font(YUEPkg621.serif(14))
                    .foregroundStyle(Self.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(listSub(b))
                    .font(.caption)
                    .foregroundStyle(Self.sub)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if isManage || selecting625 {
                Text(library.percentLabel(of: b))
                    .font(.caption)
                    .foregroundStyle(Self.amber)
                    .lineLimit(1)
            } else {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Self.sub.opacity(0.7))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .yuePkgCard621(radius: 16)   // 621 列表行平面卡去玻璃
        .contentShape(Rectangle())
    }

    @ViewBuilder private func listCover(_ b: YUEBook) -> some View {
        // 621 删外层书脊条 + 黑影 + clip r5：YUECover 自带 clip 左4右8 + 内高光 + 包影
        let base = YUECover(book: b)
            .frame(width: 40, height: 60)
        if selecting625 {
            base
        } else {
            base.bookZoomSource(YUEZoom.src(b.id, isManage ? "yshelflist625" : "yfavlist"), corner: 8)   // 621 随 YUECover 右圆角 8
        }
    }

    private func listSub(_ b: YUEBook) -> String {
        if isManage {
            if !b.author.isEmpty { return library.metaLabel(of: b) }
            let size = b.format == .pdf ? "\(b.pageCount ?? 0) 页" : "\(b.chapters.count) 章"
            return b.format == .txt ? size : size + " · " + b.format.displayName
        }
        let author = b.author.isEmpty ? "" : b.author + " · "
        return author + favLine(b)
    }

    private func authorLine(_ b: YUEBook) -> String {
        b.author.isEmpty ? "未知作者" : b.author   // 621 网格第二行；收藏页日期行另行保留
    }

    private func favLine(_ b: YUEBook) -> String {
        let c = Calendar.current.dateComponents([.month, .day], from: b.favoritedAt ?? b.addedAt)
        return "\(c.month ?? 1)月\(c.day ?? 1)日 收藏"
    }

    private func toggle(_ b: YUEBook) {
        withAnimation(.snappy(duration: 0.2)) {
            if selected.contains(b.id) { selected.remove(b.id) } else { selected.insert(b.id) }
        }
    }

    /// 长按菜单（482）：收藏/取消收藏 + 从阅读库移除；收藏页取消收藏后该书即时离开列表
    @ViewBuilder private func bookMenuItems(_ b: YUEBook) -> some View {
        Button {
            setSelecting734(true)
            selected.insert(b.id)
        } label: {
            Label("选择书籍", systemImage: "checkmark.circle")
        }
        let fav = library.books.first { $0.id == b.id }?.isFavorite ?? b.isFavorite
        Button { library.toggleFavorite(b) } label: {
            Label(fav ? "取消收藏" : "收藏", systemImage: fav ? "heart.slash" : "heart")
        }
        Button(role: .destructive) {
            pendingRemove737 = b   // 737 先确认，不立即删
        } label: {
            Label("从阅读库移除", systemImage: "trash")
        }
    }

    // MARK: 底部悬浮已选操作平面条（仅管理模式有选中时）

    @ViewBuilder private var selectionBar: some View {
        if selecting625 {
            HStack(spacing: 14) {
                Text("已选 \(selectedShownBooks.count) 本")
                    .font(.footnote)
                    .foregroundStyle(Self.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Button { selected.subtract(shown.map { $0.id }) } label: {   // 只清当前筛选已选
                    VStack(spacing: 3) {
                        Image(systemName: "xmark.circle").font(.system(size: 17))
                        Text("取消选择").font(.caption2)
                    }
                    .foregroundStyle(Self.ink)
                    .frame(minWidth: 46, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if isManage {
                    Button(role: .destructive) { confirmDelete = true } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "trash").font(.system(size: 17))
                            Text("删除").font(.caption2)
                        }
                        .foregroundStyle(.red)
                        .frame(minWidth: 46, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedShownBooks.isEmpty)
                    .opacity(selectedShownBooks.isEmpty ? 0.4 : 1)
                    .accessibilityLabel("删除已选的 \(selectedShownBooks.count) 本")
                } else {
                    Button {
                        for b in selectedShownBooks { library.toggleFavorite(b) }
                        selected.removeAll()
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "heart.slash").font(.system(size: 17))
                            Text("取消收藏").font(.caption2)
                        }
                        .foregroundStyle(Self.ink)
                        .frame(minWidth: 52, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedShownBooks.isEmpty)
                    .opacity(selectedShownBooks.isEmpty ? 0.4 : 1)
                }
                Button {
                    setSelecting734(false)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold))
                        Text("完成").font(.caption2)
                    }
                    .foregroundStyle(Self.amber)
                    .frame(minWidth: 46, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("退出选择模式")
            }
            .padding(.horizontal, 14)
            .frame(height: 64)
            .background(.ultraThinMaterial, in: Capsule())   // 734 代码选择玻璃条替底栏位置
            .overlay { Capsule().stroke(.white.opacity(0.7), lineWidth: 0.5) }
            .shadow(color: .brown.opacity(0.15), radius: 14, y: 6)
            .padding(.horizontal, 12)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}


// MARK: - 734/736 书架顶图与选择（737 移入 extension，修复结构体外顶层成员编译错误）
extension YUEPhoneShelf {
    // MARK: 734 书架重做（用户代码；736 shelf_hero 改书房猫图顶图300，cover_=真实封面，samples换真实书单）
    // 736 书房顶图（用户 EbookHero 代码）：书架 height 300，猫图铺满顶状态栏、
    // 左上提亮、下沿渐隐露纸色；标题按代码 Songti SC 30 bold + 副题 15，
    // content 内再 padding.top 40（共用件已给左右20/顶safeTop+64），统计卡压 -60。
    private var hero734: some View {
        EbookHero736(height: 300) {
            VStack(alignment: .leading, spacing: 8) {
                Text("我的书架")
                    .font(.custom("Songti SC", size: 30).weight(.bold))
                    .foregroundStyle(Self.ink734)
                Text("阅读，点亮生活")
                    .font(.system(size: 15))
                    .foregroundStyle(Self.sub734)
            }
            .padding(.top, 40)
            .shadow(color: Color(red: 1, green: 0.97, blue: 0.93).opacity(0.9), radius: 6)
        }
    }

    private var stats734: some View {
        HStack(spacing: 0) {
            stat734(icon: "book", value: library.books.count, label: "全部书籍")
            Rectangle().fill(Self.sub734.opacity(0.2)).frame(width: 0.5, height: 36)
            stat734(icon: "bookmark", value: library.books.filter { library.progress[$0.id]?.lastRead != nil }.count, label: "最近阅读")
        }
        .padding(.vertical, 14).glass733(20)
    }

    private func stat734(icon: String, value: Int, label: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 22)).foregroundStyle(Self.brown734)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(value)").font(.system(size: 20, weight: .bold)).monospacedDigit().foregroundStyle(Self.ink734)
                Text(label).font(.system(size: 12)).foregroundStyle(Self.sub734)
            }
        }.frame(maxWidth: .infinity)
    }

    private var importCard734: some View {
        Button { importing = true } label: {   // 734 导入接现有fileImporter
            HStack(spacing: 12) {
                Image(systemName: "book.and.wrench").symbolRenderingMode(.monochrome)
                    .font(.system(size: 17, weight: .medium)).foregroundStyle(Self.cream734)
                    .frame(width: 40, height: 40)
                    .background(LinearGradient(colors: [Self.brownLite734, Self.brown734], startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("导入书籍").font(.system(size: 16, weight: .semibold)).foregroundStyle(Self.ink734)
                    Text("支持 EPUB、PDF、TXT 等格式").font(.system(size: 12)).foregroundStyle(Self.sub734)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Self.sub734)
            }
            .padding(14).glass733(18).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func status734(_ b: YUEBook) -> String {
        let p = library.percent(of: b)
        if p >= 0.99 { return "已读完" }
        return p > 0 ? "已读 \(Int(p * 100))%" : "未读"
    }

    /// 734 onSelectionModeChange：选择模式藏底栏，退出恢复
    private func setSelecting734(_ on: Bool) {
        withAnimation(.snappy) {
            selecting625 = on
            if !on { selected.removeAll() }
        }
        YUEBottomHide734.shared.hidden = on
    }
}

// MARK: - 导入相关（拖放 / 文件导入 / 失败提示 / 进度 / Wi‑Fi 传书），iPhone 书架页与主页共用

struct YUEImportHandling: ViewModifier {
    @EnvironmentObject var library: YUELibrary
    @Binding var importing: Bool
    @Binding var showWiFi: Bool
    @State private var importError: String?

    func body(content: Content) -> some View {
        alerts(intake(content))
            .overlay(alignment: .bottom) { progressBadge }
            .animation(.easeOut(duration: 0.2), value: library.importingCount)
            .sheet(isPresented: $showWiFi) { YUEWiFiTransferView().sheetSize623(.fixed) } // 608 无档位短列表补三分之一可上拉
    }

    /// 从「文件」或其他 App 拖 TXT / EPUB / PDF 进来即可导入；文件导入入口在电子书首页三点菜单（624 书架页取消）
    private func intake<V: View>(_ v: V) -> some View {
        v.dropDestination(for: URL.self) { urls, _ in
            let ok = urls.filter { YUELibrary.isSupported($0) }
            library.importBooks(ok)
            return !ok.isEmpty
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .epub, .pdf],
                      allowsMultipleSelection: true) { r in
            do { library.importBooks(try r.get()) }
            catch { importError = error.localizedDescription }
        }
    }

    private var failed: Binding<Bool> {
        Binding(get: { importError != nil || library.importError != nil },
                set: { if !$0 { importError = nil; library.importError = nil } })
    }

    private func alerts<V: View>(_ v: V) -> some View {
        v.alert("导入失败", isPresented: failed) {
            Button("好") { importError = nil; library.importError = nil }
        } message: {
            Text(importError ?? library.importError ?? "")
        }
    }

    @ViewBuilder private var progressBadge: some View {
        if library.importingCount > 0 {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在导入 \(library.importingCount) 本…").font(.footnote)
            }
            .foregroundStyle(Color(red: 0.23, green: 0.16, blue: 0.11))
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background { Capsule().fill(.white.opacity(0.45)) }
            .glass(in: Capsule())
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
