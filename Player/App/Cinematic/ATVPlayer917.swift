import SwiftUI
import UIKit
import AVKit

// MARK: - 972 Apple TV 风格播放页（用户新 ATV 代码整换，数值照代码，桥接真实引擎）
// 替换 900 控制层 + 908 字幕/弹幕旧面板 + 903 倍速面板 + 899 选集浮层：
// 控件层（左上关闭+徽标胶囊、右上 AirPlay/更多、中央玻璃圆钮三钮、左下集数+片名、
// 右下六圆钮、进度条+双侧时间、选集/下一集胶囊）+ 五个玻璃弹出菜单（弹幕/倍速/
// 字幕/AI字幕/音频，锚定按钮右上弹出）+ 选集标签（简介/选集/章节）+ 片尾下一集卡。
// 桥接真实数据：轨道/弹幕源（904 事务选源）/AI 四模式（905 映射）/字幕延迟（888）/
// 选集季集（899 数据、904 进度现读）；无真实功能的包内行（对白增强/降低响亮/
// 提前生成整集/AI 同步/双语顺序）诚实不放，不假装。字号包值锁定。
// 音乐/MV 锁定页与直播播放器不动；1016 三点更多面板整删，内容全迁顶栏/侧边圆钮。

// MARK: - 尺寸规格（972 包 PM 固定值）

struct PM917 {
    // 972 包 PM 固定尺寸：不随设备/内核/比例/动态字体变化
    // 1007 用户明确只改手机（预览同意）：手机右下六圆钮与五菜单缩小一档，
    // iPad 全原值不动——偏离 972 全设备固定 PM，用户要求，字号仍固定锁定
    var phone1007 = false
    var head: CGFloat   { 13 }
    var row: CGFloat    { 15 }
    var title: CGFloat  { 24 }
    var menuW: CGFloat  { phone1007 ? 216 : 240 }
    var rowH: CGFloat   { phone1007 ? 36 : 40 }
    var headH: CGFloat  { phone1007 ? 27 : 30 }
    var checkX: CGFloat { phone1007 ? 14 : 16 }
    var textX: CGFloat  { phone1007 ? 36 : 40 }
    var padR: CGFloat   { phone1007 ? 14 : 16 }
    var radius: CGFloat { phone1007 ? 20 : 22 }
    // 1016 圆钮统一口径（用户「统一一下图标大小，不要太大」）：全播放页圆钮
    // 手机直径36/图标15、iPad直径44/图标18（右上排/左上关闭/左中锁/右中转屏/
    // 右下五钮全同档）；中央播放64/快进快退52 主控大一档不变。
    // 统一前：顶栏横屏/iPad 44/18、手机竖屏36/15（窄<420 32/13），右下/左中/右中
    // 已是手机36/15、iPad44/18——即手机横屏顶栏比其他圆钮大一档，本批拉齐。
    var round: CGFloat  { phone1007 ? 36 : 44 }
    var icon: CGFloat   { phone1007 ? 15 : 18 }
    var iconBox: CGFloat { phone1007 ? 19 : 22 }
    // 1007 手机档：菜单行字/表头（只菜单内用，不动徽标/时间/选集胶囊的 head/row）
    var menuRow1007: CGFloat  { phone1007 ? 13 : 15 }
    var menuHead1007: CGFloat { phone1007 ? 12 : 13 }
    // 1017 M11 圆钮口径只留 round/icon/iconBox 一套（原 btn*1007 与之等值重复，已删）
    var playD: CGFloat  { 64 }
    var playIcon: CGFloat { 30 }
    var skipD: CGFloat  { 52 }
    var skipIcon: CGFloat { 22 }
    var margin: CGFloat { 28 }
    var stack: CGFloat  { 14 }
    var timeGap: CGFloat { 10 }
    // 1008 选集卡：手机保持 972 的 150，iPad 放大一档 180 填横屏宽度
    //（用户要求选集底部显示，偏离 972 全设备 card150 系用户要求）
    var cardW: CGFloat  { phone1007 ? 150 : 180 }
    var cardH: CGFloat  { cardW * 9 / 16 }
    // 1008 选集卡排定高：缩略图 + 间距6 + 集名行16（+ 间距6 + 时长行16）。
    // 原横滑 ScrollView 无固定高、纵向贪婪撑满底块，把标题/进度顶到上部、
    // 卡排下方整片留空（手机横屏截图实证下半屏全空）；定高后底块按内容高
    // 锚在屏幕底部，卡排底边贴安全区上方。
    func epRowH1008(hasDuration: Bool) -> CGFloat {
        cardH + 6 + 17 + (hasDuration ? 6 + 17 : 0)
    }
}

private struct PM917Key: EnvironmentKey { static let defaultValue = PM917() }
extension EnvironmentValues {
    var pm917: PM917 {
        get { self[PM917Key.self] }
        set { self[PM917Key.self] = newValue }
    }
}

// MARK: - 玻璃材质（包 Glass：iOS 26 Liquid Glass，旧系统 ultraThinMaterial+描边）

struct ATVGlass917<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color = .clear
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else {
            content.background(shape.fill(tint)).background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.18), lineWidth: 0.5))
        }
    }
}
extension View {
    func atvGlass917<S: Shape>(_ s: S, tint: Color = .clear) -> some View {
        modifier(ATVGlass917(shape: s, tint: tint))
    }
}

/// 系统投屏按钮（原 900 控制层 AirPlayButton814 迁入，顶栏保留）
struct AirPlayButton917: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = .white
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - 控件层

struct ATVControls917: View {
    @ObservedObject var vm: CPPlayerViewModel
    let backStep: Int
    let fwdStep: Int
    // 983 缓冲中点暂停的意图闩（CPPlayerScreen 持有）：闩住时中央钮显
    // 播放图标不再转圈，点按走 onToggle983 真暂停/恢复，不走 vm.togglePlayback
    //（缓冲时引擎 isPlaying=false，toggle 只会再发 play，暂停意图丢失）
    var bufferPause983 = false
    var onToggle983: () -> Void = {}
    let onClose: () -> Void

    @State private var scrubbing = false
    @AppStorage("ctl.btnSub") private var btnSub917 = true
    @AppStorage("ctl.btnAudio") private var btnAudio917 = true
    @AppStorage("ctl.btnSpeed") private var btnSpeed917 = true
    @AppStorage("ctl.seekButtons") private var seekButtons917 = true
    @AppStorage("ctl.shotButton") private var shotButton1012 = true   // 1012 截图钮移右上顶栏，操控设置关掉不显（原面板截图格口径）

    // 1007 手机横竖屏都缩（用户说「手机的」），iPad 含分屏窄窗原 PM 值
    private var m: PM917 { PM917(phone1007: !Device.isPad) }

    private var episodeLine: String {
        if vm.isSeries, let e = vm.currentEpisode {
            return "S\(e.seasonNumber899), E\(e.number) · 第 \(e.number) 集"
        }
        return vm.backend.engineName
    }

    // 1017 M1 徽标带优先级：分辨率最优先保留，窄宽依次藏音频→HDR/杜比视界
    // （极窄连分辨率也藏，保顶栏绝不超宽）。kind: 0分辨率 1范围 2音频
    private var badges917: [(kind: Int, text: String)] {
        var b: [(kind: Int, text: String)] = []
        if !vm.resolutionLabel.isEmpty { b.append((0, vm.resolutionLabel)) }
        if let r = vm.rangeLabel { b.append((1, r)) }
        if let a = vm.audioBadgeLabel { b.append((2, a)) }
        return b
    }
    /// 1017 M1 徽标估宽（13pt semibold：ASCII≈8、CJK≈13、空格≈4 + 左右 padding），
    /// 宁可估宽早藏，不让 HStack 把钮挤出屏/徽标截断
    private func badgeWidth1017(_ text: String, pad: CGFloat) -> CGFloat {
        text.reduce(pad * 2) { acc, ch in
            acc + (ch == " " ? CGFloat(4) : (ch.isASCII ? CGFloat(8) : CGFloat(13)))
        }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [.clear, .black.opacity(vm.showEpisodes917 ? 0.8 : 0.55)],
                               startPoint: vm.showEpisodes917 ? .top : .center, endPoint: .bottom)
                    .allowsHitTesting(false)

