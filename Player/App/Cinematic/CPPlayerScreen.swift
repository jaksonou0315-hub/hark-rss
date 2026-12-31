import SwiftUI
import UIKit

// MARK: - 影视全屏播放页（917 起 ATV 风格控制层/玻璃菜单/选集标签/下一集卡，ATVPlayer917.swift）
// 画面层仍是 Hark 内核自己的视图（VideoSurface：VLC / MPV / AVPlayerLayer）。
// Hark 原有的手势（双击快进退 / 长按倍速 / 左右滑亮度音量 / 上滑下一集 / 双指字幕位置 / 捏合填充）、
// 进度记忆、锁屏遥控（PlaybackFocus）、画中画、自动下一集、片头片尾跳过、AI 实时字幕、系统翻译、弹幕都接在这里。

struct CPPlayerScreen: View {
    @StateObject private var vm: CPPlayerViewModel
    @ObservedObject private var subStyle888 = SubtitleStyle.shared   // 888 副字幕字号跟随样式设置，改样式即刷新
    @Environment(\.dismiss) private var dismiss
    let onNext: (PlayRequest) -> Void

    /// 切集 / 换内核时新页面接手，旧页面消失时不要把屏幕转回竖屏
    static var switching = false
    static var slideIn = false

    @State private var swipeY: CGFloat = 0
    @State private var didOrient = false
    @State private var longActive = false
    @State private var longLocked = false
    @State private var rateBeforeLong: Float = 1
    @State private var longSpeed: Double = 2
    @State private var subPosStart: Double = 100

    // 818 面板内状态上提：横竖旋转容器重建（竖屏 sheet ↔ 横屏浮动）不重置
    // 820 H14 单一呈现枚举编排：二级 sheet / 竖屏侧面板 sheet / 弹幕 cover 共用
    // presented820 一个状态源，互斥由构造保证（原两 sheet + cover 三个独立状态
    // 同层呈现会被系统吞、靠延时排队）。弹幕保留 fullScreenCover 形态（布局数值
    // 不变），只与 sheet 共用同一枚举状态；sheet 走单一 sheet(item:)。
    @State private var presented820: Presented820?
    @State private var lastDismissed820: Presented820?   // onDismiss 无 item 参数，靠它认领
    @State private var returnMenu917: ATVMenu917?         // 917 二级 sheet 关后恢复 ATV 菜单
    @State private var queue820: [PendingSecondary818] = []   // 820 排队 FIFO，原单 pending 会被后来的覆盖丢失
    @State private var fallbackTask820: Task<Void, Never>?    // 820 兜底延时任务，可取消（原延时无取消）
    // 820 CPWorkspaces 内部状态上提：旋转容器重建不丢
    @State private var subtitleCenterQuery820 = ""
    // 983 缓冲中点暂停的意图闩：缓冲时引擎 isPlaying=false，vm.togglePlayback
    // 只会再发 play（暂停不了、缓冲完照样播）。闩住后直接 engine.pause()，
    // 中央钮改显播放图标；原生内核无 controller，靠 isPlaying 变化兜底暂停。
    @State private var bufferPause983 = false
    @State private var nextCardDismissed917: String?      // 917 看完片尾后本集不再弹下一集卡
    @State private var voiceOver1017 = UIAccessibility.isVoiceOverRunning   // 1017 M5 旁白态（锁定常驻解锁钮/不自动隐藏）

    private enum Presented820: Identifiable, Equatable {
        case secondary(CPSheet)
        case danmakuCover
        var id: String {
            switch self {
            case .secondary(let s): return "secondary-" + s.id
            case .danmakuCover: return "danmakuCover"
            }
        }
    }
    // 1012 截图按钮开关改由 ATVControls917 顶栏读（ctl.shotButton 键不变）
    @AppStorage("ctl.btnSkipMarks") private var btnSkipMarks851 = true   // 851 跳过提示 pill 开关（1017 设置改名，只管 pill）
    @AppStorage("ctl.rotateButton") private var rotateButton1013 = true // 1013 右中转屏钮跟随（操控设置「显示转屏按钮」，存储键沿用，原只管画面设置子页转屏行）

    private enum PendingSecondary818 {
        case sheet(CPSheet)
        case danmakuCover
    }

