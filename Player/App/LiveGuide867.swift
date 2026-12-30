import SwiftUI

// 878 编译修复拆表达式，445 runner 未取得再次重触发。867 节目单时间轴（用户看预览后选「只攒批节目单时间轴」，直播首页版式不动）。
// 换掉旧 LiveGuide816 列表版式，入口不变（主页 ⋯ 菜单「节目指南」+ hero「节目单」钮，
// 同一 .guide 路由）；旧功能全保留：今天/明天/后天、刷新节目单、EPG 错误提示、
// 无节目单去直播源管理、点频道进播放页。新增：分类胶囊（全部/收藏/真实分组）、
// 红色现在线、回到现在、点未来节目设开播提醒（复用 839 LiveReminder839）。
// 数值按预览图 440 基准：深底（978 起走 LiveBG816 同直播主页渐变，原 #070B16 纯色）、左列固定 92、2.6pt/分钟、块高 56 圆角 12、
// 行高 75、字号锁定。性能：LazyVStack 行 + 横滑可见时间窗（390pt 分桶+缓冲）
// 只渲染窗口内节目块，偏移每帧只更新左列/刻度位置，不全表重算（850 教训）。

struct LiveGuide816: View {
    @Binding var path: [LiveRoute816]
    @ObservedObject private var store = IPTVStore.shared
    @Environment(\.dismiss) private var dismiss

    fileprivate enum Cat867: Equatable { case all, fav, group(String) }
    fileprivate struct Block867 {
        let program: LiveProgram816
        let bx: CGFloat   // 875 预计算块位置，滚动时不再逐帧算日期
        let bw: CGFloat
    }
    fileprivate struct Row867: Identifiable {
        let channel: LiveChannel816
        let list: [LiveProgram816]
        let blocks: [Block867]
        var id: String { channel.id }
    }
    private struct Selection867 {
        let channel: LiveChannel816
        let program: LiveProgram816
    }

    @State private var dayOffset = 0
    @State private var category867: Cat867 = .all
    @State private var rows867: [Row867] = []
    @State private var computedDay867: Date? = nil
    @State private var tick867 = Date()
    @StateObject private var offsetBox867 = LiveGuideOffsetBox875()   // 875 H20 偏移隔离，父视图不每帧重算
    @State private var recomputeGen875 = 0
    @State private var pendingPosition875 = false
    @State private var bucket867 = 0
    @State private var scrollPos867 = ScrollPosition(edge: .top)
    @State private var positioned867 = false
    @State private var viewportW867: CGFloat = 440
    @State private var viewportH867: CGFloat = 700
    @State private var selected867: Selection867? = nil
    @State private var reminderIDs867: Set<String> = []
    @State private var toast867: String? = nil
    @State private var toastTask867: Task<Void, Never>? = nil
    @State private var alert867: String? = nil

    // 预览图数值
    private let leftW867: CGFloat = 92
    private let perMin867: CGFloat = 2.6
    private let rowH867: CGFloat = 75
    private let blockH867: CGFloat = 56
    private let totalHours867 = 28   // 选中日 00:00 前 2 小时起，共 28 小时（跨午夜节目不截断）
    private var totalW867: CGFloat { leftW867 + CGFloat(totalHours867 * 60) * perMin867 }
    private var rowsH867: CGFloat { CGFloat(rows867.count) * rowH867 }

    private let future867 = Color(red: 30 / 255, green: 38 / 255, blue: 58 / 255)    // #1E263A
    private let past867 = Color(red: 20 / 255, green: 26 / 255, blue: 40 / 255)      // 已播完变暗
    private let nowBase867 = Color(red: 52 / 255, green: 64 / 255, blue: 92 / 255)   // #34405C
    private let nowDone867 = Color(red: 74 / 255, green: 90 / 255, blue: 128 / 255)  // #4A5A80
    private let red867 = Color(red: 232 / 255, green: 52 / 255, blue: 52 / 255)
    private let nowLine867 = Color(red: 1, green: 74 / 255, blue: 74 / 255)
    private let yellow867 = Color(red: 1, green: 196 / 255, blue: 64 / 255)

