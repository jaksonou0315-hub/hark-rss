import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

// MARK: - 1.23.276 电台通道：推入的页面（更多电台 / 整理电台 / 我的收藏 / 电台订阅 / 设置）和公用小部件
// 1.23.374 电台收藏页照参考图改暖棕收音机（心形标题 / 管理 / 分类选中琥珀 / 2 列玻璃大卡，不加参考图底部菜单栏）。
// 1.23.398 更多电台 / 电台收藏取消搜索标识与搜索框（整理电台搜索保留）。
// 1.23.278 蓝湖主题：推入页都换静态蓝湖背景 + 磨砂玻璃；导入电台改成整页（玻璃气泡大卡 + 玻璃输入行 + 渐变保存键），
// 新增「添加失败」「重复添加」两个结果页；功能（颜色、试听、批量粘贴、M3U 导入）不变

enum RadioPage: Hashable {
    case more, organize, favorites, subs, settings
}

struct RadioPageView: View {
    let page: RadioPage
    var body: some View {
        switch page {
        case .more: RadioGridPage(organize: false)
        case .organize: RadioGridPage(organize: true)
        case .favorites: RadioFavoritesPage()
        case .subs: RadioSubsPage()
        case .settings: RadioSettingsPage()
        }
    }
}

/// 旧入口（MusicRoute.radioManage）= 整理电台
struct RadioManageView: View {
    var body: some View { RadioGridPage(organize: true) }
}

// MARK: - 公用

enum RadioLayout {
    static let gap: CGFloat = 9   // 460 收一档

    /// 格子列数 / 边长（查看全部 / 整理网格共用）：手机 393 内容宽约 353 → 4 列、格宽约 80，
    /// 不再三列大卡贴边；iPad 按格宽上限多列（单格约 88–108），分屏变窄自动减列。
    /// 所有格同宽（side 由整行宽均分），格高在 RadioTileLabel 里定死，不随台名长短变。
    static func grid(_ width: CGFloat, regular: Bool) -> (Int, CGFloat) {
        guard width > 0 else { return (4, 80) }
        let maxSide: CGFloat = regular ? 98 : 88
        let minSide: CGFloat = regular ? 80 : 62
        let want: Int = Int(((width + gap) / (maxSide + gap)).rounded(.up))
        let cap: Int = max(3, Int((width + gap) / (minSide + gap)))
        let cols: Int = min(max(3, want), cap)
        let side: CGFloat = floor((width - gap * CGFloat(cols - 1)) / CGFloat(cols))
        return (cols, side)
    }

    static func columns(_ n: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: gap, alignment: .top), count: n)
    }
}

/// 轻提示（所有电台页共用一条）
@MainActor
final class RadioToast: ObservableObject {
    static let shared = RadioToast()
    @Published private(set) var text: String?
    private var gen = 0
    private init() {}

    func show(_ t: String) {
        gen += 1
        let g: Int = gen
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { text = t }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_700_000_000)
            guard g == RadioToast.shared.gen else { return }
            withAnimation(.easeOut(duration: 0.25)) { RadioToast.shared.text = nil }
        }
    }

    func showIf(_ t: String?) { if let t { show(t) } }
}

private struct RadioToastHost: ViewModifier {
    @ObservedObject private var toast = RadioToast.shared
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let t = toast.text {
                Text(t)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 15).padding(.vertical, 8)
                    .radioGlassCapsule(tint: RadioVintage.brown.opacity(0.55))
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
    }
}

extension View {
    func radioToastHost() -> some View { modifier(RadioToastHost()) }

    /// 电台的底部面板：手机按内容高度，iPad 表单大小
    func radioSheet(_ detents: Set<PresentationDetent>) -> some View {
        self.presentationDetents(detents)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationSizing(.form)
            .presentationBackground { RadioSheetBackground() }
            .environment(\.colorScheme, .dark)
    }
}

struct RadioSheetBackground: View {
    var body: some View {
        ZStack {
            // 1.23.456 详情/子页恢复复古：暖棕渐变底（清玻璃在卡片层，不用 Material 毛玻璃）
            LinearGradient(colors: [RadioVintage.brown.opacity(0.85), Color(red: 0.15, green: 0.08, blue: 0.05).opacity(0.96)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

/// 当前（或首页 / 第一个）台的颜色
@MainActor
enum RadioAccent {
    static var station: RadioStation? {
        let r: RadioStore = RadioStore.shared
        if let s = r.station(for: MusicPlayer.shared.current) { return s }
        if let h = r.homeId, let s = r.stations.first(where: { $0.id == h }) { return s }
        return r.stations.first
    }
    static var color: Color {
        station.map(RadioArt.color) ?? Color(red: 0.85, green: 0.3, blue: 0.36)
    }
}

/// 胶囊选项（选中 = 奶油白底深字；warm = 暖棕页，选中琥珀渐变 + 琥珀辉光，未选暖棕玻璃）
struct RadioChip: View {
    let title: String
    let on: Bool
    var warm: Bool = false
    var icon: String? = nil
    /// 查看全部 / 整理页分类行用小一号胶囊（默认尺寸不变，其他页不受影响）
    var compact: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon).font(.system(size: compact ? 11 : 13, weight: .bold))
                }
                Text(title)
            }
            .font(.system(size: compact ? 12 : 13, weight: on ? .semibold : .regular))
            .foregroundStyle(on ? RadioVintage.ink : Color.white)
            .lineLimit(1).minimumScaleFactor(0.85)
            .padding(.horizontal, compact ? 11 : 14)
            .frame(minHeight: compact ? 34 : 36)
            .background { chipBack }
            .shadow(color: shadowColor, radius: on && warm ? 10 : 6, y: 2)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hit44(5)   // 460 胶囊视觉收一档，触控扩回 44
    }

    private var shadowColor: Color {
        guard on else { return Color.clear }
        return warm ? RadioVintage.amber.opacity(0.55) : RadioPalette.deepSea.opacity(0.25)
    }

    @ViewBuilder private var chipBack: some View {
        if on && warm {
            Capsule().fill(RadioVintage.amberGradient)
                .overlay { Capsule().stroke(Color.white.opacity(0.65), lineWidth: 0.8) }
        } else if on {
            Capsule().fill(RadioVintage.cream)
                .overlay { Capsule().stroke(Color.white, lineWidth: 0.8) }
        } else {
            RadioGlassSurface(shape: Capsule(),
                              tint: warm ? RadioVintage.glassTint : Color.white.opacity(0.10), lite: true)
        }
    }
}

struct RadioSearchField: View {
    @Binding var text: String
    var placeholder: String = "搜索电台"
    /// 暖棕页（电台收藏）：奶油字 + 暖棕玻璃；默认蓝湖页不变
    var warm: Bool = false
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 15))
                .foregroundStyle(warm ? RadioVintage.cream.opacity(0.85) : Color.secondary)
            TextField(placeholder, text: $text)
                .font(.system(size: 15))
                .foregroundStyle(warm ? RadioVintage.cream : Color.primary)
                .tint(warm ? RadioVintage.amberLight : Color.accentColor)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(warm ? RadioVintage.cream.opacity(0.7) : Color.secondary)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .hit44(6)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 15)
        .frame(minHeight: 46)
        .radioGlassCapsule(tint: warm ? RadioVintage.glassTint
                                      : Color(red: 0.72, green: 0.78, blue: 1.0).opacity(0.16))
    }
}

/// 电台格子：台标 + 台名 + 格式。点 = 播放 / 暂停；长按 = 菜单（选了不跳页）
struct RadioTile: View {
    let station: RadioStation
    let side: CGFloat
    let playing: Bool
    var onRename: (() -> Void)? = nil

    var body: some View {
        Button {
            RadioToast.shared.showIf(RadioPlay.tap(station))
        } label: {
            RadioTileLabel(station: station, side: side, playing: playing)
        }
        .buttonStyle(.plain)
        .lockedContextMenu { RadioStationMenu(station: station, onRename: onRename) }
    }
}

struct RadioTileLabel: View {
    let station: RadioStation
    let side: CGFloat
    let playing: Bool

    /// 玻璃只托台标：玻璃区 = side × side 正方形，台标缩进 10（460 台标再收一档）；
    /// 台名 / 格式文字在玻璃外（玻璃下方）。整格同宽同高定死：
    /// side（玻璃）+ 4 + 26（台名两行占位）+ 4 + 12（格式一行占位），
    /// 长台名缩字显示、不撑高，短台名也占满两行高，所有卡严格等高（446 不变）。
    private var inner: CGFloat { max(side - 20, 38) }
    static let textHeight: CGFloat = 46   // 4 + 26 + 4 + 12

