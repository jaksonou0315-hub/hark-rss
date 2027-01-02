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

// 1085 电台播放页 B 版（极简：方台标 + 声波，用户 1083 包整段替换，符号随批 1085）
// 尺寸全部写死：只按宽度分三档，档内控件/台标/间距都是常量，整组在可用
// 高度里上下居中；放不下（手机横屏等矮屏）整页滚动，不缩任何东西。
//   手机     宽 < 600                台标 300 · 播放键 72 · 台名 28 · 声波 300×40
//   iPad 竖  宽 ≥ 600 且 宽 < 高     台标 480 · 播放键 84 · 台名 36 · 声波 480×48 · LIVE 在顶栏正中
//   iPad 横  宽 ≥ 600 且 宽 ≥ 高     台标 520（宽 < 1100 用 440）· 右栏固定宽 420 · 两栏间距 72 · LIVE 在顶栏正中
// 原黄铜旋钮/频率表盘（BrassTuningKnob860/RadioFrequencyDial860）不再用，
// 随本批删除，RotaryKnob860.swift 同删；选台改底行列表钮弹列表。

enum RadioB1085 {
    struct Metrics {
        let logo: CGFloat
        let play: CGFloat
        let skip: CGFloat        // 上 / 下一台图标
        let icon: CGFloat        // 底行图标
        let title: CGFloat
        let meta: CGFloat
        let waveW: CGFloat
        let waveH: CGFloat
        let gapTopLogo: CGFloat
        let gapLogoText: CGFloat
        let gapTextWave: CGFloat
        let gapWaveCtrl: CGFloat
        let gapCtrlRow: CGFloat
        let gapRowVol: CGFloat
        let skipSpacing: CGFloat // 播放键到上 / 下一台的中心距
    }
    static let phone = Metrics(logo: 300, play: 72, skip: 28, icon: 20, title: 28, meta: 14,
                               waveW: 300, waveH: 40,
                               gapTopLogo: 24, gapLogoText: 28, gapTextWave: 28,
                               gapWaveCtrl: 28, gapCtrlRow: 28, gapRowVol: 0, skipSpacing: 100)
    static let padPortrait = Metrics(logo: 480, play: 84, skip: 32, icon: 22, title: 36, meta: 16,
                                     waveW: 480, waveH: 48,
                                     gapTopLogo: 40, gapLogoText: 48, gapTextWave: 44,
                                     gapWaveCtrl: 48, gapCtrlRow: 40, gapRowVol: 40, skipSpacing: 130)
    static func padLandscape(wide: Bool) -> Metrics {
        Metrics(logo: wide ? 520 : 440, play: 84, skip: 32, icon: 22, title: 36, meta: 16,
                waveW: 420, waveH: 48,
                gapTopLogo: 0, gapLogoText: 0, gapTextWave: 44,
                gapWaveCtrl: 48, gapCtrlRow: 40, gapRowVol: 40, skipSpacing: 130)
    }
    static let sidePadPhone: CGFloat = 24
    static let sidePadPad: CGFloat = 60
    static let topBarH: CGFloat = 44
    static let landGap: CGFloat = 72
    static let landRightW: CGFloat = 420
    static let logoCorner: CGFloat = 24
}

struct RadioNowPlayingView: View {
    let stations: [RadioPlayerStation]
    @Binding var currentIndex: Int
    var listLabel860: String = "收藏"
    var listenedText860: (Date) -> String
    @Binding var isPlaying: Bool
    var isLoading860: Bool = false
    var errorText933: String? = nil
    var reconnect933: Int = 0
    var onRetry933: () -> Void = {}
    var isLiveStation938: Bool = true
    var isStalled938: Bool = false
    var sleepEnd938: Date? = nil
    var sleepFreeze938: Date? = nil
    var sleepChapterEnd938: Bool = false
    var onPreview938: (RadioPlayerStation?) -> Void = { _ in }   // 1085 无旋钮/表盘，不再预览；保留参数
    var isFavorite860: (RadioPlayerStation) -> Bool = { _ in false }
    var onToggleFavorite860: (RadioPlayerStation) -> Void = { _ in }
    var onTune: (RadioPlayerStation) -> Void
    var onSleepTimer: () -> Void = {}
    var onShare: (RadioPlayerStation) -> Void = { _ in }
    var onMore: (RadioPlayerStation) -> Void = { _ in }
    var onDismissDrag860: () -> Void = {}

    @State private var airplayName938: String?
    @State private var showList1085 = false
    @Environment(\.dismiss) private var dismiss

    private let gold = Color(red: 0.91, green: 0.72, blue: 0.39)
    private let liveRed = Color(red: 0.90, green: 0.24, blue: 0.26)

