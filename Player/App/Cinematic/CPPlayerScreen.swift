import SwiftUI
import UIKit

// MARK: - 1.23.255 影视全屏播放页：CinematicPlayer Phase3 界面（PlayerScreen.swift 照搬，类型加 CP 前缀）
// 画面层仍是 Hark 内核自己的视图（VideoSurface：VLC / MPV / AVPlayerLayer），控制层、面板、动画、自动隐藏照 Phase3。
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
    /// 1.23.261 菜单触发按钮的位置（控制层隐藏时保留上一次的值）
    @State private var anchors: [CPPlayerPanel: CGRect] = [:]

    // 818 面板内状态上提：横竖旋转容器重建（竖屏 sheet ↔ 横屏浮动）不重置
    @State private var panelTab818: SubtitleAudioPanel<AnyView, AnyView>.Tab = .subtitle
    @State private var episodeSeason818: String?
    @State private var episodePage818 = 0
    @State private var subtitleSearch818 = ""
    @State private var danmakuSearch818 = ""
    // 820 H14 单一呈现枚举编排：二级 sheet / 竖屏侧面板 sheet / 弹幕 cover 共用
    // presented820 一个状态源，互斥由构造保证（原两 sheet + cover 三个独立状态
    // 同层呈现会被系统吞、靠延时排队）。弹幕保留 fullScreenCover 形态（布局数值
    // 不变），只与 sheet 共用同一枚举状态；sheet 走单一 sheet(item:)。
    @State private var presented820: Presented820?
    @State private var lastDismissed820: Presented820?   // onDismiss 无 item 参数，靠它认领
    @State private var returnPanel818: CPPlayerPanel?
    @State private var queue820: [PendingSecondary818] = []   // 820 排队 FIFO，原单 pending 会被后来的覆盖丢失
    @State private var expectedRestore820: CPPlayerPanel?     // 820 恢复面板认领标记，替 restoringPanel 布尔+延时清（竞态）
    @State private var fallbackTask820: Task<Void, Never>?    // 820 兜底延时任务，可取消（原延时无取消）
    // 818 旋转互斥：竖→横时 sheet 收起动画期间先藏横屏浮动，sheet onDismiss 后再显，不双显
    @State private var wasPortrait818: Bool?
    @State private var floatingSuppressed818 = false
    // 820 CPWorkspaces 内部状态上提：旋转容器重建（竖 sheet ↔ 横浮动）不丢
    @State private var danmakuCenterQuery820 = ""
    @State private var subtitleCenterQuery820 = ""
    @State private var aiDraft820 = ""

    private enum Presented820: Identifiable, Equatable {
        case secondary(CPSheet)
        case sidePanel(CPPlayerPanel)
        case danmakuCover
        var id: String {
            switch self {
            case .secondary(let s): return "secondary-" + s.id
            case .sidePanel(let p): return "side-" + p.id
            case .danmakuCover: return "danmakuCover"
            }
        }
    }
    @AppStorage("ctl.btnSub") private var btnSub818 = true
    @AppStorage("ctl.btnAudio") private var btnAudio818 = true
    @AppStorage("ctl.shotButton") private var shotButton840 = true   // 840 更多面板截图格跟随操控设置
    @AppStorage("ctl.btnSkipMarks") private var btnSkipMarks851 = true   // 851 片头片尾按钮开关
    @AppStorage("ctl.nextButton") private var nextButton851 = true       // 851 更多面板上下集格跟随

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

    /// 任意内核适配器（如 CPNativeBackend 包 NativePlayerModel）
    init(backend: @escaping @autoclosure () -> CPPlaybackBackend, onNext: @escaping (PlayRequest) -> Void = { _ in }) {
        _vm = StateObject(wrappedValue: CPPlayerViewModel(backend: backend()))
        self.onNext = onNext
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()

                // 840 画面比例/旋转真接：强制比例时容器按目标比例居中（内核拉伸铺满），
                // 旋转 90/270 时容器宽高互换再转，画面仍铺满屏不留黑边溢出
                VideoSurface(view: vm.backend.videoView)
                    .frame(width: videoFrame840(geometry.size).width,
                           height: videoFrame840(geometry.size).height)
                    .rotationEffect(.degrees(Double(vm.moreState840.rotation)))
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2 + swipeY)

                if let c = vm.controller { PipPlaceholder873(c: c) }   // 873 PiP 接管时主画面占位，不双画面

                gestureLayer
                    .ignoresSafeArea()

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

                // 1.23.261 打开抽屉时控制层整体隐藏（选集抽屉上方单独留一条进度条）；
                // 打开菜单时只留顶栏 / 底栏做锚点，中间三键和进度条隐藏，不出现两层叠加
                if vm.controlsVisible && !vm.locked && vm.activePanel?.style != .drawer && !isSidePanel815(vm.activePanel) && vm.activePanel != .more {
                    CPControlLayer(vm: vm, backStep: backStep, fwdStep: fwdStep, menuOpen: vm.activePanel != nil, onClose: { close() })
                        .transition(.opacity)
                }

                if vm.locked && vm.controlsVisible {
                    HStack {
                        CPCircleButton(symbol: "lock.fill", size: 52) {
                            vm.locked = false
                            vm.showControls()
                        }
                        .accessibilityLabel("解锁")
                        .padding(.leading, 42)
                        Spacer()
                    }
                    .foregroundStyle(.white)
                    .transition(.opacity)
                }

                // 851 操控设置「片头片尾按钮」关掉时不显示跳过 pill（自动跳过不受影响）
                if btnSkipMarks851, let c = vm.controller, let sk = c.activeSkip, !vm.locked, vm.activePanel == nil {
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

                if let panel = vm.activePanel, panel != .more {
                    // 815 竖屏侧面板走底部 sheet（见下方 sheet 绑定），此处只画横屏右侧浮动与其余面板
                    // 818 floatingSuppressed818：竖→横 sheet 收起动画期间藏浮动，不双显
                    if !(isSidePanel815(panel) && geometry.size.height > geometry.size.width)
                        && !(isSidePanel815(panel) && floatingSuppressed818) {
                        Color.black.opacity(0.001)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture { vm.closePanel() }

                        if isSidePanel815(panel) {
                            HStack(spacing: 0) {
                                Spacer(minLength: 0)
                                // 818 窄窗（分屏/小窗）面板宽夹到屏宽-20，不溢出
                                sidePanel815(panel, width: min(340, max(0, geometry.size.width - 20)))
                            }
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        } else if panel.style == .drawer {
                            drawer(panel, size: geometry.size)
                                .transition(.move(edge: .bottom))
                        } else {
                            menu(panel, size: geometry.size)
                        }
                    }
                }

                // 840 更多面板（横屏右侧340 / 竖屏底部弹窗，点空白关闭）
                VideoMorePanel(
                    isPresented: Binding(
                        get: { vm.activePanel == .more },
                        set: { if !$0 { vm.closePanel() } }),
                    state: $vm.moreState840,
                    isLandscape: geometry.size.width >= geometry.size.height,
                    portraitMaxHeight840: min(640, geometry.size.height * 0.82),
                    landscapeWidth840: min(340, max(0, geometry.size.width - 20)),
                    showScreenshot840: shotButton840,
                    currentTime: { vm.currentTime },
                    onScreenshot: { vm.saveScreenshot840() },
                    onInfo: { vm.togglePanel(.source) },
                    onLock: { vm.locked = true; vm.controlsVisible = true },
                    onDanmakuSettings: { vm.togglePanel(.danmakuSettings) },
                    hasPrev840: vm.backend.hasPrev,
                    hasNext840: vm.backend.hasNext,
                    showEpisodeTiles851: nextButton851,
                    pipUnavailable851: !vm.pipAvailable851,
                    onPrev840: { vm.activePanel = nil; vm.backend.playPrev() },
                    onNext840: { vm.activePanel = nil; vm.backend.playNext() },
                    onDisplay840: { vm.togglePanel(.display) },
                    onPiP840: { vm.togglePiP840() }
                )

                if vm.isLoading {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.2)
                        .padding(22)
                        .glass(in: RoundedRectangle(cornerRadius: 18), tint: .black.opacity(0.18))
                }

                if let message = vm.statusMessage {
                    VStack {
                        Spacer()
                        Text(message)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .glass(in: Capsule(), tint: .black.opacity(0.18))
                            .padding(.bottom, 28)
                            .padding(.horizontal, 40)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture { vm.statusMessage = nil }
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
            .onPreferenceChange(CPAnchorKey.self) { v in
                // 偏好变化总在主线程回调；iOS 18 SDK 把这个回调标成 @Sendable，这里显式回到主 actor
                MainActor.assumeIsolated { anchors.merge(v) { $1 } }
            }
            .animation(.snappy(duration: 0.3), value: vm.activePanel)   // 815 面板进出 snappy0.3
            .animation(.easeInOut(duration: 0.2), value: vm.controlsVisible)
            .onAppear {
                vm.screenSize = geometry.size
                wasPortrait818 = geometry.size.height > geometry.size.width
            }
            .onChange(of: geometry.size) { _, v in
                vm.screenSize = v
                // 785 跟随旋转转到竖屏/横屏后同步 landscape，画面设置里的旋转行文案/下一次旋转方向才对
                if !Device.isPad, v.width > 0, v.height > 0 { vm.landscape = v.width >= v.height }
                vm.applyDisplay840(screen: v)
                // 818 横竖翻转互斥
                guard v.width > 0, v.height > 0 else { return }
                let portrait = v.height > v.width
                let was = wasPortrait818
                wasPortrait818 = portrait
                guard let was, was != portrait else { return }
                if was && !portrait, let p = vm.activePanel, isSidePanel815(p) {
                    // 竖→横：sheet 正在收起，先藏浮动，sheet onDismiss 后显示（兜底任务可取消）
                    floatingSuppressed818 = true
                    scheduleFallback820 { floatingSuppressed818 = false; drainQueue820() }
                }
                if !was && portrait, presented820 != nil, presented820 != .sidePanel(vm.activePanel ?? .more),
                   let p = vm.activePanel, isSidePanel815(p) {
                    // 横→竖且二级页开着：侧面板 sheet 不能在二级页下同层呈现，先收面板、关二级页后恢复
                    returnPanel818 = p
                    vm.activePanel = nil
                }
                syncSideSheet820()   // 820 旋转后侧面板 sheet 与方向对齐（横收竖显，二级开着时不抢）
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
        .task(id: vm.danmakuEnabled) { if vm.danmakuEnabled { await vm.danmaku.load(vm.backend.request) } }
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
        .onDisappear {
            fallbackTask820?.cancel()   // 820 兜底延时任务随页面走，不在已关页面上弹/恢复
            vm.cancelSleep840()
            vm.backend.stop()
            if !CPPlayerScreen.switching { OrientationLock.set(.portrait, force: .portrait) }
        }
        .onChange(of: vm.ended) { _, ended in
            guard ended, !CPPlayerScreen.switching else { return }
            // 840 播完本集定时：停在片尾不退页，定时档复位
            if vm.moreState840.sleepTimer == .endOfEpisode {
                vm.finishSleepAtEnd840()
            } else { close() }
        }
        // 840 更多面板状态落真实功能；打开时先读真实状态
        .onChange(of: vm.moreState840) { old, new in vm.applyMoreState840(old: old, new: new) }
        .onChange(of: vm.hasError) { _, e in if e { vm.controlsVisible = true } }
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
        // 818 新开面板定位（旋转/二级返回不走这里）：字幕/音频页签、选集季与当前集页
        .onChange(of: vm.activePanel) { _, panel in
            syncSideSheet820()
            // 820 恢复原面板的这次变化认领掉，不重置页签/季/页（原 restoringPanel 布尔靠延时清有竞态）
            if let panel, panel == expectedRestore820 { expectedRestore820 = nil; return }
            guard let panel else { return }
            switch panel {
            case .subtitleSettings: panelTab818 = .subtitle
            case .audio: panelTab818 = .audio
            case .episodes:
                var seen = Set<String>()
                let seasons = vm.episodes.map(\.season).filter { !$0.isEmpty && seen.insert($0).inserted }
                episodeSeason818 = seasons.count > 1 ? vm.currentEpisode?.season : nil
                let shown = seasons.count > 1
                    ? vm.episodes.filter { $0.season == episodeSeason818 }
                    : vm.episodes
                let idx = shown.firstIndex(where: { $0.id == vm.selectedEpisodeID }) ?? 0
                episodePage818 = idx / 25
            case .more: vm.refreshMoreState840()
            default: break
            }
        }
        // 820 单一 sheet(item:)：二级 sheet 与竖屏侧面板 sheet 同一呈现槽，互斥不吞
        .sheet(item: sheetBinding820, onDismiss: { presentedDismissed820() }) { presented in
            switch presented {
            case .secondary(let s):
                CPSheetContent(kind: s, vm: vm).sheetSize623(.fixed)
            case .sidePanel(let panel):
                // 815 竖屏（iPad 竖屏同）：侧面板底部 sheet medium/large + musicSheetGlass；横屏走右侧浮动
                sidePanel815(panel, width: nil)
                    .presentationDetents([.medium, .large])
                    .musicSheetGlass()
            case .danmakuCover:
                EmptyView()   // 弹幕走下方 cover，不进 sheet 槽
            }
        }
        .fullScreenCover(isPresented: danmakuCoverBinding820, onDismiss: { presentedDismissed820() }) {
            DanmakuSearchView(store: vm.danmaku) { vm.danmakuEnabled = true }
        }
    }

    // MARK: 820 二级呈现编排（H14 单枚举）

    private var isPortrait818: Bool {
        vm.screenSize.width > 0 && vm.screenSize.height > vm.screenSize.width
    }

    /// 820 sheet 槽绑定：只映射 secondary/sidePanel 两 case；用户下滑关闭回调 nil 时
    /// 在此认领（记 lastDismissed + 竖屏侧面板同步关面板），onDismiss 再接续编排。
    private var sheetBinding820: Binding<Presented820?> {
        Binding(
            get: {
                guard let presented820 else { return nil }
                switch presented820 {
                case .secondary, .sidePanel: return presented820
                case .danmakuCover: return nil
                }
            },
            set: { v in
                if let v { presented820 = v } else { dismissPresented820(userSwipe: true) }
            }
        )
    }
    private var danmakuCoverBinding820: Binding<Bool> {
        Binding(
            get: { presented820 == .danmakuCover },
            set: { v in
                if v { presented820 = .danmakuCover } else { dismissPresented820(userSwipe: true) }
            }
        )
    }

    /// 820 统一收呈现：记录被关的是谁供 onDismiss 认领；竖屏侧面板被下滑关时同步关面板，
    /// 旋转到横屏的程序收 sheet 不关面板（横屏浮动接手）。
    private func dismissPresented820(userSwipe: Bool) {
        guard let cur = presented820 else { return }
        lastDismissed820 = cur
        presented820 = nil
        if userSwipe, case .sidePanel = cur, isPortrait818 { vm.closePanel() }
    }

    /// 820 兜底延时（sheet onDismiss 万一不来时自解）：新调度/离页取消旧的，
    /// 执行前复核状态，不再是无取消的裸 asyncAfter。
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
        guard presented820 == nil, queue820.isEmpty else {
            // 已有呈现占槽：排队 FIFO（不覆盖丢失）。占槽的是竖屏侧面板 sheet 时
            // 先收面板记恢复位，sheet onDismiss 后接续队首，不靠固定延时猜落下时刻。
            queue820.append(pending)
            if presented820 == nil {
                scheduleFallback820 { floatingSuppressed818 = false; drainQueue820() }
            } else if case .sidePanel(let p) = presented820 {
                returnPanel818 = p
                vm.closePanel()
                dismissPresented820(userSwipe: false)
                scheduleFallback820 { floatingSuppressed818 = false; drainQueue820() }
            }
            return
        }
        if isPortrait818, let p = vm.activePanel, isSidePanel815(p) {
            // 面板开着但 sheet 槽空（异常/刚旋转）：收面板后直接呈现，关后恢复
            returnPanel818 = p
            vm.closePanel()
        }
        showSecondary818(pending)
    }

    private func showSecondary818(_ pending: PendingSecondary818) {
        switch pending {
        case .sheet(let s): presented820 = .secondary(s)
        case .danmakuCover: presented820 = .danmakuCover
        }
    }

    /// 820 呈现槽空了：先接续排队的二级页，队列空了才恢复原面板
    private func drainQueue820() {
        guard presented820 == nil else { return }
        if !queue820.isEmpty {
            showSecondary818(queue820.removeFirst())
            return
        }
        guard let p = returnPanel818 else { return }
        returnPanel818 = nil
        expectedRestore820 = vm.activePanel == p ? nil : p
        vm.activePanel = p
        vm.controlsVisible = true
        syncSideSheet820()
    }

    private func presentedDismissed820() {
        let dismissed = lastDismissed820
        lastDismissed820 = nil
        fallbackTask820?.cancel(); fallbackTask820 = nil
        if let dismissed, case .sidePanel = dismissed {
            floatingSuppressed818 = false   // 竖→横收 sheet 落定，横屏浮动可显
        }
        drainQueue820()
    }

    /// 820 侧面板 sheet 与方向/面板状态对齐：竖屏+侧面板开+槽空才占槽呈现；
    /// 横屏或面板已关则收 sheet（不关面板本身，横屏浮动接手）；二级占槽时不抢。
    private func syncSideSheet820() {
        if case .sidePanel(let p) = presented820 {
            if !isPortrait818 || vm.activePanel != p {
                dismissPresented820(userSwipe: false)
            }
            return
        }
        guard presented820 == nil, isPortrait818,
              let p = vm.activePanel, isSidePanel815(p) else { return }
        presented820 = .sidePanel(p)
    }

    // MARK: 815 侧边面板（字幕与音频 / 弹幕 / AI / 选集 + 字幕/弹幕搜索中心）

    private func isSidePanel815(_ panel: CPPlayerPanel?) -> Bool {
        switch panel {
        case .subtitleSettings, .audio, .danmakuSettings, .ai, .episodes, .subtitles, .danmaku: return true
        default: return false
        }
    }

    @ViewBuilder
    private func sidePanel815(_ panel: CPPlayerPanel, width: CGFloat?) -> some View {
        switch panel {
        case .subtitleSettings, .audio:
            // 818 页签由上提状态决定（新开时 onChange activePanel 已定位），btnSub/btnAudio 决定页签显隐
            CPSubtitleAudioSidePanel(vm: vm, width: width, tab: $panelTab818,
                                     subtitleSearch: $subtitleSearch818,
                                     showSubtitleTab: btnSub818, showAudioTab: btnAudio818)
        case .danmakuSettings:
            PlayerSidePanel(title: "弹幕", width: width, scrollsContent: false, onClose: { vm.closePanel() }) {
                CPDanmakuSettingsPanel(vm: vm, store: vm.danmaku, danmakuSearch: $danmakuSearch818)
                    .environment(\.cpPanelBare815, true)
            }
        case .ai:
            PlayerSidePanel(title: "AI 助手", width: width, scrollsContent: false, onClose: { vm.closePanel() }) {
                CPAIWatchAssistant(vm: vm, onClose: { vm.closePanel() }, question: $aiDraft820)
                    .environment(\.cpPanelBare815, true)
            }
        case .episodes:
            CPEpisodeSidePanel(vm: vm, width: width, season: $episodeSeason818, page: $episodePage818)
        case .subtitles:
            PlayerSidePanel(title: "字幕搜索中心", width: width, scrollsContent: false, onClose: { vm.closePanel() }) {
                CPSubtitleSearchCenter(vm: vm, onClose: { vm.closePanel() }, query: $subtitleCenterQuery820)
                    .environment(\.cpPanelBare815, true)
            }
        case .danmaku:
            PlayerSidePanel(title: "弹幕搜索中心", width: width, scrollsContent: false, onClose: { vm.closePanel() }) {
                CPDanmakuSearchCenter(vm: vm, store: vm.danmaku, onClose: { vm.closePanel() }, query: $danmakuCenterQuery820)
                    .environment(\.cpPanelBare815, true)
            }
        default:
            EmptyView()
        }
    }

    // MARK: panel containers（1.23.261：只有两种固定样式）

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
            if panel == .episodes {
                CPTimeline(vm: vm)
                    .foregroundStyle(.white)
                    .padding(.leading, CPLayout.drawerSideInset + CPLayout.padding + extraL)
                    .padding(.trailing, CPLayout.drawerSideInset + CPLayout.padding + extraR)
                    .padding(.bottom, CPLayout.timelineGap)
                    .shadow(color: .black.opacity(0.5), radius: 4)
            }
            CPPanelView(vm: vm, panel: panel, subtitleSearch818: $subtitleSearch818, danmakuSearch818: $danmakuSearch818,
                        danmakuCenterQuery820: $danmakuCenterQuery820,
                        subtitleCenterQuery820: $subtitleCenterQuery820, aiDraft820: $aiDraft820)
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

    /// (b) 锚定紧凑菜单：固定宽 280（倍速 150），行高 56，最大高 300 可滚动；从触发按钮位置弹出，
    /// 按钮在下半屏就开在它上方，在上半屏就开在它下方，左右夹在屏幕安全区内。
    private func menu(_ panel: CPPlayerPanel, size: CGSize) -> some View {
        let ins = CPLayout.safeInsets
        let w = panel == .speed ? CPLayout.speedMenuWidth : CPLayout.menuWidth
        let fallback = CGRect(x: size.width - 42 - 58, y: size.height - 22 - 48, width: 58, height: 48)
        let r = anchors[panel] ?? fallback
        let above = r.midY > size.height / 2
        let room = above
            ? r.minY - CPLayout.menuGap - max(CPLayout.menuEdge, ins.top)
            : size.height - r.maxY - CPLayout.menuGap - max(CPLayout.menuEdge, ins.bottom)
        let h = max(CPLayout.menuMinHeight, min(CPLayout.menuMaxHeight, room))
        let minX = CPLayout.drawerSideInset + ins.left
        let maxX = max(minX, size.width - CPLayout.drawerSideInset - ins.right - w)
        let x = min(max(r.midX - w / 2, minX), maxX)
        let y = above ? r.minY - CPLayout.menuGap - h : r.maxY + CPLayout.menuGap
        let shape = RoundedRectangle(cornerRadius: CPLayout.menuCorner, style: .continuous)
        let origin = UnitPoint(x: size.width > 0 ? r.midX / size.width : 1,
                               y: size.height > 0 ? (above ? r.minY : r.maxY) / size.height : 1)
        return CPPanelView(vm: vm, panel: panel, subtitleSearch818: $subtitleSearch818, danmakuSearch818: $danmakuSearch818,
                        danmakuCenterQuery820: $danmakuCenterQuery820,
                        subtitleCenterQuery820: $subtitleCenterQuery820, aiDraft820: $aiDraft820)
            .frame(width: w, height: h, alignment: .top)
            .glass(in: shape, tint: .black.opacity(0.22))
            .overlay(shape.stroke(.white.opacity(0.13), lineWidth: 1))
            .clipShape(shape)
            .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
            .position(x: x + w / 2, y: y + h / 2)
            .frame(width: size.width, height: size.height)
            .transition(.scale(scale: 0.85, anchor: origin).combined(with: .opacity))
    }

    /// 840 视频容器尺寸：强制比例按目标比例适配可用区；旋转 90/270 可用区宽高互换
    private func videoFrame840(_ size: CGSize) -> CGSize {
        let odd = vm.moreState840.rotation % 180 != 0
        let avail = odd ? CGSize(width: size.height, height: size.width) : size
        guard let ratio = vm.moreState840.aspect.forcedRatio840, avail.width > 0, avail.height > 0 else {
            return avail
        }
        if avail.width / avail.height > ratio {
            return CGSize(width: avail.height * ratio, height: avail.height)
        }
        return CGSize(width: avail.width, height: avail.width / ratio)
    }

    // MARK: gestures (Hark GestureLayer；单击 = Phase3 的点按逻辑)

    private var gestureLayer: some View {
        GestureLayer(
            onTap: {
                if longLocked { endLong(force: true); return }
                if vm.locked {
                    if vm.controlsVisible { vm.controlsVisible = false } else { vm.showControls() }
                    return
                }
                if vm.activePanel != nil {
                    vm.closePanel()
                } else if vm.controlsVisible {
                    withAnimation(.easeOut(duration: 0.22)) { vm.controlsVisible = false }
                } else {
                    withAnimation(.easeIn(duration: 0.22)) { vm.showControls() }
                }
            },
            onDoubleTap: { z in
                if vm.locked && !lockGestures { vm.showControls(); return }
                let act = z == .center ? (dtCenter == "play" ? "play" : "none") : dtSides
                switch act {
                case "play":
                    vm.togglePlayback()
                    vm.statusMessage = vm.isPlaying ? "播放" : "暂停"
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
                             playing: vm.isPlaying && vm.activePanel != .more, rate: vm.playbackRate)   // 840 更多面板打开暂停弹幕渲染
                .id(vm.danmakuLookKey)
                .padding(.top, vm.videoInset.height)
                .padding(.bottom, vm.videoInset.height)
                .ignoresSafeArea()
        }
    }
}

// MARK: - Control layer（814 用户 VideoPlayerControls 控件层，功能接真实面板/内核）

struct CPControlLayer: View {
    @ObservedObject var vm: CPPlayerViewModel
    let backStep: Int
    let fwdStep: Int
    /// 1.23.261 有菜单开着：只留顶栏 / 底栏（锚点），中间三键与进度条隐藏
    var menuOpen: Bool = false
    let onClose: () -> Void
    // 785 操控设置里的字幕/音轨/倍速按钮开关真接底栏（关掉就不显示对应按钮）
    @AppStorage("ctl.btnSub") private var btnSub = true
    @AppStorage("ctl.btnAudio") private var btnAudio = true
    @AppStorage("ctl.btnSpeed") private var btnSpeed = true
    // 851 操控设置四开关真接新播放页（键名同 SettingsView ControlSettingsPage）
    @AppStorage("ctl.nextButton") private var nextButton851 = true
    @AppStorage("ctl.seekButtons") private var seekButtons851 = true
    // 818 倍速 Menu 保活：Menu 打开期间每 0.5s 重置自动隐藏计时，控件/Menu 不再 4 秒自消失；
    // Menu 关闭（内容 onDisappear/选档/控件消失）即停并恢复正常计时；30s 兜底防回调丢失常亮
    @State private var speedMenuOpen818 = false
    @State private var speedKeepAlive818: Task<Void, Never>?

    private func setSpeedMenuOpen818(_ open: Bool) {
        if open {
            guard !speedMenuOpen818 else { return }
            speedMenuOpen818 = true
            speedKeepAlive818?.cancel()
            speedKeepAlive818 = Task { @MainActor in
                for _ in 0..<60 {
                    vm.scheduleAutoHide()
                    try? await Task.sleep(for: .seconds(0.5))
                    if Task.isCancelled { return }
                }
                speedMenuOpen818 = false
                vm.scheduleAutoHide()
            }
        } else {
            guard speedMenuOpen818 else { return }
            speedMenuOpen818 = false
            speedKeepAlive818?.cancel()
            speedKeepAlive818 = nil
            vm.scheduleAutoHide()
        }
    }

    /// 竖屏手机窄宽：底栏中间四钮横滑，倍速 / 下一集固定两端；横屏与 iPad 照用户布局
    private var compact: Bool { vm.screenSize.width > 0 && vm.screenSize.width < 600 }

    private var subtitleLine: String {
        if vm.isSeries, let e = vm.currentEpisode { return e.displayNumber }
        return vm.backend.engineName
    }

    /// 真实徽标：分辨率 / 动态范围 / 杜比音频，无数据不造
    private var badges: [String] {
        var b: [String] = []
        if !vm.resolutionLabel.isEmpty { b.append(vm.resolutionLabel) }
        if let r = vm.rangeLabel { b.append(r) }
        if let a = vm.audioBadgeLabel { b.append(a) }
        return b
    }

    var body: some View {
        VideoPlayerControls(
            title: vm.movieTitle,
            subtitle: subtitleLine,
            badges: badges,
            isPlaying: vm.isPlaying,
            current: vm.currentTime,
            duration: vm.duration,
            rate: vm.playbackRate,
            hasNext: vm.backend.hasNext,
            menuOpen: menuOpen,
            compact: compact,
            backIcon: PlayerView.seekIcon("gobackward", backStep),
            fwdIcon: PlayerView.seekIcon("goforward", fwdStep),
            showSpeed: btnSpeed,
            showSubtitleAudio: btnSub || btnAudio,
            showPiP851: vm.pipAvailable851,
            showAirPlay851: vm.airPlayVideoAvailable851,
            showNextButton851: nextButton851,
            showSeekButtons851: seekButtons851,
            subtitleAudioLabel: btnSub && btnAudio ? "字幕与音频" : (btnSub ? "字幕" : "音频"),
            onInteract: { if !speedMenuOpen818 { vm.scheduleAutoHide() } },
            onSpeedMenuOpen: { setSpeedMenuOpen818($0) },
            onClose: onClose,
            onTogglePlay: { vm.togglePlayback() },
            onSeek: { dir in vm.skip(dir < 0 ? Double(-backStep) : Double(fwdStep)) },
            onScrub: { ratio in vm.seek(to: ratio * vm.duration) },
            onRate: { r in vm.setRate(r); vm.scheduleAutoHide() },
            onSubtitleAudio: { vm.togglePanel(btnSub ? .subtitleSettings : .audio) },
            onDanmaku: { vm.togglePanel(.danmakuSettings) },
            onAI: { vm.togglePanel(.ai) },
            onEpisodes: { vm.togglePanel(.episodes) },
            onNext: { vm.backend.playNext(); vm.scheduleAutoHide() },
            onPiP: { togglePiP814() },
            onMore: { vm.togglePanel(.more) }
        )
        // 锚定菜单从触发按钮位置弹出（261）：三点开更多、字幕与音频/弹幕菜单锚底栏
        .overlay(alignment: .topTrailing) {
            Color.clear.frame(width: 44, height: 44)
                .padding(.top, 12).padding(.trailing, 20)
                .cpMenuAnchor(.more)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            Color.clear.frame(height: 36)
                .padding(.bottom, 12)
                .cpMenuAnchor(.subtitleSettings)
                .cpMenuAnchor(.danmakuSettings)
                .allowsHitTesting(false)
        }
        .onDisappear {
            speedKeepAlive818?.cancel()
            speedKeepAlive818 = nil
            speedMenuOpen818 = false
        }
    }

    /// 画中画接真实 SamplePiP（851 不可用时顶栏已隐藏；此处兜底给原因，含设置关闭）
    private func togglePiP814() {
        vm.togglePiP840()
        vm.scheduleAutoHide()
    }
}

/// Phase3 进度条（1.23.261 抽出来：控制层与选集抽屉上方共用）
struct CPTimeline: View {
    @ObservedObject var vm: CPPlayerViewModel
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0

    var body: some View {
        HStack(spacing: 12) {
            Text(scrubbing ? CPPlayerViewModel.timeString(scrubValue) : vm.currentTimeText)
                .frame(minWidth: 44, alignment: .leading)
            // 拖动时只改显示，松手才 seek（网络流 / VLC 连续 seek 会卡）
            Slider(value: Binding(
                get: { scrubbing ? scrubValue : min(vm.currentTime, max(vm.duration, 1)) },
                set: { scrubValue = $0 }
            ), in: 0...max(vm.duration, 1), onEditingChanged: { editing in
                if editing {
                    scrubValue = vm.currentTime
                    scrubbing = true
                } else {
                    vm.seek(to: scrubValue)
                    scrubbing = false
                }
            })
            .tint(.white)
            Text(vm.durationText)
                .frame(minWidth: 44, alignment: .trailing)
        }
        .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
    }
}

/// Phase3 circleButton
struct CPCircleButton: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        if size < 44 {
            button443.hit44((44 - size) / 2)
        } else {
            button443
        }
    }

    private var button443: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .frame(width: size, height: size)
                .glass(in: Circle(), interactive: true)
                .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(IconA11y443.label(symbol))
    }
}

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