    @AppStorage("ctl.fwd") private var fwdStep = 10
    @AppStorage("ctl.back") private var backStep = 10
    @AppStorage("ctl.dtCenter") private var dtCenter = "play"     // play | none
    @AppStorage("ctl.dtSides") private var dtSides = "seek"       // seek | play | none
    @AppStorage("ctl.swipeLevels") private var swipeLevels = true
    @AppStorage("ctl.pinch") private var pinchZoom = true
    @AppStorage("ctl.lockGestures") private var lockGestures = true
    @AppStorage("ctl.longPress") private var longPressOn = true
    @AppStorage("ctl.longRate") private var longRate = 2.0
    @AppStorage("ctl.longSlide") private var longSlide = true
    @AppStorage("ctl.longLock") private var longLockOn = true
    @AppStorage("ctl.longRestore") private var longRestore = "prev"  // prev | one
    @AppStorage("av.followVideo") private var followVideo = true

    /// 入口用：PlayerController（VLC / MPV / AVEngine）
    init(request: PlayRequest, onNext: @escaping (PlayRequest) -> Void = { _ in }) {
        _vm = StateObject(wrappedValue: CPPlayerViewModel(backend: CPControllerBackend(PlayerController(request))))
        self.onNext = onNext
    }

    // 1017 M11 无调用的 init(backend:) 已删（全仓零调用，入口只走 init(request:)）

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()

