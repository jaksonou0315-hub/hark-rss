import SwiftUI
import UIKit

// MARK: - 1.23.255 影视全屏播放页：CinematicPlayer Phase3 界面（PlayerScreen.swift 照搬，类型加 CP 前缀）
// 画面层仍是 Hark 内核自己的视图（VideoSurface：VLC / MPV / AVPlayerLayer），控制层、面板、动画、自动隐藏照 Phase3。
// Hark 原有的手势（双击快进退 / 长按倍速 / 左右滑亮度音量 / 上滑下一集 / 双指字幕位置 / 捏合填充）、
// 进度记忆、锁屏遥控（PlaybackFocus）、画中画、自动下一集、片头片尾跳过、AI 实时字幕、系统翻译、弹幕都接在这里。

struct CPPlayerScreen: View {
    @StateObject private var vm: CPPlayerViewModel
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

                VideoSurface(view: vm.backend.videoView)
                    .ignoresSafeArea()
                    .offset(y: swipeY)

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
                    LiveCaptionOverlay(captioner: c.captioner)
                    if !c.secondaryLine.isEmpty {
                        VStack {
                            Text(c.secondaryLine)
                                .font(.system(size: 17, weight: .semibold))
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
                if vm.controlsVisible && !vm.locked && vm.activePanel?.style != .drawer {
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

                if let c = vm.controller, let sk = c.activeSkip, !vm.locked, vm.activePanel == nil {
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
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { vm.closePanel() }

                    if panel.style == .drawer {
                        drawer(panel, size: geometry.size)
                            .transition(.move(edge: .bottom))
                    } else {
                        menu(panel, size: geometry.size)
                    }
                }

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
            .animation(.spring(response: 0.34, dampingFraction: 0.88), value: vm.activePanel)
            .animation(.easeInOut(duration: 0.2), value: vm.controlsVisible)
            .onAppear { vm.screenSize = geometry.size }
            .onChange(of: geometry.size) { _, v in
                vm.screenSize = v
                // 785 跟随旋转转到竖屏/横屏后同步 landscape，画面设置里的旋转行文案/下一次旋转方向才对
                if !Device.isPad, v.width > 0, v.height > 0 { vm.landscape = v.width >= v.height }
                vm.backend.applyFill(vm.fillMode, screen: v)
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { vm.backend.applyFill(vm.fillMode, screen: vm.screenSize) }
        }
        .onDisappear {
            vm.backend.stop()
            if !CPPlayerScreen.switching { OrientationLock.set(.portrait, force: .portrait) }
        }
        .onChange(of: vm.ended) { _, ended in if ended && !CPPlayerScreen.switching { close() } }
        .onChange(of: vm.hasError) { _, e in if e { vm.controlsVisible = true } }
        .onChange(of: vm.currentTime) { _, t in
            guard !didOrient, t > 0.3 else { return }
            didOrient = true
            vm.backend.applyFill(vm.fillMode, screen: vm.screenSize)
            let d = vm.backend.videoDims
            if followVideo, d.height > d.width * 1.05, d.width > 0 { vm.landscape = false; vm.applyOrientation() }
        }
        .sheet(item: $vm.sheet) { s in CPSheetContent(kind: s, vm: vm).sheetSize623(.fixed) }
        .fullScreenCover(isPresented: $vm.showDanmakuSearch) {
            DanmakuSearchView(store: vm.danmaku) { vm.danmakuEnabled = true }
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
            CPPanelView(vm: vm, panel: panel)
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
        return CPPanelView(vm: vm, panel: panel)
            .frame(width: w, height: h, alignment: .top)
            .glass(in: shape, tint: .black.opacity(0.22))
            .overlay(shape.stroke(.white.opacity(0.13), lineWidth: 1))
            .clipShape(shape)
            .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
            .position(x: x + w / 2, y: y + h / 2)
            .frame(width: size.width, height: size.height)
            .transition(.scale(scale: 0.85, anchor: origin).combined(with: .opacity))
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
                             playing: vm.isPlaying, rate: vm.playbackRate)
                .id(vm.danmakuLookKey)
                .padding(.top, vm.videoInset.height)
                .padding(.bottom, vm.videoInset.height)
                .ignoresSafeArea()
        }
    }
}

// MARK: - Control layer（Phase3 PlayerControlLayer）

struct CPControlLayer: View {
    @ObservedObject var vm: CPPlayerViewModel
    let backStep: Int
    let fwdStep: Int
    /// 1.23.261 有菜单开着：只留顶栏 / 底栏（锚点），中间三键与进度条隐藏
    var menuOpen: Bool = false
    let onClose: () -> Void
    // 785 操控设置里的字幕/音轨/倍速按钮开关真接底栏（关掉就不显示对应药丸/倍速钮）
    @AppStorage("ctl.btnSub") private var btnSub = true
    @AppStorage("ctl.btnAudio") private var btnAudio = true
    @AppStorage("ctl.btnSpeed") private var btnSpeed = true

    /// 竖屏手机（393 一档）：左右 42 边距 + 倍速 + 6 个图标文字药丸 + 全屏约需 720pt，远超可用宽，
    /// 药丸会被挤压截断。竖屏改小边距、药丸横滑（倍速 / 全屏固定两端）；横屏与 iPad（宽 ≥ 600）照旧不变
    private var compact: Bool { vm.screenSize.width > 0 && vm.screenSize.width < 600 }

