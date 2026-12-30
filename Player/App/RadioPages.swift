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
    /// 938 主页选了分类点「查看全部」：把分类带进全部电台页（原进去就回全部）
    case moreCat938(String)
}

struct RadioPageView: View {
    let page: RadioPage
    var body: some View {
        switch page {
        case .more: RadioGridPage(organize: false)
        case .moreCat938(let c): RadioGridPage(organize: false, initialCat938: c)
        case .organize: RadioOrganize557()
        case .favorites: RadioFavoritesPage()
        case .subs: RadioSubsPage()
        case .settings: RadioSettingsPage()
        }
    }
}

/// 旧入口（MusicRoute.radioManage）= 整理电台
struct RadioManageView: View {
    var body: some View { RadioOrganize557() }
}

// MARK: - 公用

enum RadioLayout {
    static let gap: CGFloat = 9   // 460 收一档

    /// 格子列数 / 边长（查看全部 / 整理网格共用）：手机 393 内容宽约 353 → 4 列、格宽约 80，
    /// 不再三列大卡贴边；iPad 按格宽上限多列（单格约 88–108），分屏变窄自动减列。
    /// 所有格同宽（side 由整行宽均分），803 网格走 RadioGrid/RadioStationTile。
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
        // 938 长提示多停一会儿读得完（1.7–4 秒），短提示不变
        let hold: Double = min(4.0, max(1.7, Double(t.count) * 0.09))
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(hold * 1_000_000_000))
            guard g == RadioToast.shared.gen else { return }
            withAnimation(.easeOut(duration: 0.25)) { RadioToast.shared.text = nil }
        }
    }

    func showIf(_ t: String?) { if let t { show(t) } }
}

/// 660 电台单删确认中心：长按菜单散在多页，菜单只登记待删台，
/// 由当前最上层 radioToastHost 弹确认，避免多 host 重复呈现。
@MainActor
final class RadioDelete660: ObservableObject {
    static let shared = RadioDelete660()
    @Published private(set) var target: RadioStation?
    @Published private(set) var activeHost: UUID?
    private var hosts: [UUID] = []
    private init() {}
    func ask(_ s: RadioStation) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.target = s }
    }
    func register(_ id: UUID) { if !hosts.contains(id) { hosts.append(id) }; activeHost = hosts.last }
    func unregister(_ id: UUID) { hosts.removeAll { $0 == id }; activeHost = hosts.last }
    func clear() { target = nil }
}


/// 938 删台 / 改地址 / 订阅刷新后与播放器同步：现有 MusicPlayer.drop(ids:)
/// 能把台从队列拿掉并停引擎，但只 drop 当前台会自动续播队列里下一台，
/// 所以删正在播的台时把整条电台队列一起 drop，停声且界面 current 归 nil；
/// 删非当前台只 drop 它自己，不打断正在放的音乐 / 电台。
@MainActor
enum RadioPlayback938 {
    /// 队列当前项是哪个台（台已被删也认得出：track id = "radio:<uuid>"）
    static var currentStationId: UUID? {
        guard let cur = MusicPlayer.shared.current, RadioStore.isRadio(cur),
              cur.id.hasPrefix("radio:") else { return nil }
        return UUID(uuidString: String(cur.id.dropFirst("radio:".count)))
    }

    /// 删除这些台之前调用；返回是否停掉了正在播的台
    @discardableResult
    static func stopIfDeleting(_ ids: Set<UUID>) -> Bool {
        let p: MusicPlayer = MusicPlayer.shared
        let trackIds: Set<String> = Set(ids.map { "radio:" + $0.uuidString })
        guard p.queue.contains(where: { trackIds.contains($0.id) }) else { return false }
        if let curId = currentStationId, ids.contains(curId) {
            let allRadio: Set<String> = Set(p.queue.filter { RadioStore.isRadio($0) }.map(\.id))
            p.drop(allRadio.union(trackIds))
            if p.current != nil { p.pause() }   // 队列里混着非电台时也不自动续播
            p.error = nil
            return true
        }
        p.drop(trackIds)
        return false
    }

    /// 订阅刷新 / 同步把正在播的台换没了：停声清队列，返回是否停了
    @discardableResult
    static func stopOrphan() -> Bool {
        let p: MusicPlayer = MusicPlayer.shared
        guard let cur = p.current, RadioStore.isRadio(cur),
              RadioStore.shared.station(for: cur) == nil else { return false }
        let allRadio: Set<String> = Set(p.queue.filter { RadioStore.isRadio($0) }.map(\.id))
        p.drop(allRadio)
        if p.current != nil { p.pause() }
        p.error = nil
        return true
    }

    /// 938 列表行 / 图块的播放状态字：失败显错误、重连 / 连接中如实显，
    /// 不再一律「正在播放」；不是当前台返回 nil（调用方显分类等原字）
    static func statusText(for id: UUID) -> String? {
        guard currentStationId == id else { return nil }
        let p: MusicPlayer = MusicPlayer.shared
        if let e = p.error, !e.isEmpty { return "播放失败：\(e) · 点按重试" }
        if p.radioReconnect933 > 0 { return "重连中（第 \(p.radioReconnect933) 次）" }
        if p.loading { return "正在连接…" }
        return p.playing ? "正在播放" : "已暂停"
    }

    /// 938 大卡顶行短状态（没在放这个台返回 nil，调用方显「待播放」，
    /// 不把没放过的台说成已暂停）
    static func shortStatus(for id: UUID) -> String? {
        guard currentStationId == id else { return nil }
        let p: MusicPlayer = MusicPlayer.shared
        if p.error != nil { return "播放失败" }
        if p.radioReconnect933 > 0 { return "重连中" }
        if p.loading { return "正在连接" }
        return p.playing ? "正在播放" : "已暂停"
    }
}

/// 938 重命名 / 编辑流地址中心：长按菜单散在多页，统一登记到这里，
/// 由当前最上层 radioToastHost 弹框（同 RadioDelete660 口径）。
/// 校验不过明说原因并带着已输入内容重开，不静默丢弃。
@MainActor
final class RadioStationEdit938: ObservableObject {
    static let shared = RadioStationEdit938()
    @Published private(set) var renameTarget: RadioStation?
    @Published private(set) var editTarget: RadioStation?
    @Published var draft = ""
    private init() {}

    func askRename(_ s: RadioStation) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            self.draft = s.name
            self.renameTarget = s
        }
    }
    func askEditURL(_ s: RadioStation) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            self.draft = s.url
            self.editTarget = s
        }
    }
    func cancelRename() { renameTarget = nil }
    func cancelEdit() { editTarget = nil }

    func commitRename() {
        guard let s = renameTarget else { return }
        let name: String = draft.trimmed
        if name.isEmpty {
            renameTarget = nil
            RadioToast.shared.show("台名不能为空，已保留原名「\(s.name)」")
            reopen { self.renameTarget = s }
            return
        }
        renameTarget = nil
        if name == s.name {
            RadioToast.shared.show("名称没变")
            return
        }
        RadioStore.shared.rename(s.id, name)
        RadioToast.shared.show("已重命名为「\(name)」")
    }

    func commitEditURL() {
        guard let target = editTarget else { return }
        let radio: RadioStore = RadioStore.shared
        guard let s = radio.stations.first(where: { $0.id == target.id }) else {
            editTarget = nil
            RadioToast.shared.show("这个台已经不在了")
            return
        }
        let url: String = RadioStore.fixupStreamURL938(draft.trimmed)
        guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(),
              RadioStore.streamSchemes938.contains(scheme),
              !(parsed.host ?? "").isEmpty else {
            editTarget = nil
            RadioToast.shared.show("地址格式不对，请填完整流地址（http / https / rtsp 等）")
            reopen { self.editTarget = s }
            return
        }
        if RadioStore.normalizedURL(url) == RadioStore.normalizedURL(s.url) {
            editTarget = nil
            RadioToast.shared.show("地址没变")
            return
        }
        if let dup = radio.duplicate(of: url), dup.id != s.id {
            editTarget = nil
            RadioToast.shared.show("已经有台在用这个地址：「\(dup.name)」")
            reopen { self.editTarget = s }
            return
        }
        editTarget = nil
        // 938 原地改地址保 id：收藏顺序/最近/首页全保，订阅台脱离订阅
        let wasSub: Bool = s.subId != nil
        let wasCurrent: Bool = RadioPlayback938.currentStationId == s.id
        let wasPlaying: Bool = wasCurrent && MusicPlayer.shared.playing
        if wasCurrent { RadioPlayback938.stopIfDeleting([s.id]) }
        guard radio.updateURL938(s.id, url),
              let updated = radio.stations.first(where: { $0.id == s.id }) else {
            RadioToast.shared.show("新地址保存失败，已保留原地址")
            return
        }
        if wasPlaying {
            if let msg = RadioPlay.play(updated) {
                RadioToast.shared.show(msg)
            } else {
                RadioToast.shared.show("已用新地址继续播放")
            }
        } else if wasCurrent {
            RadioToast.shared.show("地址已更新，点播放用新地址")
        } else if wasSub {
            RadioToast.shared.show("地址已更新，这个台已脱离订阅，刷新不会覆盖")
        } else {
            RadioToast.shared.show("已更新「\(s.name)」的地址")
        }
    }

    private func reopen(_ act: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            MainActor.assumeIsolated { act() }
        }
    }
}

/// 938 统一长按菜单：所有电台列表 / 图块共用（原各页有的没重命名、
/// 收藏 / 首页 / 复制点了没反馈）。含编辑地址入口。
struct RadioStationMenu938: View {
    var station: RadioStation
    @ObservedObject private var radio = RadioStore.shared
    var body: some View {
        let fav: Bool = radio.isFav(station.id)
        let isHome: Bool = radio.homeId == station.id
        Button {
            radio.toggleFav(station.id)
            RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(station.name)")
        } label: {
            Label(fav ? "取消收藏" : "收藏", systemImage: fav ? "heart.slash" : "heart")
        }
        Button {
            radio.setHome(isHome ? nil : station.id)
            RadioToast.shared.show(isHome ? "已取消首页电台" : "已设为首页电台")
        } label: {
            Label(isHome ? "取消首页电台" : "设为首页电台", systemImage: "house")
        }
        Button { RadioStationEdit938.shared.askRename(station) } label: {
            Label("重命名", systemImage: "pencil")
        }
        Button { RadioStationEdit938.shared.askEditURL(station) } label: {
            Label("编辑地址", systemImage: "link")
        }
        Button {
            UIPasteboard.general.string = station.url
            RadioToast.shared.show("地址已复制")
        } label: {
            Label("复制地址", systemImage: "doc.on.doc")
        }
        Button(role: .destructive) { RadioDelete660.shared.ask(station) } label: {
            Label("删除…", systemImage: "trash")
        }
    }
}

private struct RadioToastHost: ViewModifier {
    @ObservedObject private var toast = RadioToast.shared
    @ObservedObject private var del660 = RadioDelete660.shared
    @ObservedObject private var edit938 = RadioStationEdit938.shared
    @State private var hostID660 = UUID()
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let t = toast.text {
                Text(t)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 15).padding(.vertical, 8)
                    .radioGlassCapsule(tint: RadioVintage.brown.opacity(0.55))
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .onAppear { del660.register(hostID660) }
        .onDisappear { del660.unregister(hostID660) }
        .alert("删除「\(del660.target?.name ?? "")」？",
               isPresented: Binding(get: { del660.target != nil && del660.activeHost == hostID660 },
                                    set: { if !$0 { del660.clear() } })) {
            Button("删除", role: .destructive) {
                if let s = del660.target {
                    // 938 删正在播的台先停声清队列，界面同步回待播放
                    let stopped: Bool = RadioPlayback938.stopIfDeleting([s.id])
                    RadioStore.shared.remove([s.id])
                    RadioToast.shared.show(stopped ? "已删除 \(s.name)，播放已停止" : "已删除 \(s.name)")
                }
                del660.clear()
            }
            Button("取消", role: .cancel) { del660.clear() }
        } message: { Text("这个电台和它的收藏会一起删除，删除后可通过导入电台重新添加。") }
        .alert("重命名", isPresented: Binding(
            get: { edit938.renameTarget != nil && del660.activeHost == hostID660 },
            set: { if !$0 { edit938.cancelRename() } })) {
            TextField("台名", text: $edit938.draft).tint(.textSelection833)
            Button("好") { edit938.commitRename() }
            Button("取消", role: .cancel) { edit938.cancelRename() }
        } message: { Text("台名不能为空。") }
        .alert("编辑地址", isPresented: Binding(
            get: { edit938.editTarget != nil && del660.activeHost == hostID660 },
            set: { if !$0 { edit938.cancelEdit() } })) {
            TextField("流地址", text: $edit938.draft).tint(.textSelection833)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("保存") { edit938.commitEditURL() }
            Button("取消", role: .cancel) { edit938.cancelEdit() }
        } message: {
            Text(edit938.editTarget?.subId != nil
                 ? "收藏和分组会保留。这个台来自订阅，改地址后会脱离订阅，刷新订阅不会再覆盖它。"
                 : "收藏和分组会保留，正在播这个台会用新地址继续播。")
        }
    }
}

extension View {
    func radioToastHost() -> some View { modifier(RadioToastHost()) }

    /// 电台的底部面板：623 三模式（睡眠定时 fit / 排序 fixed），
    /// 674 底与各页同一收音机背景，iPad 表单大小
    func radioSheet(_ size: SheetSize623) -> some View {
        self.sheetSize623(size) { RadioBackground() }
            .presentationSizing(.form)
            .environment(\.colorScheme, .dark)
    }
}