                // 点空白处关闭菜单 / 选集
                if vm.atvMenu917 != nil || vm.showEpisodes917 {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            // 1008 与选集开合统一 spring，不多套动画打架
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) {
                                vm.atvMenu917 = nil; vm.showEpisodes917 = false
                            }
                            vm.scheduleAutoHide()
                        }
                }

                VStack(spacing: 0) {
                    topBar(size1012: geo.size)
                    Spacer(minLength: 0)
                    bottomBlock(portrait: geo.size.height > geo.size.width, width983: geo.size.width)
                }
                // 1008 明确撑满全高：顶栏贴顶、底块（含选集面板）锚屏幕底部，
                // 不靠 ZStack 推算（选集展开时底块曾被横滑区撑高顶到上部）
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, m.margin)
                .padding(.top, 12)
                .padding(.bottom, geo.safeAreaInsets.bottom > 0 ? 8 : 16)

                if vm.atvMenu917 == nil && !vm.showEpisodes917 { centerTransport(width1017: geo.size.width) }
            }
            .overlayPreferenceValue(ATVAnchorKey917.self) { anchors in
                popover(anchors: anchors, geo: geo)
            }
        }
        .foregroundStyle(.white)
        .environment(\.pm917, m)
        .dynamicTypeSize(.large)   // 字号包值锁定，不跟系统文字大小
        .environment(\.layoutDirection, .leftToRight)
        .animation(.snappy(duration: 0.25), value: vm.atvMenu917)
        // 1008 选集从底部滑入/滑出统一 spring（约0.38s）：面板 move+opacity、
        // 标题/进度上移、背景压暗渐入（0.55→0.8）共用这一套，不生硬不打架
        .animation(.spring(response: 0.38, dampingFraction: 0.9), value: vm.showEpisodes917)
    }

    // 左上 X + 徽标胶囊；右上一排（1012 截图/画面设置/定时关闭/画中画移来，
    // 1016 跳过片头片尾同迁右上、三点删，顺序截图→画面设置→跳过片头片尾→
    // 定时关闭→画中画→AirPlay；AirPlay 仅原生内核出现、截图操控设置可关，
    // 缺席时排布收紧不留空）。
    // 1017 M1 直径/间距按可用宽度定（不再只手机竖屏<420 缩，iPad 分屏窄窗
    // 同样缩）：可用宽 = 屏宽 − 边距28×2。先试本档直径（手机36/iPad44），
    // 放不下依次藏音频徽标→HDR 徽标；仍放不下才降直径档（38→32→28）并
    // 在每档重走徽标取舍；极窄连分辨率徽标也藏。完整 HStack 验算：
    // 钮数×直径 + (钮数+徽标数)×间距（Spacer 也占一格间距）+ Spacer下限4
    // + 徽标估宽 ≤ 可用宽，才采用该组合，保证不超宽、不截断。
    // 例：手机440竖屏可用384，36/6 藏音频+HDR：7×36+8×6+4+60=364≤384；
    // 手机375可用319，36保不住分辨率徽标→降32/4：7×32+8×4+4+54=314≤319；
    // iPad分屏500可用444，44/6 藏音频+HDR：7×44+8×6+4+60=420≤444；
    // iPad极窄320可用264，32/4 徽标全藏：7×32+7×4+4=256≤264。
    // 分辨率徽标优先于直径档：先逐档试保徽标（全留/藏音频/只留分辨率），
    // 全档都保不住分辨率才全藏并取能放下的最大直径。
    private func topBar(size1012: CGSize) -> some View {
        let avail1017 = max(size1012.width - m.margin * 2, 0)
        let rightCount1017 = 4 + (shotButton1012 ? 1 : 0) + (vm.airPlayVideoAvailable851 ? 1 : 0)
        let buttonCount1017 = 1 + rightCount1017   // 左上关闭 + 右上一排
        let baseGap1017: CGFloat = size1012.width < 560 ? 6 : 10
        // 直径档从本档往下（去重保序），间距随档收
        var tiers1017: [(d: CGFloat, gap: CGFloat)] = []
        let tierCandidates1017: [(CGFloat, CGFloat)] = [(m.round, baseGap1017), (38, 6), (32, 4), (28, 3)]
        for tier in tierCandidates1017 where tier.0 <= m.round {
            if !tiers1017.contains(where: { $0.d == tier.0 }) { tiers1017.append(tier) }
        }
        // 徽标取舍顺序：全留 → 藏音频(kind2) → 再藏HDR(kind1) → 全藏
        let badgeSets1017: [[(kind: Int, text: String)]] = [
            badges917,
            badges917.filter { $0.kind < 2 },
            badges917.filter { $0.kind < 1 },
            [],
        ]
        var chosen1017 = (d: tiers1017.last?.d ?? m.round, gap: tiers1017.last?.gap ?? 3,
                          badges: [(kind: Int, text: String)]())
        // 候选顺序：逐档保徽标（全留→藏音频→只留分辨率），最后才逐档全藏
        var candidates1017: [(tier: (d: CGFloat, gap: CGFloat), badges: [(kind: Int, text: String)])] = []
        for tier in tiers1017 {
            for set in badgeSets1017.dropLast() { candidates1017.append((tier, set)) }
        }
        for tier in tiers1017 { candidates1017.append((tier, [])) }
        for candidate1017 in candidates1017 {
            let tier = candidate1017.tier
            let set = candidate1017.badges
            let badgePad1017: CGFloat = tier.d <= 32 ? 7 : 10
            let badgeW1017 = set.reduce(CGFloat(0)) { $0 + badgeWidth1017($1.text, pad: badgePad1017) }
            let total1017 = CGFloat(buttonCount1017) * tier.d
                + CGFloat(buttonCount1017 + set.count) * tier.gap + 4 + badgeW1017
            if total1017 <= avail1017 {
                chosen1017 = (tier.d, tier.gap, set)
                break
            }
        }
        let topD1012 = chosen1017.d
        let topGap1012 = chosen1017.gap
        // 1017 M10 命中宽 = 直径+间距（相邻命中区恰好平铺不重叠抢点），高补44
        let hitW1017 = topD1012 + topGap1012
        return HStack(spacing: topGap1012) {
            RoundGlassButton917(symbol: "xmark", diam1012: topD1012, hitWidth1017: hitW1017,
                                label983: "关闭", action: onClose)
            ForEach(chosen1017.badges, id: \.kind) { badge in
                Text(badge.text).font(.system(size: m.head, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, topD1012 <= 32 ? 7 : 10).frame(height: 26).atvGlass917(Capsule())
            }
            Spacer(minLength: 4)
            if shotButton1012 {
                RoundGlassButton917(symbol: "camera", diam1012: topD1012, hitWidth1017: hitW1017, label983: "截图") {
                    vm.saveScreenshot840()
                    vm.scheduleAutoHide()
                }
            }
            // 1017 M8 画面非默认（比例≠原始或填充≠适应）白底 active，同其他钮口径
            RoundGlassButton917(symbol: "rectangle.portrait", active: vm.pictureNonDefault1017,
                                diam1012: topD1012, hitWidth1017: hitW1017,
                                label983: vm.pictureNonDefault1017 ? "画面设置，当前非默认画面" : "画面设置") {
                vm.atvMenu917 = nil
                vm.togglePanel(.display)
            }
            // 1016 跳过片头片尾钮（原三点面板最后一项迁右上）：自动跳过开时
            // 白底黑图标状态可见，点开玻璃菜单锚钮下方（同1012定时菜单口径）；
            // 开菜单前先 refresh 读真实标记/开关（原打开面板时读，口径不变）
            RoundGlassButton917(symbol: "forward.end", active: vm.moreState840.autoSkip,
                                diam1012: topD1012, hitWidth1017: hitW1017,
                                label983: vm.moreState840.autoSkip
                                    ? "跳过片头片尾，自动跳过已开启" : "跳过片头片尾，自动跳过已关闭") {
                if vm.atvMenu917 == .skip1016 {
                    vm.atvMenu917 = nil
                    vm.scheduleAutoHide()
                } else {
                    vm.refreshMoreState840()
                    vm.atvMenu917 = .skip1016
                    vm.controlsVisible = true
                }
            }
            .anchorPreference(key: ATVAnchorKey917.self, value: .bounds) { [.skip1016: $0] }
            // 1012 定时钮：已设定时白底黑图标（同菜单钮 active 口径）；
            // 1017 M8 旁白读档位+剩余（分钟档报还剩约几分，播完本集明说）
            RoundGlassButton917(symbol: "timer", active: vm.moreState840.sleepTimer != .off,
                                diam1012: topD1012, hitWidth1017: hitW1017,
                                label983: vm.sleepTimerLabel1017) {
                vm.atvMenu917 = (vm.atvMenu917 == .sleep) ? nil : .sleep
                vm.controlsVisible = true
                if vm.atvMenu917 == nil { vm.scheduleAutoHide() }
            }
            .anchorPreference(key: ATVAnchorKey917.self, value: .bounds) { [.sleep: $0] }
            // 1017 M8 PiP 不可用旁白读原因（原只变暗、旁白只读「画中画」）
            RoundGlassButton917(symbol: "pip.enter", dimmed: !vm.pipAvailable851,
                                diam1012: topD1012, hitWidth1017: hitW1017,
                                label983: vm.pipUnavailableReason851.map { "画中画不可用，\($0)" } ?? "画中画") {
                vm.togglePiP840()
                vm.scheduleAutoHide()
            }
            if vm.airPlayVideoAvailable851 {
                AirPlayButton917().frame(width: topD1012, height: topD1012)
                    .atvGlass917(Circle())
                    .hitRect1017(hPad: max(0, (min(44, hitW1017) - topD1012) / 2),
                                 vPad: max(0, (44 - topD1012) / 2))
                    .accessibilityLabel("隔空播放")
            }
            // 1016 三点钮已删：更多面板内容全迁右上/左中/右中，面板整删
        }
    }

    // 中间 ±步长 + 播放（中央三钮，912 口径无上下集；操控设置关快进快退钮时只留播放）
    // 1017 M2 窄竖屏中央三钮与左右侧钮（左锁/右转屏，命中44、边距28）不重叠：
    // 两侧各预留 28+44=72，中央总宽 52+64+52+2×间距 ≤ 屏宽−144，
    // 先收间距（48→下限8），极窄（<328）再等比缩三钮直径/图标；
    // 例 375 竖屏间距=(375−312)/2=31.5，中央总宽231，左右缘距屏边72，
    // 与侧钮命中区（左24…68/右307…351）恰好相接不重叠、不抢点。
    private func centerTransport(width1017: CGFloat) -> some View {
        let avail1017 = max(width1017 - (m.margin + 44) * 2, 64)
        let spacing1017: CGFloat = seekButtons917
            ? min(48, max(8, (avail1017 - (m.skipD * 2 + m.playD)) / 2)) : 48
        let natural1017 = seekButtons917 ? m.skipD * 2 + m.playD + spacing1017 * 2 : m.playD
        let scale1017 = min(1, avail1017 / natural1017)
        return HStack(spacing: spacing1017) {
            if seekButtons917 {
                transportButton(PlayerSeekIcon913.seekIcon("gobackward", backStep),
                                size: m.skipD * scale1017, icon: m.skipIcon * scale1017, label983: "后退 \(backStep) 秒") {
                    vm.skip(Double(-backStep))
                }
            }
            // 975 缓冲时中央播放/暂停钮变转圈小点，不再另弹「正在缓冲」卡；
            // 983 缓冲中已点暂停（意图闩）显播放图标，错误时不转圈假忙
            Button { onToggle983() } label: {
                Group {
                    if vm.isLoading && !bufferPause983 && !vm.hasError {
                        ProgressView().tint(.white).scaleEffect(1.3)
                    } else {
                        Image(systemName: vm.isPlaying && !bufferPause983 ? "pause.fill" : "play.fill")
                            .font(.system(size: m.playIcon * scale1017, weight: .semibold))
                    }
                }
                .frame(width: m.playD * scale1017, height: m.playD * scale1017).atvGlass917(Circle())
            }.buttonStyle(.plain)
            .accessibilityLabel(bufferPause983 ? "播放" : (vm.isLoading && !vm.hasError ? "缓冲中，点按暂停" : (vm.isPlaying ? "暂停" : "播放")))
            if seekButtons917 {
                transportButton(PlayerSeekIcon913.seekIcon("goforward", fwdStep),
                                size: m.skipD * scale1017, icon: m.skipIcon * scale1017, label983: "快进 \(fwdStep) 秒") {
                    vm.skip(Double(fwdStep))
                }
            }
        }
        .opacity(scrubbing ? 0 : 1)
        // 983 拖进度时中央钮隐形不可点/不可被旁白读到，不留隐形钮
        .allowsHitTesting(!scrubbing)
        .accessibilityHidden(scrubbing)
    }

    private func transportButton(_ sym: String, size: CGFloat, icon: CGFloat, label983: String,
                                 _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Image(systemName: sym).font(.system(size: icon, weight: .semibold))
                .frame(width: size, height: size).atvGlass917(Circle())
        }.buttonStyle(.plain)
        .accessibilityLabel(label983)
    }

    @ViewBuilder
    private func bottomBlock(portrait: Bool, width983: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: m.stack) {
            if portrait {
                // 竖屏五圆钮放不下标题行右侧：标题在上、钮行在下左对齐，尺寸不变
                titleBlock
                if !vm.showEpisodes917 { buttonRow(width983: width983) }
            } else {
                HStack(alignment: .center) {
                    titleBlock
                    Spacer(minLength: 16)
                    if !vm.showEpisodes917 { buttonRow(width983: width983) }
                }
            }
            HStack(spacing: m.timeGap) {
                timeLabel972(vm.currentTimeText)
                ATVScrubber917(vm: vm, scrubbing: $scrubbing)
                timeLabel972("-" + CPPlayerViewModel.timeString(max(vm.duration - vm.currentTime, 0)))
            }

            if vm.showEpisodes917 {
                ATVEpisodesTab917(vm: vm)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                HStack(spacing: 10) {
                    GlassPill917(title: "选集") {
                        vm.atvMenu917 = nil
                        vm.showEpisodes917 = true
                        vm.controlsVisible = true
                    }
                    // 909 下一集常显：无下一集变暗禁用，不消失（布局不跳）；933 灰时写明原因
                    GlassPill917(title: vm.backend.hasNext ? "下一集" : "无下一集") {
                        vm.backend.playNext()
                        vm.scheduleAutoHide()
                    }
                    .disabled(!vm.backend.hasNext)
                    .opacity(vm.backend.hasNext ? 1 : 0.4)
                }
            }
        }
    }

    private func timeLabel972(_ t: String) -> some View {
        Text(t).font(.system(size: m.head, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.85)).fixedSize()
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(episodeLine).font(.system(size: m.head, weight: .medium))
                .foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            Text(vm.movieTitle).font(.system(size: m.title, weight: .bold)).lineLimit(1)
        }
    }

    private func buttonRow(width983: CGFloat) -> some View {
        // 1012 画中画移右上顶栏，右下剩五钮（弹幕/倍速/字幕/AI字幕/音频）
        // 排布收紧：手机 36×5+间距8×4=212，iPad 44×5+间距12×4=268；
        // 窄屏只收间距（下限4），宽屏仍上限。1006 菜单锚定取钮实际 bounds，
        // 五钮右缘对齐口径不变，竖屏靠左钮菜单左缘钳 margin 不超屏
        let count983 = 1 + (btnSpeed917 ? 1 : 0) + (btnSub917 ? 2 : 0) + (btnAudio917 ? 1 : 0)
        let avail983 = width983 - m.margin * 2
        let cap1007: CGFloat = m.phone1007 ? 8 : 12
        let spacing983 = count983 > 1
            ? min(cap1007, max(4, (avail983 - CGFloat(count983) * m.round) / CGFloat(count983 - 1)))
            : cap1007
        // 1017 M10 命中宽=直径+间距平铺不抢点（手机36+8=44 恰满，窄间距时
        // 宽<44 但高补44；原右下钮无 hit44 扩区）；M8 active 统一白底：
        // 弹幕开/倍速≠1/字幕已选/AI开（不只菜单开着才亮），旁白同步读状态
        let hitW1017 = m.round + spacing983
        return HStack(spacing: spacing983) {
            menuButton(.danmaku, symbol: "", text: "弹",
                       label983: vm.danmakuEnabled ? "弹幕，已开启" : "弹幕，已关闭",
                       active: vm.atvMenu917 == .danmaku || vm.danmakuEnabled, hitW1017: hitW1017)
            if btnSpeed917 {
                menuButton(.speed, symbol: "gauge.with.dots.needle.33percent",
                           label983: "倍速，当前 \(String(format: "%g", vm.playbackRate)) 倍",
                           active: vm.atvMenu917 == .speed || abs(vm.playbackRate - 1) > 0.001,
                           hitW1017: hitW1017)
            }
            if btnSub917 {
                menuButton(.subtitles, symbol: "captions.bubble",
                           label983: vm.selectedSubtitleTrackID != nil ? "字幕，已选择" : "字幕，未选择",
                           active: vm.atvMenu917 == .subtitles || vm.selectedSubtitleTrackID != nil,
                           hitW1017: hitW1017)
                menuButton(.aiSubtitles, symbol: "captions.bubble", sparkle: true,
                           label983: vm.aiMode917 == "关闭" ? "AI 字幕，已关闭" : "AI 字幕，\(vm.aiMode917)",
                           active: vm.atvMenu917 == .aiSubtitles || vm.aiMode917 != "关闭",
                           hitW1017: hitW1017)
            }
            if btnAudio917 {
                menuButton(.audio, symbol: "waveform", label983: "音频",
                           active: vm.atvMenu917 == .audio, hitW1017: hitW1017)
            }
        }
    }

    private func menuButton(_ kind: ATVMenu917, symbol: String, text: String? = nil, sparkle: Bool = false,
                            label983: String, active: Bool, hitW1017: CGFloat) -> some View {
        RoundGlassButton917(symbol: symbol, text: text, sparkle: sparkle, active: active,
                            hitWidth1017: hitW1017, label983: label983) {
            vm.atvMenu917 = (vm.atvMenu917 == kind) ? nil : kind
            vm.controlsVisible = true
            if vm.atvMenu917 == nil { vm.scheduleAutoHide() }
        }
        .anchorPreference(key: ATVAnchorKey917.self, value: .bounds) { [kind: $0] }
    }

    // 菜单定位（1006 修锚定）：右边缘对齐对应按钮，左右钳制在边距/安全区内
    //（竖屏钮行靠左，只钳右边缘菜单会裁出左屏），底边距按钮排顶边 12pt，
    // 贴着按钮往上展开；放不下就在菜单内滚动，二级页同锚框底边不跳位。
    // 原实现 frame(maxHeight:) 把框撑满可用高、玻璃菜单在框内垂直居中，
    // 五菜单全浮在画面中部离钮上百 pt（iPad 截图实证：三菜单中心同高）；
    // 改框内底对齐 + 显式定位帧，不再靠 ZStack/padding 居中推算。
    @ViewBuilder
    private func popover(anchors: [ATVMenu917: Anchor<CGRect>], geo: GeometryProxy) -> some View {
        if let kind = vm.atvMenu917, let a = anchors[kind] {
            let r = geo[a]
            let maxRight = geo.size.width - max(m.margin, geo.safeAreaInsets.trailing)
            let minRight = min(max(m.margin, geo.safeAreaInsets.leading) + m.menuW, maxRight)
            let right = min(max(r.maxX, minRight), maxRight)
            let menuGap1006: CGFloat = 12
            if kind == .sleep || kind == .skip1016 {
                // 1012 定时菜单锚顶栏定时钮下方展开（1016 跳过菜单同口径）：
                // 顶边距钮底 12、右缘对齐钮并钳制边距内，放不下菜单内滚动
                let top1012 = r.maxY + menuGap1006
                let maxH1012 = max(geo.size.height - top1012 - 12, 120)
                menuContent(kind)
                    .frame(maxHeight: maxH1012, alignment: .topTrailing)
                    .transition(.scale(scale: 0.92, anchor: .topTrailing).combined(with: .opacity))
                    .frame(width: right, height: geo.size.height - top1012, alignment: .topTrailing)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
            } else {
                let bottom = r.minY - menuGap1006
                let maxH = max(bottom - 12, 120)
                menuContent(kind)
                    .frame(maxHeight: maxH, alignment: .bottomTrailing)
                    .transition(.scale(scale: 0.92, anchor: .bottomTrailing).combined(with: .opacity))
                    .frame(width: right, height: bottom, alignment: .bottomTrailing)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
    }

    @ViewBuilder
    private func menuContent(_ kind: ATVMenu917) -> some View {
        switch kind {
        case .danmaku: ATVDanmakuMenu917(vm: vm)
        case .speed: ATVSpeedMenu917(vm: vm)
        case .subtitles: ATVSubtitleMenu917(vm: vm)
        case .aiSubtitles: ATVAISubtitleMenu917(vm: vm)
        case .audio: ATVAudioMenu917(vm: vm)
        case .sleep: ATVSleepMenu1012(vm: vm)
        case .skip1016: ATVSkipMenu1016(vm: vm)
        }
    }
}

struct ATVAnchorKey917: PreferenceKey {
    static var defaultValue: [ATVMenu917: Anchor<CGRect>] = [:]
    static func reduce(value: inout [ATVMenu917: Anchor<CGRect>],
                       nextValue: () -> [ATVMenu917: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

// MARK: - 圆钮 / 胶囊（包数值）

struct RoundGlassButton917: View {
    var symbol: String
    var text: String? = nil
    var sparkle = false
    var active = false
    var dimmed = false
    var diam1012: CGFloat? = nil   // 1017 顶栏钮直径（按可用宽定档，见 topBar）；nil=PM round 一套口径
    var hitWidth1017: CGFloat? = nil   // 1017 M10 命中宽（直径+间距平铺）；nil=补满44
    var label983: String? = nil   // 983 纯图标钮旁白名
    var action: () -> Void
    @Environment(\.pm917) private var m

    private var diam917: CGFloat { diam1012 ?? m.round }
    // 图标框随直径：44→22、38→20、36→19、32→17、28→15（PM iconBox 同比例）
    private var box1016: CGFloat {
        if let d = diam1012 { return (d * 22 / 44).rounded() }
        return m.iconBox
    }

    var body: some View {
        Button(action: action) {
            glyph972
                .frame(width: box1016, height: box1016)
                .overlay(alignment: .topTrailing) {
                    if sparkle {
                        Image(systemName: "sparkles").font(.system(size: 9, weight: .bold))
                            .offset(x: 6, y: -5)
                    }
                }
                .foregroundStyle(active ? .black : .white)
                .frame(width: diam917, height: diam917)
                .background(Circle().fill(active ? .white : .clear))
                .atvGlass917(Circle())
                .opacity(dimmed ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        // 1017 M10 命中区：高补44、宽补到 hitWidth1017（顶栏/右下传直径+间距，
        // 相邻命中区平铺相接不重叠，无抢点优先级问题；侧钮不传则宽高都补44）。
        // 视觉/布局尺寸不变（padding 撑大定形再负 padding 收回，同 hit44 口径）
        .hitRect1017(hPad: max(0, (min(44, hitWidth1017 ?? 44) - diam917) / 2),
                     vPad: max(0, (44 - diam917) / 2))
        .accessibilityLabel(label983 ?? text ?? symbol)
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }

    @ViewBuilder private var glyph972: some View {
        if let text {
            // 「弹」字随钮：手机 15，iPad 17
            Text(text).font(.system(size: m.phone1007 ? 15 : 17, weight: .semibold))
        } else {
            Image(systemName: symbol)
                // 图标随直径统一：44→18、38→16、36→15、32→13、28→11
                .font(.system(size: diam1012.map { ($0 * 18 / 44).rounded() } ?? m.icon,
                              weight: .semibold))
                .imageScale(.medium).symbolRenderingMode(.monochrome)
        }
    }
}

extension View {
    /// 1017 M10 矩形命中扩区：横/纵分别补，视觉与布局不变
    func hitRect1017(hPad: CGFloat, vPad: CGFloat) -> some View {
        self.padding(.horizontal, hPad).padding(.vertical, vPad)
            .contentShape(Rectangle())
            .padding(.horizontal, -hPad).padding(.vertical, -vPad)
    }
}

struct GlassPill917: View {
    var title: String
    var selected = true
    var action: () -> Void
    @Environment(\.pm917) private var m
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: m.row, weight: .medium))
                .foregroundStyle(selected ? .white : .white.opacity(0.55))
                .padding(.horizontal, 16).frame(height: 30)
                .atvGlass917(Capsule())
        }.buttonStyle(.plain)
        // 1017 M10 胶囊纵向命中补44（视觉高30不变；上下各扩7，
        // 与进度条间距14、底距≥8，扩区不压邻钮）
        .hitRect1017(hPad: 0, vPad: 7)
    }
}

// MARK: - 进度条（包 ATVScrubber：高 5，拖动 10；904 慢拖不丢：拖动停自动隐藏、收走也提交）

struct ATVScrubber917: View {
    @ObservedObject var vm: CPPlayerViewModel
    @Binding var scrubbing: Bool
    @State private var scrubValue: Double = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let shown = scrubbing ? scrubValue : vm.currentTime
            // 983 进度钳 0…1：当前时间偶超总时长时填充不再溢出条外
            let p = vm.duration > 0 ? min(max(CGFloat(shown / vm.duration), 0), 1) : 0
            let h: CGFloat = scrubbing ? 10 : 5
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3))
                Capsule().fill(.white.opacity(0.9)).frame(width: max(w * p, h))
            }
            .frame(height: h).frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    // 983 时长还没读到（缓冲/直播式源）不进拖动态，
                    // 原 scrubValue=0 松手 seek(0) 会把片子打回开头
                    guard vm.duration > 0, w > 0 else { return }
                    if !scrubbing { vm.setScrubbing904(true) }
                    scrubbing = true
                    scrubValue = Double(min(max(v.location.x / w, 0), 1)) * vm.duration
                }
                .onEnded { _ in
                    guard scrubbing else { return }
                    scrubbing = false
                    vm.setScrubbing904(false)
                    vm.seek(to: scrubValue)
                })
            .animation(.easeOut(duration: 0.15), value: scrubbing)
        }
        .frame(height: 24)
        .onDisappear {
            if scrubbing {
                scrubbing = false
                vm.setScrubbing904(false)
                vm.seek(to: scrubValue)
            }
        }
    }
}