    private var dayStart867: Date {
        let today = Calendar.current.startOfDay(for: tick867)
        return Calendar.current.date(byAdding: .day, value: dayOffset, to: today) ?? today
    }
    private var origin867: Date { dayStart867.addingTimeInterval(-2 * 3600) }
    private func x867(for date: Date) -> CGFloat {
        leftW867 + CGFloat(date.timeIntervalSince(origin867) / 60) * perMin867
    }
    /// 锚点：选中日同一钟点（今天即现在），初始定位与「回到现在」共用
    private var anchorX867: CGFloat {
        let secs = tick867.timeIntervalSince(Calendar.current.startOfDay(for: tick867))
        return x867(for: dayStart867.addingTimeInterval(secs))
    }

    // 989 编译修复：body 链再拆三段命名子视图，type-check 超时（988 CI LiveGuide867:85）
    var body: some View { lifecycle989 }

    private var styled989: some View {
        page867
            .background { bg989 }
            .foregroundStyle(.white)
            .toolbar(.hidden, for: .navigationBar)
            .dynamicTypeSize(.large)   // 字号锁定
    }

    @ViewBuilder
    private var bg989: some View {
        // 978 iPad 同主页渐变；983 手机恢复原 #070B16
        if Device.isPad {
            LiveBG816().ignoresSafeArea()
        } else {
            Color(red: 7 / 255, green: 11 / 255, blue: 22 / 255).ignoresSafeArea()
        }
    }

    private var alerted989: some View {
        styled989
            .alert("开播提醒", isPresented: alertShown867) {
                Button("好", role: .cancel) {}
            } message: {
                Text(alert867 ?? "")
            }
    }

    private var lifecycle989: some View {
        alerted989
            .task { await tickLoop867() }
            .onChange(of: dayOffset) { _, _ in resetPosition867() }
            .onChange(of: category867) { _, _ in resetPosition867() }
            .onChange(of: store.channels) { _, _ in recompute867() }
            .modifier(GuideStoreChanges989(store: store, category: category867,
                                           recompute: { recompute867() },
                                           resetCategory: { category867 = .all }))
            .onDisappear { guideDisappear867() }
    }

    private var alertShown867: Binding<Bool> {
        Binding(get: { alert867 != nil }, set: { if !$0 { alert867 = nil } })
    }

    private var page867: some View {
        GeometryReader { geo in
            let pageW: CGFloat = min(geo.size.width, 1120)   // 858 iPad 内容宽上限，左列不变
            column867.frame(width: pageW).frame(maxWidth: .infinity)
        }
    }

    private var column867: some View {
        VStack(spacing: 0) {
            header867
            subtitleRow867
            chips867
            errorRow867
            content867
        }
    }