    var body: some View {
        VStack(alignment: .center, spacing: 4) {
            RadioLogo(station: station, size: inner)
                .padding(10)
                .frame(width: side, height: side)
                .radioGlassLite(side * 0.18, tint: RadioVintage.glassTint)
                .overlay { ring }
                .overlay(alignment: .bottomTrailing) { level }
            Text(station.name)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(RadioVintage.cream)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.75)
                .frame(width: side, height: 26, alignment: .top)
                .shadow(color: Color.black.opacity(0.35), radius: 3, y: 1)
            Text(RadioStore.formatLabel(station))
                .font(.system(size: 10))
                .foregroundStyle(RadioVintage.cream.opacity(0.72))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: side, height: 12, alignment: .top)
                .shadow(color: Color.black.opacity(0.35), radius: 3, y: 1)
        }
        .frame(width: side, height: side + Self.textHeight, alignment: .top)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var ring: some View {
        if playing {
            RoundedRectangle(cornerRadius: side * 0.18, style: .continuous)
                .stroke(RadioPalette.glacier, lineWidth: 2.5)
        }
    }

    @ViewBuilder private var level: some View {
        if playing {
            RadioLevel(color: .white, on: MusicPlayer.shared.playing, bars: 4, height: 11)
                .padding(.horizontal, 7).padding(.vertical, 6)
                .background(RadioPalette.night.opacity(0.45), in: Capsule())
                .padding(6)
        }
    }
}

/// 跳动的小电平（只在播放时动；TimelineView 暂停时不重算）
struct RadioLevel: View {
    var color: Color
    var on: Bool
    var bars: Int = 5
    var height: CGFloat = 10

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.12, paused: !on)) { ctx in
            let t: Double = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<bars, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(color)
                        .frame(width: 3.5, height: barHeight(i, t))
                }
            }
            .frame(height: height, alignment: .bottom)
        }
    }

    private func barHeight(_ i: Int, _ t: Double) -> CGFloat {
        guard on else { return height * 0.3 }
        let v: Double = (sin(t * (5.0 + Double(i) * 1.7) + Double(i) * 1.3) + 1) / 2
        return height * CGFloat(0.25 + 0.75 * v)
    }
}

/// 推入页的底部留白（全局迷你播放条在下面）
@MainActor
enum RadioInset {
    /// 1.23.279 加高：最后一行滚得出迷你条 + 标签栏
    static var bottom: CGFloat { MusicPlayer.shared.current == nil ? 110 : 190 }
}

// MARK: - 更多电台 / 整理电台（批量删除）

struct RadioGridPage: View {
    let organize: Bool
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var q = ""
    @State private var cat = "全部"
    @State private var width: CGFloat = 0
    @State private var selecting = false
    @State private var picked: Set<UUID> = []
    @State private var pendingDelete: [UUID] = []
    @State private var askDelete = false
    @State private var renaming: RadioStation?
    @State private var newName = ""
    /// 1.23.374 更多电台列表 / 网格切换（持久化）；1.23.393 切换入口移进右上三点菜单（竖排 / 网格）
    @AppStorage("radio.more.grid") private var moreGrid = false

    /// 1.23.283 分类：有分组（M3U group-title 等）用分组，没有就按台名关键词归类（RadioCategory）；空分类不出现
    private var categories: [String] {
        RadioCategory.ordered(radio.stations)
    }

    private var list: [RadioStation] {
        // 1.23.398 更多电台取消搜索，只整理电台按关键词筛
        let needle: String = organize ? q.trimmed : ""
        return radio.stations.filter { s in
            let okC: Bool = cat == "全部" || RadioCategory.of(s) == cat
            if !okC { return false }
            if needle.isEmpty { return true }
            let hay: String = s.name + " " + (s.group ?? "") + " " + s.url
            return hay.localizedCaseInsensitiveContains(needle)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if organize {
                    RadioSearchField(text: $q, warm: true)
                    categoryRow
                    Text("共 \(list.count) 台")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(RadioVintage.cream.opacity(0.8))
                    grid
                } else {
                    moreHeader
                    categoryRow
                    if moreGrid { grid } else { moreList }
                }
            }
            // 内容四边留边距：左右 20 不贴边，顶部 14 接在导航栏（返回 / 标题 / 三点）下方，不压首行
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, selecting ? 200 : RadioInset.bottom)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .background { RadioVintageBackground() }
        // 顶栏独立一层暖棕渐隐罩：滚动时卡片从返回 / 标题 / 三点下方淡出，不再压在按钮上
        .overlay(alignment: .top) { topBarScrim }
        .navigationTitle(organize ? "整理电台" : "全部电台")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { toolbarItems }
        .safeAreaInset(edge: .bottom) { if selecting { selectBar } }
        .alert(deleteTitle, isPresented: $askDelete) {
            Button("删除", role: .destructive) { runDelete() }
            Button("取消", role: .cancel) { pendingDelete = [] }
        } message: { Text("删除后可通过导入电台重新添加。") }
        .alert("重命名", isPresented: renameBinding) {
            TextField("台名", text: $newName)
            Button("好") { if let r = renaming { radio.rename(r.id, newName) }; renaming = nil }
            Button("取消", role: .cancel) { renaming = nil }
        }
        .radioToastHost()
        .environment(\.colorScheme, .dark)
        // 1.23.283 选择 / 删除只作用于当前可见项：换分类（整理页含搜索）时把看不见的已选去掉；分类删空了回到「全部」
        .onChange(of: cat) { _, _ in trimPicked() }
        .onChange(of: q) { _, _ in trimPicked() }
        .onChange(of: radio.stations.count) { _, _ in resetCatIfGone() }
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    /// 顶栏罩：盖住状态栏 + 导航栏高度，深棕黑（463 跟背景原图顶部深色一致）向下渐隐；
    /// 不吃点击，返回 / 三点照常点。初始位置内容在罩下方，滚动时卡片在罩下淡出。
    private var topBarScrim: some View {
        let top: Color = Color(red: 0.08, green: 0.07, blue: 0.06)
        return LinearGradient(stops: [.init(color: top.opacity(0.96), location: 0),
                                      .init(color: top.opacity(0.92), location: 0.82),
                                      .init(color: top.opacity(0), location: 1)],
                              startPoint: .top, endPoint: .bottom)
            .frame(height: MusicLG.safeTop + 58)
            .frame(maxWidth: .infinity)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// 当前可见项里被选中的
    private var visiblePicked: Set<UUID> {
        let ids: Set<UUID> = Set(list.map(\.id))
        return picked.intersection(ids)
    }

    private func trimPicked() {
        guard !picked.isEmpty else { return }
        picked = visiblePicked
    }

    private func resetCatIfGone() {
        if cat != "全部" && !categories.contains(cat) { cat = "全部" }
    }

    /// 1.23.393 查看全部页：与返回键平行，右边三点菜单（选择 / 竖排 / 网格）；
    /// 1.23.398 搜索标识取消。整理页保持原「选择 / 完成」
    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if organize {
                Button(selecting ? "完成" : "选择") {
                    if selecting { endSelect() } else { startSelect() }
                }
                .fontWeight(.semibold)
                .tint(Color.white)
                .foregroundStyle(Color.white)
            } else if selecting {
                Button("完成") { endSelect() }
                    .fontWeight(.semibold)
                    .tint(Color.white)
                    .foregroundStyle(Color.white)
            } else {
                LockedMenu {
                    Button { startSelect() } label: {
                        Label("选择", systemImage: "checkmark.circle")
                    }
                    Divider()
                    Button { withAnimation(.snappy) { moreGrid = false } } label: {
                        Label("竖排", systemImage: moreGrid ? "list.bullet" : "checkmark")
                    }
                    Button { withAnimation(.snappy) { moreGrid = true } } label: {
                        Label("网格", systemImage: moreGrid ? "checkmark" : "square.grid.2x2")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(RadioVintage.cream)
                }
                .hit44(6)
                .accessibilityLabel("更多操作")
            }
        }
    }

    private func startSelect() {
        picked = []
        withAnimation(.snappy) { selecting = true }
    }