// MARK: - 菜单容器（支持二级页推入，包 GlassMenu）

struct ATVMenuPage917: Identifiable {
    let id = UUID()
    let title: String
    // 存闭包不存 AnyView 快照：每次渲染现算，二级页选中勾跟随真实状态
    // （弹幕源/副字幕/识别语言/翻译成/AI 引擎点选后勾立即移过去）
    let content: () -> AnyView
    init<Content: View>(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = { AnyView(content()) }
    }
}

// 1017 M4 长菜单：表头（一级）/返回行（二级）固定顶部，只内容区滚动
// （原整块 stackBody 一起滚，长菜单表头/返回被滚走）；滚动区带指示条
// + 底部渐隐提示下面还有；二级推入/返回靠 ScrollView .id 换身份复位滚动
// （原二级页继承一级滚动偏移，打开停在半截）。短菜单 ViewThatFits 仍按
// 内容高收紧不撑满（同原口径，表头/内容在两分支各一份，绑定同源）。
struct ATVGlassMenu917<Header: View, Content: View>: View {
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: (_ push: @escaping (ATVMenuPage917) -> Void) -> Content
    @State private var stack: [ATVMenuPage917] = []
    @Environment(\.pm917) private var m

    var body: some View {
        ViewThatFits(in: .vertical) {
            menuBody1017(scroll: false)
            menuBody1017(scroll: true)
        }
        .frame(width: m.menuW)
        .atvGlass917(RoundedRectangle(cornerRadius: m.radius, style: .continuous),
                     tint: .black.opacity(0.35))
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private func menuBody1017(scroll: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 固定头：一级表头 / 二级返回行，不随内容滚
            Group {
                if let page = stack.last {
                    Button { withAnimation(.snappy) { _ = stack.popLast() } } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: m.menuHead1007, weight: .semibold))
                            Text(page.title).font(.system(size: m.menuHead1007, weight: .medium))
                                .lineLimit(1)   // 1005 二级页标题单行不折
                        }
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.leading, m.checkX).frame(height: m.headH)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel("返回，\(page.title)")
                } else {
                    header()
                }
            }
            .padding(.top, 8)
            if scroll {
                ScrollView(.vertical, showsIndicators: true) {
                    contentBody1017.padding(.bottom, 8)
                }
                .id(stack.last?.id)   // 1017 二级切换复位滚动（nil=一级）
                .scrollBounceBehavior(.basedOnSize)
                .overlay(alignment: .bottom) {
                    // 底部渐隐：提示下方还有内容可滚，不挡点按
                    LinearGradient(colors: [.clear, .black.opacity(0.35)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 18)
                        .allowsHitTesting(false)
                }
            } else {
                contentBody1017.padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder private var contentBody1017: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let page = stack.last {
                page.content()
            } else {
                content { p in withAnimation(.snappy) { stack.append(p) } }
            }
        }
    }
}