// MARK: - 1.23.557 电台二级页暗色套（674 背景统一收音机图，组件样式不变）

/// 顶部切换（添加页 单个链接/批量粘贴/M3U 文件、排序页 自定义/按名称/按格式）
struct RadioSeg557: View {
    let titles: [String]
    @Binding var sel: Int
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(titles.enumerated()), id: \.offset) { pair in
                Button {
                    withAnimation(.snappy(duration: 0.22)) { sel = pair.offset }
                } label: {
                    Text(pair.element)
                        .font(.system(size: 14, weight: sel == pair.offset ? .bold : .regular))
                        .foregroundStyle(sel == pair.offset ? RadioVintage.ink : RadioVintage.cream.opacity(0.85))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if sel == pair.offset {
                                Capsule().fill(RadioVintage.cream)
                                    .overlay { Capsule().stroke(Color.white.opacity(0.7), lineWidth: 0.8) }
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .hit44(3)   // 663 分段胶囊 38 触控扩至 44
                .accessibilityAddTraits(sel == pair.offset ? .isSelected : [])
            }
        }
        .padding(3)
        .radioGlassCapsule(tint: RadioVintage.glassTint)
    }
}

/// 分组标题 + 玻璃组卡（设置 / 订阅 / 添加共用）
struct RadioGroup557<Content: View>: View {
    var title: String? = nil
    var note: String? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(RadioVintage.cream.opacity(0.62))
                    .padding(.leading, 4)
            }
            VStack(spacing: 0) { content() }
                .radioGlass(20, tint: RadioVintage.glassTint)
            if let note {
                Text(note).font(.system(size: 12))
                    .foregroundStyle(RadioVintage.cream.opacity(0.55))
                    .padding(.leading, 4)
            }
        }
    }
}

/// 组卡内一行：图标 / 标题(+副说明) / 右值 / 箭头
struct RadioRow557: View {
    var icon: String? = nil
    let title: String
    var sub: String? = nil
    var value: String? = nil
    var chevron: Bool = true
    var red: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 16, weight: .medium))
                        .foregroundStyle(red ? Color(red: 1, green: 0.54, blue: 0.50) : RadioVintage.amberLight)
                        .frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15))
                        .foregroundStyle(red ? Color(red: 1, green: 0.54, blue: 0.50) : .white)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    if let sub {
                        Text(sub).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
                Spacer(minLength: 8)
                if let value {
                    Text(value).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 组卡内分隔线（从标题左开始）
struct RadioSep557: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5)
            .padding(.leading, 52)
    }
}

/// 680 添加电台组卡内输入行：左图标 + 内容（链接/名称/分类/颜色共用，grouped557 = 已在玻璃组卡内不另加底）
struct RadioInputRow<Content: View>: View {
    let icon: String
    var warm: Bool = false
    var grouped557: Bool = false
    @ViewBuilder var content: () -> Content
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(warm ? RadioVintage.amberLight : RadioPalette.glacier.opacity(0.85))
                .frame(width: 24)
            content()
                .font(.system(size: 15))
                .foregroundStyle(warm ? RadioVintage.cream : .white)
                .tint(warm ? RadioVintage.amberLight : RadioPalette.glacier)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .modifier(RadioInputRowBack680(grouped: grouped557, warm: warm))
    }
}

private struct RadioInputRowBack680: ViewModifier {
    let grouped: Bool
    let warm: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if grouped { content } else { content.radioGlass(20, tint: warm ? RadioVintage.glassTint : nil) }
    }
}

