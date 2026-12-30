import SwiftUI

// MARK: - 840 影视播放页「更多」（用户 VideoMorePanel.swift 数值原样）
// 横屏：右侧 340pt 深色模糊面板；竖屏：底部弹窗（同 PlayerSidePanel 规则）。
// 内容真接：截图 / 播放信息 / 锁定 / 定时关闭 / 片头片尾标记与自动跳过 /
// 画面比例与旋转 / 弹幕设置，状态由 CPPlayerViewModel.moreState840 持有并落到
// 现有内核与设置（ManualSegments / PlayerPrefs / fillMode），不建第二份真相。
// 适配两处明说：SleepTimer 与电子书 YUENarrator.SleepTimer 同名，改 VideoSleepTimer840；
// 横竖判定由播放页按实际宽高传入（iPad 横屏 verticalSizeClass 是 regular，照用户
// 代码只看 vClass 会误判成竖屏底部弹窗）。
// 打开面板时暂停弹幕渲染：CPDanmakuLayer 的 playing 在 activePanel == .more 时为 false。

struct VideoMoreState: Equatable {
    var introEnd: Double? = nil          // 秒
    var outroStart: Double? = nil
    var autoSkip = true
    var aspect: VideoAspect = .original
    var rotation = 0                     // 0/90/180/270
    var sleepTimer: VideoSleepTimer840 = .off
    var danmakuSummary = "已开启"
}

enum VideoAspect: String, CaseIterable, Identifiable {
    case original = "原始", fill = "填充", r169 = "16:9", r43 = "4:3"
    var id: String { rawValue }
    /// 强制比例（原始/填充走现有 fillMode，不强制）
    var forcedRatio840: CGFloat? {
        switch self {
        case .r169: return 16.0 / 9.0
        case .r43: return 4.0 / 3.0
        case .original, .fill: return nil
        }
    }
}

enum VideoSleepTimer840: Equatable {
    case off, minutes(Int), endOfEpisode
    var label: String {
        switch self {
        case .off: "定时关闭"
        case .minutes(let m): "\(m) 分钟"
        case .endOfEpisode: "播完本集"
        }
    }
}

struct VideoMorePanel: View {
    @Binding var isPresented: Bool
    @Binding var state: VideoMoreState
    /// 840 横竖由播放页实际宽高决定（iPad 横屏也走右侧 340）
    var isLandscape: Bool
    /// 840 竖屏底部弹窗最大高（播放页按屏高夹），横屏全高不用
    var portraitMaxHeight840: CGFloat = 640
    var landscapeWidth840: CGFloat = 340   // 窄窗夹紧，常规横屏340
    /// 785 操控设置「截图按钮」关掉时不显示截图格
    var showScreenshot840 = true
    var currentTime: () -> Double
    var onScreenshot: () -> Void
    var onInfo: () -> Void
    var onLock: () -> Void
    var onDanmakuSettings: () -> Void
    // 840 旧更多面板功能不丢：上一集 / 下一集 / 画面设置 / 画中画
    var hasPrev840 = false
    var hasNext840 = false
    /// 851 操控设置「下一集按钮」关掉时上下集格一并隐藏（同旧播放页口径）
    var showEpisodeTiles851 = true
    /// 851 PiP 不可用（原生内核/设置关闭/设备不支持）：格子变暗，点按给原因不假装能开
    var pipUnavailable851 = false
    var onPrev840: () -> Void = {}
    var onNext840: () -> Void = {}
    var onDisplay840: () -> Void = {}
    var onPiP840: () -> Void = {}

    private var m971: PM917 { PM917() }