    @ViewBuilder private var categoryRow: some View {
        let cats: [String] = categories
        if !cats.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    RadioChip(title: "全部", on: cat == "全部", warm: true, compact: true) { cat = "全部" }
                    ForEach(cats, id: \.self) { c in
                        RadioChip(title: c, on: cat == c, warm: true, compact: true) { cat = c }
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 4)
            }
        }
    }


    // MARK: 1.23.374 更多电台（照参考图：标题副题 / 分类胶囊 / 玻璃行卡；可切网格）

    /// 标题「全部电台」在顶栏（与返回 / 三点同行，独立高度）；页内只留数量副题，不重复大标题
    private var moreHeader: some View {
        Text("共 \(radio.stations.count) 台 · 实时收听")
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(RadioVintage.cream.opacity(0.78))
            .shadow(color: Color.black.opacity(0.3), radius: 4, y: 1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var moreList: some View {
        let items: [RadioStation] = list
        let playingId: UUID? = radio.station(for: player.current)?.id
        return LazyVStack(spacing: 10) {
            ForEach(items) { s in
                if selecting {
                    Button { toggle(s.id) } label: {
                        RadioMoreRow(station: s, playing: playingId == s.id,
                                     onRename: { newName = s.name; renaming = s })
                            .allowsHitTesting(false)
                            .overlay(alignment: .topTrailing) {
                                RadioCheck(on: picked.contains(s.id)).padding(10)
                            }
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                } else {
                    RadioMoreRow(station: s, playing: playingId == s.id,
                                 onRename: { newName = s.name; renaming = s })
                }
            }
            if items.isEmpty {
                Text(radio.stations.isEmpty ? "还没有电台" : "这个分类还没有电台")
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                    .padding(.top, 48)
            }
        }
    }

    private var grid: some View {
        let layout: (Int, CGFloat) = RadioLayout.grid(width, regular: hSize == .regular)
        let items: [RadioStation] = list
        let playingId: UUID? = radio.station(for: player.current)?.id
        return LazyVGrid(columns: RadioLayout.columns(layout.0), alignment: .leading, spacing: 13) {
            ForEach(items) { s in
                cell(s, side: layout.1, playing: playingId == s.id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
        .overlay {
            if items.isEmpty {
                Text(radio.stations.isEmpty ? "还没有电台" : (organize ? "没有找到匹配的电台" : "这个分类还没有电台"))
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .padding(.top, 48)
            }
        }
    }

    @ViewBuilder private func cell(_ s: RadioStation, side: CGFloat, playing: Bool) -> some View {
        // 1.23.281 红色减号只在点「选择」后出现；平时整理页没有
        if selecting {
            Button { toggle(s.id) } label: {
                RadioTileLabel(station: s, side: side, playing: playing)
                    .overlay(alignment: .topTrailing) { RadioCheck(on: picked.contains(s.id)).padding(side * 0.05) }
            }
            .buttonStyle(.plain)
            .overlay(alignment: .topLeading) { minus(s) }
            .transition(.opacity)
        } else {
            RadioTile(station: s, side: side, playing: playing, onRename: { newName = s.name; renaming = s })
        }
    }

    private func minus(_ s: RadioStation) -> some View {
        Button {
            pendingDelete = [s.id]
            askDelete = true
        } label: {
            Image(systemName: "minus")
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Color(red: 0.93, green: 0.26, blue: 0.27), in: Circle())
                .overlay { Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.5) }
                .shadow(color: Color.black.opacity(0.2), radius: 3, y: 1)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: -10, y: -10)
        .accessibilityLabel("删除 \(s.name)")
    }

    private var selectBar: some View {
        let ids: [UUID] = list.map(\.id)
        let all: Bool = !ids.isEmpty && ids.allSatisfy { picked.contains($0) }
        let chosen: Set<UUID> = visiblePicked
        return HStack(spacing: 6) {
            Text("已选 \(chosen.count) 个").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            Spacer(minLength: 4)
            Button(all ? "取消全选" : "全选") {
                if all { picked.subtract(ids) } else { picked.formUnion(ids) }
            }
            .frame(minHeight: 44).padding(.horizontal, 8)
            Button {
                pendingDelete = Array(chosen)
                askDelete = true
            } label: {
                Text("删除").fontWeight(.bold).foregroundStyle(.white)
                    .padding(.horizontal, 17).frame(minHeight: 44)
                    .background(Color.red.opacity(chosen.isEmpty ? 0.35 : 1), in: Capsule())
            }
            .disabled(chosen.isEmpty)
            Button("取消") { endSelect() }
                .frame(minHeight: 44).padding(.horizontal, 8)
        }
        .buttonStyle(.plain)
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.leading, 17).padding(.trailing, 8).padding(.vertical, 6)
        .radioGlassCapsule(tint: RadioVintage.brown.opacity(0.55))
        .frame(maxWidth: 560)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var deleteTitle: String {
        if pendingDelete.count == 1, let s = radio.stations.first(where: { $0.id == pendingDelete[0] }) {
            return "删除「\(s.name)」？"
        }
        return "删除 \(pendingDelete.count) 个电台？"
    }

    private func toggle(_ id: UUID) {
        if picked.contains(id) { picked.remove(id) } else { picked.insert(id) }
    }

    private func endSelect() {
        withAnimation(.snappy) { selecting = false }
        picked = []
    }

    private func runDelete() {
        let ids: [UUID] = pendingDelete
        pendingDelete = []
        guard !ids.isEmpty else { return }
        let first: String = radio.stations.first(where: { $0.id == ids[0] })?.name ?? ""
        let wasPlaying: Bool = radio.station(for: player.current).map { ids.contains($0.id) } ?? false
        withAnimation(.snappy) { radio.remove(Set(ids)) }
        if wasPlaying { player.pause() }
        endSelect()
        RadioToast.shared.show(ids.count > 1 ? "已删除 \(ids.count) 个电台" : "已删除 \(first)")
    }
}

// MARK: - 1.23.283 电台分类（整理 / 更多电台顶部的分类胶囊）

/// 优先用电台已有的分组字段（group，M3U 的 group-title / 导入时填的分组）；没有分组就按台名关键词归到固定几类。
/// 是算出来的、不写回数据：新添加的台立刻按同样规则归类，也不影响别处显示的分组。
@MainActor
enum RadioCategory {
    static let other: String = "其他"

    /// 关键词类（顺序 = 匹配优先级；交通 / 经济 / 外语 / 曲艺先判，避免被「音乐」「新闻」抢走）
    private static let rules: [(String, [String])] = [
        ("交通", ["交通", "路况", "高速", "出行", "traffic"]),
        ("经济", ["经济", "财经", "金融", "股市", "证券", "理财", "business", "finance"]),
        ("外语", ["外语", "英语", "english", "日语", "韩语", "环球", "cri", "bbc", "voa", "nhk", "kbs", "rfi", "npr"]),
        ("曲艺·戏曲", ["曲艺", "戏曲", "戏剧", "评书", "相声", "京剧", "越剧", "黄梅", "豫剧", "粤剧", "昆曲", "秦腔", "川剧", "二人转", "评弹"]),
        ("文艺", ["文艺", "文化", "故事", "小说", "读书", "阅读", "有声", "娱乐", "综艺", "文学"]),
        ("音乐", ["音乐", "music", "歌", "流行", "摇滚", "爵士", "古典", "民谣", "金曲", "hit", "jazz", "pop", "rock"]),
        ("新闻", ["新闻", "资讯", "时事", "中国之声", "综合", "news"])
    ]

    /// 固定顺序（「其他」放最后）
    static let fixed: [String] = rules.map(\.0) + [other]

    private static var cache: [String: String] = [:]

    static func of(_ s: RadioStation) -> String {
        if let g = s.group?.trimmingCharacters(in: .whitespaces), !g.isEmpty { return g }
        return byName(s.name)
    }

    static func byName(_ name: String) -> String {
        if let hit = cache[name] { return hit }
        let low: String = name.lowercased()
        var found: String = other
        for rule in rules {
            let words: [String] = rule.1
            if words.contains(where: { low.contains($0) }) {
                found = rule.0
                break
            }
        }
        cache[name] = found
        return found
    }

    /// 有台的分类：关键词类按固定顺序在前，其余分组按台数多到少，「其他」最后；最多 24 个
    static func ordered(_ stations: [RadioStation]) -> [String] {
        var count: [String: Int] = [:]
        for s in stations { count[of(s), default: 0] += 1 }
        let head: [String] = rules.map(\.0).filter { (count[$0] ?? 0) > 0 }
        let rest: [(key: String, value: Int)] = count.filter { kv in
            !fixed.contains(kv.key)
        }.sorted { a, b in
            a.value != b.value ? a.value > b.value : a.key < b.key
        }
        var out: [String] = head + rest.map(\.key)
        if (count[other] ?? 0) > 0 { out.append(other) }
        return Array(out.prefix(24))
    }
}


/// 1.23.374 更多电台玻璃行卡：封面 / 台名+LIVE / 分类·频率 / 正在播放或分组，右播放圆钮 + ⋯ 菜单
struct RadioMoreRow: View {
    let station: RadioStation
    let playing: Bool
    var onRename: (() -> Void)? = nil
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                RadioToast.shared.showIf(RadioPlay.tap(station))
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    RadioLogo(station: station, size: 52)
                    info
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 4)
            VStack(spacing: 5) {
                playButton
                menuButton
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .radioGlassLite(20, tint: RadioVintage.glassTint)
        .lockedContextMenu { RadioStationMenu(station: station, onRename: onRename) }
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(station.name)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if playing { RadioLivePill(small: true) }
            }
            Text(subtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.66))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .multilineTextAlignment(.leading)
    }

    private var subtitle: String {
        let tail: String = RadioFreq.label(station) ?? RadioStore.formatLabel(station)
        return RadioCategory.of(station) + " · " + tail
    }

    private var detail: String {
        if playing, let t = player.radioNowTitle, !t.isEmpty { return "正在播放：" + t }
        if playing { return "正在播放 · 直播中" }
        if let g = station.group, !g.isEmpty { return g }
        return RadioStore.formatLabel(station) + " · 直播"
    }

    private var playButton: some View {
        let on: Bool = playing && player.playing
        return Button {
            RadioToast.shared.showIf(RadioPlay.tap(station))
        } label: {
            ZStack {
                if playing && player.loading {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: on ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: on ? 0 : 2)
                }
            }
            .frame(width: 40, height: 40)
            .radioGlassCircle(tint: RadioVintage.glassTint)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hit44(2)
        .accessibilityLabel(on ? "暂停" : "播放")
    }

    private var menuButton: some View {
        LockedMenu {
            RadioStationMenu(station: station, onRename: onRename)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 44, height: 24)
                .contentShape(Rectangle())
        }
        .hit44(4)
        .accessibilityLabel("更多操作")
    }
}

