import SwiftUI
import UniformTypeIdentifiers

// 1.23.274 阅 iPhone 书架页「液态玻璃 2.0」（主页「书库」排「显示更多 ›」推入，左上返回 / 侧滑返回）：
// 左侧细玻璃竖栏：返回 · 竖排「书架」· 印章 · N 本 · 竖排分类（同 iPad 侧边栏 YUEShelf；选中 = 朱红玻璃小胶囊）；
// 右上三颗玻璃小圆钮：搜索（展开搜索框）/ 网格 ↔ 列表 / ＋（导入菜单，同原来）；
// 三列封面（2:3）+ 每排一条玻璃搁板；列表模式为玻璃行。没有「继续阅读」卡。
// 拖放导入、导入进度、导入失败提示、Wi‑Fi 传书、长按删除照旧。

struct YUEPhoneShelf: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    @Binding var grid: Bool
    @Binding var query: String

    @State private var shelf: YUEShelf = .all
    @State private var searchOpen = false
    @State private var importing = false
    @State private var showWiFi = false
    @FocusState private var searchFocused: Bool
    @AppStorage("autoFetchMetadata") private var autoFetchMetadata = true

    private var railW: CGFloat { 58 }
    private var gutter: CGFloat { 10 }

    private var shown: [YUEBook] {
        let base = library.booksOnShelf(shelf)
        if query.isEmpty { return base }
        return base.filter { YUEZhFold.contains([$0.title, $0.author], query: query) }
    }

    var body: some View {
        GeometryReader { g in
            HStack(alignment: .top, spacing: gutter) {
                rail(bottomInset: g.safeAreaInsets.bottom)
                mainColumn(width: max(0, g.size.width - railW - gutter * 3),
                           bottomInset: g.safeAreaInsets.bottom)
            }
            .padding(.horizontal, gutter)
            .padding(.top, 4)
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .background { YUECoverBackdrop(book: library.backdropBook) }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .environment(\.colorScheme, .dark)
        .modifier(YUEImportHandling(importing: $importing, showWiFi: $showWiFi))
        .onAppear { if !query.isEmpty { searchOpen = true } }
    }

    // MARK: 左侧竖栏

    private func rail(bottomInset: CGFloat) -> some View {
        ScrollView(.vertical) {
            VStack(spacing: 14) {
                Button { dismiss() } label: { YUEGlassCircle(systemName: "chevron.left") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回")
                YUEVerticalText(text: "书架", size: 28, weight: .bold, color: YUEInk.gold)
                    .accessibilityAddTraits(.isHeader)
                YUESeal(text: "书", size: 22)
                countBlock
                Rectangle().fill(YUEInk.gold.opacity(0.4)).frame(width: 18, height: 0.8)
                ForEach(YUEShelf.allCases) { s in
                    filterButton(s)
                }
            }
            .padding(.top, 7)
            .padding(.bottom, 16 + bottomInset)
            .frame(width: railW)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: railW)
        .frame(maxHeight: .infinity, alignment: .top)
        .yueGlass(RoundedRectangle(cornerRadius: railW / 2, style: .continuous))
    }

    private var countBlock: some View {
        VStack(spacing: 2) {
            Text("\(library.books.count)")
                .font(YUEInk.serif(16, .semibold).monospacedDigit())
                .foregroundStyle(YUEInk.ivory)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text("本")
                .font(YUEInk.serif(12))
                .foregroundStyle(YUEInk.ivory.opacity(0.75))
        }
        .accessibilityElement(children: .combine)
    }

    private func filterButton(_ s: YUEShelf) -> some View {
        let selected: Bool = shelf == s
        return Button {
            withAnimation(.snappy(duration: 0.25)) { shelf = s }
        } label: {
            YUEVerticalText(text: s.rawValue, size: 16, weight: selected ? .semibold : .regular,
                            color: selected ? YUEInk.ivory : YUEInk.ivory.opacity(0.72))
                .padding(.vertical, 10)
                .frame(width: 44)
                .frame(minHeight: 44)
                .background { filterBackground(selected) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(s.rawValue)
        .accessibilityAddTraits(selected ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }

    @ViewBuilder private func filterBackground(_ selected: Bool) -> some View {
        if selected {
            Color.clear.yueGlass(Capsule(), tint: YUEInk.vermilionTint)
        }
    }

    // MARK: 右侧：顶部按钮 + 搜索 + 书

    private func mainColumn(width: CGFloat, bottomInset: CGFloat) -> some View {
        VStack(spacing: 10) {
            topButtons
            if searchOpen { searchField }
            ScrollView(.vertical) {
                shelfBody(width)
                    .padding(.top, 6)
                    .padding(.bottom, 30 + bottomInset)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
        .frame(width: width)
        .animation(.easeOut(duration: 0.2), value: searchOpen)
    }

    private var topButtons: some View {
        let layoutLabel: String = grid ? "列表" : "网格"
        return HStack(spacing: 12) {
            Spacer(minLength: 0)
            Button { toggleSearch() } label: {
                YUEGlassCircle(systemName: "magnifyingglass", active: searchOpen)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索")
            Button { grid.toggle() } label: {
                YUEGlassCircle(systemName: grid ? "list.bullet" : "square.grid.2x2")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(layoutLabel)
            Menu { addMenuItems } label: {
                YUEGlassCircle(systemName: "plus")
            }
            .accessibilityLabel("添加书籍")
        }
    }

    private func toggleSearch() {
        if searchOpen && query.isEmpty {
            searchFocused = false
            searchOpen = false
        } else {
            searchOpen = true
            searchFocused = true
        }
    }

    /// 「＋」菜单内容（同原来：导入 / Wi‑Fi 传书 / 自动补全开关）
    @ViewBuilder private var addMenuItems: some View {
        Button { importing = true } label: { Label("从「文件」导入", systemImage: "folder") }
        Button { showWiFi = true } label: { Label("Wi‑Fi 传书", systemImage: "wifi") }
        Divider()
        Toggle(isOn: $autoFetchMetadata) { Label("导入后联网补全封面与简介", systemImage: "sparkles") }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(YUEInk.gold)
            TextField("", text: $query, prompt: Text("书名或作者").foregroundStyle(YUEInk.ivory.opacity(0.5)))
                .font(.system(size: 17))
                .foregroundStyle(YUEInk.ivory)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(YUEInk.ivory.opacity(0.6))
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .yueGlass(Capsule())
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    @ViewBuilder private func shelfBody(_ width: CGFloat) -> some View {
        if grid {
            gridRows(width)
        } else {
            listRows
        }
    }

    // MARK: 网格：三列 2:3 封面 + 玻璃搁板

    private func gridRows(_ width: CGFloat) -> some View {
        let spacing: CGFloat = 12
        let cellW: CGFloat = max(1, floor((width - spacing * 2) / 3))
        let rows: [YUEBookRow] = YUEBookRow.rows(shown, columns: 3)
        return LazyVStack(alignment: .leading, spacing: 24) {
            ForEach(rows) { row in
                shelfRow(row, cellW: cellW, spacing: spacing, width: width)
            }
        }
    }

    private func shelfRow(_ row: YUEBookRow, cellW: CGFloat, spacing: CGFloat, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: width, height: 7)
                .yueGlass(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .offset(y: cellW * 1.5 - 3)
            HStack(alignment: .top, spacing: spacing) {
                ForEach(row.books) { b in
                    gridCell(b, cellW: cellW)
                }
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    private func gridCell(_ b: YUEBook, cellW: CGFloat) -> some View {
        NavigationLink(value: YUEZoom.route(b, "ygrid")) {
            VStack(spacing: 5) {
                YUECover(book: b)
                    .frame(width: cellW, height: cellW * 1.5)
                    .bookZoomSource(YUEZoom.src(b.id, "ygrid"), corner: 4)      // 1.23.269 封面 → 详情页 zoom
                    .padding(.bottom, 7)
                Text(b.title)
                    .font(YUEInk.serif(13, .medium))
                    .foregroundStyle(YUEInk.ivory)
                    .lineLimit(1)
                Text(library.percentLabel(of: b))
                    .font(YUEInk.serif(11))
                    .foregroundStyle(YUEInk.gold)
                    .lineLimit(1)
            }
            .frame(width: cellW)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lockedContextMenu { Button("删除", role: .destructive) { library.remove(b) } }
    }

    // MARK: 列表：玻璃行

    private var listRows: some View {
        LazyVStack(spacing: 10) {
            ForEach(shown) { b in
                listRow(b)
            }
        }
    }

    private func listRow(_ b: YUEBook) -> some View {
        NavigationLink(value: YUEZoom.route(b, "ylist")) {
            HStack(spacing: 12) {
                YUECover(book: b)
                    .frame(width: 44, height: 66)
                    .bookZoomSource(YUEZoom.src(b.id, "ylist"), corner: 4)      // 1.23.269 封面 → 详情页 zoom
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.title)
                        .font(YUEInk.serif(16, .medium))
                        .foregroundStyle(YUEInk.ivory)
                        .lineLimit(1)
                    Text(library.metaLabel(of: b))
                        .font(.caption)
                        .foregroundStyle(YUEInk.ivory.opacity(0.65))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(library.percentLabel(of: b))
                    .font(YUEInk.serif(12))
                    .foregroundStyle(YUEInk.gold)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .yueGlass(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lockedContextMenu { Button("删除", role: .destructive) { library.remove(b) } }
    }
}

// MARK: - 导入相关（拖放 / 文件导入 / 失败提示 / 进度 / Wi‑Fi 传书），iPhone 书架页用

struct YUEImportHandling: ViewModifier {
    @EnvironmentObject var library: YUELibrary
    @Binding var importing: Bool
    @Binding var showWiFi: Bool
    @State private var importError: String?

    func body(content: Content) -> some View {
        alerts(intake(content))
            .overlay(alignment: .bottom) { progressBadge }
            .animation(.easeOut(duration: 0.2), value: library.importingCount)
            .sheet(isPresented: $showWiFi) { YUEWiFiTransferView() }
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
            .foregroundStyle(YUEInk.ivory)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .yueGlass(Capsule())
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
