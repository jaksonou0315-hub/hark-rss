import SwiftUI
import AVKit

// MARK: - 814 影视播放控件（用户 VideoPlayerControls.swift 原样数值，功能接 CPPlayerViewModel 真实面板/内核）
// 适配（数值不变）：moreMenu 改 onMore 按钮接现有锚定菜单面板（画面/旋转等在更多面板内）；
// PiP 接真实画中画回调；快退/快进图标跟随操控设置步长（默认 10，与用户代码一致）；
// 窄屏底栏中间四钮横滑、倍速与下一集固定两端，不挤压截断；字号锁定。

struct VideoPlayerControls: View {
    let title: String
    let subtitle: String              // "第 1 集"
    var badges: [String] = []         // ["4K", "DOLBY"]（真实检测，无数据不传）
    let isPlaying: Bool
    let current: TimeInterval
    let duration: TimeInterval
    let rate: Float
    var hasNext: Bool = true
    /// 有菜单开着：只留顶栏 / 底栏做锚点，中间三键与进度条隐藏（261 口径）
    var menuOpen: Bool = false
    /// 竖屏窄宽：底栏中间四钮横滑
    var compact: Bool = false
    var backIcon: String = "gobackward.10"
    var fwdIcon: String = "goforward.10"
    var showSpeed: Bool = true
    var showSubtitleAudio: Bool = true
    /// 851 PiP/AirPlay 只在真能用时显示（原生内核无 PiP、MPV/VLC 投不了视频）；
    /// 操控设置开关：下一集按钮 / 快进快退按钮
    var showPiP851: Bool = true
    var showAirPlay851: Bool = true
    var showNextButton851: Bool = true
    var showSeekButtons851: Bool = true
    /// 818 btnSub/btnAudio 只开一个时按钮文案跟着改（字幕 / 音频 / 字幕与音频）
    var subtitleAudioLabel: String = "字幕与音频"
    /// 818 任意控件交互：重置自动隐藏计时（倍速 Menu 打开期间由 onSpeedMenuOpen 保活）
    var onInteract: () -> Void = {}
    /// 818 倍速 Menu 打开/关闭通知：打开暂停自动隐藏，关闭恢复计时
    var onSpeedMenuOpen: (Bool) -> Void = { _ in }

    var onClose: () -> Void
    var onTogglePlay: () -> Void
    var onSeek: (TimeInterval) -> Void          // 相对跳转，±步长（默认 10）
    var onScrub: (Double) -> Void               // 拖动到比例
    var onRate: (Float) -> Void
    var onSubtitleAudio: () -> Void
    var onDanmaku: () -> Void
    var onAI: () -> Void
    var onEpisodes: () -> Void
    var onNext: () -> Void
    var onPiP: () -> Void
    var onMore: () -> Void                      // 画面比例、旋转等（现有更多面板）

