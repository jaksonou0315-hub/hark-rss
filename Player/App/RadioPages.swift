import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

// MARK: - 1.23.276 电台通道：推入的页面（更多电台 / 整理电台 / 我的收藏 / 电台订阅 / 设置）和公用小部件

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
    static let gap: CGFloat = 14

    /// 格子列数 / 边长：手机至少三列；iPad 宽了多几列，单格不超过 180
    static func grid(_ width: CGFloat, regular: Bool) -> (Int, CGFloat) {
        let w: CGFloat = max(width, 280)
        let minSide: CGFloat = regular ? 140 : 100
        let fit: Int = Int((w + gap) / (minSide + gap))
        let capped: Int = Int(((w + gap) / (180 + gap)).rounded(.up))
        let cols: Int = max(3, max(fit, capped))
        let side: CGFloat = floor((w - gap * CGFloat(cols - 1)) / CGFloat(cols))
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
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .musicGlassCapsule()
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
            .presentationCornerRadius(32)
            .presentationSizing(.form)
            .presentationBackground { RadioSheetBackground() }
            .environment(\.colorScheme, .dark)
    }
}

struct RadioSheetBackground: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            LinearGradient(colors: [Color(red: 0.24, green: 0.16, blue: 0.19).opacity(0.85), Color(red: 0.11, green: 0.11, blue: 0.14).opacity(0.92)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

/// 页面底色：深色 + 当前台颜色的两团柔光（不用图片，不在 body 里解码）
struct RadioAmbient: View {
    var color: Color
    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.06, blue: 0.08)
            RadialGradient(colors: [color.opacity(0.42), .clear], center: .topLeading, startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Color(red: 0.3, green: 0.42, blue: 0.25).opacity(0.30), .clear], center: .trailing, startRadius: 0, endRadius: 460)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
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

/// 胶囊选项（选中 = 白底黑字）
struct RadioChip: View {
    let title: String
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(on ? .semibold : .regular))
                .foregroundStyle(on ? Color.black : Color.white)
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .background { chipBack }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var chipBack: some View {
        if on {
            Capsule().fill(Color.white)
        } else {
            Capsule().fill(Color.white.opacity(0.07))
                .overlay { Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.8) }
        }
    }
}