    var body: some View {
        ZStack(alignment: isLandscape ? .trailing : .bottom) {
            if isPresented {
                Color.black.opacity(0.001)                     // 点空白关闭
                    .ignoresSafeArea()
                    .onTapGesture { close() }

                content
                    .frame(width: isLandscape ? landscapeWidth840 : nil)
                    .frame(maxWidth: isLandscape ? nil : .infinity)
                    .frame(maxHeight: isLandscape ? .infinity : portraitMaxHeight840)
                    // 971 内容按面板形状裁：原只玻璃底有圆角，滚动文字能滑进
                    // 圆角外压到视频上
                    .clipShape(UnevenRoundedRectangle(
                        topLeadingRadius: isLandscape ? 0 : 22,
                        topTrailingRadius: isLandscape ? 0 : 22))
                    .background(panelBackground)
                    .transition(.move(edge: isLandscape ? .trailing : .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: isPresented)
        .dynamicTypeSize(.large)   // 字号锁定
    }

    private var panelBackground: some View {
        // 942 液态玻璃 2.0：iOS 26 真 Glass.clear 深 tint（同 ATV 菜单 regular 玻璃口径），
        // 旧系统才回退 ultraThinMaterial + 深罩；圆角 28 为 840 面板原值保留
        let shape942 = UnevenRoundedRectangle(
            topLeadingRadius: isLandscape ? 0 : 22,
            topTrailingRadius: isLandscape ? 0 : 22)   // 971 圆角22同917菜单
        return Group {
            if #available(iOS 26.0, *) {
                Color.clear.glassEffect(Glass.regular.tint(Color.black.opacity(0.35)), in: shape942)   // 971 regular玻璃同917
            } else {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.72))
                    .clipShape(shape942)
            }
        }
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    // MARK: 内容

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("更多").font(.system(size: m971.row, weight: .bold))   // 971 标题15同917（972 固定尺寸 iPad 同值）
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 32, height: 32)
                            .hit44(6)   // C路Low 关闭钮命中区扩到44，视觉32不变
                            .background(closeBg971)   // 971 关闭钮同917圆钮 regular 玻璃（原白12%平底漏统一）
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭更多面板")
                }

                // 快捷
                HStack(spacing: 8) {
                    if showScreenshot840 {
                        tile("camera", "截图") { onScreenshot(); close() }
                    }
                    tile("info.circle", "播放信息") { onInfo() }   // 904 切面板即隐藏更多，不再 close() 清掉目标面板
                    tile("lock", "锁定屏幕") { onLock(); close() }
                    sleepTile
                }
                .padding(.top, 14)

                // 840 旧更多功能保留行
                HStack(spacing: 8) {
                    if showEpisodeTiles851 {
                        // 933 灰时写明无上下集，不只变暗
                        tile("backward.end", hasPrev840 ? "上一集" : "无上一集") { onPrev840(); close() }
                            .disabled(!hasPrev840).opacity(hasPrev840 ? 1 : 0.4)
                        tile("forward.end", hasNext840 ? "下一集" : "无下一集") { onNext840(); close() }
                            .disabled(!hasNext840).opacity(hasNext840 ? 1 : 0.4)
                    }
                    tile("rectangle.portrait", "画面设置") { onDisplay840() }
                    // 933 PiP 不可用原全亮假装可用：变暗，点按仍给原因（onPiP840 明说）
                    tile("pip", pipUnavailable851 ? "画中画不可用" : "画中画") { onPiP840(); close() }
                        .opacity(pipUnavailable851 ? 0.4 : 1)
                }
                .padding(.top, 8)
                if pipUnavailable851 {
                    Text("画中画当前不可用，点按查看原因")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                        .padding(.top, 6)
                }

                // 片头片尾
                HStack {
                    sectionTitle("跳过片头片尾")
                    Spacer()
                    Text("自动跳过").font(.system(size: 13)).foregroundStyle(.white.opacity(0.78))   // C路Low 深底小字对比
                    Toggle("", isOn: $state.autoSkip).labelsHidden().scaleEffect(0.8).hit44(7)   // 971 缩小后命中高不足44，扩命中视觉不变
                        .tint(Color(red: 0.20, green: 0.78, blue: 0.35))
                }
                .padding(.top, 14)

                HStack(spacing: 8) {
                    markCard("片头结束", value: $state.introEnd)
                    markCard("片尾开始", value: $state.outroStart)
                }

                // 画面
                sectionTitle("画面比例").padding(.top, 16).padding(.bottom, 8)
                HStack(spacing: 0) {
                    ForEach(VideoAspect.allCases) { a in
                        segment(a.rawValue, on: state.aspect == a) { state.aspect = a }
                    }
                    segment("⟳ 旋转", on: state.rotation != 0) { state.rotation = (state.rotation + 90) % 360 }
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.08)))   // 971 同心圆角：内段9+padding3=12（原22与内段不对心）

                // 弹幕
                Button(action: { onDanmakuSettings() }) {
                    HStack {
                        Text("弹幕设置").font(.system(size: 15))
                        Spacer()
                        Text(state.danmakuSummary).font(.system(size: 13)).foregroundStyle(.white.opacity(0.78))
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.top, 20)
            // 840 播放页 ignoresSafeArea：内容自己避开灵动岛 / Home 条
            .padding(.trailing, isLandscape ? max(0, CPLayout.safeInsets.right - 20) : 0)
            .padding(.bottom, 20 + CPLayout.safeInsets.bottom)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: 子视图

    private func tile(_ icon: String, _ title: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 17))
                Text(title).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)   // 971 窄面板格宽约69，「画中画不可用」原单行缩到9.6pt，改可折两行
            }
            .foregroundStyle(on ? .black : .white)
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(tileBg971(on: on))
        }
        .buttonStyle(.plain)
    }

    private var sleepTile: some View {
        Menu {
            Button("关闭") { state.sleepTimer = .off }
            Button("播完本集") { state.sleepTimer = .endOfEpisode }
            ForEach([15, 30, 60, 90], id: \.self) { m in
                Button("\(m) 分钟") { state.sleepTimer = .minutes(m) }
            }
        } label: {
            let on = state.sleepTimer != .off
            VStack(spacing: 5) {
                Image(systemName: "timer").font(.system(size: 17))
                Text(state.sleepTimer.label).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)   // 971 同 tile
            }
            .foregroundStyle(on ? .black : .white)
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(tileBg971(on: on))
        }
    }

    private func markCard(_ title: String, value: Binding<Double?>) -> some View {
        Button {
            value.wrappedValue = currentTime()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(title) · 点按设为当前")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text(value.wrappedValue.map(timeString) ?? "未设置")
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(value.wrappedValue == nil ? .white.opacity(0.65) : .white)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .frame(height: 52)
            .background(tileBg971(on: false))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if value.wrappedValue != nil {
                Button(role: .destructive) { value.wrappedValue = nil } label: {
                    Label("清除（恢复自动识别）", systemImage: "xmark.circle")
                }
            }
        }
    }

    private func segment(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: on ? .bold : .regular))
                .foregroundStyle(on ? .black : .white.opacity(0.8))
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .hit44(7)   // C路Low 比例段命中高扩到44，视觉30不变
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(on ? Color.white.opacity(0.92) : .clear))
        }
        .buttonStyle(.plain)
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.65))   // 942 分区题 13 同 ATV 副字档
    }

    private func timeString(_ t: Double) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%02d:%02d", s / 60, s % 60)
    }

    @ViewBuilder private func tileBg971(on: Bool) -> some View {
        if on {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white)
        } else if #available(iOS 26.0, *) {
            // 971 格子玻璃带黑 tint：原无色 regular 叠面板玻璃，亮场面白字12pt洗白；
            // tint 后仍是玻璃、比面板略深，文字对比回到917行口径
            Color.clear.glassEffect(Glass.regular.tint(Color.black.opacity(0.18)).interactive(), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.08))
        }
    }

    @ViewBuilder private var closeBg971: some View {
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(Glass.regular.tint(Color.black.opacity(0.18)).interactive(), in: Circle())
        } else {
            Circle().fill(.white.opacity(0.12))
        }
    }

    private func close() { isPresented = false }
}