// MARK: - 菜单行（包数值：行高 40 / 勾 16 / 文字 40 / 右距 16）

struct ATVMenuHeader917: View {
    var title: String
    var toggle: Binding<Bool>? = nil
    @Environment(\.pm917) private var m
    var body: some View {
        HStack {
            Text(title).font(.system(size: m.menuHead1007, weight: .medium))
                .foregroundStyle(.white.opacity(0.55)).lineLimit(1)   // 1005 表头单行不折
            Spacer()
            if let toggle {
                Toggle("", isOn: toggle).labelsHidden().tint(.green)
                    .scaleEffect(0.8, anchor: .trailing)
                    .accessibilityLabel(title)   // 983 开关旁白名（原 labelsHidden 无名）
            }
        }
        .padding(.leading, m.textX).padding(.trailing, m.padR)
        .frame(height: m.headH)
    }
}

struct ATVMenuDivider917: View {
    @Environment(\.pm917) private var m
    var body: some View {
        Rectangle().fill(.white.opacity(0.16)).frame(height: 0.5)
            .padding(.horizontal, m.checkX).padding(.vertical, 4.25)
    }
}

struct ATVCheckRow917: View {
    var title: String
    var checked: Bool
    var action: () -> Void
    @Environment(\.pm917) private var m
    var body: some View {
        Button(action: action) {
            ZStack(alignment: .leading) {
                if checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: m.menuRow1007 - 1, weight: .semibold))
                        .padding(.leading, m.checkX)
                }
                Text(title).font(.system(size: m.menuRow1007)).padding(.leading, m.textX)
                    .padding(.trailing, m.padR)   // 1005 长轨道名截断留右距不贴边
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: m.rowH, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(ATVMenuRowStyle917())
    }
}

