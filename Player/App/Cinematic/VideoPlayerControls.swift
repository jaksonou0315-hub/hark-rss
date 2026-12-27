import SwiftUI
import AVKit

// MARK: - 900 视频播放控制层（用户代码包原值，手机 + iPad metrics）
// 桥接：选集接 899 浮层、字幕接现有面板、903 倍速接全屏面板、下一集无则禁用；
// AirPlay 留顶栏原位（851 真能用才显示）；906 AI助手已删。
// 快退/快进图标跟随操控设置步长；字号包值锁定。

struct PlayerMetrics900 {
    let barIcon: CGFloat
    let hitSize: CGFloat
    let seekIcon: CGFloat
    let playIcon: CGFloat
    let centerSpacing: CGFloat
    let titleFont: CGFloat
    let subtitleFont: CGFloat
    let timeFont: CGFloat
    let hPadding: CGFloat
    let bottomRowWidth: CGFloat

    static let phone = PlayerMetrics900(barIcon: 22, hitSize: 44, seekIcon: 30, playIcon: 44,
                                        centerSpacing: 72, titleFont: 18, subtitleFont: 13,
                                        timeFont: 13, hPadding: 20, bottomRowWidth: 0.72)
    static let pad = PlayerMetrics900(barIcon: 26, hitSize: 48, seekIcon: 36, playIcon: 54,
                                      centerSpacing: 110, titleFont: 22, subtitleFont: 15,
                                      timeFont: 15, hPadding: 40, bottomRowWidth: 0.6)
}

struct VideoPlayerControls: View {
    let title: String
    let subtitle: String
    var badges: [String] = []
    let isPlaying: Bool
    let current: TimeInterval
    let duration: TimeInterval
    let rate: Float
    var hasNext: Bool = true
    var menuOpen: Bool = false
    var backIcon: String = "gobackward.10"
    var fwdIcon: String = "goforward.10"
    var showSpeed: Bool = true
    var showSubtitleAudio: Bool = true
    var showPiP851: Bool = true
    var showAirPlay851: Bool = true
    var showNextButton851: Bool = true
    var showSeekButtons851: Bool = true
    var subtitleAudioLabel: String = "字幕与音频"
    var onInteract: () -> Void = {}
    var onScrubbingChanged904: (Bool) -> Void = { _ in }
    var onSpeed: () -> Void = {}

    var onClose: () -> Void
    var onTogglePlay: () -> Void
    var onSeek: (TimeInterval) -> Void
    var onScrub: (Double) -> Void
    var onSubtitleAudio: () -> Void
    var onDanmaku: () -> Void
    var onEpisodes: () -> Void
    var onNext: () -> Void
    var onPiP: () -> Void
    var onMore: () -> Void

