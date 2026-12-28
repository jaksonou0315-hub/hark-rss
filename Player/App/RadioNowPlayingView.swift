import SwiftUI
import AVKit
import AVFoundation

// 860 电台播放页按用户 RadioNowPlayingView 完整版整换（B 复古表盘 + 黄铜旋钮，
// 数值照代码：台标图高230圆角24、表盘高84、台名 serif 28、金 #E8B864、
// 旋钮宽104、白圆播放72、横距24、控件无玻璃纯白）。依赖 RotaryKnob.swift
// 用户未发文件，RotaryKnobLogic/Ticks/Pointer 为自实现兼容件（RotaryKnob860.swift）。
// 背景代码包不含：用现有台标重模糊压暗（852 口径 blur50/brightness-0.25）。
// 与代码包的桥接适配（明说）：①已收听改闭包读 RadioListenClock 真实累计
// （暂停不计、换台归零），原 listenedSince 日期差暂停也会涨；②LIVE 只在
// 当前台真播放时亮，暂停显「已暂停」，调台预览别的台只显频率/地区不造 LIVE；
// ③收藏/分享/更多作用于当前显示的台（调台预览时是预览台）；④artwork 可空，
// 无台标 878 显绘制复古收音机占位（明示占位不冒充台标）；⑤caption2 语义字号改固定 11
// （字号锁定）；⑥内容宽封顶 560 居中（iPad 不拉满），背景铺满；
// ⑦加载中中心键显转圈；⑧台标图下滑收起保留 852 手势。
// 旧 852 元素按新版删除：电平柱、音量细轨、选台列表钮、线路耗时、节目行。
// 861 布局分布（用户看预览问「中间空这么多吗」）：860 台标固定230+单个
// Spacer 把剩余高度全堆在信息行与控件之间。861 台标随可用高度伸展
// （有表盘基准230封顶340；无表盘封顶430补位），剩余高度按比例分到
// 台标↔表盘/信息、表盘↔信息、信息↔控件、控件↔底行四段间距，
// 中间不再一大片空；控件/底行仍在下部但不贴死。字号锁定不变。
// 878（用户真机截图 BCC中广流行 无频率）：没频率也显示表盘+黄铜旋钮，
// 不再整段隐藏留空。无频率表盘刻度照画但不标 88–108 数字（不造假频率），
// 收藏台按列表位置均匀落点、指针停当前台，拖动吸附收藏台逻辑不变；
// 单台旋钮照显示但不可拖（防松手重播当前台）。无台标占位弃字母色块，
// 改 SwiftUI 绘制复古收音机（天线/木纹机身/喇叭格栅/表盘窗/双旋钮）。
// 938 全修（860 定版只修 bug 不改设计）：加载/缓冲/重连不亮 LIVE（只真出声亮）、
// 旋钮表盘手势被打断预览自恢复、旋钮两端死区不累积误切、同频率/单台明说、
// 加载中点暂停不卡转圈、预览远台台标按需载+加载中明示、AirPlay 状态区分、
// 睡眠定时显状态与剩余真值、横屏矮屏 560–684 紧凑一屏不裁底行。

// MARK: - 数据

struct RadioPlayerStation: Identifiable, Equatable {
    let id: String
    var name: String
    var frequencyMHz: Double?      // 没有频率的网络台为 nil，878 表盘照显不标数字
    var region: String? = nil
    var artwork: Image? = nil      // 878 无台标 nil，显绘制复古收音机占位
    var accent860: Color = Color(red: 0.48, green: 0.34, blue: 0.19)
    var initial860: String = "台"
    var hasLogo938: Bool = false     // 938 有台标但还没载到：显「台标加载中」不冒充无台标
    var artFailed938: Bool = false   // 938 台标载失败：落复古占位，不永远「加载中」

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }

    var frequencyText: String? {
        frequencyMHz.map { String(format: "FM %.1f", $0) }
    }
}

// MARK: - 页面

struct RadioNowPlayingView: View {
    let stations: [RadioPlayerStation]       // 收藏列表（调台范围）
    @Binding var currentIndex: Int
    var listLabel860: String = "收藏"        // 无收藏单台时宿主传「电台」
    var listenedText860: (Date) -> String    // 真实累计已收听
    @Binding var isPlaying: Bool
    var isLoading860: Bool = false
    /// 933 当前台播放错误 / 重连次数（宿主喂入）：错误显在台名下可点重试，
    /// 重连中 LIVE 行改「重连中」不假亮
    var errorText933: String? = nil
    var reconnect933: Int = 0
    var onRetry933: () -> Void = {}
    /// 938 显示台就是当前曲目台（暂停也算）；false = 首页台待播放，不假显「已暂停/已收听」
    var isLiveStation938: Bool = true
    /// 938 连上后断流缓冲中（宿主监督判定）：LIVE 行改「缓冲中」不假亮
    var isStalled938: Bool = false
    /// 938 睡眠定时真值：到期时刻 + 暂停冻结时刻（暂停期间剩余不走表）
    var sleepEnd938: Date? = nil
    var sleepFreeze938: Date? = nil
    var sleepChapterEnd938: Bool = false
    /// 938 预览台变化通知宿主按需载远台台标；nil = 预览结束
    var onPreview938: (RadioPlayerStation?) -> Void = { _ in }
    var isFavorite860: (RadioPlayerStation) -> Bool = { _ in false }
    var onToggleFavorite860: (RadioPlayerStation) -> Void = { _ in }
    var onTune: (RadioPlayerStation) -> Void  // 松手后真正切台
    var onSleepTimer: () -> Void = {}
    var onShare: (RadioPlayerStation) -> Void = { _ in }
    var onMore: (RadioPlayerStation) -> Void = { _ in }
    var onDismissDrag860: () -> Void = {}