struct ATVValueRow917: View {
    var title: String
    var value: String
    var action: () -> Void
    @Environment(\.pm917) private var m
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                // 1005 标题固定宽不被长值（弹幕源服务器名等）挤截断，值尾截断
                Text(title).font(.system(size: m.menuRow1007)).lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false).layoutPriority(1)
                Spacer(minLength: 8)
                Text(value).font(.system(size: m.menuRow1007))
                    .foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.right")
                    .font(.system(size: m.menuRow1007 - 3, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.leading, m.textX).padding(.trailing, m.padR)
            .frame(height: m.rowH).contentShape(Rectangle())
        }.buttonStyle(ATVMenuRowStyle917())
    }
}

struct ATVActionRow917: View {
    var title: String
    var action: () -> Void
    @Environment(\.pm917) private var m
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: m.menuRow1007)).lineLimit(1)
                .padding(.leading, m.textX).padding(.trailing, m.padR)   // 1005 长文件名截断留右距
                .frame(maxWidth: .infinity, minHeight: m.rowH, alignment: .leading)
                .contentShape(Rectangle())
        }.buttonStyle(ATVMenuRowStyle917())
    }
}

struct ATVToggleRow917: View {
    var title: String
    @Binding var isOn: Bool
    @Environment(\.pm917) private var m
    var body: some View {
        HStack {
            Text(title).font(.system(size: m.menuRow1007)).lineLimit(1)   // 1005 开关行标签单行不折
                .fixedSize(horizontal: true, vertical: false)
            Spacer()
            Toggle("", isOn: $isOn).labelsHidden().tint(.green)
                .scaleEffect(0.8, anchor: .trailing)
                .accessibilityLabel(title)
        }
        .padding(.leading, m.textX).padding(.trailing, m.padR).frame(height: m.rowH)
    }
}

struct ATVStepperRow917: View {
    var title: String
    @Binding var value: Double
    var step: Double = 0.5
    var range: ClosedRange<Double> = -10...10
    @Environment(\.pm917) private var m
    var body: some View {
        // 1005 标签折行修：菜单 240-左40-右16=184，原右簇两钮命中宽40×2+数值48
        // +间距32=160，只剩 24 给标签，「时间偏移」(60)/「同步」(30) 被挤竖排截断。
        // 菜单内重分配：标签单行固定宽、间距 8→2、数值定宽 50（-30.0 s 约 48 放得下）、
        // 步进钮宽 40→30，最坏 60+2+8+30+50+30=180≤184
        // 1007 手机菜单 216-左36-右14=166，行字13「时间偏移」≈52，步进钮 28×2、
        // 数值定宽 44（-30.0 s 13pt 约42），最坏 52+2+8+28+44+28=162≤166 不折行；
        // 「同步」≈26 更宽裕；iPad 30/50 原值不变
        HStack(spacing: 2) {
            Text(title).font(.system(size: m.menuRow1007)).lineLimit(1)
                .fixedSize(horizontal: true, vertical: false).layoutPriority(1)
            Spacer(minLength: 2)
            stepButton("minus") { value = max(range.lowerBound, value - step) }
            Text(String(format: "%.1f s", value))
                .font(.system(size: m.menuRow1007).monospacedDigit()).lineLimit(1)
                .frame(width: m.phone1007 ? 44 : 50)
            stepButton("plus") { value = min(range.upperBound, value + step) }
        }
        .padding(.leading, m.textX).padding(.trailing, m.padR).frame(height: m.rowH)
    }
    private func stepButton(_ s: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Image(systemName: s).font(.system(size: m.menuRow1007 - 2, weight: .semibold))
                .frame(width: m.phone1007 ? 28 : 30, height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.15)))
                // 983 命中区补到行高 40 不再难点的；1005 宽 40→30 给标签让位，命中 30×40
                .frame(width: m.phone1007 ? 28 : 30, height: m.rowH).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel(s == "minus" ? "减小" : "增大")
    }
}

struct ATVSliderRow917: View {
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    @Environment(\.pm917) private var m
    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: m.menuRow1007)).lineLimit(1)   // 1005 滑杆标签单行不折（不透明度 60≤64）
                .frame(width: m.phone1007 ? 56 : 64, alignment: .leading)
            Slider(value: $value, in: range).tint(.white).controlSize(.mini)
        }
        .padding(.leading, m.textX).padding(.trailing, m.padR).frame(height: m.rowH)
    }
}

struct ATVSegmentRow917: View {
    var options: [String]
    @Binding var selection: Int
    @Environment(\.pm917) private var m
    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                Button { selection = i } label: {
                    Text(options[i]).font(.system(size: m.menuRow1007)).lineLimit(1)   // 1005 分段标签单行不折
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(RoundedRectangle(cornerRadius: 7)
                            .fill(.white.opacity(selection == i ? 0.25 : 0)))
                        // 983 视觉高 26 不变，命中区补满行高
                        .frame(maxWidth: .infinity, minHeight: m.rowH - 4)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.12)))
        .padding(.leading, m.textX).padding(.trailing, m.padR).frame(height: m.rowH)
    }
}

