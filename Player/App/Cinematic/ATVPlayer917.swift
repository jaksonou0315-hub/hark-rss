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
    // 1007 手机档：右下圆钮（1016 起顶栏关闭/右上排同此口径全统一）
    var btnRound1007: CGFloat   { phone1007 ? 36 : 44 }
    var btnIcon1007: CGFloat    { phone1007 ? 15 : 18 }
    var btnIconBox1007: CGFloat { phone1007 ? 19 : 22 }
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

    private var badges917: [String] {
        var b: [String] = []
        if !vm.resolutionLabel.isEmpty { b.append(vm.resolutionLabel) }
        if let r = vm.rangeLabel { b.append(r) }
        if let a = vm.audioBadgeLabel { b.append(a) }
        return b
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

                if vm.atvMenu917 == nil && !vm.showEpisodes917 { centerTransport }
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
    // 缺席时排布收紧不留空）。1016 圆钮统一：手机36/图标15、iPad44/图标18
    // 全排一致（左上关闭同档）；手机竖屏右上最多六钮+左上关闭徽标挤不下，
    // 窄宽<420 全排一致收32/图标13/间距4，徽标缩字让位不超屏（440 竖屏验算：
    // 边距56+关闭36+右上6×36+间距6×8+Spacer6=366，徽标余约74 缩字放下；
    // 375 竖屏：56+32+6×32+4×8+4=316，徽标余约59）。横屏间距10。
    private func topBar(size1012: CGSize) -> some View {
        let portraitPhone1012 = m.phone1007 && size1012.height > size1012.width
        let topD1012: CGFloat = portraitPhone1012 && size1012.width < 420 ? 32 : m.round
        let topGap1012: CGFloat = portraitPhone1012 ? (size1012.width >= 420 ? 6 : 4) : 10
        return HStack(spacing: topGap1012) {
            RoundGlassButton917(symbol: "xmark", diam1012: topD1012, label983: "关闭", action: onClose)
            ForEach(badges917, id: \.self) { badge in
                // 983 竖屏窄宽徽标多时缩字不截断、不把右上钮挤出屏
                Text(badge).font(.system(size: m.head, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, portraitPhone1012 ? 7 : 10).frame(height: 26).atvGlass917(Capsule())
            }
            Spacer(minLength: portraitPhone1012 ? 4 : 8)
            if shotButton1012 {
                RoundGlassButton917(symbol: "camera", diam1012: topD1012, label983: "截图") {
                    vm.saveScreenshot840()
                    vm.scheduleAutoHide()
                }
            }
            RoundGlassButton917(symbol: "rectangle.portrait", diam1012: topD1012, label983: "画面设置") {
                vm.atvMenu917 = nil
                vm.togglePanel(.display)
            }
            // 1016 跳过片头片尾钮（原三点面板最后一项迁右上）：自动跳过开时
            // 白底黑图标状态可见，点开玻璃菜单锚钮下方（同1012定时菜单口径）；
            // 开菜单前先 refresh 读真实标记/开关（原打开面板时读，口径不变）
            RoundGlassButton917(symbol: "forward.end", active: vm.moreState840.autoSkip,
                                diam1012: topD1012,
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
            // 1012 定时钮：已设定时白底黑图标（同菜单钮 active 口径）+ 旁白读档位，
            // 状态可见不静默（原面板格显档位文字+白底）；点开档位菜单锚钮下方
            RoundGlassButton917(symbol: "timer", active: vm.moreState840.sleepTimer != .off,
                                diam1012: topD1012,
                                label983: vm.moreState840.sleepTimer == .off
                                    ? "定时关闭" : "定时关闭，\(vm.moreState840.sleepTimer.label)") {
                vm.atvMenu917 = (vm.atvMenu917 == .sleep) ? nil : .sleep
                vm.controlsVisible = true
                if vm.atvMenu917 == nil { vm.scheduleAutoHide() }
            }
            .anchorPreference(key: ATVAnchorKey917.self, value: .bounds) { [.sleep: $0] }
            RoundGlassButton917(symbol: "pip.enter", dimmed: !vm.pipAvailable851,
                                diam1012: topD1012, label983: "画中画") {
                vm.togglePiP840()
                vm.scheduleAutoHide()
            }
            if vm.airPlayVideoAvailable851 {
                AirPlayButton917().frame(width: topD1012, height: topD1012)
                    .atvGlass917(Circle())
            }
            // 1016 三点钮已删：更多面板内容全迁右上/左中/右中，面板整删
        }
    }

    // 中间 ±步长 + 播放（中央三钮，912 口径无上下集；操控设置关快进快退钮时只留播放）
    private var centerTransport: some View {
        HStack(spacing: 48) {
            if seekButtons917 {
                transportButton(PlayerSeekIcon913.seekIcon("gobackward", backStep),
                                size: m.skipD, icon: m.skipIcon, label983: "后退 \(backStep) 秒") {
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
                            .font(.system(size: m.playIcon, weight: .semibold))
                    }
                }
                .frame(width: m.playD, height: m.playD).atvGlass917(Circle())
            }.buttonStyle(.plain)
            .accessibilityLabel(bufferPause983 ? "播放" : (vm.isLoading && !vm.hasError ? "缓冲中，点按暂停" : (vm.isPlaying ? "暂停" : "播放")))
            if seekButtons917 {
                transportButton(PlayerSeekIcon913.seekIcon("goforward", fwdStep),
                                size: m.skipD, icon: m.skipIcon, label983: "快进 \(fwdStep) 秒") {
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
            ? min(cap1007, max(4, (avail983 - CGFloat(count983) * m.btnRound1007) / CGFloat(count983 - 1)))
            : cap1007
        return HStack(spacing: spacing983) {
            menuButton(.danmaku, symbol: "", text: "弹", label983: "弹幕", active: vm.atvMenu917 == .danmaku)
            if btnSpeed917 {
                menuButton(.speed, symbol: "gauge.with.dots.needle.33percent", label983: "倍速",
                           active: vm.atvMenu917 == .speed)
            }
            if btnSub917 {
                menuButton(.subtitles, symbol: "captions.bubble", label983: "字幕",
                           active: vm.atvMenu917 == .subtitles)
                menuButton(.aiSubtitles, symbol: "captions.bubble", sparkle: true, label983: "AI 字幕",
                           active: vm.atvMenu917 == .aiSubtitles || vm.aiMode917 != "关闭")
            }
            if btnAudio917 {
                menuButton(.audio, symbol: "waveform", label983: "音频", active: vm.atvMenu917 == .audio)
            }
        }
    }

    private func menuButton(_ kind: ATVMenu917, symbol: String, text: String? = nil, sparkle: Bool = false,
                            label983: String, active: Bool) -> some View {
        RoundGlassButton917(symbol: symbol, text: text, sparkle: sparkle, active: active,
                            small1007: true, label983: label983) {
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
    var small1007 = false   // 1016 全圆钮统一手机36/15、iPad44/18（右下/左中/右中走此档）
    var diam1012: CGFloat? = nil   // 1016 顶栏钮直径（手机36/iPad44，手机竖屏窄<420 全排32）
    var label983: String? = nil   // 983 纯图标钮旁白名
    var action: () -> Void
    @Environment(\.pm917) private var m

    private var diam917: CGFloat { diam1012 ?? (small1007 ? m.btnRound1007 : m.round) }
    // 1016 图标框同统一：36→19、44→22、竖屏窄32→17（与右下钮 btnIconBox1007 同值）
    private var box1016: CGFloat {
        if let d = diam1012 { return d <= 32 ? 17 : (d <= 36 ? 19 : 22) }
        return small1007 ? m.btnIconBox1007 : m.iconBox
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
        .accessibilityLabel(label983 ?? text ?? symbol)
    }

    @ViewBuilder private var glyph972: some View {
        if let text {
            // 1007 「弹」字随钮缩：手机 15，iPad/顶栏 17 不变
            Text(text).font(.system(size: small1007 && m.phone1007 ? 15 : 17, weight: .semibold))
        } else {
            Image(systemName: symbol)
                // 1016 顶栏钮图标随直径统一：44→18、36→15、32→13
                .font(.system(size: diam1012.map { ($0 * 18 / 44).rounded() }
                                  ?? (small1007 ? m.btnIcon1007 : m.icon), weight: .semibold))
                .imageScale(.medium).symbolRenderingMode(.monochrome)
        }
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

struct ATVGlassMenu917<Content: View>: View {
    @ViewBuilder var content: (_ push: @escaping (ATVMenuPage917) -> Void) -> Content
    @State private var stack: [ATVMenuPage917] = []
    @Environment(\.pm917) private var m

    var body: some View {
        ViewThatFits(in: .vertical) {
            stackBody
            ScrollView(.vertical, showsIndicators: false) { stackBody }
                .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: m.menuW)
        .atvGlass917(RoundedRectangle(cornerRadius: m.radius, style: .continuous),
                     tint: .black.opacity(0.35))
        .foregroundStyle(.white)
    }

    private var stackBody: some View {
        VStack(alignment: .leading, spacing: 0) {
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
                }.buttonStyle(.plain)
                page.content()
            } else {
                content { p in withAnimation(.snappy) { stack.append(p) } }
            }
        }
        .padding(.vertical, 8)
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
        ATVGlassMenu917 { push in
            ATVMenuHeader917(title: "弹幕", toggle: $vm.danmakuEnabled)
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
        ATVGlassMenu917 { _ in
            ATVMenuHeader917(title: "倍速")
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
        ATVGlassMenu917 { push in
            ATVMenuHeader917(title: "字幕")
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
        ATVGlassMenu917 { push in
            ATVMenuHeader917(title: "AI 字幕")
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
        ATVGlassMenu917 { _ in
            ATVMenuHeader917(title: "音频")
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
        ATVGlassMenu917 { _ in
            ATVMenuHeader917(title: "定时关闭")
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
        ATVGlassMenu917 { _ in
            ATVMenuHeader917(title: "跳过片头片尾")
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
                        if let id = vm.currentEpisode?.id { proxy.scrollTo(id, anchor: .leading) }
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
        }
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
                    AsyncImage(url: ep.thumbnailURL ?? ep.backdropURL ?? ep.posterURL) {
                        $0.resizable().scaledToFill()
                    } placeholder: { Color.white.opacity(0.08) }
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
                            AsyncImage(url: episode.thumbnailURL ?? episode.backdropURL
                                       ?? episode.posterURL) {
                                $0.resizable().scaledToFill()
                            } placeholder: { Color.white.opacity(0.08) }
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