    @State private var scrubIndex: Int?
    @State private var lastScrub938: Date?
    @State private var airplayName938: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase938

    private let gold = Color(red: 0.91, green: 0.72, blue: 0.39)

    private var shownIndex: Int {
        min(max(scrubIndex ?? currentIndex, 0), max(stations.count - 1, 0))
    }
    private var shown: RadioPlayerStation? {
        stations.isEmpty ? nil : stations[shownIndex]
    }
    /// 875 H21 调台预览态：显示台 != 正在播的台，控件归属须明说不张冠李戴
    private var isPreview860: Bool { shownIndex != currentIndex }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                background860(geo.size)
                // 938 横屏矮屏：560–684 紧凑布局一屏装下（旧 620–684 固定高 685
                // 溢出裁底行）；<560 才滚动，控件/底行滚得到不裁切
                if geo.size.height < 560 {
                    ScrollView(showsIndicators: false) {
                        content861(geo.size)
                            .frame(maxWidth: 560)
                            .frame(maxWidth: .infinity, minHeight: geo.size.height)
                    }
                } else {
                    content861(geo.size)
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Color(red: 0.08, green: 0.05, blue: 0.03))
        .toolbar(.hidden, for: .navigationBar)
        .dynamicTypeSize(.large)   // 字号锁定
        // 938 预览自恢复兜底：手势被系统打断/切后台/离页时预览回当前台，
        // 不停在预览态张冠李戴（旋钮/表盘自身 GestureState 恢复是第一道）
        .onChange(of: scenePhase938) { _, phase in
            if phase != .active { clearScrub938() }
        }
        .onDisappear { clearScrub938() }
        .onChange(of: stations.count) { _, n in
            if currentIndex >= n { currentIndex = max(n - 1, 0) }
            if let sc = scrubIndex, sc >= n { clearScrub938() }
        }
        .task(id: lastScrub938) {
            guard scrubIndex != nil, lastScrub938 != nil else { return }
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled, scrubIndex != nil,
               let at = lastScrub938, Date().timeIntervalSince(at) >= 10 {
                clearScrub938()   // 938 10 秒无手势更新 = 已被打断，预览自恢复
            }
        }
    }

    private func noteScrub938(_ i: Int) {
        lastScrub938 = Date()
        if scrubIndex != i {
            scrubIndex = i
            if stations.indices.contains(i) { onPreview938(stations[i]) }
        }
    }

    private func clearScrub938() {
        if scrubIndex != nil { scrubIndex = nil; onPreview938(nil) }
        lastScrub938 = nil
    }

    // MARK: 背景（台标重模糊压暗，852 口径）

    @ViewBuilder
    private func background860(_ size: CGSize) -> some View {
        Group {
            if let art = shown?.artwork {
                art.resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .blur(radius: 50).brightness(-0.25).saturation(1.2)
                    .clipped()
            } else {
                LinearGradient(colors: [(shown?.accent860 ?? gold).opacity(0.55),
                                        Color(red: 0.08, green: 0.05, blue: 0.03)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .overlay(Color.black.opacity(0.25))
        .ignoresSafeArea()
        .animation(.smooth, value: shown?.id)
    }

    /// 861 纵向分布：台标随可用高度伸展，剩余分到四段间距，不再单个 Spacer 堆空。
    /// 440×956（可用高约863）：有表盘台标340、四段间距约30/30/35/38；
    /// 无表盘台标430、三段间距约36/47/44。短屏台标与间距同步收。
    private func layout861(_ size: CGSize) -> (art: CGFloat, g1: CGFloat, g2: CGFloat, g3: CGFloat, g4: CGFloat) {
        let h = size.height
        // 878 表盘+旋钮恒显（没频率/单台也显），布局恒按有表盘口径
        // 非台标固定高：顶栏44+台标上距12+表盘84+信息行119+控件72+底行44+底距16
        // 938 出错行两行比已收听行高约19，预留进固定高，矮屏不把底行顶出屏
        let infoH: CGFloat = (errorText933 != nil && !isPreview860) ? 138 : 119
        let fixed: CGFloat = 44 + 12 + 84 + infoH + 72 + 44 + 16
        if h < 685 {
            // 938 矮屏紧凑：间距先收（620 高总间距40、684 高104），台标保约190，
            // 总高恰等于可用高，底行不裁；<560 走滚动，台标保底140
            let gapsTotal: CGFloat = min(104, max(40, 40 + (h - 620)))
            let art: CGFloat = max(140, h - fixed - gapsTotal)
            let r: CGFloat = gapsTotal / 104
            return (art, 24 * r, 24 * r, 24 * r, 32 * r)
        }
        let baseGaps: CGFloat = 24 + 24 + 24 + 32
        let artCap: CGFloat = 340
        let art = min(artCap, max(190, h - fixed - baseGaps))
        let extra = max(0, h - fixed - art - baseGaps)
        // 剩余按 20/20/40/20 分，信息↔控件段多分一点
        let g1 = 24 + extra * 0.2
        let g2 = 24 + extra * 0.2
        let g3 = 24 + extra * 0.4
        let g4 = 32 + extra * 0.2
        return (art, g1, g2, g3, g4)
    }

    private func content861(_ size: CGSize) -> some View {
        let lay = layout861(size)
        return VStack(spacing: 0) {
            topBar

            if let shown {
                artwork860(shown, height: lay.art)
                    .padding(.top, 12)
                    .animation(.smooth, value: shown.id)

                dial878(shown).padding(.top, lay.g1)
                infoRow(shown).padding(.top, lay.g2)
            }

            Spacer(minLength: lay.g3)
            controls
            bottomRow.padding(.top, lay.g4)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .foregroundStyle(.white)
    }

    /// 878 表盘恒显：收藏全有频率才按真频率落点标数字；只要混着没频率
    /// 的台，整表盘改按列表位置均匀落点（首尾内缩 6%），刻度照画不标
    /// 数字——否则在有频率台上拖表盘够不到没频率台（旋钮能、表盘不能），
    /// 两边落点口径还不一致。单台表盘只显不拖，防针能拖走又弹回的假手势。
    private func dial878(_ shown: RadioPlayerStation) -> some View {
        let lo = 87.5, hi = 108.0
        func pos878(_ i: Int) -> Double {
            guard stations.count > 1 else { return (lo + hi) / 2 }
            let f = 0.06 + 0.88 * Double(i) / Double(stations.count - 1)
            return lo + f * (hi - lo)
        }
        let allFreq878 = stations.allSatisfy { $0.frequencyMHz != nil }
        if allFreq878, let mhz = shown.frequencyMHz {
            return AnyView(RadioFrequencyDial860(
                mhz: mhz,
                stops: stations.enumerated().compactMap { i, s in
                    s.frequencyMHz.map { (index: i, mhz: $0) }
                },
                onScrub: { noteScrub938($0) },
                onCommit: commit,
                interactive878: stations.count > 1,
                preferredIndex938: currentIndex,
                onCancel938: { clearScrub938() }
            ))
        }
        return AnyView(RadioFrequencyDial860(
            mhz: pos878(shownIndex),
            stops: stations.indices.map { (index: $0, mhz: pos878($0)) },
            onScrub: { noteScrub938($0) },
            onCommit: commit,
            showLabels878: false,
            accessibilityValue878: "收藏第 \(shownIndex + 1) 个，共 \(stations.count) 个",
            interactive878: stations.count > 1,
            preferredIndex938: currentIndex,
            onCancel938: { clearScrub938() }
        ))
    }

    @ViewBuilder
    private func artwork860(_ s: RadioPlayerStation, height: CGFloat) -> some View {
        Group {
            if let art = s.artwork {
                art.resizable().scaledToFill()
            } else if s.hasLogo938 && !s.artFailed938 {
                // 938 预览远台台标还没载到：明示加载中，不冒充无台标占位
                VintageRadioPlaceholder878(accent: s.accent860)
                    .overlay(alignment: .bottom) {
                        HStack(spacing: 6) {
                            ProgressView().tint(.white).scaleEffect(0.7)
                            Text("台标加载中").font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.black.opacity(0.45), in: Capsule())
                        .padding(.bottom, 12)
                    }
            } else {
                VintageRadioPlaceholder878(accent: s.accent860)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)   // 861 随可用高度伸展，见 layout861
        .clipShape(.rect(cornerRadius: 24))
        .shadow(color: .black.opacity(0.6), radius: 25, y: 20)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            if v.translation.height > 90 { onDismissDrag860() }
        })
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack {
            PlainIcon860("chevron.down", size: 20, label860: "收起播放页") { dismiss() }
            Spacer()
            if let shown {
                PlainIcon860("ellipsis", size: 20, label860: "更多") { onMore(shown) }
            }
        }
        .padding(.horizontal, -8)
    }

    // MARK: 台名 + 旋钮

    private func infoRow(_ s: RadioPlayerStation) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    // 938 LIVE 点只真出声亮：加载/缓冲/重连/出错/暂停/待播放都不亮
                    Circle().fill(isPlaying && !isLoading860 && !isStalled938
                                  && shownIndex == currentIndex && reconnect933 == 0 && errorText933 == nil
                                  ? gold : Color.white.opacity(0.35))
                        .frame(width: 8, height: 8)
                    Text(liveLine860(s))
                }
                .font(.system(size: 12, weight: .bold))
                .tracking(1)
                .foregroundStyle(gold)

                Text(s.name)
                    .font(.system(size: 28, weight: .bold, design: .serif))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .contentTransition(.opacity)
                    .padding(.top, 6)

                // 933 当前台出错：这一行改错误+重试（原错误只写 player.error 本页不显）
                if let e = errorText933, !isPreview860 {
                    Button(action: onRetry933) {
                        Text("\(e) · 点按重试").lineLimit(2).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.5))
                    .padding(.top, 4)
                    .accessibilityLabel("\(e)，点按重试")
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        // 875 预览态不把当前台已收听时长安到预览台头上；
                        // 938 待播放台不假显已收听；单台/同频率明说（见 note938）
                        Text(subline938(s, now: ctx.date))
                            .monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // 878 旋钮恒显；单台不可拖（防松手重播），样子不变
            BrassTuningKnob860(
                index: $currentIndex,
                count: max(stations.count, 1),
                onScrub: { noteScrub938($0) },
                onCommit: commit,
                onCancel938: { clearScrub938() }
            )
            .frame(width: 104)
            .allowsHitTesting(stations.count > 1)
        }
    }

    /// LIVE 只真播放（出声）亮；加载显连接中、断流显缓冲中、暂停显已暂停、
    /// 待播放显待播放；预览别的台只显频率/地区（938）
    private func liveLine860(_ s: RadioPlayerStation) -> String {
        var parts: [String] = []
        if shownIndex == currentIndex {
            if errorText933 != nil { parts.append("播放失败") }
            else if reconnect933 > 0 { parts.append("重连中（第 \(reconnect933) 次）") }
            else if !isLiveStation938 { parts.append("待播放") }
            else if isPlaying && isStalled938 { parts.append("缓冲中") }
            else if isPlaying && isLoading860 { parts.append("连接中") }
            else { parts.append(isPlaying ? "LIVE" : "已暂停") }
        }
        if let f = s.frequencyText { parts.append(f) }
        if parts.isEmpty, let r = s.region, !r.isEmpty { parts.append(r) }
        return parts.isEmpty ? "电台" : parts.joined(separator: " · ")
    }

    /// 938 单台/同频率明说：单台没法切台；同频台表盘分不开、用旋钮/上下台切
    private func note938(_ s: RadioPlayerStation) -> String {
        if stations.count <= 1 { return " · 只有一台" }
        if let f = s.frequencyMHz {
            let same: Int = stations.filter { $0.frequencyMHz == f }.count
            if same > 1 { return " · 同频 \(same) 台，旋钮切换" }
        }
        return ""
    }

    private func subline938(_ s: RadioPlayerStation, now: Date) -> String {
        let head: String = "\(listLabel860) \(shownIndex + 1) / \(stations.count)"
        if isPreview860 { return head + " · 预览中，点播放切换" + note938(s) }
        if !isLiveStation938 { return head + " · 点播放收听" + note938(s) }
        return head + " · 已收听 \(listenedText860(now))" + note938(s)
    }

    // MARK: 播放控件（纯白无玻璃）

    private var controls: some View {
        HStack(spacing: 0) {
            // 875 H21 单台时上下台禁用变暗，不再假钮（点了原地重播）
            PlainIcon860("backward.fill", size: 28, label860: "上一台") { step(-1) }
                .frame(maxWidth: .infinity)
                .disabled(stations.count <= 1)
                .opacity(stations.count <= 1 ? 0.3 : 1)
            Button {
                // 875 预览态中心键 = 切换并播放预览台，不控制当前台冒充预览台
                if isPreview860 { commit(shownIndex) } else { isPlaying.toggle() }
            } label: {
                Group {
                    // 938 转圈只在真连接中；加载中点暂停后立刻回播放键不卡转圈
                    if isLoading860 && isPlaying && !isPreview860 {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: (!isPreview860 && isPlaying) ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.black)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 72, height: 72)
                .background(.white, in: Circle())
            }
            .buttonStyle(FadePress860())
            .disabled(stations.isEmpty)
            .opacity(stations.isEmpty ? 0.3 : 1)
            .accessibilityLabel(isPreview860 ? "播放该台"
                                : (isPlaying ? (isLoading860 ? "暂停连接" : "暂停") : "播放"))
            .frame(maxWidth: .infinity)
            PlainIcon860("forward.fill", size: 28, label860: "下一台") { step(1) }
                .frame(maxWidth: .infinity)
                .disabled(stations.count <= 1)
                .opacity(stations.count <= 1 ? 0.3 : 1)
        }
    }

    private var bottomRow: some View {
        HStack {
            if let shown {
                let fav: Bool = isFavorite860(shown)
                PlainIcon860(fav ? "heart.fill" : "heart", size: 20,
                             tint: fav ? Color(red: 1, green: 0.35, blue: 0.37) : .white.opacity(0.8),
                             label860: fav ? "取消收藏" : "收藏") {
                    onToggleFavorite860(shown)
                }
                .sensoryFeedback(.impact(weight: .light), trigger: fav)
            }
            Spacer()
            sleepControl938
            Spacer()
            // 938 AirPlay 状态区分：连上显金色+设备名，未连白图标；蓝牙不冒充 AirPlay
            HStack(spacing: 2) {
                AirPlayRoute860(name938: $airplayName938)
                    .frame(width: 44, height: 44)
                    .accessibilityLabel(airplayName938.map { "隔空播放，已连接 \($0)" } ?? "隔空播放，未连接")
                if let name = airplayName938, !name.isEmpty {
                    Text(name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(gold)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: 84, alignment: .leading)
                        .accessibilityHidden(true)
                }
            }
            Spacer()
            if let shown {
                PlainIcon860("square.and.arrow.up", size: 20, tint: .white.opacity(0.8), label860: "分享") {
                    onShare(shown)
                }
            }
        }
        .padding(.horizontal, 8)
    }

    /// 938 睡眠定时状态+剩余真值：开着金月亮+剩余（暂停冻结不走表），没开白 timer
    private var sleepControl938: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let remain: TimeInterval? = sleepEnd938.map {
                max(0, $0.timeIntervalSince(sleepFreeze938 ?? ctx.date))
            }
            let active: Bool = remain != nil || sleepChapterEnd938
            Button(action: onSleepTimer) {
                HStack(spacing: 4) {
                    Image(systemName: active ? "moon.fill" : "timer")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(active ? gold : Color.white.opacity(0.8))
                    if let remain {
                        Text(Self.clock938(remain))
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(gold)
                    } else if sleepChapterEnd938 {
                        Text("播完停")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(gold)
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(FadePress860())
            .accessibilityLabel(active
                ? "睡眠定时，已开启\(remain.map { "，还剩 " + Self.clock938($0) } ?? "，播完停止")"
                : "睡眠定时，未开启")
        }
    }

    private static func clock938(_ t: TimeInterval) -> String {
        let sec: Int = Int(t.rounded())
        let h: Int = sec / 3600
        let m: Int = (sec % 3600) / 60
        let ss: Int = sec % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, ss) }
        return String(format: "%02d:%02d", m, ss)
    }

    // MARK: 逻辑

    private func step(_ d: Int) {
        guard stations.count > 1 else { return }
        let base = shownIndex   // 875 预览中上下台以预览台为基准
        let n = (base + d + stations.count) % stations.count
        commit(n)
    }

    private func commit(_ i: Int) {
        clearScrub938()
        guard stations.indices.contains(i) else { return }
        if stations.count <= 1 { return }   // 878 单台不重播当前台
        // 938 松手回原台/点按当前台不触发切台（防旋钮死区/表盘点按误切误播）
        guard i != currentIndex else { return }
        currentIndex = i
        onTune(stations[i])
    }
}