    var body: some View {
        ZStack {
            Color.black.opacity(0.30).ignoresSafeArea()   // 整体压暗，不是渐变条
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                transport
                    .opacity(menuOpen ? 0 : 1)
                    .allowsHitTesting(!menuOpen)
                Spacer()
                scrubber.padding(.bottom, 14)
                    .opacity(menuOpen ? 0 : 1)
                    .allowsHitTesting(!menuOpen)
                bottomBar
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)   // 每个元素自带阴影
        }
        .foregroundStyle(.white)
        .dynamicTypeSize(.large)   // 字号锁定
        .onDisappear {   // 818 控件层消失（开面板/关播放）时停倍速保活
            speedMenuItemCount818 = 0
            onSpeedMenuOpen(false)
        }
    }

    // MARK: 顶部
    private var topBar: some View {
        HStack(spacing: 14) {
            iconButton("xmark", size: 20, action: onClose)
                .accessibilityLabel("关闭")
            // 818 标题占满剩余宽优先截断，副标题次之，徽标 fixedSize 不被挤压
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 20, weight: .bold)).lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.tail)
                HStack(spacing: 6) {
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .layoutPriority(0)
                    }
                    // 818 徽标可能重名（分辨率/范围/音频同串），用下标作 id 防重复
                    ForEach(Array(badges.enumerated()), id: \.offset) { _, b in
                        Text(b)
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.6), lineWidth: 1))
                            .foregroundStyle(.white.opacity(0.85))
                            .fixedSize()
                            .layoutPriority(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showAirPlay851 {
                AirPlayButton814().frame(width: 44, height: 44)
            }
            if showPiP851 {
                iconButton("pip.enter", size: 20, action: onPiP)
                    .accessibilityLabel("画中画")
            }
            iconButton("ellipsis", size: 20, weight: .bold, action: onMore)
                .accessibilityLabel("更多")
        }
    }

    // MARK: 中间
    private var transport: some View {
        HStack(spacing: 70) {
            // 851 操控设置「快进与快退按钮」关掉时只留播放键居中
            if showSeekButtons851 {
                iconButton(backIcon, size: 32) { onSeek(-1) }
                    .accessibilityLabel("后退")
            }
            iconButton(isPlaying ? "pause.fill" : "play.fill", size: 48, hit: 72, action: onTogglePlay)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityLabel(isPlaying ? "暂停" : "播放")
            if showSeekButtons851 {
                iconButton(fwdIcon, size: 32) { onSeek(1) }
                    .accessibilityLabel("前进")
            }
        }
    }

    // MARK: 进度
    @State private var dragging = false
    @State private var dragProgress: Double = 0
    private var progress: Double {
        if dragging { return dragProgress }
        return duration > 0 ? min(max(current / duration, 0), 1) : 0
    }
    private var shownCurrent: TimeInterval { dragging ? dragProgress * duration : current }

    private var scrubber: some View {
        VStack(spacing: 7) {
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.28))
                    Capsule().fill(.white).frame(width: w * progress)
                    Circle().fill(.white)
                        .frame(width: dragging ? 18 : 12, height: dragging ? 18 : 12)
                        .offset(x: w * progress - (dragging ? 9 : 6))
                }
                .frame(height: dragging ? 6 : 4)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if !dragging { onInteract() }   // 818 拖动开始重置自动隐藏
                        dragging = true
                        dragProgress = min(max(0, v.location.x / max(w, 1)), 1)
                    }
                    .onEnded { _ in dragging = false; onInteract(); onScrub(dragProgress) })
                .animation(.snappy(duration: 0.15), value: dragging)
            }
            .frame(height: 20)

            HStack {
                Text(fmt(shownCurrent))
                Spacer()
                Text("-" + fmt(duration - shownCurrent))
            }
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.85))
        }
    }

    // MARK: 底部
    /// 818 Menu 内容出现计数：系统 Menu 无打开/关闭回调，靠内容 onAppear/onDisappear + 点按手势通知保活
    @State private var speedMenuItemCount818 = 0
    /// 818 补 1.75 档（与 CPLayout.speedOptions 一致）；长按滑出的 2.5/3/4 等非档位倍速
    /// 动态插入一档当前值带勾（禁用，点选仍走档位；VM setRate 上限 2.0，2.5 不能真设，见报告）
    private var speedRates818: [Double] {
        var rates = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
        let cur = Double(rate)
        if cur.isFinite, !rates.contains(where: { abs($0 - cur) < 0.01 }) {
            rates.append(cur)
            rates.sort()
        }
        return rates
    }
    private func isPresetRate818(_ r: Double) -> Bool {
        [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0].contains { abs($0 - r) < 0.01 }
    }

    private var bottomBar: some View {
        HStack(spacing: compact ? 8 : 0) {
            if showSpeed {
                Menu {
                    ForEach(speedRates818, id: \.self) { r in
                        Button {
                            onSpeedMenuOpen(false)
                            onRate(Float(r))
                        } label: {
                            Group {
                                if abs(Double(rate) - r) < 0.01 {
                                    Label("\(r.formatted())x", systemImage: "checkmark")
                                } else {
                                    Text("\(r.formatted())x")
                                }
                            }
                            .onAppear {
                                if speedMenuItemCount818 == 0 { onSpeedMenuOpen(true) }
                                speedMenuItemCount818 += 1
                            }
                            .onDisappear {
                                speedMenuItemCount818 = max(0, speedMenuItemCount818 - 1)
                                if speedMenuItemCount818 == 0 { onSpeedMenuOpen(false) }
                            }
                        }
                        .disabled(!isPresetRate818(r))
                    }
                } label: {
                    Text("\(Double(rate).formatted())x")
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .frame(minWidth: 44, minHeight: 36)
                        .contentShape(.rect)
                }
                .simultaneousGesture(TapGesture().onEnded { onSpeedMenuOpen(true) })
                .accessibilityLabel("倍速")
            }

            Spacer(minLength: compact ? 0 : 8)

            if compact {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { middleButtons }
                }
                .frame(height: 36)
            } else {
                HStack(spacing: 6) { middleButtons }
            }

            Spacer(minLength: compact ? 0 : 8)

            if hasNext && showNextButton851 {
                Button { onInteract(); onNext() } label: {
                    HStack(spacing: 8) {
                        Text("下一集").font(.system(size: 14, weight: .semibold))
                        Image(systemName: "forward.end.fill").font(.system(size: 12))
                    }
                    .fixedSize()
                    .padding(.horizontal, 14).frame(height: 36)
                    .background(.white.opacity(0.18), in: .capsule)
                    .background(.ultraThinMaterial.opacity(0.5), in: .capsule)
                }
                .buttonStyle(PressFade())
            } else {
                Color.clear.frame(width: 96, height: 36)   // 保持中间居中
            }
        }
    }

    @ViewBuilder private var middleButtons: some View {
        if showSubtitleAudio {
            textButton("captions.bubble", subtitleAudioLabel, onSubtitleAudio)
        }
        textButton("text.bubble", "弹幕", onDanmaku)
        textButton("sparkles", "AI 助手", onAI)
        textButton("list.bullet.rectangle", "选集", onEpisodes)
    }

    // MARK: 工具
    private func iconButton(_ name: String, size: CGFloat, weight: Font.Weight = .semibold,
                            hit: CGFloat = 44, action: @escaping () -> Void) -> some View {
        Button { onInteract(); action() } label: {
            Image(systemName: name).font(.system(size: size, weight: weight))
                .frame(width: hit, height: hit).contentShape(.rect)
        }
        .buttonStyle(PressFade())
    }

    private func textButton(_ icon: String, _ text: String, _ action: @escaping () -> Void) -> some View {
        Button { onInteract(); action() } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 17))
                Text(text).font(.system(size: 14, weight: .medium))
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12).frame(height: 36).contentShape(.rect)
        }
        .buttonStyle(PressFade())
    }

    private func fmt(_ t: TimeInterval) -> String {
        let s = Int(max(0, t.isFinite ? t : 0))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s/3600, s%3600/60, s%60)
                         : String(format: "%02d:%02d", s/60, s%60)
    }
}

// 系统投屏按钮（814 后缀防撞名）
struct AirPlayButton814: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = .white
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
