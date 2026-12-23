import SwiftUI
import UniformTypeIdentifiers

// 1.23.754 我的书架按用户新版 EbookShelfView 代码整换 753（只改页面设计，不加新功能）：
// 头图复用首页 ebook_hero（BgImages467.ebookHero750）上移44、230pt以下渐隐纯底色，
// 标题行与返回/更多同行随内容滚动（无底框）、全部书籍/最近阅读两数字、我的书籍、
// 全部/在读/已读/想读筛选、排序点按轮换、三列书格（封面92×128、列距29、边距28、
// 书名14、已读%12）；收藏页口径不变（仍104×156）；依赖 750 EbookInk750/EbookSize750/EbookText750/S750/
// card750/BookCover750 不重复定义；390 等比缩放、字号锁定 dynamicTypeSize(.large)、
// 不含底栏（用 App 现有频道底栏，选择模式藏底栏同 734）。
// 筛选/排序/加载逻辑与书模型不动：沿用原 shelfFilter Int 状态与 manageShown 口径，
// 用户文件里的 ShelfFilter 枚举不引入。真实功能保留在三点菜单：选择书籍/网格↔列表/
// 导入书籍/Wi-Fi 传书/导入后联网补全；长按收藏/移除二次确认、选择玻璃条、全选保留。
// 收藏页（原同文件 .favorites）口径不变：03 全页背景、收藏时间筛选、取消收藏，
// 随旧书架文件删除一并迁入本文件。旧 YUEPhoneShelf.swift 已删。

/// 734 藏频道底栏（书架选择模式/详情页→频道层底栏 hidden；753 随旧文件迁入）。
/// 引用计数：详情↔作者↔详情嵌套、书架选择模式下推详情时，多层同时要求藏底栏，
/// 任一层 onDisappear 直接置 false 会把底栏放出来悬在上层页下；改为 acquire/release
/// 配对（每层用自己的 held 标记防重复），计数归零才恢复。
final class YUEBottomHide734: ObservableObject {
    static let shared = YUEBottomHide734()
    @Published private(set) var hidden = false
    private var count = 0
    func acquire() { count += 1; hidden = true }
    func release() { count = max(0, count - 1); hidden = count > 0 }
}