    var body: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.58), location: 0),
                    .init(color: .clear, location: 0.42),
                    .init(color: .black.opacity(0.62), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                centerControls
                    .opacity(menuOpen ? 0 : 1)
                    .allowsHitTesting(!menuOpen)
                Spacer()
                CPTimeline(vm: vm)
                    .padding(.bottom, 15)
                    .opacity(menuOpen ? 0 : 1)
                    .allowsHitTesting(!menuOpen)
                bottomBar
            }
            .padding(.horizontal, compact ? 16 : 42)
            .padding(.top, 22)
            .padding(.bottom, 22)
        }
        .foregroundStyle(.white)
    }

    private var subtitleLine: String {
        var parts: [String] = []
        if vm.isSeries, let e = vm.currentEpisode { parts.append(e.displayNumber) }
        if !vm.resolutionLabel.isEmpty { parts.append(vm.resolutionLabel) }
        return parts.isEmpty ? vm.backend.engineName : parts.joined(separator: " · ")
    }

    private var topBar: some View {
        HStack(spacing: 13) {
            circleButton("xmark", size: 42, action: onClose)

            VStack(alignment: .leading, spacing: 3) {
                Text(vm.movieTitle)
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(subtitleLine)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            HStack(spacing: 6) {
                if let range = vm.rangeLabel {
                    Text(range)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.14), in: Capsule())
                }
                if let audio = vm.audioBadgeLabel {
                    Text(audio)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
            }

            Spacer()

            circleButton("ellipsis", size: 42) { vm.togglePanel(.source) }
                .cpMenuAnchor(.more)
        }
    }

    private var centerControls: some View {
        HStack(spacing: 48) {
            circleButton(PlayerView.seekIcon("gobackward", backStep), size: 58) { vm.skip(Double(-backStep)) }
                .accessibilityLabel("后退\(backStep)秒")
            Button { vm.togglePlayback() } label: {
                Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 27, weight: .semibold))
                    .frame(width: 76, height: 76)
                    .glass(in: Circle(), interactive: true)
                    .overlay(Circle().stroke(.white.opacity(0.28), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(vm.isPlaying ? "暂停" : "播放")
            circleButton(PlayerView.seekIcon("goforward", fwdStep), size: 58) { vm.skip(Double(fwdStep)) }
                .accessibilityLabel("前进\(fwdStep)秒")
        }
    }

    @ViewBuilder private var bottomBar: some View {
        if compact {
            // 竖屏：倍速、全屏固定两端，6 个药丸在中间横滑（缩小字号 / 内边距，文字不截断，功能全保留）
            HStack(spacing: 8) {
                if btnSpeed { speedButton(compact: true) }
                ScrollView(.horizontal) {
                    HStack(spacing: 8) { pills(compact: true) }
                }
                .scrollIndicators(.hidden)
                .frame(height: 44)
                fullscreenButton
            }
        } else {
            HStack(spacing: 12) {
                if btnSpeed { speedButton(compact: false) }

                Spacer(minLength: 8)

                pills(compact: false)

                Spacer(minLength: 8)

                fullscreenButton
            }
        }
    }

    // 1.23.261 倍速改为从按钮弹出的竖列表
    private func speedButton(compact: Bool) -> some View {
        Button {
            vm.togglePanel(.speed)
        } label: {
            let t = Text(String(format: "%gx", Double(vm.playbackRate)))
                .font(.system(size: compact ? 13 : 14, weight: .semibold))
                .lineLimit(1)
                .frame(width: compact ? 50 : 58, height: compact ? 44 : 48)
            if vm.activePanel == .speed {
                t.glass(in: Capsule(), tint: .white.opacity(0.2), interactive: true)
            } else {
                t.glass(in: Capsule(), interactive: true)
            }
        }
        .buttonStyle(.plain)
        .cpMenuAnchor(.speed)
    }

    // 字幕 / 弹幕：先弹紧凑菜单，菜单里进字幕搜索中心 / 弹幕搜索中心（抽屉）
    @ViewBuilder private func pills(compact: Bool) -> some View {
        if btnSub {
            actionPill("captions.bubble", "字幕", active: vm.activePanel == .subtitleSettings, compact: compact) { vm.togglePanel(.subtitleSettings) }
                .cpMenuAnchor(.subtitleSettings)
        }
        if btnAudio {
            actionPill("waveform", "音频", compact: compact) { vm.togglePanel(.audio) }
        }
        actionPill("text.bubble", "弹幕", active: vm.danmakuEnabled, compact: compact) { vm.togglePanel(.danmakuSettings) }
            .cpMenuAnchor(.danmakuSettings)
        actionPill("sparkles", "AI 助手", compact: compact) { vm.togglePanel(.ai) }
        actionPill("list.bullet.rectangle", "选集", active: vm.activePanel == .episodes, compact: compact) { vm.togglePanel(.episodes) }
        actionPill("rectangle.portrait", "画面", compact: compact) { vm.togglePanel(.display) }
    }

    private var fullscreenButton: some View {
        circleButton("arrow.up.left.and.arrow.down.right", size: 44) {
            vm.togglePanel(.display)
        }
        .accessibilityLabel("画面设置")
    }

    private func circleButton(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        CPCircleButton(symbol: symbol, size: size, action: action)
    }

    private func actionPill(_ symbol: String, _ title: String, active: Bool = false, compact: Bool = false, action: @escaping () -> Void) -> some View {
        CPActionPill(symbol: symbol, title: title, active: active, compact: compact, action: action)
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