    @ViewBuilder
    private var errorRow867: some View {
        if let e = store.epgLastError818 {
            Text(e).font(.system(size: 13)).foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.bottom, 6)
        }
    }

    /// 933 刷新节目单有结果提示（成功/失败/无地址/正在刷新），不再静默
    private func refreshEPG933() {
        if store.refreshingEPG { showToast867("节目单正在刷新…"); return }
        showToast867("正在刷新节目单…")
        Task { showToast867(await store.refreshEPG()) }
    }

    private func resetPosition867() {
        selected867 = nil; pendingPosition875 = true; recompute867()
    }

    private func guideDisappear867() {
        // 875 H13 路径仍停在本页却消失 = 切 tab：通知栈下播放页停播；
        // 推入播放/管理或返回时 path 末项已变，不误报
        if path.last == .guide {
            NotificationCenter.default.post(name: .liveGuideHidden875, object: nil)
        }
    }

    private func tickLoop867() async {
        recompute867()
        reminderIDs867 = await LiveReminder839.reconcile875()
        var rounds875 = 0
        while !Task.isCancelled {
            // 875 tick 15 秒推进（旧 60 秒过期，点按判定另用实时 Date）
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            tick867 = Date()
            rounds875 += 1
            if computedDay867 != dayStart867 { recompute867() }   // 跨午夜换日
            if rounds875 % 4 == 0 {
                reminderIDs867 = await LiveReminder839.reconcile875()
            }
        }
    }

    // MARK: - 顶栏（返回/标题/刷新/回到现在）+ 副题与选日
    private var header867: some View {
        HStack(spacing: 0) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())   // 875 命中区 44
            }
            .buttonStyle(.plain).accessibilityLabel("返回")
            Text("节目单").font(.system(size: 28, weight: .bold))
            Spacer()
            Button { refreshEPG933() } label: {
                Group {
                    if store.refreshingEPG { ProgressView().tint(.white) }
                    else { Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .semibold)) }
                }
                .frame(width: 44, height: 44).contentShape(Circle())   // 875 命中区 44，视觉圆不变
                .background { Circle().fill(Color.white.opacity(0.09)).frame(width: 34, height: 34) }
            }
            .buttonStyle(.plain).accessibilityLabel("刷新节目单")
            .padding(.trailing, 10)
            Button { backToNow867() } label: {
                Text("回到现在").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 44).contentShape(Capsule())
                    .background { Capsule().fill(red867).frame(height: 34) }
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 20).padding(.top, 6)
    }

    private var subtitle867: String {
        let c = Calendar.current.dateComponents([.month, .day, .weekday], from: dayStart867)
        let week = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let wd = week[max(0, min(6, (c.weekday ?? 1) - 1))]
        let name = dayOffset == 0 ? "今天" : dayOffset == 1 ? "明天" : "后天"
        return "\(name) · \(c.month ?? 1)月\(c.day ?? 1)日 \(wd)"
    }

    private var subtitleRow867: some View {
        HStack(spacing: 8) {
            Text(subtitle867).font(.system(size: 13)).foregroundStyle(.white.opacity(0.72))
            Spacer()
            ForEach([(0, "今天"), (1, "明天"), (2, "后天")] as [(Int, String)], id: \.0) { d in
                let sel = dayOffset == d.0
                Button { dayOffset = d.0 } label: {
                    Text(d.1).font(.system(size: 12, weight: sel ? .semibold : .regular))
                        .foregroundStyle(sel ? .black : .white.opacity(0.85))
                        .padding(.horizontal, 11).frame(height: 44).contentShape(Capsule())
                        .background { Capsule().fill(sel ? Color.white : Color.white.opacity(0.09)).frame(height: 28) }
                }.buttonStyle(.plain)
            }
        }
        .padding(.leading, 48).padding(.trailing, 20).padding(.top, 2)
    }

    // MARK: - 分类胶囊（全部/收藏/真实分组）
    private var chips867: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                chip867("全部", sel: category867 == .all) { category867 = .all }
                chip867("收藏", sel: category867 == .fav) { category867 = .fav }
                ForEach(store.groups, id: \.self) { g in
                    chip867(g, sel: category867 == .group(g)) { category867 = .group(g) }
                }
            }
            .padding(.horizontal, 20)
        }
        .frame(height: 44)
        .padding(.top, 6).padding(.bottom, 4)
    }

    private func chip867(_ t: String, sel: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.system(size: 14, weight: sel ? .semibold : .regular))
                .foregroundStyle(sel ? .black : .white.opacity(0.9))
                .lineLimit(1)
                .padding(.horizontal, 16).frame(height: 44).contentShape(Capsule())
                .background { Capsule().fill(sel ? Color.white : Color.white.opacity(0.09)).frame(height: 32) }
        }.buttonStyle(.plain)
    }

    // MARK: - 内容区（空状态 / 时间轴）
    @ViewBuilder
    private var content867: some View {
        if !store.loaded820 {
            VStack(spacing: 14) {
                ProgressView().tint(.white)
                Text("正在加载节目单").font(.system(size: 14)).foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.visibleChannels830.isEmpty {
            empty867(icon: "tv",
                     title: store.subscriptions.isEmpty ? "还没有直播源" : "没有可显示的频道",
                     sub: "添加 M3U / TXT 直播源后，这里会显示节目单",
                     button: "去直播源管理") { path.append(.manage) }
        } else if !store.hasEPG {
            empty867(icon: "calendar.badge.exclamationmark",
                     title: "还没有节目单",
                     sub: "在直播源里填 XMLTV 节目单地址，或等订阅自带 x-tvg-url 刷新",
                     button: "去直播源管理") { path.append(.manage) }
        } else if rows867.isEmpty {
            empty867(icon: "heart.slash",
                     title: category867 == .fav ? "还没有收藏频道" : "这个分组没有频道",
                     sub: category867 == .fav ? "在直播页收藏频道后，这里只看收藏的节目单" : "换个分类看看",
                     button: "看全部") { category867 = .all }
        } else if rows867.allSatisfy({ $0.list.isEmpty }) {
            empty867(icon: "calendar",
                     title: dayOffset == 0 ? "今天没有节目单数据" : dayOffset == 1 ? "明天没有节目单数据" : "后天没有节目单数据",
                     sub: dayOffset == 0 ? "节目单可能还没刷新到今天，点右上角刷新试试"
                          : "节目单可能只覆盖到今天，点右上角刷新试试",
                     button: "刷新节目单") { refreshEPG933() }
        } else {
            VStack(spacing: 0) {
                ruler867
                timeline867
            }
        }
    }

    private func empty867(icon: String, title: String, sub: String,
                          button: String, _ act: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(.white.opacity(0.5))
            Text(title).font(.system(size: 16, weight: .semibold))
            Text(sub).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
            Button(button, action: act)
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                .padding(.horizontal, 22).frame(height: 44)
                .background(Color.white, in: Capsule())
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 时间刻度（875 H20 独立子视图观察偏移盒，滚动每帧只重画刻度不重算全表）
    private var ruler867: some View {
        LiveGuideRuler875(box: offsetBox867, viewportW: viewportW867, tick: tick867,
                          dayOffset: dayOffset, origin: origin867, positioned: positioned867)
    }

    // MARK: - 时间轴主体（双向滚动 + 左列固定覆盖）
    private var timeline867: some View {
        GeometryReader { geo in
            timelineStack989
                .onAppear { timelineAppear989(geo.size) }
                .onChange(of: geo.size.width) { _, w in viewportW867 = w }
                .onChange(of: geo.size.height) { _, h in viewportH867 = h }
        }
    }

    private func timelineAppear989(_ size: CGSize) {
        viewportW867 = size.width
        viewportH867 = size.height
        if !positioned867 { positionToAnchor867(animated: false) }
    }

    private var timelineStack989: some View {
        ZStack(alignment: .topLeading) {
            timelineScroll989
            bottomOverlay867
        }
    }

    private var timelineScroll989: some View {
        ScrollView([.horizontal, .vertical], showsIndicators: false) {
            timelineContent989
        }
        .scrollPosition($scrollPos867)
        .onScrollGeometryChange(for: CGPoint.self) { $0.contentOffset } action: { _, v in
            offsetBox867.offset = v   // 875 H20 只通知刻度/左列子视图
            let b: Int = Int(max(v.x, 0) / 390)   // 分桶节流：窗口过滤不每帧重算
            if b != bucket867 { bucket867 = b }
        }
        .opacity(positioned867 ? 1 : 0)
    }

    private var timelineContent989: some View {
        ZStack(alignment: .topLeading) {
            gridLines867
            LazyVStack(spacing: 0) {
                ForEach(rows867) { row in row867(row) }
            }
            if dayOffset == 0 {
                Rectangle().fill(nowLine867)
                    .frame(width: 2, height: rowsH867)
                    .offset(x: x867(for: tick867) - 1)
            }
            LiveGuideLeftColumn875(box: offsetBox867, rows: rows867,
                                   viewportH: viewportH867, rowsH: rowsH867,
                                   totalW: totalW867) { play867($0) }
        }
        .frame(width: totalW867, height: rowsH867, alignment: .topLeading)
    }

    /// 整点竖线（只画可见窗口内的，桶口径）
    private var gridLines867: some View {
        let x0 = CGFloat(bucket867 * 390) - 700
        let x1 = CGFloat(bucket867 * 390) + viewportW867 + 700
        return ZStack(alignment: .topLeading) {
            ForEach(0...totalHours867, id: \.self) { h in
                let gx = leftW867 + CGFloat(h * 60) * perMin867
                if gx >= x0, gx <= x1 {
                    Rectangle().fill(Color.white.opacity(0.07))
                        .frame(width: 1, height: rowsH867)
                        .offset(x: gx)
                }
            }
        }
        .frame(width: totalW867, height: rowsH867, alignment: .topLeading)
    }

    private func row867(_ row: Row867) -> some View {
        // 可见时间窗（桶 + 缓冲）：只渲染窗口内节目块
        let x0 = CGFloat(bucket867 * 390) - 700
        let x1 = CGFloat(bucket867 * 390) + viewportW867 + 700
        let visible = row.blocks.filter { $0.bx + $0.bw >= x0 && $0.bx <= x1 }
        return ZStack(alignment: .topLeading) {
            if row.list.isEmpty {
                placeholder867
            } else {
                ForEach(visible, id: \.program.stableID818) { b in
                    block867(row.channel, b)
                }
            }
            Rectangle().fill(Color.white.opacity(0.06))
                .frame(width: viewportW867 + 1400, height: 0.5)
                .offset(x: max(x0, 0), y: rowH867 - 0.5)
        }
        .frame(width: totalW867, height: rowH867, alignment: .topLeading)
    }

    /// 无 EPG 频道占位块（不编节目；文案随窗口走保证看得见）
    private var placeholder867: some View {
        let labelX = min(max(CGFloat(bucket867 * 390) + leftW867 + 18, leftW867 + 18), totalW867 - 260)
        return Button { showToast867("这个频道暂无节目单数据") } label: {
            HStack(spacing: 0) {
                Text("暂无节目单").font(.system(size: 13)).foregroundStyle(.white.opacity(0.62))
                    .padding(.leading, labelX)
                Spacer()
            }
            .frame(width: totalW867, height: blockH867, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.04))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22),
                                      style: StrokeStyle(lineWidth: 1, dash: [6, 5])))
                    .padding(.leading, leftW867 + 6).padding(.trailing, 12)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 节目块
    private func block867(_ channel: LiveChannel816, _ block: Block867) -> some View {
        let p = block.program
        let bx = block.bx
        let bw = block.bw
        // 875 长块标题粘性：横滑过块首后标题跟到可见左缘（桶粒度），不再无标题
        let sticky875 = bw > 220
            ? min(max(CGFloat(bucket867 * 390) + leftW867 + 18 - bx, 12), max(bw - 170, 12))
            : 12
        let isPast = p.stop <= tick867
        let isNow = p.start <= tick867 && tick867 < p.stop
        let reminded = reminderIDs867.contains(LiveReminder839.id(channel.id, p))
        let selChannel: Bool = selected867?.channel.id == channel.id
        let selProgram: Bool = selected867?.program.stableID818 == p.stableID818
        let isSelected: Bool = selChannel && selProgram
        let fill989: Color = isNow ? nowBase867 : (isPast ? past867 : future867)
        let strokeOpacity989: Double = isSelected ? 0.75 : (isNow ? 0.35 : 0)
        let strokeWidth989: CGFloat = isSelected ? 1.5 : 1
        return Button { tap867(channel, p) } label: {
            blockBase989(p, bw: bw, fill: fill989, isNow: isNow)
                .overlay(alignment: .topLeading) {
                    blockTitle867(p, bw: bw, sticky: sticky875, isPast: isPast,
                                  isNow: isNow, reminded: reminded)
                }
                .overlay(alignment: .topTrailing) {
                    remindedBadge867(bw: bw, reminded: reminded)
                }
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(strokeOpacity989),
                                  lineWidth: strokeWidth989))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .offset(x: bx)
        .zIndex(-Double(bw))   // 875 短块在上层，点按不被相邻长块遮挡
        .accessibilityLabel("\(channel.name) \(p.title)")
    }

    private func blockBase989(_ p: LiveProgram816, bw: CGFloat, fill: Color, isNow: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill)
            if isNow {
                let elapsed989: TimeInterval = tick867.timeIntervalSince(p.start)
                let duration989: TimeInterval = max(p.stop.timeIntervalSince(p.start), 1)
                let frac989: Double = min(1, max(0, elapsed989 / duration989))
                Rectangle().fill(nowDone867)
                    .frame(width: bw * CGFloat(frac989), height: blockH867)
            }
        }
        .frame(width: bw, height: blockH867)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func blockTitle867(_ p: LiveProgram816, bw: CGFloat, sticky: CGFloat,
                               isPast: Bool, isNow: Bool, reminded: Bool) -> some View {
        if bw >= 32 {   // 875 短块也显标题（截断），不再空白块
            let reserve: CGFloat = reminded && bw >= 120 ? 64 : 12
            VStack(alignment: .leading, spacing: 3) {
                Text(p.title).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(isPast ? 0.62 : 1))
                    .lineLimit(1)
                if let sub = sub867(p, bw: bw, isNow: isNow) {
                    Text(sub).font(.system(size: 11))
                        .foregroundStyle(.white.opacity(isPast ? 0.55 : 0.75))
                        .lineLimit(1)
                }
            }
            .frame(width: max(bw - sticky - reserve, 18), alignment: .leading)
            .padding(.leading, sticky).padding(.top, 9)
        }
    }

    @ViewBuilder
    private func remindedBadge867(bw: CGFloat, reminded: Bool) -> some View {
        if reminded {
            if bw >= 120 {
                Text("已提醒").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(red: 60 / 255, green: 40 / 255, blue: 0))
                    .padding(.horizontal, 8).frame(height: 20)
                    .background(yellow867, in: Capsule())
                    .padding(.top, 8).padding(.trailing, 8)
            } else {
                Circle().fill(yellow867).frame(width: 8, height: 8)
                    .padding(.top, 8).padding(.trailing, 8)
            }
        }
    }

    private func sub867(_ p: LiveProgram816, bw: CGFloat, isNow: Bool) -> String? {
        let range = "\(LiveFmt816.time(p.start))–\(LiveFmt816.time(p.stop))"
        if isNow {
            let left = max(Int(p.stop.timeIntervalSince(tick867) / 60), 0)
            if bw >= 124 { return "\(range) · 剩\(left)分" }
            if bw >= 92 { return "剩\(left)分 · \(LiveFmt816.time(p.stop))结束" }
            return nil
        }
        return bw >= 92 ? range : nil
    }

    // MARK: - 底部选中卡 / 提示
    private var bottomOverlay867: some View {
        VStack(spacing: 10) {
            Spacer()
            if let toast867 {
                Text(toast867).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(height: 38)
                    .background(Color.black.opacity(0.82), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
            }
            if let sel = selected867 {
                selectedCard867(sel)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)   // 页面在底栏上方布局，卡贴时间轴底部
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(selected867 != nil)
    }

    private func selectedCard867(_ sel: Selection867) -> some View {
        let reminded = reminderIDs867.contains(LiveReminder839.id(sel.channel.id, sel.program))
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(LiveFmt816.time(sel.program.start)) · \(sel.channel.name) \(sel.program.title)")
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(sel.program.desc.isEmpty ? "点「提醒我」，开播前通知你" : sel.program.desc)
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { toggleReminder867(sel) } label: {
                Text(reminded ? "取消提醒" : "提醒我")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 16).frame(height: 44).contentShape(Capsule())
                    .background { Capsule().fill(Color.white).frame(height: 36) }
            }.buttonStyle(.plain)
            Button { selected867 = nil } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("关闭")
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(Color(red: 20 / 255, green: 27 / 255, blue: 44 / 255),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7))
    }

    // MARK: - 交互
    private func tap867(_ channel: LiveChannel816, _ p: LiveProgram816) {
        let now875 = Date()   // 875 点按用实时时刻，不用过期 tick 判错位
        tick867 = now875
        if p.stop <= now875 {
            showToast867("这个节目已播完，无法回看")
        } else if p.start <= now875 {
            play867(channel)
        } else {
            selected867 = Selection867(channel: channel, program: p)
        }
    }

    private func play867(_ channel: LiveChannel816) {
        // 走现有播放路由；上下频道列表用当前分类行（必含当前频道）
        let list = rows867.map { $0.channel.id }
        path.append(.player(channel.id, list.contains(channel.id) ? list : [channel.id]))
    }

    private func toggleReminder867(_ sel: Selection867) {
        let id = LiveReminder839.id(sel.channel.id, sel.program)
        if reminderIDs867.contains(id) {
            LiveReminder839.cancel(id)
            reminderIDs867.remove(id)
            showToast867("已取消开播提醒")
        } else {
            Task { @MainActor in
                // 839 机制：只在用户点提醒时请求通知权限，失败如实弹窗不假成功
                if let err = await LiveReminder839.schedule851(id, channel: sel.channel.name,
                                                               item: sel.program) {
                    alert867 = err
                } else {
                    reminderIDs867.insert(id)
                    showToast867("已设置提醒，开播前通知你")
                }
            }
        }
    }

    private func showToast867(_ msg: String) {
        toast867 = msg
        toastTask867?.cancel()
        toastTask867 = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled { toast867 = nil }
        }
    }

    private func positionToAnchor867(animated: Bool) {
        let target = max(anchorX867 - viewportW867 * 0.45, 0)   // 现在线约在屏宽 45%
        if animated {
            withAnimation(.easeInOut(duration: 0.35)) { scrollPos867.scrollTo(x: target) }
        } else {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { scrollPos867.scrollTo(x: target, y: 0) }
            positioned867 = true
        }
    }

    private func backToNow867() {
        if dayOffset != 0 { dayOffset = 0 }
        tick867 = Date()
        if positioned867 { positionToAnchor867(animated: true) }
    }

    // MARK: - 数据（真实频道/分组/收藏/EPG，无节目不编）
    // 875 H20 重算移后台：主线程只取快照（频道/节目/名称表），分组建索引+
    // 块位置预计算在 detached 做，世代号防旧结果覆盖新分类/选日。
    private func recompute867() {
        let channels: [LiveChannel816]
        switch category867 {
        case .all: channels = store.visibleChannels830
        case .fav: channels = store.favoriteChannels
        case .group(let g): channels = store.channels(in: g)
        }
        let from = origin867
        let to = origin867.addingTimeInterval(Double(totalHours867) * 3600)
        let allPrograms875 = store.programs
        let names875 = LiveTVStore816.shared.epgNames   // 门面未转发名称表，直读同一数据源
        let day875 = dayStart867
        recomputeGen875 += 1
        let gen875 = recomputeGen875
        Task { @MainActor in
            let built875 = await Task.detached(priority: .userInitiated) { () -> [Row867] in
                var byKey875: [String: [LiveProgram816]] = [:]
                for prog in allPrograms875 where prog.stop > from && prog.start < to {
                    byKey875[prog.channelKey, default: []].append(prog)
                }
                var keyByName875: [String: String] = [:]
                for (k, name) in names875 where (byKey875[k] != nil) && (keyByName875[name] == nil) {   // 988 编译修复：比较加括号
                    keyByName875[name] = k
                }
                return channels.map { c in
                    let key875 = (!c.tvgID.isEmpty && byKey875[c.tvgID] != nil)
                        ? c.tvgID : keyByName875[c.name]
                    let list875 = key875.flatMap { byKey875[$0] } ?? []
                    let blocks875 = list875.map { prog -> Block867 in
                        let x0 = 92 + CGFloat(prog.start.timeIntervalSince(from) / 60) * 2.6
                        let x1 = 92 + CGFloat(prog.stop.timeIntervalSince(from) / 60) * 2.6
                        return Block867(program: prog, bx: x0 + 2, bw: max(x1 - x0 - 4, 24))
                    }
                    return Row867(channel: c, list: list875, blocks: blocks875)
                }
            }.value
            guard gen875 == recomputeGen875 else { return }
            rows867 = built875
            computedDay867 = day875
            if pendingPosition875 {
                pendingPosition875 = false
                if positioned867 { positionToAnchor867(animated: false) }
            }
        }
    }
}