// MARK: - 黄铜旋钮

struct BrassTuningKnob860: View {
    @Binding var index: Int
    let count: Int
    var onScrub: (Int) -> Void = { _ in }
    var onCommit: (Int) -> Void = { _ in }
    var onCancel938: () -> Void = {}   // 938 手势被打断：通知父页清预览

    @State private var value: Double = 0
    @State private var dragAngle: Double?
    @State private var lastFinger: Double?
    @State private var dragging = false
    @State private var ended938 = false
    @GestureState private var gestureActive938 = false

    private let gold = Color(red: 0.91, green: 0.72, blue: 0.39)
    private let ink = Color(red: 0.16, green: 0.10, blue: 0.05)
    private var range: ClosedRange<Double> { 0...Double(max(count - 1, 1)) }

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { proxy in
                let d = min(proxy.size.width, proxy.size.height)
                let pointer = RotaryKnobLogic.angle(for: value, in: range)
                ZStack {
                    RotaryKnobTicks(count: min(max(count, 2), 12), length: d * 0.06)
                        .stroke(gold.opacity(0.45), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                    RotaryKnobPointer(angle: pointer, length: d * 0.06)
                        .stroke(gold, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    brassFace(d)
                        .padding(d * 0.15)
                    RotaryKnobPointer(angle: pointer, length: d * 0.12)
                        .stroke(ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .padding(d * 0.21)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Circle())
                .gesture(drag(size: proxy.size))
            }
            .aspectRatio(1, contentMode: .fit)
            .environment(\.layoutDirection, .leftToRight)

            Text("调 台")
                .font(.system(size: 11))   // 原 caption2，字号锁定改固定
                .tracking(1)
                .foregroundStyle(gold.opacity(0.8))
        }
        .sensoryFeedback(.selection, trigger: Int(value.rounded())) { _, _ in dragging }
        // 878 单台指针居中，与表盘针停中间一致（原 value 0 指针偏左下）
        .onAppear { value = count <= 1 ? 0.5 : Double(index) }
        .onChange(of: index) { _, new in
            if !dragging { withAnimation(.smooth) { value = count <= 1 ? 0.5 : Double(new) } }
        }
        .onChange(of: count) { _, newCount in
            if !dragging {
                value = newCount <= 1 ? 0.5
                    : min(max(value, range.lowerBound), range.upperBound)
            }
        }
        // 938 手势被系统打断（来电/切后台/滚动抢手势）onEnded 不来：
        // GestureState 自动复位，据此自恢复旋钮+预览，不停在半路
        .onChange(of: gestureActive938) { _, active in
            if !active {
                if dragging && !ended938 { recover938() }
                ended938 = false
            }
        }
        .onDisappear { if dragging { recover938() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("调台")
        .accessibilityValue(count <= 1 ? "只有一台" : "第 \(index + 1) 个，共 \(count) 个")
        .accessibilityAdjustableAction { dir in
            guard count > 1 else { return }   // 878 单台旋钮只显不调
            switch dir {
            case .increment: onCommit(min(index + 1, count - 1))
            case .decrement: onCommit(max(index - 1, 0))
            @unknown default: break
            }
        }
    }

    private func brassFace(_ d: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(
                colors: [Color(red: 0.95, green: 0.87, blue: 0.71),
                         Color(red: 0.77, green: 0.60, blue: 0.35),
                         Color(red: 0.48, green: 0.34, blue: 0.19),
                         Color(red: 0.24, green: 0.16, blue: 0.08)],
                center: UnitPoint(x: 0.35, y: 0.28), startRadius: 0, endRadius: d * 0.45))
            .overlay {
                RotaryKnobTicks(count: 48, length: d * 0.03, fullCircle860: true)
                    .stroke(Color(red: 0.24, green: 0.16, blue: 0.08).opacity(0.45), lineWidth: 1)
                    .rotationEffect(.degrees(RotaryKnobLogic.angle(for: value, in: range)))
            }
            .overlay {
                Circle().strokeBorder(
                    LinearGradient(colors: [Color(red: 1, green: 0.95, blue: 0.84).opacity(0.8), .clear],
                                   startPoint: .top, endPoint: .center), lineWidth: 1)
            }
            .overlay { Circle().fill(.black.opacity(0.08)).padding(d * 0.12) }
            .shadow(color: .black.opacity(0.55), radius: d * 0.05, y: d * 0.04)
    }

    /// 938 手势打断自恢复：旋钮回当前台、清拖动态、父页清预览
    private func recover938() {
        dragAngle = nil
        lastFinger = nil
        dragging = false
        withAnimation(.smooth) { value = count <= 1 ? 0.5 : Double(index) }
        onCancel938()
    }

    private func drag(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                dragging = true
                guard let finger = RotaryKnobLogic.angle(of: g.location, in: size) else { return }
                let start = dragAngle ?? RotaryKnobLogic.angle(for: value, in: range)
                let turned = RotaryKnobLogic.turned(start, from: lastFinger ?? finger, to: finger)
                // 938 两端死区不累积：角度当场夹回行程 ±135°，转过头再反转
                // 立刻跟手，不攒一段死区后突然误切到邻台
                let angle = min(max(turned, -RotaryKnobLogic.sweep860), RotaryKnobLogic.sweep860)
                dragAngle = angle
                lastFinger = finger
                let v = RotaryKnobLogic.value(atAngle: angle, in: range, step: nil)
                value = v
                onScrub(Int(v.rounded()))
            }
            .onEnded { _ in
                ended938 = true
                let snapped = Int(value.rounded())
                withAnimation(.spring(duration: 0.25)) { value = Double(snapped) }
                dragAngle = nil
                lastFinger = nil
                dragging = false
                onCommit(snapped)
            }
            .updating($gestureActive938) { _, state, _ in state = true }
    }
}

// MARK: - 频率表盘（可点、可拖，吸附最近收藏台）

struct RadioFrequencyDial860: View {
    var mhz: Double
    var stops: [(index: Int, mhz: Double)] = []
    var onScrub: (Int) -> Void = { _ in }
    var onCommit: (Int) -> Void = { _ in }
    var range: ClosedRange<Double> = 87.5...108   // 875 与解析/刻度统一 FM 87.5–108
    var showLabels878: Bool = true   // 878 没频率不标 88–108 数字，不造假频率
    var accessibilityValue878: String? = nil
    var interactive878: Bool = true   // 878 单台只显不拖，针不假拖弹回
    var preferredIndex938: Int = 0    // 938 同频率并列时优先当前台，不误切同频邻台
    var onCancel938: () -> Void = {}  // 938 手势被打断：通知父页清预览