struct ATVNoteRow917: View {
    var text: String
    @Environment(\.pm917) private var m
    var body: some View {
        Text(text).font(.system(size: m.menuHead1007))
            .foregroundStyle(.white.opacity(0.45))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, m.textX).padding(.trailing, m.padR)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ATVMenuRowStyle917: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(.white)
            .background(Color.white.opacity(configuration.isPressed ? 0.12 : 0))
    }
}

// MARK: - 五个菜单（桥接真实引擎/设置）

struct ATVDanmakuMenu917: View {
    @ObservedObject var vm: CPPlayerViewModel
    @ObservedObject var store: DanmakuStore
    init(vm: CPPlayerViewModel) {
        self.vm = vm
        _store = ObservedObject(wrappedValue: vm.danmaku)
    }

    var body: some View {
        ATVGlassMenu917(header: { ATVMenuHeader917(title: "弹幕", toggle: $vm.danmakuEnabled) }) { push in
            ATVSegmentRow917(options: ["影院", "经典"], selection: Binding(
                get: { vm.danmakuMode == "经典模式" ? 1 : 0 },
                set: { vm.danmakuMode = $0 == 0 ? "影院模式" : "经典模式" }))
            ATVSliderRow917(title: "不透明度", value: $vm.danmakuOpacity, range: 0.1...1)
            ATVSliderRow917(title: "字号", value: $vm.danmakuFontSize, range: 12...36)
            ATVSliderRow917(title: "速度", value: $vm.danmakuSpeed, range: 0.5...2)
            // 901 时间偏移保留（dm.offset901 ±30s，正=提前）
            ATVStepperRow917(title: "时间偏移", value: $vm.danmakuOffset901, range: -30...30)
            ATVMenuDivider917()
            ATVValueRow917(title: "弹幕源", value: sourceValue917) {
                push(ATVMenuPage917(title: "弹幕源") { sourcePage917 })
            }
            ATVValueRow917(title: "搜索弹幕", value: "") {
                vm.showDanmakuSearch = true   // 902 只留搜索弹幕；cover 关后恢复本菜单
            }
            if !store.status.isEmpty { ATVNoteRow917(text: store.status) }
        }
    }

    private var sourceValue917: String {
        if store.searching { return "匹配中…" }
        if let cur = store.current { return cur.server }
        return store.candidates.isEmpty ? "未匹配" : "\(store.candidates.count) 个候选"
    }

    @ViewBuilder private var sourcePage917: some View {
        if store.candidates.isEmpty {
            ATVNoteRow917(text: store.searching ? "正在匹配弹幕源…" : "还没有候选源，用「搜索弹幕」手动匹配。")
        }
        ForEach(store.candidates) { cand in
            ATVCheckRow917(title: cand.title, checked: store.current?.id == cand.id) {
                // 904 选源事务化：先占位防自动 load 覆盖，成功才打勾/记住，失败保留原源
                store.markManualPick904()
                vm.danmakuEnabled = true
                Task { await store.choose(cand) }
            }
        }
        if !store.status.isEmpty { ATVNoteRow917(text: store.status) }
    }
}

struct ATVSpeedMenu917: View {
    @ObservedObject var vm: CPPlayerViewModel
    // 903 保留现有 7 档含 1.75x（包内 6 档无 1.75）
    private let speeds: [(Float, String)] = [(0.5, "0.5x"), (0.75, "0.75x"), (1, "1x 正常"),
                                             (1.25, "1.25x"), (1.5, "1.5x"), (1.75, "1.75x"), (2, "2x")]
    var body: some View {
        ATVGlassMenu917(header: { ATVMenuHeader917(title: "倍速") }) { _ in
            // 904 非档位速率（如长按锁定）不假选中，头部明说当前倍速
            if !speeds.contains(where: { abs($0.0 - vm.playbackRate) < 0.001 }) {
                ATVNoteRow917(text: "当前 \(String(format: "%g", vm.playbackRate))x（长按快进）")
            }
            ForEach(speeds, id: \.0) { v, label in
                ATVCheckRow917(title: label, checked: abs(vm.playbackRate - v) < 0.001) {
                    vm.setRate(v)
                }
            }
        }
    }
}

struct ATVSubtitleMenu917: View {
    @ObservedObject var vm: CPPlayerViewModel
    @ObservedObject private var style917 = SubtitleStyle.shared

    var body: some View {
        ATVGlassMenu917(header: { ATVMenuHeader917(title: "字幕") }) { push in
            ATVCheckRow917(title: "关闭",
                           checked: vm.selectedSubtitleTrackID == nil && vm.aiMode917 == "关闭") {
                vm.selectSubtitleTrack(nil)
                vm.stopAICaptions917()   // 关闭字幕同时关 AI 字幕，不留 AI 继续出字
            }
            ForEach(vm.subtitleTrackOptions) { t in
                ATVCheckRow917(title: t.title, checked: vm.selectedSubtitleTrackID == t.id) {
                    vm.selectSubtitleTrack(t.id)
                    vm.stopAICaptions917()   // 包逻辑：选字幕轨关 AI
                }
            }
            if vm.subtitleTrackOptions.isEmpty {
                ATVNoteRow917(text: vm.isLoading ? "正在读取字幕轨…" : "没有内封字幕，可搜索或导入外挂字幕。")
            }
            if let c = vm.controller, hasSecondary917(c) {
                ATVMenuDivider917()
                ATVValueRow917(title: "副字幕", value: secondaryValue917(c)) {
                    push(ATVMenuPage917(title: "副字幕") { secondaryPage917(c) })
                }
            }
            ATVMenuDivider917()
            ATVValueRow917(title: "字幕样式",
                           value: style917.scale == 100 ? "默认" : "\(Int(style917.scale))%") {
                vm.sheet = .subtitleStyle   // 真实样式编辑器（颜色/大小/描边/位置）
            }
            if let c = vm.controller {
                ATVStepperRow917(title: "同步", value: Binding(
                    get: { Double(c.subDelayMs) / 1000 },
                    set: { c.setSubDelay851(seconds: $0) }), range: -10...10)
                    .disabled(!c.subDelaySupported851)
                    .opacity(c.subDelaySupported851 ? 1 : 0.4)
                if let note = c.subDelayNote888 { ATVNoteRow917(text: note + "。") }
            } else {
                ATVNoteRow917(text: "当前内核不支持字幕延迟与导入，只支持片源内封字幕。")
            }
            ATVMenuDivider917()
            ATVActionRow917(title: "搜索字幕…") {
                vm.togglePanel(.subtitles)   // 抽屉关后回本菜单
            }
            if let c = vm.controller {
                ATVActionRow917(title: "导入字幕…") {
                    SubFilePicker.present { u in c.loadLocalSub(u) }
                }
                if c.request.source.kind != .local, !c.request.source.kind.isMediaServer {
                    ATVActionRow917(title: "从网盘导入…") {
                        CloudSubPicker.present(c)
                    }
                }
            }
        }
    }

    private func hasSecondary917(_ c: PlayerController) -> Bool {
        let embedded = vm.subtitleTrackOptions.filter { $0.language == "内封" }
        return (c.engineSecondary && !embedded.isEmpty) || !c.loadedSubs.isEmpty
    }

    private func secondaryValue917(_ c: PlayerController) -> String {
        if c.secondaryKey == "off" { return "关闭" }
        if c.secondaryKey.hasPrefix("e:"),
           let id = Int(c.secondaryKey.dropFirst(2)),
           let t = vm.subtitleTrackOptions.first(where: { $0.id == id }) { return t.title }
        if c.secondaryKey.hasPrefix("f:"),
           let i = Int(c.secondaryKey.dropFirst(2)), c.loadedSubs.indices.contains(i) {
            return c.loadedSubs[i].name
        }
        return "关闭"
    }

    @ViewBuilder private func secondaryPage917(_ c: PlayerController) -> some View {
        ATVCheckRow917(title: "关闭副字幕", checked: c.secondaryKey == "off") {
            c.setSecondary("off")
        }
        if c.engineSecondary {
            ForEach(vm.subtitleTrackOptions.filter { $0.language == "内封" }) { t in
                ATVCheckRow917(title: t.title, checked: c.secondaryKey == "e:\(t.id)") {
                    c.setSecondary("e:\(t.id)")
                }
            }
        }
        ForEach(Array(c.loadedSubs.enumerated()), id: \.offset) { i, s in
            ATVCheckRow917(title: s.name, checked: c.secondaryKey == "f:\(i)") {
                c.setSecondary("f:\(i)")
            }
        }
    }
}

struct ATVAISubtitleMenu917: View {
    @ObservedObject var vm: CPPlayerViewModel
    @ObservedObject private var settings917 = AppSettings.shared
    @ObservedObject private var aiConfig917 = AITranslateConfig.shared

    private var aiOn917: Bool {
        UserDefaults.standard.object(forKey: "ai.enabled") as? Bool ?? true
    }
    private var speechName917: String {
        AILanguages.speech.first { $0.0 == settings917.aiSpeechLocale }?.1
            ?? settings917.aiSpeechLocale
    }
    private var targetName917: String {
        AILanguages.targets.first { $0.0 == settings917.translateTarget }?.1
            ?? settings917.translateTarget
    }