// MARK: - 875 H20 滚动偏移隔离（刻度/左列独立观察，父视图不每帧全表重算）

@MainActor
final class LiveGuideOffsetBox875: ObservableObject {
    @Published var offset = CGPoint.zero
}

private struct LiveGuideRuler875: View {
    @ObservedObject var box: LiveGuideOffsetBox875
    let viewportW: CGFloat
    let tick: Date
    let dayOffset: Int
    let origin: Date
    let positioned: Bool
    private let leftW: CGFloat = 92
    private let perMin: CGFloat = 2.6
    private let totalHours = 28
    private let bg = Color(red: 7 / 255, green: 11 / 255, blue: 22 / 255)
    private let red = Color(red: 232 / 255, green: 52 / 255, blue: 52 / 255)
    private let nowLine = Color(red: 1, green: 74 / 255, blue: 74 / 255)

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0...totalHours, id: \.self) { h in
                let sx = leftW + CGFloat(h * 60) * perMin - box.offset.x
                if sx > leftW - 40, sx < viewportW + 40 {
                    Text(hourLabel(h)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.72))
                        .frame(width: 60)
                        .offset(x: sx - 30, y: 24)
                }
            }
            if dayOffset == 0 {
                let sx = leftW + CGFloat(tick.timeIntervalSince(origin) / 60) * perMin - box.offset.x
                Text("现在 \(LiveFmt816.time(tick))")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 22)
                    .background(red, in: Capsule())
                    .offset(x: sx - 38, y: 0)
                Circle().fill(nowLine).frame(width: 9, height: 9)
                    .offset(x: sx - 4.5, y: 35)
            }
            Rectangle().fill(bg).frame(width: leftW, height: 44)
            Text("频道").font(.system(size: 12)).foregroundStyle(.white.opacity(0.72))
                .frame(width: leftW)
                .offset(y: 27)
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                .offset(y: 43.5)
        }
        .frame(height: 44)
        .clipped()
        .opacity(positioned ? 1 : 0)
    }
    private func hourLabel(_ h: Int) -> String {
        let hour = Calendar.current.component(.hour, from: origin.addingTimeInterval(Double(h) * 3600))
        return String(format: "%02d:00", hour)
    }
}