    private var shownIndex: Int { min(max(currentIndex, 0), max(stations.count - 1, 0)) }
    private var shown: RadioPlayerStation? { stations.isEmpty ? nil : stations[shownIndex] }

    /// 真出声才算 LIVE（938 口径不变）
    private var reallyLive: Bool {
        isPlaying && !isLoading860 && !isStalled938 && reconnect933 == 0
            && errorText933 == nil && isLiveStation938
    }

    // MARK: body

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                background860(size)
                if size.width >= 600 && size.width >= size.height {
                    padLandscape(size)
                } else if size.width >= 600 {
                    padPortrait(size)
                } else {
                    phone(size)
                }
            }
        }
        .background(Color(red: 0.08, green: 0.05, blue: 0.03))
        .toolbar(.hidden, for: .navigationBar)
        .dynamicTypeSize(.large)   // 字号锁定
        .onChange(of: stations.count) { _, n in
            if currentIndex >= n { currentIndex = max(n - 1, 0) }
        }
        .sheet(isPresented: $showList1085) { stationList1085 }
    }

    // MARK: 三档布局（尺寸全是常量，整组上下居中，放不下就滚）

    private func phone(_ size: CGSize) -> some View {
        let m = RadioB1085.phone
        return VStack(spacing: 0) {
            topBar(liveInBar: false)
                .padding(.horizontal, RadioB1085.sidePadPhone)
            centered(size: size, reserved: RadioB1085.topBarH) {
                VStack(spacing: 0) {
                    if let s = shown {
                        artwork(s, side: m.logo).padding(.top, m.gapTopLogo)
                        livePill.padding(.top, m.gapLogoText)
                        textBlock(s, m: m).padding(.top, 12)
                        wave(m).padding(.top, m.gapTextWave)
                    }
                    controls(m).padding(.top, m.gapWaveCtrl)
                    bottomRow(m, width: m.logo + 24).padding(.top, m.gapCtrlRow)
                }
                .frame(width: m.logo + 24)   // 底行比台标各宽出 12，图标不贴边
            }
        }
    }

    private func padPortrait(_ size: CGSize) -> some View {
        let m = RadioB1085.padPortrait
        return VStack(spacing: 0) {
            topBar(liveInBar: true)
                .padding(.horizontal, RadioB1085.sidePadPad)
            centered(size: size, reserved: RadioB1085.topBarH) {
                VStack(spacing: 0) {
                    if let s = shown {
                        artwork(s, side: m.logo).padding(.top, m.gapTopLogo)
                        textBlock(s, m: m).padding(.top, m.gapLogoText)
                        wave(m).padding(.top, m.gapTextWave)
                    }
                    controls(m).padding(.top, m.gapWaveCtrl)
                    bottomRow(m, width: m.logo).padding(.top, m.gapCtrlRow)
                    volumeRow.frame(width: m.logo).padding(.top, m.gapRowVol)
                }
                .frame(width: m.logo)
            }
        }
    }

    private func padLandscape(_ size: CGSize) -> some View {
        let m = RadioB1085.padLandscape(wide: size.width >= 1100)
        let groupW = m.logo + RadioB1085.landGap + RadioB1085.landRightW
        return VStack(spacing: 0) {
            topBar(liveInBar: true)
                .padding(.horizontal, RadioB1085.sidePadPad)
            centered(size: size, reserved: RadioB1085.topBarH) {
                HStack(alignment: .center, spacing: RadioB1085.landGap) {
                    if let s = shown { artwork(s, side: m.logo) }
                    VStack(spacing: 0) {       // 右栏：整组以台标中线上下居中（HStack .center）
                        if let s = shown {
                            textBlock(s, m: m)
                            wave(m).padding(.top, m.gapTextWave)
                        }
                        controls(m).padding(.top, m.gapWaveCtrl)
                        bottomRow(m, width: RadioB1085.landRightW).padding(.top, m.gapCtrlRow)
                        volumeRow.padding(.top, m.gapRowVol)
                    }
                    .frame(width: RadioB1085.landRightW)
                }
                .frame(width: groupW)
            }
        }
    }

    /// 固定尺寸内容在剩余高度里居中；不够高就整页滚动（不缩放）
    @ViewBuilder
    private func centered<C: View>(size: CGSize, reserved: CGFloat,
                                   @ViewBuilder _ content: () -> C) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            content()
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity)
                .frame(minHeight: max(0, size.height - reserved))   // 够高时 minHeight 撑满 → 居中
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: 背景（852 口径不变）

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

    // MARK: 顶栏：收起 ·（iPad：LIVE 正中）· 隔空播放 · 更多

    private func topBar(liveInBar: Bool) -> some View {
        ZStack {
            if liveInBar { livePill }
            HStack(spacing: 0) {
                PlainIcon860("chevron.down", size: 20, label860: "收起播放页") { dismiss() }
                    .padding(.leading, -12)
                Spacer()
                AirPlayRoute860(name938: $airplayName938)
                    .frame(width: 44, height: 44)
                    .accessibilityLabel(airplayName938.map { "隔空播放，已连接 \($0)" } ?? "隔空播放，未连接")
                if let s = shown {
                    PlainIcon860("ellipsis", size: 20, label860: "更多") { onMore(s) }
                        .padding(.trailing, -12)
                }
            }
        }
        .frame(height: RadioB1085.topBarH)
        .foregroundStyle(.white)
    }

    // MARK: 台标（方形，固定边长）

    @ViewBuilder
    private func artwork(_ s: RadioPlayerStation, side: CGFloat) -> some View {
        Group {
            if let art = s.artwork {
                art.resizable().scaledToFill()
            } else if s.hasLogo938 && !s.artFailed938 {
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
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: RadioB1085.logoCorner))
        .shadow(color: .black.opacity(0.55), radius: 25, y: 18)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            if v.translation.height > 90 { onDismissDrag860() }
        })
        .animation(.smooth, value: s.id)
    }

    // MARK: LIVE 胶囊：真出声红色 LIVE，其余灰底写状态（938 口径）

    private var livePill: some View {
        let text: String = {
            if errorText933 != nil { return "播放失败" }
            if reconnect933 > 0 { return "重连中（第 \(reconnect933) 次）" }
            if !isLiveStation938 { return "待播放" }
            if isPlaying && isStalled938 { return "缓冲中" }
            if isPlaying && isLoading860 { return "连接中" }
            return isPlaying ? "LIVE" : "已暂停"
        }()
        return HStack(spacing: 5) {
            Circle().fill(Color.white.opacity(reallyLive ? 1 : 0.6)).frame(width: 6, height: 6)
            Text(text).font(.system(size: 11, weight: .heavy)).tracking(reallyLive ? 0.8 : 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(reallyLive ? liveRed : Color.white.opacity(0.18), in: Capsule())
        .fixedSize()
        .animation(.easeOut(duration: 0.2), value: text)
    }

    // MARK: 台名 + 一行信息（出错时改错误 + 重试）

    private func textBlock(_ s: RadioPlayerStation, m: RadioB1085.Metrics) -> some View {
        VStack(spacing: 6) {
            Text(s.name)
                .font(.system(size: m.title, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.opacity)
            if let e = errorText933 {
                Button(action: onRetry933) {
                    Text("\(e) · 点按重试").lineLimit(1)
                }
                .buttonStyle(.plain)
                .font(.system(size: m.meta, weight: .semibold))
                .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.5))
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(metaLine(s, now: ctx.date))
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                .font(.system(size: m.meta))
                .foregroundStyle(.white.opacity(0.7))
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .foregroundStyle(.white)
    }

    private func metaLine(_ s: RadioPlayerStation, now: Date) -> String {
        var parts: [String] = []
        if let f = s.frequencyText { parts.append(f) }
        if let r = s.region, !r.isEmpty { parts.append(r) }
        parts.append("\(listLabel860) \(shownIndex + 1)/\(stations.count)")
        if isLiveStation938 { parts.append("已收听 \(listenedText860(now))") }
        return parts.joined(separator: " · ")
    }

    // MARK: 声波（装饰：直播流读不到真实音量；只在真出声时动，其余静止变暗）

    private func wave(_ m: RadioB1085.Metrics) -> some View {
        RadioWave1085(active: reallyLive, width: m.waveW, height: m.waveH)
            .frame(width: m.waveW, height: m.waveH)
            .accessibilityHidden(true)
    }

    // MARK: 播放控件（固定尺寸）

    private func controls(_ m: RadioB1085.Metrics) -> some View {
        HStack(spacing: m.skipSpacing - m.play / 2 - 22) {
            skipButton("backward.fill", label: "上一台", m: m) { step(-1) }
            Button {
                isPlaying.toggle()
            } label: {
                Group {
                    if isLoading860 && isPlaying {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: m.play * 0.36, weight: .bold))
                            .foregroundStyle(.black)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: m.play, height: m.play)
                .background(.white, in: Circle())
            }
            .buttonStyle(FadePress860())
            .disabled(stations.isEmpty)
            .opacity(stations.isEmpty ? 0.3 : 1)
            .accessibilityLabel(isPlaying ? (isLoading860 ? "暂停连接" : "暂停") : "播放")
            skipButton("forward.fill", label: "下一台", m: m) { step(1) }
        }
        .frame(height: m.play)
    }

    private func skipButton(_ icon: String, label: String, m: RadioB1085.Metrics,
                            _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: m.skip, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(FadePress860())
        .disabled(stations.count <= 1)
        .opacity(stations.count <= 1 ? 0.3 : 1)
        .accessibilityLabel(label)
    }

    // MARK: 底行：收藏 · 定时 · 选台 · 分享（四等分，固定宽）

    private func bottomRow(_ m: RadioB1085.Metrics, width: CGFloat) -> some View {
        HStack(spacing: 0) {
            if let s = shown {
                let fav: Bool = isFavorite860(s)
                PlainIcon860(fav ? "heart.fill" : "heart", size: m.icon,
                             tint: fav ? Color(red: 1, green: 0.35, blue: 0.37) : .white.opacity(0.8),
                             label860: fav ? "取消收藏" : "收藏") { onToggleFavorite860(s) }
                    .sensoryFeedback(.impact(weight: .light), trigger: fav)
                    .frame(maxWidth: .infinity)
            }
            sleepControl938(m).frame(maxWidth: .infinity)
            PlainIcon860("list.bullet", size: m.icon, tint: .white.opacity(0.8), label860: "选台") {
                showList1085 = true
            }
            .disabled(stations.count <= 1)
            .opacity(stations.count <= 1 ? 0.3 : 1)
            .frame(maxWidth: .infinity)
            if let s = shown {
                PlainIcon860("square.and.arrow.up", size: m.icon, tint: .white.opacity(0.8), label860: "分享") {
                    onShare(s)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(width: width, height: 44)
    }

    private var volumeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill").font(.system(size: 13))
            SystemVolumeSlider(tint: .white).frame(height: 26)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 13))
        }
        .foregroundStyle(.white.opacity(0.75))
        .frame(height: 26)
    }

    /// 938 睡眠定时（逻辑不变，图标尺寸跟档位）
    private func sleepControl938(_ m: RadioB1085.Metrics) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let remain: TimeInterval? = sleepEnd938.map { max(0, $0.timeIntervalSince(sleepFreeze938 ?? ctx.date)) }
            let active: Bool = remain != nil || sleepChapterEnd938
            Button(action: onSleepTimer) {
                HStack(spacing: 4) {
                    Image(systemName: active ? "moon.fill" : "timer")
                        .font(.system(size: m.icon, weight: .semibold))
                        .foregroundStyle(active ? gold : Color.white.opacity(0.8))
                    if let remain {
                        Text(Self.clock938(remain)).font(.system(size: 13, weight: .semibold))
                            .monospacedDigit().foregroundStyle(gold)
                    } else if sleepChapterEnd938 {
                        Text("播完停").font(.system(size: 13, weight: .semibold)).foregroundStyle(gold)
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
        let h: Int = sec / 3600, m: Int = (sec % 3600) / 60, ss: Int = sec % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, ss) : String(format: "%02d:%02d", m, ss)
    }

    // MARK: 选台列表（替代原旋钮 / 表盘）

    private var stationList1085: some View {
        NavigationStack {
            List(Array(stations.enumerated()), id: \.element.id) { i, s in
                Button { commit(i); showList1085 = false } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).font(.system(size: 16, weight: i == currentIndex ? .semibold : .regular))
                            if let f = s.frequencyText ?? s.region {
                                Text(f).font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if i == currentIndex {
                            Image(systemName: "waveform").foregroundStyle(gold)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .navigationTitle(listLabel860)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: 逻辑

    private func step(_ d: Int) {
        guard stations.count > 1 else { return }
        commit((shownIndex + d + stations.count) % stations.count)
    }

    private func commit(_ i: Int) {
        guard stations.indices.contains(i), stations.count > 1, i != currentIndex else { return }
        currentIndex = i
        onTune(stations[i])
    }
}

// MARK: - 1085 装饰声波（固定条数，随机种子固定；只在 active 时动）

struct RadioWave1085: View {
    var active: Bool
    var width: CGFloat
    var height: CGFloat
    private var count: Int { Int(width / 7) }   // 条宽 4 + 间距 3，固定

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !active)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            Canvas { g, size in
                let n = count
                let step = size.width / CGFloat(n)
                for i in 0..<n {
                    let base = 0.35 + 0.35 * abs(sin(Double(i) * 0.55))
                    let wob = active ? 0.3 * sin(t * 6 + Double(i) * 0.7) * cos(t * 2.3 + Double(i)) : 0
                    let h = max(4, size.height * CGFloat(min(1, max(0.12, base + wob))))
                    let r = CGRect(x: CGFloat(i) * step + 1, y: (size.height - h) / 2,
                                   width: step - 3, height: h)
                    g.fill(Path(roundedRect: r, cornerRadius: 2),
                           with: .color(.white.opacity(active ? 0.85 : 0.35)))
                }
            }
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