/// 680 添加电台颜色选项圆点：选中白圈 + 对勾（浅色点用深字勾）
struct RadioColorDot: View {
    let hex: String
    let on: Bool
    private var fill: Color {
        guard let v = RadioArt.rgb(hex) else { return .gray }
        return Color(red: v.0, green: v.1, blue: v.2)
    }
    private var checkInk: Color {
        guard let v = RadioArt.rgb(hex) else { return .white }
        return (0.299 * v.0 + 0.587 * v.1 + 0.114 * v.2) > 0.72 ? RadioVintage.ink : .white
    }
    var body: some View {
        Circle()
            .fill(fill)
            .frame(width: 28, height: 28)
            .overlay {
                if on {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(checkInk)
                }
            }
            .overlay { Circle().stroke(Color.white.opacity(on ? 1 : 0.28), lineWidth: on ? 2.5 : 1) }
            .contentShape(Circle())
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

// 803 旧 RadioChip/RadioSearchField/RadioTile/RadioTileLabel 删除，统一 RadioStyle.swift 组件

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
    /// 938 主页选分类「查看全部」带进来的初始分类
    var initialCat938: String = "全部"

    init(organize: Bool, initialCat938: String = "全部") {
        self.organize = organize
        self.initialCat938 = initialCat938
        _cat = State(initialValue: initialCat938)
    }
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
    @State private var showImport938 = false   // 938 空状态添加入口
    /// 1.23.374 更多电台列表 / 网格切换（持久化）；1.23.393 切换入口移进右上三点菜单（竖排 / 网格）
    @AppStorage("radio.more.grid") private var moreGrid = false
    @State private var showMenu556 = false   // 1.23.556 全部电台 ⋯ 改底部弹窗
    @FocusState private var searchFocused803: Bool
    @State private var dragging559: UUID? = nil   // 1.23.559 选择模式长按拖动排序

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
                if selecting {
                    // 1.23.559 全部电台选择模式（代码包 10）：分类胶囊 + 提示 + 4 列网格多选
                    categoryRow
                    Text("点电台选中，长按可拖动排序")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                    selectGrid559
                } else if organize {
                    RadioSearchField(text: $q, focused: $searchFocused803,
                                     onCancel: { q = ""; searchFocused803 = false },
                                     horizontalPadding: 0)   // 803 容器已有20边距
                    categoryRow
                    Text("共 \(list.count) 台")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(RadioVintage.cream.opacity(0.8))
                    grid
                } else {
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
        .tapBlankDismissKeyboard801()   // 818 801 漏网：整理电台搜索框点空白收键盘（全部电台无搜索框时无副作用）
        .sheet(isPresented: $showMenu556) { menu671 }   // 671 三点贴底 290
        .background { RadioBackground() }   // 674 选择/浏览同一背景
        // 669 顶栏暖棕渐隐罩删除，背景透到顶
        .navigationTitle(selecting ? "" : (organize ? "整理电台" : ""))   // 671 全部电台标题居中带数量走 principal
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(selecting)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { toolbarItems }
        .safeAreaInset(edge: .bottom) { if selecting { selectBar } }
        .alert(deleteTitle, isPresented: $askDelete) {
            Button("删除", role: .destructive) { runDelete() }
            Button("取消", role: .cancel) { pendingDelete = [] }
        } message: { Text("选中的电台和它们的收藏会一起删除，删除后可通过导入电台重新添加。") }
        .fullScreenCover(isPresented: $showImport938) { RadioImportSheet() }
        .radioToastHost()
        .environment(\.colorScheme, .dark)
        // 1.23.283 选择 / 删除只作用于当前可见项：换分类（整理页含搜索）时把看不见的已选去掉；分类删空了回到「全部」
        .onChange(of: cat) { _, _ in trimPicked() }
        .onChange(of: q) { _, _ in trimPicked() }
        // 938 分类变空回全部：不只看台数（移动分类 / 刷新换组台数不变也会变空）
        .onChange(of: radio.stations) { _, _ in resetCatIfGone() }
        .onAppear { resetCatIfGone() }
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
        // 938 按真实台判空（胶囊列表超 24 时也不误判）
        if cat != "全部" && !radio.stations.contains(where: { RadioCategory.of($0) == cat }) {
            cat = "全部"
        }
    }

    /// 938 空状态：没台给添加入口，分类空给回全部，搜索无果给清搜索
    @ViewBuilder private var empty938: some View {
        VStack(spacing: 10) {
            Text(radio.stations.isEmpty ? "还没有电台"
                 : (organize && !q.trimmed.isEmpty ? "没有找到匹配的电台" : "这个分类还没有电台"))
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
            if radio.stations.isEmpty {
                Button { showImport938 = true } label: {
                    Label("添加电台", systemImage: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(RadioStyle.goldInk)
                        .padding(.horizontal, 17).frame(minHeight: 40)
                        .background(RadioStyle.gold, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .hit44(2)
            } else if organize && !q.trimmed.isEmpty {
                Button("清除搜索") { q = "" }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RadioStyle.gold)
                    .buttonStyle(.plain)
                    .hit44(6)
            } else {
                Button("查看全部电台") { cat = "全部" }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RadioStyle.gold)
                    .buttonStyle(.plain)
                    .hit44(6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
    }

    /// 1.23.393 查看全部页：与返回键平行，右边三点菜单（选择 / 竖排 / 网格）；
    /// 1.23.398 搜索标识取消。整理页保持原「选择 / 完成」
    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        if selecting {
            // 1.23.559 选择模式顶栏：全选胶囊 / 已选 N 个 / 完成琥珀胶囊（代码包 10）
            ToolbarItem(placement: .topBarLeading) {
                let ids: [UUID] = list.map(\.id)
                let all: Bool = !ids.isEmpty && ids.allSatisfy { picked.contains($0) }
                Button(all ? "取消全选" : "全选") {
                    if all { picked.subtract(ids) } else { picked.formUnion(ids) }
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(RadioVintage.cream.opacity(ids.isEmpty ? 0.4 : 1))
                .disabled(ids.isEmpty)   // 938 空列表全选点了没反应，灰掉明示
                .padding(.horizontal, 14).frame(minHeight: 38)
                .radioGlassCapsule(tint: RadioVintage.glassTint)
                .buttonStyle(.plain)
                .hit44(3)   // 663 全选胶囊 38 触控扩至 44
            }
            ToolbarItem(placement: .principal) {
                Text("已选 \(visiblePicked.count) 个")
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { endSelect() } label: {
                    Text("完成").font(.system(size: 14, weight: .bold))
                        .foregroundStyle(RadioVintage.ink)
                        .padding(.horizontal, 16).frame(minHeight: 38)
                        .background(RadioVintage.amberGradient, in: Capsule())
                        .overlay { Capsule().stroke(Color.white.opacity(0.55), lineWidth: 0.8) }
                }
                .buttonStyle(.plain)
                .hit44(3)   // 663 完成胶囊 38 触控扩至 44
            }
        } else {
            if !organize {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("全部电台").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                        Text("共 \(radio.stations.count) 台")
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if organize {
                    Button("选择") { startSelect() }
                        .fontWeight(.semibold)
                        .tint(Color.white)
                        .foregroundStyle(Color.white)
                } else {
                    // 1.23.556 ⋯ 改底部弹窗（选择 / 竖排 / 网格，功能不变）
                    Button { showMenu556 = true } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .smokeGlass(Circle())   // 803 顶栏圆按钮烟灰玻璃
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .hit44(6)
                    .accessibilityLabel("更多操作")
                }
            }
        }
    }

    /// 671 全部电台三点贴底菜单（定高 290，中性深底，圆角 22）
    private var menu671: some View {
        VStack(spacing: 10) {
            VStack(spacing: 1) {
                Text("全部电台").font(.system(size: 17, weight: .bold))
                Text("共 \(radio.stations.count) 台").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
            }
            .padding(.top, 18)
            menuGroup671 {
                menuRow671("checkmark.circle", "选择", sub: "多选后可删除电台") {
                    showMenu556 = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { startSelect() }
                }
            }
            menuGroup671 {
                menuRow671("list.bullet", "列表", checked: !moreGrid) { moreGrid = false; showMenu556 = false }
                Divider().overlay(.white.opacity(0.08)).padding(.leading, 46)
                menuRow671("square.grid.2x2", "网格", checked: moreGrid) { moreGrid = true; showMenu556 = false }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .foregroundStyle(.white)
        .presentationDetents([.height(290)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(22)
        .presentationBackground(Color(red: 0.11, green: 0.10, blue: 0.10))
        .preferredColorScheme(.dark)
    }

    private func menuGroup671<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) { c() }
            .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.08)))
    }

    private func menuRow671(_ icon: String, _ title: String, sub: String? = nil, checked: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 20).foregroundStyle(.white.opacity(0.8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 15))
                    if let sub { Text(sub).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45)) }
                }
                Spacer()
                if checked {
                    Image(systemName: "checkmark")
                        .foregroundStyle(RadioStyle.gold)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                    RadioChip(title: "全部", selected: cat == "全部") { cat = "全部" }
                    ForEach(cats, id: \.self) { c in
                        RadioChip(title: c, selected: cat == c) { cat = c }
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 4)
            }
            .contentMargins(.bottom, 0, for: .scrollContent)   // 818 横滑不吃祖先底边距（同搜索页）
        }
    }


    // MARK: 1.23.374 更多电台（照参考图：标题副题 / 分类胶囊 / 玻璃行卡；可切网格）

    private var moreList: some View {
        let items: [RadioStation] = list
        let playingId: UUID? = radio.station(for: player.current)?.id
        return LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { pair in
                if pair.offset > 0 { RadioRowDivider(leading: 64, trailing: 0) }
                row671(pair.element, playing: playingId == pair.element.id)
            }
            if items.isEmpty { empty938 }
        }
    }

    private var grid: some View {
        // 803 RadioGrid+RadioStationTile：手机 4 列（RadioLayout 在 440 内容宽 400 算 4 列），
        // iPad 按格宽上限多列（layout.0）；容器已有 20 边距，grid 边距 0
        let layout: (Int, CGFloat) = RadioLayout.grid(width, regular: hSize == .regular)
        let items: [RadioStation] = list
        let playingId: UUID? = radio.station(for: player.current)?.id
        return RadioGrid(items: items, columns: layout.0, horizontalPadding: 0) { s in
            Button { RadioToast.shared.showIf(RadioPlay.tap(s)) } label: {
                // 938 当前台失败 / 重连 / 连接中在图块下显状态字
                RadioStationTile(name: s.name, detail: RadioPlayback938.statusText(for: s.id),
                                 playing: playingId == s.id) { side in
                    RadioLogo(station: s, size: side, corner671: 20)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .lockedContextMenu { RadioStationMenu938(station: s) }
            .accessibilityLabel(playingId == s.id && player.playing ? "暂停 \(s.name)" : "播放 \(s.name)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
        .overlay { if items.isEmpty { empty938 } }
    }

    /// 803 全部电台列表行统一 RadioStationRow（台标50圆角12/名16/detail13/播放钮36烟灰圆/行高68；
    /// 容器已有 20 边距，行边距 0）；点行/点播放钮同为播放暂停，长按菜单不变
    private func row671(_ s: RadioStation, playing: Bool) -> some View {
        RadioStationRow(name: s.name,
                        // 938 失败显错误字（点行重试），重连 / 连接中如实显
                        detail: RadioPlayback938.statusText(for: s.id) ?? (RadioCategory.of(s) + " · 直播"),
                        isPlaying: playing, paused: !player.playing,
                        horizontalPadding: 0,
                        logo: { RadioLogo(station: s, size: 50, corner671: 12) },
                        onPlay: { RadioToast.shared.showIf(RadioPlay.tap(s)) })
        .lockedContextMenu { RadioStationMenu938(station: s) }
    }

    /// 1.23.559 选择模式底部操作栏：收藏 / 移动分类 / 删除 N 个（红字，代码包 10）
    private var selectBar: some View {
        let chosen: Set<UUID> = visiblePicked
        let n: Int = chosen.count
        return VStack(spacing: 6) {
            // 938 灰钮写因：没选台时明说先点选
            if n == 0 {
                Text("先点选电台，才能收藏、移动分类或删除")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .radioGlassCapsule(tint: RadioVintage.brown.opacity(0.55))
            }
            selectBarRow938(chosen: chosen, n: n)
        }
    }

    private func selectBarRow938(chosen: Set<UUID>, n: Int) -> some View {
        HStack(spacing: 4) {
            barBtn559("heart", "收藏", enabled: n > 0, red: false) { favPicked559() }
            LockedMenu {
                ForEach(moveTargets559, id: \.self) { c in
                    Button { movePicked559(c) } label: { Label(c, systemImage: "folder") }
                }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "folder").font(.system(size: 17, weight: .semibold))
                    Text("移动分类").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(RadioVintage.cream)
                .opacity(n > 0 ? 1 : 0.35)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
            }
            .disabled(n == 0)
            barBtn559("trash", n > 0 ? "删除 \(n) 个" : "删除", enabled: n > 0, red: true) {
                pendingDelete = Array(chosen)
                askDelete = true
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .radioGlassCapsule(tint: RadioVintage.brown.opacity(0.55))
        .frame(maxWidth: 560)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func barBtn559(_ icon: String, _ title: String, enabled: Bool, red: Bool,
                           _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(red ? Color(red: 1, green: 0.54, blue: 0.50) : RadioVintage.cream)
            .opacity(enabled ? 1 : 0.35)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var moveTargets559: [String] {
        var out: [String] = RadioCategory.fixed.filter { $0 != RadioCategory.other }
        for c in categories where !out.contains(c) { out.append(c) }
        return out
    }

    private func favPicked559() {
        let ids: Set<UUID> = visiblePicked
        guard !ids.isEmpty else { return }
        // 938 只报新收藏的个数，全已收藏明说
        let fresh: [UUID] = ids.filter { !radio.isFav($0) }
        for id in fresh { radio.toggleFav(id) }
        RadioToast.shared.show(fresh.isEmpty ? "选中的电台都已经收藏了" : "已收藏 \(fresh.count) 个电台")
        picked = []
    }

    private func movePicked559(_ c: String) {
        let ids: Set<UUID> = visiblePicked
        guard !ids.isEmpty else { return }
        radio.setGroup(ids, c)
        RadioToast.shared.show("已移到「\(c)」")
        picked = []
        if cat != "全部" && cat != c { cat = c }
    }

    // MARK: 1.23.559 选择模式网格（4 列台标 + 台名，选中琥珀描边 + 琥珀勾，未选压暗）

    private var selectGrid559: some View {
        let items: [RadioStation] = list
        let cols: Int = hSize == .regular ? 6 : 4
        let side: CGFloat = width > 0 ? floor((width - 12 * CGFloat(cols - 1)) / CGFloat(cols)) : 80
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: cols),
                         alignment: .leading, spacing: 16) {
            ForEach(items) { s in selectCell559(s, side: side) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
        .overlay { if items.isEmpty { empty938 } }
    }

    private func selectCell559(_ s: RadioStation, side: CGFloat) -> some View {
        let on: Bool = picked.contains(s.id)
        return Button { toggle(s.id) } label: {
            VStack(spacing: 7) {
                ZStack {
                    RadioLogo(station: s, size: side)
                        .brightness(on ? 0 : -0.18)
                        .saturation(on ? 1 : 0.85)
                    if on {
                        RoundedRectangle(cornerRadius: side * 0.2 + 2, style: .continuous)
                            .stroke(RadioVintage.amberLight, lineWidth: 2.5)
                            .frame(width: side + 5, height: side + 5)
                    }
                }
                .frame(width: side, height: side)
                .overlay(alignment: .topTrailing) {
                    ZStack {
                        if on {
                            Circle().fill(RadioVintage.amberLight).frame(width: 26, height: 26)
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy))
                                .foregroundStyle(RadioVintage.ink)
                        } else {
                            Circle().fill(Color.black.opacity(0.35)).frame(width: 26, height: 26)
                            Circle().stroke(Color.white, lineWidth: 2).frame(width: 26, height: 26)
                        }
                    }
                    .offset(x: 4, y: -4)
                }
                Text(s.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(on ? RadioVintage.amberLight : .white.opacity(0.88))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: side + 8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onDrag {
            dragging559 = s.id
            return NSItemProvider(object: s.id.uuidString as NSString)
        }
        .onDrop(of: [.text], delegate: RadioSelectDrop559(target: s.id, visible: list.map(\.id),
                                                           dragging: $dragging559) { reorder559($0) })
        .accessibilityLabel((on ? "取消选择 " : "选择 ") + s.name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// 拖动排序：只重排当前可见台在全表中的相对位置，其余台位置不变，真保存
    private func reorder559(_ visibleOrder: [UUID]) {
        let visible: Set<UUID> = Set(visibleOrder)
        var queue: [UUID] = visibleOrder
        var full: [UUID] = []
        for s in radio.stations {
            if visible.contains(s.id) {
                if !queue.isEmpty { full.append(queue.removeFirst()) }
            } else {
                full.append(s.id)
            }
        }
        full.append(contentsOf: queue)
        radio.setOrder(full)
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
        // 938 含正在播的台先停声清队列（原 pause 后队列 / 迷你条还指着删掉的台）
        let stopped: Bool = RadioPlayback938.stopIfDeleting(Set(ids))
        withAnimation(.snappy) { radio.remove(Set(ids)) }
        endSelect()
        let base: String = ids.count > 1 ? "已删除 \(ids.count) 个电台" : "已删除 \(first)"
        RadioToast.shared.show(stopped ? base + "，播放已停止" : base)
    }
}


/// 1.23.559 选择模式长按拖动排序（同音乐首页 ChipDrop 手法：拖入哪格就实时换位）
private struct RadioSelectDrop559: DropDelegate {
    let target: UUID
    let visible: [UUID]
    @Binding var dragging: UUID?
    let save: ([UUID]) -> Void

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != target,
              let from = visible.firstIndex(of: d),
              let to = visible.firstIndex(of: target) else { return }
        var order: [UUID] = visible
        order.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        withAnimation(.snappy) { save(order) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}

// MARK: - 672 整理电台（编辑模式：多选 + 右侧拖动排序 + 底操作栏替换迷你条/底栏）

struct RadioOrganize557: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var cat = "全部"
    @State private var picked: Set<UUID> = []
    @State private var askDelete = false
    @State private var showSort = false
    @State private var showImport938 = false   // 938 空状态添加入口
    @FocusState private var searchFocused803: Bool

    private var categories: [String] { RadioCategory.ordered(radio.stations) }
    private var list: [RadioStation] {
        let needle: String = q.trimmed
        return radio.stations.filter { s in
            let okC: Bool = cat == "全部" || RadioCategory.of(s) == cat
            if !okC { return false }
            if needle.isEmpty { return true }
            let hay: String = s.name + " " + (s.group ?? "") + " " + s.url
            return hay.localizedCaseInsensitiveContains(needle)
        }
    }
    private var chosen: Set<UUID> { picked.intersection(Set(list.map(\.id))) }
    private var allPicked: Bool { !list.isEmpty && list.allSatisfy { picked.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            // 803 统一搜索框（自带横16）；整理页取消=清词收键盘，不退页（完成钮退页口径不变）
            RadioSearchField(text: $q, focused: $searchFocused803,
                             onCancel: { q = ""; searchFocused803 = false })
                .padding(.top, 8)
            categoryRow
                .padding(.vertical, 8)
            rows
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .scrollDismissesKeyboard(.immediately)
        .tapBlankDismissKeyboard801()   // 818 801 漏网：整理电台搜索框点空白收键盘
        .background { RadioBackground() }
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)   // 672 操作栏替换底栏
        .hidesPadBar979()   // 979 iPad 胶囊同藏，操作栏不被压
        .toolbar { toolbarItems }
        .safeAreaInset(edge: .bottom) { actionBar }
        .sheet(isPresented: $showSort) { RadioSortSheet() }
        .alert("删除 \(chosen.count) 个电台？", isPresented: $askDelete) {
            Button("删除", role: .destructive) { runDelete() }
            Button("取消", role: .cancel) {}
        } message: { Text("选中的电台和它们的收藏会一起删除，删除后可通过导入电台重新添加。") }
        .fullScreenCover(isPresented: $showImport938) { RadioImportSheet() }
        .radioToastHost()
        .environment(\.colorScheme, .dark)
        .onAppear { MusicPresence.shared.setHideMini672(true) }    // 672 操作栏替换迷你播放条
        .onDisappear { MusicPresence.shared.setHideMini672(false) }
        .onChange(of: cat) { _, _ in picked = chosen }
        .onChange(of: q) { _, _ in picked = chosen }
        // 938 分类变空回全部（移动分类 / 刷新换组台数不变也算）
        .onChange(of: radio.stations) { _, _ in resetCat938() }
        .onAppear { resetCat938() }
    }

    private func resetCat938() {
        if cat != "全部" && !radio.stations.contains(where: { RadioCategory.of($0) == cat }) {
            cat = "全部"
        }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(allPicked ? "取消全选" : "全选") {
                if allPicked { picked.subtract(list.map(\.id)) } else { picked.formUnion(list.map(\.id)) }
            }
            .font(.system(size: 15))
            .foregroundStyle(.white.opacity(list.isEmpty ? 0.4 : 1))
            .disabled(list.isEmpty)
            .fixedSize()
            .buttonStyle(.plain)
            .hit44(6)
        }
        ToolbarItem(placement: .principal) {
            Text(chosen.isEmpty ? "整理电台" : "已选 \(chosen.count) 台")
                .font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { dismiss() } label: {
                Text("完成").font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(RadioStyle.goldInk)
                    .padding(.horizontal, 18).frame(height: 40)
                    .background(RadioStyle.gold, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .hit44(2)
        }
    }

    @ViewBuilder private var categoryRow: some View {
        let cats: [String] = categories
        if !cats.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    RadioChip(title: "全部", selected: cat == "全部") { cat = "全部" }
                    ForEach(cats, id: \.self) { c in
                        RadioChip(title: c, selected: cat == c) { cat = c }
                    }
                }
                .padding(.horizontal, 16)
            }
            .contentMargins(.bottom, 0, for: .scrollContent)   // 818 横滑不吃祖先底边距
        }
    }

    private var rows: some View {
        let items: [RadioStation] = list
        let playingId: UUID? = radio.station(for: player.current)?.id
        return List {
            ForEach(items) { s in
                row(s, playing: playingId == s.id)
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Color.white.opacity(0.07))
                    .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 8))
            }
            .onMove { from, to in move672(from, to) }   // 672 右侧拖动排序，顺序落盘
            if items.isEmpty {
                // 938 空状态有出口：没台添加、搜索无果清搜索、分类空回全部
                VStack(spacing: 10) {
                    Text(radio.stations.isEmpty ? "还没有电台"
                         : (!q.trimmed.isEmpty ? "没有找到匹配的电台" : "这个分类还没有电台"))
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
                    if radio.stations.isEmpty {
                        Button { showImport938 = true } label: {
                            Label("添加电台", systemImage: "plus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(RadioStyle.goldInk)
                                .padding(.horizontal, 17).frame(minHeight: 40)
                                .background(RadioStyle.gold, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .hit44(2)
                    } else if !q.trimmed.isEmpty {
                        Button("清除搜索") { q = "" }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RadioStyle.gold)
                            .buttonStyle(.plain)
                            .hit44(6)
                    } else {
                        Button("查看全部电台") { cat = "全部" }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RadioStyle.gold)
                            .buttonStyle(.plain)
                            .hit44(6)
                    }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 36)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
        .background(Color(red: 0.08, green: 0.05, blue: 0.04).opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 16)
    }

    /// 672 筛选/搜索下拖动只重排可见台在全表中的槽位，不动看不见的台
    private func move672(_ from: IndexSet, _ to: Int) {
        var visible: [UUID] = list.map(\.id)
        visible.move(fromOffsets: from, toOffset: to)
        let visibleSet: Set<UUID> = Set(visible)
        var queue: [UUID] = visible
        let order: [UUID] = radio.stations.map { s in
            visibleSet.contains(s.id) ? queue.removeFirst() : s.id
        }
        radio.setOrder(order)
    }

    private func row(_ s: RadioStation, playing: Bool) -> some View {
        let on: Bool = picked.contains(s.id)
        return HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22))
                .foregroundStyle(on ? RadioStyle.gold : Color.white.opacity(0.4))
            RadioLogo(station: s, size: 46, corner671: 11)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(s.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        .lineLimit(1)
                    // 938 失败 / 重连不亮 LIVE
                    if playing && player.error == nil && player.radioReconnect933 == 0 && player.playing {
                        RadioLivePill(small: true)
                    }
                    if radio.isFav(s.id) {
                        Image(systemName: "heart.fill").font(.system(size: 11))
                            .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.46))
                    }
                }
                // 938 当前台失败显错误字，其余显分类
                Text(RadioPlayback938.statusText(for: s.id) ?? RadioCategory.of(s))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 4)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { if on { picked.remove(s.id) } else { picked.insert(s.id) } }
        .lockedContextMenu { RadioStationMenu938(station: s) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel((on ? "取消选择 " : "选择 ") + s.name)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : [.isButton])
        .accessibilityAction { if on { picked.remove(s.id) } else { picked.insert(s.id) } }
    }

    private var actionBar: some View {
        let n: Int = chosen.count
        return VStack(spacing: 6) {
            // 938 灰钮写因：没选台时明说先点选（排序不用选台，照常可用）
            if n == 0 {
                Text("先点选电台，才能收藏、移动分类或删除")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .radioGlassCapsule(tint: RadioVintage.brown.opacity(0.55))
            }
            actionBarRow938(n)
        }
    }

    private func actionBarRow938(_ n: Int) -> some View {
        HStack {
            barBtn("heart", "收藏", enabled: n > 0) { favPicked() }
            moveMenu(n)
            barBtn("arrow.up.arrow.down", "排序", enabled: true) { showSort = true }
            barBtn("trash", n > 0 ? "删除 \(n)" : "删除", enabled: n > 0,
                   tint: Color(red: 1, green: 0.42, blue: 0.42)) { askDelete = true }
        }
        .frame(height: 64)
        .background(Color(red: 0.12, green: 0.09, blue: 0.06).opacity(0.75), in: Capsule())
        .background(.ultraThinMaterial, in: Capsule())
        .overlay { Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1) }
        .frame(maxWidth: 560)
        .padding(.horizontal, 16).padding(.bottom, 6)
    }

    private func barBtn(_ icon: String, _ title: String, enabled: Bool, tint: Color = .white,
                        _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 20))
                Text(title).font(.system(size: 11))
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(enabled ? tint : Color.white.opacity(0.35))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func moveMenu(_ n: Int) -> some View {
        LockedMenu {
            ForEach(moveTargets, id: \.self) { c in
                Button { movePicked(c) } label: { Label(c, systemImage: "folder") }
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: "folder").font(.system(size: 20))
                Text("移动分类").font(.system(size: 11))
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(n > 0 ? Color.white : Color.white.opacity(0.35))
            .contentShape(Rectangle())
        }
        .disabled(n == 0)
    }

    private var moveTargets: [String] {
        var out: [String] = RadioCategory.fixed.filter { $0 != RadioCategory.other }
        for c in categories where !out.contains(c) { out.append(c) }
        return out
    }

    private func favPicked() {
        let ids: Set<UUID> = chosen
        guard !ids.isEmpty else { return }
        let fresh: [UUID] = ids.filter { !radio.isFav($0) }
        for id in fresh { radio.toggleFav(id) }
        RadioToast.shared.show(fresh.isEmpty ? "选中的电台都已经收藏了" : "已收藏 \(fresh.count) 个电台")
        picked = []
    }

    private func movePicked(_ c: String) {
        let ids: Set<UUID> = chosen
        guard !ids.isEmpty else { return }
        radio.setGroup(ids, c)
        RadioToast.shared.show("已移到「\(c)」")
        picked = []
        if cat != "全部" && cat != c { cat = c }
    }

    private func runDelete() {
        let ids: Set<UUID> = chosen
        guard !ids.isEmpty else { return }
        let stopped: Bool = RadioPlayback938.stopIfDeleting(ids)
        withAnimation(.snappy) { radio.remove(ids) }
        picked = []
        RadioToast.shared.show(stopped ? "已删除 \(ids.count) 个电台，播放已停止"
                                       : "已删除 \(ids.count) 个电台")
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

    /// 有台的分类：关键词类按固定顺序在前，其余分组按台数多到少，「其他」最后。
    /// 938 不再封顶 24：超出的分类原先胶囊里根本选不到（横滑 / 换行能容纳全部）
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
        return out
    }
}