private struct LiveGuideLeftColumn875: View {
    @ObservedObject var box: LiveGuideOffsetBox875
    let rows: [LiveGuide816.Row867]
    let viewportH: CGFloat
    let rowsH: CGFloat
    let totalW: CGFloat
    var onPlay: (LiveChannel816) -> Void
    private let leftW: CGFloat = 92
    private let rowH: CGFloat = 75
    private let bg = Color(red: 7 / 255, green: 11 / 255, blue: 22 / 255)

    var body: some View {
        let start = max(0, Int(box.offset.y / rowH) - 1)
        let end = min(rows.count, Int((box.offset.y + viewportH) / rowH) + 2)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(bg)
                .frame(width: leftW, height: rowsH)
                .offset(x: box.offset.x)
            if start < end {
                ForEach(start..<end, id: \.self) { i in
                    cell(rows[i].channel)
                        .offset(x: box.offset.x, y: CGFloat(i) * rowH)
                }
            }
            Rectangle().fill(Color.white.opacity(0.08))
                .frame(width: 0.5, height: rowsH)
                .offset(x: box.offset.x + leftW - 0.5)
        }
        .frame(width: totalW, height: rowsH, alignment: .topLeading)
    }
    private func cell(_ channel: LiveChannel816) -> some View {
        Button { onPlay(channel) } label: {
            VStack(spacing: 6) {
                LiveGuideLogo845(channel: channel)
                Text(channel.name).font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .frame(width: leftW - 8)
            }
            .frame(width: leftW, height: rowH, alignment: .top)
            .padding(.top, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放 \(channel.name)")
    }
}

// 989 编译修复：store onChange 拆出 body 链，减 type-check 负担
@MainActor
private struct GuideStoreChanges989: ViewModifier {
    @ObservedObject var store: IPTVStore
    let category: LiveGuide816.Cat867
    let recompute: () -> Void
    let resetCategory: () -> Void
    func body(content: Content) -> some View {
        content
            .onChange(of: store.subscriptions) { _, _ in recompute() }
            .onChange(of: store.programs) { _, _ in recompute() }
            .onChange(of: store.favorites) { _, _ in
                if category == .fav { recompute() }
            }
            .onChange(of: store.groups) { _, gs in
                if case .group(let g) = category, !gs.contains(g) { resetCategory() }
            }
    }
}