struct RadioCheck: View {
    let on: Bool
    var body: some View {
        ZStack {
            if on {
                Circle().fill(RadioPalette.sky)
                Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(.white)
            } else {
                Circle().stroke(Color.white, lineWidth: 2.5)
            }
        }
        .frame(width: 25, height: 25)
    }
}

// MARK: - 电台收藏（1.23.374 照参考图：暖棕收音机背景 / 心形标题 / 管理胶囊 /
// 分类胶囊选中琥珀 / 2 列玻璃大卡；不加参考图底部菜单栏，原底部标签栏不动。
// 功能：分类只筛收藏（1.23.398 搜索取消），播放 / 取消收藏 / 长按菜单照旧，管理进整理电台）

struct RadioFavoritesPage: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var cat = "全部"
    @State private var width: CGFloat = 0

    /// 收藏里有台的分类（照 RadioCategory 顺序，空分类不出现）
    private var categories: [String] {
        RadioCategory.ordered(radio.favStations)
    }

    /// 分类筛过的收藏
    private var list: [RadioStation] {
        radio.favStations.filter { s in
            cat == "全部" || RadioCategory.of(s) == cat
        }
    }

    /// 手机 2 列大卡；宽屏 3 列（卡仍是大卡，不摊成小格）
    private var cols: Int { hSize == .regular && width >= 700 ? 3 : 2 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                header
                categoryRow
                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, RadioInset.bottom)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background { RadioVintageBackground() }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .radioToastHost()
        .environment(\.colorScheme, .dark)
        // 取消收藏把选中的分类删空了，回到「全部」
        .onChange(of: radio.favs.count) { _, _ in
            if cat != "全部" && !categories.contains(cat) { cat = "全部" }
        }
    }

    // MARK: 心形图标 + 标题 + 共 N 个电台 + 管理胶囊

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "heart.fill")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.46))
                .shadow(color: Color(red: 1, green: 0.36, blue: 0.42).opacity(0.65), radius: 8)
                .frame(width: 47, height: 47)
                .radioGlass(14, tint: RadioVintage.glassTint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("电台收藏")
                    .font(.system(size: 24, weight: .heavy))
                    .foregroundStyle(RadioVintage.cream)
                    .shadow(color: Color.black.opacity(0.35), radius: 6, y: 1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("共 \(radio.favStations.count) 个电台")
                    .font(.system(size: 13))
                    .foregroundStyle(RadioVintage.cream.opacity(0.75))
            }
            Spacer(minLength: 8)
            NavigationLink(value: MusicRoute.radio(.organize)) {
                HStack(spacing: 7) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 14, weight: .semibold))
                    Text("管理").font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(RadioVintage.cream)
                .padding(.horizontal, 15)
                .frame(minHeight: 40)
                .radioGlassCapsule(tint: RadioVintage.glassTint)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .hit44(2)
            .accessibilityLabel("管理电台")
        }
    }

    // MARK: 分类胶囊（全部带心形，选中琥珀）

    @ViewBuilder private var categoryRow: some View {
        let cats: [String] = categories
        if !cats.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    RadioChip(title: "全部", on: cat == "全部", warm: true, icon: "heart.fill") { cat = "全部" }
                    ForEach(cats, id: \.self) { c in
                        RadioChip(title: c, on: cat == c, warm: true) { cat = c }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: 2 列玻璃大卡 / 空态

    @ViewBuilder private var content: some View {
        if radio.favStations.isEmpty {
            emptyState(icon: "heart", title: "还没有收藏的电台", sub: "点播放页的 ♥ 收藏电台")
        } else if list.isEmpty {
            emptyState(icon: "heart", title: "这个分类还没有收藏", sub: "切回「全部」分类看看")
        } else {
            favGrid(list)
        }
    }

    private func emptyState(icon: String, title: String, sub: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 30))
                .foregroundStyle(RadioVintage.amberLight)
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(RadioVintage.cream)
            Text(sub).font(.footnote).foregroundStyle(RadioVintage.cream.opacity(0.72))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 17)
        .radioGlassLite(21, tint: RadioVintage.glassTint)
    }

    private func favGrid(_ items: [RadioStation]) -> some View {
        let playingId: UUID? = radio.station(for: player.current)?.id
        let n: Int = cols
        let cardW: CGFloat = width > 0 ? (width - 10 * CGFloat(n - 1)) / CGFloat(n) : 174
        let cover: CGFloat = min(max(cardW * 0.55, 74), 132)   // 460 封面收一档
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: n),
                         alignment: .leading, spacing: 10) {
            ForEach(items) { s in
                RadioFavCard(station: s, cover: cover, playing: playingId == s.id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
    }
}

/// 收藏大卡：封面 / 台名 / 分类副题 / 心形（取消收藏）/ 播放圆钮。点封面或台名 = 播放 / 暂停，长按菜单照旧
struct RadioFavCard: View {
    let station: RadioStation
    let cover: CGFloat
    let playing: Bool
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                RadioToast.shared.showIf(RadioPlay.tap(station))
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    coverView
                    VStack(alignment: .leading, spacing: 3) {
                        Text(station.name)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(RadioVintage.cream)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .multilineTextAlignment(.leading)
                            .frame(height: 38, alignment: .topLeading)
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(RadioVintage.cream.opacity(0.75))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playing && player.playing ? "暂停 \(station.name)" : "播放 \(station.name)")
            HStack(alignment: .center) {
                unfavButton
                Spacer(minLength: 8)
                playButton
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .radioGlassLite(22, tint: RadioVintage.glassTint)
        .shadow(color: Color.black.opacity(0.28), radius: 14, y: 6)
        .lockedContextMenu { RadioStationMenu(station: station) }
    }

    private var coverView: some View {
        RadioLogo(station: station, size: cover)
            .overlay(alignment: .topLeading) {
                if playing {
                    RadioLivePill(small: true).padding(5)
                }
            }
            .overlay {
                if playing {
                    RoundedRectangle(cornerRadius: cover * 0.2, style: .continuous)
                        .stroke(RadioVintage.amberLight, lineWidth: 2)
                }
            }
    }

    /// 分类 · 频率（读不出频率显格式，不冒充）
    private var subtitle: String {
        let tail: String = RadioFreq.label(station) ?? RadioStore.formatLabel(station)
        return RadioCategory.of(station) + " · " + tail
    }

    private var unfavButton: some View {
        Button {
            withAnimation(.snappy) { radio.toggleFav(station.id) }
            RadioToast.shared.show("已取消收藏 \(station.name)")
        } label: {
            Image(systemName: "heart.fill")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Color(red: 1, green: 0.36, blue: 0.42))
                .shadow(color: Color(red: 1, green: 0.36, blue: 0.42).opacity(0.55), radius: 6)
                .frame(width: 44, height: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("取消收藏 \(station.name)")
    }

    private var playButton: some View {
        let on: Bool = playing && player.playing
        return Button {
            RadioToast.shared.showIf(RadioPlay.tap(station))
        } label: {
            ZStack {
                if playing && player.loading {
                    ProgressView().tint(RadioVintage.cream)
                } else {
                    Image(systemName: on ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(RadioVintage.cream)
                        .offset(x: on ? 0 : 2)
                }
            }
            .frame(width: 40, height: 40)
            .radioGlassCircle(tint: RadioVintage.glassTint)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hit44(2)
        .accessibilityLabel(on ? "暂停" : "播放")
    }
}

// MARK: - 电台订阅

struct RadioSubsPage: View {
    @ObservedObject private var radio = RadioStore.shared
    @State private var busy: Set<UUID> = []
    @State private var busyAll = false
    @State private var adding = false
    @State private var subURL = ""
    @State private var renaming: RadioSub?
    @State private var newName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(summary)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                if radio.subs.isEmpty { empty }
                ForEach(radio.subs) { s in card(s) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, RadioInset.bottom)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await refreshAll() }
        .background { RadioVintageBackground() }
        .navigationTitle("电台订阅")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { toolbarItems }
        .alert("添加订阅", isPresented: $adding) {
            TextField("M3U 链接 https://…", text: $subURL).textInputAutocapitalization(.never).keyboardType(.URL)
            Button("添加") { addSub() }
            Button("取消", role: .cancel) { subURL = "" }
        } message: { Text("订阅里的台会跟着链接更新，下拉这个页面或点「刷新全部」就能刷新。") }
        .alert("订阅名称", isPresented: renameBinding) {
            TextField("名称", text: $newName)
            Button("好") { if let r = renaming { radio.renameSub(r.id, newName) }; renaming = nil }
            Button("取消", role: .cancel) { renaming = nil }
        }
        .radioToastHost()
        .environment(\.colorScheme, .dark)
    }

    private var summary: String {
        let total: Int = radio.subs.reduce(0) { $0 + radio.stationCount(sub: $1.id) }
        return "\(radio.subs.count) 个订阅源 · 共 \(total) 台"
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button { adding = true } label: { Image(systemName: "plus") }
                .hit44(6)
                .accessibilityLabel("添加订阅")
                .tint(Color.white)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("刷新全部") { Task { await refreshAll() } }
                .fontWeight(.semibold)
                .disabled(radio.subs.isEmpty || busyAll)
                .tint(Color.white)
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Text("还没有订阅").font(.system(size: 15, weight: .semibold))
            Text("添加一个 M3U / M3U8 链接，台名、台标和分组会一起读进来，之后可以随时刷新。")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { adding = true } label: {
                Label("添加订阅", systemImage: "plus").font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 17).frame(minHeight: 40)
                    .background(RadioVintage.amberGradient, in: Capsule())
                    .hit44(2)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    private func card(_ s: RadioSub) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(RadioStore.subTitle(s)).font(.system(size: 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text("\(radio.stationCount(sub: s.id)) 台")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                Text(s.url)
                    .font(.system(size: 12).monospaced())
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1).truncationMode(.middle)
                Text(updatedText(s))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer(minLength: 0)
            refreshButton(s)
        }
        .foregroundStyle(.white)
        .padding(15)
        .radioGlass(22, tint: RadioVintage.glassTint)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .lockedContextMenu {
            Button { Task { await refresh(s.id) } } label: { Label("刷新", systemImage: "arrow.clockwise") }
            Button { newName = RadioStore.subTitle(s); renaming = s } label: { Label("重命名", systemImage: "pencil") }
            Button { UIPasteboard.general.string = s.url } label: { Label("复制链接", systemImage: "doc.on.doc") }
            Button(role: .destructive) { radio.removeSub(s.id) } label: { Label("删除订阅", systemImage: "trash") }
        }
    }

    private func refreshButton(_ s: RadioSub) -> some View {
        let spinning: Bool = busy.contains(s.id)
        return Button { Task { await refresh(s.id) } } label: {
            ZStack {
                if spinning {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "arrow.clockwise").font(.system(size: 16, weight: .semibold))
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(spinning)
        .accessibilityLabel("刷新 \(RadioStore.subTitle(s))")
    }

    private func updatedText(_ s: RadioSub) -> String {
        guard let d = s.updated else { return "还没有更新" }
        return "上次更新 " + d.formatted(.relative(presentation: .named))
    }

    private func refresh(_ id: UUID) async {
        guard !busy.contains(id) else { return }
        busy.insert(id)
        do {
            let n: Int = try await radio.refresh(id)
            RadioToast.shared.show("已更新 \(n) 个电台")
        } catch {
            RadioToast.shared.show("更新失败：\(error.localizedDescription)")
        }
        busy.remove(id)
    }

    private func refreshAll() async {
        guard !busyAll else { return }
        busyAll = true
        busy = Set(radio.subs.map(\.id))
        await radio.refreshAll()
        busy = []
        busyAll = false
        RadioToast.shared.show("订阅已更新")
    }

    private func addSub() {
        let u: String = subURL
        subURL = ""
        Task { @MainActor in
            do {
                let n: Int = try await radio.addSub(u)
                RadioToast.shared.show("订阅导入了 \(n) 个台")
            } catch {
                RadioToast.shared.show("添加失败：\(error.localizedDescription)")
            }
        }
    }
}

// MARK: - 设置

struct RadioSettingsPage: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var showSleep = false
    @State private var showAbout = false
    @State private var askClear = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                qualityRow
                Button { showSleep = true } label: { RadioSetRow(title: "定时关闭") { sleepValue } }
                    .buttonStyle(.plain)
                Button { toggleWiFi() } label: {
                    RadioSetRow(title: "仅 Wi-Fi 播放") { Text(radio.prefs.wifiOnly ? "开" : "关") }
                }
                .buttonStyle(.plain)
                Button { showAbout = true } label: { RadioSetRow(title: "关于") { Text("v" + Self.version) } }
                    .buttonStyle(.plain)
                if !radio.stations.isEmpty {
                    Button { askClear = true } label: {
                        Text("删除全部电台")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.red)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .radioGlass(22, tint: RadioVintage.glassTint)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 14)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, RadioInset.bottom)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background { RadioVintageBackground() }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(isPresented: $showSleep) { RadioSleepSheet() }
        .alert("关于电台", isPresented: $showAbout) {
            Button("好", role: .cancel) {}
        } message: { Text(aboutText) }
        .alert("删除全部电台？", isPresented: $askClear) {
            Button("删除", role: .destructive) { radio.removeAll(); RadioToast.shared.show("已删除全部电台") }
            Button("取消", role: .cancel) {}
        } message: { Text("所有电台、订阅和收藏都会删除，删除后可通过导入电台重新添加。") }
        .radioToastHost()
        .environment(\.colorScheme, .dark)
    }

    static var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
    }

    private var aboutText: String {
        "Hark 电台 v\(Self.version)\n\(radio.stations.count) 个电台 · \(radio.subs.count) 个订阅 · \(radio.favs.count) 个收藏\n电台、收藏和设置只存在这台设备的电台目录里，和音乐、书、视频分开。"
    }

    private var qualityRow: some View {
        LockedMenu {
            ForEach(0..<3, id: \.self) { i in
                Button { setQuality(i) } label: {
                    if radio.prefs.quality == i {
                        Label(RadioPrefs.qualityTitles[i], systemImage: "checkmark")
                    } else {
                        Text(RadioPrefs.qualityTitles[i])
                    }
                }
            }
        } label: {
            RadioSetRow(title: "音质", note: "只对 HLS（m3u8）直播生效，下次换台起作用") { Text(radio.prefs.qualityTitle) }
        }
    }

    @ViewBuilder private var sleepValue: some View {
        if let end = player.sleepAt {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text("剩余 " + RadioListenClock.text(max(end.timeIntervalSince(ctx.date), 0)))
                    .monospacedDigit()
            }
        } else {
            Text("关")
        }
    }

    private func setQuality(_ i: Int) {
        var p: RadioPrefs = radio.prefs
        p.quality = i
        radio.setPrefs(p)
    }

    private func toggleWiFi() {
        var p: RadioPrefs = radio.prefs
        p.wifiOnly.toggle()
        radio.setPrefs(p)
        RadioToast.shared.show(p.wifiOnly ? "已开启仅 Wi-Fi 播放" : "已关闭仅 Wi-Fi 播放")
    }
}