    @State private var dragMHz: Double?
    @State private var lastStop: Int?
    @State private var ended938 = false
    @GestureState private var gestureActive938 = false

    private let gold = Color(red: 0.91, green: 0.72, blue: 0.39)
    private let needle = Color(red: 1, green: 0.35, blue: 0.24)

    // 878 编译修复：body 拆命名子视图/手势，防 type-check 超时
    var body: some View {
        GeometryReader { p in dialContent860(width: p.size.width, height: p.size.height) }
            .frame(height: 84)
            .background(
                RadialGradient(colors: [Color(red: 1, green: 0.67, blue: 0.31).opacity(0.22), .clear],
                               center: .center, startRadius: 0, endRadius: 90))
            .background(LinearGradient(colors: [Color(red: 0.17, green: 0.11, blue: 0.06),
                                                Color(red: 0.11, green: 0.07, blue: 0.04)],
                                       startPoint: .top, endPoint: .bottom),
                        in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(gold.opacity(0.25)))
            .clipShape(.rect(cornerRadius: 16))
            // 938 手势被打断 onEnded 不来：GestureState 复位自恢复针+预览
            .onChange(of: gestureActive938) { _, active in
                if !active {
                    if dragMHz != nil && !ended938 { recover938() }
                    ended938 = false
                }
            }
            .onDisappear { if dragMHz != nil { recover938() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("频率表盘")
            .accessibilityValue(accessibilityValue878 ?? String(format: "FM %.1f", mhz))
            .accessibilityAdjustableAction { adjust860($0) }
    }

    private func dialContent860(width: CGFloat, height: CGFloat) -> some View {
        let w = width - 28
        let span = range.upperBound - range.lowerBound
        let shown = dragMHz ?? mhz
        let t = (min(max(shown, range.lowerBound), range.upperBound) - range.lowerBound) / span
        return ZStack(alignment: .topLeading) {
            ticks860(w: w, span: span)
            if showLabels878 { labels860 }
            needle860(t: t, w: w, height: height, shown: shown)
        }
        .contentShape(Rectangle())
        .gesture(drag860(w: w, span: span))
        .sensoryFeedback(.selection, trigger: lastStop) { _, new in new != nil }
    }

    private func ticks860(w: CGFloat, span: Double) -> some View {
        Canvas { ctx, _ in
            for i in 0...40 {
                let x = 14 + w * CGFloat(i) / 40
                let h: CGFloat = i % 8 == 0 ? 28 : 12
                var path = Path()
                path.move(to: CGPoint(x: x, y: 44))
                path.addLine(to: CGPoint(x: x, y: 44 - h))
                ctx.stroke(path, with: .color(gold.opacity(0.5)), lineWidth: 1)
            }
            for s in stops where range.contains(s.mhz) {
                let x = 14 + w * CGFloat((s.mhz - range.lowerBound) / span)
                ctx.fill(Path(ellipseIn: CGRect(x: x - 2, y: 6, width: 4, height: 4)),
                         with: .color(gold))
            }
        }
    }

    private var labels860: some View {
        HStack {
            ForEach([88, 92, 96, 100, 104, 108], id: \.self) { n in
                Text("\(n)")
                if n != 108 { Spacer() }
            }
        }
        .font(.system(size: 11).monospacedDigit())   // 原 caption2，字号锁定改固定
        .foregroundStyle(gold.opacity(0.7))
        .padding(.horizontal, 14)
        .offset(y: 50)
    }

    private func needle860(t: Double, w: CGFloat, height: CGFloat, shown: Double) -> some View {
        Capsule()
            .fill(needle)
            .frame(width: 2, height: height - 16)
            .shadow(color: needle, radius: 5)
            .offset(x: 14 + w * CGFloat(t) - 1, y: 8)
            .animation(.smooth(duration: 0.2), value: shown)
    }

    /// 938 手势打断自恢复：针回当前台、清拖动态、父页清预览
    private func recover938() {
        lastStop = nil
        withAnimation(.smooth) { dragMHz = nil }
        onCancel938()
    }

    private func drag860(w: CGFloat, span: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard interactive878, !stops.isEmpty else { return }
                let f = min(max((g.location.x - 14) / w, 0), 1)
                let m = range.lowerBound + Double(f) * span
                dragMHz = m
                // 938 同频率并列：优先当前台、其次列表位置最近，不误切同频邻台；
                // 每次移动都报预览（父页预览看门狗据此续命，静止久了才自恢复）
                var best: (index: Int, mhz: Double)?
                var bestDist: Double = .greatestFiniteMagnitude
                var bestGap: Int = Int.max
                for stop in stops where range.contains(stop.mhz) {
                    let dist: Double = abs(stop.mhz - m)
                    let gap: Int = abs(stop.index - preferredIndex938)
                    if dist < bestDist - 0.001 || (abs(dist - bestDist) <= 0.001 && gap < bestGap) {
                        best = stop; bestDist = dist; bestGap = gap
                    }
                }
                if let near = best {
                    lastStop = near.index
                    onScrub(near.index)
                }
            }
            .onEnded { _ in
                ended938 = true
                if let i = lastStop { onCommit(i) }
                lastStop = nil
                withAnimation(.smooth) { dragMHz = nil }
            }
            .updating($gestureActive938) { _, state, _ in state = true }
    }

    private func adjust860(_ dir: AccessibilityAdjustmentDirection) {
        guard interactive878 else { return }   // 878 单台不调
        // 875 表盘无障碍调台：按 stops 顺序上下切
        let sorted = stops.sorted { $0.mhz < $1.mhz }
        guard let cur = sorted.min(by: { abs($0.mhz - mhz) < abs($1.mhz - mhz) }),
              let i = sorted.firstIndex(where: { $0.index == cur.index }) else { return }
        switch dir {
        case .increment: if i + 1 < sorted.count { onCommit(sorted[i + 1].index) }
        case .decrement: if i > 0 { onCommit(sorted[i - 1].index) }
        @unknown default: break
        }
    }
}

// MARK: - 无玻璃图标按钮

private struct PlainIcon860: View {
    let name: String
    var size: CGFloat
    var tint: Color = .white
    var label860: String = ""
    let action: () -> Void