struct EbookShelfView753: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    @Binding var grid: Bool
    @Binding var query: String
    var mode: YUEShelfRoute = .shelf

    @State private var importing = false
    @State private var showWiFi = false
    @State private var showMenu = false
    @State private var selected: Set<UUID> = []
    @State private var selecting = false
    @State private var shelfFilter: Int
    @State private var heldBottomHide = false   // 本页是否已 acquire 藏底栏（选择模式）

    init(grid: Binding<Bool>, query: Binding<String>, mode: YUEShelfRoute = .shelf) {
        _grid = grid
        _query = query
        self.mode = mode
        _shelfFilter = State(initialValue: mode.initialShelfFilter)
    }
    @State private var favFilter = 0
    @State private var sort = 0
    @State private var confirmDelete = false
    @State private var pendingRemove: YUEBook?
    @AppStorage("autoFetchMetadata") private var autoFetchMetadata = true

    private let shelfFilters = ["全部", "在读", "已读", "想读"]
    private let favFilters = ["全部", "本周收藏", "本月收藏", "更早"]
    private let sorts = ["书名", "作者", "最近阅读", "最近添加"]

    private var isManage: Bool { mode.isShelfManage }
    private var selectedShownBooks: [YUEBook] { shown.filter { selected.contains($0.id) } }
    private var shown: [YUEBook] { isManage ? manageShown : favoritesShown }

    /// 原筛选/排序口径不动：想读=进度0，在读0<p<0.99，已读p>=0.99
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
        case 2:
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
        ZStack(alignment: .top) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if isManage {
                        hero
                    } else {
                        favHeader.padding(.top, S750(110))
                    }
                    filterBar.padding(.top, S750(isManage ? 12 : 14))
                    Group {
                        if shown.isEmpty {
                            emptyCard
                        } else if grid {
                            gridBody
                        } else {
                            listBody
                        }
                    }
                    .padding(.top, S750(18))
                }
                .padding(.bottom, EbookSize750.contentBottomInset)
                .frame(maxWidth: 640, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .background {
                if isManage { EbookInk750.bg.ignoresSafeArea() }
                else { EbookPaperBg720(image: BgImages467.ebookFav720) }
            }
            // 返回/三点固定不随内容滚（标题仍在 hero 里随滚，位置不变）
            fixedTopButtons
        }
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(.light)
        .dynamicTypeSize(.large)
        .overlay(alignment: .bottom) { selectionBar }
        .sheet(isPresented: $showMenu) {
            // 三点菜单走 623 fit（高度贴内容），不再手写 400 定高
            VStack(spacing: 0) { menu }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
                .dynamicTypeSize(.large)
                .sheetSize623(.fit) { Rectangle().fill(.ultraThinMaterial).ignoresSafeArea() }
        }
        .animation(.snappy(duration: 0.25), value: selected)
        .animation(.snappy(duration: 0.25), value: selecting)
        .modifier(YUEImportHandling(importing: $importing, showWiFi: $showWiFi))
        .onAppear {
            if !query.isEmpty { query = "" }
            if selecting && !heldBottomHide { YUEBottomHide734.shared.acquire(); heldBottomHide = true }
        }
        .onDisappear {
            // 推详情时本页 disappear 先 release、详情 acquire 顶上；真退出时计数归零恢复底栏
            if heldBottomHide { YUEBottomHide734.shared.release(); heldBottomHide = false }
        }
        .alert("从阅读库移除已选的 \(selectedShownBooks.count) 本？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                for b in selectedShownBooks { library.remove(b); selected.remove(b.id) }
                setSelecting(false)
            }
        } message: { Text("只从阅读库移除，不删源文件。") }
        .alert("从阅读库移除《\(pendingRemove?.title ?? "")》？", isPresented: Binding(
            get: { pendingRemove != nil },
            set: { if !$0 { pendingRemove = nil } })) {
            Button("取消", role: .cancel) { pendingRemove = nil }
            Button("移除", role: .destructive) {
                if let b = pendingRemove { selected.remove(b.id); library.remove(b) }
                pendingRemove = nil
            }
        } message: { Text("只从阅读库移除，不删源文件。") }
    }

    // MARK: 头图 + 标题 + 两个数字 + 我的书籍（用户代码数值）
    private var hero: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                Group {
                    if let img = BgImages467.ebookHero750 {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        EbookInk750.tile
                    }
                }
                .frame(width: w, height: w * HeroMetrics750.imageAspect, alignment: .top)
                .clipped()
                .offset(y: -HeroMetrics750.imageShift)      // 和首页一致
                // 230pt 以下渐变成纯底色，“我的书籍”和筛选不会压在桌子纹理上
                .overlay(alignment: .top) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: HeroMetrics750.fadeStart)
                        LinearGradient(colors: [EbookInk750.bg.opacity(0), EbookInk750.bg],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: HeroMetrics750.fadeLength)
                        EbookInk750.bg
                    }
                }
                // 标题后面一层左浓右淡的奶油光晕，文字在任何背景上都清楚（两页一致）
                .overlay(alignment: .topLeading) {
                    LinearGradient(colors: [EbookInk750.bg.opacity(0.7), EbookInk750.bg.opacity(0)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: S750(300), height: S750(120))
                        .blur(radius: S750(10))
                        .offset(y: S750(60))
                }

                // 标题行随内容滚动；返回/三点钮在 fixedTopButtons 固定层，左右留 40 占位保标题位置
                heroTitleRow
                    .frame(width: w)

                statsCard
                    .padding(.horizontal, EbookSize750.margin)
                    .offset(y: HeroMetrics750.shelfTop)   // 和首页书架卡同一位置

                HStack(spacing: S750(8)) {
                    Text("我的书籍")
                        .font(EbookText750.section)
                        .foregroundStyle(EbookInk750.primary)
                    if selecting {
                        Text("已选 \(selectedShownBooks.count) 本")
                            .font(EbookText750.meta)
                            .foregroundStyle(EbookInk750.secondary)
                        Spacer(minLength: S750(8))
                        selectAllButton
                    }
                }
                .padding(.horizontal, EbookSize750.margin)
                .offset(y: S750(288))
            }
            .frame(width: w, alignment: .topLeading)
        }
        .frame(height: S750(316))
    }

    private var statsCard: some View {
        HStack(spacing: 0) {
            statItem(icon: "book", value: library.shelfBookCount, label: "全部书籍") {
                withAnimation(.snappy) { shelfFilter = 0 }
            }
            Rectangle().fill(EbookInk750.border).frame(width: 1, height: S750(36))
            statItem(icon: "bookmark",
                     value: library.books.filter { !library.isSample($0) && library.progress[$0.id]?.lastRead != nil }.count,
                     label: "最近阅读") {
                // 点按生效：先回全部筛选再按最近阅读排，否则在已读/想读筛选下点了看不出变化
                withAnimation(.snappy) { shelfFilter = 0; sort = 2 }
            }
        }
        .frame(height: HeroMetrics750.shelfHeight)
        .card750(radius: S750(20))
    }

    private func statItem(icon: String, value: Int, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: S750(12)) {
                Image(systemName: icon)
                    .font(.system(size: S750(22), weight: .medium))
                    .foregroundStyle(EbookInk750.accent)
                    .frame(width: S750(28))
                VStack(alignment: .leading, spacing: S750(2)) {
                    Text("\(value)")
                        .font(.system(size: S750(22), weight: .bold))
                        .foregroundStyle(EbookInk750.primary)
                    Text(label)
                        .font(EbookText750.meta)
                        .foregroundStyle(EbookInk750.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, S750(22))
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var favHeader: some View {
        VStack(alignment: .leading, spacing: S750(6)) {
            HStack(spacing: S750(8)) {
                Text("我的收藏")
                    .font(.system(size: S750(28), weight: .bold, design: .serif))
                    .foregroundStyle(EbookInk750.primary)
                if selecting {
                    Spacer(minLength: S750(8))
                    selectAllButton
                }
            }
            Text(selecting ? "已选 \(selectedShownBooks.count) 本"
                 : "共 \(library.favoriteBooks.count) 本 · 按收藏时间排序")
                .font(EbookText750.meta)
                .foregroundStyle(EbookInk750.secondary)
        }
        .padding(.horizontal, EbookSize750.margin)
    }

    // MARK: 筛选 + 排序
    private var filterBar: some View {
        HStack(spacing: S750(8)) {
            if isManage {
                ForEach(shelfFilters.indices, id: \.self) { i in
                    filterCapsule(shelfFilters[i], on: shelfFilter == i, fixed: true) { shelfFilter = i }
                }
                Spacer(minLength: 0)
                Button { withAnimation(.snappy) { sort = (sort + 1) % sorts.count } } label: {
                    HStack(spacing: S750(4)) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: S750(12), weight: .semibold))
                        Text(sorts[sort])
                    }
                    .font(.system(size: S750(14)))
                    .foregroundStyle(EbookInk750.tertiary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("排序，当前\(sorts[sort])")
            } else {
                ForEach(favFilters.indices, id: \.self) { i in
                    filterCapsule(favFilters[i], on: favFilter == i, fixed: false) { favFilter = i }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, EbookSize750.margin)
    }

    private func filterCapsule(_ title: String, on: Bool, fixed: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: S750(14), weight: on ? .semibold : .regular))
                .foregroundStyle(on ? EbookInk750.onAccent : EbookInk750.secondary)
                .lineLimit(1)
                .frame(width: fixed ? S750(56) : nil, height: S750(32))
                .padding(.horizontal, fixed ? 0 : S750(14))
                .background(on ? EbookInk750.accent : EbookInk750.tile, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }

    // MARK: 三列书格（书架按设计稿 92×3 + 29×2 = 334，左右各 28；收藏页不变）
    private var coverSize: CGSize {
        isManage ? CGSize(width: S750(92), height: S750(128)) : EbookSize750.featuredCover
    }
    private var columns: [GridItem] {
        Array(repeating: GridItem(.fixed(coverSize.width),
                                  spacing: isManage ? S750(29) : EbookSize750.featuredSpacing,
                                  alignment: .top), count: 3)
    }

    private var gridBody: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: S750(isManage ? 22 : 20)) {
            ForEach(shown) { b in
                if selecting {
                    Button { toggle(b) } label: { shelfItem(b) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenuItems(b) }
                        .accessibilityLabel("\(b.title)，\(selected.contains(b.id) ? "已选" : "未选")")
                } else {
                    NavigationLink(value: YUEZoom.route(b, isManage ? "yshelfgrid625" : "yfavgrid")) { shelfItem(b) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenuItems(b) }
                        .accessibilityLabel(b.title)
                }
            }
        }
        .padding(.horizontal, isManage ? S750(28) : EbookSize750.margin)
    }

    private func shelfItem(_ b: YUEBook) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                if b.coverFile == nil {
                    RoundedRectangle(cornerRadius: EbookSize750.coverRadius, style: .continuous)
                        .fill(LinearGradient(colors: [EbookInk750.card, EbookInk750.tile],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay(
                            Text(b.title)
                                .font(.system(size: S750(15), weight: .semibold, design: .serif))
                                .foregroundStyle(EbookInk750.secondary)
                                .multilineTextAlignment(.center)
                                .padding(S750(10))
                        )
                        .overlay(RoundedRectangle(cornerRadius: EbookSize750.coverRadius, style: .continuous)
                            .strokeBorder(EbookInk750.border, lineWidth: 1))
                        .frame(width: coverSize.width, height: coverSize.height)
                        .shadow(color: EbookInk750.shadow, radius: S750(6), y: S750(3))
                } else {
                    BookCover750(book: b, size: coverSize)
                        .bookZoomSource(YUEZoom.src(b.id, isManage ? "yshelfgrid625" : "yfavgrid"), corner: 8)
                }
                if selecting { selectMark(selected.contains(b.id)).padding(S750(6)) }
            }
            Text(b.title)
                .font(isManage ? .system(size: S750(14), weight: .semibold) : EbookText750.bookTitle)
                .foregroundStyle(EbookInk750.primary)
                .lineLimit(1)
                .padding(.top, S750(isManage ? 8 : 10))
            Text(isManage ? statusText(b) : favLine(b))
                .font(isManage ? .system(size: S750(12)) : EbookText750.meta)
                .foregroundStyle(EbookInk750.secondary)
                .lineLimit(1)
                .padding(.top, S750(2))
        }
        .frame(width: coverSize.width, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func statusText(_ b: YUEBook) -> String {
        let p = Int((library.percent(of: b) * 100).rounded())
        return p > 0 ? "已读 \(p)%" : "未读"
    }

    private func favLine(_ b: YUEBook) -> String {
        let c = Calendar.current.dateComponents([.month, .day], from: b.favoritedAt ?? b.addedAt)
        return "\(c.month ?? 1)月\(c.day ?? 1)日 收藏"
    }

    // MARK: 列表（网格↔列表切换保留）
    private var listBody: some View {
        LazyVStack(spacing: S750(8)) {
            ForEach(shown) { b in
                if selecting {
                    Button { toggle(b) } label: { listRow(b) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenuItems(b) }
                } else {
                    NavigationLink(value: YUEZoom.route(b, isManage ? "yshelflist625" : "yfavlist")) { listRow(b) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenuItems(b) }
                }
            }
        }
        .padding(.horizontal, EbookSize750.margin)
    }

    private func listRow(_ b: YUEBook) -> some View {
        HStack(spacing: S750(12)) {
            if selecting { selectMark(selected.contains(b.id)) }
            BookCover750(book: b, size: CGSize(width: S750(40), height: S750(60)))
            VStack(alignment: .leading, spacing: S750(4)) {
                Text(b.title)
                    .font(EbookText750.bookTitle)
                    .foregroundStyle(EbookInk750.primary)
                    .lineLimit(1)
                Text(b.author.isEmpty ? "未知作者" : b.author)
                    .font(EbookText750.meta)
                    .foregroundStyle(EbookInk750.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: S750(4))
            Text(isManage ? statusText(b) : favLine(b))
                .font(EbookText750.meta)
                .foregroundStyle(EbookInk750.accent)
                .lineLimit(1)
        }
        .padding(S750(10))
        .card750(radius: S750(16))
        .contentShape(Rectangle())
    }

    private var emptyCard: some View {
        VStack(spacing: S750(10)) {
            Image(systemName: "books.vertical")
                .font(.system(size: S750(32)))
                .foregroundStyle(EbookInk750.accent)
            Text(emptyTitle)
                .font(.system(size: S750(17), weight: .semibold, design: .serif))
                .foregroundStyle(EbookInk750.primary)
            Text(emptyHint)
                .font(EbookText750.meta)
                .foregroundStyle(EbookInk750.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(S750(24))
        .frame(maxWidth: .infinity)
        .card750(radius: S750(16))
        .padding(.horizontal, EbookSize750.margin)
    }

    private var emptyTitle: String {
        if library.books.isEmpty { return "还没有电子书" }
        if !isManage && library.favoriteBooks.isEmpty { return "还没有收藏" }
        return isManage ? "这个分类下还没有书" : "这个时间段还没有收藏的书"
    }

    private var emptyHint: String {
        if library.books.isEmpty {
            return "点右上角三点导入书籍或用 Wi-Fi 传书。支持 EPUB、PDF 和 TXT。"
        }
        if !isManage && library.favoriteBooks.isEmpty {
            return "在书架长按一本书点「收藏」，或进书籍详情点星，这里就会出现。"
        }
        return isManage ? "换个筛选看看，或点右上角三点导入新书。" : "换个时间段看看，或在书架长按一本书收藏。"
    }

    // MARK: 顶部：标题随滚（hero 内），返回/三点固定层不随滚，初始位置与原设计一致
    private var heroTitleRow: some View {
        HStack(alignment: .center, spacing: S750(12)) {
            Color.clear.frame(width: S750(40), height: S750(40))
            VStack(alignment: .leading, spacing: S750(4)) {
                Text("我的书架")
                    .font(.system(size: S750(24), weight: .bold, design: .serif))
                    .foregroundStyle(EbookInk750.primary)
                Text("阅读，点亮生活")
                    .font(.system(size: S750(13)))
                    .foregroundStyle(EbookInk750.secondary)
            }
            Spacer()
            Color.clear.frame(width: S750(40), height: S750(40))
        }
        .padding(.horizontal, S750(16))
        .padding(.top, S750(64))
    }

    private var fixedTopButtons: some View {
        HStack(alignment: .center, spacing: S750(12)) {
            circleButton("chevron.left") { dismiss() }
                .accessibilityLabel("返回")
            Spacer()
            circleButton("ellipsis") { showMenu = true }
                .accessibilityLabel("更多")
        }
        .padding(.horizontal, S750(16))
        .padding(.top, S750(isManage ? 64 : 60))
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    private func circleButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: S750(16), weight: .semibold))
                .foregroundStyle(EbookInk750.primary)
                .frame(width: S750(40), height: S750(40))
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 三点菜单：选择/显示/导入/Wi-Fi/联网补全（真实功能不丢）
    @ViewBuilder private var menu: some View {
        HStack(spacing: 12) {
            Image(systemName: isManage ? "books.vertical" : "heart")
                .font(.system(size: 22))
                .foregroundStyle(EbookInk750.accent)
                .frame(width: 48, height: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(EbookInk750.tile))
            VStack(alignment: .leading, spacing: 3) {
                Text(isManage ? "我的书架" : "我的收藏")
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                    .foregroundStyle(EbookInk750.primary)
                Text(isManage ? "共 \(library.shelfBookCount) 本" : "共 \(library.favoriteBooks.count) 本")
                    .font(.system(size: 12.5)).foregroundStyle(EbookInk750.secondary)
            }
            Spacer(minLength: 0)
            Button { showMenu = false } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(EbookInk750.secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(EbookInk750.primary.opacity(0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain).accessibilityLabel("关闭")
        }
        .padding(.horizontal, 4).padding(.top, 24).padding(.bottom, 16)
        VStack(spacing: 0) {
            menuRow(selecting ? "退出选择" : "选择书籍", "checkmark.circle",
                    value: selecting ? "已选 \(selectedShownBooks.count) 本" : nil) {
                showMenu = false
                setSelecting(!selecting)
            }
            menuSep
            menuRow(grid ? "列表显示" : "网格显示",
                    grid ? "list.bullet" : "square.grid.2x2",
                    value: grid ? "网格" : "列表") {
                grid.toggle()
                showMenu = false
            }
            menuSep
            menuRow("导入书籍", "square.and.arrow.down", chevron: true) {
                showMenu = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { importing = true }
            }
            menuSep
            menuRow("Wi-Fi 传书", "wifi", chevron: true) {
                showMenu = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { showWiFi = true }
            }
            menuSep
            menuRow("导入后联网补全封面与简介", "sparkles",
                    value: autoFetchMetadata ? "开" : "关") {
                autoFetchMetadata.toggle()
            }
        }
        .background(EbookInk750.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(EbookInk750.border, lineWidth: 1))
    }

    private var menuSep: some View {
        Rectangle().fill(EbookInk750.primary.opacity(0.09)).frame(height: 1)
            .padding(.leading, 16).padding(.vertical, -0.5)
    }

    private func menuRow(_ title: String, _ icon: String, value: String? = nil,
                         chevron: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon).font(.system(size: 18))
                    .foregroundStyle(EbookInk750.accent).frame(width: 30, alignment: .leading)
                Text(title).font(.system(size: 16)).foregroundStyle(EbookInk750.primary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                if let value {
                    Text(value).font(.system(size: 13)).foregroundStyle(EbookInk750.secondary).lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(EbookInk750.secondary).padding(.leading, 6)
                }
            }
            .padding(.horizontal, 16).frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 选择模式
    private var allShownSelected: Bool {
        !shown.isEmpty && shown.allSatisfy { selected.contains($0.id) }
    }

    private var selectAllButton: some View {
        Button {
            if allShownSelected { selected.subtract(shown.map { $0.id }) }
            else { selected.formUnion(shown.map { $0.id }) }
        } label: {
            Text(allShownSelected ? "取消全选" : "全选")
                .font(.system(size: S750(14), weight: .semibold))
                .foregroundStyle(EbookInk750.accent)
                .lineLimit(1)
                .padding(.horizontal, S750(14))
                .frame(height: S750(32))
                .background(Capsule().fill(EbookInk750.tile))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(shown.isEmpty)
        .opacity(shown.isEmpty ? 0.45 : 1)
    }

    @ViewBuilder private func selectMark(_ on: Bool) -> some View {
        if on {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: S750(22)))
                .foregroundStyle(EbookInk750.accent)
                .background(Circle().fill(.white).padding(1))
                .shadow(color: .black.opacity(0.20), radius: 2, y: 1)
                .accessibilityHidden(true)
        } else {
            Circle()
                .fill(Color(red: 48/255, green: 32/255, blue: 20/255).opacity(0.18))
                .overlay { Circle().stroke(.white, lineWidth: 1.6) }
                .frame(width: S750(22), height: S750(22))
                .shadow(color: .black.opacity(0.20), radius: 2, y: 1)
                .accessibilityHidden(true)
        }
    }

    private func toggle(_ b: YUEBook) {
        withAnimation(.snappy(duration: 0.2)) {
            if selected.contains(b.id) { selected.remove(b.id) } else { selected.insert(b.id) }
        }
    }

    private func setSelecting(_ on: Bool) {
        withAnimation(.snappy) {
            selecting = on
            if !on { selected.removeAll() }
        }
        if on && !heldBottomHide { YUEBottomHide734.shared.acquire(); heldBottomHide = true }
        if !on && heldBottomHide { YUEBottomHide734.shared.release(); heldBottomHide = false }
    }

    @ViewBuilder private func bookMenuItems(_ b: YUEBook) -> some View {
        Button {
            setSelecting(true)
            selected.insert(b.id)
        } label: { Label("选择书籍", systemImage: "checkmark.circle") }
        let fav = library.books.first { $0.id == b.id }?.isFavorite ?? b.isFavorite
        Button { library.toggleFavorite(b) } label: {
            Label(fav ? "取消收藏" : "收藏", systemImage: fav ? "heart.slash" : "heart")
        }
        Button(role: .destructive) { pendingRemove = b } label: {
            Label("从阅读库移除", systemImage: "trash")
        }
    }

    @ViewBuilder private var selectionBar: some View {
        if selecting {
            HStack(spacing: 14) {
                Text("已选 \(selectedShownBooks.count) 本")
                    .font(.footnote)
                    .foregroundStyle(EbookInk750.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button { selected.subtract(shown.map { $0.id }) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "xmark.circle").font(.system(size: 17))
                        Text("取消选择").font(.caption2)
                    }
                    .foregroundStyle(EbookInk750.primary)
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
                } else {
                    Button {
                        for b in selectedShownBooks { library.toggleFavorite(b) }
                        selected.removeAll()
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "heart.slash").font(.system(size: 17))
                            Text("取消收藏").font(.caption2)
                        }
                        .foregroundStyle(EbookInk750.primary)
                        .frame(minWidth: 52, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedShownBooks.isEmpty)
                    .opacity(selectedShownBooks.isEmpty ? 0.4 : 1)
                }
                Button { setSelecting(false) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold))
                        Text("完成").font(.caption2)
                    }
                    .foregroundStyle(EbookInk750.accent)
                    .frame(minWidth: 46, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("退出选择模式")
            }
            .padding(.horizontal, 14)
            .frame(height: 64)
            .background(.ultraThinMaterial, in: Capsule())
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

// MARK: - 导入相关（拖放 / 文件导入 / 失败提示 / 进度 / Wi-Fi 传书），书架页与主页共用
// 753 随旧 YUEPhoneShelf.swift 删除迁入本文件，逻辑未改。

struct YUEImportHandling: ViewModifier {
    @EnvironmentObject var library: YUELibrary
    @Binding var importing: Bool
    @Binding var showWiFi: Bool
    @State private var importError: String?

    func body(content: Content) -> some View {
        alerts(intake(content))
            .overlay(alignment: .bottom) { progressBadge }
            .animation(.easeOut(duration: 0.2), value: library.importingCount)
            .sheet(isPresented: $showWiFi) { YUEWiFiTransferView().dynamicTypeSize(.large).sheetSize623(.fixed) }
    }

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