struct RadioSetRow<V: View>: View {
    let title: String
    var note: String? = nil
    @ViewBuilder let value: () -> V

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15)).foregroundStyle(.white)
                if let note { Text(note).font(.caption2).foregroundStyle(.white.opacity(0.45)) }
            }
            Spacer(minLength: 8)
            value()
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, minHeight: 54)
        .radioGlass(22, tint: RadioVintage.glassTint)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

// MARK: - 睡眠定时

struct RadioSleepSheet: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var radio = RadioStore.shared
    @Environment(\.dismiss) private var dismiss
    private let options: [Int] = [15, 30, 45, 60]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RadioSheetTitle(eyebrow: "SLEEP TIMER", title: "睡眠定时")
            RadioFlow(spacing: 10) {
                ForEach(options, id: \.self) { m in
                    RadioChip(title: "\(m) 分钟", on: current == m) { pick(m) }
                }
                RadioChip(title: "关闭", on: current == 0) { pick(0) }
            }
            Spacer(minLength: 0)
            Button { dismiss() } label: {
                Text("取消").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 47)
                    .radioGlassCapsule()
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 14)
        .radioSheet([.height(320)])
    }

    /// 当前选中：开着定时 = 上次选的分钟数，关着 = 0
    private var current: Int {
        guard player.sleepAt != nil else { return 0 }
        return radio.prefs.sleepMinutes
    }

    private func pick(_ m: Int) {
        player.setSleep(minutes: m > 0 ? m : nil)
        var p: RadioPrefs = radio.prefs
        p.sleepMinutes = m
        radio.setPrefs(p)
        RadioToast.shared.show(m > 0 ? "\(m) 分钟后停止播放" : "已关闭睡眠定时")
        dismiss()
    }
}

struct RadioSheetTitle: View {
    let eyebrow: String
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(eyebrow).font(.system(size: 12, weight: .semibold)).kerning(2).foregroundStyle(.white.opacity(0.55))
            Text(title).font(.system(size: 28, weight: .heavy)).foregroundStyle(.white)
        }
    }
}