                // 840 画面比例真接：强制比例时容器按目标比例居中（内核拉伸铺满）。
                // 1013 面板 ⟳ 视频画面 90° 旋转已删（用户「面板里的旋转删掉」），
                // 容器不再宽高互换/rotationEffect
                VideoSurface(view: vm.backend.videoView)
                    .frame(width: videoFrame840(geometry.size).width,
                           height: videoFrame840(geometry.size).height)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2 + swipeY)

                if let c = vm.controller { PipPlaceholder873(c: c) }   // 873 PiP 接管时主画面占位，不双画面

                gestureLayer
                    .ignoresSafeArea()
                    // 1017 M5 手势层无障碍：旁白可聚焦整幅画面，双击/自定动作
                    // 显示控制（锁定态直接解锁），不再只能靠看不见的手势唤出
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("播放画面")
                    .accessibilityHint("双击\(a11yActionName1017)")
                    .accessibilityAction { performA11y1017() }
                    .accessibilityAction(named: Text(a11yActionName1017)) { performA11y1017() }

                if swipeY < -20 {
                    VStack {
                        Spacer()
                        Label(!vm.backend.hasNext ? "没有下一集了" : (swipeY < -120 ? "松手播放下一集" : "上滑播放下一集"), systemImage: "chevron.up")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .glass(in: Capsule(), tint: .black.opacity(0.18))
                            .padding(.bottom, 40)
                    }
                    .allowsHitTesting(false)
                }

                if vm.danmakuEnabled {
                    CPDanmakuLayer(store: vm.danmaku, vm: vm)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                if let c = vm.controller {
                    LiveCaptionOverlay(captioner: c.captioner, controlsVisible: vm.controlsVisible && !vm.locked)
                    if !c.secondaryLine.isEmpty {
                        VStack {
                            Text(c.secondaryLine)
                                .font(.system(size: c.secondaryFontSize888, weight: .semibold))   // 888 与普通播放页同口径，不再固定 17
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .shadow(color: .black.opacity(0.9), radius: 2)
                                .padding(.horizontal, 60)
                                .padding(.top, vm.controlsVisible ? 84 : 16)
                            Spacer()
                        }
                        .allowsHitTesting(false)
                    }
                }

                if let h = vm.levelHUD {
                    Text(h)
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .glass(in: Capsule(), tint: .black.opacity(0.18))
                        .allowsHitTesting(false)
                }

                if longActive {
                    VStack {
                        HStack(spacing: 6) {
                            Image(systemName: longLocked ? "lock.fill" : "forward.fill")
                            Text("\(longSpeed, specifier: "%g")× 快进\(longLocked ? "（已锁定，点按恢复）" : "")")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .glass(in: Capsule(), tint: .black.opacity(0.18))
                        .padding(.top, 24)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }

                // 917 ATV 控制层：抽屉打开时整体隐藏，玻璃菜单/选集标签在控制层内
                // 1016 三点更多面板整删，控制层不再有 onMore
                if vm.controlsVisible && !vm.locked && vm.activePanel == nil {
                    ATVControls917(vm: vm, backStep: backStep, fwdStep: fwdStep,
                                   bufferPause983: bufferPause983,
                                   onToggle983: { togglePlayback983() },
                                   onClose: { close() })
                        .transition(.opacity)
                }

                // 917 片尾下一集倒计时卡（右下，包数值；看完片尾本集不再弹）
                if vm.showNextCard917, let next = vm.nextEpisode917,
                   nextCardDismissed917 != vm.currentEpisode?.id {
                    ATVNextEpisodeCard917(
                        episode: next,
                        onPlay: { vm.backend.playNext() },
                        onWatchCredits: {
                            withAnimation { nextCardDismissed917 = vm.currentEpisode?.id }
                        })
                        // 片尾卡与控制层同 pad 判定（手机横屏不吃 iPad 指标，iPad 分屏一致）
                        .environment(\.pm917, PM917())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(PM917().margin)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }

                // 1011 锁屏钮移播放页左边中间（用户确认）：原只在三点面板里有
                // 锁定格、锁定后左中出 52 解锁钮；现锁/解锁同一钮同位置——
                // 未锁显开锁图标点按锁定，锁定显闭锁图标点按解锁。尺寸同
                // 1007 右下钮口径（手机 36/图标15、iPad 44/图标18），左距
                // 控制层边距 28 与安全区取大，垂直居中（ZStack 居中）。
                // 显隐随控制层：未锁定时 controlsVisible 才显、自动隐藏跟随
                // 收起不常驻遮画面；锁定时点画面唤出 controlsVisible 即可点
                // 解锁（原解锁钮口径）。抽屉面板与选集展开时不显，不压
                // 面板与选集标签行。
                // 1017 M2 菜单开时藏左锁钮（原照常显，压在菜单同侧抢点/抢焦点）；
                // M5 VoiceOver+锁定常驻可聚焦解锁钮（控件被手动收起也不消失，
                // 旁白用户不靠手势也能解锁；自动隐藏在 VM 侧已对旁白停用）。
                if (vm.controlsVisible || (vm.locked && voiceOver1017))
                    && vm.activePanel == nil && !vm.showEpisodes917 && vm.atvMenu917 == nil {
                    let pm1011 = PM917(phone1007: !Device.isPad)
                    HStack {
                        RoundGlassButton917(symbol: vm.locked ? "lock.fill" : "lock.open",
                                            label983: vm.locked ? "解锁" : "锁定屏幕") {
                            if vm.locked {
                                vm.locked = false
                                vm.showControls()
                            } else {
                                vm.atvMenu917 = nil
                                vm.locked = true
                                vm.controlsVisible = true
                                vm.scheduleAutoHide()
                            }
                        }
                        .environment(\.pm917, pm1011)
                        // 1017 M10 命中44已在 RoundGlassButton917 内补（原外层 hit44(4) 撤，防双扩）
                        .padding(.leading, max(pm1011.margin, CPLayout.safeInsets.left))
                        Spacer()
                    }
                    .foregroundStyle(.white)
                    .transition(.opacity)
                }

                // 1013 屏幕旋转钮放右边中间（用户确认）：原横竖切换只在画面
                // 设置子页一行（仅手机），现右中圆钮直达，复用 vm.rotate()
                // 同一逻辑（toggle landscape + applyOrientation：横屏点→竖屏、
                // 竖屏点→横屏强制，974 口径）。只手机显：iPad 方向跟系统
                // （OrientationLock.mask=.all、set 直接 return，974 不强制），
                // 钮点了转不了界面，不做假钮。尺寸同 1011 左中锁钮口径
                // （手机 36/图标15），右距控制层边距 28 与安全区取大，垂直
                // 居中。显隐随控制层，锁定/面板/选集/五菜单展开时不显
                // （菜单右侧锚定、钮在右中会压菜单；锁定下只留解锁钮）。
                // 操控设置「显示转屏按钮」只管本右中钮显隐（1017 M6：关掉后
                // 画面设置抽屉里仍有转屏行兜底，不再无处转屏）。
                if !Device.isPad && rotateButton1013 && vm.controlsVisible && !vm.locked
                    && vm.activePanel == nil && !vm.showEpisodes917 && vm.atvMenu917 == nil {
                    let pm1013 = PM917(phone1007: true)
                    HStack {
                        Spacer()
                        RoundGlassButton917(symbol: vm.landscape ? "iphone.gen3" : "iphone.gen3.landscape",
                                            label983: vm.landscape ? "切换为竖屏" : "切换为横屏") {
                            vm.atvMenu917 = nil
                            vm.rotate()
                        }
                        .environment(\.pm917, pm1013)
                        // 1017 M10 命中44已在 RoundGlassButton917 内补（原外层 hit44(4) 撤，防双扩）
                        .padding(.trailing, max(pm1013.margin, CPLayout.safeInsets.right))
                    }
                    .foregroundStyle(.white)
                    .transition(.opacity)
                }

                // 851 操控设置「跳过提示按钮」关掉时不显示跳过 pill（自动跳过/顶栏标记菜单不受影响）
                if btnSkipMarks851, let c = vm.controller, let sk = c.activeSkip, !vm.locked, vm.activePanel == nil, !vm.showNextCard917 {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            CPActionPill(symbol: "forward.end.fill", title: sk.label) { c.skipActive() }
                        }
                        .foregroundStyle(.white)
                        .padding(.trailing, 42)
                        .padding(.bottom, vm.controlsVisible ? 150 : 42)
                    }
                    .transition(.opacity)
                }

                if let panel = vm.activePanel {
                    // 917 抽屉只剩字幕搜索中心/画面设置（1010 播放信息已删），点空白关闭
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { vm.closePanel() }
                    drawer(panel, size: geometry.size)
                        .transition(.move(edge: .bottom))
                }

                // 1016 更多面板整删：跳过片头片尾迁右上菜单，三点钮同删

                // 975 缓冲提示并入中央播放钮转圈（ATVControls917）；控件隐藏时只留同尺寸中央转圈钮，忙碌仍可见
                // 983 菜单/选集开着时中央三钮被收起，原条件只看 controlsVisible
                // 导致转圈完全看不见（忙碌不可见）；补菜单/选集判定。锁定/面板
                // 开着时只显不点（不绕过锁、不挡面板），其余可点真暂停。
                if vm.isLoading && !bufferPause983 && !vm.hasError
                    && !(vm.controlsVisible && !vm.locked && vm.activePanel == nil
                         && vm.atvMenu917 == nil && !vm.showEpisodes917) {
                    let spinner983 = ProgressView().tint(.white).scaleEffect(1.3)
                        .frame(width: PM917().playD, height: PM917().playD)
                        .glass(in: Circle(), tint: .black.opacity(0.18))
                    if vm.locked || vm.activePanel != nil {
                        spinner983.allowsHitTesting(false)
                    } else {
                        Button { togglePlayback983() } label: { spinner983 }
                            .buttonStyle(.plain)
                            .accessibilityLabel("缓冲中，点按暂停")
                    }
                }

                if let message = vm.statusMessage {
                    // 975 「已从…继续播放」放顶部，其余提示仍在底部
                    let resumeTop975 = message.hasPrefix("已从 ") || message.contains("，已从 ")
                    // 983 底距按真实底块高：竖屏多一行六钮、选集展开多一排卡，
                    // 原固定 170 会压住钮行/集卡；锁定/面板时底块不在，不用抬高。
                    // 顶部提示遇副字幕（同在顶部）再下移避让，不叠字。
                    let bottomPad983: CGFloat = (vm.controlsVisible && !vm.locked && vm.activePanel == nil)
                        ? (geometry.size.height > geometry.size.width ? 232 : 170)
                            + (vm.showEpisodes917 ? 160 : 0)
                        : 28
                    let topPad983: CGFloat = (vm.controller?.secondaryLine.isEmpty == false) ? 112 : 64
                    VStack {
                        if !resumeTop975 { Spacer() }
                        Text(message)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2).minimumScaleFactor(0.85)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .glass(in: Capsule(), tint: .black.opacity(0.18))
                            .contentShape(Capsule())
                            // 983 点按只挂胶囊本身（原挂整列）；错误提示点按
                            // 唤出控件找关闭钮，不再点了没反应
                            .onTapGesture {
                                if vm.backend.errorText == nil { vm.statusMessage = nil }
                                else { vm.showControls() }
                            }
                            .padding(.bottom, resumeTop975 ? 0 : bottomPad983)
                            .padding(.top, resumeTop975 ? topPad983 : 0)
                            .padding(.horizontal, 40)
                        if resumeTop975 { Spacer() }
                    }
                    .transition(.move(edge: resumeTop975 ? .top : .bottom).combined(with: .opacity))
                    .task(id: message) {
                        // Hark 的提示 2.2 秒后自动收起；播放错误一直留着（用左上角 X 关闭）
                        guard vm.backend.errorText == nil else { return }
                        try? await Task.sleep(nanoseconds: 2_200_000_000)
                        if vm.statusMessage == message { withAnimation { vm.statusMessage = nil } }
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .coordinateSpace(name: CPLayout.space)
            .animation(.snappy(duration: 0.3), value: vm.activePanel)   // 815 面板进出 snappy0.3
            .animation(.easeInOut(duration: 0.2), value: vm.controlsVisible)
            .onAppear {
                vm.screenSize = geometry.size
            }
            .onChange(of: geometry.size) { _, v in
                vm.screenSize = v
                // 785 跟随旋转转到竖屏/横屏后同步 landscape，画面设置里的旋转行文案/下一次旋转方向才对
                if !Device.isPad, v.width > 0, v.height > 0 { vm.landscape = v.width >= v.height }
                vm.applyDisplay840(screen: v)
            }
        }
        .ignoresSafeArea()
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .modifier(CPTranslationHost(controller: vm.controller))
        .task {
            vm.backend.onSwitch = { r in CPPlayerScreen.switching = true; onNext(r) }
            await vm.backend.start()
            vm.scheduleAutoHide()
        }
        .task(id: vm.danmakuEnabled) { vm.danmaku.prepare904(vm.backend.request); if vm.danmakuEnabled { await vm.danmaku.load(vm.backend.request) } }   // 904 关着也记文件，搜索选源不丢
        .onAppear {
            if CPPlayerScreen.slideIn {
                CPPlayerScreen.slideIn = false
                swipeY = max(UIScreen.main.bounds.height, 400)
                withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { swipeY = 0 }
            }
            vm.landscape = true
            if !CPPlayerScreen.switching { vm.applyOrientation() }   // 785 进页先横屏，跟随旋转开着之后转手机跟着转
            // 旧页面的 onDisappear 可能晚于新页面的 onAppear（换内核 / 下一集）：稍后再清标记
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { CPPlayerScreen.switching = false }
            vm.scheduleAutoHide()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // 切回 App 后保持原来的方向，并重新铺一次画面（785 跟随旋转开着时不强制，跟设备当前方向）
            vm.applyOrientation(force: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { vm.applyDisplay840(screen: vm.screenSize) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.voiceOverStatusDidChangeNotification)) { _ in
            // 1017 M5 旁白中途开启：立即唤出控件且不再自动隐藏（VM scheduleAutoHide 守卫）
            voiceOver1017 = UIAccessibility.isVoiceOverRunning
            if voiceOver1017 { vm.controlsVisible = true }
        }
        .onDisappear {
            fallbackTask820?.cancel()   // 820 兜底延时任务随页面走，不在已关页面上弹/恢复
            vm.cancelSleep840()
            vm.backend.stop()
            if !CPPlayerScreen.switching { OrientationLock.exitFullscreen974() }   // 974 退出恢复竖屏（含重试）
        }
        .onChange(of: vm.danmaku.manualNotice933) { _, note933 in
            // 933 手动选弹幕源结果弹提示，不再后台无声（菜单/搜索页关了也看得到）
            if let note933 { vm.statusMessage = note933 }
        }
        .onChange(of: vm.ended) { _, ended in
            guard ended, !CPPlayerScreen.switching else { return }
            // 840 播完本集定时：停在片尾不退页，定时档复位
            if vm.moreState840.sleepTimer == .endOfEpisode {
                vm.finishSleepAtEnd840()
            } else { close() }
        }
        // 840 状态落真实功能（跳过/比例/定时，1016 面板整删后入口在右上菜单与画面设置）
        .onChange(of: vm.moreState840) { old, new in vm.applyMoreState840(old: old, new: new) }
        .onChange(of: vm.hasError) { _, e in
            if e { vm.controlsVisible = true; bufferPause983 = false }
        }
        .onChange(of: vm.isPlaying) { _, playing983 in
            guard playing983 else { return }
            // 983 原生内核/断流重开不理暂停意图闩：真播起来立刻暂停兜底
            if bufferPause983 { vm.togglePlayback(); return }
            // 983 长缓冲期间控件一直亮（自动隐藏只在播放时排），缓冲完
            // 开播后补排自动隐藏，不再一直挂着（菜单/面板开着时内部自守）
            if vm.controlsVisible { vm.scheduleAutoHide() }
        }
        .onChange(of: vm.currentTime) { _, t in
            guard !didOrient, t > 0.3 else { return }
            didOrient = true
            vm.applyDisplay840(screen: vm.screenSize)
            let d = vm.backend.videoDims
            if followVideo, d.height > d.width * 1.05, d.width > 0 { vm.landscape = false; vm.applyOrientation() }
        }
        // 818 二级呈现拦截：面板内行只置 vm.sheet/showDanmakuSearch，这里统一编排呈现层级
        .onChange(of: vm.sheet) { _, s in
            guard let s else { return }
            vm.sheet = nil
            presentSecondary818(.sheet(s))
        }
        .onChange(of: vm.showDanmakuSearch) { _, show in
            guard show else { return }
            vm.showDanmakuSearch = false
            presentSecondary818(.danmakuCover)
        }
        // 1016 原打开更多面板时 refreshMoreState840，改跳过菜单打开时读（ATV 顶栏）
        // 820 单一 sheet(item:)：二级 sheet 与弹幕 cover 共用呈现槽，互斥不吞
        .sheet(item: sheetBinding820, onDismiss: { presentedDismissed820() }) { presented in
            switch presented {
            case .secondary(let s):
                CPSheetContent(kind: s, vm: vm).sheetSize623(.fixed)
            case .danmakuCover:
                EmptyView()   // 弹幕走下方 cover，不进 sheet 槽
            }
        }
        .fullScreenCover(isPresented: danmakuCoverBinding820, onDismiss: { presentedDismissed820() }) {
            DanmakuSearchView(store: vm.danmaku) { vm.danmakuEnabled = true }
        }
    }

    // MARK: 820 二级呈现编排（H14 单枚举）

    /// 820 sheet 槽绑定：只映射 secondary；用户下滑关闭回调 nil 时在此认领
    private var sheetBinding820: Binding<Presented820?> {
        Binding(
            get: {
                guard let presented820 else { return nil }
                switch presented820 {
                case .secondary: return presented820
                case .danmakuCover: return nil
                }
            },
            set: { v in
                if let v { presented820 = v } else { dismissPresented820() }
            }
        )
    }
    private var danmakuCoverBinding820: Binding<Bool> {
        Binding(
            get: { presented820 == .danmakuCover },
            set: { v in
                if v { presented820 = .danmakuCover } else { dismissPresented820() }
            }
        )
    }

    private func dismissPresented820() {
        guard let cur = presented820 else { return }
        lastDismissed820 = cur
        presented820 = nil
    }

    /// 820 兜底延时（sheet onDismiss 万一不来时自解）：新调度/离页取消旧的
    private func scheduleFallback820(_ action: @escaping @MainActor () -> Void) {
        fallbackTask820?.cancel()
        fallbackTask820 = Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.6))
            guard !Task.isCancelled else { return }
            fallbackTask820 = nil
            action()
        }
    }

    private func presentSecondary818(_ pending: PendingSecondary818) {
        // 917 二级页从 ATV 菜单打开：先收菜单记恢复位，关后恢复
        if let menu = vm.atvMenu917 {
            returnMenu917 = menu
            vm.atvMenu917 = nil
        }
        guard presented820 == nil, queue820.isEmpty else {
            queue820.append(pending)
            if presented820 == nil {
                scheduleFallback820 { drainQueue820() }
            }
            return
        }
        showSecondary818(pending)
    }

    private func showSecondary818(_ pending: PendingSecondary818) {
        switch pending {
        case .sheet(let s): presented820 = .secondary(s)
        case .danmakuCover: presented820 = .danmakuCover
        }
    }

    /// 820 呈现槽空了：先接续排队的二级页，队列空了才恢复 ATV 菜单
    private func drainQueue820() {
        guard presented820 == nil else { return }
        if !queue820.isEmpty {
            showSecondary818(queue820.removeFirst())
            return
        }
        guard let menu = returnMenu917 else { return }
        returnMenu917 = nil
        vm.controlsVisible = true
        vm.atvMenu917 = menu
    }

    private func presentedDismissed820() {
        lastDismissed820 = nil
        fallbackTask820?.cancel(); fallbackTask820 = nil
        drainQueue820()
    }

    // MARK: 抽屉容器（917 只剩搜索中心/画面两件，1010 播放信息已删）

    /// (a) 底部升起抽屉：固定高 = 屏高 45%（横屏）/ 50%（竖屏），左右 16，顶部圆角 22，贴底边，不盖画面上半部。
    /// 选集抽屉上方带一条进度条（控制层其余部分隐藏）。
    private func drawer(_ panel: CPPlayerPanel, size: CGSize) -> some View {
        let ins = CPLayout.safeInsets
        let shape = UnevenRoundedRectangle(topLeadingRadius: CPLayout.drawerCorner, topTrailingRadius: CPLayout.drawerCorner, style: .continuous)
        // 内容避开灵动岛 / 圆角屏与 Home 条（外边距 16 + 内边距 16 不够时再补）
        let extraL = max(0, ins.left - CPLayout.drawerSideInset - CPLayout.padding)
        let extraR = max(0, ins.right - CPLayout.drawerSideInset - CPLayout.padding)
        let extraB = max(0, ins.bottom - CPLayout.padding)
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            CPPanelView(vm: vm, panel: panel,
                        subtitleCenterQuery820: $subtitleCenterQuery820)
                .padding(.leading, extraL)
                .padding(.trailing, extraR)
                .padding(.bottom, extraB)
                .frame(maxWidth: .infinity)
                .frame(height: CPLayout.drawerHeight(size), alignment: .top)
                .glass(in: shape, tint: .black.opacity(0.22))
                .overlay(shape.stroke(.white.opacity(0.12), lineWidth: 1))
                .clipShape(shape)
                .padding(.horizontal, CPLayout.drawerSideInset)
        }
        .frame(width: size.width, height: size.height)
    }

    /// 840 视频容器尺寸：强制比例按目标比例适配可用区（1013 画面旋转已删，不再宽高互换）
    private func videoFrame840(_ size: CGSize) -> CGSize {
        let avail = size
        guard let ratio = vm.moreState840.aspect.forcedRatio840, avail.width > 0, avail.height > 0 else {
            return avail
        }
        if avail.width / avail.height > ratio {
            return CGSize(width: avail.height * ratio, height: avail.height)
        }
        return CGSize(width: avail.width, height: avail.width / ratio)
    }

    // MARK: gestures (Hark GestureLayer；单击 = Phase3 的点按逻辑)

    /// 1017 M5 手势层无障碍动作名（随状态：解锁/关面板/关菜单/隐藏/显示控制）
    private var a11yActionName1017: String {
        if vm.locked { return "解锁" }
        if vm.activePanel != nil { return "关闭面板" }
        if vm.atvMenu917 != nil || vm.showEpisodes917 { return "关闭菜单" }
        return vm.controlsVisible ? "隐藏控制" : "显示控制"
    }
    /// 1017 M5 旁白动作执行：锁定态直接解锁并唤出控件，其余同点按逻辑
    private func performA11y1017() {
        if vm.locked {
            vm.locked = false
            vm.showControls()
            return
        }
        handleTap1017()
    }
    /// 单击逻辑（手势 onTap 与旁白动作共用一份，1017 抽出）
    private func handleTap1017() {
        if longLocked { endLong(force: true); return }
        if vm.locked {
            if vm.controlsVisible { vm.controlsVisible = false } else { vm.showControls() }
            return
        }
        if vm.activePanel != nil {
            vm.closePanel()
        } else if vm.atvMenu917 != nil || vm.showEpisodes917 {
            // 1008 选集滑出与滑入统一 spring，不生硬不多套打架
            withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) {
                vm.atvMenu917 = nil; vm.showEpisodes917 = false
            }
            vm.scheduleAutoHide()
        } else if vm.controlsVisible {
            withAnimation(.easeOut(duration: 0.22)) { vm.controlsVisible = false }
        } else {
            withAnimation(.easeIn(duration: 0.22)) { vm.showControls() }
        }
    }

    private var gestureLayer: some View {
        GestureLayer(
            onTap: { handleTap1017() },
            onDoubleTap: { z in
                if vm.locked && !lockGestures { vm.showControls(); return }
                let act = z == .center ? (dtCenter == "play" ? "play" : "none") : dtSides
                switch act {
                case "play":
                    togglePlayback983()
                    vm.statusMessage = (vm.isPlaying && !bufferPause983) ? "播放" : "暂停"
                case "seek":
                    if z == .left { vm.skip(Double(-backStep)); vm.statusMessage = "后退 \(backStep) 秒" }
                    else if z == .right { vm.skip(Double(fwdStep)); vm.statusMessage = "快进 \(fwdStep) 秒" }
                    else { vm.showControls() }
                default:
                    vm.showControls()
                }
            },
            onLongBegan: {
                guard longPressOn, !(vm.locked && !lockGestures), vm.isPlaying else { return }
                if longLocked { return }
                rateBeforeLong = vm.playbackRate
                longSpeed = longRate
                vm.backend.setRate(Float(longSpeed))
                longActive = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            },
            onLongMoved: { d in
                guard longActive, !longLocked else { return }
                if longLockOn, d.height < -70 { longLocked = true; UIImpactFeedbackGenerator(style: .medium).impactOccurred(); return }
                if longSlide {
                    let steps = (d.width / 40).rounded()
                    let v = min(4, max(1.25, longRate + Double(steps) * 0.25))
                    if v != longSpeed { longSpeed = v; vm.backend.setRate(Float(v)) }
                }
            },
            onLongEnded: { if !longLocked { endLong(force: false) } },
            onPan: { began, left, dy, ended in
                guard swipeLevels, !vm.locked else { return }
                if ended { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { vm.levelHUD = nil }; return }
                if began { return }
                if left {
                    SystemLevels.brightness += dy
                    vm.levelHUD = "☀︎ 亮度 \(Int(SystemLevels.brightness * 100))%"
                } else {
                    SystemLevels.volume += Float(dy)
                    vm.levelHUD = "音量 \(Int(SystemLevels.volume * 100))%"
                }
            },
            onSwipe: { dy, ended in
                guard !vm.locked else { return }
                if !ended { swipeY = min(0, dy); return }
                if dy < -120, vm.backend.hasNext {
                    withAnimation(.easeIn(duration: 0.25)) { swipeY = -max(vm.screenSize.height, 400) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { CPPlayerScreen.slideIn = true; vm.backend.playNext() }
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { swipeY = 0 }
                }
            },
            onTwoFingerPan: { began, dy, ended in
                guard !vm.locked, let c = vm.controller else { return }
                let st = SubtitleStyle.shared
                if began { subPosStart = st.position; return }
                let v = max(0, min(100, subPosStart + Double(dy) * 100))
                if !c.engine.setSubPosition(v) {
                    if ended { vm.statusMessage = "当前内核不支持调整字幕位置" }
                    return
                }
                if ended { st.position = v; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { vm.levelHUD = nil } }
                else { vm.levelHUD = "字幕位置 " + (v >= 99.5 ? "底部" : v <= 0.5 ? "顶部" : "\(Int(v))%") }
            },
            onPinch: { scale, ended in
                guard pinchZoom, !vm.locked, ended else { return }
                if scale > 1.12 { vm.setFill(1); vm.statusMessage = "填充屏幕" }
                else if scale < 0.9 { vm.setFill(0); vm.statusMessage = "适应屏幕" }
            })
    }

    private func endLong(force: Bool) {
        guard longActive else { return }
        longActive = false
        longLocked = false
        vm.backend.setRate(longRestore == "one" ? 1 : rateBeforeLong)
    }

    /// 983 中央钮/双击统一入口：缓冲中点按真暂停、再点真恢复。
    /// 非缓冲走原 vm.togglePlayback 不变。
    private func togglePlayback983() {
        guard vm.isLoading && !vm.isPlaying && !vm.hasError else {
            bufferPause983 = false
            vm.togglePlayback()
            return
        }
        if bufferPause983 {
            // 恢复：controller 路径直接 engine.play（toggle 在缓冲态只会
            // 发 play 本也对，但 isPlaying 乐观翻转会与闩打架）；原生路径
            // toggle 即 playImmediately，照走。
            bufferPause983 = false
            if let c = vm.controller { c.engine.play(); vm.scheduleAutoHide() }
            else { vm.togglePlayback() }
        } else {
            bufferPause983 = true
            // MPV 置 pause 标志/VLC wantPlay=false/AV pause：缓冲完不自动播。
            // 原生内核无 controller，靠 onChange(isPlaying) 兜底（可能短暂出声）。
            vm.controller?.engine.pause()
            vm.controller?.saveResumeNow()
            vm.controlsVisible = true   // 暂停态控件常亮，同 vm.togglePlayback 暂停分支
            if vm.backend.errorText == nil { vm.statusMessage = "已暂停" }
        }
    }

    private func close() {
        vm.backend.stop()
        OrientationLock.leavePlayer { dismiss() }
    }
}