    var body: some View {
        ATVGlassMenu917(header: { ATVMenuHeader917(title: "AI 字幕") }) { push in
            if vm.controller == nil {
                ATVNoteRow917(text: "当前内核未接入 AI 字幕。")
            } else if !aiOn917 {
                ATVNoteRow917(text: "AI 字幕已在设置里关闭，去「设置 › AI」打开。")
            } else {
                // 905 四模式真映射 LiveCaptioner，选中态由真实 running/开关推导，失败回落
                ForEach(["关闭", "中英双语", "实时识别", "翻译成中文"], id: \.self) { mode in
                    ATVCheckRow917(title: mode, checked: vm.aiMode917 == mode) {
                        vm.setAIMode917(mode)
                    }
                }
                if let c = vm.controller, c.captioner.starting888 {
                    ATVNoteRow917(text: "AI 字幕正在开启…开启完成前点其他模式不会取消它，点「关闭」才是取消。")
                } else if let c = vm.controller, let st = c.captioner.status, !c.captioner.running {
                    ATVNoteRow917(text: st)
                }
                ATVMenuDivider917()
                ATVValueRow917(title: "识别语言", value: speechName917) {
                    push(ATVMenuPage917(title: "识别语言") {
                        ForEach(AILanguages.speech, id: \.0) { l in
                            ATVCheckRow917(title: l.1,
                                           checked: settings917.aiSpeechLocale == l.0) {
                                settings917.aiSpeechLocale = l.0
                                if let c = vm.controller,
                                   c.captioner.running || c.captioner.starting888 {
                                    Task { await c.captioner.restart888() }
                                }
                            }
                        }
                    })
                }
                ATVValueRow917(title: "翻译成", value: targetName917) {
                    push(ATVMenuPage917(title: "翻译成") {
                        ForEach(AILanguages.targets, id: \.0) { l in
                            ATVCheckRow917(title: l.1,
                                           checked: settings917.translateTarget == l.0) {
                                settings917.translateTarget = l.0
                            }
                        }
                    })
                }
                ATVToggleRow917(title: "同时显示原文", isOn: $settings917.aiShowOriginal)
                ATVValueRow917(title: "AI 引擎", value: aiConfig917.provider.title) {
                    push(ATVMenuPage917(title: "AI 引擎") {
                        ForEach(AIProvider.allCases) { p in
                            ATVCheckRow917(title: p.title,
                                           checked: aiConfig917.provider == p) {
                                aiConfig917.provider = p
                            }
                        }
                        ATVMenuDivider917()
                        // 933 引擎只管外挂字幕的 AI 翻译，实时识别走系统语音，切换不改变正在识别的引擎
                        ATVNoteRow917(text: "AI 引擎只用于下方「AI 翻译」外挂字幕；实时 AI 字幕用系统语音识别，切换引擎不会改变它。正在翻译时切换，下一次翻译才生效。")
                        ATVActionRow917(title: "AI 翻译设置…") { vm.sheet = .aiTranslateSettings }
                    })
                }
                if let c = vm.controller, !c.loadedSubs.isEmpty {
                    ATVMenuDivider917()
                    ForEach(Array(c.loadedSubs.enumerated()), id: \.offset) { _, s in
                        ATVActionRow917(title: c.translating
                                        ? "翻译中…点按取消"
                                        : "AI 翻译 · \(s.name)") {
                            if c.translating { c.cancelTranslation888() }
                            else { Task { await c.aiTranslateSub(s.url, name: s.name) } }
                        }
                        ATVActionRow917(title: "系统翻译 · \(s.name)") {
                            if c.translating { c.cancelTranslation888() }
                            else { Task { await c.translateSub(s.url, name: s.name) } }
                        }
                    }
                }
            }
        }
    }
}

struct ATVAudioMenu917: View {
    @ObservedObject var vm: CPPlayerViewModel
    var body: some View {
        ATVGlassMenu917(header: { ATVMenuHeader917(title: "音频") }) { _ in
            ForEach(vm.audioTrackOptions) { t in
                ATVCheckRow917(title: t.title, checked: vm.selectedAudioTrackID == t.id) {
                    vm.selectAudioTrack(t.id)
                }
            }
            if vm.audioTrackOptions.isEmpty {
                ATVNoteRow917(text: vm.isLoading ? "正在读取音轨…" : "没有可选音轨。")
            }
            if !vm.backend.audioSummary.isEmpty {
                ATVMenuDivider917()
                ATVNoteRow917(text: vm.backend.audioSummary)
            }
            // 包内对白增强/降低响亮声音无真实引擎功能，诚实不放
        }
    }
}

// MARK: - 1012 定时关闭菜单（原更多面板定时格的系统 Menu 档位原样：
// 关闭/播完本集/15/30/60/90 分钟，改 ATV 玻璃菜单锚顶栏定时钮下方展开；
// 状态仍 moreState840.sleepTimer 单一真相，applyMoreState840 排程不变）
struct ATVSleepMenu1012: View {
    @ObservedObject var vm: CPPlayerViewModel
    var body: some View {
        ATVGlassMenu917(header: { ATVMenuHeader917(title: "定时关闭") }) { _ in
            check1012("关闭", .off)
            check1012("播完本集", .endOfEpisode)
            ForEach([15, 30, 60, 90], id: \.self) { mins in
                check1012("\(mins) 分钟", .minutes(mins))
            }
        }
    }
    private func check1012(_ title: String, _ value: VideoSleepTimer840) -> some View {
        ATVCheckRow917(title: title, checked: vm.moreState840.sleepTimer == value) {
            vm.moreState840.sleepTimer = value
            vm.atvMenu917 = nil
            vm.scheduleAutoHide()
        }
    }
}

// MARK: - 1016 跳过片头片尾菜单（原三点面板最后一项迁右上顶栏，面板整删；
// 自动跳过开关 + 片头结束/片尾开始标记，状态仍 moreState840 单一真相，
// 落盘/校验走 applyMoreState840/applyMarks840 原口径，点标记行设为当前时间、
// 长按清除恢复自动识别，同原面板标记卡行为）
struct ATVSkipMenu1016: View {
    @ObservedObject var vm: CPPlayerViewModel
    @Environment(\.pm917) private var m
    var body: some View {
        ATVGlassMenu917(header: { ATVMenuHeader917(title: "跳过片头片尾") }) { _ in
            ATVToggleRow917(title: "自动跳过", isOn: Binding(
                get: { vm.moreState840.autoSkip },
                set: { vm.moreState840.autoSkip = $0 }))
            ATVMenuDivider917()
            markRow1016("片头结束", value: Binding(
                get: { vm.moreState840.introEnd },
                set: { vm.moreState840.introEnd = $0 }))
            markRow1016("片尾开始", value: Binding(
                get: { vm.moreState840.outroStart },
                set: { vm.moreState840.outroStart = $0 }))
            if vm.controller == nil {
                ATVNoteRow917(text: "当前内核不支持片头片尾标记。")
            }
        }
    }
    private func markRow1016(_ title: String, value: Binding<Double?>) -> some View {
        Button {
            value.wrappedValue = vm.currentTime
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            HStack(spacing: 6) {
                Text(title).font(.system(size: m.menuRow1007)).lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false).layoutPriority(1)
                Spacer(minLength: 8)
                Text(value.wrappedValue.map(timeString1016) ?? "未设置")
                    .font(.system(size: m.menuRow1007).monospacedDigit())
                    .foregroundStyle(.white.opacity(value.wrappedValue == nil ? 0.55 : 0.85))
                    .lineLimit(1)
            }
            .padding(.leading, m.textX).padding(.trailing, m.padR)
            .frame(height: m.rowH).contentShape(Rectangle())
        }
        .buttonStyle(ATVMenuRowStyle917())
        .accessibilityLabel("\(title)标记，\(value.wrappedValue.map(timeString1016) ?? "未设置")，点按设为当前时间")
        .contextMenu {
            if value.wrappedValue != nil {
                Button(role: .destructive) { value.wrappedValue = nil } label: {
                    Label("清除（恢复自动识别）", systemImage: "xmark.circle")
                }
            }
        }
    }
    private func timeString1016(_ t: Double) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%02d:%02d", s / 60, s % 60)
    }
}

// MARK: - 选集标签（包 EpisodesTab：简介/选集/章节 + 季切换 + 横滑集卡 150×84）

struct ATVSeason917: Identifiable {
    let number: Int
    let episodes: [CPEpisode]
    var id: Int { number }
}

