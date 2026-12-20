import SwiftUI
import UniformTypeIdentifiers

// 1.23.444 电子书书架真入口按 414 定版图改（本地叠加，暂不出包）：
// 主页「继续阅读·全部 / 我的书架·更多」→ .shelf 管理模式（多选 / 筛选 / 排序 / 底部已选操作条），
// 「我的收藏·更多」→ .favorites 收藏模式（482：只列真收藏的书，按收藏时间倒序+时间筛选，
// 点书 zoom 进详情，长按取消收藏/移除；原 .recent 最近上架模式已删）。
// 奶油暖底 + 浅色 + 深棕字 + 液态玻璃 2.0 真 Glass.clear（.glass，玻璃在内容之下）；
// 无搜索标识（query 绑定保留兼容，进页清空、不使用），不加定版图底部菜单，
// 图中加入书单 / 移动 / 标签无真实功能，不做假按钮。
// 保留：导入 / Wi‑Fi 传书 / 自动补全菜单、拖放导入、网格 ↔ 列表切换、长按从阅读库移除。
// 1.23.458 书架里按钮/胶囊/封面都缩小：圆钮 44→36（hit44 保点击区）、全选胶囊 38→32、筛选胶囊 36→30、
// 网格 3 列→4 列（封面约 110×164→81×122）、列表封面 48×72→40×60、标题/字号/间距同步收一档。