// MARK: - 672 电台收藏（空状态 + 热门换一批点 + 收藏；有收藏四列台标格）

struct RadioFavoritesPage: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var width: CGFloat = 0
    @State private var hotIDs672: [UUID] = []
    @State private var showImport938 = false   // 938 空状态添加入口

    /// 672 热门候选（未收藏的真实台）；换一批只换展示顺序，不造假台
    private var hot672: [RadioStation] {
        let pool: [RadioStation] = radio.stations.filter { !radio.isFav($0.id) }
        let byId: [UUID: RadioStation] = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var picked: [RadioStation] = hotIDs672.compactMap { byId[$0] }
        if picked.count < 8 {
            picked += pool.filter { st in !picked.contains { $0.id == st.id } }.prefix(8 - picked.count)
        }
        return picked
    }

    private var cols672: Int {
        guard hSize == .regular, width >= 700 else { return 4 }
        return min(8, max(4, Int(width / 110)))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if radio.favStations.isEmpty {
                    empty672
                    hotRow672
                } else {
                    favGrid672
                }
            }
            .padding(.bottom, RadioInset.bottom)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background { RadioBackground() }
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { toolbarItems672 }
        .fullScreenCover(isPresented: $showImport938) { RadioImportSheet() }
        .radioToastHost()
        .environment(\.colorScheme, .dark)
        .onAppear { if hotIDs672.isEmpty { shuffleHot672(initial938: true) } }
    }

    @ToolbarContentBuilder private var toolbarItems672: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).smokeGlass(Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .hit44(4)
            .accessibilityLabel("返回")
        }
        ToolbarItem(placement: .principal) {
            Text("电台收藏").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
        }
        if !radio.favStations.isEmpty {   // 672 空的时候不显示管理
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: MusicRoute.radio(.organize)) {
                    Text("管理").font(.system(size: 15))
                }
                .foregroundStyle(.white)
                .hit44(6)
                .accessibilityLabel("管理电台")
            }
        }
    }

    private func shuffleHot672(initial938: Bool = false) {
        let pool: [RadioStation] = radio.stations.filter { !radio.isFav($0.id) }
        // 938 就这些台时明说，不装换了一批；多于一批时保证换出的集合不同
        if pool.count <= 8 {
            hotIDs672 = pool.map(\.id)
            if !pool.isEmpty && !initial938 {
                RadioToast.shared.show("热门电台就这些了（共 \(pool.count) 台）")
            }
            return
        }
        let shown: Set<UUID> = Set(hot672.map(\.id))
        var next: [UUID] = []
        for _ in 0..<12 {
            next = pool.shuffled().prefix(8).map(\.id)
            if Set(next) != shown { break }
        }
        hotIDs672 = next
    }

    /// 672 空收藏：琥珀心形圆 + 去逛逛（无玻璃卡）
    private var empty672: some View {
        VStack(spacing: 6) {
            Image(systemName: "heart")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(RadioStyle.gold)
                .frame(width: 72, height: 72)
                .background(RadioStyle.gold.opacity(0.15), in: Circle())
            Text("还没有收藏的电台").font(.system(size: 19, weight: .heavy))
                .foregroundStyle(.white).padding(.top, 10)
            Text(radio.stations.isEmpty ? "先添加电台，再收藏喜欢的台" : "在播放页点 ♡，或在下面点 ＋")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.6))
            NavigationLink(value: MusicRoute.radio(.more)) {
                Text("去逛逛电台").font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(RadioStyle.goldInk)
                    .padding(.horizontal, 26).frame(height: 44)
                    .background(RadioStyle.gold, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
            // 938 空状态添加入口（没台时「去逛逛」是死路）
            Button { showImport938 = true } label: {
                Label("添加电台", systemImage: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22).frame(height: 44)
                    .radioGlassCapsule(tint: RadioVintage.glassTint)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
        .padding(.horizontal, 16)
    }

    /// 672 热门电台：换一批 + 台标右下琥珀 + 直接收藏
    @ViewBuilder private var hotRow672: some View {
        let hot: [RadioStation] = hot672
        if !hot.isEmpty {
            // 803 分区标题统一（标题20 bold，trailing 换一批14白0.45；顶距保留672的44）
            RadioSectionHeader(title: "热门电台", topPadding: 44) {
                Button("换一批") { withAnimation(.snappy) { shuffleHot672() } }
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.45))
                    .buttonStyle(.plain)
                    .hit44(6)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(hot) { st in
                        // 938 整块可点播放（原只有右下 ＋ 能点）；＋ 收藏钮盖在上面单独响应
                        Button { RadioToast.shared.showIf(RadioPlay.tap(st)) } label: {
                            RadioStationTile(name: st.name,
                                             detail: RadioPlayback938.statusText(for: st.id) ?? RadioCategory.of(st),
                                             playing: radio.station(for: player.current)?.id == st.id) { side in
                                RadioLogo(station: st, size: side, corner671: 20)
                            }
                            .frame(width: 92)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("播放 \(st.name)")
                        .overlay(alignment: .topTrailing) {
                            // ＋ 贴台标右下：图块宽92、台标占满宽，顶距 92-44+6
                            Button {
                                withAnimation(.snappy) { radio.toggleFav(st.id) }
                                RadioToast.shared.show("已收藏 \(st.name)")
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 13, weight: .heavy))
                                    .foregroundStyle(RadioStyle.goldInk)
                                    .frame(width: 28, height: 28)
                                    .background(RadioStyle.gold, in: Circle())
                                    .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
                                    .frame(width: 44, height: 44, alignment: .bottomTrailing)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .offset(x: 6, y: 54)
                            .accessibilityLabel("收藏 \(st.name)")
                        }
                        .lockedContextMenu { RadioStationMenu938(station: st) }
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 8)
            }
            .contentMargins(.bottom, 0, for: .scrollContent)   // 818 横滑不吃祖先底边距
        }
    }

    /// 803 有收藏：RadioGrid+RadioStationTile（手机4列，iPad cols672 多列封顶8；
    /// 点播放，长按菜单取消收藏等照旧，播放中电平保留）
    private var favGrid672: some View {
        let playingId: UUID? = radio.station(for: player.current)?.id
        return RadioGrid(items: radio.favStations, columns: cols672) { s in
            Button { RadioToast.shared.showIf(RadioPlay.tap(s)) } label: {
                RadioStationTile(name: s.name, detail: RadioPlayback938.statusText(for: s.id),
                                 playing: playingId == s.id) { side in
                    RadioLogo(station: s, size: side, corner671: 20)
                        .overlay(alignment: .bottomTrailing) {
                            if playingId == s.id && player.error == nil {
                                RadioLevel(color: .white, on: player.playing, bars: 4, height: 11)
                                    .padding(.horizontal, 7).padding(.vertical, 6)
                                    .background(Color.black.opacity(0.45), in: Capsule())
                                    .padding(6)
                            }
                        }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .lockedContextMenu { RadioStationMenu938(station: s) }
            .accessibilityLabel(playingId == s.id && player.playing ? "暂停 \(s.name)" : "播放 \(s.name)")
        }
        .padding(.top, 16)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width) > 0.5 { width = w }
        }
    }
}

// MARK: - 672 电台订阅（平底卡域名/状态/下拉刷新/左滑删除确认 + 添加贴底 320）

struct RadioSubsPage: View {
    @ObservedObject private var radio = RadioStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var busy: Set<UUID> = []
    @State private var busyAll = false
    @State private var adding = false
    @State private var renaming: RadioSub?
    @State private var newName = ""
    @State private var deleting: RadioSub?   // 557/672 左滑删除先确认写清后果
    @State private var viewing938: RadioSub?   // 938 点卡看这个订阅含的台
    /// 938 刷新失败红点落盘：原只存页面 @State，离页再回来红点自己没了像已自愈
    @State private var failed672: Set<UUID> = RadioSubsPage.loadFailed938()

    private static let failedKey938 = "radio.subs.failed938"
    private static func loadFailed938() -> Set<UUID> {
        Set((UserDefaults.standard.stringArray(forKey: failedKey938) ?? [])
            .compactMap { UUID(uuidString: $0) })
    }
    private func saveFailed938() {
        UserDefaults.standard.set(failed672.map(\.uuidString), forKey: Self.failedKey938)
    }