    @Environment(\.horizontalSizeClass) private var hClass
    @Environment(\.verticalSizeClass) private var vClass
    private var m: PlayerMetrics900 {
        (hClass == .regular && vClass == .regular) ? .pad : .phone
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 120)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 160)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomArea
                    .opacity(menuOpen ? 0 : 1)
                    .allowsHitTesting(!menuOpen)
            }
            .padding(.horizontal, m.hPadding)
            .padding(.vertical, 8)

            centerControls
                .opacity(menuOpen ? 0 : 1)
                .allowsHitTesting(!menuOpen)
        }
        .foregroundStyle(.white)
        .dynamicTypeSize(.large)
        .onDisappear { if dragging { dragging = false; onScrub(dragProgress); onScrubbingChanged904(false) } }   // 904 拖动中视图被收走也提交 seek
    }

    // MARK: Top
    private var topBar: some View {
        HStack(alignment: .top, spacing: 12) {
            iconButton("xmark", size: m.barIcon, hit: m.hitSize, action: onClose)
                .accessibilityLabel("关闭")

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: m.titleFont, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.tail)
                HStack(spacing: 6) {
                    if !subtitle.isEmpty {
                        Text(subtitle).lineLimit(1).truncationMode(.tail)
                    }
                    ForEach(Array(badges.enumerated()), id: \.offset) { _, b in
                        Text(b)
                            .font(.system(size: m.subtitleFont - 2, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.6), lineWidth: 1))
                            .fixedSize()
                    }
                }
                .font(.system(size: m.subtitleFont))
                .foregroundStyle(.white.opacity(0.6))
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)

            if showAirPlay851 {
                AirPlayButton814().frame(width: m.hitSize, height: m.hitSize)
            }
            if showPiP851 {
                iconButton("pip.enter", size: m.barIcon, hit: m.hitSize, action: onPiP)
                    .accessibilityLabel("画中画")
            }
            iconButton("ellipsis", size: m.barIcon, hit: m.hitSize, action: onMore)
                .accessibilityLabel("更多")
        }
    }

    // MARK: Center
    private var centerControls: some View {
        HStack(spacing: m.centerSpacing) {
            if showSeekButtons851 {
                iconButton(backIcon, size: m.seekIcon, hit: m.hitSize + 12) { onSeek(-1) }
                    .accessibilityLabel("后退")
            }
            iconButton(isPlaying ? "pause.fill" : "play.fill",
                       size: m.playIcon, hit: m.playIcon + 24, action: onTogglePlay)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityLabel(isPlaying ? "暂停" : "播放")
            if showSeekButtons851 {
                iconButton(fwdIcon, size: m.seekIcon, hit: m.hitSize + 12) { onSeek(1) }
                    .accessibilityLabel("前进")
            }
        }
    }

    // MARK: Bottom
    @State private var dragging = false
    @State private var dragProgress: Double = 0
    private var progress: Double {
        dragging ? dragProgress : (duration > 0 ? min(max(current / duration, 0), 1) : 0)
    }
    private var shownCurrent: TimeInterval { dragging ? dragProgress * duration : current }

    private var bottomArea: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Text(fmt(shownCurrent))
                    .frame(minWidth: 48, alignment: .leading)
                progressBar
                Text("-" + fmt(max(duration - shownCurrent, 0)))
                    .frame(minWidth: 56, alignment: .trailing)
            }
            .font(.system(size: m.timeFont).monospacedDigit())
            .foregroundStyle(.white.opacity(0.8))

            GeometryReader { geo in
                HStack {
                    Button { onInteract(); onDanmaku() } label: {
                        DanmakuIcon900(size: m.barIcon)
                            .frame(width: m.hitSize, height: m.hitSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFade())
                    .accessibilityLabel("弹幕")
                    Spacer()
                    if showSpeed {
                        speedButton903
                        Spacer()
                    }
                    iconButton("rectangle.stack", size: m.barIcon, hit: m.hitSize, action: onEpisodes)
                        .accessibilityLabel("选集")
                    Spacer()
                    if showSubtitleAudio {
                        iconButton("captions.bubble", size: m.barIcon, hit: m.hitSize, action: onSubtitleAudio)
                            .accessibilityLabel(subtitleAudioLabel)
                        Spacer()
                    }
                    if showNextButton851 {
                        iconButton("forward.end", size: m.barIcon, hit: m.hitSize, action: onNext)
                            .opacity(hasNext ? 1 : 0.3)
                            .disabled(!hasNext)
                            .accessibilityLabel("下一集")
                    }
                }
                .frame(width: geo.size.width * m.bottomRowWidth)
                .frame(maxWidth: .infinity)
            }
            .frame(height: m.hitSize)
        }
    }

    private var progressBar: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let p = CGFloat(progress)
            let h: CGFloat = dragging ? 8 : 3
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3)).frame(height: h)
                Capsule().fill(.white).frame(width: max(w * p, h), height: h)
                Circle().fill(.white)
                    .frame(width: dragging ? 18 : 10, height: dragging ? 18 : 10)
                    .offset(x: w * p - (dragging ? 9 : 5))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !dragging { onScrubbingChanged904(true) }   // 904 拖动中停自动隐藏
                        dragging = true
                        dragProgress = Double(min(max(g.location.x / max(w, 1), 0), 1))
                    }
                    .onEnded { _ in
                        dragging = false
                        onScrub(dragProgress)
                        onScrubbingChanged904(false)
                    }
            )
            .animation(.easeOut(duration: 0.15), value: dragging)
        }
        .frame(height: 24)
    }

    // MARK: 倍速（903 全屏面板入口，图标按包 speedometer）
    private var speedButton903: some View {
        Button { onInteract(); onSpeed() } label: {
            Image(systemName: "speedometer")
                .font(.system(size: m.barIcon))
                .frame(width: m.hitSize, height: m.hitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFade())
        .accessibilityLabel("倍速 \(Double(rate).formatted())x")
    }

    // MARK: 工具
    private func iconButton(_ name: String, size: CGFloat, hit: CGFloat,
                            action: @escaping () -> Void) -> some View {
        Button { onInteract(); action() } label: {
            Image(systemName: name)
                .font(.system(size: size, weight: .regular))
                .frame(width: hit, height: hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFade())
    }

    private func fmt(_ t: TimeInterval) -> String {
        let s = Int(max(0, t.isFinite ? t : 0))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
                         : String(format: "%02d:%02d", s / 60, s % 60)
    }
}

// 弹幕图标（包原样：三条错落横线，无气泡）
struct DanmakuIcon900: View {
    let size: CGFloat
    var body: some View {
        let line = size * 0.11
        VStack(alignment: .leading, spacing: size * 0.16) {
            Capsule().frame(width: size * 0.75, height: line).offset(x: size * 0.25)
            Capsule().frame(width: size * 0.9, height: line)
            Capsule().frame(width: size * 0.55, height: line).offset(x: size * 0.35)
        }
        .frame(width: size, height: size, alignment: .leading)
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