/// 自动换行的一排胶囊
struct RadioFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW: CGFloat = proposal.width ?? 400
        var x: CGFloat = 0
        var y: CGFloat = 0
        var row: CGFloat = 0
        var widest: CGFloat = 0
        for v in subviews {
            let s: CGSize = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { y += row + spacing; x = 0; row = 0 }
            x += s.width + spacing
            row = max(row, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX
        var y: CGFloat = bounds.minY
        var row: CGFloat = 0
        for v in subviews {
            let s: CGSize = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { y += row + spacing; x = bounds.minX; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            row = max(row, s.height)
        }
    }
}

// MARK: - 排序

struct RadioSortSheet: View {
    @ObservedObject private var radio = RadioStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var order: [RadioStation] = []
    @State private var mode: String? = nil
    @State private var bumped: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            RadioSheetTitle(eyebrow: "SORT", title: "排序")
            HStack(spacing: 10) {
                RadioChip(title: "按名称", on: mode == "name") { apply("name") }
                RadioChip(title: "按格式", on: mode == "fmt") { apply("fmt") }
                RadioChip(title: "默认", on: mode == "def") { apply("def") }
            }
            rows
            buttons
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 14)
        .onAppear(perform: load)
        .radioSheet([.large])
    }

    private var rows: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(order.enumerated()), id: \.element.id) { pair in
                    RadioSortRow(station: pair.element, index: pair.offset, count: order.count,
                                 bumped: bumped == pair.element.id) { d in move(pair.offset, d) }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Text("取消").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 47)
                    .radioGlassCapsule()
            }
            Button { done() } label: {
                Text("完成").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 47)
                    .background(RadioVintage.amberGradient, in: Capsule())
            }
        }
        .buttonStyle(.plain)
    }

    private func load() {
        order = radio.stations
        let seqs: [Int] = order.map { $0.seq ?? 0 }
        mode = seqs == seqs.sorted() ? "def" : nil
    }

    private func apply(_ m: String) {
        switch m {
        case "name":
            order.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case "fmt":
            order.sort { a, b in
                let fa: String = RadioStore.formatLabel(a)
                let fb: String = RadioStore.formatLabel(b)
                if fa != fb { return fa < fb }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        default:
            order.sort { ($0.seq ?? 0) < ($1.seq ?? 0) }
        }
        mode = m
    }

    private func move(_ i: Int, _ d: Int) {
        let j: Int = i + d
        guard order.indices.contains(i), order.indices.contains(j) else { return }
        withAnimation(.snappy(duration: 0.25)) { order.swapAt(i, j) }
        bumped = order[j].id
        mode = nil
    }

    private func done() {
        radio.setOrder(order.map(\.id))
        RadioToast.shared.show("排序已更新")
        dismiss()
    }
}

struct RadioSortRow: View {
    let station: RadioStation
    let index: Int
    let count: Int
    let bumped: Bool
    let move: (Int) -> Void

    var body: some View {
        HStack(spacing: 9) {
            Circle().fill(RadioPastel.of(station).mid).frame(width: 10, height: 10)
            Text(station.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            Text(RadioStore.formatLabel(station)).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
            arrow("chevron.up", enabled: index > 0) { move(-1) }
            arrow("chevron.down", enabled: index < count - 1) { move(1) }
        }
        .padding(.leading, 15)
        .padding(.trailing, 4)
        .frame(minHeight: 49)
        .radioGlassLite(18, tint: bumped ? RadioVintage.amberLight.opacity(0.18) : nil)
    }

    private func arrow(_ icon: String, enabled: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white.opacity(enabled ? 1 : 0.25))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel((icon == "chevron.up" ? "上移 " : "下移 ") + station.name)
    }
}

// MARK: - 导入电台（添加 / 批量粘贴 / M3U 文件）

/// 1.23.278 保存前探测的结果
enum RadioProbe: Equatable {
    case ok
    case fail(String)
    case cancelled
}

/// 试听：单独一个小播放器，只连一下流，不进播放队列
@MainActor
final class RadioPreview: ObservableObject {
    enum Phase { case idle, testing, ok, bad }
    @Published private(set) var state: Phase = .idle
    private var player: AVPlayer?
    private var token = 0

    func test(_ url: String) {
        stop()
        guard let u = URL(string: url.trimmed), u.scheme != nil else { state = .bad; return }
        token += 1
        let my: Int = token
        state = .testing
        if MusicPlayer.shared.playing { MusicPlayer.shared.pause() }
        let p = AVPlayer(url: u)
        player = p
        p.play()
        Task { @MainActor [weak self] in
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, self.token == my else { return }
                if p.timeControlStatus == .playing { self.state = .ok; return }
                if p.currentItem?.status == .failed { self.state = .bad; p.pause(); return }
            }
            guard let self, self.token == my else { return }
            self.state = .bad
            p.pause()
        }
    }

    /// 1.23.278 保存前静音连一下流（不暂停正在放的音乐）：能播 / 失败原因 / 被取消
    func probe(_ url: String) async -> RadioProbe {
        stop()
        let t: String = url.trimmed
        guard let u = URL(string: t), let sc = u.scheme?.lowercased(), !sc.isEmpty, (u.host ?? "").isEmpty == false else {
            state = .bad
            return .fail("链接格式不对")
        }
        token += 1
        let my: Int = token
        state = .testing
        let p = AVPlayer(url: u)
        p.isMuted = true
        player = p
        p.play()
        for _ in 0..<48 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if token != my { p.pause(); return .cancelled }
            if p.timeControlStatus == .playing {
                finish(p, my, ok: true)
                return .ok
            }
            if p.currentItem?.status == .failed {
                let why: String = Self.reason(p.currentItem?.error)
                finish(p, my, ok: false)
                return .fail(why)
            }
        }
        if token != my { p.pause(); return .cancelled }
        finish(p, my, ok: false)
        return .fail("连接超时")
    }

    private func finish(_ p: AVPlayer, _ my: Int, ok: Bool) {
        p.pause()
        guard token == my else { return }
        player = nil
        state = ok ? .ok : .bad
    }

    /// 把系统错误翻成一句短话
    nonisolated static func reason(_ error: Error?) -> String {
        guard let error else { return "无法播放这个地址" }
        let ns: NSError = error as NSError
        let under: NSError? = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        let codes: [Int] = [ns.code, under?.code ?? 0]
        let domains: [String] = [ns.domain, under?.domain ?? ""]
        if domains.contains(NSURLErrorDomain) || codes.contains(where: { $0 <= -1000 && $0 > -1300 }) {
            if codes.contains(NSURLErrorTimedOut) { return "连接超时" }
            if codes.contains(NSURLErrorNotConnectedToInternet) { return "网络未连接" }
            if codes.contains(NSURLErrorCannotFindHost) || codes.contains(NSURLErrorDNSLookupFailed) { return "找不到服务器" }
            if codes.contains(NSURLErrorCannotConnectToHost) { return "服务器拒绝连接" }
            if codes.contains(NSURLErrorFileDoesNotExist) || codes.contains(NSURLErrorBadServerResponse) { return "地址不存在或已失效" }
            if codes.contains(NSURLErrorSecureConnectionFailed) || codes.contains(NSURLErrorServerCertificateUntrusted) { return "安全连接失败" }
        }
        if codes.contains(-11828) || codes.contains(-11829) || codes.contains(-12847) { return "不支持这个格式" }
        if codes.contains(-12938) || codes.contains(-12660) { return "地址不存在或已失效" }
        let d: String = ns.localizedDescription
        return d.isEmpty ? "无法播放这个地址" : d
    }

    func stop() {
        token += 1
        player?.pause()
        player = nil
        if state == .testing { state = .idle }
    }
}

/// 1.23.278 导入电台整页（首页 ⋯ / 空状态打开）：玻璃气泡大卡、链接 / 名称 / 分类 / 颜色四行玻璃、试听、渐变「保存」、
/// 批量粘贴 / 从文件导入 M3U；保存时先静音连一下流，连不上 →「添加失败」，同一个流地址已经有了 →「重复添加」
struct RadioImportSheet: View {
    /// 「打开这个电台」：交给打开导入页的地方去开播放页
    var onOpen: ((RadioStation) -> Void)? = nil

    enum Phase: Equatable {
        case form
        case fail(String, String)
        case dup(UUID)
    }

    @ObservedObject private var radio = RadioStore.shared
    @StateObject private var preview = RadioPreview()
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .form
    @State private var name = ""
    @State private var url = ""
    @State private var cat = "流行"
    @State private var color = RadioPalette.pickerHex[0]
    @State private var note: String?
    @State private var testedURL = ""
    @State private var saving = false
    @State private var batch = false
    @State private var batchText = ""
    @State private var importFile = false
    @FocusState private var urlFocused: Bool