struct ATVEpisodesTab917: View {
    @ObservedObject var vm: CPPlayerViewModel
    @State private var tab = 1
    @State private var seasonIndex = 0
    @Environment(\.pm917) private var m

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                // 933 引擎不提供章节数据，原「章节」恒显暂无是假入口，撤掉只留真有的两页
                ForEach(Array(["简介", "选集"].enumerated()), id: \.0) { i, t in
                    Button { tab = i } label: {
                        Text(t).font(.system(size: m.row))
                            .foregroundStyle(tab == i ? .white : .white.opacity(0.55))
                            .padding(.horizontal, 14).frame(height: 28)
                            .background { if tab == i { Capsule().fill(.clear).atvGlass917(Capsule()) } }
                            .hit44(8)   // 983 命中区补到 44，视觉/布局不变
                    }.buttonStyle(.plain)
                }
                // 899 顺序播放开关保留
                Button { vm.isSequentialPlayback.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .semibold))
                        Text("顺序播放").font(.system(size: m.head, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(vm.isSequentialPlayback ? 1 : 0.4))
                    .frame(height: 28)
                    .hit44(8)
                }.buttonStyle(.plain)
                Spacer()
                if tab == 1 && vm.seasons917.count > 1 {
                    // 1017 M3 季标签选中季滚入可见（季多时当前季原可能在
                    // 横滑区外看不见选中态）：打开/切季都 scrollTo 居中
                    ScrollViewReader { seasonProxy1017 in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 18) {
                                ForEach(vm.seasons917.indices, id: \.self) { i in
                                    Button { seasonIndex = i } label: {
                                        Text("第 \(vm.seasons917[i].number) 季")
                                            .font(.system(size: m.head,
                                                          weight: seasonIndex == i ? .semibold : .regular))
                                            .foregroundStyle(seasonIndex == i
                                                             ? .white : .white.opacity(0.55))
                                            .hit44(8)
                                    }.buttonStyle(.plain)
                                    .id(i)
                                    .accessibilityAddTraits(seasonIndex == i ? [.isSelected] : [])
                                }
                            }
                        }
                        .onAppear { seasonProxy1017.scrollTo(seasonIndex, anchor: .center) }
                        .onChange(of: seasonIndex) { _, i in
                            withAnimation(.snappy(duration: 0.25)) {
                                seasonProxy1017.scrollTo(i, anchor: .center)
                            }
                        }
                    }
                    .frame(maxWidth: 320)
                }
            }

            // 1008 内容区定高（与选集卡排同高）：简介/选集两页同锚底不跳位，
            // 横滑区不再纵向撑满把面板顶到上部、下半屏留空
            if tab == 0 {
                Text(vm.overview917.isEmpty ? "暂无简介" : vm.overview917)
                    .font(.system(size: m.row))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(4)
                    .frame(maxWidth: 720, alignment: .topLeading)
                    .frame(height: m.epRowH1008(hasDuration: true), alignment: .topLeading)
            } else if vm.seasons917.indices.contains(seasonIndex) {
                let eps1008 = vm.seasons917[seasonIndex].episodes
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(eps1008) { ep in
                                ATVEpisodeCard917(vm: vm, ep: ep) {
                                    vm.showEpisodes917 = false
                                    vm.loadEpisode(ep)
                                }.id(ep.id)
                            }
                        }
                    }
                    // 与简介页同高（含时长行预留），切页/切季底边不跳
                    .frame(height: m.epRowH1008(hasDuration: true))
                    .onAppear {
                        if let id = targetEpisodeID1017(eps1008) { proxy.scrollTo(id, anchor: .leading) }
                    }
                    // 1017 M3 切季滚到该季当前集（在该季时）否则第一集
                    // （原只 onAppear 滚当前集，切季保留旧偏移停在半截/空白）
                    .onChange(of: seasonIndex) { _, _ in
                        guard vm.seasons917.indices.contains(seasonIndex),
                              let id = targetEpisodeID1017(vm.seasons917[seasonIndex].episodes)
                        else { return }
                        proxy.scrollTo(id, anchor: .leading)
                    }
                }
            }
        }
        .onAppear {
            // 打开选集定位当前季（899 口径）
            if let cur = vm.currentEpisode,
               let i = vm.seasons917.firstIndex(where: { $0.number == cur.seasonNumber899 }) {
                seasonIndex = i
            }
            prefetch1023()
        }
        .onChange(of: seasonIndex) { _, _ in prefetch1023() }
    }

    /// 1017 M3 集卡滚动目标：当前集在本季则当前集，否则本季第一集
    private func targetEpisodeID1017(_ eps: [CPEpisode]) -> String? {
        if let cur = vm.currentEpisode, eps.contains(where: { $0.id == cur.id }) { return cur.id }
        return eps.first?.id
    }
}

extension ATVEpisodesTab917 {
    /// 1023 M17 选集横滑预取：当前季 still/backdrop/poster 提前解码进内存，
    /// 滑到不闪占位（只读盘，缺图由卡片链自己加载）。
    fileprivate func prefetch1023() {
        guard vm.seasons917.indices.contains(seasonIndex) else { return }
        let urls = vm.seasons917[seasonIndex].episodes.compactMap {
            tmdbSize1023($0.thumbnailURL, "w780") ?? $0.thumbnailURL ?? $0.backdropURL ?? $0.posterURL
        }
        if !urls.isEmpty { PosterCache.shared.prefetch(urls) }
    }
}

struct ATVEpisodeCard917: View {
    @ObservedObject var vm: CPPlayerViewModel
    let ep: CPEpisode
    var action: () -> Void
    @Environment(\.pm917) private var m

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    // 1023 H4 走 PosterCache 链（代理/失败账本/本地假 URL 只读盘），
                    // still 404 回 backdrop→poster，竖图完整显示+模糊铺底与详情同口径，
                    // 占位分加载/失败/无图；M9 still w300 在卡宽下升 w780（404 回 w300）
                    PosterChain1023(urls: [tmdbSize1023(ep.thumbnailURL, "w780"), ep.thumbnailURL,
                                           ep.backdropURL, ep.posterURL], title: ep.title)
                        .frame(width: m.cardW, height: m.cardH).clipped()
                    if ep.isCurrent {
                        Text("正在播放").font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 7).frame(height: 18)
                            .background(Capsule().fill(.black.opacity(0.6))).padding(8)
                    }
                    // 904 进度现读（当前集播放时间，其余 Resume）
                    let prog = vm.episodeProgress917(ep)
                    if prog > 0 {
                        VStack { Spacer()
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.white.opacity(0.3))
                                    Capsule().fill(.white).frame(width: g.size.width * prog)
                                }
                            }.frame(height: 3).padding(.horizontal, 8).padding(.bottom, 6)
                        }
                    }
                }
                .frame(width: m.cardW, height: m.cardH)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(.white, lineWidth: ep.isCurrent ? 2 : 0))

                Text("\(ep.number). \(ep.title)").font(.system(size: m.head)).lineLimit(1)
                if let d = vm.episodeDuration917(ep), d > 0 {
                    Text("\(Int(d / 60)) 分钟").font(.system(size: m.head))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .frame(width: m.cardW, alignment: .leading)
        }.buttonStyle(.plain)
    }
}

// MARK: - 下一集（片尾倒计时卡，包数值 304×92 / 5 秒环 / 看完片尾）

struct ATVNextEpisodeCard917: View {
    let episode: CPEpisode
    var seconds: Int = 5
    var onPlay: () -> Void
    var onWatchCredits: () -> Void
    @State private var start = Date()
    @State private var fired917 = false
    @Environment(\.pm917) private var m

    var body: some View {
        TimelineView(.animation) { ctx in
            let elapsed = ctx.date.timeIntervalSince(start)
            let left = max(0, Double(seconds) - elapsed)
            HStack(alignment: .bottom, spacing: 10) {
                GlassPill917(title: "看完片尾", action: onWatchCredits)
                Button(action: play917) {
                    HStack(spacing: 14) {
                        ZStack {
                            // 1023 H4 同选集卡链口径，不再 AsyncImage 绕缓存/代理/账本
                            PosterChain1023(urls: [tmdbSize1023(episode.thumbnailURL, "w780"), episode.thumbnailURL,
                                                   episode.backdropURL, episode.posterURL], title: episode.title)
                                .frame(width: 128, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Circle().fill(.black.opacity(0.45)).frame(width: 34, height: 34)
                            Circle().trim(from: 0, to: 1 - left / Double(seconds))
                                .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(-90)).frame(width: 34, height: 34)
                            Image(systemName: "play.fill").font(.system(size: 13))
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("下一集").font(.system(size: m.head))
                                .foregroundStyle(.white.opacity(0.55))
                            Text("第 \(episode.number) 集 · \(episode.title)")
                                .font(.system(size: m.row)).lineLimit(1)
                            Text("\(Int(left.rounded(.up))) 秒后播放")
                                .font(.system(size: m.head).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .frame(width: 304, height: 92)
                    .atvGlass917(RoundedRectangle(cornerRadius: 18, style: .continuous),
                                 tint: .black.opacity(0.35))
                }
                .buttonStyle(.plain)
            }
            .onChange(of: left <= 0) { _, done in if done { play917() } }
        }
        .foregroundStyle(.white)
        .dynamicTypeSize(.large)
        .onAppear { start = .now }
    }

    private func play917() {
        guard !fired917 else { return }
        fired917 = true
        onPlay()
    }
}