    init(_ name: String, size: CGFloat, tint: Color = .white, label860: String = "",
         action: @escaping () -> Void) {
        self.name = name; self.size = size; self.tint = tint
        self.label860 = label860; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: max(44, size + 16), height: max(44, size + 16))
                .contentShape(Rectangle())
        }
        .buttonStyle(FadePress860())
        .accessibilityLabel(label860.isEmpty ? name : label860)
    }
}

private struct FadePress860: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.45 : 1)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: - 878 无台标复古收音机占位（SwiftUI 绘制，明示占位不冒充台标）

private struct VintageRadioPlaceholder878: View {
    var accent: Color
    private let gold = Color(red: 0.91, green: 0.72, blue: 0.39)
    private let cream = Color(red: 0.96, green: 0.90, blue: 0.78)
    private let woodDark = Color(red: 0.23, green: 0.13, blue: 0.07)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let bw = min(w * 0.78, h * 1.15)          // 机身宽
            let bh = bw * 0.62                         // 机身高
            ZStack {
                LinearGradient(colors: [accent.opacity(0.85), woodDark],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                radio878(bw: bw, bh: bh)
                    .offset(y: bh * 0.10)
            }
            .frame(width: w, height: h)
        }
    }

    private func radio878(bw: CGFloat, bh: CGFloat) -> some View {
        ZStack {
            antenna878(bw: bw, bh: bh)
            body878(bw: bw, bh: bh)
        }
        .frame(width: bw, height: bh * 1.55)
    }

    private func antenna878(bw: CGFloat, bh: CGFloat) -> some View {
        ZStack {
            Capsule().fill(cream.opacity(0.75))
                .frame(width: 3, height: bh * 0.95)
                .rotationEffect(.degrees(38))
                .offset(x: bw * 0.30, y: -bh * 0.62)
            Circle().fill(gold).frame(width: 10, height: 10)
                .offset(x: bw * 0.30 + bh * 0.29, y: -bh * 0.99)
            Circle().fill(gold).frame(width: 14, height: 14)
                .offset(x: bw * 0.30, y: -bh * 0.28)
        }
    }

    private func body878(bw: CGFloat, bh: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: bh * 0.14)
                .fill(LinearGradient(colors: [Color(red: 0.45, green: 0.27, blue: 0.14),
                                              Color(red: 0.28, green: 0.16, blue: 0.08)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: bh * 0.14)
                    .strokeBorder(gold.opacity(0.45), lineWidth: 1.5))
                .shadow(color: .black.opacity(0.55), radius: 18, y: 12)
            HStack(spacing: bw * 0.05) {
                speaker878(d: bh * 0.66)
                VStack(spacing: bh * 0.10) {
                    dialWindow878(w: bw * 0.42, h: bh * 0.30)
                    HStack(spacing: bw * 0.08) {
                        knob878(d: bh * 0.24)
                        knob878(d: bh * 0.24)
                    }
                }
            }
            .padding(.horizontal, bw * 0.07)
        }
        .frame(width: bw, height: bh)
        .offset(y: bh * 0.26)
    }

    private func speaker878(d: CGFloat) -> some View {
        ZStack {
            Circle().fill(woodDark.opacity(0.85))
            Circle().strokeBorder(gold.opacity(0.6), lineWidth: 2)
            ForEach(0..<4, id: \.self) { r in
                Circle().strokeBorder(cream.opacity(0.28), lineWidth: 1.5)
                    .padding(d * (0.10 + 0.11 * CGFloat(r)))
            }
            Circle().fill(gold.opacity(0.85)).frame(width: d * 0.14, height: d * 0.14)
        }
        .frame(width: d, height: d)
    }

    private func dialWindow878(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(cream)
            HStack(spacing: 0) {
                ForEach(0..<9, id: \.self) { i in
                    Capsule().fill(woodDark.opacity(0.65))
                        .frame(width: 1.5, height: i % 4 == 0 ? h * 0.42 : h * 0.26)
                    if i != 8 { Spacer() }
                }
            }
            .padding(.horizontal, 10)
            Capsule().fill(Color(red: 1, green: 0.35, blue: 0.24))
                .frame(width: 2, height: h * 0.72)
                .offset(x: w * 0.12)
        }
        .frame(width: w, height: h)
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(gold.opacity(0.7), lineWidth: 1.5))
    }

    private func knob878(d: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [Color(red: 0.95, green: 0.87, blue: 0.71),
                                          Color(red: 0.62, green: 0.45, blue: 0.24)],
                                 center: UnitPoint(x: 0.35, y: 0.3),
                                 startRadius: 0, endRadius: d * 0.55))
            .overlay(Capsule().fill(woodDark).frame(width: 2.5, height: d * 0.30)
                .offset(y: -d * 0.22))
            .shadow(color: .black.opacity(0.5), radius: 4, y: 3)
            .frame(width: d, height: d)
    }
}