    var body: some View {
        ZStack {
            // 1.23.374 添加表单暖棕；成功/失败/重复结果页恢复原样子（蓝湖）只加透明清玻璃
            if phase == .form {
                RadioVintageBackground()
            } else {
                RadioLakeBackground()
            }
            VStack(spacing: 0) {
                topBar
                ScrollView(.vertical, showsIndicators: false) {
                    page
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .environment(\.colorScheme, .dark)
        .radioToastHost()
        .onDisappear { preview.stop() }
        .sheet(isPresented: $batch) { batchSheet }
        .fileImporter(isPresented: $importFile, allowedContentTypes: Self.m3uTypes, allowsMultipleSelection: false) { r in
            importM3U(r)
        }
    }

    static var m3uTypes: [UTType] {
        [UTType(filenameExtension: "m3u") ?? .plainText, UTType(filenameExtension: "m3u8") ?? .plainText, .plainText]
    }

    // MARK: 顶栏

    private var topBar: some View {
        ZStack {
            Text("导入电台")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
            HStack {
                Button { back() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .radioGlassCircle(tint: phase == .form ? RadioVintage.glassTint : RadioPalette.glacier.opacity(0.14))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .hit44(1)
                .accessibilityLabel(phase == .form ? "返回" : "返回填写")
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 5)
        .padding(.bottom, 5)
    }

    private func back() {
        if phase == .form {
            dismiss()
        } else {
            withAnimation(.snappy) { phase = .form }
        }
    }

    @ViewBuilder private var page: some View {
        switch phase {
        case .form:
            formPage
        case .fail(let u, let why):
            RadioAddFailView(url: u, reason: why, busy: saving,
                             onRetry: { retry(u) },
                             onEdit: { editLink(u) })
        case .dup(let id):
            dupPage(id)
        }
    }

    // MARK: 表单

    private var formPage: some View {
        VStack(spacing: 13) {
            RadioImportHero(title: "添加网络电台", subtitle: "支持 MP3、M3U8、AAC 链接", warm: true) {
                Image(systemName: "plus")
                    .font(.system(size: 47, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .shadow(color: RadioPalette.haze.opacity(0.6), radius: 8)
            }
            .padding(.bottom, 4)
            urlRow
            nameRow
            categoryRow
            colorRow
            testRow
            RadioGradientButton(title: "保存", busy: saving, amber: true) { save() }
                .padding(.top, 4)
            moreRow
        }
    }

    private var urlRow: some View {
        RadioInputRow(icon: "link", warm: true) {
            TextField("请输入电台链接", text: $url)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.done)
                .focused($urlFocused)
        }
    }

    private var nameRow: some View {
        RadioInputRow(icon: "tag", warm: true) {
            TextField("电台名称（可选）", text: $name)
        }
    }

    private var categoryRow: some View {
        LockedMenu {
            ForEach(RadioArt.categories, id: \.self) { c in
                Button { cat = c } label: {
                    if cat == c { Label(c, systemImage: "checkmark") } else { Text(c) }
                }
            }
        } label: {
            RadioInputRow(icon: "square.grid.2x2", warm: true) {
                HStack {
                    Text("分类").foregroundStyle(RadioVintage.cream)
                    Spacer(minLength: 8)
                    Text(cat).foregroundStyle(RadioVintage.cream.opacity(0.72))
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(RadioVintage.cream.opacity(0.6))
                }
            }
        }
    }

    private var colorRow: some View {
        RadioInputRow(icon: "paintpalette", warm: true) {
            HStack(spacing: 2) {
                Text("颜色").foregroundStyle(RadioVintage.cream)
                Spacer(minLength: 6)
                ForEach(RadioPalette.pickerHex, id: \.self) { hex in
                    Button { color = hex } label: { RadioColorDot(hex: hex, on: color == hex) }
                        .buttonStyle(.plain)
                        .hit44(1)
                        .accessibilityLabel("颜色 \(hex)")
                        .accessibilityAddTraits(color == hex ? .isSelected : [])
                }
            }
        }
    }

    private var testRow: some View {
        HStack(spacing: 12) {
            Button { runTest() } label: {
                Label("试听", systemImage: "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(RadioPalette.ok)
                    .padding(.horizontal, 17)
                    .frame(minHeight: 42)
                    .radioGlassCapsule(tint: RadioVintage.glassTint)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .hit44(1)
            statusText
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    @ViewBuilder private var statusText: some View {
        let t: String? = statusString
        if let t {
            Text(t)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(statusColor)
                .lineLimit(2)
        }
    }

    private var statusString: String? {
        if let note { return note }
        switch preview.state {
        case .idle: return nil
        case .testing: return "正在连接…"
        case .ok: return "可以播放"
        case .bad: return "无法连接"
        }
    }

    private var statusColor: Color {
        if note != nil { return RadioPalette.glacier.opacity(0.8) }
        switch preview.state {
        case .ok: return RadioPalette.ok
        case .bad: return RadioPalette.warn
        default: return RadioPalette.glacier.opacity(0.8)
        }
    }

    private var moreRow: some View {
        HStack {
            Button { batch = true } label: { Text("批量粘贴").frame(minHeight: 44) }
            Spacer(minLength: 12)
            Button { importFile = true } label: { Text("从文件导入 M3U").frame(minHeight: 44) }
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(RadioVintage.cream.opacity(0.88))
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    // MARK: 重复添加

    @ViewBuilder private func dupPage(_ id: UUID) -> some View {
        if let s = radio.stations.first(where: { $0.id == id }) {
            RadioAddDupView(station: s,
                            onOpen: { open(s) },
                            onChange: { changeLink() })
        } else {
            formPage
        }
    }

    // MARK: 批量粘贴

    private var batchSheet: some View {
        NavigationStack {
            TextEditor(text: $batchText)
                .font(.footnote.monospaced())
                .scrollContentBackground(.hidden)
                .padding(.horizontal)
                .overlay(alignment: .topLeading) {
                    if batchText.isEmpty {
                        Text("每行一个：台名,地址\n或直接粘贴 M3U 内容").font(.footnote).foregroundStyle(.tertiary)
                            .padding(.horizontal, 22).padding(.top, 8).allowsHitTesting(false)
                    }
                }
                .navigationTitle("批量添加电台").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { batch = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("添加") { addBatch() }.disabled(batchText.trimmed.isEmpty)
                    }
                }
        }
        .radioSheet([.large])
    }

    // MARK: 动作

    private func runTest() {
        note = nil
        testedURL = url.trimmed
        preview.test(url)
    }

    private func save() {
        let u: String = url.trimmed
        guard !u.isEmpty else { note = "请填写电台链接"; return }
        guard !saving else { return }
        if let d = radio.duplicate(of: u) {
            preview.stop()
            withAnimation(.snappy) { phase = .dup(d.id) }
            return
        }
        note = nil
        let known: Bool = preview.state == .ok && testedURL == u
        saving = true
        Task { @MainActor in
            var r: RadioProbe = .ok
            if !known { r = await preview.probe(u) }
            saving = false
            switch r {
            case .cancelled:
                return
            case .fail(let why):
                withAnimation(.snappy) { phase = .fail(u, why) }
            case .ok:
                commit(u)
            }
        }
    }

    private func commit(_ u: String) {
        preview.stop()
        if let d = radio.duplicate(of: u) {
            withAnimation(.snappy) { phase = .dup(d.id) }
            return
        }
        guard radio.add(name: name, url: u, group: cat, color: color), let added = radio.station(url: u) else {
            withAnimation(.snappy) { phase = .fail(u, "链接格式不对") }
            return
        }
        RadioToast.shared.show("已添加 " + added.name)
        RadioToast.shared.showIf(RadioPlay.play(added))
        dismiss()
    }

    private func retry(_ u: String) {
        url = u
        save()
    }

    private func editLink(_ u: String) {
        url = u
        withAnimation(.snappy) { phase = .form }
        focusURL()
    }

    private func changeLink() {
        url = ""
        withAnimation(.snappy) { phase = .form }
        focusURL()
    }

    private func focusURL() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            urlFocused = true
        }
    }

    private func open(_ s: RadioStation) {
        if RadioStore.shared.station(for: MusicPlayer.shared.current)?.id != s.id {
            RadioToast.shared.showIf(RadioPlay.play(s))
        }
        dismiss()
        onOpen?(s)
    }

    private func addBatch() {
        let n: Int = radio.importM3U(batchText)
        batchText = ""
        batch = false
        note = "添加了 \(n) 个电台"
    }

    private func importM3U(_ r: Result<[URL], Error>) {
        guard case .success(let urls) = r, let u = urls.first else { return }
        let ok: Bool = u.startAccessingSecurityScopedResource()
        defer { if ok { u.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: u) else { note = "读不了这个文件"; return }
        let text: String = MusicCue.decode(d) ?? String(decoding: d, as: UTF8.self)
        note = "导入了 \(radio.importM3U(text)) 个电台"
    }
}

/// 导入页顶部的玻璃大卡：玻璃气泡 + 大标题 + 小字
struct RadioImportHero<Icon: View>: View {
    let title: String
    let subtitle: String
    /// 1.23.374 添加表单暖棕玻璃；结果页 false = 原样子 + 透明清玻璃
    var warm: Bool = false
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        VStack(spacing: 11) {
            RadioGlassBubble(size: 118, warm: warm) { icon() }
                .padding(.top, 6)
            Text(title)
                .font(.system(size: 26, weight: .heavy))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
                .lineLimit(2)
                .shadow(color: RadioPalette.deepSea.opacity(0.35), radius: 6, y: 1)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(warm ? RadioVintage.cream.opacity(0.85) : RadioPalette.glacier.opacity(0.85))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.horizontal, 16)
        .radioGlass(26, tint: warm ? RadioVintage.glassTint : RadioPalette.cardTint)
    }
}

/// 一行玻璃输入：左边图标 + 内容
struct RadioInputRow<Content: View>: View {
    let icon: String
    var warm: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(warm ? RadioVintage.amberLight : RadioPalette.glacier.opacity(0.85))
                .frame(width: 23)
            content()
                .font(.system(size: 15))
                .foregroundStyle(warm ? RadioVintage.cream : Color.white)
        }
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .radioGlass(18, tint: warm ? RadioVintage.glassTint : RadioPalette.cardTint)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// 颜色圆点（选中 = 外面一圈白）
struct RadioColorDot: View {
    let hex: String
    let on: Bool

    var body: some View {
        let v: (Double, Double, Double) = RadioArt.rgb(hex) ?? (1, 1, 1)
        let c: Color = Color(red: v.0, green: v.1, blue: v.2)
        return ZStack {
            Circle().fill(c).frame(width: 21, height: 21)
                .overlay { Circle().stroke(Color.white.opacity(0.35), lineWidth: 0.6) }
            if on {
                Circle().stroke(Color.white.opacity(0.9), lineWidth: 2).frame(width: 28, height: 28)
            }
        }
        .frame(width: 36, height: 44)
        .contentShape(Rectangle())
        .accessibilityLabel(on ? "已选颜色" : "颜色")
    }
}

/// 1.23.278「添加失败」：链接 + 原因 + 三条建议；重试 / 修改链接
struct RadioAddFailView: View {
    let url: String
    let reason: String
    let busy: Bool
    let onRetry: () -> Void
    let onEdit: () -> Void

    static let tips: [String] = ["检查链接是否完整", "确认是 MP3 / M3U8 / AAC 地址", "切换网络后重试"]

    var body: some View {
        VStack(spacing: 13) {
            RadioImportHero(title: "添加失败", subtitle: "无法连接到这个电台") {
                Image(systemName: "exclamationmark")
                    .font(.system(size: 52, weight: .bold))
                    .foregroundStyle(RadioPalette.warn)
            }
            .padding(.bottom, 4)
            urlBlock
            tipsCard
            Spacer(minLength: 22)
            RadioGradientButton(title: "重试", busy: busy, action: onRetry)
            Button(action: onEdit) {
                Text("修改链接")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RadioPalette.sky.opacity(0.9))
                    .frame(minHeight: 44)
                    .padding(.horizontal, 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var urlBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            RadioInputRow(icon: "link") {
                Text(url)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
            }
            Text(reason)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(RadioPalette.warn)
                .padding(.leading, 49)
        }
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(Self.tips.enumerated()), id: \.offset) { pair in
                if pair.offset > 0 {
                    Rectangle().fill(Color.white.opacity(0.18)).frame(height: 0.7)
                }
                Text(pair.element)
                    .font(.system(size: 15))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 47, alignment: .leading)
            }
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 3)
        .radioGlass(19, tint: RadioPalette.cardTint)
    }
}

/// 1.23.278「重复添加」：已有的那个台（可直接播放，收藏了显示「已收藏」）；打开这个电台 / 换一个链接
struct RadioAddDupView: View {
    let station: RadioStation
    let onOpen: () -> Void
    let onChange: () -> Void

    var body: some View {
        VStack(spacing: 13) {
            RadioImportHero(title: "这个电台已经在了", subtitle: "同一个流地址不会重复添加") { dupIcon }
                .padding(.bottom, 4)
            RadioDupCard(station: station)
            Spacer(minLength: 28)
            RadioGradientButton(title: "打开这个电台", action: onOpen)
            Button(action: onChange) {
                Text("换一个链接")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RadioPalette.glacier.opacity(0.9))
                    .padding(.horizontal, 19)
                    .frame(minHeight: 44)
                    .radioGlassCapsule(tint: RadioPalette.glacier.opacity(0.10))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private var dupIcon: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: "doc.on.doc.fill")
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(RadioPalette.lavender.opacity(0.95))
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(Color.white, RadioPalette.lavender)
                .offset(x: 8, y: 6)
        }
    }
}

struct RadioDupCard: View {
    let station: RadioStation
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared

    private var live: Bool { radio.station(for: player.current)?.id == station.id }
    private var on: Bool { live && player.playing }

    var body: some View {
        HStack(spacing: 13) {
            RadioLogo(station: station, size: 66)
            info
            Spacer(minLength: 6)
            playButton
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .radioGlass(21, tint: RadioPalette.cardTint)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(station.name)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(RadioPalette.glacier.opacity(0.7))
                .lineLimit(1)
            if radio.isFav(station.id) { favBadge }
        }
    }

    private var subtitle: String {
        let fmt: String = RadioStore.formatLabel(station)
        guard let g = station.group, !g.isEmpty else { return fmt }
        return g + " · " + fmt
    }

    private var favBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: "heart.fill").foregroundStyle(Color(red: 1, green: 0.36, blue: 0.5))
            Text("已收藏").foregroundStyle(.white)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background { Capsule().fill(RadioPalette.sunset.opacity(0.22)) }
        .overlay { Capsule().stroke(Color.white.opacity(0.3), lineWidth: 0.6) }
    }

    private var playButton: some View {
        Button {
            RadioToast.shared.showIf(RadioPlay.tap(station))
        } label: {
            Image(systemName: on ? "pause.fill" : "play.fill")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
                .offset(x: on ? 0 : 2)
                .frame(width: 46, height: 46)
                .radioGlassCircle(tint: RadioPalette.glacier.opacity(0.12))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "暂停" : "播放")
    }
}

// MARK: - 1.23.399 电台搜索页（下方菜单的搜索：在电台通道点搜索只显示电台内容）
// 新搜索页面只含「我的收藏」和「全部电台」两区，每一行四个电台；可搜台名 / 分类 / 格式（支持拼音），点台播放。
// 背景暖棕分早 / 中 / 晚（RadioVintageBackground），不加早上好类提示；格子液态玻璃 2.0 透明清玻璃（RadioTile 的 radioGlassLite）。

struct RadioSearchView: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var q = ""
    @State private var width: CGFloat = 393
    /// 台名拼音键缓存（台名 -> 全拼 / 首字母），台增删改名后重算
    @State private var pinyin: [String: String] = [:]

    private var trimmed: String { q.trimmingCharacters(in: .whitespaces) }

    private func hit(_ s: RadioStation) -> Bool {
        let t: String = trimmed
        if t.isEmpty { return true }
        if s.name.localizedCaseInsensitiveContains(t) { return true }
        if let g = s.group, g.localizedCaseInsensitiveContains(t) { return true }
        if RadioStore.formatLabel(s).localizedCaseInsensitiveContains(t) { return true }
        let qq: String = t.lowercased().filter { $0 != " " }
        guard !qq.isEmpty, qq.allSatisfy({ $0.isASCII }), let k = pinyin[s.name], !k.isEmpty else { return false }
        return PinyinKey.match(k, qq)
    }

    private var favHits: [RadioStation] { radio.favStations.filter(hit) }
    private var allHits: [RadioStation] { radio.stations.filter(hit) }
    private var playingId: UUID? { radio.station(for: player.current)?.id }
    /// 一行四个：边距 16x2 + 列距 10x3，宽屏内容限宽居中格子不撑太大
    private var side: CGFloat { max((min(width - 32, 640) - 30) / 4, 64) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    RadioSearchField(text: $q, placeholder: "搜索电台", warm: true)
                    if radio.stations.isEmpty {
                        empty("还没有电台", "先在电台页添加电台，再回来搜索")
                    } else if favHits.isEmpty && allHits.isEmpty {
                        empty("没有找到电台", "换个台名或分类试试")
                    } else {
                        if !favHits.isEmpty { section("我的收藏", icon: "heart.fill", list: favHits) }
                        if !allHits.isEmpty { section("全部电台", icon: "radio", list: allHits) }
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, RadioInset.bottom)
            }
            .scrollDismissesKeyboard(.immediately)
            .scrollIndicators(.hidden)
            .background { RadioVintageBackground() }
            .environment(\.colorScheme, .dark)
            .navigationTitle("搜索电台")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)   // 518 无返回键，右滑返回
            .radioToastHost()
            .searchSwipeBackRoot518()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
        .task(id: radio.stations.map(\.name).joined(separator: "\n")) {
            let names: [String] = Array(Set(radio.stations.map(\.name)))
            let built: [String: String] = await Task.detached(priority: .utility) {
                var out: [String: String] = [:]
                for n in names { out[n] = PinyinKey.key(n) }
                return out
            }.value
            if !Task.isCancelled { pinyin = built }
        }
    }

    private func section(_ title: String, icon: String, list: [RadioStation]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(RadioVintage.amberLight)
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(RadioVintage.cream)
                Text("\(list.count) 台")
                    .font(.system(size: 12))
                    .foregroundStyle(RadioVintage.cream.opacity(0.66))
                Spacer(minLength: 0)
            }
            LazyVGrid(columns: RadioLayout.columns(4), alignment: .leading, spacing: 10) {
                ForEach(list) { s in
                    RadioTile(station: s, side: side, playing: playingId == s.id)
                }
            }
        }
    }

    private func empty(_ title: String, _ sub: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "radio")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(RadioVintage.cream.opacity(0.6))
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(RadioVintage.cream)
            Text(sub)
                .font(.system(size: 12))
                .foregroundStyle(RadioVintage.cream.opacity(0.66))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .radioGlass(19, tint: RadioVintage.glassTint)
    }
}