    var body: some View {
        List {
            if radio.subs.isEmpty { empty672 }
            ForEach(radio.subs) { s in
                card672(s)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("删除", role: .destructive) { deleting = s }
                    }
            }
            Text("订阅源里的电台会自动同步，下拉可刷新。删掉订阅源不影响已收藏的电台。左滑可删除。")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 22, bottom: 4, trailing: 22))
            Color.clear.frame(height: RadioInset.bottom)
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await refreshAll() }   // 672 下拉刷新代替全部刷新大按钮
        .foregroundStyle(.white)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background { RadioBackground() }
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { toolbarItems672 }
        .sheet(isPresented: $adding) {
            AddSourceSheet672 { url, name in await addSub672(url, name) }
        }
        .sheet(item: $viewing938) { s in
            RadioSubStations938(sub: s) { viewing938 = nil }
        }
        .alert("订阅名称", isPresented: renameBinding) {
            TextField("名称", text: $newName).tint(.textSelection833)
            Button("好") {
                if let r = renaming {
                    radio.renameSub(r.id, newName)
                    // 938 清空明说后果（恢复自动名称），不静默
                    RadioToast.shared.show(newName.trimmed.isEmpty
                        ? "名称已清空，恢复自动名称"
                        : "已重命名为「\(newName.trimmed)」")
                }
                renaming = nil
            }
            Button("取消", role: .cancel) { renaming = nil }
        }
        .alert("删除这个订阅源？", isPresented: deleteBinding) {
            Button("删除", role: .destructive) {
                if let d = deleting {
                    // 938 删订阅若含正在播且未收藏的台，先停声清队列（收藏台保留不打断）
                    let doomed: Set<UUID> = Set(radio.stations
                        .filter { $0.subId == d.id && !radio.isFav($0.id) }.map(\.id))
                    let stopped: Bool = RadioPlayback938.stopIfDeleting(doomed)
                    radio.removeSub(d.id)
                    failed672.remove(d.id)
                    saveFailed938()
                    RadioToast.shared.show(stopped ? "已删除订阅源，播放已停止" : "已删除订阅源")
                }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: {
            Text("这个订阅源里的 \(deleting.map { radio.stationCount(sub: $0.id) } ?? 0) 个电台会跟着删除，你收藏过的会保留。之后可以重新添加这个链接导入。")
        }
        .radioToastHost()
        .environment(\.colorScheme, .dark)
        .onAppear {
            // 938 清掉已不存在订阅的失败记录，红点只挂真实订阅
            let alive: Set<UUID> = Set(radio.subs.map(\.id))
            if !failed672.isSubset(of: alive) {
                failed672 = failed672.intersection(alive)
                saveFailed938()
            }
        }
    }

    private var total672: Int { radio.subs.reduce(0) { $0 + radio.stationCount(sub: $1.id) } }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    @ToolbarContentBuilder private var toolbarItems672: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).smokeGlass(Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .hit44(4)
            .accessibilityLabel("返回")
        }
        ToolbarItem(placement: .principal) {
            VStack(spacing: 1) {
                Text("电台订阅").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                Text("\(radio.subs.count) 个订阅源 · \(total672) 台")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { adding = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).smokeGlass(Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .hit44(4)
            .accessibilityLabel("添加订阅")
        }
    }

    private var empty672: some View {
        VStack(spacing: 10) {
            Text("还没有订阅").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            Text("添加一个 M3U / M3U8 链接，台名、台标和分组会一起读进来，之后可以随时刷新。")
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)   // 818 footnote@large=13 固定字号
            Button { adding = true } label: {
                Label("添加订阅", systemImage: "plus").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RadioStyle.goldInk)
                    .padding(.horizontal, 17).frame(minHeight: 40)
                    .background(RadioStyle.gold, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .hit44(2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
    }

    private func card672(_ s: RadioSub) -> some View {
        // 938 整卡可点看含台；刷新钮盖在右上单独响应，不连带开列表
        Button { viewing938 = s } label: {
        HStack(spacing: 12) {
            Image(systemName: "dot.radiowaves.up.forward")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(RadioStyle.gold)
                .frame(width: 44, height: 44)
                .background(RadioStyle.gold.opacity(0.18),
                            in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(RadioStore.subTitle(s)).font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white).lineLimit(1)
                Text(URL(string: s.url)?.host() ?? s.url)   // 672 只显示域名
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                HStack(spacing: 4) {
                    Circle()
                        .fill(failed672.contains(s.id) ? Color.red
                              : (s.updated != nil ? Color.green : Color.white.opacity(0.35)))
                        .frame(width: 7, height: 7)
                    Text(status672(s))
                }
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
            Spacer(minLength: 8)
            Color.clear.frame(width: 38, height: 38)   // 给刷新钮留位
        }
        .padding(14)
        .background(Color(red: 0.08, green: 0.05, blue: 0.04).opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("点按查看包含的电台")
        .overlay(alignment: .trailing) {
            refreshButton672(s).padding(.trailing, 14)
        }
        .lockedContextMenu {
            Button { Task { await refresh(s.id) } } label: { Label("刷新", systemImage: "arrow.clockwise") }
            Button { newName = RadioStore.subTitle(s); renaming = s } label: { Label("重命名", systemImage: "pencil") }
            Button {
                UIPasteboard.general.string = s.url
                RadioToast.shared.show("订阅链接已复制")
            } label: { Label("复制链接", systemImage: "doc.on.doc") }
            Button(role: .destructive) { deleting = s } label: { Label("删除订阅", systemImage: "trash") }
        }
    }

    private func status672(_ s: RadioSub) -> String {
        let count: Int = radio.stationCount(sub: s.id)
        if busy.contains(s.id) { return "\(count) 台 · 正在更新…" }
        // 938 失败不只红点，字也明说
        if failed672.contains(s.id) { return "\(count) 台 · 更新失败，点刷新重试" }
        guard let d = s.updated else { return "\(count) 台 · 还没有更新" }
        return "\(count) 台 · \(d.formatted(.relative(presentation: .named)))更新"
    }

    private func refreshButton672(_ s: RadioSub) -> some View {
        let spinning: Bool = busy.contains(s.id)
        return Button { Task { await refresh(s.id) } } label: {
            Group {
                if spinning { ProgressView().tint(.white) }
                else { Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .semibold)) }
            }
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .smokeGlass(Circle())   // 803 圆按钮烟灰玻璃
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hit44(3)
        .disabled(spinning)
        .accessibilityLabel("刷新 \(RadioStore.subTitle(s))")
    }

    private func refresh(_ id: UUID) async {
        guard !busy.contains(id) else { return }
        busy.insert(id)
        do {
            let n: Int = try await radio.refresh(id)
            failed672.remove(id)
            saveFailed938()
            // 938 刷新把正在播的台换没了要停声明说
            if RadioPlayback938.stopOrphan() {
                RadioToast.shared.show("已更新 \(n) 个电台，正在播的台已被移除，播放已停止")
            } else {
                RadioToast.shared.show("已更新 \(n) 个电台")
            }
        } catch {
            failed672.insert(id)
            saveFailed938()
            RadioToast.shared.show("更新失败：\(error.localizedDescription)")
        }
        busy.remove(id)
    }

    private func refreshAll() async {
        guard !busyAll else { return }
        busyAll = true
        busy = Set(radio.subs.map(\.id))
        var failed: Set<UUID> = []
        for s in radio.subs {
            do { _ = try await radio.refresh(s.id) } catch { failed.insert(s.id) }
        }
        failed672 = failed
        saveFailed938()
        busy = []
        busyAll = false
        if RadioPlayback938.stopOrphan() {
            RadioToast.shared.show("订阅已更新，正在播的台已被移除，播放已停止")
        } else {
            RadioToast.shared.show(failed.isEmpty ? "订阅已更新" : "\(failed.count) 个订阅更新失败")
        }
    }

    /// 680 失败原因回给 sheet 内显示（toast 在 sheet 后面看不见），成功 nil
    private func addSub672(_ url: URL, _ name: String?) async -> String? {
        do {
            let n: Int = try await radio.addSub(url.absoluteString, name: name)
            if RadioPlayback938.stopOrphan() {
                RadioToast.shared.show("订阅导入了 \(n) 个台，正在播的台已被移除，播放已停止")
            } else {
                RadioToast.shared.show("订阅导入了 \(n) 个台")
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}


/// 938 订阅含台列表：点订阅卡整卡打开，行可点播、长按统一菜单
private struct RadioSubStations938: View {
    let sub: RadioSub
    var onClose: () -> Void
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared

    private var stations938: [RadioStation] {
        radio.stations.filter { $0.subId == sub.id }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(RadioStore.subTitle(sub))
                        .font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                        .lineLimit(1)
                    Text("\(stations938.count) 个电台 · \(URL(string: sub.url)?.host() ?? sub.url)")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 36, height: 36).smokeGlass(Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .hit44(4)
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 10)
            if stations938.isEmpty {
                VStack(spacing: 8) {
                    Text("这个订阅里暂时没有电台")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    Text("回到订阅列表点卡片右边的刷新按钮试试")
                        .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(stations938.enumerated()), id: \.element.id) { pair in
                            if pair.offset > 0 { RadioRowDivider(leading: 84, trailing: 16) }
                            row938(pair.element)
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(22)
        .presentationBackground(Color(red: 0.11, green: 0.10, blue: 0.10))
        .preferredColorScheme(.dark)
        .radioToastHost()
    }

    private func row938(_ s: RadioStation) -> some View {
        let playing: Bool = radio.station(for: player.current)?.id == s.id
        return RadioStationRow(name: s.name,
                               detail: RadioPlayback938.statusText(for: s.id)
                                   ?? (RadioCategory.of(s) + " · 直播"),
                               isPlaying: playing, paused: !player.playing,
                               favorite: radio.isFav(s.id),
                               logo: { RadioLogo(station: s, size: 50, corner671: 12) },
                               onPlay: { RadioToast.shared.showIf(RadioPlay.tap(s)) })
        .lockedContextMenu { RadioStationMenu938(station: s) }
    }
}

/// 672 添加订阅贴底 320：链接粘贴 + 可选名称 + 琥珀添加，键盘随系统 sheet 上移
private struct AddSourceSheet672: View {
    /// 680 nil = 成功关 sheet；非 nil = 失败原因，留在 sheet 内显示
    var onAdd: (URL, String?) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var name = ""
    @State private var busy672 = false
    @State private var error672: String? = nil   // 680 添加失败在 sheet 内显示
    @FocusState private var focused: Bool

    private var url672: URL? {
        guard let u = URL(string: link.trimmingCharacters(in: .whitespaces)),
              ["http", "https"].contains(u.scheme?.lowercased() ?? ""),
              u.host() != nil else { return nil }
        return u
    }

    var body: some View {
        VStack(spacing: 8) {
            Text("添加订阅").font(.system(size: 17, weight: .bold)).padding(.top, 20)
            Text("粘贴 M3U 链接，台会跟着链接自动更新")
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))

            HStack(spacing: 8) {
                TextField("https://…/xxx.m3u", text: $link).tint(.textSelection833)
                    .disabled(busy672)   // 938 添加中不改输入，结果对得上
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { submit672() }
                Button("粘贴") {
                    if let s = UIPasteboard.general.string, !s.trimmed.isEmpty { link = s.trimmed; error672 = nil }
                    else { error672 = "剪贴板是空的，先复制 M3U 链接再粘贴" }   // 933 空剪贴板明说
                }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(RadioStyle.gold)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(RadioStyle.gold.opacity(0.15),
                                in: RoundedRectangle(cornerRadius: 10))
                    .buttonStyle(.plain)
                    .hit44(4)
                    .disabled(busy672)
            }
            .padding(.leading, 14).padding(.trailing, 8).frame(height: 50)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            .padding(.top, 8)

            TextField("名称（可不填，自动读取）", text: $name).tint(.textSelection833)
                .disabled(busy672)
                .padding(.horizontal, 14).frame(height: 50)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                .submitLabel(.done)
                .onSubmit { submit672() }

            if let error672 {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("添加失败：\(error672)")
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color(red: 1, green: 0.54, blue: 0.50))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .accessibilityLabel("添加失败：\(error672)")
            }

            Button { submit672() } label: {
                Group {
                    if busy672 {
                        HStack(spacing: 8) {
                            ProgressView().tint(RadioStyle.goldInk)
                            Text("正在添加…").font(.system(size: 16, weight: .bold))
                        }
                    } else { Text("添加").font(.system(size: 16, weight: .bold)) }
                }
                .frame(maxWidth: .infinity).frame(height: 50)
                .foregroundStyle(RadioStyle.goldInk.opacity(url672 == nil ? 0.6 : 1))
                .background(RadioStyle.gold.opacity(url672 == nil ? 0.35 : 1),
                            in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            // 938 灰钮可点写因：链接不对点下去明说（原 disabled 点了没反应）
            .disabled(busy672)
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .foregroundStyle(.white)
        .onChange(of: link) { _, _ in error672 = nil }
        .onChange(of: name) { _, _ in error672 = nil }
        .onAppear { focused = true }
        // 938 添加中不许下滑关页：原关掉后失败原因写在已关的 sheet 里看不见
        .interactiveDismissDisabled(busy672)
        .presentationDetents([.height(error672 == nil ? 320 : 372)])   // 680 有错误行时加高，不挤添加键
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(22)
        .presentationBackground(Color(red: 0.11, green: 0.10, blue: 0.10))
        .preferredColorScheme(.dark)
    }

    private func submit672() {
        guard !busy672 else { return }
        guard let url = url672 else {
            error672 = link.trimmingCharacters(in: .whitespaces).isEmpty
                ? "请先粘贴 M3U 链接"
                : "链接格式不对，请粘贴 http / https 开头的 M3U 链接"
            return
        }
        busy672 = true
        error672 = nil
        Task { @MainActor in
            if let err = await onAdd(url, name.trimmingCharacters(in: .whitespaces).isEmpty ? nil : name) {
                error672 = err   // 680 留在 sheet 内显示，链接/名称原样保留可改了重提
            } else {
                dismiss()
            }
            busy672 = false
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
    @State private var showImport557 = false   // 1.23.557 设置页「添加电台」入口

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                RadioGroup557(title: "播放", note: "音质只对 HLS（m3u8）直播生效，下次换台时起作用。") {
                    qualityRow
                    RadioSep557()
                    RadioRow557(title: "定时关闭", value: sleepText) { showSleep = true }
                    RadioSep557()
                    wifiRow
                }
                RadioGroup557(title: "电台") {
                    NavigationLink(value: MusicRoute.radio(.subs)) {
                        rowLabel(title: "电台订阅", value: "\(radio.subs.count) 个")
                    }
                    .buttonStyle(.plain)
                    RadioSep557()
                    RadioRow557(title: "添加电台") { showImport557 = true }
                }
                RadioGroup557 {
                    RadioRow557(title: "关于", value: "v" + Self.version) { showAbout = true }
                }
                if !radio.stations.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Button { askClear = true } label: {
                            Text("删除全部电台")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color(red: 1, green: 0.54, blue: 0.50))
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .radioGlass(20, tint: RadioVintage.glassTint)
                                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        Text("会清空 \(radio.stations.count) 个电台和收藏，订阅源可以重新导入。")
                            .font(.system(size: 12))
                            .foregroundStyle(RadioVintage.cream.opacity(0.55))
                            .padding(.leading, 4)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, RadioInset.bottom)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background { RadioBackground() }
        .navigationTitle("电台设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(isPresented: $showSleep) { RadioSleepSheet() }
        .fullScreenCover(isPresented: $showImport557) { RadioImportSheet() }
        .alert("关于电台", isPresented: $showAbout) {
            Button("好", role: .cancel) {}
        } message: { Text(aboutText) }
        .alert("删除全部电台？", isPresented: $askClear) {
            Button("删除", role: .destructive) {
                // 938 删全部含正在播的台先停声清队列
                let stopped: Bool = RadioPlayback938.stopIfDeleting(Set(radio.stations.map(\.id)))
                radio.removeAll()
                RadioToast.shared.show(stopped ? "已删除全部电台，播放已停止" : "已删除全部电台")
            }
            Button("取消", role: .cancel) {}
        } message: { Text("会清空 \(radio.stations.count) 个电台、\(radio.favs.count) 个收藏和 \(radio.subs.count) 个订阅源，删完电台页是空的。订阅链接和电台之后可以重新导入，这个操作不能撤销。") }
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
            rowLabel(title: "音质", value: radio.prefs.qualityTitle)
        }
    }

    private var sleepText: String {
        guard let end = player.sleepAt else { return "关" }
        return "剩余 " + RadioListenClock.text(max(end.timeIntervalSinceNow, 0))
    }

    private var wifiRow: some View {
        HStack(spacing: 12) {
            Text("仅 Wi-Fi 播放").font(.system(size: 15)).foregroundStyle(.white)
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(get: { radio.prefs.wifiOnly }, set: { _ in toggleWiFi() }))
                .labelsHidden()
                .tint(RadioVintage.amber)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
    }

    private func rowLabel(title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 15)).foregroundStyle(.white).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func setQuality(_ i: Int) {
        var p: RadioPrefs = radio.prefs
        p.quality = i
        radio.setPrefs(p)
        RadioToast.shared.show("音质已设为「\(RadioPrefs.qualityTitles[i])」，下次换台生效")
    }

    private func toggleWiFi() {
        var p: RadioPrefs = radio.prefs
        p.wifiOnly.toggle()
        radio.setPrefs(p)
        RadioToast.shared.show(p.wifiOnly ? "已开启仅 Wi-Fi 播放" : "已关闭仅 Wi-Fi 播放")
    }
}

// MARK: - 睡眠定时

struct RadioSleepSheet: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var radio = RadioStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var contentH605: CGFloat = 0   // 605 内容自然高(量到后初始档贴合)
    private let options: [Int] = [15, 30, 45, 60]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RadioSheetTitle(eyebrow: "SLEEP TIMER", title: "睡眠定时")
            RadioFlow(spacing: 10) {
                ForEach(options, id: \.self) { m in
                    RadioChip(title: "\(m) 分钟", selected: current == m) { pick(m) }
                }
                RadioChip(title: "关闭", selected: current == 0) { pick(0) }
            }
            // 851 显示真实剩余，不拿上次选的分钟数冒充当前状态
            if let end = player.sleepAt {
                Text("还剩 " + RadioListenClock.text(max(end.timeIntervalSinceNow, 0)) + " 停止播放")
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
                    .monospacedDigit()
            } else if player.sleepChapterEnd {
                Text("播完本期停止").font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
            }
            // 605 去 Spacer: 原靠它把取消钮顶到底, 短内容中间空一截; 改内容自然高定档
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
        // 605 量内层 VStack 自然高(无 Spacer 不自锁): 440宽胶囊一行约200、393宽两行约246,
        // 固定档小屏会裁取消钮故量高; +20 让取消钮在 Home 指示条上方, 封顶屏高/3, 保留 large 上拉。
        // radioSheet 本就收 detents 参数, 排序页调用点不动。
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentH605 = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .radioSheet(.fit)   // 623 睡眠定时菜单内容高
    }

    /// 605 初始档: 未量到先屏高/3, 量到贴合内容高(封顶屏高/3)
    private var detentH605: CGFloat {
        let cap = Device.windowSize.height / 3
        return contentH605 > 0 ? min(contentH605 + 20, cap) : cap
    }

    /// 851 当前选中按真实剩余算：剩余接近某个档位（90 秒内）才选中它，
    /// 对不上任何档位就不选（剩余时间在上方如实显示）；没开 = 关闭选中。
    /// 原来读 prefs.sleepMinutes（上次选的），在别页设的/已过半的都对不上。
    private var current: Int {
        guard let end = player.sleepAt else { return player.sleepChapterEnd ? -1 : 0 }
        let remain = end.timeIntervalSinceNow
        return options.first { abs(remain - Double($0) * 60) < 90 } ?? -1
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
    @State private var seg = 0   // 0 自定义拖动 / 1 按名称 / 2 按格式

    var body: some View {
        VStack(spacing: 12) {
            header
            RadioSeg557(titles: ["自定义", "按名称", "按格式"], sel: segBinding)
            Text("按住右边的 ≡ 拖动调整顺序")
                .font(.system(size: 12.5))
                .foregroundStyle(RadioVintage.cream.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
            rows
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .onAppear(perform: load)
        .radioSheet(.fixed)   // 623 排序列表固定62%，674 呈现底即收音机背景不叠双层
    }

    private var header: some View {
        ZStack {
            Text("排序").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
            HStack {
                Button { dismiss() } label: {
                    Text("取消").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(RadioVintage.cream)
                        .frame(minWidth: 56, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Button { done() } label: {
                    Text("完成").font(.system(size: 14, weight: .bold))
                        .foregroundStyle(RadioVintage.ink)
                        .padding(.horizontal, 18).frame(minHeight: 38)
                        .background(RadioVintage.amberGradient, in: Capsule())
                        .overlay { Capsule().stroke(Color.white.opacity(0.55), lineWidth: 0.8) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .hit44(3)   // 663 完成胶囊 38 触控扩至 44
            }
        }
    }

    private var segBinding: Binding<Int> {
        Binding(get: { seg }, set: { apply($0) })
    }

    private var rows: some View {
        List {
            if order.isEmpty {
                Text("还没有电台，先添加电台再排序")
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
                    .frame(maxWidth: .infinity).padding(.vertical, 36)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(order) { st in
                HStack(spacing: 12) {
                    RadioLogo(station: st, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(st.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Text(RadioStore.formatLabel(st)).font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .frame(minHeight: 56)
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(Color.white.opacity(0.12))
                .listRowInsets(EdgeInsets(top: 2, leading: 14, bottom: 2, trailing: 8))
            }
            .onMove { from, to in
                order.move(fromOffsets: from, toOffset: to)
                seg = 0
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
        .radioGlass(20, tint: RadioVintage.glassTint)
    }

    private func load() {
        order = radio.stations
        seg = 0
    }

    private func apply(_ m: Int) {
        seg = m
        withAnimation(.snappy(duration: 0.25)) {
            switch m {
            case 1:
                order.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            case 2:
                order.sort { a, b in
                    let fa: String = RadioStore.formatLabel(a)
                    let fb: String = RadioStore.formatLabel(b)
                    if fa != fb { return fa < fb }
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
            default:
                break   // 自定义：保持当前顺序，拖动手柄调
            }
        }
    }

    private func done() {
        // 938 没改顺序不谎报已更新
        if order.map(\.id) == radio.stations.map(\.id) {
            RadioToast.shared.show(order.isEmpty ? "还没有电台" : "顺序没变")
        } else {
            radio.setOrder(order.map(\.id))
            RadioToast.shared.show("排序已更新")
        }
        dismiss()
    }
}

// MARK: - 导入电台（添加 / 批量粘贴 / M3U 文件）

/// 1.23.278 保存前探测的结果
enum RadioProbe: Equatable {
    case ok
    /// 938 系统 AVPlayer 探不了但 MPV 能播（rtsp 等协议 / ogg / opus 等格式）：
    /// 明说未验证、允许保存，不再误拒
    case unverified938(String)
    case fail(String)
    case cancelled
}

/// 试听：单独一个小播放器，只连一下流，不进播放队列
@MainActor
final class RadioPreview: ObservableObject {
    enum Phase { case idle, testing, ok, bad, unverified938 }
    @Published private(set) var state: Phase = .idle
    /// 933 试听失败的具体原因（原只显「无法连接」）
    @Published private(set) var reason933: String?
    private var player: AVPlayer?
    private var token = 0

    /// 938 MPV 能播、系统 AVPlayer 探不了的格式（同 MusicPlayer vlcOnly 口径的电台相关项）
    static let mpvExts938: Set<String> = ["ogg", "oga", "opus", "wma", "ape", "dsf", "dff",
                                          "wv", "mka", "dts", "thd", "mlp", "tak"]
    /// 938 这类地址不走 AV 探流：非 http(s) 的流协议（rtsp/rtmp/mms/udp…）
    /// 或 MPV 格式扩展名，探了必败、还会白等超时
    static func mpvOnly938(_ u: URL) -> Bool {
        let scheme: String = u.scheme?.lowercased() ?? ""
        if scheme != "http" && scheme != "https" { return true }
        return mpvExts938.contains(u.pathExtension.lowercased())
    }

    func test(_ url: String) {
        stop()
        reason933 = nil
        let fixed: String = RadioStore.fixupStreamURL938(url.trimmed)
        guard let u = URL(string: fixed), let scheme = u.scheme?.lowercased(),
              !(u.host ?? "").isEmpty else {
            state = .bad; reason933 = "链接格式不对"; return
        }
        guard RadioStore.streamSchemes938.contains(scheme) else {
            state = .bad; reason933 = "不支持这个协议"; return
        }
        // 938 系统试听不了这类地址：明说走 MPV、可直接保存，不报无法连接
        if Self.mpvOnly938(u) {
            state = .unverified938
            return
        }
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
                if p.currentItem?.status == .failed {
                    let why: String = Self.reason(p.currentItem?.error)
                    // 938 格式 AV 不支持但 MPV 能播（如无扩展名 ogg 流）
                    if why == "不支持这个格式" {
                        self.state = .unverified938; p.pause(); return
                    }
                    self.state = .bad; self.reason933 = why; p.pause(); return
                }
            }
            guard let self, self.token == my else { return }
            self.state = .bad
            self.reason933 = "连接超时"
            p.pause()
        }
    }

    /// 1.23.278 保存前静音连一下流（不暂停正在放的音乐）：能播 / 失败原因 / 被取消
    func probe(_ url: String) async -> RadioProbe {
        stop()
        let t: String = RadioStore.fixupStreamURL938(url.trimmed)
        guard let u = URL(string: t), let sc = u.scheme?.lowercased(), (u.host ?? "").isEmpty == false else {
            state = .bad
            return .fail("链接格式不对")
        }
        guard RadioStore.streamSchemes938.contains(sc) else {
            state = .bad
            return .fail("不支持这个协议")
        }
        // 938 MPV 可播、AV 探不了：不白等超时，明说未验证允许保存
        if Self.mpvOnly938(u) {
            state = .unverified938
            return .unverified938("系统探流不了这类地址")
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
                // 938 无扩展名的 ogg/opus 流 AV 只会报格式不支持，MPV 能播：放行明说
                if why == "不支持这个格式" {
                    p.pause()
                    if token == my { player = nil; state = .unverified938 }
                    return .unverified938(why)
                }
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

    /// 933 链接改了：旧试听结果作废（原改链接仍显「可以播放」假成功）
    func invalidate933() {
        token += 1
        player?.pause()
        player = nil
        state = .idle
        reason933 = nil
    }
}

/// 1.23.278 导入电台整页（首页 ⋯ / 空状态打开）：玻璃气泡大卡、链接 / 名称 / 分类 / 颜色四行玻璃、试听、渐变「保存」、
/// 批量粘贴 / 从文件导入 M3U；保存时先静音连一下流，连不上 →「添加失败」，同一个流地址已经有了 →「重复添加」
struct RadioImportSheet: View {
    /// 「打开这个电台」：交给打开导入页的地方去开播放页
    var onOpen: ((RadioStation) -> Void)? = nil

    enum Phase {
        case form
        case result(RadioImportResult673)   // 1.23.673 导入结果页（单个成功/失败/重复、批量统计）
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
    @State private var tab557 = 0   // 1.23.557 顶部切换：0 单个链接 / 1 批量粘贴 / 2 M3U 文件
    @State private var batchText = ""
    @State private var importFile = false
    @State private var pendingLogo673: String? = nil   // 680 失败重试/修改时保住原台标（只对原链接生效）
    @State private var pendingLogoURL673: String? = nil
    @FocusState private var urlFocused: Bool

    var body: some View {
        ZStack {
            RadioBackground()   // 674 添加表单与导入结果同一背景
            if case .result(let r) = phase {
                RadioImportResultView673(result: r, busy: saving,
                                         onPlay: { open($0) },
                                         onRetry: { retryFailures673($0, original: r) },   // 680 带原结果合并统计
                                         onEdit: { editFailure673($0) },
                                         onAddMore: { addMore673() },
                                         onDone: { dismiss() },
                                         onClose: { dismiss() })
                    .id(r.id)
            } else {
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
        }
        .environment(\.colorScheme, .dark)
        .radioToastHost()
        .onDisappear { preview.stop() }
        // 938 切 tab 停试听（原切到批量 / 文件试听还在响）
        .onChange(of: tab557) { _, _ in
            if preview.state == .testing || preview.state == .ok {
                preview.invalidate933()
                testedURL = ""
                note = "已停止试听"
            }
        }
        // 933 试听后改链接（含粘贴新链接）：旧结果立即作废并明说
        .onChange(of: url) { _, new in
            if !testedURL.isEmpty, new.trimmed != testedURL {
                preview.invalidate933()
                testedURL = ""
                note = "链接已改，之前的试听结果作废，请重新试听"
            }
        }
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
            Text("添加电台")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
            HStack {
                Button { back() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .radioGlassCircle(tint: RadioVintage.glassTint)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .hit44(1)
                .accessibilityLabel("返回")
                Spacer()
                Button { saveCurrent557() } label: {
                    Text("保存").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(saveEnabled557 ? RadioVintage.amberLight : RadioVintage.cream.opacity(0.4))
                        .frame(minWidth: 56, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // 938 灰钮可点写因（原 disabled 点了没反应不知缺什么）
                .disabled(saving)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 5)
        .padding(.bottom, 5)
    }

    private func back() {
        // 938 保存探流中不关页，结果页要看得见
        if saving {
            note = "正在保存，稍等一下"
            return
        }
        preview.stop()
        dismiss()
    }

    @ViewBuilder private var page: some View { formPage }

    // MARK: 表单

    private var saveEnabled557: Bool {
        switch tab557 {
        case 1: return !batchText.trimmed.isEmpty
        case 2: return true
        default: return !url.trimmed.isEmpty && !saving
        }
    }

    private func saveCurrent557() {
        switch tab557 {
        case 1:
            if batchText.trimmed.isEmpty {
                note = "先粘贴电台列表，再点保存"
            } else { addBatch() }
        case 2: importFile = true
        default: save()
        }
    }

    private var formPage: some View {
        VStack(spacing: 14) {
            RadioSeg557(titles: ["单个链接", "批量粘贴", "M3U 文件"], sel: $tab557)
            switch tab557 {
            case 1: batchPage557
            case 2: m3uPage557
            default: singlePage557
            }
            if let note {
                Text(note).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(RadioVintage.amberLight)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var singlePage557: some View {
        VStack(spacing: 14) {
            VStack(spacing: 0) {
                urlRow
                RadioSep557()
                nameRow
            }
            .radioGlass(20, tint: RadioVintage.glassTint)
            Text("支持 MP3、M3U8、AAC、OGG、Opus 和 rtsp 等直播链接")
                .font(.system(size: 12.5))
                .foregroundStyle(RadioVintage.cream.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 4)
            VStack(spacing: 0) {
                categoryRow
                RadioSep557()
                colorRow
            }
            .radioGlass(20, tint: RadioVintage.glassTint)
            testRow
            RadioGradientButton(title: "保存电台", busy: saving, amber: true) { save() }
                .padding(.top, 26)
        }
    }

    private var batchPage557: some View {
        VStack(spacing: 14) {
            TextEditor(text: $batchText).tint(.textSelection833)
                .font(.system(size: 13, design: .monospaced))   // 818 footnote 等宽固定
                .foregroundStyle(.white)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 220)
                .padding(10)
                .overlay(alignment: .topLeading) {
                    if batchText.isEmpty {
                        Text("每行一个：台名,地址\n或直接粘贴 M3U 内容")
                            .font(.system(size: 13)).foregroundStyle(.white.opacity(0.45))   // 818 同上固定
                            .padding(.horizontal, 15).padding(.top, 18).allowsHitTesting(false)
                    }
                }
                .radioGlass(20, tint: RadioVintage.glassTint)
            Text("粘贴后点保存，成功 / 重复 / 失败会在结果页分开列。")
                .font(.system(size: 12.5))
                .foregroundStyle(RadioVintage.cream.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 4)
            RadioGradientButton(title: "保存电台", amber: true) { saveCurrent557() }
                .opacity(batchText.trimmed.isEmpty ? 0.45 : 1)   // 938 灰钮可点写因
        }
    }

    private var m3uPage557: some View {
        VStack(spacing: 14) {
            VStack(spacing: 10) {
                Image(systemName: "doc.text")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(RadioVintage.amberLight)
                Text("从文件导入 M3U / M3U8")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                Text("台名、台标和分组会一起读进来，成功 / 重复 / 失败会在结果页分开列。")
                    .font(.system(size: 13))
                    .foregroundStyle(RadioVintage.cream.opacity(0.68))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 34).padding(.horizontal, 20)
            .radioGlass(20, tint: RadioVintage.glassTint)
            RadioGradientButton(title: "选择 M3U 文件", amber: true) { importFile = true }
        }
    }

    private var urlRow: some View {
        RadioInputRow(icon: "link", warm: true, grouped557: true) {
            HStack(spacing: 8) {
                TextField("粘贴或输入电台链接", text: $url).tint(.textSelection833)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.done)
                    .focused($urlFocused)
                Button {
                    if let t = UIPasteboard.general.string, !t.trimmed.isEmpty {
                        url = t.trimmed
                        note = nil
                    } else {
                        note = "剪贴板是空的，先复制电台链接再粘贴"   // 933 空剪贴板明说
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.clipboard").font(.system(size: 11, weight: .semibold))
                        Text("粘贴").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(RadioVintage.cream)
                    .padding(.horizontal, 11).frame(minHeight: 30)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .hit44(7)
            }
        }
    }

    private var nameRow: some View {
        RadioInputRow(icon: "tag", warm: true, grouped557: true) {
            TextField("电台名称（可选）", text: $name).tint(.textSelection833)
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
            RadioInputRow(icon: "square.grid.2x2", warm: true, grouped557: true) {
                HStack {
                    Text("分类").foregroundStyle(RadioVintage.cream)
                    Spacer(minLength: 8)
                    Text(cat).foregroundStyle(RadioVintage.cream.opacity(0.72))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))   // 818 footnote semibold 固定
                        .foregroundStyle(RadioVintage.cream.opacity(0.6))
                }
            }
        }
    }

    private var colorRow: some View {
        RadioInputRow(icon: "paintpalette", warm: true, grouped557: true) {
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
        // 938 试听中有停止键（原只能再点一次重连或关页）
        let auditioning: Bool = (preview.state == .testing || preview.state == .ok)
            && testedURL == url.trimmed && !testedURL.isEmpty
        return VStack(spacing: 8) {
            Button { auditioning ? stopTest938() : runTest() } label: {
                Label(auditioning ? "停止试听" : "先试听",
                      systemImage: auditioning ? "stop.fill" : "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .radioGlassCapsule(tint: RadioVintage.glassTint)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(auditioning ? "停止试听" : "先试听")
            statusText
        }
    }

    private func stopTest938() {
        preview.invalidate933()
        testedURL = ""
        note = "已停止试听"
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
        // 933 只认当前链接的试听结果
        guard testedURL == url.trimmed else { return nil }
        switch preview.state {
        case .idle: return nil
        case .testing: return "正在连接…（点停止试听可停）"
        case .ok: return "可以播放，试听中（点停止试听可停）"
        case .unverified938: return "系统试听不了这类地址，播放时走 MPV，可直接保存（未验证）"
        case .bad: return "无法连接" + (preview.reason933.map { "：\($0)" } ?? "")
        }
    }

    private var statusColor: Color {
        switch preview.state {
        case .ok: return RadioPalette.ok
        case .unverified938: return RadioVintage.amberLight
        case .bad: return RadioPalette.warn
        default: return RadioPalette.glacier.opacity(0.8)
        }
    }

    // MARK: 动作

    private func runTest() {
        if url.trimmed.isEmpty {
            note = "请先填写电台链接，再试听"
            return
        }
        note = nil
        // 938 没写协议的地址按 http 补全再试听，输入框同步补全后的地址
        let fixed: String = RadioStore.fixupStreamURL938(url.trimmed)
        testedURL = fixed
        if fixed != url.trimmed { url = fixed }
        preview.test(fixed)
    }

    private func save() {
        let raw: String = url.trimmed
        guard !raw.isEmpty else { note = "请填写电台链接"; return }
        guard !saving else { return }
        // 938 没写协议按 http 补全（同批量导入口径），判重 / 保存都用补全后地址
        let u: String = RadioStore.fixupStreamURL938(raw)
        if u != raw {
            if testedURL == raw { testedURL = u }
            url = u
        }
        if let d = radio.duplicate(of: u) {
            preview.stop()
            showSingleDup673(d)
            return
        }
        note = nil
        let knownOK: Bool = preview.state == .ok && testedURL == u
        let knownUnverified: Bool = preview.state == .unverified938 && testedURL == u
        saving = true
        Task { @MainActor in
            var r: RadioProbe = .ok
            if knownUnverified {
                r = .unverified938("系统试听不了这类地址")
            } else if !knownOK {
                r = await preview.probe(u)
            }
            saving = false
            switch r {
            case .cancelled:
                return
            case .fail(let why):
                showSingleFail673(u, why)
            case .unverified938(let why):
                // 938 探流没通但 MPV 能播：明说未验证，照样保存
                commit(u, unverified938: why)
            case .ok:
                commit(u)
            }
        }
    }

    private func commit(_ u: String, unverified938: String? = nil) {
        preview.stop()
        if let d = radio.duplicate(of: u) {
            showSingleDup673(d)
            return
        }
        let logo673: String? = pendingLogoURL673 == u ? pendingLogo673 : nil
        guard radio.add(name: name, url: u, logo: logo673, group: cat, color: color), let added = radio.station(url: u) else {
            showSingleFail673(u, "链接格式不对")
            return
        }
        pendingLogo673 = nil; pendingLogoURL673 = nil
        withAnimation(.snappy) {
            phase = .result(RadioImportResult673(recognized: 1, added: [added], duplicates: [],
                                                 failures: [], isSingle: true, category: cat))
        }
        if let why = unverified938 {
            RadioToast.shared.show("系统探流没通（\(why)），这类地址播放时走 MPV，已保存，点播放试试")
        }
    }

    private func showSingleFail673(_ u: String, _ why: String) {
        let f = RadioImportFailure673(name: name.trimmed.isEmpty ? u : name.trimmed, url: u,
                                      reason: .fromProbe673(why),
                                      logo: pendingLogoURL673 == u ? pendingLogo673 : nil,
                                      group: cat, color: color)   // 680 重试/修改不丢分类/颜色/台标
        withAnimation(.snappy) {
            phase = .result(RadioImportResult673(recognized: 1, added: [], duplicates: [],
                                                 failures: [f], isSingle: true))
        }
    }

    private func showSingleDup673(_ d: RadioStation) {
        pendingLogo673 = nil; pendingLogoURL673 = nil
        let dup = RadioImportDuplicate673(station: d, whereIs: radio.isFav(d.id) ? "收藏" : "全部电台")
        withAnimation(.snappy) {
            phase = .result(RadioImportResult673(recognized: 1, added: [], duplicates: [dup],
                                                 failures: [], isSingle: true))
        }
    }

    /// 680 批量重试：只重跑失败项，结果与原成功/重复/未重试失败合并，统计总数不变；
    /// 单个重试：台名/分类/颜色/台标按失败记录恢复再探流。
    private func retryFailures673(_ failures: [RadioImportFailure673], original: RadioImportResult673) {
        if original.isSingle, let f = failures.first {
            restoreFailureContext673(f)
            save()
            return
        }
        guard !failures.isEmpty else { return }
        let retried: Set<UUID> = Set(failures.map(\.id))
        let retry: RadioImportResult673 = radio.importDetailed673(Self.retryText673(failures))
        let merged = RadioImportResult673(
            recognized: original.recognized,
            added: original.added + retry.added,
            duplicates: original.duplicates + retry.duplicates,
            failures: original.failures.filter { !retried.contains($0.id) } + retry.failures,
            isSingle: false, category: original.category)
        withAnimation(.snappy) { phase = .result(merged) }
    }

    private func restoreFailureContext673(_ f: RadioImportFailure673) {
        url = f.url
        name = (f.name.isEmpty || f.name == f.url) ? "" : f.name
        if let g = f.group, !g.isEmpty { cat = g }
        if let c = f.color, !c.isEmpty { color = c }
        pendingLogo673 = f.logo
        pendingLogoURL673 = f.url
        note = nil
    }

    /// 680 失败项按 EXTINF 原样重组（台名含逗号、tvg-logo、group-title 都不丢）；
    /// 没地址的失败只写 EXTINF 一行，导入时仍记一条失败，识别数与原统计对得上。
    static func retryText673(_ failures: [RadioImportFailure673]) -> String {
        func attr(_ key: String, _ v: String?) -> String {
            guard let v, !v.isEmpty else { return "" }
            let clean: String = v.replacingOccurrences(of: "\"", with: "%22")
                .replacingOccurrences(of: "\n", with: " ")
            return " \(key)=\"\(clean)\""
        }
        return failures.map { f in
            let nm: String = f.name.replacingOccurrences(of: "\n", with: " ")
            let head: String = "#EXTINF:-1" + attr("tvg-logo", f.logo) + attr("group-title", f.group) + "," + nm
            return f.url.isEmpty ? head : head + "\n" + f.url
        }.joined(separator: "\n")
    }

    private func editFailure673(_ f: RadioImportFailure673) {
        tab557 = 0
        restoreFailureContext673(f)   // 680 修改链接也保台名/分类/颜色/台标
        withAnimation(.snappy) { phase = .form }
        focusURL()
    }

    private func addMore673() {
        switch tab557 {
        case 1: batchText = ""
        case 2: break
        default: url = ""; name = ""
        }
        note = nil
        pendingLogo673 = nil; pendingLogoURL673 = nil
        withAnimation(.snappy) { phase = .form }
    }

    private func focusURL() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            urlFocused = true
        }
    }

    private func open(_ s: RadioStation) {
        if RadioStore.shared.station(for: MusicPlayer.shared.current)?.id != s.id {
            // 938 起播被拦（如仅 Wi-Fi）留在结果页明说，不关页开一个没放的播放页
            if let msg = RadioPlay.play(s) {
                RadioToast.shared.show(msg)
                return
            }
        }
        preview.stop()
        dismiss()
        onOpen?(s)
    }

    private func addBatch() {
        let r = radio.importDetailed673(batchText)
        withAnimation(.snappy) { phase = .result(r) }
    }

    private func importM3U(_ r: Result<[URL], Error>) {
        switch r {
        case .failure(let e):
            // 881 用户取消静默；真失败进结果页明说（原一律静默，真失败也看不见）
            if isRadioImportCancel881(e) { return }
            showM3UFail881(name: "M3U 文件", reason: "选择文件失败：\(e.localizedDescription)")
        case .success(let urls):
            guard let u = urls.first else { return }   // 空选按取消静默
            // 881 后台读文件，不冻主线程；安全作用域在读线程内开/关
            Task { @MainActor in
                let loaded: Result<String, Error> = await Task.detached(priority: .userInitiated) {
                    let ok: Bool = u.startAccessingSecurityScopedResource()
                    defer { if ok { u.stopAccessingSecurityScopedResource() } }
                    do {
                        let d = try Data(contentsOf: u)
                        return .success(MusicCue.decode(d) ?? String(decoding: d, as: UTF8.self))
                    } catch { return .failure(error) }
                }.value
                switch loaded {
                case .failure(let e):
                    showM3UFail881(name: u.lastPathComponent,
                                   reason: "读不了这个文件（\(e.localizedDescription)）")
                case .success(let text):
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        showM3UFail881(name: u.lastPathComponent, reason: "文件是空的")
                    } else {
                        withAnimation(.snappy) { phase = .result(radio.importDetailed673(text)) }
                    }
                }
            }
        }
    }

    private func showM3UFail881(name: String, reason: String) {
        let f = RadioImportFailure673(name: name, url: "", reason: .other(reason))
        withAnimation(.snappy) {
            phase = .result(RadioImportResult673(recognized: 1, added: [], duplicates: [],
                                                 failures: [f], isSingle: false))
        }
    }
}

// MARK: - 804 电台搜索页布局（用户 RadioSearchView.swift，803 RadioStyle 组件）
// VStack spacing0：搜索框顶4 + ScrollView（空状态 按分类找/最近收听四列；
// 结果 分类横滑条 + N 个电台行）。取消接 800 回电台页（非 dismiss，本页是
// 底栏搜索 tab 保活页）；801 点空白收键盘、518 右滑返回保留。
// 数据口径：分类用 RadioCategory 真实分类（固定序 交通/经济/外语/曲艺·戏曲/
// 文艺/音乐/新闻 + 真实分组 + 其他）；匹配保留既有台名/分类/分组/频率/格式/
// 拼音（宽于用户示例的名/分类包含）；收藏心/命中金高亮/长按菜单/正在播
// detail 保留（不丢功能）；最近搜索区块按用户布局移除，历史数据保留不删
// （record559 仍记录）。FlowLayout 用工程已有同类 RadioFlow（spacing8 换行
// 逻辑等价），不重复建类型。字号锁定（803 组件内已锁）。

struct RadioSearchView: View {
    @Environment(\.searchActive593) private var searchActive593
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var q = ""
    @State private var category: String? = nil
    @State private var history: [String] = []
    @State private var showImport938 = false   // 938 空状态添加入口
    @FocusState private var focused: Bool
    /// 台名拼音键缓存（台名 -> 全拼 / 首字母），台增删改名后重算
    @State private var pinyin: [String: String] = [:]

    private static let historyKey = "radio.search.history559"

    private var trimmed: String { q.trimmingCharacters(in: .whitespaces) }
    private var isSearching804: Bool { !trimmed.isEmpty || category != nil }
    private var categories804: [String] { RadioCategory.ordered(radio.stations) }

    private func hit(_ s: RadioStation) -> Bool {
        let t: String = trimmed
        if t.isEmpty { return true }
        if s.name.localizedCaseInsensitiveContains(t) { return true }
        if RadioCategory.of(s).localizedCaseInsensitiveContains(t) { return true }
        if let g = s.group, g.localizedCaseInsensitiveContains(t) { return true }
        if let f = RadioFreq.label(s), f.localizedCaseInsensitiveContains(t) { return true }
        if RadioStore.formatLabel(s).localizedCaseInsensitiveContains(t) { return true }
        let qq: String = t.lowercased().filter { $0 != " " }
        guard !qq.isEmpty, qq.allSatisfy({ $0.isASCII }), let k = pinyin[s.name], !k.isEmpty else { return false }
        return PinyinKey.match(k, qq)
    }

    private var results804: [RadioStation] {
        radio.stations.filter { s in
            (category == nil || RadioCategory.of(s) == category) && hit(s)
        }
    }
    private var playingId: UUID? { radio.station(for: player.current)?.id }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 804 搜索框顶 padding 4、整行横16（组件默认）；取消接 800：
                // 清词+清分类+收键盘+518 通知回电台页
                RadioSearchField(text: $q, focused: $focused,
                                 onCancel: {
                                     q = ""
                                     category = nil
                                     focused = false
                                     NotificationCenter.default.post(name: .harkSearchSwipeBack518, object: nil)
                                 },
                                 onSubmit: { record559(trimmed) })
                    .padding(.top, 4)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)

                ScrollView {
                    Group {
                        if isSearching804 { resultsView804 } else { emptyView804 }
                    }
                    .frame(maxWidth: 640, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.immediately)
                .scrollIndicators(.hidden)
                .contentMargins(.bottom, 110, for: .scrollContent)   // 804 让出底栏
            }
            .background { RadioBackground() }
            .environment(\.colorScheme, .dark)
            .toolbar(.hidden, for: .navigationBar)
            .radioToastHost()
            .fullScreenCover(isPresented: $showImport938) { RadioImportSheet() }
            .searchSwipeBackRoot518()
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
            .dynamicTypeSize(.large)
        }
        .onAppear {
            // 818 804 分类/关键词残留：保活页重进重置回空状态（原只能点「全部」恢复）
            q = ""
            category = nil
            history = UserDefaults.standard.stringArray(forKey: Self.historyKey) ?? []
            focused = true   // 804 进页弹键盘
        }
        .onChange(of: searchActive593) { _, on in
            // 593 保活页切回本频道搜索时 onAppear 不再触发，激活即聚焦（同 804 意图）
            if on {
                q = ""            // 818 切回本频道搜索同样重置，不留上次分类残留
                category = nil
                history = UserDefaults.standard.stringArray(forKey: Self.historyKey) ?? []
                focused = true
            }
        }
        .onChange(of: radio.stations) { _, _ in
            // 818/938 当前分类变空自动回全部（移动分类 / 刷新换组台数不变也算，
            // 按真实台判空，胶囊超 24 时不误判）
            if let c = category,
               !radio.stations.contains(where: { RadioCategory.of($0) == c }) {
                category = nil
            }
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

    // MARK: 空状态：按分类找（FlowLayout 胶囊）+ 最近收听四列图块

    @ViewBuilder private var emptyView804: some View {
        VStack(alignment: .leading, spacing: 0) {
            RadioSectionHeader(title: "按分类找", trailing: "共 \(radio.stations.count) 台")
            if radio.stations.isEmpty {
                VStack(spacing: 12) {
                    empty559("还没有电台", "先添加电台，再回来搜索")
                    // 938 空状态添加入口（原只让去电台页，本页无路）
                    Button { showImport938 = true } label: {
                        Label("添加电台", systemImage: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RadioStyle.goldInk)
                            .padding(.horizontal, 17).frame(minHeight: 40)
                            .background(RadioStyle.gold, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .hit44(2)
                }
                .padding(.horizontal, 20)
            } else {
                RadioFlow(spacing: 8) {
                    ForEach(categories804, id: \.self) { c in
                        RadioChip(title: c) { category = c }
                    }
                }
                .padding(.horizontal, 20)
            }

            let recents: [RadioStation] = Array(radio.recentStations.prefix(8))
            if !recents.isEmpty {
                RadioSectionHeader(title: "最近收听")
                RadioGrid(items: recents, columns: 4) { s in
                    Button {
                        RadioToast.shared.showIf(RadioPlay.tap(s))
                    } label: {
                        RadioStationTile(name: s.name, detail: RadioPlayback938.statusText(for: s.id),
                                         playing: playingId == s.id) { side in
                            RadioLogo(station: s, size: side, corner671: 20)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .lockedContextMenu { RadioStationMenu938(station: s) }
                    .accessibilityLabel(playingId == s.id && player.playing ? "暂停 \(s.name)" : "播放 \(s.name)")
                }
            }
        }
    }

    // MARK: 结果：分类横滑条 + N 个电台行（无大卡片，行间分割线）

    @ViewBuilder private var resultsView804: some View {
        let list: [RadioStation] = results804
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    RadioChip(title: "全部", selected: category == nil) { category = nil }
                    ForEach(categories804, id: \.self) { c in
                        RadioChip(title: c, selected: category == c) { category = c }
                    }
                }
                .padding(.horizontal, 20)
            }
            .contentMargins(.bottom, 0, for: .scrollContent)   // 818 横滑胶囊条不吃外层底 110（原胶囊与「N 个电台」间多 110 空白；页底 110 保留）
            .padding(.top, 14)

            RadioSectionHeader(title: "\(list.count) 个电台")

            if list.isEmpty {
                VStack(spacing: 12) {
                    empty559("没有找到电台", "换个台名、频率或分类试试")
                    Button("清除搜索和分类") { q = ""; category = nil }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(RadioStyle.gold)
                        .buttonStyle(.plain)
                        .hit44(6)
                }
                .padding(.horizontal, 20)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { pair in
                        if pair.offset > 0 { RadioRowDivider() }
                        resultRow559(pair.element)
                    }
                }
            }
        }
    }

    private func resultRow559(_ s: RadioStation) -> some View {
        let playing: Bool = playingId == s.id
        return RadioStationRow(name: s.name, detail: sub559(s, playing: playing),
                               isPlaying: playing, paused: !player.playing,
                               favorite: radio.isFav(s.id), highlight: trimmed,
                               logo: { RadioLogo(station: s, size: 50, corner671: 12) },
                               onPlay: {
                                   record559(trimmed)
                                   RadioToast.shared.showIf(RadioPlay.tap(s))
                               })
        .lockedContextMenu { RadioStationMenu938(station: s) }
    }

    private func sub559(_ s: RadioStation, playing: Bool) -> String {
        // 938 失败显错误字、重连 / 连接中如实显，优先于节目名
        if let status = RadioPlayback938.statusText(for: s.id),
           player.error != nil || player.radioReconnect933 > 0 || player.loading {
            return status
        }
        let cat: String = RadioCategory.of(s)
        if playing, let t = player.radioNowTitle, !t.isEmpty {
            return cat + " · 正在播：" + t
        }
        if playing { return RadioPlayback938.statusText(for: s.id) ?? (cat + " · 直播") }
        return cat + " · 直播"
    }

    private func record559(_ term: String) {
        let t: String = term.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        history.removeAll { $0 == t }
        history.insert(t, at: 0)
        if history.count > 8 { history = Array(history.prefix(8)) }
        UserDefaults.standard.set(history, forKey: Self.historyKey)
    }

    private func empty559(_ title: String, _ sub: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "radio")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            Text(sub)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .radioGlass(19, tint: RadioVintage.glassTint)
        .dynamicTypeSize(.large)
    }
}

/// 881 fileImporter 取消判定：用户取消静默，真失败才报错
func isRadioImportCancel881(_ e: Error) -> Bool {
    if let c = e as? CocoaError, c.code == .userCancelled { return true }
    if let u = e as? URLError, u.code == .cancelled { return true }
    return (e as NSError).code == NSUserCancelledError
}