// MARK: - AirPlay

/// 938 AirPlay 状态区分：监听系统音频路由，连上 AirPlay 设备报设备名
/// （金色+名字），蓝牙/扬声器不冒充 AirPlay；路由变化实时跟随
private struct AirPlayRoute860: UIViewRepresentable {
    @Binding var name938: String?

    func makeCoordinator() -> Coordinator938 { Coordinator938(binding: $name938) }

    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = UIColor.white.withAlphaComponent(0.8)
        v.activeTintColor = UIColor(red: 0.91, green: 0.72, blue: 0.39, alpha: 1)
        v.prioritizesVideoDevices = false   // 938 电台纯音频，不优先视频设备
        context.coordinator.update938()
        return v
    }

    func updateUIView(_ v: AVRoutePickerView, context: Context) {
        context.coordinator.binding938 = $name938
        context.coordinator.update938()
    }

    final class Coordinator938 {
        var binding938: Binding<String?>
        private var token938: NSObjectProtocol?

        init(binding: Binding<String?>) {
            binding938 = binding
            token938 = NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in self?.update938() }
        }

        deinit {
            if let token938 { NotificationCenter.default.removeObserver(token938) }
        }

        func update938() {
            let port938: AVAudioSessionPortDescription? = AVAudioSession.sharedInstance()
                .currentRoute.outputs.first { $0.portType == .airPlay }
            let name: String? = port938.map { $0.portName.isEmpty ? "AirPlay" : $0.portName }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.binding938.wrappedValue != name else { return }
                self.binding938.wrappedValue = name
            }
        }
    }
}