struct RadioSearchField: View {
    @Binding var text: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索电台", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
        .musicGlassCapsule()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            RadioLogo(station: station, size: side)
                .overlay { ring }
                .overlay(alignment: .bottomTrailing) { level }
                .padding(.bottom, 6)
            Text(station.name)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(RadioStore.formatLabel(station))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
        }
        .frame(width: side, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var ring: some View {
        if playing {
            RoundedRectangle(cornerRadius: side * 0.2, style: .continuous)
                .stroke(Color.white, lineWidth: 2.5)
        }
    }

    @ViewBuilder private var level: some View {
        if playing {
            RadioLevel(color: .white, on: MusicPlayer.shared.playing, bars: 4, height: 12)
                .padding(8)
                .background(Color.black.opacity(0.3), in: Capsule())
                .padding(side * 0.07)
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

/// 「更多电台 ›」格子
struct RadioMoreTile: View {
    let side: CGFloat
    var body: some View {
        NavigationLink(value: MusicRoute.radio(.more)) {
            VStack(alignment: .leading, spacing: 3) {
                Text("更多电台 ›")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: side, height: side)
                    .musicGlass(side * 0.2)
                Spacer(minLength: 0)
            }
            .frame(width: side, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

/// 推入页的底部留白（全局迷你播放条在下面）
@MainActor
enum RadioInset {
    static var bottom: CGFloat { MusicPlayer.shared.current == nil ? 30 : 110 }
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

    private var categories: [String] {
        var count: [String: Int] = [:]
        for s in radio.stations {
            if let g = s.group, !g.isEmpty { count[g, default: 0] += 1 }
        }
        let top: [String] = count.sorted { a, b in a.value != b.value ? a.value > b.value : a.key < b.key }.prefix(24).map(\.key)
        return top
    }

    private var list: [RadioStation] {
        let needle: String = q.trimmed
        return radio.stations.filter { s in
            let okC: Bool = cat == "全部" || s.group == cat
            if !okC { return false }
            if needle.isEmpty { return true }
            let hay: String = s.name + " " + (s.group ?? "") + " " + s.url
            return hay.localizedCaseInsensitiveContains(needle)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RadioSearchField(text: $q)
                categoryRow
                grid
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, selecting ? 120 : RadioInset.bottom)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .background { RadioAmbient(color: RadioAccent.color) }
        .navigationTitle(organize ? "整理电台" : "更多电台")
        .navigationBarTitleDisplayMode(.inline)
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
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if organize {
            Button(selecting ? "完成" : "选择") {
                if selecting { endSelect() } else { picked = []; withAnimation(.snappy) { selecting = true } }
            }
            .fontWeight(.semibold)
            }
        }
    }

    @ViewBuilder private var categoryRow: some View {
        let cats: [String] = categories
        if !cats.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    RadioChip(title: "全部", on: cat == "全部") { cat = "全部" }
                    ForEach(cats, id: \.self) { c in
                        RadioChip(title: c, on: cat == c) { cat = c }
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private var grid: some View {
        let layout: (Int, CGFloat) = RadioLayout.grid(width, regular: hSize == .regular)
        let items: [RadioStation] = list
        let playingId: UUID? = radio.station(for: player.current)?.id
        return LazyVGrid(columns: RadioLayout.columns(layout.0), alignment: .leading, spacing: 18) {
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
                Text(radio.stations.isEmpty ? "还没有电台" : "没有找到匹配的电台")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(.top, 60)
            }
        }
    }

    @ViewBuilder private func cell(_ s: RadioStation, side: CGFloat, playing: Bool) -> some View {
        if selecting {
            Button { toggle(s.id) } label: {
                RadioTileLabel(station: s, side: side, playing: playing)
                    .overlay(alignment: .topTrailing) { RadioCheck(on: picked.contains(s.id)).padding(side * 0.05) }
            }
            .buttonStyle(.plain)
        } else if organize {
            RadioTile(station: s, side: side, playing: playing, onRename: { newName = s.name; renaming = s })
                .overlay(alignment: .topLeading) { minus(s) }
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
                .background(Color.red, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: -14, y: -14)
        .accessibilityLabel("删除 \(s.name)")
    }

    private var selectBar: some View {
        let ids: [UUID] = list.map(\.id)
        let all: Bool = !ids.isEmpty && ids.allSatisfy { picked.contains($0) }
        return HStack(spacing: 6) {
            Text("已选 \(picked.count) 个").font(.headline).foregroundStyle(.white)
            Spacer(minLength: 4)
            Button(all ? "取消全选" : "全选") {
                if all { picked.subtract(ids) } else { picked.formUnion(ids) }
            }
            .frame(minHeight: 44).padding(.horizontal, 8)
            Button {
                pendingDelete = Array(picked)
                askDelete = true
            } label: {
                Text("删除").fontWeight(.bold).foregroundStyle(.white)
                    .padding(.horizontal, 20).frame(minHeight: 44)
                    .background(Color.red.opacity(picked.isEmpty ? 0.35 : 1), in: Capsule())
            }
            .disabled(picked.isEmpty)
            Button("取消") { endSelect() }
                .frame(minHeight: 44).padding(.horizontal, 8)
        }
        .buttonStyle(.plain)
        .font(.body.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 8)
        .musicGlassCapsule()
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

struct RadioCheck: View {
    let on: Bool
    var body: some View {
        ZStack {
            if on {
                Circle().fill(Color.blue)
                Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(.white)
            } else {
                Circle().stroke(Color.white, lineWidth: 2.5)
            }
        }
        .frame(width: 28, height: 28)
    }
}

// MARK: - 我的收藏

struct RadioFavoritesPage: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var width: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("收藏 · \(radio.favs.count)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white.opacity(0.6))
                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, RadioInset.bottom)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background { RadioAmbient(color: RadioAccent.color) }
        .navigationTitle("我的收藏")
        .navigationBarTitleDisplayMode(.inline)
        .radioToastHost()
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        let favs: [RadioStation] = radio.favStations
        if favs.isEmpty {
            Text("点播放页的 ♥ 收藏电台")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.55))
                .frame(maxWidth: .infinity)
                .padding(.top, 100)
        } else {
            favGrid(favs)
        }
    }

    private func favGrid(_ favs: [RadioStation]) -> some View {
        let layout: (Int, CGFloat) = RadioLayout.grid(width, regular: hSize == .regular)
        let playingId: UUID? = radio.station(for: player.current)?.id
        return LazyVGrid(columns: RadioLayout.columns(layout.0), alignment: .leading, spacing: 18) {
            ForEach(favs) { s in
                RadioTile(station: s, side: layout.1, playing: playingId == s.id)
                    .overlay(alignment: .topTrailing) { unfav(s, side: layout.1) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
    }

    private func unfav(_ s: RadioStation, side: CGFloat) -> some View {
        Button {
            withAnimation(.snappy) { radio.toggleFav(s.id) }
            RadioToast.shared.show("已取消收藏 \(s.name)")
        } label: {
            Image(systemName: "heart.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color(red: 1, green: 0.36, blue: 0.42))
                .frame(width: 28, height: 28)
                .background(Color.black.opacity(0.35), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("取消收藏 \(s.name)")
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
            VStack(alignment: .leading, spacing: 14) {
                Text(summary)
                    .font(.subheadline.weight(.bold))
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
        .background { RadioAmbient(color: RadioAccent.color) }
        .navigationTitle("电台订阅")
        .navigationBarTitleDisplayMode(.inline)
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
                .accessibilityLabel("添加订阅")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("刷新全部") { Task { await refreshAll() } }
                .fontWeight(.semibold)
                .disabled(radio.subs.isEmpty || busyAll)
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Text("还没有订阅").font(.headline)
            Text("添加一个 M3U / M3U8 链接，台名、台标和分组会一起读进来，之后可以随时刷新。")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { adding = true } label: {
                Label("添加订阅", systemImage: "plus").fontWeight(.semibold)
                    .padding(.horizontal, 20).frame(minHeight: 44)
                    .musicGlassCapsule(true)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private func card(_ s: RadioSub) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(RadioStore.subTitle(s)).font(.title3.weight(.bold)).lineLimit(1)
                    Text("\(radio.stationCount(sub: s.id)) 台")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                Text(s.url)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1).truncationMode(.middle)
                Text(updatedText(s))
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer(minLength: 0)
            refreshButton(s)
        }
        .foregroundStyle(.white)
        .padding(18)
        .musicGlass(26)
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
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
                    Image(systemName: "arrow.clockwise").font(.title3.weight(.semibold))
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
            VStack(spacing: 14) {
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
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.red)
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .musicGlass(26)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 20)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, RadioInset.bottom)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background { RadioAmbient(color: RadioAccent.color) }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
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
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body).foregroundStyle(.white)
                if let note { Text(note).font(.caption2).foregroundStyle(.white.opacity(0.45)) }
            }
            Spacer(minLength: 8)
            value()
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, minHeight: 62)
        .musicGlass(26)
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

// MARK: - 睡眠定时

struct RadioSleepSheet: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var radio = RadioStore.shared
    @Environment(\.dismiss) private var dismiss
    private let options: [Int] = [15, 30, 45, 60]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            RadioSheetTitle(eyebrow: "SLEEP TIMER", title: "睡眠定时")
            RadioFlow(spacing: 10) {
                ForEach(options, id: \.self) { m in
                    RadioChip(title: "\(m) 分钟", on: current == m) { pick(m) }
                }
                RadioChip(title: "关闭", on: current == 0) { pick(0) }
            }
            Spacer(minLength: 0)
            Button { dismiss() } label: {
                Text("取消").font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .musicGlassCapsule()
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, 16)
        .radioSheet([.height(360)])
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
            Text(eyebrow).font(.footnote.weight(.semibold)).kerning(2).foregroundStyle(.white.opacity(0.55))
            Text(title).font(.largeTitle.weight(.heavy)).foregroundStyle(.white)
        }
    }
}

/// 自动换行的一排胶囊
struct RadioFlow: Layout {
    var spacing: CGFloat = 10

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
        VStack(alignment: .leading, spacing: 16) {
            RadioSheetTitle(eyebrow: "SORT", title: "排序")
            HStack(spacing: 10) {
                RadioChip(title: "按名称", on: mode == "name") { apply("name") }
                RadioChip(title: "按格式", on: mode == "fmt") { apply("fmt") }
                RadioChip(title: "默认", on: mode == "def") { apply("def") }
            }
            rows
            buttons
        }
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, 16)
        .onAppear(perform: load)
        .radioSheet([.large])
    }

    private var rows: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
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
        HStack(spacing: 14) {
            Button { dismiss() } label: {
                Text("取消").font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .musicGlassCapsule()
            }
            Button { done() } label: {
                Text("完成").font(.headline).foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Color(red: 0.95, green: 0.55, blue: 0.42), in: Capsule())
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
        HStack(spacing: 10) {
            Circle().fill(RadioArt.color(station)).frame(width: 12, height: 12)
            Text(station.name).font(.headline).foregroundStyle(.white).lineLimit(1)
            Spacer(minLength: 6)
            Text(RadioStore.formatLabel(station)).font(.subheadline).foregroundStyle(.white.opacity(0.55))
            arrow("chevron.up", enabled: index > 0) { move(-1) }
            arrow("chevron.down", enabled: index < count - 1) { move(1) }
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .frame(minHeight: 56)
        .background(Color.white.opacity(bumped ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func arrow(_ icon: String, enabled: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.body.weight(.bold))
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

    func stop() {
        token += 1
        player?.pause()
        player = nil
        if state == .testing { state = .idle }
    }
}

struct RadioImportSheet: View {
    @ObservedObject private var radio = RadioStore.shared
    @StateObject private var preview = RadioPreview()
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var cat = "流行"
    @State private var color = RadioArt.palette[0]
    @State private var note: String?
    @State private var batch = false
    @State private var batchText = ""
    @State private var importFile = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                RadioSheetTitle(eyebrow: "ADD STATION", title: "添加电台")
                field("名称") { TextField("电台名称", text: $name) }
                field("流地址") {
                    TextField("https://… .mp3 / .aac / .m3u8", text: $url)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                }
                label("分类")
                RadioFlow(spacing: 10) {
                    ForEach(RadioArt.categories, id: \.self) { c in
                        RadioChip(title: c, on: cat == c) { cat = c }
                    }
                }
                label("颜色")
                dots
                status
                actions
                more
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .onDisappear { preview.stop() }
        .sheet(isPresented: $batch) { batchSheet }
        .fileImporter(isPresented: $importFile, allowedContentTypes: Self.m3uTypes, allowsMultipleSelection: false) { r in
            importM3U(r)
        }
        .radioSheet([.large])
    }

    static var m3uTypes: [UTType] {
        [UTType(filenameExtension: "m3u") ?? .plainText, UTType(filenameExtension: "m3u8") ?? .plainText, .plainText]
    }

    private func label(_ t: String) -> some View {
        Text(t).font(.subheadline.weight(.bold)).foregroundStyle(.white.opacity(0.6))
    }

    private func field<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            label(title)
            content()
                .padding(.horizontal, 18)
                .frame(minHeight: 54)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 0.8) }
        }
    }

    private var dots: some View {
        HStack(spacing: 8) {
            ForEach(RadioArt.palette, id: \.self) { hex in
                Button { color = hex } label: { dot(hex) }
                    .buttonStyle(.plain)
            }
        }
    }

    private func dot(_ hex: String) -> some View {
        let v: (Double, Double, Double) = RadioArt.rgb(hex) ?? (1, 1, 1)
        return ZStack {
            Circle().fill(Color(red: v.0, green: v.1, blue: v.2)).frame(width: 34, height: 34)
            if color == hex { Circle().stroke(Color.white, lineWidth: 3).frame(width: 44, height: 44) }
        }
        .frame(width: 48, height: 48)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var status: some View {
        let t: String? = statusText
        if let t {
            Text(t).font(.footnote.weight(.semibold)).foregroundStyle(statusColor)
        }
    }

    private var statusText: String? {
        if let note { return note }
        switch preview.state {
        case .idle: return nil
        case .testing: return "正在连接…"
        case .ok: return "可以播放"
        case .bad: return "无法连接"
        }
    }

    private var statusColor: Color {
        if note != nil { return .white.opacity(0.7) }
        switch preview.state {
        case .ok: return .green
        case .bad: return Color(red: 1, green: 0.42, blue: 0.42)
        default: return .white.opacity(0.7)
        }
    }

    private var actions: some View {
        HStack(spacing: 14) {
            Button { note = nil; preview.test(url) } label: {
                Text("试听").font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .musicGlassCapsule()
            }
            Button { save() } label: {
                Text("保存").font(.headline).foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(saveColor, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
    }

    private var saveColor: Color {
        let v: (Double, Double, Double) = RadioArt.rgb(color) ?? (0.95, 0.55, 0.42)
        return Color(red: v.0, green: v.1, blue: v.2)
    }

    private var more: some View {
        HStack(spacing: 10) {
            Button { batch = true } label: { Label("批量粘贴", systemImage: "text.badge.plus") }
            Button { importFile = true } label: { Label("从文件导入 M3U", systemImage: "doc") }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.white.opacity(0.85))
        .buttonStyle(RadioCapsuleButton())
        .padding(.top, 6)
    }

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

    private func save() {
        guard !url.trimmed.isEmpty else { note = "请填写流地址"; return }
        preview.stop()
        guard radio.add(name: name, url: url, group: cat, color: color) else {
            note = "地址无效或已经添加过"
            return
        }
        let added: RadioStation? = radio.station(url: url)
        RadioToast.shared.show("已添加 " + (added?.name ?? name))
        if let added { RadioToast.shared.showIf(RadioPlay.play(added)) }
        dismiss()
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

struct RadioCapsuleButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Color.white.opacity(configuration.isPressed ? 0.16 : 0.08), in: Capsule())
            .overlay { Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.8) }
    }
}