/// 系统翻译需要挂在播放页上的 translationTask（只有 PlayerController 路径有）
struct CPTranslationHost: ViewModifier {
    let controller: PlayerController?
    @ViewBuilder func body(content: Content) -> some View {
        if let c = controller {
            content.modifier(TranslationHost(bridge: c.bridge))
        } else {
            content
        }
    }
}

/// Hark 真实弹幕（DanmakuStore + DanmakuLayerView）放在 Phase3 弹幕覆盖层的位置
struct CPDanmakuLayer: View {
    @ObservedObject var store: DanmakuStore
    @ObservedObject var vm: CPPlayerViewModel

    var body: some View {
        if !store.comments.isEmpty {
            DanmakuLayerView(comments: store.comments, timeMs: Int32(max(0, vm.currentTime) * 1000),
                             playing: vm.isPlaying, rate: vm.playbackRate)   // 1016 更多面板整删，弹幕不再因面板暂停
                .id(vm.danmakuLookKey)
                .padding(.top, vm.videoInset.height)
                .padding(.bottom, vm.videoInset.height)
                .ignoresSafeArea()
        }
    }
}

// 1011 CPCircleButton 已删：唯一调用点原锁定后解锁钮，改走 RoundGlassButton917 同右下钮口径

/// Phase3 actionPill（compact = 竖屏底栏横滑版：字号 / 内边距缩小，高度仍 44 保点击区，文字固定宽不截断）
struct CPActionPill: View {
    let symbol: String
    let title: String
    var active: Bool = false
    var compact: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            let pill = Label(title, systemImage: symbol)
                .font(.system(size: compact ? 12 : 13, weight: .medium))
                .lineLimit(1)
                .fixedSize(horizontal: compact, vertical: false)
                .padding(.horizontal, compact ? 11 : 15)
                .frame(height: compact ? 44 : 46)
            Group {
                if active {
                    pill.glass(in: Capsule(), tint: .white.opacity(0.2), interactive: true)
                } else {
                    pill.glass(in: Capsule(), interactive: true)
                }
            }
            .overlay(Capsule().stroke(.white.opacity(active ? 0.32 : 0.15), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