struct YUEPhoneShelf: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    @Binding var grid: Bool
    @Binding var query: String
    var mode: YUEShelfRoute = .shelf

    @State private var importing = false
    @State private var showWiFi = false
    @State private var selected: Set<UUID> = []
    @State private var shelfFilter = 0
    @State private var favFilter = 0
    @State private var sort = 0
    @State private var confirmDelete = false
    @AppStorage("autoFetchMetadata") private var autoFetchMetadata = true

    // 614 按 6/7.html：墨 #302820、次字 #8D7A66、棕 #98613B、浅棕
    // #B58A55、卡 #E9DCC8、底 #F4EBDD；网格 3 列列距 14 行距 20。
    private static let ink = Color(red: 48/255, green: 40/255, blue: 32/255)
    private static let sub = Color(red: 141/255, green: 122/255, blue: 102/255)
    private static let amber = Color(red: 152/255, green: 97/255, blue: 59/255)
    private static let card614 = Color(red: 233/255, green: 220/255, blue: 200/255)
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3)
    private let shelfFilters = ["全部", "在读", "已读完", "想读"]
    private let favFilters = ["全部", "本周收藏", "本月收藏", "更早"]
    private let sorts = ["按书名排序", "按上架时间", "按作者排序"]

    private var isManage: Bool { mode == .shelf }

    /// 已选且仍在库中的书（删书 / 筛选后计数都以真实在库为准）
    private var selectedBooks: [YUEBook] { library.books.filter { selected.contains($0.id) } }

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
        case 1: return base.sorted { $0.addedAt > $1.addedAt }
        case 2:
            return base.sorted {
                let c = $0.author.localizedStandardCompare($1.author)
                return c == .orderedSame
                    ? $0.title.localizedStandardCompare($1.title) == .orderedAscending
                    : c == .orderedAscending
            }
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
                header
                filterRow
                    .padding(.top, 16)    // 615 包 .fbar margin16/18（原统一13）
                    .padding(.bottom, 18)
                if shown.isEmpty {
                    emptyCard
                } else if grid {
                    gridBody
                } else {
                    listBody
                }
            }
            .padding(.top, 50)   // 615 包 main 上距50 贴物理顶（原安全区内8，顶钮下移约17）
            .padding(.bottom, isManage && !selectedBooks.isEmpty ? 118 : 40)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .background { Color(red: 244/255, green: 235/255, blue: 221/255).ignoresSafeArea() }
        .foregroundStyle(Self.ink)
        .overlay(alignment: .bottom) { selectionBar }
        .animation(.snappy(duration: 0.25), value: selected)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .environment(\.colorScheme, .light)
        .modifier(YUEImportHandling(importing: $importing, showWiFi: $showWiFi))
        .onAppear { if !query.isEmpty { query = "" } }   // 无搜索标识：旧 query 进页清空、不参与筛选
        .alert("从阅读库移除已选的 \(selectedBooks.count) 本？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                for b in selectedBooks { library.remove(b) }
                selected = []
            }
        } message: {
            Text("只从阅读库移除，不删源文件。")
        }
    }

    // MARK: 页头：返回玻璃圆钮 + 衬线大标题 + 琥珀点 + 副题；右上网格/列表 + 添加菜单

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button { dismiss() } label: { glassCircle("chevron.left") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回")
                Spacer(minLength: 0)
                Button { grid.toggle() } label: {
                    glassCircle(grid ? "list.bullet" : "square.grid.2x2")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(grid ? "列表" : "网格")
                Menu { addMenuItems } label: { glassCircle("plus") }
                    .accessibilityLabel("添加书籍")
            }
            HStack(alignment: .bottom, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    Text(isManage ? "我的书架" : "我的收藏")
                        .font(.system(size: 30, weight: .bold, design: .serif))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Circle().fill(Color(red: 181/255, green: 138/255, blue: 85/255)).frame(width: 7, height: 7).padding(.top, 6)
                }
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if isManage { selectAllButton }
            }
            .padding(.top, 18)   // 615 包 .ttl margin-top18（原10）
            Text(isManage
                 ? "共 \(library.books.count) 本 · 已选 \(selectedBooks.count) 本"
                 : "共 \(library.favoriteBooks.count) 本 · 按收藏时间排序")
                .font(.system(size: 13))
                .foregroundStyle(Self.sub)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 6)   // 615 包 .sub margin-top6（原10）
        }
        .padding(.horizontal, 18)
    }

    private func glassCircle(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(Self.ink)
            .frame(width: 42, height: 42)
            .background { Circle().fill(.white.opacity(0.45)) }
            .glass(in: Circle(), interactive: true)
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
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background { Capsule().stroke(Self.amber.opacity(0.35), lineWidth: 1) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glass(in: Capsule(), interactive: true)
        .hit44(6)
        .disabled(shown.isEmpty)
        .opacity(shown.isEmpty ? 0.45 : 1)
    }

    /// 「＋」菜单内容（导入 / Wi‑Fi 传书 / 自动补全开关，同原来）
    @ViewBuilder private var addMenuItems: some View {
        Button { importing = true } label: { Label("从「文件」导入", systemImage: "folder") }
        Button { showWiFi = true } label: { Label("Wi‑Fi 传书", systemImage: "wifi") }
        Divider()
        Toggle(isOn: $autoFetchMetadata) { Label("导入后联网补全封面与简介", systemImage: "sparkles") }
    }

    // MARK: 筛选胶囊（选中蜜桃/琥珀）+ 管理模式排序菜单

    private var filterRow: some View {
        HStack(spacing: 8) {
            if isManage {
                ForEach(shelfFilters.indices, id: \.self) { i in
                    filterCapsule(shelfFilters[i], on: shelfFilter == i) { shelfFilter = i }
                }
                Spacer(minLength: 2)
                sortMenu
            } else {
                ForEach(favFilters.indices, id: \.self) { i in
                    filterCapsule(favFilters[i], on: favFilter == i) { favFilter = i }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 18)
    }

    private func filterCapsule(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Color.white : Color(red: 110/255, green: 92/255, blue: 74/255))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background { Capsule().fill(on ? Self.amber : Self.card614) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glass(in: Capsule(), interactive: true)
        .hit44(7)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }

    private var sortMenu: some View {
        Menu {
            ForEach(sorts.indices, id: \.self) { i in
                Button { sort = i } label: {
                    if sort == i { Label(sorts[i], systemImage: "checkmark") } else { Text(sorts[i]) }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(sorts[sort])
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .foregroundStyle(Self.sub)
            .frame(height: 32)   // 615 包筛选行高32（原排序44撑高整行）
            .contentShape(Rectangle())
        }
        .accessibilityLabel("排序，当前\(sorts[sort])")
    }

    // MARK: 空态：奶油玻璃卡

    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "books.vertical")
                .font(.system(size: 32))
                .foregroundStyle(Self.amber)
            Text(emptyTitle).font(.headline)
            Text(emptyHint)
                .font(.footnote)
                .foregroundStyle(Self.sub)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.white.opacity(0.38)) }
        .glass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 24)
    }

    private var emptyTitle: String {
        if library.books.isEmpty { return "还没有电子书" }
        if !isManage && library.favoriteBooks.isEmpty { return "还没有收藏" }
        return isManage ? "这个分类下还没有书" : "这个时间段还没有收藏的书"
    }

    private var emptyHint: String {
        if library.books.isEmpty {
            return "点右上角加号从「文件」导入，或用 Wi‑Fi 传书。支持 EPUB、PDF 和 TXT。"
        }
        if !isManage && library.favoriteBooks.isEmpty {
            return "在书架长按一本书点「收藏」，或进书籍详情点心形，这里就会出现。"
        }
        return isManage ? "换个筛选看看，或点右上角加号导入新书。" : "换个时间段看看，或在书架长按一本书收藏。"
    }

    // MARK: 网格：3 列 2:3 封面 + 书脊阴影，书名作者居中缩字

    private var gridBody: some View {
        LazyVGrid(columns: cols, spacing: 20) {
            ForEach(shown) { b in
                if isManage {
                    Button { toggle(b) } label: { gridCell(b) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenuItems(b) }
                        .accessibilityLabel("\(b.title)，\(selected.contains(b.id) ? "已选" : "未选")")
                        .accessibilityAddTraits(selected.contains(b.id) ? AccessibilityTraits.isSelected : AccessibilityTraits())
                } else {
                    NavigationLink(value: YUEZoom.route(b, "yfavgrid")) { gridCell(b) }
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
                    if isManage { selectMark(selected.contains(b.id)).padding(6) }
                }
            Text(b.title)
                .font(.system(size: 14.5, weight: .bold, design: .serif))
                .foregroundStyle(Self.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 8)
            Text(authorLine(b))
                .font(.system(size: 12))
                .foregroundStyle(Self.sub)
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

    /// 2:3 封面 + 书脊侧阴影 + 页边高光；收藏模式带 zoom 来源
    private func cover(_ b: YUEBook) -> some View {
        let base = Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay { YUECover(book: b) }
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4,
                                              bottomTrailingRadius: 8, topTrailingRadius: 8,
                                              style: .continuous))
            .shadow(color: Color(red: 60/255, green: 40/255, blue: 20/255).opacity(0.22), radius: 8, y: 8)
        return Group {
            if isManage {
                base
            } else {
                base.bookZoomSource(YUEZoom.src(b.id, "yfavgrid"), corner: 8)
            }
        }
    }

    /// 左上选中圈：选中琥珀勾，未选白圈
    private func selectMark(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 22))
            .foregroundStyle(on ? Self.amber : .white)
            .background(Circle().fill(on ? .white : Color(red: 48/255, green: 32/255, blue: 20/255).opacity(0.18)).padding(1))
            .shadow(color: .black.opacity(0.20), radius: 3, y: 1)
            .accessibilityHidden(true)
    }

    // MARK: 列表：玻璃行；管理行左选中圈多选，收藏点进详情 zoom

    private var listBody: some View {
        LazyVStack(spacing: 8) {
            ForEach(shown) { b in
                if isManage {
                    Button { toggle(b) } label: { listRow(b) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenuItems(b) }
                        .accessibilityLabel("\(b.title)，\(selected.contains(b.id) ? "已选" : "未选")")
                        .accessibilityAddTraits(selected.contains(b.id) ? AccessibilityTraits.isSelected : AccessibilityTraits())
                } else {
                    NavigationLink(value: YUEZoom.route(b, "yfavlist")) { listRow(b) }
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
            if isManage { selectMark(selected.contains(b.id)) }
            listCover(b)
            VStack(alignment: .leading, spacing: 4) {
                Text(b.title)
                    .font(.system(size: 14, weight: .medium, design: .serif))
                    .foregroundStyle(Self.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(listSub(b))
                    .font(.caption)
                    .foregroundStyle(Self.sub)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            if isManage {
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
        .background { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Self.card614) }
        .glass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }

    @ViewBuilder private func listCover(_ b: YUEBook) -> some View {
        let base = YUECover(book: b)
            .frame(width: 40, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.18)).frame(width: 4) }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .shadow(color: .black.opacity(0.22), radius: 5, x: 2, y: 3)
        if isManage {
            base
        } else {
            base.bookZoomSource(YUEZoom.src(b.id, "yfavlist"), corner: 5)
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
        b.author.isEmpty ? library.percentLabel(of: b) : b.author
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
        let fav = library.books.first { $0.id == b.id }?.isFavorite ?? b.isFavorite
        Button { library.toggleFavorite(b) } label: {
            Label(fav ? "取消收藏" : "收藏", systemImage: fav ? "heart.slash" : "heart")
        }
        Button(role: .destructive) {
            selected.remove(b.id)
            library.remove(b)
        } label: {
            Label("从阅读库移除", systemImage: "trash")
        }
    }

    // MARK: 底部悬浮已选操作玻璃条（仅管理模式有选中时）

    @ViewBuilder private var selectionBar: some View {
        if isManage && !selectedBooks.isEmpty {
            HStack(spacing: 14) {
                Text("已选 \(selectedBooks.count) 本")
                    .font(.footnote)
                    .foregroundStyle(Self.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 8)
                Button { selected = [] } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "xmark.circle").font(.system(size: 17))
                        Text("取消选择").font(.caption2)
                    }
                    .foregroundStyle(Self.ink)
                    .frame(minWidth: 46, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
                .accessibilityLabel("删除已选的 \(selectedBooks.count) 本")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background { Capsule().fill(.white.opacity(0.45)) }
            .glass(in: Capsule())
            .padding(.horizontal, 16)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 14)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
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
            .sheet(isPresented: $showWiFi) { YUEWiFiTransferView().presentationDetents([.fraction(1/3), .large]) } // 608 无档位短列表补三分之一可上拉
    }

    /// 从「文件」或其他 App 拖 TXT / EPUB / PDF 进来即可导入；＋ 菜单「从「文件」导入」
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
