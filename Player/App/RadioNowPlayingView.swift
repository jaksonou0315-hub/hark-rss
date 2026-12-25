import SwiftUI
import AVKit

// 852 电台播放页按用户 RadioNowPlayingView 代码落地（数值原样，金色 RadioStyle #E8B864）。
// 桥接现有电台不建第二播放器：宿主 RadioPlayerView 传真实台名/节目/分类/台标图/已收听/
// 线路测速，播放收藏音量上下台分享睡眠列表更多全接现有逻辑。
// 与代码包的适配（明说）：①已收听改闭包读 RadioListenClock 真实累计（暂停不计、换台归零），
// 原 listenedSince 日期差暂停也会涨；②LIVE 红点只在真播放时亮，暂停显「已暂停」、
// 没放这个台显「待播放」（851 自查顶栏无条件造假同口径）；③加载中中心键显转圈；
// ④内容宽封顶 560 居中（iPad 不拉满），背景图仍铺满；⑤背景区下滑收起保留旧手势。
// level 无真实电平信号传 nil，按代码包注释用电平假动画（只在播放时动）。

struct RadioNowPlayingView: View {
    let stationName: String
    let nowPlaying: String          // "正在播放 · 音乐"
    let detail: String              // "FM 98.0 MHz · 音乐"
    let artwork: Image
    var listenedText: (Date) -> String
    var lineLabel: String? = nil    // "线路 1 · 86ms"
    var level: Double? = nil
    var isLive: Bool = false        // 852 当前台就是这个台（暂停也算）
    var isLoading: Bool = false     // 852 缓冲中中心键转圈
    @Binding var isPlaying: Bool
    @Binding var isFavorite: Bool
    @Binding var volume: Double
    var onPrev: () -> Void
    var onNext: () -> Void
    var onShare: () -> Void
    var onSleepTimer: () -> Void
    var onStationList: () -> Void
    var onMore: () -> Void
    var onDismissDrag852: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    private let gold = Color(red: 0.91, green: 0.72, blue: 0.39)

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                // 背景：同图重模糊 + 顶部清晰台图渐隐
                artwork.resizable().scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .blur(radius: 50).brightness(-0.25).saturation(1.2)
                    .clipped()
                artwork.resizable().scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height * 0.54)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.6),
                                                 .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 30).onEnded { v in
                        if v.translation.height > 90 { onDismissDrag852() }
                    })

                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                    info
                    LevelBars852(level: level, isPlaying: isPlaying)
                        .frame(height: 34)
                        .padding(.top, 18)
                    HStack {
                        Text("直播")
                        Spacer()
                        if let lineLabel { Text(lineLabel).monospacedDigit() }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.top, 6)

                    controls.padding(.top, 34)
                    volumeBar.padding(.top, 36)
                    bottomRow.padding(.top, 28)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
                .foregroundStyle(.white)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(Color(red: 0.08, green: 0.05, blue: 0.03))
        .toolbar(.hidden, for: .navigationBar)
        .dynamicTypeSize(.large)   // 字号锁定
    }

    // MARK: 顶栏（无玻璃）

    private var topBar: some View {
        HStack {
            PlainIcon852("chevron.down", size: 20) { dismiss() }
            Spacer()
            PlainIcon852("ellipsis", size: 20, action: onMore)
        }
        .padding(.top, 58)
        .padding(.horizontal, -8)
    }

    // MARK: 信息

    private var info: some View {
        VStack(alignment: .leading, spacing: 0) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 6) {
                    Circle().fill(isPlaying ? Color(red: 1, green: 0.3, blue: 0.24) : Color.white.opacity(0.35))
                        .frame(width: 7, height: 7)
                    Text(liveLine(ctx.date)).monospacedDigit()
                }
                .font(.system(size: 12, weight: .bold))
                .tracking(1)
                .foregroundStyle(gold)
            }
            Text(stationName)
                .font(.system(size: 30, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.top, 8)
            Text(nowPlaying)
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.top, 2)
            HStack {
                Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                PlainIcon852(isFavorite ? "heart.fill" : "heart", size: 22,
                             tint: isFavorite ? Color(red: 1, green: 0.35, blue: 0.37) : .white) {
                    isFavorite.toggle()
                }
                .sensoryFeedback(.impact(weight: .light), trigger: isFavorite)
                PlainIcon852("square.and.arrow.up", size: 20, action: onShare)
            }
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func liveLine(_ now: Date) -> String {
        if isPlaying { return "LIVE · 已收听 " + listenedText(now) }
        if isLive { return "已暂停 · 已收听 " + listenedText(now) }
        return "待播放"
    }

    // MARK: 控件（纯白无玻璃）

    private var controls: some View {
        HStack(spacing: 0) {
            PlainIcon852("backward.fill", size: 30, action: onPrev).frame(maxWidth: .infinity)
            Group {
                if isLoading {
                    ProgressView().tint(.white).controlSize(.large)
                        .frame(width: 62, height: 62)
                } else {
                    PlainIcon852(isPlaying ? "pause.fill" : "play.fill", size: 46) { isPlaying.toggle() }
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(maxWidth: .infinity)
            PlainIcon852("forward.fill", size: 30, action: onNext).frame(maxWidth: .infinity)
        }
    }

    private var volumeBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill").font(.system(size: 13))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white).frame(width: g.size.width * min(max(volume, 0), 1))
                }
                .frame(height: 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    volume = min(max(v.location.x / max(g.size.width, 1), 0), 1)
                })
            }
            .frame(height: 24)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 13))
        }
        .foregroundStyle(.white.opacity(0.7))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("系统音量")
        .accessibilityValue(Text("\(Int((min(max(volume, 0), 1) * 100).rounded()))%"))
    }

    private var bottomRow: some View {
        HStack {
            PlainIcon852("timer", size: 20, tint: .white.opacity(0.8), action: onSleepTimer)
            Spacer()
            AirPlayRoute852().frame(width: 44, height: 44)
            Spacer()
            PlainIcon852("list.bullet", size: 20, tint: .white.opacity(0.8), action: onStationList)
        }
        .padding(.horizontal, 20)
    }
}

// MARK: - 无玻璃图标按钮（按下变淡）

private struct PlainIcon852: View {
    let name: String
    var size: CGFloat
    var tint: Color = .white
    let action: () -> Void

    init(_ name: String, size: CGFloat, tint: Color = .white, action: @escaping () -> Void) {
        self.name = name; self.size = size; self.tint = tint; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: max(44, size + 16), height: max(44, size + 16))
                .contentShape(Rectangle())
        }
        .buttonStyle(FadePress852())
    }
}

private struct FadePress852: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.45 : 1)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: - 电平（代替假 FM 刻度）

private struct LevelBars852: View {
    var level: Double?
    var isPlaying: Bool
    private let count = 48

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: !isPlaying)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<count, id: \.self) { i in
                    let base = level ?? 0.55
                    let wobble = (sin(t * 6 + Double(i) * 0.7) + sin(t * 3.3 + Double(i) * 1.9)) / 4 + 0.5
                    let h = isPlaying ? max(0.15, min(1, base * 0.6 + wobble * 0.5)) : 0.12
                    Capsule()
                        .fill(.white.opacity(0.35))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34 * h)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .animation(.easeOut(duration: 0.3), value: isPlaying)
    }
}

// MARK: - AirPlay

private struct AirPlayRoute852: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = UIColor.white.withAlphaComponent(0.8)
        v.activeTintColor = UIColor(red: 0.91, green: 0.72, blue: 0.39, alpha: 1)
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}
